class_name SurfaceResolver
extends RefCounted
## Decides what each tyre is standing on. Static, so wheels, tests and tools can
## use it without an autoload.
##
## 1. The ground collider's "surface" metadata names a material key
##    (no metadata = "asphalt"). The active RoadConditions maps the key to a
##    SurfaceProfile, so the same map can be dry, wet or snowy.
## 2. SurfaceZones (puddles, ice patches) override that where they lie; the
##    highest-priority zone wins and is blended in across its feathered edge.

const SURFACE_META := &"surface"
const DEFAULT_KEY := &"asphalt"

## Maps Terrain3D texture ids to surface keys (grass, gravel, ...); set by the
## world (TerrainSurfaces node) while it is in the tree.
static var terrain_surfaces: TerrainSurfaces

## Weather and road state of the current drive. Null = built-in dry asphalt.
static var conditions: RoadConditions
static var _zones: Array[SurfaceZone] = []
static var _dry: SurfaceProfile


static func register_zone(zone: SurfaceZone) -> void:
	if not _zones.has(zone):
		_zones.append(zone)


static func unregister_zone(zone: SurfaceZone) -> void:
	_zones.erase(zone)


static func zones() -> Array[SurfaceZone]:
	return _zones


## Material key of a ground collider at `point` (the painted terrain texture
## there, for Terrain3D).
static func material_key(collider: Object, point: Vector3) -> StringName:
	if collider == null:
		return DEFAULT_KEY
	# Terrain3D reports itself (or its collision body) as the collider: the
	# painted texture under the contact decides the surface.
	if terrain_surfaces != null and terrain_surfaces.owns(collider):
		return terrain_surfaces.key_at(point)
	if collider.has_meta(SURFACE_META):
		var value: Variant = collider.get_meta(SURFACE_META)
		# Road Generator tags its colliders with `true`: paved road.
		return DEFAULT_KEY if value is bool else StringName(value)
	return DEFAULT_KEY


## Fills `sample` with the surface at a contact point on `collider`, for a tyre
## moving at `speed` m/s over the ground.
static func resolve(collider: Object, point: Vector3, speed: float, sample: SurfaceSample) -> void:
	var key: StringName = material_key(collider, point)
	var base: SurfaceProfile = null
	if conditions != null:
		base = conditions.surface_for(key)
	if base == null:
		base = _default_profile()
	var base_friction: float = base.friction_at(speed)

	var best: SurfaceProfile = null
	var best_weight: float = 0.0
	var best_priority: int = -2147483648
	for zone in _zones:
		if zone.priority < best_priority:
			continue
		# The weight starts with a bounds check: far zones cost almost nothing.
		var weight: float = zone.weight_at(point)
		if weight <= 0.0:
			continue
		var zone_profile: SurfaceProfile = zone.active_profile(conditions)
		if zone_profile == null:
			continue
		if zone.priority > best_priority or weight > best_weight:
			best = zone_profile
			best_weight = weight
			best_priority = zone.priority

	if best == null:
		sample.profile = base
		sample.friction = base_friction
		sample.rolling = base.rolling_resistance_multiplier
		return
	sample.profile = best if best_weight >= 0.5 else base
	sample.friction = lerpf(base_friction, best.friction_at(speed), best_weight)
	sample.rolling = lerpf(base.rolling_resistance_multiplier, best.rolling_resistance_multiplier, best_weight)


static func _default_profile() -> SurfaceProfile:
	if _dry == null:
		_dry = SurfaceProfile.new()
	return _dry


## Clears the conditions and every registered zone (tests and scene changes).
static func reset() -> void:
	conditions = null
	terrain_surfaces = null
	_zones.clear()
