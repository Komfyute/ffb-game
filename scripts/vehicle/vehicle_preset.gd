class_name VehiclePreset
extends Resource
## A vehicle described the way a spec sheet and a chassis engineer would:
## masses, weight split, centre-of-gravity height, ride frequencies, damping
## ratios, roll gradient, tyre size, engine torque curve, gearing, brake
## capacity, turning circle. apply_to() turns those into the simulation
## parameters of the Car and its Wheels (spring and damper rates, preloads that
## keep the ride height, anti-roll bars, brake torque, inertia, lock angle, ...),
## so a new car is a new set of spec values rather than hand-tuned constants.
##
## The geometry (wheelbase, track, mounts) comes from the car scene; the
## presets share the one body model. `car_overrides` and `wheel_overrides` set
## raw properties after the derivation, for anything the spec does not cover.

enum Drive { FWD, RWD, AWD }

const DEFAULT_CAR_SCENE := "res://scenes/car/car.tscn"
const G := 9.81

@export var id: String = ""
@export var display_name: String = ""
@export_multiline var description: String = ""
## Menu order (lowest first).
@export var order: int = 0
## Car scene to instantiate; empty = the default car.
@export var car_scene: PackedScene
@export var drive_layout: Drive = Drive.FWD

@export_group("Body")
@export var curb_mass_kg: float = 1350.0
## Driver and fuel on top of the curb mass.
@export var payload_kg: float = 75.0
## Share of the weight on the front axle with the payload aboard.
@export_range(0.3, 0.7, 0.005) var front_weight_share: float = 0.6
## Centre of gravity above the ground (m).
@export var cg_height_m: float = 0.55
## Radii of gyration (m) for yaw, pitch and roll: inertia = mass * k^2.
@export var yaw_gyration_m: float = 1.20
@export var pitch_gyration_m: float = 1.15
@export var roll_gyration_m: float = 0.55
@export var drag_coefficient: float = 0.29
@export var frontal_area_m2: float = 2.2

@export_group("Suspension")
## Body bounce frequencies on the springs and tyres (Hz). Comfort cars sit near
## 1.1-1.4 Hz, sports cars 1.5-2.0 Hz; the rear is usually a little higher.
@export var front_ride_hz: float = 1.25
@export var rear_ride_hz: float = 1.40
## Damping as a fraction of critical, for compression and extension.
@export var bump_damping_ratio: float = 0.25
@export var rebound_damping_ratio: float = 0.40
## Body roll per g of cornering (degrees). Sedans ~4-6, sports cars ~2-3.
@export var roll_gradient_deg_per_g: float = 4.5
## Share of the roll stiffness on the front axle (more = more understeer).
@export_range(0.3, 0.8, 0.01) var front_roll_share: float = 0.60
## Suspension travel above the static ride position, to full bump (m).
@export var bump_travel_m: float = 0.085
## Spring force left at full droop, as a share of the static corner load.
@export_range(0.0, 0.8, 0.01) var droop_preload_share: float = 0.3
@export var front_roll_center_m: float = 0.07
@export var rear_roll_center_m: float = 0.11
@export var front_unsprung_kg: float = 40.0
@export var rear_unsprung_kg: float = 36.0

@export_group("Tyres")
## Tyre size, e.g. 205/55 R16.
@export var tyre_width_mm: float = 205.0
@export var tyre_aspect: float = 55.0
@export var rim_inch: float = 16.0
## Compound grip on dry asphalt: ~0.9 all-season, ~1.0 summer, ~1.05+ UHP.
@export var tyre_grip: float = 0.9
## Cornering and braking stiffness relative to the reference 205/60 R15
## (wider, lower-profile tyres are stiffer).
@export var tyre_stiffness_scale: float = 1.0
@export var tyre_vertical_stiffness: float = 220000.0
## Wheel and tyre spin inertia (kg*m^2).
@export var wheel_inertia: float = 0.95

@export_group("Engine")
@export var displacement_l: float = 2.0
@export var idle_rpm: float = 700.0
@export var redline_rpm: float = 6500.0
## Wide-open-throttle torque at the flywheel: (rpm, N*m) points.
@export var torque_curve: PackedVector2Array = PackedVector2Array()
@export var engine_inertia: float = 0.18
@export var throttle_diameter_mm: float = 60.0

