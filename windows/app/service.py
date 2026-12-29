"""Per-session API, shared by the desktop view and the optional LAN page."""
import io, os, json, secrets, threading, time, socket, ipaddress, shutil, tempfile, queue, zipfile, base64
from pathlib import Path
from flask import Flask, request, jsonify, abort, send_file, send_from_directory, Response
from werkzeug.serving import make_server, WSGIRequestHandler
from werkzeug.exceptions import HTTPException
import media

ASSETS=Path(__file__).resolve().parent/'web'
def token():return secrets.token_urlsafe(24)
class QuietRequest(WSGIRequestHandler):
    def log(self,*args): pass

def friendly(e):
    if isinstance(e,media.Cancelled): return '已取消'
    if isinstance(e,PermissionError): return '无法访问文件，请检查权限或关闭占用文件的程序'
    if isinstance(e,FileNotFoundError): return '文件已移动或删除，请重新添加'
    if isinstance(e,OSError) and e.errno==28:return '磁盘空间不足'
    if isinstance(e,(ValueError,OSError)): return str(e)[:300]
    return '处理时遇到问题，请检查素材或更换参数后再试'

def size_label(n):
    if n<1024:return f'{n} B'
    if n<1048576:return f'{n/1024:.1f} KB'
    return f'{n/1048576:.2f} MB'

def safe_private_ips():
    local=[ipaddress.ip_network(x) for x in ('192.168.0.0/16','10.0.0.0/8','172.16.0.0/12')]
    addresses=[]
    try:
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sock:
            # Choose the preferred local interface. UDP connect does not send a packet.
            sock.connect(('192.0.2.1',9))
            addresses.append(sock.getsockname()[0])
    except OSError: pass
    try:addresses += socket.gethostbyname_ex(socket.gethostname())[2]
    except OSError:pass
    return [s for s in dict.fromkeys(addresses) if any(ipaddress.ip_address(s) in net for net in local)]

