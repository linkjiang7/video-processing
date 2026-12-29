"""Compare the extracted YingXia-Studio-Samples videos. Requires NumPy and FFmpeg."""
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


def read_frames(file, ffmpeg, width, height, frames):
    data = subprocess.check_output([
        ffmpeg, '-nostdin', '-v', 'error', '-threads', '2',
        '-protocol_whitelist', 'file,pipe', '-format_whitelist', 'mov,mp4,m4a,3gp,3g2,mj2',
        '-i', str(file), '-map', '0:v:0', '-an', '-sn', '-dn', '-frames:v', str(frames+1),
        '-vf', f'scale={width}:{height}:flags=lanczos:out_color_matrix=bt709',
        '-pix_fmt', 'gray', '-f', 'rawvideo', 'pipe:1'])
    return np.frombuffer(data, 'uint8').reshape(frames, height, width)


def measure(key, files, ffmpeg):
    x, y = VIEWS[key]
    if key in ('sail', 'lake', 'jump', 'sky'):
        w, h, n, dx, dy = 960, 540, 90, 156, 40
    else:
        w, h, n, dx, dy = 640, 360, 60, 190 if key == 'date' else 162, 46
    bounds = [(x, y)] * n
    if key == 'jump':
        bounds[45:] = [(758, 37)] * 45

    def window(label):
        video = read_frames(files / f'{key}-{label}.mp4', ffmpeg, w, h, n)
        return np.stack([frame[b:b+dy, a:a+dx] for (a,b), frame in zip(bounds, video)]).astype('f')

    reference = window('clean')
    scores = {}
    for label in ('input','fast','ai'):
        error = window(label) - reference
        step = np.diff(error, axis=0)
        if key == 'jump':
            # Across the switch the rectangles contain unrelated pixels.
            step = np.delete(step, 44, axis=0)
        scores[label] = {
            'luma_mae': round(float(np.abs(error).mean()), 3),
            'temporal_mae': round(float(np.abs(step).mean()), 3),
            'peak_temporal_mae': round(float(np.abs(step).mean(axis=(1,2)).max()), 3),
        }
    return scores


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Measure the supplied synthetic video comparisons.')
    parser.add_argument('samples', type=Path, help='Folder containing 同帧对照.html and 对照/')
    parser.add_argument('--ffmpeg', default='ffmpeg')
    args = parser.parse_args()
    print(json.dumps({k: measure(k, args.samples / '对照', args.ffmpeg) for k in VIEWS}, indent=2))
