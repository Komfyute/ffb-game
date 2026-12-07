class_name FollowObjective
extends LevelObjective
## Follow a lead car at a safe gap. The safe gap is a time gap (the "2-second
## rule"): at speed v the gap should be at least `min_time_gap` * v. Too close
## costs points per second. The lead drives like someone watching the mirror:
## when the player falls behind past `wait_gap_m` it eases off, down to a crawl
## at `max_gap_m`, so a slower car or a late start never loses the lead.
## Passing the lead fails. Ends when the car reaches `until_s`, or after
## HOLD_SECONDS in total at a safe gap when until_s is 0.

@export var lead: StringName = &"lead"
@export var min_time_gap: float = 2.0
## Never ask for less than this gap (m), even when slow.
@export var min_gap_m: float = 6.0
## Gap (m) beyond which the lead starts easing off, and where it is slowest.
@export var wait_gap_m: float = 45.0
@export var max_gap_m: float = 90.0
## Lowest pace (share of its speed) the lead slows to while waiting.
const MIN_PACE := 0.35
const HOLD_SECONDS := 20.0
## End at this route distance instead of after HOLD_SECONDS; 0 = off.
@export var until_s: float = 0.0
## Points lost per second closer than the safe gap.
const PENALTY_PER_SECOND := 2.0
## Seconds closer than the safe gap that are forgiven (reacting to a change).
const GRACE_SECONDS := 2.0

## Bumper-to-bumper gap (m) and the current minimum.
var gap_m: float = 0.0
var required_m: float = 0.0
var safe_s: float = 0.0
var close_s: float = 0.0


func update(runner: LevelRunner, delta: float) -> Status:
	var other: TrafficCar = runner.get_traffic(lead)
	if other == null:
		push_error("FollowObjective: no traffic car named '%s'" % lead)
		return fail("따라갈 차량이 없습니다")
	gap_m = other.s - runner.car_s() - RoadSpec.CAR_LENGTH
	var speed: float = runner.car.linear_velocity.length()
	required_m = maxf(min_gap_m, min_time_gap * speed)
	if gap_m < -RoadSpec.CAR_LENGTH:
		other.pace = 1.0
		return fail("앞차를 추월했습니다 — 따라가야 합니다")
	other.pace = lerpf(1.0, MIN_PACE, clampf(inverse_lerp(wait_gap_m, max_gap_m, gap_m), 0.0, 1.0))
	if gap_m < required_m:
		close_s += delta
	else:
		safe_s += delta
	if until_s > 0.0:
		if runner.car_s() >= until_s:
			other.pace = 1.0
			return Status.DONE
		return Status.RUNNING
	if safe_s >= HOLD_SECONDS:
		other.pace = 1.0 # let the lead drive on at its own speed
		return Status.DONE
	return Status.RUNNING


func progress_text(_runner: LevelRunner) -> String:
	var state: String = "안전" if gap_m >= required_m else "너무 가까움"
	var text := "차간거리 %.0f m (안전거리 %.0f m) · %s" % [gap_m, required_m, state]
	if until_s <= 0.0:
		text += "   ·   %.0f / %.0f초" % [safe_s, HOLD_SECONDS]
	return text


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	return PackedStringArray([
		"안전거리 유지 %.1f초" % safe_s,
		"차간거리 부족 %.1f초" % close_s,
	])


func penalty_points() -> float:
	return maxf(close_s - GRACE_SECONDS, 0.0) * PENALTY_PER_SECOND
