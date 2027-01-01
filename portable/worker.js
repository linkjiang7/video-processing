/* All conversion runs in this worker; no media or filenames are sent to a server. */
'use strict';
let core=null, wasm=null, heif=null, scopeId=0, recent=[], activeLabel='', startPercent=0, spread=1, spanSeconds=0;
const pmsg=(progress,message)=>postMessage({id:scopeId,progress,message});
const imageExts=['jpg','jpeg','jfif','png','webp','gif','avif','bmp','heic','heif','tif','tiff'];
const videos=['mp4','m4v','mov','mkv','avi','webm','flv','3gp','ts','mts','m2ts','mpg','mpeg','wmv'];
const audios=['mp3','wav','m4a','aac','ogg','opus','flac','wma','aiff','aif','amr','mka','webm','weba','caf','ac3','ape'];
const extOf=f=>(f.name.split('.').pop()||'').toLowerCase();
const maxPixels=48e6;
const fileTypes={jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png',webp:'image/webp',bmp:'image/bmp',gif:'image/gif',tiff:'image/tiff',mp4:'video/mp4',mov:'video/quicktime',aac:'audio/aac',mp3:'audio/mpeg',m4a:'audio/mp4',wav:'audio/wav',flac:'audio/flac',ogg:'audio/ogg',opus:'audio/ogg'};
const result=(content,ext)=>({blob:content instanceof Blob?content:new Blob([content],{type:fileTypes[ext.toLowerCase()]}),ext});
const clamp=(x,a,b)=>Math.min(b,Math.max(a,Number(x)));
function dimensions(w,h){
 if(!(w>0&&h>0&&w*h<=maxPixels&&Math.max(w,h)<=32760))throw Error('图片尺寸超出离线版处理范围，请用 Windows 版处理')
}
function decodeBase64(data){
 if(typeof Uint8Array.fromBase64==='function')return Uint8Array.fromBase64(data);
 const out=new Uint8Array(Math.floor(data.length/4*3));
 let pos=0;
 for(let index=0;index<data.length;index+=65536){
  const piece=atob(data.slice(index,index+65536));
  for(let j=0;j<piece.length;j++)out[pos++]=piece.charCodeAt(j)
 }
 return out.subarray(0,pos)
}
let compiled=null;
async function newRuntime(){
 if(!compiled){
  if(!wasm)throw Error('请重新打开离线版');
  const binary=typeof wasm==='string'?decodeBase64(wasm):new Uint8Array(wasm);
  wasm=null;
  compiled=await WebAssembly.compile(binary)
 }
 return createFFmpegCore({instantiateWasm(imports,ready){
  const instance=new WebAssembly.Instance(compiled,imports);ready(instance,compiled);return instance.exports
 }})
}
async function moduleReady(){
 if(core)return;
 pmsg(0,'初始化本机转码引擎');
 core=await newRuntime();
 core.setLogger(({message})=>{recent.push(message);if(recent.length>20)recent.shift()});
 core.setProgress(({progress,time})=>{
  const done=spanSeconds>0&&Number.isFinite(time)?time/1e6/spanSeconds:progress;
  if(activeLabel)pmsg(startPercent+Math.max(0,Math.min(.99,done||0))*spread,activeLabel)
 });
 core.FS.mkdir('/inputs')
}
async function withFiles(files,task){
 await moduleReady();
 const blobs=files.map((f,i)=>({name:'in'+i+'.'+extOf(f).replace(/[^a-z0-9]/g,''),data:f}));
 core.FS.mount(core.FS.filesystems.WORKERFS,{blobs},'/inputs');
 const cwd='/work'+scopeId;
 core.FS.mkdir(cwd);core.FS.chdir(cwd);
 try{return await task(blobs.map(x=>'/inputs/'+x.name))}
 finally{
  core.FS.chdir('/');
  for(const entry of core.FS.readdir(cwd))if(entry!=='.'&&entry!=='..')try{core.FS.unlink(cwd+'/'+entry)}catch{}
  try{core.FS.rmdir(cwd)}catch{}
  core.FS.unmount('/inputs');
  core.reset();core=null;activeLabel=''
 }
}
const read=file=>core.FS.readFile(file);
const safe=['-protocol_whitelist','file,pipe'];
const clean=['-map_metadata','-1','-map_chapters','-1','-sn','-dn'];
const inp=(path,start=0,duration=0)=>[...(start>0?['-ss',start.toFixed(6)]:[]),...(duration?['-t',duration.toFixed(6)]:[]),...safe,'-i',path];
async function probe(file){
 const scanner=await newRuntime();
 scanner.FS.mkdir('/input');
 scanner.FS.mount(scanner.FS.filesystems.WORKERFS,{blobs:[{name:'media',data:file}]},'/input');
 scanner.ffprobe('-v','error',...safe,'-show_streams','-show_format','-of','json','-o','probe.json','/input/media');
 if(!scanner.FS.analyzePath('probe.json').exists)throw Error('无法解码此媒体文件');
 const data=JSON.parse(scanner.FS.readFile('probe.json',{encoding:'utf8'}));
 const v=data.streams?.find(x=>x.codec_type==='video'&&!x.disposition?.attached_pic);
 const a=data.streams?.find(x=>x.codec_type==='audio');
 const duration=Number((v||a)?.duration||data.format?.duration);
 if(!(duration>0)||!Number.isFinite(duration)||!v&&!a)throw Error('没有检测到完整的音视频轨道');
 const rot=Number(v?.side_data_list?.find(s=>s.rotation)?.rotation||v?.tags?.rotate||0);
 const turn=Math.abs(rot)%180===90;
 const [n,d]=(v?.avg_frame_rate||'0/1').split('/').map(Number);
 return {kind:v?'video':'audio',duration,hasAudio:!!a,acodec:a?.codec_name||'',channels:a?.channels||0,
  ...(v?{width:turn?v.height:v.width,height:turn?v.width:v.height,fps:n>0&&d>0?n/d:30,vcodec:v.codec_name,videoFrames:+v.nb_frames||0,hdr:['smpte2084','arib-std-b67'].includes(v.color_transfer)}:{})}
}
function ff(args,label='正在处理',seconds=0,from=.02,to=.97){
 activeLabel=label;spanSeconds=seconds;startPercent=from;spread=to-from;pmsg(from,label);recent=[];core.reset();
 let code=core.exec('-hide_banner','-loglevel','error','-threads','1',...args.map(String));
 if(code!==0){
  if(recent.some(x=>/out of memory|allocat|memory access/i.test(x)))throw Error('设备内存不足，请选择更短的片段或使用 Windows 版');
  throw Error('转码失败，请更换素材或降低分辨率。'+recent.filter(x=>x.trim()).slice(-2).join(' ').slice(0,150))
 }
 activeLabel='';pmsg(to,label)
}
const pixels=(width,height)=>{dimensions(width,height);return new OffscreenCanvas(width,height)};
// Older WebViews ignore the PNG eXIf orientation while newer ones apply it.
// Remove only that chunk before decoding, then transform the raw pixels once.
function pngOrientation(header){
 if(header.length<33)return null;
 const view=new DataView(header.buffer,header.byteOffset,header.byteLength);
 if(view.getUint32(0)!==0x89504e47||view.getUint32(4)!==0x0d0a1a0a)return null;
 for(let pos=8;pos+12<=header.length;){
  const size=view.getUint32(pos),end=pos+size+12;
  if(end>header.length)break;
  if(view.getUint32(pos+4)===0x65584966){
   const {orientation}=metaScan(header.subarray(pos+8,end-4));
   return orientation>=2&&orientation<=8?{pos,end,orientation}:null
  }
  pos=end
 }
 return null
}
async function decodePng(file,tag){
 const {pos,end,orientation:o}=tag;
 const raw=new Blob([file.slice(0,pos),file.slice(end)],{type:'image/png'});
 const im=await createImageBitmap(raw);
 try{
  const w=im.width,h=im.height;
  const canvas=pixels(o>=5?h:w,o>=5?w:h),ctx=canvas.getContext('2d');
  const transforms={
   2:[-1,0,0,1,w,0],3:[-1,0,0,-1,w,h],4:[1,0,0,-1,0,h],
   5:[0,1,1,0,0,0],6:[0,1,-1,0,h,0],7:[0,-1,-1,0,h,w],8:[0,-1,1,0,0,w]
  };
  ctx.setTransform(...transforms[o]);
  ctx.drawImage(im,0,0);
  return canvas.transferToImageBitmap()
 }finally{im.close()}
}
async function decode(file,header){
 if(header||extOf(file)==='png'||file.type==='image/png'){
  const tag=pngOrientation(header||new Uint8Array(await file.slice(0,1024*1024).arrayBuffer()));
  if(tag)return decodePng(file,tag)
 }
 try{return await createImageBitmap(file,{imageOrientation:'from-image'})}catch{}
 if(['heic','heif','avif'].includes(extOf(file))){
  if(!heif)heif=await libheif();
  const decoder=new heif.HeifDecoder(),frames=decoder.decode(new Uint8Array(await file.arrayBuffer()));
  if(!frames?.length)throw Error('未找到可用的 HEIC 图片');
  try{
   const image=frames[0],w=image.get_width(),h=image.get_height(),canvas=pixels(w,h);
   const ctx=canvas.getContext('2d'),buf=ctx.createImageData(w,h);
   await new Promise((resolve,reject)=>image.display(buf,x=>x?resolve():reject(Error('HEIC 解码失败'))));
   ctx.putImageData(buf,0,0);return canvas.transferToImageBitmap()
  }finally{for(const img of frames)img.free?.()}
 }
 if(['tiff','tif','bmp'].includes(extOf(file))){
  return withFiles([file],async([p])=>{
   ff([...inp(p),'-frames:v','1','out.png'],'读取图片');
   return createImageBitmap(new Blob([read('out.png')],{type:'image/png'}))
  })
 }
 throw Error('浏览器无法解码此图片，请用 Windows 版转换')
}
function metaScan(buf){
 const view=new DataView(buf.buffer,buf.byteOffset,buf.byteLength);
 for(let i=0;i<buf.length-8;i++){
  if(!((buf[i]===73&&buf[i+1]===73&&buf[i+2]===42&&buf[i+3]===0)||(buf[i]===77&&buf[i+1]===77&&buf[i+2]===0&&buf[i+3]===42)))continue;
  try{
   const le=buf[i]===73,pos=i+view.getUint32(i+4,le),count=view.getUint16(pos,le);
   if(count>2000||pos<0||pos+count*12+2>buf.length)continue;
   let gps=false,orientation=1;
   for(let idx=0;idx<count;idx++){
    const start=pos+2+idx*12,t=view.getUint16(start,le);
    if(t===0x8825)gps=true;
    if(t===0x0112)orientation=view.getUint16(start+8,le)
   }
   return {exif:true,gps,orientation}
  }catch{}
 }
 return {exif:false,gps:false,orientation:1}
}
function strippedJPEG(src){
 if(src[0]!==255||src[1]!==216)return null;
 const slices=[src.subarray(0,2)];let i=2;
 while(i+1<src.length){
  if(src[i]!==255)return null;
  const mark=src[i+1];
  if(mark===255){i++;continue}
  if(mark===217){slices.push(src.subarray(i,i+2));return new Blob(slices,{type:'image/jpeg'})}
  const n=(src[i+2]<<8)|src[i+3];
  if(n<2||i+2+n>src.length)return null;
  if(!(mark>=224&&mark<=239||mark===254))slices.push(src.subarray(i,i+2+n));
  i+=n+2;
  if(mark===218){
   const start=i;
   while(i<src.length-1){
    if(src[i]!==255){i++;continue}
    if(src[i+1]===0||src[i+1]>=208&&src[i+1]<=215){i+=2;continue}
    break
   }
   slices.push(src.subarray(start,i))
  }
 }
 return null
}
async function examine(file){
 const ext=extOf(file);
 if(!file.size)throw Error('文件为空');
 if(imageExts.includes(ext)||file.type?.startsWith('image/')){
  const header=new Uint8Array(await file.slice(0,1024*1024).arrayBuffer());
  const im=await decode(file,header);
  try{
   const {width,height}=im;dimensions(width,height);
   const meta=metaScan(header);
   const scale=Math.min(1,1100/Math.max(width,height));
   const c=pixels(Math.max(1,Math.round(width*scale)),Math.max(1,Math.round(height*scale)));
   c.getContext('2d').drawImage(im,0,0,c.width,c.height);
   const preview=await c.convertToBlob({type:'image/webp',quality:.9});
   return {kind:'image',width,height,frames:ext==='gif'?2:1,preview,...meta}
  }finally{im.close()}
 }
 if(!videos.includes(ext)&&!audios.includes(ext)&&! /^(video|audio)\//.test(file.type))throw Error('不支持此文件格式');
 return withFiles([file],async([p])=>{
  const meta=await probe(file);
  if(meta.kind==='video'&&(meta.width*meta.height>12000000||Math.max(meta.width,meta.height)>5000))throw Error('视频分辨率过高，请使用 Windows 版');
  if(meta.kind==='video'){
   try{ff([...inp(p),'-an','-frames:v','1','-vf','scale=640:640:force_original_aspect_ratio=decrease','thumb.png'],'生成预览');meta.preview=new Blob([read('thumb.png')],{type:'image/png'})}catch{}
  }
  return meta
 })
}
function draw(canvas,bitmap,bg='#ffffff',flat=false){
 const ctx=canvas.getContext('2d');
 ctx.imageSmoothingEnabled=true;ctx.imageSmoothingQuality='high';
 if(flat){ctx.fillStyle=bg;ctx.fillRect(0,0,canvas.width,canvas.height)}
 ctx.drawImage(bitmap,0,0,canvas.width,canvas.height)
}
async function encode(canvas,ext,q){
 if(['jpg','webp','png'].includes(ext)){
  const blob=await canvas.convertToBlob({type:fileTypes[ext],quality:q/100});
  if(blob.type!==fileTypes[ext])throw Error('浏览器不支持此编码，请切换为 JPG 或 PNG');
  return blob
 }
 const png=await canvas.convertToBlob({type:'image/png'});
 return withFiles([new File([png],'img.png')],async([p])=>{
  ff([...inp(p),'-frames:v','1',...clean,'out.'+ext],'转换图片');
  return new Blob([read('out.'+ext)],{type:fileTypes[ext]})
 })
}
async function imageJob(tool,items,o,neural,preview=false){
 const {file,info}=items[0];
 if(tool==='wallpaper'||tool==='watermark'){
  YXStudio.validate(tool,items.length,o);
  pmsg(.04,'准备画布');
  const canvas=pixels(...YXStudio.dimensions(tool,info,o));
  await YXStudio.render(canvas,tool,items.length,o,i=>decode(items[i].file),pmsg);
  pmsg(.9,'保存高清 PNG');
  return [result(await encode(canvas,'png',100),'png')]
 }
 if(tool==='stitch'){
  const v=o.direction!=='h',gap=+o.gap||0;
  const sizes=items.map(({info:f})=>v?[f.width,f.height]:[f.height,f.width]);
  const small=+o.edge||Math.min(...sizes.map(x=>x[0]));
  const dims=sizes.map(([a,b])=>Math.max(1,Math.round(b*small/a)));
  const long=dims.reduce((sum,n)=>sum+n,0)+gap*(items.length-1);
  const canvas=pixels(v?small:long,v?long:small),ctx=canvas.getContext('2d');
  if(o.bg!=='transparent'){ctx.fillStyle=o.bg;ctx.fillRect(0,0,canvas.width,canvas.height)}
  let pos=0;
  for(let i=0;i<items.length;i++){
   const img=await decode(items[i].file);
   ctx.drawImage(img,v?0:pos,v?pos:0,v?small:dims[i],v?dims[i]:small);img.close();
   pos+=dims[i]+gap;pmsg((i+1)/items.length*.9,'拼接图片')
  }
  return [result(await encode(canvas,o.format,95),o.format)]
 }
 if(tool==='repairImage'){
  const ext=o.format||'png';
  if(!['png','jpg','webp'].includes(ext))throw Error('请选择 PNG、JPG 或 WebP');
  if(o.aiRepair&&ext==='png'){
   const cached=YXNeural.cache(info.id,o.regions);
   if(cached){
    if(!preview)YXNeural.clear();
    return [result(cached,'png')]
   }
  }
  if(o.aiRepair&&info.width*info.height>24000000)throw Error('请先将原图缩至 2400 万像素内，或用 Windows 版处理');
  pmsg(.08,'读取原图');
  const im=await decode(file);
  const c=pixels(im.width,im.height);
  try{
   const ctx=c.getContext('2d',{willReadFrequently:true});
   ctx.drawImage(im,0,0);
   im.close();
   pmsg(.26,'修补选区');
   if(o.aiRepair)await YXNeural.photo(ctx,o.regions,neural);
   else YXRepair.apply(ctx,o.regions);
   if(ext==='jpg'){
    ctx.globalCompositeOperation='destination-over';ctx.fillStyle='#fff';ctx.fillRect(0,0,c.width,c.height)
   }
   pmsg(.85,'保存修补图片');
   const blob=await encode(c,ext,97);
   if(preview)YXNeural.cache(info.id,o.regions,blob);
   else YXNeural.clear();
   return [result(blob,ext)]
  }finally{im.close();c.width=c.height=1}
 }
 const privacy=tool==='privacy';
 let ext=privacy?(['jpg','jpeg','jfif'].includes(info.ext)?'jpg':'png'):o.format;
 if(privacy&&ext==='jpg'&&info.orientation===1){
  const stripped=strippedJPEG(new Uint8Array(await file.arrayBuffer()));
  if(stripped)return [result(stripped,'jpg')]
 }
 const im=await decode(file);
 try{
  let factor=o.edge?Math.min(1,o.edge/Math.max(im.width,im.height)):1;
  const wanted=tool==='shrink'?Math.floor((+o.target||0)*1024):0;
  for(let round=0;round<=10;round++){
   const w=Math.max(1,Math.round(im.width*factor)),h=Math.max(1,Math.round(im.height*factor)),canvas=pixels(w,h);
   draw(canvas,im,o.bg||'#ffffff',ext==='jpg'||ext==='bmp');
   const quality=privacy?97:(+o.quality||93);
   if(!wanted)return [result(await encode(canvas,ext,quality),ext)];
   let low=15,high=quality,best=null,last=null;
   while(low<=high){
    const q=Math.floor((low+high)/2);last=await encode(canvas,ext,q);
    if(last.size<=wanted){best=last;low=q+1}else high=q-1
   }
   if(best)return [result(best,ext)];
   if(w<3||h<3)break;
   factor*=clamp(Math.sqrt(wanted/last.size)*.9,.14,.84);
   canvas.width=canvas.height=1;pmsg(.2+.068*round,'匹配目标大小')
  }
  throw Error('目标大小过小，请调大再试')
 }finally{im.close()}
}

const videoMap=['-map','0:V:0'],audioMap=['-map','0:a:0'],aac=['-c:a','aac','-b:a','144k','-ar','48000','-ac','2'];
function encodeVideo(crf=20,preset='veryfast'){
 return ['-c:v','libx264','-threads:v','1','-preset',preset,'-pix_fmt','yuv420p',...(crf?['-crf',crf]:[])]
}
function videoFX(info,edge,pre=[],post=[]){
 const filters=[...pre];
 filters.push("scale=w='min(iw,"+edge+")':h='min(ih,"+edge+")':force_original_aspect_ratio=decrease:force_divisible_by=2");
 if(info.hdr)filters.push('zscale=t=linear:npl=100','format=gbrpf32le','zscale=p=bt709','tonemap=tonemap=hable:desat=0','zscale=t=bt709:m=bt709:r=tv','format=yuv420p');
 filters.push(...post);
 return filters.join(',')
}
function checkSpan(info,o,cap=Infinity){
 const s=clamp(+o.start||0,0,info.duration),e=clamp(o.end??info.duration,s,info.duration);
 if(e-s<.04)throw Error('请选择一段有效的时间范围');
 if(e-s>cap+.005)throw Error('请将片段缩短到 '+cap+' 秒以内');
 return [s,e-s]
}
function reverseVideo(p,info,hasSound){
 const rate=clamp(info.fps,1,90),length=info.duration,frames=Math.max(1,Math.round(length*rate));
 const area=Math.min(1920*1080,info.width*info.height);
 const step=Math.max(5,Math.min(Math.floor(15*rate),Math.floor(85*1024*1024/(area*2))));
 const count=Math.ceil(frames/step),parts=[];
 const filters=videoFX(info,1920,[],['reverse','setpts=PTS-STARTPTS']);
 for(let i=0;i<count;i++){
  const s=i*step/rate,e=i===count-1?length:(i+1)*step/rate;
  const name=count===1?'out.mp4':'r'+i+'.mkv';
  const aud=hasSound?[...audioMap,'-af','areverse,asetpts=PTS-STARTPTS',...(count===1?aac:['-c:a','pcm_s16le'])]:['-an'];
  ff([...inp(p,s,e-s),...videoMap,...aud,...clean,'-vf',filters,...encodeVideo(21,'ultrafast'),name],
      '倒放片段 '+(i+1)+' / '+count,e-s,i/count*.89,(i+1)/count*.89);
  parts.push("file '"+name+"'\nduration "+(e-s).toFixed(7)+"\n")
 }
 if(count>1){
  core.FS.writeFile('order.txt',parts.reverse().join(''));
  ff(['-f','concat','-safe','1','-i','order.txt',...videoMap,'-c:v','copy',...(hasSound?[...audioMap,...aac]:['-an']),...clean,'out.mp4'],
     '合并倒放片段',length,.89,.985)
 }
 return [result(read('out.mp4'),'mp4')]
}
// The local model sees only one region at a time. Decode bounded batches
// of cropped pixels, then overlay the original-resolution alpha tiles on a
// single common frame clock. No full uncompressed video lives in JavaScript.
async function neuralMovie(path,item,options,source,preview){
 const {info}=item;
 const scale=Math.min(1,1920/Math.max(info.width,info.height));
 const W=Math.max(2,Math.floor(info.width*scale/2)*2),H=Math.max(2,Math.floor(info.height*scale/2)*2);
 const fps=clamp(info.fps||30,1,60),rate=fps.toFixed(7);
 const base=['scale='+W+':'+H];
 if(info.hdr)base.push('zscale=t=linear:npl=100','format=gbrpf32le','zscale=p=bt709','tonemap=tonemap=hable:desat=0','zscale=t=bt709:m=bt709:r=tv');
 base.push('setpts=PTS-STARTPTS','fps=fps='+rate+':start_time=0:round=near');
 const {list,total}=YXNeural.sequence(options.regions,W,H,info.duration,fps);
 const decode=(frame,end,filter,from,to)=>{
  const count=end-frame,fx=[...base,'trim=start_frame='+frame+':end_frame='+end,'setpts=PTS-STARTPTS',...filter];
  ff([...inp(path),...videoMap,'-an',...clean,'-vf',fx.join(','),'-frames:v',count,'-vsync','0',
      '-pix_fmt','rgba','-threads:v','1','-f','rawvideo','frames.rgba'],'读取修补画面',0,from,to);
  const result=read('frames.rgba');
  core.FS.unlink('frames.rgba');
  return result
 };
 if(preview){
  const time=clamp(options.time||0,0,info.duration);
  const f=Math.min(Math.max(0,Math.round(info.duration*fps)-1),Math.floor((time+.000001)*fps));
  const bytes=decode(f,f+1,[],.01,.10);
  if(bytes.length!==W*H*4)throw Error('无法读取当前帧，请稍微往前移动');
  const im=pixels(W,H),ctx=im.getContext('2d',{willReadFrequently:true});
  try{
   ctx.putImageData(new ImageData(new Uint8ClampedArray(bytes.buffer,bytes.byteOffset,bytes.length),W,H),0,0);
   const visible=options.regions.filter(z=>(z.start??0)<=time+.000001&&time+.000001<(z.end??info.duration));
   if(visible.length)await YXNeural.photo(ctx,visible,source);
   return [result(await im.convertToBlob({type:'image/png'}),'png')]
  }finally{im.width=im.height=1}
 }
 const blobs=[],streams=[],graph=['[0:V:0]'+base.join(',')+',format=yuv444p[base0]'];
 let done=0;
 const position=()=>.04+.76*done/total;
 for(const group of list){
  const {a,b,width,height,x,y}=group;
  const plan=YXNeural.prepare(group.p);
  const stride=plan.w*plan.h*4;
  const size=Math.max(1,Math.floor(16*1024*1024/stride));
  const parts=[];
  for(let start=a;start<b;start+=size){
   const end=Math.min(b,start+size);
   const raw=decode(start,end,['crop='+[plan.w,plan.h,plan.x,plan.y].join(':')+':exact=1'],position(),position());
   if(raw.length%stride)throw Error('选区画面不完整，请调整位置');
   const count=raw.length/stride;
   if(count!==end-start&&!(count===end-start-1&&end>=Math.round(info.duration*fps)))
    throw Error('视频帧数与时长不一致，请先转成标准 MP4');
   for(let i=0;i<count;i++){
    const data=raw.subarray(i*stride,(i+1)*stride);
    const announce=()=>pmsg(position(),'本机 AI 修补 · '+(done+1)+' / '+total+' 帧');
    if(done%5===0)announce();
    parts.push(await YXNeural.tile(plan,data,start+i,fps,source,announce));
    done++
   }
  }
  if(!parts.length)continue;
  const n=blobs.length,name='patch'+n+'.rgba';
  blobs.push({name,data:new Blob(parts)});
  streams.push('-f','rawvideo','-pixel_format','rgba','-video_size',width+'x'+height,'-framerate',rate,
               ...safe,'-i','/overlays/'+name);
  graph.push('['+(n+1)+':v]setpts=PTS-STARTPTS+'+a+'[patch'+n+']');
  // Chained overlays in the bundled FFmpeg can advance their n counters
  // independently. Use the common presentation clock for both boundaries.
  const when="gte(t+0.000001,"+(a/fps).toFixed(9)+")*lt(t+0.000001,"+((a+parts.length)/fps).toFixed(9)+")";
  graph.push('[base'+n+'][patch'+n+']overlay=x='+x+':y='+y+
    ":format=yuv444:enable='"+when+"'[base"+(n+1)+']')
 }
 if(!blobs.length)throw Error('选区内没有可修补的帧');
 const audio=info.hasAudio&&options.sound!==false?[...audioMap,...aac]:['-an'];
 core.FS.mkdir('/overlays');
 core.FS.mount(core.FS.filesystems.WORKERFS,{blobs},'/overlays');
 try{
  ff([...inp(path),...streams,...clean,'-filter_complex_threads','1','-filter_complex',graph.join(';'),
      '-map','[base'+blobs.length+']',...audio,...encodeVideo(16,'veryfast'),
      '-movflags','+faststart','out.mp4'],'合成修补视频',info.duration,.81,.98);
  return [result(read('out.mp4'),'mp4')]
 }finally{core.FS.unmount('/overlays')}
}
async function mediaJob(tool,item,o,neural,preview=false){
 const {file,info}=item;
 return withFiles([file],async([p])=>{
  const hasSound=info.hasAudio&&o.sound!==false,audio=hasSound?[...audioMap,...aac]:['-an'];
  if(['audio','extract','trim'].includes(tool)){
   if(!info.hasAudio)throw Error('此文件没有可用音轨');
   const [s,span]=tool==='trim'?checkSpan(info,o):[0,info.duration];
   const ext=o.format||'mp3',enc={mp3:'libmp3lame',wav:'pcm_s16le',m4a:'aac',aac:'aac',flac:'flac',ogg:'libvorbis',opus:'libopus'}[ext];
   if(!enc)throw Error('请选择音频格式');
   const a=['-c:a',enc];
   if(!['wav','flac'].includes(ext)){
    if(info.channels>2)a.push('-ac','2');
    if(ext==='ogg')a.push('-q:a',clamp(Math.round(o.bitrate/32-1),1,9));
    else a.push('-b:a',o.bitrate+'k');
    a.push('-ar',ext==='opus'?48000:44100)
   }
   if(tool==='trim'&&o.fade>0){
    const fade=Math.min(o.fade,span/2);
    a.push('-af','afade=t=in:st=0:d='+fade+',afade=t=out:st='+(span-fade)+':d='+fade)
   }
   ff([...inp(p,s,span),...audioMap,'-vn',...clean,...a,'out.'+ext],tool==='trim'?'裁剪音频':'导出音频',span);
   return [result(read('out.'+ext),ext)]
  }
  if(tool==='live'){
   const [s,span]=checkSpan(info,o,3);
   const filters=videoFX(info,Math.min(+o.edge||1920,1920),[],['setpts=PTS-STARTPTS','fps=30:start_time=0','setsar=1']);
   ff([...inp(p,s,span),...videoMap,...audio,...clean,'-vf',filters,...encodeVideo(17,'veryfast'),'-video_track_timescale',600,'-movie_timescale',600,'-f','mov','motion.mov'],'生成实况视频',span,.01,.74);
   const clip=read('motion.mov');
   const movieInfo=await probe(new Blob([clip]));
   const frame=clamp(Math.floor((o.cover-s)*30+.500001),0,Math.max(0,movieInfo.videoFrames-1));
   pmsg(.76,'提取封面');
   const still=await newRuntime();
   still.FS.writeFile('clip.mov',clip);
   const status=still.exec('-v','error','-threads','1','-ss',Math.max(0,frame/30-.0001).toFixed(6),'-i','clip.mov','-an','-map_metadata','-1','-frames:v','1','-pix_fmt','rgba','-f','rawvideo','frame.raw');
   if(status!==0)throw Error('无法提取封面，请重新选择时间');
   pmsg(.97,'标记实况照片');
   const rgba=still.FS.readFile('frame.raw'),c=pixels(movieInfo.width,movieInfo.height);
   if(rgba.length!==c.width*c.height*4)throw Error('封面缺失，请选择片段内其他时间');
   c.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(rgba.buffer),c.width,c.height),0,0);
   const blob=await c.convertToBlob({type:'image/jpeg',quality:.96});
   const [jpg,mov]=makePair(new Uint8Array(await blob.arrayBuffer()),clip,frame);
   pmsg(.98,'写入配对标记');
   return [result(jpg,'JPG'),result(mov,'MOV')]
  }
  if(tool==='gif'){
   const [s,span]=checkSpan(info,o,60);
   const fx=videoFX(info,+o.edge,['fps='+o.fps]);
   if(span*o.fps*o.edge**2>780e6)throw Error('动图太大，请缩短时间、降低帧率或缩小尺寸');
   ff([...inp(p,s,span),'-an',...videoMap,...clean,'-vf',fx+',palettegen=max_colors='+o.colors+':stats_mode=diff','-frames:v','1','colors.png'],'分析 GIF 色彩',span,.02,.38);
   ff([...inp(p,s,span),'-i','colors.png','-an',...clean,'-filter_complex','[0:V:0]'+fx+'[x];[x][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle[g]','-map','[g]','-loop',o.loop?0:-1,'out.gif'],'生成 GIF',span,.38,.98);
   return [result(read('out.gif'),'gif')]
  }
  if(tool==='repairVideo'){
   if(o.aiRepair)return neuralMovie(p,item,o,neural,preview);
   const scale=Math.min(1,1920/Math.max(info.width,info.height));
   const w=Math.max(2,Math.floor(info.width*scale/2)*2),h=Math.max(2,Math.floor(info.height*scale/2)*2);
   const filters=['scale='+w+':'+h];
   if(info.hdr)filters.push('zscale=t=linear:npl=100','format=gbrpf32le','zscale=p=bt709','tonemap=tonemap=hable:desat=0','zscale=t=bt709:m=bt709:r=tv');
   const graph=YXRepair.videoGraph(o.regions,w,h,info.duration,filters.join(','),(name,bytes)=>core.FS.writeFile(name,bytes));
   ff([...inp(p),...clean,'-filter_complex_threads','1','-filter_complex',graph,'-map','[cleaned]',
       ...audio,...encodeVideo(18,'veryfast'),'-movflags','+faststart','out.mp4'],'按时间段修补视频',info.duration);
   return [result(read('out.mp4'),'mp4')]
  }
  if(tool==='reverse')return reverseVideo(p,info,hasSound);
  const pre=[],post=[],af=[];
  let span=info.duration,edge=1920,crf=19;
  if(tool==='rotate'){
   if(o.mirror!=='none')pre.push(o.mirror==='h'?'hflip':'vflip');
   pre.push(...({'90':['transpose=clock'],'180':['hflip','vflip'],'270':['transpose=cclock'],'0':[]}[o.angle]))
  }
  if(tool==='speed'){
   let speed=+o.speed;span/=speed;
   pre.push('settb=AVTB','setpts=(PTS-STARTPTS)/'+speed);
   post.push('fps='+clamp(info.fps,1,60));
   while(speed>2){speed/=2;af.push('atempo=2')}
   while(speed<.5){speed*=2;af.push('atempo=.5')}
   af.push('atempo='+speed)
  }
  if(af.length&&hasSound)audio.push('-af',af.join(','));
  if(tool==='videozip'){crf=+o.crf;edge=Math.min(+o.edge||1920,1920)}
  const args=[...inp(p),...videoMap,...clean,'-vf',videoFX(info,edge,pre,post)];
  if(tool==='videozip'&&o.target>0){
   const total=+o.target*1024*1024*8/span/1000;
   const ab=hasSound?clamp(Math.floor(total*.18),48,128):0;
   const vb=Math.floor(total*.94-ab-6);
   if(vb<65)throw Error('目标大小过小，请调高 MB 数');
   const common=[...args,...encodeVideo(0,'veryfast'),'-b:v',vb+'k','-passlogfile','rate'];
   ff([...common,'-pass','1','-an','-f','null','null'],'分析画面',span,.02,.4);
   ff([...common,'-pass','2',...(hasSound?[...audioMap,'-c:a','aac','-b:a',ab+'k','-ac','2']:['-an']),'out.mp4'],'压缩到目标体积',span,.40,.98)
  }else ff([...args,...encodeVideo(crf,'veryfast'),...audio,'out.mp4'],tool==='rotate'?'旋转画面':tool==='speed'?'调整速度':'压缩视频',span);
  return [result(read('out.mp4'),'mp4')]
 })
}
onmessage=async ({data})=>{
 const {id,op,items,tool,options}=data;
 if(op==='ai-reply'){YXNeural.nativeResult(data);return}
 if(op==='forgetAI'){YXNeural.clear();return}
 scopeId=id;
 try{
  if(data.binary)wasm=data.binary;
  if(op==='init'){postMessage({id,answer:{image:imageExts,audio:audios,video:videos}});return}
  if(op==='photo-white'){
   const im=await decode(data.file);
   try{postMessage({id,answer:YXRepair.photoWhite(im,data.region)})}finally{im.close()}
   return
  }
  if(op==='frame'){
   const answer=await withFiles([data.file],async([p])=>{
    ff([...inp(p,Math.max(0,Number(data.time)||0)),'-map','0:V:0','-frames:v','1','-an','-vf','scale=960:960:force_original_aspect_ratio=decrease','frame.png'],'提取预览帧');
    return new Blob([read('frame.png')],{type:'image/png'})
   });
   postMessage({id,answer});return
  }
  if(op==='inspect'){postMessage({id,answer:await examine(data.file)});return}
  if(options?.aiRepair&&!['repairImage','repairVideo'].includes(tool))throw Error('这个工具暂不支持本机 AI');
  const answer=items[0].info.kind==='image'?await imageJob(tool,items,options,data.neural,op==='ai-preview'):await mediaJob(tool,items[0],options,data.neural,op==='ai-preview');
  if(!answer.length||answer.some(x=>!x.blob.size))throw Error('没有生成有效输出，请调整参数再试');
  postMessage({id,answer})
 }catch(e){
  const msg=String(e?.message||e);console.warn(msg.slice(0,180));
  postMessage({id,error:/memory|bounds|allocation|out of/i.test(msg)?'内存不足，请缩小尺寸或使用 Windows 版':msg.slice(0,260)})
 }
};
