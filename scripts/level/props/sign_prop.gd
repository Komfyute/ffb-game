class_name SignProp
extends LevelProp
## A roadside sign with text: speed limits, "결빙 주의", "공사중".

@export var at_s: float = 50.0
@export var lateral: float = 6.0
@export var text: String = "주의"
@export var board_color: Color = Color(0.95, 0.8, 0.15)
@export var text_color: Color = Color(0.05, 0.05, 0.05)


func build(runner: LevelRunner, parent: Node3D) -> void:
	var root := Node3D.new()
	parent.add_child(root)
	root.global_transform = runner.route_frame(at_s, lateral)
	var pole := MeshInstance3D.new()
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.05
	pole_mesh.bottom_radius = 0.05
	pole_mesh.height = 2.2
	pole.mesh = pole_mesh
	pole.position.y = 1.1
	root.add_child(pole)
	var board := MeshInstance3D.new()
	var board_mesh := BoxMesh.new()
	board_mesh.size = Vector3(1.6, 0.9, 0.05)
	board.mesh = board_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = board_color
	board.material_override = material
	board.position.y = 2.5
	root.add_child(board)
	var label := Label3D.new()
	label.text = text
	label.font_size = 64
	label.pixel_size = 0.004
	label.modulate = text_color
	label.outline_size = 0
	label.position = Vector3(0.0, 2.5, 0.03)
	label.rotation.y = 0.0
	# Faces the approaching driver (route -Z is forward, so the sign faces +Z).
	root.add_child(label)
