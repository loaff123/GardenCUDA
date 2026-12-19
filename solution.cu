// GardenCUDA | Software BVH traversal, one camera sample per lane.
// Built against Wendystar's rt.h / render_math.cuh (MIT).
//
// render() uploads the current scene and builds a fresh BVH entirely on device.
// The first levels split one range per block. At 32 primitives we switch to
// one warp per subtree. arrange() places the leaf primitives in traversal order.
// Geometry and shading data live separately so shadow rays need no materials.
// Only the allocations survive a call. All work uses the default stream.
#include "render_math.cuh"
#include <algorithm>
#include <cstdio>
#include <cstdlib>

namespace {
using F = V<float>;
using R = Ray<float>;
struct Pair {
    float4 ax, ay, az; // (left min, left max, right min, right max)
    int4 link;
};
struct Geo {
    float4 a, b, c;
};
struct Mat {
    float4 color, normal;
};
Pair *nodes;
Geo *geo;
Mat *mat;
Triangle *input;
int *order;
F *partial;

void check(cudaError_t e) {
    if (e != cudaSuccess) { std::fprintf(stderr, "CUDA: %s\n",cudaGetErrorString(e)); std::exit(2); }
}
template<class T> void alloc(T*& ptr,size_t n){ check(cudaMalloc(&ptr,n*sizeof(T))); }

__global__ void arrange(const Triangle *src,const int *ids,Geo *g,Mat *m,int count) {
    int i=blockIdx.x*blockDim.x+threadIdx.x;
    if(i>=count) return;
    // The sign bit marks the last primitive. Store it in the spare word of a.
    int j=ids[i];
    const Triangle &t=src[j<0?~j:j];
    F a(t.v0), b=F(t.v1)-a, c=F(t.v2)-a, n=b.cross(c).unit();
    g[i]={make_float4(a.x,a.y,a.z,__int_as_float(j)),make_float4(b.x,b.y,b.z,0),make_float4(c.x,c.y,c.z,0)};
    m[i]={make_float4(t.color[0],t.color[1],t.color[2],t.mirror),make_float4(n.x,n.y,n.z,0)};
}

#define DEV __device__ __forceinline__
DEV F xyz(float4 v){return F(v.x,v.y,v.z);}
DEV float inv(float x){ return __frcp_rn(fabsf(x)<1e-30f?copysignf(1e-30f,x):x); }
DEV float max3(float a,float b,float c){return fmaxf(a,fmaxf(b,c));}
DEV float min3(float a,float b,float c){return fminf(a,fminf(b,c));}
DEV float4 slab(float4 p,float o,float v) {
    return make_float4(p.x*v+o,p.y*v+o,p.z*v+o,p.w*v+o);
}
struct Trace {
    const Pair *tree;
    const Geo *g;
    const Mat *m;
    int root;

    // A pair exposes both child boxes with one set of loads. Visit the closer
    // box first for nearest-hit queries. Occlusion only needs a witness.
    // Precompute -origin / direction for the slab FMAs. The builder pads
    // each face by 1e-5, including for axis-parallel rays.
    template<bool any> DEV Hit<float> find(R r,float limit) const {
        F v(inv(r.d.x),inv(r.d.y),inv(r.d.z));
        Hit<float> h{limit,-1};
        constexpr int end=-2147483647;
        F origin=r.o*v*(-1.f);
        // Two deferred children stay in registers. At most 31 block levels
        // plus 29 splits of a 32-element subtree can be live on one path.
        int stack[64],sp=0,id=root,top=end,next=end;
        for(;;){
            while(id>=0) {
                Pair p=tree[id];
                float4 x=slab(p.ax,origin.x,v.x), y=slab(p.ay,origin.y,v.y), z=slab(p.az,origin.z,v.z);
                float a=max3(fminf(x.x,x.y),fminf(y.x,y.y),fminf(z.x,z.y));
                float b=max3(fminf(x.z,x.w),fminf(y.z,y.w),fminf(z.z,z.w));
                float c=min3(fmaxf(x.x,x.y),fmaxf(y.x,y.y),fmaxf(z.x,z.y));
                float d=min3(fmaxf(x.z,x.w),fmaxf(y.z,y.w),fmaxf(z.z,z.w));
                bool left=fmaxf(a,.0002f)<=fminf(c,h.t),right=fmaxf(b,.0002f)<=fminf(d,h.t);
                bool first=left && (any || !right || a<=b);
                id=first?p.link.x:p.link.y;
                if(left && right){
                    if(next!=end) stack[sp++]=next;
                    next=top;
                    top=first?p.link.y:p.link.x;
                }
                if(!left && !right){
                    id=top;
                    top=next; next=sp?stack[--sp]:end;
                }
            }
            if(id==end) return h;
            {
                int i=~id;
                for(;;i++){
                    Geo u=g[i];
                    F e1=xyz(u.b), e2=xyz(u.c), s=r.o-xyz(u.a);
                    F p=r.d.cross(e2), q=s.cross(e1);
                    float det=e1.dot(p), f=__frcp_rn(det);
                    float a=s.dot(p)*f,b=r.d.dot(q)*f,t=e2.dot(q)*f;
                    if(fabsf(det)>=1e-10f && a>=0.f && a<=1.f && b>=0.f && a+b<=1.f && t>.0002f && t<h.t){
                        h={t,i};
                        if(any) return h;
                    }
                    if(__float_as_int(u.a.w)<0) break;
                }
            }
            id=top;
            top=next; next=sp?stack[--sp]:end;
        }
    }

