class_name Wheel
extends Node3D

## Raycast suspension wheel with a Magic Formula tire.
## The parent Car calls prepare() once per physics tick and substep() once per
## substep. Each substep advances the wheel spin, the hub (unsprung mass) and
## the tire deflection state, and returns the force on the chassis.
## The node origin is the top of the suspension travel (full bump).

## Rolling speed (m/s) around which the pneumatic trail changes sides between
## forward and reverse; well above it the trail has its full length.
const TRAIL_REVERSAL_SPEED := 0.3
## Lowest grip used to scale the trail curve, so a frictionless patch stays finite.
const MIN_TRAIL_FRICTION := 0.05

@export_category("Wheel")
@export var flipped: bool = false
@export var is_steer: bool = false
@export var is_drive: bool = false
@export var radius: float = 0.315

@export_category("Suspension")
## Total wheel travel along the node's -Y axis, from full bump to full droop (m).
@export var length: float = 0.21
## Spring wheel rate in N/m.
@export var stiffness: float = 27000.0
## Spring force at full droop in N (spring preload).
@export var spring_preload: float = 2250.0
## Damper rate for compression (bump) and extension (rebound) below the knee, N*s/m.
@export var bump_damping: float = 1700.0
@export var rebound_damping: float = 3200.0
## Above this shaft speed (m/s) the damper blows off to a softer slope.
@export var damper_knee_speed: float = 0.15
@export var damper_high_speed_ratio: float = 0.35
## The rubber bump stop starts this far before full bump (m).
@export var bump_stop_gap: float = 0.04
## Bump stop rate at first contact; it rises linearly with compression (N/m).
@export var bump_stop_stiffness: float = 50000.0
## Height above the contact patch where tire forces enter the body (roll and
## pitch centre height of the suspension geometry), in m.
@export var roll_center_height: float = 0.07

@export_category("Hub and Tire Carcass")
## Mass that moves with the wheel: wheel, tire, brake, upright (kg).
@export var unsprung_mass: float = 38.0
## Radial (vertical) tire stiffness in N/m and damping in N*s/m.
@export var tire_vertical_stiffness: float = 220000.0
@export var tire_vertical_damping: float = 160.0

@export_category("Wheel Rotational Dynamics")
## Wheel/tire rotational inertia in kg*m^2.
@export var inertia: float = 0.95

@export_category("Tire - Magic Formula 5.2")
## Pacejka Magic Formula 5.2 coefficients. Defaults are the 205/60R15 91V
## tyre at 2.2 bar from Pacejka, "Tire and Vehicle Dynamics" (2006), with
## ply-steer and conicity shifts left out so left and right tyres match.
## Lateral signs are flipped from ISO so a positive slip angle gives a
## positive force along the wheel's right-hand axis.
## Tyre compound grip (lambda_mu) on dry asphalt: 1.0 racing slick, about 0.9
## dry all-season. The road under the tyre multiplies it each tick
## (SurfaceResolver: wet, snow, ice, zones), see `surface`.
@export var friction: float = 0.9
## Nominal load Fz0 of the coefficient set (N).
@export var nominal_load: float = 4000.0
@export_group("Longitudinal")
@export var p_cx1: float = 1.685
@export var p_dx1: float = 1.210
@export var p_dx2: float = -0.037
@export var p_ex1: float = 0.344
@export var p_ex2: float = 0.095
@export var p_ex3: float = -0.020
@export var p_ex4: float = 0.0
@export var p_kx1: float = 21.51
@export var p_kx2: float = -0.163
@export var p_kx3: float = 0.245
@export_group("Lateral")
@export var p_cy1: float = 1.193
@export var p_dy1: float = 0.990
@export var p_dy2: float = -0.145
@export var p_ey1: float = -1.003
@export var p_ey2: float = -0.537
@export var p_ey3: float = -0.083
@export var p_ky1: float = 14.95
@export var p_ky2: float = 2.130
@export_group("Combined Slip")
@export var r_bx1: float = 12.35
@export var r_bx2: float = -10.77
@export var r_cx1: float = 1.092
@export var r_ex1: float = 1.644
@export var r_ex2: float = -0.0064359
@export var r_by1: float = 6.461
@export var r_by2: float = 4.196
@export var r_by3: float = -0.015
@export var r_cy1: float = 1.081
@export_group("Aligning Moment")
@export var q_bz1: float = 8.964
@export var q_bz2: float = -1.106
@export var q_bz3: float = -0.842
@export var q_cz1: float = 1.180
@export var q_dz1: float = 0.100
@export var q_dz2: float = -0.001
@export var q_ez1: float = -1.609
@export var q_ez2: float = -0.359
@export var q_ez4: float = 0.174
@export_group("Rolling Resistance and Radius")
## Rolling resistance coefficient (MF q_sy1) and its speed term (q_sy3 at V0).
@export var q_sy1: float = 0.011
@export var q_sy3: float = 0.0
@export var reference_speed: float = 16.67
## Effective rolling radius parameters (MF 6.1 sample.tir values).
@export var b_reff: float = 8.386
@export var d_reff: float = 0.25826
@export var f_reff: float = 0.07394
@export_group("")

