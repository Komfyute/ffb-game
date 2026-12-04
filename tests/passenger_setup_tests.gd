extends SceneTree
## Run from the project folder:
## godot --headless --fixed-fps 60 -s res://tests/passenger_setup_tests.gd


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world: Node = load("res://scenes/test/test.tscn").instantiate()
	var car: Car = world.get_node("Car")
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()
	root.add_child(world)
	var dt := 1.0 / Engine.physics_ticks_per_second
	var errors: Array[String] = []

	Input.action_press("accelerate")
	Input.action_press("brake")
	for i in roundi(2.0 / dt):
		await physics_frame
	Input.action_release("accelerate")
	Input.action_release("brake")
	Input.action_press("accelerate")
	var elapsed := 0.0
	var max_rpm := 0.0
	while car.get_forward_speed() * 3.6 < 100.0 and elapsed < 15.0:
		await physics_frame
		elapsed += dt
		max_rpm = maxf(max_rpm, car.engine_rpm)
		if not is_finite(car.engine_rpm) or not is_finite(car.get_forward_speed()):
			errors.append("Non-finite speed or engine RPM during acceleration")
			break
	var acceleration_time := elapsed
	if car.get_forward_speed() * 3.6 < 100.0:
		errors.append("Failed to reach 100 km/h")
	elif acceleration_time < 8.5 or acceleration_time > 12.5:
		errors.append("0–100 km/h time is outside the passenger car setup range: %.2f s" % acceleration_time)
	if max_rpm > car.engine_redline_rpm + 400.0:
		errors.append("Engine RPM overshot the redline by over 400 RPM")

	Input.action_release("accelerate")
	var start_position := car.global_position
	Input.action_press("brake")
	elapsed = 0.0
	while car.get_forward_speed() > 0.05 and elapsed < 10.0:
		await physics_frame
		elapsed += dt
	var braking_distance := (car.global_position - start_position).length()
	if car.get_forward_speed() > 0.05 or braking_distance < 32.0 or braking_distance > 55.0:
		errors.append("Unexpected 100–0 km/h braking distance: %.2f m" % braking_distance)
	Input.action_release("brake")

	world.queue_free()
	await process_frame
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
		return
	print("Passenger car setup tests passed: 0–100 %.2f s, 100–0 %.2f m, max %.0f RPM" % [
		acceleration_time, braking_distance, max_rpm])
	quit()
