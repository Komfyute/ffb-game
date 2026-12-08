extends SceneTree
## Headless checks for the level system's building blocks: telemetry maths,
## vehicle presets, level files, settings and lap records, rules and objectives
## (driven on a bare LevelRunner, no world), surface resolution (conditions,
## spots, zones), AI traffic cars, black ice on a real bridge, the briefing
## hold, the Game → level → menu flow and the time trial.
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
	_test_settings()
	_test_rules()
	_test_missing_traffic()
	_test_route_lookup()
	await _test_zones()
	await _test_traffic_car()
	await _test_black_ice_bridge()
	await _test_terrain_follows_car()
	await _test_briefing_and_flow()
	await _test_time_trial_flow()
	if _failures == 0:
		print("Level system tests passed")
	quit(1 if _failures > 0 else 0)


func _test_telemetry_math() -> void:
	_check(is_equal_approx(VehicleTelemetry.body_slip_angle(10.0, 10.0), atan2(10.0, 10.0)), "body_slip_angle is wrong")
	_check(is_equal_approx(VehicleTelemetry.body_slip_angle(0.0, 5.0), 0.0), "body_slip_angle should be 0 at rest")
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


## A rule, an objective and the things they read, without a world: a runner
## that is not in the tree, with its route position and its car set by hand.
func _bare_runner() -> LevelRunner:
	var runner := LevelRunner.new()
	runner.route = RouteTracker.new()
	runner.car = Car.new()
	return runner


func _free_runner(runner: LevelRunner) -> void:
	runner.car.free()
	runner.free()


func _test_rules() -> void:
	var runner := _bare_runner()
	var said: Array[String] = []
	runner.message.connect(func(text: String, _kind: String, _seconds: float) -> void: said.append(text))
	var dt := 1.0 / 60.0

	# Centre line: a warning each time the car gets onto it, a fail across it.
	var line := CentreLineRule.new()
	runner.route.lateral = RoadSpec.LANE_CENTRE
	_check(line.check(runner, dt) == "" and said.is_empty(), "in its lane the car breaks no centre-line rule")
	runner.route.lateral = RoadSpec.CAR_WIDTH * 0.25
	_check(line.check(runner, dt) == "" and line.check(runner, dt) == "", "wheels on the centre line only warn")
	_check(said.size() == 1, "staying on the centre line warns once, got %d" % said.size())
	runner.route.lateral = RoadSpec.LANE_CENTRE
	line.check(runner, dt)
	runner.route.lateral = 0.0
	line.check(runner, dt)
	_check(said.size() == 2, "getting onto the centre line again warns again")
	runner.route.lateral = -0.01
	_check(line.check(runner, dt) == "중앙선을 넘었습니다", "the car's centre over the line fails")

	# Off road: only leaving the corridor costs points here (DrivingMetrics
	# charges for the surface).
	var off := OffRoadRule.new()
	off.corridor_half_width = 4.0
	said.clear()
	runner.route.lateral = 0.0
	runner.metrics.off_road = true
	off.check(runner, dt)
	_check(said == ["도로를 벗어났습니다"] and off.penalty_points() == 0.0, "wheels on the grass inside the corridor warn without points")
	runner.metrics.off_road = false
	off.check(runner, dt)
	for lateral: float in [4.5, 5.0, 0.0, -4.5]:
		runner.route.lateral = lateral
		_check(off.check(runner, dt) == "", "leaving the road never fails the attempt")
	_check(off.penalty_points() == 2.0 * OffRoadRule.PENALTY_POINTS, "two corridor exits cost %.0f points each, got %.1f" % [OffRoadRule.PENALTY_POINTS, off.penalty_points()])
	_check(said.size() == 3, "each trip off the road warns once, got %d" % said.size())

	# Speed limit: the tolerance is free, speeding warns and costs points, and
	# only FAIL_AFTER_SECONDS in one go fails.
	var limit := SpeedLimitRule.new()
	limit.max_kmh = 50.0
	limit.to_s = 100.0
	said.clear()
	var under := Vector3.FORWARD * (limit.max_kmh + SpeedLimitRule.TOLERANCE_KMH - 1.0) / 3.6
	var over := Vector3.FORWARD * (limit.max_kmh + SpeedLimitRule.TOLERANCE_KMH + 1.0) / 3.6
	var drive := func(velocity: Vector3, seconds: float) -> String:
		runner.car.linear_velocity = velocity
		for i in roundi(seconds / dt):
			var reason: String = limit.check(runner, dt)
			if reason != "":
				return reason
		return ""
	runner.route.s = 200.0
	_check(drive.call(over, 6.0) == "" and limit.over_s == 0.0 and said.is_empty(), "past the end of the zone there is no limit")
	runner.route.s = 50.0
	_check(drive.call(under, 1.0) == "" and limit.over_s == 0.0, "inside the tolerance is not speeding")
	_check(said == ["제한 속도 50 km/h"], "entering the zone shows the limit once, got %s" % [said])
	_check(drive.call(over, 3.0) == "", "3 s over the limit does not fail yet")
	_check(said.size() == 2, "speeding warns once per stretch, got %s" % [said])
	_check(drive.call(under, 0.1) == "" and drive.call(over, 3.0) == "", "slowing down in between starts the count again")
	_check(said.size() == 3 and absf(limit.over_s - 6.0) < 0.05, "both stretches count for the score (%.2f s)" % limit.over_s)
	_check(drive.call(over, 1.1) != "", "over the limit for more than %.0f s in one go fails" % SpeedLimitRule.FAIL_AFTER_SECONDS)
	_check(is_equal_approx(limit.penalty_points(), limit.over_s * SpeedLimitRule.PENALTY_PER_SECOND), "speeding costs points per second")
	_free_runner(runner)


