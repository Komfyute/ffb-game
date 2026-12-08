class_name Car
extends RigidBody3D


const DIRECTION_CHANGE_SPEED := 0.15 # m/s
## Fastest the car may roll (m/s) for the paddles to select drive or reverse.
const SELECTOR_LOCKOUT_SPEED := 1.5
const PEDAL_DEADZONE := 0.02
## Holding the brake this long at a standstill selects reverse.
const REVERSE_ENGAGE_SECONDS := 0.8
## The throttle eases toward the pedal at this fraction per second (like a
## cable or throttle-by-wire), so a key press ramps in instead of switching
## from 0 to full throttle.
const THROTTLE_RESPONSE := 5.0

## Anti-lock brakes, see _update_brake_torques().
const ABS_SLIP_RATIO := 0.12
const ABS_RELEASE_TIME := 0.15
const ABS_APPLY_TIME := 0.3

## Traction control, see _update_traction_control().
const TCS_SLIP_TARGET := 0.12
## How fast the torque is cut (per second at twice the target slip) and restored.
const TCS_CUT_RATE := 8.0
const TCS_RESTORE_RATE := 1.5

## Lock-up clutch: engages from this gear up once the converter is coupled.
const LOCKUP_MIN_GEAR := 3
## The gearbox opens the lock-up clutch when the turbine comes this close to
## idle speed (rpm), so slowing down in a high gear cannot drag the engine
## below idle.
const LOCKUP_RELEASE_MARGIN_RPM := 150.0
## Minimum time between successive automatic gear changes.
const SHIFT_COOLDOWN := 1.0
## Time for the upshift load memory to fall from full to zero throttle.
const SHIFT_LOAD_RELEASE_TIME := 2.5

const AIR_DENSITY := 1.225 # kg/m^3

## Mechanical trail from caster (m); adds to the tyre pneumatic trail.
const CASTER_TRAIL := 0.025
## Keyboard only (and scripted drivers): a key is all or nothing, so its
## steering angle shrinks with speed. The steering wheel is never reduced.
## Speed in m/s at which the steering angle reaches HIGH_SPEED_STEERING_RATIO.
const STEERING_REDUCTION_SPEED := 35.0
## Remaining steering fraction at STEERING_REDUCTION_SPEED; it keeps decreasing above it.
const HIGH_SPEED_STEERING_RATIO := 0.30
## Reduces sensitivity near the centre as speed increases; 0 keeps a linear input.
const HIGH_SPEED_STEERING_CURVE := 0.60
## Maximum keyboard steering-angle change in radians per second.
const STEERING_RESPONSE := 4.0

@export_category("Brakes")
## Total service-brake torque of all four brakes at full pedal, in N*m.
@export_range(0.0, 40000.0, 10.0) var max_brake_torque: float = 4500.0
## Share of the brake torque on the front axle.
@export_range(0.0, 1.0, 0.01) var brake_front_bias: float = 0.64
## Anti-lock brakes, see _update_brake_torques().
@export var abs_enabled: bool = true

@export_category("Traction Control")
## Cuts engine torque while a driven wheel spins faster than the road
## (slip ratio above TCS_SLIP_TARGET), like a production TCS.
@export var tcs_enabled: bool = true

@export_category("Engine")
## Brake torque at wide-open throttle. X = rpm / redline, Y = torque in N*m.
@export var engine_torque_curve: Curve = preload("res://resources/engine/engine_torque.tres")
@export_range(500.0, 2500.0, 50.0) var engine_idle_rpm: float = 750.0
@export_range(2000.0, 12000.0, 100.0) var engine_redline_rpm: float = 6700.0
## Crankshaft, flywheel and converter impeller inertia (kg*m^2).
@export_range(0.05, 2.0, 0.01) var engine_inertia: float = 0.18
@export_range(0.5, 8.0, 0.1) var engine_displacement_liters: float = 2.0
@export_range(20.0, 120.0, 1.0) var throttle_diameter_mm: float = 60.0
@export_range(0.5, 10.0, 0.1) var intake_manifold_volume_liters: float = 3.0
## Test feature: the engine can stall (CarEngine.STALL_SPEED). A manual
## gearbox then no longer protects it: from LOCKUP_MIN_GEAR up the lock-up
## clutch stays closed like a clutch pedal nobody presses, so braking to a
## stop in gear, or a gear too high for a hill, drags the engine down until it
## dies. A fresh press of the accelerator starts it again.
@export var engine_stall_enabled: bool = false

