"""Gives the Marina Bay track its hills and builds the scenery around it.

1. Heights: rewrites the y of every Curve3D point of the track scene from the
   PROFILE below (distance along the lap -> height in metres, joined with a
   monotone cubic so crests and dips are smooth and nothing overshoots).
2. Scenery: writes scenes/track/marina_bay_scenery.tscn from scratch, out of
   primitive meshes only: ground, the bay, kerbs on the inside of corners,
   fence posts, light poles, buildings, trees, grandstands, the pit building,
   the start gantry, footbridges, braking boards and two landmarks.

Anything placed beside the track keeps clear of every part of the centre
line, not only the stretch it belongs to. Run it again after changing the
profile or the curve (make_track_curve.py writes a flat curve, so run this
after it); the random layout is seeded, so it comes out the same.

usage: python tools/make_track_scenery.py scenes/track/marina_bay.tscn scenes/track/marina_bay_scenery.tscn
"""
import math
import random
import re
import sys

import numpy as np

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
HALF_WIDTH = 6.0  # road half width; guardrail outer face at 6.4
GROUND_Y = -0.45
WATER_Y = -0.33
SEED = 7

track_path, scenery_path = sys.argv[1], sys.argv[2]
rng = random.Random(SEED)


# ---------------------------------------------------------------- the curve
scene = open(track_path, encoding="utf-8").read()
raw = [float(v) for v in re.search(r'"points": PackedVector3Array\((.*?)\)', scene).group(1).split(",")]
XZ = np.array(raw).reshape(-1, 9)[:, [6, 8]]
n = len(XZ)
seg = np.linalg.norm(np.roll(XZ, -1, axis=0) - XZ, axis=1)
D = np.r_[0.0, np.cumsum(seg)[:-1]]  # distance of each point
LAP = float(np.sum(seg))


def pchip(xs, ys, x):
    xs, ys = np.asarray(xs, float), np.asarray(ys, float)
    h = np.diff(xs)
    delta = np.diff(ys) / h
    m = np.zeros_like(ys)
    for k in range(1, len(xs) - 1):
        if delta[k - 1] * delta[k] > 0:
            w1, w2 = 2 * h[k] + h[k - 1], h[k] + 2 * h[k - 1]
            m[k] = (w1 + w2) / (w1 / delta[k - 1] + w2 / delta[k])
    k = np.clip(np.searchsorted(xs, x) - 1, 0, len(xs) - 2)
    t = (x - xs[k]) / h[k]
    h00, h10, h01, h11 = 2 * t**3 - 3 * t**2 + 1, t**3 - 2 * t**2 + t, -2 * t**3 + 3 * t**2, t**3 - t**2
    return h00 * ys[k] + h10 * h[k] * m[k] + h01 * ys[k + 1] + h11 * h[k] * m[k + 1]


Y = pchip([p[0] for p in PROFILE], [p[1] for p in PROFILE], D)
P = np.column_stack([XZ[:, 0], Y, XZ[:, 1]])
H = (np.roll(P, -1, axis=0) - np.roll(P, 1, axis=0)) / 6.0  # Catmull-Rom handles
flat = []
for i in range(n):
    flat += [*(-H[i]), *H[i], *P[i]]
points = "PackedVector3Array(%s)" % ", ".join("0" if v == 0 else "%.3f" % v for v in flat)
scene = re.sub(r'"points": PackedVector3Array\(.*?\)', lambda _: '"points": ' + points, scene, count=1)
open(track_path, "w", encoding="utf-8", newline="\n").write(scene)

grade = np.diff(np.r_[Y, Y[0]]) / seg
curv = np.gradient(np.gradient(Y, D), D)
print("heights %.1f..%.1f m, steepest %.1f%% up %.1f%% down, tightest crest %.0f m, dip %.0f m" % (
    Y.min(), Y.max(), 100 * grade.max(), -100 * grade.min(),
    1 / max(-curv.min(), 1e-9), 1 / max(curv.max(), 1e-9)))


def frame(d):
    """Position, forward and right (both flat, unit) at distance d."""
    d = d % LAP
    i = int(np.searchsorted(D, d, side="right") - 1)
    j = (i + 1) % n
    t = (d - D[i]) / seg[i]
    pos = P[i] * (1 - t) + P[j] * t
    fwd = np.array([XZ[j, 0] - XZ[i, 0], 0.0, XZ[j, 1] - XZ[i, 1]])
    fwd /= np.linalg.norm(fwd)
    return pos, fwd, np.array([-fwd[2], 0.0, fwd[0]])


