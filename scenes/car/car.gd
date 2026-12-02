class_name Car
extends RigidBody3D


@export_category("Brakes")
## Total service-brake torque of all four brakes at full pedal, in N*m.
@export_range(0.0, 40000.0, 10.0) var max_brake_torque: float = 6000.0
## Share of the brake torque on the front axle.
@export_range(0.0, 1.0, 0.01) var brake_front_bias: float = 0.65
## Anti-lock brakes: while a wheel slips past abs_slip_ratio under braking,
## its brake pressure drops at once to what the tyre can take and keeps
## falling over abs_release_time, so the tyre can spin the wheel back up
## (a cut to exactly the tyre torque leaves a locked wheel locked); once it
## has, the pressure builds again over abs_apply_time.
@export var abs_enabled: bool = true
@export_range(0.01, 0.5, 0.01) var abs_slip_ratio: float = 0.12
@export_range(0.01, 0.5, 0.01) var abs_release_time: float = 0.1
@export_range(0.01, 1.0, 0.01) var abs_apply_time: float = 0.2

@export_category("Engine")
## Brake torque at wide-open throttle. X = rpm / redline, Y = torque in N*m.
@export var engine_torque_curve: Curve = preload("res://resources/engine_torque.tres")
@export_range(500.0, 2500.0, 50.0) var engine_idle_rpm: float = 800.0
@export_range(2000.0, 12000.0, 100.0) var engine_redline_rpm: float = 6500.0
## Crankshaft, flywheel and converter impeller inertia (kg*m^2).
@export_range(0.05, 2.0, 0.01) var engine_inertia: float = 0.2
@export_range(0.5, 8.0, 0.1) var engine_displacement_liters: float = 2.4
@export_range(20.0, 120.0, 1.0) var throttle_diameter_mm: float = 60.0
@export_range(0.3, 1.0, 0.01) var throttle_discharge_coefficient: float = 0.8
@export_range(0.5, 10.0, 0.1) var intake_manifold_volume_liters: float = 3.0
@export_range(0.5, 1.1, 0.01) var volumetric_efficiency: float = 0.9
## Friction torque = static + linear * w + quadratic * w^2 (w in rad/s).
@export_range(0.0, 50.0, 0.5) var engine_friction_static: float = 12.0
@export_range(0.0, 0.2, 0.001) var engine_friction_linear: float = 0.02
@export_range(0.0, 0.001, 0.000001) var engine_friction_quadratic: float = 0.00002

@export_category("Torque Converter")
## Engine speed at which the converter holds a full-throttle engine with the
## turbine stopped (stall speed).
@export_range(1000.0, 4000.0, 50.0) var converter_stall_rpm: float = 2200.0
## Torque multiplication with the turbine stopped.
@export_range(1.0, 3.0, 0.05) var converter_stall_torque_ratio: float = 2.0
## Speed ratio where the stator freewheels and multiplication ends.
@export_range(0.5, 0.98, 0.01) var converter_coupling_point: float = 0.85
## Capacity when the wheels drive the engine, relative to drive.
@export_range(0.1, 1.0, 0.05) var converter_overrun_capacity: float = 0.5
## Turbine and gearbox input inertia (kg*m^2).
@export_range(0.005, 0.5, 0.005) var turbine_inertia: float = 0.05
## Lock-up clutch: engages from this gear up once the converter is coupled.
@export_range(1, 10, 1) var lockup_min_gear: int = 3
@export_range(0.0, 1000.0, 10.0) var lockup_capacity: float = 400.0

