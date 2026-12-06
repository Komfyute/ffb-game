class_name RouteAutopilot
extends Node
## Drives a car along a route like a careful driver: pure-pursuit steering
## toward a point ahead on the route (at a planned lateral offset), and a speed
## controller that keeps under the planned speed, slows for curves using the
## grip it expects, brakes to stop at a planned point, keeps a time gap behind a
## lead car and stops for hazards in its path. It only sets the car's controls.
## The headless tests use it to prove levels and maps can be driven; it also
## suits demos and AI traffic.

var car: Car
var path: Path3D
## Lateral offset (m right of centre) when no lateral plan is given.
var lateral: float = 1.75
## Lateral keyframes (s, lateral), linearly interpolated.
var lateral_plan := PackedVector2Array()
## Speed (km/h) when no speed plan is given.
var target_kmh: float = 50.0
## Speed keyframes (s, km/h): the target from each s onward (steps, not ramps).
var speed_plan := PackedVector2Array()
## Grip the speed planner assumes (1 = dry). Lower it for wet or snowy runs.
var expected_mu: float = 0.85
## Planned deceleration (m/s^2) for stops and hazards.
var braking_decel: float = 5.0
## Stop with the nose at this route distance; negative = never.
var stop_at_s: float = -1.0
## Returns the distance (m) to the nearest hazard ahead in the car's path, INF if none.
var hazard_distance: Callable
## Throttle ceiling: a careful driver does not floor it on a slippery road.
var max_throttle: float = 1.0
## Car to follow, and the time gap (s) to keep behind it.
var follow_target: TrafficCar
var follow_gap_s: float = 2.0

var tracker: RouteTracker
var controls := CarControls.new()
var _integral: float = 0.0
var _braking: bool = false
## The speed (m/s) the driver allowed itself on the last update (telemetry).
var allowed_speed: float = 0.0
var _allowed_smooth: float = INF

## Speed error (m/s over the allowed speed) that starts braking, the error at
## which the brake is released, and how far under the allowed speed the car
## coasts before the throttle comes back.
const BRAKE_START_ERROR := 0.8
const BRAKE_RELEASE_ERROR := 0.2
const THROTTLE_RESUME_ERROR := 0.4
## The brake asks for the deceleration that removes the excess speed in
## BRAKE_HORIZON seconds; full pedal gives about FULL_BRAKE_DECEL (m/s^2).
const BRAKE_HORIZON := 1.2
const FULL_BRAKE_DECEL := 8.0
## Pedal speeds (full travel per second): squeeze the brake on, ease it off,
## lift the throttle. An emergency stamps on the brake.
const BRAKE_APPLY_RATE := 2.0
const BRAKE_RELEASE_RATE := 2.5
const EMERGENCY_BRAKE_RATE := 10.0
const THROTTLE_LIFT_RATE := 3.0
## How fast (m/s per second) the allowed speed may rise again after a dip.
const ALLOWED_RISE_RATE := 3.0

const NOSE := 2.2


func _ready() -> void:
	if car != null:
		car.autopilot = controls
	tracker = RouteTracker.new(path)
	if car != null and tracker.is_valid():
		tracker.begin(car.global_position)


func _physics_process(delta: float) -> void:
	step(delta)


