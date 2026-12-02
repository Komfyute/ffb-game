class_name Wheel
extends Node3D

## Pacejka-style tire model for a raycast suspension wheel.
## Call get_suspension_force() and apply_tire_force() once per physics tick
## from the parent vehicle, using the same physics delta.

@export_category("Wheel and Suspension")
@export var flipped: bool = false
@export var is_steer: bool = false
@export var is_drive: bool = false
@export var radius: float = 0.3
@export var length: float = 0.3
@export var stiffness: float = 14000.0
@export var damping: float = 1500.0

@export_category("Wheel Rotational Dynamics")
## Wheel/tire rotational inertia in kg*m^2.
@export var inertia: float = 1.2

@export_category("Tire - Magic Formula")
## Overall road/tire friction multiplier. 1.0 means nominal grip.
@export var friction: float = 1.0

## Initial slope of the pure longitudinal force curve at reference_load.
## Units: N per unit slip ratio. This is NOT the old N/(m/s) coefficient.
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
## A small negative exponent models the usual reduction of mu with load.
@export var friction_load_sensitivity: float = -0.08

## Stiffness scaling with normal load. 1.0 makes cornering/longitudinal
## stiffness approximately proportional to Fz.
@export var stiffness_load_exponent: float = 1.0

## Magic Formula offsets. Normally zero unless fitted from tire data.
@export var longitudinal_horizontal_shift: float = 0.0
@export var longitudinal_vertical_shift: float = 0.0
@export var lateral_horizontal_shift: float = 0.0
@export var lateral_vertical_shift: float = 0.0

@export_category("Tire - Combined Slip")
## Cosine-shaped combined-slip weighting. These are practical tuning
## parameters, not a complete MF-Tyre 5.2/6.2 coefficient set.
@export var combined_x_alpha_b: float = 4.0
@export var combined_x_alpha_c: float = 1.0
@export var combined_x_alpha_e: float = 0.0
@export var combined_y_kappa_b: float = 4.0
@export var combined_y_kappa_c: float = 1.0
@export var combined_y_kappa_e: float = 0.0

@export_category("Low-Speed and Numerical Settings")
## Regularizes slip ratio/angle near zero speed (m/s).
@export var low_speed_reference: float = 0.5
@export var max_slip_ratio: float = 3.0
@export var max_slip_angle: float = 1.2

## Optional approximate self-aligning moment: Mz = -Fy * pneumatic_trail.
## Set to zero unless you have a trail value to calibrate against.
@export var pneumatic_trail: float = 0.0

@onready var _body: RigidBody3D = get_parent() as RigidBody3D
@onready var _suspension_ray: RayCast3D = $SuspensionRay
@onready var _mesh: Node3D = $Mesh

var drive_torque: float = 0.0
var brake_torque: float = 0.0
var contact_point: Vector3

## Read-only style telemetry, useful for a tire debug HUD.
var current_normal_load: float = 0.0
var current_slip_ratio: float = 0.0
var current_slip_angle: float = 0.0
var current_longitudinal_force: float = 0.0
var current_lateral_force: float = 0.0

var _last_length: float
var _angular_speed: float = 0.0


func _ready() -> void:
	assert(_body != null, "Wheel must be a child of a RigidBody3D (the vehicle body).")
	_suspension_ray.target_position = Vector3(0.0, -radius - length, 0.0)
	_mesh.rotation.y = PI if flipped else 0.0
	_last_length = radius + length


## Returns the suspension spring/damper force in Newtons.
## The vehicle script is responsible for applying this force to the chassis.
func get_suspension_force(dt: float) -> float:
	if dt <= 0.0:
		return 0.0

	if not _suspension_ray.is_colliding():
		contact_point = global_position + global_basis * _suspension_ray.target_position
		_last_length = radius + length
		_mesh.position = Vector3(0.0, -length, 0.0)
		return 0.0

	contact_point = _suspension_ray.get_collision_point()
	var suspension_axis: Vector3 = global_basis.y.normalized()
	var current_length: float = -(contact_point - global_position).dot(suspension_axis)
	var compression: float = radius + length - current_length
	var compression_speed: float = (current_length - _last_length) / dt

	_last_length = current_length
	_mesh.position = Vector3(0.0, -current_length + radius, 0.0)

	# Preserve rebound damping; the chassis-side suspension code can decide
	# how to handle negative net force if its suspension model allows it.
	return compression * stiffness - compression_speed * damping


