"""Exercise the actual offline worker, with network disabled and synthetic fixtures."""
from bundle import tokens,here
from pathlib import Path
import tempfile,sys,base64
from PIL import Image,ImageChops
from playwright.sync_api import sync_playwright
sys.path.insert(0,str(here.parent/'windows'))
import test_repair as test

def run(folder):
    test.fixture(folder)
    pg=folder/'repair-worker.html'
    pg.write_text("""<!doctype html><meta charset=utf-8><input type=file multiple>"""+tokens()+r"""
<script>
const w=new Worker(URL.createObjectURL(new Blob([document.getElementById('worker-code').textContent],{type:'text/javascript'})));
let serial=0;
function ask(body) {
 return new Promise((resolve,reject)=>{
  const t=setTimeout(()=>reject(Error('timeout')),90000);
  w.onerror=e=>reject(Error(e.message));
  w.onmessage=({data})=>{
    if (data.progress!==undefined)return;
    clearTimeout(t);
    if(data.error)reject(Error(data.error));else resolve(data.answer)
  };
  w.postMessage({...body,id:++serial})
 })
}
async function testJob([index,tool,options]){
 const file=document.querySelector('input').files[index],info=await ask({op:'inspect',file});
 const blob=tool==='frame'?await ask({op:'frame',file,time:1.25}):
      (await ask({op:'job',tool,options,items:[{file,info}]}))[0].blob;
 return new Promise((resolve,reject)=>{
   const r=new FileReader();
   r.onload=()=>resolve(r.result.split(',')[1]);r.onerror=reject;r.readAsDataURL(blob)
 })
}
</script>""",encoding='utf8')
    with sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True)
        page=browser.new_page(offline=True)
        page.on('console',lambda msg:print(msg.text[:250],flush=True))
        page.goto(pg.as_uri())
        page.evaluate("ask({op:'init',binary:document.getElementById('core-bytes').textContent})")
        page.set_input_files('input',[folder/n for n in ['stamp.png','corners.mp4','portrait.mp4','overlap.mp4']])
        def job(name,*args):
            data=page.evaluate('args=>testJob(args)',args)
            path=folder/name
            path.write_bytes(base64.b64decode(data))
            return path
        p=job('image.png',0,'repairImage',dict(regions=test.marks,format='png'))
        test.assert_still(p,folder/'clean.png')
        print('offline PNG, transparency and brush passed',flush=True)
        test.verify_video(job('video.mp4',1,'repairVideo',dict(regions=test.boxes+test.phases)))
        turned=[dict(x=a['y'],y=max(0,1-a['x']-a['w']),w=a['h'],h=a['w'],
                     start=a.get('start',0),end=a.get('end',2)) for a in test.boxes+test.phases]
        test.verify_video(job('rotated.mp4',2,'repairVideo',dict(regions=turned)),False,True)
        test.verify_overlap(job('merged.mp4',3,'repairVideo',dict(regions=test.overlap)))
        jpg=job('frame.png',1,'frame',{})
        assert test.media.inspect(jpg)['kind']=='image'
        print('fallback seek preview passed',flush=True)
        for path,box,ink,clean in test.photo_orientations(folder):
            page.set_input_files('input',path)
            white=page.evaluate("""region=>ask({op:'photo-white',region,file:document.querySelector('input').files[0]})""",box)
            assert white==ink,path.name
            out=job('photo-'+path.name,0,'repairImage',dict(regions=[dict(box,white=True,ink=white)],format='png'))
            with Image.open(out) as im:
                assert im.size==clean.size and not im.getexif()
                assert not ImageChops.difference(im.convert('RGB'),clean).getbbox(),path.name
        print('8 oriented photos match Windows and the known clean PNGs',flush=True)
        browser.close()
    pg.unlink()
if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='yx-repair-web-') as d:run(Path(d))
