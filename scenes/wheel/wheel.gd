class_name Wheel
extends Node3D

## Raycast suspension wheel with a Magic Formula tire.
## The parent Car calls prepare() once per physics tick and substep() once per
## substep. Each substep advances the wheel spin, the hub (unsprung mass) and
## the tire deflection state, and returns the force on the chassis.
## The node origin is the top of the suspension travel (full bump).

@export_category("Wheel")
@export var flipped: bool = false
@export var is_steer: bool = false
@export var is_drive: bool = false
@export var radius: float = 0.3

@export_category("Suspension")
## Total wheel travel along the node's -Y axis, from full bump to full droop (m).
@export var length: float = 0.2
## Spring wheel rate in N/m.
@export var stiffness: float = 25000.0
## Spring force at full droop in N (spring preload).
@export var spring_preload: float = 1700.0
## Damper rate for compression (bump) and extension (rebound) below the knee, N*s/m.
@export var bump_damping: float = 1800.0
@export var rebound_damping: float = 3600.0
## Above this shaft speed (m/s) the damper blows off to a softer slope.
@export var damper_knee_speed: float = 0.13
@export var damper_high_speed_ratio: float = 0.4
## The rubber bump stop starts this far before full bump (m).
@export var bump_stop_gap: float = 0.03
## Bump stop rate at first contact; it rises linearly with compression (N/m).
@export var bump_stop_stiffness: float = 60000.0
## Height above the contact patch where tire forces enter the body (roll and
## pitch centre height of the suspension geometry), in m.
@export var roll_center_height: float = 0.08

@export_category("Hub and Tire Carcass")
## Mass that moves with the wheel: wheel, tire, brake, upright (kg).
@export var unsprung_mass: float = 40.0
## Radial (vertical) tire stiffness in N/m and damping in N*s/m.
@export var tire_vertical_stiffness: float = 200000.0
@export var tire_vertical_damping: float = 150.0

@export_category("Wheel Rotational Dynamics")
## Wheel/tire rotational inertia in kg*m^2.
@export var inertia: float = 1.2

@export_category("Tire - Magic Formula")
## Overall road/tire friction multiplier. 1.0 means nominal grip.
@export var friction: float = 1.0

## Initial slope of the pure longitudinal force curve at reference_load.
## Units: N per unit slip ratio.
@export var longitudinal_stiffness: float = 65000.0

## Initial slope of the pure lateral force curve at reference_load.
## Units: N/rad.
@export var lateral_stiffness: float = 75000.0

@export var reference_load: float = 3500.0
@export var longitudinal_peak_mu: float = 1.05
@export var lateral_peak_mu: float = 1.00

@export var longitudinal_shape_factor: float = 1.65
@export var lateral_shape_factor: float = 1.30
@export var longitudinal_curvature: float = -0.5
@export var lateral_curvature: float = -1.0

## Approximate load sensitivity: mu = mu_ref * (Fz/Fz_ref)^exponent.
@export var friction_load_sensitivity: float = -0.08

## Stiffness scaling with normal load. 1.0 makes cornering/longitudinal
## stiffness approximately proportional to Fz.
@export var stiffness_load_exponent: float = 1.0

@export_category("Tire - Combined Slip")
@export var combined_x_alpha_b: float = 4.0
@export var combined_x_alpha_c: float = 1.0
@export var combined_x_alpha_e: float = 0.0
@export var combined_y_kappa_b: float = 4.0
@export var combined_y_kappa_c: float = 1.0
@export var combined_y_kappa_e: float = 0.0

@export_category("Tire - Transient Slip")
## Relaxation lengths in metres: the rolling distance the tire needs to build
## up force after a slip change (first-order string model, Pacejka ch. 7).
@export var longitudinal_relaxation_length: float = 0.15
@export var lateral_relaxation_length: float = 0.40
## Below this speed (m/s) the carcass damping is blended in so the wheel does
## not ring on its tire spring at standstill.
@export var low_speed_damping_speed: float = 2.0
## Fraction of critical damping of the tire carcass at standstill.
@export var low_speed_damping_ratio: float = 1.0
@export var max_slip_ratio: float = 3.0
@export var max_slip_angle: float = 1.2

@onready var _body: RigidBody3D = get_parent() as RigidBody3D
@onready var _suspension_ray: RayCast3D = $SuspensionRay
@onready var _mesh: Node3D = $Mesh

var drive_torque: float = 0.0
var brake_torque: float = 0.0
## Anti-roll bar force set by the Car each substep; positive pushes the hub down.
var anti_roll_force: float = 0.0
## World-space contact point.
var contact_point: Vector3
## Torque about the chassis centre of mass from the last substep force.
var torque_about_com: Vector3
## Spring compression from full droop (m).
var compression: float = 0.0

