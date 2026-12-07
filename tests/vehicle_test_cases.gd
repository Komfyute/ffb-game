extends Node
## Driving tests of the base car (scenes/car/car.tscn) on the flat test ground
## and on the Marina Bay track, driven through the project's input actions. Run
## through tests/vehicle_tests.gd. Each case prints a RESULT line with what it
## measured and fails when a value leaves the range a car like this can have.

const TEST_SCENE := preload("res://scenes/test/test.tscn")
const TRACK_SCENE := preload("res://scenes/world/marina_bay/marina_bay.tscn")
const KMH := 3.6

var _world: Node
var _car: Car
var _physics_samples: int = 0
var _car_usec_sum: float = 0.0
var only: String = ""
var _failures: int = 0
## Length of one physics tick (s).
var _dt: float = 1.0 / Engine.physics_ticks_per_second


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("only="):
			only = arg.substr(5)
	_run()


func _run() -> void:
	var tests := ["tire_curve", "settle", "heave", "engine", "accel", "brake", "brake_in_turn", "coast", "skidpad", "slope", "reverse", "split_mu", "hud", "track"]
	for test_name in tests:
		if only != "" and not only.split(",").has(test_name):
			continue
		await _reset()
		await call("_test_" + test_name)
		_release_all()
	_report("perf", {
		"car_script_ms_per_tick": snappedf(_car_usec_sum / maxf(_physics_samples, 1) / 1000.0, 0.001),
	})
	if _failures == 0:
		print("Vehicle tests passed")
	get_tree().quit(1 if _failures > 0 else 0)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: " + message)


## Fails unless low <= value <= high.
func _in_range(what: String, value: float, low: float, high: float) -> void:
	_check(is_finite(value) and value >= low and value <= high, "%s is %.3f, expected %s to %s" % [what, value, low, high])


## A fresh car, settled on the ground. `differentials` sets all three
## differentials; `left_friction` is the tyre friction of the left wheels
## (split-mu test), negative = as built.
func _reset(differentials: Drivetrain.DiffType = Drivetrain.DiffType.OPEN, left_friction: float = -1.0) -> void:
	_release_all()
	if _world != null:
		_world.queue_free()
		await get_tree().physics_frame
	_world = TEST_SCENE.instantiate()
	# The scene floor is 1 km wide; a slow car can drive off it during a test.
	(_world.get_node("CSGBox3D") as CSGBox3D).size = Vector3(20000.0, 1.0, 20000.0)
	# No steering wheel in a test, even when one is plugged in.
	_world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	_car = _world.get_node("Car") as Car
	_car.front_differential = differentials
	_car.rear_differential = differentials
	_car.center_differential = differentials
	if left_friction >= 0.0:
		for wheel_name in ["FL", "RL"]:
			(_car.get_node(wheel_name) as Wheel).friction = left_friction
	add_child(_world)
	# Both pedals hold the service brake while the car settles.
	Input.action_press("accelerate")
	Input.action_press("brake")
	await _wait(2.0)
	Input.action_release("accelerate")
	Input.action_release("brake")


## Physics ticks in the given time at the project's tick rate.
func _steps(seconds: float) -> int:
	return roundi(seconds * Engine.physics_ticks_per_second)


func _wait(seconds: float) -> void:
	await _ticks(_steps(seconds))


func _ticks(count: int) -> void:
	for i in count:
		await get_tree().physics_frame
		_physics_samples += 1
		_car_usec_sum += _car.step_usec


func _release_all() -> void:
	for action in ["accelerate", "brake", "steer_left", "steer_right"]:
		Input.action_release(action)


func _report(test_name: String, values: Dictionary) -> void:
	print("RESULT ", test_name, " ", JSON.stringify(values))


