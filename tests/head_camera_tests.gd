extends SceneTree
## Driver's-eye camera inertia: braking tips the view forward a little, a hit
## jolts it briefly, and it settles back.
## Run: godot --headless --fixed-fps 60 -s res://tests/head_camera_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")
var errors: Array[String] = []
var dt := 1.0 / Engine.physics_ticks_per_second


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	await _test_drive()
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
	else:
		print("Head camera tests passed")
		quit()


func _test_drive() -> void:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var car: Car = world.get_node("Car")
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()
	var camera: HeadCamera = car.get_node("Camera3D")
	var rest_position: Vector3 = camera.position
	root.add_child(world)
	for i in 60:
		await physics_frame
	var rest: Array = camera.get_offset()
	_check(rest[0].length() < 0.01 and rest[1].length() < 0.01, "standing still should keep the rest pose, got %s %s" % [rest[0], rest[1]])

	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * 3.6 < 50.0 and elapsed < 15.0:
		await physics_frame
		elapsed += dt
	Input.action_release("accelerate")
	for i in 30:
		await physics_frame

	# Braking: the head goes forward and the view tips down, by a few degrees.
	Input.action_press("brake")
	var min_pitch := 0.0
	var peak_tilt := 0.0
	for i in 60:
		await physics_frame
		var offset: Array = camera.get_offset()
		min_pitch = minf(min_pitch, offset[1].x)
		peak_tilt = maxf(peak_tilt, offset[1].length())
	Input.action_release("brake")
	_check(min_pitch < -0.005, "braking should tip the view down, pitch %.4f" % min_pitch)
	_check(peak_tilt < deg_to_rad(4.0), "braking tilt should stay small, got %.1f deg" % rad_to_deg(peak_tilt))

	# A wall ahead at speed: a short shake that stays bounded and dies out.
	Input.action_press("accelerate")
	elapsed = 0.0
	while car.get_forward_speed() * 3.6 < 35.0 and elapsed < 15.0:
		await physics_frame
		elapsed += dt
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = Vector3(20, 4, 1)
	wall.add_child(shape)
	world.add_child(wall)
	wall.global_transform = Transform3D(car.global_basis, car.global_position - car.global_basis.z * 8.0)
	wall.global_position.y = 2.0
	var peak_rot := 0.0
	var peak_pos := 0.0
	for i in 90:
		await physics_frame
		var offset: Array = camera.get_offset()
		peak_rot = maxf(peak_rot, offset[1].length())
		peak_pos = maxf(peak_pos, offset[0].length())
	Input.action_release("accelerate")
	_check(peak_rot > deg_to_rad(1.0), "hitting a wall should jolt the view, got %.1f deg" % rad_to_deg(peak_rot))
	_check(peak_rot < deg_to_rad(6.0) and peak_pos < 0.15, "the hit should stay a mild sway: %.1f deg, %.2f m" % [rad_to_deg(peak_rot), peak_pos])
	for i in 120:
		await physics_frame
	var settled: Array = camera.get_offset()
	_check(settled[1].length() < 0.005 and settled[0].length() < 0.005, "the view should settle after the hit")
	print("braking pitch %.1f deg, wall hit: sway %.1f deg / %.2f m" % [rad_to_deg(min_pitch), rad_to_deg(peak_rot), peak_pos])

	HeadCamera.strength = 0.0
	await physics_frame
	_check(camera.position.distance_to(rest_position) < 0.001, "strength 0 should hold the rest pose")
	HeadCamera.strength = 1.0
	world.queue_free()
	await process_frame
