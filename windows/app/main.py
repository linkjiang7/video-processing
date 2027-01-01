"""映匣 Windows desktop launcher."""
import ctypes, os, sys, webbrowser, threading, traceback, json, time, tempfile, shutil
from pathlib import Path
from service import Workspace, safe_private_ips, media, io, base64, ASSETS
import qrcode
import webview

ROOT=media.ROOT
desktop=phone=window=None
phone_lock=threading.Lock()

def box(text,flags=0x10):
    return ctypes.windll.user32.MessageBoxW(0,text,'映匣 · 媒体工具箱',flags)

def phone_state():
    if not phone:return dict(active=False,addresses=safe_private_ips())
    mem=io.BytesIO()
    code=qrcode.QRCode(border=2,box_size=6)
    code.add_data(phone.url)
    code.make_image().save(mem,format='PNG')
    return dict(active=True,url=phone.url,qr=base64.b64encode(mem.getvalue()).decode('ascii'),busy=phone.active())

class Bridge:
    def pick(self,kind):
        exts={'image':media.IMGS,'video':media.VIDEOS,'audio':media.AUDIO}[kind]
        mask=';'.join('*.'+s for s in sorted(exts))
        paths=window.create_file_dialog(webview.FileDialog.OPEN,allow_multiple=True,
            file_types=(f'支持的文件 ({mask})','所有文件 (*.*)'))
        result=dict(files=[],errors=[])
        if paths and len(paths)>100: return dict(files=[],errors=['一次最多选择 100 个文件'])
        for f in (paths or []):
            try: result['files'].append(desktop.add(f))
            except Exception as e: result['errors'].append(Path(f).name+' · '+str(e)[:120])
        return result
    def folder(self):
        paths=window.create_file_dialog(webview.FileDialog.FOLDER,directory=str(desktop.dest))
        if paths:
            p=Path(paths[0])
            if not p.is_dir():return str(desktop.dest)
            desktop.dest=p
            try:(ROOT/'偏好.json').write_text(json.dumps({'dest':str(p)},ensure_ascii=False),encoding='utf8')
            except OSError:pass
        return str(desktop.dest)
    def show(self,key):
        path=desktop.dest
        if key in desktop.files:path=desktop.files[key].parent
        if not path.is_dir():return False
        os.startfile(str(path))
        return True
    def browser(self):
        webbrowser.open(desktop.url,new=2)
        return True
    def mobile(self,op,addr=''):
        global phone
        with phone_lock:
            if op=='start' and not phone:
                if addr not in safe_private_ips():return dict(error='未找到这个局域网地址，请重新连接 Wi-Fi')
                candidate=Workspace(ROOT,remote=True)
                try:
                    candidate.start(addr)
                    phone=candidate
                except BaseException:
                    candidate.close()
                    return dict(error='无法开启局域网服务，请检查网络后重试')
            if op=='stop' and phone:
                phone.close()
                phone=None
            return phone_state()

def closing():
    if desktop.active() or phone:
        text='还有任务正在处理，退出将中止任务。' if desktop.active() else ''
        if phone:text+='手机连接将断开，手机端临时文件会被清理。'
        return box(text+'\n确定退出映匣吗？',0x24|0x100)==6
    return True

def run():
    global desktop,window
    if not all(Path(p).is_file() for p in (media.FF,media.PROBE)):
        raise FileNotFoundError('请将 bin 目录和映匣程序放在一起。')
    desktop=Workspace(ROOT)
    try:
        if (ROOT/'偏好.json').is_file():
            d=Path(json.loads((ROOT/'偏好.json').read_text(encoding='utf8'))['dest'])
            if d.is_absolute() and d.is_dir(): desktop.dest=d
    except (ValueError,OSError,TypeError,KeyError):pass
    url=desktop.start()
    try:
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID('Yingxia.Local.MediaKit')
        user=ctypes.windll.user32
        w=max(900,min(1260,round(user.GetSystemMetrics(0)*.88)))
        h=max(640,min(865,round(user.GetSystemMetrics(1)*.89)))
        webview.settings['ALLOW_FILE_URLS']=False
        webview.settings['OPEN_EXTERNAL_LINKS_IN_BROWSER']=False
        window=webview.create_window('映匣  ·  媒体工具箱',url+'#desktop',js_api=Bridge(),
            width=w,height=h,min_size=(840,590),background_color='#F6F8FC',text_select=True,
            localization={'global.quitConfirmation':'要退出映匣吗？','global.ok':'确定','global.cancel':'取消'})
        window.events.closing+=closing
        webview.start(gui='edgechromium',private_mode=True,storage_path=str(desktop.cache/'WebView'))
    finally:
        if phone:phone.close()
        desktop.close()

def check_studio():
    """Packaged smoke test. Synthetic pixels, no server or device access."""
    from PIL import Image, ImageDraw, ImageChops
    with tempfile.TemporaryDirectory(prefix='yx-studio-') as folder:
        out=Path(folder)
        source=out/'photo.png'
        original=Image.new('RGB',(256,192),'#2d6698')
        ImageDraw.Draw(original).rectangle((97,74,158,93),fill='white')
        original.save(source)
        items=[(source,media.inspect(source))]
        def apply(kind,data,count=1):
            result=media.process(kind,items*count,data,out,media.Runner())
            with Image.open(result[0]) as picture:
                return picture.convert('RGB')
        mark=apply('watermark',dict(text='@映匣',placement='tiled'))
        assert ImageChops.difference(mark,original).getbbox()
        paper=apply('wallpaper',dict(caption='一日晴',backdrop='mist',paper='film'),4)
        assert paper.size==(1440,3120) and paper.getpixel((720,200))[0]>100
        ai=apply('repairImage',dict(aiRepair=True,regions=[dict(type='rect',x=.36,y=.36,w=.28,h=.16)]))
        assert ai.getpixel((120,80))[0] < 165 and ai.getpixel((30,25))==original.getpixel((30,25))
        # Exercise the bundled NumPy FFT on a periodic pattern with a missing strip.
        import numpy as np
        y,x=np.indices((192,256))
        pattern=np.repeat((76+95*((x//9+y//9)%2))[:,:,None],3,axis=2).astype('u1')
        test=Image.fromarray(pattern)
        test.paste("white",(96,82,158,99))
        test.save(source)
        ai=apply('repairImage',dict(aiRepair=True,regions=[dict(type='rect',x=96/256,y=82/192,w=62/256,h=17/192)]))
        diff=np.abs(np.asarray(ai).astype('f')-pattern)
        assert diff[82:99,96:158].mean()<12 and not diff[:80].any()


if __name__=='__main__':
    if sys.argv[1:]==['--check-studio']:
        try:
            check_studio()
        except Exception:
            (ROOT/'自检错误.log').write_text(traceback.format_exc(),encoding='utf8')
            sys.exit(1)
        sys.exit(0)
    try:run()
    except Exception as e:
        try:(ROOT/'启动错误.log').write_text(traceback.format_exc(),encoding='utf8')
        except OSError:pass
        box('启动失败。请确认目录完整且已安装 Microsoft Edge WebView2。\n'+str(e)[:350])