func _test_tire_curve() -> void:
	# Samples the tyre model of one wheel at its nominal load.
	var wheel: Wheel = _car.get_node("FL")
	var load := Wheel.NOMINAL_LOAD
	wheel._update_tire_constants(load)
	var peak_x := 0.0
	var peak_kappa := 0.0
	for i in 400:
		var kappa := i * 0.001
		var fx: float = wheel._evaluate_tire_force(kappa, 0.0).x
		if fx > peak_x:
			peak_x = fx
			peak_kappa = kappa
	var peak_y := 0.0
	var peak_alpha := 0.0
	for i in 300:
		var alpha := deg_to_rad(i * 0.05)
		var fy: float = wheel._evaluate_tire_force(0.0, tan(alpha)).y
		if fy > peak_y:
			peak_y = fy
			peak_alpha = alpha
	var small := deg_to_rad(0.5)
	var combined: Vector2 = wheel._evaluate_tire_force(0.1, tan(deg_to_rad(4.0)))
	var stiffness: float = wheel._evaluate_tire_force(0.0, tan(small)).y / small
	var trail: float = wheel._aligning_trail(0.0, tan(deg_to_rad(1.0)))
	# A road tyre on dry asphalt: grip near 1 g, peaking at about a tenth slip.
	_in_range("tyre peak longitudinal mu", peak_x / load, 0.95, 1.25)
	_in_range("tyre peak lateral mu", peak_y / load, 0.8, 1.05)
	_in_range("slip ratio at peak grip", peak_kappa, 0.06, 0.2)
	_in_range("slip angle at peak grip (deg)", rad_to_deg(peak_alpha), 5.0, 14.5)
	_in_range("cornering stiffness (N/rad)", stiffness, 30000.0, 65000.0)
	_in_range("pneumatic trail at 1 deg (m)", trail, 0.015, 0.05)
	_check(combined.length() <= maxf(peak_x, peak_y) * 1.02, "combined slip force is larger than the tyre's peak grip")
	_report("tire_curve", {
		"fz": load,
		"mu_x_peak": snappedf(peak_x / load, 0.001),
		"kappa_at_peak": peak_kappa,
		"mu_y_peak": snappedf(peak_y / load, 0.001),
		"alpha_deg_at_peak": snappedf(rad_to_deg(peak_alpha), 0.05),
		"cornering_stiffness_n_per_rad": roundf(stiffness),
		"slip_stiffness_n": roundf(wheel._evaluate_tire_force(0.001, 0.0).x / 0.001),
		"trail_m_at_1deg": snappedf(trail, 0.0001),
		"combined_k0.1_a4deg": [roundf(combined.x), roundf(combined.y)],
		"relaxation_m": [snappedf(wheel._sigma_x, 0.001), snappedf(wheel._sigma_y, 0.001)],
	})


func _test_settle() -> void:
	Input.action_press("accelerate")
	Input.action_press("brake")
	await _wait(2.0)
	var loads := {}
	var load_sum := 0.0
	var wheels_down := 0
	for wheel in _car.get_wheels():
		loads[String(wheel.name)] = roundf(wheel.current_normal_load)
		load_sum += wheel.current_normal_load
		if wheel.is_in_contact():
			wheels_down += 1
	var pitch_deg := rad_to_deg(_car.global_basis.z.angle_to(Vector3.BACK))
	var roll_deg := rad_to_deg(asin(clampf(_car.global_basis.x.y, -1.0, 1.0)))
	_check(wheels_down == 4, "settled car has %d wheels on the ground" % wheels_down)
	_in_range("settled speed (m/s)", _car.linear_velocity.length(), 0.0, 0.02)
	_in_range("settled turn rate (rad/s)", _car.angular_velocity.length(), 0.0, 0.01)
	_in_range("wheel loads over weight", load_sum / (_car.mass * 9.8), 0.98, 1.02)
	_in_range("settled pitch (deg)", pitch_deg, 0.0, 1.0)
	_in_range("settled roll (deg)", roll_deg, -0.5, 0.5)
	_in_range("left/right front load ratio", loads["FL"] / loads["FR"], 0.95, 1.05)
	_report("settle", {
		"body_y": snappedf(_car.global_position.y, 0.001),
		"speed": snappedf(_car.linear_velocity.length(), 0.0001),
		"yaw_rate": snappedf(_car.angular_velocity.length(), 0.0001),
		"loads_n": loads,
		"load_sum_over_weight": snappedf(load_sum / (_car.mass * 9.8), 0.001),
		"pitch_deg": snappedf(pitch_deg, 0.01),
		"roll_deg": snappedf(roll_deg, 0.01),
	})