## A level that names a traffic car it never placed fails instead of crashing.
## (Both objectives also report it with push_error: expected in the output.)
func _test_missing_traffic() -> void:
	var runner := _bare_runner()
	var follow := FollowObjective.new()
	follow.lead = &"nobody"
	follow.start(runner)
	_check(follow.update(runner, 1.0 / 60.0) == LevelObjective.Status.FAILED and follow.fail_reason == "따라갈 차량이 없습니다",
		"following a car that does not exist should fail the stage")
	var overtake := OvertakeObjective.new()
	overtake.traffic.append(&"nobody")
	overtake.start(runner)
	_check(overtake.update(runner, 1.0 / 60.0) == LevelObjective.Status.FAILED and overtake.fail_reason == "추월할 차량이 없습니다",
		"overtaking a car that does not exist should fail the stage")
	_free_runner(runner)


## Routes are found by node name anywhere under the world; no name = the first.
## (The unknown name is reported with push_error: expected in the output.)
func _test_route_lookup() -> void:
	var world := Node3D.new()
	world.name = "TestWorld"
	var group := Node3D.new()
	world.add_child(group)
	for route_name: String in ["route_a", "route_b"]:
		var path := Path3D.new()
		path.name = route_name
		group.add_child(path)
	_check(RouteTracker.find_path(world, &"") == group.get_child(0), "no route name should give the world's first path")
	_check(RouteTracker.find_path(world, &"route_b") == group.get_child(1), "a route is found by its node name")
	_check(RouteTracker.find_path(world, &"route_c") == null, "an unknown route name must not fall back to another route")
	world.free()


## Settings survive a save and a load. The player's own file is put aside
## first and put back after.
func _test_settings() -> void:
	var file := ProjectSettings.globalize_path(GameSettings.PATH)
	var kept := file + ".kept_by_test"
	var had_file := FileAccess.file_exists(file)
	if had_file:
		DirAccess.rename_absolute(file, kept)
	var fresh := GameSettings.load_from_disk()
	_check(fresh.graphics == GraphicsQuality.Quality.LOW and fresh.fullscreen, "a first run starts on low graphics, full screen")
	fresh.graphics = GraphicsQuality.Quality.HIGH
	fresh.fullscreen = false
	fresh.camera_shake = 0.5
	fresh.arduino_port = "/dev/ttyTEST"
	fresh.wheel_enabled = false
	fresh.steering_raw_center = 612
	fresh.save()
	var loaded := GameSettings.load_from_disk()
	_check(loaded.graphics == GraphicsQuality.Quality.HIGH and not loaded.fullscreen, "graphics preset and window mode should be saved")
	_check(is_equal_approx(loaded.camera_shake, 0.5), "camera shake should be saved")
	_check(loaded.arduino_port == "/dev/ttyTEST" and not loaded.wheel_enabled and loaded.steering_raw_center == 612, "wheel settings should be saved")
	DirAccess.remove_absolute(file)
	if had_file:
		DirAccess.rename_absolute(kept, file)