@export_category("Torque Converter")
## Engine speed at which the converter holds a full-throttle engine with the
## turbine stopped (stall speed).
@export_range(1000.0, 4000.0, 50.0) var converter_stall_rpm: float = 2200.0
## Torque multiplication with the turbine stopped.
@export_range(1.0, 3.0, 0.05) var converter_stall_torque_ratio: float = 1.9
## Torque capacity of the lock-up clutch (N*m).
@export_range(0.0, 1000.0, 10.0) var lockup_capacity: float = 300.0

@export_category("Transmission")
## Forward gear ratios, from first gear to top gear.
@export var forward_gear_ratios: PackedFloat32Array = PackedFloat32Array([3.80, 2.20, 1.50, 1.15, 0.90, 0.70])
@export_range(1.0, 6.0, 0.05) var reverse_gear_ratio: float = 3.50
@export_range(1.0, 6.0, 0.05) var final_drive_ratio: float = 3.40
## Upshift and downshift turbine speeds at full throttle and at light throttle.
@export_range(1000.0, 12000.0, 50.0) var shift_up_rpm: float = 6000.0
@export_range(1000.0, 12000.0, 50.0) var shift_up_rpm_light: float = 2200.0
@export_range(500.0, 8000.0, 50.0) var shift_down_rpm: float = 2500.0
@export_range(500.0, 8000.0, 50.0) var shift_down_rpm_light: float = 1100.0
## Time for the oncoming clutch to reach full capacity.
@export_range(0.05, 1.5, 0.05) var shift_duration: float = 0.45
## Torque capacity of an engaged gear clutch, at the gearbox input (N*m).
@export_range(100.0, 3000.0, 10.0) var gear_clutch_capacity: float = 550.0
## Manual: the driver picks every gear with the paddles (or the shift keys),
## reverse below first, and the gearbox keeps it. Off: the gearbox shifts by
## itself and the paddles select drive (up) or reverse (down).
@export var manual_transmission: bool = false

@export_category("Drivetrain")
## Each axle whose two wheels have is_drive set gets a differential; with two
## driven axles a centre differential splits the torque between them.
@export var front_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
@export var rear_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
@export var center_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
## Fraction of the drive torque the centre differential sends to the front axle.
@export_range(0.0, 1.0, 0.01) var center_front_split: float = 0.5
## Viscous coupling torque of the centre differential per rad/s of speed difference.
@export_range(0.0, 500.0, 1.0) var center_viscous_coefficient: float = 0.0
## Clutch LSD: locking torque = preload + ratio * torque into the differential.
@export_range(0.0, 1000.0, 1.0) var lsd_preload_torque: float = 0.0
@export_range(0.0, 2.0, 0.01) var lsd_power_ratio: float = 0.0
@export_range(0.0, 2.0, 0.01) var lsd_coast_ratio: float = 0.0

@export_category("Simulation")
## Tyre, wheel and drivetrain substeps per physics tick. 4 substeps at the
## project's 60 Hz physics rate integrate the tyres at 240 Hz; braking
## distance, skidpad and lap time stay within 2 % of 120 Hz with 4 substeps,
## for half the CPU time.
@export_range(1, 32, 1) var substeps: int = 4

@export_category("Aerodynamics")
## Drag coefficient times frontal area, in m^2 (a mid-size sedan is about 0.68).
@export_range(0.0, 3.0, 0.01) var drag_area: float = 0.68

@export_category("Anti-roll Bars")
## Anti-roll bar rate at the wheels, in N per metre of left/right travel difference.
@export_range(0.0, 100000.0, 100.0) var front_anti_roll_stiffness: float = 9000.0
@export_range(0.0, 100000.0, 100.0) var rear_anti_roll_stiffness: float = 3500.0

