"""Generate a tagged 10-bit HEVC test file with a 90° display matrix and check both output paths."""
from pathlib import Path
import subprocess, os, sys, tempfile
from playwright.sync_api import sync_playwright
portable=Path(__file__).resolve().parent
base=portable.parent/'windows'
sys.path[:0]=[str(base/'app'),str(portable)]
from media import FF,NO_WIN,inspect,process,Runner
from verify import check_pair,check_zip
def encode(*opts):
    subprocess.run([FF,'-nostdin','-loglevel','error','-y',*map(str,opts)],check=True,creationflags=NO_WIN)
src=base/'test'/'样例 01.mp4'
with tempfile.TemporaryDirectory(dir=base) as tmp:
    here=Path(tmp)
    raw=here/'hevc-base.mov'
    movie=here/'portrait.mov'
    encode('-i',src,'-t','2.5','-filter_threads','2','-vf','format=yuv420p10le','-c:v','libx265','-x265-params','log-level=error:pools=2:frame-threads=2','-tag:v','hvc1','-c:a','copy',raw)
    encode('-display_rotation:v:0',90,'-i',raw,'-c','copy','-bsf:v','hevc_metadata=colour_primaries=9:transfer_characteristics=18:matrix_coefficients=9','-movflags','+write_colr','-color_trc',18,'-color_primaries',9,'-colorspace',9,movie)
    meta=inspect(movie)
    print('source',meta,flush=True)
    assert meta['hdr'] and meta['vcodec']=='hevc' and meta['width']==360 and meta['height']==640
    jpg,mov=process('live',[(movie,meta)],{},here,Runner())
    assert inspect(mov)['width']==360 and inspect(mov)['height']==640 and not inspect(mov)['hdr']
    check_pair(jpg,mov)
    with sync_playwright() as pw:
        br=pw.chromium.launch(channel='chrome',headless=True)
        page=br.new_page(offline=True,viewport={'width':390,'height':844},locale='zh-CN')
        page.on('pageerror',lambda e:print('PAGE ERROR',str(e)[:120]))
        page.goto((portable/'offline.html').as_uri())
        page.locator('[data-tool=live]').click()
        page.locator('#choose').set_input_files(movie)
        page.wait_for_selector('.filetitle',timeout=40000)
        print('detected',page.locator('.filetitle').inner_text(),flush=True)
        page.locator('[data-do=run]').click()
        page.wait_for_selector('.state.done,.state.error',timeout=70000)
        assert page.locator('.state.done').count(),page.locator('.summary').inner_text()
        with page.expect_download() as ticket:page.locator('.summary a').click()
        dest=here/'portrait.zip'
        ticket.value.save_as(dest)
        check_zip(dest)
        page.locator('[data-do=detail]').click()
        page.locator('.live-output:enabled').wait_for()
        page.locator('.live-output').click()
        page.wait_for_selector('.live-output.playing')
        assert page.locator('.live-output video').evaluate('(v)=>v.videoWidth===360&&v.videoHeight===640')
        br.close()
    print('portrait HEVC+HLG pair and playback OK')
