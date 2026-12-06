class_name Level
extends Resource
## One playable level: where it takes place, the weather, the recommended car,
## what is placed on the road for it, and the sequence of stages the learner
## drives through. A level without stages is free driving.
##
## Positions are given along a route: a directed Path3D in the world (under any
## node, found by name). `s` is metres along that path from its first point, and
## lateral offsets are metres to the right of the driving direction, so a level
## is written in road terms ("cone at 120 m, 1.8 m right") rather than world
## coordinates. Drop a new .tres in res://resources/levels to add a level.

@export var id: String = ""
@export var title: String = ""
## Menu group, e.g. "기초", "노면", "돌발 상황", "교통".
@export var category: String = ""
## Sort key inside the category.
@export var order: int = 0
## One line for the level list.
@export var summary: String = ""
## Situation and coping technique, shown on the briefing screen.
@export_multiline var briefing: String = ""
## Key points, one per line, listed under the briefing.
@export var tips: PackedStringArray = PackedStringArray()

@export_group("World")
## The world to drive in. A path, not the scene itself: the menu lists every
## level without loading their worlds, and the loading screen loads the one
## picked in the background.
@export_file("*.tscn") var world_path: String = ""
## The world scene (loaded on first use). Setting it overrides world_path.
var world_scene: PackedScene:
	get:
		if _world_scene == null and world_path != "":
			return load(world_path) as PackedScene
		return _world_scene
	set(value):
		_world_scene = value
@export var conditions: RoadConditions
@export var recommended_vehicle: VehiclePreset
## Route the level is laid out along; empty = the world's first Path3D.
@export var route: StringName = &""
## Spawn on the route: metres along it and metres right of its centreline.
@export var spawn_s: float = 0.0
@export var spawn_lateral: float = 1.75
## Spawn at this Marker3D instead (by node name) when set.
@export var spawn_marker: StringName = &""
@export_group("")

## Things placed for this level: cones, surface patches, barriers, signs.
@export var props: Array[LevelProp] = []
## Time trial: one timed lap of the (closed) route from a countdown start,
## crossing the line at s = 0. No briefing, no grading; the best ten lap times
## are kept (LapRecords). Leave stages empty.
@export var time_trial: bool = false
## Driven in order. Empty = free driving (no goals, no grading).
@export var stages: Array[LevelStage] = []
## Rules that apply during every stage (on top of each stage's own rules).
@export var rules: Array[LevelRule] = []

@export_group("Grading")
## 3 stars needs the score at or above star3_score (and the time at or under
## star3_time when that is set); 2 stars needs star2_score.
@export_range(0, 100) var star3_score: int = 85
@export_range(0, 100) var star2_score: int = 65
## Total time limit for 3 stars, seconds; 0 = no time requirement.
@export var star3_time: float = 0.0
## Deduct points for abrupt steering and brake stabs. Turn off for levels that
## call for an emergency stop or swerve.
@export var penalize_harsh_inputs: bool = true

enum Assist { KEEP, ON, OFF }
## Traction control for this level: the car's own setting, forced on, or off
## (to practise throttle control where the slide is the lesson).
@export var traction_control: Assist = Assist.KEEP
@export_group("")


var _world_scene: PackedScene = null


## Problems that would make the level misbehave (empty list = fine).
func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	if id.is_empty():
		problems.append("no id")
	if _world_scene == null and not ResourceLoader.exists(world_path):
		problems.append("no world scene")
	for i in stages.size():
		if stages[i] == null:
			problems.append("stage %d is empty" % i)
		elif stages[i].objective == null:
			problems.append("stage %d (%s) has no objective" % [i, stages[i].title])
	if time_trial and not stages.is_empty():
		problems.append("a time trial has no stages")
	return problems


func is_free_drive() -> bool:
	return stages.is_empty() and not time_trial
