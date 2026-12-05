class_name TimeLimitRule
extends LevelRule
## Fail when the stage (or, as a level rule, the whole attempt) takes too long.

@export var seconds: float = 60.0
## Measure the whole attempt instead of the current stage.
@export var whole_level: bool = false


func check(runner: LevelRunner, _delta: float) -> String:
	var t: float = runner.elapsed if whole_level else runner.stage_elapsed
	return "제한 시간을 넘겼습니다" if t > seconds else ""
