extends "res://tests/driving_park_tests.gd"
## Drives laps of the generated Marina Bay circuit with the autopilot (same
## checks as the Driving Park: no wall contact, never off the asphalt, all
## wheels down, no steps or gaps in the track surface or the kerbs).
##   godot --headless --fixed-fps 60 -s res://tests/marina_bay_tests.gd

const MARINA := preload("res://scenes/world/marina_bay/marina_bay.tscn")


func _initialize() -> void:
	# [route, lateral, km/h, conditions, max metres]: a full lap in the middle,
	# and one on the right over the kerbs on the inside of right-handers.
	cases = [
		["Centerline", 0.0, 70.0, DRY, 4900.0],
		["Centerline", 4.5, 50.0, DRY, 2500.0],
	]
	super()


func _world() -> PackedScene:
	return MARINA


func _suite_name() -> String:
	return "Marina Bay tests"