@export_category("Tire - Transient Slip")
## Tread carcass stiffness in N/m. The relaxation length is slip stiffness
## divided by carcass stiffness, so it changes with load like a real tyre.
@export var longitudinal_carcass_stiffness: float = 400000.0
@export var lateral_carcass_stiffness: float = 160000.0
## Below this speed (m/s) carcass damping is blended in so the wheel does not
## ring on its tyre spring at standstill.
@export var low_speed_damping_speed: float = 2.0
## Fraction of critical damping of the tyre carcass at standstill.
@export var low_speed_damping_ratio: float = 1.0
@export var max_slip_ratio: float = 3.0
@export var max_slip_angle: float = 1.2

@onready var _suspension_ray: RayCast3D = $SuspensionRay
@onready var _mesh: Node3D = $Mesh

## Spin speed in rad/s. The Drivetrain adds drive, brake and differential
## torques; the wheel itself adds the tyre reaction and rolling resistance.
var angular_speed: float = 0.0
## Anti-roll bar force set by the Car each substep; positive pushes the hub down.
var anti_roll_force: float = 0.0
## World-space contact point.
var contact_point: Vector3
## Torque about the chassis centre of mass from the last substep force.
var torque_about_com: Vector3
## Spring compression from full droop (m).
var compression: float = 0.0
## Tyre self-aligning moment about the contact normal (N*m), for force feedback.
var aligning_torque: float = 0.0
## Road under the tyre, refreshed every tick in prepare(). The tyre uses
## friction * surface.friction and q_sy1 * surface.rolling.
var surface := SurfaceSample.new()

## Telemetry for a debug HUD.
var current_normal_load: float = 0.0
var current_slip_ratio: float = 0.0
var current_slip_angle: float = 0.0
var current_longitudinal_force: float = 0.0
var current_lateral_force: float = 0.0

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
var _mount: Vector3 = Vector3.ZERO
var _body: RigidBody3D
var _hub_velocity: float = 0.0
# Load-dependent Magic Formula values for the current substep.
var _d_x: float = 0.0
var _b_x: float = 0.0
var _e_x: float = 0.0
var _k_x: float = 0.0
var _d_y: float = 0.0
var _b_y: float = 0.0
var _e_y: float = 0.0
var _k_y: float = 0.0
var _e_xa: float = 0.0
var _b_t: float = 0.0
var _d_t: float = 0.0
var _e_t: float = 0.0
var _sigma_x: float = 0.2
var _sigma_y: float = 0.3

func _ready() -> void:
	assert(get_parent() is RigidBody3D, "Wheel must be a child of a RigidBody3D (the vehicle body).")
	_suspension_ray.target_position = Vector3(0.0, -radius - length - 0.05, 0.0)
	_mesh.rotation.y = PI if flipped else 0.0
	# The mesh spins in _process; the car body around it is interpolated.
	_mesh.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_hub_offset = length
	_body = get_parent() as RigidBody3D


