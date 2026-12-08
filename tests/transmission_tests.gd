extends SceneTree
## The gearbox on the flat test ground. Automatic: shift points and hunting,
## kickdown, pedal mapping, and the change between drive and reverse with the
## pedals (keyboard) and with the paddles (steering wheel). Manual: gears by
## paddle, and the engine stalling. The paddles as pedals.
## Run: godot --headless --fixed-fps 60 -s res://tests/transmission_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")
const KMH := 3.6

var world: Node
var car: Car
var dt := 1.0 / Engine.physics_ticks_per_second
var errors: Array[String] = []
## The steering wheel of the tests that have one (_reset(true)).
var wheel: FakeWheel


## A steering wheel that always reports, without a serial port. Pedals and
## paddles are set with _wheel_input().
class FakeWheel extends ArduinoLink:
	func is_receiving() -> bool:
		return true

	func _physics_process(_delta: float) -> void:
		pass


func _initialize() -> void:
	_run.call_deferred()


func _reset(with_wheel: bool = false) -> void:
	_release_inputs()
	if world != null:
		world.queue_free()
		await physics_frame
	world = TEST_SCENE.instantiate()
	(world.get_node("CSGBox3D") as CSGBox3D).size = Vector3(20000.0, 1.0, 20000.0)
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	car = world.get_node("Car") as Car
	wheel = null
	if with_wheel:
		wheel = FakeWheel.new()
		world.add_child(wheel)
		car.arduino = wheel
		_wheel_input(0.0, 0.0)
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()
	root.add_child(world)
	Input.action_press("accelerate")
	Input.action_press("brake")
	await _wait(2.0)
	Input.action_release("accelerate")
	Input.action_release("brake")


func _wait(seconds: float) -> void:
	for i in roundi(seconds / dt):
		await physics_frame


func _release_inputs() -> void:
	for action in ["accelerate", "brake"]:
		Input.action_release(action)


## What the wheel reports: pedals 0..1 and the paddles held or not.
func _wheel_input(throttle: float, brake: float, up: bool = false, down: bool = false) -> void:
	wheel.apply_state(
		0,
		roundi(lerpf(ArduinoLink.THROTTLE_RAW_MAX, ArduinoLink.THROTTLE_RAW_MIN, throttle)),
		roundi(lerpf(ArduinoLink.BRAKE_RAW_MAX, ArduinoLink.BRAKE_RAW_MIN, brake)),
		up, down
	)


## One press of a paddle (+1 = right / up, -1 = left / down), pedals released.
func _tap_paddle(step: int) -> void:
	_wheel_input(0.0, 0.0, step > 0, step < 0)
	_wheel_input(0.0, 0.0)


## Waits until the car is slower than 0.1 m/s (at most `seconds`).
func _wait_stopped(seconds: float = 15.0) -> void:
	var elapsed := 0.0
	while absf(car.get_forward_speed()) > 0.1 and elapsed < seconds:
		await physics_frame
		elapsed += dt


## Waits until the car reaches `kmh` (negative = backwards; at most `seconds`).
func _wait_speed(kmh: float, seconds: float = 20.0) -> void:
	var elapsed := 0.0
	while car.get_forward_speed() * KMH * signf(kmh) < absf(kmh) and elapsed < seconds:
		await physics_frame
		elapsed += dt


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	_test_pedal_mapping()
	await _test_pedal_cycles(80.0, 0.8)
	await _test_pedal_cycles(80.0, 0.2)
	await _test_pedal_cycles(120.0, 0.8)
	await _test_full_throttle()
	await _test_cruise_and_kickdown()
	await _test_reverse()
	await _test_shift_limits()
	await _test_paddle_selector()
	await _test_manual()
	await _test_stall()
	await _test_paddle_pedals()
	_release_inputs()
	world.queue_free()
	await process_frame
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
	else:
		print("Transmission tests passed")
		quit(0)