    // Same keys, frame, normal offset and depth cutoff as radiance<float>.
    // Mirror throughput is scalar because all three channels attenuate alike.
    DEV F shade(const Scene &s,int pixel,int sid) const {
        R r=camera<float>(s,pixel,sid);
        F result,l=F(s.light).unit();
        float weight=1;
        for(int depth=0;depth<s.max_depth;depth++){
            auto h=find<false>(r,1e20f);
            if(h.id<0) return result+sky(r.d)*weight;
            Mat material=m[h.id];
            F n=xyz(material.normal);
            if(n.dot(r.d)>0) n=n*(-1.f);
            F p=r.o+r.d*h.t+n*.001f;
            float cosine=fmaxf(n.dot(l),0.f);
            if(cosine>0 && find<true>({p,l},1e20f).id>=0) cosine=0;
            F axis=fabsf(n.z)<.8f?F(0,0,1):F(0,1,0);
            F tx=axis.cross(n).unit(),ty=n.cross(tx);
            int open=0;
            for(int a=0;a<s.ao;a++){
                unsigned key=s.seed+unsigned(pixel)*0x9e3779b9u+unsigned(sid)*0x85ebca6bu+
                    unsigned(depth)*0xc2b2ae35u+unsigned(a)*0x27d4eb2du;
                float x=2*sample<float>(key^0x68bc21ebu)-1,y=2*sample<float>(key^0x02e5be93u)-1;
                float z=.25f+.75f*sample<float>(key^0x967a889bu);
                F dir=(tx*x+ty*y+n*z).unit();
                open+=find<true>({p,dir},s.ao_radius).id<0;
            }
            float ambient=s.ao?float(open)/s.ao:1.f;
            float value=.08f+.20f*ambient+.72f*cosine;
            float mirror=material.color.w;
            result=result+xyz(material.color)*(weight*(value*(1.f-mirror)));
            if(mirror==0.f) break;
            weight*=mirror;
            r={p,(r.d-n*(2.f*r.d.dot(n))).unit()};
        }
        return result;
    }
};
// Each tile owns a bounded range of whole pixels, even at maximum spp.
__global__ void __launch_bounds__(128,8) trace(Scene s,Trace q,F *buf,int first,int count) {
    int i=blockIdx.x*blockDim.x+threadIdx.x;
    if(i>=count*s.spp) return;
    F c=q.shade(s,first+i/s.spp,i%s.spp);
    // Full eight-lane groups never straddle pixels. Keep the scalar path
    // for arbitrary sample counts, including one sample per pixel.
    if((s.spp&7)==0){
        unsigned members=0xffu<<(threadIdx.x&24);
        #pragma unroll
        for(int d=4;d;d/=2){
            c.x+=__shfl_down_sync(members,c.x,d,8);
            c.y+=__shfl_down_sync(members,c.y,d,8);
            c.z+=__shfl_down_sync(members,c.z,d,8);
        }
        if((i&7)==0)buf[i/8]=c;
    }else buf[i]=c;
}
__global__ void reduce(const F *buf,float *out,int first,int count,int spp) {
    int p=blockIdx.x*blockDim.x+threadIdx.x;
    if(p>=count) return;
    F sum;
    int groups=spp%8==0?spp/8:spp;
    for(int j=0;j<groups;j++) sum=sum+buf[p*groups+j];
    out+=3*(first+p);
    out[0]=sum.x/spp; out[1]=sum.y/spp; out[2]=sum.z/spp;
}
constexpr int capacity=1<<21;

// A task owns a disjoint primitive range and the same number of node slots.
// A negative child is the complement of the first primitive of a leaf.
constexpr int leafSize=3;
struct Bounds {F lo,hi;};
DEV F low(F a,F b){return F(fminf(a.x,b.x),fminf(a.y,b.y),fminf(a.z,b.z));}
DEV F high(F a,F b){return F(fmaxf(a.x,b.x),fmaxf(a.y,b.y),fmaxf(a.z,b.z));}
DEV Bounds emptyBox(){return {F(1e30f,1e30f,1e30f),F(-1e30f,-1e30f,-1e30f)};}
DEV Bounds join(Bounds a,Bounds b){return {low(a.lo,b.lo),high(a.hi,b.hi)};}
DEV float area(Bounds a){F e=a.hi-a.lo;return e.x*e.y+e.x*e.z+e.y*e.z;}
DEV float4 limits(float a,float b,float c,float d){return make_float4(a-1e-5f,b+1e-5f,c-1e-5f,d+1e-5f);}
DEV Pair branch(Bounds a,Bounds b,int left,int right){
    return {limits(a.lo.x,a.hi.x,b.lo.x,b.hi.x), limits(a.lo.y,a.hi.y,b.lo.y,b.hi.y),
            limits(a.lo.z,a.hi.z,b.lo.z,b.hi.z),make_int4(left,right,0,0)};
}
struct Job {int start,count,node;};
struct Work {
    Bounds *bounds;
    Job *large[2],*small;
    int *ids[2],*sizes,*frontier;
    Pair *tree;
    int *finalIds;
};
Work work;
__global__ void prepare(const Triangle *src,Work w,int n) {
    int i=blockIdx.x*blockDim.x+threadIdx.x;
    if(i>=n)return;
    auto &t=src[i];
    F a(t.v0),b(t.v1),c(t.v2);
    w.bounds[i]={low(a,low(b,c)),high(a,high(b,c))};
    w.ids[0][i]=i;
    if(n<=32) w.finalIds[i]=i;
    if(i==0){
        if(n<=32){w.small[0]={0,n,0}; *w.frontier=1;}
        else {w.large[0][0]={0,n,0};w.sizes[0]=1;}
    }
}
constexpr unsigned mask=0xffffffffu;
DEV F get(F f,int i){return F(__shfl_sync(mask,f.x,i),__shfl_sync(mask,f.y,i),__shfl_sync(mask,f.z,i));}
DEV Bounds get(Bounds b,int i){return {get(b.lo,i),get(b.hi,i)};}
DEV Bounds unionWarp(Bounds b) {
    int lane=threadIdx.x%32;
    #pragma unroll
    for(int k=16;k;k/=2) b=join(b,get(b,lane^k));
    return b;
}
DEV int winner(float cost){
    float best=cost;
    #pragma unroll
    for(int k=16;k;k/=2)best=fminf(best,__shfl_xor_sync(mask,best,k));
    return __ffs(__ballot_sync(mask,cost==best))-1;
}
DEV int child(int start,int n,int node){return n<=leafSize?~start:node;}

// One warp owns a small subtree. Test eight bin boundaries per axis.
// Each lane evaluates a plane against the same register-resident set of boxes.
__global__ void smallTrees(Work w) {
    __shared__ int tmp[128];
    int lane=threadIdx.x%32;
    int *permutation=tmp+threadIdx.x-lane;
    for(int task=(blockIdx.x*blockDim.x+threadIdx.x)/32;task<*w.frontier;task+=gridDim.x*(blockDim.x/32)){
        Job group=w.small[task];
        int first=group.start;
        int idx=lane<group.count?w.finalIds[first+lane]:0;
        Bounds v=w.bounds[idx];
        int begin=0,n=group.count,node=group.node;
        // Pending right children occupy one register triple per lane.
        int storeB=0,storeN=0,storeId=0,top=0;
        for(;;){
            if(n<=leafSize){
                if(lane>=begin && lane<begin+n) w.finalIds[first+lane]=lane==begin+n-1?~idx:idx;
                if(!top)break;
                top--;
                begin=__shfl_sync(mask,storeB,top);
                n=__shfl_sync(mask,storeN,top);
                node=__shfl_sync(mask,storeId,top);
                continue;
            }
            F center=v.lo+v.hi;
            bool active=lane>=begin && lane<begin+n;
            Bounds cent=unionWarp(active?Bounds{center,center}:emptyBox());
            // Lanes 24..31 also offer a median by index. A valid split
            // therefore exists even when all centroids coincide.
            int axis=lane/8;
            float cut=cent.lo.at(axis)+(cent.hi.at(axis)-cent.lo.at(axis))*((lane%8+1)*.125f);
            Bounds l=emptyBox(),r=emptyBox();
            int left=0;
            for(int i=0;i<n;i++){
                Bounds b=get(v,begin+i);
                bool side=lane>=24?i<n/2:(b.lo+b.hi).at(axis)<cut;
                if(side){l=join(l,b);left++;}else r=join(r,b);
            }
            float cost=left&&left<n?area(l)*left+area(r)*(n-left):1e30f;
            int win=winner(cost);
            left=__shfl_sync(mask,left,win);
            cut=__shfl_sync(mask,cut,win);
            if(lane==win)w.tree[node]=branch(l,r,child(first+begin,left,node+1),
                                           child(first+begin+left,n-left,node+left));
            bool side=win>=24?lane-begin<n/2:center.at(win/8)<cut;
            unsigned leftMask=__ballot_sync(mask,active&&side);
            int before=__popc(leftMask&((1u<<lane)-1));
            int dest=active?(side?begin+before:lane+left-before):lane;
            // The permutation is stable, including triangles with equal centers.
            permutation[dest]=idx;
            __syncwarp();
            idx=permutation[lane];
            __syncwarp();
            v=w.bounds[idx];
            if(lane==top){storeB=begin+left;storeN=n-left;storeId=node+left;}
            top++;
            n=left;
            node++;
        }
    }
}

// Convert finite bounds to monotonically ordered integers for shared atomics.
DEV int key(float f){int a=__float_as_int(f);return a^((a>>31)&0x7fffffff);}
DEV float unpack(int a){return __int_as_float(a^((a>>31)&0x7fffffff));}
struct Bin{
    int a,b,c,d,e,f,n;
    DEV void reset(){a=b=c=key(1e30f);d=e=f=key(-1e30f);n=0;}
    DEV void add(Bounds v){
        atomicMin(&a,key(v.lo.x));atomicMin(&b,key(v.lo.y));atomicMin(&c,key(v.lo.z));
        atomicMax(&d,key(v.hi.x));atomicMax(&e,key(v.hi.y));atomicMax(&f,key(v.hi.z));
        atomicAdd(&n,1);
    }
    DEV Bounds read()const{return {F(unpack(a),unpack(b),unpack(c)),F(unpack(d),unpack(e),unpack(f))};}
};
constexpr int blockSize=256;
DEV int bucket(float x,float a,float b){
    return min(7,max(0,int((x-a)*(7.99999f/fmaxf(b-a,1e-20f)))));
}
// Allocate node indices by range size. The left subtree of k primitives
// needs at most k-1 internal nodes, so the right one starts at node+k.
// A depth cap bounds the stack. At the cap we emit longer, complete leaves.
constexpr int levels=31;
__global__ void split(Work w,int depth){
    if(blockIdx.x>=w.sizes[depth])return;
    int t=threadIdx.x,lane=t%32,warp=t/32;
    int odd=depth%2;
    Job j=w.large[odd][blockIdx.x];
    int *src=w.ids[odd]+j.start;
    int *dst=w.ids[1-odd]+j.start;
    __shared__ float spanData[32*6];
    Bounds *span=reinterpret_cast<Bounds*>(spanData);
    __shared__ Bin bins[24];
    __shared__ int offsets[8],axis,plane,nl,childL,childR;
    Bounds box=emptyBox();
    for(int i=t;i<j.count;i+=blockSize){
        Bounds b=w.bounds[src[i]];
        F mid=b.lo+b.hi;
        box=join(box,{mid,mid});
    }
    box=unionWarp(box);
    if(lane==0)span[warp]=box;
    if(t<24)bins[t].reset();
    __syncthreads();
    if(warp==0){
        Bounds v=unionWarp(lane<8?span[lane]:emptyBox());
        if(!lane)span[8]=v;
    }
    __syncthreads();
    Bounds c=span[8];
    for(int i=t;i<j.count;i+=blockSize){
        Bounds b=w.bounds[src[i]];
        F p=b.lo+b.hi;
        #pragma unroll
        for(int a=0;a<3;a++)bins[a*8+bucket(p.at(a),c.lo.at(a),c.hi.at(a))].add(b);
    }
    __syncthreads();
    if(!warp){
        int a=lane/8,k=lane%8;
        Bounds l=emptyBox(),r=emptyBox();
        int count=0;
        if(a<3){
            #pragma unroll
            for(int i=0;i<8;i++){
                auto &bin=bins[a*8+i];
                if(i<=k){l=join(l,bin.read());count+=bin.n;}
                else r=join(r,bin.read());
            }
        }
        float cost=count&&count<j.count?area(l)*count+area(r)*(j.count-count):1e30f;
        int best=winner(cost);
        if(lane==best){
            if(cost>=1e30f){
                count=j.count/2; l=r=emptyBox();
                for(int i=0;i<8;i++)l=join(l,bins[i].read());
                r=l;a=3;
            }
            axis=a;plane=k;nl=count;
            int m=j.count-count;
            childL=child(j.start,count,j.node+1);childR=child(j.start+count,m,j.node+count);
            if(depth==levels-1){childL=~j.start;childR=~(j.start+count);}
            w.tree[j.node]=branch(l,r,childL,childR);
            if(childL>=0) {
                Job q{j.start,count,j.node+1};
                if(count<=32) w.small[atomicAdd(w.frontier,1)]=q;
                else w.large[1-odd][atomicAdd(&w.sizes[depth+1],1)]=q;
            }
            if(childR>=0){
                Job q{j.start+count,m,j.node+count};
                if(m<=32)w.small[atomicAdd(w.frontier,1)]=q;
                else w.large[1-odd][atomicAdd(&w.sizes[depth+1],1)]=q;
            }
        }
    }
    __syncthreads();
    // Stable two-way scatter. Prefix counts cover earlier batches, warps
    // and lanes. A later kernel consumes each job after the level completes.
    int prefix=0;
    for(int base=0;base<j.count;base+=blockSize){
        int i=base+t;
        int id=i<j.count?src[i]:0;
        Bounds b=w.bounds[id];
        bool left=i<j.count && (axis==3?i<nl:bucket((b.lo+b.hi).at(axis),c.lo.at(axis),c.hi.at(axis))<=plane);
        unsigned bits=__ballot_sync(mask,left);
        if(lane==0)offsets[warp]=__popc(bits);
        __syncthreads();
        int before=prefix+__popc(bits&((1u<<lane)-1));
        #pragma unroll
        for(int k=0;k<8;k++){if(k<warp)before+=offsets[k];prefix+=offsets[k];}
        if(i<j.count){
            int pos=left?before:nl+i-before;
            bool leaf=(left?childL:childR)<0;
            if(leaf || (left?nl:j.count-nl)<=32)
                w.finalIds[j.start+pos]=leaf&&pos==(left?nl:j.count)-1?~id:id;
            else dst[pos]=id;
        }
        __syncthreads();
    }
}

}

