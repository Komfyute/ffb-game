class_name ConeProp
extends LevelProp
## Traffic cones at route positions. Light rigid bodies: the car knocks them
## over, and each one touched costs points (see DrivingMetrics.cone_hits).
## Give `s` and `lateral` pairs, or use `line_*` to lay a row along the road.

@export var s: PackedFloat32Array = PackedFloat32Array()
@export var lateral: PackedFloat32Array = PackedFloat32Array()
@export_group("Line")
## Also lay cones every `line_step` m from line_from_s to line_to_s at line_lateral.
@export var line_from_s: float = 0.0
@export var line_to_s: float = 0.0
@export var line_step: float = 0.0
@export var line_lateral: float = 0.0
@export_group("")
@export var color: Color = Color(1.0, 0.42, 0.08)

static var _mesh: Mesh
static var _shape: Shape3D


func build(runner: LevelRunner, parent: Node3D) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.6
	for i in s.size():
		_cone(runner, parent, s[i], lateral[i] if i < lateral.size() else 0.0, material)
	if line_step > 0.0 and line_to_s > line_from_s:
		var at: float = line_from_s
		while at <= line_to_s + 0.001:
			_cone(runner, parent, at, line_lateral, material)
			at += line_step


func _cone(runner: LevelRunner, parent: Node3D, at_s: float, at_lateral: float, material: Material) -> void:
	if _mesh == null:
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = 0.03
		cylinder.bottom_radius = 0.17
		cylinder.height = 0.7
		_mesh = cylinder
		var shape := CylinderShape3D.new()
		shape.radius = 0.15
		shape.height = 0.7
		_shape = shape
	var body := RigidBody3D.new()
	body.mass = 3.0
	body.set_meta(&"kind", "cone")
	body.can_sleep = true
	body.sleeping = true
	var collision := CollisionShape3D.new()
	collision.shape = _shape
	collision.position.y = 0.35
	body.add_child(collision)
	var mesh := MeshInstance3D.new()
	mesh.mesh = _mesh
	mesh.material_override = material
	mesh.position.y = 0.35
	body.add_child(mesh)
	parent.add_child(body)
	var frame: Transform3D = runner.route_frame(at_s, at_lateral)
	frame.origin.y += 0.02
	body.global_transform = frame
