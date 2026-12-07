extends Marker3D


@export var node: Node3D


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# Moved every frame below, so the engine must not interpolate it again.
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		rotation.y += event.relative.x * -0.001
		rotation.x += event.relative.y * -0.001
		rotation.x = clampf(rotation.x, -PI / 2, PI / 2)


func _process(_delta: float) -> void:
	position = node.get_global_transform_interpolated().origin
