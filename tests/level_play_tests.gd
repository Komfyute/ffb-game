extends SceneTree
## Plays every level with the autopilot driving the way the briefing teaches
## (planned speeds and lines, braking for hazards, keeping gaps) and checks the
## level can be passed, with the stars and score a careful driver should get.
## Also checks the free-drive levels start on the road.
##   godot --headless --fixed-fps 60 -s res://tests/level_play_tests.gd [-- only=basic_slalom,...]

var _failures: int = 0
var _only: PackedStringArray = PackedStringArray()


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("only="):
			_only = arg.trim_prefix("only=").split(",")
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)


func _run() -> void:
	for level in LevelCatalog.all():
		if not _only.is_empty() and not _only.has(level.id):
			continue
		if level.is_free_drive():
			await _free_drive(level)
		else:
			await _play(level)
	if _failures == 0:
		print("Level play tests passed")
	quit(1 if _failures > 0 else 0)


## How a careful driver drives each level. Every graded level needs a plan.
func _plan(level_id: String, pilot: RouteAutopilot, runner: LevelRunner) -> void:
	pilot.hazard_distance = _hazard_finder(runner, pilot)
	match level_id:
		"basic_start_stop":
			pilot.lateral = 0.0
			pilot.target_kmh = 45.0
			pilot.stop_at_s = 158.0
			pilot.hazard_distance = Callable()
		"basic_slalom":
			var plan := PackedVector2Array([Vector2(0, 0), Vector2(38, 0)])
			var lateral := [2.1, -2.1, 2.1, -2.1, 2.1, -2.1, 2.1]
			for i in 7:
				plan.append(Vector2(50 + 18 * i, lateral[i]))
			plan.append(Vector2(172, 0))
			pilot.lateral_plan = plan
			pilot.target_kmh = 30.0
			pilot.hazard_distance = Callable()
		"basic_emergency_brake":
			pilot.lateral = 0.0
			pilot.target_kmh = 63.0
			pilot.braking_decel = 7.5
		"basic_brake_swerve":
			pilot.lateral_plan = PackedVector2Array([Vector2(0, 0), Vector2(108, 0), Vector2(124, -2.4), Vector2(140, -2.4), Vector2(162, 0)])
			pilot.speed_plan = PackedVector2Array([Vector2(0, 52), Vector2(106, 32)])
			pilot.hazard_distance = Callable()
		"surface_wet_country":
			pilot.speed_plan = PackedVector2Array([Vector2(0, 55), Vector2(285, 44), Vector2(372, 55)])
			pilot.expected_mu = 0.6
		"surface_aquaplaning":
			pilot.lateral = 5.25
			pilot.speed_plan = PackedVector2Array([Vector2(0, 85), Vector2(2275, 55), Vector2(2550, 80)])
			pilot.expected_mu = 0.6
		"surface_snow":
			pilot.speed_plan = PackedVector2Array([Vector2(0, 30), Vector2(275, 24)])
			pilot.expected_mu = 0.28
			pilot.braking_decel = 2.0
		"surface_black_ice":
			pilot.speed_plan = PackedVector2Array([Vector2(0, 70), Vector2(3345, 45), Vector2(3525, 65), Vector2(3760, 34), Vector2(3990, 60)])
			pilot.braking_decel = 3.5
		"surface_skidpad":
			pilot.lateral = 0.0
			pilot.target_kmh = 28.0
			pilot.expected_mu = 0.4
			# RWD on a 0.4 pad: any real throttle spins the rear wheels.
			pilot.max_throttle = 0.06
		"hazard_pedestrian":
			pilot.speed_plan = PackedVector2Array([Vector2(0, 45), Vector2(255, 27), Vector2(425, 45)])
		"hazard_sudden_brake":
			pilot.lateral = 5.25
			pilot.target_kmh = 85.0
			pilot.follow_target = runner.get_traffic(&"lead")
			pilot.follow_gap_s = 2.3
		"hazard_intersection":
			pilot.target_kmh = 45.0
		"traffic_overtake":
			pilot.lateral = 5.25
			pilot.target_kmh = 90.0
			pilot.hazard_distance = Callable()
		"time_trial_marina_bay":
			pilot.lateral = 0.0
			pilot.target_kmh = 140.0
			pilot.hazard_distance = Callable()
		"traffic_following_rain":
			pilot.target_kmh = 50.0
			pilot.expected_mu = 0.6
			pilot.follow_target = runner.get_traffic(&"lead")
			pilot.follow_gap_s = 3.4
		_:
			_check(false, "%s: no driving plan in level_play_tests.gd" % level_id)


