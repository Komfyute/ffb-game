@abstract
class_name LevelRule
extends Resource
## A condition that must hold while a stage runs (no crash, stay on the road,
## keep under a speed). check() runs every physics tick and returns an empty
## string while the rule holds, or the reason the attempt failed. Rules can
## also add penalty points without failing.

func start(_runner: LevelRunner) -> void:
	pass


@abstract func check(runner: LevelRunner, delta: float) -> String


func penalty_points() -> float:
	return 0.0


## Lines for the result screen.
func result_lines(_runner: LevelRunner) -> PackedStringArray:
	return PackedStringArray()
