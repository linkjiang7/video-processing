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
 return '\n;\n'.join(read(file) for file in [core/'ffmpeg-core.js',modules/'libheif-js'/'libheif-wasm'/'libheif-bundle.js',here/'pair.js',web/'repair.js',web/'studio.js',here/'worker.js'])
def tokens():
 return ('<script type="text/plain" id="worker-code">'+worker_js().replace('</script','<\\/script')+'</script>'+
         '<script type="text/plain" id="core-bytes">'+data(core/'ffmpeg-core.wasm')+'</script>')
def pack():
 raw=read(web/'index.html')
 raw=raw.replace('<title>映匣 · 媒体工具箱</title>','<title>映匣 · 离线媒体工具箱</title>')
 raw=raw.replace('<link rel="stylesheet" href="ui/style.css">','<style>'+read(web/'style.css')+'</style>')
 raw=re.sub(r'<script defer src="ui/.*?"></script>','',raw)
 raw=raw.replace('<head>',"""<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data: blob:; media-src blob:; script-src 'unsafe-inline' 'wasm-unsafe-eval' blob:; worker-src blob:; style-src 'unsafe-inline'; connect-src 'none'; form-action 'none'; object-src 'none'; base-uri 'none'">""")
 scripts=[modules/'fflate'/'umd'/'index.js',web/'icons.js',web/'repair.js',web/'repair-editor.js',web/'studio.js',here/'offline.js',web/'app.js']
 js='\n;\n'.join(read(f) for f in scripts).replace('</script','<\\/script')
 head=raw.replace('</body>',tokens()+'<script>'+js+'</script></body>')
 for svg in ['mark.svg','scene.svg']:head=head.replace('ui/'+svg,'data:image/svg+xml;base64,'+data(web/svg))
 dest=here/'offline.html'
 # Preserve the exact bytes of the Windows-built HTML embedded in the APK.
 dest.write_text(head,encoding='utf-8',newline='\r\n')
 print('offline file',dest.stat().st_size,hashlib.sha256(dest.read_bytes()).hexdigest())
 return dest
if __name__=='__main__':pack()
