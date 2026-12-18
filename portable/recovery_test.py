"""Offline recovery cases. Browser checks include a simulated Android save bridge."""
from pathlib import Path
import hashlib
import io
import subprocess
import sys
import tempfile
import zipfile
from playwright.sync_api import sync_playwright

here = Path(__file__).resolve().parent
windows = here.parent / 'windows'
sys.path.insert(0, str(windows / 'app'))
from media import FF, inspect

sources = windows / 'test'
html = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else here / 'offline.html'
video = sources / '样例 01.mp4'
photo = sources / '照片 一个.jpg'
sound = sources / 'sound.wav'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load(page):
    page.set_default_timeout(30000)
    page.goto(html.as_uri())
    page.wait_for_selector('[data-tool=live]')


def choose(page, key, files):
    page.locator(f'[data-tool={key}]').click()
    page.set_input_files('#choose', files)
    page.wait_for_selector('.filetitle')


def run(page, expected='done'):
    page.locator('[data-do=run]').click()
    page.wait_for_selector(f'#task .state.{expected}', timeout=65000)


def reset(page):
    page.locator('[data-do=back]').click()
    page.wait_for_selector('[data-tool=live]')


def recovery(page, tmp):
    load(page)
    silent = tmp / '静音样片.mp4'
    subprocess.run([FF, '-nostdin', '-v', 'error', '-i', str(video), '-an', '-c:v', 'copy', str(silent)], check=True)
    choose(page, 'extract', silent)
    run(page, 'error')
    assert '音轨' in page.locator('#task .errorline').inner_text()
    assert not page.locator('#task a[download]').count()
    page.locator('[data-do=clear]').click()
    page.set_input_files('#choose', video)
    page.wait_for_selector('.filetitle')
    run(page)
    with page.expect_download() as ticket:
        page.locator('#task a[download]').click()
    audio = tmp / 'audio.mp3'
    ticket.value.save_as(audio)
    assert abs(inspect(audio)['duration'] - 4) < 0.08
    reset(page)
    print('Silent clip rejected. Next extraction decoded successfully.', flush=True)

    choose(page, 'privacy', [
        {'name': '空白.jpg', 'mimeType': 'image/jpeg', 'buffer': b''},
        {'name': '坏图.png', 'mimeType': 'image/png', 'buffer': b'not an image'},
        {'name': '合成图.jpg', 'mimeType': 'image/jpeg', 'buffer': photo.read_bytes()},
        {'name': '合成图.jpg', 'mimeType': 'image/jpeg', 'buffer': photo.read_bytes()},
    ])
    message = page.locator('#toast').text_content()
    assert '空白.jpg' in message and '坏图.png' in message
    assert page.locator('.filetitle').count() == 2
    run(page)
    with page.expect_download() as ticket:
        page.locator('#task a[download]').click()
    with zipfile.ZipFile(io.BytesIO(ticket.value.path().read_bytes())) as z:
        assert z.namelist() == ['合成图_清除EXIF.jpg', '合成图_清除EXIF (2).jpg']
        assert z.testzip() is None
        for index, name in enumerate(z.namelist()):
            path = tmp / f'clean{index}.jpg'
            path.write_bytes(z.read(name))
            assert not inspect(path)['exif'] and not inspect(path)['gps']
    reset(page)
    print('Invalid and empty pictures skipped. Duplicate file names remained distinct.', flush=True)

    # Drive cancellation through the app's own API so fast devices cannot finish first.
    page.locator('[data-tool=reverse]').click()
    # The page resets its chooser after every selection, including repeat imports.
    page.evaluate("""() => document.querySelector('#choose').addEventListener(
        'change', event => { window.fixture = event.target.files[0] },
        {capture: true, once: true}
    )""")
    page.set_input_files('#choose', video)
    page.wait_for_selector('.filetitle')
    result = page.evaluate("""async () => {
        const app = window.YXLocal;
        const added = await app.add(window.fixture);
        delete window.fixture;
        const opts = {tool:'reverse',files:[added.id],options:{sound:true}};
        const deck = {reverse:['视频倒放']};
        const first = await app.api('jobs', opts, deck);
        const second = await app.api('jobs', opts, deck);
        const deadline = performance.now() + 15000;
        let jobs = await app.api('jobs');
        while (jobs[first.id].status === 'queued' && performance.now() < deadline) {
            await new Promise(resolve => setTimeout(resolve, 5));
            jobs = await app.api('jobs');
        }
        if (jobs[first.id].status !== 'running' || jobs[second.id].status !== 'queued')
            throw Error('Expected one running and one queued job');
        await app.api('cancel/' + second.id);
        await app.api('cancel/' + first.id);
        await app.api('remove/' + added.id);
        jobs = await app.api('jobs');
        return [first, second].map(({id}) => [jobs[id].status, jobs[id].results.length]);
    }""")
    assert result == [['cancelled', 0], ['cancelled', 0]], result
    run(page)
    with page.expect_download() as ticket:
        page.locator('#task a[download]').click()
    reverse = tmp / 'reverse.mp4'
    ticket.value.save_as(reverse)
    assert abs(inspect(reverse)['duration'] - 4) < 0.08
    reset(page)
    print('Both queued and running jobs cancelled. Next job completed.', flush=True)


