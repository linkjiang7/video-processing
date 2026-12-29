"""Non-destructive PNG prints and text overlays for the Windows service."""
from datetime import date
from pathlib import Path
import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageFont

PAPER = {'white': '#fffefd', 'cream': '#f7ead0', 'black': '#222227', 'film': '#392921'}
INK = {'light': '#ffffff', 'dark': '#151920', 'cream': '#ffe4ae'}
FONT_DIR = Path(os.environ.get('WINDIR', 'C:/Windows')) / 'Fonts'
LANCZOS = Image.Resampling.LANCZOS


def _text(value, limit, title):
    if not isinstance(value, str) or len(value) > limit * 8:
        raise ValueError(f'{title}最多 {limit} 个字')
    text = ' '.join(value.split())
    if len(text) > limit or any(ord(c) < 32 or 0xD800 <= ord(c) <= 0xDFFF for c in text):
        raise ValueError(f'请检查{title}，最多 {limit} 个字')
    return text


def _number(value, lo, hi):
    if type(value) not in (int, float) or not lo <= value <= hi:
        raise ValueError('请检查尺寸、透明度或裁切参数')
    return float(value)


def _label(text, size, limit, color, face='msyhbd.ttc', opacity=1, shadow=False):
    # Draw small marks at a larger size, then reduce for subpixel placement.
    # Limit the intermediate raster before laying out very long signatures.
    for filename in (face, 'msyh.ttc', 'simhei.ttf', 'Deng.ttf', 'arial.ttf', 'DejaVuSans.ttf'):
        try:
            path = FONT_DIR / filename
            font = ImageFont.truetype(str(path if path.is_file() else filename), 128)
            break
        except OSError:
            continue
    else:
        raise ValueError('未找到可用的系统字体，请检查字体设置')
    unit = max(1., font.getlength(text)) / 128
    size = min(size, limit/unit)
    full = min(1536, max(8, math.ceil(size * 2)), max(8, int(12000/unit)))
    font = font.font_variant(size=full)
    x0, y0, x1, y1 = font.getbbox(text)
    if x1 <= x0 or y1 <= y0:
        raise ValueError('文字不可见，请换一段文字')
    pad = math.ceil(full*.24) if shadow else 2
    mask = Image.new('L', (x1-x0+2*pad, y1-y0+2*pad))
    ImageDraw.Draw(mask).text((pad-x0, pad-y0), text, fill=round(255*opacity), font=font)
    if not mask.getbbox():
        raise ValueError('文字不可见，请换一段文字')
    art = Image.new('RGBA', mask.size)
    if shadow:
        shade = Image.new('L', mask.size)
        shade.paste(mask, (0, round(full*.04)))
        art = Image.new('RGBA', mask.size, 'white' if color == INK['dark'] else 'black')
        art.putalpha(shade.filter(ImageFilter.GaussianBlur(full*.055)).point(lambda n: round(n*.46)))
    ink = Image.new('RGBA', mask.size, color)
    ink.putalpha(mask)
    art.alpha_composite(ink)
    return art.resize(tuple(max(1, round(a * size / full)) for a in art.size), LANCZOS)


def _at(canvas, layer, x, y):
    canvas.alpha_composite(layer, (round(x-layer.width/2), round(y-layer.height/2)))


