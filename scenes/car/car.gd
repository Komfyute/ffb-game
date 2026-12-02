class_name Car
extends RigidBody3D


@export_category("Powertrain")
## Maximum total torque delivered to all driven wheels after the transmission, in N*m.
@export_range(0.0, 20000.0, 10.0) var max_drive_torque: float = 2400.0
## Total service-brake torque of all four brakes at full pedal, in N*m.
@export_range(0.0, 40000.0, 10.0) var max_brake_torque: float = 6000.0
## Share of the brake torque on the front axle.
@export_range(0.0, 1.0, 0.01) var brake_front_bias: float = 0.65
## Anti-lock brakes: when a wheel slips past abs_slip_ratio under braking, its
## brake torque is held to what the tyre can take, so it keeps rolling.
@export var abs_enabled: bool = true
@export_range(0.01, 0.5, 0.01) var abs_slip_ratio: float = 0.12

## Engine torque curve. X = normalized RPM (0 = 0 RPM, 1 = redline), Y = crankshaft torque in N*m.
@export var engine_torque_curve: Curve = preload("res://resources/engine_torque.tres")
@export_range(500.0, 2500.0, 50.0) var engine_idle_rpm: float = 900.0
@export_range(2000.0, 12000.0, 100.0) var engine_redline_rpm: float = 6500.0
@export_range(0.05, 2.0, 0.05) var engine_inertia: float = 0.25
## Mechanical/accessory losses at the crankshaft, in N*m.
@export_range(0.0, 50.0, 1.0) var engine_friction_torque: float = 4.0
## Additional closed-throttle engine drag at the crankshaft, in N*m.
@export_range(0.0, 50.0, 1.0) var engine_braking_torque: float = 4.0
## Idle governor torque gain, in N*m per RPM below target idle speed.
@export_range(0.0, 2.0, 0.01) var idle_governor_gain: float = 0.5
@export_range(0.0, 200.0, 1.0) var idle_governor_max_torque: float = 100.0

## Forward gear ratios, from first gear to top gear.
@export var forward_gear_ratios: PackedFloat32Array = PackedFloat32Array([3.50, 2.10, 1.40, 1.00, 0.80])
@export_range(1.0, 6.0, 0.05) var reverse_gear_ratio: float = 3.20
@export_range(1.0, 6.0, 0.05) var final_drive_ratio: float = 3.42
@export_range(0.5, 1.0, 0.01) var drivetrain_efficiency: float = 0.90
@export_range(1000.0, 12000.0, 50.0) var shift_up_rpm: float = 5800.0
@export_range(500.0, 8000.0, 50.0) var shift_down_rpm: float = 2500.0
## Time for an automatic gear change to complete.
@export_range(0.05, 1.0, 0.05) var shift_duration: float = 0.25
## Minimum time between successive automatic gear changes.
@export_range(0.1, 2.0, 0.05) var shift_cooldown: float = 0.65

## Automatic torque-converter coupling. There is no player-operated clutch.
## Coupling stiffness is in N*m per rad/s of engine/turbine speed difference.
@export_range(0.1, 50.0, 0.1) var converter_coupling_stiffness: float = 8.0
@export_range(0.0, 1000.0, 10.0) var converter_max_torque: float = 350.0

@export_category("Drivetrain")
## Each axle whose two wheels have is_drive set gets a differential; with two
## driven axles a centre differential splits the torque between them.
@export var front_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
@export var rear_differential: Drivetrain.DiffType = Drivetrain.DiffType.CLUTCH_LSD
@export var center_differential: Drivetrain.DiffType = Drivetrain.DiffType.VISCOUS
## Fraction of the drive torque the centre differential sends to the front axle.
@export_range(0.0, 1.0, 0.01) var center_front_split: float = 0.5
## Viscous coupling torque per rad/s of speed difference (centre / axles).
@export_range(0.0, 500.0, 1.0) var center_viscous_coefficient: float = 30.0
@export_range(0.0, 500.0, 1.0) var lsd_viscous_coefficient: float = 20.0
## Clutch LSD: locking torque = preload + ratio * torque into the differential.
@export_range(0.0, 1000.0, 1.0) var lsd_preload_torque: float = 50.0
@export_range(0.0, 2.0, 0.01) var lsd_power_ratio: float = 0.3
@export_range(0.0, 2.0, 0.01) var lsd_coast_ratio: float = 0.15
## Gearbox output shaft and propeller shaft inertia, at output speed (kg*m^2).
@export_range(0.001, 1.0, 0.001) var output_shaft_inertia: float = 0.05
## Differential carrier and ring gear inertia, at carrier speed (kg*m^2).
@export_range(0.001, 1.0, 0.001) var differential_inertia: float = 0.1

