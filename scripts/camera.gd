extends Marker3D


@export var node: Node3D


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		rotation.y += event.relative.x * -0.001
		rotation.x += event.relative.y * -0.001
		rotation.x = clampf(rotation.x, -PI / 2, PI / 2)


func _process(delta: float) -> void:
	position = node.position
