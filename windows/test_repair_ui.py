"""Drive retouch on desktop service, offline Chrome, and an emulated touch browser."""
from pathlib import Path
import contextlib,sys,os,tempfile,traceback
from playwright.sync_api import sync_playwright
from test_repair import fixture,here,media,raw,Image
from service import Workspace

def run(pw,url,folder,offline,touch):
    folder.mkdir(parents=True,exist_ok=True)
    label=('web' if offline else 'desktop')+('-touch' if touch else '')
    errs=[];network=[]
    browser=pw.chromium.launch(channel='chrome',headless=True)
    ctx=browser.new_context(viewport={'width':390,'height':844} if touch else {'width':1330,'height':890},
                            locale='zh-CN',has_touch=touch,is_mobile=touch,offline=offline,accept_downloads=True)
    p=ctx.new_page()
    p.set_default_timeout(20000)
    p.on('pageerror',lambda err:(errs.append(str(err)),print('error',str(err)[:240],flush=True)))
    p.on('request',lambda req:network.append(req.url) if req.url.startswith('http') else None)
    p.on('console',lambda msg:print(msg.type,msg.text[:200],flush=True) if msg.type=='error' else None)
    def shot(name):
        p.wait_for_timeout(140);p.screenshot(path=folder/(label+'-'+name+'.png'))
    def sel(s):return p.locator(s).first
    def click(s):sel(s).click()
    def act(name):click('[data-wm="'+name+'"]')
    def add(name):
        p.set_input_files('#choose',folder/name)
        p.wait_for_selector('#repair-editor canvas')
        p.wait_for_selector('.rx-wait',state='hidden')
        p.wait_for_timeout(140)
    def rect(a,b,c,d):
        sel('canvas').scroll_into_view_if_needed()
        box=sel('canvas').bounding_box()
        x,y,w,h=[box[key] for key in ('x','y','width','height')]
        points=[(x+w*(a+(c-a)*i/10)/320,y+h*(b+(d-b)*i/10)/180) for i in range(11)]
        if touch:
            session=ctx.new_cdp_session(p)
            for i,(u,v) in enumerate(points):
                session.send('Input.dispatchTouchEvent',{'type':'touchStart' if i==0 else 'touchMove','touchPoints':[{'x':u,'y':v}]})
            session.send('Input.dispatchTouchEvent',{'type':'touchEnd','touchPoints':[]});session.detach()
        else:
            p.mouse.move(*points[0]);p.mouse.down()
            for x,y in points[1:]:p.mouse.move(x,y)
            p.mouse.up()
        p.wait_for_timeout(100)
    def download(name):
        click('[data-do=run]')
        p.wait_for_selector('#task .state:is(.done,.error,.partial)',timeout=90000)
        assert p.locator('#task .state.done').count()==1,sel('#task').inner_text()
        click('[data-do=detail]')
        # Poll the output element directly. Standalone pages intentionally forbid eval.
        for _ in range(100):
            if p.evaluate("document.querySelector('#output-preview img')?.naturalWidth>0||document.querySelector('#output-preview video')?.readyState>0"):break
            p.wait_for_timeout(90)
        else:raise AssertionError(sel('#output-preview').inner_text())
        click('#modal [data-do=close]')
        with p.expect_download() as e:click('#task a[download]')
        dest=folder/(label+'-'+name)
        e.value.save_as(dest)
        print(label,e.value.suggested_filename, dest.stat().st_size,flush=True)
        return dest
    def edit(k,v):
        s=sel('[data-geom='+k+']');s.fill(str(v));s.press('Tab')
        p.wait_for_timeout(80)
    def zones(n):assert p.locator('[data-zone]').count()==n,(n,sel('#repair-settings').inner_text(),sel('#toast').text_content())
    def adjust_edges(video):
        def choose(amount):
            button='[data-wm=margin][data-px="'+str(amount)+'"]'
            click(button)
            assert sel(button).get_attribute('aria-pressed')=='true'
            assert p.locator('.rx-edges [aria-pressed=true]').count()==1
            width()
        def label():return sel('.rx-mode strong').inner_text()
        before=label()
        choose(1)
        wider=label()
        assert wider!=before
        choose(2)
        assert wider!=label()
        choose(-1)
        assert label() not in (before,wider)
        choose(0)
        assert label()==before
        act('undo');assert label()!=before
        act('redo');assert label()==before
        choose(1)
        assert label()==wider
        shot('video-edge' if video else 'photo-edge')
        print('video' if video else 'photo','mask adjustments, reset, undo and redo passed',flush=True)
    def width():
        assert p.evaluate("document.querySelector('#main').scrollWidth<=document.querySelector('#main').clientWidth+1")
        assert p.evaluate("['.inputpanel','.settingpanel','.rx-toolbar'].every(s=>document.querySelector(s).scrollWidth<=document.querySelector(s).clientWidth+1)")
    try:
        p.goto(url)
        p.wait_for_selector('[data-tool=repairImage]')
        assert p.locator('[data-tool]').count()==17
        shot('home')
        p.fill('#search','去水印');assert p.locator('[data-tool]').count()==2
        click('[data-tool=repairImage]');add('stamp.png')
        assert sel('[data-do=run]').is_disabled()
        rect(22,17,94,49);zones(1)
        act('brush');rect(187,132,273,132);zones(2);width()
        act('undo');zones(1);act('redo');zones(2)
        shot('image')
        act('compare');assert sel('.rx-split').is_visible()
        rect(160,90,30,90)
        assert int(sel('.rx-split').input_value())<20
        act('result');shot('compare')
        out=download('stamp.png')
        with Image.open(out) as im:
            assert im.size==(320,180) and im.getpixel((50,30))[2]<130 and im.getpixel((230,132))[2]<130
            assert im.getpixel((290,120))[3]==0
        act('edit');act('zoom');act('pan');act('zoom');act('zoom')
        act('delete');zones(1);act('undo');zones(2)
        click('[data-do=back]');click('[data-tool=repairImage]');zones(2)
        click('[data-do=reset]');zones(0)
        assert sel('[data-do=run]').is_disabled()
        rect(25,18,91,52);zones(1)
        add('small.png');zones(0)
        add('letters.png');zones(0)
        rect(55,42,172,110);zones(1)
        act('white');p.wait_for_selector('[data-wm=solid]',timeout=30000)
        assert '已选白字' in sel('.rx-mode strong').inner_text(),sel('.rx-note').inner_text()
        assert not p.locator('[data-geom=start]').count()
        width();shot('photo-white')
        adjust_edges(False)
        click('.rx-exact summary')
        edit('x',59)
        assert sel('[data-do=run]').is_disabled() and sel('[data-wm=compare]').is_disabled()
        act('undo');assert sel('[data-do=run]').is_enabled()
        act('redo');assert sel('[data-do=run]').is_disabled()
        act('undo');act('compare')
        out=download('letters.png')
        with Image.open(out) as im:
            assert im.size==(320,180)
            for x in [87,145]:
                v=im.getpixel((x,77))
                assert v[0]<3 and v[1]<3 and v[2]>252 and abs(v[3]-128)<=1,v
            assert im.getpixel((114,77))==(0,255,0,255)
            assert im.getpixel((98,77))[3]==0 and im.getpixel((1,10))[3]==0
        act('edit');act('solid');act('erase')
        rect(182,42,290,110);act('white')
        p.wait_for_selector('[data-wm=stopScan]',state='detached',timeout=30000)
        assert '未找到清晰的白字' in sel('.rx-note').inner_text(),sel('.rx-note').inner_text()
        assert sel('[data-do=run]').is_disabled()
        act('solid');assert sel('[data-do=run]').is_enabled()
        act('brush');rect(190,140,245,140)
        assert not p.locator('[data-wm=white]').count()
        print(label,'Photo white text, alpha, undo, stale mask and blank area passed',flush=True)
        click('[data-do=back]')
        click('[data-tool=repairVideo]');add('corners.mp4')
        rect(56,45,110,73);zones(1)
        act('next');assert float(sel('.rx-scrub input').input_value())>.02
        act('prev')
        sel('.rx-scrub input').evaluate("s=>{s.value=1;s.dispatchEvent(new Event('input',{bubbles:true}))}")
        p.wait_for_timeout(180)
        assert sel('[data-wm=cut]').is_enabled()
        act('cut');zones(2);assert float(sel('[data-geom=start]').input_value())==1
        rect(82,59,236,127);zones(2)
        click('.rx-exact summary')
        assert abs(float(sel('[data-geom=x]').input_value())-210)<3
        assert abs(float(sel('[data-geom=y]').input_value())-113)<3
        edit('x',210);edit('y',114)
        click('.rx-exact summary')
        width();shot('video')
        act('compare');shot('split')
        act('play');p.wait_for_timeout(320);act('play')
        out=download('video.mp4')
        data=raw(out)
        for i in range(60):
            x,y=(80,57) if i<30 else (223,128)
            assert data[i*320*180+y*320+x]<122,(i,data[i*320*180+y*320+x])
            assert data[i*320*180+7*320+6]>225 # unselected corners retained
        assert media.inspect(out)['hasAudio']
        act('erase');zones(0)
        assert sel('[data-do=run]').is_disabled()
        add('lettering.mp4');zones(0)
        rect(55,42,172,110);zones(1)
        edit('end',1)
        act('white');p.wait_for_selector('[data-wm=solid]',timeout=45000)
        assert '已选白字' in sel('.rx-mode strong').inner_text(),sel('.rx-note').text_content()
        assert sel('[data-do=run]').is_enabled()
        width();shot('white')
        adjust_edges(True)
        edit('end',1.3)
        assert sel('[data-do=run]').is_disabled()
        assert sel('[data-wm=compare]').is_disabled()
        act('undo');assert sel('[data-do=run]').is_enabled()
        act('redo');assert sel('[data-do=run]').is_disabled()
        act('undo');act('compare')
        out=download('lettering.mp4')
        data=raw(out)
        assert len(data)==60*320*180 and media.inspect(out)['hasAudio']
        for i in range(60):
            j=(i*180+78)*320
            for x in [87,145]:
                assert data[j+x]<124 if i<30 else data[j+x]>222,(i,x,data[j+x])
            assert data[j+114]>135,(i,data[j+114])
        print(label,'60 frames: fixed white strokes, green detail, audio and time boundary passed',flush=True)
        act('edit');act('solid')
        assert sel('[data-wm=white]').is_visible()
        act('erase');rect(180,42,290,110)
        act('white');p.wait_for_selector('[data-wm=stopScan]',state='detached',timeout=45000)
        assert sel('[data-do=run]').is_disabled()
        assert '没有找到稳定的白字' in sel('.rx-note').inner_text(),sel('.rx-note').inner_text()
        act('solid');assert sel('[data-do=run]').is_enabled()
        click('[data-do=back]')
        assert not errs,errs
        if offline:assert not network,network
        print(label,'passed. Touch',touch,'network: ',len(network),flush=True)
    except Exception:
        shot('failure')
        print(label,sel('#toast').text_content(),p.locator('#screen').inner_text()[-740:],flush=True)
        raise
    finally:browser.close()

def main(folder):
    fixture(folder)
    with sync_playwright() as pw:
        if '--offline' not in sys.argv:
            with contextlib.closing(Workspace(folder/'workspace')) as ws:
                run(pw,ws.start(),folder,False,False)
        if '--desktop' not in sys.argv:
            offline=(here.parent/'portable/offline.html').as_uri()
            run(pw,offline,folder,True,False)
            run(pw,offline,folder,True,True)
if __name__=='__main__':
    if os.environ.get('YX_UI_DIR'):main(Path(os.environ['YX_UI_DIR']).resolve())
    else:
        with tempfile.TemporaryDirectory(prefix='yx-repair-ui-') as d:main(Path(d))