## Samples the road under the wheel. Call once per physics tick before substeps.
func prepare() -> void:
	_mount = global_position # the chassis does not move between substeps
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
	_ground_distance = (_mount - hit).dot(_normal) / _axis_dot_normal

	_forward = -global_basis.z
	_forward -= _normal * _forward.dot(_normal)
	_forward = _forward.normalized()
	_lateral = _forward.cross(_normal)

	var ground_speed: float = _body.linear_velocity.length() if _body != null else 0.0
	SurfaceResolver.resolve(_suspension_ray.get_collider(), hit, ground_speed, surface)


## Advances this wheel by h seconds against the chassis state (v, w about com)
## and returns the world-space force on the chassis; torque_about_com holds
## its moment.
func substep(h: float, v: Vector3, w: Vector3, com: Vector3, gravity: Vector3) -> Vector3:
	var safe_inertia: float = maxf(inertia, 0.001)
	var hub_mass: float = maxf(unsprung_mass, 0.1)
	var mount_arm: Vector3 = _mount - com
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
	var tire_deflection: float = 0.0
	if _in_contact:
		tire_deflection = radius - (_ground_distance - _hub_offset) * _axis_dot_normal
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

	if normal_load <= 0.0:
		contact_point = _mount - _axis * (_hub_offset + radius)
		aligning_torque = 0.0
		_deflection_x = 0.0
		_deflection_y = 0.0
		_set_idle_telemetry()
		return body_force

	contact_point = _mount - _axis * _ground_distance
	var contact_velocity: Vector3 = v + w.cross(contact_point - com)
	var vx: float = contact_velocity.dot(_forward)
	var vy: float = contact_velocity.dot(_lateral)

	_update_tire_constants(normal_load)
	var tire_force: Vector2 = _step_tire(h, vx, vy, normal_load, tire_deflection, safe_inertia)

	# The hub takes the axial part of the normal force; the rest reaches the
	# body through the suspension links at the roll/pitch centre height.
	var normal_force: Vector3 = _normal * normal_load
	var link_force: Vector3 = (
		normal_force - _axis * normal_force.dot(_axis)
		+ _forward * tire_force.x + _lateral * tire_force.y
	)
	torque_about_com += (contact_point + _axis * roll_center_height - com).cross(link_force)
	# Self-aligning moment about the contact normal (pneumatic trail).
	torque_about_com += _normal * aligning_torque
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