void init(int mt,int mp,int ms){
    alloc(nodes,mt);alloc(geo,mt);alloc(mat,mt);alloc(input,mt);alloc(order,mt);
    for(int i=0;i<2;i++){alloc(work.large[i],mt/33+1);alloc(work.ids[i],mt);}
    alloc(work.small,mt/leafSize+1);alloc(work.bounds,mt);alloc(work.sizes,levels+1);
    work.frontier=work.sizes+levels;work.finalIds=order;work.tree=nodes;
    alloc(partial,std::min(capacity,mp*ms));
}
void render(const Scene& scene,float *out) {
    int n=scene.triangle_count;
    check(cudaMemcpy(input,scene.triangles,n*sizeof(Triangle),cudaMemcpyHostToDevice));
    check(cudaMemset(work.sizes,0,(levels+1)*sizeof(int)));
    prepare<<<(n+127)/128,128>>>(input,work,n);
    if(n>32)for(int d=0;d<levels;d++)
        split<<<std::min(n/33,1<<std::min(d,16)),blockSize>>>(work,d);
    smallTrees<<<std::min(2048,n/4+1),128>>>(work);
    int root=n<=leafSize?~0:0;
    arrange<<<(n+127)/128,128>>>(input,order,geo,mat,n);
    Scene s=scene; s.triangles=nullptr;
    Trace q{nodes,geo,mat,root};
    // Limit every dispatch, reducing its sample budget for costly AO loops.
    int step=capacity/std::max(1,s.ao/4)/s.spp;
    for(int first=0;first<s.width*s.height;first+=step){
        int count=std::min(step,s.width*s.height-first);
        trace<<<(count*s.spp+127)/128,128>>>(s,q,partial,first,count);
        reduce<<<(count+127)/128,128>>>(partial,out,first,count,s.spp);
    }
    check(cudaGetLastError());
}
