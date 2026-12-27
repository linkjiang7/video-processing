"""Synthetic regression fixtures for the local watermark tools. No personal media."""
from pathlib import Path
import hashlib, json, math, os, subprocess, sys, tempfile, threading
from PIL import Image, ImageDraw, ImageChops, ImageOps

here=Path(__file__).resolve().parent
sys.path.insert(0,str(here/'app'))
import media,repair

def ff(*args):
    return subprocess.check_output([media.FF,'-nostdin','-v','error','-y',*map(str,args)],creationflags=media.NO_WIN)

def fixture(root):
    root.mkdir(exist_ok=True,parents=True)
    # Synthetic sloped plane with a rectangular stamp and a second stroke.
    base=Image.new('RGBA',(320,180))
    base.putdata([(24+x//2,30+y,102,255) for y in range(180) for x in range(320)])
    base.putpixel((290,120),(0,0,0,0))
    base.save(root/'clean.png')
    draw=ImageDraw.Draw(base)
    draw.rectangle((26,21,88,44),fill='white')
    draw.line((190,132,270,132),fill='white',width=5)
    base.save(root/'stamp.png')
    base=Image.new('RGBA',(320,180),(0,0,255,128))
    draw=ImageDraw.Draw(base)
    draw.rectangle((0,0,12,179),fill=(0,0,0,0))
    draw.rectangle((95,65,100,85),fill=(255,255,255,0))
    draw.rectangle((111,60,116,97),fill=(0,255,0,255))
    for x in (84,142):
        draw.rectangle((x,64,x+7,91),fill='white')
    base.save(root/'letters.png')
    Image.new('RGB',(80,60),(15,135,205)).save(root/'small.png')
    layer='color=c=0x285482:s=320x180:r=30:d=2'
    for x,y in ((0,0),(286,0),(286,160),(0,160)):
        layer+=f',drawbox=x={x}:y={y}:w=34:h=20:c=white:t=fill'
    layer+=",drawbox=x=60:y=50:w=44:h=18:c=white:t=fill:enable='lt(t,1)'"
    layer+=",drawbox=x=214:y=118:w=44:h=18:c=white:t=fill:enable='gte(t,1)'"
    ff('-f','lavfi','-i',layer,'-f','lavfi','-i','sine=frequency=440:sample_rate=48000:duration=2',
       '-pix_fmt','yuv420p','-c:v','libx264','-preset','ultrafast','-crf','12','-c:a','aac','-movflags','faststart',root/'corners.mp4')
    # Two narrow, stable white strokes around a green detail. A full box would
    # wipe the green stripe too. The second half is left outside the repair.
    pattern='color=c=0x285482:s=320x180:r=30:d=2'
    for x in [84,142]:
        pattern+=f',drawbox=x={x}:y=64:w=8:h=28:c=white:t=fill'
    pattern+=',drawbox=x=106:y=62:w=16:h=34:c=0x00ff00:t=fill'
    ff('-f','lavfi','-i',pattern,'-i',root/'corners.mp4','-map','0:v','-map','1:a',
       '-pix_fmt','yuv420p','-c:v','libx264','-preset','ultrafast','-crf','12','-c:a','copy',
       '-movflags','faststart',root/'lettering.mp4')
    ff('-display_rotation','90','-i',root/'corners.mp4','-an','-c','copy',root/'portrait.mp4')
    # White square inside the bounding box of an L, but outside its selection.
    ff('-i',root/'corners.mp4','-vf','drawbox=x=92:y=82:w=10:h=10:c=white:t=fill',
       '-c:v','libx264','-crf','12','-an',root/'overlap.mp4')

def rect(x,y,w,h,W=320,H=180,**more):
    return dict(type='rect',x=x/W,y=y/H,w=w/W,h=h/H,**more)
boxes=[rect(x,y,38,24) for x,y in [(0,0),(282,0),(0,156),(282,156)]]
phases=[rect(56,46,52,26,start=0,end=1),rect(210,114,52,26,start=1,end=2)]
marks=[rect(23,17,70,32),dict(type='brush',radius=.045,points=[[190/320,132/180],[270/320,132/180]])]

# The second box becomes active at frame 15. The last two are exactly adjacent.
overlap=[rect(56,46,29,54,end=1),rect(79,45,29,26,start=.5,end=1),
         rect(210,114,26,26,start=1),rect(236,114,26,26,start=1)]


def verify_overlap(path):
    data=raw(path)
    assert len(data)==60*320*180
    for i in range(60):
        def pixel(x,y):return data[i*320*180+y*320+x]
        assert pixel(96,86)>220, ('unselected gap lost',i)
        assert pixel(7,8)>220, ('unselected corner lost',i)
        if i<15:
            assert pixel(99,60)>220, ('started early',i)
        elif i<30:
            assert max(pixel(x,60) for x in range(60,104))<101, ('overlap',i)
        else:
            assert max(pixel(x,128) for x in range(214,258))<101, ('adjacent',i)
    print('60 frames: timed overlap, L-shaped gap and adjacent edges passed')


def digest(path):return hashlib.sha256(path.read_bytes()).digest()

def convert(root,name,options,runner=None):
    source=root/name
    before=digest(source)
    info=media.inspect(source)
    kind='repairVideo' if info['kind']=='video' else 'repairImage'
    try:return media.process(kind,[(source,info)],options,root/'results',runner or media.Runner())[0]
    finally:
        assert before==digest(source)
        assert not list((root/'results').glob('.yingxia-*'))

def assert_still(path,clean):
    with Image.open(path) as p,Image.open(clean) as c:
        assert p.format=='PNG' and p.size==c.size
        buf=p.convert('RGBA')
        # Compare all channels, not just the alpha bounding box.
        delta=ImageChops.difference(buf,c)
        assert all(x[1]<=2 for x in delta.getextrema()),delta.getextrema()
        assert buf.getpixel((290,120))[3]==0

def raw(path):
    return ff('-i',path,'-map','0:V:0','-pix_fmt','gray','-f','rawvideo','pipe:1')

def verify_video(path,sound=True,turned=False):
    info=media.inspect(path)
    assert info['hasAudio']==sound and abs(info['duration']-2)<.04,info
    assert (info['width'],info['height'])==((180,320) if turned else (320,180)),info
    data=raw(path)
    assert len(data)==60*320*180,len(data)
    # Every frame should be flat, including all 4 edges and the exact transition.
    lo,hi=min(data),max(data)
    assert hi-lo<21,(lo,hi)
    if sound:
        samples=ff('-i',path,'-vn','-ac','1','-ar','48000','-f','s16le','pipe:1')
        assert abs(len(samples)/96000-2)<.045 and max(samples)>0
    print(path.name,'frames 60, luma range',lo,hi,'audio',sound)

def fractional(root):
    # 30000/1001 fps. A start rounded up to 0.033367 must include frame 1.
    path=root/'fractional.mp4'
    ff('-f','lavfi','-i','color=c=0x285482:s=320x180:r=30000/1001:d=2.002,drawbox=x=60:y=50:w=44:h=18:c=white:t=fill',
       '-pix_fmt','yuv420p','-c:v','libx264','-video_track_timescale','30000','-preset','ultrafast','-crf','12',path)
    area=rect(55,45,54,28,start=round(1001/30000,6),end=round(31*1001/30000,6))
    result=convert(root,path.name,dict(regions=[area]))
    pixels=raw(result)
    assert len(pixels)==60*320*180,len(pixels)
    for i in range(60):
        value=pixels[320*180*i+60*320+82]
        assert (value<110)==(1<=i<31),(i,value)
    print('29.97 fps start and exclusive stop correct at every frame')

def orientation(root):
    # The raw left edge becomes the top edge at display orientation 6.
    img=Image.new('RGBA',(80,48),(26,95,110,255))
    ImageDraw.Draw(img).rectangle((0,0,17,7),fill='white')
    exif=Image.Exif()
    exif[274]=6
    img.save(root/'oriented.png',exif=exif)
    output=convert(root,'oriented.png',dict(regions=[rect(38,0,10,20,W=48,H=80)]))
    with Image.open(output) as out:
        assert out.size==(48,80) and not out.getexif()
        assert out.convert('RGB').getextrema()==((26,26),(95,95),(110,110))
    print('Rotated PNG top-right selection and edge repair correct')

def photo_orientations(root):
    """Odd dimensions and an off-center mark expose a transposed crop or a mirrored mask."""
    base=Image.new('RGB',(291,157),(22,59,113))
    draw=ImageDraw.Draw(base)
    draw.rectangle((216,15,219,63),fill=(10,245,41))
    draw.rectangle((15,87,71,102),fill=(234,74,60))
    stamped=base.copy()
    draw=ImageDraw.Draw(stamped)
    draw.rectangle((191,26,198,54),fill='white')
    draw.rectangle((231,30,238,49),fill='white')
    bounds=Image.new('1',base.size)
    ImageDraw.Draw(bounds).rectangle((181,19,249,60),fill=1)
    for orientation in range(1,9):
        tags=Image.Exif()
        tags[274]=orientation
        name='white-o%d.png'%orientation
        stamped.save(root/name,exif=tags)
        def rotate(source):
            data=source.copy()
            data.getexif()[274]=orientation
            return ImageOps.exif_transpose(data)
        clean=rotate(base)
        x,y,r,b=rotate(bounds).getbbox()
        box=rect(x,y,r-x,b-y,*clean.size)
        info=media.inspect(root/name)
        ink=media.photo_white(root/name,info,box)
        output=convert(root,name,dict(regions=[dict(box,white=True,ink=ink)]))
        with Image.open(output) as result:
            assert result.size==clean.size and not result.getexif()
            assert not ImageChops.difference(result.convert('RGB'),clean).getbbox(),orientation
        yield root/name,box,ink,clean

def failures(root):
    for invalid in [[],[rect(0,0,320,180)],[dict(x='0:bad',y=0,w=.2,h=.2)],
                    [dict(x=math.nan,y=.1,w=.2,h=.2)], [rect(30,20,400,40)],
                    [dict(type='brush',radius=.1,points=[])], [rect(0,0,2,2)]*49]:
        try:convert(root,'stamp.png',dict(regions=invalid))
        except ValueError:pass
        else:raise AssertionError(invalid)
    for ink in [None, {}, dict(w=70000,h=14,bits=''), dict(w=8,h=8,bits='!bad!bad!bad'),
                dict(w=8,h=8,bits='AAAAAAAAAAA='), dict(w=8,h=8,bits='//////////8=')]:
        try:convert(root,'corners.mp4',dict(regions=[rect(40,40,8,8,white=True,ink=ink)]))
        except ValueError:pass
        else:raise AssertionError(ink)
    for invalid in [[rect(0,0,320,180)],[rect(2,3,4,5,end=1,start=1.25)],[],[rect(0,0,10,10)]*13,
                    [dict(x=.5,y=.1,w=.3,h=.2,start='0.0')]]:
        try:convert(root,'corners.mp4',dict(regions=invalid))
        except ValueError:pass
        else:raise AssertionError(invalid)

def photo_white(root):
    path=root/'letters.png'
    info=media.inspect(path)
    box=rect(55,42,117,68)
    ink=media.photo_white(path,info,box)
    assert (ink['w'],ink['h'],ink['percent'])==(117,68,8),ink['percent']
    zone=dict(box,white=True,ink=ink)
    out=convert(root,path.name,dict(regions=[zone]))
    with Image.open(out) as p,Image.open(path) as original:
        for y in range(180):
            for x in range(320):
                v=p.getpixel((x,y))
                if 64<=y<=91 and (84<=x<=91 or 142<=x<=149):
                    assert v==(0,0,255,128),(x,y,v)
                elif original.getpixel((x,y))[3]:
                    assert v==original.getpixel((x,y)),(x,y,v)
                else:assert v[3]==0
    dot=dict(type='brush',radius=.015,points=[[114/320,77/180]])
    for markers in [[dot,zone],[zone,dot]]:
        m=repair.paint_mask((320,180),dict(regions=markers),media.Runner())
        assert m.getpixel((114,77))==255 and m.getpixel((87,77))==255
        assert not m.getpixel((98,77))
    for bad in [dict(box,white=True),dict(zone,w=.5),dict(zone,ink=dict(ink,bits='x')),dict(dot,white=True,ink=ink)]:
        try:convert(root,path.name,dict(regions=[bad]))
        except ValueError:pass
        else:raise AssertionError('Invalid photo mask accepted')
    for invalid in [rect(1,1,4,6),rect(192,30,87,81),rect(84,64,8,28),dot,None]:
        try:media.photo_white(path,info,invalid)
        except ValueError:pass
        else:raise AssertionError('Missing white strokes accepted')
    print('Photo white text, transparent pixels, overlap, validation and rejection passed')

def run(root):
    fixture(root)
    photo_white(root)
    p=convert(root,'stamp.png',dict(regions=marks))
    assert_still(p,root/'clean.png')
    q=convert(root,'stamp.png',dict(regions=marks))
    assert q!=p and p.exists() and digest(q)==digest(p)
    print('PNG, brush, transparency, unique filenames passed')
    for ext in ['jpg','webp']:
        out=convert(root,'stamp.png',dict(regions=marks,format=ext))
        assert out.suffix=='.'+ext
    out=convert(root,'corners.mp4',dict(regions=boxes+phases))
    verify_video(out)
    fixed=convert(root,'corners.mp4',dict(regions=boxes+[phases[0]],sound=False))
    data=raw(fixed)
    assert not media.inspect(fixed)['hasAudio']
    assert max(data[:320*180*30])<115 and min(data[i*320*180+126*320+228] for i in range(30,60))>230
    # Sample outside the interval stays marked, even on the exact edge.
    timed=convert(root,'corners.mp4',dict(regions=[dict(boxes[0],start=.5,end=1.5)]))
    Y=raw(timed)
    assert all((Y[i*320*180]<120)==(15<=i<45) for i in range(60))
    turned=[dict(x=a['y'],y=1-a['x']-a['w'],w=a['h'],h=a['w'],
                 start=a.get('start',0),end=a.get('end',2)) for a in boxes+phases]
    for zone in turned:zone['y']=max(0,zone['y'])
    verify_video(convert(root,'portrait.mp4',dict(regions=turned)),False,True)
    verify_overlap(convert(root,'overlap.mp4',dict(regions=overlap)))
    failures(root)
    fractional(root)
    orientation(root)
    assert len(list(photo_orientations(root)))==8
    print('Photo white mask for all 8 EXIF orientations passed')
    ev=threading.Event()
    runner=media.Runner(lambda progress,_:ev.set() if progress>.1 else None,ev)
    try:convert(root,'stamp.png',dict(regions=marks),runner)
    except media.Cancelled:pass
    else:raise AssertionError('cancel ignored')
    print('Time boundaries, mute, invalid input, cancellation, no partials and source hashes passed')
if __name__=='__main__':
    if len(sys.argv)>1:run(Path(sys.argv[1]).resolve())
    else:
        with tempfile.TemporaryDirectory(prefix='yx-repair-') as temp:run(Path(temp))