@export_category("Steering")
## Steering wheel and pedals on an Arduino. While it sends data, its wheel
## steers directly and its pedals add to the keyboard.
@export var arduino: ArduinoLink
## Accessibility: drive with the steering wheel alone. The right paddle is the
## accelerator and the left paddle the brake (on or off, like keys), the
## pedals are ignored (they may be missing) and the gearbox is automatic.
@export var paddle_pedals: bool = false
@export_range(0.0, 60.0, 0.5) var max_steering_angle_degrees: float = 36.0
## Steering wheel angle / road wheel angle. The Arduino steering wheel always
## turns the road wheels at this fixed ratio, like a real steering column.
@export_range(5.0, 25.0, 0.1) var steering_ratio: float = 15.5
## Share of the kingpin torque taken by power steering.
@export_range(0.0, 0.95, 0.01) var power_steering_assist: float = 0.85


## Every Car in the scene tree, so AI drivers can see the other cars.
static var all: Array[Car] = []

var drivetrain: Drivetrain
var engine: CarEngine

## When false the car keeps simulating (suspension, engine idle) but ignores all
## pedal and steering input and holds the brakes: it stands still on the
## briefing screen without pausing physics.
var controls_enabled: bool = true
## Scripted driver (tests, AI). While set, its pedals and steering replace the
## keyboard and the Arduino; the force feedback is still sent.
var autopilot: CarControls
## Set by TrafficCar: nobody sits in this car, so what only its driver would
## read is not computed (steering_feedback_torque, telemetry, step_usec). The
## physics is the same as any other car's.
var ai_driven: bool = false

# State of the last physics tick, read by the HUD, the sound and the levels.
## True while the Arduino sends steering wheel and pedal data.
var wheel_connected: bool = false
var engine_rpm: float = 800.0
## True if the rev limiter engaged during any substep of the last physics tick.
var limiter_active_this_tick: bool = false
## Mean crankshaft torque over the last tick (N*m).
var crank_torque: float = 0.0
## Positive values are forward gears (1 = first), -1 is reverse.
var transmission_gear: int = 1
## Lock-up clutch engagement, 0..1.
var lockup_amount: float = 0.0
## Effective engine throttle and service brake after direction selection, 0..1.
var throttle_position: float = 0.0
var brake_position: float = 0.0
## Brake torque capacity of each wheel (N*m), in get_wheels() order.
var brake_torques := PackedFloat64Array()
## Bit i is set while ABS holds back the brake of wheel i.
var abs_active: int = 0
## Road wheel steering angle (rad, positive = left).
var steering_angle: float = 0.0
## Torque the road puts on the steering wheel (N*m, positive = clockwise),
## from tyre aligning moments and caster trail. Sent to the force feedback
## motor; the ArduinoLink adds the end stop of the steering range on top.
var steering_feedback_torque: float = 0.0
## Microseconds spent in the last _physics_process call (profiling aid).
var step_usec: int = 0
## Handling flags (wheelspin, lock-up, slide, under/oversteer) for the HUD and
## the levels.
var telemetry := VehicleTelemetry.new()

# Wheels in axle order: front axle first, left then right in each axle.
var _wheels: Array[Wheel] = []
# [left, right] wheel pairs, front axle first.
var _axles: Array = []
# Per wheel, in _wheels order: rest yaw, share of the pedal brake torque and
# ABS pressure (0..1 of the pedal pressure).
var _base_yaw := PackedFloat32Array()
var _brake_share := PackedFloat64Array()
var _abs_pressure := PackedFloat64Array()
# +1 = forward, -1 = reverse.
var _direction: int = 1
# Accelerator input of the last tick, before the direction logic, 0..1.
var _accelerator: float = 0.0
# The accelerator was let go since the engine stalled: the next press starts it.
var _restart_armed: bool = false
# Seconds the brake has been held at a standstill in drive, and whether the
# current press began while moving (then it only holds the car).
var _reverse_hold: float = 0.0
var _brake_from_motion: bool = false
# Throttle ceiling set by traction control, 0..1.
var _tcs_limit: float = 1.0
var _gear_index: int = 0
var _shift_timer: float = 0.0
var _shift_cooldown_timer: float = 0.0
var _shift_load: float = 0.0


func _enter_tree() -> void:
	all.append(self)


