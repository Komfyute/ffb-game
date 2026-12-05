extends RefCounted
## The Driving Park's road network as data, from layout.gd: road centrelines
## (with junction trims and bridge ranges), plus the gameplay nodes every
## builder needs: road paths, the routes levels drive (by name and distance)
## and the hazard spots. world_builder.gd adds the visible world on top.
## Deterministic: the same layout always gives the same network.

const Geometry := preload("res://tools/world/road_geometry.gd")
const Layout := preload("res://tools/world/layout.gd")
const PATH_ZONE := preload("res://scripts/surface/path_surface_zone.gd")

const LANE := 3.5
## Road surface height above the ground plane.
const ROAD_LIFT := 0.06
const SEED := 20261205

var root: Node3D
var _rng := RandomNumberGenerator.new()

# Per road: {"def", "points", "rights", "dist", "half", "verge", "trim_start", "trim_end", ...}
var _roads: Dictionary = {}
var _nodes: Dictionary = {}
var _node_roads: Dictionary = {} # node name -> Array of [road name, at_start: bool]
# Footprints to keep scenery off roads: Array of [Vector2 a, Vector2 b, half width].
var _keep_out: Array = []


func _prepare_roads() -> void:
	for def in Layout.roads():
		var kind: Dictionary = Layout.KINDS[def.kind]
		var waypoints: Array[Vector3] = []
		for point in def.points:
			waypoints.append(_nodes[point] if point is String else point)
		var radii := PackedFloat32Array(def.radii)
		var points: PackedVector3Array = Geometry.centreline(waypoints, radii, false)
		var road := {
			"def": def,
			"kind": kind,
			"waypoints": waypoints,
			"points": points,
			"rights": Geometry.rights(points, false),
			"dist": Geometry.distances(points),
			"half": kind.lanes * LANE * 0.5,
			"verge": kind.verge,
			"trim_start": 0.0,
			"trim_end": 0.0,
			"bridge_range": Vector2(-1, -1),
		}
		road["length"] = road.dist[road.dist.size() - 1]
		if def.has("bridge"):
			road["bridge_range"] = Vector2(_s_of_point(road, waypoints[def.bridge[0]]), _s_of_point(road, waypoints[def.bridge[1]]))
		_roads[def.name] = road
		var first: Variant = def.points[0]
		var last: Variant = def.points[def.points.size() - 1]
		if first is String:
			_attach(first, def.name, true)
		if last is String:
			_attach(last, def.name, false)
		for i in points.size() - 1:
			if i % 4 == 0:
				_keep_out.append([Vector2(points[i].x, points[i].z), Vector2(points[mini(i + 4, points.size() - 1)].x, points[mini(i + 4, points.size() - 1)].z), road.half + road.verge + 3.0])


func _attach(node_name: String, road_name: String, at_start: bool) -> void:
	if not _node_roads.has(node_name):
		_node_roads[node_name] = []
	_node_roads[node_name].append([road_name, at_start])


func _compute_trims() -> void:
	for node_name in _node_roads:
		var list: Array = _node_roads[node_name]
		if list.size() < 2:
			continue
		for entry in list:
			var widest_other: float = 0.0
			for other in list:
				if other[0] == entry[0] and other[1] == entry[1]:
					continue
				var o: Dictionary = _roads[other[0]]
				widest_other = maxf(widest_other, o.half + o.verge)
			var road: Dictionary = _roads[entry[0]]
			if entry[1]:
				road["trim_start"] = widest_other + 0.5
			else:
				road["trim_end"] = widest_other + 0.5
	# Level every road out to its junction's height over the last stretch, so it
	# meets the flat junction patch without a step.
	for node_name in _node_roads:
		var node_y: float = _nodes[node_name].y
		for entry in _node_roads[node_name]:
			var road: Dictionary = _roads[entry[0]]
			var trim: float = road.trim_start if entry[1] else road.trim_end
			var points: PackedVector3Array = road.points
			for i in points.size():
				var from_end: float = road.dist[i] if entry[1] else road.length - road.dist[i]
				var w: float = 1.0 - smoothstep(trim + 2.0, trim + 25.0, from_end)
				if w > 0.0:
					points[i].y = lerpf(points[i].y, node_y, w)
			road["points"] = points