func _test_zones() -> void:
	var dry: RoadConditions = load("res://resources/conditions/dry.tres")
	var ice: RoadConditions = load("res://resources/conditions/black_ice.tres")
	SurfaceResolver.reset()
	SurfaceResolver.conditions = dry
	var holder := Node3D.new()
	root.add_child(holder)
	# A straight road along -Z through the origin, 10 m either side of it.
	var road := Path3D.new()
	road.curve = Curve3D.new()
	road.curve.add_point(Vector3(0, 0, 5))
	road.curve.add_point(Vector3(0, 0, -5))
	holder.add_child(road)
	var spot := SurfaceZone.new()
	spot.spot_tag = &"bridge"
	spot.path = road
	spot.to_m = 10.0
	spot.half_width = 5.0
	spot.feather = 2.0
	holder.add_child(spot)
	var patch := SurfaceZone.new()
	patch.spot_tag = &"skidpan"
	patch.path = road
	patch.from_m = 4.0
	patch.to_m = 6.0
	patch.lateral_offset = 4.0
	patch.half_width = 1.5
	patch.feather = 0.5
	holder.add_child(patch)
	await process_frame
	var sample := SurfaceSample.new()
	var friction_at := func(point: Vector3) -> float:
		SurfaceResolver.resolve(null, point, 10.0, sample)
		return sample.friction
	# The resolver keeps a list of the zones that do something under the
	# current conditions: every change below has to refresh it.
	_check(is_equal_approx(friction_at.call(Vector3.ZERO), 1.0), "a bridge spot on a dry day is plain road")
	SurfaceResolver.conditions = ice
	_check(friction_at.call(Vector3.ZERO) < 0.2, "the same spot should be icy once the conditions turn to black ice (%.2f)" % sample.friction)
	_check(friction_at.call(Vector3(0, 0, 4.0)) > 0.2 and sample.friction < 0.9, "feather edge should blend (%.2f)" % sample.friction)
	_check(is_equal_approx(friction_at.call(Vector3(0, 0, 20.0)), 1.0), "outside zones the road is dry (%.2f)" % sample.friction)
	_check(is_equal_approx(friction_at.call(Vector3(0, SurfaceZone.HEIGHT + 1.0, 0)), 1.0), "a road passing over the zone is not in it (%.2f)" % sample.friction)
	friction_at.call(Vector3(4.2, 0, 0))
	_check(sample.profile.id == "skid_pan", "where zones overlap, the one the tyre is further into wins (got %s)" % sample.profile.id)
	SurfaceResolver.conditions = dry
	_check(is_equal_approx(friction_at.call(Vector3.ZERO), 1.0), "back on a dry day the spot is plain road again")
	_check(friction_at.call(Vector3(4.2, 0, 0)) < 1.0 and sample.profile.id == "skid_pan", "a spot the dry conditions name still applies")
	SurfaceResolver.conditions = ice
	_check(friction_at.call(Vector3.ZERO) < 0.2, "the spot should be icy again")
	holder.remove_child(spot)
	_check(is_equal_approx(friction_at.call(Vector3.ZERO), 1.0), "a zone taken out of the tree must stop applying at once (%.2f)" % sample.friction)
	_check(SurfaceResolver.zones == [patch], "only the zones in the tree stay registered")
	spot.free()
	holder.queue_free()
	await process_frame
	_check(SurfaceResolver.zones.is_empty(), "zones should unregister when freed")
	SurfaceResolver.reset()


## A traffic car a level places is driven by the AI and silent; the player's
## car keeps its engine sound. Built in an empty world: nothing is driven.
func _test_traffic_car() -> void:
	var world := Node3D.new()
	var road := Path3D.new()
	road.name = "road"
	road.curve = Curve3D.new()
	road.curve.add_point(Vector3.ZERO)
	road.curve.add_point(Vector3(0, 0, -200))
	world.add_child(road)
	road.owner = world
	var scene := PackedScene.new()
	scene.pack(world)
	world.free()
	var level := Level.new()
	level.id = "test_traffic"
	level.world_scene = scene
	level.conditions = load("res://resources/conditions/dry.tres")
	level.props.append(TrafficProp.new())
	var session := DrivingSession.create(level, null, null, null, false)
	root.add_child(session.world)
	await process_frame # the engine audio starts once its car is in the tree
	var lead: TrafficCar = session.runner.get_traffic(&"lead")
	_check(lead != null, "a TrafficProp should place its car when the level is built")
	if lead != null:
		_check(lead.car.ai_driven, "a traffic car should be marked as driven by the AI")
		_check(not lead.car.has_node("EngineAudio") and lead.find_children("*", "AudioStreamPlayer3D", true, false).is_empty(),
			"a traffic car should have no audio nodes")
	_check(not session.car.ai_driven and session.car.get_node("EngineAudio") is EngineAudio, "the player's car keeps its engine audio")
	_check(not session.car.find_children("*", "AudioStreamPlayer3D", true, false).is_empty(), "the player's engine audio should have its voices")
	root.remove_child(session.world)
	session.world.free()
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
		if session.car.telemetry.wheelspin:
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


