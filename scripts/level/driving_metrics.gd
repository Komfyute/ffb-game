class_name DrivingMetrics
extends RefCounted
## Watches how the car is driven, tick by tick, from the telemetry and the
## tyres: time spent sliding, under- or oversteering, spinning the wheels,
## locking them or on the ABS; abrupt steering and pedal inputs; trips off the
## road and collisions. Level rules read it, the HUD coaches from it and the
## result screen explains the score with it. It never touches the physics.

## Two or more wheels on a non-road surface count as off the road.
const OFF_ROAD_WHEELS := 2
## Steering faster than this (road-wheel rad/s) while above HARSH_MIN_SPEED is abrupt.
const HARSH_STEER_RATE := 0.9
## Brake pedal applied faster than this (full travel per second) is a stab.
const HARSH_BRAKE_RATE := 6.0
const HARSH_MIN_SPEED := 8.0
## Seconds between two counted abrupt inputs of the same kind.
const HARSH_COOLDOWN := 1.0

# Time in each state (s).
var slide_s: float = 0.0
var understeer_s: float = 0.0
var oversteer_s: float = 0.0
var wheelspin_s: float = 0.0
var lockup_s: float = 0.0
var abs_s: float = 0.0
var off_road_s: float = 0.0

# Event counts.
var spins: int = 0
## Light scrapes against walls and guardrails (hard hits fail the attempt).
var wall_hits: int = 0
var off_road_count: int = 0
var harsh_steer_count: int = 0
var harsh_brake_count: int = 0
var collisions: int = 0
var cone_hits: int = 0

var max_speed: float = 0.0
var distance_m: float = 0.0

# Current state.
var off_road: bool = false
var spinning: bool = false
## Fraction of wheels on a road surface right now.
var wheels_on_road: int = 4
## Dominant surface under the car this tick.
var surface: SurfaceProfile
var grip: float = 1.0

var _last_steer: float = 0.0
var _last_brake: float = 0.0
var _steer_cooldown: float = 0.0
var _brake_cooldown: float = 0.0
var _primed: bool = false


func reset() -> void:
	slide_s = 0.0
	understeer_s = 0.0
	oversteer_s = 0.0
	wheelspin_s = 0.0
	lockup_s = 0.0
	abs_s = 0.0
	off_road_s = 0.0
	spins = 0
	wall_hits = 0
	off_road_count = 0
	harsh_steer_count = 0
	harsh_brake_count = 0
	collisions = 0
	cone_hits = 0
	max_speed = 0.0
	distance_m = 0.0
	off_road = false
	spinning = false
	_primed = false


func update(car: Car, delta: float) -> void:
	if car == null or delta <= 0.0:
		return
	var telemetry: VehicleTelemetry = car.telemetry
	var speed: float = car.linear_velocity.length()
	max_speed = maxf(max_speed, speed)
	distance_m += speed * delta
	_scan_wheels(car)

	if off_road:
		off_road_s += delta
	if telemetry != null:
		if telemetry.sliding:
			slide_s += delta
		if telemetry.understeer:
			understeer_s += delta
		if telemetry.oversteer:
			oversteer_s += delta
		if telemetry.wheelspin:
			wheelspin_s += delta
		if telemetry.lockup:
			lockup_s += delta
		if telemetry.spun_out and not spinning:
			spins += 1
		spinning = telemetry.spun_out
	if car.abs_active != 0:
		abs_s += delta

	_steer_cooldown = maxf(_steer_cooldown - delta, 0.0)
	_brake_cooldown = maxf(_brake_cooldown - delta, 0.0)
	if _primed and speed > HARSH_MIN_SPEED:
		var steer_rate: float = absf(car.steering_angle - _last_steer) / delta
		if steer_rate > HARSH_STEER_RATE and _steer_cooldown <= 0.0:
			harsh_steer_count += 1
			_steer_cooldown = HARSH_COOLDOWN
		var brake_rate: float = (car.brake_position - _last_brake) / delta
		if brake_rate > HARSH_BRAKE_RATE and _brake_cooldown <= 0.0:
			harsh_brake_count += 1
			_brake_cooldown = HARSH_COOLDOWN
	_last_steer = car.steering_angle
	_last_brake = car.brake_position
	_primed = true


func _scan_wheels(car: Car) -> void:
	var on_road: int = 0
	var touching: int = 0
	var grip_sum: float = 0.0
	var counts: Dictionary = {}
	for wheel in car.get_wheels():
		if not wheel.is_in_contact():
			continue
		touching += 1
		grip_sum += wheel.effective_friction()
		if wheel.surface.is_road():
			on_road += 1
		var profile: SurfaceProfile = wheel.surface.profile
		if profile != null:
			counts[profile] = int(counts.get(profile, 0)) + 1
	wheels_on_road = on_road
	if touching > 0:
		grip = grip_sum / touching
	var best_count: int = 0
	for profile in counts:
		if counts[profile] > best_count:
			best_count = counts[profile]
			surface = profile
	var now_off: bool = touching > 0 and (touching - on_road) >= OFF_ROAD_WHEELS
	if now_off and not off_road:
		off_road_count += 1
	off_road = now_off


## Technique penalty points on a 0-100 scale; the level score is 100 minus these.
## Levels that call for a hard stab of the brake or a swerve turn the abrupt-input
## penalty off.
func penalty_points(count_harsh_inputs: bool = true) -> float:
	var points: float = (
		off_road_count * 8.0
		+ cone_hits * 3.0
		+ wall_hits * 10.0
		+ spins * 20.0
		+ slide_s * 1.0
		+ lockup_s * 1.0
		+ wheelspin_s * 0.5
	)
	if count_harsh_inputs:
		points += (harsh_steer_count + harsh_brake_count) * 1.0
	return points


## Lines for the result screen; only what happened is listed.
func result_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	lines.append("최고 속도     %.0f km/h" % (max_speed * 3.6))
	if off_road_count > 0:
		lines.append("도로 이탈     %d회 (%.1f초)" % [off_road_count, off_road_s])
	if cone_hits > 0:
		lines.append("콘 접촉       %d개" % cone_hits)
	if spins > 0:
		lines.append("스핀          %d회" % spins)
	if wall_hits > 0:
		lines.append("벽 접촉       %d회" % wall_hits)
	if slide_s >= 0.3:
		lines.append("미끄러짐      %.1f초" % slide_s)
	if understeer_s >= 0.3:
		lines.append("언더스티어    %.1f초" % understeer_s)
	if oversteer_s >= 0.3:
		lines.append("오버스티어    %.1f초" % oversteer_s)
	if wheelspin_s >= 0.3:
		lines.append("휠스핀        %.1f초" % wheelspin_s)
	if lockup_s >= 0.3:
		lines.append("바퀴 잠김     %.1f초" % lockup_s)
	if abs_s >= 0.3:
		lines.append("ABS 작동      %.1f초" % abs_s)
	if harsh_steer_count > 0:
		lines.append("급조향        %d회" % harsh_steer_count)
	if harsh_brake_count > 0:
		lines.append("급제동        %d회" % harsh_brake_count)
	return lines