func _test_heave() -> void:
	# Push the body down and watch it ring: frequency and damping of heave.
	Input.action_press("accelerate")
	Input.action_press("brake")
	var y0 := _car.global_position.y
	_car.apply_central_impulse(Vector3.DOWN * _car.mass * 0.4)
	var peaks: Array[float] = []
	var peak_times: Array[float] = []
	var last := 0.0
	var rising := false
	var t := 0.0
	var min_y := y0
	var t_min := 0.0
	while t < 4.0:
		await _ticks(1)
		t += _dt
		var y := _car.global_position.y - y0
		if _car.global_position.y < min_y:
			min_y = _car.global_position.y
			t_min = t
		if rising and y < last and y > 0.0005:
			peaks.append(last)
			peak_times.append(t)
		rising = y > last
		last = y
	# Half a damped period lies between the lowest point and the first overshoot.
	var freq := -1.0
	if peak_times.size() >= 1:
		freq = 0.5 / (peak_times[0] - t_min)
	var overshoot: float = peaks[0] if peaks.size() > 0 else 0.0
	# A passenger car rides at 1 to 1.5 Hz and stops bouncing within a cycle or two.
	_in_range("heave frequency (Hz)", freq, 0.9, 1.6)
	_in_range("heave drop (m)", y0 - min_y, 0.02, 0.08)
	_in_range("heave overshoot over drop", overshoot / (y0 - min_y), 0.0, 0.5)
	_check(peaks.size() <= 3, "the body bounced %d times after one push" % peaks.size())
	_report("heave", {
		"drop_m": snappedf(y0 - min_y, 0.001),
		"overshoot_m": snappedf(overshoot, 0.0001),
		"peaks": peaks.size(),
		"freq_hz": snappedf(freq, 0.01),
	})


func _test_accel() -> void:
	Input.action_press("accelerate")
	var t := 0.0
	var t50 := -1.0
	var t100 := -1.0
	var max_gear := 0
	var shifts: Array = []
	var last_rpm := 0.0
	var max_rpm := 0.0
	while t < 20.0:
		await _ticks(1)
		t += _dt
		var v := _car.get_forward_speed() * KMH
		if t50 < 0.0 and v >= 50.0:
			t50 = t
		if t100 < 0.0 and v >= 100.0:
			t100 = t
		var gear := _car.transmission_gear
		if gear > max_gear and max_gear > 0:
			shifts.append("%d>%d at %d km/h %d rpm" % [max_gear, gear, roundi(v), roundi(last_rpm)])
		max_gear = maxi(max_gear, gear)
		last_rpm = _car.engine_rpm
		max_rpm = maxf(max_rpm, _car.engine_rpm)
	# A 2-litre automatic family car.
	_in_range("0-50 km/h (s)", t50, 2.8, 4.8)
	_in_range("0-100 km/h (s)", t100, 8.5, 11.0)
	_in_range("speed after 20 s (km/h)", _car.get_forward_speed() * KMH, 135.0, 170.0)
	_in_range("gear after 20 s", max_gear, 4, 5)
	_check(shifts.size() == max_gear - 1, "full throttle should shift up one gear at a time: %s" % [shifts])
	_in_range("highest engine speed (rpm)", max_rpm, _car.shift_up_rpm, _car.engine_redline_rpm + 400.0)
	_report("accel", {
		"t_0_50": snappedf(t50, 0.01),
		"t_0_100": snappedf(t100, 0.01),
		"kmh_at_20s": snappedf(_car.get_forward_speed() * KMH, 0.1),
		"max_gear": max_gear,
		"max_rpm": roundi(max_rpm),
		"shifts": shifts,
	})


