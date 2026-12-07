class_name BoxProp
extends LevelProp
## A solid block on or beside the road: a stopped truck, road works, a parked
## car hiding a pedestrian. Hitting it fails the attempt.

@export var at_s: float = 50.0
@export var lateral: float = 0.0
@export var size: Vector3 = Vector3(2.0, 1.5, 4.5)
@export var color: Color = Color(0.85, 0.85, 0.82)
## Draw it as a car body instead of a box (parked cars).
@export var car_shape: bool = false


func build(runner: LevelRunner, parent: Node3D) -> void:
	var body := StaticBody3D.new()
	body.set_meta(LevelRunner.KIND_META, "obstacle")
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	collision.position.y = size.y * 0.5
	body.add_child(collision)
	var mesh := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if car_shape:
		mesh.mesh = TrafficCar.BODY_MESH
		mesh.rotation.y = PI
		material.metallic = 0.4
		material.roughness = 0.35
	else:
		var box := BoxMesh.new()
		box.size = size
		mesh.mesh = box
		mesh.position.y = size.y * 0.5
	mesh.material_override = material
	body.add_child(mesh)
	parent.add_child(body)
	body.global_transform = runner.route_frame(at_s, lateral)
