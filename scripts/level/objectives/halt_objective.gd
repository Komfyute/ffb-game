class_name HaltObjective
extends LevelObjective
## Bring the car to a stop anywhere (behind a car that braked, before a hazard)
## and hold it. Pairs with the runner's collision check: stopping without
## hitting anything is the goal.

const STOPPED_KMH := 1.0
const HOLD_SECONDS := 1.0
@export var label: String = "완전히 정지하세요"

var _hold: float = 0.0


func update(runner: LevelRunner, delta: float) -> Status:
	if absf(runner.forward_kmh()) <= STOPPED_KMH:
		_hold += delta
		if _hold >= HOLD_SECONDS:
			return Status.DONE
	else:
		_hold = 0.0
	return Status.RUNNING


func progress_text(runner: LevelRunner) -> String:
	return "%s   ·   %.0f km/h" % [label, runner.speed_kmh()]
