#include "render_math.cuh"
#include <vector>
#include <cstdio>
#include <cstdlib>
#include <algorithm>

// Independent from the timed grader. Check the GPU against a double-precision
// brute force oracle, including several different scenes in one process.
struct Brute {
    const Triangle *t;
    int count;
    HD const Triangle &triangle(int i) const {return t[i];}
    HD Hit<double> closest(Ray<double> r,double limit) const {
        Hit<double> h{limit,-1};
        for(int i=0;i<count;i++){
            double d;
            if(intersect(t[i],r,h.t,d)) h={d,i};
        }
        return h;
    }
    HD bool blocked(Ray<double> r,double limit) const {
        return closest(r,limit).id>=0;
    }
};
void check(cudaError_t e){
    if(e!=cudaSuccess){std::fprintf(stderr,"%s\n",cudaGetErrorString(e));std::exit(2);}
}
int main(){
    constexpr int cap=57*41;
    float *out;
    check(cudaMalloc(&out,cap*12));
    init(150,cap,256);
    int failures=0;
    auto test=[&](const char *name, std::vector<Triangle> t, int w,int h,int spp,int ao,
                  int depth=4,int view=1,float scale=1.f) {
        Scene s{w,h,spp,ao,depth,int(t.size()),0xfbe23377u,
                {0,0,2.f*view},{scale,0,0},{0,scale,0},{0,0,-float(view)},
                {.8f,.1f,float(view)},2.6f,t.data()};
        check(cudaMemset(out,255,w*h*12));
        render(s,out);
        check(cudaDeviceSynchronize());
        std::vector<float> rgb(w*h*3);
        check(cudaMemcpy(rgb.data(),out,rgb.size()*4,cudaMemcpyDeviceToHost));
        Brute q{t.data(),int(t.size())};
        double maximum=0;
        for(int p=0;p<w*h;p++){
            V<double> c;
            for(int i=0;i<spp;i++) c=c+radiance<double>(s,p,i,q);
            for(int i=0;i<3;i++){
                double d=std::abs(rgb[p*3+i]-c.at(i)/spp);
                if(!std::isfinite(d)) d=1e30;
                maximum=std::max(maximum,d);
            }
        }
        bool ok=maximum<.0001;
        std::printf("%s %-23s %dx%d spp=%d ao=%d maxAbs=%.9g\n",ok?"PASS":"FAIL",name,w,h,spp,ao,maximum);
        if(!ok) failures++;
    };
    Triangle a{{-3,-2,0},{3,-2,0},{0,4,0},{.8f,.5f,.2f},0};
    Triangle b{{-2,-2,-1},{3,-2,-1},{-.12f,2,-1},{.1f,.9f,.9f},0};
    Triangle c{{.18f,-1,1},{1.88f,-1,1},{1,1.6f,1},{.1f,.7f,.4f},.22f};
    Triangle d{{-2,-1,-.5f},{1.1f,-.31f,1},{.6f,.8f,-.3f},{.2f,.23f,.75f},0};
    test("single and zero AO",{a},31,17,7,0);
    test("reverse and resize",{a},17,39,1,0,2,-1);
    Triangle miss=b; for(float* v:{miss.v0,miss.v1,miss.v2}) v[2]=-3;
    test("all miss",{miss},11,1,16,1,3,-1);
    test("nearest",{b,a},23,15,8,0,3,1,.1f);
    test("shadow blocker",{c,a},9,7,31,0,3,1,.06f);
    test("skew",{d,c},19,13,3,3);
    test("AO 64",{a,c},5,6,16,64);
    test("256 samples",{c,d,b},3,4,256,1);
    a.mirror=1;
    b=a;
    for(float* v:{b.v0,b.v1,b.v2}) v[2]=3;
    test("mirror chain cutoff",{a,b},7,13,9,1,8,1,.014f);
    b.mirror=.55f;
    test("mirror chain partial",{a,b},9,5,5,2,8,1,.012f);
    std::vector<Triangle> many{a,c,d};
    for(int i=0;i<110;i++){
        Triangle f=b;
        for(float* v:{f.v0,f.v1,f.v2}) v[0]+=5+i*.1f;
        many.push_back(f);
    }
    test("tree and odd size",many,57,41,5,1);
    test("parallel slabs",{a,c},2,1,1,0,1,1,0);
    check(cudaFree(out));
    return failures?1:0;
}