func _exit_tree() -> void:
	all.erase(self)


func _ready() -> void:
	if arduino != null:
		# The steering wheel turns lock to lock like this car's: its end stops
		# sit where the road wheels reach full lock.
		arduino.steering_range_degrees = 2.0 * max_steering_angle_degrees * steering_ratio
		arduino.shift_up.connect(_on_paddle.bind(1))
		arduino.shift_down.connect(_on_paddle.bind(-1))

	# The drivetrain numbers wheels axle by axle, so per-wheel arrays such as
	# brake_torques use that order too.
	_axles = _find_axles()
	for axle in _axles:
		_wheels.append_array(axle)
	for i in _wheels.size():
		var wheel: Wheel = _wheels[i]
		_base_yaw.append(wheel.rotation.y)
		# Written back so every wheel's transform is built from its Euler
		# angles, as steering does each tick for the steered wheels.
		wheel.rotation.y = wheel.rotation.y
		_brake_share.append((brake_front_bias if i < 2 else 1.0 - brake_front_bias) * 0.5)
	brake_torques.resize(_wheels.size())
	_abs_pressure.resize(_wheels.size())
	_abs_pressure.fill(1.0)

	drivetrain = Drivetrain.new(self, _axles)
	engine = CarEngine.new(self)
	engine_rpm = engine_idle_rpm


func _physics_process(delta: float) -> void:
	if ai_driven:
		_simulate(delta)
		return
	var start_usec: int = Time.get_ticks_usec()
	_simulate(delta)
	_update_steering_feedback()
	telemetry.update(self)
	step_usec = Time.get_ticks_usec() - start_usec


## One physics tick: driver input, then the wheels, engine and drivetrain.
func _simulate(delta: float) -> void:
	var forward_speed: float = get_forward_speed()
	wheel_connected = arduino != null and arduino.is_receiving()

	_read_shift_keys()
	_read_pedals(forward_speed, delta)
	_update_ignition()
	_update_traction_control(delta)
	_update_steering(forward_speed, delta)
	for wheel in _wheels:
		wheel.prepare()
	_update_brake_torques(delta)
	_update_transmission(delta)
	engine.update_air(throttle_position, drivetrain.get_engine_speed(), delta)
	_integrate(delta)

	engine_rpm = drivetrain.get_engine_speed() * 60.0 / TAU


## Traction control: lowers a throttle ceiling while the most-slipping driven
## wheel spins past TCS_SLIP_TARGET (from the last tick's tyre state) and
## raises it back gradually once it grips.
func _update_traction_control(delta: float) -> void:
	if not tcs_enabled or throttle_position <= 0.0:
		_tcs_limit = 1.0
		return
	var slip: float = 0.0
	for wheel in _wheels:
		if wheel.is_drive and wheel.is_in_contact():
			slip = maxf(slip, wheel.current_slip_ratio * float(_direction))
	var excess: float = (slip - TCS_SLIP_TARGET) / TCS_SLIP_TARGET
	if excess > 0.0:
		_tcs_limit = maxf(_tcs_limit - TCS_CUT_RATE * delta * minf(excess, 3.0), 0.0)
	else:
		_tcs_limit = minf(_tcs_limit + TCS_RESTORE_RATE * delta, 1.0)
	throttle_position = minf(throttle_position, _tcs_limit)


func get_wheels() -> Array[Wheel]:
	return _wheels


## Speed along the car's nose (m/s, negative when reversing).
func get_forward_speed() -> float:
	return linear_velocity.dot(-global_basis.z.normalized())


## Steering wheel angle in degrees (positive = left).
func get_handwheel_degrees() -> float:
	if wheel_connected:
		return arduino.steering_degrees()
	return steering_input_for_angle(steering_angle, get_forward_speed()) * max_steering_angle_degrees * steering_ratio


func is_shifting() -> bool:
	return _shift_timer > 0.0


## True while the driver changes gear: the paddles must be free for it, and a
## scripted driver has none.
func is_manual() -> bool:
	return manual_transmission and not paddle_pedals and autopilot == null


