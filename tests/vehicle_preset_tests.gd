extends SceneTree
## Drives every vehicle preset on the flat test ground and checks it behaves
## like the car its spec sheet describes: static weight split, 0-100 km/h,
## 100-0 km/h braking, body roll per g and peak lateral grip, each within the
## range real cars of that kind reach.
##   godot --headless --fixed-fps 60 -s res://tests/vehicle_preset_tests.gd

## id -> expected [0-100 s min, max], [100-0 m min, max], [peak lateral g min, max]
const EXPECT := {
	"sedan": [[8.8, 10.6], [37.0, 44.0], [0.77, 0.90]],
	"sedan_awd": [[7.8, 9.6], [37.0, 44.0], [0.78, 0.92]],
	"sports": [[6.2, 7.6], [33.0, 38.5], [0.88, 1.02]],
}

var _failures: int = 0
var _dt: float


func _initialize() -> void:
	_dt = 1.0 / Engine.physics_ticks_per_second
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)


func _run() -> void:
	for preset in VehicleCatalog.all():
		await _test_preset(preset)
	if _failures == 0:
		print("Vehicle preset tests passed")
	quit(1 if _failures > 0 else 0)


func _spawn(preset: VehiclePreset) -> Array:
	# A flat asphalt plane, nothing else: no HUD or camera to depend on the car.
	var world := Node3D.new()
	var ground := StaticBody3D.new()
	ground.set_meta(SurfaceResolver.SURFACE_META, &"asphalt")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(4000.0, 1.0, 4000.0)
	shape.shape = box
	shape.position.y = -0.5
	ground.add_child(shape)
	world.add_child(ground)
	var car: Car = preset.instantiate_car()
	var audio := car.get_node("EngineAudio")
	car.remove_child(audio)
	audio.free()
	car.position = Vector3(0.0, 0.15, 1500.0)
	world.add_child(car)
	root.add_child(world)
	var controls := CarControls.new()
	car.autopilot = controls
	return [world, car, controls]


func _wait(seconds: float) -> void:
	for i in roundi(seconds / _dt):
		await physics_frame


func _test_preset(preset: VehiclePreset) -> void:
	var expect: Array = EXPECT.get(preset.id, [[0.0, 99.0], [0.0, 999.0], [0.0, 9.0]])
	var parts := _spawn(preset)
	var world: Node3D = parts[0]
	var car: Car = parts[1]
	var controls: CarControls = parts[2]
	car.controls_enabled = false
	await _wait(2.0)

	# Static loads: total and front share as specified.
	var total: float = 0.0
	var front: float = 0.0
	for wheel in car.get_wheels():
		total += wheel.current_normal_load
		if wheel.is_steer:
			front += wheel.current_normal_load
	var weight: float = preset.total_mass() * 9.81
	_check(absf(total - weight) / weight < 0.02, "%s: wheel loads %.0f N vs weight %.0f N" % [preset.id, total, weight])
	_check(absf(front / total - preset.front_weight_share) < 0.015, "%s: front share %.3f vs %.3f" % [preset.id, front / total, preset.front_weight_share])
	var settle_speed: float = car.linear_velocity.length()

	# 0-100 km/h from rest, then 100-0 km/h.
	car.controls_enabled = true
	controls.throttle = 1.0
	var t: float = 0.0
	var max_rpm: float = 0.0
	while car.get_forward_speed() * 3.6 < 100.0 and t < 20.0:
		await physics_frame
		t += _dt
		max_rpm = maxf(max_rpm, car.engine_rpm)
	var accel_time: float = t
	controls.throttle = 0.0
	controls.brake = 1.0
	var start: Vector3 = car.global_position
	t = 0.0
	while car.get_forward_speed() > 0.05 and t < 10.0:
		await physics_frame
		t += _dt
	var brake_distance: float = (car.global_position - start).length()
	controls.brake = 0.0

	# Steady speed, slowly winding on lock: roll per g and peak lateral grip.
	var target: float = 60.0 / 3.6
	var peak_g: float = 0.0
	var roll_at_half_g: float = NAN
	var steer: float = 0.0
	var integral: float = 0.0
	t = 0.0
	while t < 40.0:
		await physics_frame
		t += _dt
		var speed: float = car.get_forward_speed()
		var error: float = target - speed
		integral = clampf(integral + error * _dt, -10.0, 10.0)
		controls.throttle = clampf(0.25 * error + 0.08 * integral, 0.0, 1.0)
		controls.brake = clampf(-0.2 * error, 0.0, 1.0) if error < -1.5 else 0.0
		# Wind on road-wheel angle slowly (the input-to-angle map changes with speed).
		if t > 8.0:
			steer = minf(steer + deg_to_rad(0.25) * _dt, deg_to_rad(12.0))
		controls.steer = car.steering_input_for_angle(steer, speed)
		var lateral_g: float = absf(car.linear_velocity.length() * car.angular_velocity.y) / 9.81
		if speed > target - 1.5:
			peak_g = maxf(peak_g, lateral_g)
		if is_nan(roll_at_half_g) and lateral_g >= 0.5:
			roll_at_half_g = rad_to_deg(absf(car.global_basis.get_euler().z)) / 0.5
		if car.telemetry != null and car.telemetry.spun_out:
			break
		if speed < target - 4.0 and t > 12.0:
			break
	print("REPORT %s: settle %.3f m/s, 0-100 %.2f s (max %.0f rpm), 100-0 %.1f m, roll %.1f deg/g (spec %.1f), peak %.2f g, front %.3f" % [
		preset.id, settle_speed, accel_time, max_rpm, brake_distance, roll_at_half_g, preset.roll_gradient_deg_per_g, peak_g, front / total])
	_check(settle_speed < 0.05, "%s: car still moving after settling" % preset.id)
	_check(accel_time >= expect[0][0] and accel_time <= expect[0][1], "%s: 0-100 %.2f s outside %s" % [preset.id, accel_time, expect[0]])
	_check(brake_distance >= expect[1][0] and brake_distance <= expect[1][1], "%s: 100-0 %.1f m outside %s" % [preset.id, brake_distance, expect[1]])
	_check(peak_g >= expect[2][0] and peak_g <= expect[2][1], "%s: peak lateral %.2f g outside %s" % [preset.id, peak_g, expect[2]])
	_check(absf(roll_at_half_g - preset.roll_gradient_deg_per_g) <= preset.roll_gradient_deg_per_g * 0.1, "%s: roll %.1f deg/g vs spec %.1f" % [preset.id, roll_at_half_g, preset.roll_gradient_deg_per_g])
	_check(max_rpm <= preset.redline_rpm + 400.0, "%s: rpm overshoot %.0f" % [preset.id, max_rpm])
	world.queue_free()
	await process_frame
