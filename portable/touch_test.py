"""Reproduce a vertical swipe starting on a slider in a phone-sized offline view."""
from pathlib import Path
import sys
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent / 'windows' / 'app'))
from media import inspect

def drag(page, session, x, y, dx, dy):
    for i in range(15):
        session.send('Input.dispatchTouchEvent', {
            'type': 'touchStart' if i == 0 else 'touchMove',
            'touchPoints': [{'x': x + dx * i / 14, 'y': y + dy * i / 14}]
        })
        page.wait_for_timeout(25)
    session.send('Input.dispatchTouchEvent', {'type':'touchEnd', 'touchPoints':[]})
    page.wait_for_timeout(400)

def run():
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome', headless=True)
        ctx = browser.new_context(offline=True, is_mobile=True, has_touch=True,
            viewport={'width':360, 'height':736}, device_scale_factor=3, locale='zh-CN')
        page = ctx.new_page()
        session = ctx.new_cdp_session(page)
        page.goto((here / 'offline.html').as_uri())
        page.locator('[data-tool=speed]').click()
        page.set_input_files('#choose', here.parent / 'windows' / 'test' / '样例 01.mp4')
        page.wait_for_selector('.filetitle')
        slider = page.locator('[data-key=speed]')
        assert slider.input_value() == '2'
        box = slider.bounding_box()
        y = box['y'] + box['height'] / 2
        drag(page, session, box['x'] + box['width'] * .7, y, 1, -350)
        assert slider.input_value() == '2', slider.input_value()
        assert page.locator('#out-speed').inner_text() == '2×'
        assert page.locator('.preview video').evaluate('e => e.playbackRate') == 2
        assert page.locator('#main').evaluate('e => e.scrollTop') > 20
        page.locator('[data-do=run]').click()
        page.wait_for_selector('.state.done', timeout=60000)
        with page.expect_download() as event:
            page.locator('a[download]').first.click()
        folder = here / 'exports'
        folder.mkdir(exist_ok=True)
        dest = folder / 'touch-2x.mp4'
        event.value.save_as(dest)
        assert abs(inspect(dest)['duration'] - 2) < .04
        slider.scroll_into_view_if_needed()
        box = slider.bounding_box()
        x, y = box['x'] + box['width'] * .47, box['y'] + box['height'] / 2
        drag(page, session, x, y, 86, 1)
        assert float(slider.input_value()) > 2.5, slider.input_value()
        page.touchscreen.tap(box['x'] + 45, y)
        page.wait_for_timeout(200)
        assert float(slider.input_value()) < 1.25
        slider.press('ArrowRight')
        assert page.locator('.preview video').evaluate('e => e.playbackRate') == float(slider.input_value())
        print('Vertical scroll kept 2x, 4s -> 2s. Horizontal drag, tap, keyboard and preview passed.')
        browser.close()

if __name__ == '__main__':
    run()
