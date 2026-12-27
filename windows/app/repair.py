"""局部修补。所有坐标均以已应用方向的可见画面为准，时间区间左闭右开。"""
import base64
import math
import re
from PIL import Image, ImageChops, ImageDraw, ImageFilter

MAX_STROKES = 48
MAX_BOXES = 12


def finite(value, lo=0.0, hi=1.0):
    if type(value) not in (int, float) or not lo <= value <= hi or not math.isfinite(value):
        raise ValueError('选区参数无效，请重新框选')
    return float(value)


def regions(options, video=False):
    items = options.get('regions')
    limit = MAX_BOXES if video else MAX_STROKES
    if not isinstance(items, list) or not 1 <= len(items) <= limit:
        raise ValueError(f'请设置 1 至 {limit} 个选区')
    for item in items:
        if not isinstance(item, dict):
            raise ValueError('选区无效，请重新选择')
        yield item


def rectangle(item, w, h):
    if item.get('type', 'rect') != 'rect':
        raise ValueError('请使用矩形选区')
    x, y, dx, dy = (finite(item.get(k)) for k in ('x', 'y', 'w', 'h'))
    if dx <= 0 or dy <= 0 or x+dx > 1.000001 or y+dy > 1.000001:
        raise ValueError('选区超出画面，请重新框选')
    box = (max(0, math.floor(x*w+1e-6)), max(0, math.floor(y*h+1e-6)),
           min(w, math.ceil((x+dx)*w-1e-6)), min(h, math.ceil((y+dy)*h-1e-6)))
    if box[0] >= box[2] or box[1] >= box[3]:
        raise ValueError('选区过小，请重新框选')
    return box


def photo_box(item, w, h):
    if not isinstance(item, dict):
        raise ValueError('请用矩形选区框住白字')
    x, y, right, bottom = rectangle(item, w, h)
    dx, dy = right-x, bottom-y
    if min(dx, dy) < 8:
        raise ValueError('选框太小，请在白字四周多留几像素')
    if max(dx, dy) > 4096 or dx*dy > 262144:
        raise ValueError('请只框住一小块白字，大范围可分几个框处理')
    return x, y, right, bottom


