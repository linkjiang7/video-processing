'use strict';
// Some touch WebViews update range controls on first contact, before they
// distinguish a tap from a page scroll. Restore the original value on a pan.
(()=>{
 let gesture=null;
 function restore(g){
  if(!g.input.isConnected||g.input.value===g.value)return;
  g.input.value=g.value;
  g.input.dispatchEvent(new Event('input',{bubbles:true}));
 }
 function direction(g,t){
  const dx=Math.abs(t.clientX-g.x),dy=Math.abs(t.clientY-g.y);
  if(!g.axis&&Math.max(dx,dy)>=7)g.axis=dy>dx?'vertical':'horizontal';
 }
 const listen=(type,fn)=>document.addEventListener(type,fn,{capture:true,passive:true});
 listen('touchstart',e=>{
  const input=e.target;
  if(gesture)restore(gesture);
  gesture=null;
  if(e.touches.length!==1||!input.matches?.('input[type=range]'))return;
  const t=e.touches[0];
  gesture={input,value:input.value,x:t.clientX,y:t.clientY,axis:''};
 });
 listen('touchmove',e=>{
  if(gesture&&e.touches.length===1)direction(gesture,e.touches[0]);
 });
 function end(e){
  const g=gesture;
  if(!g)return;
  gesture=null;
  if(e.changedTouches.length)direction(g,e.changedTouches[0]);
  if(e.type==='touchcancel'||g.axis==='vertical'){
   restore(g);
   requestAnimationFrame(()=>{if(!gesture)restore(g)});
  }
 }
 listen('touchend',end);
 listen('touchcancel',end);
})();
window.YXLocal=(()=>{
 const source=new Map(),output=new Map(),jobs=Object.create(null),schedule=[];
 const workerText=document.getElementById('worker-code').textContent;
 const workerUrl=URL.createObjectURL(new Blob([workerText],{type:'text/javascript'}));
 const engine=document.getElementById('core-bytes').textContent;
 document.getElementById('worker-code').remove();document.getElementById('core-bytes').remove();
 const android=!!window.YingXiaSave;
 let worker=null,sequence=0,handling=false,active=null;
 const uid=()=>Array.from(crypto.getRandomValues(new Uint8Array(12)),v=>v.toString(16).padStart(2,'0')).join('');
 const categories={
  image:['jpg','jpeg','png','jfif','webp','gif','avif','bmp','heic','heif','tif','tiff'],
  video:['mp4','m4v','mov','mkv','avi','webm','flv','3gp','ts','mts','m2ts','mpg','mpeg','wmv'],
  audio:['mp3','wav','m4a','aac','ogg','opus','flac','wma','aiff','aif','amr','mka','webm','weba','caf','ac3','ape']
 };
 const names={wallpaper:'拍立得壁纸',watermark:'图片加水印',live:'实况',convert:'图片转换',shrink:'图片压缩',privacy:'清除EXIF',repairImage:'图片去水印',repairVideo:'视频去水印',stitch:'长图拼接',reverse:'视频倒放',gif:'动图',extract:'提取音频',rotate:'镜像旋转',speed:'变速',videozip:'视频压缩',audio:'音频转换',trim:'音频裁剪'};
 const quiet=()=>new Promise(r=>setTimeout(r,0));
 const busy=j=>j.status==='queued'||j.status==='running';
 function terminate(){if(worker)worker.terminate();worker=null}
 function runOne(data,progress,job){
  return new Promise((resolve,reject)=>{
   const id=++sequence;
   if(!worker){
    worker=new Worker(workerUrl);data.binary=engine
   }
   active={job,reject};
   worker.onmessage=({data:d})=>{
    if(d.id!==id)return;
    if(d.progress!==undefined){progress?.(d.progress,d.message);return}
    active=null;
    if(d.error){reject(Error(d.error));return}
    resolve(d.answer)
   };
   worker.onerror=e=>{active=null;terminate();reject(Error(e.message||'处理组件加载失败，请使用新版 Chrome 或 Edge'))};
   worker.postMessage({...data,id})
  })
 }
 async function pump(){
  if(handling)return;
  handling=true;
  try{
   while(schedule.length){
    const entry=schedule.shift();
    if(entry.job&&entry.job.status==='cancelled'){entry.reject(Error('已取消'));continue}
    try{entry.resolve(await runOne(entry.data,entry.onProgress,entry.job))}
    catch(e){entry.reject(e)}
    await quiet()
   }
  }finally{handling=false}
 }
 const request=(data,onProgress,job)=>new Promise((resolve,reject)=>{schedule.push({data,onProgress,job,resolve,reject});pump()});
 async function add(file,onUpdate){
  const meta=await request({op:'inspect',file},onUpdate);
  const {preview,...properties}=meta,id=uid(),info={id,name:file.name,size:file.size,ext:file.name.split('.').pop().toLowerCase(),...properties};
  const url=URL.createObjectURL(file);
  source.set(id,{file,info,url,preview:preview?URL.createObjectURL(preview):''});
  return info
 }
 function drop(id){
  const item=source.get(id);if(!item)return;
  URL.revokeObjectURL(item.url);if(item.preview)URL.revokeObjectURL(item.preview);
  source.delete(id)
 }
 async function convert(j,inputs,p){
  const groups=['stitch','wallpaper'].includes(j.tool)?[inputs]:inputs.map(item=>[item]);
  const used=new Set();
  for(let i=0;i<groups.length;i++){
   const group=groups[i];if(j.status==='cancelled')return;
   const name=group[0].info.name;
   try{
    const result=await request({op:'job',tool:j.tool,items:group,options:p},(f,text)=>{
     if(j.status==='cancelled')return;
     j.status='running';
     j.progress=Math.max(j.progress,Math.min(99,Math.round((i+f)*100/groups.length)));
     j.message=(groups.length>1?(i+1)+'/'+groups.length+' · ':'')+text
    },j);
    if(j.status==='cancelled')return;
    const basic=(name.replace(/\.[^.]*$/,'').replace(/[\\/:*?"<>|\x00-\x1f]/g,'_').slice(0,55)||'媒体')+'_'+names[j.tool];
    let stem=basic,idx=1;
    while(used.has(stem.toLowerCase()))stem=basic+' ('+(++idx)+')';
    used.add(stem.toLowerCase());
    for(const {ext,blob} of result){
     const meta={name:stem+'.'+ext,size:blob.size,id:uid()};
     output.set(meta.id,{...meta,blob});j.results.push(meta)
    }
   }catch(e){
    if(j.status==='cancelled')return;
    j.errors.push({name,reason:e.message})
   }
  }
  if(j.status==='cancelled')return;
  j.status=j.errors.length?(j.results.length?'partial':'error'):'done';
  j.message=j.status==='done'?'已完成':j.status==='partial'?'部分文件失败':'处理失败';
  if(j.status==='done')j.progress=100
 }
 function submit({tool,files,options},label){
  if(['repairImage','repairVideo'].includes(tool)&&files.length!==1)throw Error('去水印每次处理一个文件');
  if(['watermark','wallpaper'].includes(tool))YXStudio.validate(tool,files.length,options);
  const entries=files.map(id=>source.get(id));
  if(!entries.length||entries.some(x=>!x))throw Error('素材不可用，请重新选择');
  if(Object.values(jobs).filter(busy).length>=10)throw Error('有较多任务等待中，请稍后再试');
  const id=uid(),inputs=entries.map(({info,file})=>({info,file}));
  const job={id,tool,title:label||names[tool],count:inputs.length,name:inputs[0].info.name,created:Date.now(),
   status:'queued',message:'等待处理',progress:0,results:[],errors:[],
   inputBytes:inputs.reduce((a,b)=>a+b.info.size,0),folder:'请在离开前保存到设备'};
  jobs[id]=job;
  convert(job,inputs,JSON.parse(JSON.stringify(options))).catch(e=>{job.status='error';job.message=e.message});
  return {id}
 }
 function cancel(id){
  const job=jobs[id];if(!job||!busy(job))return;
  job.status='cancelled';job.message='已取消';
  if(active?.job===job){terminate();active.reject(Error('已取消'));active=null}
 }
 async function api(path,data,deck){
  const [key,id]=path.split('/');
  if(key==='info')return {types:categories,remote:false,offline:true,android,dest:'保存到设备'};
  if(key==='photo-white'){
   const item=source.get(id);
   if(!item||item.info.kind!=='image')throw Error('请重新选择图片');
   return request({op:'photo-white',file:item.file,region:data})
  }
  if(key==='remove'){drop(id);return {ok:true}}
  if(key==='cancel'){cancel(id);return {ok:true}}
  if(key==='forget'){
   const job=jobs[id];
   if(job&&!busy(job)){for(const f of job.results)output.delete(f.id);delete jobs[id]}
   return {ok:true}
  }
  if(key==='jobs')return data?submit(data,deck[data.tool][0]):JSON.parse(JSON.stringify(jobs));
  throw Error('当前功能不可用')
 }
 let saving=null;
 function saveAndroid(blob,name,report){
  if(saving)throw Error('请先完成上一次保存');
  saving={blob,name,report};
  try{window.YingXiaSave.begin(name,blob.type||'application/octet-stream',blob.size)}
  catch(e){saving=null;throw e}
 }
 const b64=chunk=>new Promise((resolve,reject)=>{
  const r=new FileReader();r.onload=()=>resolve(r.result.split(',')[1]);r.onerror=()=>reject(Error('无法读取结果'));r.readAsDataURL(chunk)
 });
 window.yxDestination=async ok=>{
  const s=saving;if(!s)return;
  if(!ok){s.report('未保存，可再次点击下载');saving=null;return}
  const chunk=196608;
  try{
   let progress=-1;
   for(let pos=0;pos<s.blob.size;pos+=chunk){
    const part=await b64(s.blob.slice(pos,pos+chunk));
    if(!window.YingXiaSave.write(part))throw Error('写入失败，请检查存储空间');
    const percent=Math.floor(Math.min(1,(pos+chunk)/s.blob.size)*100);
    if(percent-progress>=10&&s.blob.size>4000000){s.report('正在保存 '+percent+'%');progress=percent}
   }
   if(!window.YingXiaSave.finish())throw Error('保存未完成，请重新选择文件夹');
   s.report('已保存 '+s.name)
  }catch(e){window.YingXiaSave.abort();s.report(e.message,true)}
  finally{saving=null}
 };
 async function download(path,report){
  const [kind,id]=path.split('/');
  let blob,name;
  if(kind==='file'){
   const record=output.get(id);
   if(record){name=record.name;blob=record.blob}
  }else if(kind==='zip'){
   const job=jobs[id];if(!job)throw Error('结果已失效');
   if(job.results.reduce((sum,r)=>sum+r.size,0)>300*1024*1024)throw Error('文件较大，请在详情中逐个下载');
   const contents=Object.create(null);
   for(const meta of job.results)contents[meta.name]=new Uint8Array(await output.get(meta.id).blob.arrayBuffer());
   blob=new Blob([fflate.zipSync(contents,{level:0})],{type:'application/zip'});name='映匣_'+job.title+'.zip'
  }
  if(!blob)throw Error('请重新生成结果');
  if(android)return saveAndroid(blob,name,report);
  const a=document.createElement('a'),url=URL.createObjectURL(blob);a.href=url;a.download=name;
  document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000)
 }
 async function frame(id,time){
  const item=source.get(id);
  if(!item)throw Error('素材已移除');
  return request({op:'frame',file:item.file,time})
 }
 return {api,add,frame,url:(id,thumb=false)=>{const it=source.get(id);return it?(thumb?it.preview:it.url):''},
         download,android,blob:id=>output.get(id)?.blob,saving:()=>!!saving,
         working:()=>!!saving||Object.values(jobs).some(busy),hasResults:()=>output.size>0}
})();
