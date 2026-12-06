extends Node
## Scene router (autoload "Game"). The menu asks it to start a level with a car
## and road conditions; it shows a loading screen, loads the level's world in
## the background, assembles the drive (DrivingSession), adds the level HUD and
## swaps the scene. During a drive Esc opens the pause menu (settings, restart,
## back to the menu). It also keeps the best result of each level and the
## player's settings. The steering-wheel link lives here so it stays connected
## across scene changes.

signal level_started(session: DrivingSession)

const MENU_SCENE_PATH := "res://scenes/menu/main_menu.tscn"
const PROGRESS_PATH := "user://progress.cfg"
## Frames the loading screen stays up over the new world: the car settles on
## its springs and the first views compile their shaders behind it.
const SETTLE_FRAMES := 30

var arduino: ArduinoLink
var current_level: Level = null
var current_preset: VehiclePreset = null
var current_conditions: RoadConditions = null
var session: DrivingSession = null
var settings: GameSettings = GameSettings.new()
## Time-trial top tens.
var lap_records := LapRecords.new()
## Graphics preset (GraphicsQuality.Quality), saved with the settings.
var graphics_quality: GraphicsQuality.Quality = GraphicsQuality.Quality.HIGH:
	set = set_graphics_quality

var _progress := ConfigFile.new()
var _loading: bool = false
var _pause_menu: PauseMenu = null
## The last world scene, kept loaded so a restart does not read it again.
var _world_cache: Dictionary[String, PackedScene] = {}


func _ready() -> void:
	settings = GameSettings.load_from_disk()
	arduino = ArduinoLink.new()
	arduino.name = "ArduinoLink"
	settings.apply_to_wheel(arduino)
	arduino.connect_failed.connect(func() -> void: _save_wheel_enabled(false))
	add_child(arduino)
	_progress.load(PROGRESS_PATH)
	graphics_quality = settings.graphics
	HeadCamera.strength = settings.camera_shake


func set_graphics_quality(level: GraphicsQuality.Quality) -> void:
	graphics_quality = level
	if not is_inside_tree():
		return
	GraphicsQuality.apply_viewport(get_viewport(), level)
	if session != null and is_instance_valid(session.world):
		GraphicsQuality.apply_tree(session.world, level)
	if settings.graphics != level:
		settings.graphics = level
		settings.save()


## Sets the driver's-eye camera sway (0 = off, 1 = default); `save` writes the
## settings file (a slider passes false while dragging and saves at the end).
func set_camera_shake(amount: float, save: bool = true) -> void:
	HeadCamera.strength = amount
	settings.camera_shake = amount
	if save:
		settings.save()


## Uses another serial port for the wheel ("" = find the Arduino) and saves it.
func set_wheel_port(port: String) -> void:
	settings.arduino_port = port
	settings.wheel_enabled = true
	settings.save()
	arduino.reconnect(port)


## Switches the wheel on (try to connect; off again if that fails) or off.
func set_wheel_enabled(on: bool) -> void:
	arduino.enabled = on
	_save_wheel_enabled(on)


func _save_wheel_enabled(on: bool) -> void:
	if settings.wheel_enabled != on:
		settings.wheel_enabled = on
		settings.save()


## Makes the wheel's current position straight ahead, and saves it.
func calibrate_wheel_center() -> bool:
	if not arduino.calibrate_center():
		return false
	settings.steering_raw_center = arduino.steering_raw_center
	settings.save()
	return true