## Applies tire forces to the parent RigidBody3D and integrates wheel spin.
## Must be called exactly once per physics tick, not from _process().
func apply_tire_force(dt: float, suspension_force: float) -> void:
	if not _suspension_ray.is_colliding() or _body == null:
		current_normal_load = 0.0
		current_slip_ratio = 0.0
		current_slip_angle = 0.0
		current_longitudinal_force = 0.0
		current_lateral_force = 0.0
		_angular_speed = _angular_speed_without_tire(dt)
		_update_wheel_mesh(dt)
		return

	contact_point = _suspension_ray.get_collision_point()
	var normal: Vector3 = _suspension_ray.get_collision_normal().normalized()
	if normal.length_squared() < 0.5:
		current_normal_load = 0.0
		current_longitudinal_force = 0.0
		current_lateral_force = 0.0
		_angular_speed = _angular_speed_without_tire(dt)
		_update_wheel_mesh(dt)
		return

	# Wheel forward projected onto the road plane.
	var forward: Vector3 = -global_basis.z
	forward -= normal * forward.dot(normal)
	if forward.length_squared() < 0.000001:
		current_normal_load = 0.0
		current_longitudinal_force = 0.0
		current_lateral_force = 0.0
		_angular_speed = _angular_speed_without_tire(dt)
		_update_wheel_mesh(dt)
		return
	forward = forward.normalized()

	# With Godot's usual -Z-forward, +Y-up convention this points to wheel-right.
	var lateral: Vector3 = forward.cross(normal).normalized()

	# Normal load is the suspension force resolved along the contact normal.
	var suspension_up: Vector3 = global_basis.y.normalized()
	var normal_projection: float = maxf(suspension_up.dot(normal), 0.0)
	var normal_load: float = maxf(suspension_force, 0.0) * normal_projection
	current_normal_load = normal_load

	# Use the actual center of mass for contact-point velocity and effective mass.
	var center_of_mass_world: Vector3 = _body.to_global(_body.center_of_mass)
	var arm_from_com: Vector3 = contact_point - center_of_mass_world
	var arm_from_body_origin: Vector3 = contact_point - _body.global_position
	var point_velocity: Vector3 = _body.linear_velocity + _body.angular_velocity.cross(arm_from_com)

	var forward_speed: float = point_velocity.dot(forward)
	var lateral_speed: float = point_velocity.dot(lateral)

	# Apply motor and brake torques first. The tire force is solved implicitly
	# against the resulting free wheel speed.
	var omega_without_tire: float = _angular_speed_without_tire(dt)
	var tread_speed: float = omega_without_tire * radius
	var slip_denominator: float = maxf(
		maxf(absf(forward_speed), absf(tread_speed)),
		maxf(low_speed_reference, 0.001)
	)
	current_slip_ratio = clampf(
		(tread_speed - forward_speed) / slip_denominator,
		-max_slip_ratio,
		max_slip_ratio
	)
	current_slip_angle = clampf(
		-atan2(lateral_speed, maxf(absf(forward_speed), maxf(low_speed_reference, 0.001))),
		-max_slip_angle,
		max_slip_angle
	)

	if normal_load <= 0.0 or friction <= 0.0:
		current_longitudinal_force = 0.0
		current_lateral_force = 0.0
		_angular_speed = omega_without_tire
		_update_wheel_mesh(dt)
		return

	# Effective inverse mass at the contact point. This includes chassis
	# translation and rotation, including the off-diagonal coupling terms.
	var k_xx: float = 0.0
	var k_yy: float = 0.0
	var k_xy: float = 0.0
	if not _body.freeze:
		var inverse_mass: float = 1.0 / maxf(_body.mass, 0.001)
		var inverse_inertia_tensor: Basis = _body.get_inverse_inertia_tensor()
		var arm_cross_forward: Vector3 = arm_from_com.cross(forward)
		var arm_cross_lateral: Vector3 = arm_from_com.cross(lateral)
		k_xx = inverse_mass + arm_cross_forward.dot(
			inverse_inertia_tensor * arm_cross_forward
		)
		k_yy = inverse_mass + arm_cross_lateral.dot(
			inverse_inertia_tensor * arm_cross_lateral
		)
		k_xy = arm_cross_forward.dot(
			inverse_inertia_tensor * arm_cross_lateral
		)

	# Solve F = MF(slip after applying F*dt), rather than evaluating the tire
	# force at the old state and allowing a stiff explicit-Euler feedback loop.
	var tire_force_local: Vector2 = _solve_implicit_tire_force(
		dt,
		forward_speed,
		lateral_speed,
		omega_without_tire,
		k_xx,
		k_xy,
		k_yy,
		normal_load
	)

	var tire_force_world: Vector3 = (
		forward * tire_force_local.x
		+ lateral * tire_force_local.y
	)

	# Godot expects an offset from the body's origin, not a world-space point.
	_body.apply_force(tire_force_world, arm_from_body_origin)

	# Reaction torque on the wheel uses exactly the longitudinal force applied
	# to the chassis (after combined-slip/friction-ellipse limiting).
	_angular_speed = omega_without_tire - (
		tire_force_local.x * radius * dt / maxf(inertia, 0.001)
	)

	current_longitudinal_force = tire_force_local.x
	current_lateral_force = tire_force_local.y

	if pneumatic_trail > 0.0:
		_body.apply_torque(normal * (-tire_force_local.y * pneumatic_trail))

	_update_wheel_mesh(dt)


