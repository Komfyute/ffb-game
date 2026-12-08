extends SceneTree
## Steering: keyboard and wheel mapping, centre calibration, the paddles in a
## report, the end stop of the wheel's range, connection retries, and the
## feedback torque's direction and size (forward, reverse, low grip, 140 km/h).
## Run: godot --headless --fixed-fps 60 -s res://tests/steering_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")
const WHEEL_SCENE := preload("res://scenes/wheel/wheel.tscn")
const FULL_COMMAND := 32767
## Steering wheel angle of the lane change in the 140 km/h test.
const HIGH_SPEED_WHEEL_DEGREES := 8.0
var errors: Array[String] = []
var dt := 1.0 / Engine.physics_ticks_per_second


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	_test_mapping()
	_test_center_calibration()
	_test_end_stop()
	_test_trail_on_low_grip()
	await _test_gives_up_connecting()
	_test_paddle_report()
	await _test_feedback_direction()
	await _test_high_speed()
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
	else:
		print("Steering tests passed")
		quit()


## "중앙 보정": the sensor reading at the moment of calibration becomes
## straight ahead, also for the next connection (steering_raw_center).
func _test_center_calibration() -> void:
	var link := ArduinoLink.new()
	var frame := func(raw: int) -> PackedByteArray:
		var bytes := PackedByteArray([ArduinoLink.SYNC, 0, 0, 0, 0, 0, 0, 0, 0])
		bytes.encode_u16(1, raw)
		bytes.encode_u16(3, 1050 & ArduinoLink.ADC_MAX) # as sent: the 10 bits the ADC reads
		bytes.encode_u16(5, 750)
		return bytes
	_check(not link.calibrate_center(), "calibration without a wheel reading should fail")
	link.feed(frame.call(600))
	_check(absf(link.steering) > 0.1, "an off-centre reading should steer before calibration")
	_check(link.calibrate_center(), "calibration with a reading should succeed")
	_check(link.steering_raw_center == 600, "calibration should store the current reading as centre")
	_check(is_zero_approx(link.steering), "steering should be centred right after calibration")
	link.feed(frame.call(600 + roundi(ArduinoLink.COUNTS_PER_DEGREE * 30.0)))
	_check(absf(link.steering_degrees() + 30.0) < 0.5, "30 degrees clockwise after calibration should read -30, got %.1f" % link.steering_degrees())
	link.free()


## The two paddle bytes of a report: held state, one signal per press, and
## no press from what is not one (a paddle read pressed for a moment, a report
## with a byte lost on the way).
func _test_paddle_report() -> void:
	var link := ArduinoLink.new()
	var presses: Array[String] = []
	link.shift_up.connect(presses.append.bind("up"))
	link.shift_down.connect(presses.append.bind("down"))
	var frame := func(up: int, down: int) -> PackedByteArray:
		var bytes := PackedByteArray([ArduinoLink.SYNC, 0, 0, 0, 0, 0, 0, up, down])
		bytes.encode_u16(1, link.steering_raw_center)
		bytes.encode_u16(3, ArduinoLink.THROTTLE_RAW_MAX & ArduinoLink.ADC_MAX) # as sent: the 10 bits the ADC reads
		bytes.encode_u16(5, ArduinoLink.BRAKE_RAW_MIN)
		return bytes
	# The paddles as they are for `count` reports, by default long enough to count.
	var hold := func(up: int, down: int, count: int = ArduinoLink.PADDLE_DEBOUNCE_REPORTS) -> PackedByteArray:
		var bytes := PackedByteArray()
		for i in count:
			bytes.append_array(frame.call(up, down))
		return bytes
	link.feed(hold.call(0, 0))
	_check(not link.paddle_up and not link.paddle_down and presses.is_empty(), "released paddles should report nothing")
	# Reads that end in the middle of a report: a held paddle is one press.
	var held: PackedByteArray = hold.call(1, 0)
	link.feed(held.slice(0, 13))
	link.feed(held.slice(13) + held)
	_check(link.paddle_up and not link.paddle_down and presses == ["up"], "a held right paddle should be one shift up, got %s" % [presses])
	_check(is_zero_approx(link.throttle) and is_zero_approx(link.brake), "paddle bytes must not reach the pedals")
	link.feed(hold.call(0, 1))
	link.feed(hold.call(0, 0))
	link.feed(hold.call(0, 1))
	_check(not link.paddle_up and link.paddle_down and presses == ["up", "down", "down"], "two presses of the left paddle should be two shifts down, got %s" % [presses])

	# Noise on the paddle wires: pressed for less time than any finger.
	link.feed(hold.call(0, 0))
	presses.clear()
	link.feed(frame.call(1, 1) + hold.call(0, 0))
	link.feed(hold.call(1, 1, ArduinoLink.PADDLE_DEBOUNCE_REPORTS - 1) + hold.call(0, 0))
	_check(presses.is_empty() and not link.paddle_up and not link.paddle_down, "a paddle read pressed for a moment should not shift, got %s" % [presses])

	# A byte lost on the way: the next report's sync byte lands in the left
	# paddle's place. Those nine bytes are not a report; the report they ran
	# into (the wheel 30 degrees to the right) is read as usual.
	var short_report: PackedByteArray = frame.call(0, 0)
	short_report.remove_at(4)
	var turned: PackedByteArray = frame.call(0, 0)
	turned.encode_u16(1, link.steering_raw_center + roundi(ArduinoLink.COUNTS_PER_DEGREE * 30.0))
	link.feed(short_report + turned)
	_check(absf(link.steering_degrees() + 30.0) < 0.5, "the report after one with a byte missing should be read, steering is at %.1f" % link.steering_degrees())
	link.feed(hold.call(0, 0))
	_check(presses.is_empty(), "a report with a byte missing should not shift, got %s" % [presses])
	link.free()


