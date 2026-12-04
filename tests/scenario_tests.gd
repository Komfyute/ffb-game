extends SceneTree
## Headless checks for the scenario foundation (surface, vehicle preset, telemetry
## maths). Run:
##   godot --headless --fixed-fps 60 -s res://tests/scenario_tests.gd

const CAR_SCENE := preload("res://scenes/car/car.tscn")

var errors: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	_test_vehicle_preset()
	_test_surface()
	_test_telemetry_math()
	if errors.is_empty():
		print("Scenario foundation tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


func _wheel_by_name(car: Node, wheel_name: String) -> Wheel:
	return car.get_node(wheel_name) as Wheel


func _test_vehicle_preset() -> void:
	var car: Node = CAR_SCENE.instantiate()
	var preset := VehiclePreset.new()
	preset.mass_kg = 1300.0
	preset.drive_layout = VehiclePreset.Drive.RWD
	preset.engine_displacement_liters = 3.0
	preset.engine_redline_rpm = 7500.0
	preset.tire_friction = 1.0
	preset.apply_to(car)
	_check(is_equal_approx(car.mass, 1300.0), "Preset mass was not applied")
	_check(is_equal_approx(car.engine_displacement_liters, 3.0), "Preset displacement was not applied")
	_check(is_equal_approx(car.engine_redline_rpm, 7500.0), "Preset redline was not applied")
	var fr := _wheel_by_name(car, "FR")
	var rr := _wheel_by_name(car, "RR")
	_check(not fr.is_drive, "RWD must not drive the front wheels")
	_check(rr.is_drive, "RWD must drive the rear wheels")
	_check(is_equal_approx(fr.friction, 1.0) and is_equal_approx(rr.friction, 1.0), "Preset tyre friction was not applied")

	preset.drive_layout = VehiclePreset.Drive.AWD
	preset.apply_to(car)
	_check(fr.is_drive and rr.is_drive, "AWD must drive all wheels")
	preset.drive_layout = VehiclePreset.Drive.FWD
	preset.apply_to(car)
	_check(fr.is_drive and not rr.is_drive, "FWD must drive only the front wheels")
	car.free()


func _test_surface() -> void:
	var car: Node = CAR_SCENE.instantiate()
	var preset := VehiclePreset.new()
	preset.tire_friction = 0.9
	preset.drive_layout = VehiclePreset.Drive.FWD
	preset.apply_to(car)
	var wet := SurfaceProfile.new()
	wet.friction_multiplier = 0.5
	wet.rolling_resistance_multiplier = 2.0
	wet.apply_to(car)
	var fl := _wheel_by_name(car, "FL")
	# wheel.gd default q_sy1 is 0.011 before the surface multiplies it.
	_check(is_equal_approx(fl.friction, 0.45), "Surface friction multiplier not applied (%.4f)" % fl.friction)
	_check(absf(fl.q_sy1 - 0.011 * 2.0) < 0.0001, "Surface rolling resistance not applied (%.5f)" % fl.q_sy1)
	car.free()


func _test_telemetry_math() -> void:
	var beta := VehicleTelemetry.body_slip_angle(10.0, 10.0)
	_check(is_equal_approx(beta, atan2(10.0, 10.0)), "body_slip_angle is wrong")
	_check(is_equal_approx(VehicleTelemetry.body_slip_angle(0.0, 5.0), 0.0), "body_slip_angle should be 0 at rest")
	var yaw := VehicleTelemetry.neutral_yaw_rate(20.0, deg_to_rad(5.0), 2.578)
	_check(is_equal_approx(yaw, 20.0 * tan(deg_to_rad(5.0)) / 2.578), "neutral_yaw_rate is wrong")
	_check(is_equal_approx(VehicleTelemetry.utilization(1.0, 0.0, 2.0, 2.0), 0.5), "utilization (long) is wrong")
	_check(is_equal_approx(VehicleTelemetry.utilization(0.0, 3.0, 2.0, 3.0), 1.0), "utilization (lat) is wrong")
	_check(is_equal_approx(VehicleTelemetry.utilization(3.0, 4.0, 3.0, 4.0), sqrt(2.0)), "utilization (combined) is wrong")