func _angular_speed_without_tire(dt: float) -> float:
	var safe_inertia: float = maxf(inertia, 0.001)
	var omega: float = _angular_speed + drive_torque * dt / safe_inertia
	var brake_delta: float = maxf(brake_torque, 0.0) * dt / safe_inertia
	# A brake torque can bring the wheel to rest, but cannot numerically reverse it.
	return move_toward(omega, 0.0, brake_delta)


func _update_wheel_mesh(dt: float) -> void:
	_mesh.rotate_x(-_angular_speed * dt)


func _solve_implicit_tire_force(
	dt: float,
	forward_speed: float,
	lateral_speed: float,
	omega_without_tire: float,
	k_xx: float,
	k_xy: float,
	k_yy: float,
	normal_load: float
) -> Vector2:
	var safe_reference_load: float = maxf(reference_load, 1.0)
	var load_ratio: float = maxf(normal_load / safe_reference_load, 0.01)
	var load_mu_scale: float = pow(load_ratio, friction_load_sensitivity)
	var peak_x: float = maxf(longitudinal_peak_mu * friction * load_mu_scale * normal_load, 0.0)
	var peak_y: float = maxf(lateral_peak_mu * friction * load_mu_scale * normal_load, 0.0)

	if peak_x <= 0.001 and peak_y <= 0.001:
		return Vector2.ZERO

	var safe_speed: float = maxf(low_speed_reference, 0.001)
	var initial_tread_speed: float = omega_without_tire * radius
	var initial_denominator: float = maxf(
		maxf(absf(forward_speed), absf(initial_tread_speed)),
		safe_speed
	)
	var initial_kappa: float = clampf(
		(initial_tread_speed - forward_speed) / initial_denominator,
		-max_slip_ratio,
		max_slip_ratio
	)
	var initial_alpha: float = clampf(
		-atan2(lateral_speed, maxf(absf(forward_speed), safe_speed)),
		-max_slip_angle,
		max_slip_angle
	)

	var force_guess: Vector2 = _evaluate_tire_force(
		initial_kappa, initial_alpha, peak_x, peak_y, load_ratio
	)
	var max_peak: float = maxf(peak_x, peak_y)
	var tolerance: float = max_peak * 0.0005

	# A small 2D Newton solve handles longitudinal/lateral coupling. Numerical
	# derivatives keep the code independent of a particular MF coefficient set.
	for _iteration in range(12):
		var residual: Vector2 = _force_residual(
			force_guess, dt, forward_speed, lateral_speed, omega_without_tire,
			k_xx, k_xy, k_yy, peak_x, peak_y, load_ratio
		)
		var residual_squared: float = residual.length_squared()
		if residual_squared <= tolerance * tolerance:
			break

		var step_x: float = maxf(0.05, peak_x * 0.0001)
		var step_y: float = maxf(0.05, peak_y * 0.0001)
		var residual_x: Vector2 = _force_residual(
			force_guess + Vector2(step_x, 0.0), dt,
			forward_speed, lateral_speed, omega_without_tire,
			k_xx, k_xy, k_yy, peak_x, peak_y, load_ratio
		)
		var residual_y: Vector2 = _force_residual(
			force_guess + Vector2(0.0, step_y), dt,
			forward_speed, lateral_speed, omega_without_tire,
			k_xx, k_xy, k_yy, peak_x, peak_y, load_ratio
		)

		var j00: float = (residual_x.x - residual.x) / step_x
		var j10: float = (residual_x.y - residual.y) / step_x
		var j01: float = (residual_y.x - residual.x) / step_y
		var j11: float = (residual_y.y - residual.y) / step_y
		var determinant: float = j00 * j11 - j01 * j10

		if absf(determinant) < 0.0000001:
			var fallback_slips: Vector2 = _predict_slips(
				force_guess, dt, forward_speed, lateral_speed, omega_without_tire,
				k_xx, k_xy, k_yy
			)
			var fallback_target: Vector2 = _evaluate_tire_force(
				fallback_slips.x, fallback_slips.y, peak_x, peak_y, load_ratio
			)
			force_guess = _clamp_force_ellipse(
				force_guess.lerp(fallback_target, 0.25), peak_x, peak_y
			)
			continue

		# Newton step: delta = -J^-1 * residual.
		var delta: Vector2 = Vector2(
			(-residual.x * j11 + j01 * residual.y) / determinant,
			(j10 * residual.x - j00 * residual.y) / determinant
		)
		delta = delta.limit_length(max_peak * 0.5)

		var accepted: bool = false
		var line_scale: float = 1.0
		for _line_search in range(7):
			var candidate: Vector2 = _clamp_force_ellipse(
				force_guess + delta * line_scale, peak_x, peak_y
			)
			var candidate_residual: Vector2 = _force_residual(
				candidate, dt, forward_speed, lateral_speed, omega_without_tire,
				k_xx, k_xy, k_yy, peak_x, peak_y, load_ratio
			)
			if candidate_residual.length_squared() < residual_squared:
				force_guess = candidate
				accepted = true
				break
			line_scale *= 0.5

		if not accepted:
			var fallback_slips_2: Vector2 = _predict_slips(
				force_guess, dt, forward_speed, lateral_speed, omega_without_tire,
				k_xx, k_xy, k_yy
			)
			var fallback_target_2: Vector2 = _evaluate_tire_force(
				fallback_slips_2.x, fallback_slips_2.y, peak_x, peak_y, load_ratio
			)
			force_guess = _clamp_force_ellipse(
				force_guess.lerp(fallback_target_2, 0.2), peak_x, peak_y
			)

	return _clamp_force_ellipse(force_guess, peak_x, peak_y)


