"""Offline regression of the real packaged LaMa graph and studio guardrails."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

import numpy as np
from PIL import Image, ImageDraw

from test_repair import fixture, convert, media, repair, phases, rect, raw, digest, marks
import natural


def expect_stop(callback, reason=ValueError):
    try:
        callback()
    except reason:
        return
    raise AssertionError("job unexpectedly succeeded")


def check_photo(root):
    src = root / 'stamp.png'
    im = media.open_pixels(src)
    opts = dict(aiRepair=True, regions=marks)
    mask = np.array(repair.paint_mask(im.size, opts, media.Runner())) > 0
    result = convert(root, src.name, opts)
    original = np.asarray(im)
    final = np.asarray(media.open_pixels(result))
    truth = np.asarray(media.open_pixels(root/'clean.png'))
    assert np.array_equal(original[~mask], final[~mask])
    before = np.abs(original.astype('f')-truth)[mask].mean()
    after = np.abs(final.astype('f')-truth)[mask].mean()
    assert after < before*.35, (before,after)
    assert not final[120,290,3]
    # A corrupt package or a full-frame mask must never trigger a hidden fallback.
    with patch.object(natural, '_session', None), patch.object(natural, 'MODEL', src):
        expect_stop(lambda: convert(root,src.name,opts))
    expect_stop(lambda: convert(root,src.name,dict(aiRepair=True,regions=[rect(0,0,320,180)])))
    print('photo: true inference, untouched outside and alpha, failure on damage; masked RGB MAE',round(float(before),2),round(float(after),2),flush=True)


def check_detail_and_reuse():
    # Narrow moving strokes must never read back hidden text, even when
    # individual letters overlap. Confirm the outside remains byte-identical.
    mask = Image.new('L', (64, 50))
    area = (25, 10, 32, 38)
    mask.paste(255, area)
    guide = natural.EdgeGuide(mask, area)
    src = Image.new('RGB', mask.size, (46, 97, 145))
    patch_a = Image.new('RGB', (7, 28), (181, 182, 184))
    src.paste('white', area)
    first = np.array(guide.refine(src, patch_a, True))
    src.paste('red', area)
    assert np.array_equal(first, np.asarray(guide.refine(src, patch_a, True)))
    assert np.abs(first.astype(int) - [46, 97, 145]).max() < 2
    # Exact pixels AND mask required. A change to either one misses the cache.
    runner = media.Runner()
    runner.still_memo = {}
    x = np.zeros((8, 8, 3), dtype=np.uint8)
    holes = np.zeros((8, 8), dtype=bool)
    with patch.object(natural, 'infer', side_effect=lambda x, *args: x.copy()) as fake:
        for _ in range(2):
            natural.predict_still(x.copy(), holes.copy(), runner)
        assert fake.call_count == 1
        x[2, 5, 2] = 7
        natural.predict_still(x, holes, runner)
        holes[3, 2] = True
        natural.predict_still(x, holes, runner)
        assert fake.call_count == 3
        runner.cancel()
        expect_stop(lambda: natural.predict_still(x, holes, runner), media.Cancelled)
    print('stroke detail: hidden pixels excluded, exact reuse and invalidation OK', flush=True)


def check_planar():
    # Odd display dimensions, padded stride, all four chroma phases.
    rng = np.random.default_rng(273)
    for hd in [False, True]:
        for w, h in [(45,33), (46,34), (45,34), (46,33)]:
            size = w, h
            data = rng.integers(32, 202, natural.PlanarFrame.frame_bytes(size), dtype='u1').tobytes()
            src = natural.PlanarFrame(data, size, hd)
            out = natural.PlanarFrame(data, size, hd)
            box = (3, 7, w, h)
            color = (31, 106, 189)
            stamp = Image.new('RGB', (w-3,h-7), color)
            mask = Image.new('L', stamp.size)
            draw = ImageDraw.Draw(mask)
            draw.rectangle((0,0,10,12),fill=255)
            draw.point((w-4,h-8),fill=255)
            out.paste(stamp, box, mask)
            selected = np.zeros_like(out.y, dtype=bool)
            selected[7:h,3:w] = np.asarray(mask)>0
            uv = selected.reshape(out.cb.shape[0],2,out.cb.shape[1],2).any(axis=(1,3))
            assert np.array_equal(src.y[~selected], out.y[~selected])
            assert np.array_equal(src.cb[~uv], out.cb[~uv])
            assert np.array_equal(src.cr[~uv], out.cr[~uv])
            result = np.array(out.crop((0,0,w,h)))
            assert np.abs(result[selected[:h,:w]].astype(int)-color).max() <= 2
            assert src.tobytes() == data
    print('I420: both matrices, odd-size edges, source and unselected planes exact', flush=True)


def check_temporal():
    frame = media.Runner()
    geometry = dict(width=256,height=192,duration=2)
    area = rect(100,75,40,24,W=256,H=192)
    state = natural.Timeline(geometry, dict(regions=[area]))
    for t, base, expected in [(0,'#205096',1),(.033,'#205096',1),(.067,'#ae4423',2),(.1,'#ae4423',2),(.6,'#ae4423',3)]:
        image = Image.new('RGB',(256,192),base)
        reference = image.getpixel((114,86))
        ImageDraw.Draw(image).rectangle((102,78,137,95),fill='white')
        result = state.apply(image,t,frame)
        assert state.predictions == expected, (t,state.predictions)
        assert max(abs(a-b) for a,b in zip(reference,result.getpixel((114,86))))<45, (t,result.getpixel((114,86)))
    print('motion: static reuse, scene cut, discontinuous time reset OK',flush=True)


def check_color_pipe(root):
    # A solid, saturated BT.709 source exposes accidental matrix conversions.
    # Use a frame without an active selection to isolate the round trip.
    import subprocess
    path = root / 'colors.mp4'
    args = [media.FF, '-v', 'error', '-f', 'lavfi', '-i',
            'color=c=0xD64521:size=160x96:rate=10:duration=1',
            '-colorspace', 'bt709', '-color_range', 'tv', '-c:v', 'libx264',
            '-pix_fmt', 'yuv420p', path]
    subprocess.run(args, creationflags=media.NO_WIN, check=True)
    output = convert(root, path.name, dict(aiRepair=True, regions=[
        rect(10,10,12,12,W=160,H=96,start=.3,end=.8)]))
    assert media.inspect(output)['matrix'] == 'bt709'
    def pixel(file):
        data = subprocess.check_output([media.FF, '-v', 'error', '-i', file, '-frames:v', '1',
                                        '-pix_fmt', 'rgb24', '-f', 'rawvideo', 'pipe:1'],
                                       creationflags=media.NO_WIN)
        return np.frombuffer(data, dtype='u1').reshape(96,160,3)[20:70,70:140].mean((0,1))
    assert np.abs(pixel(output)-pixel(path)).max() <= 2, (pixel(path),pixel(output))
    print('BT.709: no duplicate matrix conversion at the raw encoder input',flush=True)


def check_video(root):
    options = dict(aiRepair=True,regions=phases,sound=True)
    path = convert(root,'corners.mp4',options)
    gray = np.frombuffer(raw(path),dtype='u1').reshape(-1,180,320)
    assert len(gray)==60 and media.inspect(path)['hasAudio']
    assert gray[:30,58,71].max()<140 and gray[30:,125,227].max()<140
    assert gray[:,4,4].min()>215
    portrait = convert(root,'portrait.mp4',dict(aiRepair=True,regions=[
        rect(0,0,24,38,W=180,H=320,start=0,end=1)]))
    out = media.inspect(portrait)
    assert (out['width'],out['height'],out['hasAudio'])==(180,320,False)
    gray = np.frombuffer(raw(portrait),dtype='u1').reshape(-1,320,180)
    assert abs(gray[:30,7,7].astype(int)-76).max()<12 and gray[30:,7,7].min()>214
    print('video: 60 frames, timed change, protected corners, rotation and audio OK',flush=True)
    outputs = set((root/'results').iterdir())
    for stage in (.015, .08, .60):
        runner=media.Runner(lambda p,_: runner.cancel() if p>stage else None)
        expect_stop(lambda:convert(root,'corners.mp4',options,runner),media.Cancelled)
        assert outputs==set((root/'results').iterdir()) and runner.proc is None
    print('cancellation: decoder, encoder and unfinished output cleaned up',flush=True)


def check_studio(root):
    image=root/'letters.png'
    source=digest(image)
    out=root/'prints'
    info=media.inspect(image)
    def generate(kind,n=1,**opts):
        return media.process(kind,[(image,info)]*n,opts,out,media.Runner())[0]

    for txt in (' ', '', '字'*49, '\x00'):
        expect_stop(lambda: generate('watermark',text=txt))
    for bad in (dict(scale=float('nan')),dict(opacity=101),dict(placement='invalid'),dict(ink=[])):
        expect_stop(lambda: generate('watermark',text='映匣',**bad))
    expect_stop(lambda:generate('watermark',2,text='映匣'))
    expect_stop(lambda:generate('wallpaper',5))
    for bad in (dict(caption='字'*25),dict(crops=[{'zoom':4}]),dict(aspect=1e30),dict(showDate=True,date='2026-02-29')):
        expect_stop(lambda:generate('wallpaper',**bad))
    assert not out.exists() or not list(out.iterdir())
    files=[generate('watermark',text='映匣',placement=p,opacity=70) for p in ('right','center','tiled')]
    assert len(set(files))==3 and all(f.exists() for f in files)
    assert digest(image)==source
    print('studio: bounds, invalid input, original and repeated file retention OK',flush=True)


if __name__=='__main__':
    with TemporaryDirectory(prefix='yx-ai-') as d:
        root=Path(d)
        fixture(root)
        check_studio(root)
        check_detail_and_reuse()
        check_photo(root)
        check_planar()
        check_temporal()
        check_color_pipe(root)
        check_video(root)