func _test_pedal_cycles(target_speed: float, on_time: float) -> void:
	await _reset()
	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * KMH < target_speed and elapsed < 15.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() * KMH >= target_speed, "Failed to reach pedal-cycle test speed")
	var initial_gear := car.transmission_gear
	var min_speed := INF
	var max_speed := 0.0
	var max_gear := initial_gear
	var shifts: Array[String] = []
	var last_gear := initial_gear
	for tick in roundi(16.0 / dt):
		var speed := car.get_forward_speed() * KMH
		if speed > target_speed + 5.0:
			Input.action_release("accelerate")
			Input.action_press("brake")
		elif speed < target_speed - 5.0 or fmod(tick * dt, 2.0) < on_time:
			Input.action_release("brake")
			Input.action_press("accelerate")
		else:
			Input.action_release("brake")
			Input.action_release("accelerate")
		await physics_frame
		speed = car.get_forward_speed() * KMH
		min_speed = minf(min_speed, speed)
		max_speed = maxf(max_speed, speed)
		max_gear = maxi(max_gear, car.transmission_gear)
		if car.transmission_gear != last_gear:
			shifts.append("%d>%d @ %.1f km/h pedal %.1f output %.0f rpm" % [last_gear, car.transmission_gear, speed, car.throttle_position, car.drivetrain.get_output_speed() * 60.0 / TAU])
			last_gear = car.transmission_gear
	print("pedal cycles %.0f km/h, %.1fs on: speed %.1f..%.1f km/h, initial %d, max %d, shifts %s" % [target_speed, on_time, min_speed, max_speed, initial_gear, max_gear, shifts])
	_check(min_speed >= target_speed - 6.0 and max_speed <= target_speed + 6.0, "Pedal cycle test left the intended speed range")
	_check(max_gear <= 5, "Repeated pedal cycles shifted into an unexpectedly high gear")
	_check(shifts.size() <= 3, "Repeated pedal cycles caused excessive shifting")


func _test_full_throttle() -> void:
	await _reset()
	Input.action_press("accelerate")
	var elapsed := 0.0
	var last_gear := car.transmission_gear
	var shifts: Array[String] = []
	var checked_ratio := false
	var gear_at_80 := 0
	while car.get_forward_speed() * KMH < 140.0 and elapsed < 20.0:
		var previous_output_rpm := car.drivetrain.get_output_speed() * 60.0 / TAU
		await physics_frame
		elapsed += dt
		var speed := car.get_forward_speed() * KMH
		if speed >= 80.0 and gear_at_80 == 0:
			gear_at_80 = car.transmission_gear
		if speed > 60.0 and speed < 140.0 and not car.is_shifting():
			# Turbine speed must match the engaged gearbox ratio regardless of tyre slip.
			var output_rpm := car.drivetrain.get_output_speed() * 60.0 / TAU
			var turbine_rpm := car.drivetrain.get_turbine_speed() * 60.0 / TAU
			var geared_rpm: float = output_rpm * car.forward_gear_ratios[car.transmission_gear - 1]
			_check(absf(turbine_rpm / geared_rpm - 1.0) < 0.15, "Turbine speed disagrees with the engaged gearbox ratio")
			# Compare the output shaft with road speed only once every driven tyre
			# has stopped spinning up (a hard launch with an open diff can slip one).
			var max_wheel_error := 0.0
			var driven_radius := 0.315
			for wheel in car.get_wheels():
				if wheel.is_drive:
					driven_radius = wheel.radius
					var ws := wheel.angular_speed * wheel.radius * KMH
					max_wheel_error = maxf(max_wheel_error, absf(ws / maxf(speed, 0.1) - 1.0))
			if max_wheel_error < 0.05:
				var road_output_rpm := speed / KMH / driven_radius * car.final_drive_ratio * 60.0 / TAU
				_check(absf(output_rpm / road_output_rpm - 1.0) < 0.15, "Output shaft speed disagrees with tyre and final-drive ratios")
			checked_ratio = true
		if car.transmission_gear != last_gear:
			var gear := car.transmission_gear
			shifts.append("%d>%d @ %.1f km/h, output %.0f rpm" % [last_gear, gear, speed, previous_output_rpm])
			_check(gear == last_gear + 1, "Full throttle did not upshift one gear at a time")
			_check(previous_output_rpm * car.forward_gear_ratios[last_gear - 1] > car.shift_up_rpm - 100.0, "Full-throttle upshift occurred before the physical ratio reached its shift point")
			_check(previous_output_rpm * car.forward_gear_ratios[gear - 1] > car.shift_down_rpm + 200.0, "Upshift selected a gear below the full-load downshift point")
			last_gear = gear
	print("full throttle: 140 km/h in %.2fs, gear at 80 %d, shifts %s" % [elapsed, gear_at_80, shifts])
	_check(car.get_forward_speed() * KMH >= 140.0, "Full-throttle acceleration failed to reach 140 km/h")
	_check(gear_at_80 == 2, "Full-throttle acceleration selected an unexpected gear at 80 km/h")
	_check(shifts.size() >= 2, "Full-throttle acceleration did not upshift normally")
	_check(checked_ratio, "No road-speed/shaft-speed samples were checked")


