class_name ConeProp
extends LevelProp
## Traffic cones at route positions. Light rigid bodies: the car knocks them
## over, and each one touched costs points (see DrivingMetrics.cone_hits).
## Give `s` and `lateral` pairs.

@export var s: PackedFloat32Array = PackedFloat32Array()
@export var lateral: PackedFloat32Array = PackedFloat32Array()

const COLOR := Color(1.0, 0.42, 0.08)
const HEIGHT := 0.7


func build(runner: LevelRunner, parent: Node3D) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = COLOR
	material.roughness = 0.6
	var cone := CylinderMesh.new()
	cone.top_radius = 0.03
	cone.bottom_radius = 0.17
	cone.height = HEIGHT
	var shape := CylinderShape3D.new()
	shape.radius = 0.15
	shape.height = HEIGHT
	for i in s.size():
		var body := RigidBody3D.new()
		body.mass = 3.0
		body.set_meta(LevelRunner.KIND_META, "cone")
		body.sleeping = true
		var collision := CollisionShape3D.new()
		collision.shape = shape
		collision.position.y = HEIGHT * 0.5
		body.add_child(collision)
		var mesh := MeshInstance3D.new()
		mesh.mesh = cone
		mesh.material_override = material
		mesh.position.y = HEIGHT * 0.5
		body.add_child(mesh)
		parent.add_child(body)
		var frame: Transform3D = runner.route_frame(s[i], lateral[i] if i < lateral.size() else 0.0)
		frame.origin.y += 0.02
		body.global_transform = frame
