"""Local neural repair. Only static, pinned LaMa data is consumed at runtime."""
from fractions import Fraction
import hashlib
import io
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time

from PIL import Image, ImageFilter
import numpy as np

import repair
import repair_texture
from repair_motion import BackgroundHistory

MODEL = (Path(sys.executable).parent if getattr(sys, 'frozen', False)
         else Path(__file__).resolve().parents[1]) / 'models' / 'LaMa.onnx'
DIGEST = '2586a9ec1f6851223b9e2c88ed2252d44ed4cbc7351f83929ae94cb4f54f39b8'
_session = None
_lock = threading.Lock()


def network():
    global _session
    if _session is None:
        if not MODEL.is_file():
            raise ValueError('缺少 AI 模型，请重新解压完整的映匣，或关闭「AI 自然修补」')
        with MODEL.open('rb') as source:
            if hashlib.file_digest(source, 'sha256').hexdigest() != DIGEST:
                raise ValueError('AI 模型文件校验失败，请重新解压完整的映匣')
        try:
            import onnxruntime as ort
            opt = ort.SessionOptions()
            opt.intra_op_num_threads = min(5, max(1, (os.cpu_count() or 2) // 2))
            opt.inter_op_num_threads = 1
            opt.enable_mem_pattern = False
            opt.log_severity_level = 3
            opt.add_session_config_entry('session.intra_op.allow_spinning', '0')
            _session = ort.InferenceSession(str(MODEL), opt, providers=['CPUExecutionProvider'])
        except Exception as exc:
            raise ValueError('本机未能启动 AI 模型，请检查可用内存或关闭「AI 自然修补」') from exc
    return _session


def infer(image, mask, run):
    # Bound peak memory across exports and previews, including rapid scrubbing.
    while not _lock.acquire(timeout=.10):
        run.check()
    try:
        run.check()
        session = network()
        run.check()
        import onnxruntime as ort
        arguments = {'image': np.asarray(image, dtype='f').transpose(2, 0, 1)[None].copy() / 255,
                     'mask': mask[None, None].astype('f')}
        options = ort.RunOptions()
        done = threading.Event()

        def cancel_inference():
            while not done.wait(.10):
                if run.event.is_set():
                    options.terminate = True
                    return

        monitor = threading.Thread(target=cancel_inference, daemon=True)
        monitor.start()
        try:
            result = session.run(['output'], arguments, options)[0]
        except Exception as exc:
            run.check()
            raise ValueError('AI 推理失败，请关闭其他任务后重试或使用快速修补') from exc
        finally:
            done.set()
            monitor.join()
        run.check()
        if result.shape != (1, 3, *mask.shape) or not np.isfinite(result).all():
            raise ValueError('AI 模型返回了无效的画面，已停止导出')
        return result[0].transpose(1, 2, 0).clip(0, 255).round().astype(np.uint8)
    finally:
        _lock.release()


def predict_still(frame, holes, run):
    """Reuse one exact model input in this editor only. Never cache a thumbnail."""
    memo = getattr(run, 'still_memo', None)
    if memo is None:
        return infer(frame, holes, run)
    run.check()
    key = frame.shape, frame.tobytes(), holes.tobytes()
    entry = memo.get('last')
    if entry is not None and entry[0] == key:
        return entry[1]
    result = infer(frame, holes, run)
    run.check()
    memo['last'] = (key, result)
    return result


def partitions(mask, depth=0, offset=(0, 0)):
    """Split across blank strips, never across a selected pixel."""
    bounds = mask.getbbox()
    if not bounds:
        return
    l, t, r, b = bounds
    left, top = offset[0]+l, offset[1]+t
    dx, dy = r-l, b-t
    long = max(dx, dy)
    if depth < 3 and long > 448:
        crop = mask.crop(bounds)
        best = 0, 0, 0
        for axis, projection in enumerate(crop.getprojection()):
            hits = np.flatnonzero(projection)
            if len(hits) < 2:
                continue
            gaps = np.diff(hits)
            pos = gaps.argmax()
            best = max(best, (int(gaps[pos])-1, axis, int(hits[pos+1])))
        gap, axis, at = best
        if gap >= max(48, long//7):
            pieces = ((0, 0, dx, at), (0, at, dx, dy)) if axis else ((0, 0, at, dy), (at, 0, dx, dy))
            for piece in pieces:
                yield from partitions(crop.crop(piece), depth+1, (left+piece[0], top+piece[1]))
            return
    yield left, top, left+dx, top+dy


class EdgeGuide:
    """Find narrow gaps with visible samples on both sides of a stroke."""
    def __init__(self, mask, bounds, video=False):
        l,t,r,b=bounds
        w,h=mask.size
        self.box = max(l-12,0),max(t-12,0),min(w,r+12),min(h,b+12)
        self.motion = None
        self.active=None
        self.narrow=False
        if (self.box[2]-self.box[0])*(self.box[3]-self.box[1]) > 4_000_000:
            return
        mark=np.asarray(mask.crop(self.box))!=0
        if mark.sum()>60_000:
            return
        height,width=mark.shape
        y,x=np.where(np.asarray(mask.crop(bounds))>0)
        if not len(x):
            return
        self.active=y,x
        x=x+(l-self.box[0]);y=y+(t-self.box[1])
        center=y*width+x
        self.center=center
        if video and mark.size <= 150_000 and len(x) <= 40_000:
            self.motion = BackgroundHistory(mark, (y, x))
        directions=((-1,0),(1,0),(0,-1),(0,1),(-1,-1),(-1,1),(1,-1),(1,1))
        self.adjacent=np.stack([
            (np.clip(y+dy,0,height-1)*width+np.clip(x+dx,0,width-1)).astype('i4')
            for dx,dy in directions])
        ids=[];ends=[];scales=[]
        def search(dx,dy):
            result=np.zeros(x.shape,dtype='i4')
            for step in range(1,11):
                xx=x+dx*step;yy=y+dy*step
                valid=(xx>=0)&(xx<width)&(yy>=0)&(yy<height)&(result==0)
                take=np.flatnonzero(valid)
                result[take[~mark[yy[take],xx[take]]]]=step
            return result
        for dx,dy in ((1,0),(0,1),(1,1),(1,-1),(2,1),(1,2),(-1,2),(2,-1)):
            a=search(-dx,-dy);b=search(dx,dy)
            span=(a+b).astype('f')*math.hypot(dx,dy)
            ok=(a>0)&(b>0)&(span<=15)
            offset=dx+dy*width
            ids.append((center-a*offset*ok).astype('i4'))
            ends.append((center+b*offset*ok).astype('i4'))
            scales.append(np.stack([a/np.maximum(1,a+b),ok/np.maximum(1.,span)**1.6,span]))
        self.ids=np.stack(ids);self.ends=np.stack(ends)
        self.f,self.cost,self.length=np.stack(scales,axis=1).astype('f')
        self.span=np.where(self.cost>0,self.length,99).min(0)
        self.narrow=float((self.span<=11).mean())>.83

    def calculate(self,raw):
        a=raw[self.ids].astype('f')
        delta=raw[self.ends]-a
        grid=a+delta*self.f[:,:,None]
        diff=np.abs(delta).mean(axis=-1)
        weight=self.cost/(1+(diff/15.)**2)
        total=weight.sum(0)
        weight/=np.maximum(total,1.e-6)[None,:]
        color=(grid*weight[:,:,None]).sum(0)
        variation=(np.abs(grid-color).mean(axis=-1)*weight).sum(0)
        distance=(diff*weight).sum(0)
        confidence=np.minimum(1.,np.maximum(0.,(15-self.span)/7))
        return color, variation, distance,confidence

    def harmonize(self, raw, estimate):
        patch = raw.astype('f')
        for _ in range(3):
            patch[self.center] = estimate
            neighbors = patch[self.adjacent]
            diff = np.abs(neighbors-estimate).mean(axis=2, keepdims=True)
            weights = 1 / (1 + (diff/32)**2)
            weights[4:] *= .7
            mean = (neighbors*weights).sum(axis=0)/weights.sum(axis=0)
            estimate = estimate + .45*(mean-estimate)
        return estimate

    def refine(self, image, estimate, propagated, stamp=None):
        if self.active is None:
            return estimate
        crop = image.crop(self.box)
        raw = np.asarray(crop.convert('RGB')).reshape(-1,3)
        if image.mode == 'RGBA':
            # Hidden colors must not influence a visible repair.
            valid = np.asarray(crop.getchannel('A')).ravel() != 0
            if not valid.all():
                raw = raw.copy()
                raw[~valid] = 0
        base, variation, distance, confidence = self.calculate(raw)
        result = np.array(estimate)
        neural = result[self.active].astype('f')
        # Do not interpolate across a hard edge. Prefer opposing samples when
        # they agree, especially if a moving object entered a narrow glyph.
        f = confidence * (.90/(1+(distance/34)**2))/(1+(variation/18)**2)
        if propagated:
            change = np.abs(base-neural).mean(axis=1)
            trust = np.clip((change-14)/35, 0, 1)*confidence
            f += (1-f)*trust*np.clip((40-variation)/25, 0, 1)
        blended = neural + (base-neural)*f[:, None]
        # Relax tiny seams without diffusing across real high-contrast lines.
        # Real neighbors remain fixed. At most three source pixels of context
        # can influence the estimate. The full edit mask is never enlarged.
        if np.any(confidence):
            blended = self.harmonize(raw, blended)
        value = blended.round().clip(0, 255).astype('uint8')
        if self.motion is not None and stamp is not None:
            value = self.motion.fuse(np.asarray(crop), value, stamp)
        result[self.active] = value
        return Image.fromarray(result)


class Patch:
    """An immutable crop and hole geometry, plus one optional video anchor."""
    def __init__(self, mask, bounds, video=False):
        self.bounds = bounds
        self.write = mask.crop(bounds)
        self.photo_mask = None if video else mask
        self.edges = EdgeGuide(mask, bounds, video)
        # Sample a small ring of real, unselected pixels (also inside gaps).
        # On a completely flat background the model can copy a similar bright
        # logo from another corner. Bound such outliers to the observed gamut.
        x0,y0,x1,y1 = bounds
        self.guard = max(0,x0-7),max(0,y0-7),min(mask.width,x1+7),min(mask.height,y1+7)
        self.context = None
        if max(x1-x0,y1-y0) <= 1600:
            adjacent = np.asarray(mask.crop(self.guard)) == 0
            step = max(1, max(adjacent.shape)//90)
            v, u = np.where(adjacent[::step, ::step])
            if len(v) >= 32:
                self.context = v*step, u*step
        w, h = mask.size
        l, t, r, b = bounds
        length = max(r-l, b-t)
        # Local crops retain fine edge information at 4K. Pad skinny inputs
        # only at model resolution. Even a panorama needs no large square buffer.
        if video:
            n = 192 if length <= 224 else 256 if length <= 420 else 320
            context = max(192, min(n*2, length*17//10))
        else:
            n = 384 if length <= 208 else 512
            context = max(256, min(n*2, length*2))
        extent = min(max(w, h), max(min(min(w, h), context), length+max(16, length//6)))
        x = min(max(0, (l+r-extent)//2), max(0, w-extent))
        y = min(max(0, (t+b-extent)//2), max(0, h-extent))
        cw, ch = min(w, extent), min(h, extent)
        self.crop = x, y, x+cw, y+ch
        self.roi = l-x, t-y, r-x, b-y
        self.shape = cw, ch
        self.scale = max(1, round(cw*n/extent)), max(1, round(ch*n/extent))
        pad = [n-i for i in self.scale[::-1]]
        self.padding = [(k//2, k-k//2) for k in pad]
        self.cut = tuple(slice(a, n-b) for a, b in self.padding)
        self.selected = mask.crop(self.crop)
        # Hide every source contribution touching the hole before resampling.
        holes = np.asarray(self.selected.resize(self.scale, Image.Resampling.BILINEAR)) > 0
        if self.scale[0] < cw or self.scale[1] < ch:
            # A very thin stroke can round to zero in an 8-bit thumbnail.
            if max(cw/self.scale[0], ch/self.scale[1]) > 6:
                holes |= np.asarray(self.selected.convert('F').resize(self.scale, Image.Resampling.BOX)) > 0
        self.holes = np.pad(holes, self.padding, mode='symmetric')
        if not self.holes.any() or self.holes.all():
            raise ValueError('请缩小 AI 选区并保留更多参考背景')
        self.side = n
        self.key = None
        self.predictions = 0
        if video:
            yy, xx = np.where(self.holes)
            margin = max(15, n//7)
            v, u = np.mgrid[max(0, yy.min()-margin):min(n, yy.max()+margin+1):max(1, n//72),
                            max(0, xx.min()-margin):min(n, xx.max()+margin+1):max(1, n//72)]
            ok = ~self.holes[v, u]
            self.probes = v[ok], u[ok]
            self.range = int(xx.min()), int(yy.min()), int(xx.max()), int(yy.max())

    def constrain(self, image, estimate):
        if self.context is None:
            return estimate
        pixels = np.asarray(image.crop(self.guard))[self.context]
        if pixels.shape[1] == 4:
            # Semi-transparent source colors are real context too. Excluding
            # them could leave only an opaque foreground stripe in the sample.
            pixels = pixels[pixels[:,3] > 0, :3]
            if len(pixels) < 32:
                return estimate
        low, high = pixels.min(axis=0).astype('i2'), pixels.max(axis=0).astype('i2')
        if (high-low).max() > 12:
            return estimate
        lo, hi = np.maximum(low-2,0).astype('u1'), np.minimum(high+2,255).astype('u1')
        return Image.fromarray(np.clip(np.asarray(estimate),lo,hi))

    def motion(self, image):
        """Compare the clean ring and glyph gaps to the last inference frame."""
        ys, xs = self.probes
        n = self.side
        if len(xs) < 12:
            return math.inf, 1., 0, 0
        before = self.key
        sample = image[ys, xs].astype(np.int16)
        x0, y0, x1, y1 = self.range

        def cost(dx, dy):
            if min(x0+dx, y0+dy) < 0 or max(x1+dx, y1+dy) >= n:
                return math.inf, 1., dx, dy
            u, v = xs+dx, ys+dy
            use = (u >= 0) & (v >= 0) & (u < n) & (v < n)
            use[use] &= ~self.holes[v[use], u[use]]
            if use.sum()*3 < len(xs)*2:
                return math.inf, 1., dx, dy
            diff = np.abs(sample[use] - before[v[use], u[use]]).sum(axis=1)
            return (float(np.minimum(diff, 210).mean()/3)+.08*(abs(dx)+abs(dy)),
                    float((diff > 60).mean()), dx, dy)

        best = cost(0, 0)
        if 1.4 < best[0] < 42:
            for step in (4, 2, 1):
                _, _, x, y = best
                for dx in (-step, 0, step):
                    for dy in (-step, 0, step):
                        if dx or dy:
                            best = min(best, cost(x+dx, y+dy))
        return best

    def predict(self, image, run, time=None):
        original = image.crop(self.crop)
        if original.mode == 'RGBA':
            # Do not use hidden colors of fully transparent source pixels.
            empty = original.getchannel('A').point(lambda x: 0 if x else 255)
            original = original.convert('RGB')
            original.paste((0, 0, 0), mask=empty)
        original.paste((0, 0, 0), mask=self.selected)
        resized = original.resize(self.scale, Image.Resampling.BILINEAR)
        frame = np.pad(np.asarray(resized), self.padding+[(0, 0)], mode='symmetric')
        result = None
        if self.key is not None:
            error, moving, dx, dy = self.motion(frame)
            still = error <= 1.4 and moving < .005 and dx == 0 and dy == 0
            if error < 9 and moving < .12:
                shifted = np.roll(self.key, (-dy, -dx), axis=(0, 1))
                narrow = self.edges.narrow and error < 7.4 and moving < .065 and time-self.key_time < .28
                if still or narrow or (error < 5 and moving < .05 and time-self.key_time < .4):
                    result = shifted
                    if not still:
                        # Follow gentle exposure changes, limited by known pixels.
                        v, u = self.probes
                        valid = ((v+dy >= 0) & (v+dy < self.side) & (u+dx >= 0) & (u+dx < self.side))
                        v, u = v[valid], u[valid]
                        ok = ~self.holes[v+dy, u+dx]
                        delta = frame[v[ok], u[ok]].astype(np.int16)-shifted[v[ok], u[ok]]
                        if delta.size:
                            bias = delta.clip(-12, 12).mean(axis=0).round().astype(np.int16)
                            result = (shifted.astype(np.int16)+bias).clip(0, 255).astype(np.uint8)
        propagated = result is not None
        if result is None:
            result = (predict_still(frame, self.holes, run) if time is None
                      else infer(frame, self.holes, run))
            self.predictions += 1
            if time is not None:
                if self.key is not None and error < 9 and moving < .12:
                    # Protect cut boundaries and new details from temporal blur.
                    diff = np.abs(shifted.astype(np.int16)-result).max(axis=2)
                    use = (diff < 24) & self.holes
                    result[use] = (shifted[use].astype(np.uint16)+2*result[use].astype(np.uint16)+1)//3
                self.key = frame.copy()
                self.key[self.holes] = result[self.holes]
                self.key_time = time
        run.check()
        # Copy real context back before upsampling so a small translated hole
        # cannot drag its unrelated outer border into the visible output.
        frame[self.holes] = result[self.holes]
        tile = Image.fromarray(frame[self.cut])
        factors = (self.scale[0]/self.shape[0], self.scale[1]/self.shape[1])
        region = tuple(min(float(self.scale[i%2]), value*factors[i%2]) for i, value in enumerate(self.roi))
        predicted = tile.resize(self.write.size, Image.Resampling.BILINEAR, box=region)
        predicted = self.edges.refine(image, predicted, propagated, time)
        if self.photo_mask is not None and time is None:
            predicted = repair_texture.refine(image, self.photo_mask, self.bounds, predicted, run)
        predicted = self.constrain(image, predicted)
        if image.mode == 'RGBA':
            alpha = image.crop(self.bounds).getchannel('A')
            predicted.paste((0, 0, 0), mask=alpha.point(lambda a: 0 if a else 255))
            predicted.putalpha(alpha)
        image.paste(predicted, self.bounds, self.write)


def plan(mask, video=False):
    if not mask.getbbox() or mask.getextrema()[0] != 0:
        raise ValueError('请只标记要消除的内容，保留周围背景')
    return [Patch(mask, box, video) for box in partitions(mask)]


def photo(image, options, run):
    run.check()
    mask = repair.paint_mask(image.size, options, run)
    patches = plan(mask)
    if image.mode == 'RGBA' and image.getchannel('A').getextrema()[0] != 255:
        # LaMa models RGB. Interpolate coverage through the same union for PNG.
        repair.image(image, options, run)
    for i, patch in enumerate(patches):
        run.tick(.16+.70*i/len(patches), f'本机 AI 修补 · {i+1}/{len(patches)}')
        patch.predict(image, run)
    return image


class Timeline:
    def __init__(self, info, options):
        self.size = w, h = info['width'], info['height']
        if w*h > 16_800_000:
            raise ValueError('AI 视频修补暂支持约 1680 万像素以内的画面，请先缩小视频')
        d = info['duration']
        self.regions = []
        self.active = ()
        self.patches = []
        self.last = None
        self.predictions = 0
        for item in repair.regions(options, True):
            start = repair.finite(item.get('start', 0), 0, d)
            end = repair.finite(item.get('end', d), 0, d)
            if end-start < .000001:
                raise ValueError('选区结束时间必须晚于开始时间')
            box = repair.rectangle(item, w, h)
            ink = None
            if item.get('white'):
                x, y, r, b = box
                if (r-x)*(b-y) > 4_194_304:
                    raise ValueError('白字选区太大，请框紧字迹后重试')
                ink = repair.white_pixels(item, r-x, b-y)
            self.regions.append((start, end, box, ink))

    def apply(self, image, time, run):
        if image.size != self.size:
            raise ValueError('视频画面尺寸不一致，请重新选择文件')
        active = tuple(i for i, (a, b, *_) in enumerate(self.regions) if a <= time+.000001 < b)
        if self.last is not None and not 0 < time-self.last <= .22:
            self.active = ()
            self.patches = []
        self.last = time
        if active != self.active:
            self.patches = []
            if active:
                mask = Image.new('L', self.size)
                for i in active:
                    _, _, box, ink = self.regions[i]
                    mask.paste(255, box, ink)
                if mask.histogram()[255] > 8_000_000:
                    raise ValueError('AI 修补范围过大，请缩小选区')
                self.patches = plan(mask, True)
            self.active = active
        for patch in self.patches:
            run.check()
            count = patch.predictions
            patch.predict(image, run, time)
            self.predictions += patch.predictions-count
        return image


class PlanarFrame:
    """Video-range I420 with even storage dimensions. Only local RGB crops are
    materialized. Keep the original planes outside the user's luma and 2x2
    chroma mask instead of converting an entire video through RGB twice."""
    mode = 'RGB'

    @staticmethod
    def frame_bytes(size):
        w, h = size
        return ((w+1)//2) * ((h+1)//2) * 6

    def __init__(self, data, size, hd):
        self.size = size
        self.hd = hd
        self.data = bytearray(data)
        w, h = size
        self.stride = w + w % 2
        pixels = self.stride * (h+h%2)
        flat = np.frombuffer(self.data, dtype='u1')
        self.y = flat[:pixels].reshape(-1, self.stride)
        self.cb, self.cr = flat[pixels:].reshape(2, -1, self.stride//2)

    def crop(self, box):
        x, y, r, b = box
        rgb = np.empty((b-y, r-x, 3), dtype='u1')
        cols = np.arange(x, r) // 2
        # Bound scratch space for an unusually large mask.
        step = max(1, 256_000 // (r-x))
        for top in range(y, b, step):
            end = min(b, top+step)
            rows = np.arange(top, end)[:, None] // 2
            block = rgb[top-y:end-y]
            luma = (self.y[top:end,x:r].astype('f')-16)*(255/219)
            cb = self.cb[rows, cols].astype('f')-128
            cr = self.cr[rows, cols].astype('f')-128
            if self.hd:
                red, gu, gv, blue = 1.792741, .213249, .532909, 2.112402
            else:
                red, gu, gv, blue = 1.596027, .391762, .812968, 2.017232
            block[:,:,0] = (luma+red*cr).round().clip(0,255)
            block[:,:,1] = (luma-gu*cb-gv*cr).round().clip(0,255)
            block[:,:,2] = (luma+blue*cb).round().clip(0,255)
        return Image.fromarray(rgb)

    def paste(self, estimate, box, mask):
        x, y, right, bottom = box
        left = x-x%2
        width = right+right%2-left
        kr, kb = (.2126, .0722) if self.hd else (.299, .114)
        # Split on even rows, so no chroma cell is written twice.
        step = max(2, (256_000//width)//2*2)
        samples = np.asarray(estimate)
        region = np.asarray(mask)
        for top in range(y-y%2, bottom, step):
            end = min(bottom+bottom%2, top+step)
            src = slice(max(0,top-y), min(bottom-y,end-y))
            dy, dx = np.nonzero(region[src])
            if not len(dx):
                continue
            dy += src.start
            red, green, blue = samples[dy,dx].astype('f').T
            lum = kr*red + (1-kr-kb)*green + kb*blue
            self.y[dy+y,dx+x] = (16+(219/255)*lum).round().clip(16,235)
            # Average only the repaired samples of each affected 2x2 cell.
            # Untouched chroma cells are copied bit-for-bit to the encoder.
            index = ((dy+y-top)//2)*(width//2)+(dx+x-left)//2
            count = np.bincount(index)
            touched = np.flatnonzero(count)
            cy, cx = np.divmod(touched, width//2)
            for plane, channel, k in ((self.cb,blue,kb), (self.cr,red,kr)):
                total = np.bincount(index, weights=channel-lum)
                value = 128+total[touched]*(112/255/(1-k))/count[touched]
                plane[cy+top//2,cx+left//2] = value.round().clip(16,240)

    def tobytes(self):
        return self.data


def _is_hd(info):
    return info.get('hdr') or info.get('matrix') in ('bt709', 'bt2020nc', 'bt2020c')


def _video_filter(media, info):
    # FFmpeg already applies rotation. Normalize range before interpreting
    # samples. Keep odd input dimensions in the editor and pad only for encode.
    matrix = 'bt709' if _is_hd(info) else 'bt601'
    return media.vf(info, post=[f'scale=out_color_matrix={matrix}:out_range=tv', 'format=yuv420p'])[1]


def preview(path, info, options, run):
    import media
    if info['kind'] == 'image':
        image = media.open_pixels(path)
        if image.size != (info['width'], info['height']):
            raise ValueError('图片尺寸已变化，请重新添加')
        photo(image, options, run)
    elif info['kind'] == 'video':
        timeline = Timeline(info, options)
        t = media.number(options, 'time', 0, 0, info['duration'])
        pos = min(t, max(0, info['duration']-1/max(1, info['fps'])))
        command = [media.FF, '-nostdin', '-v', 'error', *media.source(path, pos),
                   *media.VIDEO, '-frames:v', '1', '-vf', _video_filter(media, info),
                   '-an', '-pix_fmt', 'yuv420p', '-f', 'rawvideo', 'pipe:1']
        data = subprocess.check_output(command, creationflags=media.NO_WIN, timeout=40, stderr=subprocess.DEVNULL)
        if len(data) != PlanarFrame.frame_bytes(timeline.size):
            raise ValueError('无法读取这一帧，请向前移动一帧')
        frame = timeline.apply(PlanarFrame(data, timeline.size, _is_hd(info)), t, run)
        image = frame.crop((0, 0, *timeline.size))
    else:
        raise ValueError('请添加图片或视频')
    run.check()
    edge = 1200 if info['kind'] == 'image' else 960
    image.thumbnail((edge, edge), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    image.save(buf, format='PNG', compress_level=2)
    return buf.getvalue()


class _Pipeline:
    """A Runner cancellation may interrupt either a read or a blocked write."""
    def __init__(self):
        self.procs = []

    def poll(self):
        return None if any(p.poll() is None for p in self.procs) else 0

    def kill(self):
        for p in self.procs:
            if p.poll() is None:
                try:
                    p.kill()
                except OSError:
                    pass

    def close(self):
        self.kill()
        for p in self.procs:
            p.wait()
            if p.stdin:
                p.stdin.close()
            if p.stdout:
                p.stdout.close()


def video(path, info, out, options, run):
    """Stream I420 frames. Audio comes directly from the untouched source."""
    import media
    timeline = Timeline(info, options)
    w, h = timeline.size
    size = PlanarFrame.frame_bytes(timeline.size)
    hd = _is_hd(info)
    rate = Fraction(str(max(1., min(120., info['fps'])))).limit_denominator(100000)
    duration = info['duration']
    audio = info['hasAudio'] and options.get('sound', True)
    head = [media.FF, '-hide_banner', '-v', 'error', '-nostdin', '-filter_threads', '3', '-threads', '3']
    filters = f'fps={rate}:start_time=0:round=near,'+_video_filter(media, info)
    decode = [*head, *media.source(path), *media.VIDEO, '-vf', filters, '-an', '-sn', '-dn',
              '-pix_fmt', 'yuv420p', '-f', 'rawvideo', 'pipe:1']
    # A raw pipe carries no matrix metadata. Set the same matrix at BOTH
    # ends, or FFmpeg can convert HD samples from an assumed 601 to 709 twice.
    color = ['-color_range', 'tv', '-colorspace', 'bt709' if hd else 'smpte170m']
    encode = [*head, '-y', '-f', 'rawvideo', '-pix_fmt', 'yuv420p', '-video_size', f'{w+w%2}x{h+h%2}',
              '-framerate', str(rate), *color, '-i', 'pipe:0']
    if audio:
        encode += [*media.source(path), *media.VIDEO, '-map', '1:a:0', *media.AAC,
                   '-af', 'aresample=async=1:first_pts=0', '-t', f'{duration:.7f}']
    else:
        encode += [*media.VIDEO, '-an']
    encode += [*media.CLEAN, *media.vcodec(15, 'medium'), *color, *media.FAST, out]
    clock = 0
    pipe = _Pipeline()
    finished = False
    run.tick(.01, '读取视频 · 正在准备 AI')
    with tempfile.TemporaryFile() as log:
        run.proc = pipe
        try:
            reader = subprocess.Popen(decode, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                      stderr=log, creationflags=media.NO_WIN)
            pipe.procs.append(reader)
            run.check()
            writer = subprocess.Popen(encode, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                                      stderr=log, creationflags=media.NO_WIN)
            pipe.procs.append(writer)
            while True:
                run.check()
                frame = reader.stdout.read(size)
                if not frame:
                    break
                if len(frame) != size:
                    raise ValueError('视频帧不完整，已停止导出')
                t = float(clock/rate)
                run.tick(.02+.94*min(1, t/duration), f'AI 自然修补 · 第 {clock+1} 帧')
                image = timeline.apply(PlanarFrame(frame, timeline.size, hd), t, run)
                run.check()
                writer.stdin.write(image.tobytes())
                clock += 1
            run.tick(.97, '正在封装视频与原声' if audio else '正在封装视频')
            writer.stdin.close()
            if reader.wait() != 0 or writer.wait() != 0 or not clock:
                raise BrokenPipeError()
            run.check()
            # A damaged input must not silently produce a truncated "success".
            if abs(float(clock/rate)-duration) > max(.12, 1.6/float(rate)):
                raise ValueError('导出时长与原片不一致，请检查视频或尝试快速模式')
            finished = True
        except OSError as exc:
            run.check()
            log.seek(0)
            if b'No space left' in log.read(4000):
                raise ValueError('磁盘空间不足，请更换导出目录') from exc
            raise ValueError('AI 视频读写失败，请检查原片、磁盘空间与编码格式') from exc
        finally:
            try:
                pipe.close()
            finally:
                run.proc = None
            if not finished:
                # Windows may briefly retain the output handle after FFmpeg
                # exits. Only retry the private, unfinished file in this job.
                for delay in (.02, .05, .1, .2, .4, .8, 0):
                    try:
                        out.unlink(missing_ok=True)
                        break
                    except PermissionError as exc:
                        if not delay or getattr(exc, 'winerror', None) not in (5, 32, 33):
                            raise
                        time.sleep(delay)
    return timeline.predictions