@export_group("Transmission")
@export var gear_ratios: PackedFloat32Array = PackedFloat32Array([4.2, 2.6, 1.8, 1.4, 1.0, 0.77])
@export var final_drive: float = 3.6
@export var reverse_ratio: float = 3.4
@export var shift_up_rpm: float = 6000.0
@export var shift_up_rpm_light: float = 2000.0
@export var shift_down_rpm: float = 2500.0
@export var shift_down_rpm_light: float = 1100.0
@export var shift_duration_s: float = 0.45
@export var converter_stall_rpm: float = 2300.0
@export var converter_torque_ratio: float = 1.95

@export_group("Drivetrain")
@export var front_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
@export var rear_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
@export var center_differential: Drivetrain.DiffType = Drivetrain.DiffType.OPEN
## Torque share to the front axle through the centre differential (AWD).
@export_range(0.0, 1.0, 0.01) var center_front_split: float = 0.5
@export var center_viscous: float = 0.0
## Limited-slip: locking torque = preload + ratio * input torque (N*m).
@export var lsd_preload: float = 0.0
@export var lsd_power_ratio: float = 0.0
@export var lsd_coast_ratio: float = 0.0

@export_group("Brakes and Steering")
## Traction control fitted and on by default (levels may switch it off).
@export var traction_control: bool = true
## Deceleration the brakes can produce at full pedal on ideal grip (g); above
## the tyre grip, so a hard stop reaches the ABS.
@export var brake_capacity_g: float = 1.35
@export_range(0.4, 0.85, 0.01) var brake_front_bias: float = 0.68
## Steering wheel turns / road wheel angle.
@export var steering_ratio: float = 15.0
## Kerb-to-kerb turning circle (m).
@export var turning_circle_m: float = 10.8
@export_range(0.0, 0.95, 0.01) var power_steering_assist: float = 0.85

@export_group("Raw overrides")
## Set after the derivation: property name -> value.
@export var car_overrides: Dictionary[String, Variant] = {}
@export var wheel_overrides: Dictionary[String, Variant] = {}


## Spawns the car scene with this preset applied; the caller adds it to the tree.
func instantiate_car() -> Car:
	var scene: PackedScene = car_scene if car_scene != null else load(DEFAULT_CAR_SCENE)
	var car := scene.instantiate() as Car
	if car == null:
		push_error("VehiclePreset %s: car scene root is not a Car" % id)
		return null
	apply_to(car)
	return car


func total_mass() -> float:
	return curb_mass_kg + payload_kg


## Unloaded tyre radius (m) from the size code.
func tyre_radius() -> float:
	return rim_inch * 0.0254 * 0.5 + tyre_width_mm * tyre_aspect * 1e-5


## Peak torque (N*m at rpm) and peak power (kW at rpm) of the torque curve.
func peak_torque() -> Vector2:
	var best := Vector2.ZERO
	for p in torque_curve:
		if p.y > best.y:
			best = Vector2(p.y, p.x)
	return best


func peak_power() -> Vector2:
	var best := Vector2.ZERO
	for p in torque_curve:
		var kw: float = p.y * p.x * TAU / 60.0 / 1000.0
		if kw > best.x:
			best = Vector2(kw, p.x)
	return best


