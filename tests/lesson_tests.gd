extends SceneTree
## Headless checks for the lesson runner: track progress, gates, off-track
## detection, overtake counting, defensive following, pass/fail and stars.
## No autoload and no live physics loop: the car is moved by hand and
## LessonRunner.advance() is called directly.
##   godot --headless --fixed-fps 60 -s res://tests/lesson_tests.gd

const CAR_SCENE := preload("res://scenes/car/car.tscn")
const LENGTH := 1000.0

var errors: Array[String] = []
var _world: Node3D
var _path: Path3D
var _car: Car


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	_build_world()
	_test_wrap()
	_test_skill_pass()
	_test_off_track()
	_test_time_limit()
	_test_hazard_limit()
	_test_crash()
	_test_overtake()
	_test_defensive()
	_test_stars()
	_test_overlay_result()
	if errors.is_empty():
		print("Lesson tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


## A straight 1000 m line along -Z, so distance along the track == -z and the
## lateral offset == x. Very predictable for assertions.
func _build_world() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	var curve := Curve3D.new()
	curve.add_point(Vector3.ZERO)
	curve.add_point(Vector3(0.0, 0.0, -LENGTH))
	_path = Path3D.new()
	_path.curve = curve
	_world.add_child(_path)
	_car = CAR_SCENE.instantiate() as Car
	var audio := _car.get_node_or_null("EngineAudio")
	if audio != null:
		_car.remove_child(audio)
		audio.free()
	_world.add_child(_car)
	place(0.0, 0.0)


func place(distance_m: float, lateral_m: float) -> void:
	_car.global_position = Vector3(lateral_m, 0.0, -distance_m)


func _make_runner(course: Course) -> LessonRunner:
	var runner := LessonRunner.new()
	runner.car = _car
	runner.path = _path
	runner.course = course
	return runner


func _test_wrap() -> void:
	_check(is_equal_approx(LessonRunner.wrap_pm(10.0, 100.0), 10.0), "wrap_pm small positive")
	_check(is_equal_approx(LessonRunner.wrap_pm(110.0, 100.0), 10.0), "wrap_pm past end")
	_check(is_equal_approx(LessonRunner.wrap_pm(-10.0, 100.0), -10.0), "wrap_pm small negative")
	_check(is_equal_approx(LessonRunner.wrap_pm(90.0, 100.0), -10.0), "wrap_pm near end")


func _test_skill_pass() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([80.0, 160.0, 240.0, 320.0, 400.0, 480.0])
	course.time_limit = 90.0
	course.max_off_track_hits = 2
	var runner := _make_runner(course)
	runner.begin()
	for d in [30.0, 90.0, 150.0, 210.0, 300.0, 390.0, 470.0, 500.0]:
		place(d, 0.0)
		runner.advance(0.2)
	_check(runner.gates_passed == 6, "Skill: expected all 6 gates, got %d" % runner.gates_passed)
	_check(runner.state == LessonRunner.State.PASSED, "Skill: course should have been passed")
	_check(runner.gates_passed <= course.gate_count(), "Skill: gates cannot exceed the course")
	runner.free()


func _test_off_track() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([500.0])
	course.time_limit = 90.0
	course.max_off_track_hits = 1
	var runner := _make_runner(course)
	runner.begin()
	place(20.0, 0.0)
	runner.advance(0.2)
	_check(runner.off_track_hits == 0, "Off-track: on-road must not count")
	place(40.0, 10.0)   # way past the 5.6 m road edge
	runner.advance(0.2)
	_check(runner.off_track_hits == 1, "Off-track: one excursion should count once")
	place(60.0, 10.0)   # still off; must not double count
	runner.advance(0.2)
	_check(runner.off_track_hits == 1, "Off-track: staying off must not double count")
	place(80.0, 0.0)
	runner.advance(0.2)
	place(100.0, 10.0)  # second excursion
	runner.advance(0.2)
	_check(runner.off_track_hits == 2, "Off-track: second excursion should count")
	_check(runner.state == LessonRunner.State.FAILED, "Off-track: exceeds the allowed hits, should fail")
	runner.free()


func _test_time_limit() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([500.0])
	course.time_limit = 0.5
	course.max_off_track_hits = 99
	var runner := _make_runner(course)
	runner.begin()
	place(10.0, 0.0)
	runner.advance(0.3)
	_check(runner.state == LessonRunner.State.RUNNING, "Time: must still run under the limit")
	place(20.0, 0.0)
	runner.advance(0.4)
	_check(runner.state == LessonRunner.State.FAILED, "Time: must fail past the limit")
	runner.free()


func _test_hazard_limit() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([500.0])
	course.time_limit = 90.0
	course.max_off_track_hits = 99
	course.hazard_limit_s = 4.0
	var runner := _make_runner(course)
	runner.begin()
	place(10.0, 0.0)
	runner.advance(0.2)
	_check(runner.state == LessonRunner.State.RUNNING, "Hazard: under the limit must keep running")
	runner.understeer_s = 5.0
	place(20.0, 0.0)
	runner.advance(0.2)
	_check(runner.state == LessonRunner.State.FAILED, "Hazard: too much sliding must fail the skill course")
	runner.free()


func _test_crash() -> void:
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.time_limit = 90.0
	course.max_off_track_hits = 99

	# A ground body must NOT count as a crash.
	place(0.0, 0.0)
	var r1 := _make_runner(course)
	r1.begin()
	var road := StaticBody3D.new()
	road.name = "Road"
	r1._on_body_entered(road)
	_check(r1.state == LessonRunner.State.RUNNING, "Crash: touching the road must not fail")
	r1.free()
	road.free()

	# A traffic car must fail immediately.
	place(0.0, 0.0)
	var r2 := _make_runner(course)
	r2.begin()
	var traffic := TrafficCar.new()
	r2._on_body_entered(traffic)
	_check(r2.state == LessonRunner.State.FAILED, "Crash: hitting a traffic car must fail at once")
	r2.free()
	traffic.free()

	# A wall must fail immediately.
	place(0.0, 0.0)
	var r3 := _make_runner(course)
	r3.begin()
	var wall := StaticBody3D.new()
	wall.name = "LeftWall"
	r3._on_body_entered(wall)
	_check(r3.state == LessonRunner.State.FAILED, "Crash: hitting a wall must fail at once")
	r3.free()
	wall.free()


func _test_overtake() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.OVERTAKE
	course.time_limit = 120.0
	course.max_off_track_hits = 99
	var runner := _make_runner(course)
	var t0 := TrafficCar.new()
	t0.offset = 100.0
	var t1 := TrafficCar.new()
	t1.offset = 200.0
	runner.traffic.append(t0)
	runner.traffic.append(t1)
	runner.begin()
	place(120.0, 0.0)
	runner.advance(0.2)
	_check(runner.overtaken == 1, "Overtake: first car after passing 100 m (got %d)" % runner.overtaken)
	place(190.0, 0.0)
	runner.advance(0.2)
	_check(runner.overtaken == 1, "Overtake: must not count a car still ahead (got %d)" % runner.overtaken)
	place(220.0, 0.0)
	runner.advance(0.2)
	_check(runner.overtaken == 2, "Overtake: second car after passing 200 m (got %d)" % runner.overtaken)
	_check(runner.state == LessonRunner.State.PASSED, "Overtake: all cars passed should finish the lesson")
	runner.free()
	t0.free()
	t1.free()


func _test_defensive() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.DEFENSIVE
	course.time_limit = 60.0
	course.max_off_track_hits = 99
	course.follow_seconds = 20.0
	course.follow_min_gap_m = 10.0
	course.follow_max_gap_m = 45.0
	course.follow_grace_s = 5.0
	var runner := _make_runner(course)
	var lead := TrafficCar.new()
	lead.offset = 28.0
	runner.traffic.append(lead)
	runner.begin()
	# Hold 28 m of gap; the lead does not move in this harness.
	for i in 45:
		runner.advance(0.5)
	_check(is_equal_approx(runner.gap_m, 28.0), "Defensive: gap should be 28 m (got %.1f)" % runner.gap_m)
	_check(runner.state == LessonRunner.State.PASSED, "Defensive: holding the gap should pass")
	runner.free()
	lead.free()


func _test_overlay_result() -> void:
	var overlay := ScenarioOverlay.new()
	root.add_child(overlay)  # _ready builds the panels
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([100.0])
	var runner := LessonRunner.new()
	runner.course = course
	runner.state = LessonRunner.State.PASSED
	runner.stars = 3
	runner.message = "코스 완주"
	overlay.lesson = runner
	overlay._show_result()
	_check(overlay._result.visible, "Overlay: reward panel must show on finish")
	_check(overlay._result_title.text == "성공!", "Overlay: title should read 성공 (got %s)" % overlay._result_title.text)
	_check(overlay._result_stars.text == "★★★", "Overlay: three stars for a 3-star run")
	overlay.free()
	runner.free()


func _test_stars() -> void:
	place(0.0, 0.0)
	var course := Course.new()
	course.kind = Course.Kind.SKILL
	course.gate_distances_m = PackedFloat32Array([120.0])
	course.time_limit = 90.0
	course.max_off_track_hits = 10
	course.star3_time = 5.0
	course.star2_time = 10.0
	var runner := _make_runner(course)
	runner.begin()
	place(130.0, 0.0)
	runner.advance(1.0)
	_check(runner.state == LessonRunner.State.PASSED, "Stars: quick run should pass")
	_check(runner.stars == 3, "Stars: 1 s run should be 3 stars (got %d)" % runner.stars)
	runner.free()