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


def check_repeating_detail():
    """Recover repeating structure without reading an occluded donor."""
    from repair_texture import refine
    h, w = 169, 227
    y, x = np.indices((h, w))
    original = np.stack([61+91*((x//8+y//8)%2)+x//7,
                         97+104*((x//8+y//8)%2)-y//9,
                         81+127*((x//8+y//8)%2)], axis=2).astype('u1')
    bounds = (83, 68, 151, 86)
    a, b, c, d = bounds
    mask = Image.new('L', (w, h))
    mask.paste(255, bounds)
    solid = Image.new('RGB', (c-a, d-b), (126, 141, 145))
    target = original[b:d, a:c].astype('f')
    results = []
    for ink in ('white', 'black', 'orange'):
        source = Image.fromarray(original)
        source.paste(ink, bounds)
        before = source.tobytes()
        repaired = refine(source, mask, bounds, solid, media.Runner())
        assert before == source.tobytes()
        error = np.abs(np.asarray(repaired) - target).mean()
        assert error < np.abs(np.asarray(solid) - target).mean()*.25, error
        results.append(repaired.tobytes())
    assert len(set(results)) == 1
    # A second island inside the search zone cannot be a texture sample.
    second = mask.copy()
    second.paste(255, (76, 78, 80, 81))
    assert refine(source, second, bounds, solid, media.Runner()) is solid
    alpha = source.convert('RGBA')
    alpha.putpixel((68, 71), (0, 0, 0, 0))
    assert refine(alpha, mask, bounds, solid, media.Runner()) is solid
    # No usable texture: keep the previous estimate byte-for-byte.
    flat = Image.new('RGB', (w, h), (28, 136, 118))
    flat.paste('white', bounds)
    neutral = refine(flat, mask, bounds, solid, media.Runner())
    assert neutral.tobytes() == solid.tobytes()
    stop = media.Runner()
    stop.cancel()
    expect_stop(lambda: refine(source, mask, bounds, solid, stop), media.Cancelled)
    print('texture: real repeat, covered colors, disjoint masks, alpha, flat areas and cancellation OK', flush=True)


def check_texture_stops_at_foreground():
    # A sloping edge ends a pattern. The logo covers the transition, so a
    # match on the patterned side alone must not extend it into the subject.
    y, x = np.indices((388, 650), dtype='f')
    tilt = np.pi / 5
    u = x*np.cos(tilt) + y*np.sin(tilt)
    v = -x*np.sin(tilt) + y*np.cos(tilt)
    light = 100 + np.sin(x*.009)*20 + y*.115
    stripe = light + 15*np.sin(y*.17)
    stripe += ((np.sin((u+x*.1)*.15) > 0)*63-23)*(v > v.mean()-15)
    radius = np.hypot((x % 15)-7.5, (y % 28)-14)
    holes = light + 56*np.clip((radius-5.55)*1.6, -1, 1)
    foreground = ((x-314+.1*(y-170))**2+(y-157)**2) < 32**2
    opts = {'regions': [dict(type='rect', x=280/650, y=156/388, w=95/650, h=28/388)]}
    for surface, seed, noise in ((stripe, 9219, 1.8), (holes, 9876, 3.7)):
        rgb = np.stack((surface*.74+44, surface, surface*.91+2*np.cos(x*.09)), axis=-1)
        rgb += np.random.default_rng(seed).normal(0, noise, rgb.shape)
        if surface is holes:
            rgb[foreground] = [180, 68, 43]
        clean = np.rint(rgb).clip(0, 255).astype('u1')
        marked = Image.fromarray(clean)
        mask = repair.paint_mask(marked.size, opts, media.Runner())
        bounds = mask.getbbox()
        marked.paste((255, 241, 246), bounds)
        reference = clean[np.asarray(mask).astype(bool)].astype('f')
        # Compare to the real model on the exact same patch, before refinement.
        with patch.object(natural.repair_texture, 'refine',
                          wraps=natural.repair_texture.refine) as refine:
            restored = natural.photo(marked, opts, media.Runner())
        refine.assert_called_once()
        prior = np.asarray(refine.call_args.args[3]).reshape(-1, 3)
        new = np.asarray(restored)[np.asarray(mask).astype(bool)]
        before = np.abs(prior-reference).mean(axis=1)
        after = np.abs(new-reference).mean(axis=1)
        assert after.mean() <= before.mean()+.02, (after.mean(), before.mean())
        assert (after-before).max() < 15, (after-before).max()
    print('texture: pattern must stop at an angled edge and a colored foreground', flush=True)


def check_background_history():
    from repair_motion import BackgroundHistory
    # Asymmetric fields catch mistakes in the x/y sign and row stride.
    for w,h,dx,dy in ((88,45,4,0),(52,75,-4,4),(55,78,0,-4)):
        y,x = np.indices((h,w))
        mask = (x>=21) & (x<24) & (y>=17) & (y<20)
        # A second hole sits inside the same motion window.
        mask[21:24,25:28] = True
        active = np.where(mask)
        def background(k):
            level = 100+((x+k*dx)*37+(y+k*dy)*11)%101
            return np.repeat(level[:,:,None],3,axis=2).astype('u1')
        clean = background(1)
        results = []
        for ink in (0,255):
            state = BackgroundHistory(mask,active)
            old,cur = background(0),clean.copy()
            old[mask]=ink
            cur[mask]=255-ink
            copy = cur.copy()
            first = background(0)[mask]
            estimate = clean[mask]-30
            assert np.array_equal(state.fuse(old,first,0.),first)
            value = state.fuse(cur,estimate,1/30)
            assert np.array_equal(copy,cur)
            assert np.abs(value.astype(int)-clean[mask]).max()<12
            assert not state.history[0][1][mask].any()
            results.append(value)
        assert np.array_equal(*results)
    for t,level in [(0.,56),(.40,56),(-.03,56),(.03,207)]:
        history = BackgroundHistory(mask,active)
        history.fuse(np.full_like(clean,56),np.full_like(estimate,57),0.)
        result = history.fuse(np.full_like(clean,level),estimate,t)
        assert np.array_equal(result,estimate)
        assert len(history.history)==1
    for i in range(16):
        history.fuse(clean,estimate,1.+i/30)
    assert len(history.history)==6
    # Every change in the union starts afresh, even if the new bounds match.
    state=natural.Timeline(dict(width=55,height=78,duration=1),dict(regions=[
        rect(20,14,9,12,W=55,H=78,start=0,end=.15),
        rect(20,14,9,12,W=55,H=78,start=.10,end=.30)]))
    last=None
    with patch.object(natural,'infer',side_effect=lambda x,*args:x.copy()) as net:
        for t,refresh in [(0,True),(.04,False),(.10,True),(.15,True)]:
            im=Image.fromarray(clean)
            state.apply(im,t,media.Runner())
            assert (last is not state.patches[0])==refresh
            last=state.patches[0]
        state.apply(im,.30,media.Runner())
        assert not state.patches and net.call_count==3
    print('history: source pixels, motion signs, masks, cuts, timestamps and memory bound OK',flush=True)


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
        check_repeating_detail()
        check_texture_stops_at_foreground()
        check_background_history()
        check_temporal()
        check_color_pipe(root)
        check_video(root)
