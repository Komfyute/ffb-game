"""Writes the Marina Bay centre line into the Curve3D of a track scene.

Source: circuits/sg-2008.geojson of https://github.com/bacinger/f1-circuits
(MIT, see scenes/track/f1-circuits-LICENSE.md), the 2023 layout, 4.94 km.

The curve is in metres: x = east, z = south (Godot -Z = north), points in the
race direction (anticlockwise), the first point on the start/finish line.

The source line turns some street corners at a single vertex. Where the
radius is below MIN_RADIUS the line is relaxed until it is not; then every
vertex is spread over a few metres, and control points are placed at even
spacing with Catmull-Rom handles (even spacing keeps the curvature smooth).

usage: python tools/make_track_curve.py sg-2008.geojson scenes/track/marina_bay.tscn
"""
import json
import math
import re
import sys

MIN_RADIUS = 12.0  # m, measured over 3 m either side
SPACING = 5.0  # m between control points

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

flat = []
for i in range(m):
    hx, hz = (pts[(i + 1) % m][0] - pts[i - 1][0]) / 6.0, (pts[(i + 1) % m][1] - pts[i - 1][1]) / 6.0
    flat += [-hx, 0, -hz, hx, 0, hz, pts[i][0], 0, pts[i][1]]
points = "PackedVector3Array(%s)" % ", ".join("0" if v == 0 else "%.3f" % v for v in flat)
tilts = "PackedFloat32Array(%s)" % ", ".join("0" for _ in range(m))

scene = open(scene_path, encoding="utf-8").read()
scene = re.sub(r'"points": PackedVector3Array\(.*?\)', lambda _: '"points": ' + points, scene, count=1)
scene = re.sub(r'"tilts": PackedFloat32Array\(.*?\)', lambda _: '"tilts": ' + tilts, scene, count=1)
scene = re.sub(r"point_count = \d+", "point_count = %d" % m, scene, count=1)
open(scene_path, "w", encoding="utf-8", newline="\n").write(scene)
