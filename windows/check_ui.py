import sys, time, os, json, traceback, tempfile
from pathlib import Path
here=Path(__file__).resolve().parent
sys.path.insert(0,str(here/'app'))
from service import Workspace
from playwright.sync_api import sync_playwright
sample=here/'test'
shots=sample/'screenshots'
shots.mkdir(parents=True,exist_ok=True)
def run(ws,remote=False):
    with sync_playwright() as playwright:
        browser=playwright.chromium.launch(channel='chrome',headless=True,args=['--no-first-run','--disable-background-networking'])
        p=browser.new_page(viewport={'width':1240,'height':835},locale='zh-CN')
        errors=[]
        p.on("pageerror",lambda e: (errors.append(str(e)),print('page error',e,flush=True)))
        p.on('console',lambda m: print('console:',m.text[:200]) if m.type=='error' else None)
        def wait_until(condition):
            for _ in range(90):
                if p.evaluate(condition):return
                p.wait_for_timeout(100)
            raise AssertionError(condition+' '+p.locator('#output-preview').inner_text())
        p.set_default_timeout(7000)
        url=ws.start()
        p.goto(url,wait_until='networkidle')
        def shot(label):
            p.wait_for_timeout(200)
            p.screenshot(path=shots/(label+'.png'))
        shot('mobile-home' if remote else 'home')
        def click(sel):p.locator(sel).first.click()
        def choose(names):
            p.locator('#choose').set_input_files([sample/name for name in names])
            p.wait_for_selector('.filetitle')
        def home():
            if p.locator('[data-do=back]').count(): click('[data-do=back]')
        def open_tool(kind):
            home()
            click('[data-tool='+kind+']')
        def submit():
            click('button[data-do=run]')
            p.wait_for_selector('.state.done,.state.error,.state.partial',timeout=90000)
            if p.locator('.state.done').count()==0:raise RuntimeError(p.locator('.summary').inner_text())
        def desktop(w,h):
            p.set_viewport_size(dict(width=w,height=h))
            p.wait_for_timeout(100)
        if remote:
            desktop(390,844);shot('mobile');open_tool('live');choose(['样例 01.mp4']);shot('mobile-live');submit()
            with p.expect_download() as info:click('.summary a')
            d=info.value
            assert d.suggested_filename.endswith('.zip')
            print('Mobile UI: pair download',d.suggested_filename,flush=True)
        else:
            desktop(1050,700);shot('small')
            desktop(1240,835);open_tool('live');shot('live-empty')
            choose(['样例 01.mp4'])
            p.locator('[data-time=start]').fill('0.25');p.locator('[data-time=start]').press('Tab')
            p.locator('[data-time=cover]').fill('1.6');p.locator('[data-time=cover]').press('Tab')
            p.wait_for_timeout(400);shot('live-input');submit();shot('live-result')
            click('[data-do=detail]')
            wait_until("document.querySelector('.live-output img')?.naturalWidth===640")
            shot('result')
            click('.live-output')
            p.wait_for_selector('.live-output.playing')
            wait_until("document.querySelector('.live-output video').currentTime > 0.12")
            click('.live-output');p.wait_for_selector('.live-output.playing',state='hidden')
            click('[data-do=close]')
            print('Live OK',flush=True)
            for t in ['convert','shrink','privacy','stitch','gif','extract','reverse','rotate','speed','videozip','audio','trim']:
                open_tool(t)
                if t in ['convert','shrink','privacy','stitch']:choose(['照片 一个.jpg','透明图.png'])
                elif t in ('audio','trim'):choose(['sound.wav'])
                else:choose(['样例 01.mp4'])
                if t=='stitch':
                    click('[data-do=down]')
                    click('[data-val=h]');shot('stitch')
                if t=='shrink':p.locator('[data-key=target]').fill('10')
                if t=='trim':
                    p.locator('[data-time=end]').fill('1.8')
                    p.locator('[data-time=end]').press('Tab');shot('trim')
                if t=='speed':click('[data-val="1.5"]')
                if t=='rotate':click('[data-val=h]');shot('rotate')
                if t=='privacy':shot('privacy')
                submit()
                if t in ('gif','extract','reverse','speed','trim','stitch'):
                    click('[data-do=detail]')
                    wait_until("document.querySelector('#output-preview img')?.naturalWidth>0||document.querySelector('#output-preview :is(video,audio)')?.readyState>=1")
                    click('#modal [data-do=close]')
                print(t,'OK',flush=True)
            click('.tooltop [data-view=jobs]');shot('jobs')
            assert p.locator('.historyitem').count()==13
            click('[data-view=grid]');p.locator('#search').fill('格式');assert p.locator('.card').count()==2
            click('[data-view=audio]');assert p.locator('.card').count()==2
            click('[data-view=video]');assert p.locator('.card').count()==6
        print('page errors',errors)
        assert not errors
        browser.close()
if __name__=='__main__':
    for flag in [False,True]:
        ws=Workspace(here/'uicheck',flag)
        try:run(ws,flag)
        except Exception:
            traceback.print_exc()
            print(str(ws.overview())[-1300:])
            raise
        finally:ws.close()