## The terrain keeps its full detail around the car being driven: also when
## the map ran before the car arrived (F6 on a map in the editor, where
## Terrain3D finds no camera and stops updating), and after a restart.
func _test_terrain_follows_car() -> void:
	var level := Level.new()
	level.id = "test_terrain"
	level.world_scene = load("res://scenes/world/driving_park.tscn")
	level.conditions = load("res://resources/conditions/dry.tres")
	level.route = &"route_ring"
	var world := level.world_scene.instantiate() as Node3D
	root.add_child(world)
	for i in 3:
		await physics_frame
	var session := DrivingSession.create(level, null, null, null, false, world)
	var terrain: Node = world.find_children("*", "Terrain3D", true, false).front()
	for attempt in ["first car", "car after a restart"]:
		await physics_frame
		var camera: Camera3D = session.car.get_node("Camera3D")
		var centre: Vector3 = terrain.call(&"get_clipmap_target_position")
		_check(terrain.is_physics_processing(), "the terrain should update its detail for the %s" % attempt)
		_check(centre.distance_to(camera.global_position) < 1.0,
			"the terrain's detail should be centred on the %s, not %.0f m away" % [attempt, centre.distance_to(camera.global_position)])
		session.restart()
	root.remove_child(world)
	world.free()
	SurfaceResolver.reset()


## The real game flow: start a level through Game, hold during the briefing,
## start, then back to the menu.
func _test_briefing_and_flow() -> void:
	var game: Node = root.get_node("Game")
	var level: Level = load("res://resources/levels/basic_start_stop.tres")
	game.start_level(level, load("res://resources/vehicles/sedan_awd.tres"))
	_check(root.find_children("*", "LoadingScreen", false, false).size() == 1, "loading screen should cover the level change")
	var deadline: int = Time.get_ticks_msec() + 60000 # wall clock: --fixed-fps frames are fast
	while game._loading and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not game._loading, "level should start behind the loading screen")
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
	_check(paused, "pause should stop the game")
	_check(root.find_children("*", "PauseMenu", false, false).size() == 1, "pause menu missing")
	var elapsed: float = session.runner.elapsed
	for i in 10:
		await physics_frame
	_check(is_equal_approx(session.runner.elapsed, elapsed), "the level clock must stop while paused")
	game.toggle_pause()
	await process_frame
	_check(not paused, "resume should unpause")
	# Restart: same world, a new car held at the spawn, the level waiting again.
	for i in 60:
		await physics_frame
	var world: Node3D = session.world
	var old_car: Car = session.car
	game.restart_level()
	await process_frame
	await physics_frame
	_check(game.session == session and session.world == world and world.is_inside_tree(), "restart should keep the world")
	_check(not is_instance_valid(old_car) and session.car.is_inside_tree(), "restart should replace the car")
	_check(not session.car.controls_enabled and session.runner.state == LevelRunner.State.IDLE, "restart should return to the briefing")
	_check(world.find_children("*", "LevelRunner", false, false).size() == 1, "restart should leave one runner")
	game.go_to_menu()
	for i in 5:
		await process_frame
	_check(current_scene != null and current_scene.scene_file_path == "res://scenes/menu/main_menu.tscn", "should be back at the menu")
	_check(SurfaceResolver.zones.is_empty(), "menu should not keep surface zones")
	# A map run on its own (F6 in the editor) becomes its free-drive level.
	var map: Node3D = (load("res://scenes/world/marina_bay/marina_bay.tscn") as PackedScene).instantiate()
	current_scene.queue_free()
	root.add_child(map)
	current_scene = map
	game._drive_edited_map()
	await physics_frame
	_check(game.session != null and game.session.world == map, "a map run alone should become a drive")
	if game.session != null:
		_check(game.session.level.id == "free_marina_bay", "a map run alone should use its free-drive level")
		_check(map.find_children("*", "Car", false, false).size() == 1, "the map's own car should be replaced")
		_check(game.session.car.arduino == game.arduino, "the car should use Game's wheel link")
	game.go_to_menu()
	for i in 5:
		await process_frame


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
