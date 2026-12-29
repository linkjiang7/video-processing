// Shared preview and offline/Android renderer. Coordinates are fractions of
// the final canvas, so preview-only elements never enter an exported bitmap.
globalThis.YXStudio=(()=>{
 'use strict';
 const clean=v=>String(v??'').trim().replace(/\s+/gu,' ');
 const measure=s=>Array.from(clean(s)).length;
 const clamp=(v,a,b)=>Math.max(a,Math.min(b,v));
 const crop=()=>({x:.5,y:.5,zoom:1});
 function defaults(key){
  const d=new Date(),localDate=new Date(d.getTime()-d.getTimezoneOffset()*60000).toISOString().slice(0,10);
  const aspect=Math.max(screen.width,screen.height)/Math.max(1,Math.min(screen.width,screen.height));
  return key==='watermark'?{text:'',placement:'right',ink:'light',opacity:78,scale:4.2,tab:'text'}:
   {paper:'white',backdrop:'soft',size:'phone',caption:'',showDate:false,date:localDate,lock:true,
    aspect:clamp(aspect,1.25,2.4),crops:[]}
 }
 function validate(tool,n,o){
  if(tool==='watermark'){
   if(n!==1)throw Error('加水印一次处理 1 张图片');
   if(!clean(o.text)||measure(o.text)>48)throw Error('请输入 1 至 48 个字的水印');
   if(!['light','dark','cream'].includes(o.ink)||!['right','center','tiled'].includes(o.placement)||
      !(o.opacity>=5&&o.opacity<=100&&o.scale>=1.5&&o.scale<=10))throw Error('请检查水印样式、字号与透明度');
  }else{
   if(n<1||n>4)throw Error('拍立得壁纸支持 1 至 4 张图片');
   if(!['soft','mist','night'].includes(o.backdrop)||!['white','cream','black','film'].includes(o.paper)||
      !['phone','portrait','device','tablet'].includes(o.size)||!(o.aspect>=1.25&&o.aspect<=2.4))throw Error('请检查相纸、背景与画布尺寸');
   if(measure(o.caption)>24)throw Error('配字最多 24 个字');
   if(o.showDate&&(!/^\d{4}-\d\d-\d\d$/.test(o.date)||!Number.isFinite(Date.parse(o.date))||
      new Date(o.date).toISOString().slice(0,10)!==o.date||o.date.startsWith('0000')))throw Error('请选择有效的日期');
   if(!Array.isArray(o.crops)||o.crops.length!==n||!o.crops.every(c=>c&&c.x>=0&&c.x<=1&&c.y>=0&&c.y<=1&&c.zoom>=1&&c.zoom<=3))throw Error('请检查每张照片的裁切');
  }
 }
 function dimensions(tool,info,o){
  if(tool==='watermark')return [info.width,info.height];
  return o.size==='tablet'?[2048,2732]:[1440,o.size==='device'?Math.round(o.aspect*1440):o.size==='portrait'?2560:3120]
 }
 function slots(n,ratio,caption){
  const mid=caption? .54:.56,span=caption? .49:.54;
  const a=Math.min(.75,span*ratio/1.27),b=Math.min(.49,span*ratio/1.82),c=Math.min(.428,span*ratio/2.62),g=c*.662/ratio;
  return [[],[[.5,mid,a,-2.1]],[[.336,mid-.112,b,-7],[.664,mid+.112,b,5]],
   [[.308,mid-g*.86,c,-6],[.696,mid-g*.77,c,5],[.502,mid+g,c*1.09,-2]],
   [[.294,mid-g,c,-5],[.706,mid-g+.021,c,4],[.3,mid+g,c,3.5],[.702,mid+g+.017,c,-4]]][n]
 }
 const buffer=(w,h)=>new OffscreenCanvas(w,h);
 function type(ctx,txt,size,max,color,face='600 $px "Microsoft YaHei",sans-serif'){
  const font=n=>face.replace('$',String(n));
  ctx.font=font(size);
  const width=ctx.measureText(txt).width;
  if(width>max)ctx.font=font(size*max/width);
  ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillStyle=color;
  return ctx.measureText(txt).width
 }
 function watermark(ctx,im,o){
  const {width:w,height:h}=ctx.canvas;
  ctx.drawImage(im,0,0,w,h);
  const txt=clean(o.text);
  if(!txt)return;
  const short=Math.min(w,h),size=Math.max(1,short*o.scale/100),pad=short*.042,tiled=o.placement==='tiled';
  ctx.save();
  const color={dark:'#151920',light:'#ffffff',cream:'#ffe4ae'}[o.ink];
  const width=type(ctx,txt,size,Math.max(1,tiled?short*.58:w-2*pad),color);
  ctx.globalAlpha=o.opacity/100;ctx.shadowColor=o.ink==='dark'?'#ffffff75':'#00000075';
  ctx.shadowOffsetY=size*.04;ctx.shadowBlur=size*.09;
  if(tiled){
   const sx=Math.max(short*.37,width+size*2.1,w/56),sy=Math.max(short*.21,size*3.4,h/96);
   const nx=Math.ceil(w/sx/2)+1,ny=Math.ceil(h/sy/2)+1;
   for(let j=-ny;j<=ny;j++)for(let i=-nx;i<=nx;i++){
    ctx.save();ctx.translate(w/2+i*sx+(j%2?sx/2:0),h/2+j*sy);
    ctx.rotate(-Math.PI/7);ctx.fillText(txt,0,0);ctx.restore()
   }
  }else{
   const bound=ctx.measureText(txt),baseline=h-pad-Math.max(0,bound.actualBoundingBoxDescent||size/2);
   ctx.fillText(txt,o.placement==='right'?w-pad-width/2:w/2,baseline)
  }
  ctx.restore()
 }
 function ground(ctx,im,style){
  const {width:w,height:h}=ctx.canvas,dark=style==='night';
  const grad=ctx.createLinearGradient(0,0,w*.38,h);
  grad.addColorStop(0,dark?'#182137':'#f3eee9');grad.addColorStop(1,dark?'#080d19':'#ddd5cd');
  ctx.fillStyle=grad;ctx.fillRect(0,0,w,h);
  if(style==='soft')return;
  let colors=['88,105,157','35,55,96','115,66,87'];
  if(!dark){
   const thumb=buffer(6,6).getContext('2d',{willReadFrequently:true});
   thumb.fillStyle='#fff';thumb.fillRect(0,0,6,6);thumb.drawImage(im,0,0,6,6);
   const rgb=thumb.getImageData(0,0,6,6).data;
   colors=[7,22,26].map(i=>rgb.slice(4*i,4*i+3).join(','))
  }
  [[.1,.16],[1,.57],[.12,.96]].forEach(([x,y],i)=>{
   const halo=ctx.createRadialGradient(x*w,y*h,0,x*w,y*h,w*.91);
   halo.addColorStop(0,'rgba('+colors[i]+','+(dark? .38:.43)+')');
   halo.addColorStop(1,'rgba('+colors[i]+',0)');
   ctx.fillStyle=halo;ctx.fillRect(0,0,w,h)
  })
 }
 function card(ctx,im,slot,o,c){
  const {width:w,height:h}=ctx.canvas,[x,y,pct,angle]=slot,s=w*pct;
  const dark=['black','film'].includes(o.paper),film=o.paper==='film';
  ctx.save();ctx.translate(w*x,h*y);ctx.rotate(angle*Math.PI/180);ctx.translate(-s*.5,-s*.606);
  ctx.save();ctx.shadowColor=o.backdrop==='night'?'#0c091399':'#22170e50';ctx.shadowBlur=s*.076;ctx.shadowOffsetY=s*.034;
  ctx.fillStyle={white:'#fffefd',cream:'#f7ead0',black:'#222227',film:'#392921'}[o.paper];
  ctx.beginPath();
  if(ctx.roundRect)ctx.roundRect(0,0,s,s*1.212,s*.017);else ctx.rect(0,0,s,s*1.212);
  ctx.fill();ctx.restore();
  ctx.strokeStyle=dark?'#ffffff33':'#5b4b3b1a';ctx.lineWidth=s*.002;ctx.stroke();
  const pad=s*(film? .084:.064),edge=s-2*pad,side=Math.min(im.width,im.height)/c.zoom;
  ctx.drawImage(im,(im.width-side)*c.x,(im.height-side)*c.y,side,side,pad,pad,edge,edge);
  if(film){
   ctx.fillStyle='rgba(249,171,101,.09)';ctx.fillRect(pad,pad,edge,edge);
   ctx.fillStyle='#d2a66b';
   for(const row of [.023,.944])for(let i=0;i<12;i++)ctx.fillRect(s*(.062+i*.076),s*row,s*.04,s*.029)
  }
  ctx.strokeStyle='#2b201a1f';ctx.lineWidth=s*.003;ctx.strokeRect(pad,pad,edge,edge);
  if(o.showDate){
   const date=o.date.replaceAll('-','.');
   type(ctx,date,s*.056,s*.82,dark?'#f8cc8c':'#8c5131','bold $px Consolas,monospace');
   ctx.fillText(date,s*.5,s*1.075)
  }
  ctx.restore()
 }
 // Files are decoded sequentially and closed immediately, including on error.
 async function render(canvas,tool,n,o,read,progress=()=>{}){
  const {width:w,height:h}=canvas,ctx=canvas.getContext('2d');
  ctx.clearRect(0,0,w,h);ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='high';
  const txt=clean(o.caption),frames=slots(n,h/w,!!txt);
  for(let i=0;i<n;i++){
   const im=await read(i);
   try{
    if(tool==='watermark'){watermark(ctx,im,o);return}
    if(!i)ground(ctx,im,o.backdrop);
    card(ctx,im,frames[i],o,o.crops[i]||crop())
   }finally{im.close?.()}
   progress(.1+.76*(i+1)/n,'排版第 '+(i+1)+' 张照片')
  }
  if(txt){
   type(ctx,txt,w*.056,w*.82,o.backdrop==='night'?'#f9efe2':'#3c352e','normal $px KaiTi,STKaiti,cursive');
   ctx.fillText(txt,w*.5,h*.838)
  }
 }
 return {render,defaults,dimensions,validate,slots,crop,clamp,clean,measure}
})();
