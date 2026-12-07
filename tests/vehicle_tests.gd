extends SceneTree
## Runs the driving tests (vehicle_test_cases.gd, a Node: they need the tree):
##   godot --headless --fixed-fps 60 -s res://tests/vehicle_tests.gd -- [only=accel,brake]


func _initialize() -> void:
	root.add_child.call_deferred(load("res://tests/vehicle_test_cases.gd").new())