## The test scene, not yet in the tree, without its serial link and engine sound.
func _silent_world() -> Node:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var audio: Node = world.get_node("Car/EngineAudio")
	audio.get_parent().remove_child(audio)
	audio.free()
	return world


## A steering wheel that always reports, without a serial port.
class FakeWheel extends ArduinoLink:
	func is_receiving() -> bool:
		return true

	func _physics_process(_delta: float) -> void:
		pass


## Motor command (share of full output, positive = clockwise) for a road
## torque given as a share of full scale, with the wheel at `degrees` (positive = left).
func _motor(link: ArduinoLink, degrees: float, road: float) -> float:
	link.apply_state(roundi(-degrees * ArduinoLink.COUNTS_PER_DEGREE), 1050, 750)
	link.send_force(road * link.full_scale_torque)
	return float(link.force_command) / FULL_COMMAND


## End stop of the steering range: at an end the motor never pushes the wheel
## further out, and past the end it pushes the wheel back in before anything else.
func _test_end_stop() -> void:
	var link := FakeWheel.new()
	# The end stop alone: open the motor guard completely.
	link.guard.limit = 1.0
	link.guard.protect_from = 1.0
	var end := link.steering_range_degrees * 0.5
	var fade := ArduinoLink.END_STOP_FADE_DEGREES
	var full := ArduinoLink.END_STOP_FULL_FORCE_DEGREES
	var near := func(value: float, wanted: float) -> bool: return absf(value - wanted) < 0.01

	_check(near.call(_motor(link, 0.0, 0.5), 0.5), "the end stop must not change the force at the centre")
	_check(near.call(_motor(link, -(end - fade - 1.0), 0.5), 0.5), "the end stop must not change the force before the fade")
	# Right end: clockwise (positive) force would turn the wheel further right.
	_check(near.call(_motor(link, -end, 0.5), 0.0), "force pushing right at the right end must be zero, got %.2f" % _motor(link, -end, 0.5))
	_check(near.call(_motor(link, -end, -0.5), -0.5), "force pushing back from the right end must stay")
	_check(near.call(_motor(link, end, -0.5), 0.0), "force pushing left at the left end must be zero, got %.2f" % _motor(link, end, -0.5))
	_check(near.call(_motor(link, end, 0.5), 0.5), "force pushing back from the left end must stay")
	_check(near.call(_motor(link, -(end - fade * 0.5), 0.5), 0.25), "outward force must fade toward the end")

	# Past the end: the push back in wins over the road, whatever the road wants.
	_check(near.call(_motor(link, -(end + full * 0.5), 1.0), -0.5), "past the right end the motor must push left even against the road, got %.2f" % _motor(link, -(end + full * 0.5), 1.0))
	_check(near.call(_motor(link, end + full * 0.5, -1.0), 0.5), "past the left end the motor must push right even against the road")
	_check(near.call(_motor(link, -(end + full * 0.5), 0.0), -0.5), "past the end the motor must push back without any road force")
	_check(near.call(_motor(link, -(end + full * 0.5), -0.25), -0.75), "a road force toward the centre adds to the push back")
	_check(near.call(_motor(link, -(end + full * 3.0), 1.0), -1.0), "the push back must stop at full motor output")
	_check(is_equal_approx(link.steering, -1.0), "the car must still read full lock past the end")
	link.gain = 0.1
	_check(near.call(_motor(link, -(end + full * 0.5), 0.0), -0.5), "the push back must not weaken with the force gain")
	link.gain = 1.0
	link.invert_force = true
	_check(near.call(_motor(link, -(end + full * 0.5), 0.0), 0.5), "invert_force must flip the push back like every other force")
	link.invert_force = false

	link.stop_motor()
	_check(link.force_command == 0, "stop_motor must switch the motor off past the end too")
	link.free()

	# Without reports the wheel angle is unknown: the last one must not hold a push.
	var silent := ArduinoLink.new()
	_check(near.call(_motor(silent, -(end + full), 0.0), 0.0), "a wheel that stopped reporting must get no end stop force")
	silent.free()


