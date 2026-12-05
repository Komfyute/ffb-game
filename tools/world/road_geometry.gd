extends RefCounted
## Centrelines for the map builder: a polyline of waypoints whose corners are
## rounded with circular arcs of a given radius (the way real roads are laid
## out: straights joined by curves), sampled evenly, with heights eased
## smoothly between the waypoints.

## Sample spacing along the centreline (m).
const STEP := 1.0


## waypoints: Vector3 (x, height, z). radii: one per waypoint (ends ignored).
## Returns evenly spaced points (heights eased between waypoints).
static func centreline(waypoints: Array[Vector3], radii: PackedFloat32Array, closed := false) -> PackedVector3Array:
	var count: int = waypoints.size()
	# Plan view: straights and arcs as a list of 2D pieces.
	var flat: Array[Vector2] = []
	for w in waypoints:
		flat.append(Vector2(w.x, w.z))
	var pieces: Array = [] # Each: {"type": "line"/"arc", ...}
	var corner_in: Array[Vector2] = []
	var corner_out: Array[Vector2] = []
	corner_in.resize(count)
	corner_out.resize(count)
	for i in count:
		corner_in[i] = flat[i]
		corner_out[i] = flat[i]
	var arcs: Dictionary = {}
	var wants_arc: Array[bool] = []
	for i in count:
		wants_arc.append(_wants_arc(flat, radii, i, closed))
	for i in count:
		if not wants_arc[i]:
			continue
		var prev: Vector2 = flat[(i - 1 + count) % count]
		var here: Vector2 = flat[i]
		var next: Vector2 = flat[(i + 1) % count]
		var a: Vector2 = (here - prev).normalized()
		var b: Vector2 = (next - here).normalized()
		var turn: float = a.angle_to(b)
		var radius: float = radii[i]
		var tangent_len: float = radius * tan(absf(turn) * 0.5)
		# A neighbour that also curves gets half the straight between them.
		var share_prev: float = 0.5 if wants_arc[(i - 1 + count) % count] else 1.0
		var share_next: float = 0.5 if wants_arc[(i + 1) % count] else 1.0
		var max_len: float = minf(here.distance_to(prev) * share_prev, here.distance_to(next) * share_next)
		if tangent_len > max_len:
			push_warning("road_geometry: radius %.0f too large at waypoint %d (%s), clamped" % [radius, i, here])
			tangent_len = max_len
			radius = tangent_len / tan(absf(turn) * 0.5)
		var p_in: Vector2 = here - a * tangent_len
		var p_out: Vector2 = here + b * tangent_len
		var normal: Vector2 = Vector2(-a.y, a.x) * signf(turn)
		var centre: Vector2 = p_in + normal * radius
		corner_in[i] = p_in
		corner_out[i] = p_out
		arcs[i] = {"centre": centre, "radius": radius, "from": p_in, "turn": turn}

	# Walk the pieces and sample them, remembering where each waypoint lies:
	# at the middle of its arc, or at its corner when it has none.
	var plan := PackedVector2Array()
	var anchor := PackedInt32Array()
	anchor.resize(count)
	anchor.fill(-1)
	var last: int = count if closed else count - 1
	for i in last:
		var j: int = (i + 1) % count
		if anchor[i] < 0:
			anchor[i] = plan.size()
		_append_line(plan, corner_out[i], corner_in[j])
		if arcs.has(j):
			var arc_start: int = plan.size()
			_append_arc(plan, arcs[j])
			anchor[j] = (arc_start + plan.size()) / 2
	if not closed:
		plan.append(flat[count - 1])
		anchor[count - 1] = plan.size() - 1
	elif plan.size() > 1 and plan[0].distance_to(plan[plan.size() - 1]) < STEP * 0.5:
		plan.remove_at(plan.size() - 1)

	# Heights: eased between waypoints by distance along the road, so a climb is
	# spread over the whole stretch between two waypoints, curves included.
	var along := PackedFloat32Array()
	var total: float = 0.0
	for k in plan.size():
		if k > 0:
			total += plan[k].distance_to(plan[k - 1])
		along.append(total)
	var loop_length: float = total + (plan[0].distance_to(plan[plan.size() - 1]) if closed else 0.0)
	var key_s := PackedFloat32Array()
	var key_y := PackedFloat32Array()
	for i in count:
		key_s.append(along[anchor[i]])
		key_y.append(waypoints[i].y)
	if closed:
		key_s.append(loop_length)
		key_y.append(waypoints[0].y)
	var out := PackedVector3Array()
	for k in plan.size():
		out.append(Vector3(plan[k].x, _eased(key_s, key_y, along[k]), plan[k].y))
	return _resample(out, closed)


