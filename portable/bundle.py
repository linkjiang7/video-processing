"""Produce an offline, single-file web edition and assets for the Android WebView."""
from pathlib import Path
import base64,re,hashlib
here=Path(__file__).resolve().parent
web=here.parent/'windows'/'app'/'web'
modules=here/'node_modules'
core=modules/'@ffmpeg'/'core'/'dist'/'umd'
def read(p):return p.read_text(encoding='utf8')
def data(p):return base64.b64encode(p.read_bytes()).decode()
def worker_js():
 return '\n;\n'.join(read(file) for file in [core/'ffmpeg-core.js',modules/'libheif-js'/'libheif-wasm'/'libheif-bundle.js',here/'pair.js',web/'repair.js',web/'studio.js',here/'texture.js',here/'neural.js',here/'worker.js'])
def tokens():
 return ('<script type="text/plain" id="worker-code">'+worker_js().replace('</script','<\\/script')+'</script>'+
         '<script type="text/plain" id="core-bytes">'+data(core/'ffmpeg-core.wasm')+'</script>')
def ai_tokens():
 runtime=modules/'onnxruntime-web'/'dist'
 def verified(path,digest):
  raw=path.read_bytes()
  if hashlib.sha256(raw).hexdigest()!=digest:raise ValueError('Invalid AI asset: '+path.name)
  return raw
 def part(key,content):
  return '<script type="text/plain" id="yx-'+key+'">'+content.replace('</script','<\\/script')+'</script>'
 lib=verified(runtime/'ort.wasm.bundle.min.mjs','51bd7168175767324ab0acfcfc4ca94a096a3826e3ebac9ccc4f195eb865f8dd')
 wasm=verified(runtime/'ort-wasm-simd-threaded.wasm','4b884c203b0fa48d057be3332c65513ff85aa3c5bddd6946acc0fab7ecda001d')
 model=verified(here/'models'/'LaMa-192.onnx','d0608e2f13272a84a83790f7ce6fb94e251fc750411a106e2a927631dc5c6abc')
 notices='\n'.join(read(here/'licenses'/name) for name in ('LaMa.txt','onnxruntime-LICENSE.txt','onnxruntime-ThirdPartyNotices.txt'))
 return (part('licenses',notices)+part('module',lib.decode())+
         part('wasm',base64.b64encode(wasm).decode())+part('model',base64.b64encode(model).decode()))

def pack(ai=False):
 raw=read(web/'index.html')
 raw=raw.replace('<title>映匣 · 媒体工具箱</title>','<title>映匣 · 离线媒体工具箱</title>')
 raw=raw.replace('<link rel="stylesheet" href="ui/style.css">','<style>'+read(web/'style.css')+'</style>')
 raw=re.sub(r'<script defer src="ui/.*?"></script>','',raw)
 raw=raw.replace('<head>',"""<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: blob:; media-src blob:; script-src 'unsafe-inline' 'wasm-unsafe-eval' blob:; worker-src blob:; style-src 'unsafe-inline'; connect-src 'none'; form-action 'none'; object-src 'none'; base-uri 'none'">""")
 scripts=[modules/'fflate'/'umd'/'index.js',web/'icons.js',web/'repair.js',web/'repair-editor.js',web/'studio.js',here/'offline.js',web/'app.js']
 js='\n;\n'.join(read(f) for f in scripts).replace('</script','<\\/script')
 head=raw.replace('</body>',tokens()+(ai_tokens() if ai else '')+'<script>'+js+'</script></body>')
 for svg in ['mark.svg','scene.svg']:head=head.replace('ui/'+svg,'data:image/svg+xml;base64,'+data(web/svg))
 dest=here/('offline-ai.html' if ai else 'offline.html')
 # Preserve the exact bytes of the Windows-built HTML embedded in the APK.
 dest.write_text(head,encoding='utf-8',newline='\r\n')
 print('offline file',dest.stat().st_size,hashlib.sha256(dest.read_bytes()).hexdigest())
 return dest
if __name__=='__main__':
 import argparse
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--ai',action='store_true',help='Create the standalone HTML with LaMa and ONNX Runtime Web')
 pack(parser.parse_args().ai)
