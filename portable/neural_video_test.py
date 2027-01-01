"""AI video regression for the shipped offline page, with the network disabled."""
import base64
import io
from pathlib import Path
import sys
import tempfile
import time
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright

here=Path(__file__).resolve().parent
sys.path.insert(0,str(here.parent/'windows'))
from test_repair import fixture,phases,rect,media,raw,ff


def check(folder,html,samples=None):
    folder.mkdir(exist_ok=True,parents=True)
    fixture(folder)
    with sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True)
        p=browser.new_page(offline=True,viewport={'width':390,'height':844},has_touch=True)
        p.set_default_timeout(100000)
        errors=[];outbound=[]
        p.on('pageerror',lambda e:errors.append(str(e)[:200]))
        p.on('request',lambda req:outbound.append(req.url[:100]) if req.url.startswith(('http:', 'https:')) else None)
        p.on('console',lambda m:print(m.type,m.text[:200],flush=True) if m.type in ('error','warning') else None)
        try:
            p.goto(html.as_uri())
            p.fill('#search','AI')
            assert p.locator('[data-tool=repairVideo]').count()==1
            p.click('[data-tool=repairVideo]')
            assert p.locator('[data-key=aiRepair]').count()==1
            p.evaluate("""()=>{
              const input=document.createElement('input');input.id='fixture';input.type='file';document.body.append(input);
              window.readBlob=b=>new Promise((resolve,reject)=>{
                const r=new FileReader();r.onload=()=>resolve(r.result.split(',')[1]);r.onerror=reject;r.readAsDataURL(b)
              });
              window.openFixture=async()=>{
                const file=input.files[0],info=await YXLocal.add(file);
                window.selected=info.id;return info
              };
              window.submitAI=async options=>(await YXLocal.api('jobs',{tool:'repairVideo',files:[selected],options},
                {repairVideo:['视频去水印']})).id
            }""")
            def mediafile(name):
                p.set_input_files('#fixture',folder/name)
                print(name,p.evaluate('openFixture()')['duration'],flush=True)
            def generate(name,regions,sound=True,cancel=False):
                opts=dict(aiRepair=True,regions=regions,sound=sound)
                key=p.evaluate('opts=>submitAI(opts)',opts)
                last=-1
                start=time.perf_counter()
                for _ in range(2400):
                    status=p.evaluate("async id=>(await YXLocal.api('jobs'))[id]",key)
                    if status['status'] in ('error','done','cancelled'):break
                    if last!=status['progress']:
                        last=status['progress']
                        if '本机 AI' in status['message']:
                            if cancel:p.evaluate("id=>YXLocal.api('cancel/'+id)",key)
                            print('frame',status['message'],flush=True)
                    p.wait_for_timeout(250)
                else:raise TimeoutError('video job timed out')
                if cancel:
                    assert status['status']=='cancelled' and not status['results'],status
                    return
                assert status['status']=='done',status
                dest=folder/name
                data=p.evaluate('id=>readBlob(YXLocal.blob(id))',status['results'][0]['id'])
                dest.write_bytes(base64.b64decode(data))
                print(name,'seconds',round(time.perf_counter()-start,2),flush=True)
                return dest
            mediafile('corners.mp4')
            photo=p.evaluate("""async regions=>{
              const im=await YXLocal.predict(selected,{regions,time:1.2,aiRepair:true},new AbortController().signal);
              const c=new OffscreenCanvas(im.width,im.height);c.getContext('2d').drawImage(im,0,0);im.close();
              return await readBlob(await c.convertToBlob())
            }""",phases)
            preview=Image.open(io.BytesIO(base64.b64decode(photo)))
            assert preview.size==(320,180) and max(preview.getpixel((232,124))[:3])<160
            print('short video AI preview OK',flush=True)
            generate('cancelled.mp4',phases,cancel=True)
            out=generate('shifted.mp4',phases)
            info=media.inspect(out)
            gray=np.frombuffer(raw(out),'u1').reshape(-1,180,320)
            print('shift',len(gray),int(gray[:30,58,75].max()),int(gray[30:,128,222].max()),info['duration'],flush=True)
            assert gray.shape==(60,180,320) and info['hasAudio']
            assert gray[:30,58,75].max()<130 and gray[30:,128,222].max()<130
            assert gray[:,7,7].min()>215 and abs(info['duration']-2)<.036
            def sound(path):
                return np.frombuffer(ff('-i',path,'-vn','-ac',1,'-ar',48000,'-f','f32le','pipe:1'),'<f4')
            a,b=sound(folder/'corners.mp4'),sound(out)
            n=min(len(a),len(b))
            corr=float(np.corrcoef(a[:n],b[:n])[0,1])
            assert abs(len(a)-len(b))<2500 and corr>.97,(len(a),len(b),corr)
            print('timed AI, preserved white corners and soundtrack',n,round(corr,5),flush=True)
            mediafile('portrait.mp4')
            out=generate('rotated.mp4',[rect(0,0,25,38,W=180,H=320,start=.5,end=1.25)],False)
            info=media.inspect(out)
            assert (info['width'],info['height'],info['hasAudio'])==(180,320,False)
            gray=np.frombuffer(raw(out),'u1').reshape(-1,320,180)
            assert len(gray)==60 and gray[:15,7,7].min()>212 and gray[15:38,7,7].max()<132 and gray[38:,7,7].min()>212
            print('portrait orientation, silence, delayed selection and end boundary OK',flush=True)
            if samples is not None:
                # Reuse the release holdout and its exact stroke mask. The object
                # crosses the text after the cut, so a frozen patch fails here.
                files=samples/'对照'
                bits=(files/'cut-mask.bin').read_bytes()
                mask=np.unpackbits(np.frombuffer(bits,'u1').reshape(48,19),axis=1)[:,:148].astype(bool)
                zone=rect(167,109,148,48,W=480,H=270,start=0,end=2.5)
                zone.update(white=True,ink=dict(w=148,h=48,bits=base64.b64encode(bits).decode('ascii')))
                mediafile(files/'cut-input.mp4')
                out=generate('motion.mp4',[zone],False)
                def region(path):
                    return np.frombuffer(raw(path),'u1').reshape(60,270,480)[:,109:157,167:315][:,mask].astype('f')
                clean=region(files/'cut-clean.mp4')
                error=region(out)-clean
                diff=np.delete(np.diff(error,axis=0),29,axis=0)
                unedited=region(files/'cut-input.mp4')-clean
                info=media.inspect(out)
                assert abs(info['duration']-2.5)<.042 and not info['hasAudio']
                print('motion mean, temporal, first frame after cut, peak after cut',
                      *(round(float(v),3) for v in [abs(error).mean(),abs(diff).mean(),
                                                    abs(error[30]).mean(),abs(error[30:]).mean(axis=1).max()]),
                      flush=True)
                assert abs(error).mean()<abs(unedited).mean()*.25
                assert abs(error[30]).mean()<18 and abs(error[30:]).mean(axis=1).max()<27
                assert abs(diff).mean()<16
            assert not errors and not outbound,(errors,outbound)
        except Exception:
            print('errors',errors,outbound,flush=True)
            p.screenshot(path=folder/'fail.png')
            raise
        finally:
            browser.close()


if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='yingxia-video-ai-') as temp:
        check(Path(sys.argv[1]) if len(sys.argv)>1 else Path(temp),
              Path(sys.argv[2]).resolve() if len(sys.argv)>2 else here/'offline-ai.html',
              Path(sys.argv[3]).resolve() if len(sys.argv)>3 else None)
