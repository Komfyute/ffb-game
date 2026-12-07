extends SceneTree
## The steering wheel's motor self-tests (WheelTest) against a simulated wheel:
## a healthy one, a shaft that does not turn, a coupling that slips under high
## output, a sensor that reads backwards or jumps, and a key press.
## Also the motor guard (MotorGuard) on its own.
## Run: godot --headless --fixed-fps 60 -s res://tests/wheel_test_tests.gd

var _failures: int = 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)


## A wheel with a motor, inertia and friction, without a serial port.
class SimWheel extends ArduinoLink:
	## Acceleration at full motor output, and friction (deg/s^2).
	const MOTOR := 3000.0
	const FRICTION := 300.0
	const DAMPING := 2.0

	var angle: float = 0.0 # degrees, positive = left
	var velocity: float = 0.0
	var furthest: float = 0.0
	## Faults.
	var seized: bool = false
	## The coupling lets go above this output share.
	var slips_above: float = 2.0
	var sensor_backwards: bool = false
	var jump_at_time: float = -1.0
	var _clock: float = 0.0

	func is_receiving() -> bool:
		return true

	func _physics_process(delta: float) -> void:
		_clock += delta
		var output: float = float(force_command) / 32767.0
		# Clockwise output turns the wheel right, toward negative degrees.
		var drive: float = -output * MOTOR if absf(output) <= slips_above else 0.0
		if seized:
			drive = 0.0
		if is_zero_approx(velocity) and absf(drive) <= FRICTION:
			velocity = 0.0
		else:
			var slide: float = signf(velocity) if not is_zero_approx(velocity) else signf(drive)
			var next: float = velocity + (drive - slide * FRICTION - velocity * DAMPING) * delta
			velocity = 0.0 if drive == 0.0 and next * velocity < 0.0 else next
		angle += velocity * delta
		furthest = maxf(furthest, absf(angle))
		var shown: float = -angle if sensor_backwards else angle
		if jump_at_time >= 0.0 and _clock >= jump_at_time:
			shown += 200.0
		apply_state(roundi(-shown * COUNTS_PER_DEGREE), 1050, 750)


## Runs a test on `wheel` for at most `seconds`; returns [ok, message], or an
## empty array when it was still running at the end.
func _run_test(wheel: SimWheel, kind: WheelTest.Kind, seconds: float, key_at: float = -1.0) -> Array:
	root.add_child(wheel)
	var test := WheelTest.new(kind, wheel)
	var result: Array = []
	test.finished.connect(func(ok: bool, message: String) -> void: result.assign([ok, message]))
	root.add_child(test)
	var ticks: int = roundi(seconds * 60.0)
	for i in ticks:
		if i == roundi(key_at * 60.0):
			var key := InputEventKey.new()
			key.keycode = KEY_A
			key.pressed = true
			root.push_input(key)
		await physics_frame
		if not result.is_empty():
			break
	_check(result.is_empty() or wheel.force_command == 0, "the motor must be off when a test ends")
	test.free()
	_check(wheel.force_command == 0, "freeing a test must switch the motor off")
	_check(wheel.furthest <= wheel.steering_range_degrees * 0.5 + 1.0,
		"the wheel passed the end of its range (%.0f of %.0f)" % [wheel.furthest, wheel.steering_range_degrees * 0.5])
	root.remove_child(wheel)
	return result


## Feeds the guard a constant `wanted` output for `seconds`; returns the last output.
func _hold(guard: MotorGuard, wanted: float, seconds: float, follow_speed: float) -> float:
	var out: float = 0.0
	for i in roundi(seconds * 60.0):
		out = guard.filter(wanted, follow_speed, 1.0 / 60.0)
	return out


func _new_guard() -> MotorGuard:
	var guard := MotorGuard.new()
	guard.limit = 0.8
	guard.protect_from = 0.75
	guard.burst_seconds = 1.0
	guard.soften_ms = 60.0
	return guard


