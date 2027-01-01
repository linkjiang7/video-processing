"""Compare the extracted YingXia-Studio-Samples videos or photos. Requires NumPy and FFmpeg or Pillow."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np

VIEWS = {
    'sail': (376, 322), 'lake': (722, 416), 'sky': (30, 30), 'jump': (30, 30),
    'cross': (208, 120), 'busy': (208, 120), 'date': (208, 120),
    'small': (208, 120), 'edge': (0, 0),
}


def read_frames(file, ffmpeg, width, height, frames, native=False):
    filters = [] if native else ['-vf', f'scale={width}:{height}:flags=lanczos:out_color_matrix=bt709']
    data = subprocess.check_output([
        ffmpeg, '-nostdin', '-v', 'error', '-threads', '2',
        '-protocol_whitelist', 'file,pipe', '-format_whitelist', 'mov,mp4,m4a,3gp,3g2,mj2',
        '-i', str(file), '-map', '0:v:0', '-an', '-sn', '-dn', '-frames:v', str(frames+1),
        *filters,
        '-pix_fmt', 'gray', '-f', 'rawvideo', 'pipe:1'])
    return np.frombuffer(data, 'uint8').reshape(frames, height, width)


def measure(key, files, ffmpeg):
    x, y = (167, 109) if key == 'cut' else VIEWS[key]
    if key == 'cut':
        # 24 fps holdout, native gray levels, MSB-first rows padded to 19 bytes.
        w, h, n, dx, dy = 480, 270, 60, 148, 48
        packed = np.fromfile(files / 'cut-mask.bin', dtype='u1').reshape(dy, (dx+7)//8)
        mask = np.unpackbits(packed, axis=1)[:, :dx].astype(bool)
        if not mask.any():
            raise ValueError('empty selection')
    elif key in ('sail', 'lake', 'jump', 'sky'):
        w, h, n, dx, dy = 960, 540, 90, 156, 40
    else:
        w, h, n, dx, dy = 640, 360, 60, 190 if key == 'date' else 162, 46
    bounds = [(x, y)] * n
    if key == 'jump':
        bounds[45:] = [(758, 37)] * 45

    def window(label):
        video = read_frames(files / f'{key}-{label}.mp4', ffmpeg, w, h, n, native=key == 'cut')
        if key == 'cut':
            return video[:, y:y+dy, x:x+dx][:, mask].astype('f')
        return np.stack([frame[b:b+dy, a:a+dx] for (a,b), frame in zip(bounds, video)]).astype('f')

    reference = window('clean')
    scores = {}
    labels = ['input', 'fast', 'ai']
    if (files / f'{key}-rc1.mp4').is_file():
        labels.insert(2, 'rc1')
    for label in labels:
        error = window(label) - reference
        step = np.diff(error, axis=0)
        if key == 'jump':
            # Across the switch the rectangles contain unrelated pixels.
            step = np.delete(step, 44, axis=0)
        if key == 'cut':
            # Do not score the intentional cut at 1.25 s as flicker.
            step = np.delete(step, 29, axis=0)
        scores[label] = {
            'luma_mae': round(float(np.abs(error).mean()), 3),
            'temporal_mae': round(float(np.abs(step).mean()), 3),
            'peak_temporal_mae': round(float(np.abs(step).reshape(len(step), -1).mean(axis=1).max()), 3),
        }
    return scores


PHOTO_CASES = ('photo', 'tile', 'mesh', 'fabric', 'obstacle', 'contour', 'grain')


def measure_photo(key, files):
    """Measure native PNG samples using identical spatial windows for all labels."""
    from PIL import Image
    shape = (960, 540) if key == 'photo' else (640, 360)
    x, y, w, h = (373, 319, 162, 46) if key == 'photo' else (264, 151, 112, 20)

    def pixels(label):
        with Image.open(files / f'{key}-{label}.png') as im:
            if im.size != shape or im.format != 'PNG':
                raise ValueError(f'{key}-{label} must be a {shape} PNG')
            return np.asarray(im.convert('RGB')).astype('f')

    clean = pixels('clean')
    marked = pixels('input')
    outside = np.ones(clean.shape[:2], dtype=bool)
    outside[y:y+h, x:x+w] = False
    scores = {}
    for label in ('input', 'fast', 'rc1', 'ai'):
        frame = pixels(label)
        if not np.array_equal(frame[outside], marked[outside]):
            raise ValueError(f'{key}-{label} changed a pixel outside the repair window')
        scores[label] = round(float(np.abs(frame[~outside] - clean[~outside]).mean()), 3)
    return scores


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Measure the supplied synthetic media.')
    parser.add_argument('samples', type=Path, help='Folder containing 同帧对照.html and 对照/')
    parser.add_argument('--ffmpeg', default='ffmpeg')
    parser.add_argument('--photos', action='store_true', help='Measure the RC2 PNGs instead of videos')
    args = parser.parse_args()
    files = args.samples / '对照'
    if args.photos:
        print(json.dumps({k: measure_photo(k, files) for k in PHOTO_CASES}, indent=2))
        raise SystemExit(0)
    keys = list(VIEWS)
    if (files / 'cut-input.mp4').exists():
        keys.append('cut')
    print(json.dumps({k: measure(k, files, args.ffmpeg) for k in keys}, indent=2))