func _force_residual(
	candidate_force: Vector2,
	dt: float,
	forward_speed: float,
	lateral_speed: float,
	omega_without_tire: float,
	k_xx: float,
	k_xy: float,
	k_yy: float,
	peak_x: float,
	peak_y: float,
	load_ratio: float
) -> Vector2:
	var predicted_slips: Vector2 = _predict_slips(
		candidate_force, dt, forward_speed, lateral_speed, omega_without_tire,
		k_xx, k_xy, k_yy
	)
	var tire_force: Vector2 = _evaluate_tire_force(
		predicted_slips.x, predicted_slips.y, peak_x, peak_y, load_ratio
	)
	return candidate_force - tire_force


## Returns Vector2(slip_ratio, slip_angle) after applying the candidate tire force.
func _predict_slips(
	candidate_force: Vector2,
	dt: float,
	forward_speed: float,
	lateral_speed: float,
	omega_without_tire: float,
	k_xx: float,
	k_xy: float,
	k_yy: float
) -> Vector2:
	var safe_inertia: float = maxf(inertia, 0.001)
	var predicted_omega: float = omega_without_tire - (
		candidate_force.x * radius * dt / safe_inertia
	)
	var predicted_forward_speed: float = forward_speed + dt * (
		k_xx * candidate_force.x + k_xy * candidate_force.y
	)
	var predicted_lateral_speed: float = lateral_speed + dt * (
		k_xy * candidate_force.x + k_yy * candidate_force.y
	)

	var tread_speed: float = predicted_omega * radius
	var denominator: float = maxf(
		maxf(absf(predicted_forward_speed), absf(tread_speed)),
		maxf(low_speed_reference, 0.001)
	)
	var kappa: float = clampf(
		(tread_speed - predicted_forward_speed) / denominator,
		-max_slip_ratio,
		max_slip_ratio
	)
	var alpha: float = clampf(
		-atan2(
			predicted_lateral_speed,
			maxf(absf(predicted_forward_speed), maxf(low_speed_reference, 0.001))
		),
		-max_slip_angle,
		max_slip_angle
	)
	return Vector2(kappa, alpha)