def clearance(x, z):
    """Distance from (x, z) to the nearest centre-line point."""
    return float(np.min(np.hypot(XZ[:, 0] - x, XZ[:, 1] - z)))


def clear_box(cx, cz, yaw, sx, sz, margin):
    """True when a flat box (centre, yaw, size) keeps margin from the road."""
    c, s = math.cos(yaw), math.sin(yaw)
    for u in (-0.5, 0, 0.5):
        for v in (-0.5, 0, 0.5):
            x = cx + c * u * sx + s * v * sz
            z = cz - s * u * sx + c * v * sz
            if clearance(x, z) < margin + HALF_WIDTH:
                return False
    return True


def yaw_of(fwd):
    """Yaw that turns local -Z onto fwd (local X then points right)."""
    return math.atan2(-fwd[0], -fwd[2])


def yaw_along(fwd):
    """Yaw that turns local X onto fwd, for boxes laid along the road."""
    return math.atan2(-fwd[2], fwd[0])


# Signed radius (+ right-hand turn) over +-3 points.
RAD = np.zeros(n)
for i in range(n):
    a, b, c = XZ[i - 3], XZ[i], XZ[(i + 3) % n]
    cross = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    r = np.linalg.norm(a - b) * np.linalg.norm(b - c) * np.linalg.norm(c - a) / (2 * abs(cross) + 1e-9)
    # z points south, so a positive cross product in (x, z) is a right turn.
    RAD[i] = math.copysign(min(r, 1e4), cross)


# ------------------------------------------------------------ tscn writing
subs, nodes = [], []


def fmt(v):
    return "0" if abs(v) < 5e-5 else ("%.4f" % v).rstrip("0").rstrip(".")


def vec3(v):
    return "Vector3(%s)" % ", ".join(fmt(x) for x in v)


def xform(basis_cols, origin):
    """A .tscn Transform3D lists the basis by rows."""
    (ax, ay, az), (bx, by, bz), (cx, cy, cz) = basis_cols
    return "Transform3D(%s)" % ", ".join(fmt(v) for v in (ax, bx, cx, ay, by, cy, az, bz, cz, *origin))


def yaw_basis(yaw, sx=1.0, sy=1.0, sz=1.0):
    c, s = math.cos(yaw), math.sin(yaw)
    return ((c * sx, 0, -s * sx), (0, sy, 0), (s * sz, 0, c * sz))


def sub(kind, sid, **props):
    lines = ['[sub_resource type="%s" id="%s"]' % (kind, sid)]
    lines += ["%s = %s" % (k, v) for k, v in props.items()]
    subs.append("\n".join(lines))
    return 'SubResource("%s")' % sid


def node(name, kind, parent=".", **props):
    head = '[node name="%s" type="%s"' % (name, kind)
    head += "]" if parent is None else ' parent="%s"]' % parent
    nodes.append("\n".join([head] + ["%s = %s" % (k, v) for k, v in props.items()]))


def color(r, g, b, a=1.0):
    return "Color(%s, %s, %s, %s)" % (fmt(r), fmt(g), fmt(b), fmt(a))


def material(sid, rgb, **extra):
    return sub("StandardMaterial3D", sid, albedo_color=color(*rgb), **extra)


def multimesh(name, mesh, items, colors=False, shadow=True, parent="."):
    """items: (basis_cols, origin[, rgb]) per instance."""
    buf = []
    for it in items:
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = it[0]
        o = it[1]
        buf += [ax, bx, cx, o[0], ay, by, cy, o[1], az, bz, cz, o[2]]  # rows of the basis
        if colors:
            buf += [*it[2], 1.0]
    mm = sub("MultiMesh", "mm_" + name.lower(), transform_format="1",
             use_colors="true" if colors else "false", instance_count=str(len(items)), mesh=mesh,
             buffer="PackedFloat32Array(%s)" % ", ".join(fmt(v) for v in buf))
    props = {"multimesh": mm}
    if not shadow:
        props["cast_shadow"] = "0"
    node(name, "MultiMeshInstance3D", parent, **props)
    print("%-12s %5d" % (name, len(items)))