func _test_guard() -> void:
	var guard := _new_guard()
	var knee: float = guard.knee()
	# Below the knee nothing changes, however sudden or long.
	_check(is_equal_approx(guard.filter(0.5, 0.0, 1.0 / 60.0), 0.5), "a force below the knee must pass at once")
	_check(is_equal_approx(guard.filter(-knee, 0.0, 1.0 / 60.0), -knee), "a force at the knee must pass at once")
	_check(is_equal_approx(_hold(guard, 0.55, 10.0, 0.0), 0.55) and not guard.protecting, "a lasting force below the knee must stay")

	# A spike: the first tick is no more than the knee plus a fraction, and it never passes the limit.
	guard = _new_guard()
	var first: float = guard.filter(3.0, 500.0, 1.0 / 60.0)
	_check(first > knee and first < knee + (0.8 - knee) * 0.5, "a spike must rise over soften_ms, got %.3f" % first)
	var peak: float = _hold(guard, 3.0, 0.2, 500.0)
	_check(peak > first and peak <= 0.8, "a spike must end under the limit, got %.3f" % peak)
	_check(is_equal_approx(guard.filter(0.1, 0.0, 1.0 / 60.0), 0.1), "a force must fall at once")

	# A large force the shaft follows lasts about the burst, then sinks to the knee.
	guard = _new_guard()
	_check(_hold(guard, 1.0, 0.5, 500.0) > knee + 0.05 and not guard.protecting, "a followed large force should last half a second")
	_check(is_equal_approx(_hold(guard, 1.0, 3.0, 500.0), knee) and guard.protecting, "a lasting large force must sink to the knee")
	_check(is_equal_approx(_hold(guard, 1.0, 10.0, 500.0), knee), "and stay there while it is still asked for")
	# Asking for less gives the burst back.
	_hold(guard, 0.2, 2.5, 0.0)
	_check(not guard.protecting and _hold(guard, 1.0, 0.3, 500.0) > knee + 0.02, "the burst should come back below the knee")

	# The shaft does not follow: cut back within about half a second.
	guard = _new_guard()
	_check(is_equal_approx(_hold(guard, 1.0, 0.6, 0.0), knee) and guard.protecting, "a large force on a still shaft must be cut at once")

	# The link sends through the guard and reports the cut once.
	var link := SimWheel.new()
	link.seized = true
	root.add_child(link)
	var notices: Array[int] = [0]
	link.motor_protected.connect(func() -> void: notices[0] += 1)
	for i in 120:
		link.send_force(link.full_scale_torque * 2.0)
		await physics_frame
	_check(notices[0] == 1, "the link should report the cut once, got %d" % notices[0])
	_check(absf(float(link.force_command) / 32767.0) <= link.guard.knee() + 0.001, "the link must send the guarded output")
	link.send_output(1.0, false)
	_check(link.force_command == 32767, "an unguarded output (self-test) must pass as it is")
	link.free()


func _run() -> void:
	await _test_guard()
	# Range test: sweeps both ends, keeps going, stops on a key.
	var wheel := SimWheel.new()
	var end: float = wheel.steering_range_degrees * 0.5
	var result: Array = await _run_test(wheel, WheelTest.Kind.RANGE, 60.0, 40.0)
	_check(result.size() == 2 and not result[0] and "키" in result[1], "a key must stop the range test: %s" % [result])
	_check(wheel.furthest > end - 40.0, "the range test should reach near the ends (%.0f)" % wheel.furthest)
	_check(result.size() == 2 and "왕복" in result[1], "the range test should report its laps: %s" % [result])
	wheel.free()

	# A key during the countdown stops it before the wheel moves.
	wheel = SimWheel.new()
	result = await _run_test(wheel, WheelTest.Kind.FORCE, 5.0, 1.0)
	_check(result.size() == 2 and not result[0] and is_zero_approx(wheel.furthest), "a key in the countdown must stop the test: %s" % [result])
	wheel.free()

	# Force test: one shot, ends by itself inside the range with a result.
	wheel = SimWheel.new()
	result = await _run_test(wheel, WheelTest.Kind.FORCE, 60.0)
	_check(result.size() == 2 and result[0], "the force test should finish: %s" % [result])
	_check(wheel.angle < 0.0 and absf(wheel.velocity) < 30.0, "the force test should end stopped on the right (%.0f, %.0f)" % [wheel.angle, wheel.velocity])
	print("force test: ", result)
	wheel.free()

	# The shaft does not turn at all.
	wheel = SimWheel.new()
	wheel.seized = true
	result = await _run_test(wheel, WheelTest.Kind.RANGE, 30.0)
	_check(result.size() == 2 and not result[0] and "돌지 않습니다" in result[1], "a shaft that does not turn must be reported: %s" % [result])
	wheel.free()

	# The coupling holds for the slow moves and lets go under full output.
	wheel = SimWheel.new()
	wheel.slips_above = 0.8
	result = await _run_test(wheel, WheelTest.Kind.FORCE, 60.0)
	_check(result.size() == 2 and not result[0] and "연결" in result[1], "a slipping coupling must be reported: %s" % [result])
	wheel.free()

	# The sensor reads the other way round.
	wheel = SimWheel.new()
	wheel.sensor_backwards = true
	result = await _run_test(wheel, WheelTest.Kind.RANGE, 30.0)
	_check(result.size() == 2 and not result[0] and "센서" in result[1], "a backwards sensor must be reported: %s" % [result])
	wheel.free()

	# The sensor value jumps.
	wheel = SimWheel.new()
	wheel.jump_at_time = 4.0
	result = await _run_test(wheel, WheelTest.Kind.RANGE, 30.0)
	_check(result.size() == 2 and not result[0] and "튀었습니다" in result[1], "a sensor jump must be reported: %s" % [result])
	wheel.free()

	if _failures == 0:
		print("Wheel test tests passed")
	quit(1 if _failures > 0 else 0)