class Workspace:
    def __init__(self,root,remote=False):
        self.root=Path(root)
        self.remote=remote
        self.dest=self.root/'导出'
        self.root.mkdir(parents=True,exist_ok=True)
        self.cache=Path(tempfile.mkdtemp(prefix='yx-',dir=self.root))
        if remote: self.dest=self.cache/'导出'
        self.dest.mkdir(exist_ok=True)
        self.preview=None
        self.still_memo=None
        self.sources={}
        self.files={}
        self.jobs={}
        self.lock=threading.RLock()
        self.work=queue.Queue()
        self.worker=threading.Thread(target=self.execute,daemon=True)
        self.worker.start()
        self.closed=False
        self.prefix='/'+token()+'/'
        self.server=None
        self.url=''
    def start(self,host='127.0.0.1'):
        self.server=make_server(host,0,create_app(self),threaded=True,request_handler=QuietRequest)
        self.url=f'http://{host}:{self.server.server_port}{self.prefix}'
        threading.Thread(target=self.server.serve_forever,daemon=True).start()
        return self.url
    def close(self):
        if self.closed:return
        self.closed=True
        with self.lock:
            if self.preview: self.preview[2].cancel()
            self.still_memo=None
            for j in self.jobs.values():
                if j['status'] in ('queued','running'): j['_runner'].cancel()
        self.work.put(None)
        if self.server:self.server.shutdown()
        self.worker.join(4)
        if not self.worker.is_alive():shutil.rmtree(self.cache,ignore_errors=True)
    def add(self,path,name=None,owned=False):
        if self.closed:raise ValueError('本次连接已结束')
        path=Path(path)
        info=media.inspect(path)
        info.update(id=token(),name=name or path.name)
        with self.lock:
            self.sources[info['id']]=(path,info,owned)
        return info
    def drop(self,ref):
        with self.lock:
            if self.preview and self.preview[0]==ref: self.preview[2].cancel()
            if self.still_memo and self.still_memo[0]==ref: self.still_memo=None
            record=self.sources.pop(ref,None)
            if record and record[2]:
                if any(ref in j['_ids'] and j['status'] in ('queued','running') for j in self.jobs.values()):return
                try:record[0].unlink(missing_ok=True)
                except OSError:pass
    def submit(self,kind,ids,options):
        if self.closed or not isinstance(kind,str) or kind not in media.TOOLS: raise ValueError('当前工具不可用')
        if not isinstance(options,dict) or not isinstance(ids,list) or not 1<=len(ids)<=100:raise ValueError('请添加 1 至 100 个文件')
        with self.lock:
            if len([j for j in self.jobs.values() if j['status'] in ('queued','running')])>=20:raise ValueError('任务较多，请稍后再试')
            if any(not isinstance(i,str) or i not in self.sources for i in ids): raise ValueError('素材已过期，请重新添加')
            if self.remote and options.get('aiRepair') is True:raise ValueError('AI 自然修补仅在本机窗口内可用')
            if self.preview and self.preview[0] in ids:self.preview[2].cancel()
            items=[self.sources[i][:2] for i in ids]
            if any(i['kind']!=media.TYPES[kind] for _,i in items):raise ValueError('请添加正确类型的素材')
            if kind=='stitch' and len(items)<2:raise ValueError('拼接至少需要 2 张图片')
            if kind in ('repairImage','repairVideo') and len(items)!=1:raise ValueError('去水印每次处理一个文件')
            if kind=='watermark' and len(items)!=1:raise ValueError('加水印一次处理 1 张图片')
            if kind=='wallpaper' and len(items)>4:raise ValueError('拍立得壁纸支持 1 至 4 张图片')
            groups=[items] if kind in ('stitch','wallpaper') else [[i] for i in items]
            key=token()
            job=dict(id=key,tool=kind,title=media.TOOLS[kind],name=items[0][1]['name'],count=len(items),
                     created=int(time.time()*1000),status='queued',progress=0,message='等待处理',results=[],errors=[],
                     inputBytes=sum(i['size'] for _,i in items),_groups=groups,_ids=ids,_options=options,_dest=self.dest,
                     folder='下载到设备' if self.remote else str(self.dest))
            def progress(fraction,label):
                with self.lock:
                    pos=job['_index']
                    job.update(progress=min(99,round((pos+fraction)/len(groups)*100)),
                               message=(f'{pos+1}/{len(groups)} · ' if len(groups)>1 else '')+label)
            job['_runner']=media.Runner(progress)
            if (kind=='repairImage' and options.get('aiRepair') is True and
                    self.still_memo and self.still_memo[0]==ids[0]):
                job['_runner'].still_memo=self.still_memo[1]
                self.still_memo=None
            self.jobs[key]=job
            self.work.put(job)
            return key
    def execute(self):
        while True:
            job=self.work.get()
            if job is None:return
            run=job['_runner']
            try:
                run.check()
                job.update(status='running')
                for idx,items in enumerate(job['_groups']):
                    job['_index']=idx
                    run.check()
                    try:
                        outputs=media.process(job['tool'],items,job['_options'],job['_dest'],run)
                        with self.lock:
                            for out in outputs:
                                fid=token()
                                self.files[fid]=out
                                job['results'].append(dict(id=fid,name=out.name,size=out.stat().st_size))
                    except media.Cancelled:raise
                    except Exception as e:
                        job['errors'].append(dict(name=items[0][1]['name'],reason=friendly(e)))
                with self.lock:
                    if job['errors']:
                        job.update(status='partial' if job['results'] else 'error',message='部分文件失败' if job['results'] else '处理失败')
                    else:job.update(status='done',message='已完成',progress=100)
            except media.Cancelled:
                job.update(status='cancelled',message='已取消')
            except Exception as e:
                job.update(status='error',message=friendly(e))
            finally:
                run.still_memo=None
                with self.lock:
                    for path,i in sum(job['_groups'],[]):
                        if i['id'] not in self.sources and path.parent==self.cache:
                            if not any(i['id'] in j['_ids'] and j['status']=='queued' for j in self.jobs.values()):
                                try:path.unlink(missing_ok=True)
                                except OSError:pass
    def overview(self):
        with self.lock:
            return {k:{a:(list(b) if isinstance(b,list) else b) for a,b in v.items() if not a.startswith('_')} for k,v in self.jobs.items()}
    def active(self):
        with self.lock:return any(j['status'] in ('running','queued') for j in self.jobs.values())
    def archive(self,key):
        with self.lock:
            job=self.jobs.get(key)
            if not job or not job['results'] or job['status'] in ('queued','running'):abort(404)
            dest=self.cache/(key+'.zip')
            if not dest.exists():
                tmp=dest.with_suffix('.part')
                with zipfile.ZipFile(tmp,'w',allowZip64=True) as archive:
                    for result in job['results']:
                        f=self.files[result['id']]
                        archive.write(f,(f.parent.name+'/' if job['tool']=='live' else '')+f.name)
                tmp.replace(dest)
            return dest

