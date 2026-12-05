"""Writes the Marina Bay centre line (tools/marina_bay/track_centerline.json),
the input of tools/marina_bay/build_marina_bay.gd.

Source: circuits/sg-2008.geojson of https://github.com/bacinger/f1-circuits
(MIT, see scenes/world/marina_bay/f1-circuits-LICENSE.md), the 2023 layout, 4.94 km.

The curve is in metres: x = east, z = south (Godot -Z = north), points in the
race direction (anticlockwise), the first point on the start/finish line.

The source line turns some street corners at a single vertex. Where the
radius is below MIN_RADIUS the line is relaxed until it is not; then every
vertex is spread over a few metres, and points are placed at even
spacing (the builder gives them Catmull-Rom handles; even spacing keeps the
curvature smooth). Heights come from PROFILE: invented hills (the real
circuit is flat) for crests, dips and a hump on the bridge over the bay.

usage: python -I tools/marina_bay/make_track_curve.py sg-2008.geojson tools/marina_bay/track_centerline.json
"""
import json
import math
import sys

MIN_RADIUS = 12.0  # m, measured over 3 m either side
SPACING = 5.0  # m between control points
# Distance along the lap (m) -> road height (m). The start straight is flat.
PROFILE = [
    (0, 0), (240, 0), (470, 0.5),
    (790, 10),  # blind crest just before the turn 5 braking zone
    (1000, 7.5), (1280, 1),  # downhill along the Raffles straight
    (1460, 2), (1660, 7), (1885, 2),  # drop into the hairpin
    (2000, 7), (2165, 15.5),  # climb to the top of the lap
    (2470, 2),  # long downhill straight into the twisty section
    (2560, 2), (2700, 5.5), (2850, 1.2), (3030, 1.2),
    (3240, 13),  # hump of the bridge over the bay
    (3450, 3), (3700, 2.5), (4150, 0.5), (4320, 0.5),
    (4450, 5), (4630, 0.3), (4700, 0), (4920.7, 0),
]

src, scene_path = sys.argv[1], sys.argv[2]
coords = json.load(open(src))["features"][0]["geometry"]["coordinates"][:-1]
coords = [coords[0]] + coords[:0:-1]  # the file runs clockwise
lat0 = sum(p[1] for p in coords) / len(coords)
lon0 = sum(p[0] for p in coords) / len(coords)
k = math.pi / 180 * 6371008.8
raw = [((lon - lon0) * math.cos(math.radians(lat0)) * k, -(lat - lat0) * k) for lon, lat in coords]
raw = [(x - raw[0][0], z - raw[0][1]) for x, z in raw]


def resample(poly, step):
    out, carry = [], 0.0
    for i in range(len(poly)):
        a, b = poly[i], poly[(i + 1) % len(poly)]
        seg = math.dist(a, b)
        t = carry
        while t < seg:
            out.append((a[0] + (b[0] - a[0]) * t / seg, a[1] + (b[1] - a[1]) * t / seg))
            t += step
        carry = t - seg
    return out


def radius(a, b, c):
    cross = abs((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]))
    return math.dist(a, b) * math.dist(b, c) * math.dist(c, a) / (2 * cross) if cross > 1e-12 else 1e9


def relax(poly, indices):
    new = list(poly)
    for i in indices:
        a, c = poly[i - 1], poly[(i + 1) % len(poly)]
        new[i] = (0.5 * poly[i][0] + 0.25 * (a[0] + c[0]), 0.5 * poly[i][1] + 0.25 * (a[1] + c[1]))
    return new


def seg_distance(p, a, b):
    abx, abz = b[0] - a[0], b[1] - a[1]
    t = max(0.0, min(1.0, ((p[0] - a[0]) * abx + (p[1] - a[1]) * abz) / (abx * abx + abz * abz)))
    return math.dist(p, (a[0] + abx * t, a[1] + abz * t))


dense = resample(raw, 1.0)
n = len(dense)
while True:
    tight = [i for i in range(n) if radius(dense[i - 3], dense[i], dense[(i + 3) % n]) < MIN_RADIUS]
    if not tight:
        break
    dense = relax(dense, {j % n for i in tight for j in range(i - 6, i + 7)})
for _ in range(10):
    dense = relax(dense, range(n))

total = sum(math.dist(dense[i], dense[(i + 1) % n]) for i in range(n))
pts = resample(dense, total / round(total / SPACING))
m = len(pts)
moved = max(min(seg_distance(p, raw[j], raw[(j + 1) % len(raw)]) for j in range(len(raw))) for p in dense)
print("%d points, %.1f m (source %.1f m), at most %.1f m from the source line" % (
    m, total, sum(math.dist(raw[i], raw[(i + 1) % len(raw)]) for i in range(len(raw))), moved))



def pchip(xs, ys, x):
    """Monotone cubic through (xs, ys): no overshoot past the profile's peaks."""
    h = [xs[k + 1] - xs[k] for k in range(len(xs) - 1)]
    delta = [(ys[k + 1] - ys[k]) / h[k] for k in range(len(h))]
    m = [0.0] * len(xs)
    for k in range(1, len(xs) - 1):
        if delta[k - 1] * delta[k] > 0:
            w1, w2 = 2 * h[k] + h[k - 1], h[k] + 2 * h[k - 1]
            m[k] = (w1 + w2) / (w1 / delta[k - 1] + w2 / delta[k])
    k = max(0, min(len(xs) - 2, next((j for j in range(len(xs)) if xs[j] >= x), len(xs)) - 1))
    t = (x - xs[k]) / h[k]
    h00, h10, h01, h11 = 2 * t**3 - 3 * t**2 + 1, t**3 - 2 * t**2 + t, -2 * t**3 + 3 * t**2, t**3 - t**2
    return h00 * ys[k] + h10 * h[k] * m[k] + h01 * ys[k + 1] + h11 * h[k] * m[k + 1]


d, out = 0.0, []
for i in range(m):
    y = pchip([p[0] for p in PROFILE], [p[1] for p in PROFILE], d)
    out.append([round(pts[i][0], 3), round(y, 3), round(pts[i][1], 3)])
    d += math.dist(pts[i], pts[(i + 1) % m])
json.dump({"source": "f1-circuits sg-2008 (MIT), 2023 layout", "closed": True,
           "points": out}, open(scene_path, "w"), separators=(",", ":"))
