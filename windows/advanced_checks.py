from pathlib import Path
import sys,subprocess,tempfile,shutil,io,json,time,threading,statistics
from PIL import Image,ImageChops,ImageStat
base=Path(__file__).resolve().parent
sys.path.insert(0,str(base/'app'))
from media import FF, NO_WIN, inspect, probe, process, Runner
from service import Workspace,create_app
src=base/'test'/'样例 01.mp4'
ff=[FF,'-nostdin','-v','error','-y']
def make(*args):subprocess.run([*ff,*map(str,args)],check=True,creationflags=NO_WIN)
def frame(path,t):
    return Image.open(io.BytesIO(subprocess.check_output([*ff,'-ss',str(t),'-i',str(path),'-frames:v','1','-f','image2pipe','-c:v','png','-'],creationflags=NO_WIN))).convert('RGB')
def diff(a,b):return statistics.mean(ImageStat.Stat(ImageChops.difference(a,b)).mean)
def exact_frame(path,index):
    args=[*ff,'-i',str(path),'-vf',f'select=eq(n\\,{index})','-frames:v','1','-f','image2pipe','-c:v','png','-']
    return Image.open(io.BytesIO(subprocess.check_output(args,creationflags=NO_WIN))).convert('RGB')
def paircheck(input,start,end,cover,sound=True):
    jpg,mov=go(input,'live',start=start,end=end,cover=cover,sound=sound)
    data=probe(mov);v=data['streams'][0];t=float(data['streams'][-1]['start_time'])
    assert float(v['start_time'])==0,v
    assert abs(t-(cover-start))<.035,(t,cover,start)
    assert bool([s for s in data['streams'] if s['codec_type']=='audio'])==sound
    err=diff(Image.open(jpg).convert('RGB'),frame(mov,t))
    assert err<6,err
    print('pair',start,end,cover,'marker',t,'duration',v['duration'],'mean abs diff',round(err,3),flush=True)
    ex=base/'resources'/'exiftool-13.68_64'/'exiftool.exe'
    if ex.exists():
        # ASCII paths for ExifTool on Windows
        shutil.copy(jpg,dest/'still.jpg');shutil.copy(mov,dest/'motion.mov')
        tags=json.loads(subprocess.check_output([ex,'-j','-ee','-ContentIdentifier','-StillImageTime','still.jpg','motion.mov'],cwd=dest,creationflags=NO_WIN,stderr=subprocess.DEVNULL))
        assert tags[0]['ContentIdentifier']==tags[1]['ContentIdentifier']==data['format']['tags']['com.apple.quicktime.content.identifier'],tags
        assert tags[1]['StillImageTime']==-1,tags
        print('ExifTool confirmed identifier and still-image time',flush=True)
def go(file,kind,**opts):return process(kind,[(file,inspect(file))],opts,dest,Runner())
with tempfile.TemporaryDirectory(dir=base) as td:
    dest=Path(td)
    paircheck(src,.25,3.25,1.6)
    paircheck(src,1,4,4,False)
    paircheck(src,0,2.5,0)
    mute=dest/'mute.mp4'
    make('-i',src,'-an','-c:v','copy',mute)
    paircheck(mute,.423,2.6,1.3,False)
    a=go(mute,'speed',speed=.5)[0]
    assert not inspect(a)['hasAudio']
    try:go(mute,'extract')
    except ValueError as e:assert '音轨' in str(e)
    else:raise RuntimeError('silent track should fail')
    b=go(src,'rotate',mirror='h',angle='90')[0]
    first=frame(src,0).transpose(Image.Transpose.FLIP_LEFT_RIGHT).transpose(Image.Transpose.ROTATE_270)
    assert diff(first,frame(b,0))<6
    for kind in ['reverse','speed','rotate','videozip']:
        r=go(mute,kind)[0];assert not inspect(r)['hasAudio']
    long=dest/'test1080.mp4'
    make('-f','lavfi','-i','testsrc2=duration=6:size=1920x1080:rate=30','-f','lavfi','-i','sine=duration=6:frequency=260','-c:v','libx264','-threads','5','-preset','ultrafast','-crf','21','-c:a','aac',long)
    rev=go(long,'reverse')[0]
    d=probe(rev)
    print('segment reverse', d['streams'][0]['nb_frames'], 'frames',flush=True)
    assert abs(inspect(rev)['duration']-6)<.07
    assert int(d['streams'][0]['nb_frames'])==180,d
    assert abs(float(d['streams'][1]['duration'])-6)<.07
    assert diff(exact_frame(rev,0),exact_frame(long,179))<6
    assert diff(exact_frame(rev,179),exact_frame(long,0))<6
    print('mirror, speed, segment reversal and mute paths OK',flush=True)
    # Animated privacy and compressed exports
    still=base/'test'/'照片 一个.jpg'
    gif=go(src,'gif',start=0,end=1,edge=320)[0]
    g=go(gif,'privacy')[0];assert inspect(g)['frames']==inspect(gif)['frames']
    for ext in ['heic','jpg','webp','png','avif','tiff']:
        im=go(still,'convert',format=ext)[0]
        cleaned=go(im,'privacy')[0]
        assert not inspect(cleaned)['gps']
    print('cleaner round-trip OK',flush=True)
    ws=Workspace(dest/'server')
    try:
        app=create_app(ws);client=app.test_client()
        assert client.get('/info').status_code==404
        assert client.post(ws.prefix+'jobs').status_code==403
        assert client.get(ws.prefix+'info',headers={'Origin':'https://example.com'}).status_code==403
        s=ws.add(long)
        j=ws.submit('reverse',[s['id']],{})
        for _ in range(100):
            if ws.jobs[j]['_runner'].proc:break
            time.sleep(.02)
        ws.jobs[j]['_runner'].cancel()
        for _ in range(100):
            if not ws.active():break
            time.sleep(.04)
        assert ws.jobs[j]['status']=='cancelled',ws.jobs[j]
        assert not list(ws.dest.iterdir())
        assert long.is_file()
    finally:ws.close()
    print('session boundaries, cancellation, cleanup OK')
