class_name RouteTracker
extends RefCounted
## Position of something along a directed route (a Path3D whose points run in
## the driving direction). `s` is metres along the route from its first point;
## on a closed route (see is_loop) it keeps counting past the end, so lap two
## starts at one route length. `lateral` is metres right of the centreline.

## After begin(), the closest point is searched only this far (m) either side
## of the last one, so a route that passes near itself (a crossing, a parallel
## return leg) never snaps to the other strand. A car covers at most ~1.5 m a
## tick; begin() handles respawns.
const LOCAL_WINDOW := 15.0

var path: Path3D
var curve: Curve3D
var length: float = 0.0
var closed: bool = false

var s: float = 0.0
var lateral: float = 0.0

var _offset: float = 0.0
var _started: bool = false


func _init(route_path: Path3D = null) -> void:
	path = route_path
	if path != null and path.curve != null:
		curve = path.curve
		length = curve.get_baked_length()
		closed = is_loop(curve)


func is_valid() -> bool:
	return curve != null and length > 0.0


## Starts tracking at a world position. `hint_s` picks the right lap or branch
## when the route passes near itself.
func begin(world_pos: Vector3, hint_s: float = -1.0) -> void:
	if not is_valid():
		return
	_offset = curve.get_closest_offset(path.to_local(world_pos))
	if hint_s >= 0.0 and closed:
		# The lap of the hint, choosing the nearer one when the closest point
		# is just across the line from it.
		s = hint_s + wrap_pm(_offset - fposmod(hint_s, length), length)
	else:
		s = _offset
	_started = true
	_update_lateral(world_pos)


## Advances to a new world position. Progress is the change of curve offset, so
## on a closed route s keeps counting across the start line.
func update(world_pos: Vector3) -> void:
	if not is_valid():
		return
	if not _started:
		begin(world_pos)
		return
	var offset: float = _local_closest_offset(path.to_local(world_pos))
	var delta: float = offset - _offset
	if closed:
		delta = wrap_pm(delta, length)
	s += delta
	_offset = offset
	_update_lateral(world_pos)


## Closest curve offset within LOCAL_WINDOW of the last one: a 1 m scan, then
## a 5 cm refinement around the best sample.
func _local_closest_offset(local_pos: Vector3) -> float:
	var best: float = _offset
	var best_d2: float = INF
	var count: int = int(LOCAL_WINDOW)
	for i in range(-count, count + 1):
		var candidate: float = _wrap_offset(_offset + i)
		var d2: float = curve.sample_baked(candidate).distance_squared_to(local_pos)
		if d2 < best_d2:
			best_d2 = d2
			best = candidate
	# Moved further than the window in one update (a teleport begin() did not
	# see): search the whole curve once.
	if absf(wrap_pm(best - _offset, length) if closed else best - _offset) >= LOCAL_WINDOW - 1.0:
		return curve.get_closest_offset(local_pos)
	# Refine on the 2 m chord around the best sample (curves bend little over it).
	var a_offset: float = _wrap_offset(best - 1.0)
	var a: Vector3 = curve.sample_baked(a_offset)
	var ab: Vector3 = curve.sample_baked(_wrap_offset(best + 1.0)) - a
	var span: float = ab.length_squared()
	if span < 1e-6:
		return best
	var t: float = clampf((local_pos - a).dot(ab) / span, 0.0, 1.0)
	return _wrap_offset(a_offset + t * sqrt(span))


func _wrap_offset(offset: float) -> float:
	return fposmod(offset, length) if closed else clampf(offset, 0.0, length)


func _update_lateral(world_pos: Vector3) -> void:
	var frame: Transform3D = frame_at(path, _offset, 0.0)
	lateral = (world_pos - frame.origin).dot(frame.basis.x)


## Centreline point at distance s (frame_at's origin without the frame).
func point_at(at_s: float) -> Vector3:
	return world_transform(path) * curve.sample_baked(_wrap_offset(at_s), true)


## Frame on any route path at distance s (wrapped on closed paths, clamped on
## open ones): origin on the centreline, -Z forward, X to the right of travel,
## Y up.
static func frame_at(route_path: Path3D, at_s: float, lateral_offset: float = 0.0) -> Transform3D:
	if route_path == null or route_path.curve == null:
		return Transform3D.IDENTITY
	var c: Curve3D = route_path.curve
	var total: float = c.get_baked_length()
	var xform: Transform3D = world_transform(route_path)
	if total <= 0.0:
		return xform
	var loop: bool = is_loop(c)
	var offset: float = fposmod(at_s, total) if loop else clampf(at_s, 0.0, total)
	var ahead_offset: float = fposmod(offset + 1.0, total) if loop else minf(offset + 1.0, total)
	var behind_offset: float = fposmod(offset - 1.0, total) if loop else maxf(offset - 1.0, 0.0)
	var point: Vector3 = xform * c.sample_baked(offset, true)
	var ahead: Vector3 = xform * c.sample_baked(ahead_offset, true)
	var behind: Vector3 = xform * c.sample_baked(behind_offset, true)
	var forward: Vector3 = ahead - behind
	forward.y = 0.0
	if forward.length_squared() < 1e-8:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var right: Vector3 = forward.cross(Vector3.UP).normalized()
	var basis := Basis(right, Vector3.UP, -forward)
	return Transform3D(basis, point + right * lateral_offset)


## The Path3D named `route_name` anywhere under `world`; an empty name gives
## the world's first Path3D. A name the world does not have is an error (null).
static func find_path(world: Node, route_name: StringName) -> Path3D:
	if route_name == &"":
		var paths: Array[Node] = world.find_children("*", "Path3D", true, false)
		return paths.front() if not paths.is_empty() else null
	var named := world.find_child(String(route_name), true, false) as Path3D
	if named == null:
		push_error("No route named '%s' in %s" % [route_name, world.name])
	return named


## A closed curve, or an open one whose last point is back on its first (the
## Marina Bay centreline): either way a lap.
static func is_loop(c: Curve3D) -> bool:
	if c.closed:
		return true
	return c.point_count > 2 and c.get_point_position(0).distance_to(c.get_point_position(c.point_count - 1)) < 0.5


## Global transform of a node, also before its scene is in the tree.
static func world_transform(node: Node3D) -> Transform3D:
	if node.is_inside_tree():
		return node.global_transform
	var xform: Transform3D = node.transform
	var parent: Node = node.get_parent()
	while parent != null:
		if parent is Node3D:
			xform = (parent as Node3D).transform * xform
		parent = parent.get_parent()
	return xform


## Signed shortest difference on a loop of the given length, in [-length/2, length/2].
static func wrap_pm(x: float, loop_length: float) -> float:
	return fposmod(x + loop_length * 0.5, loop_length) - loop_length * 0.5
