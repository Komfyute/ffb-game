extends SceneTree
## Run: godot --headless --fixed-fps 60 -s res://tests/steering_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")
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
	await _test_gives_up_connecting()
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
		var bytes := PackedByteArray([ArduinoLink.SYNC, 0, 0, 0, 0, 0, 0])
		bytes.encode_u16(1, raw)
		bytes.encode_u16(3, 1050)
		bytes.encode_u16(5, 750)
		return bytes
	_check(not link.calibrate_center(), "calibration without a wheel reading should fail")
	link.feed(frame.call(600))
	_check(absf(link.steering) > 0.1, "an off-centre reading should steer before calibration")
	_check(link.calibrate_center(), "calibration with a reading should succeed")
	_check(link.steering_raw_center == 600, "calibration should store the current reading as centre")
	_check(is_zero_approx(link.steering), "steering should be centred right after calibration")
	link.feed(frame.call(600 + roundi(link.counts_per_degree * 30.0)))
	_check(absf(link.steering_degrees() + 30.0) < 0.5, "30 degrees clockwise after calibration should read -30, got %.1f" % link.steering_degrees())
	link.free()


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
	_check(link.attempts_left() == ArduinoLink.CONNECT_ATTEMPTS and link.is_connecting(), "switching on should start new tries")
	link.queue_free()


func _test_mapping() -> void:
	var car := Car.new()
	var link := ArduinoLink.new()
	car.arduino = link
	car.wheel_connected = true
	var previous_scale := 1.1
	for speed in [0.0, 15.0, 30.0, 55.0]:
		var scale := car._steering_scale(speed)
		_check(scale < previous_scale and scale > 0.0, "Steering scale must decrease with speed")
		_check(is_equal_approx(scale, car._steering_scale(-speed)), "Reverse speed must use the same steering scale")
		previous_scale = scale
		for input in [-1.0, -0.5, -0.2, 0.0, 0.2, 0.5, 1.0]:
			link.steering = input * car.max_steering_angle_degrees * car.steering_ratio / (link.steering_range_degrees * 0.5)
			car._update_steering(speed, dt)
			var angle := car.steering_angle
			_check(absf(car.steering_input_for_angle(angle, speed) - input) < 0.0001, "Steering input/angle mapping is not invertible")
			_check(is_equal_approx(car.get_handwheel_degrees(), link.steering * link.steering_range_degrees * 0.5), "HUD must show the real handwheel angle")
			if absf(input) < 0.9:
				var sensitivity := car._steering_sensitivity
				link.steering += 0.001 * car.max_steering_angle_degrees * car.steering_ratio / (link.steering_range_degrees * 0.5)
				car._update_steering(speed, dt)
				var measured := (car.steering_angle - angle) / (0.001 * deg_to_rad(car.max_steering_angle_degrees))
				_check(absf(measured - sensitivity) < 0.002, "Force-feedback gain does not match steering sensitivity")
	link.steering = 0.2
	car._update_steering(0.0, dt)
	var low_angle := absf(car.steering_angle)
	car._update_steering(140.0 / 3.6, dt)
	var high_angle := absf(car.steering_angle)
	_check(high_angle < low_angle * 0.2 and high_angle > 0.0, "Physical-wheel steering is not reduced at high speed")
	var input := link.steering * link.steering_range_degrees * 0.5 / (car.max_steering_angle_degrees * car.steering_ratio)
	car.wheel_connected = false
	car.steering_angle = 0.0
	Input.action_press("steer_left", input)
	car._update_steering(140.0 / 3.6, 1.0)
	Input.action_release("steer_left")
	_check(absf(car.steering_angle - high_angle) < 0.0001, "Keyboard and wheel input must use the same speed curve")
	print("90-degree wheel input: low-speed %.2f deg, 140 km/h %.2f deg road-wheel angle" % [rad_to_deg(low_angle), rad_to_deg(high_angle)])
	car.free()
	link.free()


func _test_high_speed() -> void:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var car: Car = world.get_node("Car")
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()
	var fake_script := GDScript.new()
	fake_script.source_code = "extends ArduinoLink\nfunc is_receiving() -> bool:\n\treturn true\nfunc _physics_process(_delta: float) -> void:\n\tpass\n"
	_check(fake_script.reload() == OK, "Could not create the test steering wheel")
	var fake: ArduinoLink = fake_script.new()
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
	fake.steering = 0.2
	var peak_yaw := 0.0
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	_check(is_finite(peak_yaw) and peak_yaw < 1.0, "Excessive yaw rate in the high-speed steering test")
	_check(car.get_forward_speed() * 3.6 > 100.0, "Car lost control during high-speed steering")
	fake.steering = -0.2
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	fake.steering = 0.0
	for i in roundi(1.0 / dt):
		await physics_frame
		peak_yaw = maxf(peak_yaw, absf(car.angular_velocity.dot(car.global_basis.y)))
	_check(is_finite(peak_yaw) and peak_yaw < 1.0, "Excessive yaw rate during high-speed direction changes")
	_check(car.get_forward_speed() * 3.6 > 100.0, "Car spun during the high-speed lane-change test")
	print("140 km/h, +/-90-degree handwheel input: peak yaw %.2f rad/s, final speed %.1f km/h" % [peak_yaw, car.get_forward_speed() * 3.6])
	world.queue_free()
	await process_frame
