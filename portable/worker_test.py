import sys, json, time, traceback
from pathlib import Path
from playwright.sync_api import sync_playwright
from bundle import tokens,here
sample=here.parent/'windows'/'test'
dest=here/'results';dest.mkdir(exist_ok=True)
pg=here/'testworker.html'
pg.write_text("""<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'wasm-unsafe-eval' blob:; worker-src blob:; connect-src 'none'; object-src 'none'"></head><body><input type="file" multiple>"""+tokens()+r"""
<script>
let worker=new Worker(URL.createObjectURL(new Blob([document.querySelector('#worker-code').textContent],{type:'text/javascript'})));
let n=0, store=[],last=[];
const ask=data=>new Promise((res,rej)=>{
 const timer=setTimeout(()=>{worker.terminate();rej(Error('worker timed out'))},25000);
 let lastNote='';
 worker.onerror=e=>rej(Error(e.message));
 worker.onmessage=({data:d})=>{
 if(d.progress!==undefined){if(lastNote!==d.message){console.log(d.message);lastNote=d.message}return};
 clearTimeout(timer);
 if(d.error)rej(Error(d.error));else res(d.answer)
 };
 worker.postMessage({id:++n,...data})
});
async function addAll(){
 const files=[...document.querySelector('input').files];let out=[];
 for(const f of files){
  try{
  const info=await ask({op:'inspect',file:f});
  delete info.preview;Object.assign(info,{ext:f.name.split('.').pop().toLowerCase(),name:f.name,size:f.size});
  store.push({info,file:f});out.push(info);
  }catch(e){store.push(null);out.push({issue:e.message})}
 }
 return out
}
async function doJob([tool,index,options]){
 let items=(Array.isArray(index)?index:[index]).map(i=>store[i]);
 const raws=await ask({op:'job',items,tool,options});
 last=raws;return raws.map(x=>[x.ext,x.blob.size])
}
</script></body></html>""",encoding='utf-8')
with sync_playwright() as pp:
 browser=pp.chromium.launch(channel='chrome',headless=True)
 p=browser.new_page(offline=True)
 p.on("pageerror",lambda e:print('pageerror',e))
 p.on("console",lambda m:print('log',m.text[:160],flush=True))
 p.goto(pg.as_uri())
 print('init',p.evaluate("ask({op:'init',binary:document.getElementById('core-bytes').textContent})"),flush=True)
 files=[sample/'样例 01.mp4',sample/'sound.wav',sample/'照片 一个.jpg',sample/'透明图.png',next((sample/'成品').glob('*.heic'))]
 p.set_input_files('input',files)
 info=p.evaluate('addAll()')
 print('info',info,flush=True)
 jobs=[
  ['live',0,dict(start=.25,end=3.25,cover=1.60,edge=1920,sound=True)],
  ['live',0,dict(start=0,end=2.5,cover=2.5,edge=1280,sound=False)],
  ['reverse',0,dict(sound=True)],['rotate',0,dict(mirror='h',angle='90')],
  ['speed',0,dict(speed=.25)],['videozip',0,dict(crf=27,edge=0,target=.22)],
  ['gif',0,dict(start=.2,end=1.5,edge=320,fps=12,colors=256,loop=True)],
  ['extract',0,dict(format='mp3',bitrate=192)],
  ['trim',1,dict(format='wav',start=.5,end=2.1,fade=.25)],
  *[['audio',1,dict(format=x,bitrate=192)] for x in ['mp3','m4a','aac','ogg','opus','flac','wav']],
  ['convert',4,dict(format='jpg',quality=96)],
  ['shrink',2,dict(format='jpg',target=10,quality=90)],
  ['stitch',[2,3],dict(direction='v',gap=8,edge=0,bg='#ffffff',format='png')],
  ['privacy',2,{}],['privacy',3,{}],
  *[['convert',2,dict(format=x,quality=89)] for x in ['jpg','png','webp','bmp','tiff','gif']]
 ]
 failed=0
 for i,j in enumerate(jobs):
  try:
   t=time.time()
   outputs=p.evaluate('args=>doJob(args)',j)
   print(i,j[0],outputs,round(time.time()-t,2),flush=True)
   for k,(ext,size) in enumerate(outputs):
    import base64
    buf=p.evaluate("""idx=>new Promise(res=>{let r=new FileReader();r.onload=()=>res(r.result.split(',')[1]);r.readAsDataURL(last[idx].blob)})""",k)
    (dest/(j[0]+str(i)+'.'+ext)).write_bytes(base64.b64decode(buf))
  except Exception as e:
   failed+=1;print('failed',i,j[0],str(e)[:250],flush=True)
   if 'timed out' in str(e):break
 print(i+1-failed,'/',len(jobs))
 browser.close()
 pg.unlink(missing_ok=True)
 if failed or i+1 != len(jobs):raise SystemExit(1)
