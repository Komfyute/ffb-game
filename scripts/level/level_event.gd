@abstract
class_name LevelEvent
extends Resource
## Something that happens during a stage: traffic appears, the car ahead brakes
## hard, a pedestrian steps out, a message pops up. It fires once, when its
## trigger is met: at stage start, when the car reaches `at_s` metres along the
## level route, or `after_seconds` into the stage (whichever is set; at_s wins).

## Fire when the car passes this route distance; negative = not distance-triggered.
@export var at_s: float = -1.0
## Fire this many seconds after the stage starts (used when at_s < 0).
@export var after_seconds: float = 0.0
## For distance triggers: also require the car to be at least this fast (km/h),
## so a hazard springs on a car that is really moving.
@export var min_speed_kmh: float = 0.0

var fired: bool = false


func should_fire(runner: LevelRunner) -> bool:
	if fired:
		return false
	if at_s >= 0.0:
		return runner.car_s() >= at_s and runner.speed_kmh() >= min_speed_kmh
	return runner.stage_elapsed >= after_seconds


@abstract func fire(runner: LevelRunner) -> void