## On a slippery road the tyre slides at a smaller slip angle, so the pneumatic
## trail (and with it the steering weight) must fall away sooner than on dry asphalt.
func _test_trail_on_low_grip() -> void:
	var wheel: Wheel = WHEEL_SCENE.instantiate()
	var trail := func(grip: float, degrees: float) -> float:
		wheel.surface.friction = grip
		wheel._update_tire_constants(Wheel.NOMINAL_LOAD)
		return wheel._aligning_trail(0.0, tan(deg_to_rad(degrees)))
	var dry_small: float = trail.call(1.0, 0.01)
	var ice_small: float = trail.call(0.2, 0.01)
	var dry: float = trail.call(1.0, 3.0)
	var ice: float = trail.call(0.2, 3.0)
	_check(dry_small > 0.02 and dry_small < 0.05, "pneumatic trail at small slip should be a few centimetres, got %.3f m" % dry_small)
	_check(absf(ice_small - dry_small) < 0.001, "grip must not change the trail of a tyre that is not sliding")
	_check(dry > 0.5 * dry_small, "dry tyre should keep most of its trail at 3 degrees")
	_check(absf(ice) < 0.2 * dry, "at 3 degrees an icy tyre is sliding and must have lost its trail (dry %.3f m, ice %.3f m)" % [dry, ice])
	print("Pneumatic trail at 3 degrees: dry %.1f mm, ice %.1f mm" % [dry * 1000.0, ice * 1000.0])
	wheel.free()


## Driving forward, the road must turn the steering wheel back to the centre.
## In reverse the pneumatic trail is on the other side of the contact patch,
## so the tyre's own aligning moment turns around.
func _test_feedback_direction() -> void:
	var world: Node = _silent_world()
	var car: Car = world.get_node("Car")
	root.add_child(world)
	var front: Array[Wheel] = []
	for wheel in car.get_wheels():
		if wheel.is_steer:
			front.append(wheel)

	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * 3.6 < 40.0 and elapsed < 20.0:
		await physics_frame
		elapsed += dt
	Input.action_release("accelerate")
	Input.action_press("steer_left", 0.3)
	for i in roundi(1.5 / dt):
		await physics_frame
	var forward_torque := car.steering_feedback_torque
	_check(car.steering_angle > 0.0 and forward_torque > 0.1, "steering left while driving forward must give a clockwise (centring) torque, got %.2f Nm" % forward_torque)
	for wheel in front:
		_check(wheel.aligning_torque * wheel.current_lateral_force > 0.0, "driving forward, the tyre's aligning moment must act with the caster trail")
	Input.action_release("steer_left")

	# Brake to a stop, then a fresh press of the brake selects reverse.
	Input.action_press("brake")
	elapsed = 0.0
	while car.get_forward_speed() > 0.05 and elapsed < 20.0:
		await physics_frame
		elapsed += dt
	# Let the body stop rocking: a press while it still moves only holds the car.
	for i in roundi(1.0 / dt):
		await physics_frame
	Input.action_release("brake")
	await physics_frame
	Input.action_press("brake")
	elapsed = 0.0
	while car.get_forward_speed() * 3.6 > -8.0 and elapsed < 20.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() * 3.6 <= -8.0, "Failed to reach the reverse steering test speed")
	Input.action_press("steer_left", 0.3)
	for i in roundi(1.5 / dt):
		await physics_frame
	var reverse_torque := car.steering_feedback_torque
	for wheel in front:
		_check(absf(wheel.current_lateral_force) > 50.0, "the front tyres should carry side force in the reverse turn")
		_check(wheel.aligning_torque * wheel.current_lateral_force < 0.0, "in reverse, the tyre's aligning moment must act against the caster trail")
	Input.action_release("steer_left")
	Input.action_release("brake")
	print("Steering left at 40 km/h: %+.2f Nm; in reverse at %.0f km/h: %+.2f Nm" % [forward_torque, car.get_forward_speed() * 3.6, reverse_torque])
	world.queue_free()
	await process_frame


