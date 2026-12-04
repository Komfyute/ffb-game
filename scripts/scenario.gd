class_name Scenario
extends Resource
## One driving-lesson situation: where it happens, what the road is like, which
## car setup to use and the briefing the learner reads before driving.

@export var id: String = ""
@export var display_name: String = ""
@export var category: String = ""
## Coping technique and key points shown on the briefing screen.
@export_multiline var briefing: String = ""
## World scene to drive in (e.g. the marina-bay track).
@export var world_scene: PackedScene
## Road surface physics for this situation.
@export var surface: SurfaceProfile
## Default car setup; the menu can override it.
@export var vehicle_preset: VehiclePreset
## Objective to grade. Null means free practice (no goal, no grading).
@export var course: Course
## Free practice has no objectives and no surface change.
@export var free_practice: bool = false