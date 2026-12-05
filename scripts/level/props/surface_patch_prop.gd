class_name SurfacePatchProp
extends LevelProp
## A surface patch along the level route for this level only: an ice strip
## round a bend, a lane-wide puddle, a skid pan. Uses PathSurfaceZone, so it
## follows the curve of the road. How visible it is comes from the profile's
## zone_visibility (black ice is faint, a puddle is plain to see).

@export var profile: SurfaceProfile
## Alternatively a hazard-spot tag resolved by the road conditions.
@export var spot_tag: StringName = &""
@export var from_s: float = 0.0
@export var to_s: float = 30.0
@export var lateral: float = 0.0
@export var half_width: float = 4.0
@export var feather: float = 1.5
@export var priority: int = 10
@export var show_visual: bool = true


func build(runner: LevelRunner, parent: Node3D) -> void:
	var zone := PathSurfaceZone.new()
	zone.name = "Patch_%s_%d" % [profile.id if profile != null else String(spot_tag), int(from_s)]
	zone.profile = profile
	zone.spot_tag = spot_tag
	zone.path = runner.route.path
	zone.from_m = from_s
	zone.to_m = to_s
	zone.lateral_offset = lateral
	zone.half_width = half_width
	zone.feather = feather
	zone.priority = priority
	zone.show_visual = show_visual
	parent.add_child(zone)