## One step up (+1) or down (-1) on the paddles or the shift keys. Manual: the
## next gear, with reverse below first. Automatic: drive (up) or reverse (down).
func shift(step: int) -> void:
	if not is_manual():
		_select_direction(signi(step))
	elif _direction < 0:
		if step > 0:
			_select_direction(1)
	elif step < 0 and _gear_index == 0:
		_select_direction(-1)
	else:
		_select_gear(_gear_index + step)


func _on_paddle(step: int) -> void:
	# As pedals, the paddles are read in _read_pedals instead.
	if controls_enabled and autopilot == null and not paddle_pedals:
		shift(step)


func _read_shift_keys() -> void:
	if not controls_enabled or autopilot != null:
		return
	if Input.is_action_just_pressed("shift_up"):
		shift(1)
	if Input.is_action_just_pressed("shift_down"):
		shift(-1)


## Drive (+1) or reverse (-1) from the selector. Refused while the car rolls
## faster than SELECTOR_LOCKOUT_SPEED, as a gearbox refuses the opposite gear.
func _select_direction(direction: int) -> void:
	if direction != _direction and absf(get_forward_speed()) <= SELECTOR_LOCKOUT_SPEED:
		_engage_direction(direction)


func _engage_direction(direction: int) -> void:
	_direction = direction
	_gear_index = 0
	_shift_timer = 0.0
	_shift_cooldown_timer = 0.0
	_shift_load = 0.0
	transmission_gear = direction


## Manual gear change (index into forward_gear_ratios). A downshift that would
## spin the engine past its redline is refused, as a paddle-shift gearbox does;
## a gear too high is the driver's mistake to make.
func _select_gear(index: int) -> void:
	index = clampi(index, 0, forward_gear_ratios.size() - 1)
	if index == _gear_index:
		return
	var output_rpm: float = drivetrain.get_output_speed() * 60.0 / TAU
	if index < _gear_index and output_rpm * forward_gear_ratios[index] > engine_redline_rpm:
		return
	_gear_index = index
	_shift_timer = shift_duration
	transmission_gear = index + 1


## Whether the pedals also choose the direction, for drivers without a gear
## selector: the keyboard, scripted drivers and the paddles used as pedals.
## With a wheel whose paddles select the gear, and in a manual, the pedals are
## plain pedals.
func _pedals_select_direction() -> bool:
	if is_manual():
		return false
	return paddle_pedals or autopilot != null or not wheel_connected


## A stalled engine starts again on a fresh press of the accelerator. Until it
## runs it gets no throttle (the gearbox is in neutral, see _update_transmission).
func _update_ignition() -> void:
	engine.can_stall = engine_stall_enabled
	if engine.is_running():
		_restart_armed = false
		return
	if _accelerator <= PEDAL_DEADZONE:
		_restart_armed = true
	elif _restart_armed:
		engine.start()
	throttle_position = 0.0


