class_name RoadConditions
extends Resource
## The weather and road state of a drive: which SurfaceProfile each ground
## material becomes, what the map's hazard spots turn into, and how the world
## should look (rain, snow cover, fog).
##
## Ground colliders carry a material key in their "surface" metadata ("asphalt",
## "concrete", "gravel", "grass"...). `surfaces` maps those keys to profiles.
## Maps also mark hazard-prone spots (SurfaceZone.spot_tag: "bridge", "shade",
## "puddle"...); `spot_surfaces` decides what each spot becomes in this weather,
## so one map gives puddles in the rain and black ice on a cold morning.
## Missing keys fall back to `parent`, so a condition only lists what changes.

enum Weather { CLEAR, RAIN, SNOW }

@export var id: String = "dry"
@export var display_name: String = "맑음 · 마른 노면"
## Ground material key -> profile.
@export var surfaces: Dictionary[String, SurfaceProfile] = {}
## Map hazard-spot tag -> profile. A spot with no entry stays inactive.
@export var spot_surfaces: Dictionary[String, SurfaceProfile] = {}
## Looked up for keys this condition does not list.
@export var parent: RoadConditions
## Used when no condition in the chain lists the key.
@export var fallback_surface: SurfaceProfile

@export_group("Look")
@export var weather: Weather = Weather.CLEAR
## Road wetness for the road shader: 0 dry, 1 soaked with standing water.
@export_range(0.0, 1.0, 0.01) var wetness: float = 0.0
## Snow lying on the verges and roadside: 0 none, 1 fully white.
@export_range(0.0, 1.0, 0.01) var snow_cover: float = 0.0
## Snow packed onto the road surface itself.
@export_range(0.0, 1.0, 0.01) var road_snow: float = 0.0
@export_range(0.0, 0.05, 0.0005) var fog_density: float = 0.0
## Precipitation particles per second around the camera (rain or snow).
@export_range(0.0, 20000.0, 10.0) var precipitation_rate: float = 0.0
## Sun strength as a fraction of the map's clear-day sun (its DirectionalLight3D
## energy as saved in the scene). Overcast and snowy days are dimmer; the sky
## then supplies more of the light (see WorldConditions).
@export_range(0.0, 1.5, 0.01) var sun_energy: float = 1.0
@export var sky_top_color: Color = Color(0.36, 0.52, 0.78)
@export var sky_horizon_color: Color = Color(0.68, 0.74, 0.82)


## Ground material key -> profile, as resolved through the parent chain
## (wheels ask every tick).
var _resolved: Dictionary[StringName, SurfaceProfile] = {}


## Profile for a ground material key: this condition's, else the parent
## chain's, else the first fallback_surface in the chain.
func surface_for(key: StringName) -> SurfaceProfile:
	if not _resolved.has(key):
		var found: SurfaceProfile = null
		var fallback: SurfaceProfile = null
		var node: RoadConditions = self
		while node != null:
			if found == null:
				found = node.surfaces.get(String(key))
			if fallback == null:
				fallback = node.fallback_surface
			node = node.parent
		_resolved[key] = found if found != null else fallback
	return _resolved[key]


## Profile for a hazard-spot tag, following the parent chain; null = inactive.
func spot_surface(tag: StringName) -> SurfaceProfile:
	var node: RoadConditions = self
	while node != null:
		if node.spot_surfaces.has(String(tag)):
			return node.spot_surfaces[String(tag)]
		node = node.parent
	return null