## One control update (public so tests can drive it from their own loop).
func step(delta: float) -> void:
	if car == null or tracker == null or not tracker.is_valid():
		return
	tracker.update(car.global_position)
	var s: float = tracker.s
	var speed: float = car.get_forward_speed()

	# Steering: pure pursuit toward the planned line ahead.
	var lookahead: float = clampf(speed * 0.8, 5.0, 28.0)
	var target: Vector3 = tracker.transform_at(s + lookahead, lateral_at(s + lookahead)).origin
	var local: Vector3 = car.global_transform.affine_inverse() * target
	var distance2: float = maxf(local.x * local.x + local.z * local.z, 1.0)
	var curvature: float = -2.0 * local.x / distance2
	controls.steer = car.steering_input_for_angle(atan(curvature * 2.578), speed)

	# Speed: the slowest of the plan, the curves ahead, a planned stop, hazards
	# and the gap to a lead car.
	var allowed: float = speed_at(s) / 3.6
	for probe in [8.0, 20.0, 35.0, 55.0, 80.0]:
		var k: float = _route_curvature(s + probe)
		if k > 0.0005:
			var corner: float = sqrt(expected_mu * 9.81 * 0.7 / k)
			allowed = minf(allowed, sqrt(corner * corner + 2.0 * braking_decel * expected_mu * probe))
		var ahead_limit: float = speed_at(s + probe) / 3.6
		allowed = minf(allowed, sqrt(ahead_limit * ahead_limit + 2.0 * braking_decel * 0.6 * probe))
	if stop_at_s >= 0.0:
		var room: float = stop_at_s - (s + NOSE)
		allowed = minf(allowed, sqrt(maxf(room, 0.0) * 2.0 * braking_decel * 0.8))
		if room < 0.6:
			allowed = 0.0
	var emergency := false
	if hazard_distance.is_valid():
		var gap: float = hazard_distance.call()
		if gap < INF:
			allowed = minf(allowed, sqrt(maxf(gap - 4.0, 0.0) * 2.0 * 5.0))
			# Needs more than a firm stop: emergency brake.
			if gap < 6.0 or speed * speed / (2.0 * maxf(gap - 3.0, 0.5)) > 4.5:
				allowed = 0.0
				emergency = true
	if follow_target != null and is_instance_valid(follow_target):
		var lead_gap: float = follow_target.s - s - 4.4
		var desired: float = follow_gap_s * maxf(speed, 3.0) + 6.0
		var follow_speed: float = follow_target.speed + 0.35 * (lead_gap - desired)
		allowed = minf(allowed, maxf(follow_speed, 0.0))
		if lead_gap < 5.0:
			allowed = 0.0

	# A lower limit applies at once; a higher one is taken up gradually, so a
	# limit that flickers (a car ahead drifting across the lane line, the
	# corner probes stepping along) does not pump the throttle between brakes.
	if allowed < _allowed_smooth or emergency:
		_allowed_smooth = allowed
	else:
		_allowed_smooth = minf(allowed, _allowed_smooth + ALLOWED_RISE_RATE * delta)
	allowed_speed = _allowed_smooth
	_set_pedals(_allowed_smooth, speed, emergency, delta)


## Pedals like a smooth driver: the brake is pressed in proportion to the
## deceleration needed and squeezed on and eased off gradually (only an
## emergency stamps on it), the throttle is lifted gradually, and between the
## two there is a coasting band, so the car does not rock from throttle to
## brake and back.
func _set_pedals(allowed: float, speed: float, emergency: bool, delta: float) -> void:
	var error: float = allowed - speed
	var throttle_target: float = 0.0
	var brake_target: float = 0.0
	if emergency or allowed <= 0.01:
		brake_target = 1.0 if speed > 0.2 else 0.0
		_integral = 0.0
		_braking = true
	elif _braking:
		# Keep braking until under the allowed speed, then coast a little
		# before going back to the throttle.
		if error < -BRAKE_RELEASE_ERROR:
			brake_target = clampf(-error / BRAKE_HORIZON / FULL_BRAKE_DECEL, 0.0, 1.0)
		elif error > THROTTLE_RESUME_ERROR:
			_braking = false
		_integral = 0.0
	elif error < -BRAKE_START_ERROR:
		_braking = true
		_integral = 0.0
		brake_target = clampf(-error / BRAKE_HORIZON / FULL_BRAKE_DECEL, 0.0, 1.0)
	else:
		_integral = clampf(_integral + error * delta, -5.0, 5.0)
		throttle_target = clampf(0.3 * error + 0.05 * _integral, 0.0, max_throttle)
	var apply_rate: float = EMERGENCY_BRAKE_RATE if emergency else BRAKE_APPLY_RATE
	if brake_target > controls.brake:
		controls.brake = minf(brake_target, controls.brake + apply_rate * delta)
	else:
		controls.brake = maxf(brake_target, controls.brake - BRAKE_RELEASE_RATE * delta)
	if throttle_target < controls.throttle:
		controls.throttle = maxf(throttle_target, controls.throttle - THROTTLE_LIFT_RATE * delta)
	else:
		controls.throttle = throttle_target
	if controls.brake > 0.0:
		controls.throttle = 0.0


func lateral_at(s: float) -> float:
	if lateral_plan.is_empty():
		return lateral
	if s <= lateral_plan[0].x:
		return lateral_plan[0].y
	for i in lateral_plan.size() - 1:
		var a: Vector2 = lateral_plan[i]
		var b: Vector2 = lateral_plan[i + 1]
		if s <= b.x:
			return lerpf(a.y, b.y, (s - a.x) / maxf(b.x - a.x, 0.001))
	return lateral_plan[lateral_plan.size() - 1].y


func speed_at(s: float) -> float:
	if speed_plan.is_empty():
		return target_kmh
	var value: float = speed_plan[0].y
	for key in speed_plan:
		if s >= key.x:
			value = key.y
	return value


func _route_curvature(at_s: float) -> float:
	var a: Vector3 = tracker.transform_at(at_s - 5.0).origin
	var b: Vector3 = tracker.transform_at(at_s).origin
	var c: Vector3 = tracker.transform_at(at_s + 5.0).origin
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var bc := Vector2(c.x - b.x, c.z - b.z)
	return absf(ab.angle_to(bc)) / 5.0