@export_category("Transmission")
## Forward gear ratios, from first gear to top gear.
@export var forward_gear_ratios: PackedFloat32Array = PackedFloat32Array([3.50, 2.10, 1.40, 1.00, 0.80])
@export_range(1.0, 6.0, 0.05) var reverse_gear_ratio: float = 3.20
@export_range(1.0, 6.0, 0.05) var final_drive_ratio: float = 3.42
## Gear mesh efficiency of the gearbox (losses scale with transmitted torque).
@export_range(0.5, 1.0, 0.01) var drivetrain_efficiency: float = 0.90
## Upshift and downshift turbine speeds at full throttle and at light throttle.
@export_range(1000.0, 12000.0, 50.0) var shift_up_rpm: float = 5800.0
@export_range(1000.0, 12000.0, 50.0) var shift_up_rpm_light: float = 2200.0
@export_range(500.0, 8000.0, 50.0) var shift_down_rpm: float = 3000.0
@export_range(500.0, 8000.0, 50.0) var shift_down_rpm_light: float = 1100.0
## Time for the oncoming clutch to reach full capacity.
@export_range(0.05, 1.5, 0.05) var shift_duration: float = 0.4
## Minimum time between successive automatic gear changes.
@export_range(0.1, 3.0, 0.05) var shift_cooldown: float = 1.0
## Torque capacity of an engaged gear clutch, at the gearbox input (N*m).
@export_range(100.0, 3000.0, 10.0) var gear_clutch_capacity: float = 700.0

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
## Steering wheel and pedals on an Arduino. While it sends data, its wheel
## steers directly and its pedals add to the keyboard.
@export var arduino: ArduinoLink
@export_range(0.0, 60.0, 0.5) var max_steering_angle_degrees: float = 32.0
## Steering wheel angle / road wheel angle.
@export_range(5.0, 25.0, 0.1) var steering_ratio: float = 14.0
## Mechanical trail from caster (m); adds to the tyre pneumatic trail.
@export_range(0.0, 0.1, 0.001) var caster_trail: float = 0.02
## Share of the kingpin torque taken by power steering.
@export_range(0.0, 0.95, 0.01) var power_steering_assist: float = 0.75
## Steering angle is reduced progressively as speed approaches this value.
@export_range(1.0, 100.0, 1.0) var steering_reduction_speed: float = 30.0
## Remaining steering fraction at steering_reduction_speed.
@export_range(0.1, 1.0, 0.01) var high_speed_steering_ratio: float = 0.45
## Maximum steering-angle change in radians per second.
@export_range(0.1, 20.0, 0.1) var steering_response: float = 5.0


var _wheels: Array[Wheel] = []
# [left, right] wheel pairs, front axle first.
var _axles: Array = []
var _wheel_base_yaw: Dictionary = {}
# ABS pressure of each wheel, 0..1 of the pedal pressure.
var _abs_pressure := PackedFloat64Array()

# +1 = forward, -1 = reverse.
var _gear: int = 1
var _transmission_gear_index: int = 0
var _shift_timer: float = 0.0
var _shift_cooldown_timer: float = 0.0

var drivetrain: Drivetrain
var engine: CarEngine

# Telemetry, updated every physics tick (read by the HUD and the tests).
var engine_rpm: float = 800.0
## Mean crankshaft torque over the last tick (N*m).
var crank_torque: float = 0.0
# Positive values are forward gears (1 = first); -1 means reverse.
var transmission_gear: int = 1
## Lock-up clutch engagement, 0..1.
var lockup_amount: float = 0.0
## Pedal positions after the brake-over-throttle rule, 0..1.
var throttle_position: float = 0.0
var brake_position: float = 0.0
## Brake torque capacity of each wheel (N*m), in get_wheels() order.
var brake_torques := PackedFloat64Array()
## Bit i is set while ABS holds back the brake of wheel i.
var abs_active: int = 0
## Road wheel steering angle (rad, positive = left).
var steering_angle: float = 0.0
## Microseconds spent in the last _physics_process call (profiling aid).
var step_usec: int = 0
## Torque the road puts on the steering wheel (N*m, positive = clockwise),
## from tyre aligning moments and caster trail. Sent to the force feedback motor.
var steering_feedback_torque: float = 0.0
var _last_buttons: int = 0