func _step_tire(
	h: float, vx: float, vy: float, normal_load: float, tire_deflection: float, safe_inertia: float
) -> Vector2:
	var speed: float = absf(vx)
	var fz0: float = maxf(nominal_load, 1.0)
	var cz: float = maxf(tire_vertical_stiffness, 1.0)
	var rho: float = maxf(tire_deflection, 0.0) * cz / fz0
	# Effective rolling radius (MF): the belt barely shortens under load, so it
	# stays between the free and the loaded radius.
	var rolling_radius: float = radius - fz0 / cz * (d_reff * atan(b_reff * rho) + f_reff * rho)
	# A drooped wheel meeting a step can read more deflection than the tyre
	# has; keep the rolling radius positive.
	var loaded_radius: float = maxf(radius - maxf(tire_deflection, 0.0), 0.5 * radius)

	# Deflection (string) model, Pacejka ch. 7: du/dt = slip velocity - |Vx| u / sigma.
	# Integrated implicitly, so it is stable at any speed and holds the car at rest.
	var old_x: float = _deflection_x
	var old_y: float = _deflection_y
	_deflection_x = (old_x + h * (angular_speed * rolling_radius - vx)) / (1.0 + h * speed / _sigma_x)
	_deflection_y = (old_y - h * vy) / (1.0 + h * speed / _sigma_y)

	# Near standstill a deflection past the force peak would store spring-back
	# that a real carcass cannot hold, so the limit falls to the peak slip there.
	var blend: float = clampf(speed / maxf(low_speed_damping_speed, 0.01), 0.0, 1.0)
	var limit_x: float = max_slip_ratio
	var limit_y: float = tan(max_slip_angle)
	if blend < 1.0:
		limit_x = lerpf(_magic_formula_peak(_b_x, p_cx1, _e_x, limit_x), limit_x, blend)
		limit_y = lerpf(_magic_formula_peak(_b_y, p_cy1, _e_y, limit_y), limit_y, blend)
	_deflection_x = clampf(_deflection_x, -limit_x * _sigma_x, limit_x * _sigma_x)
	_deflection_y = clampf(_deflection_y, -limit_y * _sigma_y, limit_y * _sigma_y)

	var kappa: float = _deflection_x / _sigma_x
	var tan_alpha: float = _deflection_y / _sigma_y
	var force: Vector2 = _evaluate_tire_force(kappa, tan_alpha)

	if blend < 1.0:
		# Carcass damping at low speed, fading out above low_speed_damping_speed.
		# Each term is capped so the explicit step stays stable.
		var wheel_mass: float = safe_inertia / (loaded_radius * loaded_radius)
		var damping_x: float = minf(
			2.0 * low_speed_damping_ratio * sqrt(longitudinal_carcass_stiffness * wheel_mass),
			wheel_mass / h
		)
		var corner_mass: float = normal_load / 9.81
		var damping_y: float = minf(
			2.0 * low_speed_damping_ratio * sqrt(lateral_carcass_stiffness * corner_mass),
			corner_mass / h
		)
		force.x += (1.0 - blend) * damping_x * (_deflection_x - old_x) / h
		force.y += (1.0 - blend) * damping_y * (_deflection_y - old_y) / h
		force = _clamp_force_ellipse(force, _d_x, _d_y)

	# Wheel spin: tyre reaction, then rolling resistance, which can stop the
	# wheel but never reverse it.
	var rolling_torque: float = normal_load * radius * surface.rolling * (
		q_sy1 + q_sy3 * speed / maxf(reference_speed, 0.1)
	)
	angular_speed = move_toward(
		angular_speed - force.x * loaded_radius * h / safe_inertia,
		0.0,
		rolling_torque * h / safe_inertia
	)

	# The pneumatic trail lies behind the contact centre in the direction of
	# travel (MF cos'alpha = Vcx / Vc): it changes sides when the car reverses
	# and is zero at rest, where the contact pressure is symmetric.
	var travel: float = vx / sqrt(vx * vx + TRAIL_REVERSAL_SPEED * TRAIL_REVERSAL_SPEED)
	aligning_torque = travel * _aligning_trail(kappa, tan_alpha) * force.y
	current_slip_ratio = kappa
	current_slip_angle = atan(tan_alpha)
	current_longitudinal_force = force.x
	current_lateral_force = force.y
	return force


func _process(delta: float) -> void:
	_mesh.position = Vector3(0.0, -_hub_offset, 0.0)
	_mesh.rotate_x(-angular_speed * delta)


func _set_idle_telemetry() -> void:
	current_normal_load = 0.0
	current_slip_ratio = 0.0
	current_slip_angle = 0.0
	current_longitudinal_force = 0.0
	current_lateral_force = 0.0


# Magic Formula 5.2 coefficients that depend only on the normal load.
func _update_tire_constants(normal_load: float) -> void:
	var fz0: float = maxf(nominal_load, 1.0)
	var dfz: float = (normal_load - fz0) / fz0
	var mu: float = friction * surface.friction
	_d_x = maxf((p_dx1 + p_dx2 * dfz) * mu * normal_load, 0.0)
	_k_x = maxf(normal_load * (p_kx1 + p_kx2 * dfz) * exp(p_kx3 * dfz), 1.0)
	_b_x = _k_x / maxf(p_cx1 * _d_x, 0.001)
	_e_x = minf(p_ex1 + p_ex2 * dfz + p_ex3 * dfz * dfz, 1.0)
	_d_y = maxf((p_dy1 + p_dy2 * dfz) * mu * normal_load, 0.0)
	# Cornering stiffness saturates with load.
	_k_y = maxf(p_ky1 * fz0 * sin(2.0 * atan(normal_load / (p_ky2 * fz0))), 1.0)
	_b_y = _k_y / maxf(p_cy1 * _d_y, 0.001)
	_e_y = p_ey1 + p_ey2 * dfz
	_e_xa = minf(r_ex1 + r_ex2 * dfz, 1.0)
	# MF 5.2 scales Bt by lambda_Ky / lambda_mu_y: on a slippery road the tyre
	# slides at a smaller slip angle, so the trail (and the steering weight)
	# falls away sooner, like the force curve does through B = K / (C * D).
	_b_t = (q_bz1 + q_bz2 * dfz + q_bz3 * dfz * dfz) / maxf(mu, MIN_TRAIL_FRICTION)
	_d_t = normal_load * (q_dz1 + q_dz2 * dfz) * radius / fz0
	_e_t = q_ez1 + q_ez2 * dfz
	# Relaxation length = slip stiffness / carcass stiffness.
	_sigma_x = maxf(_k_x / maxf(longitudinal_carcass_stiffness, 1.0), 0.02)
	_sigma_y = maxf(_k_y / maxf(lateral_carcass_stiffness, 1.0), 0.02)


