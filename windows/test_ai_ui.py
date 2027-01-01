"""End-to-end LaMa preview, comparison, cancellation and actual exports on localhost."""
import contextlib
import io
import os
from pathlib import Path
import tempfile
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright
from test_repair import fixture, media, Image
from service import Workspace


def run(browser, ws, directory, name, *, video=False, sample=False):
    page = browser.new_page(viewport={'width': 1320, 'height': 880}, locale='zh-CN')
    page.set_default_timeout(45000)
    errors, network, previews = [], [], []
    page.on('pageerror', lambda e: errors.append(str(e)))
    page.on('request', lambda r: network.append(r.url))
    page.on('response', lambda r: previews.append(r) if '/repair-preview/' in r.url else None)

    def act(mode):
        page.locator('[data-wm='+mode+']').first.click()

    def draw(rect):
        canvas = page.locator('canvas').first
        box = canvas.bounding_box()
        def point(x, y):
            return box['x']+x*box['width'], box['y']+y*box['height']
        page.mouse.move(*point(*rect[:2]))
        page.mouse.down()
        page.mouse.move(*point(*rect[2:]), steps=12)
        page.mouse.up()
        page.wait_for_selector('[data-zone]')

    def rendered():
        page.wait_for_function("""() => document.querySelector('.rx-wait').hidden""", timeout=120000)
        assert previews and previews[-1].status == 200
        assert 'image/png' in previews[-1].headers['content-type']
        page.wait_for_timeout(120)

    try:
        page.goto(ws.url)
        page.fill('#search', 'AI')
        assert page.locator('[data-tool=repairImage], [data-tool=repairVideo]').count() == 2
        page.click('[data-tool='+('repairVideo' if video else 'repairImage')+']')
        page.set_input_files('#choose', name)
        page.wait_for_selector('#repair-editor canvas')
        page.wait_for_selector('.rx-wait', state='hidden')
        page.wait_for_timeout(150)
        toggle = page.locator('[data-key=aiRepair]')
        assert not toggle.is_checked()
        page.locator('.rx-ai label').click()
        assert toggle.is_checked()
        draw((.388, .588, .56, .682) if sample else (.21, .28, .53, .57))
        act('white')
        page.wait_for_selector('[data-wm=solid]')
        assert not page.evaluate("document.querySelector('#main').scrollWidth>document.querySelector('#main').clientWidth+1")
        page.screenshot(path=directory/('editor-'+Path(name).stem+'.png'))
        if not video:
            # Leaving while loading must not repaint the editor when a stale request completes.
            with page.expect_request('**/repair-preview/**'):
                act('result')
            act('edit')
            page.wait_for_selector('.rx-wait', state='hidden')
            assert page.locator('[data-wm=edit]').first.get_attribute('aria-pressed') == 'true'
        act('compare')
        page.wait_for_selector('.rx-ai-wait')
        rendered()
        before = len(previews)
        page.locator('.rx-split').focus()
        page.keyboard.press('ArrowLeft')
        page.screenshot(path=directory/('compare-'+Path(name).stem+'.png'))
        act('result')
        page.wait_for_timeout(350)
        assert len(previews) == before
        assert 'AI' in page.locator('.rx-hint').inner_text()
        # A changed stencil must run a fresh preview. Repeatedly adjusting
        # from the base stencil must not accumulate dilation.
        original = previews[-1].body()
        for offset in (1, 0):
            act('edit')
            page.locator('[data-wm=margin][data-px="'+str(offset)+'"]').click()
            act('result')
            page.wait_for_selector('.rx-ai-wait')
            rendered()
            assert len(previews)>before
            assert (original==previews[-1].body())==(offset==0)
            before=len(previews)
        if video:
            act('next')
            page.wait_for_selector('.rx-ai-wait')
            rendered()
            assert len(previews) > before
        page.screenshot(path=directory/('result-'+Path(name).stem+'.png'))
        blob = previews[-1].body()
        preview = Image.open(io.BytesIO(blob))
        assert preview.width > 0 and preview.height > 0
        if not video:
            assert ws.still_memo and 'last' in ws.still_memo[1]
        page.click('[data-do=run]')
        page.wait_for_selector('#task .state:is(.done,.error,.partial)', timeout=240000)
        assert page.locator('#task .state.done').count() == 1, page.locator('#task').inner_text()
        out = list(ws.files.values())[-1]
        result = media.inspect(out)
        assert result['kind'] == ('video' if video else 'image')
        if video:
            assert result['hasAudio'] and abs(result['duration']-2) < .035
        else:
            assert ws.still_memo is None
            with Image.open(out) as im:
                assert im.size == preview.size and im.tobytes() == preview.tobytes()
                if not sample:
                    r, g, b, a = im.getpixel((87, 74))
                    assert b > 165 and r < 70 and g < 70 and a == 128, (r, g, b, a)
                    assert im.getpixel((113, 75)) == (0, 255, 0, 255)
                    assert im.getpixel((6, 75))[3] == 0
        outside = [u for u in network if u.startswith(('http:', 'https:')) and urlparse(u).netloc != urlparse(ws.url).netloc]
        assert not outside and not errors, errors
        print('OK', Path(name).name, 'preview, comparison, export, no external requests', flush=True)
    except Exception:
        page.screenshot(path=directory/'ui-failure.png')
        print(errors, page.locator('#toast').text_content(), page.locator('#screen').inner_text()[-450:], flush=True)
        raise
    finally:
        page.close()


def main(folder):
    fixture(folder)
    with contextlib.closing(Workspace(folder/'workspace')) as ws, sync_playwright() as pw:
        ws.start()
        browser = pw.chromium.launch(channel='chrome', headless=True)
        try:
            run(browser, ws, folder, folder/'letters.png')
            run(browser, ws, folder, folder/'lettering.mp4', video=True)
        finally:
            browser.close()


if __name__ == '__main__':
    if os.getenv('YX_AI_UI_DIR'):
        main(Path(os.environ['YX_AI_UI_DIR']).resolve())
    else:
        with tempfile.TemporaryDirectory(prefix='yx-neural-ui-') as tmp:
            main(Path(tmp))
