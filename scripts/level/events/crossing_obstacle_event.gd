class_name CrossingObstacleEvent
extends LevelEvent
## Something gets into the road: a pedestrian from behind a parked car, a box.
## It appears at `obstacle_s` along the route at `from_lateral` and moves to
## `to_lateral` over `cross_seconds`, then waits there for `linger_seconds`
## (or stays, when that is negative).
## Use the event trigger (at_s) to spring it when the car is close enough.

enum Kind { PEDESTRIAN, BOX }

@export var kind: Kind = Kind.PEDESTRIAN
@export var obstacle_s: float = 100.0
@export var from_lateral: float = 6.0
@export var to_lateral: float = 0.0
@export var cross_seconds: float = 1.6
## Seconds to stay at to_lateral before walking off; negative = stay.
@export var linger_seconds: float = -1.0
@export var message: String = ""


func fire(runner: LevelRunner) -> void:
	var pedestrian: bool = kind == Kind.PEDESTRIAN
	var size := Vector3(0.55, 1.75, 0.4) if pedestrian else Vector3(1.2, 0.9, 1.2)
	var body := AnimatableBody3D.new()
	body.sync_to_physics = false
	body.collision_mask = 0
	body.set_meta(LevelRunner.KIND_META, "pedestrian" if pedestrian else "obstacle")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	shape.position.y = size.y * 0.5
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	if pedestrian:
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.25
		capsule.height = size.y
		mesh.mesh = capsule
	else:
		var box_mesh := BoxMesh.new()
		box_mesh.size = size
		mesh.mesh = box_mesh
	mesh.position.y = size.y * 0.5
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.55, 0.15) if pedestrian else Color(0.6, 0.42, 0.22)
	mesh.material_override = material
	body.add_child(mesh)
	runner.add_child(body)
	var mover := ObstacleMover.new()
	mover.body = body
	mover.path = runner.route.path
	mover.s = obstacle_s
	mover.from_lateral = from_lateral
	mover.to_lateral = to_lateral
	mover.cross_seconds = cross_seconds
	mover.linger_seconds = linger_seconds
	body.add_child(mover)
	if not message.is_empty():
		runner.say(message, "danger", 2.0)