def watermark(photo, o, run):
    text = _text(o.get('text', ''), 48, '水印')
    if not text:
        raise ValueError('请输入 1 至 48 个字的水印')
    pos, ink = o.get('placement', 'right'), o.get('ink', 'light')
    if pos not in ('right', 'tiled', 'center') or not isinstance(ink, str) or ink not in INK:
        raise ValueError('请检查水印的颜色与位置')
    w, h = photo.size
    short = min(w, h)
    if short < 8:
        raise ValueError('图片短边太小，请选择尺寸更大的照片')
    size = max(1., short * _number(o.get('scale', 4.2), 1.5, 10) / 100)
    opacity = _number(o.get('opacity', 78), 5, 100) / 100
    pad = short * .042
    tiled = pos == 'tiled'
    run.tick(.15, '绘制文字')
    mark = _label(text, size, short*.58 if tiled else w-2*pad, INK[ink], opacity=opacity, shadow=True)
    canvas = photo if photo.mode == 'RGBA' else photo.convert('RGBA')
    if not tiled:
        _at(canvas, mark, w/2 if pos == 'center' else w-pad-mark.width/2, h-pad-mark.height/2)
        return canvas
    step_x = max(short*.37, max(0, mark.width - .48*size) + size*2.1, w/56)
    step_y = max(short*.21, size*3.4, h/96)
    nx = math.ceil(w / step_x / 2)+1
    ny = math.ceil(h / step_y / 2)+1
    mark = mark.rotate(180/7, resample=Image.Resampling.BICUBIC, expand=True)
    for j in range(-ny, ny+1):
        run.tick(.18+.62*(j+ny)/(2*ny+1), '平铺文字')
        for i in range(-nx, nx+1):
            x, y = w/2 + (i + .5*(j%2))*step_x, h/2 + j*step_y
            if -mark.width/2 < x < w + mark.width/2 and -mark.height/2 < y < h + mark.height/2:
                _at(canvas, mark, x, y)
    return canvas


def slots(n, ratio, caption):
    mid, span = (.54, .49) if caption else (.56, .54)
    a, b, c = min(.75, span*ratio/1.27), min(.49, span*ratio/1.82), min(.428, span*ratio/2.62)
    gap = c*.662/ratio
    return [
        [], [(.5, mid, a, -2.1)],
        [(.336, mid-.112, b, -7), (.664, mid+.112, b, 5)],
        [(.308, mid-gap*.86, c, -6), (.696, mid-gap*.77, c, 5), (.502, mid+gap, c*1.09, -2)],
        [(.294, mid-gap, c, -5), (.706, mid-gap+.021, c, 4),
         (.3, mid+gap, c, 3.5), (.702, mid+gap+.017, c, -4)]
    ][n]


def _ground(w, h, style, photo):
    import numpy as np
    # Paint only a small, smooth gradient before upsampling. This keeps the
    # full-size memory budget available to decode one high-resolution print.
    night = style == 'night'
    height = round(192*h/w)
    y, x = np.mgrid[0:height, 0:192].astype('f')/192
    k = h/w
    t = ((.38*x+k*y)/(.38**2+k*k)).clip(0, 1)[..., None]
    a, b = ((24,33,55),(8,13,25)) if night else ((243,238,233),(221,213,205))
    colors = (1-t)*a+t*b
    if style != 'soft':
        washes = [(88,105,157), (35,55,96), (115,66,87)]
        if not night:
            thumb = photo.resize((6,6), LANCZOS)
            if thumb.mode == 'RGBA':
                white = Image.new('RGB', (6,6), 'white')
                white.paste(thumb, mask=thumb.getchannel('A'))
                thumb = white
            washes = [thumb.getpixel(p) for p in [(1,1), (4,3), (2,4)]]
        for color, (cx, cy) in zip(washes, [(.1,.16), (1,.57), (.12,.96)]):
            alpha = (1-np.hypot(x-cx,y-k*cy)/.91).clip(0,1)[..., None]*(.38 if night else .43)
            colors = colors*(1-alpha) + alpha*color
    return Image.fromarray(colors.round().astype('uint8')).resize((w,h), Image.Resampling.BILINEAR).convert('RGBA')