def box_node(name, parent, center, yaw, size, mat):
    node(name, "MeshInstance3D", parent, transform=xform(yaw_basis(yaw, *size), center),
         mesh=UNIT_BOX, material_override=mat)


# ---------------------------------------------------------------- resources
noise = sub("FastNoiseLite", "noise", frequency="0.05", fractal_octaves="4")
noise_tex = sub("NoiseTexture2D", "noise_tex", width="256", height="256", seamless="true", noise=noise)
ripple_tex = sub("NoiseTexture2D", "ripple_tex", width="256", height="256", seamless="true",
                 as_normal_map="true", bump_strength="4.0", noise=noise)
UNIT_BOX = sub("BoxMesh", "unit_box")
cyl = sub("CylinderMesh", "cylinder", top_radius="0.5", bottom_radius="0.5", height="1.0", radial_segments="10", rings="1")
sphere = sub("SphereMesh", "sphere", radius="0.5", height="1.0", radial_segments="10", rings="6")

floors = sub("Gradient", "floors_gradient", interpolation_mode="1",
             offsets="PackedFloat32Array(0, 0.55)",
             colors="PackedColorArray(0.5, 0.57, 0.64, 1, 1, 1, 1, 1)")
floors_tex = sub("GradientTexture2D", "floors_tex", gradient=floors, width="4", height="32",
                 fill_from="Vector2(0, 0)", fill_to="Vector2(0, 1)")
kerb_grad = sub("Gradient", "kerb_gradient", interpolation_mode="1",
                offsets="PackedFloat32Array(0, 0.5)",
                colors="PackedColorArray(0.78, 0.08, 0.06, 1, 0.95, 0.95, 0.93, 1)")
kerb_tex = sub("GradientTexture2D", "kerb_tex", gradient=kerb_grad, width="32", height="4")

m_ground = material("m_ground", (0.36, 0.40, 0.33), albedo_texture=noise_tex, uv1_triplanar="true",
                    uv1_world_triplanar="true", uv1_scale="Vector3(0.05, 0.05, 0.05)", roughness="1.0")
m_water = material("m_water", (0.10, 0.24, 0.32), metallic="0.35", roughness="0.06", normal_enabled="true",
                   normal_texture=ripple_tex, normal_scale="0.35", uv1_triplanar="true",
                   uv1_world_triplanar="true", uv1_scale="Vector3(0.04, 0.04, 0.04)")
m_building = material("m_building", (1, 1, 1), vertex_color_use_as_albedo="true", albedo_texture=floors_tex,
                      uv1_triplanar="true", uv1_world_triplanar="true",
                      uv1_scale="Vector3(0.28, 0.28, 0.28)", roughness="0.6", texture_filter="1")
m_kerb = material("m_kerb", (1, 1, 1), albedo_texture=kerb_tex, roughness="0.7", texture_filter="2")
m_metal = material("m_metal", (0.42, 0.44, 0.46), metallic="0.6", roughness="0.45")
m_dark = material("m_dark", (0.07, 0.07, 0.08))
m_white = material("m_white", (0.92, 0.92, 0.9))
m_lamp = material("m_lamp", (1, 0.97, 0.9), emission_enabled="true", emission=color(1, 0.95, 0.85), emission_energy_multiplier="1.5")
m_red = material("m_red", (0.9, 0.05, 0.03), emission_enabled="true", emission=color(1, 0.05, 0.02), emission_energy_multiplier="3.0")
m_trunk = material("m_trunk", (0.30, 0.22, 0.16))
m_tint = material("m_tint", (1, 1, 1), vertex_color_use_as_albedo="true", roughness="0.8")
m_concrete = material("m_concrete", (0.70, 0.70, 0.68), roughness="0.9")
m_seats = [material("m_seats_%d" % k, c) for k, c in enumerate([(0.12, 0.30, 0.75), (0.80, 0.12, 0.10), (0.95, 0.70, 0.10)])]
m_glass = material("m_glass", (0.45, 0.58, 0.66), metallic="0.5", roughness="0.15")

box_mesh = lambda sid, mat: sub("BoxMesh", sid, material=mat)  # noqa: E731
post_mesh = box_mesh("post_box", m_metal)
cyl_metal = sub("CylinderMesh", "pole_cyl", top_radius="0.5", bottom_radius="0.5", height="1.0",
                radial_segments="8", rings="1", material=m_metal)
