"""Refine a still-image LaMa prediction with matching, uncovered texture.

No color from the marked area participates in matching. A correction requires
at least two agreeing observations. Leave ambiguous patches to the model.
"""
import numpy as np
from PIL import Image


def _offsets(rgb, valid):
    """Find a few translations that repeat the visible edge pattern."""
    h, w = valid.shape
    limit = min(64, min(h, w) // 2)
    if limit < 6:
        return [], None
    visible = valid & np.roll(valid, 1, axis=0) & np.roll(valid, 1, axis=1)
    visible[:, 0] = False
    visible[0, :] = False
    y = .25*rgb[:, :, 0] + .60*rgb[:, :, 1] + .15*rgb[:, :, 2]
    gx = np.clip(y - np.roll(y, 1, axis=1), -48, 48) * visible
    gy = np.clip(y - np.roll(y, 1, axis=0), -48, 48) * visible
    energy = gx*gx + gy*gy
    count = visible.sum()
    if count < 180 or energy.sum() < 24*count:
        return [], None

    # Padding prevents matches wrapping across opposite edges. Normalize
    # by the energy of just the pixels visible in BOTH translated patches.
    shape = tuple(32*((n + limit + 31)//32) for n in (h, w))

    def fft(a):
        return np.fft.rfft2(a, s=shape, axes=(0, 1))

    def corr(a):
        return np.fft.irfft2(a, s=shape, axes=(0, 1))

    u, v = fft(gx), fft(gy)
    score = corr(u*u.conj() + v*v.conj())
    q = fft(visible.astype('f'))
    support = corr(q*q.conj())
    weight = corr(fft(energy)*q.conj())
    dy, dx = np.mgrid[:limit+1, -limit:limit+1]
    norm = np.maximum(weight[dy, dx] + weight[-dy, -dx], 1.)
    strength = 2*score[dy, dx]/norm
    length = np.hypot(dx, dy)
    ok = ((dy > 0) | (dx > 0)) & (length >= 2) & (length <= limit)
    ok &= (strength >= .56) & (support[dy, dx] > count*.38)
    ok &= norm >= energy.sum()*.5
    iy, ix = np.where(ok)
    order = np.argsort((strength - .002*length)[iy, ix])[::-1]
    picks = []
    for i in order:
        off = int(dy[iy[i], ix[i]]), int(dx[iy[i], ix[i]])
        if all((off[0]-a)**2 + (off[1]-b)**2 >= 9 for a, b in picks):
            picks.append(off)
            if len(picks) == 7:
                break
    return picks, (gx, gy, visible)


def _enhance(rgb, mask, estimate, run):
    shifts, detail = _offsets(rgb, ~mask)
    if not shifts:
        return estimate
    gx, gy, present = detail
    h, w = mask.shape
    y, x = np.where(mask)
    # A narrow stroke usually has plenty of immediate neighbors. A solid
    # logo may hide an entire window. Expand just those windows which lack
    # support, stopping before distant context could dominate the match.
    integral = np.zeros((h+1, w+1), dtype='i4')
    np.cumsum(~mask, axis=0, out=integral[1:, 1:])
    np.cumsum(integral, axis=1, out=integral)
    radius = np.full_like(y, 10)
    for limit in (16, 23, 30, None):
        top, bottom = np.maximum(0, y-radius), np.minimum(h, y+radius+1)
        left, right = np.maximum(0, x-radius), np.minimum(w, x+radius+1)
        known = ((integral[bottom, right] - integral[top, right])
                 - (integral[bottom, left] - integral[top, left]))
        if limit is None or known.min() >= 150:
            break
        radius[known < 150] = limit
    vote = np.zeros_like(estimate, dtype='f')
    total = np.zeros((len(x), 1), dtype='f')
    best = np.zeros_like(total)
    energy = np.zeros_like(vote)
    largest = np.zeros_like(total)
    direction = np.zeros((len(x), 2), dtype='f')
    lum = rgb.mean(axis=2)
    # Reuse one integral image across all translations. The local
    # windows must agree on exposure, contrast and edge direction.
    field = np.empty((h+1, w+1, 10), dtype='f')
    field[0] = field[:, 0] = 0
    data = field[1:, 1:]
    for u, v in shifts:
        for dx, dy in ((v, u), (-v, -u)):
            run.check()
            shift = (-dy, -dx)
            valid = ~np.roll(mask, shift, axis=(0, 1))
            if dy:
                valid[slice(-dy, None) if dy > 0 else slice(None, -dy)] = False
            if dx:
                valid[:, slice(-dx, None) if dx > 0 else slice(None, -dx)] = False
            usable = valid[y, x]
            if not usable.any():
                continue
            prev = np.roll(rgb, shift, axis=(0, 1))
            seen = valid & ~mask
            diff = (rgb - prev)*seen[:, :, None]
            data[:, :, 0] = seen
            data[:, :, 1] = lum*seen
            data[:, :, 2] = lum*lum*seen
            data[:, :, 3:6] = diff
            data[:, :, 6] = (diff*diff).mean(axis=2)
            data[:, :, 7] = np.abs(diff).mean(axis=2)
            paired = seen & present & np.roll(present, shift, axis=(0, 1))
            qx = np.roll(gx, shift, axis=(0, 1))
            qy = np.roll(gy, shift, axis=(0, 1))
            data[:, :, 8] = .5*(gx*gx + gy*gy + qx*qx + qy*qy)*paired
            data[:, :, 9] = (gx*qx + gy*qy)*paired
            np.cumsum(data, axis=0, out=data)
            np.cumsum(data, axis=1, out=data)
            local = ((field[bottom, right] - field[top, right])
                     - (field[bottom, left] - field[top, left]))
            n = local[:, :1].copy()
            local /= np.maximum(n, 1)
            bias = local[:, 3:6]
            error = np.sqrt(np.maximum(0, local[:, 6:7] - np.mean(bias*bias, axis=1, keepdims=True)))
            contrast = np.sqrt(np.maximum(0, local[:, 2:3] - local[:, 1:2]**2))
            confidence = 1/(1 + (error/(3 + .14*contrast))**4)
            confidence *= 1/(1 + (local[:, 7:8]/24)**4)
            confidence *= np.clip((n-30)/86, 0, 1)*usable[:, None]
            power = local[:, 8:9]
            coherence = local[:, 9:10]/np.maximum(power, 1.)
            confidence *= np.clip((coherence-.36)/.50, 0, 1)
            confidence *= np.clip((power-32)/44, 0, 1)
            candidate = prev[y, x] + np.clip(bias, -13, 13)
            weight = confidence*confidence/(1 + .015*(abs(dx)+abs(dy)))
            total += weight
            unit = np.array([dx, dy], dtype='f') / np.hypot(float(dx), float(dy))
            direction += weight * unit
            vote += weight*candidate
            energy += weight*candidate*candidate
            largest = np.maximum(largest, weight)
            best = np.maximum(best, confidence)

    normal = np.maximum(total, 1.e-8)
    uncertainty = np.maximum(0, energy/normal - (vote/normal)**2).mean(axis=1, keepdims=True)
    # A single apparently good match is insufficient. Penalize disagreement
    # between candidates, especially across isolated foreground features.
    support = np.clip((total-largest)/.3, 0, 1)
    factor = .96*best*support/(1 + uncertainty/225)
    # A small patch of repeated texture can stop at an occluding object.
    # Two offsets on the same side may then both vote to paint over its
    # outline. Fade sparse votes, and distrust one-sided evidence when the
    # candidate also disagrees substantially with the neural estimate.
    coverage = float(factor.mean())
    if coverage <= .15:
        return estimate
    difference = vote/normal - estimate
    if coverage < .60:
        alignment = np.linalg.norm(direction, axis=1, keepdims=True) / normal
        one_side = np.clip((alignment-.80)/.15, 0, 1)
        conflict = np.clip((np.max(np.abs(difference), axis=1, keepdims=True)-20)/20, 0, 1)
        factor *= min(1., (coverage-.15)/.15)
        factor *= 1 - min(1., (.60-coverage)/.30)*one_side*conflict
    correction = difference*factor
    if np.count_nonzero(np.max(np.abs(correction), axis=1) >= 12) < 8:
        return estimate
    return np.rint(estimate + correction).clip(0, 255).astype('u1')


def refine(image, union, bounds, estimate, run):
    """Only process small opaque regions. Never read another repaired island."""
    l, t, r, b = bounds
    left, top = max(0, l-61), max(0, t-61)
    right, bottom = min(image.width, r+61), min(image.height, b+61)
    if (right-left)*(bottom-top) > 150_000:
        return estimate
    box = left, top, right, bottom
    mask = np.asarray(union.crop(box)) > 0
    selected = mask[t-top:b-top, l-left:r-left]
    count = int(selected.sum())
    if not 16 <= count <= 40_000 or count != mask.sum():
        return estimate
    run.check()
    crop = image.crop(box)
    if crop.mode == 'RGBA' and crop.getchannel('A').getextrema() != (255, 255):
        return estimate
    rgb = np.array(crop.convert('RGB'), dtype='f')
    rgb[mask] = 0
    result = np.array(estimate)
    result[selected] = _enhance(rgb, mask, result[selected], run)
    return Image.fromarray(result)
