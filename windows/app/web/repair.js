/* Shared by the preview and the offline worker. Coordinates are normalized to
   the oriented image, independent of the canvas display size and device scale. */
'use strict';
globalThis.YXRepair=(()=>{
 const fail=msg=>{throw Error(msg)};
 function valid(n,lo=0,hi=1){
  if(!Number.isFinite(n)||n<lo||n>hi)fail('选区参数无效，请重新框选');
  return n
 }
 function check(items,limit){
  if(!Array.isArray(items)||!items.length||items.length>limit)fail('请设置 1 至 '+limit+' 个选区')
 }
 function box(item,w,h){
  if(item.type&&item.type!=='rect')fail('请使用矩形选区');
  const x=valid(item.x),y=valid(item.y),dx=valid(item.w),dy=valid(item.h);
  if(dx<=0||dy<=0||x+dx>1.000001||y+dy>1.000001)fail('选区超出画面，请重新框选');
  const l=Math.max(0,Math.floor(x*w+1e-6)),t=Math.max(0,Math.floor(y*h+1e-6));
  const r=Math.min(w,Math.ceil((x+dx)*w-1e-6)),b=Math.min(h,Math.ceil((y+dy)*h-1e-6));
  if(l>=r||t>=b)fail('选区过小，请重新框选');
  return [l,t,r,b]
 }
 // Five crops are enough to discard transient highlights. Only the final
 // binary stencil (packed MSB first, rows byte-aligned) goes to the encoder.
 function whiteSize(w,h){
  if(!Number.isInteger(w)||!Number.isInteger(h)||w<8||h<8)fail('选框太小，请在白字四周多留几像素');
  if(w>4096||h>4096||w*h>262144)fail('请只框住一小块白字，大范围可分几个框处理')
 }
 function whiteText(frames,w,h){
  if(frames.length!==5)fail('视频画面不完整，请重新取样');
  return detectWhite(frames,w,h)
 }
 function photoWhite(image,item){
  const [l,t,r,b]=box(item,image.width,image.height),w=r-l,h=b-t;
  whiteSize(w,h);
  const canvas=new OffscreenCanvas(w,h);
  const ctx=canvas.getContext('2d',{willReadFrequently:true});
  ctx.drawImage(image,l,t,w,h,0,0,w,h);
  const rgba=ctx.getImageData(0,0,w,h).data;
  canvas.width=canvas.height=1;
  // Match the premultiplied samples used by the Windows and iOS decoders.
  for(let i=0;i<rgba.length;i+=4){
   if(rgba[i+3]!==255)for(let c=0;c<3;c++)rgba[i+c]=Math.round(rgba[i+c]*rgba[i+3]/255)
  }
  return detectWhite([rgba],w,h)
 }
 function detectWhite(frames,w,h){
  whiteSize(w,h);
  const n=w*h,hist=new Uint32Array(256),photo=frames.length===1;
  if(frames.some(f=>f.length!==n*4))fail('选区画面不完整，请重新取样');
  for(let p=0;p<n;p++){
   let a=256,b=256;
   for(const f of frames){
    const i=p*4,v=Math.min(f[i],f[i+1],f[i+2]);
    if(v<a){b=a;a=v}else if(v<b)b=v
   }
   hist[photo?a:b]++
  }
  let mid=0,sum=0;
  while(mid<255&&(sum+=hist[mid])<=n/2)mid++;
  const level=Math.max(175,mid+42);
  if(level>245)fail('背景太亮，无法分清白字和背景。请改用整框修补');
  const on=new Uint8Array(n),counts=frames.map(()=>0),hits=frames.map(()=>0);
  let total=0,edge=0;
  for(let p=0,i=0;p<n;p++,i+=4){
   let flags=0,votes=0;
   for(let j=0;j<frames.length;j++){
    const f=frames[j],v=Math.min(f[i],f[i+1],f[i+2]);
    if(v>=level&&Math.max(f[i],f[i+1],f[i+2])-v<=68){
     counts[j]++;votes++;flags|=1<<j
    }
   }
   if(votes<(photo?1:4))continue;
   on[p]=1;total++;
   if(p<w||p>=n-w||p%w===0||p%w===w-1)edge++;
   for(let j=0;j<frames.length;j++)if(flags&(1<<j))hits[j]++
  }
  if(total<10||total*500<n||total*100<counts.sort((a,b)=>a-b)[photo?0:2]*34||Math.min(...hits)*10<total*7){
   if(photo)fail('未找到清晰的白字。请框紧字迹，或用画笔涂抹');
   fail('没有找到稳定的白字。请框紧角标，换位或淡入淡出时先分段')
  }
  if(total*100>n*38||edge*100>24*(w+h-2))fail('白色区域过多或紧贴选框，请给字迹留出一圈背景');
  const stride=Math.ceil(w/8),packed=new Uint8Array(stride*h);
  let area=0;
  for(let y=0;y<h;y++)for(let x=0;x<w;x++){
   let found=false;
   for(let j=Math.max(0,y-1);j<=Math.min(y+1,h-1)&&!found;j++){
    for(let k=Math.max(0,x-1);k<=Math.min(x+1,w-1);k++){
     if(on[j*w+k]){found=true;break}
    }
   }
   if(found){packed[y*stride+(x>>3)]|=128>>(x%8);area++}
  }
  if(area*100>n*62)fail('白字之间空隙太小，建议改用整框修补');
  let data='';
  for(let i=0;i<packed.length;i+=4096)data+=String.fromCharCode(...packed.subarray(i,i+4096));
  return {w,h,bits:btoa(data),percent:Math.round(area*100/n)}
 }
 function whitePixels(ink,w,h){
  if(!ink)fail('选框已调整，请重新提取白字或改用整框');
  whiteSize(ink.w,ink.h);
  const stride=Math.ceil(ink.w/8),size=stride*ink.h;
  if(typeof ink.bits!=='string'||ink.bits.length!==4*Math.ceil(size/3))fail('请重新提取白字');
  const raw=atob(ink.bits);
  if(raw.length!==size||w*h>1048576)fail('选区太大或数据异常，请重新框选');
  const pix=new Uint8Array(w*h);
  let count=0;
  for(let y=0;y<h;y++){
   const row=Math.floor((y+.5)*ink.h/h)*stride;
   for(let x=0;x<w;x++){
    const k=Math.floor((x+.5)*ink.w/w);
    if(raw.charCodeAt(row+(k>>3))&(128>>(k%8))){pix[w*y+x]=255;count++}
   }
  }
  if(!count||count>w*h*.7)fail('白字选区异常，请放大画面重新框选');
  return pix
 }
 // Scale the visible selection from its original stencil every time. The
 // worker and the editor both consume the same resulting, bounded bitmap.
 function adjustInk(ink,margin){
  if(!Number.isInteger(margin)||margin<-1||margin>2)fail('请重新选择白字边缘');
  const {w,h,key}=ink,base=ink.base||ink.bits;
  const original=whitePixels({w,h,bits:base},w,h);
  const radius=Math.abs(margin),stride=w+1,bytes=Math.ceil(w/8);
  const sums=new Uint32Array((h+1)*stride),packed=new Uint8Array(h*bytes);
  for(let y=0;y<h;y++){
   let n=0;
   for(let x=0;x<w;x++){
    if(original[y*w+x])n++;
    sums[(y+1)*stride+x+1]=sums[y*stride+x+1]+n
   }
  }
  let area=0;
  for(let y=0;y<h;y++){
   const top=Math.max(0,y-radius)*stride,bottom=Math.min(h,y+radius+1)*stride;
   for(let x=0;x<w;x++){
    const l=Math.max(0,x-radius),r=Math.min(w,x+radius+1);
    const count=sums[bottom+r]+sums[top+l]-sums[top+r]-sums[bottom+l];
    if(margin<0?count===9:count>0){
     packed[y*bytes+(x>>3)]|=128>>(x%8);area++
    }
   }
  }
  if(!area)fail('收窄后没有笔画，已保留当前范围');
  if(area*100>w*h*62)fail('扩展范围过大，已保留当前范围。请减少扩展或改用整框');
  let data='';
  for(let i=0;i<packed.length;i+=4096)data+=String.fromCharCode(...packed.subarray(i,i+4096));
  const result={w,h,bits:btoa(data),percent:Math.round(area*100/(w*h))};
  if(key!==undefined)result.key=key;
  if(margin){result.base=base;result.margin=margin}
  return result
 }
 const overlays=new WeakMap();
 function whiteOverlay(ink){
  if(overlays.has(ink))return overlays.get(ink);
  const {w,h}=ink,mask=whitePixels(ink,w,h),canvas=new OffscreenCanvas(w,h);
  const ctx=canvas.getContext('2d'),data=ctx.createImageData(w,h);
  for(let p=0;p<mask.length;p++){
   if(mask[p])data.data.set([13,232,198,255],4*p)
  }
  ctx.putImageData(data,0,0);overlays.set(ink,canvas);
  return canvas
 }
 function drawWhite(ctx,item,w,h){
  const [l,t,r,b]=box(item,w,h);
  if(!item.ink)fail('当前选区需要重新提取白字或改用整框');
  ctx.save();
  ctx.imageSmoothingEnabled=false;
  ctx.drawImage(whiteOverlay(item.ink),l,t,r-l,b-t);ctx.restore()
 }
 function bounds(item,w,h){
  if(item.type!=='brush')return box(item,w,h);
  const radius=Math.max(1,Math.round(valid(item.radius,.0001,.15)*Math.min(w,h)));
  if(!Array.isArray(item.points)||!item.points.length||item.points.length>512)fail('请把轨迹分成几笔涂抹');
  let l=w,t=h,r=0,b=0;
  for(const pt of item.points){
   if(!Array.isArray(pt)||pt.length!==2)fail('画笔坐标无效');
   const x=Math.min(w-1,Math.floor(valid(pt[0])*w)),y=Math.min(h-1,Math.floor(valid(pt[1])*h));
   l=Math.min(l,x);t=Math.min(t,y);r=Math.max(r,x);b=Math.max(b,y)
  }
  return [Math.max(0,l-radius),Math.max(0,t-radius),Math.min(w,r+radius+1),Math.min(h,b+radius+1)]
 }
 function trace(ctx,item,w,h){
  if(item.white)return drawWhite(ctx,item,w,h);
  if(item.type!=='brush'){
   const [l,t,r,b]=box(item,w,h);
   ctx.fillRect(l,t,r-l,b-t);return
  }
  const radius=Math.max(1,Math.round(item.radius*Math.min(w,h)));
  ctx.lineCap=ctx.lineJoin='round';ctx.lineWidth=radius*2+1;
  ctx.beginPath();
  for(const [u,v] of item.points){
   const x=Math.min(w-1,Math.floor(u*w))+.5,y=Math.min(h-1,Math.floor(v*h))+.5;
   ctx.lineTo(x,y)
  }
  if(item.points.length===1){
   const p=item.points[0];
   ctx.arc(Math.min(w-1,Math.floor(p[0]*w))+.5,Math.min(h-1,Math.floor(p[1]*h))+.5,radius+.5,0,2*Math.PI);ctx.fill()
  }else ctx.stroke()
 }
 // Group touching selections before inpainting. Distant marks use separate
 // image buffers, avoiding an extra copy of an entire high-resolution photo.
 function groups(items,w,h){
  const list=[];
  for(const item of items){
   let [l,t,r,b]=bounds(item,w,h);
   const parts=[item];
   for(let i=list.length-1;i>=0;i--){
    const a=list[i];
    if(l>a.r||r<a.l||t>a.b||b<a.t)continue;
    l=Math.min(l,a.l);t=Math.min(t,a.t);r=Math.max(r,a.r);b=Math.max(b,a.b);
    parts.push(...a.parts);list.splice(i,1);i=list.length
   }
   list.push({l,t,r,b,parts})
  }
  return list
 }
 function fill(pix,mark,w,h,count){
  const starts=new Int32Array(w),ends=new Int32Array(w);
  const on=(x,y)=>mark[(y*w+x)*4+3]>=128;
  let total=0,alpha=0,red=0,green=0,blue=0;
  function add(x,y,dist){
   const j=4*(w*y+x),a=pix[j+3]/dist;
   total+=1/dist;alpha+=a;
   red+=a*pix[j];green+=a*pix[j+1];blue+=a*pix[j+2]
  }
  for(let y=0;y<h;y++){
   let x=0;
   while(x<w){
    if(!on(x,y)){x++;continue}
    const l=x-1;
    let r=x+1;
    while(r<w&&on(r,y))r++;
    count+=r-x;
    if(count>8000000)fail('单次修补面积超过 800 万像素，请分次处理');
    for(;x<r;x++){
     if(ends[x]<=y){
      let t=y+1;
      while(t<h&&on(x,t))t++;
      starts[x]=y-1;ends[x]=t
     }
     total=alpha=red=green=blue=0;
     if(l>=0)add(l,y,x-l);
     if(r<w)add(r,y,r-x);
     if(starts[x]>=0)add(x,starts[x],y-starts[x]);
     if(ends[x]<h)add(x,ends[x],ends[x]-y);
     if(!total)fail('选区缺少可参考的背景，请缩小选区');
     const i=(w*y+x)*4;
     pix[i]=alpha?Math.round(red/alpha):0;pix[i+1]=alpha?Math.round(green/alpha):0;
     pix[i+2]=alpha?Math.round(blue/alpha):0;pix[i+3]=Math.round(alpha/total)
    }
   }
  }
  return count
 }
 function apply(ctx,items){
  check(items,48);
  const {width:W,height:H}=ctx.canvas;
  let count=0;
  for(const g of groups(items,W,H)){
   const x=Math.max(0,g.l-1),y=Math.max(0,g.t-1);
   const w=Math.min(W,g.r+1)-x,h=Math.min(H,g.b+1)-y;
   const mask=new OffscreenCanvas(w,h);
   const pen=mask.getContext('2d',{willReadFrequently:true});
   pen.translate(-x,-y);pen.strokeStyle=pen.fillStyle='#fff';
   for(const a of g.parts)trace(pen,a,W,H);
   const strength=pen.getImageData(0,0,w,h).data;
   mask.width=mask.height=1;
   const data=ctx.getImageData(x,y,w,h);
   count=fill(data.data,strength,w,h,count);
   ctx.putImageData(data,x,y)
  }
  if(!count)fail('请先在画面上标记要修补的位置')
 }
 // Always work from the clean exterior of touching boxes, never through a
 // second mark. Re-evaluate the union only when a time boundary is crossed.
 function videoGroups(items,w,h,duration){
  const zones=items.map(item=>{
   const start=valid(item.start??0,0,duration),end=valid(item.end??duration,0,duration);
   if(end-start<.000001)fail('选区结束时间必须晚于开始时间');
   box(item,w,h);
   return {item,start,end}
  });
  const times=[...new Set(zones.flatMap(z=>[z.start,z.end]))].sort((a,b)=>a-b);
  const plans=new Map();
  for(let k=1;k<times.length;k++){
   const a=times[k-1],b=times[k];
   const active=zones.filter(z=>z.start<=a&&a<z.end).map(z=>z.item);
   for(const g of groups(active,w,h)){
    const {l,t,r,b:bottom}=g;
    if(r-l>=w||bottom-t>=h)fail('相连选区的横向和纵向各需留出一些背景');
    const parts=[...new Map(g.parts.map(i=>{const p=box(i,w,h);return [p.join(),p]})).values()].sort();
    const xs=[...new Set(parts.flatMap(p=>[p[0],p[2]]))].filter(x=>x!==r);
    const ys=[...new Set(parts.flatMap(p=>[p[1],p[3]]))].filter(y=>y!==bottom);
    const filled=xs.every(x=>ys.every(y=>parts.some(([u,v,m,n])=>u<=x&&x<m&&v<=y&&y<n)));
    const pieces=filled?[]:parts;
    const key=JSON.stringify([l,t,r,bottom,pieces]);
    if(!plans.has(key))plans.set(key,{bounds:[l,t,r,bottom],pieces,spans:[]});
    const spans=plans.get(key).spans,prev=spans[spans.length-1];
    if(prev&&prev[1]===a)prev[1]=b;else spans.push([a,b])
   }
  }
  return plans.values()
 }
 // Restrict removelogo to a small even-aligned crop, including enough clean
 // pixels around the stencil. Full-frame masks multiply memory use on phones.
 function whiteGraph(items,w,h,duration,write,graph){
  const all=items.map(item=>({item,b:box(item,w,h),a:valid(item.start??0,0,duration),z:valid(item.end??duration,0,duration)}));
  let last='base420',area=0;
  for(const [i,q] of all.entries()){
   const {item,b:[l,t,r,b],a,z}=q;
   if(!item.white)continue;
   if(z-a<.000001)fail('选区结束时间必须晚于开始时间');
   for(const p of all){
    if(q===p||p.z<=a||p.a>=z)continue;
    const [x,y,u,v]=p.b;
    if(l<=u&&r>=x&&t<=v&&b>=y)fail('白字选框不能和同一时间的其他选框相接，请分开一点')
   }
   const dx=r-l,dy=b-t;
   if(dx>4096||dy>4096||(area+=dx*dy)>1048576)fail('白字选区过大，请缩小选框或分次处理');
   const mask=whitePixels(item.ink,dx,dy);
   // Reject thick, solid blocks. They are a poor fit for this filter.
   const squares=new Uint16Array(dx+1);
   for(let y=0;y<dy;y++){
    let prev=0;
    for(let x=0;x<dx;x++){
     const old=squares[x+1];
     squares[x+1]=mask[y*dx+x]?1+Math.min(squares[x],prev,old):0;
     if(squares[x+1]>40)fail('白色块太厚，请改用整框修补');
     prev=old
    }
   }
   const x0=Math.max(0,l-32)&~1,y0=Math.max(0,t-32)&~1;
   const tw=((Math.min(w,r+32)+1)&~1)-x0,th=((Math.min(h,b+32)+1)&~1)-y0;
   const name='glyph'+i+'.pgm';
   if(write){
    const head=new TextEncoder().encode('P5\n'+tw+' '+th+'\n255\n');
    const map=new Uint8Array(head.length+tw*th);
    map.set(head);
    for(let y=0;y<dy;y++)map.set(mask.subarray(y*dx,(y+1)*dx),head.length+(y+t-y0)*tw+l-x0);
    write(name,map)
   }
   const when="enable='gte(t+0.000001,"+a.toFixed(7)+")*lt(t+0.000001,"+z.toFixed(7)+")'";
   graph.push('['+last+']split=2[ori'+i+'][tile'+i+']');
   graph.push('[tile'+i+']crop='+[tw,th,x0,y0].join(':')+':exact=1,removelogo=f='+name+':'+when+'[ink'+i+']');
   last='ret'+i;
   graph.push('[ori'+i+'][ink'+i+']overlay=x='+x0+':y='+y0+':format=yuv420:'+when+'['+last+']')
  }
  graph.push('['+last+']null[cleaned]')
 }
 function videoGraph(items,w,h,duration,initial,writeMask){
  check(items,12);
  if(Math.min(w,h)<4)fail('视频画面尺寸过小');
  const graph=['[0:V:0]'+initial+',format=yuv444p[v0]'];
  let current=0;
  for(const {bounds,pieces,spans} of videoGroups(items.filter(i=>!i.white),w,h,duration)){
   const [x,y,r,b]=bounds,g=current;
   const tests=spans.map(([a,z])=>'gte(t+0.000001,'+a.toFixed(7)+')*lt(t+0.000001,'+z.toFixed(7)+')');
   const when="enable='"+tests.join('+')+"'";
   if(pieces.length){
    graph.push('[v'+current+']split=2[original'+g+'][v'+(current+1)+']');current++
   }
   const stripes=[];
   if(x===0)stripes.push([1,b-y,r,y,0,y]);
   if(r===w)stripes.push([1,b-y,x-1,y,w-1,y]);
   if(y===0)stripes.push([r-x,1,x,b,x,0]);
   if(b===h)stripes.push([r-x,1,x,y-1,x,h-1]);
   for(const [sw,sh,sx,sy,dx,dy] of stripes){
    const n=current++;
    graph.push('[v'+n+']split=2[base'+n+'][edge'+n+']');
    graph.push('[edge'+n+']crop='+[sw,sh,sx,sy].join(':')+':exact=1[strip'+n+']');
    graph.push('[base'+n+'][strip'+n+']overlay=x='+dx+':y='+dy+':format=yuv444:'+when+'[v'+(n+1)+']')
   }
   const l=Math.max(1,x),t=Math.max(1,y),dx=Math.min(w-1,r)-l,dy=Math.min(h-1,b)-t;
   if(dx>0&&dy>0){
    graph.push('[v'+current+']delogo=x='+l+':y='+t+':w='+dx+':h='+dy+':'+when+'[v'+(current+1)+']');
    current++
   }
   // Composite just the union when the outside rectangle contains gaps.
   if(pieces.length){
    const tiles=pieces.map((p,i)=>'[tile'+g+'_'+i+']').join('');
    graph.push('[v'+current+']split='+pieces.length+tiles);
    let base='original'+g;
    for(const [i,[l,t,r,b]] of pieces.entries()){
     graph.push('[tile'+g+'_'+i+']crop='+[r-l,b-t,l,t].join(':')+':exact=1[part'+g+'_'+i+']');
     current++;
     graph.push('['+base+'][part'+g+'_'+i+']overlay=x='+l+':y='+t+':format=yuv444[v'+current+']');
     base='v'+current
    }
   }
  }
  if(items.some(i=>i.white)){
   graph.push('[v'+current+']format=yuv420p[base420]');
   whiteGraph(items,w,h,duration,writeMask,graph)
  }else graph.push('[v'+current+']format=yuv420p[cleaned]');
  return graph.join(';')
 }
 return {apply,bounds,trace,groups,fill,check,videoGraph,whiteSize,whiteText,photoWhite,drawWhite,adjustInk}
})();
