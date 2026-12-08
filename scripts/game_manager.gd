extends Node
## Scene router (autoload "Game"). The menu asks it to start a level with a car
## and road conditions; it shows a loading screen, loads the level's world in
## the background, assembles the drive (DrivingSession), adds the level HUD and
## swaps the scene. During a drive Esc opens the pause menu (settings, restart,
## back to the menu, quit); a restart keeps the world and only replaces the car and
## the level's own things, so it is instant. A map run on its own from the
## editor (F6) becomes its free-drive level. It also keeps the best result of
## each level and the player's settings. The steering-wheel link lives here so
## it stays connected across scene changes.

const MENU_SCENE_PATH := "res://scenes/menu/main_menu.tscn"
const PROGRESS_PATH := "user://progress.cfg"
## Frames the loading screen stays up over the new world: the car settles on
## its springs and the first views compile their shaders behind it.
const SETTLE_FRAMES := 30
const WHEEL_TUNING_PATH := "res://scenes/tuning/wheel_tuning.tscn"
## Least time between two "wheel protected" notices on the HUD.
const PROTECT_NOTICE_MSEC := 8000

var arduino: ArduinoLink
var session: DrivingSession = null
var settings := GameSettings.load_from_disk()
## Time-trial top tens.
var lap_records := LapRecords.new()

var _progress := ConfigFile.new()
var _loading: bool = false
var _pause_menu: PauseMenu = null
var _level_hud: LevelHud = null
var _protect_notice_msec: int = -PROTECT_NOTICE_MSEC


func _ready() -> void:
	arduino = ArduinoLink.new()
	arduino.name = "ArduinoLink"
	settings.apply_to_wheel(arduino)
	arduino.connected.connect(func(_port: String) -> void: _notify("핸들이 연결되었습니다", "info"))
	arduino.disconnected.connect(func(_port: String) -> void:
		_notify("핸들 연결이 끊겼습니다 — 키보드로 조작합니다", "danger"))
	arduino.motor_protected.connect(_on_motor_protected)
	add_child(arduino)
	_progress.load(PROGRESS_PATH)
	GraphicsQuality.apply_viewport(get_viewport(), settings.graphics)
	_apply_window_mode()
	HeadCamera.strength = settings.camera_shake
	_drive_edited_map.call_deferred()


## F6 on a map in the editor runs that scene alone: drive it as its free-drive
## level, with the wheel, the HUD and the pause menu.
func _drive_edited_map() -> void:
	var scene := get_tree().current_scene as Node3D
	if scene == null:
		return
	for level in LevelCatalog.all():
		if level.is_free_drive() and level.world_path == scene.scene_file_path:
			session = DrivingSession.create(level, null, null, arduino, true, scene)
			_add_level_hud()
			GraphicsQuality.apply_tree(scene, settings.graphics)
			_drive_shown()
			return


## Applies a graphics preset now and saves it with the settings.
func set_graphics_quality(quality: GraphicsQuality.Quality) -> void:
	settings.graphics = quality
	settings.save()
	GraphicsQuality.apply_viewport(get_viewport(), quality)
	if session != null:
		GraphicsQuality.apply_tree(session.world, quality)


## Full screen or a window, saved with the settings.
func set_fullscreen(on: bool) -> void:
	settings.fullscreen = on
	settings.save()
	_apply_window_mode()


func _apply_window_mode() -> void:
	# The editor's embedded game window cannot change mode.
	if not get_window().is_embedded():
		get_window().mode = Window.MODE_EXCLUSIVE_FULLSCREEN if settings.fullscreen else Window.MODE_WINDOWED


func _on_motor_protected() -> void:
	# Hard cornering can trip the guard again and again: say it now and then.
	var now: int = Time.get_ticks_msec()
	if now - _protect_notice_msec > PROTECT_NOTICE_MSEC:
		_protect_notice_msec = now
		_notify("핸들 보호 — 큰 힘을 줄였습니다", "warning")


## Shows a notice on the drive's HUD (nothing outside a drive).
func _notify(text: String, kind: String) -> void:
	if _level_hud != null:
		_level_hud.notify(text, kind)


