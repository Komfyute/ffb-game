class_name VehicleTelemetry
extends RefCounted
## Derived vehicle state, sampled once per physics tick: body slip, per-axle
## slip and grip use, and the handling flags a driving lesson reacts to. It only
## reads the car and wheels, so it never changes the physics.

const WHEELBASE := 2.578           # m (front z -1.33, rear z +1.248)
const MIN_SPEED := 3.0             # m/s; below this, handling flags are not judged
const WHEELSPIN_SLIP := 0.25       # driven-wheel slip ratio for wheelspin
const LOCKUP_SLIP := -0.15         # slip ratio for a locked wheel under braking
const SLIDE_ANGLE := 0.18          # rad (~10 deg) tyre slip angle = sliding
const SLIDE_BETA := 0.105          # rad (~6 deg) body slip = sliding
const SPIN_YAW := 1.0              # rad/s
const SPIN_BETA := 0.52            # rad (~30 deg)
const AXLE_SLIP_MIN := 0.09        # rad (~5 deg) before under/oversteer is judged
const AXLE_DOMINANCE := 1.3        # slip ratio between axles to call it
const GRIP_SATURATED := 0.95       # friction utilisation that counts as saturating

## Signed speeds along the car nose / to its right (m/s).
var forward_speed: float = 0.0
var lateral_speed: float = 0.0
var speed: float = 0.0
## Yaw rate about the car's up axis (rad/s).
var yaw_rate: float = 0.0
## Body slip angle (rad): velocity direction versus the nose.
var body_slip: float = 0.0
## Road-wheel steering angle (rad, positive = left).
var steer_angle: float = 0.0
## Yaw rate the steering asks for at this speed (bicycle model, rad/s).
var neutral_yaw: float = 0.0
## Mean absolute slip angle / friction utilisation of the front and rear tyres.
var front_slip: float = 0.0
var rear_slip: float = 0.0
var front_use: float = 0.0
var rear_use: float = 0.0

# Handling flags a lesson can react to.
var wheelspin: bool = false
var lockup: bool = false
var sliding: bool = false
var spun_out: bool = false
var understeer: bool = false
var oversteer: bool = false


## Samples the car and its wheels. Call once per physics tick, after the wheels
## have been prepared for the tick.
func update(car: Car, _delta: float) -> void:
	var basis: Basis = car.global_basis
	var velocity: Vector3 = car.linear_velocity
	var forward: float = velocity.dot(-basis.z)
	var lateral: float = velocity.dot(basis.x)
	forward_speed = forward
	lateral_speed = lateral
	speed = sqrt(forward * forward + lateral * lateral)
	yaw_rate = car.angular_velocity.dot(basis.y)
	body_slip = body_slip_angle(forward, lateral)
	steer_angle = car.steering_angle
	neutral_yaw = neutral_yaw_rate(forward, steer_angle, WHEELBASE)
	_scan_wheels(car)
	_judge()


func _scan_wheels(car: Car) -> void:
	var front_slip_sum: float = 0.0
	var rear_slip_sum: float = 0.0
	var front_use_sum: float = 0.0
	var rear_use_sum: float = 0.0
	var front_count: int = 0
	var rear_count: int = 0
	wheelspin = false
	lockup = false
	for wheel in car.get_wheels():
		if not wheel.is_in_contact() or wheel.current_normal_load <= 1.0:
			continue
		var slip: float = absf(wheel.current_slip_angle)
		var peak: Vector2 = wheel.get_peak_forces()
		var use: float = utilization(
			wheel.current_longitudinal_force, wheel.current_lateral_force, peak.x, peak.y
		)
		if wheel.is_steer:
			front_slip_sum += slip
			front_use_sum += use
			front_count += 1
		else:
			rear_slip_sum += slip
			rear_use_sum += use
			rear_count += 1
		if wheel.is_drive and wheel.current_slip_ratio > WHEELSPIN_SLIP:
			wheelspin = true
		if car.brake_position > 0.05 and wheel.current_slip_ratio < LOCKUP_SLIP:
			lockup = true
	front_slip = front_slip_sum / maxf(front_count, 1)
	rear_slip = rear_slip_sum / maxf(rear_count, 1)
	front_use = front_use_sum / maxf(front_count, 1)
	rear_use = rear_use_sum / maxf(rear_count, 1)


func _judge() -> void:
	var moving: bool = speed >= MIN_SPEED
	sliding = moving and (absf(body_slip) > SLIDE_BETA or maxf(front_slip, rear_slip) > SLIDE_ANGLE)
	spun_out = moving and absf(yaw_rate) > SPIN_YAW and absf(body_slip) > SPIN_BETA
	var steering: bool = moving and absf(steer_angle) > 0.05
	understeer = (
		steering
		and front_slip > AXLE_SLIP_MIN
		and front_slip > rear_slip * AXLE_DOMINANCE
		and front_use > GRIP_SATURATED
	)
	oversteer = (
		steering
		and rear_slip > AXLE_SLIP_MIN
		and rear_slip > front_slip * AXLE_DOMINANCE
		and rear_use > GRIP_SATURATED
	)


## Short Korean label for the HUD, most severe first.
func state_label() -> String:
	if spun_out:
		return "스핀"
	if sliding:
		return "슬라이드"
	if wheelspin:
		return "휠스핀"
	if lockup:
		return "바퀴 잠김"
	if oversteer:
		return "오버스티어"
	if understeer:
		return "언더스티어"
	return "정상"


static func body_slip_angle(forward: float, lateral: float) -> float:
	if absf(forward) < 0.5:
		return 0.0
	return atan2(lateral, absf(forward))


static func neutral_yaw_rate(forward: float, steer: float, wheelbase: float) -> float:
	if absf(forward) < 0.5 or wheelbase <= 0.001:
		return 0.0
	return forward * tan(steer) / wheelbase


static func utilization(fx: float, fy: float, dx: float, dy: float) -> float:
	var nx: float = fx / dx if dx > 0.001 else 0.0
	var ny: float = fy / dy if dy > 0.001 else 0.0
	return sqrt(nx * nx + ny * ny)