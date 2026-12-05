class_name LevelStage
extends Resource
## One step of a level: an objective to complete, the rules that apply while
## doing it, and the events it sets off (traffic appearing, a pedestrian
## stepping out, a message). The level moves to the next stage once the
## objective is done.

@export var title: String = ""
## Shown on the HUD while the stage runs.
@export_multiline var instruction: String = ""
@export var objective: LevelObjective
@export var rules: Array[LevelRule] = []
@export var events: Array[LevelEvent] = []