@export_category("Simulation")
## Tire, wheel and drivetrain substeps per physics tick. 4 substeps at the
## project's 120 Hz physics rate integrate the tires at 480 Hz (8 gives
## 960 Hz for a little more accuracy, at twice the cost).
@export_range(1, 32, 1) var substeps: int = 4

@export_category("Aerodynamics")
## Drag coefficient times frontal area, in m^2 (a compact car is about 0.65).
@export_range(0.0, 3.0, 0.01) var drag_area: float = 0.65
@export_range(0.0, 2.0, 0.001) var air_density: float = 1.225

@export_category("Anti-roll Bars")
## Anti-roll bar rate at the wheels, in N per metre of left/right travel difference.
@export_range(0.0, 100000.0, 100.0) var front_anti_roll_stiffness: float = 12000.0
@export_range(0.0, 100000.0, 100.0) var rear_anti_roll_stiffness: float = 6000.0

@export_category("Steering")
@export_range(0.0, 60.0, 0.5) var max_steering_angle_degrees: float = 32.0
## Steering angle is reduced progressively as speed approaches this value.
@export_range(1.0, 100.0, 1.0) var steering_reduction_speed: float = 30.0
## Remaining steering fraction at steering_reduction_speed.
@export_range(0.1, 1.0, 0.01) var high_speed_steering_ratio: float = 0.45
## Maximum steering-angle change in radians per second.
@export_range(0.1, 20.0, 0.1) var steering_response: float = 5.0


var _wheels: Array[Wheel] = []
# [left, right] wheel pairs, front axle first.
var _axles: Array = []
var _drivetrain: Drivetrain
var _brake_torques := PackedFloat64Array()
var _wheel_base_yaw: Dictionary = {}
var _steering_angle: float = 0.0

# +1 = forward, -1 = reverse.
var _gear: int = 1
var _transmission_gear_index: int = 0
var _shift_timer: float = 0.0
var _shift_cooldown_timer: float = 0.0

# Engine telemetry and state.
var engine_rpm: float = 900.0
# Positive values are forward gears (1 = first); -1 means reverse.
var transmission_gear: int = 1
var _engine_angular_speed: float = 0.0
## Microseconds spent in the last _physics_process call (profiling aid).
var step_usec: int = 0


func _ready() -> void:
	for child in get_children():
		if child is Wheel:
			var wheel := child as Wheel
			_wheels.append(wheel)
			_wheel_base_yaw[wheel] = wheel.rotation.y

	if _wheels.is_empty():
		push_warning("Car has no direct-child Wheel nodes.")
	_axles = _find_axles()
	_drivetrain = Drivetrain.new(self, _axles)
	_brake_torques.resize(_wheels.size())
	if engine_torque_curve == null:
		push_warning("Assign an engine torque Curve to Car.engine_torque_curve.")
	if forward_gear_ratios.is_empty():
		push_warning("Car.forward_gear_ratios is empty; forward drive is unavailable.")

	_engine_angular_speed = engine_idle_rpm * TAU / 60.0
	engine_rpm = engine_idle_rpm
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	var start_usec: int = Time.get_ticks_usec()

	var vehicle_forward: Vector3 = -global_basis.z.normalized()
	var forward_speed: float = linear_velocity.dot(vehicle_forward)

	# F changes between forward and reverse only while nearly stopped.
	if Input.is_action_just_pressed("toggle_gear"):
		_gear *= -1
		_transmission_gear_index = 0
		_shift_timer = 0.0
		_shift_cooldown_timer = 0.0
		transmission_gear = _gear

	# W = throttle, S = service brake. Brake has priority.
	var throttle_input: float = Input.get_action_strength("accelerate")
	var brake_input: float = Input.get_action_strength("brake")
	if brake_input > 0.0:
		throttle_input = 0.0

	# A = left, D = right.
	var steering_input: float = Input.get_axis("steer_right", "steer_left")

	_update_steering(steering_input, forward_speed, delta)
	for wheel in _wheels:
		wheel.prepare()

	# Substeps: wheels, tires and drivetrain advance at delta / substeps.
	# The chassis velocity is integrated alongside them so every substep sees
	# the effect of the previous tire forces, and Jolt receives the mean force.
	var count: int = maxi(substeps, 1)
	var h: float = delta / float(count)
	var com: Vector3 = to_global(center_of_mass)
	var v: Vector3 = linear_velocity
	var w: Vector3 = angular_velocity
	var inverse_mass: float = 1.0 / maxf(mass, 0.001)
	var inverse_inertia: Basis = get_inverse_inertia_tensor()
	var gravity: Vector3 = get_gravity() * gravity_scale
	var force_sum := Vector3.ZERO
	var torque_sum := Vector3.ZERO

	_update_brake_torques(brake_input)
	for i in count:
		var output_torque: float = _update_engine_and_transmission(throttle_input, h)

		var force: Vector3 = -0.5 * air_density * drag_area * v.length() * v
		var torque := Vector3.ZERO
		for wheel in _wheels:
			force += wheel.substep(h, v, w, com, gravity)
			torque += wheel.torque_about_com
		_update_anti_roll_bars()
		_drivetrain.step(h, output_torque, _brake_torques)

		v += (force * inverse_mass + gravity) * h
		w += inverse_inertia * torque * h
		force_sum += force
		torque_sum += torque

	apply_central_force(force_sum / float(count))
	apply_torque(torque_sum / float(count))
	step_usec = Time.get_ticks_usec() - start_usec


