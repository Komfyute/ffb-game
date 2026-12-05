class_name SpeedLimitRule
extends LevelRule
## Keep under a speed between two route distances: slow down before the bridge,
## school-zone speed, the rain limit. Speeding costs points per second over the
## limit; it only fails the attempt when `fail_after_seconds` is set.

@export var max_kmh: float = 50.0
@export var from_s: float = 0.0
## End of the zone; 0 or less = to the end of the route.
@export var to_s: float = 0.0
## Seconds over the limit (in total) before the attempt fails; negative = never.
@export var fail_after_seconds: float = -1.0
@export var penalty_per_second: float = 2.0
## km/h over the limit that is still ignored (speedometer and reaction slack).
@export var tolerance_kmh: float = 3.0
## Shown once when the car enters the zone; empty = a default notice.
@export var notice: String = ""

var over_s: float = 0.0
var _inside: bool = false


func start(_runner: LevelRunner) -> void:
	over_s = 0.0
	_inside = false


func check(runner: LevelRunner, delta: float) -> String:
	var s: float = runner.car_s()
	var inside: bool = s >= from_s and (to_s <= 0.0 or s <= to_s)
	if inside and not _inside:
		runner.say(notice if not notice.is_empty() else "제한 속도 %.0f km/h" % max_kmh, "warning", 2.5)
	_inside = inside
	if inside and runner.speed_kmh() > max_kmh + tolerance_kmh:
		over_s += delta
		if fail_after_seconds >= 0.0 and over_s > fail_after_seconds:
			return "제한 속도 %.0f km/h를 넘었습니다" % max_kmh
	return ""


func penalty_points() -> float:
	return over_s * penalty_per_second


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	if over_s > 0.05:
		return PackedStringArray(["과속          %.1f초 (%.0f km/h 구간)" % [over_s, max_kmh]])
	return PackedStringArray()
