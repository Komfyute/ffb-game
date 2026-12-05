class_name DrivingSession
extends RefCounted
## Assembles a drive: the level's world with the chosen car at the spawn point,
## the road conditions, the dashboard HUD, the weather visuals and the
## LevelRunner. Used by Game and by the headless tests, so both run the same setup.
##
## Worlds may come with their own Car, HUD or ArduinoLink (the Marina Bay track
## does, for standalone testing); those are removed and the old car's place is
## used as the spawn point when the level gives none.

const HUD_SCENE := "res://scenes/hud/hud.tscn"
const DEFAULT_PRESET := "res://resources/vehicles/sedan.tres"
## Spawn height above the route (m): the car settles onto its springs from here.
const SPAWN_LIFT := 0.12

var world: Node3D
var car: Car
var runner: LevelRunner
var level: Level
var preset: VehiclePreset
var conditions: RoadConditions


## Builds the session. Nothing is in the scene tree yet; add `world` to it.
static func create(source: Level, vehicle: VehiclePreset = null, road: RoadConditions = null,
		arduino: ArduinoLink = null, with_hud: bool = true) -> DrivingSession:
	var session := DrivingSession.new()
	session.level = source
	session.preset = vehicle if vehicle != null else source.recommended_vehicle
	if session.preset == null:
		session.preset = load(DEFAULT_PRESET)
	session.conditions = road if road != null else source.conditions
	SurfaceResolver.reset()
	SurfaceResolver.conditions = session.conditions

	session.world = source.world_scene.instantiate() as Node3D
	var fallback_spawn: Transform3D = Transform3D.IDENTITY
	var had_car := false
	var stale: Array[Node] = []
	for old in session.world.find_children("*", "", true, false):
		if old is Car:
			if not had_car:
				fallback_spawn = session._local_to_world(old as Node3D)
			had_car = true
			stale.append(old)
		elif old is ArduinoLink or old.scene_file_path == HUD_SCENE:
			stale.append(old)
	for old in stale:
		if is_instance_valid(old) and old.get_parent() != null:
			old.get_parent().remove_child(old)
			old.free()

	session.car = session.preset.instantiate_car()
	session.car.name = "Car"
	session.car.arduino = arduino
	if source.traction_control != Level.Assist.KEEP:
		session.car.tcs_enabled = source.traction_control == Level.Assist.ON
	session.car.transform = session._spawn_transform(fallback_spawn if had_car else Transform3D.IDENTITY)
	session.world.add_child(session.car)

	if with_hud:
		var hud: Node = (load(HUD_SCENE) as PackedScene).instantiate()
		hud.set(&"car", session.car)
		session.world.add_child(hud)
	if session.world.find_children("*", "WorldConditions", true, false).is_empty():
		var weather := WorldConditions.new()
		weather.name = "WorldConditions"
		session.world.add_child(weather)

	session.runner = LevelRunner.new()
	session.runner.setup(source, session.car, session.world)
	session.world.add_child(session.runner)
	return session


func _spawn_transform(fallback: Transform3D) -> Transform3D:
	if level.spawn_marker != &"":
		var marker: Node = world.find_child(String(level.spawn_marker), true, false)
		if marker is Node3D:
			return _local_to_world(marker as Node3D)
		push_warning("DrivingSession: spawn marker '%s' not found" % level.spawn_marker)
	var path: Path3D = _find_path(level.route)
	if path != null and (level.route != &"" or fallback == Transform3D.IDENTITY):
		var frame: Transform3D = RouteTracker.frame_at(path, level.spawn_s, level.spawn_lateral)
		frame.origin.y += SPAWN_LIFT
		return frame
	return fallback


## Global transform of a node in a world that is not in the tree yet.
func _local_to_world(node: Node3D) -> Transform3D:
	var xform: Transform3D = node.transform
	var parent: Node = node.get_parent()
	while parent != null and parent != world:
		if parent is Node3D:
			xform = (parent as Node3D).transform * xform
		parent = parent.get_parent()
	return xform


func _find_path(route_name: StringName) -> Path3D:
	if route_name != &"":
		var named: Node = world.find_child(String(route_name), true, false)
		if named is Path3D:
			return named
	var paths: Array[Node] = world.find_children("*", "Path3D", true, false)
	return paths.front() if not paths.is_empty() else null