## Telemetry for a debug HUD.
var current_normal_load: float = 0.0
var current_slip_ratio: float = 0.0
var current_slip_angle: float = 0.0
var current_longitudinal_force: float = 0.0
var current_lateral_force: float = 0.0

var _angular_speed: float = 0.0
# Tire deflection states in metres (longitudinal, lateral).
var _deflection_x: float = 0.0
var _deflection_y: float = 0.0

# Contact data sampled once per physics tick.
var _in_contact: bool = false
var _normal: Vector3 = Vector3.UP
var _axis: Vector3 = Vector3.UP
var _axis_dot_normal: float = 1.0
var _forward: Vector3 = Vector3.FORWARD
var _lateral: Vector3 = Vector3.RIGHT
# Distance from the mount to the road along the suspension axis.
var _ground_distance: float = 0.0
# Hub position below the mount along the axis, and the hub's absolute
# velocity along the axis (world frame).
var _hub_offset: float = 0.0
var _hub_velocity: float = 0.0
# Tick constants of the Magic Formula.
var _peak_x: float = 0.0
var _peak_y: float = 0.0
var _b_x: float = 0.0
var _b_y: float = 0.0
var _peak_slip_x: float = 0.1
var _peak_slip_y: float = 0.1


func _ready() -> void:
	assert(_body != null, "Wheel must be a child of a RigidBody3D (the vehicle body).")
	_suspension_ray.target_position = Vector3(0.0, -radius - length - 0.05, 0.0)
	_mesh.rotation.y = PI if flipped else 0.0
	_hub_offset = length


## Samples the road under the wheel. Call once per physics tick before substeps.
func prepare() -> void:
	_axis = global_basis.y.normalized()
	_in_contact = _suspension_ray.is_colliding()
	if not _in_contact:
		return
	var hit: Vector3 = _suspension_ray.get_collision_point()
	_normal = _suspension_ray.get_collision_normal().normalized()
	_axis_dot_normal = _axis.dot(_normal)
	if _axis_dot_normal < 0.2:
		_in_contact = false
		return
	# Distance along the suspension axis from the mount to the road plane.
	_ground_distance = (global_position - hit).dot(_normal) / _axis_dot_normal

	_forward = -global_basis.z
	_forward -= _normal * _forward.dot(_normal)
	_forward = _forward.normalized()
	_lateral = _forward.cross(_normal)


## Advances this wheel by h seconds against the chassis state (v, w about com)
## and returns the world-space force on the chassis; torque_about_com holds
## its moment.
func substep(h: float, v: Vector3, w: Vector3, com: Vector3, gravity: Vector3) -> Vector3:
	var safe_inertia: float = maxf(inertia, 0.001)
	var hub_mass: float = maxf(unsprung_mass, 0.1)
	var mount_arm: Vector3 = global_position - com
	var mount_velocity: Vector3 = v + w.cross(mount_arm)
	var mount_axial_speed: float = mount_velocity.dot(_axis)

	# Strut force: pushes the hub down and the body up.
	compression = length - _hub_offset
	var strut_force: float = (
		spring_preload + stiffness * compression
		+ _damper_force(_hub_velocity - mount_axial_speed)
		+ anti_roll_force
	)
	var stop_depth: float = compression - (length - bump_stop_gap)
	if stop_depth > 0.0:
		# Progressive rubber: the rate grows linearly with depth.
		strut_force += bump_stop_stiffness * stop_depth * (
			1.0 + stop_depth / maxf(bump_stop_gap, 0.001)
		)

	# Radial tire spring between the hub and the road plane.
	var hub_velocity: Vector3 = mount_velocity + _axis * (_hub_velocity - mount_axial_speed)
	var normal_load: float = 0.0
	if _in_contact:
		var hub_height: float = (_ground_distance - _hub_offset) * _axis_dot_normal
		var tire_deflection: float = radius - hub_height
		if tire_deflection > 0.0:
			normal_load = maxf(
				tire_vertical_stiffness * tire_deflection
				- tire_vertical_damping * hub_velocity.dot(_normal),
				0.0
			)

	# Hub motion along the axis, including the hub's weight. The body is
	# relieved of that weight below, so Car.mass stays the total vehicle mass
	# and the static tire loads add up to it.
	_hub_velocity += h * (
		normal_load * _axis_dot_normal - strut_force + hub_mass * gravity.dot(_axis)
	) / hub_mass
	_hub_offset += h * (mount_axial_speed - _hub_velocity)
	var body_force: Vector3 = _axis * strut_force - gravity * hub_mass
	if _hub_offset > length:
		# Full droop: the hub hangs from the body.
		_hub_offset = length
		_hub_velocity = mount_axial_speed
		body_force = Vector3.ZERO
	elif _hub_offset < 0.0:
		# Metal-to-metal at full bump.
		_hub_offset = 0.0
		_hub_velocity = mount_axial_speed

	torque_about_com = mount_arm.cross(body_force)
	if _in_contact:
		_ground_distance += h * mount_velocity.dot(_normal) / _axis_dot_normal
	contact_point = global_position - _axis * (_hub_offset + radius)

	if normal_load <= 0.0:
		_angular_speed = move_toward(
			_angular_speed + drive_torque * h / safe_inertia,
			0.0,
			maxf(brake_torque, 0.0) * h / safe_inertia
		)
		_deflection_x = 0.0
		_deflection_y = 0.0
		_set_idle_telemetry()
		return body_force

	var contact_velocity: Vector3 = v + w.cross(contact_point - com)
	var vx: float = contact_velocity.dot(_forward)
	var vy: float = contact_velocity.dot(_lateral)

	_update_tire_constants(normal_load)
	var tire_force: Vector2 = _step_tire(h, vx, vy, normal_load, safe_inertia)

	# The hub takes the axial part of the normal force; the rest reaches the
	# body through the suspension links at the roll/pitch centre height.
	var normal_force: Vector3 = _normal * normal_load
	var link_force: Vector3 = (
		normal_force - _axis * normal_force.dot(_axis)
		+ _forward * tire_force.x + _lateral * tire_force.y
	)
	torque_about_com += (contact_point + _axis * roll_center_height - com).cross(link_force)
	current_normal_load = normal_load
	return body_force + link_force


