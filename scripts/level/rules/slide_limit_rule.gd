class_name SlideLimitRule
extends LevelRule
## Makes sliding expensive in this stage: every second of under-, oversteer or
## sliding costs extra points on top of what DrivingMetrics always charges, so
## staying inside the grip matters, not just reaching the end. It never fails
## the attempt, and the result screen lists the sliding from the metrics.

const PENALTY_PER_SECOND := 2.0

var _seconds: float = 0.0


func check(runner: LevelRunner, delta: float) -> String:
	var telemetry: VehicleTelemetry = runner.car.telemetry
	if telemetry.sliding or telemetry.understeer or telemetry.oversteer:
		_seconds += delta
	return ""


func penalty_points() -> float:
	return _seconds * PENALTY_PER_SECOND