func _test_engine() -> void:
	# Idle in drive (no pedal), then full throttle with the body frozen so the
	# car cannot move (converter stall speed), then the manifold after release.
	await _wait(3.0)
	var idle_rpm: float = _car.engine_rpm
	var idle_kpa: float = _car.engine.manifold_pressure / 1000.0
	_car.freeze = true
	Input.action_press("accelerate")
	var t90 := -1.0
	var t := 0.0
	while t < 3.0:
		await _ticks(1)
		t += _dt
		if t90 < 0.0 and _car.engine.manifold_pressure > 0.9 * 101325.0:
			t90 = t
	var stall_rpm: float = _car.engine_rpm
	var wot_kpa: float = _car.engine.manifold_pressure / 1000.0
	Input.action_release("accelerate")
	await _wait(1.0)
	var overrun_kpa: float = _car.engine.manifold_pressure / 1000.0
	_car.freeze = false
	_in_range("idle speed in drive (rpm)", idle_rpm, _car.engine_idle_rpm - 100.0, _car.engine_idle_rpm + 150.0)
	_in_range("idle manifold pressure (kPa)", idle_kpa, 15.0, 40.0)
	_in_range("stall speed (rpm)", stall_rpm, 1700.0, 2600.0)
	_in_range("full-throttle manifold pressure (kPa)", wot_kpa, 80.0, 101.4)
	_in_range("time to fill the manifold to 90 % (s)", t90, 0.0, 0.3)
	_in_range("manifold pressure 1 s after release (kPa)", overrun_kpa, 10.0, 40.0)
	_report("engine", {
		"idle_rpm_in_drive": roundi(idle_rpm),
		"idle_manifold_kpa": snappedf(idle_kpa, 0.1),
		"stall_rpm": roundi(stall_rpm),
		"wot_manifold_kpa": snappedf(wot_kpa, 0.1),
		"manifold_90pct_s": snappedf(t90, 0.001),
		"manifold_1s_after_release_kpa": snappedf(overrun_kpa, 0.1),
	})


func _drive_to(kmh: float, limit_s: float = 30.0) -> bool:
	Input.action_press("accelerate")
	var t := 0.0
	while _car.get_forward_speed() * KMH < kmh and t < limit_s:
		await _ticks(1)
		t += _dt
	Input.action_release("accelerate")
	return _car.get_forward_speed() * KMH >= kmh


func _test_brake() -> void:
	if not await _drive_to(80.0):
		_check(false, "brake: did not reach 80 km/h")
		return
	var result: Dictionary = await _brake_to_stop()
	# 80-0 km/h on dry asphalt with ABS: 0.75 to 1 g.
	_in_range("80-0 km/h distance (m)", result.distance_m, 25.0, 33.0)
	_in_range("80-0 km/h mean deceleration (g)", result.mean_decel_g, 0.75, 1.0)
	_in_range("share of the stop with a locked wheel", result.locked_share, 0.0, 0.1)
	_report("brake", result)