func _ready() -> void:
	for child in get_children():
		if child is Wheel:
			var wheel := child as Wheel
			_wheels.append(wheel)
			_wheel_base_yaw[wheel] = wheel.rotation.y

	if _wheels.is_empty():
		push_warning("Car has no direct-child Wheel nodes.")
	_axles = _find_axles()
	# Use the drivetrain's wheel order (axle by axle, left then right), so
	# per-wheel arrays such as brake_torques reach the right wheel.
	var ordered: Array[Wheel] = []
	for axle in _axles:
		ordered.append_array(axle)
	for wheel in _wheels:
		if not ordered.has(wheel):
			ordered.append(wheel)
	_wheels = ordered
	drivetrain = Drivetrain.new(self, _axles)
	engine = CarEngine.new(self)
	brake_torques.resize(_wheels.size())
	_abs_pressure.resize(_wheels.size())
	_abs_pressure.fill(1.0)
	if engine_torque_curve == null:
		push_warning("Assign an engine torque Curve to Car.engine_torque_curve.")
	if forward_gear_ratios.is_empty():
		push_warning("Car.forward_gear_ratios is empty; forward drive is unavailable.")

	engine_rpm = engine_idle_rpm
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	var start_usec: int = Time.get_ticks_usec()

	var vehicle_forward: Vector3 = -global_basis.z.normalized()
	var forward_speed: float = linear_velocity.dot(vehicle_forward)

	var wheel_connected: bool = arduino != null and arduino.is_receiving()
	var toggle_pressed: bool = Input.is_action_just_pressed("toggle_gear")
	if wheel_connected:
		# Button 0 of the Arduino toggles forward/reverse like F.
		toggle_pressed = toggle_pressed or ((arduino.buttons & 1) == 1 and (_last_buttons & 1) == 0)
		_last_buttons = arduino.buttons

	# F changes between forward and reverse only while nearly stopped.
	if toggle_pressed and absf(forward_speed) < 1.0:
		_gear *= -1
		_transmission_gear_index = 0
		_shift_timer = 0.0
		_shift_cooldown_timer = 0.0
		transmission_gear = _gear

	# W = throttle, S = service brake. Brake has priority.
	var throttle_input: float = Input.get_action_strength("accelerate")
	var brake_input: float = Input.get_action_strength("brake")
	# A = left, D = right.
	var steering_input: float = Input.get_axis("steer_right", "steer_left")
	if wheel_connected:
		throttle_input = maxf(throttle_input, arduino.throttle)
		brake_input = maxf(brake_input, arduino.brake)
	if brake_input > 0.02:
		throttle_input = 0.0
	throttle_position = throttle_input
	brake_position = brake_input

	if wheel_connected:
		# A real steering wheel sets the angle directly through the steering ratio.
		var handwheel: float = arduino.steering * arduino.steering_range_degrees * 0.5
		_set_steering_angle(clampf(
			deg_to_rad(handwheel / steering_ratio),
			-deg_to_rad(max_steering_angle_degrees),
			deg_to_rad(max_steering_angle_degrees)
		))
	else:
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
	var crank_sum: float = 0.0

	_update_brake_torques(brake_input, delta)
	_update_transmission(throttle_input, delta)
	engine.update_air(throttle_input, drivetrain.get_engine_speed(), delta)
	for i in count:
		var engine_torque: float = engine.torque(h, drivetrain.get_engine_speed(), throttle_input)
		crank_sum += engine_torque

		var force: Vector3 = -0.5 * air_density * drag_area * v.length() * v
		var torque := Vector3.ZERO
		for wheel in _wheels:
			force += wheel.substep(h, v, w, com, gravity)
			torque += wheel.torque_about_com
		_update_anti_roll_bars()
		drivetrain.step(h, engine_torque, brake_torques)

		v += (force * inverse_mass + gravity) * h
		w += inverse_inertia * torque * h
		force_sum += force
		torque_sum += torque

	apply_central_force(force_sum / float(count))
	apply_torque(torque_sum / float(count))
	engine_rpm = drivetrain.get_engine_speed() * 60.0 / TAU
	crank_torque = crank_sum / float(count)
	_update_steering_feedback()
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


