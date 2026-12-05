class_name ReachObjective
extends LevelObjective
## Reach a point along the route, optionally at or above a speed: "drive to the
## bridge", "get up to 60 km/h before the cones". With `max_kmh` it becomes
## "arrive no faster than", for a slow approach to a hazard.

@export var target_s: float = 100.0
## Required speed when reaching target_s (km/h); 0 = any.
@export var min_kmh: float = 0.0
## Fail when reaching target_s faster than this (km/h); 0 = no limit.
@export var max_kmh: float = 0.0
## Shown on the HUD, e.g. "다리까지".
@export var label: String = "목표 지점까지"
## When min_kmh is set: done as soon as the speed is reached (anywhere before
## target_s) instead of at target_s. Failing to reach it by target_s fails.
@export var done_on_speed: bool = false


func update(runner: LevelRunner, _delta: float) -> Status:
	var speed: float = runner.speed_kmh()
	if done_on_speed and min_kmh > 0.0 and speed >= min_kmh:
		return Status.DONE
	if runner.car_s() < target_s:
		return Status.RUNNING
	if min_kmh > 0.0 and speed < min_kmh:
		return fail("%.0f km/h에 도달하지 못했습니다" % min_kmh)
	if max_kmh > 0.0 and speed > max_kmh:
		return fail("너무 빠르게 진입했습니다 (%.0f km/h)" % speed)
	return Status.DONE


func progress_text(runner: LevelRunner) -> String:
	var remaining: float = maxf(target_s - runner.car_s(), 0.0)
	var text := "%s %.0f m" % [label, remaining]
	if min_kmh > 0.0:
		text += "   ·   목표 %.0f km/h 이상" % min_kmh
	if max_kmh > 0.0:
		text += "   ·   %.0f km/h 이하로" % max_kmh
	return text
