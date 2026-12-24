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
 function videoGraph(items,w,h,duration,initial){
  check(items,12);
  if(Math.min(w,h)<4)fail('视频画面尺寸过小');
  const graph=['[0:V:0]'+initial+',format=yuv444p[v0]'];
  let current=0;
  for(const {bounds,pieces,spans} of videoGroups(items,w,h,duration)){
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
  graph.push('[v'+current+']format=yuv420p[cleaned]');
  return graph.join(';')
 }
 return {apply,bounds,trace,videoGraph}
})();
