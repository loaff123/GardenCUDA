'use strict';
const $ = id => document.getElementById(id);
const modes = [...document.querySelectorAll('[data-mode]')];
const places = [...document.querySelectorAll('[data-point]')];
const frame = $('frame'), viewer = document.querySelector('.viewer');
const layers = [...$('scene').children];
const quality = run.quality[3];
const locations = [[960,540,1],[1150,330,5],[1450,347,4],[439,645,4],[1410,872,5],[...quality[5],12]];
let zoom=1, x=.5, y=.5, mode=0, point=0, drag=null;
let zh=false;
const clamp = (n,lo,hi) => Math.max(lo,Math.min(hi,n));
function draw(){
    const margin=.5/zoom;
    x=clamp(x,margin,1-margin);
    y=clamp(y,margin,1-margin);
    const dx=.5-x*zoom, dy=.5-y*zoom;
    $('scene').style.transform='translate('+dx*100+'%,'+dy*100+'%) scale('+zoom+')';
    frame.classList.toggle('enlarged',zoom>1);
    $('reset').textContent=Number(zoom.toFixed(1))+'×';
    $('minus').disabled=zoom===1;
    $('plus').disabled=zoom===12;
    $('legend').hidden=mode!==2;
    layers.forEach((img,i)=>img.hidden=i!==mode);
    modes.forEach((b,i)=>b.setAttribute('aria-pressed',i===mode));
    places.forEach((b,i)=>b.setAttribute('aria-pressed',i===point));
    $('cross').hidden=point!==5;
    $('cross').style.left=100*(dx+zoom*(quality[5][0]+.5)/1920)+'%';
    $('cross').style.top=100*(dy+zoom*(quality[5][1]+.5)/1080)+'%';
    $('announce').textContent=layers[mode].alt+(zh?'，放大 ':', zoom ')+$('reset').textContent;
}
function locate(i){
    point=i;
    const [px,py,z]=locations[i];
    x=(px+.5)/1920; y=(py+.5)/1080; zoom=z;
    if(i===5) mode=2;
    draw();
}
function scale(factor,px=.5,py=.5){
    const next=clamp(zoom*factor,1,12);
    x+=(px-.5)*(1/zoom-1/next);
    y+=(py-.5)*(1/zoom-1/next);
    zoom=next; point=zoom===1?0:-1;
    draw();
}
modes.forEach((b,i)=>b.onclick=()=>{mode=i;draw()});
places.forEach((b,i)=>b.onclick=()=>locate(i));
$('plus').onclick=()=>scale(2);
$('minus').onclick=()=>scale(.5);
$('reset').onclick=()=>locate(0);
frame.onpointerdown=e=>{
    if(e.button!==0 || !e.isPrimary)return;
    frame.setPointerCapture(e.pointerId);
    drag={px:e.clientX,py:e.clientY,x,y,id:e.pointerId,moved:false};
};
frame.onpointermove=e=>{
    if(!drag || drag.id!==e.pointerId)return;
    const dx=e.clientX-drag.px,dy=e.clientY-drag.py;
    if(Math.hypot(dx,dy)>4)drag.moved=true;
    if(!drag.moved || zoom===1)return;
    x=drag.x-dx/(frame.clientWidth*zoom); y=drag.y-dy/(frame.clientHeight*zoom);
    frame.classList.add('dragging'); point=-1; draw();
};
function end(){drag=null;frame.classList.remove('dragging')}
frame.onpointercancel=end;
frame.onpointerup=e=>{
    if(!drag || drag.id!==e.pointerId)return;
    if(!drag.moved){
        const r=frame.getBoundingClientRect();
        if(zoom===12)locate(0);
        else scale(2,(e.clientX-r.x)/r.width,(e.clientY-r.y)/r.height);
    }
    end();
};
frame.addEventListener('wheel',e=>{
    if(e.ctrlKey || (zoom===1 && e.deltaY>0))return;
    e.preventDefault();
    const r=frame.getBoundingClientRect();
    scale(e.deltaY>0?.8:1.25,(e.clientX-r.x)/r.width,(e.clientY-r.y)/r.height);
},{passive:false});
frame.onkeydown=e=>{
    const key=e.key;
    if(['+','=','Enter'].includes(key))scale(2);
    else if(key==='-')scale(.5);
    else if(key==='0')locate(0);
    else if(key.startsWith('Arrow')){
        x+=((key==='ArrowRight')-(key==='ArrowLeft'))*.12/zoom;
        y+=((key==='ArrowDown')-(key==='ArrowUp'))*.12/zoom;
        point=zoom===1?0:-1;draw();
    }else return;
    e.preventDefault();
};
function fullLabel(){
    const on=document.fullscreenElement || viewer.classList.contains('overlay');
    const label=zh ? (on?'退出全屏':'进入全屏') : (on?'Exit fullscreen':'Enter fullscreen');
    $('full').setAttribute('aria-label',label);
    $('full').title=label;
}
document.onfullscreenchange=fullLabel;
$('full').onclick=async()=>{
    if(document.fullscreenElement)await document.exitFullscreen();
    else if(viewer.classList.contains('overlay'))viewer.classList.remove('overlay');
    else try{ await viewer.requestFullscreen(); }catch{ viewer.classList.add('overlay'); }
    fullLabel();
};
document.onkeydown=e=>{
    if(e.key==='Escape'){viewer.classList.remove('overlay');fullLabel()}
};
document.querySelector('footer a').onclick=()=>{mode=0;locate(0)};
const [base,opt]=[run.baseline,run.solution].map(a=>Math.min(...a));
const median=a=>[...a].sort((a,b)=>a-b)[2];
const fmt=n=>n.toExponential(3).replace('e-','e−');
$('speed').textContent=run.speedup.toFixed(2)+'×';
$('base').textContent=base.toFixed(2)+' ms';
$('opt').textContent=opt.toFixed(2)+' ms';
$('bar').style.width=100*opt/base+'%';
$('exception').textContent=quality[0]+' / '+quality[1].toLocaleString('en-US');
$('rmse').textContent=fmt(quality[3]);
function row(id,values,best=false){
    const tr=$(id).insertRow();
    if(best)tr.className='best';
    values.forEach(v=>tr.insertCell().textContent=v);
}
const mb=median(run.baseline),mo=median(run.solution);
function renderMeasurements(){
    $('hash').textContent='SHA-256 · '+(zh?'实测版本':'Measured build')+' · solution.cu '+run.sha+' / garden.f32 '+run.output;
    $('times').replaceChildren();
    $('errors').replaceChildren();
    run.baseline.forEach((b,i)=>row('times',[i+1,b.toFixed(4),run.solution[i].toFixed(4),zh?'均通过':'Both pass']));
    row('times',[zh?'最短':'Best',base.toFixed(4),opt.toFixed(4),run.speedup.toFixed(3)+'×'],true);
    row('times',[zh?'中位数':'Median',mb.toFixed(4),mo.toFixed(4),(mb/mo).toFixed(3)+'×']);
    const clean=run.clean.toFixed(2)+'×';
    $('timingNote').textContent=zh
        ? '另在干净目录重建两份程序，五轮最短用时之比为 '+clean+'，浮点输出与交付版逐字节相同。'
        : 'After a clean rebuild of both programs, the fastest times over five runs gave a '+clean+' speedup. The floating-point output matched the published render byte for byte.';
    const scenes=zh
        ? ['关闭环境遮挡','反射深度 1','全镜面','江南园林']
        : ['Ambient occlusion off','Reflection depth 1','All mirrors','Jiangnan Garden'];
    scenes.forEach((name,i)=>{
        const q=run.quality[i];
        row('errors',[name,q[0]+' / '+q[1],fmt(q[3])],i===3);
    });
    const means=quality[2].map(fmt).join(zh?'、':', ');
    const peak=quality[4].toFixed(6), pixel='('+quality[5].join(', ')+')';
    $('bias').textContent=zh
        ? '园林 RGB 平均偏差依次为 '+means+'。最大绝对误差为 '+peak+'，位于左上角起算的像素 '+pixel+'。'
        : 'Mean signed errors for red, green and blue in the garden are '+means+', respectively. The largest absolute error is '+peak+' at pixel '+pixel+', measured from the top left.';
}