func _test_brake_in_turn() -> void:
	# Brake hard while turning left at 60 km/h, keeping the steering on.
	if not await _drive_to(60.0):
		_check(false, "brake_in_turn: did not reach 60 km/h")
		return
	Input.action_release("accelerate")
	Input.action_press("steer_left")
	await _wait(0.5)
	var yaw_start := _car.global_rotation.y
	var result: Dictionary = await _brake_to_stop()
	var turned_deg := rad_to_deg(absf(angle_difference(yaw_start, _car.global_rotation.y)))
	result["turned_deg"] = snappedf(turned_deg, 0.1)
	# Still stops hard, the ABS keeps the wheels turning, and the car follows
	# the steering instead of spinning.
	_in_range("brake in turn: mean deceleration (g)", result.mean_decel_g, 0.6, 1.0)
	_in_range("brake in turn: share with a locked wheel", result.locked_share, 0.0, 0.1)
	_in_range("brake in turn: heading change (deg)", turned_deg, 5.0, 120.0)
	_report("brake_in_turn", result)


## Holds the brake until the car stops. locked_share is the share of ticks
## above 2 m/s with any wheel past -50 % slip (a locked wheel).
func _brake_to_stop() -> Dictionary:
	Input.action_release("accelerate")
	var start := _car.global_position
	var v0 := _car.get_forward_speed()
	Input.action_press("brake")
	var t := 0.0
	var moving_ticks := 0
	var locked_ticks := 0
	while _car.get_forward_speed() > 0.05 and t < 15.0:
		await _ticks(1)
		t += _dt
		if _car.get_forward_speed() > 2.0:
			moving_ticks += 1
			for wheel_name in ["FL", "FR", "RL", "RR"]:
				if _car.get_node(wheel_name).current_slip_ratio < -0.5:
					locked_ticks += 1
					break
	return {
		"from_kmh": snappedf(v0 * KMH, 0.1),
		"distance_m": snappedf((_car.global_position - start).length(), 0.01),
		"time_s": snappedf(t, 0.01),
		"mean_decel_g": snappedf(v0 / maxf(t, 0.001) / 9.81, 0.01),
		"locked_share": snappedf(float(locked_ticks) / maxf(moving_ticks, 1), 0.01),
	}


func _test_coast() -> void:
	if not await _drive_to(80.0):
		_check(false, "coast: did not reach 80 km/h")
		return
	var v0 := _car.get_forward_speed()
	await _wait(5.0)
	var v1 := _car.get_forward_speed()
	# Off the throttle in gear: drag, rolling resistance and a little engine braking.
	_in_range("coasting deceleration from 80 km/h (g)", (v0 - v1) / 5.0 / 9.81, 0.02, 0.07)
	_report("coast", {
		"from_kmh": snappedf(v0 * KMH, 0.1),
		"kmh_after_5s": snappedf(v1 * KMH, 0.1),
		"mean_decel_g": snappedf((v0 - v1) / 5.0 / 9.81, 0.003),
	})


func _test_skidpad() -> void:
	# Full left lock with a controller asking for 50 km/h: the front tyres
	# scrub, which holds the car to about 20 km/h on its turning circle.
	Input.action_press("steer_left", 1.0)
	var max_lat := 0.0
	var lat_sum := 0.0
	var lat_n := 0
	var roll_sum := 0.0
	var t := 0.0
	while t < 20.0:
		var v := _car.get_forward_speed()
		var error := 50.0 / KMH - v
		if error > 0.0:
			Input.action_press("accelerate", clampf(error * 0.5, 0.05, 1.0))
		else:
			Input.action_release("accelerate")
		await _ticks(1)
		t += _dt
		var lat := absf(_car.angular_velocity.y * _car.get_forward_speed()) / 9.81
		if t > 12.0:
			lat_sum += lat
			lat_n += 1
			max_lat = maxf(max_lat, lat)
			roll_sum += rad_to_deg(asin(clampf(_car.global_basis.x.y, -1.0, 1.0)))
	var lat_mean: float = lat_sum / maxf(lat_n, 1)
	var roll_deg: float = roll_sum / maxf(lat_n, 1)
	var radius: float = absf(_car.get_forward_speed() / maxf(absf(_car.angular_velocity.y), 0.001))
	_in_range("skidpad lateral acceleration (g)", lat_mean, 0.55, 0.9)
	_in_range("skidpad peak over mean lateral acceleration", max_lat / lat_mean, 1.0, 1.15)
	# Turning left the body leans right (negative), a few degrees.
	_in_range("skidpad roll (deg)", roll_deg, -7.0, -2.0)
	_in_range("skidpad radius (m)", radius, 4.5, 7.0)
	_report("skidpad", {
		"kmh": snappedf(_car.get_forward_speed() * KMH, 0.1),
		"lat_g_mean": snappedf(lat_mean, 0.01),
		"lat_g_max": snappedf(max_lat, 0.01),
		"roll_deg": snappedf(roll_deg, 0.01),
		"radius_m": snappedf(radius, 0.1),
	})


