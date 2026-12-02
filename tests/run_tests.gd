extends SceneTree
## Entry point: godot --headless --fixed-fps 120 -s res://tests/run_tests.gd -- [only=accel,brake]


func _initialize() -> void:
	root.add_child.call_deferred(load("res://tests/vehicle_tests.gd").new())