def _print(im, side, crop, paper, stamp):
    film = paper == 'film'
    s = round(side*2)
    card = Image.new('RGBA', (s, round(s*1.212)))
    ink = ImageDraw.Draw(card)
    ink.rounded_rectangle((0, 0, s-1, card.height-1), radius=round(.017*s), fill=PAPER[paper],
                          outline='#6a5745' if film else None, width=max(1, round(.002*s)))
    pad = round(s*(.084 if film else .064))
    side_px = s-2*pad
    if not isinstance(crop, dict):
        raise ValueError('请检查裁切参数')
    shortest = min(im.size)/_number(crop.get('zoom', 1), 1, 3)
    x = (im.width-shortest)*_number(crop.get('x', .5), 0, 1)
    y = (im.height-shortest)*_number(crop.get('y', .5), 0, 1)
    photo = im.resize((side_px, side_px), LANCZOS, box=(x,y,min(x+shortest,im.width),min(y+shortest,im.height)))
    if photo.mode == 'RGBA':
        card.alpha_composite(photo, (pad,pad))
    else:
        card.paste(photo, (pad,pad))
    if film:
        card.alpha_composite(Image.new('RGBA', (side_px,side_px), (249,171,101,23)), (pad,pad))
        for row in (.023,.944):
            for i in range(12):
                origin = .062 + i*.076
                ink.rounded_rectangle((s*origin, s*row, s*(origin+.04), s*(row+.029)),
                                      radius=s*.005, fill='#d2a66b')
    if stamp:
        mark = _label(stamp, s*.056, s*.82, '#f8cc8c' if paper in ('film','black') else '#8c5131', 'consolab.ttf')
        _at(card, mark, s*.5, s*1.075)
    return card


def wallpaper(items, o, run, read):
    if not 1 <= len(items) <= 4:
        raise ValueError('拍立得壁纸支持 1 至 4 张图片')
    caption = _text(o.get('caption', ''), 24, '配字')
    aspect = _number(o.get('aspect', 13/6), 1.25, 2.4)
    sizes = {'phone':(1440,3120), 'portrait':(1440,2560), 'device':(1440,math.floor(1440*aspect+.5)),
             'tablet':(2048,2732)}
    fmt, bg, paper = o.get('size','phone'), o.get('backdrop','soft'), o.get('paper','white')
    if (not all(isinstance(k, str) for k in (fmt,bg,paper)) or fmt not in sizes or paper not in PAPER
            or bg not in ('soft','night','mist')):
        raise ValueError('请检查相纸、背景与画布尺寸')
    w, h = sizes[fmt]
    crops = o.get('crops', [{} for _ in items])
    if not isinstance(crops, list) or len(crops) != len(items):
        raise ValueError('裁切参数与照片张数不符')
    stamp = ''
    if o.get('showDate'):
        try:
            stamp = date.fromisoformat(o.get('date')).isoformat().replace('-', '.')
        except (TypeError,ValueError):
            raise ValueError('请选择有效的日期') from None
    frames = slots(len(items), h/w, caption)
    for i, (x,y,pct,degrees) in enumerate(frames):
        run.tick(.08+.73*i/len(items), f'排版第 {i+1} 张照片')
        with read(items[i][0]) as photo:
            if not i:
                canvas = _ground(w,h,bg,photo)
            side = pct*w
            card = _print(photo, side, crops[i], paper, stamp)
        card = card.rotate(-degrees, resample=Image.Resampling.BICUBIC, expand=True)
        card = card.resize((round(card.width/2),round(card.height/2)), LANCZOS)
        pad = round(.15*side)
        shadow = Image.new('L', (card.width+2*pad, card.height+2*pad))
        shadow.paste(card.getchannel('A'), (pad,pad))
        alpha = .60 if bg == 'night' else .31
        shade = Image.new('RGBA', shadow.size, '#19100a')
        shade.putalpha(shadow.filter(ImageFilter.GaussianBlur(side*.041)).point(lambda n: round(n*alpha)))
        _at(canvas, shade, w*x, h*y+side*.034)
        _at(canvas, card, w*x, h*y)
    if caption:
        _at(canvas, _label(caption, w*.056, w*.82, '#f9efe2' if bg=='night' else '#3c352e', 'simkai.ttf'), w/2, h*.838)
    return canvas.convert('RGB')