func _test_slope() -> void:
	# Tilt the whole world's gravity by 11.3 degrees (a 20 % grade) and hold
	# the car with the service brake. Reports how far it creeps in 5 s.
	var grade := atan(0.2)
	PhysicsServer3D.area_set_param(
		get_viewport().find_world_3d().space,
		PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR,
		Vector3(0.0, -cos(grade), -sin(grade))
	)
	Input.action_press("accelerate")
	Input.action_press("brake")
	await _wait(1.0)
	var start := _car.global_position
	await _wait(5.0)
	var creep: float = (_car.global_position - start).length()
	_in_range("creep on a 20 % slope in 5 s (m)", creep, 0.0, 0.02)
	_report("slope", {"creep_m_5s": snappedf(creep, 0.0001)})
	Input.action_release("accelerate")
	Input.action_release("brake")
	PhysicsServer3D.area_set_param(
		get_viewport().find_world_3d().space,
		PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR,
		Vector3.DOWN
	)


func _test_reverse() -> void:
	Input.action_press("brake")
	await _wait(3.0)
	Input.action_release("brake")
	var kmh: float = _car.get_forward_speed() * KMH
	_check(_car.transmission_gear == -1, "holding the brake at a standstill should select reverse")
	_in_range("reverse speed after 3 s (km/h)", kmh, -25.0, -8.0)
	_report("reverse", {"kmh_after_3s": snappedf(kmh, 0.1)})


func _test_split_mu() -> void:
	# Left wheels on ice (friction 0.1), right wheels on asphalt, full throttle
	# from rest for 4 s: with open differentials (the car's own) the wheels on
	# ice get what little they can carry and the car barely moves; locked
	# differentials send the torque to the gripping side.
	var kmh := {}
	for type: Drivetrain.DiffType in [Drivetrain.DiffType.OPEN, Drivetrain.DiffType.LOCKED]:
		await _reset(type, 0.1)
		Input.action_press("accelerate")
		await _wait(4.0)
		Input.action_release("accelerate")
		var spin := {}
		for wheel in _car.get_wheels():
			spin[String(wheel.name)] = snappedf(wheel.angular_speed * wheel.radius * KMH, 0.1)
		kmh[type] = _car.get_forward_speed() * KMH
		_report("split_mu_" + ("open" if type == Drivetrain.DiffType.OPEN else "locked"), {
			"kmh_after_4s": snappedf(kmh[type], 0.1),
			"wheel_surface_kmh": spin,
		})
	_in_range("split-mu speed after 4 s, open differentials (km/h)", kmh[Drivetrain.DiffType.OPEN], 1.0, 10.0)
	_in_range("split-mu speed after 4 s, locked differentials (km/h)", kmh[Drivetrain.DiffType.LOCKED], 15.0, 32.0)