## Spring compression speed (m/s, positive = bump) to damper force (N).
func _damper_force(speed: float) -> float:
	var rate: float = bump_damping if speed > 0.0 else rebound_damping
	var magnitude: float = absf(speed)
	var knee: float = maxf(damper_knee_speed, 0.001)
	if magnitude <= knee:
		return rate * speed
	return signf(speed) * rate * (knee + (magnitude - knee) * damper_high_speed_ratio)


func _step_tire(h: float, vx: float, vy: float, normal_load: float, safe_inertia: float) -> Vector2:
	var speed: float = absf(vx)
	var sigma_x: float = maxf(longitudinal_relaxation_length, 0.01)
	var sigma_y: float = maxf(lateral_relaxation_length, 0.01)

	# Deflection (string) model: du/dt = slip velocity - |Vx| u / sigma.
	# Integrated implicitly, so it is stable at any speed.
	var old_x: float = _deflection_x
	var old_y: float = _deflection_y
	_deflection_x = (old_x + h * (_angular_speed * radius - vx)) / (1.0 + h * speed / sigma_x)
	_deflection_y = (old_y - h * vy) / (1.0 + h * speed / sigma_y)

	# Near standstill a deflection past the force peak would only store
	# spring-back that a real carcass cannot hold, so limit it to the peak.
	var blend: float = clampf(speed / maxf(low_speed_damping_speed, 0.01), 0.0, 1.0)
	var limit_x: float = sigma_x * lerpf(_peak_slip_x, max_slip_ratio, blend)
	var limit_y: float = sigma_y * lerpf(tan(_peak_slip_y), tan(max_slip_angle), blend)
	_deflection_x = clampf(_deflection_x, -limit_x, limit_x)
	_deflection_y = clampf(_deflection_y, -limit_y, limit_y)

	var kappa: float = _deflection_x / sigma_x
	var alpha: float = atan(_deflection_y / sigma_y)
	var force: Vector2 = _evaluate_tire_force(kappa, alpha)

	# Carcass damping at low speed (fades out above low_speed_damping_speed).
	if blend < 1.0:
		var load_ratio: float = maxf(normal_load / maxf(reference_load, 1.0), 0.01)
		var stiffness_scale: float = pow(load_ratio, stiffness_load_exponent)
		var carcass_x: float = longitudinal_stiffness * stiffness_scale / sigma_x
		var wheel_mass: float = safe_inertia / (radius * radius)
		var damping_x: float = 2.0 * low_speed_damping_ratio * sqrt(carcass_x * wheel_mass)
		# Keep the explicit damping term stable for the wheel mass.
		damping_x = minf(damping_x, wheel_mass / h)
		force.x += (1.0 - blend) * damping_x * (_deflection_x - old_x) / h
		var carcass_y: float = lateral_stiffness * stiffness_scale / sigma_y
		var corner_mass: float = normal_load / 9.81
		var damping_y: float = 2.0 * low_speed_damping_ratio * sqrt(carcass_y * corner_mass)
		damping_y = minf(damping_y, corner_mass / h)
		force.y += (1.0 - blend) * damping_y * (_deflection_y - old_y) / h
		force = _clamp_force_ellipse(force, _peak_x, _peak_y)

	# Wheel spin: drive torque, tire reaction, then brake friction, which can
	# stop the wheel but never reverse it.
	_angular_speed = move_toward(
		_angular_speed + (drive_torque - force.x * radius) * h / safe_inertia,
		0.0,
		maxf(brake_torque, 0.0) * h / safe_inertia
	)

	current_slip_ratio = kappa
	current_slip_angle = alpha
	current_longitudinal_force = force.x
	current_lateral_force = force.y
	return force


