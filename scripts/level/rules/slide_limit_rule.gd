class_name SlideLimitRule
extends LevelRule
## Charges for time spent sliding (under-, oversteer and sliding) during the
## stage: staying inside the grip matters, not just reaching the end. Fails only
## when `fail_after_seconds` is set.

@export var penalty_per_second: float = 2.0
## Seconds of sliding (in total) before the attempt fails; negative = never.
@export var fail_after_seconds: float = -1.0

var _seconds: float = 0.0


func start(_runner: LevelRunner) -> void:
	_seconds = 0.0


func check(runner: LevelRunner, delta: float) -> String:
	var telemetry: VehicleTelemetry = runner.car.telemetry
	if telemetry != null and (telemetry.sliding or telemetry.understeer or telemetry.oversteer):
		_seconds += delta
	if fail_after_seconds >= 0.0 and _seconds > fail_after_seconds:
		return "차가 너무 오래 미끄러졌습니다"
	return ""


func penalty_points() -> float:
	return _seconds * penalty_per_second


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	if _seconds > 0.2:
		return PackedStringArray(["미끄러짐      %.1f초" % _seconds])
	return PackedStringArray()
