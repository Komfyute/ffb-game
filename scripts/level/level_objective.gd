@abstract
class_name LevelObjective
extends Resource
## What a stage asks for. The runner calls start() once, then update() every
## physics tick until it returns DONE or FAILED. Objectives keep their run state
## in their own fields: the runner works on a deep copy of the level, so every
## attempt starts fresh.

enum Status { RUNNING, DONE, FAILED }

## Set when update() returns FAILED: why, for the result screen.
var fail_reason: String = ""


func start(_runner: LevelRunner) -> void:
	pass


@abstract func update(runner: LevelRunner, delta: float) -> Status


## One short line of live progress for the HUD.
func progress_text(_runner: LevelRunner) -> String:
	return ""


## Lines for the result screen.
func result_lines(_runner: LevelRunner) -> PackedStringArray:
	return PackedStringArray()


## Score points (0-100 scale) this objective deducts, for example for a stop far
## from the line. The runner adds them to the driving penalties.
func penalty_points() -> float:
	return 0.0


func fail(reason: String) -> Status:
	fail_reason = reason
	return Status.FAILED
