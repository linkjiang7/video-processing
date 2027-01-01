"""Short, source-only motion matches for neural video repairs.

Every history entry owns a bounded, unscaled patch. Motion and reliability
estimates cannot see any selected pixel. Never feed a synthesized pixel into
the search or across an interval/scene boundary.
"""
from collections import deque
import numpy as np


class BackgroundHistory:
    offsets = np.array([(x, y) for y in range(-2, 3) for x in range(-2, 3)], dtype='i4')

    def __init__(self, mask, write):
        self.h, self.w = mask.shape
        self.valid = ~mask
        self.selected = write
        y, x = write
        # Summed-area lookups on 13 x 13 neighborhoods for every hole.
        top, bottom = np.maximum(y-6, 0), np.minimum(y+7, self.h)
        left, right = np.maximum(x-6, 0), np.minimum(x+7, self.w)
        self.corners = (top*(self.w+1)+left, top*(self.w+1)+right,
                        bottom*(self.w+1)+left, bottom*(self.w+1)+right)
        step = max(2, round((mask.size/640)**.5))
        yy, xx = np.mgrid[step//2:self.h:step, step//2:self.w:step]
        take = self.valid[yy, xx]
        self.py, self.px = yy[take].astype('i4'), xx[take].astype('i4')
        self.probes = self.py*self.w+self.px
        self.history = deque(maxlen=6)

    def _motion(self, source, samples):
        """Robust RGB translation. Charge displacement to favor a still shot."""
        known = self.valid.ravel()
        old = source.reshape(-1, 3)
        delta = np.abs(old[self.probes]-samples).sum(axis=1)
        zero = float(np.minimum(delta, 150).mean()/3)
        best = zero, 0, 0, zero
        if .85 < zero:
            for step in ((4, 2, 1) if zero > 10 else (2, 1)):
                shifts = self.offsets*step + np.asarray(best[1:3], dtype='i4')
                dx, dy = shifts.T
                x = self.px[None, :] + dx[:, None]
                y = self.py[None, :] + dy[:, None]
                usable = (x >= 0) & (x < self.w) & (y >= 0) & (y < self.h)
                ids = (y*self.w+x).clip(0, known.size-1)
                usable &= known[ids]
                delta = np.abs(old[ids]-samples).sum(axis=2)
                count = usable.sum(axis=1)
                cost = (np.minimum(delta, 150)*usable).sum(axis=1) / (np.maximum(count, 1)*3)
                cost[count < .52*len(self.probes)] = np.inf
                score = cost + .075*(abs(dx)+abs(dy))
                j = score.argmin()
                best = min(best, (float(score[j]), int(dx[j]), int(dy[j]), float(cost[j])))
        # A moving high-contrast pattern can look like a cut at zero offset.
        # In this case require a near-exact match after compensation.
        if zero >= 44 and best[3] > 4:
            return 0, 0, zero, zero
        return best[1], best[2], best[3], zero

    def _statistics(self, current, aligned, seen):
        # Local brightness drift and evidence are measured only where BOTH
        # frames reveal the background. A large hole may have no evidence.
        delta = (current-aligned)*seen[:, :, None]
        field = np.empty((self.h+1, self.w+1, 5), dtype='f')
        field[0] = 0
        field[:, 0] = 0
        sums = field[1:, 1:]
        sums[:, :, 0] = seen
        sums[:, :, 1] = np.abs(delta).mean(axis=2)
        sums[:, :, 2:] = delta
        np.cumsum(sums, axis=0, out=sums)
        np.cumsum(sums, axis=1, out=sums)
        v = field.reshape(-1, 5)
        a, b, c, d = self.corners
        sums = v[a]+v[d]-v[b]-v[c]
        count = sums[:, 0]
        denom = np.maximum(count, 1)
        return count, sums[:, 1]/denom, sums[:, 2:]/denom[:, None]

    def fuse(self, image, estimate, stamp):
        if len(self.probes) < 32:
            return estimate
        if self.history and not 0 < stamp-self.history[0][0] <= .22:
            self.history.clear()
        current = np.array(image, dtype='f')
        current[~self.valid] = 0
        samples = current.reshape(-1, 3)[self.probes]
        color = estimate.astype('f')
        weight = np.ones(len(color), dtype='f')
        total = color.copy()
        still = False
        # The nearest frame also supports mild stabilization. Older views
        # can ONLY contribute real, previously uncovered background.
        for age in (0, 2, 5):
            if age >= len(self.history):
                break
            time, old, previous = self.history[age]
            if stamp-time > .32:
                break
            dx, dy, error, zero = self._motion(old, samples)
            if age == 0 and error > 20:
                self.history.clear()
                break
            if error > 15 or (age and dx == dy == 0):
                continue
            still = not age and zero < .70 and dx == dy == 0
            if dx or dy:
                before = np.roll(old, (-dy, -dx), axis=(0, 1))
                valid = np.roll(self.valid, (-dy, -dx), axis=(0, 1))
                if dx:
                    valid[:, slice(-dx, None) if dx > 0 else slice(None, -dx)] = False
                if dy:
                    valid[slice(-dy, None) if dy > 0 else slice(None, -dy)] = False
            else:
                before, valid = old, self.valid
            revealed = valid[self.selected]
            if age and not revealed.any():
                continue
            count, dist, bias = self._statistics(current, before, valid & self.valid)
            evidence = np.clip((count-10)/32, 0, 1)
            if age:
                value = before[self.selected]
            elif dx or dy:
                prior = old.copy()
                prior[self.selected] = previous
                y, x = self.selected
                y, x = y+dy, x+dx
                evidence *= (x >= 0) & (x < self.w) & (y >= 0) & (y < self.h)
                value = prior[y.clip(0, self.h-1), x.clip(0, self.w-1)]
            else:
                value = previous
            if not still:
                value = value + bias.clip(-9, 9)
            residual = np.abs(value-color).mean(axis=1)
            if still:
                temporal = np.where((dist < .8) & (residual < 6), 200.,
                                    2/(1+(dist/2.5)**2)/(1+(residual/8)**2))
            elif not age:
                temporal = 1.45/(1+(dist/5.5)**2)/(1+(residual/20)**2)
            else:
                temporal = 0.
            real = 4/(1+(dist/6.5)**2)/(1+(residual/52)**2)
            confidence = evidence * np.where(revealed, real, temporal)
            total += value*confidence[:, None]
            weight += confidence
            if not age and zero < 1:
                break
        result = np.rint(total/weight[:, None]).clip(0, 255).astype('u1')
        # Only a still shot can retain a sub-threshold change. Motion history
        # starts afresh from each frame's unblended spatial estimate.
        self.history.appendleft((stamp, current.astype('u1'), result if still else estimate))
        return result
