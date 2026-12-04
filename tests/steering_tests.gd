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
	await _test_high_speed()
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
	else:
		print("Steering tests passed")
		quit()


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