## Combined-slip tyre force (Fx, Fy) for slip ratio kappa and tan(slip angle).
func _evaluate_tire_force(kappa: float, tan_alpha: float) -> Vector2:
	var e_x: float = minf(_e_x * (1.0 - p_ex4 * signf(kappa)), 1.0)
	var pure_x: float = _magic_formula(kappa, _b_x, p_cx1, _d_x, e_x)
	# The ISO slip angle has the opposite sign of ours, hence the + on p_ey3.
	var e_y: float = minf(_e_y * (1.0 + p_ey3 * signf(tan_alpha)), 1.0)
	var pure_y: float = _magic_formula(tan_alpha, _b_y, p_cy1, _d_y, e_y)

	# MF 5.2 combined-slip weighting functions.
	var b_xa: float = r_bx1 * cos(atan(r_bx2 * kappa))
	var g_xa: float = cos(r_cx1 * _mf_inner(b_xa * tan_alpha, _e_xa))
	var b_yk: float = r_by1 * cos(atan(r_by2 * (tan_alpha + r_by3)))
	var g_yk: float = cos(r_cy1 * atan(b_yk * kappa))
	return Vector2(pure_x * maxf(g_xa, 0.0), pure_y * maxf(g_yk, 0.0))


## Pneumatic trail (m) for combined slip, MF 5.2 with the equivalent slip angle.
func _aligning_trail(kappa: float, tan_alpha: float) -> float:
	var k_ratio: float = _k_x / _k_y
	var alpha_eq: float = signf(tan_alpha) * sqrt(
		tan_alpha * tan_alpha + k_ratio * k_ratio * kappa * kappa
	)
	var c_t: float = q_cz1
	var e_t: float = minf(_e_t * (1.0 - q_ez4 * 2.0 / PI * atan(_b_t * c_t * alpha_eq)), 1.0)
	return _d_t * cos(c_t * _mf_inner(_b_t * alpha_eq, e_t)) / sqrt(1.0 + tan_alpha * tan_alpha)


func _magic_formula(x: float, b: float, c: float, d: float, e: float) -> float:
	if d <= 0.0 or b <= 0.0:
		return 0.0
	return d * sin(c * _mf_inner(b * x, e))


func _mf_inner(bx: float, e: float) -> float:
	return atan(bx - e * (bx - atan(bx)))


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


func _clamp_force_ellipse(force: Vector2, peak_x: float, peak_y: float) -> Vector2:
	var nx: float = force.x / peak_x if peak_x > 0.001 else 0.0
	var ny: float = force.y / peak_y if peak_y > 0.001 else 0.0
	var length_squared: float = nx * nx + ny * ny
	if length_squared > 1.0:
		return force / sqrt(length_squared)
	return force


## Peak longitudinal and lateral tyre force at the current load (N), the
## size of the friction ellipse.
func get_peak_forces() -> Vector2:
	return Vector2(_d_x, _d_y)


## True while the tyre touches the road.
func is_in_contact() -> bool:
	return _in_contact


## Tyre grip on the current road: compound friction times the surface multiplier.
func effective_friction() -> float:
	return friction * surface.friction