lamp_mesh = box_mesh("lamp_box", m_lamp)
trunk_mesh = sub("CylinderMesh", "trunk_cyl", top_radius="0.5", bottom_radius="0.5", height="1.0",
                 radial_segments="6", rings="1", material=m_trunk)
crown_mesh = sub("SphereMesh", "crown_sphere", radius="0.5", height="1.0", radial_segments="10", rings="5", material=m_tint)
building_mesh = box_mesh("building_box", m_building)
board_mesh = box_mesh("board_box", m_white)
bar_mesh = box_mesh("bar_box", m_dark)

node("MarinaBayScenery", "Node3D", None)

# ------------------------------------------------------------------ ground
cx, cz = (XZ[:, 0].min() + XZ[:, 0].max()) / 2, (XZ[:, 1].min() + XZ[:, 1].max()) / 2
node("Ground", "MeshInstance3D", transform=xform(((1, 0, 0), (0, 1, 0), (0, 0, 1)), (cx, GROUND_Y, cz)),
     mesh=sub("PlaneMesh", "ground_plane", size="Vector2(6000, 5000)"), material_override=m_ground,
     gi_mode="0")  # keeps the baked VoxelGI data small

# ------------------------------------------------------------------- water
# The bay: east of the bridge straight and south of the Bayfront straight,
# passing under the bridge (3060..3420 m), kept 14 m off the rest of the road.
BAY = [(-1190, -470), (-1190, -170), (-1040, -150), (-900, -265), (-300, -330),
       (-20, -390), (-60, -900), (-1150, -900)]  # (x, north)


def inside(poly, x, y):
    hit = False
    for (x1, y1), (x2, y2) in zip(poly, poly[1:] + poly[:1]):
        if (y1 > y) != (y2 > y) and x < x1 + (y - y1) * (x2 - x1) / (y2 - y1):
            hit = not hit
    return hit


bridge = (D > 3060) & (D < 3420)
step = 5.0
gx = np.arange(-1250, 40, step)
gy = np.arange(-950, -100, step)
mask = np.zeros((len(gy), len(gx)))
for r, y in enumerate(gy):
    for c, x in enumerate(gx):
        if inside(BAY, x, y):
            dist = np.hypot(XZ[:, 0] - x, XZ[:, 1] + y)
            dist[bridge] = 1e9
            mask[r, c] = 1.0 if dist.min() > 14 else 0.0
import matplotlib  # noqa: E402

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

contours = plt.contour(gx, gy, mask, levels=[0.5]).allsegs[0]
water = [c for c in contours if len(c) > 20]
for k, c in enumerate(sorted(water, key=len, reverse=True)):
    pts = c[::2]
    poly = "PackedVector2Array(%s)" % ", ".join("%s, %s" % (fmt(x), fmt(y)) for x, y in pts)
    # Local x = east, local y = north, local z = up: lies flat on the ground.
    node("Water%d" % k, "CSGPolygon3D", transform=xform(((1, 0, 0), (0, 0, -1), (0, 1, 0)), (0, WATER_Y, 0)),
         cast_shadow="0", gi_mode="0", polygon=poly, depth="0.05", material=m_water)


def on_water(x, z, margin=0.0):
    return inside(BAY, x, -z) and clearance(x, z) > 14 - margin