## Switched on with no wheel present, the link tries a few times without
## opening anything, then switches itself off (connect_failed).
func _test_gives_up_connecting() -> void:
	var link := ArduinoLink.new()
	link.port = "/dev/no-such-wheel"
	var failed: Array[bool] = [false]
	link.connect_failed.connect(func() -> void: failed[0] = true)
	root.add_child(link)
	var frames: int = 0
	while not failed[0] and frames < 60 * 10:
		await physics_frame
		frames += 1
	_check(failed[0], "connecting should give up without a wheel")
	_check(not link.enabled, "the link should switch itself off after failing")
	_check(frames >= 60 * ArduinoLink.RECONNECT_INTERVAL * (ArduinoLink.CONNECT_ATTEMPTS - 1) - 2, "should try %d times before giving up" % ArduinoLink.CONNECT_ATTEMPTS)
	for i in 200:
		await physics_frame
	_check(not link.is_link_open() and not link.enabled, "a switched-off link stays off")
	link.enabled = true
	_check(link.attempts_left() == ArduinoLink.CONNECT_ATTEMPTS and link.enabled, "switching on should start new tries")
	link.queue_free()


## The steering wheel turns the road wheels at the fixed steering ratio at every
## speed. Only the keyboard gets the speed-dependent reduction.
func _test_mapping() -> void:
	var car := Car.new()
	var link := ArduinoLink.new()
	car.arduino = link
	var lock := deg_to_rad(car.max_steering_angle_degrees)
	var previous_scale := 1.1
	for speed in [0.0, 15.0, 30.0, 55.0]:
		var scale := car._steering_scale(speed)
		_check(scale < previous_scale and scale > 0.0, "Steering scale must decrease with speed")
		_check(is_equal_approx(scale, car._steering_scale(-speed)), "Reverse speed must use the same steering scale")
		previous_scale = scale
		for input in [-1.0, -0.5, -0.2, 0.0, 0.2, 0.5, 1.0]:
			car.wheel_connected = false
			var key_angle := _keyboard_angle(car, input, speed)
			_check(absf(car.steering_input_for_angle(key_angle, speed) - input) < 0.0001, "Keyboard steering input/angle mapping is not invertible")
			_check(absf(key_angle) <= lock * scale + 0.0001, "Keyboard steering must shrink with speed")

			car.wheel_connected = true
			link.steering = input
			car._update_steering(speed, dt)
			_check(absf(rad_to_deg(car.steering_angle) - link.steering_degrees() / car.steering_ratio) < 0.0001, "The steering wheel must turn the road wheels at the fixed steering ratio at %.0f m/s" % speed)
			_check(is_equal_approx(car.get_handwheel_degrees(), link.steering_degrees()), "HUD must show the real handwheel angle")

	# A wheel with more travel than the car's steering lock stops at the lock.
	var range_degrees := link.steering_range_degrees
	link.steering_range_degrees = 1440.0
	link.steering = 1.0
	car._update_steering(0.0, dt)
	_check(is_equal_approx(car.steering_angle, lock), "The steering wheel must not turn the road wheels past the steering lock")
	link.steering_range_degrees = range_degrees

	link.steering = 0.2
	var wheel_degrees := link.steering_degrees()
	car._update_steering(0.0, dt)
	var low_angle := car.steering_angle
	car._update_steering(140.0 / 3.6, dt)
	var high_angle := car.steering_angle
	_check(low_angle > 0.0 and is_equal_approx(high_angle, low_angle), "The steering wheel must not be reduced at high speed")
	car.wheel_connected = false
	var key_input := wheel_degrees / (car.max_steering_angle_degrees * car.steering_ratio)
	var key_high := _keyboard_angle(car, key_input, 140.0 / 3.6)
	_check(is_equal_approx(_keyboard_angle(car, key_input, 0.0), low_angle), "Keyboard and wheel must steer the same at a standstill")
	_check(key_high < low_angle * 0.2 and key_high > 0.0, "Keyboard steering is not reduced at high speed")
	print("%.0f-degree wheel input: %.2f deg road-wheel angle at any speed; the same keyboard input at 140 km/h: %.2f deg" % [wheel_degrees, rad_to_deg(high_angle), rad_to_deg(key_high)])
	car.free()
	link.free()


