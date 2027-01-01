"""Run the actual offline AI build in Chrome, with networking disabled.
The fixture is synthetic and no user library is accessed."""
from pathlib import Path
import sys, tempfile, base64, io, time
from PIL import Image
import numpy as np
from playwright.sync_api import sync_playwright

here=Path(__file__).resolve().parent
sys.path.insert(0,str(here.parent/'windows'))
from test_repair import fixture,marks,rect


def check(folder,html):
    folder.mkdir(exist_ok=True,parents=True)
    fixture(folder)
    with sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True)
        p=browser.new_page(offline=True,viewport={'width':1340,'height':920})
        p.set_default_timeout(120000)
        errors=[]; external=[]
        p.on('pageerror',lambda e:errors.append(str(e)[:200]))
        p.on('request',lambda req:external.append(req.url[:100]) if req.url.startswith(('http:', 'https:')) else None)
        p.on('console',lambda m:print(m.type,m.text[:180],flush=True) if m.type in ('error','warning') else None)
        action=lambda mode:p.locator('[data-wm='+mode+']').first.click()
        try:
            p.goto(html.as_uri())
            p.fill('#search','AI')
            assert p.locator('[data-tool=repairImage]').count()==1
            p.click('[data-tool=repairImage]')
            p.set_input_files('#choose',folder/'letters.png')
            p.wait_for_selector('#repair-editor canvas')
            p.wait_for_selector('.rx-wait',state='hidden')
            p.wait_for_timeout(200)
            assert not p.locator('[data-key=aiRepair]').is_checked()
            p.locator('.rx-ai label').click()
            canvas=p.locator('canvas').first
            box=canvas.bounding_box()
            point=lambda x,y:(box['x']+x*box['width'],box['y']+y*box['height'])
            p.mouse.move(*point(.21,.28));p.mouse.down()
            p.mouse.move(*point(.53,.57),steps=12);p.mouse.up()
            p.wait_for_selector('[data-zone]')
            action('white')
            p.wait_for_selector('[data-wm=solid]')
            # Cancel a running preview, then verify that the new worker recovers.
            action('result')
            p.wait_for_selector('.rx-ai-wait')
            p.wait_for_timeout(420)
            action('edit')
            p.wait_for_selector('.rx-wait',state='hidden')
            p.click('[data-wm=margin][data-px="1"]')
            start=time.perf_counter()
            action('compare')
            p.wait_for_selector('.rx-ai-wait')
            p.wait_for_function("()=>document.querySelector('.rx-wait').hidden || document.querySelector('.rx-wait').textContent.includes('失败')")
            assert p.locator('.rx-wait').is_hidden(),p.locator('#toast').text_content()
            print('Preview seconds',round(time.perf_counter()-start,2),flush=True)
            p.screenshot(path=folder/'offline-preview.png')
            action('result')
            p.wait_for_timeout(220)
            assert 'AI' in p.locator('.rx-hint').inner_text()
            start=time.perf_counter()
            p.click('[data-do=run]')
            p.wait_for_selector('#task .state:is(.done,.error,.partial)')
            assert p.locator('#task .state.done').count()==1,p.locator('#task').inner_text()
            print('Export seconds',round(time.perf_counter()-start,2),flush=True)
            p.screenshot(path=folder/'offline-export.png')
            p.evaluate("""() => {
               window.readBlob=b=>new Promise((res,rej)=>{
                 const r=new FileReader();r.onload=()=>res(r.result.split(',')[1]);r.onerror=rej;r.readAsDataURL(b)
               });
               window.fetchResult=async id=>{
                 const jobs=await YXLocal.api('jobs'),job=id?jobs[id]:Object.values(jobs)[0];
                 if(job.status==='error')throw Error(job.errors[0].reason);
                 return readBlob(YXLocal.blob(job.results[0].id))
               }
            }""")
            def image(data):
                return np.array(Image.open(io.BytesIO(base64.b64decode(data))).convert('RGBA'))
            result=image(p.evaluate('fetchResult()'))
            assert result.shape==(180,320,4)
            r,g,b,a=map(int,result[74,87])
            assert b>165 and r<70 and g<70 and a==128,(r,g,b,a)
            assert list(result[75,113])==[0,255,0,255]
            assert not result[75,6,3]
            print('AI preview cancel, retry, edge adjustment, protected detail, alpha and cached PNG OK',flush=True)
            p.evaluate("""() => {
              const input=document.createElement('input');input.id='fixture';input.type='file';document.body.append(input)
            }""")
            def job(name,regions,wait=True):
                p.set_input_files('#fixture',folder/name)
                result=p.evaluate("""async regions=>{
                  const file=document.querySelector('#fixture').files[0];
                  const info=await YXLocal.add(file);
                  const j=await YXLocal.api('jobs',{tool:'repairImage',files:[info.id],options:{aiRepair:true,regions,format:'png'}},{repairImage:['AI']});
                  return j.id
                }""",regions)
                if wait:
                    for _ in range(900):
                        status=p.evaluate("async id=>(await YXLocal.api('jobs'))[id].status",result)
                        if status in ('done','error','cancelled'):break
                        p.wait_for_timeout(150)
                    else:raise AssertionError('offline worker timeout')
                return result
            key=job('small.png',[rect(0,0,320,180)])
            failed=p.evaluate("async id=>(await YXLocal.api('jobs'))[id]",key)
            assert failed['status']=='error' and not failed['results'],failed
            key=job('stamp.png',marks,False)
            p.wait_for_timeout(500)
            p.evaluate("id=>YXLocal.api('cancel/'+id)",key)
            assert p.evaluate("async id=>(await YXLocal.api('jobs'))[id].status",key)=='cancelled'
            key=job('stamp.png',marks)
            answer=image(p.evaluate('id=>fetchResult(id)',key))
            original=np.asarray(Image.open(folder/'stamp.png'))
            truth=np.asarray(Image.open(folder/'clean.png'))
            missing=(original!=truth).any(axis=2)
            mae=np.abs(answer.astype('f')-truth)[missing].mean()
            assert mae<12 and not answer[120,290,3],mae
            assert np.array_equal(answer[:15],original[:15])
            assert np.array_equal(answer[:,112:165],original[:,112:165])
            print('Mask rejection, export cancellation, recovery, disconnected brush and rectangle, MAE',round(float(mae),3),flush=True)
            # The rectangular label interrupts a repeated mesh. Verify the
            # real packaged worker and LaMa, including the final texture pass.
            y,x=np.indices((360,640),dtype='f')
            a=(x+(y//17%2)*8)%16-8
            b=y%17-8
            radius=np.hypot(a,b)
            light=.46+.52*np.exp(-((x-292)**2+(y-170)**2)/58000)
            z=(20+np.where(radius>4.5,164+48*(radius<=5.5)*(b>0),9+16*(b<0)))*light
            clean=np.stack((z+8,z*.74+15,z*.37+19),axis=-1).round().clip(0,255).astype('u1')
            marked=clean.copy()
            marked[151:171,264:376]=255
            zone=rect(264,151,112,20,W=640,H=360)
            Image.fromarray(marked).save(folder/'mesh.png')
            answer=image(p.evaluate('id=>fetchResult(id)',job('mesh.png',[zone])))
            assert np.all(answer[:,:,3]==255)
            gap=np.abs(answer[:,:,:3].astype('f')-clean)
            error=float(gap[151:171,264:376].mean())
            gap[151:171,264:376]=0
            assert gap.max()==0 and error<3.5,error
            print('Opaque mesh MAE, unchanged outside',round(error,3),flush=True)
            assert not errors and not external,(errors,external)
            print('No external requests or page errors',flush=True)
        except Exception:
            print('failure',errors,external,p.locator('body').inner_text()[-240:],flush=True)
            p.screenshot(path=folder/'fail.png')
            raise
        finally:
            browser.close()


if __name__=='__main__':
    with tempfile.TemporaryDirectory(prefix='yingxia-offline-ai-') as temp:
        check(Path(sys.argv[1]) if len(sys.argv)>1 else Path(temp),
              Path(sys.argv[2]).resolve() if len(sys.argv)>2 else here/'offline-ai.html')