## Changes one of GameSettings.DRIVING_KEYS, on the car being driven too, and
## saves it.
func set_driving(key: String, on: bool) -> void:
	settings.set(key, on)
	settings.save()
	if session != null:
		settings.apply_to_car(session.car)


## Sets the driver's-eye camera sway (0 = off, 1 = default). Not saved here:
## the settings panel's slider calls this while dragging and saves at the end.
func set_camera_shake(amount: float) -> void:
	HeadCamera.strength = amount
	settings.camera_shake = amount


## Uses another serial port for the wheel ("" = find the Arduino) and saves it.
func set_wheel_port(port: String) -> void:
	settings.arduino_port = port
	settings.wheel_enabled = true
	settings.save()
	arduino.reconnect(port)


## Switches the wheel on (try to connect) or off, and saves the choice. A
## connection that fails switches the link off for this run only.
func set_wheel_enabled(on: bool) -> void:
	arduino.enabled = on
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
func start_level(level: Level, preset: VehiclePreset = null, conditions: RoadConditions = null) -> void:
	if level == null or level.world_path == "":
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

	screen.set_progress(0.05, "월드 불러오는 중")
	var world: PackedScene = await _load_world(level.world_path, screen)
	if world == null:
		push_error("Game.start_level: cannot load %s" % level.world_path)
		screen.queue_free()
		_loading = false
		go_to_menu()
		return
	screen.set_progress(0.8, "차량과 코스 준비 중")
	await get_tree().process_frame
	var scene := world.instantiate() as Node3D
	session = DrivingSession.create(level, preset, conditions, arduino, true, scene)
	_add_level_hud()
	GraphicsQuality.apply_tree(scene, settings.graphics)
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene
	screen.set_progress(0.9, "화면 준비 중")
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
	screen.finish()
	_loading = false
	_drive_shown()


## For each new car of the session (a restart replaces it): the player's
## driving choices and the level HUD.
func _add_level_hud() -> void:
	settings.apply_to_car(session.car)
	_level_hud = LevelHud.new()
	_level_hud.session = session
	_level_hud.records = lap_records
	_level_hud.pause_requested.connect(toggle_pause)
	_level_hud.menu_requested.connect(go_to_menu)
	_level_hud.restart_requested.connect(restart_level)
	_level_hud.finished.connect(_record_result)
	session.world.add_child(_level_hud)


func _drive_shown() -> void:
	_level_hud.shown()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Starts the current level again with the same car and weather, in the world
## that is already loaded.
func restart_level() -> void:
	if session != null and not _loading:
		_restart.call_deferred() # the request comes from the HUD being replaced


func _restart() -> void:
	_close_pause_menu()
	_level_hud.free()
	session.restart()
	_add_level_hud()
	_drive_shown()


func go_to_menu() -> void:
	_close_pause_menu()
	var menu: Node = (load(MENU_SCENE_PATH) as PackedScene).instantiate()
	session = null
	_level_hud = null
	_swap_scene(menu)
	SurfaceResolver.reset()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## Opens the wheel tuning screen (from the menu's settings).
func open_wheel_tuning() -> void:
	_swap_scene((load(WHEEL_TUNING_PATH) as PackedScene).instantiate())


## Opens or closes the pause menu over the drive.
func toggle_pause() -> void:
	if _pause_menu != null:
		_close_pause_menu()
		return
	if session == null or _loading:
		return
	get_tree().paused = true
	arduino.stop_motor() # the car stops updating the wheel motor
	_pause_menu = PauseMenu.new(session.car)
	_pause_menu.resume_requested.connect(_close_pause_menu)
	_pause_menu.restart_requested.connect(restart_level)
	_pause_menu.menu_requested.connect(go_to_menu)
	_pause_menu.quit_requested.connect(get_tree().quit)
	get_tree().root.add_child(_pause_menu)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_pause_menu() -> void:
	if _pause_menu != null:
		_pause_menu.queue_free()
		_pause_menu = null
		if session != null:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	get_tree().paused = false


## Loads a world scene on a background thread, reporting progress.
func _load_world(path: String, screen: LoadingScreen) -> PackedScene:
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
	return ResourceLoader.load_threaded_get(path) as PackedScene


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
	}


func _record_result(passed: bool) -> void:
	if not passed or session.level.time_trial:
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
