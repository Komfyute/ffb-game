extends SceneTree
## Integration check on the real circuit: the centreline length, traffic cars
## spawning and moving along it, and gate progress in the actual travel
## direction. Run:
##   godot --headless --fixed-fps 60 -s res://tests/traffic_scene_tests.gd

const TRACK_SCENE := preload("res://scenes/track/marina_bay.tscn")

var errors: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	var world: Node = TRACK_SCENE.instantiate()
	root.add_child(world)
	var car: Car = world.get_node("Car")
	car.set_physics_process(false)
	var centerline: Path3D = world.get_node("Centerline")
	var length: float = centerline.curve.get_baked_length()
	_check(length > 4000.0, "Track centreline length looks wrong (%.1f m)" % length)

	_test_gate_progress(world, car, centerline)
	await _test_traffic(world, car, centerline, length)

	world.queue_free()
	if errors.is_empty():
		print("Traffic scene tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


func _test_gate_progress(world: Node, car: Car, centerline: Path3D) -> void:
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([100.0, 200.0, 300.0])
	course.time_limit = 300.0
	course.max_off_track_hits = 999
	var runner := LessonRunner.new()
	runner.car = car
	runner.path = centerline
	runner.course = course
	world.add_child(runner)  # _ready computes geometry (SKILL spawns nothing)
	runner.begin()
	var length: float = runner.length
	_check(length > 4000.0, "Runner did not read the centreline length")
	for d in [50.0, 150.0, 250.0, 350.0]:
		var offset: float = fposmod(runner.start_offset + runner.dir * d, length)
		var point: Vector3 = centerline.to_global(centerline.curve.sample_baked(offset))
		car.global_position = point + Vector3(0.0, 0.5, 0.0)
		runner.advance(0.1)
	_check(runner.gates_passed == 3, "Gates on the real track: expected 3, got %d" % runner.gates_passed)
	_check(runner.state == LessonRunner.State.PASSED, "Gates on the real track should complete the course")
	runner.queue_free()


func _test_traffic(world: Node, car: Car, centerline: Path3D, length: float) -> void:
	var course := Course.new()
	course.kind = Course.Kind.OVERTAKE
	course.traffic_start_ahead_m = PackedFloat32Array([120.0])
	course.traffic_speed_kmh = 30.0
	course.traffic_lane_offset = 2.4
	course.time_limit = 300.0
	course.max_off_track_hits = 999
	var runner := LessonRunner.new()
	runner.car = car
	runner.path = centerline
	runner.course = course
	world.add_child(runner)  # _ready spawns one traffic car
	_check(runner.traffic.size() == 1, "Overtake course should spawn one traffic car")
	if runner.traffic.is_empty():
		runner.queue_free()
		return
	var traffic: TrafficCar = runner.traffic[0]
	var start: float = traffic.offset
	runner.begin()
	for i in 60:
		await physics_frame
	var moved: float = LessonRunner.wrap_pm(traffic.offset - start, length)
	# 30 km/h for ~1 s of simulation is ~8 m; allow a wide range for frame timing.
	_check(absf(moved) > 1.0, "Traffic car did not move along the track (%.2f m)" % moved)
	_check(is_finite(traffic.global_position.x) and is_finite(traffic.global_position.z), "Traffic position must be finite")
	runner.queue_free()