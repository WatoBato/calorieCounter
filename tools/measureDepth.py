#!/usr/bin/env python3
"""Measure a plate and its food from one overhead photo and its raw depth map.

Reports only what a person with a ruler or a phone depth sensor could:
plate width, food footprint, food height and food volume. Reads no labels.

    python3 measureDepth.py rgb.png depth_raw.png
"""
import json
import sys

import numpy as np
from PIL import Image

# Intel RealSense D435 colour camera at 640x480, square pixels. Checked against
# a US Letter sheet (21.59 cm) in the photos: 618 px.
focalPx = 617.0
# Everything nearer than this is on the scale, not the table (40.8 cm) or the
# bare scale top (37.4 cm).
supportCm = 37.0
nearestCm = 20.0
# Height of an average plate's flat base, used when food hides the whole base.
restCm = 36.0


def readDepthCm(path):
    raw = np.asarray(Image.open(path)).astype(np.float32)
    seen = raw[raw > 0]
    if seen.size == 0:
        return raw
    # Most files use 0.1 mm units; a few early ones use 1 mm.
    return raw / (10.0 if np.median(seen) < 1000 else 100.0)


def boxCount(mask, r):
    """Count of set pixels in the (2r+1) square round each pixel."""
    p = np.pad(mask.astype(np.int32), ((r + 1, r), (r + 1, r)))
    s = p.cumsum(0).cumsum(1)
    k = 2 * r + 1
    return s[k:, k:] - s[:-k, k:] - s[k:, :-k] + s[:-k, :-k]


def dilate(mask, r):
    return boxCount(mask, r) > 0


def erode(mask, r):
    return ~dilate(~mask, r)


def flood(mask, seed):
    """Part of mask joined to seed."""
    out = seed & mask
    count = -1
    while out.sum() != count:
        count = out.sum()
        for axis in (0, 1):
            for flip in (False, True):
                m = np.flip(mask, axis) if flip else mask
                o = np.flip(out, axis) if flip else out
                # Carry the seed along each unbroken run in one sweep.
                idx = np.arange(m.shape[axis]).reshape((-1, 1) if axis == 0 else (1, -1))
                lastGap = np.maximum.accumulate(np.where(m, -1, idx), axis)
                lastSeed = np.maximum.accumulate(np.where(o, idx, -1), axis)
                o = m & (lastSeed > lastGap)
                out = out | (np.flip(o, axis) if flip else o)
    return out


def fillHoles(mask):
    edge = np.zeros_like(mask)
    edge[0], edge[-1], edge[:, 0], edge[:, -1] = True, True, True, True
    return ~flood(~mask, edge & ~mask)


def fillGaps(values, known):
    """Fill unknown pixels from their nearest known neighbours."""
    v = np.where(known, values, 0).astype(np.float64)
    w = known.astype(np.float64)
    for r in (1, 2, 4, 8, 16, 32):
        if w.all():
            break
        k = 2 * r + 1
        def box(a):
            s = np.pad(a, ((r + 1, r), (r + 1, r))).cumsum(0).cumsum(1)
            return s[k:, k:] - s[:-k, k:] - s[k:, :-k] + s[:-k, :-k]
        bw = box(w)
        near = np.where(bw > 0.5, box(v) / np.maximum(bw, 1), 0)
        new = (w == 0) & (bw > 0.5)
        v, w = np.where(new, near, v), np.where(new, 1, w)
    return v


def findPlate(z):
    raised = (z > nearestCm) & (z < supportCm)
    raised = erode(dilate(raised, 2), 4)
    centre = np.zeros_like(raised)
    centre[140:340, 260:470] = True
    plate = flood(raised, centre)
    plate = fillHoles(dilate(plate, 2))
    # Close bites that glare takes out of the rim.
    return fillHoles(erode(dilate(np.pad(plate, 20), 12), 12)[20:-20, 20:-20])


def plateWidthCm(plate, z):
    """Narrowest width across the plate, skipping directions cut by the photo edge."""
    rim = plate & ~erode(plate, 12) & (z > nearestCm) & (z < supportCm)
    if rim.sum() < 200:
        return None, False
    rimCm = float(np.median(z[rim]))
    ys, xs = np.nonzero(plate & ~erode(plate, 1))
    h, w = plate.shape
    onEdge = (xs < 3) | (xs > w - 4) | (ys < 3) | (ys > h - 4)
    best, cut = None, False
    for deg in range(0, 180, 3):
        t = np.radians(deg)
        s = xs * np.cos(t) + ys * np.sin(t)
        lo, hi = np.percentile(s, [0.3, 99.7])
        if onEdge[(s <= lo) | (s >= hi)].any():
            continue
        if best is None or hi - lo < best:
            best = hi - lo
    if best is None:
        best, cut = min(np.ptp(xs), np.ptp(ys)), True
    return float((best + 1) * rimCm / focalPx), cut


def dropStrays(food, odd, rho, minPx=150):
    """Drop specks, and bare rim that only looks raised."""
    out = np.zeros_like(food)
    left = food.copy()
    while left.any():
        seed = np.zeros_like(food)
        seed.flat[left.argmax()] = True
        part = flood(left, seed)
        left &= ~part
        far = rho[part].mean()
        thin = not erode(part, 6).any()
        bareRim = odd[part].mean() < 0.25 and (far > 0.65 or (thin and far > 0.45))
        if part.sum() >= minPx and not bareRim:
            out |= part
    return out