func _evaluate_tire_force(
	kappa: float,
	alpha: float,
	peak_x: float,
	peak_y: float,
	load_ratio: float
) -> Vector2:
	if peak_x <= 0.001 and peak_y <= 0.001:
		return Vector2.ZERO

	var load_stiffness_scale: float = pow(
		maxf(load_ratio, 0.01), stiffness_load_exponent
	)
	var shape_x: float = maxf(longitudinal_shape_factor, 0.1)
	var shape_y: float = maxf(lateral_shape_factor, 0.1)

	var b_x: float = 0.0
	if peak_x > 0.001:
		b_x = longitudinal_stiffness * load_stiffness_scale / maxf(shape_x * peak_x, 0.001)
	var b_y: float = 0.0
	if peak_y > 0.001:
		b_y = lateral_stiffness * load_stiffness_scale / maxf(shape_y * peak_y, 0.001)

	var pure_longitudinal: float = _magic_formula(
		kappa, b_x, shape_x, peak_x, longitudinal_curvature,
		longitudinal_horizontal_shift, longitudinal_vertical_shift
	)
	var pure_lateral: float = _magic_formula(
		alpha, b_y, shape_y, peak_y, lateral_curvature,
		lateral_horizontal_shift, lateral_vertical_shift
	)

	# Combined-slip weighting reduces longitudinal force while cornering and
	# lateral force while driving/braking. Final ellipse projection guarantees
	# that the resultant force cannot exceed the configured friction envelope.
	var gain_x: float = _combined_slip_gain(
		alpha, combined_x_alpha_b, combined_x_alpha_c, combined_x_alpha_e
	)
	var gain_y: float = _combined_slip_gain(
		kappa, combined_y_kappa_b, combined_y_kappa_c, combined_y_kappa_e
	)

	var combined_force := Vector2(pure_longitudinal * gain_x, pure_lateral * gain_y)
	return _clamp_force_ellipse(combined_force, peak_x, peak_y)


func _magic_formula(
	x: float,
	b: float,
	c: float,
	d: float,
	e: float,
	horizontal_shift: float,
	vertical_shift: float
) -> float:
	if d <= 0.0 or b <= 0.0:
		return 0.0

	var bx: float = b * (x + horizontal_shift)
	var inner: float = bx - e * (bx - atan(bx))
	return d * sin(c * atan(inner)) + vertical_shift


func _combined_slip_gain(slip: float, b: float, c: float, e: float) -> float:
	if b <= 0.0:
		return 1.0
	var bx: float = b * slip
	var inner: float = bx - e * (bx - atan(bx))
	return clampf(cos(c * atan(inner)), 0.0, 1.0)


func _clamp_force_ellipse(force: Vector2, peak_x: float, peak_y: float) -> Vector2:
	var clamped_force := force
	var normalized_x: float = 0.0
	var normalized_y: float = 0.0

	if peak_x > 0.001:
		normalized_x = clamped_force.x / peak_x
	else:
		clamped_force.x = 0.0

	if peak_y > 0.001:
		normalized_y = clamped_force.y / peak_y
	else:
		clamped_force.y = 0.0

	var ellipse_length_squared: float = (
		normalized_x * normalized_x + normalized_y * normalized_y
	)
	if ellipse_length_squared > 1.0:
		clamped_force /= sqrt(ellipse_length_squared)

	return clamped_force


func get_angular_speed() -> float:
	return _angular_speed
