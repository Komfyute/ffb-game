@tool
@abstract
class_name SurfaceZone
extends Node3D
## A patch of ground that overrides the material under it: a puddle, a strip of
## black ice on a bridge, a snow drift. Wheels inside it use the zone's profile
## instead of the ground material, blended across `feather` metres at the edges
## so grip never steps instantly.
##
## Either set `profile` directly, or leave it empty and set `spot_tag`: the
## active RoadConditions then decides what the spot becomes (ice when it is cold,
## a puddle in the rain, nothing on a dry day). Subclasses define the shape.

## Fixed profile. Takes precedence over spot_tag.
@export var profile: SurfaceProfile
## Hazard-spot tag looked up in RoadConditions.spot_surfaces when profile is empty.
@export var spot_tag: StringName = &""
## Higher priority wins where zones overlap.
@export var priority: int = 0
## Width of the blend at the zone edge (m).
@export_range(0.0, 20.0, 0.1) var feather: float = 1.5
@export var enabled: bool = true:
	set(value):
		enabled = value
		_refresh_visual()
## Vertical half-extent above and below the zone (m) that still counts as inside.
@export_range(0.1, 20.0, 0.1) var height: float = 3.0

## World-space bounds for a cheap reject; subclasses fill it in _rebuild().
var bounds: AABB = AABB()


func _enter_tree() -> void:
	SurfaceResolver.register_zone(self)


func _exit_tree() -> void:
	SurfaceResolver.unregister_zone(self)


func _ready() -> void:
	rebuild()


## Recomputes the cached geometry. Call after moving the zone or changing its shape.
func rebuild() -> void:
	_rebuild()
	_refresh_visual()


## The profile this zone applies under the given conditions, or null when inactive.
func active_profile(conditions: RoadConditions) -> SurfaceProfile:
	if not enabled:
		return null
	if profile != null:
		return profile
	if spot_tag != &"" and conditions != null:
		return conditions.spot_surface(spot_tag)
	return null


## Blend weight in [0, 1] at a world point: 1 well inside, 0 outside.
func weight_at(point: Vector3) -> float:
	if not bounds.grow(0.01).has_point(point):
		return 0.0
	return _weight_at(point)


@abstract func _rebuild() -> void
@abstract func _weight_at(point: Vector3) -> float


## Shows the zone's road visual (if it has one) for the profile it applies under
## the current conditions. Called when the zone changes and when the world's
## conditions change (WorldConditions).
func _refresh_visual() -> void:
	var visual: GeometryInstance3D = get_node_or_null(^"Visual") as GeometryInstance3D
	if visual == null:
		return
	var active: SurfaceProfile = active_profile(SurfaceResolver.conditions) if enabled else null
	visual.visible = active != null and active.zone_visibility > 0.0
	if visual.visible and visual.material_override is StandardMaterial3D:
		var material: StandardMaterial3D = visual.material_override
		material.albedo_color = Color(active.zone_tint, active.zone_visibility * 0.65)


## Re-evaluates the visual after the road conditions changed.
func refresh() -> void:
	_refresh_visual()


func _feather_weight(inside_distance: float) -> float:
	if inside_distance <= 0.0:
		return 0.0
	if feather <= 0.001:
		return 1.0
	return clampf(inside_distance / feather, 0.0, 1.0)
