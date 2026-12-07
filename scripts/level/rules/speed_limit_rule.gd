class_name SpeedLimitRule
extends LevelRule
## Keep under a speed between two route distances: slow down before the bridge,
## school-zone speed, the rain limit. Speeding shows a warning and costs points
## per second; staying over the limit for FAIL_AFTER_SECONDS in one go fails
## the attempt.

@export var max_kmh: float = 50.0
@export var from_s: float = 0.0
## End of the zone; 0 or less = to the end of the route.
@export var to_s: float = 0.0
## Seconds over the limit without a break before the attempt fails.
const FAIL_AFTER_SECONDS := 4.0
const PENALTY_PER_SECOND := 2.0
## km/h over the limit that is still ignored (speedometer and reaction slack).
const TOLERANCE_KMH := 10.0
## Shown once when the car enters the zone; empty = a default notice.
@export var notice: String = ""

## Seconds over the limit in total (penalty) and in the current stretch (fail).
var over_s: float = 0.0
var _streak: float = 0.0
var _inside: bool = false


func check(runner: LevelRunner, delta: float) -> String:
	var s: float = runner.car_s()
	var inside: bool = s >= from_s and (to_s <= 0.0 or s <= to_s)
	if inside and not _inside:
		runner.say(notice if not notice.is_empty() else "제한 속도 %.0f km/h" % max_kmh, "warning", 2.5)
	_inside = inside
	if not inside or runner.speed_kmh() <= max_kmh + TOLERANCE_KMH:
		_streak = 0.0
		return ""
	if _streak == 0.0:
		runner.say("과속 — %.0f km/h 이하로 줄이세요" % max_kmh, "danger", FAIL_AFTER_SECONDS)
	over_s += delta
	_streak += delta
	if _streak > FAIL_AFTER_SECONDS:
		return "제한 속도 %.0f km/h를 넘은 채 계속 달렸습니다" % max_kmh
	return ""


func penalty_points() -> float:
	return over_s * PENALTY_PER_SECOND


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	if over_s > 0.05:
		return PackedStringArray(["과속          %.1f초 (%.0f km/h 구간)" % [over_s, max_kmh]])
	return PackedStringArray()