func _s_of_point(road: Dictionary, p: Vector3) -> float:
	var best: float = INF
	var best_s: float = 0.0
	for i in road.points.size():
		var d: float = Vector2(road.points[i].x - p.x, road.points[i].z - p.z).length()
		if d < best:
			best = d
			best_s = road.dist[i]
	return best_s


func _on_bridge(road: Dictionary, s: float) -> bool:
	return road.bridge_range.x >= 0.0 and s >= road.bridge_range.x - 2.0 and s <= road.bridge_range.y + 2.0


# --- Roads ------------------------------------------------------------------


func _index_at(road: Dictionary, s: float) -> int:
	var dist: PackedFloat32Array = road.dist
	var i: int = dist.bsearch(s)
	return clampi(i, 0, dist.size() - 1)


# --- Junctions ----------------------------------------------------------------


func _build_road_paths(parent: Node3D) -> void:
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		parent.add_child(_make_path("road_" + road_name, road.points, false))


func _build_routes(parent: Node3D) -> void:
	for route in Layout.routes():
		var points := PackedVector3Array()
		var junctions: Array[int] = []
		for entry in route.roads:
			var reverse: bool = entry.begins_with("-")
			var road: Dictionary = _roads[entry.trim_prefix("-")]
			var pts: PackedVector3Array = road.points.duplicate()
			if reverse:
				pts.reverse()
			if not points.is_empty():
				junctions.append(points.size() - 1)
				pts.remove_at(0)
			points.append_array(pts)
		if route.closed and points[0].distance_to(points[points.size() - 1]) < 1.5:
			points.remove_at(points.size() - 1)
		points = _round_junctions(points, junctions, route.closed)
		parent.add_child(_make_path(route.name, points, route.closed))
	# Training pad routes.
	var a: Vector3 = Layout.PAD_STRAIGHT[0]
	var b: Vector3 = Layout.PAD_STRAIGHT[1]
	var straight := PackedVector3Array()
	var steps: int = int(a.distance_to(b))
	for k in steps + 1:
		straight.append(a.lerp(b, float(k) / steps) + Vector3.UP * 0.002)
	parent.add_child(_make_path("route_pad_straight", straight, false))
	var circle := PackedVector3Array()
	var c: Vector3 = Layout.PAD_CIRCLE_CENTRE
	var segments: int = int(TAU * Layout.PAD_CIRCLE_RADIUS)
	# Anticlockwise seen from above (driving left-hand circles).
	for k in segments:
		var t: float = -TAU * k / segments + PI * 0.5
		circle.append(c + Vector3(cos(t), 0, sin(t)) * Layout.PAD_CIRCLE_RADIUS + Vector3.UP * 0.002)
	parent.add_child(_make_path("route_pad_circle", circle, true))


## Smooths the corner where a route turns from one road into another.
func _round_junctions(points: PackedVector3Array, junctions: Array[int], closed: bool) -> PackedVector3Array:
	var cut: float = 12.0
	for k in range(junctions.size() - 1, -1, -1):
		var j: int = junctions[k]
		if j <= 0 or j >= points.size() - 1:
			continue
		var a: Vector3 = points[j] - points[j - 1]
		var b: Vector3 = points[j + 1] - points[j]
		if Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z)) == 0.0 or absf(Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z))) < 0.05:
			continue
		var first: int = j
		while first > 0 and points[first].distance_to(points[j]) < cut:
			first -= 1
		var last: int = j
		while last < points.size() - 1 and points[last].distance_to(points[j]) < cut:
			last += 1
		var p0: Vector3 = points[first]
		var p1: Vector3 = points[j]
		var p2: Vector3 = points[last]
		var curve := PackedVector3Array()
		var n: int = int(cut * 2.0)
		for t_index in range(1, n):
			var t: float = float(t_index) / n
			curve.append(p0.lerp(p1, t).lerp(p1.lerp(p2, t), t))
		var head: PackedVector3Array = points.slice(0, first + 1)
		var tail: PackedVector3Array = points.slice(last)
		head.append_array(curve)
		head.append_array(tail)
		points = head
	return points