def chroma(rgb):
    s = rgb.sum(-1, keepdims=True) + 30
    return rgb / s


def measure(rgb, z):
    known = (z > nearestCm) & (z < 60)
    out = dict(plateCm=None, plateCut=False, footprintCm2=None, typicalHeightCm=None,
               maxHeightCm=None, volumeMl=None, quality="poor", problems=[])
    plate = findPlate(z)
    if plate.sum() < 8000:
        out["problems"].append("no plate found")
        return out
    out["plateCm"], out["plateCut"] = plateWidthCm(plate, z)

    yy, xx = np.mgrid[:z.shape[0], :z.shape[1]]
    ys, xs = np.nonzero(plate)
    cy, cx = (ys.min() + ys.max()) / 2, (xs.min() + xs.max()) / 2
    reach = np.sqrt(plate.sum() / np.pi)
    rho = np.hypot(yy - cy, xx - cx) / reach

    inside = erode(plate, 5)
    good = inside & known & (z < supportCm + 1)
    holes = 1 - good[inside].mean()

    # Plate colour: the commonest shade in the outer band.
    band = good & ~erode(plate, 22)
    col = chroma(rgb)
    lum = rgb.mean(-1)
    plateCol = np.median(col[band], 0)
    plateLum = np.median(lum[band])
    colourGap = np.abs(col - plateCol).sum(-1)
    odd = (colourGap > 0.075) | (lum < 0.45 * plateLum)

    # Bare plate surface: a smooth bowl fitted to plate-coloured pixels,
    # shedding pixels that stand above it. A weak pull keeps it near a
    # normal plate where food hides the base.
    def basis(r):
        return np.stack([np.ones_like(r), r ** 4, r ** 8], -1)
    tilt = np.stack([(xx - cx) / reach, (yy - cy) / reach], -1)
    full = np.concatenate([basis(rho), tilt], -1)
    pick = good & ~dilate(odd, 3)
    deep = np.percentile(z[good & (rho < 0.6)], 90) if (good & (rho < 0.6)).any() else restCm
    prior = np.array([max(restCm, min(deep, supportCm)), -0.6, -0.4, 0, 0])
    pull = np.diag([400.0, 100.0, 100.0, 2000.0, 2000.0])
    coef = prior
    for step in range(6):
        use = pick & (np.abs(z - full @ coef) < (1.5 if step == 0 else 0.4))
        a, b = full[use][::7], z[use][::7]
        coef = np.linalg.solve(a.T @ a + pull, a.T @ b + pull @ prior)
    base = full @ coef
    visible = float((pick & (np.abs(z - base) < 0.4)).sum() / max(good.sum(), 1))

    filled = fillGaps(z, known & plate)
    height = base - filled
    food = inside & ((height > 0.6) | (odd & (height > 0.15)))
    # The rim rises on its own: there, ask for colour or clear height.
    food &= (rho < 0.85) | odd | (height > 1.2)
    food = dropStrays(dilate(erode(food, 1), 1), odd, rho)
    if food.sum() < 150:
        out["problems"].append("no food found")
        return out
    pixelCm2 = (filled / focalPx) ** 2
    high = np.clip(height, 0, None)[food]
    out["footprintCm2"] = float(pixelCm2[food].sum())
    out["typicalHeightCm"] = float(np.median(high))
    out["maxHeightCm"] = float(np.percentile(high, 99))
    out["volumeMl"] = float((np.clip(height, 0, None) * pixelCm2)[food].sum())

    depthLoss = float((~known)[food].mean())
    if holes > 0.2 or depthLoss > 0.25:
        out["problems"].append("depth map has large holes")
    if out["plateCut"]:
        out["problems"].append("plate runs off the photo")
    if visible < 0.08:
        out["problems"].append("little bare plate to measure from")
    out["quality"] = "ok" if not out["problems"] else "poor"
    return out


def nearest(value, step):
    text = f"{round(value / step) * step:.1f}"
    return text[:-2] if text.endswith(".0") else text


def describe(m):
    """Short text for the `dimensions` field. Poor depth gives plate width only."""
    if m["plateCm"] is None or m["plateCut"]:
        return ""
    text = f"Plate is {nearest(m['plateCm'], 1)} cm wide."
    if m["quality"] != "ok":
        return text
    typical = max(m["typicalHeightCm"], 0.5)
    top = max(m["maxHeightCm"], typical)
    area = max(m["footprintCm2"], 5)
    volume = m["volumeMl"]
    return (f"{text} Food covers about {nearest(area, 5)} cm2, is mostly "
            f"{nearest(typical, 0.5)} cm high and {nearest(top, 0.5)} cm at the highest point, "
            f"about {nearest(volume, 10 if volume >= 50 else 5)} ml in all.")


if __name__ == "__main__":
    rgb = np.asarray(Image.open(sys.argv[1]).convert("RGB")).astype(np.float32)
    r = measure(rgb, readDepthCm(sys.argv[2]))
    r["dimensions"] = describe(r)
    print(json.dumps(r))