# ------------------------------------------------------------------- kerbs
# Inside of every corner tighter than 80 m, a little before and after it.
tight = np.abs(RAD) < 80
runs, i = [], 0
while i < n:
    if tight[i]:
        j = i
        while j + 1 < n and tight[j + 1] and np.sign(RAD[j + 1]) == np.sign(RAD[i]):
            j += 1
        runs.append((i - 2, j + 2, 1 if RAD[(i + j) // 2] > 0 else -1))
        i = j + 1
    else:
        i += 1
node("Kerbs", "Node3D")
for k, (a, b, side) in enumerate(runs):
    idx = [q % n for q in range(a, b + 1)]
    pts = []
    for q in idx:
        pts += [*(-H[q]), *H[q], *P[q]]
    curve = sub("Curve3D", "kerb_curve_%d" % k, _data='{\n"points": PackedVector3Array(%s),\n"tilts": PackedFloat32Array(%s)\n}' % (
        ", ".join(fmt(v) for v in pts), ", ".join("0" for _ in idx)), point_count=str(len(idx)))
    node("Kerb%02dPath" % k, "Path3D", "Kerbs", curve=curve)
    inner, outer, top = 4.75, 5.98, 0.04
    poly = [(inner, 0), (inner + 0.3, top), (outer, top), (outer, 0)]
    if side < 0:
        poly = [(-x, y) for x, y in reversed(poly)]
    node("Kerb%02d" % k, "CSGPolygon3D", "Kerbs", cast_shadow="0", use_collision="true",
         polygon="PackedVector2Array(%s)" % ", ".join("%s, %s" % (fmt(x), fmt(y)) for x, y in poly),
         mode="2", path_node='NodePath("../Kerb%02dPath")' % k, path_interval_type="0", path_interval="1.0",
         path_simplify_angle="0.1", path_rotation="1", path_local="true", path_continuous_u="true",
         path_u_distance="2.0", material=m_kerb)

# ---------------------------------------------------------- fence and poles
posts, poles, arms, lamps = [], [], [], []
d = 0.0
while d < LAP:
    pos, fwd, right = frame(d)
    for s in (-1, 1):
        x, z = pos[0] + right[0] * s * 6.6, pos[2] + right[2] * s * 6.6
        if clearance(x, z) > 6.5:
            posts.append((yaw_basis(yaw_of(fwd), 0.09, 3.4, 0.09), (x, pos[1] + 2.6, z)))
    d += 5.0
d, s = 20.0, 1
while d < LAP:
    pos, fwd, right = frame(d)
    x, z = pos[0] + right[0] * s * 7.6, pos[2] + right[2] * s * 7.6
    if clearance(x, z) > 7.4:
        top = pos[1] + 10.5
        poles.append((yaw_basis(0, 0.32, top - GROUND_Y, 0.32), (x, (top + GROUND_Y) / 2, z)))
        ax, az = pos[0] + right[0] * s * 5.2, pos[2] + right[2] * s * 5.2
        yaw = yaw_of(right * -s)
        arms.append((yaw_basis(yaw, 0.18, 0.18, 4.8), ((x + ax) / 2, top, (z + az) / 2)))
        lamps.append((yaw_basis(yaw, 0.7, 0.18, 1.1), (ax - right[0] * s * 0.4, top - 0.15, az - right[2] * s * 0.4)))
    d += 38.0
    s = -s
multimesh("FencePosts", post_mesh, posts, shadow=False)
multimesh("LightPoles", cyl_metal, poles)
multimesh("LightArms", post_mesh, arms)
multimesh("Lamps", lamp_mesh, lamps, shadow=False)

# --------------------------------------------------------------- landmarks
taken = []  # (x, z, radius) kept free of buildings and trees


def keep(x, z, r):
    taken.append((x, z, r))


def free(x, z, r):
    return all(math.hypot(x - a, z - b) > r + c for a, b, c in taken)


node("Landmarks", "Node3D")

# Start gantry over the start/finish line.
pos, fwd, right = frame(0.0)
yaw = yaw_of(fwd)
node("StartGantry", "Node3D", "Landmarks")
for s in (-1, 1):
    p = pos + right * s * 7.3
    box_node("Post%s" % ("L" if s < 0 else "R"), "Landmarks/StartGantry", (p[0], (pos[1] + 7.2 + GROUND_Y) / 2, p[2]), yaw, (0.6, 7.2 - GROUND_Y + pos[1], 0.6), m_metal)
box_node("Beam", "Landmarks/StartGantry", (pos[0], pos[1] + 6.9, pos[2]), yaw, (15.2, 0.8, 0.8), m_metal)
box_node("Board", "Landmarks/StartGantry", (pos[0], pos[1] + 6.0, pos[2] + 0), yaw, (4.2, 1.0, 0.3), m_dark)
for k in range(5):
    p = pos + right * (k - 2) * 0.8 - fwd * 0.18
    node("Light%d" % k, "MeshInstance3D", "Landmarks/StartGantry",
         transform=xform(yaw_basis(yaw, 0.45, 0.45, 0.45), (p[0], pos[1] + 6.0, p[2])), mesh=sphere, material_override=m_red)
# Start line and grid slots painted on the road.
box_node("StartLine", "Landmarks/StartGantry", (pos[0], pos[1] + 0.006, pos[2]), yaw, (11.9, 0.012, 0.6), m_white)
for k in range(10):
    p, f, r = frame(LAP - 12.0 - 8.0 * k)
    p = p + r * (2.6 if k % 2 else -2.6)
    box_node("Grid%d" % k, "Landmarks/StartGantry", (p[0], p[1] + 0.006, p[2]), yaw_of(f), (2.4, 0.012, 0.25), m_white)


def grandstand(name, d0, side, length, mat):
    """Five stepped rows and a roof beside the road, pushed out until clear."""
    pos, fwd, right = frame(d0)
    yaw = yaw_along(fwd)
    for push in range(0, 40, 2):
        off = 9.0 + push
        c = pos + right * side * (off + 8)
        if clear_box(c[0], c[2], yaw, length, 17, 2.5):
            break
    else:
        print("no room for", name)
        return
    node(name, "Node3D", "Landmarks")
    base = pos[1]
    for row in range(5):
        c = pos + right * side * (off + 1.6 + 3.2 * row)
        h = 1.4 + 1.5 * row - GROUND_Y + base
        box_node("Row%d" % row, "Landmarks/" + name, (c[0], GROUND_Y + h / 2, c[2]), yaw, (length, h, 3.2), mat if row % 2 else m_concrete)
    c = pos + right * side * (off + 8)
    box_node("Roof", "Landmarks/" + name, (c[0], base + 11.5, c[2]), yaw, (length + 2, 0.4, 18), m_white)
    for k in range(4):
        q = c + right * side * 7.5 + fwd * (k / 3 - 0.5) * (length - 2)
        box_node("Column%d" % k, "Landmarks/" + name, (q[0], (base + 11.5 + GROUND_Y) / 2, q[2]), yaw, (0.5, base + 11.5 - GROUND_Y, 0.5), m_metal)
    keep(c[0], c[2], length / 2 + 6)


def outside(d0):
    i = int(np.searchsorted(D, d0 % LAP)) % n
    lo, hi = max(i - 8, 0), min(i + 8, n)
    return -1 if np.mean(RAD[lo:hi] > 0) > 0.5 else 1


grandstand("MainGrandstand", 60, 1, 150, m_seats[0])
grandstand("Turn1Grandstand", 230, -1, 60, m_seats[1])
grandstand("Turn7Grandstand", 1240, outside(1300), 70, m_seats[2])
grandstand("HairpinGrandstand", 1840, outside(1880), 50, m_seats[1])
grandstand("BayHairpinGrandstand", 2870, outside(2920), 60, m_seats[0])
grandstand("EsplanadeGrandstand", 3440, outside(3480), 60, m_seats[2])
grandstand("ChicaneGrandstand", 4150, outside(4210), 60, m_seats[1])

# Pit building along the start straight, on the inside.
pos, fwd, right = frame(LAP - 60)
yaw = yaw_along(fwd)
c = pos - right * 17.0
node("PitBuilding", "Node3D", "Landmarks")
box_node("Block", "Landmarks/PitBuilding", (c[0], GROUND_Y + 5, c[2]), yaw, (180, 10 - GROUND_Y, 14), m_white)
box_node("Glass", "Landmarks/PitBuilding", (c[0] + right[0] * 7.05, GROUND_Y + 6.5, c[2] + right[2] * 7.05), yaw, (176, 3.2, 0.1), m_glass)
box_node("Roof", "Landmarks/PitBuilding", (c[0], 10.4, c[2]), yaw, (184, 0.8, 18), m_concrete)
keep(c[0], c[2], 100)

# Footbridges across the straights.
for k, d0 in enumerate([1100, 2330, 3880, 4430]):
    pos, fwd, right = frame(d0)
    yaw = yaw_of(fwd)
    name = "Footbridge%d" % k
    node(name, "Node3D", "Landmarks")
    deck = pos[1] + 6.2
    box_node("Deck", "Landmarks/" + name, (pos[0], deck, pos[2]), yaw, (22, 0.7, 3.2), m_concrete)
    for s in (-1, 1):
        q = pos + right * s * 8.8
        box_node("Pier%d" % (s > 0), "Landmarks/" + name, (q[0], (deck + GROUND_Y) / 2, q[2]), yaw, (1.2, deck - GROUND_Y, 2.4), m_concrete)
        rail = pos + fwd * s * 1.55
        box_node("Side%d" % (s > 0), "Landmarks/" + name, (rail[0], deck + 0.75, rail[2]), yaw, (22, 0.8, 0.12), m_seats[k % 3])

# Braking boards (3, 2, 1 bars) before corners that end a straight.
boards, bars = [], []
for i in range(n):
    if abs(RAD[i]) < 60 and abs(RAD[i - 1]) >= 60:
        before = RAD[max(i - 50, 0):i] if i >= 50 else np.r_[RAD[i - 50:], RAD[:i]]
        if np.percentile(np.abs(before), 10) > 300:  # mostly straight for 250 m
            side = -1 if RAD[i] > 0 else 1  # on the outside of the corner
            for k, back in enumerate((150, 100, 50)):
                pos, fwd, right = frame(D[i] - back)
                p = pos + right * side * 6.9
                if clearance(p[0], p[2]) < 6.8:
                    continue
                yaw = yaw_of(fwd)
                boards.append((yaw_basis(yaw, 1.3, 1.0, 0.08), (p[0], pos[1] + 2.1, p[2])))
                for b in range(3 - k):
                    q = p - fwd * 0.05 + right * (b - (2 - k) / 2) * 0.32
                    bars.append((yaw_basis(yaw, 0.16, 0.8, 0.02), (q[0], pos[1] + 2.1, q[2])))
multimesh("BrakeBoards", board_mesh, boards)
multimesh("BrakeBars", bar_mesh, bars, shadow=False)

# Observation wheel near the pit straight, and three towers with a deck
# across the bay.
wx, wz, wr = 160.0, -60.0, 72.0
node("ObservationWheel", "Node3D", "Landmarks", transform=xform(yaw_basis(math.radians(20)), (wx, 0, wz)))
hub = wr + 12
node("Rim", "MeshInstance3D", "Landmarks/ObservationWheel",
     transform=xform(((1, 0, 0), (0, 0, 1), (0, -1, 0)), (0, hub, 0)),
     mesh=sub("TorusMesh", "wheel_rim", inner_radius=fmt(wr - 1.2), outer_radius=fmt(wr), rings="96", ring_segments="6"),
     material_override=m_white)
for k in range(14):
    a = math.pi * k / 14
    c, s = math.cos(a), math.sin(a)
    node("Spoke%d" % k, "MeshInstance3D", "Landmarks/ObservationWheel",
         transform=xform(((c * 2 * wr, s * 2 * wr, 0), (-s * 0.25, c * 0.25, 0), (0, 0, 0.25)), (0, hub, 0)),
         mesh=UNIT_BOX, material_override=m_metal)
for k in range(28):
    a = 2 * math.pi * k / 28
    node("Capsule%d" % k, "MeshInstance3D", "Landmarks/ObservationWheel",
         transform=xform(((4, 0, 0), (0, 2.6, 0), (0, 0, 2.6)), (math.cos(a) * wr, hub + math.sin(a) * wr, 2.2)),
         mesh=sphere, material_override=m_glass)
for s in (-1, 1):
    for f in (-1, 1):
        # From a foot 30 m out along the axle up to the hub.
        up, out_ = hub - GROUND_Y, f * 30.0
        length = math.hypot(up, out_)
        node("Leg%d%d" % (s > 0, f > 0), "MeshInstance3D", "Landmarks/ObservationWheel",
             transform=xform(((1.5, 0, 0), (0, up, -out_), (0, out_ / length * 1.5, up / length * 1.5)),
                             (s * 4, (hub + GROUND_Y) / 2, out_ / 2)),
             mesh=UNIT_BOX, material_override=m_metal)
box_node("Terminal", "Landmarks/ObservationWheel", (0, GROUND_Y + 6, 0), 0, (60, 12, 40), m_glass)
keep(wx, wz, wr + 20)

tx, tz = -560.0, 860.0  # z = -north
node("Towers", "Node3D", "Landmarks", transform=xform(yaw_basis(math.radians(-8)), (tx, 0, tz)))
for k in range(3):
    box_node("Tower%d" % k, "Landmarks/Towers", ((k - 1) * 75, GROUND_Y + 95, 0), 0, (28, 190, 40), m_glass)
box_node("SkyDeck", "Landmarks/Towers", (25, GROUND_Y + 192, 0), 0, (300, 5, 34), m_white)
box_node("Podium", "Landmarks/Towers", (0, GROUND_Y + 8, 45), 0, (220, 16, 50), m_white)
keep(tx, tz, 170)

# ---------------------------------------------------------- city and parks
# Parks: lines of trees along these stretches and a free scatter around them.
PARK_STRETCHES = [(1320, 2150), (2480, 2900), (4560, 4700)]
trunks, crowns = [], []


def tree(x, z, scale):
    trunks.append((yaw_basis(0, 0.35 * scale, 3.2 * scale - GROUND_Y, 0.35 * scale), (x, GROUND_Y + (3.2 * scale - GROUND_Y) / 2 - 0.0, z)))
    g = rng.uniform(0.75, 1.15)
    crowns.append((yaw_basis(rng.uniform(0, 6.3), 6.0 * scale, 5.0 * scale, 6.0 * scale), (x, GROUND_Y + 5.5 * scale, z),
                   (0.20 * g, 0.36 * g, 0.16 * g)))


for a, b in PARK_STRETCHES:
    d = a
    while d < b:
        pos, fwd, right = frame(d)
        for s in (-1, 1):
            off = rng.uniform(11, 16)
            x, z = pos[0] + right[0] * s * off, pos[2] + right[2] * s * off
            if pos[1] < 1.5 and clearance(x, z) > 10.5 and free(x, z, 3) and not on_water(x, z, 6):
                tree(x, z, rng.uniform(0.85, 1.25))
        d += rng.uniform(9, 14)

buildings = []
x0, x1 = XZ[:, 0].min() - 420, XZ[:, 0].max() + 380
z0, z1 = XZ[:, 1].min() - 380, XZ[:, 1].max() + 420
CBD = [(-1350, 700, 260), (-1520, 120, 220), (-320, -520, 200)]  # (x, z, radius) of tall clusters
spacing = 40.0
z = z0
while z < z1:
    x = x0
    while x < x1:
        px, pz = x + rng.uniform(-8, 8), z + rng.uniform(-8, 8)
        near = clearance(px, pz)
        if inside(BAY, px, -pz) or not free(px, pz, 20) or rng.random() < 0.15:
            x += spacing
            continue
        sx, sz = rng.uniform(14, 30), rng.uniform(14, 30)
        k = int(np.argmin(np.hypot(XZ[:, 0] - px, XZ[:, 1] - pz)))
        f = XZ[(k + 1) % n] - XZ[k]
        yaw = math.atan2(-f[0], -f[1]) + (math.pi / 2 if rng.random() < 0.5 else 0)
        park = any(a <= D[k] <= b for a, b in PARK_STRETCHES) and near < 120
        if park:
            if rng.random() < 0.5 and free(px, pz, 4):
                tree(px, pz, rng.uniform(0.9, 1.3))
            x += spacing
            continue
        if not clear_box(px, pz, yaw, sx, sz, 9):
            x += spacing
            continue
        h = rng.lognormvariate(math.log(24), 0.45)
        for cx_, cz_, r in CBD:
            t = 1 - math.hypot(px - cx_, pz - cz_) / r
            if t > 0:
                h = max(h, rng.uniform(60, 190) * t + 30 * (1 - t))
        h = min(h, 230)
        shade = rng.choice([(0.55, 0.65, 0.75), (0.80, 0.80, 0.78), (0.74, 0.66, 0.54), (0.42, 0.47, 0.52),
                            (0.88, 0.85, 0.78), (0.62, 0.55, 0.50), (0.50, 0.62, 0.62)])
        buildings.append((yaw_basis(yaw, sx, h - GROUND_Y, sz), (px, GROUND_Y + (h - GROUND_Y) / 2, pz), shade))
        x += spacing
    z += spacing
multimesh("Buildings", building_mesh, buildings, colors=True)
multimesh("TreeTrunks", trunk_mesh, trunks, shadow=False)
multimesh("TreeCrowns", crown_mesh, crowns, colors=True)

out = ['[gd_scene format=3]', ""] + [s + "\n" for s in subs] + [s + "\n" for s in nodes]
open(scenery_path, "w", encoding="utf-8", newline="\n").write("\n".join(out))