def save_bridge(page):
    # Test the WebView side only. Actual APK installation is not needed for this test.
    page.add_init_script("""
        window.sim = {writes: 0, fail: false, finished: 0, aborted: 0, bytes: 0};
        window.YingXiaSave = {
            begin(name, mime, size) {
                Object.assign(window.sim, {name, mime, size, bytes:0, writes:0});
                window.pieces = [];
            },
            write(data) {
                if (window.sim.fail && window.sim.writes === 1) return false;
                const length = atob(data).length;
                if (length > 196608) throw new Error('chunk too large');
                window.pieces.push(Uint8Array.from(atob(data), c => c.charCodeAt(0)));
                window.sim.writes++;
                window.sim.bytes += length;
                return true;
            },
            finish() {
                window.sim.finished++;
                return window.sim.bytes === window.sim.size;
            },
            abort() { window.sim.aborted++; window.pieces = []; }
        };
    """)
    load(page)
    choose(page, 'audio', sound)
    page.select_option('[data-key=format]', 'wav')
    run(page)
    link = page.locator('#task a[download]')
    for accept, fail, expected in [(False, False, '未保存'), (True, True, '写入失败'), (True, False, '已保存')]:
        page.evaluate('v=>window.sim.fail=v', fail)
        link.click()
        assert page.evaluate('window.YXLocal.saving()')
        page.evaluate('v=>window.yxDestination(v)', accept)
        assert not page.evaluate('window.YXLocal.saving()')
        assert expected in page.locator('#toast').text_content()
        if fail:
            assert page.evaluate('window.sim.writes === 1 && !window.pieces.length')
    state = page.evaluate('window.sim')
    assert state['aborted'] == 1 and state['finished'] == 1
    assert state['writes'] > 1 and state['size'] == state['bytes']
    assert state['name'].endswith('.wav') and state['mime'] == 'audio/wav'
    assert link.evaluate("""async a => {
        const source = window.YXLocal.blob(a.getAttribute('href').split('/').pop());
        const expected = new Uint8Array(await source.arrayBuffer());
        const output = new Uint8Array(await new Blob(window.pieces).arrayBuffer());
        return expected.length === output.length && expected.every((x, i) => x === output[i]);
    }""")
    print('Simulated Android save: cancellation, failed write and multi-chunk retry passed.', flush=True)


def main():
    before = {src: digest(src) for src in (video, photo, sound)}
    requests, errors = [], []
    with tempfile.TemporaryDirectory(dir=here) as directory, sync_playwright() as pw:
        browser = pw.chromium.launch(channel='chrome', headless=True)
        ctx = browser.new_context(locale='zh-CN', offline=True, accept_downloads=True)
        ctx.on('request', lambda req: requests.append(req.url) if req.url.startswith('http') else None)
        for check in (recovery, save_bridge):
            page = ctx.new_page()
            page.on('pageerror', lambda e: errors.append(str(e)))
            if check == recovery:
                recovery(page, Path(directory))
            else:
                save_bridge(page)
            page.close()
        browser.close()
    assert before == {p: digest(p) for p in before}
    assert not errors and not requests, (errors, requests)
    print('Source hashes preserved. No HTTP requests or uncaught page errors.')


if __name__ == '__main__':
    main()
