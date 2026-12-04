extends SceneTree
## Headless end-to-end check of the driving-lesson flow without the autoload:
## apply a vehicle preset and a road surface to the car, then a ScenarioOverlay
## that holds the car for the briefing and releases it on start. Finally drives
## on ice with full throttle and asserts the telemetry detects wheelspin without
## producing NaN. Run:
##   godot --headless --fixed-fps 60 -s res://tests/scenario_flow_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")

var errors: Array[String] = []
var dt := 1.0 / Engine.physics_ticks_per_second


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	await _test_flow()
	if errors.is_empty():
		print("Scenario flow tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


func _wheel_by_name(car: Node, wheel_name: String) -> Wheel:
	return car.get_node(wheel_name) as Wheel


func _test_flow() -> void:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var car: Car = world.get_node("Car")
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()

	# RWD passenger car on black ice, applied before the car enters the tree.
	var preset := VehiclePreset.new()
	preset.drive_layout = VehiclePreset.Drive.RWD
	preset.mass_kg = 1520.0
	preset.engine_displacement_liters = 2.0
	preset.engine_redline_rpm = 6700.0
	preset.tire_friction = 0.9
	preset.apply_to(car)

	var surface := SurfaceProfile.new()
	surface.display_name = "블랙아이스"
	surface.friction_multiplier = 0.15
	surface.rolling_resistance_multiplier = 1.0
	surface.apply_to(car)

	var scenario := Scenario.new()
	scenario.display_name = "블랙아이스"
	scenario.surface = surface
	scenario.briefing = "테스트 브리핑"

	var overlay := ScenarioOverlay.new()
	overlay.scenario = scenario
	overlay.car = car
	world.add_child(overlay)
	root.add_child(world)
	await process_frame

	# Preset and surface landed on the car.
	var fr := _wheel_by_name(car, "FR")
	var rr := _wheel_by_name(car, "RR")
	_check(not fr.is_drive and rr.is_drive, "RWD preset must drive only the rear axle")
	_check(is_equal_approx(fr.friction, 0.9 * 0.15), "Ice surface friction wrong on front (%.4f)" % fr.friction)
	_check(is_equal_approx(rr.friction, 0.9 * 0.15), "Ice surface friction wrong on rear (%.4f)" % rr.friction)

	# Briefing holds the car by locking the controls while physics keeps running,
	# so the suspension stays settled and the car does not jump on start.
	_check(not car.controls_enabled, "Car input must be locked during the briefing")
	_check(car.is_physics_processing(), "Car must keep simulating during the briefing")
	_check(overlay._brief.visible, "Briefing panel must be visible before start")
	_check(not overlay._info.visible, "Live info must be hidden before start")

	# Starting unlocks the controls.
	overlay._start()
	await physics_frame
	_check(car.controls_enabled, "Car input must unlock after start")
	_check(not overlay._brief.visible, "Briefing panel must hide after start")
	_check(overlay._info.visible, "Live info must show after start")

	# Full throttle on ice should spin the driven wheels; the coach reacts.
	Input.action_press("accelerate")
	var spin_seen := false
	for i in roundi(2.5 / dt):
		await physics_frame
		if car.telemetry != null and car.telemetry.wheelspin:
			spin_seen = true
	Input.action_release("accelerate")

	_check(spin_seen, "Full throttle on ice must register wheelspin")
	_check(car.telemetry != null, "Telemetry must exist after physics ticks")
	if car.telemetry != null:
		_check(car.telemetry.state_label() == "휠스핀", "State must read 휠스핀 while spinning (got %s)" % car.telemetry.state_label())
		var hint := overlay._hint_text(car.telemetry)
		_check(not hint.is_empty(), "Coach hint must appear while spinning")
		_check(hint.contains("헛돕") or hint.contains("가속"), "Wheelspin hint must coach throttle (got %s)" % hint)
		_check(is_finite(car.telemetry.body_slip), "Body slip must be finite")
		_check(is_finite(car.telemetry.front_use) and is_finite(car.telemetry.rear_use), "Grip use must be finite")
	_check(is_finite(car.get_forward_speed()), "Forward speed must be finite after the ice run")
	_check(is_finite(car.linear_velocity.length()), "Linear velocity must be finite after the ice run")

	world.queue_free()
	await process_frame