func _make_path(path_name: String, points: PackedVector3Array, closed: bool) -> Path3D:
	var path := Path3D.new()
	path.name = path_name
	var curve := Curve3D.new()
	curve.bake_interval = 0.5
	for k in range(0, points.size(), 2):
		curve.add_point(points[k] + Vector3.UP * ROAD_LIFT)
	if not closed and (points.size() - 1) % 2 != 0:
		curve.add_point(points[points.size() - 1] + Vector3.UP * ROAD_LIFT)
	curve.closed = closed
	path.curve = curve
	return path


func _build_spots(parent: Node3D) -> void:
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		var path: Path3D = root.get_node("RoadPaths/road_" + road_name)
		var spots: Array = road.def.get("spots", []).duplicate()
		if road.bridge_range.x >= 0.0:
			spots.append({"tag": "bridge", "s": road.bridge_range + Vector2(-8, 8), "lateral": 0.0, "half_width": road.half + road.verge})
		for k in spots.size():
			var spot: Dictionary = spots[k]
			var zone := Node3D.new()
			zone.set_script(PATH_ZONE)
			zone.name = "%s_%s_%d" % [spot.tag, road_name, k]
			var range_s: Vector2 = spot.s if spot.has("s") else spot.t * road.length
			zone.set(&"spot_tag", StringName(spot.tag))
			zone.set(&"from_m", range_s.x)
			zone.set(&"to_m", range_s.y)
			zone.set(&"lateral_offset", spot.lateral)
			zone.set(&"half_width", spot.half_width)
			zone.set(&"feather", 2.0 if spot.tag != "puddle" else 0.8)
			parent.add_child(zone)
			zone.set(&"path", path)
	# The skid pan is a spot too: slippery by default ("skidpan" in dry conditions).
	var pad_zone := Node3D.new()
	pad_zone.set_script(PATH_ZONE)
	pad_zone.name = "skidpan_circle"
	pad_zone.set(&"spot_tag", &"skidpan")
	pad_zone.set(&"from_m", 0.0)
	pad_zone.set(&"to_m", TAU * Layout.PAD_CIRCLE_RADIUS + 2.0)
	pad_zone.set(&"half_width", 9.0)
	pad_zone.set(&"feather", 1.0)
	parent.add_child(pad_zone)
	pad_zone.set(&"path", root.get_node("Routes/route_pad_circle"))


# --- Scenery ------------------------------------------------------------------------


func _clear_of_everything(p: Vector3, margin: float) -> bool:
	var q := Vector2(p.x, p.z)
	if q.y > Layout.RIVER_Z.x - 6.0 and q.y < Layout.RIVER_Z.y + 6.0:
		return false
	if Layout.PAD_RECT.grow(8.0).has_point(q):
		return false
	for item in _keep_out:
		var a: Vector2 = item[0]
		var b: Vector2 = item[1]
		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(q, a, b)
		if closest.distance_to(q) < item[2] + margin:
			return false
	for node_name in _nodes:
		var n: Vector3 = _nodes[node_name]
		if Vector2(n.x, n.z).distance_to(q) < 25.0:
			return false
	return true


## A plain grouping node under `parent`.
func _child(parent: Node, child_name: String) -> Node3D:
	var node := Node3D.new()
	node.name = child_name
	parent.add_child(node)
	return node
