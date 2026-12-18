from pathlib import Path
import sys, subprocess, traceback, tempfile, hashlib, time
sys.path.insert(0,str(Path(__file__).resolve().parent/'app'))
import media, piexif
from PIL import Image, ImageChops, ImageOps
root=Path(__file__).resolve().parent/'test'
dst=root/'成品'
dst.mkdir(exist_ok=True,parents=True)
movie=root/'样例 01.mp4'
wave=root/'sound.wav'
def ff(*args):
    subprocess.run([media.FF,'-loglevel','error','-y',*map(str,args)],check=True)
if not movie.exists():
    ff('-f','lavfi','-i','testsrc2=size=640x360:rate=30:duration=4','-f','lavfi','-i','sine=frequency=460:duration=4','-vcodec','libx264','-pix_fmt','yuv420p','-acodec','aac','-b:a','160k',movie)
if not wave.exists(): ff('-i',movie,'-vn',wave)
jpg=root/'照片 一个.jpg'
png=root/'透明图.png'
ori=root/'定向.jpg'
ff('-i',movie,'-frames:v','1','-q:v','2',jpg)
ex={'0th':{271:b'My secret device',274:1},'Exif':{36867:b'2024:01:01 12:12:12'},'GPS':{1:b'N',2:((30,1),(20,1),(15,1))}}
piexif.insert(piexif.dump(ex),str(jpg))
ex['0th'][274]=6
Image.open(jpg).save(ori,exif=piexif.dump(ex))
Image.new('RGBA',(320,120),(255,55,44,110)).save(png,exif=piexif.dump(ex))
tests=[]
def test(kind,paths,**opts):
    if isinstance(paths,Path): paths=[paths]
    tests.append((kind,paths,opts))
for fmt in media.STILLS: test('convert',jpg,format=fmt)
test('shrink',jpg,target=10)
test('shrink',png,format='webp')
for f in (jpg,png,ori):test('privacy',f)
test('stitch',[jpg,png],gap=8)
test('stitch',[jpg,png],direction='h',gap=5,format='jpg')
test('reverse',movie)
test('rotate',movie,angle='90',mirror='h')
test('speed',movie,speed=2.5)
test('speed',movie,speed=.25)
test('gif',movie,start=.2,end=1.5,edge=320)
test('videozip',movie)
test('videozip',movie,target=.22,edge=480)
test('live',movie,start=0.25,cover=1.6,end=3.25)
test('live',movie,start=0,cover=0,end=2,sound=False)
test('extract',movie)
for fmt in media.AENC: test('audio',wave,format=fmt)
test('trim',wave,start=.5,end=2.1,format='wav',fade=.25)
bad=0
for kind,paths,o in tests:
    try:
        inputs=[(p,media.inspect(p)) for p in paths]
        outputs=media.process(kind,inputs,o,dst,media.Runner())
        result=[media.inspect(f) for f in outputs]
        rec=result[0]
        print('OK',kind,o,[(x['size'],x.get('width'),x.get('height'),x.get('duration'),x.get('frames')) for x in result],flush=True)
        if kind=='shrink' and o.get('target'): assert rec['size']<=o['target']*1024
        if kind=='privacy':
            assert not rec['exif'] and not rec['gps']
            if paths[0]==jpg: assert not ImageChops.difference(Image.open(jpg),Image.open(outputs[0])).getbbox()
            if paths[0]==ori: assert rec['width']==360
        if kind=='stitch':
            assert (rec['width'],rec['height'])==((694,320) if o.get('direction')=='h' else (120,396)),rec
        if kind=='trim': assert abs(rec['duration']-1.6)<.004
        if kind=='speed':assert abs(rec['duration']-4/o['speed'])<.06
        if kind=='live':assert len(result)==2 and result[1]['hasAudio']==o.get('sound',True)
        if kind=='gif':assert rec['frames']>=15
        if kind=='rotate':assert rec['width']==360 and rec['height']==640
    except Exception:
        bad+=1
        print('FAIL',kind,o,flush=True)
        traceback.print_exc()
print(len(tests)-bad,'/',len(tests),'passed')
sys.exit(bool(bad))