func _test_cruise_and_kickdown() -> void:
	await _reset()
	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * KMH < 80.0 and elapsed < 15.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() * KMH >= 80.0, "Cruise test failed to reach 80 km/h")
	var shifts: Array[String] = []
	var last_gear := car.transmission_gear
	var late_shifts := 0
	var min_speed := INF
	var max_speed := 0.0
	for tick in roundi(20.0 / dt):
		var speed := car.get_forward_speed() * KMH
		Input.action_press("accelerate", clampf(0.16 + (80.0 - speed) * 0.035, 0.0, 0.5))
		await physics_frame
		if tick > roundi(10.0 / dt):
			min_speed = minf(min_speed, car.get_forward_speed() * KMH)
			max_speed = maxf(max_speed, car.get_forward_speed() * KMH)
		if car.transmission_gear != last_gear:
			shifts.append("%d>%d @ %.1f km/h" % [last_gear, car.transmission_gear, car.get_forward_speed() * KMH])
			if tick > roundi(10.0 / dt):
				late_shifts += 1
			last_gear = car.transmission_gear
	var cruise_gear := car.transmission_gear
	print("cruise: speed %.1f..%.1f km/h, gear %d, shifts %s" % [min_speed, max_speed, cruise_gear, shifts])
	_check(min_speed > 73.0 and max_speed < 87.0, "Cruise test did not maintain approximately 80 km/h")
	_check(cruise_gear >= 4, "Sustained light throttle did not eventually select a cruising gear")
	_check(late_shifts <= 1, "Gear hunted during steady light-throttle cruise")
	Input.action_press("accelerate")
	await _wait(1.5)
	print("kickdown: %d>%d @ %.1f km/h" % [cruise_gear, car.transmission_gear, car.get_forward_speed() * KMH])
	_check(car.transmission_gear < cruise_gear, "Full-throttle kickdown did not downshift")
	Input.action_release("accelerate")
	Input.action_press("brake")
	elapsed = 0.0
	while car.get_forward_speed() > 0.5 and elapsed < 10.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() <= 0.5, "Braking test did not stop")
	Input.action_press("accelerate")
	await _wait(2.0)
	_check(car.transmission_gear == 1, "Transmission did not return to first after braking to a stop")