## Height at distance s: smoothstep between the surrounding keys, flat beyond the ends.
static func _eased(key_s: PackedFloat32Array, key_y: PackedFloat32Array, s: float) -> float:
	if s <= key_s[0]:
		return key_y[0]
	for i in key_s.size() - 1:
		if s <= key_s[i + 1]:
			var t: float = (s - key_s[i]) / maxf(key_s[i + 1] - key_s[i], 0.001)
			return lerpf(key_y[i], key_y[i + 1], smoothstep(0.0, 1.0, t))
	return key_y[key_y.size() - 1]


static func _wants_arc(flat: Array[Vector2], radii: PackedFloat32Array, i: int, closed: bool) -> bool:
	var count: int = flat.size()
	if not closed and (i == 0 or i == count - 1):
		return false
	if i >= radii.size() or radii[i] <= 0.0:
		return false
	var a: Vector2 = (flat[i] - flat[(i - 1 + count) % count]).normalized()
	var b: Vector2 = (flat[(i + 1) % count] - flat[i]).normalized()
	return absf(a.angle_to(b)) >= 0.01


static func _append_line(plan: PackedVector2Array, a: Vector2, b: Vector2) -> void:
	var length: float = a.distance_to(b)
	var steps: int = maxi(1, ceili(length / STEP))
	for k in steps:
		plan.append(a.lerp(b, float(k) / steps))


static func _append_arc(plan: PackedVector2Array, arc: Dictionary) -> void:
	var centre: Vector2 = arc.centre
	var radius: float = arc.radius
	var start_angle: float = (Vector2(arc.from) - centre).angle()
	var sweep: float = arc.turn
	var length: float = absf(sweep) * radius
	var steps: int = maxi(1, ceili(length / STEP))
	for k in steps:
		var t: float = float(k) / steps
		var angle: float = start_angle + sweep * t
		plan.append(centre + Vector2(cos(angle), sin(angle)) * radius)


## Even spacing along the 3D polyline.
static func _resample(points: PackedVector3Array, closed: bool) -> PackedVector3Array:
	if points.size() < 2:
		return points
	var curve := Curve3D.new()
	curve.bake_interval = STEP * 0.5
	for p in points:
		curve.add_point(p)
	if closed:
		curve.add_point(points[0])
	var length: float = curve.get_baked_length()
	var steps: int = maxi(1, roundi(length / STEP))
	var out := PackedVector3Array()
	var count: int = steps if closed else steps + 1
	for k in count:
		out.append(curve.sample_baked(length * k / steps))
	return out


## Horizontal right-hand vector at each sample (perpendicular to travel).
static func rights(points: PackedVector3Array, closed: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n: int = points.size()
	for i in n:
		var a: Vector3 = points[(i - 1 + n) % n] if (closed or i > 0) else points[i]
		var b: Vector3 = points[(i + 1) % n] if (closed or i < n - 1) else points[i]
		var d: Vector3 = b - a
		d.y = 0.0
		if d.length_squared() < 1e-8:
			d = Vector3.FORWARD
		out.append(d.normalized().cross(Vector3.UP).normalized())
	return out


## Cumulative distance at each sample.
static func distances(points: PackedVector3Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var total: float = 0.0
	for i in points.size():
		if i > 0:
			total += points[i].distance_to(points[i - 1])
		out.append(total)
	return out