func _test_hud() -> void:
	var hud: DrivingHud = _world.get_node("HUD")
	hud.get_node("Debug").visible = true
	Input.action_press("accelerate")
	Input.action_press("steer_left")
	await _wait(3.0)
	var text: String = "\n".join([
		hud.get_node("Debug/TextPanel/Columns/Left").text, hud.get_node("Debug/TextPanel/Columns/Right").text
	])
	var start_usec: int = Time.get_ticks_usec()
	for i in 100:
		hud.telemetry_columns()
	var has_sections: bool = text.contains("ENGINE") and text.contains("DRIVETRAIN") and text.contains("SERIAL")
	_check(has_sections, "the debug HUD should list the engine, drivetrain and serial sections")
	# Full throttle while turning left: the g meter shows a sideways load.
	_in_range("HUD lateral g in a left turn", absf(hud.acceleration_g.x), 0.2, 1.2)
	_report("hud", {
		"text_lines": text.count("\n") + 1,
		"has_sections": has_sections,
		"telemetry_text_us": snappedf((Time.get_ticks_usec() - start_usec) / 100.0, 0.1),
		"lat_g": snappedf(hud.acceleration_g.x, 0.01),
		"long_g": snappedf(hud.acceleration_g.z, 0.01),
	})


func _test_track() -> void:
	# Drive one lap of Marina Bay with a pure-pursuit autopilot on the
	# centre line and a speed limit from the curvature ahead.
	_world.queue_free()
	await get_tree().physics_frame
	_world = TRACK_SCENE.instantiate()
	_car = _world.get_node("Car") as Car
	add_child(_world)
	var curve := (_world.get_node("Centerline") as Path3D).curve
	var length := curve.get_baked_length()
	# Centre line every metre; progress is searched near the last index.
	var line := PackedVector3Array()
	for i in int(length):
		line.append(curve.sample_baked(length * i / int(length)))
	var n := line.size()
	Input.action_press("accelerate")
	Input.action_press("brake")
	await _wait(2.0)
	Input.action_release("accelerate")
	Input.action_release("brake")
	var start_heading := (-_car.global_basis.z).dot((line[0] - line[n - 15]).normalized())
	# Rays from the centre line to both guardrails, and down onto the road.
	var space := _car.get_world_3d().direct_space_state
	var wall_hits := []
	for offset in [500.0, 2500.0]:
		var at := curve.sample_baked_with_rotation(offset, true)
		# The curve's own frame rolls on hills; the road is built level.
		var right := Vector3(at.basis.x.x, 0.0, at.basis.x.z).normalized()
		for side in [-1.0, 1.0]:
			var origin := at.origin + Vector3.UP * 0.5
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + right * side * 20.0))
			wall_hits.append(snappedf(origin.distance_to(hit.position), 0.01) if hit else -1.0)
	var road_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(line[1000] + Vector3.UP * 5.0, line[1000] + Vector3.DOWN * 5.0))
	var wheels_down := 0
	for wheel in _car.get_wheels():
		if wheel.is_in_contact():
			wheels_down += 1

	var index := n - 15
	var progress := 0.0
	var t := 0.0
	var max_lateral := 0.0
	var all_down := 0
	var ticks := 0
	var top_speed := 0.0
	var wheelbase := 2.578
	var a_lat := 6.5
	var a_brake := 7.0
	while progress < length and t < 600.0:
		var pos := _car.global_position
		var best := _nearest_on_line(line, index, pos)
		progress += best - index
		index = posmod(best, n)
		var flat := Vector3(pos.x, line[index].y, pos.z)
		max_lateral = maxf(max_lateral, flat.distance_to(line[index]))

		var v := _car.get_forward_speed()
		top_speed = maxf(top_speed, v)
		var look := clampf(4.0 + 0.4 * v, 6.0, 25.0)
		var target := line[posmod(index + int(look), n)]
		var local := _car.global_transform.affine_inverse() * target
		var alpha := atan2(-local.x, -local.z)
		var angle := atan(2.0 * wheelbase * sin(alpha) / look)
		var axis := _car.steering_input_for_angle(angle, v)
		_steer(axis)

		var limit := 90.0
		for d in range(0, 160, 4):
			var a := line[posmod(index + d - 4, n)]
			var b := line[posmod(index + d, n)]
			var c := line[posmod(index + d + 4, n)]
			var cross := absf((b - a).cross(c - a).y)
			var radius := a.distance_to(b) * b.distance_to(c) * c.distance_to(a) / maxf(2.0 * cross, 1e-6)
			limit = minf(limit, sqrt(a_lat * radius + 2.0 * a_brake * d))
		if v < limit:
			Input.action_release("brake")
			Input.action_press("accelerate", clampf((limit - v) * 0.5, 0.0, 1.0))
		else:
			Input.action_release("accelerate")
			if v > limit + 0.5:
				Input.action_press("brake", clampf((v - limit) * 0.3, 0.0, 1.0))
			else:
				Input.action_release("brake")

		await _ticks(1)
		t += _dt
		ticks += 1
		var down := true
		for wheel in _car.get_wheels():
			down = down and wheel.is_in_contact()
		if down:
			all_down += 1
	# Then turn hard right into the guardrail: the car must stay inside it.
	_release_all()
	var wall_lateral := 0.0
	_steer(-0.4)
	Input.action_press("accelerate")
	for i in _steps(4.0):
		await _ticks(1)
		var pos := _car.global_position
		index = posmod(_nearest_on_line(line, index, pos), n)
		wall_lateral = maxf(wall_lateral, Vector3(pos.x, line[index].y, pos.z).distance_to(line[index]))
	_check(start_heading > 0.99, "the track's own car should face along the centre line (dot %.3f)" % start_heading)
	_check(wheels_down == 4, "the car should stand on the track at the start (%d wheels down)" % wheels_down)
	_check(not road_hit.is_empty(), "no road surface under the centre line")
	for wall_m: float in wall_hits:
		_in_range("guardrail distance from the centre line (m)", wall_m, 6.0, 11.0)
	_check(progress >= length, "the lap was not completed (%.0f of %.0f m)" % [progress, length])
	_in_range("lap time (s)", t, 200.0, 290.0)
	_in_range("top speed on the lap (km/h)", top_speed * KMH, 115.0, 155.0)
	_in_range("furthest from the centre line on the lap (m)", max_lateral, 0.0, 5.0)
	_in_range("share of the lap with all wheels down", float(all_down) / maxi(ticks, 1), 0.99, 1.0)
	_in_range("furthest from the centre line driving into the guardrail (m)", wall_lateral, 5.0, 9.5)
	_report("track", {
		"length_m": snappedf(length, 0.1),
		"start_heading_dot": snappedf(start_heading, 0.001),
		"wheels_down_at_start": wheels_down,
		"wall_hit_m": wall_hits,
		"road_hit_y": snappedf(road_hit.position.y, 0.001) if road_hit else "none",
		"lap_done": progress >= length,
		"lap_s": snappedf(t, 0.1),
		"top_kmh": snappedf(top_speed * KMH, 0.1),
		"max_lateral_m": snappedf(max_lateral, 0.01),
		"all_wheels_down_share": snappedf(float(all_down) / maxi(ticks, 1), 0.001),
		"into_wall_max_lateral_m": snappedf(wall_lateral, 0.01),
		"into_wall_kmh": snappedf(_car.get_forward_speed() * KMH, 0.1),
	})


## Index of the centre-line point nearest to pos, searched from 10 points
## behind to 30 ahead of index (not wrapped; posmod it to use it).
func _nearest_on_line(line: PackedVector3Array, index: int, pos: Vector3) -> int:
	var n := line.size()
	var best := index
	for j in range(index - 10, index + 30):
		if pos.distance_squared_to(line[posmod(j, n)]) < pos.distance_squared_to(line[posmod(best, n)]):
			best = j
	return best


func _steer(axis: float) -> void:
	if axis >= 0.0:
		Input.action_release("steer_right")
		Input.action_press("steer_left", axis)
	else:
		Input.action_release("steer_left")
		Input.action_press("steer_right", -axis)