// Keep the English HTML as the default. Only replace text nodes and translated
// attributes so the viewer, keyboard focus and open details stay in place.
const languageLinks=[...document.querySelectorAll('.languages a')];
const translations=[];
for(const [key,attr] of [['zh',null],['zh-label','aria-label'],['zh-alt','alt'],['zh-content','content']]){
    for(const el of document.querySelectorAll('[data-'+key+']')){
        const en=attr ? el.getAttribute(attr) : el.textContent;
        const cn=el.getAttribute('data-'+key);
        translations.push(()=>{
            const text=zh ? cn : en;
            if(attr)el.setAttribute(attr,text);
            else el.textContent=text;
            if(attr==='aria-label' && el.hasAttribute('title'))el.title=text;
        });
    }
}
function setLanguage(lang){
    zh=lang==='zh' || lang==='zh-CN';
    document.documentElement.lang=zh?'zh-CN':'en';
    languageLinks.forEach(link=>link.setAttribute('aria-current',link.lang===document.documentElement.lang));
    translations.forEach(update=>update());
    renderMeasurements();
    fullLabel();
    draw();
}
languageLinks.forEach(link=>link.addEventListener('click',event=>{
    if(event.metaKey || event.ctrlKey || event.shiftKey || event.altKey)return;
    event.preventDefault();
    const url=new URL(location.href);
    url.searchParams.set('lang',link.lang==='en'?'en':'zh');
    setLanguage(link.lang);
    // Some browsers disallow query string changes on local file URLs.
    try{history.replaceState(history.state,'',url)}catch(error){
        if(location.protocol!=='file:')throw error;
    }
}));
setLanguage(new URL(location.href).searchParams.get('lang'));