## Road-wheel angle the keyboard settles at for a steering axis value (positive = left).
func _keyboard_angle(car: Car, axis: float, speed: float) -> float:
	Input.action_press("steer_left" if axis >= 0.0 else "steer_right", absf(axis))
	car.steering_angle = 0.0
	car._update_steering(speed, 10.0)
	Input.action_release("steer_left")
	Input.action_release("steer_right")
	return car.steering_angle


func _test_high_speed() -> void:
	var world: Node = _silent_world()
	var car: Car = world.get_node("Car")
	var fake := FakeWheel.new()
	world.add_child(fake)
	car.arduino = fake
	root.add_child(world)
	Input.action_press("accelerate")
	Input.action_press("brake")
	for i in roundi(2.0 / dt):
		await physics_frame
	Input.action_release("accelerate")
	Input.action_release("brake")
	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * 3.6 < 140.0 and elapsed < 20.0:
		await physics_frame
		elapsed += dt
	Input.action_release("accelerate")
	_check(car.get_forward_speed() * 3.6 >= 140.0, "Failed to reach high-speed steering test speed")
	# The wheel is not reduced with speed, so this is a real motorway input.
	var lane_change := HIGH_SPEED_WHEEL_DEGREES / (fake.steering_range_degrees * 0.5)
	fake.steering = lane_change
	var peak_yaw := 0.0
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	_check(is_finite(peak_yaw) and peak_yaw < 1.0, "Excessive yaw rate in the high-speed steering test")
	_check(car.get_forward_speed() * 3.6 > 100.0, "Car lost control during high-speed steering")
	_check(absf(rad_to_deg(car.steering_angle) - HIGH_SPEED_WHEEL_DEGREES / car.steering_ratio) < 0.001, "The steering wheel must keep the fixed steering ratio at 140 km/h")
	var kingpin := 0.0
	for wheel in car.get_wheels():
		if wheel.is_steer:
			kingpin += wheel.aligning_torque + Car.CASTER_TRAIL * wheel.current_lateral_force
	var column_torque := -kingpin / car.steering_ratio * (1.0 - car.power_steering_assist)
	_check(column_torque > 0.3 and absf(car.steering_feedback_torque - column_torque) < 0.001, "At 140 km/h the feedback must be the full column torque, not reduced with speed (%.2f Nm, column %.2f Nm)" % [car.steering_feedback_torque, column_torque])
	var feedback := car.steering_feedback_torque
	fake.steering = -lane_change
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	fake.steering = 0.0
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	_check(is_finite(peak_yaw) and peak_yaw < 1.0, "Excessive yaw rate during high-speed direction changes")
	_check(car.get_forward_speed() * 3.6 > 100.0, "Car spun during the high-speed lane-change test")
	print("140 km/h, +/-%.0f-degree handwheel input: peak yaw %.2f rad/s, feedback %+.2f Nm, final speed %.1f km/h" % [HIGH_SPEED_WHEEL_DEGREES, peak_yaw, feedback, car.get_forward_speed() * 3.6])
	world.queue_free()
	await process_frame
