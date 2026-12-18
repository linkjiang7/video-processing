from pathlib import Path
import json,traceback,sys,zipfile,time,os
from playwright.sync_api import sync_playwright
base=Path(__file__).resolve().parent
root=base.parent/'windows';test=root/'test'
src=Path(sys.argv[1]).resolve() if len(sys.argv)>1 else base/'offline.html'
out=base/'exports';out.mkdir(exist_ok=True)
def run():
 with sync_playwright() as pw:
  browser=pw.chromium.launch(channel='chrome',headless=True)
  ctx=browser.new_context(locale='zh-CN',offline=True,accept_downloads=True,viewport={'width':1220,'height':817})
  p=ctx.new_page()
  def wait_until(condition):
      for _ in range(90):
          if p.evaluate(condition):return
          p.wait_for_timeout(100)
      raise AssertionError(condition+' '+p.locator('#output-preview').inner_text())
  p.set_default_timeout(10000)
  errs=[];network=[]
  p.on('request',lambda req: network.append(req.url) if req.url.startswith('http') else None)
  p.on('pageerror',lambda e:(errs.append(str(e)),print('error',str(e)[:256],flush=True)))
  p.on('console',lambda m: print('log',m.text[:220],flush=True) if m.type=='error' or m.type=='warning' else None)
  def shot(name):p.screenshot(path=out/('off-'+name+'.png'))
  def click(q):p.locator(q).first.click()
  try:
   p.goto(src.as_uri());p.wait_for_selector('.card');shot('home')
   print('offline home loaded, 13 tools:',p.locator('[data-tool]').count(),flush=True)
   assert p.locator('[data-tool]').count()==13
   for k in ['live','convert','shrink','privacy','stitch','gif','extract','speed','videozip','rotate','reverse','audio','trim']:
    click('[data-tool='+k+']')
    names=[test/'照片 一个.jpg',test/'透明图.png'] if k in ('privacy','stitch','shrink') else [next((test/'成品').glob('*.heic'))] if k=='convert' else [test/'sound.wav'] if k in ('audio','trim') else [test/'样例 01.mp4']
    p.set_input_files('#choose',names)
    p.wait_for_selector('.filetitle',timeout=30000)
    if k=='live':
     p.wait_for_timeout(250);shot('live')
    if k=='privacy':shot('privacy')
    if k=='trim':
     p.locator('[data-time=start]').fill('0.50');p.locator('[data-time=start]').press('Tab')
     p.locator('[data-time=end]').fill('2.10');p.locator('[data-time=end]').press('Tab')
     p.select_option('[data-key=format]','wav')
    if k=='shrink':p.fill('[data-key=target]','10')
    click('[data-do=run]')
    p.wait_for_selector('.state.done,.state.partial,.state.error',timeout=65000)
    if not p.locator('.state.done').count():raise RuntimeError(p.locator('.summary').inner_text())
    if k in ('gif','live','extract','rotate','speed','trim','stitch'):
     click('[data-do=detail]')
     if k=='live':
      wait_until("document.querySelector('.live-output img')?.naturalWidth===640")
      click('.live-output')
      p.wait_for_selector('.live-output.playing')
      wait_until("document.querySelector('.live-output video').currentTime > 0.12")
      click('.live-output');p.wait_for_selector('.live-output.playing',state='hidden')
      shot('preview')
     else:
      wait_until("document.querySelector('#output-preview img')?.naturalWidth>0||document.querySelector('#output-preview :is(video,audio)')?.readyState>=1")
     click('#modal [data-do=close]')
    with p.expect_download() as dwn:click('a[download]')
    d=dwn.value;filename=d.suggested_filename;dest=out/filename;d.save_as(dest)
    assert dest.stat().st_size>0
    if filename.endswith('.zip'):
     with zipfile.ZipFile(dest) as z:
      assert len(z.filelist)==2 and z.testzip() is None
    print(k,filename,dest.stat().st_size,flush=True)
    click('[data-do=back]')
   click('[data-view=jobs]');shot('jobs')
   assert p.locator('.historyitem').count()==13
   click('[data-do=clearResults]');click('#modal [data-do=close]')
   assert p.locator('.historyitem').count()==13
   click('[data-do=clearResults]');click('#modal [data-do=forget]')
   p.wait_for_selector('.historyitem',state='detached')
   assert not p.evaluate('window.YXLocal.hasResults()')
   click('[data-view=grid]')
   p.set_viewport_size(dict(width=390,height=844));shot('phone')
   click('[data-tool=live]');shot('phone-live')
   assert not network and not errs,(errs,network)
   print('13 interface tests passed, network requests:',len(network),flush=True)
  except Exception:
   shot('failure')
   print('last message:',p.locator('#toast').text_content(),flush=True)
   raise
  finally:browser.close()
if __name__=='__main__':run()
