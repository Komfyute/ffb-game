@tool
class_name PathSurfaceZone
extends SurfaceZone
## A surface strip along a road: from `from_m` to `to_m` metres along a Path3D,
## `half_width` metres either side of the centreline (shifted by
## `lateral_offset`, positive = right of the path direction). Use it for a
## frozen bridge deck, a shaded bend or a lane-wide puddle that follows a curve.

@export var path: Path3D:
	set(value):
		path = value
		if is_inside_tree():
			rebuild()
@export var from_m: float = 0.0
@export var to_m: float = 50.0
@export_range(0.5, 30.0, 0.1) var half_width: float = 4.0
@export var lateral_offset: float = 0.0
## Spacing of the cached polyline (m).
@export_range(0.25, 5.0, 0.05) var sample_step: float = 1.0
## Draw a road sheen for the active profile (see SurfaceProfile.zone_visibility).
@export var show_visual: bool = true

var _points := PackedVector3Array()
var _rights := PackedVector3Array()
var _along := PackedFloat32Array()


func _rebuild() -> void:
	_points.clear()
	_rights.clear()
	_along.clear()
	bounds = AABB()
	if path == null or path.curve == null:
		return
	var curve: Curve3D = path.curve
	var length: float = curve.get_baked_length()
	if length <= 0.0:
		return
	var start: float = minf(from_m, to_m)
	var finish: float = maxf(from_m, to_m)
	var steps: int = maxi(1, ceili((finish - start) / maxf(sample_step, 0.05)))
	var first := true
	for i in steps + 1:
		var s: float = lerpf(start, finish, float(i) / float(steps))
		var offset: float = fposmod(s, length) if curve.closed else clampf(s, 0.0, length)
		var point: Vector3 = path.to_global(curve.sample_baked(offset, true))
		var ahead: Vector3 = path.to_global(curve.sample_baked(
			fposmod(offset + 0.5, length) if curve.closed else minf(offset + 0.5, length), true
		))
		var behind: Vector3 = path.to_global(curve.sample_baked(
			fposmod(offset - 0.5, length) if curve.closed else maxf(offset - 0.5, 0.0), true
		))
		var tangent: Vector3 = ahead - behind
		tangent.y = 0.0
		if tangent.length_squared() < 1e-8:
			tangent = Vector3.FORWARD
		var right: Vector3 = tangent.normalized().cross(Vector3.UP)
		point += right * lateral_offset
		_points.append(point)
		_rights.append(right)
		_along.append(s - start)
		var reach := Vector3(half_width, height, half_width)
		var piece := AABB(point - reach, reach * 2.0)
		bounds = piece if first else bounds.merge(piece)
		first = false
	if show_visual and not Engine.is_editor_hint():
		_build_visual(start, finish)


func _build_visual(start: float, finish: float) -> void:
	var old: Node = get_node_or_null(^"Visual")
	if old != null:
		remove_child(old)
		old.free()
	var visual: MeshInstance3D = RoadDecal.strip(path, start, finish, lateral_offset, half_width, Color.WHITE, 0.0)
	visual.name = "Visual"
	visual.visible = false
	add_child(visual)
	# The strip is built in world space; cancel this node's own transform.
	visual.top_level = true
	visual.global_transform = Transform3D.IDENTITY


func _weight_at(point: Vector3) -> float:
	var count: int = _points.size()
	if count < 2:
		return 0.0
	var best_d2: float = INF
	var best_lateral: float = 0.0
	var best_along: float = 0.0
	var best_dy: float = 0.0
	for i in count - 1:
		var a: Vector3 = _points[i]
		var b: Vector3 = _points[i + 1]
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ap := Vector2(point.x - a.x, point.z - a.z)
		var len2: float = ab.length_squared()
		var t: float = clampf(ap.dot(ab) / len2, 0.0, 1.0) if len2 > 1e-8 else 0.0
		var closest: Vector2 = Vector2(a.x, a.z) + ab * t
		var d2: float = closest.distance_squared_to(Vector2(point.x, point.z))
		if d2 < best_d2:
			best_d2 = d2
			var right: Vector3 = _rights[i].lerp(_rights[i + 1], t)
			best_lateral = (point - a.lerp(b, t)).dot(right)
			best_along = lerpf(_along[i], _along[i + 1], t)
			best_dy = point.y - lerpf(a.y, b.y, t)
	if absf(best_dy) > height:
		return 0.0
	var total: float = _along[count - 1]
	var inside_lateral: float = half_width - absf(best_lateral)
	var inside_along: float = minf(best_along, total - best_along)
	return _feather_weight(minf(inside_lateral, inside_along))