## Pairs wheels into axles by their position along the car (local Z).
func _find_axles() -> Array:
	var sorted: Array[Wheel] = _wheels.duplicate()
	sorted.sort_custom(func(a: Wheel, b: Wheel) -> bool: return a.position.z < b.position.z)
	var axles: Array = []
	for i in range(0, sorted.size() - 1, 2):
		var pair: Array[Wheel] = [sorted[i], sorted[i + 1]]
		if pair[0].position.x > pair[1].position.x:
			pair.reverse()
		axles.append(pair)
	return axles


func _update_anti_roll_bars() -> void:
	for i in _axles.size():
		var left: Wheel = _axles[i][0]
		var right: Wheel = _axles[i][1]
		var rate: float = front_anti_roll_stiffness if i == 0 else rear_anti_roll_stiffness
		var force: float = rate * (left.compression - right.compression)
		left.anti_roll_force = force
		right.anti_roll_force = -force


func _update_engine_and_transmission(throttle_input: float, delta: float) -> float:
	throttle_input = clampf(throttle_input, 0.0, 1.0)

	var shifting: bool = _update_automatic_transmission(delta)
	var selected_gear_ratio: float = _get_selected_gear_ratio()
	var total_ratio: float = selected_gear_ratio * maxf(final_drive_ratio, 0.01)
	var efficiency: float = clampf(drivetrain_efficiency, 0.0, 1.0)

	# Gearbox input (turbine) speed from the gearbox output shaft.
	var turbine_angular_speed: float = (
		_drivetrain.get_output_speed() * float(_gear) * selected_gear_ratio
	)

	var safe_redline: float = maxf(engine_redline_rpm, engine_idle_rpm + 1.0)
	engine_rpm = _engine_angular_speed * 60.0 / TAU
	var rpm_fraction: float = clampf(engine_rpm / safe_redline, 0.0, 1.0)

	# Curve Y is crankshaft torque in N*m; Curve X is normalized engine RPM.
	var curve_torque: float = 0.0
	if engine_torque_curve != null:
		curve_torque = maxf(engine_torque_curve.sample(rpm_fraction), 0.0)

	var combustion_torque: float = curve_torque * throttle_input
	if engine_rpm >= safe_redline or shifting:
		combustion_torque = 0.0

	# Small closed-throttle losses allow the car to coast instead of applying
	# excessive engine braking through the first-gear reduction ratio.
	var engine_drag_torque: float = (
		engine_friction_torque
		+ engine_braking_torque * (1.0 - throttle_input)
	)

	# The idle governor supplies only enough torque to prevent the engine
	# from dropping below its target idle speed.
	var idle_error_rpm: float = maxf(engine_idle_rpm - engine_rpm, 0.0)
	var idle_control_torque: float = minf(
		idle_error_rpm * idle_governor_gain,
		idle_governor_max_torque
	) * (1.0 - throttle_input)

	# The converter transfers positive torque from engine to gearbox when the
	# engine is faster. On overrun, wheel-to-engine torque is limited to engine
	# drag, so releasing the throttle does not act like applying the brakes.
	var speed_difference: float = _engine_angular_speed - turbine_angular_speed
	var requested_converter_torque: float = (
		speed_difference * converter_coupling_stiffness
	)
	var available_engine_torque: float = maxf(
		combustion_torque + idle_control_torque - engine_drag_torque,
		0.0
	)

	var transmitted_crankshaft_torque: float = 0.0
	if not shifting and total_ratio > 0.001:
		var wheel_torque_limit: float = maxf(max_drive_torque, 0.0) / (
			total_ratio * maxf(efficiency, 0.001)
		)
		var converter_limit: float = minf(converter_max_torque, wheel_torque_limit)

		if requested_converter_torque >= 0.0:
			transmitted_crankshaft_torque = minf(
				requested_converter_torque,
				minf(available_engine_torque, converter_limit)
			)
		else:
			var overrun_limit: float = minf(engine_drag_torque, converter_limit)
			transmitted_crankshaft_torque = -minf(
				- requested_converter_torque,
				overrun_limit
			)

	# Equal and opposite torque is applied to the engine shaft.
	var net_engine_torque: float = (
		combustion_torque
		+ idle_control_torque
		- engine_drag_torque
		- transmitted_crankshaft_torque
	)
	var safe_engine_inertia: float = maxf(engine_inertia, 0.001)
	var max_engine_speed: float = safe_redline * TAU / 60.0
	_engine_angular_speed = clampf(
		_engine_angular_speed + net_engine_torque * delta / safe_engine_inertia,
		0.0,
		max_engine_speed
	)
	engine_rpm = _engine_angular_speed * 60.0 / TAU

	# Gearbox multiplies crankshaft torque; reverse changes only the output sign.
	# The final drive ratio is applied by the differentials.
	return transmitted_crankshaft_torque * selected_gear_ratio * efficiency * float(_gear)


