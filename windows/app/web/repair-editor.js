/* One editor for WebView2, Android WebView, and standalone offline HTML.
   The CSS preview may be letterboxed or zoomed. Store only normalized geometry. */
'use strict';
window.createRepairEditor=({root,file,src,thumb,options,local,notify,changed,samplePhoto,predict,stopPrediction})=>{
 const video=file.kind==='video',limit=video?12:48,W=file.width,H=file.height;
 const duration=video?file.duration:0,dt=video?1/(file.fps||30):0;
 const cap=(x,lo=0,hi=1)=>Math.max(lo,Math.min(hi,x));
 const copy=x=>JSON.parse(JSON.stringify(x));
 const seconds=t=>Number(t.toFixed(6)),clock=t=>{
  const ms=Math.max(0,Math.round(t*1000));
  return Math.floor(ms/60000)+':'+((ms%60000)/1000).toFixed(3).padStart(6,'0')
 };
 let items=options.regions||[],hot=items.length-1,tool='rect',view='edit',split=.5,zoom=1,pan=false;
 let drag=null,time=0,destroyed=false,ready=false,fallback=false,pending=false,request=0,frameTimer,raf,lastError='';
 const undo=[],redo=[];
 const point=()=>items[hot],active=z=>!video||time>=z.start-1e-6&&time<z.end-1e-6;
 // The stencil is immutable. Share it between undo states on large photos.
 const state=()=>({items:items.map(z=>({...z,...(z.points?{points:copy(z.points)}:{})})),hot,time});
 const store=prior=>{undo.push(prior);if(undo.length>40)undo.shift();redo.length=0};
 const el=sel=>root.querySelector(sel);
 const button=(name,txt,title='',off=false)=>'<button type="button" data-wm="'+name+'"'+(title?' aria-label="'+title+'" title="'+title+'"':'')+(off?' disabled':'')+'>'+txt+'</button>';
 const svg=(s)=>'<svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+s+'</svg>';
 const boxIcon=svg('<rect x="3" y="4" width="18" height="16" rx="2" stroke-dasharray="3 3"/>');
 const brushIcon=svg('<path d="m10 13 8-10a2.2 2.2 0 0 1 3 3l-10 9M3 20c4-1 0-7 6-6 5 2 1 9-6 6Z"/>');
 const hand=svg('<path d="M12 2v20m-4-4 4 4 4-4M8 6l4-4 4 4M2 12h20m-4-4 4 4-4 4M6 8l-4 4 4 4"/>');
 root.innerHTML='<div class="rx-toolbar"><div class="rx-tools">'+
  button('rect',boxIcon+'框选','画矩形选区')+(!video?button('brush',brushIcon+'画笔','涂抹不规则水印'):'')+
  button('pan',hand,'移动放大后的画布',true)+
  '</div><div class="rx-tools">'+button('zoom','1×','切换画面缩放')+button('undo',svg('<path d="M9 4 3 10l6 6M3 10h11a6 6 0 0 1 0 12h-2"/>'),'撤销',true)+
  button('redo',svg('<path d="m15 4 6 6-6 6m6-6H10a6 6 0 0 0 0 12h2"/>'),'重做',true)+'</div></div>'+
  '<label class="rx-pen" hidden>笔刷直径<input aria-label="笔刷直径" type="range" min="1" max="20" value="4" step=".5"><output>4%</output></label>'+
  '<div class="rx-viewport"><div class="rx-sheet"><canvas tabindex="0" aria-label="去水印选区画布，拖动框选，方向键微调"></canvas>'+
  '<div class="rx-labels" hidden><span>原图</span><span>修补预览</span></div></div><div class="rx-wait">正在加载画面…</div></div>'+
  (video?'<div class="rx-play">'+button('play',icon('play',16),'播放或暂停')+
  button('prev',svg('<path d="M5 5v14M19 5 8 12l11 7Z"/>'),'上一帧')+button('next',svg('<path d="M19 5v14M5 5l11 7-11 7Z"/>'),'下一帧')+
  '<output></output></div><div class="rx-scrub"><div></div><input aria-label="视频预览位置" type="range" min="0" max="'+duration+'" value="0" step="any"></div>':'')+
  '<div class="rx-views">'+button('edit','编辑选区')+button('result','看效果')+button('compare','前后对比')+'</div>'+
  '<input class="rx-split" type="range" aria-label="拖动对比分界线" min="0" max="100" value="50" hidden>'+
  '<p class="rx-hint"></p>';
 const stage=el('.rx-viewport'),sheet=el('.rx-sheet'),canvas=el('canvas'),ctx=canvas.getContext('2d',{willReadFrequently:true});
 const raw=document.createElement('canvas'),rawctx=raw.getContext('2d',{willReadFrequently:true});
 const btn=n=>el('[data-wm="'+n+'"]');
 const factor=Math.min(1,(video?960:1200)/Math.max(W,H));
 const w=raw.width=canvas.width=Math.max(1,Math.round(W*factor));
 const h=raw.height=canvas.height=Math.max(1,Math.round(H*factor));
 sheet.style.setProperty('--ratio',W/H);
 if(video)el('.rx-labels span').textContent='原片';
 const m=video?document.createElement('video'):new Image();
 let poster=null,settings=null;
 const setHint=()=>{
  const hint=el('.rx-hint');
  if(!hint)return;
  hint.textContent=(view==='compare'?'拖动分界线对比。':view==='result'?'点击「编辑选区」继续调整。':
   pan?'拖动画布查看细节，点框选或画笔继续编辑。':tool==='brush'?'涂过水印的每一笔都会参与修补，可撤销。':
   items.length?'拖动选区移动，拖角缩放。空白处可继续框选。':'拖动框住水印，边缘多留一点背景。')+
   (view!=='edit'?(options.aiRepair?(video?'AI 单帧预览。播放键可切回原片。':'本机 AI 修补预览。'):'按预览尺寸估算，以导出结果为准。'):'')+
   (fallback?' 当前格式按帧预览，可拖动进度条。':'')
 };
 const signal=msg=>{
  if(lastError!==msg){lastError=msg;notify(msg,true)}
 };
 let aiTicket=null,aiTimer,aiResult=null,aiKey='',aiFailure='';
 function clearAI(forget=false){
  clearTimeout(aiTimer);
  if(aiTicket){
   aiTicket.controller.abort();
   if(aiTicket.sent)stopPrediction(aiTicket.id);
   aiTicket=null
  }
  const wait=el('.rx-wait');
  if(wait?.classList.contains('rx-ai-wait')){
   wait.classList.remove('rx-ai-wait');wait.hidden=true
  }
  if(forget){aiResult?.close();aiResult=null;aiKey='';aiFailure=''}
 }
 function showAI(){
  const key=JSON.stringify([video?time:0,items]);
  if(aiKey===key&&aiResult){
   clearAI();
   ctx.clearRect(0,0,w,h);ctx.drawImage(aiResult,0,0,w,h);
   return true
  }
  const wait=el('.rx-wait');
  if(aiTicket?.key!==key&&aiFailure!==key)clearAI(true);
  wait.classList.add('rx-ai-wait');wait.hidden=false;
  if(aiFailure===key){wait.textContent='AI 预览失败，请返回编辑后重试';return false}
  wait.textContent='正在本机进行 AI 修补…';
  if(aiTicket?.key===key)return false;
  const job=aiTicket={key,controller:new AbortController(),id:crypto.randomUUID(),sent:false};
  const opts={aiRepair:true,time,regions:copy(items),ticket:job.id};
   for(const region of opts.regions)if(region.ink)delete region.ink.base;
  aiTimer=setTimeout(async()=>{
   if(destroyed||job!==aiTicket)return;
   try{
    job.sent=true;
    const output=await predict(opts,job.controller.signal);
    if(destroyed||job!==aiTicket){output.close();return}
    aiResult=output;aiKey=key;aiTicket=null;lastError='';repaint()
   }catch(e){
    if(destroyed||job!==aiTicket)return;
    aiFailure=key;aiTicket=null;
    wait.textContent='AI 预览失败，请返回编辑后重试';
    signal(e.message||'AI 预览失败')
   }
  },210);
  return false
 }
 function repaint(){
  if(destroyed||!ready)return;
  ctx.clearRect(0,0,w,h);ctx.drawImage(raw,0,0);
  const sc=w/(canvas.getBoundingClientRect().width||w);
  const visible=items.filter(active);
  if(view==='edit'||!options.aiRepair||!visible.length){clearAI();aiFailure=''}
  if(view!=='edit'){
   if(visible.length)try{
    validateInk();
    if(options.aiRepair){
     if(!predict)throw Error('此版本未安装 AI 模型');
     if(!showAI())return
    }else YXRepair.apply(ctx,visible);
    lastError=''
   }catch(e){clearAI();signal(e.message);return}
   if(view==='compare'){
    const at=Math.round(w*split);
    ctx.clearRect(0,0,at,h);
    if(at>0)ctx.drawImage(raw,0,0,at,h,0,0,at,h);
    ctx.save();
    ctx.fillStyle='#fff';ctx.fillRect(at-sc,0,2*sc,h);
    ctx.beginPath();ctx.arc(at,h*.5,13*sc,0,Math.PI*2);ctx.fill();
    ctx.fillStyle='#1e355e';ctx.font='bold '+13*sc+'px sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText('↔',at,h*.5);
    ctx.restore()
   }
   return
  }
  ctx.save();
  const current=drag?.draft;
  for(let i=0;i<=items.length;i++){
   const z=i===items.length?current:items[i];
   if(!z||!active(z))continue;
   const selected=i===hot||z===current,col=selected?'#63f4e3':'#fff';
   if(z.type==='brush'){
    ctx.save();ctx.globalAlpha=selected?.69:.46;
    ctx.strokeStyle=ctx.fillStyle=selected?'#39e1d1':'#6585ff';
    YXRepair.trace(ctx,z,w,h);ctx.restore();continue
   }
   const x=z.x*w,y=z.y*h,dx=z.w*w,dy=z.h*h;
   if(z.ink&&z.ink.key===keyFor(z)){
    ctx.save();ctx.globalAlpha=.8;YXRepair.drawWhite(ctx,z,w,h);ctx.restore()
   }else{
    ctx.fillStyle=z.white?'#ffab4144':selected?'#13ccbf32':'#5d78ff29';ctx.fillRect(x,y,dx,dy)
   }
   ctx.lineWidth=3.7*sc;ctx.strokeStyle='#16254696';ctx.strokeRect(x,y,dx,dy);
   ctx.lineWidth=1.8*sc;ctx.strokeStyle=col;ctx.strokeRect(x,y,dx,dy);
   if(selected){
    ctx.fillStyle='#fff';ctx.strokeStyle='#115a6b';ctx.lineWidth=sc;
    for(const a of [x,x+dx])for(const b of [y,y+dy]){
     ctx.beginPath();ctx.arc(a,b,4.2*sc,0,Math.PI*2);ctx.fill();ctx.stroke()
    }
   }
   if(!z.ink&&dx>=28*sc&&dy>=23*sc){
    ctx.fillStyle='#142747d6';ctx.fillRect(x+4*sc,y+4*sc,18*sc,16*sc);
    ctx.fillStyle=col;ctx.font='bold '+11*sc+'px sans-serif';ctx.textAlign='center';ctx.textBaseline='middle';
    ctx.fillText(String(i+1),x+13*sc,y+12*sc)
   }
  }
  ctx.restore()
 }
 function timing(){
  if(!video||destroyed)return;
  el('.rx-play output').textContent=clock(time)+' / '+clock(duration);
  el('.rx-scrub input').value=time;
  const z=point();
  if(settings?.isConnected){
   const splitBtn=settings.querySelector('[data-wm="cut"]');
   if(splitBtn)splitBtn.disabled=!z||time<=z.start+1e-6||time>=z.end-1e-6
  }
 }
 function capture(source){
  if(destroyed)return;
  rawctx.clearRect(0,0,w,h);rawctx.drawImage(source,0,0,w,h);
  ready=true;el('.rx-wait').hidden=true;repaint();timing()
 }
 function pause(){
  if(video){
   if(!m.paused)m.pause();
   cancelAnimationFrame(raf);btn('play').innerHTML=icon('play',16)
  }
 }
 function tick(){
  if(destroyed||m.paused||fallback)return;
  time=m.currentTime;
  if(time>=duration)time=Math.max(0,duration-.000001);
  if(m.readyState>=2)capture(m);
  raf=requestAnimationFrame(tick)
 }
 function frame(){
  const n=++request;
  clearTimeout(frameTimer);
  frameTimer=setTimeout(async()=>{
   if(destroyed||pending)return;
   pending=true;
   try{
    const t=Math.max(0,Math.min(time,Math.max(0,duration-dt))-.000001);
    const blob=local?await local.frame(file.id,t):await fetch(thumb+'&t='+t).then(r=>{if(!r.ok)throw Error();return r.blob()});
    const shot=await createImageBitmap(blob);
    if(!destroyed&&n===request)capture(shot);
    shot.close()
   }catch{
    if(!destroyed&&n===request)signal('当前时间无法提取画面，请往前移动一帧')
   }finally{
    pending=false;if(n!==request&&!destroyed)frame()
   }
  },150)
 }
 function seek(t){
  if(!video)return;
  pause();
  time=cap(t,0,Math.max(0,duration-.000001));timing();
  if(fallback)frame();
  else if(m.readyState>=1){
   m.currentTime=time;
   if(!m.seeking&&m.readyState>=2)capture(m)
  }
  repaint()
 }
 if(video){
  m.playsInline=true;m.preload='auto';m.muted=options.sound===false;
  m.onseeked=()=>{if(!fallback&&!destroyed&&m.readyState>=2)capture(m)};
  m.onloadeddata=()=>{if(!destroyed&&!fallback){capture(m);if(time>0)seek(time)}};
  m.onplaying=()=>{btn('play').innerHTML=icon('pause',16);cancelAnimationFrame(raf);tick()};
  m.onended=()=>{pause();time=Math.max(0,duration-.000001);timing();repaint()};
  m.onerror=()=>{
   if(destroyed)return;
   fallback=true;pause();btn('play').disabled=true;setHint();
   if(thumb){
    poster=new Image();
    poster.onload=()=>{if(!ready)capture(poster)};
    poster.src=thumb
   }
   frame()
  };
  m.src=src;
  el('.rx-scrub input').oninput=e=>seek(Number(e.target.value));
  timing()
 }else{
  m.onload=()=>capture(m);
  m.onerror=()=>{if(!destroyed)el('.rx-wait').textContent='无法显示图片，请重新选择'};
  m.src=thumb
 }

 // Use a second muted element, so taking samples never scrubs the editor
 // or changes the time chosen by the user. Discard stale results on any edit.
 let scan=null,warning='';
 let whiteTip='';
 const keyFor=z=>[z.x,z.y,z.w,z.h,z.start,z.end].join('/');
 function stopScan(){
  scan?.abort();scan=null
 }
 function validateInk(){
  for(const [i,z] of items.entries()){
   if(z.white&&!z.ink)throw Error('选区 '+(i+1)+' 需要重新提取白字或改用整框')
  }
 }
 function waitMedia(player,event,signal){
  return new Promise((resolve,reject)=>{
   const cleanup=()=>{
    clearTimeout(timer);
    player.removeEventListener(event,ok);
    player.removeEventListener('error',bad);
    signal.removeEventListener('abort',bad)
   };
   const ok=()=>{cleanup();resolve()};
   const bad=()=>{cleanup();reject(Error('无法读取视频取样，请重新提取或改用整框'))};
   const timer=setTimeout(bad,12000);
   player.addEventListener(event,ok);
   player.addEventListener('error',bad);
   signal.addEventListener('abort',bad,{once:true});
   if(signal.aborted)bad()
  })
 }
 async function sampleWhite(z,signal){
  if(!video){
   const {x,y,w,h}=z,key=keyFor(z);
   const [l,t,r,b]=YXRepair.bounds(z,W,H);
   YXRepair.whiteSize(r-l,b-t);
   const ink=await samplePhoto({x,y,w,h});
   if(signal.aborted)return;
   if(ink.w!==r-l||ink.h!==b-t)throw Error('图片尺寸有变化，请重新添加图片');
   return {...ink,key}
  }
  if(z.end-z.start<dt*5-.000001)throw Error('这一段不足 5 帧，请延长时间段或改用整框');
  const player=document.createElement('video'),canvas=document.createElement('canvas');
  const frames=[];
  let sw=0,sh=0;
  const take=frame=>{
   const iw=frame.videoWidth||frame.width,ih=frame.videoHeight||frame.height;
   const [l,t,r,b]=YXRepair.bounds(z,iw,ih);
   if(!frames.length){
    sw=r-l;sh=b-t;YXRepair.whiteSize(sw,sh);
    canvas.width=sw;canvas.height=sh
   }
   const pen=canvas.getContext('2d',{willReadFrequently:true});
   pen.drawImage(frame,l,t,r-l,b-t,0,0,sw,sh);
   frames.push(pen.getImageData(0,0,sw,sh).data)
  };
  try{
   if(!fallback){
    player.preload='auto';player.muted=true;player.playsInline=true;
    const loaded=waitMedia(player,'loadeddata',signal);
    player.src=src;await loaded
   }
   for(let i=0;i<5;i++){
    if(signal.aborted)return;
    const t=z.start+(i+.5)*(z.end-z.start)/5;
    if(fallback){
     const blob=local?await local.frame(file.id,t):await fetch(thumb+'&t='+t,{signal}).then(r=>{if(!r.ok)throw Error();return r.blob()});
     const shot=await createImageBitmap(blob);
     try{take(shot)}finally{shot.close()}
    }else{
     const at=waitMedia(player,'seeked',signal);
     player.currentTime=t;await at;take(player)
    }
    if(!signal.aborted){
     const count=settings?.querySelector('.rx-progress');
     if(count)count.textContent='取样 '+(i+1)+' / 5'
    }
   }
   return {...YXRepair.whiteText(frames,sw,sh),key:keyFor(z)}
  }finally{
   player.removeAttribute('src');player.load();canvas.width=canvas.height=1
  }
 }
 async function scanWhite(z){
  if(scan||!z||z.type==='brush')return;
  pause();
  if(!active(z))seek(z.start);
  store(state());z.white=true;delete z.ink;view='edit';pan=false;warning='';
  update();
  const token=scan=new AbortController();
  panel();
  try{
   const data=await sampleWhite(z,token.signal);
   if(!destroyed&&scan===token&&data&&point()===z)z.ink=data
  }catch(e){
   if(!destroyed&&scan===token)warning=e.message||'取样失败，请重新提取或改用整框'
  }finally{
   if(!destroyed&&scan===token){
    scan=null;update();
    if(z.ink)notify('已提取白字，点「前后对比」查看')
   }
  }
 }

 function setTool(){
  for(const k of ['edit','compare','result']){
   const button=btn(k);
   button.setAttribute('aria-pressed',String(view===k));
   button.disabled=(!items.length||items.some(z=>z.white&&!z.ink))&&k!=='edit'
  }
  for(const k of ['rect','brush','pan']){
   if(btn(k))btn(k).setAttribute('aria-pressed',String((k==='pan'?pan:tool===k&&!pan)&&view==='edit'))
  }
  btn('pan').disabled=zoom===1;
  btn('undo').disabled=!undo.length;btn('redo').disabled=!redo.length;
  el('.rx-split').hidden=el('.rx-labels').hidden=view!=='compare';
  el('.rx-pen').hidden=tool!=='brush'||pan||view!=='edit';
  canvas.style.cursor=view==='compare'?'ew-resize':view==='result'?'default':pan?'grab':'crosshair';
  setHint()
 }
 function panel(){
  if(!settings?.isConnected)return;
  const z=point();
  let html='<div class="rx-top"><b>已选区域 <span>'+items.length+' / '+limit+'</span></b>';
  if(z)html+=button('delete','删除当前')+button('erase','清空选区');
  html+='</div>';
  if(!z)html+='<div class="rx-empty">'+(video?'在画面上框选水印。默认处理整段视频，换位置时可分段设置。':'在画面上框住角标，可单独提取白字。不规则形状可用画笔。')+'</div>';
  else{
   html+='<div class="rx-list">';
   for(const [i,item] of items.entries()){
    const name=(item.type==='brush'?'画笔 ':item.white?(item.ink?'白字 ':'待提取 '):'选区 ')+(i+1);
    html+='<button data-wm="pick" data-zone="'+i+'" aria-pressed="'+(i===hot)+'">'+name+'</button>'
   }
   html+='</div>';
   const [x,y,r,b]=YXRepair.bounds(z,W,H);
   const field=(k,label,n,max,min,step)=>'<label>'+label+'<input type="number" inputmode="'+(step==='any'?'decimal':'numeric')+'" data-geom="'+k+'" min="'+min+'" max="'+max+'" step="'+step+'" value="'+n+'"></label>';
   if(z.type!=='brush'){
    html+='<details class="rx-exact"'+(settings.querySelector('.rx-exact')?.open?' open':'')+'><summary>调整像素位置 <span>'+(r-x)+' × '+(b-y)+' px</span></summary>'+
     '<div class="rx-size">'+field('x','左侧',x,W-1,0,1)+field('y','顶部',y,H-1,0,1)+field('w','宽度',r-x,W-x,1,1)+field('h','高度',b-y,H-y,1,1)+'</div></details>'
    const help=video?'深色背景上的固定白字，可先取样 5 帧，减少对画面的影响。':'深色背景上的白字可单独提取，保留字间细节。字迹周围请留一点空隙。';
    const margin=z.ink?.margin||0;
   const edges=z.ink?'<div class="rx-edges" role="group" aria-label="白字边缘，单位像素">'+
    [[-1,'收窄 1'],[0,'原范围'],[1,'外扩 1'],[2,'外扩 2']].map(([value,tag])=>
     '<button type="button" data-wm="margin" data-px="'+value+'" aria-pressed="'+(margin===value)+'">'+tag+'</button>').join('')+'</div>':'';
    const success=video?'绿色为选区。残留白边可外扩 1–2 像素，误选背景可收窄。改时间或位置后请重新提取。':'绿色为选区。残留白边可外扩 1–2 像素，误选背景可收窄。移动选框后请重新提取。';
    whiteTip=scan?(video?'正在分析这个时间段，可取消。':'正在从原图提取白字，可取消。'):z.ink?success:
     z.white?(warning||'选框已调整。请重新提取，或改用整框修补。'):help;
    const label=scan?'<span class="rx-progress">'+(video?'取样 0 / 5':'正在提取')+'</span>':z.ink?'已选白字 · 占框内 '+z.ink.percent+'%':z.white?'等待提取':'整框修补';
    html+='<div class="rx-white'+(z.white?' enabled':'')+'"><div class="rx-mode"><strong>'+label+'</strong>'+
     (scan?button('stopScan','取消'):z.ink?button('solid','改用整框'):(z.white?button('solid','整框'):'')+button('white',z.white?'重新提取':'提取白字'))+
     '</div>'+edges+'<div class="rx-note" role="status"></div></div>';
   }
   if(video){
    html+='<div class="rx-interval">'+field('start','开始（秒）',seconds(z.start),seconds(duration),0,'any')+field('end','结束（秒）',seconds(z.end),seconds(duration),0,'any')+'</div>'+
     '<div class="rx-settime">'+button('start','从这里开始')+button('end','到这里结束')+'</div>'+
     '<div class="rx-cut">'+button('cut',icon('trim',16)+'从当前帧换位置')+'</div>'+
     '<p class="fine">停在水印换位的第一帧，点上方按钮，再把新框拖到水印处。时间段只影响修补，全片都会保留。</p>'
   }
  }
  settings.innerHTML=html;
  const note=settings.querySelector('.rx-note');if(note)note.textContent=whiteTip;
  settings.onclick=e=>{const b=e.target.closest('[data-wm]');if(b)action(b)};
  settings.onchange=e=>{
   const input=e.target,k=input.dataset.geom,z=point();
   if(!k||!z)return;
   if(!input.value||!input.checkValidity()){notify('请输入范围内的数值',true);panel();return}
   pause();
   const n=+input.value;
   if(k==='start'||k==='end'){setTime(k,n);return}
   const [x,y,r,b]=YXRepair.bounds(z,W,H),a={x,y,w:r-x,h:b-y};
   a[k]=n;
   if(a.x+a.w>W||a.y+a.h>H){notify('选区不能超出画面',true);panel();return}
   store(state());Object.assign(z,{x:a.x/W,y:a.y/H,w:a.w/W,h:a.h/H});update()
  };
  timing()
 }
 function update(){
  if(scan)stopScan();
  for(const z of items)if(z.ink&&z.ink.key!==keyFor(z))delete z.ink;
  if(!items.length){view='edit';hot=-1}
  if(hot>=items.length)hot=items.length-1;
  options.regions=items;
  if(video){
   const z=point(),bar=el('.rx-scrub div');
   bar.style.left=(z?z.start/duration*100:0)+'%';
   bar.style.width=(z?(z.end-z.start)/duration*100:0)+'%'
  }
  setTool();panel();repaint();changed()
 }
 function back(from,to){
  if(!from.length)return;
  pause();to.push(state());const s=from.pop();
  items=s.items;hot=s.hot;view='edit';
  if(video)seek(s.time);
  update()
 }
 function setTime(k,n){
  const z=point();if(!z)return;
  const t=cap(n,0,duration);
  if((k==='start'?z.end-t:t-z.start)<.000001){
   notify('结束时间必须晚于开始时间',true);panel();return
  }
  store(state());z[k]=t;
  seek(k==='start'?t:Math.max(z.start,t-dt));update()
 }
 function action(b){
  if(destroyed||b.disabled)return;
  const k=b.dataset.wm,z=point();
  if(k!=='white')warning='';
  if(k==='play'){
   if(!m.paused){pause();return}
   if(options.aiRepair&&view!=='edit'){view='edit';setTool();repaint();notify('播放时显示原片，暂停后可查看 AI 修补效果')}
   if(m.ended||time>=duration-.0001)seek(0);
   m.play().catch(()=>{if(!destroyed&&!fallback)notify('无法播放，请拖动时间轴逐帧查看',true)});
   return
  }
  if(k==='prev'||k==='next'){
   const i=Math.round(time/dt),step=k==='prev'?-1:1;
   seek(cap((i+step)*dt,0,Math.max(0,duration-dt)));return
  }
  if(['edit','compare','result'].includes(k)){
   if(k!=='edit'&&options.aiRepair)pause();
   view=k;pan=false;setTool();repaint();return
  }
  if(k==='zoom'){
   const center=view==='edit'&&z?YXRepair.bounds(z,W,H):[0,0,W,H];
   zoom=zoom===1?2:zoom===2?3:1;
   b.textContent=zoom+'×';
   if(zoom===1)pan=false;
   sheet.style.setProperty('--zoom',zoom);
   stage.scrollLeft=sheet.offsetWidth*(center[0]+center[2])/(2*W)-stage.clientWidth/2;
   stage.scrollTop=sheet.offsetHeight*(center[1]+center[3])/(2*H)-stage.clientHeight/2;
   setTool();repaint();return
  }
  pause();
  if(['brush','rect','pan'].includes(k)){
   view='edit';pan=k==='pan'?!pan:false;
   if(k!=='pan')tool=k;
   setTool();repaint();return
  }
  if(k==='undo')return back(undo,redo);
  if(k==='redo')return back(redo,undo);
  if(k==='pick'){
   hot=Number(b.dataset.zone);view='edit';pan=false;tool=point().type;
   if(video&&!active(point()))seek(point().start);
   update();return
  }
  if(!z)return;
  if(k==='margin'&&z.ink){
   const margin=Number(b.dataset.px);
   if(margin===(z.ink.margin||0))return;
   try{
    const adjusted=YXRepair.adjustInk(z.ink,margin);
    store(state());z.ink=adjusted;view='edit';pan=false;
    if(!active(z))seek(z.start);
    update();
    settings.querySelector('[data-px="'+margin+'"]')?.focus({preventScroll:true})
   }catch(e){notify(e.message,true)}
   return
  }
  if(k==='white'){scanWhite(z);return}
  if(k==='solid'||k==='stopScan'){
   stopScan();store(state());delete z.white;delete z.ink;warning='';view='edit';update();return
  }
  if(k==='start'||k==='end'){setTime(k,time);return}
  if(k==='cut'){
   if(items.length>=limit){notify('最多可以设置 '+limit+' 个选区',true);return}
   if(time-z.start<.000001||z.end-time<.000001){notify('请停在当前选区的时间范围内',true);return}
   store(state());
   const t=seconds(time);items.splice(hot+1,0,{...z,start:t});z.end=t;hot++;
   tool='rect';view='edit';pan=false;
   update();notify('已分段，请拖动新框到水印位置');return
  }
  if(k==='delete'||k==='erase'){
   store(state());items.splice(k==='delete'?hot:0,k==='delete'?1:items.length);
   if(video&&items.length){
    hot=Math.min(hot,items.length-1);
    if(!active(point()))seek(point().start)
   }
   update()
  }
 }
 root.onclick=e=>{const b=e.target.closest('[data-wm]');if(b)action(b)};
 el('.rx-pen input').oninput=e=>{el('.rx-pen output').textContent=e.target.value+'%'};
 function compare(t){
  split=cap(t);el('.rx-split').value=split*100;repaint()
 }
 el('.rx-split').oninput=e=>compare(e.target.value/100);
 const coords=e=>{
  const r=canvas.getBoundingClientRect();return [cap((e.clientX-r.left)/r.width),cap((e.clientY-r.top)/r.height)]
 };
 function hit(u,v,pointer){
  const rect=canvas.getBoundingClientRect();
  const tolerance=pointer==='touch'?16:9;
  const order=items.map((_,i)=>i).reverse().sort((a,b)=>Number(b===hot)-Number(a===hot));
  for(const i of order){
   const z=items[i];if(!active(z)||z.type==='brush')continue;
   const x1=z.x+z.w,y1=z.y+z.h;
   const lx=(u-z.x)*rect.width,rx=(u-x1)*rect.width,ty=(v-z.y)*rect.height,by=(v-y1)*rect.height;
   const dx=Math.min(Math.abs(lx),Math.abs(rx)),dy=Math.min(Math.abs(ty),Math.abs(by));
   const inside=lx>=0&&rx<=0&&ty>=0&&by<=0;
   const narrow=inside&&(z.w*rect.width<tolerance*2.5||z.h*rect.height<tolerance*2.5);
   if(dx<=tolerance&&dy<=tolerance&&(!narrow||dx<4&&dy<4)){
    return {i,mode:'size',ax:Math.abs(lx)<Math.abs(rx)?x1:z.x,ay:Math.abs(ty)<Math.abs(by)?y1:z.y}
   }
   if(inside)return {i,mode:'move'}
  }
  return null
 }

 canvas.onpointerdown=e=>{
  if(scan||!ready||drag||!e.isPrimary||e.button!==0||view==='result')return;
  e.preventDefault();
  canvas.focus({preventScroll:true});canvas.setPointerCapture(e.pointerId);
  const [u,v]=coords(e);
  if(view==='compare'){drag={mode:'compare',id:e.pointerId};compare(u);return}
  if(pan){
   drag={mode:'pan',id:e.pointerId,x:e.clientX,y:e.clientY,l:stage.scrollLeft,t:stage.scrollTop};return
  }
  pause();
  const undo0=state(),pick=tool==='rect'?hit(u,v,e.pointerType):null;
  if(!pick&&items.length>=limit){notify('最多可设置 '+limit+' 个选区，请先删除旧选区',true);return}
  drag={id:e.pointerId,mode:tool==='brush'?'brush':'rect',undo0,u,v,...pick};
  if(pick){hot=pick.i;drag.original=copy(point())}
  else if(tool==='brush'){
   drag.draft={type:'brush',radius:+el('.rx-pen input').value/200,points:[[u,v]]}
  }
  repaint()
 };
 const rectFrom=(x,y,u,v)=>({x:Math.min(x,u),y:Math.min(y,v),w:Math.abs(x-u),h:Math.abs(y-v)});
 function during(e){
  if(!drag||e.pointerId!==drag.id)return;
  const [u,v]=coords(e),d=drag;
  switch(d.mode){
   case 'compare':return compare(u);
   case 'pan':stage.scrollLeft=d.l+d.x-e.clientX;stage.scrollTop=d.t+d.y-e.clientY;return;
   case 'brush':{
    const list=d.draft.points,prev=list[list.length-1];
    if(Math.hypot((u-prev[0])*w,(v-prev[1])*h)>=.7){
     if(list.length>=512)d.draft.points=list.filter((p,i)=>i%2===0||i===list.length-1);
     d.draft.points.push([u,v])
    }
    break
   }
   case 'rect':d.draft={type:'rect',...rectFrom(d.u,d.v,u,v),...(video?{start:0,end:duration}:{})};break;
   case 'size':{
    const next=rectFrom(d.ax,d.ay,u,v);
    if(next.w*W>=1&&next.h*H>=1)Object.assign(point(),next);
    break
   }
   case 'move':{
    const a=d.original;
    point().x=cap(a.x+u-d.u,0,1-a.w);
    point().y=cap(a.y+v-d.v,0,1-a.h);break
   }
  }
  repaint()
 }
 function finish(e,cancel){
  if(!drag||drag.id!==e.pointerId)return;
  if(!cancel)during(e);
  const d=drag;drag=null;
  if(canvas.hasPointerCapture(e.pointerId))canvas.releasePointerCapture(e.pointerId);
  if(!d.undo0)return;
  if(cancel){items=d.undo0.items;hot=d.undo0.hot;update();return}
  if(d.draft){
   if(d.mode==='rect'&&(d.draft.w*W<1||d.draft.h*H<1)){
    notify('请按住并拖动，框住要修补的区域');update();return
   }
   items.push(d.draft);hot=items.length-1
  }
  if(JSON.stringify(items)!==JSON.stringify(d.undo0.items))store(d.undo0);
  update()
 }
 canvas.onpointermove=during;
 canvas.onpointerup=e=>finish(e,false);
 canvas.onlostpointercapture=canvas.onpointercancel=e=>finish(e,true);
 canvas.onkeydown=e=>{
  if(drag)return;
  if(e.ctrlKey||e.metaKey){
   if(e.key.toLowerCase()==='z'){e.preventDefault();back(e.shiftKey?redo:undo,e.shiftKey?undo:redo)}
   return
  }
  const z=point();if(!z||view!=='edit')return;
  if(e.key==='Delete'||e.key==='Backspace'){
   e.preventDefault();action(settings.querySelector('[data-wm="delete"]'));return
  }
  const move={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}[e.key];
  if(!move||z.type==='brush')return;
  e.preventDefault();pause();store(state());
  z.x=cap(z.x+move[0]*(e.shiftKey?10:1)/W,0,1-z.w);
  z.y=cap(z.y+move[1]*(e.shiftKey?10:1)/H,0,1-z.h);
  update()
 };
 const observer=new ResizeObserver(()=>repaint());
 observer.observe(canvas);
 setTool();update();
 return {
  attach(target){settings=target;panel()},
  changeAI(){clearAI(true);if(options.aiRepair)pause();setTool();repaint()},
  sound(on){if(video)m.muted=!on},
  pause,
  validate(){
   if(drag)throw Error('请先完成选区');
   if(scan)throw Error('正在提取白字，请稍候');
   validateInk();
   if(!items.length)throw Error('请先选择要修补的位置');
   if(video&&!options.aiRepair)YXRepair.videoGraph(items,W,H,duration,'null');
   if(aiTicket){clearAI();view='edit';setTool();repaint()}
   for(const z of items)YXRepair.bounds(z,W,H);
   pause()
  },
  destroy(){
   if(destroyed)return;
   destroyed=true;clearAI(true);stopScan();clearTimeout(frameTimer);request++;observer.disconnect();
   if(video){pause();m.onplaying=m.onended=m.onloadeddata=m.onseeked=m.onerror=null;m.removeAttribute('src');m.load()}
   else{m.onload=m.onerror=null}
   if(poster)poster.onload=null;
   raw.width=raw.height=1;root.onclick=null
  }
 }
};
