class_name SurfaceResolver
extends RefCounted
## Decides what each tyre is standing on. Static, so wheels, tests and tools can
## use it without an autoload.
##
## 1. The ground collider's "surface" metadata names a material key
##    (no metadata = "asphalt"). The active RoadConditions maps the key to a
##    SurfaceProfile, so the same map can be dry, wet or snowy.
## 2. SurfaceZones (puddles, ice patches) override that where they lie, blended
##    in across their feathered edge; where zones overlap, the one the tyre is
##    furthest into wins.

const SURFACE_META := &"surface"
const DEFAULT_KEY := &"asphalt"

## Maps Terrain3D texture ids to surface keys (grass, gravel, ...); set by the
## world (TerrainSurfaces node) while it is in the tree.
static var terrain_surfaces: TerrainSurfaces

## Weather and road state of the current drive. Null = built-in dry asphalt.
static var conditions: RoadConditions:
	set(value):
		conditions = value
		_active_stale = true
## Every SurfaceZone in the tree.
static var zones: Array[SurfaceZone] = []
## The zones that apply a profile under the current conditions (on a dry day
## most spots are nothing): the only ones a tyre has to look at.
static var _active: Array[SurfaceZone] = []
static var _active_stale: bool = true
## Built-in dry asphalt.
static var _dry := SurfaceProfile.new()


static func register_zone(zone: SurfaceZone) -> void:
	zones.append(zone)
	_active_stale = true


static func unregister_zone(zone: SurfaceZone) -> void:
	zones.erase(zone)
	_active_stale = true


## Material key of a ground collider at `point` (the painted terrain texture
## there, for Terrain3D).
static func material_key(collider: Object, point: Vector3) -> StringName:
	if collider == null:
		return DEFAULT_KEY
	# Terrain3D reports itself (or its collision body) as the collider: the
	# painted texture under the contact decides the surface.
	if terrain_surfaces != null and terrain_surfaces.owns(collider):
		return terrain_surfaces.key_at(point)
	# Road Generator tags its colliders with `true`: paved road, like no tag.
	var value: Variant = collider.get_meta(SURFACE_META, true)
	return DEFAULT_KEY if value is bool else StringName(value)


## Fills `sample` with the surface at a contact point on `collider`, for a tyre
## moving at `speed` m/s over the ground.
static func resolve(collider: Object, point: Vector3, speed: float, sample: SurfaceSample) -> void:
	var key: StringName = material_key(collider, point)
	var base: SurfaceProfile = conditions.surface_for(key) if conditions != null else null
	if base == null:
		base = _dry
	var base_friction: float = base.friction_at(speed)

	var best: SurfaceProfile = null
	var best_weight: float = 0.0
	if _active_stale:
		_active = zones.filter(func(zone: SurfaceZone) -> bool: return zone.active_profile(conditions) != null)
		_active_stale = false
	for zone in _active:
		# Cheap reject: this runs for every tyre of every car each tick, and
		# nearly all zones are far away.
		if not zone.bounds.has_point(point):
			continue
		var weight: float = zone.weight_at(point)
		if weight > best_weight:
			best = zone.active_profile(conditions)
			best_weight = weight

	if best == null:
		sample.profile = base
		sample.friction = base_friction
		sample.rolling = base.rolling_resistance_multiplier
		return
	sample.profile = best if best_weight >= 0.5 else base
	sample.friction = lerpf(base_friction, best.friction_at(speed), best_weight)
	sample.rolling = lerpf(base.rolling_resistance_multiplier, best.rolling_resistance_multiplier, best_weight)


## Clears the conditions and every registered zone (tests and scene changes).
static func reset() -> void:
	conditions = null
	terrain_surfaces = null
	zones.clear()
