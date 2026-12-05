extends "res://tools/world/build_driving_park.gd"
## Builds scenes/world/marina_bay/marina_bay.tscn with
## tools/marina_bay/marina_bay_builder.gd from the centre line in
## tools/marina_bay/track_centerline.json.
##   godot --headless -s res://tools/marina_bay/build_marina_bay.gd
## Terrain data, terrain assets and the generated meshes and shapes go to
## scenes/world/marina_bay/ (see build_driving_park.gd).

const MarinaBuilder := preload("res://tools/marina_bay/marina_bay_builder.gd")


func _initialize() -> void:
	_build.call_deferred(MarinaBuilder.new(), "res://scenes/world/marina_bay/marina_bay.tscn", "res://scenes/world/marina_bay")
