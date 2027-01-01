/* Local LaMa inference. Only a masked 192px RGB crop reaches the runtime.
   The output is scattered into the original, unscaled selection. */
'use strict';
globalThis.YXNeural=(()=>{
 const N=192,A=N*N;
 const cap=(x,a,b)=>Math.max(a,Math.min(b,x));
 let runtime=null,nativeCallback=null,memo=null;
 const failure=()=>Error('本机 AI 未能完成修补，请关闭其他任务重试，或关闭「AI 自然修补」');
 function nativeResult(data){
  if(!nativeCallback||data.id!==nativeCallback.id)return;
  const {resolve,reject}=nativeCallback;
  nativeCallback=null;
  try{
   if(!data.reply)throw failure();
   const rgb=decodeBase64(data.reply);
   if(rgb.length!==3*A)throw failure();
   resolve(rgb)
  }catch(e){reject(e)}
 }
 async function asset(blob,digest){
  const bytes=new Uint8Array(blob.size/4*3);
  let size=0;
  for(let pos=0;pos<blob.size;pos+=1048576){
   const part=decodeBase64(await blob.slice(pos,pos+1048576).text());
   bytes.set(part,size);size+=part.length
  }
  const view=bytes.subarray(0,size);
  const hash=new Uint8Array(await crypto.subtle.digest('SHA-256',view));
  if(Array.from(hash,b=>b.toString(16).padStart(2,'0')).join('')!==digest)throw Error('AI 模型校验失败，请重新下载完整的离线文件');
  return view
 }
 async function initialize(source){
  if(!source)throw Error('此版本没有内置 AI 模型，请改用快速修补');
  if(source.native)return {native:true};
  const uri=URL.createObjectURL(new Blob([source.lib],{type:'text/javascript'}));
  try{
   const ort=await import(uri);
   ort.env.logLevel='error';
   ort.env.wasm.numThreads=1;
   ort.env.wasm.proxy=false;
   ort.env.wasm.wasmBinary=await asset(source.wasm,'4b884c203b0fa48d057be3332c65513ff85aa3c5bddd6946acc0fab7ecda001d');
   const net=await asset(source.model,'d0608e2f13272a84a83790f7ce6fb94e251fc750411a106e2a927631dc5c6abc');
   const session=await ort.InferenceSession.create(net,{executionProviders:['wasm'],enableMemPattern:false,logSeverityLevel:3});
   return {ort,session}
  }finally{URL.revokeObjectURL(uri)}
 }
 async function infer(crop,source){
  if(!runtime){
   try{runtime=await initialize(source)}
   catch(e){if(e.message?.includes('校验'))throw e;throw failure()}
  }
  if(runtime.native)return new Promise((resolve,reject)=>{
   nativeCallback={id:scopeId,resolve,reject};
   postMessage({id:scopeId,neural:crop},[crop.buffer])
  });
  const {ort,session}=runtime,image=new Float32Array(A*3),mask=new Float32Array(A);
  for(let i=0;i<A;i++){
   mask[i]=crop[4*i+3]?1:0;
   if(!mask[i])for(let c=0;c<3;c++)image[c*A+i]=crop[4*i+c]/255
  }
  const inputs={image:new ort.Tensor('float32',image,[1,3,N,N]),mask:new ort.Tensor('float32',mask,[1,1,N,N])};
  let output;
  try{
   output=(await session.run(inputs)).output;
   const data=output.data,rgb=new Uint8ClampedArray(A*3);
   if(data.length!==rgb.length)throw failure();
   for(let i=0;i<A;i++)for(let c=0;c<3;c++){
    const value=data[c*A+i];
    if(!Number.isFinite(value))throw failure();
    rgb[i*3+c]=Math.round(value)
   }
   return rgb
  }catch{throw failure()}
  finally{output?.dispose();inputs.mask.dispose();inputs.image.dispose()}
 }
 function plans(items,W,H){
  YXRepair.check(items,48);
  const groups=YXRepair.groups(items,W,H);
  // Nearby strokes use a single inference. Do not lose resolution by
  // squeezing very distant marks into the same network input.
  const out=[];
  for(const g of groups){
   for(let i=out.length-1;i>=0;i--){
    const other=out[i],l=Math.min(other.l,g.l),t=Math.min(other.t,g.t);
    const r=Math.max(other.r,g.r),b=Math.max(other.b,g.b);
    if(Math.max(r-l,b-t)>Math.max(210,1.18*Math.max(g.r-g.l,g.b-g.t,other.r-other.l,other.b-other.t)))continue;
    Object.assign(g,{l,t,r,b});g.parts.push(...other.parts);out.splice(i,1);i=out.length
   }
   out.push(g)
  }
  if(out.length>10)throw Error('分散的选区较多，请分批修补或改用快速模式');
  return out.map(({l,t,r,b,parts})=>{
   const length=Math.max(r-l,b-t);
   const extent=Math.min(Math.max(W,H),Math.max(Math.min(W,H,Math.max(192,Math.min(448,Math.ceil(length*1.65)))),length+Math.max(16,Math.ceil(length/6))));
   const w=Math.min(W,extent),h=Math.min(H,extent);
   const x=cap(Math.floor((l+r-w)/2),0,W-w),y=cap(Math.floor((t+b-h)/2),0,H-h);
   if(w*h>4500000)throw Error('AI 选区过大，请缩小选区或分批修补');
   return {W,H,x,y,w,h,l:l-x,t:t-y,r:r-x,b:b-y,parts,items}
  })
 }
 function stencil(p){
  const {W,H,x,y,w,h,parts,items}=p;
  const c=new OffscreenCanvas(w,h),ctx=c.getContext('2d',{willReadFrequently:true});
  ctx.translate(-x,-y);ctx.strokeStyle=ctx.fillStyle='#fff';
  const read=()=>{
   const rgba=ctx.getImageData(0,0,w,h).data,mask=new Uint8Array(w*h);
   for(let i=0;i<mask.length;i++)mask[i]=rgba[4*i+3]>=128?1:0;
   return mask
  };
  for(const z of parts)YXRepair.trace(ctx,z,W,H);
  const write=read();
  let holes=write;
  if(parts.length<items.length){
   for(const z of items)if(!parts.includes(z))YXRepair.trace(ctx,z,W,H);
   holes=read()
  }
  c.width=c.height=1;
  if(!write.includes(1)||!holes.includes(0))throw Error('请只框住水印，保留周围背景');
  return {...p,holes,write}
 }
 function mirror(i,n){
  i=((i%(n*2))+n*2)%(n*2);
  return i<n?i:2*n-1-i
 }
 // Area weights for a downsample, linear weights for magnification. Any
 // missing source contribution masks the whole network sample, including
 // a one-pixel mark in a high-resolution photo or across a reflected edge.
 function axis(n,scale){
  const size=Math.max(1,Math.round(n*scale)),pad=Math.floor((N-size)/2);
  const taps=[];
  for(let i=0;i<N;i++){
   const k=mirror(i-pad,size),v=[];
   if(n<=size){
    const pos=cap((k+.5)*n/size-.5,0,n-1),l=Math.floor(pos);
    v.push([l,1-pos+l]);
    if(pos>l)v.push([l+1,pos-l])
   }else{
    const a=k*n/size,b=(k+1)*n/size;
    for(let j=Math.floor(a);j<Math.ceil(b);j++)v.push([j,(Math.min(j+1,b)-Math.max(j,a))/(b-a)])
   }
   taps.push(v)
  }
  const inverse=Array.from({length:n},(_,i)=>{
   const q=cap((i+.5)*size/n+pad-.5,pad,pad+size-1),l=Math.floor(q);
   return [l,Math.min(l+1,pad+size-1),q-l]
  });
  return {taps,inverse}
 }
 function map(p){
  const scale=N/Math.max(p.w,p.h);
  return {...p,u:axis(p.w,scale),v:axis(p.h,scale)}
 }
 function input(p,rgba){
  const {u,v,w,holes}=p,crop=new Uint8Array(4*A);
  let missing=0;
  for(let i=0;i<A;i++){
   let r=0,g=0,b=0,hole=false;
   for(const [y,wy] of v.taps[Math.floor(i/N)])for(const [x,wx] of u.taps[i%N]){
    const j=y*w+x;
    if(holes[j])hole=true;
    if(!rgba[4*j+3])continue;
    const f=wx*wy;
    r+=rgba[4*j]*f;g+=rgba[4*j+1]*f;b+=rgba[4*j+2]*f
   }
   if(hole){crop[4*i+3]=255;missing++}
   else{crop[4*i]=Math.round(r);crop[4*i+1]=Math.round(g);crop[4*i+2]=Math.round(b)}
  }
  if(!missing||missing===A)throw Error('请缩小选区，为 AI 保留更多参考背景');
  return crop
 }
 const directions=[[1,0],[0,1],[1,1],[-1,1],[2,1],[1,2],[-1,2],[2,-1]];
 function guides(p){
  const {w,h,holes,write}=p;
  if(write.reduce((s,i)=>s+i,0)>50000)return null;
  const points=new Map();
  for(let j=0;j<write.length;j++)if(write[j]){
   const x=j%w,y=Math.floor(j/w);
   const ray=(dx,dy)=>{
    for(let k=1;k<=10;k++){
     const a=x+k*dx,b=y+k*dy;
     if(a<0||b<0||a>=w||b>=h)return 0;
     if(!holes[b*w+a])return k
    }
    return 0
   };
   const links=[];
   let shortest=15;
   for(const [dx,dy] of directions){
    const a=ray(-dx,-dy),b=ray(dx,dy),span=(a+b)*Math.hypot(dx,dy);
    if(!a||!b||span>=15)continue;
    const step=dx+dy*w;
    links.push([(j-a*step)*4,(j+b*step)*4,a/(a+b),1/Math.pow(span,1.6)]);
    shortest=Math.min(shortest,span)
   }
   if(links.length)points.set(j,{links,trust:Math.min(1,(15-shortest)/7)})
  }
  return points
 }
 function refine(point,rgba,rgb){
  if(!point)return;
  const result=[0,0,0],votes=[];
  let distance=0,weight=0,spread=0;
  for(const [a,b,f,cost] of point.links){
   if(!rgba[a+3]||!rgba[b+3])continue;
   const diff=(Math.abs(rgba[b]-rgba[a])+Math.abs(rgba[b+1]-rgba[a+1])+Math.abs(rgba[b+2]-rgba[a+2]))/3;
   const vote=cost/(1+(diff/15)**2);
   const color=[0,0,0];
   for(let c=0;c<3;c++){
    color[c]=rgba[a+c]+(rgba[b+c]-rgba[a+c])*f;
    result[c]+=color[c]*vote
   }
   votes.push([color,vote]);distance+=diff*vote;weight+=vote
  }
  if(!weight)return;
  for(let c=0;c<3;c++)result[c]/=weight;
  for(const [color,vote] of votes)for(let c=0;c<3;c++)spread+=Math.abs(color[c]-result[c])*vote/3;
  const trust=point.trust*.9/(1+(distance/weight/34)**2)/(1+(spread/weight/18)**2);
  for(let c=0;c<3;c++)rgb[c]+=(result[c]-rgb[c])*trust
 }
 function merge(p,rgba,output,opacity){
  const {w,h,u,v,l,t,r,b,holes,write,guide}=p;
  const low=[255,255,255],high=[0,0,0];
  let samples=0;
  for(let y=Math.max(0,t-7);y<Math.min(h,b+7);y++)for(let x=Math.max(0,l-7);x<Math.min(w,r+7);x++){
   const j=y*w+x;
   if(holes[j]||!rgba[j*4+3])continue;
   samples++;
   for(let c=0;c<3;c++){
    low[c]=Math.min(low[c],rgba[4*j+c]);high[c]=Math.max(high[c],rgba[4*j+c])
   }
  }
  const flat=samples>=32&&low.every((a,i)=>high[i]-a<=12);
  const rgb=[0,0,0];
  for(let y=t;y<b;y++)for(let x=l;x<r;x++){
   const i=y*w+x;
   if(!write[i])continue;
   const [x0,x1,a]=u.inverse[x],[y0,y1,f]=v.inverse[y];
   for(let c=0;c<3;c++){
    const left=output[3*(y0*N+x0)+c]*(1-a)+output[3*(y0*N+x1)+c]*a;
    const right=output[3*(y1*N+x0)+c]*(1-a)+output[3*(y1*N+x1)+c]*a;
    rgb[c]=left+(right-left)*f
   }
   refine(guide?.get(i),rgba,rgb);
   if(opacity)rgba[4*i+3]=opacity[4*i+3];
   for(let c=0;c<3;c++)rgba[4*i+c]=!rgba[4*i+3]?0:Math.round(flat?cap(rgb[c],low[c]-2,high[c]+2):rgb[c])
  }
 }
 async function photo(ctx,items,source){
  const {width,height}=ctx.canvas;
  const regions=plans(items,width,height);
  for(let i=0;i<regions.length;i++){
   const p=map(stencil(regions[i]));
   const {x,y,w,h,holes}=p;
   const data=ctx.getImageData(x,y,w,h),rgba=data.data;
   const crop=input(p,rgba);
   pmsg(.16+i*.63/regions.length,'本机 AI 修补 · '+(i+1)+'/'+regions.length);
   p.guide=guides(p);
   const output=await infer(crop,source);
   let alpha=null;
   // On transparent images, interpolate the coverage separately. RGB always
   // comes from the neural estimate and unselected details, never the logo.
   if(rgba.some((v,k)=>k%4===3&&v!==255)){
    const mark=new Uint8Array(rgba.length);
    for(let j=0;j<holes.length;j++)if(holes[j])mark[4*j+3]=255;
    alpha=rgba.slice();YXRepair.fill(alpha,mark,w,h,0)
   }
   merge(p,rgba,output,alpha);
   if(!alpha)refineRepeated(p,rgba);
   ctx.putImageData(data,x,y,p.l,p.t,p.r-p.l,p.b-p.t)
  }
 }
 function cache(id,regions,blob){
  if(!id)return null;
  // Both editor preview and export use the effective mask. 'base' only
  // serves undo/redo and is intentionally omitted in a preview request.
  const key=JSON.stringify([id,regions],(k,v)=>k==='base'?undefined:v);
  if(blob)memo={key,blob};
  return memo?.key===key?memo.blob:null
 }
 // Keep one immutable neural reference per active crop. Motion is estimated
 // only from pixels jointly visible in both views. Do not chain translations.
 function match(now,key){
  const ids=[];
  for(let y=2;y<N;y+=4)for(let x=2;x<N;x+=4){
   const i=y*N+x;
   if(!now[i*4+3])ids.push(i)
  }
  function cost(dx,dy){
   let total=0,used=0,moving=0;
   const change=[0,0,0];
   for(const j of ids){
    const x=j%N+dx,y=Math.floor(j/N)+dy;
    if(x<0||x>=N||y<0||y>=N)continue;
    const a=j*4,b=(y*N+x)*4;
    if(key[b+3])continue;
    let delta=0;
    for(let c=0;c<3;c++){
     const d=now[a+c]-key[b+c];delta+=Math.abs(d);change[c]+=cap(d,-12,12)
    }
    used++;total+=Math.min(210,delta);
    if(delta>60)moving++
   }
   const error=used>=Math.max(16,ids.length*.65)?total/(used*3):Infinity;
   return {dx,dy,error,score:error+.09*(Math.abs(dx)+Math.abs(dy)),
           moving:moving/used,bias:change.map(c=>Math.round(c/used))}
  }
  let best=cost(0,0);
  if(best.error>1.35&&best.error<47){
   for(const step of [4,2,1]){
    const x=best.dx,y=best.dy;
    for(const u of [-step,0,step])for(const v of [-step,0,step]){
     if(!u&&!v)continue;
     const next=cost(x+u,y+v);
     if(next.score<best.score)best=next
    }
   }
  }
  if(best.error>=9||best.moving>=.10)return null;
  if(best.dx||best.dy)for(let i=0;i<A;i++){
   if(!now[i*4+3])continue;
   const x=i%N+best.dx,y=Math.floor(i/N)+best.dy;
   if(x<0||x>=N||y<0||y>=N)return null
  }
  return best
 }
 async function predictFrame(p,rgba,frame,fps,source,progress){
  const crop=input(p,rgba),key=p.key;
  const m=key?match(crop,key.crop):null;
  const still=m&&!m.dx&&!m.dy&&m.error<1.35&&m.moving<.005;
  const reuse=still||(m&&m.score<4.7&&m.moving<.043&&frame-key.frame<fps*.34);
  let rgb;
  if(!reuse){
   progress();
   rgb=await infer(crop.slice(),source)
  }else rgb=new Uint8ClampedArray(A*3);
  if(m){
   // A translated reference may reveal actual source pixels; prefer these
   // to a synthetic pixel. The neural estimate stays authoritative on cuts.
   for(let i=0;i<A;i++){
    if(!crop[4*i+3])continue;
    const j=i+m.dy*N+m.dx;
    for(let c=0;c<3;c++){
     const known=!key.crop[4*j+3];
     const prior=(known?key.crop[4*j+c]:key.rgb[3*j+c])+(still?0:m.bias[c]);
     const k=3*i+c;
     if(reuse)rgb[k]=prior;
     else if(Math.abs(prior-rgb[k])<22)rgb[k]=Math.round((prior+2*rgb[k])/3)
    }
   }
  }
  if(!reuse)p.key={crop,rgb,frame};
  // Put unselected pixels back before interpolating to native resolution.
  for(let i=0;i<A;i++)if(!crop[4*i+3])for(let c=0;c<3;c++)rgb[3*i+c]=crop[4*i+c];
  merge(p,rgba,rgb,null)
 }
 function sequence(items,W,H,duration,fps){
  YXRepair.check(items,12);
  if(!Number.isFinite(duration)||duration<=0||duration>30.001||Math.ceil(duration*fps-.001)>900)
   throw Error('离线 AI 适合短片，请选 30 秒、900 帧以内的视频，或改用快速修补');
  const spans=items.map(item=>{
   const a=item.start??0,b=item.end??duration;
   if(!Number.isFinite(a)||!Number.isFinite(b)||a<0||b>duration+.000001||b-a<.000001)throw Error('请重新设置选区时间');
   YXRepair.bounds(item,W,H);
   return {a:Math.ceil((a-.000001)*fps),b:Math.ceil((b-.000001)*fps),item}
  });
  const times=[...new Set(spans.flatMap(z=>[z.a,z.b]))].sort((a,b)=>a-b),list=[];
  let area=0,total=0;
  for(let i=1;i<times.length;i++){
   const a=times[i-1],b=times[i],active=spans.filter(z=>z.a<=a&&z.b>a).map(z=>z.item);
   if(!active.length)continue;
   for(const p of plans(active,W,H)){
    const width=p.r-p.l,height=p.b-p.t;
    total+=b-a;
    area+=width*height*(b-a);
    // Bound in-memory overlays and decoder working set on mobile devices.
    if(area>18000000||p.w*p.h>1500000||list.length>=32||total>1200)
     throw Error('AI 修补范围较大，请缩小框选、减少分段或选择更短的片段');
    list.push({p,a,b,width,height,x:p.l+p.x,y:p.t+p.y})
   }
  }
  if(!list.length)throw Error('选中时间内没有可处理的帧，请延长时段');
  return {list,total}
 }
 function prepare(p){
  const plan=map(stencil(p));plan.guide=guides(plan);return plan
 }
 async function tile(p,rgba,frame,fps,source,progress){
  await predictFrame(p,rgba,frame,fps,source,progress);
  const {l,t,r,b,w,write}=p;
  const result=new Uint8Array((r-l)*(b-t)*4);
  for(let y=t;y<b;y++)for(let x=l;x<r;x++){
   const j=y*w+x;
   if(!write[j])continue;
   const k=((y-t)*(r-l)+x-l)*4;
   result[k]=rgba[j*4];result[k+1]=rgba[j*4+1];result[k+2]=rgba[j*4+2];result[k+3]=255
  }
  return result
 }
 return {photo,sequence,prepare,tile,nativeResult,cache,clear:()=>{memo=null}}
})();