## Automatic gearbox: picks the gear from the turbine speed the output shaft
## would give, with shift points that rise with throttle (kickdown included),
## ramps the oncoming clutch after each change and runs the lock-up clutch.
func _update_transmission(throttle: float, delta: float) -> void:
	_shift_timer = maxf(_shift_timer - delta, 0.0)
	_shift_cooldown_timer = maxf(_shift_cooldown_timer - delta, 0.0)
	var output_rpm: float = drivetrain.get_output_speed() * 60.0 / TAU
	var ratio: float = 0.0

	if _gear < 0:
		ratio = -maxf(reverse_gear_ratio, 0.0)
		transmission_gear = -1
	elif not forward_gear_ratios.is_empty():
		var top: int = forward_gear_ratios.size() - 1
		_transmission_gear_index = clampi(_transmission_gear_index, 0, top)
		if _shift_timer <= 0.0 and _shift_cooldown_timer <= 0.0:
			var up_rpm: float = lerpf(shift_up_rpm_light, shift_up_rpm, throttle)
			var down_rpm: float = lerpf(shift_down_rpm_light, shift_down_rpm, throttle)
			var index: int = _transmission_gear_index
			if index < top and output_rpm * forward_gear_ratios[index] > up_rpm:
				index += 1
			elif (
				index > 0
				and output_rpm * forward_gear_ratios[index] < down_rpm
				and output_rpm * forward_gear_ratios[index - 1] < up_rpm * 0.9
			):
				index -= 1
			if index != _transmission_gear_index:
				_transmission_gear_index = index
				_shift_timer = shift_duration
				_shift_cooldown_timer = maxf(shift_cooldown, shift_duration)
		ratio = maxf(forward_gear_ratios[_transmission_gear_index], 0.0)
		transmission_gear = _transmission_gear_index + 1
	else:
		transmission_gear = 0

	var engaged: float = 1.0 - _shift_timer / maxf(shift_duration, 0.001)
	drivetrain.set_gear(ratio, gear_clutch_capacity * engaged)

	var coupled: float = drivetrain.converter_speed_ratio
	var lock: bool = (
		_gear > 0
		and transmission_gear >= lockup_min_gear
		and _shift_timer <= 0.0
		and coupled > 0.8 and coupled < 1.2
		and throttle < 0.95
	)
	lockup_amount = move_toward(lockup_amount, 1.0 if lock else 0.0, delta * 2.0)
	drivetrain.set_lockup(lockup_capacity * lockup_amount)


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
	_set_steering_angle(move_toward(
		steering_angle,
		target_angle,
		steering_response * delta
	))


func is_shifting() -> bool:
	return _shift_timer > 0.0


func get_wheels() -> Array[Wheel]:
	return _wheels


func _set_steering_angle(angle: float) -> void:
	steering_angle = angle
	for wheel in _wheels:
		var base_yaw: float = float(_wheel_base_yaw.get(wheel, wheel.rotation.y))
		if wheel.is_steer:
			wheel.rotation.y = base_yaw + steering_angle
		else:
			wheel.rotation.y = base_yaw


## Kingpin torque = aligning moment + lateral force * caster trail on each
## steered wheel, brought to the steering wheel through the ratio and assist.
func _update_steering_feedback() -> void:
	var kingpin: float = 0.0
	for wheel in _wheels:
		if wheel.is_steer:
			kingpin += wheel.aligning_torque + caster_trail * wheel.current_lateral_force
	# A positive (counter-clockwise from above) moment on the road wheels turns
	# the steering wheel anticlockwise, so clockwise torque is its negative.
	steering_feedback_torque = -kingpin / steering_ratio * (1.0 - power_steering_assist)
	if arduino != null:
		arduino.send_force(steering_feedback_torque)


func _update_brake_torques(brake_input: float, delta: float) -> void:
	var pedal: float = clampf(brake_input, 0.0, 1.0) * max_brake_torque
	abs_active = 0
	for i in _wheels.size():
		var front: bool = not _axles.is_empty() and _axles[0].has(_wheels[i])
		var share: float = brake_front_bias if front else 1.0 - brake_front_bias
		var torque: float = pedal * share * 0.5
		var wheel: Wheel = _wheels[i]
		if not abs_enabled or torque <= 0.0:
			_abs_pressure[i] = 1.0
		elif wheel.current_slip_ratio < -abs_slip_ratio:
			var held: float = absf(wheel.current_longitudinal_force) * wheel.radius / torque
			_abs_pressure[i] = maxf(minf(_abs_pressure[i] - delta / abs_release_time, held), 0.0)
		else:
			_abs_pressure[i] = minf(_abs_pressure[i] + delta / abs_apply_time, 1.0)
		if _abs_pressure[i] < 1.0:
			abs_active |= 1 << i
		brake_torques[i] = torque * _abs_pressure[i]
