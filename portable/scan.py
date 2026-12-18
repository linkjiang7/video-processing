from pathlib import Path
from playwright.sync_api import sync_playwright
import base64
root=Path(__file__).parent
p=root/'node_modules'/'@ffmpeg'/'core'/'dist'/'umd'
core=(p/'ffmpeg-core.js').read_text(encoding='utf-8')
w=base64.b64encode((p/'ffmpeg-core.wasm').read_bytes()).decode()
with sync_playwright() as pp:
    browser=pp.chromium.launch(channel='chrome',headless=True)
    page=browser.new_page()
    page.on('pageerror',lambda e: print('pageerror',e))
    page.on('console',lambda e:print(e.text[:400]))
    (root/'scan.html').write_text('<script id="bin" type="text/plain">'+w+'</script><script id="core" type="text/plain">'+core+'</script>',encoding='utf-8')
    page.goto((root/'scan.html').resolve().as_uri())
    ans=page.evaluate("""async()=>{let worker=new Worker(URL.createObjectURL(new Blob([document.querySelector('#core').textContent, ';onmessage=async ({data})=>{try{const c=await createFFmpegCore({wasmBinary:data});const log=[]; c.setLogger(({message})=>log.push(message)); c.exec("-hide_banner","-encoders");c.reset();c.exec("-hide_banner","-filters");c.reset();postMessage([Object.keys(c.FS.filesystems),log])}catch(e){postMessage(e.message)}}'],{type:"text/javascript"}))); let x=atob(document.querySelector('#bin').textContent);let v=new Uint8Array(x.length);for(let i=0;i<v.length;i++)v[i]=x.charCodeAt(i);return await new Promise((resolve,reject)=>{worker.onmessage=e=>resolve(e.data);worker.onerror=e=>reject(e.message);worker.postMessage(v,[v.buffer]);})}""")
    print(ans[0]);print('\n'.join(x for x in ans[1] if any(k in x for k in ['264','aac','opus','flac','vorbis','mp3','palette','atempo','reverse','mjpeg','libwebp','ffprobe','gif','transpose','scale ','hdr','tonemap','libaom'])))
    browser.close()
    (root/'scan.html').unlink(missing_ok=True)