## Applies the spec to a car that is not in the scene tree yet.
func apply_to(car: Car) -> void:
	if car == null:
		return
	if car.is_inside_tree():
		push_warning("VehiclePreset %s applied to a car already in the tree" % id)
	var wheels: Array[Wheel] = []
	for child in car.get_children():
		if child is Wheel:
			wheels.append(child)
	if wheels.size() != 4:
		push_error("VehiclePreset %s: expected 4 wheels, found %d" % [id, wheels.size()])
		return
	var front: Array[Wheel] = wheels.filter(func(w: Wheel) -> bool: return w.is_steer)
	var rear: Array[Wheel] = wheels.filter(func(w: Wheel) -> bool: return not w.is_steer)
	var front_z: float = front[0].position.z
	var rear_z: float = rear[0].position.z
	var wheelbase: float = absf(rear_z - front_z)
	var front_track: float = absf(front[0].position.x - front[1].position.x)
	var rear_track: float = absf(rear[0].position.x - rear[1].position.x)
	var mass: float = total_mass()
	var radius: float = tyre_radius()

	# Body: mass, centre of gravity, inertia, drag. Car.mass is the total mass
	# (the wheels take their hub weight off the body themselves).
	car.mass = mass
	car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var ground_y: float = _static_ground_y(front[0], radius)
	car.center_of_mass = Vector3(0.0, ground_y + cg_height_m, front_z + (1.0 - front_weight_share) * wheelbase * signf(rear_z - front_z))
	# Godot axes: x = pitch, y = yaw, z = roll for a car facing -Z.
	car.inertia = Vector3(
		mass * pitch_gyration_m * pitch_gyration_m,
		mass * yaw_gyration_m * yaw_gyration_m,
		mass * roll_gyration_m * roll_gyration_m,
	)
	car.drag_area = drag_coefficient * frontal_area_m2

	# Suspension per axle.
	var spring_rates: Array[float] = []
	for axle in 2:
		var axle_wheels: Array[Wheel] = front if axle == 0 else rear
		var share: float = front_weight_share if axle == 0 else 1.0 - front_weight_share
		var unsprung: float = front_unsprung_kg if axle == 0 else rear_unsprung_kg
		var ride_hz: float = front_ride_hz if axle == 0 else rear_ride_hz
		var corner_sprung: float = mass * share * 0.5 - unsprung
		# Ride rate (spring and tyre in series) from the bounce frequency.
		var ride_rate: float = pow(TAU * ride_hz, 2.0) * corner_sprung
		var spring_rate: float = ride_rate * tyre_vertical_stiffness / maxf(tyre_vertical_stiffness - ride_rate, 1.0)
		spring_rates.append(spring_rate)
		var critical: float = 2.0 * sqrt(spring_rate * corner_sprung)
		var corner_force: float = corner_sprung * G
		var droop_force: float = corner_force * droop_preload_share
		# Droop travel so the static force sits bump_travel_m below full bump.
		var droop: float = (corner_force - droop_force) / spring_rate
		for wheel in axle_wheels:
			wheel.stiffness = spring_rate
			wheel.spring_preload = droop_force
			wheel.length = droop + bump_travel_m
			wheel.bump_stop_gap = minf(0.04, bump_travel_m * 0.5)
			wheel.bump_damping = bump_damping_ratio * critical
			wheel.rebound_damping = rebound_damping_ratio * critical
			wheel.unsprung_mass = unsprung
			wheel.roll_center_height = front_roll_center_m if axle == 0 else rear_roll_center_m
			wheel.radius = radius
			wheel.inertia = wheel_inertia
			wheel.friction = tyre_grip
			wheel.tire_vertical_stiffness = tyre_vertical_stiffness
			wheel.p_kx1 *= tyre_stiffness_scale
			wheel.p_ky1 *= tyre_stiffness_scale
			wheel.lateral_carcass_stiffness *= tyre_stiffness_scale
			wheel.longitudinal_carcass_stiffness *= tyre_stiffness_scale
			match drive_layout:
				Drive.FWD:
					wheel.is_drive = axle == 0
				Drive.RWD:
					wheel.is_drive = axle == 1
				Drive.AWD:
					wheel.is_drive = true

	# Anti-roll bars make up the roll stiffness the springs do not give.
	var sprung_mass: float = mass - 2.0 * (front_unsprung_kg + rear_unsprung_kg)
	var roll_center: float = lerpf(rear_roll_center_m, front_roll_center_m, front_weight_share)
	# The gradient is body roll relative to the road: the suspension and the
	# tyres in series, and the body's own weight swinging out as it rolls
	# (phi / ay = m h / (K - m g h)) both make it larger than K alone suggests.
	var arm: float = maxf(cg_height_m - roll_center, 0.05)
	var gradient: float = deg_to_rad(roll_gradient_deg_per_g) / G
	# The simulation carries the whole mass (hubs included) on the body when
	# cornering, so the whole mass loads the suspension in roll.
	var overall: float = mass * arm / gradient + sprung_mass * G * arm
	var tracks: Array[float] = [front_track, rear_track]
	var tyre_roll: float = tyre_vertical_stiffness * 0.5 * (front_track * front_track + rear_track * rear_track)
	var total_roll_stiffness: float = 1.0 / maxf(1.0 / overall - 1.0 / tyre_roll, 1e-7)
	var bars: Array[float] = []
	for axle in 2:
		var target: float = total_roll_stiffness * (front_roll_share if axle == 0 else 1.0 - front_roll_share)
		var from_springs: float = spring_rates[axle] * tracks[axle] * tracks[axle] * 0.5
		bars.append(maxf(target - from_springs, 0.0) / (tracks[axle] * tracks[axle]))
	car.front_anti_roll_stiffness = bars[0]
	car.rear_anti_roll_stiffness = bars[1]

	# Engine.
	car.engine_displacement_liters = displacement_l
	car.engine_idle_rpm = idle_rpm
	car.engine_redline_rpm = redline_rpm
	car.engine_inertia = engine_inertia
	car.throttle_diameter_mm = throttle_diameter_mm
	car.intake_manifold_volume_liters = displacement_l * 1.2
	if torque_curve.size() >= 2:
		car.engine_torque_curve = _build_curve()
	var peak: float = peak_torque().x

	# Transmission and torque converter.
	car.forward_gear_ratios = gear_ratios
	car.final_drive_ratio = final_drive
	car.reverse_gear_ratio = reverse_ratio
	car.shift_up_rpm = shift_up_rpm
	car.shift_up_rpm_light = shift_up_rpm_light
	car.shift_down_rpm = shift_down_rpm
	car.shift_down_rpm_light = shift_down_rpm_light
	car.shift_duration = shift_duration_s
	car.converter_stall_rpm = converter_stall_rpm
	car.converter_stall_torque_ratio = converter_torque_ratio
	if peak > 0.0:
		# Clutches sized with margin over the multiplied converter torque.
		car.gear_clutch_capacity = peak * converter_torque_ratio * 1.2
		car.lockup_capacity = peak * 1.4

	# Drivetrain.
	car.front_differential = front_differential
	car.rear_differential = rear_differential
	car.center_differential = center_differential
	car.center_front_split = center_front_split
	car.center_viscous_coefficient = center_viscous
	car.lsd_preload_torque = lsd_preload
	car.lsd_power_ratio = lsd_power_ratio
	car.lsd_coast_ratio = lsd_coast_ratio

	# Brakes: torque for brake_capacity_g at the tyre radius.
	car.max_brake_torque = brake_capacity_g * mass * G * radius
	car.brake_front_bias = brake_front_bias
	car.tcs_enabled = traction_control

	# Steering: lock angle from the turning circle (outer front wheel on the
	# kerb circle; the car steers both wheels by the same angle).
	var outer: float = turning_circle_m * 0.5
	var rear_axle_radius: float = sqrt(maxf(outer * outer - wheelbase * wheelbase, 1.0)) - front_track * 0.5
	car.max_steering_angle_degrees = rad_to_deg(atan(wheelbase / rear_axle_radius))
	car.steering_ratio = steering_ratio
	car.power_steering_assist = power_steering_assist

	_set_all(car, car_overrides)
	for wheel in wheels:
		_set_all(wheel, wheel_overrides)