## Starts a level behind a loading screen. `preset` and `conditions` override
## the level's recommended car and weather (null = use the level's).
## Emits level_started when the drive is on screen.
func start_level(level: Level, preset: VehiclePreset = null, conditions: RoadConditions = null) -> void:
	if level == null or (level.world_path == "" and level.world_scene == null):
		push_error("Game.start_level: level or its world is missing")
		return
	if _loading:
		return
	_loading = true
	_close_pause_menu()
	var tip: String = level.tips[randi() % level.tips.size()] if not level.tips.is_empty() else ""
	var screen := LoadingScreen.new(level.title, tip)
	get_tree().root.add_child(screen)
	# Let the cover draw before the heavy work starts.
	await get_tree().process_frame
	await get_tree().process_frame
	_free_current_scene()
	current_level = level
	current_preset = preset
	current_conditions = conditions

	screen.set_progress(0.05, "월드 불러오는 중")
	var world: PackedScene = await _load_world(level, screen)
	if world == null:
		push_error("Game.start_level: cannot load %s" % level.world_path)
		screen.queue_free()
		_loading = false
		go_to_menu()
		return
	screen.set_progress(0.8, "차량과 코스 준비 중")
	await get_tree().process_frame
	var by_path: bool = level.world_path != ""
	if by_path:
		level.world_scene = world # the session instantiates it; don't keep it on the level
	session = DrivingSession.create(level, preset, conditions, arduino)
	if by_path:
		level.world_scene = null
	var hud := LevelHud.new()
	hud.session = session
	hud.records = lap_records
	hud.pause_requested.connect(toggle_pause)
	hud.menu_requested.connect(go_to_menu)
	hud.restart_requested.connect(restart_level)
	hud.finished.connect(_record_result)
	session.world.add_child(hud)
	GraphicsQuality.apply_tree(session.world, graphics_quality)
	get_tree().root.add_child(session.world)
	get_tree().current_scene = session.world
	screen.set_progress(0.9, "화면 준비 중")
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
	screen.finish()
	hud.shown()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_loading = false
	level_started.emit(session)


## Reloads the current level with the same car and weather (retry).
func restart_level() -> void:
	if current_level != null:
		start_level(current_level, current_preset, current_conditions)


func go_to_menu() -> void:
	_close_pause_menu()
	var menu: Node = (load(MENU_SCENE_PATH) as PackedScene).instantiate()
	current_level = null
	session = null
	_swap_scene(menu)
	SurfaceResolver.reset()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func is_paused() -> bool:
	return _pause_menu != null


## Opens or closes the pause menu over the drive.
func toggle_pause() -> void:
	if _pause_menu != null:
		_close_pause_menu()
		return
	if session == null or _loading:
		return
	get_tree().paused = true
	arduino.send_force(0.0) # the car stops updating the wheel motor
	_pause_menu = PauseMenu.new(session.car)
	_pause_menu.resume_requested.connect(_close_pause_menu)
	_pause_menu.restart_requested.connect(restart_level)
	_pause_menu.menu_requested.connect(go_to_menu)
	get_tree().root.add_child(_pause_menu)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_pause_menu() -> void:
	if _pause_menu != null:
		_pause_menu.queue_free()
		_pause_menu = null
		if session != null:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_tree().paused = false


## Loads the level's world on a background thread, reporting progress.
func _load_world(level: Level, screen: LoadingScreen) -> PackedScene:
	var path: String = level.world_path
	if path == "":
		return level.world_scene # set directly (tests)
	if _world_cache.has(path):
		return _world_cache[path]
	if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
		return null
	var progress: Array = []
	while true:
		var status := ResourceLoader.load_threaded_get_status(path, progress)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			break
		if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return null
		screen.set_progress(0.05 + 0.7 * float(progress[0]))
		await get_tree().process_frame
	var world := ResourceLoader.load_threaded_get(path) as PackedScene
	_world_cache.clear() # keep only the latest world
	_world_cache[path] = world
	return world


func _free_current_scene() -> void:
	var old_scene: Node = get_tree().current_scene
	if old_scene != null:
		get_tree().root.remove_child(old_scene)
		old_scene.free()
	SurfaceResolver.reset()


## Best stars and score so far for a level id.
func best_result(level_id: String) -> Dictionary:
	return {
		"stars": int(_progress.get_value(level_id, "stars", 0)),
		"score": int(_progress.get_value(level_id, "score", 0)),
		"time": float(_progress.get_value(level_id, "time", 0.0)),
	}


func _record_result(passed: bool) -> void:
	if not passed or session == null or session.level.time_trial:
		return
	var runner: LevelRunner = session.runner
	var level_id: String = session.level.id
	var best: Dictionary = best_result(level_id)
	if runner.stars > best.stars or (runner.stars == best.stars and runner.score > best.score):
		_progress.set_value(level_id, "stars", runner.stars)
		_progress.set_value(level_id, "score", runner.score)
		_progress.set_value(level_id, "time", runner.elapsed)
		_progress.save(PROGRESS_PATH)


func _swap_scene(scene: Node) -> void:
	# Deferred so it is safe to call from a button press or during startup.
	_do_swap.call_deferred(scene)


func _do_swap(scene: Node) -> void:
	var old_scene: Node = get_tree().current_scene
	if old_scene != null:
		get_tree().root.remove_child(old_scene)
		old_scene.queue_free()
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene
