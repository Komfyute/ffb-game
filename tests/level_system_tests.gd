extends SceneTree
## Headless checks for the level system's building blocks: telemetry maths,
## vehicle presets, surface resolution (conditions, spots, zones, aquaplaning),
## black ice on a real bridge, the briefing hold, and the Game → level → menu flow.
##   godot --headless --fixed-fps 60 -s res://tests/level_system_tests.gd

var _failures: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)


func _run() -> void:
	_test_telemetry_math()
	_test_presets()
	_test_level_files()
	_test_conditions()
	_test_lap_records()
	await _test_zones()
	await _test_black_ice_bridge()
	await _test_briefing_and_flow()
	await _test_time_trial_flow()
	if _failures == 0:
		print("Level system tests passed")
	quit(1 if _failures > 0 else 0)


func _test_telemetry_math() -> void:
	_check(is_equal_approx(VehicleTelemetry.body_slip_angle(10.0, 10.0), atan2(10.0, 10.0)), "body_slip_angle is wrong")
	_check(is_equal_approx(VehicleTelemetry.body_slip_angle(0.0, 5.0), 0.0), "body_slip_angle should be 0 at rest")
	var yaw := VehicleTelemetry.neutral_yaw_rate(20.0, deg_to_rad(5.0), 2.578)
	_check(is_equal_approx(yaw, 20.0 * tan(deg_to_rad(5.0)) / 2.578), "neutral_yaw_rate is wrong")
	_check(is_equal_approx(VehicleTelemetry.utilization(3.0, 4.0, 3.0, 4.0), sqrt(2.0)), "utilization (combined) is wrong")


func _test_presets() -> void:
	var presets := VehicleCatalog.all()
	_check(presets.size() >= 3, "expected at least 3 vehicle presets")
	var ids: Array[String] = []
	for preset in presets:
		_check(not ids.has(preset.id), "duplicate preset id %s" % preset.id)
		ids.append(preset.id)
		var car: Car = preset.instantiate_car()
		var front_driven := false
		var rear_driven := false
		for child in car.get_children():
			if not child is Wheel:
				continue
			var wheel: Wheel = child
			var is_front: bool = wheel.is_steer
			if wheel.is_drive:
				front_driven = front_driven or is_front
				rear_driven = rear_driven or not is_front
		match preset.drive_layout:
			VehiclePreset.Drive.FWD:
				_check(front_driven and not rear_driven, "%s should be FWD" % preset.id)
			VehiclePreset.Drive.RWD:
				_check(rear_driven and not front_driven, "%s should be RWD" % preset.id)
			VehiclePreset.Drive.AWD:
				_check(rear_driven and front_driven, "%s should be AWD" % preset.id)
		_check(is_equal_approx(car.mass, preset.total_mass()), "%s: mass not applied" % preset.id)
		_check(not preset.spec_text().is_empty(), "%s: empty spec text" % preset.id)
		car.free()


## Every level file loads and is complete (the catalog skips broken ones).
func _test_level_files() -> void:
	var count: int = 0
	for path in ResourceUtil.list_resources(LevelCatalog.FOLDER):
		var level := load(path) as Level
		_check(level != null, "%s does not load as a Level" % path)
		if level != null:
			var problems: PackedStringArray = level.validate()
			_check(problems.is_empty(), "%s: %s" % [path, ", ".join(problems)])
			count += 1
	_check(count > 0 and LevelCatalog.all().size() == count, "catalog should list every level file")


func _test_conditions() -> void:
	var dry: RoadConditions = load("res://resources/conditions/dry.tres")
	var wet: RoadConditions = load("res://resources/conditions/wet.tres")
	var ice: RoadConditions = load("res://resources/conditions/black_ice.tres")
	_check(dry.surface_for(&"asphalt").friction_multiplier == 1.0, "dry asphalt should be full grip")
	_check(wet.surface_for(&"asphalt").friction_multiplier < 0.8, "wet asphalt should lose grip")
	_check(wet.surface_for(&"gravel") != null, "wet should fall back to its parent for gravel")
	_check(ice.surface_for(&"asphalt").friction_multiplier >= 0.9, "black-ice day: open road stays dry")
	_check(ice.spot_surface(&"bridge") != null and ice.spot_surface(&"bridge").friction_multiplier < 0.2, "black-ice day: bridges are icy")
	_check(dry.spot_surface(&"bridge") == null, "dry day: bridges are ordinary road")
	var puddle: SurfaceProfile = wet.spot_surface(&"puddle")
	_check(puddle != null and puddle.friction_at(25.0) < puddle.friction_at(10.0), "puddle should aquaplane at speed")


## Time-trial records keep the ten fastest laps, fastest first, and report
## where a new lap ranks.
func _test_lap_records() -> void:
	var path := "user://test_lap_records.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var records := LapRecords.new(path)
	_check(records.add("lap", 100.0, "car", "dry") == 1, "the first lap should rank first")
	_check(records.add("lap", 90.0, "car", "dry") == 1, "a faster lap should take first place")
	_check(records.add("lap", 95.0, "car", "dry") == 2, "a lap between two should rank second")
	for i in 8:
		records.add("lap", 101.0 + i, "car", "dry")
	_check(records.top("lap").size() == 10, "only ten laps should be kept")
	_check(records.add("lap", 200.0, "car", "dry") == 0, "a lap slower than the top ten should not rank")
	_check(records.add("lap", 99.0, "car", "dry") == 3, "a fast lap should push the slowest out")
	var reloaded: Array[Dictionary] = LapRecords.new(path).top("lap")
	_check(reloaded.size() == 10 and is_equal_approx(float(reloaded[0].time), 90.0) and is_equal_approx(float(reloaded[9].time), 106.0),
		"records should be saved fastest first")
	_check(LapRecords.format_time(83.4567) == "1:23.457", "lap time format, got %s" % LapRecords.format_time(83.4567))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_zones() -> void:
	SurfaceResolver.reset()
	SurfaceResolver.conditions = load("res://resources/conditions/black_ice.tres")
	var holder := Node3D.new()
	root.add_child(holder)
	var spot := BoxSurfaceZone.new()
	spot.spot_tag = &"bridge"
	spot.size = Vector2(10.0, 10.0)
	spot.feather = 2.0
	holder.add_child(spot)
	var patch := BoxSurfaceZone.new()
	patch.profile = load("res://resources/surfaces/gravel.tres")
	patch.priority = 5
	patch.size = Vector2(2.0, 2.0)
	patch.position = Vector3(3.0, 0.0, 0.0)
	holder.add_child(patch)
	await process_frame
	var sample := SurfaceSample.new()
	SurfaceResolver.resolve(null, Vector3.ZERO, 10.0, sample)
	_check(sample.friction < 0.2, "inside an ice spot the friction should be icy (%.2f)" % sample.friction)
	SurfaceResolver.resolve(null, Vector3(0, 0, 4.0), 10.0, sample)
	_check(sample.friction > 0.2 and sample.friction < 0.9, "feather edge should blend (%.2f)" % sample.friction)
	SurfaceResolver.resolve(null, Vector3(0, 0, 20.0), 10.0, sample)
	_check(is_equal_approx(sample.friction, 1.0), "outside zones the road is dry (%.2f)" % sample.friction)
	SurfaceResolver.resolve(null, Vector3(3.0, 0, 0), 10.0, sample)
	_check(sample.profile.id == "gravel", "higher-priority zone should win (got %s)" % sample.profile.id)
	SurfaceResolver.conditions = load("res://resources/conditions/dry.tres")
	SurfaceResolver.resolve(null, Vector3.ZERO, 10.0, sample)
	_check(is_equal_approx(sample.friction, 1.0), "a bridge spot on a dry day is plain road")
	holder.queue_free()
	await process_frame
	_check(SurfaceResolver.zones().is_empty(), "zones should unregister when freed")
	SurfaceResolver.reset()


## Black ice day on the ring road: only the bridge is icy, and full throttle
## there spins the wheels without the physics blowing up.
func _test_black_ice_bridge() -> void:
	var level := Level.new()
	level.id = "test_ice"
	level.category = "자유 주행"
	level.world_scene = load("res://scenes/world/driving_park.tscn")
	level.conditions = load("res://resources/conditions/black_ice.tres")
	level.route = &"route_ring"
	level.spawn_s = 1010.0
	level.spawn_lateral = 1.75
	var session := DrivingSession.create(level, load("res://resources/vehicles/sports.tres"), null, null, false)
	root.add_child(session.world)
	for i in 60:
		await physics_frame
	var wheel: Wheel = session.car.get_wheels()[0]
	_check(wheel.surface.friction < 0.2, "ring bridge should be icy on a black-ice day (%.2f)" % wheel.surface.friction)
	var pilot := CarControls.new()
	pilot.throttle = 1.0
	session.car.autopilot = pilot
	var spun := false
	for i in 120:
		await physics_frame
		if session.car.telemetry != null and session.car.telemetry.wheelspin:
			spun = true
	_check(spun, "full throttle on the icy bridge should spin the wheels")
	_check(is_finite(session.car.linear_velocity.length()), "velocity must stay finite on ice")
	session.world.queue_free()
	await process_frame

	level.spawn_s = 700.0
	session = DrivingSession.create(level, null, null, null, false)
	root.add_child(session.world)
	for i in 60:
		await physics_frame
	_check(session.car.get_wheels()[0].surface.friction > 0.9, "open ring road should be dry on a black-ice day")
	session.world.queue_free()
	await process_frame
	SurfaceResolver.reset()


## The real game flow: start a level through Game, hold during the briefing,
## start, then back to the menu.
func _test_briefing_and_flow() -> void:
	var game: Node = root.get_node_or_null("Game")
	_check(game != null, "Game autoload missing")
	if game == null:
		return
	var level: Level = load("res://resources/levels/basic_start_stop.tres")
	var started: Array[bool] = [false]
	game.level_started.connect(func(_s: DrivingSession) -> void: started[0] = true, CONNECT_ONE_SHOT)
	game.start_level(level, load("res://resources/vehicles/sedan_awd.tres"))
	_check(root.find_children("*", "LoadingScreen", false, false).size() == 1, "loading screen should cover the level change")
	var deadline: int = Time.get_ticks_msec() + 60000 # wall clock: --fixed-fps frames are fast
	while not started[0] and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(started[0], "level should start behind the loading screen")
	var session: DrivingSession = game.session
	_check(session != null and session.car.is_inside_tree(), "level scene should be running")
	var hud: LevelHud = null
	for child in session.world.get_children():
		if child is LevelHud:
			hud = child
	_check(hud != null, "level HUD missing")
	_check(not session.car.controls_enabled, "controls must be held during the briefing")
	_check(session.runner.state == LevelRunner.State.IDLE, "level must wait for the briefing")
	_check(session.preset.id == "sedan_awd", "chosen car should replace the recommended one")
	hud.start()
	await physics_frame
	_check(session.car.controls_enabled, "controls must unlock after start")
	_check(session.runner.is_running(), "level must run after start")
	# Esc pauses: the tree stops, the pause menu shows this car's assists.
	game.toggle_pause()
	await process_frame
	_check(paused and game.is_paused(), "pause should stop the game")
	_check(root.find_children("*", "PauseMenu", false, false).size() == 1, "pause menu missing")
	var elapsed: float = session.runner.elapsed
	for i in 10:
		await physics_frame
	_check(is_equal_approx(session.runner.elapsed, elapsed), "the level clock must stop while paused")
	game.toggle_pause()
	await process_frame
	_check(not paused and not game.is_paused(), "resume should unpause")
	game.go_to_menu()
	for i in 5:
		await process_frame
	_check(current_scene != null and current_scene.scene_file_path == "res://scenes/menu/main_menu.tscn", "should be back at the menu")
	_check(SurfaceResolver.zones().is_empty(), "menu should not keep surface zones")


## Time trial: no briefing, a 3-2-1 countdown with the car held, the clock
## starting at GO, and the finished lap ranked in the records.
func _test_time_trial_flow() -> void:
	var level: Level = load("res://resources/levels/time_trial_marina_bay.tres")
	var session := DrivingSession.create(level, null, null, null, false)
	var path := "user://test_lap_records.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var hud := LevelHud.new()
	hud.session = session
	hud.records = LapRecords.new(path)
	session.world.add_child(hud)
	root.add_child(session.world)
	for i in 30:
		await physics_frame
	_check(session.runner.state == LevelRunner.State.IDLE, "a time trial waits until it is on screen")
	hud.shown()
	# --fixed-fps 60: every frame is 1/60 s of game time.
	for i in 120:
		await process_frame
	_check(not session.car.controls_enabled and not session.runner.is_running(), "the car is held during the countdown")
	var frames: int = 0
	while not session.runner.is_running() and frames < 90:
		await process_frame
		frames += 1
	_check(session.runner.is_running() and session.car.controls_enabled, "GO should start the lap and free the car")
	_check(session.runner.elapsed < 0.5, "the clock should start at GO")
	# Jump to the finish: the lap ends, is ranked first and listed.
	session.runner.route.s = session.runner.finish_s + 1.0
	session.runner.advance(1.0 / 60.0)
	_check(session.runner.state == LevelRunner.State.PASSED, "crossing the line after a lap should finish")
	await process_frame
	await process_frame
	var laps: Array[Dictionary] = hud.records.top(level.id)
	_check(laps.size() == 1, "the lap should be recorded")
	_check(hud._result_stars.text == "신기록!", "the first lap is a record, got '%s'" % hud._result_stars.text)
	session.world.queue_free()
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	SurfaceResolver.reset()