func _process(delta: float) -> void:
	_mesh.position = Vector3(0.0, -_hub_offset, 0.0)
	_mesh.rotate_x(-_angular_speed * delta)


func _set_idle_telemetry() -> void:
	current_normal_load = 0.0
	current_slip_ratio = 0.0
	current_slip_angle = 0.0
	current_longitudinal_force = 0.0
	current_lateral_force = 0.0


# Load-dependent Magic Formula coefficients for this substep.
func _update_tire_constants(normal_load: float) -> void:
	var load_ratio: float = maxf(normal_load / maxf(reference_load, 1.0), 0.01)
	var mu_scale: float = pow(load_ratio, friction_load_sensitivity)
	var stiffness_scale: float = pow(load_ratio, stiffness_load_exponent)
	_peak_x = maxf(longitudinal_peak_mu * friction * mu_scale * normal_load, 0.0)
	_peak_y = maxf(lateral_peak_mu * friction * mu_scale * normal_load, 0.0)
	var shape_x: float = maxf(longitudinal_shape_factor, 0.1)
	var shape_y: float = maxf(lateral_shape_factor, 0.1)
	_b_x = longitudinal_stiffness * stiffness_scale / maxf(shape_x * _peak_x, 0.001)
	_b_y = lateral_stiffness * stiffness_scale / maxf(shape_y * _peak_y, 0.001)
	_peak_slip_x = _magic_formula_peak(_b_x, shape_x, longitudinal_curvature, max_slip_ratio)
	_peak_slip_y = _magic_formula_peak(_b_y, shape_y, lateral_curvature, max_slip_angle)


func _evaluate_tire_force(kappa: float, alpha: float) -> Vector2:
	var pure_x: float = _magic_formula(
		kappa, _b_x, maxf(longitudinal_shape_factor, 0.1), _peak_x, longitudinal_curvature
	)
	var pure_y: float = _magic_formula(
		alpha, _b_y, maxf(lateral_shape_factor, 0.1), _peak_y, lateral_curvature
	)
	var gain_x: float = _combined_slip_gain(
		alpha, combined_x_alpha_b, combined_x_alpha_c, combined_x_alpha_e
	)
	var gain_y: float = _combined_slip_gain(
		kappa, combined_y_kappa_b, combined_y_kappa_c, combined_y_kappa_e
	)
	return _clamp_force_ellipse(Vector2(pure_x * gain_x, pure_y * gain_y), _peak_x, _peak_y)


func _magic_formula(x: float, b: float, c: float, d: float, e: float) -> float:
	if d <= 0.0 or b <= 0.0:
		return 0.0
	var bx: float = b * x
	return d * sin(c * atan(bx - e * (bx - atan(bx))))


## Slip at which the Magic Formula peaks: C*atan(Bx - E(Bx - atan Bx)) = pi/2.
func _magic_formula_peak(b: float, c: float, e: float, fallback: float) -> float:
	if c <= 1.0 or b <= 0.0:
		return fallback
	var target: float = tan(PI / (2.0 * c))
	var x: float = target
	for i in 4:
		var f: float = x - e * (x - atan(x)) - target
		var df: float = 1.0 - e + e / (1.0 + x * x)
		x -= f / df
	return clampf(x / b, 0.0, fallback)


func _combined_slip_gain(slip: float, b: float, c: float, e: float) -> float:
	if b <= 0.0:
		return 1.0
	var bx: float = b * slip
	return clampf(cos(c * atan(bx - e * (bx - atan(bx)))), 0.0, 1.0)


func _clamp_force_ellipse(force: Vector2, peak_x: float, peak_y: float) -> Vector2:
	var nx: float = force.x / peak_x if peak_x > 0.001 else 0.0
	var ny: float = force.y / peak_y if peak_y > 0.001 else 0.0
	var length_squared: float = nx * nx + ny * ny
	if length_squared > 1.0:
		return force / sqrt(length_squared)
	return force


func get_angular_speed() -> float:
	return _angular_speed
