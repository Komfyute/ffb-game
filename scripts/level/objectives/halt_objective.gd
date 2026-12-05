class_name HaltObjective
extends LevelObjective
## Bring the car to a stop anywhere (behind a car that braked, before a hazard)
## and hold it. Pairs with the runner's collision check: stopping without
## hitting anything is the goal.

@export var stopped_kmh: float = 1.0
@export var hold_seconds: float = 1.0
## Fail if the car passes this route distance before stopping; 0 = no limit.
@export var before_s: float = 0.0
@export var label: String = "완전히 정지하세요"

var _hold: float = 0.0


func start(_runner: LevelRunner) -> void:
	_hold = 0.0


func update(runner: LevelRunner, delta: float) -> Status:
	if before_s > 0.0 and runner.car_s() > before_s:
		return fail("멈춰야 할 곳을 지나쳤습니다")
	if absf(runner.forward_kmh()) <= stopped_kmh:
		_hold += delta
		if _hold >= hold_seconds:
			return Status.DONE
	else:
		_hold = 0.0
	return Status.RUNNING


func progress_text(runner: LevelRunner) -> String:
	return "%s   ·   %.0f km/h" % [label, runner.speed_kmh()]
