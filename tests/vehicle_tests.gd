extends Node
## Headless driving tests. Run from the project folder:
##   godot --headless --fixed-fps 60 -s res://tests/run_tests.gd
## Inputs are injected with Input.action_press(), so the same tests work
## for any version of car.gd that reads the project input actions.

const TEST_SCENE := preload("res://scenes/test/test.tscn")
const TRACK_SCENE := preload("res://scenes/track/marina_bay.tscn")
const KMH := 3.6

var _world: Node
var _car: Car
var _physics_samples: int = 0
var _car_usec_sum: float = 0.0
var only: String = ""
## Length of one physics tick (s).
var _dt: float = 1.0 / Engine.physics_ticks_per_second


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("only="):
			only = arg.substr(5)
	_run()


func _run() -> void:
	var tests := ["tire_curve", "settle", "heave", "engine", "accel", "brake", "brake_in_turn", "coast", "skidpad", "slope", "reverse", "split_mu", "arduino", "hud", "track"]
	for test_name in tests:
		if only != "" and not only.split(",").has(test_name):
			continue
		await _reset()
		await call("_test_" + test_name)
		_release_all()
	_report("perf", {
		"car_script_ms_per_tick": snappedf(_car_usec_sum / maxf(_physics_samples, 1) / 1000.0, 0.001),
	})
	get_tree().quit()


## overrides: car property -> value, applied before the car is ready.
## left_friction: friction multiplier of the left wheels (split-mu tests).
func _reset(overrides: Dictionary = {}, left_friction: float = -1.0) -> void:
	_release_all()
	if _world != null:
		_world.queue_free()
		await get_tree().physics_frame
	_world = TEST_SCENE.instantiate()
	# The scene floor is 1 km wide; a slow car can drive off it during a test.
	(_world.get_node("CSGBox3D") as CSGBox3D).size = Vector3(20000.0, 1.0, 20000.0)
	_car = _world.get_node("Car") as Car
	for key in overrides:
		_car.set(key, overrides[key])
	if left_friction >= 0.0:
		for wheel_name in ["FL", "RL"]:
			_car.get_node(wheel_name).set("friction", left_friction)
	add_child(_world)
	# Hold the brake while the car settles, so an automatic does not creep away.
	Input.action_press("brake")
	await _wait(2.0)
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
		if "step_usec" in _car:
			_car_usec_sum += _car.step_usec


func _release_all() -> void:
	for action in ["accelerate", "brake", "steer_left", "steer_right"]:
		Input.action_release(action)


func _report(test_name: String, values: Dictionary) -> void:
	print("RESULT ", test_name, " ", JSON.stringify(values))


func _test_tire_curve() -> void:
	# Samples the tyre model of one wheel at its nominal load.
	var wheel: Node = _car.get_node("FL")
	if not wheel.has_method("_aligning_trail"):
		_report("tire_curve", {"skipped": "no Magic Formula 5.2 tyre"})
		return
	var load := 4000.0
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
	_report("tire_curve", {
		"fz": load,
		"mu_x_peak": snappedf(peak_x / load, 0.001),
		"kappa_at_peak": peak_kappa,
		"mu_y_peak": snappedf(peak_y / load, 0.001),
		"alpha_deg_at_peak": snappedf(rad_to_deg(peak_alpha), 0.05),
		"cornering_stiffness_n_per_rad": roundf(wheel._evaluate_tire_force(0.0, tan(small)).y / small),
		"slip_stiffness_n": roundf(wheel._evaluate_tire_force(0.001, 0.0).x / 0.001),
		"trail_m_at_1deg": snappedf(wheel._aligning_trail(0.0, tan(deg_to_rad(1.0))), 0.0001),
		"combined_k0.1_a4deg": [roundf(combined.x), roundf(combined.y)],
		"relaxation_m": [snappedf(wheel._sigma_x, 0.001), snappedf(wheel._sigma_y, 0.001)],
	})


func _test_settle() -> void:
	Input.action_press("brake")
	await _wait(2.0)
	var loads := {}
	var load_sum := 0.0
	for child in _car.get_children():
		if "current_normal_load" in child:
			loads[child.name] = roundf(child.current_normal_load)
			load_sum += child.current_normal_load
	_report("settle", {
		"body_y": snappedf(_car.global_position.y, 0.001),
		"speed": snappedf(_car.linear_velocity.length(), 0.0001),
		"yaw_rate": snappedf(_car.angular_velocity.length(), 0.0001),
		"loads_n": loads,
		"load_sum_over_weight": snappedf(load_sum / (_car.mass * 9.8), 0.001),
		"pitch_deg": snappedf(rad_to_deg(_car.global_basis.z.angle_to(Vector3.BACK)), 0.01),
	})