## Without a gear selector (keyboard) the pedals choose the direction too.
func _test_pedal_mapping() -> void:
	_release_inputs()
	var test_car := Car.new()
	# Stands for the keyboard's two keys, as analog values.
	var link := Pedals.new()
	link.brake = 0.6
	test_car._read_pedals(5.0, 1.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.6) and test_car.throttle_position == 0.0, "Reverse request must brake while moving forward")
	test_car._read_pedals(0.0, 2.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.6), "Braking to a stop and holding the pedal must not engage reverse")
	link.brake = 0.0
	test_car._read_pedals(0.0, 0.1)
	link.brake = 0.6
	test_car._read_pedals(-5.0, 1.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.6) and test_car.throttle_position == 0.0, "Direction must not change at speed while rolling backward")
	# Release, then a fresh press at a standstill.
	link.brake = 0.0
	test_car._read_pedals(0.0, 0.1)
	link.brake = 0.6
	test_car._gear_index = 3
	test_car._shift_timer = 0.3
	test_car._shift_cooldown_timer = 0.8
	test_car._shift_load = 0.7
	test_car._read_pedals(0.1, 0.1)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.6) and test_car.throttle_position == 0.0, "Brake at a standstill must hold the car before reverse engages")
	test_car._read_pedals(0.1, Car.REVERSE_ENGAGE_SECONDS)
	_check(test_car.transmission_gear == -1 and is_equal_approx(test_car.throttle_position, 0.6) and test_car.brake_position == 0.0, "Analog brake must drive in reverse near a stop")
	link.throttle = 0.4
	test_car._read_pedals(0.0, 1.0)
	_check(test_car.transmission_gear == -1 and is_equal_approx(test_car.brake_position, 0.6) and is_equal_approx(test_car.throttle_position, 0.4), "Both pedals must apply throttle and brake together in reverse")
	_check(test_car._gear_index == 0 and test_car._shift_timer == 0.0 and test_car._shift_cooldown_timer == 0.0 and test_car._shift_load == 0.0, "Direction change must reset shift state")
	link.brake = 0.0
	link.throttle = 0.4
	test_car._read_pedals(-5.0, 1.0)
	_check(test_car.transmission_gear == -1 and is_equal_approx(test_car.brake_position, 0.4) and test_car.throttle_position == 0.0, "Forward request must brake while moving backward")
	test_car._read_pedals(5.0, 1.0)
	_check(test_car.transmission_gear == -1 and is_equal_approx(test_car.brake_position, 0.4) and test_car.throttle_position == 0.0, "Direction must not change at speed while rolling forward")
	test_car._read_pedals(-0.1, 1.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.throttle_position, 0.4) and test_car.brake_position == 0.0, "Analog accelerator must drive forward near a stop")
	link.brake = 0.7
	test_car._read_pedals(0.0, 1.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.7) and is_equal_approx(test_car.throttle_position, 0.4), "Both pedals must apply throttle and brake together without changing direction")
	# A wheel with pedals has the paddles as its selector: its pedals, and the
	# keyboard beside it, are plain pedals.
	link.brake = 0.0
	link.throttle = 0.0
	var wheel_link := ArduinoLink.new()
	test_car.arduino = wheel_link
	test_car.wheel_connected = true
	wheel_link.brake = 0.6
	test_car._read_pedals(0.0, 0.1)
	test_car._read_pedals(0.0, 2.0 * Car.REVERSE_ENGAGE_SECONDS)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.6) and test_car.throttle_position == 0.0, "Holding the brake pedal of a wheel must not select reverse")
	wheel_link.brake = 0.0
	test_car._read_pedals(0.0, 0.1)
	Input.action_press("brake", 0.5)
	test_car._read_pedals(0.0, 0.1)
	test_car._read_pedals(0.0, 2.0 * Car.REVERSE_ENGAGE_SECONDS)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 0.5), "The keyboard must add to a connected wheel's pedals")
	# As pedals, the paddles replace the pedals and choose the direction again.
	Input.action_release("brake")
	test_car._read_pedals(0.0, 0.1)
	test_car.paddle_pedals = true
	wheel_link.throttle = 1.0
	test_car._read_pedals(0.0, 1.0)
	_check(test_car.throttle_position == 0.0, "The pedals must be ignored while the paddles are the pedals")
	wheel_link.paddle_down = true
	test_car._read_pedals(0.0, 0.1)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.brake_position, 1.0), "The left paddle must brake")
	test_car._read_pedals(0.0, Car.REVERSE_ENGAGE_SECONDS)
	_check(test_car.transmission_gear == -1 and is_equal_approx(test_car.throttle_position, 1.0) and test_car.brake_position == 0.0, "Holding the left paddle at a standstill must select reverse")
	wheel_link.paddle_down = false
	wheel_link.paddle_up = true
	test_car._read_pedals(-0.1, 1.0)
	_check(test_car.transmission_gear == 1 and is_equal_approx(test_car.throttle_position, 1.0), "The right paddle must drive forward")
	_release_inputs()
	test_car.free()
	wheel_link.free()