def photo_white(im, item):
    """Only the packed mask leaves the processor. The crop is from the upright original."""
    crop = im.crop(photo_box(item, *im.size))
    if crop.mode == 'RGBA':
        crop = crop.convert('RGBa')  # ignore hidden white in transparent pixels
    r, g, b = crop.split()[:3]
    low = ImageChops.darker(ImageChops.darker(r, g), b)
    high = ImageChops.lighter(ImageChops.lighter(r, g), b)
    w, h = crop.size
    n = w*h
    total = 0
    for mid, freq in enumerate(low.histogram()):
        total += freq
        if total > n//2:
            break
    level = max(175, mid+42)
    if level > 245:
        raise ValueError('背景太亮，无法分清白字和背景。请改用整框修补')
    light = low.point(lambda v: 255 if v >= level else 0)
    neutral = ImageChops.subtract(high, low).point(lambda v: 255 if v <= 68 else 0)
    raw = ImageChops.darker(light, neutral)
    hits = raw.histogram()[255]
    if hits < 10 or hits*500 < n:
        raise ValueError('未找到清晰的白字。请框紧字迹，或用画笔涂抹')
    edge = hits-raw.crop((1, 1, w-1, h-1)).histogram()[255]
    if hits*100 > n*38 or edge*100 > 24*(w+h-2):
        raise ValueError('白色区域过多或紧贴选框，请给字迹留出一圈背景')
    mask = raw.filter(ImageFilter.MaxFilter(3))
    area = mask.histogram()[255]
    if area*100 > 62*n:
        raise ValueError('白字之间空隙太小，建议改用整框修补')
    packed = mask.convert('1', dither=Image.Dither.NONE).tobytes()
    return dict(w=w, h=h, bits=base64.b64encode(packed).decode('ascii'), percent=(100*area+n//2)//n)


def paint_mask(size, options, run):
    w, h = size
    mask = Image.new('L', size)
    draw = ImageDraw.Draw(mask)
    stroke_work = 0
    for item in regions(options):
        run.check()
        if item.get('white'):
            x, y, right, bottom = photo_box(item, w, h)
            selected = white_pixels(item, right-x, bottom-y, photo=True)
            # Paste only selected pixels. A later stencil must not erase an overlapping brush.
            mask.paste(255, (x, y, right, bottom), selected)
            continue
        if item.get('type') != 'brush':
            x, y, right, bottom = rectangle(item, w, h)
            draw.rectangle((x, y, right-1, bottom-1), fill=255)
            continue
        path = item.get('points')
        if not isinstance(path, list) or not 1 <= len(path) <= 512:
            raise ValueError('画笔轨迹无效，请分几笔涂抹')
        r = max(1, math.floor(finite(item.get('radius'), .0001, .15)*min(w, h)+.5))
        pts = []
        for point in path:
            if not isinstance(point, list) or len(point) != 2:
                raise ValueError('画笔坐标无效')
            pts.append((min(w-1, int(w*finite(point[0]))), min(h-1, int(h*finite(point[1])))))
        # Bound the amount of work per source, including untrusted LAN requests.
        stroke_work += len(pts)*r*r + sum(math.dist(p, q)*r for p, q in zip(pts, pts[1:]))
        if stroke_work > 150_000_000:
            raise ValueError('涂抹范围过大，请缩小画笔或分次修补')
        if len(pts) > 1:
            draw.line(pts, fill=255, width=r*2+1)
        for x, y in pts:
            draw.ellipse((x-r, y-r, x+r, y+r), fill=255)
    if not mask.getbbox():
        raise ValueError('请先在画面上标记要修补的位置')
    if mask.histogram()[255] > 8_000_000:
        raise ValueError('单次修补面积超过 800 万像素，请分次处理')
    return mask


def image(im, options, run):
    """Interpolate from the first clean pixels along four rays of the union mask.
    With opposing samples this reproduces a linear gradient, even on a sloped
    background. For alpha, mix premultiplied colors and alpha independently.
    Unmasked pixels never change. No network, additional codec, or model."""
    w, h = im.size
    mask = paint_mask(im.size, options, run)
    x0, y0, x1, y1 = mask.getbbox()
    region = mask.crop((x0, y0, x1, y1))
    mw, mh = region.size
    data = region.tobytes()
    del mask, region
    rgba = im.mode == 'RGBA'
    pix = im.load()
    # Cache the vertical span for each column. No second full-size pixel buffer.
    begin, end = [-1]*mw, [-1]*mw
    for j in range(mh):
        if j % 12 == 0:
            run.tick(.14+.71*j/mh, '修补选区')
        y = y0+j
        for match in re.finditer(b'\xff+', data[j*mw:(j+1)*mw]):
            l, r = match.span()
            a, b = x0+l-1, x0+r
            left = pix[a, y] if a >= 0 else None
            right = pix[b, y] if b < w else None
            for i in range(l, r):
                if i % 2048 == 0:
                    run.check()
                x = x0+i
                if end[i] <= j:
                    t = j+1
                    while t < mh and data[t*mw+i]:
                        t += 1
                    begin[i], end[i] = j-1, t
                top, bottom = begin[i]+y0, end[i]+y0
                samples = []
                if left is not None:
                    samples.append((left, 1/(x-a)))
                if right is not None:
                    samples.append((right, 1/(b-x)))
                if top >= 0:
                    samples.append((pix[x, top], 1/(y-top)))
                if bottom < h:
                    samples.append((pix[x, bottom], 1/(bottom-y)))
                if not samples:
                    raise ValueError('选区缺少可参考的背景，请缩小选区')
                weight = alpha = red = green = blue = 0.
                for color, value in samples:
                    weight += value
                    factor = value*color[3] if rgba else value
                    alpha += factor
                    red += color[0]*factor
                    green += color[1]*factor
                    blue += color[2]*factor
                if alpha == 0:
                    pix[x, y] = (0, 0, 0, 0)
                else:
                    rgb = (int(red/alpha+.5), int(green/alpha+.5), int(blue/alpha+.5))
                    pix[x, y] = (*rgb, int(alpha/weight+.5)) if rgba else rgb
    return im


def white_pixels(item, w, h, *, photo=False):
    """Decode only bounded 1-bit masks. No file names or filter text come from the editor."""
    ink = item.get('ink')
    if not isinstance(ink, dict):
        raise ValueError('当前选区需要重新提取白字或改用整框')
    iw, ih, bits = (ink.get(k) for k in ('w', 'h', 'bits'))
    if (any(type(v) is not int or not 8 <= v <= 4096 for v in (iw, ih))
            or iw*ih > 262144 or not isinstance(bits, str)):
        raise ValueError('白字选区无效，请重新提取')
    if photo and (w, h) != (iw, ih):
        raise ValueError('图片选区尺寸已改变，请重新提取白字')
    size = ((iw+7)//8)*ih
    if len(bits) != 4*((size+2)//3):
        raise ValueError('白字选区不完整，请重新提取')
    try:
        buf = base64.b64decode(bits, validate=True)
    except ValueError:
        raise ValueError('白字选区无效，请重新提取') from None
    if len(buf) != size:
        raise ValueError('白字选区无效，请重新提取')
    crop = Image.frombytes('1', (iw, ih), buf).resize((w,h), Image.Resampling.NEAREST).convert('L')
    area = crop.histogram()[255]
    if not area or area > w*h*.7:
        raise ValueError('白字选区异常，请重新提取')
    if photo:
        return crop
    # Avoid very deep solid fills with removelogo. Measure the largest all-white
    # square using one row of state, independently of client-side checks.
    row = [0]*(w+1)
    data = crop.tobytes()
    for y in range(h):
        prev = 0
        for x in range(w):
            old = row[x+1]
            row[x+1] = 1+min(row[x], prev, old) if data[y*w+x] else 0
            if row[x+1] > 40:
                raise ValueError('白色块太厚，请改用整框修补')
            prev = old
    return crop


def white_graph(items, w, h, duration, folder, graph):
    """Work in a small, even crop per marker to keep the memory cost bounded.
    The working directory is private to this export and removed by media.process.
    """
    zones = [(item, rectangle(item, w, h), finite(item.get('start',0),0,duration),
              finite(item.get('end',duration),0,duration)) for item in items]
    total = 0
    last = 'base420'
    for i, (item, (l,t,r,b), start, end) in enumerate(zones):
        if not item.get('white'):
            continue
        if end-start < .000001:
            raise ValueError('选区结束时间必须晚于开始时间')
        for j, (_, (x,y,u,v), a, z) in enumerate(zones):
            if i != j and z > start and a < end and l <= u and r >= x and t <= v and b >= y:
                raise ValueError('白字选框不能和同一时间的其他选框相接，请分开一点')
        dx,dy = r-l,b-t
        total += dx*dy
        if dx > 4096 or dy > 4096 or total > 1048576:
            raise ValueError('白字选区过大，请缩小选框或分次处理')
        mask = white_pixels(item, dx, dy)
        left,top = max(0,l-32)&~1, max(0,t-32)&~1
        tw,th = ((min(w,r+32)+1)&~1)-left, ((min(h,b+32)+1)&~1)-top
        tile = Image.new('L',(tw,th))
        tile.paste(mask,(l-left,t-top))
        name = f'glyph{i}.pgm'
        if folder is None:
            raise ValueError('缺少修补临时目录')
        tile.save(folder/name,format='PPM')
        when = f"enable='gte(t+0.000001,{start:.7f})*lt(t+0.000001,{end:.7f})'"
        graph.append(f'[{last}]split=2[ori{i}][tile{i}]')
        graph.append(f'[tile{i}]crop={tw}:{th}:{left}:{top}:exact=1,removelogo=f={name}:{when}[ink{i}]')
        last = f'ret{i}'
        graph.append(f'[ori{i}][ink{i}]overlay=x={left}:y={top}:format=yuv420:{when}[{last}]')
    graph.append(f'[{last}]null[cleaned]')


def video_groups(options, w, h, duration):
    """Touching boxes must never sample one another. Partition by timing first,
    so each group uses just the boxes visible in that part of the video."""
    zones = []
    for item in regions(options, True):
        if item.get('white'):
            continue
        box = rectangle(item, w, h)
        start = finite(item.get('start', 0), 0, duration)
        stop = finite(item.get('end', duration), 0, duration)
        if stop-start < .000001:
            raise ValueError('选区结束时间必须晚于开始时间')
        zones.append((start, stop, box))
    times = sorted({t for a, b, _ in zones for t in (a, b)})
    plans = {}
    for start, stop in zip(times, times[1:]):
        groups = []
        for a, b, box in zones:
            if not a <= start < b:
                continue
            x, y, r, bottom = box
            pieces = {box}
            i = 0
            while i < len(groups):
                (l, t, u, v), parts = groups[i]
                if x > u or r < l or y > v or bottom < t:
                    i += 1
                    continue
                x, y, r, bottom = min(x,l), min(y,t), max(r,u), max(bottom,v)
                pieces.update(parts)
                groups.pop(i)
                i = 0
            groups.append(((x, y, r, bottom), pieces))
        for bounds, pieces in groups:
            x, y, r, bottom = bounds
            if r-x >= w or bottom-y >= h:
                raise ValueError('相连选区的横向和纵向各需留出一些背景')
            # If the union is a rectangle, a single filter is sufficient. For
            # a stepped or L-shaped region, only composite the selected parts.
            xs = {p[i] for p in pieces for i in (0, 2)} - {r}
            ys = {p[i] for p in pieces for i in (1, 3)} - {bottom}
            filled = all(any(l <= xx < u and t <= yy < v for l,t,u,v in pieces)
                         for xx in xs for yy in ys)
            key = (bounds, () if filled else tuple(sorted(pieces)))
            spans = plans.setdefault(key, [])
            if spans and spans[-1][1] == start:
                spans[-1] = (spans[-1][0], stop)
            else:
                spans.append((start, stop))
    return plans


def video_graph(options, w, h, duration, initial, folder=None):
    """Use only bounded numeric constants in FFmpeg. Rebuild an outermost
    reference strip for boxes touching a frame edge, without cropping the video."""
    if min(w, h) < 4:
        raise ValueError('视频画面尺寸过小')
    graph = [f'[0:V:0]{initial},format=yuv444p[v0]']
    current = 0
    plans = video_groups(options, w, h, duration)
    for g, (((x, y, r, b), pieces), spans) in enumerate(plans.items()):
        tests = [f'gte(t+0.000001,{a:.7f})*lt(t+0.000001,{z:.7f})' for a, z in spans]
        when = "enable='" + '+'.join(tests) + "'"
        if pieces:
            graph.append(f'[v{current}]split=2[original{g}][v{current+1}]')
            current += 1
        # delogo requires one clean pixel on each side. At the image border
        # copy a strip from the opposite edge into that same rectangle first.
        stripes = []
        if x == 0:
            stripes.append((1, b-y, r, y, 0, y))
        if r == w:
            stripes.append((1, b-y, x-1, y, w-1, y))
        if y == 0:
            stripes.append((r-x, 1, x, b, x, 0))
        if b == h:
            stripes.append((r-x, 1, x, y-1, x, h-1))
        for sw, sh, sx, sy, dx, dy in stripes:
            n = current
            graph.append(f'[v{n}]split=2[base{n}][edge{n}]')
            graph.append(f'[edge{n}]crop={sw}:{sh}:{sx}:{sy}:exact=1[strip{n}]')
            graph.append(f'[base{n}][strip{n}]overlay=x={dx}:y={dy}:format=yuv444:{when}[v{n+1}]')
            current += 1
        x0, y0 = max(1, x), max(1, y)
        width, height = min(w-1, r)-x0, min(h-1, b)-y0
        if width > 0 and height > 0:
            graph.append(f'[v{current}]delogo=x={x0}:y={y0}:w={width}:h={height}:{when}[v{current+1}]')
            current += 1
        if pieces:
            tiles = ''.join(f'[tile{g}_{i}]' for i in range(len(pieces)))
            graph.append(f'[v{current}]split={len(pieces)}{tiles}')
            base = f'original{g}'
            for i, (l, t, u, v) in enumerate(pieces):
                graph.append(f'[tile{g}_{i}]crop={u-l}:{v-t}:{l}:{t}:exact=1[part{g}_{i}]')
                current += 1
                graph.append(f'[{base}][part{g}_{i}]overlay=x={l}:y={t}:format=yuv444[v{current}]')
                base = f'v{current}'
    items = list(regions(options, True))
    if any(item.get('white') for item in items):
        graph.append(f'[v{current}]format=yuv420p[base420]')
        white_graph(items, w, h, duration, folder, graph)
    else:
        graph.append(f'[v{current}]format=yuv420p[cleaned]')
    return ';'.join(graph)
