@tool
extends Node3D
## Stop-line marker: a painted line across the lane with a gantry over it, so
## the line can be judged from the driver's seat. `width` spans the posts.

@export var width: float = 7.0:
	set(value):
		width = maxf(value, 2.0)
		_layout()


func _ready() -> void:
	_layout()


func _layout() -> void:
	if not is_node_ready():
		return
	var half: float = width * 0.5 + 0.6
	$LeftPost.position.x = -half
	$RightPost.position.x = half
	($Beam.mesh as BoxMesh).size.x = half * 2.0 + 0.3
	($Line.mesh as BoxMesh).size.x = width