## Two analog pedal values on the keyboard's actions.
class Pedals extends RefCounted:
	var throttle: float = 0.0:
		set(value):
			throttle = value
			_press("accelerate", value)
	var brake: float = 0.0:
		set(value):
			brake = value
			_press("brake", value)

	func _press(action: String, strength: float) -> void:
		if strength > 0.0:
			Input.action_press(action, strength)
		else:
			Input.action_release(action)



func _test_reverse() -> void:
	await _reset()
	Input.action_press("accelerate")
	await _wait(2.0)
	_check(car.get_forward_speed() > 2.0, "Forward acceleration failed")
	Input.action_release("accelerate")
	Input.action_press("brake")
	await _wait(0.1)
	_check(car.get_forward_speed() > 0.15 and car.transmission_gear > 0 and car.brake_position > 0.0, "Reverse request did not brake while moving forward")
	var elapsed := 0.0
	while car.get_forward_speed() > 0.05 and elapsed < 10.0:
		await physics_frame
		elapsed += dt
	await _wait(2.0)
	_check(car.transmission_gear == 1 and absf(car.get_forward_speed()) < 0.2, "Holding the brake after stopping must keep the car stopped in drive")
	# A fresh press at a standstill, held, selects reverse.
	Input.action_release("brake")
	await physics_frame
	Input.action_press("brake")
	elapsed = 0.0
	while car.get_forward_speed() > -2.0 and elapsed < 10.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() < -2.0 and car.transmission_gear == -1, "Holding a fresh brake press did not switch to reverse and drive backward")
	Input.action_release("brake")
	Input.action_press("accelerate")
	await _wait(0.1)
	_check(car.get_forward_speed() < -0.15 and car.transmission_gear == -1 and car.brake_position > 0.0, "Forward request did not brake while moving backward")
	elapsed = 0.0
	while car.get_forward_speed() < 2.0 and elapsed < 10.0:
		await physics_frame
		elapsed += dt
	_check(car.get_forward_speed() > 2.0 and car.transmission_gear > 0, "Holding accelerator did not switch to forward and drive forward")
	print("automatic direction changes: forward -> reverse -> forward")


func _test_shift_limits() -> void:
	await _reset()
	car.process_mode = Node.PROCESS_MODE_DISABLED
	# At this road-equivalent output speed, first exceeds the light upshift
	# point, but the widely spaced second gear would put the turbine below idle.
	car.forward_gear_ratios = PackedFloat32Array([3.5, 1.0])
	car._gear_index = 0
	car._shift_load = 0.0
	car.throttle_position = 0.0
	car.drivetrain._speed[Drivetrain.OUTPUT] = 900.0 * TAU / 60.0
	car._update_transmission(dt)
	_check(car.transmission_gear == 1, "Upshift selected a ratio that would lug the engine")
	car.drivetrain._speed[Drivetrain.OUTPUT] = 1400.0 * TAU / 60.0
	car._update_transmission(dt)
	_check(car.transmission_gear == 2, "Safe upshift was blocked with widely spaced ratios")
	# Vary the output across the upshift boundary while staying above the
	# downshift threshold; the selected gear should remain stable.
	for tick in roundi(2.0 / dt):
		car.drivetrain._speed[Drivetrain.OUTPUT] = (1250.0 if tick % 2 == 0 else 1400.0) * TAU / 60.0
		car._update_transmission(dt)
		_check(car.transmission_gear == 2, "Gear hunted near the light-throttle threshold")
	# With a wide ratio gap, the lower gear can exceed the light upshift point
	# while remaining safe. It must still be selected to avoid lugging.
	car.drivetrain._speed[Drivetrain.OUTPUT] = 1000.0 * TAU / 60.0
	car._update_transmission(dt)
	_check(car.transmission_gear == 1, "Safe downshift was blocked by the light upshift point")
	for tick in roundi(2.0 / dt):
		car._update_transmission(dt)
		_check(car.transmission_gear == 1, "Wide-ratio gearbox hunted after downshifting")
	# A very high configured shift point must not permit an over-revving
	# kickdown: second is below downshift RPM but first would exceed redline.
	car._gear_index = 1
	car._shift_timer = 0.0
	car._shift_cooldown_timer = 0.0
	car.shift_up_rpm = 12000.0
	car.throttle_position = 1.0
	car.drivetrain._speed[Drivetrain.OUTPUT] = 3000.0 * TAU / 60.0
	car._update_transmission(dt)
	_check(car.transmission_gear == 2, "Kickdown would overspeed the engine in the lower gear")
	car.drivetrain._speed[Drivetrain.OUTPUT] = 1800.0 * TAU / 60.0
	car._update_transmission(dt)
	_check(car.transmission_gear == 1, "Safe kickdown was blocked")
	print("ratio limits: lugging and over-revving shifts blocked; safe wide-ratio shifts stable")