## Per-tick plan changes (lane choice for overtaking).
func _update_plan(level_id: String, pilot: RouteAutopilot, runner: LevelRunner) -> void:
	if level_id != "traffic_overtake":
		return
	var s: float = runner.car_s()
	var need_left := false
	for other in runner.all_traffic():
		var ahead: float = other.s - s
		if ahead > -14.0 and ahead < 55.0:
			need_left = true
	pilot.lateral = 2.4 if need_left else 5.25 # pure pursuit cuts bends: stay off the centre line


## Distance to the nearest thing in the car's path, predicting moving objects
## up to two seconds ahead (so it also stops for a car about to cross).
func _hazard_finder(runner: LevelRunner, pilot: RouteAutopilot) -> Callable:
	return func() -> float:
		var car: Car = runner.car
		var inverse: Transform3D = car.global_transform.affine_inverse()
		var nearest: float = INF
		var candidates: Array[Node3D] = []
		for other in runner.all_traffic():
			if other != pilot.follow_target:
				candidates.append(other)
		for child in runner.get_children():
			if child is AnimatableBody3D: # a crossing pedestrian or obstacle
				candidates.append(child)
		for node in candidates:
			var velocity: Vector3 = node.car.linear_velocity if node is TrafficCar else node.get_meta(&"velocity", Vector3.ZERO)
			for t in [0.0, 0.5, 1.0, 1.5, 2.0]:
				var local: Vector3 = inverse * (node.global_position + velocity * t)
				var forward: float = -local.z
				if forward > 0.0 and forward < 70.0 and absf(local.x) < 2.4:
					nearest = minf(nearest, forward - 2.5)
		return nearest


func _play(level: Level) -> void:
	var session := DrivingSession.create(level, null, null, null, false)
	root.add_child(session.world)
	var runner: LevelRunner = session.runner
	var pilot := RouteAutopilot.new()
	pilot.car = session.car
	pilot.path = runner.find_route(level.route)
	pilot.lateral = level.spawn_lateral
	session.world.add_child(pilot)
	for i in 40:
		await physics_frame
	_plan(level.id, pilot, runner)
	runner.begin()
	var ticks: int = 0
	var limit: int = 60 * 300
	while runner.is_running() and ticks < limit:
		_update_plan(level.id, pilot, runner)
		await physics_frame
		ticks += 1
	var passed: bool = runner.state == LevelRunner.State.PASSED
	print("RESULT %s %s" % [level.id, JSON.stringify({
		"passed": passed,
		"reason": runner.result_reason,
		"stage": runner.stage_index,
		"stars": runner.stars,
		"score": runner.score,
		"time_s": snappedf(runner.elapsed, 0.1),
		"car_s": snappedf(runner.car_s(), 0.1),
		"penalties": snappedf(runner.metrics.penalty_points(level.penalize_harsh_inputs), 0.1),
		"slide_s": snappedf(runner.metrics.slide_s, 0.1),
		"lockup_s": snappedf(runner.metrics.lockup_s, 0.1),
		"cones": runner.metrics.cone_hits,
	})])
	_check(passed, "%s: not passed (%s, stage %d, s=%.0f)" % [level.id, runner.result_reason, runner.stage_index, runner.car_s()])
	if level.time_trial:
		# One lap from the grid: the line crossing at the start, then a full lap.
		var lap_from_grid: float = runner.route.length + absf(level.spawn_s)
		_check(absf(runner.car_s() - runner.finish_s) < 5.0 and runner.finish_s > lap_from_grid - 30.0,
			"%s: lap ended at s=%.0f, finish %.0f, route %.0f" % [level.id, runner.car_s(), runner.finish_s, runner.route.length])
		print("LAP %s %s" % [level.id, LapRecords.format_time(runner.elapsed)])
	else:
		_check(not passed or runner.stars >= 2, "%s: a careful drive earned only %d star(s), score %d" % [level.id, runner.stars, runner.score])
	session.world.queue_free()
	await process_frame
	SurfaceResolver.reset()


func _free_drive(level: Level) -> void:
	var session := DrivingSession.create(level, null, null, null, false)
	root.add_child(session.world)
	for i in 90:
		await physics_frame
	var touching: int = 0
	for wheel in session.car.get_wheels():
		if wheel.is_in_contact():
			touching += 1
	session.runner.begin()
	for i in 30:
		await physics_frame
	print("RESULT %s {\"wheels_down\": %d, \"speed\": %.2f, \"running\": %s}" % [level.id, touching, session.car.linear_velocity.length(), session.runner.is_running()])
	_check(touching == 4, "%s: car not on the ground at spawn (%d wheels)" % [level.id, touching])
	# An automatic creeps forward at idle; anything faster means it fell or slid.
	_check(session.car.linear_velocity.length() < 3.0, "%s: car moving fast at spawn" % level.id)
	_check(session.runner.is_running(), "%s: free drive is not running" % level.id)
	session.world.queue_free()
	await process_frame
	SurfaceResolver.reset()