## One line for menus.
func spec_text() -> String:
	var layout: String = ["FWD", "RWD", "AWD"][drive_layout]
	var power: Vector2 = peak_power()
	var torque: Vector2 = peak_torque()
	return "%s · %s kg · %.1f L %d PS / %d N·m · %d단 AT" % [
		layout, _thousands(roundi(total_mass())), displacement_l,
		roundi(power.x * 1.35962), roundi(torque.x), gear_ratios.size(),
	]


## Height of the road below the car origin at the static ride position.
func _static_ground_y(wheel: Wheel, radius: float) -> float:
	# The wheel origin is full bump; at rest the hub is bump_travel_m below it,
	# and the tyre is squashed by the corner load.
	var corner_load: float = total_mass() * front_weight_share * 0.5 * G
	return wheel.position.y - bump_travel_m - (radius - corner_load / tyre_vertical_stiffness)


func _build_curve() -> Curve:
	var curve := Curve.new()
	var top: float = 0.0
	for p in torque_curve:
		top = maxf(top, p.y)
	curve.max_value = top * 1.1
	curve.min_value = 0.0
	# Below the first point the torque falls toward zero at 0 rpm.
	var first: Vector2 = torque_curve[0]
	curve.add_point(Vector2(0.0, first.y * 0.6), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	for p in torque_curve:
		curve.add_point(Vector2(clampf(p.x / redline_rpm, 0.0, 1.0), p.y), 0.0, 0.0, Curve.TANGENT_LINEAR, Curve.TANGENT_LINEAR)
	return curve


func _set_all(target: Object, values: Dictionary) -> void:
	for key in values:
		if not (StringName(key) in target):
			push_warning("VehiclePreset %s: %s has no property '%s'" % [id, target.get_class(), key])
			continue
		target.set(key, values[key])


static func _thousands(value: int) -> String:
	var text := str(value)
	return text if text.length() <= 3 else text.substr(0, text.length() - 3) + "," + text.right(3)