## W / accelerator and S / brake, with the keyboard adding to a connected
## wheel's pedals (or to its paddles, see paddle_pedals).
##
## With a gear selector (_pedals_select_direction() is false) the accelerator
## is the throttle and the brake is the brake, in every gear.
##
## Without one the pedals choose the direction too. The accelerator drives
## forward and the brake brakes. At a standstill in drive the brake holds the
## car; a press that starts at a standstill and is held for
## REVERSE_ENGAGE_SECONDS selects reverse, after which it works as the reverse
## accelerator (braking to a stop and keeping the pedal down never reverses). A request
## opposite to the car's motion brakes first; holding both pedals together
## applies the throttle and the brake at once (left-foot / power braking) while
## keeping the current direction.
func _read_pedals(forward_speed: float, delta: float) -> void:
	if not controls_enabled:
		# Briefing hold: no drive torque and full brakes, while the suspension
		# keeps simulating so the car neither creeps nor drops.
		throttle_position = 0.0
		brake_position = 1.0
		_accelerator = 0.0
		return
	var forward: float
	var reverse: float
	if autopilot != null:
		forward = autopilot.throttle
		reverse = autopilot.brake
	else:
		forward = Input.get_action_strength("accelerate")
		reverse = Input.get_action_strength("brake")
		if wheel_connected and paddle_pedals:
			forward = maxf(forward, float(arduino.paddle_up))
			reverse = maxf(reverse, float(arduino.paddle_down))
		elif wheel_connected:
			forward = maxf(forward, arduino.throttle)
			reverse = maxf(reverse, arduino.brake)
	_accelerator = forward

	var forward_pressed: bool = forward > PEDAL_DEADZONE
	var brake_pressed: bool = reverse > PEDAL_DEADZONE
	var demand_throttle: float = 0.0
	var demand_brake: float = 0.0
	var requested_direction: int = 0
	if not _pedals_select_direction():
		demand_throttle = forward if forward_pressed else 0.0
		demand_brake = reverse if brake_pressed else 0.0
	elif forward_pressed and brake_pressed:
		# Both pedals: accelerate and brake together, keeping the current direction.
		demand_throttle = forward
		demand_brake = reverse
	elif forward_pressed:
		if forward_speed < -DIRECTION_CHANGE_SPEED:
			demand_brake = forward
		else:
			requested_direction = 1
			demand_throttle = forward
	elif brake_pressed:
		if forward_speed > DIRECTION_CHANGE_SPEED or (_direction > 0 and forward_speed < -DIRECTION_CHANGE_SPEED):
			# Moving (or rolling back in drive): plain braking. A press that
			# brings the car to a stop keeps holding it (waiting at a light).
			demand_brake = reverse
			_reverse_hold = 0.0
			_brake_from_motion = true
		elif _direction > 0:
			# Stopped in drive: the brake holds the car. A fresh press held for
			# REVERSE_ENGAGE_SECONDS selects reverse, like moving the selector to R.
			demand_brake = reverse
			if not _brake_from_motion:
				_reverse_hold += delta
			if _reverse_hold >= REVERSE_ENGAGE_SECONDS:
				requested_direction = -1
				demand_brake = 0.0
				demand_throttle = reverse
		else:
			requested_direction = -1
			demand_throttle = reverse
	if not brake_pressed:
		_reverse_hold = 0.0
		_brake_from_motion = false

	if requested_direction != 0 and requested_direction != _direction:
		# Do not engage the opposite gear at speed, even if the car is already
		# rolling in the requested direction (for example, on a slope).
		if absf(forward_speed) > DIRECTION_CHANGE_SPEED:
			demand_brake = demand_throttle
			demand_throttle = 0.0
		else:
			_engage_direction(requested_direction)

	# The throttle eases in; lifting off and the brakes act at once.
	if demand_throttle > throttle_position:
		throttle_position = minf(demand_throttle, throttle_position + THROTTLE_RESPONSE * delta)
	else:
		throttle_position = demand_throttle
	brake_position = demand_brake


## The steering wheel turns the road wheels at the fixed steering_ratio at any
## speed. The keyboard and scripted drivers get the speed-dependent reduction.
func _update_steering(forward_speed: float, delta: float) -> void:
	var limit: float = deg_to_rad(max_steering_angle_degrees)
	if wheel_connected and autopilot == null:
		var handwheel: float = arduino.steering_degrees() if controls_enabled else 0.0
		_set_steering_angle(clampf(deg_to_rad(handwheel) / steering_ratio, -limit, limit))
		return
	var input: float = 0.0
	if controls_enabled:
		if autopilot != null:
			input = clampf(autopilot.steer, -1.0, 1.0)
		else:
			input = Input.get_axis("steer_right", "steer_left")
	var curved_input: float = lerpf(input, input * absf(input), _steering_curve(forward_speed))
	var target: float = limit * _steering_scale(forward_speed) * curved_input
	_set_steering_angle(move_toward(steering_angle, target, STEERING_RESPONSE * delta))


func _steering_scale(speed: float) -> float:
	var fraction: float = absf(speed) / STEERING_REDUCTION_SPEED
	return 1.0 / (1.0 + (1.0 / HIGH_SPEED_STEERING_RATIO - 1.0) * pow(fraction, 1.6))


func _steering_curve(speed: float) -> float:
	return HIGH_SPEED_STEERING_CURVE * clampf(absf(speed) / STEERING_REDUCTION_SPEED, 0.0, 1.0)


