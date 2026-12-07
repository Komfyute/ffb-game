@tool
class_name SurfaceZone
extends Node3D
## A strip of road that overrides the material under it: a puddle, black ice on
## a bridge deck, a snowy shaded bend. It runs from `from_m` to `to_m` metres
## along a Path3D, `half_width` metres either side of the centreline (shifted
## by `lateral_offset`, positive = right of the path direction), so it follows
## the curve of the road. The active RoadConditions decides what the spot
## becomes from its `spot_tag` (ice when it is cold, a puddle in the rain,
## nothing on a dry day); wheels inside it use that profile instead of the
## ground material, blended across `feather` metres at the edges so grip never
## steps instantly.

## Polyline spacing of the cached centreline (m).
const SAMPLE_STEP := 1.0
## Vertical half-extent above and below the zone (m) that still counts as inside.
const HEIGHT := 3.0

## Hazard-spot tag looked up in RoadConditions.spot_surfaces.
@export var spot_tag: StringName = &""
## Width of the blend at the zone edge (m).
@export_range(0.0, 20.0, 0.1) var feather: float = 1.5
@export var path: Path3D:
	set(value):
		path = value
		if is_inside_tree():
			rebuild()
@export var from_m: float = 0.0
@export var to_m: float = 50.0
@export_range(0.5, 30.0, 0.1) var half_width: float = 4.0
@export var lateral_offset: float = 0.0

## World-space bounds (with a 1 cm margin) for a cheap reject.
var bounds: AABB = AABB()

var _points := PackedVector3Array()
var _rights := PackedVector3Array()
var _along := PackedFloat32Array()
var _visual: MeshInstance3D


func _enter_tree() -> void:
	SurfaceResolver.register_zone(self)


func _exit_tree() -> void:
	SurfaceResolver.unregister_zone(self)


func _ready() -> void:
	rebuild()


## The profile this zone applies under the given conditions, or null when inactive.
func active_profile(conditions: RoadConditions) -> SurfaceProfile:
	if spot_tag != &"" and conditions != null:
		return conditions.spot_surface(spot_tag)
	return null


## Blend weight in [0, 1] at a world point: 1 well inside, 0 outside.
func weight_at(point: Vector3) -> float:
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
	if absf(best_dy) > HEIGHT:
		return 0.0
	var total: float = _along[count - 1]
	var inside_lateral: float = half_width - absf(best_lateral)
	var inside_along: float = minf(best_along, total - best_along)
	var inside: float = minf(inside_lateral, inside_along)
	if inside <= 0.0:
		return 0.0
	return clampf(inside / feather, 0.0, 1.0) if feather > 0.001 else 1.0


## Recomputes the cached geometry and the visual. Call after changing the shape.
func rebuild() -> void:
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
	var steps: int = maxi(1, ceili((finish - start) / SAMPLE_STEP))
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
		var reach := Vector3(half_width, HEIGHT, half_width)
		var piece := AABB(point - reach, reach * 2.0)
		bounds = piece if i == 0 else bounds.merge(piece)
	bounds = bounds.grow(0.01)
	if not Engine.is_editor_hint():
		_build_visual(start, finish)
	refresh()


func _build_visual(start: float, finish: float) -> void:
	# The one being replaced: from an earlier rebuild, or saved with the scene.
	var old: Node = get_node_or_null(^"Visual")
	if old != null:
		old.free()
	_visual = RoadDecal.strip(path, start, finish, lateral_offset, half_width)
	_visual.name = "Visual"
	_visual.visible = false
	add_child(_visual)
	# The strip is built in world space; cancel this node's own transform.
	_visual.top_level = true
	_visual.global_transform = Transform3D.IDENTITY


## Shows the zone's road visual (if it has one) for the profile it applies under
## the current conditions. Called when the zone or the world's conditions change
## (WorldConditions).
func refresh() -> void:
	if _visual == null:
		return
	var active: SurfaceProfile = active_profile(SurfaceResolver.conditions)
	_visual.visible = active != null and active.zone_visibility > 0.0
	if _visual.visible:
		var material: StandardMaterial3D = _visual.material_override
		material.albedo_color = Color(active.zone_tint, active.zone_visibility * 0.65)