func _test_heave() -> void:
	# Push the body down and watch it ring: frequency and damping of heave.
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
	_report("heave", {
		"drop_m": snappedf(y0 - min_y, 0.001),
		"overshoot_m": snappedf(peaks[0] if peaks.size() > 0 else 0.0, 0.0001),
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
	while t < 20.0:
		await _ticks(1)
		t += _dt
		var v := _car.get_forward_speed() * KMH
		if t50 < 0.0 and v >= 50.0:
			t50 = t
		if t100 < 0.0 and v >= 100.0:
			t100 = t
		if "transmission_gear" in _car:
			var gear := int(_car.transmission_gear)
			if gear > max_gear and max_gear > 0:
				shifts.append("%d>%d at %d km/h %d rpm" % [max_gear, gear, roundi(v), roundi(last_rpm)])
			max_gear = maxi(max_gear, gear)
			last_rpm = _car.engine_rpm
	_report("accel", {
		"t_0_50": snappedf(t50, 0.01),
		"t_0_100": snappedf(t100, 0.01),
		"kmh_at_20s": snappedf(_car.get_forward_speed() * KMH, 0.1),
		"max_gear": max_gear,
		"shifts": shifts,
	})


func _test_engine() -> void:
	if not "engine" in _car:
		_report("engine", {"skipped": "no engine model"})
		return
	# Idle in drive against the brakes, then full throttle against the brakes
	# (converter stall speed), then the throttle response after release.
	Input.action_press("brake")
	await _wait(3.0)
	var idle_rpm: float = _car.engine_rpm
	var idle_kpa: float = _car.engine.manifold_pressure / 1000.0
	Input.action_release("brake")
	# Brake has priority over throttle in car.gd, so hold the car with the
	# handbrake-like trick of zero gear: stop the wheels by freezing the body.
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
		_report("brake", {"error": "did not reach 80 km/h"})
		return
	_report("brake", await _brake_to_stop())


func _test_brake_in_turn() -> void:
	# Brake hard while turning left at 60 km/h, keeping the steering on.
	if not await _drive_to(60.0):
		_report("brake_in_turn", {"error": "did not reach 60 km/h"})
		return
	Input.action_release("accelerate")
	Input.action_press("steer_left")
	await _wait(0.5)
	var result: Dictionary = await _brake_to_stop()
	result["from_kmh"] = snappedf(result["from_kmh"], 0.1)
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
		_report("coast", {"error": "did not reach 80 km/h"})
		return
	var v0 := _car.get_forward_speed()
	await _wait(5.0)
	var v1 := _car.get_forward_speed()
	_report("coast", {
		"from_kmh": snappedf(v0 * KMH, 0.1),
		"kmh_after_5s": snappedf(v1 * KMH, 0.1),
		"mean_decel_g": snappedf((v0 - v1) / 5.0 / 9.81, 0.003),
	})


func _test_skidpad() -> void:
	# Hold about 50 km/h with a simple speed controller and full left steer.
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
	_report("skidpad", {
		"kmh": snappedf(_car.get_forward_speed() * KMH, 0.1),
		"lat_g_mean": snappedf(lat_sum / maxf(lat_n, 1), 0.01),
		"lat_g_max": snappedf(max_lat, 0.01),
		"roll_deg": snappedf(roll_sum / maxf(lat_n, 1), 0.01),
		"radius_m": snappedf(absf(_car.get_forward_speed() / maxf(absf(_car.angular_velocity.y), 0.001)), 0.1),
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
	Input.action_press("brake")
	await _wait(1.0)
	var start := _car.global_position
	await _wait(5.0)
	_report("slope", {
		"creep_m_5s": snappedf((_car.global_position - start).length(), 0.0001),
	})
	Input.action_release("brake")
	PhysicsServer3D.area_set_param(
		get_viewport().find_world_3d().space,
		PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR,
		Vector3.DOWN
	)


func _test_reverse() -> void:
	Input.action_press("toggle_gear")
	await _ticks(2)
	Input.action_release("toggle_gear")
	Input.action_press("accelerate")
	await _wait(3.0)
	Input.action_release("accelerate")
	_report("reverse", {"kmh_after_3s": snappedf(_car.get_forward_speed() * KMH, 0.1)})


func _test_split_mu() -> void:
	# Left wheels on ice (friction 0.1), right wheels on asphalt, full throttle
	# from rest for 4 s: with open differentials the ice wheels spin and the car
	# barely moves; locking differentials send torque to the gripping side.
	if not "rear_differential" in _car:
		_report("split_mu", {"skipped": "no differentials"})
		return
	var configs := {
		"all_open": {"front_differential": 0, "rear_differential": 0, "center_differential": 0},
		"default": {},
		"all_locked": {"front_differential": 1, "rear_differential": 1, "center_differential": 1},
	}
	for config_name in configs:
		await _reset(configs[config_name], 0.1)
		Input.action_press("accelerate")
		await _wait(4.0)
		Input.action_release("accelerate")
		var spin := {}
		for wheel_name in ["FL", "FR", "RL", "RR"]:
			var wheel: Node = _car.get_node(wheel_name)
			spin[wheel_name] = snappedf(wheel.angular_speed * wheel.radius * KMH, 0.1)
		_report("split_mu_" + config_name, {
			"kmh_after_4s": snappedf(_car.get_forward_speed() * KMH, 0.1),
			"wheel_surface_kmh": spin,
		})


func _test_arduino() -> void:
	if not "arduino" in _car:
		_report("arduino", {"skipped": "no Arduino support"})
		return
	# 1. Binary frames. The byte vectors are the ones the firmware host test
	# (ffb-firmware/test/firmware_test.cpp) checks on the Arduino side.
	# 1200 counts at 2.844 counts/deg = 422 deg right of 450 deg (-0.938).
	var link: ArduinoLink = _world.get_node("ArduinoLink")
	var state: PackedByteArray = "A501B0040000F4016400010735".hex_decode()
	# Noise, a frame with a broken crc, then the good frame cut into three chunks.
	var frames: int = link.feed("00A5FF13".hex_decode())
	frames += link.feed("A502070041FD".hex_decode())
	frames += link.feed(state.slice(0, 5))
	frames += link.feed(state.slice(5, 9))
	frames += link.feed(state.slice(9))
	var parse := {
		"frames": frames,
		"crc_errors": link.crc_errors,
		"steering": snappedf(link.steering, 0.001),
		"throttle": snappedf(link.throttle, 0.001),
		"brake": snappedf(link.brake, 0.001),
		"buttons": link.buttons,
	}
	link.feed("A50148F4FFFFFF03000000FF30".hex_decode())
	parse["negative_counts_steering"] = snappedf(link.steering, 0.001)
	var encode := {
		"force_ok": ArduinoLink.encode_force(7, 16384).hex_encode().to_upper() == "A502070040FD",
		"force_negative_ok": ArduinoLink.encode_force(200, -32767).hex_encode().to_upper() == "A502C801806C",
		"center_ok": ArduinoLink.encode_frame(ArduinoLink.CENTER, PackedByteArray()).hex_encode().to_upper() == "A50309",
	}
	# Cost of reading a poll's worth of frames (1 kHz reports, 60 Hz polls).
	var burst := PackedByteArray()
	for i in 17:
		burst.append_array(state)
	var start_usec: int = Time.get_ticks_usec()
	for i in 200:
		link.feed(burst)
	encode["feed_17_frames_us"] = snappedf((Time.get_ticks_usec() - start_usec) / 200.0, 0.1)
	# 2. A fake device that is always "receiving" drives the car.
	var fake_script := GDScript.new()
	fake_script.source_code = "extends ArduinoLink\nfunc is_receiving() -> bool:\n\treturn true\nfunc _physics_process(_d: float) -> void:\n\tpass\n"
	fake_script.reload()
	var fake: Node = fake_script.new()
	_world.add_child(fake)
	_car.arduino = fake
	fake.steering = 0.5
	await _ticks(2)
	var road_angle: float = rad_to_deg(_car.get_node("FL").rotation.y)
	fake.steering = 0.0
	fake.throttle = 1.0
	await _wait(2.0)
	var kmh := _car.get_forward_speed() * KMH
	# 3. Force feedback while turning left at about 40 km/h.
	fake.throttle = 0.0
	fake.steering = 0.08
	var feedback_sum := 0.0
	var samples := 0
	for i in _steps(2.0):
		fake.throttle = 0.4 if _car.get_forward_speed() * KMH < 40.0 else 0.0
		await _ticks(1)
		if i > _steps(1.0):
			feedback_sum += _car.steering_feedback_torque
			samples += 1
	_report("arduino", {
		"parse": parse,
		"encode": encode,
		"road_wheel_deg_at_half_left": snappedf(road_angle, 0.01),
		"kmh_after_2s_full_pedal": snappedf(kmh, 0.1),
		"left_turn_feedback_nm": snappedf(feedback_sum / maxf(samples, 1), 0.01),
		"motor_command": fake.force_command,
		"motor_pwm": int(fake.force_command * 255 / 32767),
	})


func _test_hud() -> void:
	var hud: DrivingHud = _world.get_node_or_null("HUD")
	if hud == null:
		_report("hud", {"skipped": "no HUD"})
		return
	hud.show_debug = true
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
	_report("hud", {
		"text_lines": text.count("\n") + 1,
		"has_sections": text.contains("ENGINE") and text.contains("DRIVETRAIN") and text.contains("SERIAL"),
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
	Input.action_press("brake")
	await _wait(2.0)
	Input.action_release("brake")
	var start_heading := (-_car.global_basis.z).dot((line[0] - line[n - 15]).normalized())
	# Rays from the centre line to both guardrails, and down onto the road.
	var space := _car.get_world_3d().direct_space_state
	var wall_hits := []
	for offset in [500.0, 2500.0]:
		var at := curve.sample_baked_with_rotation(offset, true)
		for side in [-1.0, 1.0]:
			var origin := at.origin + Vector3.UP * 0.5
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, origin + at.basis.x * side * 20.0))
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
		var scale := lerpf(1.0, _car.high_speed_steering_ratio, clampf(absf(v) / _car.steering_reduction_speed, 0.0, 1.0))
		var axis := clampf(angle / (deg_to_rad(_car.max_steering_angle_degrees) * scale), -1.0, 1.0)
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
