extends Marker3D


@export var node: Node3D


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		rotate_y(event.relative.x * -0.001)


func _process(delta: float) -> void:
	position = node.position
