class_name MessageEvent
extends LevelEvent
## Shows a popup on the HUD.

@export_multiline var text: String = ""
## "info", "warning" or "danger".
@export var kind: String = "info"
@export var seconds: float = 3.0


func fire(runner: LevelRunner) -> void:
	runner.say(text, kind, seconds)