func _update_automatic_transmission(delta: float) -> bool:
	_shift_timer = maxf(_shift_timer - delta, 0.0)
	_shift_cooldown_timer = maxf(_shift_cooldown_timer - delta, 0.0)

	if _gear < 0 or forward_gear_ratios.is_empty():
		transmission_gear = -1 if _gear < 0 else 0
		return _shift_timer > 0.0

	_transmission_gear_index = clampi(
		_transmission_gear_index,
		0,
		forward_gear_ratios.size() - 1
	)

	if _shift_timer <= 0.0 and _shift_cooldown_timer <= 0.0:
		var next_gear_index: int = _transmission_gear_index

		if (
			engine_rpm >= shift_up_rpm
			and _transmission_gear_index < forward_gear_ratios.size() - 1
		):
			next_gear_index += 1
		elif engine_rpm <= shift_down_rpm and _transmission_gear_index > 0:
			next_gear_index -= 1

		if next_gear_index != _transmission_gear_index:
			_transmission_gear_index = next_gear_index
			_shift_timer = shift_duration
			_shift_cooldown_timer = maxf(shift_cooldown, shift_duration)

	transmission_gear = _transmission_gear_index + 1
	return _shift_timer > 0.0


func _get_selected_gear_ratio() -> float:
	if _gear < 0:
		return maxf(reverse_gear_ratio, 0.0)
	if forward_gear_ratios.is_empty():
		return 0.0
	return maxf(forward_gear_ratios[_transmission_gear_index], 0.0)


func _update_steering(input_axis: float, forward_speed: float, delta: float) -> void:
	var speed_fraction: float = clampf(
		absf(forward_speed) / maxf(steering_reduction_speed, 0.001),
		0.0,
		1.0
	)
	var speed_steering_scale: float = lerpf(
		1.0,
		high_speed_steering_ratio,
		speed_fraction
	)

	var target_angle: float = (
		deg_to_rad(max_steering_angle_degrees)
		* input_axis
		* speed_steering_scale
	)
	_steering_angle = move_toward(
		_steering_angle,
		target_angle,
		steering_response * delta
	)

	for wheel in _wheels:
		var base_yaw: float = float(_wheel_base_yaw.get(wheel, wheel.rotation.y))
		if wheel.is_steer:
			wheel.rotation.y = base_yaw + _steering_angle
		else:
			wheel.rotation.y = base_yaw


func _update_brake_torques(brake_input: float) -> void:
	var pedal: float = clampf(brake_input, 0.0, 1.0) * max_brake_torque
	for i in _wheels.size():
		var front: bool = not _axles.is_empty() and _axles[0].has(_wheels[i])
		var share: float = brake_front_bias if front else 1.0 - brake_front_bias
		var torque: float = pedal * share * 0.5
		var wheel: Wheel = _wheels[i]
		if abs_enabled and wheel.current_slip_ratio < -abs_slip_ratio:
			torque = minf(torque, absf(wheel.current_longitudinal_force) * wheel.radius)
		_brake_torques[i] = torque