## Automatic with a steering wheel: the paddles select drive and reverse, only
## near a standstill; the brake pedal never does.
func _test_paddle_selector() -> void:
	await _reset(true)
	_wheel_input(0.0, 1.0)
	await _wait(2.0)
	_check(car.transmission_gear == 1, "Holding the wheel's brake pedal selected reverse")
	_tap_paddle(-1)
	_check(car.transmission_gear == -1, "The left paddle did not select reverse at a standstill")
	_wheel_input(0.6, 0.0)
	await _wait_speed(-10.0)
	_check(car.get_forward_speed() * KMH <= -10.0, "The accelerator did not drive backwards in reverse")
	_tap_paddle(1)
	_check(car.transmission_gear == -1, "Drive was selected while rolling backwards")
	_wheel_input(0.0, 0.6)
	await _wait_stopped()
	_check(car.transmission_gear == -1, "The brake pedal changed the direction")
	_tap_paddle(1)
	_check(car.transmission_gear == 1, "The right paddle did not select drive at a standstill")
	_wheel_input(1.0, 0.0)
	await _wait_speed(60.0)
	_check(car.transmission_gear >= 2, "The automatic did not upshift by itself")
	_tap_paddle(-1)
	_wheel_input(1.0, 0.0)
	_check(car.transmission_gear >= 2, "The left paddle changed gear at speed in the automatic")
	print("paddle selector: drive -> reverse -> drive, refused while rolling")


## Manual: only the paddles change gear, reverse is below first, and a
## downshift past the redline is refused.
func _test_manual() -> void:
	await _reset(true)
	car.manual_transmission = true
	_wheel_input(1.0, 0.0)
	await _wait(5.0)
	_check(car.transmission_gear == 1, "The manual gearbox upshifted by itself")
	_check(car.engine_rpm > car.engine_redline_rpm - 400.0, "First gear did not run to the rev limiter, %d rpm" % roundi(car.engine_rpm))
	_tap_paddle(1)
	_tap_paddle(1)
	_check(car.transmission_gear == 3, "Two presses of the right paddle did not select third")
	_wheel_input(1.0, 0.0)
	await _wait_speed(90.0, 30.0)
	_check(car.get_forward_speed() * KMH >= 90.0 and car.transmission_gear == 3, "Third gear did not reach 90 km/h")
	# At 90 km/h second is within the redline, first is far past it.
	_tap_paddle(-1)
	_tap_paddle(-1)
	_check(car.transmission_gear == 2, "Downshifts at 90 km/h should stop at second, got %d" % car.transmission_gear)
	_tap_paddle(1)
	# Stalling is off: stopping in third leaves the engine running.
	_wheel_input(0.0, 0.7)
	await _wait_stopped()
	await _wait(1.0)
	_check(car.transmission_gear == 3, "The manual gearbox downshifted by itself")
	_check(car.engine.is_running() and car.engine_rpm > car.engine_idle_rpm - 150.0, "The engine did not keep idling after a stop in third, %d rpm" % roundi(car.engine_rpm))
	_tap_paddle(-1)
	_tap_paddle(-1)
	_check(car.transmission_gear == 1, "Could not shift down to first at a standstill")
	_tap_paddle(-1)
	_check(car.transmission_gear == -1, "The left paddle in first did not select reverse")
	_wheel_input(0.6, 0.0)
	await _wait_speed(-10.0)
	_check(car.get_forward_speed() * KMH <= -10.0, "The manual gearbox did not drive backwards in reverse")
	_wheel_input(0.0, 0.7)
	await _wait_stopped()
	_tap_paddle(1)
	_check(car.transmission_gear == 1, "The right paddle in reverse did not select first")
	print("manual: 1 held to the limiter, paddles to 3, over-rev downshift refused, R below 1")