def create_app(ws):
    app=Flask(__name__,static_folder=None)
    app.config['MAX_CONTENT_LENGTH']=2*1024**3 if ws.remote else 16*1024**3
    app.json.ensure_ascii=False
    base=ws.prefix
    @app.before_request
    def guard():
        if ws.closed:abort(410)
        if ws.url and request.host_url.rstrip('/')!=ws.url.split(base)[0]:abort(403)
        if request.headers.get('Origin') and request.headers['Origin']!=request.host_url.rstrip('/'):abort(403)
        if request.method=='POST' and request.headers.get('X-Yingxia')!='1':abort(403)
    @app.after_request
    def headers(response):
        response.headers.update({'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
            'Content-Security-Policy':"default-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; script-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"})
        return response
    @app.errorhandler(Exception)
    def on_error(e):
        if isinstance(e,HTTPException):return jsonify(error='上传文件超出大小限制' if e.code==413 else '无法访问，请检查连接或重新选择文件'),e.code
        return jsonify(error=friendly(e)),400
    @app.get(base)
    def index():return send_from_directory(ASSETS,'index.html')
    @app.get(base+'ui/<name>')
    def ui(name):
        mimes={'js':'text/javascript','css':'text/css','svg':'image/svg+xml'}
        return send_from_directory(ASSETS,name,mimetype=mimes.get(name.split('.')[-1]))
    @app.get(base+'info')
    def info():
        return jsonify(remote=ws.remote,aiRepair=not ws.remote and (media.ROOT/'models/LaMa.onnx').is_file(),dest='下载到设备' if ws.remote else str(ws.dest),
                       types=dict(image=sorted(media.IMGS),video=sorted(media.VIDEOS),audio=sorted(media.AUDIO)))
    @app.post(base+'add')
    def add():
        name=request.args.get('name','').replace('\\','/').split('/')[-1][:240]
        ext=Path(name).suffix[1:].lower()
        if ext not in media.IMGS | media.VIDEOS | media.AUDIO:raise ValueError('暂不支持此格式')
        if ws.remote and len(ws.sources)>=100:raise ValueError('会话最多保留 100 个素材，请移除部分文件')
        count=request.content_length
        if not count or count+220*1024*1024>shutil.disk_usage(ws.cache).free:raise ValueError('文件为空或临时空间不足')
        file=ws.cache/(token()+'.'+ext)
        try:
            with file.open('xb') as stream:shutil.copyfileobj(request.stream,stream,1024*1024)
            return jsonify(ws.add(file,name,True))
        except Exception:
            file.unlink(missing_ok=True)
            raise
    @app.post(base+'remove/<ref>')
    def remove(ref):
        ws.drop(ref)
        return jsonify(ok=True)
    @app.post(base+'photo-white/<ref>')
    def photo_white(ref):
        if not request.content_length or request.content_length > 1024:
            abort(400)
        record=ws.sources.get(ref)
        if not record:abort(404)
        path,info,_=record
        return jsonify(media.photo_white(path,info,request.get_json()))
    @app.post(base+'repair-preview/<ref>')
    def repair_preview(ref):
        if ws.remote or not request.content_length or request.content_length > 2*1024*1024:
            abort(400)
        options = request.get_json()
        if not isinstance(options, dict) or options.get('aiRepair') is not True:
            abort(400)
        ticket = options.get('ticket')
        if not isinstance(ticket, str) or not 1 <= len(ticket) <= 64:
            abort(400)
        runner = media.Runner()
        with ws.lock:
            if ws.closed: abort(410)
            record = ws.sources.get(ref)
            if not record: abort(404)
            if ws.preview: ws.preview[2].cancel()
            ws.preview = (ref, ticket, runner)
            if record[1]['kind'] == 'image':
                if not ws.still_memo or ws.still_memo[0] != ref:
                    ws.still_memo = (ref, {})
                runner.still_memo = ws.still_memo[1]
            else:
                ws.still_memo = None
        try:
            import natural
            data = natural.preview(*record[:2], options, runner)
            return Response(data, mimetype='image/png')
        finally:
            with ws.lock:
                if ws.preview and ws.preview[2] is runner:
                    ws.preview = None
    @app.post(base+'stop-preview/<ref>')
    def stop_preview(ref):
        if ws.remote or not request.content_length or request.content_length > 256:
            abort(400)
        data = request.get_json()
        if not isinstance(data, dict): abort(400)
        with ws.lock:
            if ws.preview and ws.preview[:2] == (ref, data.get('ticket')):
                ws.preview[2].cancel()
        return jsonify(ok=True)
    @app.get(base+'source/<ref>')
    def source(ref):
        record=ws.sources.get(ref)
        if not record:abort(404)
        path,info,_=record
        if request.args.get('thumb'):
            timearg=media.number(request.args,'t',0,0,864000)
            buf,mime=media.thumb(path,info,timearg)
            return Response(buf,mimetype=mime)
        if info['kind']=='image':abort(403)
        ext=path.suffix[1:].lower()
        mime={'mp4':'video/mp4','m4v':'video/mp4','mov':'video/mp4','webm':'video/webm','m4a':'audio/mp4',
              'ogg':'audio/ogg','opus':'audio/ogg','aac':'audio/aac','mp3':'audio/mpeg','wav':'audio/wav','flac':'audio/flac'}.get(ext,'application/octet-stream')
        return send_file(path,conditional=True,mimetype=mime)
    @app.get(base+'jobs')
    def jobs():return jsonify(ws.overview())
    @app.post(base+'jobs')
    def submit():
        data=request.get_json()
        return jsonify(id=ws.submit(data.get('tool'),data.get('files'),data.get('options',{})))
    @app.post(base+'cancel/<ref>')
    def cancel(ref):
        with ws.lock:
            if ref not in ws.jobs:abort(404)
            ws.jobs[ref]['_runner'].cancel()
        return jsonify(ok=True)
    @app.get(base+'file/<ref>')
    def result(ref):
        if ref not in ws.files:abort(404)
        return send_file(ws.files[ref],as_attachment=True,conditional=True)
    @app.get(base+'zip/<ref>')
    def archive(ref):
        return send_file(ws.archive(ref),as_attachment=True,download_name='映匣_'+ws.jobs[ref]['title']+'.zip')
    return app
