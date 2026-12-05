class_name CrossingObstacleEvent
extends LevelEvent
## Something steps or rolls into the road: a pedestrian from behind a parked
## car, a ball, a crossing car. It appears at `obstacle_s` along the route at
## `from_lateral` and moves to `to_lateral` over `cross_seconds`, then waits
## there for `linger_seconds` (or stays, when that is negative).
## Use the event trigger (at_s) to spring it when the car is close enough.

enum Kind { PEDESTRIAN, BOX, CAR }

@export var obstacle_name: StringName = &"crossing"
@export var kind: Kind = Kind.PEDESTRIAN
## Place it relative to the car instead of at a fixed route distance.
@export var relative_to_car: bool = false
@export var obstacle_s: float = 100.0
@export var from_lateral: float = 6.0
@export var to_lateral: float = 0.0
@export var cross_seconds: float = 1.6
## Seconds to stay at to_lateral before walking off; negative = stay.
@export var linger_seconds: float = -1.0
@export var message: String = ""


func fire(runner: LevelRunner) -> void:
	var body := AnimatableBody3D.new()
	body.sync_to_physics = false
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta(&"kind", "pedestrian" if kind == Kind.PEDESTRIAN else ("traffic" if kind == Kind.CAR else "obstacle"))
	_build_shape(body)
	var at: float = obstacle_s + (runner.car_s() if relative_to_car else 0.0)
	runner.add_obstacle(obstacle_name, body)
	var mover := ObstacleMover.new()
	mover.body = body
	mover.path = runner.route.path
	mover.s = at
	mover.from_lateral = from_lateral
	mover.to_lateral = to_lateral
	mover.cross_seconds = cross_seconds
	mover.linger_seconds = linger_seconds
	body.add_child(mover)
	if not message.is_empty():
		runner.say(message, "danger", 2.0)


func _build_shape(body: AnimatableBody3D) -> void:
	var size: Vector3
	var color: Color
	match kind:
		Kind.PEDESTRIAN:
			size = Vector3(0.55, 1.75, 0.4)
			color = Color(0.95, 0.55, 0.15)
		Kind.BOX:
			size = Vector3(1.2, 0.9, 1.2)
			color = Color(0.6, 0.42, 0.22)
		Kind.CAR:
			size = Vector3(1.84, 1.3, 4.4)
			color = Color(0.2, 0.35, 0.75)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position.y = size.y * 0.5
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	if kind == Kind.PEDESTRIAN:
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.25
		capsule.height = size.y
		mesh.mesh = capsule
	elif kind == Kind.CAR:
		mesh.mesh = TrafficCar.BODY_MESH
		mesh.rotation.y = PI * 0.5
	else:
		var box_mesh := BoxMesh.new()
		box_mesh.size = size
		mesh.mesh = box_mesh
	if kind != Kind.CAR:
		mesh.position.y = size.y * 0.5
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	mesh.material_override = material
	body.add_child(mesh)
	if kind == Kind.CAR:
		shape.rotation.y = PI * 0.5
