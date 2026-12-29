"""Exercise photo studio through local HTTP and the fully offline document."""
import argparse
import contextlib
import hashlib
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

from PIL import Image, ImageDraw, ImageChops
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / 'app'))
from service import Workspace


def inputs(directory):
    photos = []
    for i, color in enumerate(['#cf544e', '#477ab5', '#489575', '#ce9328']):
        canvas = Image.new('RGBA', [(800,560), (480,640), (640,640), (760,460)][i], color)
        w,h = canvas.size
        draw = ImageDraw.Draw(canvas)
        draw.ellipse((w*.62,h*.1,w*.62+h*.19,h*.29), fill='#f9e4b1')
        draw.polygon([(0,h*.73), (w*.28,h*.4), (w*.54,h*.68), (w*.8,h*.54), (w,h*.78),
                      (w,h), (0,h)], fill='#1d4251')
        draw.rectangle((0,0,9,9), fill=(0,0,0,0))
        path = directory / f'样张 {i+1}.png'
        canvas.save(path)
        photos.append(path)
    return photos


def exercise(browser, url, target, paths, width, offline):
    ctx = browser.new_context(locale='zh-CN', offline=offline, accept_downloads=True,
                              viewport={'width':width, 'height':914 if width > 800 else 840})
    page = ctx.new_page()
    page.set_default_timeout(22000)
    problems, external = [], []
    page.on('pageerror', lambda e: problems.append(str(e)))
    page.on('request', lambda r: external.append(r.url)
            if r.url.startswith('http') and (offline or urlparse(r.url).netloc != urlparse(url).netloc) else None)
    target.mkdir(parents=True, exist_ok=True)
    def act(op):
        page.locator('[data-do='+op+']').first.click()
    def wait(expr, arg=None):
        for _ in range(220):
            if page.evaluate(expr,arg):
                return
            page.wait_for_timeout(100)
        raise AssertionError(expr)
    def check():
        assert page.evaluate("document.querySelector('#main').scrollWidth<=document.querySelector('#main').clientWidth+1")
        assert not problems and not external, (problems,external)
    def screen(key):
        page.wait_for_timeout(180)
        check()
        page.screenshot(path=target/(key+'.png'))
    def export(key):
        old = page.locator('.summary a[download]').first.get_attribute('href') if page.locator('.summary a[download]').count() else ''
        act('run')
        wait("""prev => document.querySelector('.state.error,.state.partial') ||
           (document.querySelector('.state.done') && document.querySelector('.summary a[download]')?.getAttribute('href')!==prev)""",arg=old)
        assert page.locator('.state.done').count(), page.locator('.summary').inner_text()
        with page.expect_download() as dl:
            page.locator('.summary a[download]').first.click()
        out = target/(key+'-out.png')
        dl.value.save_as(out)
        with Image.open(out) as result:
            assert result.format == 'PNG' and not result.getexif()
            pic = result.convert('RGBA')
        check()
        print(target.name,key,pic.size,flush=True)
        return pic
    try:
        page.goto(url)
        page.wait_for_selector('.card')
        assert page.locator('[data-tool]').count() == 17
        screen('home')
        page.fill('#search','拍立得')
        page.click('[data-tool=wallpaper]')
        page.set_input_files('#choose', paths[0])
        wait("document.querySelector('.st-stage canvas')?.height===1440")
        assert page.locator('.st-lock').is_visible()
        screen('one')
        one = export('one')
        assert one.size == (1440,3120)
        assert one.crop((0,0,1440,700)).getextrema()[0][0] > 190, 'clock in final wallpaper'
        act('lockproof')
        assert page.locator('.st-lock').is_hidden()
        assert not ImageChops.difference(one,export('unlocked')).convert('RGB').getbbox()
        act('lockproof')
        page.set_input_files('#choose', paths[1:])
        wait("document.querySelectorAll('.filetitle').length===4")
        page.click('[data-keybtn=paper][data-val=film]')
        page.click('[data-keybtn=backdrop][data-val=mist]')
        page.fill('[data-key=caption]', '落日与山海')
        page.click('.st-date label')
        page.fill('[data-key=date]', '2026-12-28')
        page.click('.st-crop summary')
        page.locator('[data-crop=zoom]').press('End')
        assert page.input_value('[data-crop=zoom]') == '300'
        page.click('[data-do=up][data-i="1"]')
        assert page.input_value('[data-crop=zoom]') == '300'
        page.click('[data-sel="1"]')
        assert page.input_value('[data-crop=zoom]') == '100'
        page.click('[data-sel="0"]')
        assert page.input_value('[data-crop=zoom]') == '300'
        page.locator('.st-stage').scroll_into_view_if_needed()
        area = page.locator('.st-stage canvas').bounding_box()
        x,y = area['x']+.294*area['width'], area['y']+.418*area['height']
        page.mouse.move(x,y)
        page.mouse.down()
        page.mouse.move(x+16,y+3,steps=5)
        page.mouse.up()
        assert page.input_value('[data-crop=x]') != '50'
        act('resetcrop')
        page.click('.st-crop summary')
        page.eval_on_selector('#main','e=>e.scrollTop=0')
        screen('four')
        sheet = export('four')
        assert sheet.size == (1440,3120)
        assert sheet.crop((0,2460,1440,2750)).getextrema()[0][0]<120
        assert sheet.getpixel((420,1140))[2] > sheet.getpixel((420,1140))[0]
        page.select_option('[data-key=size]', 'tablet')
        page.click('[data-keybtn=backdrop][data-val=night]')
        page.click('[data-keybtn=paper][data-val=black]')
        page.click('[data-do=remove][data-i="3"]')
        assert export('three').size == (2048,2732)
        page.select_option('[data-key=size]', 'portrait')
        page.click('[data-keybtn=paper][data-val=cream]')
        page.click('[data-do=remove][data-i="2"]')
        assert export('two').size == (1440,2560)
        act('back')
        page.fill('#search','加水印')
        page.click('[data-tool=watermark]')
        page.set_input_files('#choose', paths[0])
        page.wait_for_selector('.st-stage canvas')
        assert page.is_disabled('[data-do=run]')
        page.fill('[data-key=text]', '   ')
        assert page.is_disabled('[data-do=run]')
        page.fill('[data-key=text]', '@映匣')
        screen('right')
        with Image.open(paths[0]) as im:
            original=im.convert('RGBA')
        def diff(image):
            assert image.size == original.size
            assert image.getpixel((4,4))[3] == 0
            return ImageChops.difference(image.convert('RGB'),original.convert('RGB'))
        corner = diff(export('right')).getbbox()
        assert corner[0]>600 and corner[1]>450 and corner[2]<800,corner
        act('compare-mark')
        wait("document.querySelector('[data-do=compare-mark]').textContent==='查看水印'")
        act('compare-mark')
        page.click('[data-val=center]')
        center = diff(export('center')).getbbox()
        assert abs(center[0]+center[2]-800)<12,center
        page.click('[data-val=tiled]')
        page.click('[data-val=style]')
        page.click('[data-val=cream]')
        page.locator('[data-key=opacity]').press('Home')
        page.locator('[data-key=scale]').press('End')
        weak = diff(export('weak'))
        page.locator('[data-key=opacity]').press('End')
        screen('tiled')
        strong = diff(export('tiled'))
        assert max(channel[1] for channel in weak.getextrema()) < 40
        assert max(channel[1] for channel in strong.getextrema()) > 120
        assert strong.getbbox()[1] < 130 and strong.getbbox()[3]>440
        page.click('[data-val=text]')
        page.fill('[data-key=text]', '<b>真实文字</b>')
        page.click('[data-val=style]')
        page.click('[data-val=text]')
        assert page.input_value('[data-key=text]') == '<b>真实文字</b>'
        act('reset')
        assert page.is_disabled('[data-do=run]')
        check()
        print(target.name,'OK · preview, lock, order, crop, dates, four styles, three positions, opacity, offline',flush=True)
    except Exception:
        print('failure',problems,page.locator('#toast').text_content(),page.locator('#main').inner_text()[-520:],flush=True)
        page.screenshot(path=target/'failure.png')
        raise
    finally:
        ctx.close()


def run(root, mobile):
    root.mkdir(exist_ok=True,parents=True)
    paths=inputs(root)
    digest=lambda: [hashlib.sha256(p.read_bytes()).digest() for p in paths]
    before=digest()
    with contextlib.closing(Workspace(root/'test-server')) as ws, sync_playwright() as pw:
        browser=pw.chromium.launch(channel='chrome',headless=True)
        try:
            exercise(browser,ws.start(),root/'windows',paths,1320,False)
            if mobile:
                exercise(browser,mobile.resolve().as_uri(),root/'offline',paths,390,True)
        finally:
            browser.close()
    assert before==digest()


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--output',type=Path)
    parser.add_argument('--offline',type=Path)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='studio-') as tmp:
        run(args.output or Path(tmp),args.offline)
