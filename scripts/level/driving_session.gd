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

var _arduino: ArduinoLink
var _with_hud: bool
var _hud: Node
## Where the world's own car stood (used when the level gives no spawn).
var _fallback_spawn := Transform3D.IDENTITY


## Builds the session. `existing_world` is a world that is already
## instantiated (or running: F6 on a map); otherwise the level's world scene
## is instantiated and the caller adds `world` to the tree.
static func create(source: Level, vehicle: VehiclePreset = null, road: RoadConditions = null,
		arduino: ArduinoLink = null, with_hud: bool = true, existing_world: Node3D = null) -> DrivingSession:
	var session := DrivingSession.new()
	session.level = source
	session.preset = vehicle if vehicle != null else source.recommended_vehicle
	if session.preset == null:
		session.preset = load(DEFAULT_PRESET)
	session.conditions = road if road != null else source.conditions
	session._arduino = arduino
	session._with_hud = with_hud
	if existing_world == null:
		SurfaceResolver.reset()
	SurfaceResolver.conditions = session.conditions

	session.world = existing_world if existing_world != null else source.world_scene.instantiate() as Node3D
	for old in session.world.find_children("*", "", true, false):
		if not is_instance_valid(old):
			continue # freed with its parent
		if old is Car and session._fallback_spawn == Transform3D.IDENTITY:
			session._fallback_spawn = RouteTracker.world_transform(old as Node3D)
		if old is Car or old is ArduinoLink or old.scene_file_path == HUD_SCENE:
			old.get_parent().remove_child(old)
			old.free()
	var weather: Array[Node] = session.world.find_children("*", "WorldConditions", true, false)
	if weather.is_empty():
		var conditions_node := WorldConditions.new()
		conditions_node.name = "WorldConditions"
		session.world.add_child(conditions_node)
	elif session.world.is_inside_tree():
		(weather[0] as WorldConditions).apply(session.conditions)
	session._populate()
	return session


## Starts the attempt again in the same world: a new car at the spawn point
## and a new runner (its props and traffic with it). Nothing is loaded.
func restart() -> void:
	for node: Node in [runner, _hud, car]:
		if node != null:
			world.remove_child(node)
			node.free()
	_populate()


## The parts of a drive that belong to one attempt: car, dashboard, runner.
func _populate() -> void:
	car = preset.instantiate_car()
	car.name = "Car"
	car.arduino = _arduino
	if level.traction_control != Level.Assist.KEEP:
		car.tcs_enabled = level.traction_control == Level.Assist.ON
	car.transform = _spawn_transform()
	world.add_child(car)
	_center_terrain_on(car.get_node("Camera3D") as Camera3D)
	if _with_hud:
		_hud = (load(HUD_SCENE) as PackedScene).instantiate()
		_hud.set(&"car", car)
		world.add_child(_hud)
	runner = LevelRunner.new()
	runner.setup(level, car, world)
	world.add_child(runner)


## Terrain3D draws full detail around one node and coarser rings further out.
## Left alone it looks for the active camera itself, and stops updating for
## good after a tick without one: a map run on its own (F6) has no car yet, so
## the detail stayed centred on the world origin and the terrain got coarser
## the further the car drove. Every new car hands over its camera instead
## (as clipmap_target, which also starts the updates again; set_camera() alone
## does not).
func _center_terrain_on(camera: Camera3D) -> void:
	if not world.is_inside_tree():
		# Terrain3D asks the node where it is straight away.
		world.ready.connect(_center_terrain_on.bind(camera), CONNECT_ONE_SHOT)
		return
	for terrain in world.find_children("*", "Terrain3D", true, false):
		terrain.set(&"clipmap_target", camera)


## On the level route; a level without a route starts where the world's own
## car stood, if it had one.
func _spawn_transform() -> Transform3D:
	var path: Path3D = RouteTracker.find_path(world, level.route)
	if path == null or (level.route == &"" and _fallback_spawn != Transform3D.IDENTITY):
		return _fallback_spawn
	var frame: Transform3D = RouteTracker.frame_at(path, level.spawn_s, level.spawn_lateral)
	frame.origin.y += SPAWN_LIFT
	return frame


