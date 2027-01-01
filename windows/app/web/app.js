(()=>{
'use strict';
const $=s=>document.querySelector(s), $$=s=>Array.from(document.querySelectorAll(s));
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const deck={
 live:['视频转实况','截取精彩片段，制作 iPhone 实况照片','video','blue','live photo iphone 苹果 动态照片','制作实况'],
 convert:['图片格式转换','JPG、PNG、HEIC 互转','image','green','jpg jpeg png webp heif heic gif avif bmp tiff','转换图片'],
 shrink:['图片压缩','调整画质或指定文件大小','image','green','体积 缩小 kb 压缩图片','压缩图片'],
 privacy:['清除 EXIF','移除位置、设备和拍摄信息','image','green','去除 隐私 gps 元数据 照片','清除信息'],
 repairImage:['图片去水印','框选、提取白字或画笔修补','image','green','去水印 水印 修复 修补 去除 消除 擦除 文字 白字 贴纸 日期 logo','导出修补图片'],
 wallpaper:['拍立得壁纸','一到四张照片，拼成锁屏壁纸','image','green','壁纸 锁屏 拍立得 相纸 拼图 胶片 polaroid','保存高清壁纸'],
 watermark:['图片加水印','添加署名或全屏平铺文字','image','green','加水印 添加水印 署名 文字 版权 标记 日期','导出水印图片'],
 stitch:['长图拼接','横向或纵向拼接多张图片','image','green','合并 拼图','拼接图片'],
 repairVideo:['视频去水印','框选、提取白字或分段换位','video','blue','去水印 水印 修复 修补 去除 消除 擦除 角标 台标 logo','导出修补视频'],
 reverse:['视频倒放','反向播放画面和声音','video','blue','倒播 逆放 反转','倒放视频'],
 gif:['视频转 GIF','截取片段，生成循环动图','video','blue','表情包 动画','生成 GIF'],
 extract:['视频提取音频','单独保存视频中的声音','video','blue','音乐 分离 mp3 导出','提取音频'],
 rotate:['视频镜像旋转','翻转画面，调整视频方向','video','blue','水平 垂直 镜像 旋转','导出视频'],
 speed:['视频变速','加速或慢放，保持原有音调','video','blue','调速 快进 慢动作 倍速','导出视频'],
 videozip:['视频压缩','降低码率，缩小视频体积','video','blue','大小 mb 压缩视频','压缩视频'],
 audio:['音频格式转换','MP3、WAV、FLAC 互转','audio','purple','ogg m4a aac opus 音乐','转换音频'],
 trim:['音频裁剪','截取音频片段，设置淡入淡出','audio','purple','剪切 片段 铃声 音乐','裁剪音频']
};
const kinds={grid:'全部工具',video:'视频工具',image:'图片工具',audio:'音频工具',jobs:'任务记录'};
const words={video:'视频',image:'图片',audio:'音频'};
const options={
 live:{edge:1920,sound:true},convert:{format:'jpg',quality:95,bg:'#ffffff'},shrink:{format:'jpg',quality:82,edge:0,target:0,bg:'#ffffff'},
 privacy:{},repairImage:{format:'png'},repairVideo:{sound:true},stitch:{direction:'v',gap:0,edge:0,bg:'#ffffff',format:'png'},reverse:{sound:true},
 gif:{edge:540,fps:12,colors:256,loop:true},extract:{format:'mp3',bitrate:192},rotate:{mirror:'none',angle:'90',sound:true},
 speed:{speed:2,sound:true},videozip:{target:0,crf:27,edge:0,sound:true},audio:{format:'mp3',bitrate:192},trim:{format:'mp3',bitrate:192,fade:0}
};
let cfg={},view='grid',tool='',query='',selected=0,files=[],prefs={},jobs={},active='',loading=false,locked=false,mobileOn=false;
let timer,dialogMode='',noticeTimer,previewTimer;
const isNative=()=>!!window.pywebview?.api;
const local=window.YXLocal;
if(local){
 deck.convert[1]='JPG、PNG、WebP 互转';
 options.videozip.edge=1280
}
const bridge=()=>window.pywebview.api;
const busy=j=>j&&['queued','running'].includes(j.status);
const type=()=>deck[tool][2];
const limited=()=>['live','gif','trim'].includes(tool);
const supportsAI=(name=tool)=>local?(name==='repairImage'?cfg.aiPhoto:cfg.aiVideo):!!cfg.aiRepair;
const repairing=()=>tool==='repairImage'||tool==='repairVideo';
const single=()=>limited()||repairing()||tool==='watermark';
function studioDefaults(k){return ['wallpaper','watermark'].includes(k)?YXStudio.defaults(k):{...options[k]}}
const designing=()=>tool==='wallpaper'||tool==='watermark';
const collage=()=>tool==='wallpaper'||tool==='stitch';
let stageRequest=0,stageDraw=0,proofImages=[];
function cancelStudio(){
 stageRequest++;cancelAnimationFrame(stageDraw);proofImages=[]
}
function studioReady(){
 if(!designing())return true;
 try{YXStudio.validate(tool,files.length,prefs);return true}catch{return false}
}
function studioStage(){
 const wall=tool==='wallpaper',now=new Date();
 return '<div class="st-stage '+(wall?'st-wall':'st-mark')+'"><div class="st-mount"><canvas aria-label="成品预览"></canvas>'+
 (wall?'<div aria-hidden="true" class="st-lock"><i></i><span>'+esc(now.toLocaleDateString('zh-CN',{month:'long',day:'numeric',weekday:'long'}))+'</span><b>'+esc(now.toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit',hour12:false}))+'</b><u></u></div>':'')+
 '</div></div><div class="st-status"><span id="st-spec">正在生成预览…</span>'+
 (wall?'<button class="text" data-do="lockproof"></button>':'<button data-do="compare-mark" class="text">查看原图</button>')+'</div>'
}
function studioUpdate(){
 const canvas=$('.st-mount canvas');if(!canvas||!files.length)return;
 const wall=tool==='wallpaper',p=prefs,k=tool,images=proofImages;
 const [w,h]=YXStudio.dimensions(k,files[0],p),rev=++stageRequest;
 const hint=$('#st-spec'),mount=canvas.parentElement;
 const edge=Math.min(1,1440/Math.max(w,h));
 mount.style.setProperty('--st-ratio',w/h);
 mount.classList.toggle('st-device',wall&&p.lock);
 mount.classList.toggle('st-night',p.backdrop==='night');
 if(wall){
  $('.st-lock').hidden=!p.lock;
  $('[data-do="lockproof"]').textContent=p.lock?'只看壁纸':'模拟锁屏'
 }
 if(!wall)$('[data-do="compare-mark"]').textContent='查看原图';
 const msg=w+' × '+h+' px · PNG';
 hint.textContent=msg;
 cancelAnimationFrame(stageDraw);
 stageDraw=requestAnimationFrame(async()=>{
  try{
   const list=await Promise.all(images);
   if(rev!==stageRequest||!canvas.isConnected)return;
   const layer=document.createElement('canvas');
   layer.width=Math.max(1,Math.round(w*edge));layer.height=Math.max(1,Math.round(h*edge));
   await YXStudio.render(layer,k,list.length,p,async i=>list[i]);
   if(rev!==stageRequest||!canvas.isConnected)return;
   canvas.width=layer.width;canvas.height=layer.height;
   canvas.getContext('2d').drawImage(layer,0,0);
   try{YXStudio.validate(k,list.length,p)}catch(e){hint.textContent=e.message}
  }catch{if(rev===stageRequest)hint.textContent='无法预览，请重新选择照片'}
 })
}
function studioAttach(thumb){
 const wall=tool==='wallpaper';
 if(wall)alignCrops();
 proofImages=files.map(f=>{
  const img=new Image();img.src=thumb(f);
  const ready=img.decode().then(()=>img);ready.catch(()=>{});return ready
 });
 studioUpdate();
 const area=$('.st-mount');
 if(!wall)return;
 let drag=null;
 area.onpointerdown=e=>{
  if(e.button!==0||!e.isPrimary)return;
  const rect=area.querySelector('canvas').getBoundingClientRect();
  const frames=YXStudio.slots(files.length,rect.height/rect.width,!!YXStudio.clean(prefs.caption));
  for(let i=frames.length-1;i>=0;i--){
   const [x,y,s,degree]=frames[i],a=degree*Math.PI/180;
   const dx=(e.clientX-rect.left-x*rect.width)/rect.width,dy=(e.clientY-rect.top-y*rect.height)/rect.width;
   if(Math.abs(dx*Math.cos(a)+dy*Math.sin(a))>s/2||Math.abs(dy*Math.cos(a)-dx*Math.sin(a))>s*.606)continue;
   selected=i;const c=prefs.crops[i],f=files[i],side=Math.min(f.width,f.height)/c.zoom;
   drag={id:e.pointerId,x:e.clientX,y:e.clientY,a,i,origin:{...c},edge:s*rect.width*(prefs.paper==='film'? .832:.872),fx:f.width/side-1,fy:f.height/side-1};
   area.setPointerCapture(e.pointerId);
   $$('.file').forEach((f,j)=>f.classList.toggle('current',i===j));
   renderFields();break
  }
 };
 area.onpointermove=e=>{
  if(!drag||drag.id!==e.pointerId)return;
  const {x,y,a,i,origin,edge,fx,fy}=drag,dx=e.clientX-x,dy=e.clientY-y;
  const c=prefs.crops[i];
  if(fx>1e-6)c.x=YXStudio.clamp(origin.x-(dx*Math.cos(a)+dy*Math.sin(a))/edge/fx,0,1);
  if(fy>1e-6)c.y=YXStudio.clamp(origin.y-(dy*Math.cos(a)-dx*Math.sin(a))/edge/fy,0,1);
  syncCrop();studioUpdate()
 };
 area.onpointerup=area.onlostpointercapture=area.onpointercancel=()=>{drag=null}
}
function alignCrops(){
 prefs.crops=files.map(f=>prefs.crops.find(c=>c.id===f.id)||{...YXStudio.crop(),id:f.id})
}
function syncCrop(){
 const c=prefs.crops[selected];if(!c)return;
 for(const el of $$('[data-crop]')){
  el.value=Math.round(c[el.dataset.crop]*100);
  el.previousElementSibling.querySelector('output').textContent=el.value+'%'
 }
}
function studioFields(){
 const p=prefs,wall=tool==='wallpaper';
 const input=(key,title,n,tip)=>field(title+'<output id="st-count">'+YXStudio.measure(p[key])+' / '+n+'</output>',
  '<input class="st-entry" type="text" data-key="'+key+'" aria-label="'+title+'" placeholder="'+tip+'" value="'+esc(p[key])+'" maxlength="'+n*2+'">');
 if(!wall){
  const tabsHead=tabs('tab','编辑水印',[['text','文字与位置'],['style','透明度与字号']]);
  return tabsHead+(p.tab==='text'?
   input('text','水印文字',48,'例如 @我的影集')+tabs('placement','位置',[['right','右下角'],['tiled','全屏平铺'],['center','底部居中']]):
   slider('opacity','不透明度',5,100,1,'%','数值越小，文字越透明')+slider('scale','字号',1.5,10,.1,'%','按照片短边计算，长文字会自动缩小')+
   tabs('ink','文字颜色',[['light','白色'],['dark','黑色'],['cream','米黄']]))+
   '<p class="fine">按原图尺寸另存为 PNG，保留透明背景。动图只使用第一帧。</p>'
 }
 alignCrops();
 const c=p.crops[selected];
 const cropSlider=(key,label,lo,hi)=>field(label+'<output>'+Math.round(c[key]*100)+'%</output>',
  '<input type="range" min="'+lo+'" max="'+hi+'" step="1" data-crop="'+key+'" aria-label="'+label+'" value="'+Math.round(c[key]*100)+'">');
 return '<div class="st-swatches">'+tabs('paper','相纸',[['white','经典白框'],['cream','奶油相纸'],['black','暗夜黑框'],['film','复古胶片']])+'</div>'+
  tabs('backdrop','背景',[['soft','柔和纯底'],['mist','弥散氛围'],['night','深邃夜色']])+
  input('caption','底部手写配字',24,'可选，写下一句回忆')+
  '<div class="st-date">'+toggle('showDate','显示日期印记')+(p.showDate?'<input type="date" aria-label="印记日期" data-key="date" min="0001-01-01" max="9999-12-31" value="'+esc(p.date)+'">':'')+'</div>'+
  select('size','壁纸尺寸',[['phone','手机长屏 · 1440 × 3120'],['device','当前屏幕比例 · 1440 × '+Math.round(p.aspect*1440)],['portrait','9:16 · 1440 × 2560'],['tablet','平板 · 2048 × 2732']])+
  (c?'<details class="st-crop" '+(p.adjust?'open':'')+'><summary>第 '+(selected+1)+' 张 · 裁切与缩放</summary>'+
   cropSlider('zoom','缩放',100,300)+cropSlider('x','水平位置',0,100)+cropSlider('y','垂直位置',0,100)+
   button('resetcrop','还原这张照片','','text')+'</details>':'')+
  '<p class="fine">点相纸选中照片，拖动调整取景。时钟、锁屏日期和手机边框只供预览。动图只取首帧。</p>'
}
function studioInput(el){
 const key=el.dataset.key;
 if(el.dataset.crop){
  prefs.crops[selected][el.dataset.crop]=+el.value/100;syncCrop()
 }else if(key==='caption'||key==='text'){
  const n=YXStudio.measure(el.value),limit=key==='text'?48:24;
  $('#st-count').textContent=n+' / '+limit;$('#st-count').classList.toggle('st-error',n>limit)
 }else if(key==='showDate')renderFields();
 studioUpdate();renderTask()
}

let editor;
function discardEditor(){cancelStudio();editor?.destroy();editor=null}
function bytes(b){if(b<1024)return b+' B';if(b<1048576)return +(b/1024).toFixed(1)+' KB';if(b<1073741824)return +(b/1048576).toFixed(2)+' MB';return +(b/1073741824).toFixed(2)+' GB'}
function clock(sec){const cs=Math.round(Math.max(0,sec||0)*100),m=Math.floor(cs/6000),s=((cs%6000)/100).toFixed(2);return `${m.toString().padStart(2,'0')}:${s.padStart(5,'0')}`}
function facts(f){return [f.ext.toUpperCase(),f.width?`${f.width} × ${f.height}`:'',f.duration?clock(f.duration):'',bytes(f.size)].filter(Boolean).join('  ·  ')}
async function api(path,data){
 if(local)return local.api(path,data,deck);
 const res=await fetch(path,data===undefined?{}:{method:'POST',headers:{'Content-Type':'application/json','X-Yingxia':'1'},body:JSON.stringify(data)});
 let val;try{val=await res.json()}catch{throw Error('无法读取响应，请检查与电脑的连接')}
 if(!res.ok)throw Error(val.error||'请求失败');return val
}
async function aiPreview(id,options,signal){
 if(local)return local.predict(id,options,signal);
 const res=await fetch('repair-preview/'+id,{method:'POST',headers:{'Content-Type':'application/json','X-Yingxia':'1'},body:JSON.stringify(options),signal});
 if(!res.ok){
  let reason;try{reason=(await res.json()).error}catch{}
  throw Error(reason||'AI 预览失败，请缩小选区或重试')
 }
 return createImageBitmap(await res.blob())
}
function notify(s,error=false){
 const el=$('#toast');el.textContent=s;el.className=error?'bad':'';el.hidden=false;clearTimeout(noticeTimer);
 noticeTimer=setTimeout(()=>el.hidden=true,error?5400:2700)
}
function button(action,label,ic='',cls='',attrs=''){
 return `<button class="${cls}" data-do="${action}" ${attrs}>${ic?icon(ic,18):''}${label}</button>`
}
function icoBtn(act,ic,title,attrs=''){return button(act,'',ic,'small-icon',`title="${esc(title)}" aria-label="${esc(title)}" ${attrs}`)}
function badge(t){return `<span class="badge ${deck[t][3]}">${icon(t,26)}</span>`}
function rail(){
 const links=Object.entries(kinds).map(([k,n])=>`${k==='jobs'?'<hr>':''}<button data-view="${k}" class="nav ${view===k?'chosen':''}">${icon(k,20)}${n}${k==='jobs'?'<span id="count"></span>':''}</button>`).join('');
 $('#rail').innerHTML=`<button class="brand" data-view="grid"><img src="ui/mark.svg" alt=""><b>映匣</b><span>工具箱</span></button>
 <nav>${links}${isNative()?`<button data-do="folder" class="nav">${icon('folder',20)}导出文件夹</button>`:''}</nav>
 <div class="bottom">${isNative()?`<button class="nav" data-do="mobile">${icon('phone',20)}手机连接<i id="dot" class="${mobileOn?'on':''}"></i></button><button class="nav" data-do="browser">${icon('browser',20)}打开网页版</button>`:''}
 <button class="nav" data-do="help">${icon('more',20)}使用帮助</button>
 <div class="local">${icon(cfg.remote?'phone':'privacy',17)}${cfg.remote?'局域网连接':local?'本机离线处理':'仅本机处理'}<small>v1.3</small></div></div>`;
 updateCount()
}
function updateCount(){
 const n=Object.values(jobs).filter(busy).length;
 if($('#count'))$('#count').textContent=n||'';
}
function top(title,extra=''){
 return `<header>${icoBtn('menu','menu','导航','id="menu"')}<h1>${title}</h1>${extra}</header>`
}
function home(){
 rail();$('#main').scrollTop=0;
 $('#screen').innerHTML=top(kinds[view],`<span class="num" id="num"></span><label class="search">${icon('search',18)}<input type="search" id="search" placeholder="搜索工具" autocomplete="off" value="${esc(query)}"><kbd>Ctrl K</kbd></label>`)+'<div id="cards"></div>';
 $('#search').oninput=e=>{query=e.target.value;cards()};
 cards()
}
function cards(){
 const list=Object.keys(deck).filter(k=>(view==='grid'||deck[k][2]===view)&&deck[k].join(' ').toLowerCase().includes(query.trim().toLowerCase()));
 $('#num').textContent=list.length;
 const hero=list.includes('live')&&!query;
 $('#cards').innerHTML=`${hero?`<button class="hero" data-tool="live"><span class="hero-body"><span class="live-pill">${icon('live',16)} LIVE PHOTO</span>
 <strong>视频转实况</strong><span class="subhero"><span>截取喜欢的片段，</span>制作 iPhone 实况照片</span>
 <span class="primary">开始制作 ${icon('go',17)}</span></span><img src="ui/scene.svg" alt=""></button>`:''}
 <div class="cardgrid">${list.filter(t=>!hero||t!=='live').map(k=>`<button class="card" data-tool="${k}">${badge(k)}<span class="cardbody"><strong>${deck[k][0]}</strong><span>${deck[k][1]}</span></span>${icon('next',16)}</button>`).join('')}</div>
 ${list.length?'':`<div class="empty">${icon('search',40)}<b>没有找到相关工具</b>${button('resetSearch','查看全部工具','','lite')}</div>`}`;
}
function release(){
 const old=files;files=[];selected=0;active='';
 old.forEach(f=>api('remove/'+f.id,{}).catch(()=>{}))
}
function goView(k){
 if(loading){notify('请稍等，正在读取文件');return}
 discardEditor();
 if(tool){for(const m of $$('video,audio'))m.pause();stash[tool]={files,selected,prefs,active}}
 tool='';view=k;query='';closeMenu();
 if(view==='jobs'){rail();historyView()}else home()
}
const stash={};
function openTool(k){
 if(!deck[k])return;
 discardEditor();
 tool=k;active='';files=[];selected=0;prefs=studioDefaults(k);
 if(stash[k])({files,selected,prefs,active}=stash[k]);
 $('#main').scrollTop=0;
 $('#screen').innerHTML=`<header class="tooltop">${icoBtn('back','back','返回工具箱')}<h1>${deck[k][0]}</h1><button class="ghost end" data-view="jobs">${icon('jobs',17)}任务记录</button></header>
 <div class="workspace"><section class="panel inputpanel"><div class="sectionhead"><h2>${icon(type(),19)}导入${words[type()]}<span id="total"></span></h2><div id="addbar"></div></div><div id="assets"></div></section>
 <section class="panel settingpanel"><div class="sectionhead"><h2>${icon('adjust',19)}处理设置</h2>${button('reset','重置','','text')}</div>
 <div id="fields"></div><div id="path"></div><div id="task"></div></section></div>`;
 renderAssets();renderFields();renderPath();renderTask();
}
function renderPath(){
 if(!$('#path'))return;
 $('#path').innerHTML=cfg.remote||local?`<div class="dest">${icon('download',18)}完成后请保存到本机</div>`:`<div class="dest">${icon('folder',18)}<span title="${esc(cfg.dest)}">${esc(cfg.dest)}</span>${isNative()?button('dest','更改','','text'):''}</div>`
}
function renderAssets(){
 discardEditor();
 const el=$('#assets');if(!el)return;
 $('#total').textContent=files.length?` · ${files.length}`:'';
 $('#addbar').innerHTML=files.length?button('clear','清空','','muted text')+((tool==='wallpaper'&&files.length===4)?'':button('choose',single()?'更换':'添加','plus','text')):'';
 if(loading){el.innerHTML=`<div class="empty import"><b><span class="spin"></span> 正在读取文件</b><div id="upload">请稍候…</div></div>`;return}
 if(!files.length){
 const examples={image:'JPG、PNG、WebP、HEIC、AVIF 等',video:'MP4、MOV、MKV、AVI、WebM 等',audio:'MP3、M4A、WAV、FLAC、AAC 等'};
 el.innerHTML=`<button class="drop" data-do="choose"><span class="upmark">${icon('add',30)}</span><b>选择或拖入${words[type()]}${tool==='stitch'?'（至少 2 张）':tool==='wallpaper'?'（1 至 4 张）':''}</b>
 <span>${examples[type()]}</span><span class="primary">${icon('plus',18)} 选择文件</span></button>
 <div class="hint center">${icon('privacy',16)}${cfg.remote?'文件会传到已连接的电脑进行处理':'全程本地处理，原文件不会被覆盖'}</div>`;
 return
 }
 selected=Math.min(selected,files.length-1);
 const f=files[selected],src=local?local.url(f.id):'source/'+f.id;
 const thumb=x=>local?local.url(x.id,true):'source/'+x.id+'?thumb=1';
 let visual=f.kind==='image'?`<img alt="图片预览" src="${thumb(f)}">`:f.kind==='video'?`<video controls playsinline preload="metadata" poster="${thumb(f)}" src="${src}"></video>`:
 `<div class="audioview"><div class="bars">${[12,15,20,32,27,19,45,36,60,33,56,24,48,40,63,78,46,58,36,74,51,47,21,50,39,19,32,21,23,14,10].map(h=>`<i style="height:${h}px"></i>`).join('')}</div><audio controls preload="metadata" src="${src}"></audio></div>`;
 if(tool==='stitch'){
 const vertical=prefs.direction==='v';
 visual=`<div class="strip ${vertical?'vertical':''}" style="gap:${Math.min(25,prefs.gap*.2)}px;background:${prefs.bg}">${files.map(x=>`<img src="${thumb(x)}" alt="">`).join('')}</div>`
 }
 const stage=designing()?studioStage():repairing()?'<div id="repair-editor"></div>':`<div class="preview ${f.kind} ${tool==='stitch'?'collage':''}">${visual}</div>`;
 el.innerHTML=`${stage}
 <div id="mediahint" class="hint" hidden></div>
 ${limited()?rangePanel(f):''}
 <div class="filelist">${files.map((item,i)=>`<div class="file ${selected===i&&files.length>1?'current':''}"><button data-sel="${i}" class="filetitle">
 ${collage()?`<span class="index">${i+1}</span>`:icon(item.kind,20)}
 <span><strong title="${esc(item.name)}">${esc(item.name)}</strong><small>${esc(facts(item))}</small></span></button>
 ${collage()?icoBtn('up','up','上移',`data-i="${i}" ${i===0?'disabled':''}`)+icoBtn('down','down','下移',`data-i="${i}" ${i===files.length-1?'disabled':''}`):''}
 ${icoBtn('remove','close','移除',`data-i="${i}"`)}</div>`).join('')}</div>`;
 if(designing()){studioAttach(thumb);return}
 if(repairing()){
  editor=createRepairEditor({root:$('#repair-editor'),file:f,src,thumb:thumb(f),options:prefs,local,notify,changed:renderTask,
   samplePhoto:rect=>api('photo-white/'+f.id,rect),
   predict:supportsAI()?(opts,signal)=>aiPreview(f.id,opts,signal):null,
   stopPrediction:ticket=>!local&&api('stop-preview/'+f.id,{ticket}).catch(()=>{})});
  editor.attach($('#repair-settings'));
  return
 }
 const m=$('.preview video,.preview audio');
 if(m){
 m.onerror=()=>{const d=$('#mediahint');if(d){d.textContent='此编码无法直接预览，仍可导出处理结果。';d.hidden=false}};
 if(limited()){
 m.onloadedmetadata=()=>{m.currentTime=tool==='live'?prefs.cover:prefs.start};
 m.ontimeupdate=()=>{if(!m.paused&&m.currentTime>=prefs.end){m.pause();m.currentTime=prefs.start}};
 m.onplay=()=>{if(m.currentTime>=prefs.end-.03||m.currentTime<prefs.start)m.currentTime=prefs.start}
 }
 }
 transformPreview();
}
function transformPreview(){
 if(editor)editor.sound(prefs.sound!==false);
 const v=$('.preview video');
 if(!v)return;
 if(tool==='speed')v.playbackRate=Math.max(.25,Math.min(4,prefs.speed||1));
 if(tool==='rotate'){
 const angle=Number(prefs.angle),src=files[selected],w=v.clientWidth,h=v.clientHeight;
 const sw=v.videoWidth||src.width,sh=v.videoHeight||src.height;
 const scale=angle%180&&w&&h&&sw&&sh?Math.min(w/sh,h/sw)/Math.min(w/sw,h/sh):1;
 v.onloadedmetadata=transformPreview;
 v.style.transform=`rotate(${angle}deg) scale(${scale*(prefs.mirror==='h'?-1:1)},${scale*(prefs.mirror==='v'?-1:1)})`;
 if(angle||prefs.mirror!=='none'){v.controls=false;v.onclick=()=>v.paused?v.play().catch(()=>{}):v.pause()}
 else{v.controls=true;v.onclick=null}
 }
 if(Object.hasOwn(prefs,'sound'))v.muted=!prefs.sound
}
window.addEventListener('resize',()=>{if(tool==='rotate')transformPreview()});

function rangePanel(f){
 if(prefs.start===undefined){
  prefs.start=0;prefs.end=Math.min(f.duration,tool==='live'?3:tool==='gif'?5:f.duration);
  prefs.cover=+(prefs.end/2).toFixed(3)
 }
 const score=(k,label)=>`<label class="timelabel">${label}<input aria-label="${label}秒" type="number" step=".01" min="0" max="${f.duration}" data-time="${k}" value="${+prefs[k].toFixed(3)}"><span>秒</span></label>`;
 return `<div class="timeline"><div class="timeline-head"><b>选取片段</b><span id="span">${clock(prefs.end-prefs.start)}</span>${button('preview',tool==='trim'?'试听片段':'播放片段','play','text')}</div>
 <div class="timebar" style="--a:${100*prefs.start/f.duration}%;--b:${100*prefs.end/f.duration}%">
 ${['start','end'].map(k=>`<input type="range" aria-label="${k==='start'?'起点':'终点'}" min="0" max="${f.duration}" value="${prefs[k]}" step=".001" data-seek="${k}">`).join('')}</div>
 <div class="times">${score('start','开始')}${score('end','结束')}</div>
 ${tool==='live'?`<div class="cover">${score('cover','封面')}<input type="range" aria-label="选择封面" data-seek="cover" min="${prefs.start}" max="${prefs.end}" step=".01" value="${prefs.cover}"></div>`:''}</div>`
}
function adjustTime(k,value){
 let total=files[0]?.duration;
 if(!total||!Number.isFinite(value))return;
 const limit=tool==='live'?3:tool==='gif'?60:total,min=Math.min(.1,total);
 const bound=(v,a,b)=>Math.min(b,Math.max(a,v));
 let {start,end,cover}=prefs;
 if(k==='start'){
  const previous=end-start;
  start=bound(value,0,total-min);
  if(start>=end&&tool!=='trim'){end=Math.min(total,start+previous);cover=(start+end)/2}
  end=bound(end,start+min,Math.min(total,start+limit))
 }
 if(k==='end'){end=bound(value,min,total);start=bound(start,Math.max(0,end-limit),end-min)}
 if(k==='cover')cover=value;
 cover=bound(cover,start,end);
 Object.assign(prefs,{start,end,cover});
 $$('[data-time]').forEach(x=>x.value=+prefs[x.dataset.time].toFixed(3));
 $$('[data-seek]').forEach(x=>{if(x.dataset.seek==='cover'){x.min=start;x.max=end}x.value=prefs[x.dataset.seek]});
 $('.timebar').style.cssText=`--a:${start*100/total}%;--b:${end*100/total}%`;
 $('#span').textContent=clock(end-start);
 const m=$('.preview video,.preview audio');
 if(m&&!m.error){m.pause();m.currentTime=Math.min(total-.001,prefs[k])}
 if(!local&&m?.error&&m.tagName==='VIDEO'){clearTimeout(previewTimer);previewTimer=setTimeout(()=>{if(files[0])m.poster=`source/${files[0].id}?thumb=1&t=${prefs[k]}`},150)}
}
function field(label,content,hint=''){return `<div class="field"><div class="label">${label}</div>${content}${hint?`<small>${hint}</small>`:''}</div>`}
function select(key,label,vals,hint=''){
 return field(label,`<div class="select"><select aria-label="${label}" data-key="${key}">${vals.map(pair=>{
 let [v,n]=Array.isArray(pair)?pair:[pair,String(pair).toUpperCase()];
 return `<option value="${v}" ${prefs[key]==v?'selected':''}>${n}</option>`}).join('')}</select>${icon('down',15)}</div>`,hint)
}
function tabs(key,label,vals){
 return field(label,`<div class="tabs">${vals.map(([v,n])=>`<button data-keybtn="${key}" data-val="${v}" class="${prefs[key]==v?'on':''}">${n}</button>`).join('')}</div>`)
}
function slider(key,label,lo,hi,step,unit='',hint=''){
 return field(`${label}<output id="out-${key}">${prefs[key]}${unit}</output>`,`<input type="range" data-key="${key}" aria-label="${label}" min="${lo}" max="${hi}" step="${step}" value="${prefs[key]}" data-unit="${unit}">`,hint)
}
function num(key,label,lo,hi,unit,hint='',step=1){
 return field(label,`<div class="numbox"><input type="number" data-key="${key}" aria-label="${label}" min="${lo}" max="${hi}" value="${prefs[key]||''}" step="${step}" placeholder="${lo===0?'不限制':''}"><span>${unit}</span></div>`,hint)
}
function toggle(key,label){return `<label class="toggle">${label}<input type="checkbox" data-key="${key}" ${prefs[key]?'checked':''}><i></i></label>`}
function notice(str){return `<div class="note">${str}</div>`}

function renderFields(){
 const el=$('#fields');if(!el)return;
 const p=prefs;let html='';
 const imageTypes=local?['jpg','png','webp','bmp','tiff','gif']:['jpg','png','webp','heic','avif','bmp','tiff','gif'];
 const audioTypes=['mp3','m4a','wav','flac','aac','ogg','opus'];
 switch(tool){
 case 'live':
  html=notice('选取最长 3 秒的视频，拖动封面滑块选择静止时显示的画面。')+
   select('edge','最长边',[[1280,'1280 px'],[1920,'1920 px · 推荐'],...(local?[]:[[2560,'2560 px'],[3840,'3840 px']])],'按原比例缩小，不放大画面')+
   toggle('sound','保留原声')+'<p class="fine">导出同名 JPG + MOV。通过支持实况配对的方式一起导入相册，分开保存会变成两个文件。</p>';
  break;
 case 'convert':case 'shrink':
  html=select('format','输出格式',tool==='convert'?imageTypes:['jpg','webp']);
  if(tool==='shrink')html+=num('target','目标大小（可选）',0,102400,'KB','留空时按画质压缩。填入后可能缩小尺寸。')+num('edge','最长边（可选）',0,24000,'px');
  if(['jpg','heic','webp','avif'].includes(p.format))html+=slider('quality','输出画质',20,100,1,'%');
  if(['jpg','bmp'].includes(p.format))html+=tabs('bg','透明区域填充',[['#ffffff','白色'],['#101828','深色']]);
  if(files.some(f=>f.frames>1)||local&&files.some(f=>['tiff','tif','webp','avif','png','heic','heif'].includes(f.ext)))html+=notice('如有动图或多页图片，只处理第一帧。');
  break;
 case 'wallpaper':case 'watermark':html=studioFields();break;
 case 'repairImage':case 'repairVideo':
  html=supportsAI()?'<div class="rx-ai">'+toggle('aiRepair','AI 自然修补')+
   '<small>'+(tool==='repairVideo'?(local?'先用 2–3 秒短片试效果。AI 最长 30 秒、900 帧，复杂运动处理较慢，导出会参考相邻帧。':'先暂停看单帧，导出会参考相邻帧。建议先试短片。'):(local?'首次加载模型需要一点时间。':'')+'白色水印可先「提取白字」，保留字缝细节。')+'</small></div>':'';
  html+='<div id="repair-settings"></div>';
  if(tool==='repairImage'){
   html+=select('format','输出格式',[['png','PNG · 保留透明背景'],['jpg','JPG · 透明区域填白'],['webp','WebP']]);
   if(files.some(f=>f.frames>1||local&&['tiff','tif','webp','avif','png','heic','heif'].includes(f.ext)))html+='<p class="fine">动图或多页图片只处理第一帧。</p>'
  }else html+=toggle('sound','保留原声')+'<p class="fine">导出完整 MP4 视频，选区按画面位置固定。</p>';
  html+=notice(supportsAI()?'AI 根据周围画面推测遮挡内容，可能出现偏差。请仅处理自有或已获授权的素材。':'适合背景简单的小水印。遮挡的内容会用周围像素补齐，复杂纹理可能留痕。请仅处理自有或已获授权的素材。');
  break;
 case 'privacy':
  if(files.length){
   const n=files.filter(f=>f.exif).length,gps=files.filter(f=>f.gps).length;
   html=`<div class="privacycount"><b>检出 EXIF · ${n} 张</b><span>检出 GPS · ${gps} 张</span></div>`
  }
  html+=notice('移除 EXIF、GPS、设备型号、拍摄时间和原有备注。按正确方向保存图片。')+
   '<p class="fine">普通正向 JPEG 保留原始画面数据，其他格式可能重新编码。请自行检查画面中的人脸、文字和水印。</p>';
  break;
 case 'stitch':
  html=tabs('direction','拼接方向',[['v','纵向长图'],['h','横向长图']])+slider('gap','图片间隔',0,100,1,' px')+
   select('format','输出格式',['png','jpg','webp'])+select('bg','背景颜色',[['#ffffff','白色'],['#101828','深色'],['#eeeeee','浅灰色'],...(p.format==='jpg'?[]:[['transparent','透明']])])+
   num('edge',p.direction==='v'?'统一宽度':'统一高度',0,8192,'px','默认按最小尺寸对齐。用列表箭头调整顺序。');
  break;
 case 'reverse':html=toggle('sound','同时倒放声音')+notice('输出 MP4。长视频会分段倒放，请预留足够的临时磁盘空间。');break;
 case 'gif':
  html=select('edge','最长边',[320,480,540,720,960,1080,1440].map(v=>[v,v+' px']))+
   slider('fps','帧率',1,30,1,' fps')+select('colors','颜色数',[64,128,256])+toggle('loop','循环播放')+
   notice('可截取最长 60 秒。降低帧率或尺寸可以减小文件。');break;
 case 'extract':case 'audio':case 'trim':
  html=select('format','输出格式',audioTypes);
  if(!['wav','flac'].includes(p.format))html+=select('bitrate',p.format==='ogg'?'参考码率':'音频码率',[64,96,128,160,192,256,320].map(v=>[v,v+' kbps']));
  if(tool==='trim')html+=slider('fade','淡入和淡出',0,5,.1,' 秒','两端分别应用，最长为片段的一半。');
  if(tool==='extract'&&files.some(f=>!f.hasAudio))html+=notice('有视频不含音轨，无法提取声音。');
  break;
 case 'rotate':
  html=tabs('mirror','镜像方式',[['none','不镜像'],['h','左右'],['v','上下']])+tabs('angle','顺时针旋转',[['0','0°'],['90','90°'],['180','180°'],['270','270°']])+toggle('sound','保留原声')+
   notice('先镜像，再旋转。点击画面可播放或暂停。输出 MP4。');break;
 case 'speed':
  html=slider('speed','播放速度',.25,4,.05,'×')+`<div class="quick">${[.5,1,1.5,2,3,4].map(v=>`<button data-keybtn="speed" data-val="${v}">${v}×</button>`).join('')}</div>`+
   toggle('sound','保留声音与音调')+notice('速度小于 1 时慢放，大于 1 时加速。输出 MP4。');break;
 case 'videozip':
  html=num('target','目标大小（可选）',0,102400,'MB','留空时按画质压缩。指定大小时会编码两遍，结果可能略有偏差。',.01)+
   select('edge','最长边',[...(local?[]:[[0,'原始分辨率'],[3840,'3840 px']]),[1920,'1920 px'],[1280,'1280 px'],[960,'960 px'],[640,'640 px']])+
   select('crf','画质偏好',[[20,'高画质'],[24,'清晰'],[27,'均衡 · 推荐'],[31,'较小体积'],[36,'优先压缩']],'指定目标大小后此项不生效。')+toggle('sound','保留原声');break
 }
 if(local&&tool==='privacy')html+=notice('检测只扫描文件开头，未检出时仍可清理。非 JPEG 图片另存为 PNG。动图和多页图片只保留首帧。');
 if(local&&['speed','rotate','reverse','live','videozip','gif','repairVideo'].includes(tool))html+='<p class="fine">离线版适合短片，视频最长边最多 1920 px。处理大文件建议使用 Windows 版。</p>';
 el.innerHTML=html;
 if(editor)editor.attach($('#repair-settings'));
 if(tool==='videozip')$('[data-key="crf"]').disabled=!!p.target;
 if(type()==='video'&&files.length&&files.every(f=>!f.hasAudio)&&$('[data-key=sound]')){$('[data-key=sound]').checked=false;$('[data-key=sound]').disabled=true}
}

function summary(j,full=false){
 const total=j.results.reduce((sum,r)=>sum+r.size,0);
 const diff=j.inputBytes?Math.round((1-total/j.inputBytes)*100):0;
 const saving=['shrink','videozip'].includes(j.tool)&&!j.errors.length;
 const status=busy(j)?`<div class="progress"><div style="width:${j.progress}%"></div></div><div class="state"><span>${esc(j.message)} · ${j.progress}%</span>${button('cancel','取消','','text muted',`data-id="${j.id}"`)}</div>`:
 `<div class="state ${j.status}">${icon(j.status==='done'?'check':j.status==='cancelled'?'close':'more',17)}<b>${esc(j.message)}</b>
 ${total?`<span>${saving?bytes(j.inputBytes)+' → ':''}${bytes(total)}</span>`:''}</div>
 ${saving&&total?`<div class="fine">${diff>0?'已节省 '+diff+'% 空间':'原文件已较小，可降低画质或尺寸后重试。'}</div>`:''}`;
 const errs=j.errors.map(e=>`<div class="errorline">${esc(e.name)} · ${esc(e.reason)}</div>`).join('');
 const result=total&&!busy(j)?`<div class="rowbtn">
 ${isNative()?button('show','打开文件夹','folder','lite',`data-id="${j.results[0].id}"`):
 `<a class="lite" download href="${j.results.length===1?'file/'+j.results[0].id:'zip/'+j.id}">${icon('download',17)}${j.results.length===1?'下载结果':'打包下载'}</a>`}
 ${!full?button('detail',j.tool==='live'?'预览实况':'查看详情','','text',`data-id="${j.id}"`):''}</div>`:'';
 return `<div class="summary">${status}${errs}${result}</div>`
}
function renderTask(){
 const el=$('#task');if(!el||!tool)return;
 const j=jobs[active];
 el.innerHTML=(j?summary(j):'')+(busy(j)?'':button('run',deck[tool][5]+(files.length>1&&!collage()?`（${files.length} 项）`:''),'go','primary execute',!files.length||loading||locked||!studioReady()||repairing()&&(!prefs.regions?.length||prefs.regions.some(z=>z.white&&!z.ink))||tool==='stitch'&&files.length<2?'disabled':''))
}
function historyView(){
 $('#screen').innerHTML=top('任务记录',local?button('clearResults','清理已结束任务','','ghost end'):'<span class="subtitle">仅保留本次运行记录</span>')+'<div id="history"></div>';
 updateHistory()
}
function updateHistory(){
 if(!$('#history'))return;
 const list=Object.values(jobs).sort((a,b)=>b.created-a.created);
 if(local)$('[data-do=clearResults]').disabled=!list.some(j=>!busy(j));
 $('#history').innerHTML=list.map(j=>`<section class="panel historyitem">${badge(j.tool)}<div class="hbody"><div><strong>${j.title}</strong><small>${new Date(j.created).toLocaleTimeString('zh-CN',{hour12:false})}</small></div><div class="fine">${esc(j.name)}${j.count>1?` 等 ${j.count} 个文件`:''}</div></div>${summary(j)}</section>`).join('')||`<div class="empty">${icon('jobs',44)}<b>暂无处理任务</b>${button('resetSearch','查看全部工具','','lite')}</div>`
}
async function refresh(){
 clearTimeout(timer);
 try{
 const old=jobs;jobs=await api('jobs');updateCount();
 if(view==='jobs'&&!tool)updateHistory();
 if(active&&JSON.stringify(jobs[active])!==JSON.stringify(old[active]))renderTask();
 for(const [key,j] of Object.entries(jobs)){
 if(busy(old[key])&&!busy(j)&&active!==key)notify(j.title+' · '+j.message,j.status==='error')
 }
 }catch(e){if(Object.values(jobs).some(busy))notify('无法连接处理服务，请检查网络',true)}
 finally{timer=setTimeout(refresh,Object.values(jobs).some(busy)?480:5000)}
}
async function submit(){
 if(!files.length||locked||loading||busy(jobs[active]))return;
 if(designing())YXStudio.validate(tool,files.length,prefs);
 if(repairing()){if(!editor)throw Error('请先选择文件');editor.validate()}
 for(const e of $$('#fields input[type=number]'))if(!e.reportValidity())return;
 locked=true;renderTask();
 try{
  const k=tool;
  const result=await api('jobs',{tool:k,files:files.map(f=>f.id),options:prefs});
  if(tool===k)active=result.id;else if(stash[k])stash[k].active=result.id;
  await refresh()
 }finally{locked=false;renderTask()}
}
async function upload(list){
 const incoming=[],errors=[];
 if(local){
  for(const [i,f] of list.entries()){
   const update=(progress,text)=>{if($('#upload'))$('#upload').textContent=`${i+1} / ${list.length} · ${text||f.name}`};
   update();
   try{incoming.push(await local.add(f,update))}catch(e){errors.push(f.name+' · '+e.message)}
  }
  return {files:incoming,errors}
 }
 for(const [i,f] of list.entries()){
  const el=$('#upload');if(el)el.textContent=`${i+1} / ${list.length} · ${f.name}`;
  try{
   const item=await new Promise((resolve,reject)=>{
    const req=new XMLHttpRequest();
    req.open('POST','add?name='+encodeURIComponent(f.name));
    req.setRequestHeader('X-Yingxia','1');req.responseType='json';
    req.upload.onprogress=e=>{if(el&&e.lengthComputable)el.textContent=`${i+1} / ${list.length} · ${Math.round(e.loaded/e.total*100)}%`};
    req.onload=()=>req.status===200?resolve(req.response):reject(Error(req.response?.error||'文件无法读取'));
    req.onerror=()=>reject(Error('连接中断，请重试'));
    req.send(f)
   });
   incoming.push(item)
  }catch(e){errors.push(f.name+' · '+e.message)}
 }
 return {files:incoming,errors}
}
async function ingest(list,native=false){
 if(!tool||loading)return;
 if(tool==='wallpaper'&&files.length>=4){notify('最多 4 张照片，请先移除一张');return}
 if(!native&&tool==='wallpaper'&&list.length>4-files.length){
  list=list.slice(0,4-files.length);notify('拍立得壁纸最多 4 张，已按选择顺序取前几张')
 }
 if(!native&&(!list.length||list.length>100)){if(list.length)notify('每批最多 100 个文件',true);return}
 loading=true;renderAssets();renderTask();
 try{
 const data=native?await bridge().pick(type()):await upload(list);
 const good=[],errors=data.errors;
 for(const f of data.files){
  if(f.kind!==type()||(single()&&good.length>0)||(!single()&&files.length+good.length>=(tool==='wallpaper'?4:100))){
   errors.push(f.name+' · '+(f.kind!==type()?'类型不匹配':single()?'此工具每次选择一个文件':tool==='wallpaper'?'壁纸最多 4 张':'一次最多 100 个文件'));
   api('remove/'+f.id,{}).catch(()=>{});continue
  }
  good.push(f)
 }
 if(good.length){
  if(single()){release();delete prefs.start;delete prefs.end;delete prefs.cover;delete prefs.regions}
  files.push(...good);active='';selected=files.length-good.length;
 }
 if(errors.length)notify(errors.slice(0,2).join('\n')+(errors.length>2?' 等 '+errors.length+' 项':''),true)
 }finally{loading=false;renderAssets();renderFields();renderTask()}
}
function choose(){
 if(isNative())return ingest([],true);
 const e=$('#choose');e.accept=cfg.types[type()].map(s=>'.'+s).join(',')+','+type()+'/*';e.multiple=!single();e.value='';e.click()
}
let clearPreview=()=>{};
$('#modal').addEventListener('close',()=>{clearPreview();dialogMode=''});
function modal(title,body,mode=''){
 clearPreview();
 const d=$('#modal');dialogMode=mode;
 d.innerHTML=`<div class="sectionhead"><h2>${title}</h2>${icoBtn('close','close','关闭')}</div><div class="modalbody">${body}</div>`;
 if(!d.open)d.showModal();
 d.scrollTop=0;
}
function previewResult(j){
 const panel=$('#output-preview');
 if(!panel)return;
 const files=j.results;
 const urls=[],ctrl=new AbortController();
 clearPreview=()=>{
  ctrl.abort();
  for(const m of panel.querySelectorAll('audio, video')){m.pause();m.removeAttribute('src');m.load()}
  for(const u of urls)URL.revokeObjectURL(u);
  panel.replaceChildren();
  clearPreview=()=>{};
 };
 const src=async (f,mime)=>{
  if(!local&&!mime)return 'file/'+f.id;
  const blob=local?local.blob(f.id):await fetch('file/'+f.id,{signal:ctrl.signal}).then(r=>{
   if(!r.ok)throw Error('结果已移动');return r.blob()
  });
  if(!blob||ctrl.signal.aborted)throw Error('预览已结束');
  const url=URL.createObjectURL(mime?blob.slice(0,blob.size,mime):blob);
  urls.push(url);return url
 };
 const fallback=()=>{if(!ctrl.signal.aborted)panel.innerHTML='<p class="fine">当前设备无法预览成品，请保存后在本机查看。</p>'};
 const render=async()=>{
  if(j.tool==='live'){
   const jpg=files.find(f=>/\.jpg$/i.test(f.name)),mov=files.find(f=>/\.mov$/i.test(f.name));
   if(!jpg||!mov)return;
   panel.innerHTML='<button class="live-output" aria-label="播放实况" disabled><img alt="实况封面"><video playsinline preload="auto"></video><span>'+icon('live',15)+'<b>正在加载</b></span></button>';
   const btn=panel.querySelector('button'),im=btn.querySelector('img'),v=btn.querySelector('video'),label=btn.querySelector('b');
   const labelFor=playing=>{
    btn.classList.toggle('playing',playing);
    label.textContent=playing?'点击停止':'点击播放';
    btn.setAttribute('aria-label',playing?'停止实况':'播放实况')
   };
   const [photo,clip]=await Promise.all([src(jpg,'image/jpeg'),src(mov,'video/mp4')]);
   if(ctrl.signal.aborted)return;
   im.onerror=fallback;im.src=photo;
   v.onerror=()=>{btn.disabled=true;labelFor(false);label.textContent='仅预览封面'};
   v.onended=()=>labelFor(false);
   v.onplaying=()=>labelFor(true);
   btn.onclick=()=>{
    if(!v.paused){v.pause();labelFor(false);return}
    v.currentTime=0;v.play().catch(()=>{if(!ctrl.signal.aborted&&v.error)v.onerror()})
   };
   v.src=clip;btn.disabled=false;labelFor(false);
   return
  }
  if(files.length!==1)return;
  const f=files[0],ext=f.name.split('.').pop().toLowerCase();
  const tag=['jpg','jpeg','gif','png','webp','bmp','avif'].includes(ext)?'img':ext==='mp4'?'video':['mp3','m4a','wav','flac','ogg','opus','aac'].includes(ext)?'audio':'';
  if(!tag)return;
  const el=document.createElement(tag);
  if(tag==='img')el.alt='成品预览';
  else{el.controls=true;el.setAttribute('playsinline','');el.preload='metadata'}
  el.onerror=fallback;
  const path=await src(f);if(!ctrl.signal.aborted){panel.append(el);el.src=path}
 };
 render().catch(fallback)
}
function detail(j){
 if(!j)return;
 editor?.pause();$('.preview video,.preview audio')?.pause();
 modal(j.title,'<div id="output-preview"></div>'+summary(j,true)+`<p class="fine">${esc(j.folder)}</p>`+j.results.map(r=>`<div class="outrow"><span>${esc(r.name)}<small>${bytes(r.size)}</small></span>${isNative()?icoBtn('show','folder','打开文件夹',`data-id="${r.id}"`):`<a aria-label="下载 ${esc(r.name)}" href="file/${r.id}" download>${icon('download')}</a>`}</div>`).join('')+(j.tool==='live'?liveHelp:''));
 previewResult(j)
}
const liveHelp='<h3>怎样导入 iPhone 实况照片？</h3><p>如果下载的是 ZIP，请先解压。保留同名 JPG 和 MOV。请勿分别保存到相册，也不要清除实况封面的 EXIF。</p><p>Windows 上使用支持「导入实况照片」的工具，一次选择同一组文件。若已使用爱思助手，可在「照片 → 相机胶卷 → 导入实况照片」中添加这一对文件。</p><p>也可以在 Mac 的「照片」中同时导入两份文件，确认实况标志后再用 iCloud 照片同步。</p><p>预览用于核对画面。实际识别取决于系统和导入方式，不能保证可用作动态锁屏壁纸。</p>';
function help(){
 modal('使用帮助',`<h3>选择工具，添加文件，调整参数</h3><p>${cfg.remote?'文件经局域网发送到电脑处理，请在断开前下载结果。':'所有工具在本机运行。输出另存为新文件，遇到同名文件自动编号。可在任务记录中查看本次处理进度。'}</p>
 <p>实况、GIF、音频裁剪、加水印和去水印每次选择一个文件。拍立得壁纸可以添加 1 至 4 张图片，其他工具一次最多选择 100 个文件。浏览器可能无法预览某些编码，但仍可以尝试导出。</p>${liveHelp}
 <h3>压缩和清理隐私</h3><p>数字越小的目标体积通常会损失更多细节，视频目标值为估算值。清理 EXIF 不会移除画面和文件名里的个人信息。</p>
 <h3>局部去水印</h3><p>请仅处理有权编辑的素材。图片可以框选、用画笔涂抹，或在框选后点「提取白字」保留字间细节。点击「前后对比」查看局部效果。视频中途换位置时，停在新位置出现的第一帧，点「从当前帧换位置」，再拖动新框。固定白字可在分段后逐框点击「提取白字」。绿色表示字迹附近的修补范围，百分比表示选框中的面积占比。改动选框或时间后需要重新提取，也可改用整框。不会自动追踪移动水印。预览按缩小画面估算，请保存后检查成品。</p>
 <h3>拍立得壁纸与图片加水印</h3><p>点选相纸，拖动照片或打开「裁切与缩放」调整取景。锁屏时间和手机边框只供预览。加水印时输入文字，切换「透明度与字号」调整深浅。两种工具均另存 PNG。</p>
 ${cfg.aiPhoto?'<h3>AI 自然修补</h3><p>本机 LaMa 模型支持图片和短视频。首次预览会加载模型，复杂纹理可能与原图不同，视频请先试几秒。可随时切回快速模式。</p>':cfg.aiRepair?'<h3>AI 自然修补</h3><p>使用本机 LaMa 模型，首次预览需要加载。视频请先试短片，运动和细纹理可能产生重影或闪烁。可关闭 AI 切换到快速模式。</p>':''}
 <h3>映匣 1.3</h3><p>${local?'此版本全部在设备上处理。请及时保存结果，离开或刷新后任务会被清空。图片支持读取 HEIC，输出 JPG、PNG、WebP、BMP、TIFF、GIF。采用 FFmpeg.wasm、libheif 和 fflate。':'基于 FFmpeg、Pillow 和 WebView2 构建。使用手机连接时，请仅在可信的私人 Wi-Fi 下分享本次访问码。'}</p>`)
}
async function mobile(op='state'){
 const s=await bridge().mobile(op,$('#addr')?.value||'');
 if(s.error){notify(s.error,true);return}
 mobileOn=s.active;$('#dot')?.classList.toggle('on',mobileOn);
 const text=s.active?
 `<div class="pair"><img src="data:image/png;base64,${s.qr}" alt="本次连接二维码"><b>手机与电脑连接同一 Wi-Fi 后扫码</b><p>也可用手机浏览器打开下方地址</p><code>${esc(s.url)}</code>
 <p>地址仅供本人使用，持有地址的人可以访问本次手机任务。关闭弹窗后连接仍然有效。请下载成品后再断开。</p>${button('stop','断开手机连接','','lite')}</div>`:
 `<p>手机或平板扫码后可在浏览器中使用全部工具，无需安装。处理期间请保持电脑和映匣开启。</p>
 ${s.addresses.length?`<h3>选择电脑局域网地址</h3><select id="addr">${s.addresses.map(a=>`<option>${esc(a)}</option>`).join('')}</select>
 <p>仅在可信的私人网络中开启。手机文件通过局域网明文传输并暂存在电脑上。单文件上限 2 GB。断开连接后清理手机临时文件。</p>${button('connect','开启连接','phone','primary')}`:'<p>未检测到局域网地址，请先连接 Wi-Fi 或网线。</p>'}`;
 modal('手机连接',text,'mobile')
}
function closeMenu(){$('#rail').classList.remove('open');$('#shade').hidden=true}

async function action(b){
 const d=b.dataset,k=d.keybtn,i=+d.i;
 if(d.view)return goView(d.view);
 if(d.tool)return openTool(d.tool);
 if(d.sel!==undefined){selected=+d.sel;if(designing())renderFields();return renderAssets()}
 if(k){
 prefs[k]=typeof prefs[k]==='number'?+d.val:d.val;
 renderFields();if(designing()){studioUpdate();renderTask();return}if(tool==='stitch')renderAssets();transformPreview();return
 }
 switch(d.do){
 case 'lockproof':prefs.lock=!prefs.lock;studioUpdate();break;
 case 'resetcrop':Object.assign(prefs.crops[selected],YXStudio.crop());syncCrop();studioUpdate();break;
 case 'compare-mark':{
  if(b.textContent==='查看原图'){
   const rev=++stageRequest,im=await proofImages[0];
   if(rev===stageRequest&&b.isConnected){
    const c=$('.st-mount canvas'),ctx=c.getContext('2d');
    ctx.clearRect(0,0,c.width,c.height);ctx.drawImage(im,0,0,c.width,c.height);b.textContent='查看水印'
   }
  }else{b.textContent='查看原图';studioUpdate()}break
 }
 case 'back':return goView(view);
 case 'menu':$('#rail').classList.add('open');$('#shade').hidden=false;break;
 case 'resetSearch':return goView('grid');
 case 'choose':return choose();
 case 'reset':prefs=studioDefaults(tool);renderAssets();renderFields();renderTask();break;
 case 'clear':if(!loading){release();delete prefs.start;delete prefs.regions;renderAssets();renderFields();renderTask()}break;
 case 'remove':{
  const old=files.splice(i,1)[0];if(old)api('remove/'+old.id,{}).catch(()=>{});
  selected=Math.max(0,Math.min(selected,files.length-1));active='';if(!files.length){delete prefs.start;delete prefs.regions}
  renderAssets();renderFields();renderTask();break}
 case 'up':case 'down':{
  const j=i+(d.do==='up'?-1:1);
  if(j>=0&&j<files.length){[files[i],files[j]]=[files[j],files[i]];selected=j;active='';renderAssets();if(designing())renderFields()}break}
 case 'run':return submit();
 case 'cancel':await api('cancel/'+d.id,{});return refresh();
 case 'folder':case 'show':if(!(await bridge().show(d.id||'')))notify('文件夹已移动或删除',true);break;
 case 'browser':await bridge().browser();break;
 case 'dest':cfg.dest=await bridge().folder();renderPath();break;
 case 'detail':return detail(jobs[d.id]);
 case 'clearResults':{
  if(!local||local.saving()){notify('请先完成保存');return}
  const ids=Object.keys(jobs).filter(id=>!busy(jobs[id]));
  if(!ids.length)return;
  const confirm=button('forget','确认清理','','primary')+button('close','取消','','ghost');
  modal('清理已结束任务？','<p>将移除这 '+ids.length+' 条记录和对应的临时结果。已保存到设备的文件和原始素材不受影响。请先保存需要的结果。</p><div class="rowbtn">'+confirm+'</div>');
  $('#modal [data-do=forget]').dataset.ids=JSON.stringify(ids);break
 }
 case 'forget':{
  if(!local||local.saving())return;
  const ids=JSON.parse(d.ids);
  await Promise.all(ids.map(id=>api('forget/'+id,{})));
  $('#modal').close();await refresh();notify('已清理 '+ids.length+' 条记录');break
 }
 case 'close':$('#modal').close();break;
 case 'mobile':return mobile();
 case 'connect':b.disabled=true;try{await mobile('start')}finally{b.disabled=false}break;
 case 'stop':return modal('断开手机连接？','<p>手机上正在处理的任务将停止，未下载的结果将被清理。</p>'+button('stopNow','确认断开','','primary')+button('mobile','返回','','ghost'));
 case 'stopNow':await bridge().mobile('stop','');$('#modal').close();mobileOn=false;rail();break;
 case 'help':closeMenu();return help();
 case 'preview':{
   const m=$('.preview video,.preview audio');if(!m)return;
   if(!m.paused){m.pause();return}
   if(m.error){notify('当前格式暂时不支持播放',true);return}
   m.currentTime=prefs.start;await m.play();break}
 }
}
document.addEventListener('click',e=>{
 const download=e.target.closest('a[download]');
 if(local&&download&&/^(file|zip)\//.test(download.getAttribute('href'))){
  e.preventDefault();local.download(download.getAttribute('href'),notify).catch(e=>notify(e.message,true));return
 }
 const b=e.target.closest('button');
 if(b)action(b).catch(err=>notify(err.message,true));
 if(e.target.id==='shade')closeMenu()
});
$('#choose').onchange=e=>{
 const sources=Array.from(e.target.files);e.target.value='';
 ingest(sources).catch(e=>notify(e.message,true))
};
document.addEventListener('toggle',e=>{if(tool==='wallpaper'&&e.target.matches?.('.st-crop')&&e.target.isConnected)prefs.adjust=e.target.open},true);
document.addEventListener('input',e=>{
 const x=e.target,k=x.dataset.key;
 if(x.dataset.seek)return adjustTime(x.dataset.seek,+x.value);
 if(x.dataset.crop&&designing())return studioInput(x);
 if(!k)return;
 prefs[k]=x.type==='checkbox'?x.checked:typeof prefs[k]==='number'?+x.value:x.value;
 if(k==='format'&&prefs.format==='jpg'&&prefs.bg==='transparent')prefs.bg='#ffffff';
 if(x.type==='range')$('#out-'+k).textContent=prefs[k]+x.dataset.unit;
 if(designing())return studioInput(x);
 if(k==='target'&&tool==='videozip')$('[data-key="crf"]').disabled=!!prefs.target;
 if(k==='format')renderFields();
 if(k==='aiRepair')editor?.changeAI();
 if(k==='speed'||k==='sound')transformPreview();
 if(tool==='stitch')renderAssets()
});
document.addEventListener('change',e=>{const x=e.target;if(x.dataset.time)adjustTime(x.dataset.time,+x.value)});
document.addEventListener('dragover',e=>{e.preventDefault();if(tool)$('#assets')?.classList.add('dragging')});
document.addEventListener('dragleave',e=>{if(!e.relatedTarget)$('#assets')?.classList.remove('dragging')});
document.addEventListener('drop',e=>{
 e.preventDefault();$('#assets')?.classList.remove('dragging');
 if($('#modal').open)return;
 if(!tool){notify('请先选择一个工具');return}
 ingest(Array.from(e.dataTransfer.files)).catch(e=>notify(e.message,true))
});
document.addEventListener('keydown',e=>{
 if($('#modal').open)return;
 if(e.ctrlKey&&e.key.toLowerCase()==='k'){e.preventDefault();if(!$('#search'))goView('grid');$('#search')?.focus()}
 if(e.key==='Escape'&&!loading){
 if($('#rail').classList.contains('open'))closeMenu();
 else if(tool)goView(view);else if(query)goView(view)
 }
});
if(local){
 window.yxBack=()=>{
  if($('#modal').open){$('#modal').close();return 1}
  if($('#rail').classList.contains('open')){closeMenu();return 1}
  if(loading){notify('正在读取素材');return 1}
  if(tool||view!=='grid'||query){goView(tool?view:'grid');return 1}
  return local.working()?3:local.hasResults()?2:0
 };
 if(!local.android)window.addEventListener('beforeunload',e=>{if(local.working()){e.preventDefault();e.returnValue=''}});
}
async function init(){
 try{
 cfg=await api('info');
 for(const name of ['repairImage','repairVideo'])if(supportsAI(name)){
  deck[name][1]=name==='repairImage'?'AI 自然修补、画笔与白字提取':'AI 自然修补、白字与分段换位';
  deck[name][4]+=' ai AI 自然修补 智能消除'
 }
 home();refresh();
 window.addEventListener('pywebviewready',()=>{rail();renderPath();renderTask()})
 }catch(e){$('#screen').innerHTML='<div class="empty">连接失败，请重新打开映匣。</div>'}
}
init();
})();