## Engine stalling (test feature): stopping in third in the manual kills the
## engine, a fresh press of the accelerator starts it again; the automatic
## never stalls.
func _test_stall() -> void:
	await _reset(true)
	car.manual_transmission = true
	car.engine_stall_enabled = true
	_wheel_input(1.0, 0.0)
	await _wait_speed(30.0)
	_tap_paddle(1)
	_tap_paddle(1)
	_wheel_input(1.0, 0.0)
	await _wait_speed(70.0, 30.0)
	_wheel_input(0.3, 0.0)
	await _wait(2.0)
	_check(car.transmission_gear == 3 and car.lockup_amount > 0.9, "Third gear did not lock up before the stop")
	_wheel_input(0.0, 0.5)
	await _wait_stopped()
	await _wait(1.5)
	_check(car.engine.state == CarEngine.State.STALLED, "Stopping in third did not stall the engine")
	_check(car.engine_rpm < 50.0, "The stalled engine kept turning at %d rpm" % roundi(car.engine_rpm))
	_wheel_input(0.4, 0.0)
	var elapsed := 0.0
	while not car.engine.is_running() and elapsed < 5.0:
		await physics_frame
		elapsed += dt
	_check(car.engine.is_running(), "Pressing the accelerator did not start the stalled engine")
	_check(elapsed > 0.5, "The engine started without cranking, in %.2f s" % elapsed)
	await _wait(4.0)
	_check(car.engine.is_running() and car.transmission_gear == 3, "The engine died again pulling away, or the gear changed")
	_check(car.get_forward_speed() > 0.5, "The restarted car did not pull away in third")
	print("stall: stop in third stalled, restart took %.2f s, %.1f km/h 4 s later" % [elapsed, car.get_forward_speed() * KMH])

	# The automatic looks after its engine with stalling enabled too.
	await _reset(true)
	car.engine_stall_enabled = true
	_wheel_input(1.0, 0.0)
	await _wait_speed(100.0)
	_wheel_input(0.0, 1.0)
	var lowest_rpm := INF
	elapsed = 0.0
	while elapsed < 8.0:
		await physics_frame
		elapsed += dt
		lowest_rpm = minf(lowest_rpm, car.engine_rpm)
	_check(car.engine.is_running(), "The automatic stalled in a full stop from 100 km/h")
	_check(lowest_rpm > car.engine_idle_rpm * 0.6, "The automatic let the engine fall to %d rpm in a full stop" % roundi(lowest_rpm))
	print("stall: automatic full stop from 100 km/h, lowest %d rpm" % roundi(lowest_rpm))


## The paddles as pedals, on the real car: forward, stop, reverse by holding
## the left paddle, forward again; the gearbox is automatic even if manual is set.
func _test_paddle_pedals() -> void:
	await _reset(true)
	car.paddle_pedals = true
	car.manual_transmission = true
	_wheel_input(0.0, 0.0, true, false)
	await _wait_speed(60.0)
	_check(car.get_forward_speed() * KMH >= 60.0, "The right paddle did not accelerate")
	_check(car.transmission_gear >= 2, "The gearbox did not shift by itself with the paddles as pedals")
	_wheel_input(0.0, 0.0, false, true)
	await _wait_stopped()
	await _wait(2.0)
	_check(car.transmission_gear > 0 and absf(car.get_forward_speed()) < 0.2, "Holding the left paddle after stopping must keep the car stopped in drive")
	_wheel_input(0.0, 0.0)
	await physics_frame
	_wheel_input(0.0, 0.0, false, true)
	await _wait_speed(-8.0)
	_check(car.get_forward_speed() * KMH <= -8.0 and car.transmission_gear == -1, "A fresh hold of the left paddle did not reverse")
	_wheel_input(0.0, 0.0, true, false)
	await _wait_speed(8.0)
	_check(car.get_forward_speed() * KMH >= 8.0 and car.transmission_gear > 0, "The right paddle did not go back to drive")
	print("paddle pedals: forward -> stop -> reverse -> forward")