## Inverse of the keyboard mapping, for scripted drivers that request a road-wheel angle.
func steering_input_for_angle(angle: float, speed: float) -> float:
	var limit: float = deg_to_rad(max_steering_angle_degrees) * _steering_scale(speed)
	if limit <= 0.0:
		return 0.0
	var normalized: float = clampf(angle / limit, -1.0, 1.0)
	var magnitude: float = absf(normalized)
	var curve: float = _steering_curve(speed)
	if magnitude == 0.0 or curve == 0.0:
		return normalized
	var linear: float = 1.0 - curve
	return signf(normalized) * (2.0 * magnitude) / (sqrt(linear * linear + 4.0 * curve * magnitude) + linear)


func _set_steering_angle(angle: float) -> void:
	steering_angle = angle
	for i in _wheels.size():
		if _wheels[i].is_steer:
			_wheels[i].rotation.y = _base_yaw[i] + angle


## Substeps: wheels, tyres and drivetrain advance at delta / substeps. The
## chassis velocity is integrated alongside them so every substep sees the
## effect of the previous tyre forces, and Jolt receives the mean force.
func _integrate(delta: float) -> void:
	var count: int = substeps
	var h: float = delta / float(count)
	var com: Vector3 = to_global(center_of_mass)
	var v: Vector3 = linear_velocity
	var w: Vector3 = angular_velocity
	var inverse_mass: float = 1.0 / mass
	var inverse_inertia: Basis = get_inverse_inertia_tensor()
	var gravity: Vector3 = get_gravity() * gravity_scale
	var force_sum := Vector3.ZERO
	var torque_sum := Vector3.ZERO
	var crank_sum: float = 0.0
	limiter_active_this_tick = false

	for i in count:
		var engine_torque: float = engine.torque(h, drivetrain.get_engine_speed(), throttle_position)
		limiter_active_this_tick = limiter_active_this_tick or engine.is_limiting()
		crank_sum += engine_torque

		var force: Vector3 = -0.5 * AIR_DENSITY * drag_area * v.length() * v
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
	crank_torque = crank_sum / float(count)


## Pairs the child wheels into axles by their position along the car (local Z).
func _find_axles() -> Array:
	var sorted: Array[Wheel] = []
	for child in get_children():
		if child is Wheel:
			sorted.append(child)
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
		# _wheels is in axle order: left then right.
		var left: Wheel = _wheels[2 * i]
		var right: Wheel = _wheels[2 * i + 1]
		var rate: float = front_anti_roll_stiffness if i == 0 else rear_anti_roll_stiffness
		var force: float = rate * (left.compression - right.compression)
		left.anti_roll_force = force
		right.anti_roll_force = -force


## Gearbox: engages the selected gear (the automatic selects it first, see
## _automatic_gear), ramps the oncoming clutch after each change and runs the
## lock-up clutch.
func _update_transmission(delta: float) -> void:
	var throttle: float = throttle_position
	# Remember recent load for upshifts; kickdown still responds immediately.
	_shift_load = maxf(throttle, _shift_load - delta / SHIFT_LOAD_RELEASE_TIME)
	_shift_timer = maxf(_shift_timer - delta, 0.0)
	_shift_cooldown_timer = maxf(_shift_cooldown_timer - delta, 0.0)
	if not engine.is_running():
		# A stopped engine drives no oil pump: every clutch is open, and the
		# gear comes back in like after a shift once the engine runs.
		_shift_timer = shift_duration
	var output_rpm: float = drivetrain.get_output_speed() * 60.0 / TAU
	var ratio: float = 0.0

	if _direction < 0:
		ratio = -reverse_gear_ratio
		transmission_gear = -1
	else:
		if not is_manual() and _shift_timer <= 0.0 and _shift_cooldown_timer <= 0.0:
			var index: int = _automatic_gear(output_rpm, throttle)
			if index != _gear_index:
				_gear_index = index
				_shift_timer = shift_duration
				_shift_cooldown_timer = maxf(SHIFT_COOLDOWN, shift_duration)
		ratio = forward_gear_ratios[_gear_index]
		transmission_gear = _gear_index + 1

	var engaged: float = 1.0 - _shift_timer / shift_duration
	drivetrain.set_gear(ratio, gear_clutch_capacity * engaged)

	var coupled: float = drivetrain.converter_speed_ratio
	var lock: bool = (
		_direction > 0
		and transmission_gear >= LOCKUP_MIN_GEAR
		and _shift_timer <= 0.0
		and coupled > 0.8 and coupled < 1.2
	)
	# The gearbox looks after the engine: it unlocks at full throttle (the
	# converter multiplies torque again) and before the wheels can drag the
	# engine below idle. A manual with stalling enabled leaves that to the driver.
	if not (is_manual() and engine_stall_enabled):
		lock = lock and throttle < 0.95
		if output_rpm * ratio < engine_idle_rpm + LOCKUP_RELEASE_MARGIN_RPM:
			# At once: hard braking leaves no time to ramp the clutch open.
			lock = false
			lockup_amount = 0.0
	lockup_amount = move_toward(lockup_amount, 1.0 if lock else 0.0, delta * 2.0)
	drivetrain.set_lockup(lockup_capacity * lockup_amount)


## Automatic gear selection: the gear for the turbine speed the output shaft
## would give, with shift points that rise with throttle (kickdown included).
func _automatic_gear(output_rpm: float, throttle: float) -> int:
	var up_rpm: float = lerpf(shift_up_rpm_light, shift_up_rpm, _shift_load)
	var down_rpm: float = lerpf(shift_down_rpm_light, shift_down_rpm, throttle)
	var index: int = _gear_index
	# Require headroom above the target gear's downshift point so a
	# wide ratio gap cannot immediately undo either shift.
	if (
		index < forward_gear_ratios.size() - 1
		and output_rpm * forward_gear_ratios[index] > up_rpm
		and output_rpm * forward_gear_ratios[index + 1] > maxf(down_rpm, engine_idle_rpm) + 200.0
	):
		return index + 1
	if (
		index > 0
		and output_rpm * forward_gear_ratios[index] < down_rpm
		and output_rpm * forward_gear_ratios[index - 1] < engine_redline_rpm * 0.95
	):
		return index - 1
	return index


## Anti-lock brakes: while a wheel slips past ABS_SLIP_RATIO under braking,
## its brake pressure drops at once to what the tyre can take and keeps
## falling over ABS_RELEASE_TIME, so the tyre can spin the wheel back up (a
## cut to exactly the tyre torque leaves a locked wheel locked); once it has,
## the pressure builds again over ABS_APPLY_TIME.
func _update_brake_torques(delta: float) -> void:
	var pedal: float = clampf(brake_position, 0.0, 1.0) * max_brake_torque
	abs_active = 0
	for i in _wheels.size():
		var wheel: Wheel = _wheels[i]
		var torque: float = pedal * _brake_share[i]
		if not abs_enabled or torque <= 0.0:
			_abs_pressure[i] = 1.0
		elif wheel.current_slip_ratio < -ABS_SLIP_RATIO:
			var held: float = absf(wheel.current_longitudinal_force) * wheel.radius / torque
			_abs_pressure[i] = maxf(minf(_abs_pressure[i] - delta / ABS_RELEASE_TIME, held), 0.0)
		else:
			_abs_pressure[i] = minf(_abs_pressure[i] + delta / ABS_APPLY_TIME, 1.0)
		if _abs_pressure[i] < 1.0:
			abs_active |= 1 << i
		brake_torques[i] = torque * _abs_pressure[i]


## Kingpin torque = aligning moment + lateral force * caster trail on each
## steered wheel, brought to the steering wheel through the fixed steering
## ratio and the assist. The speed-dependent keyboard steering is an input aid,
## not a change of ratio, so it does not weaken the torque at speed.
func _update_steering_feedback() -> void:
	var kingpin: float = 0.0
	for wheel in _wheels:
		if wheel.is_steer:
			kingpin += wheel.aligning_torque + CASTER_TRAIL * wheel.current_lateral_force
	# A positive (counter-clockwise from above) moment on the road wheels turns
	# the steering wheel anticlockwise, so clockwise torque is its negative.
	steering_feedback_torque = -kingpin / steering_ratio * (1.0 - power_steering_assist)
	if arduino != null:
		arduino.send_force(steering_feedback_torque)
