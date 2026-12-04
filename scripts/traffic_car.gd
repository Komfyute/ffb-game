class_name TrafficCar
extends AnimatableBody3D
## A solid traffic obstacle that follows the circuit centreline at a constant
## speed in a fixed lane. It is kinematic (AnimatableBody3D) so the player's
## physically-simulated car cannot drive through it, but it needs no tyres or
## engine of its own. Overtake and defensive-driving lessons use it.
##
## The body stays inactive until `active` is set, so it does not drive off while
## the briefing is on screen.

const HALF_LENGTH := 2.2
const HALF_WIDTH := 0.95

var path: Path3D
## Curve offset (metres) where the car started; the player's start offset.
var start_offset: float = 0.0
## Curve direction the player drives in (+1 / -1).
var dir: float = 1.0
var length: float = 0.0
## Metres travelled forward since the lesson started.
var ahead: float = 0.0
## Constant speed in m/s.
var speed: float = 9.7
## Lateral offset from the centreline (positive = right of travel).
var lane_offset: float = 2.4
## Current curve offset (metres). Advances each physics tick while active.
var offset: float = 0.0
var active: bool = false

var _built: bool = false


func _ready() -> void:
	if not _built:
		_build()
	_place()


func _physics_process(delta: float) -> void:
	if not active or path == null:
		return
	ahead += speed * delta
	_place()


## Builds the box body and its collision shape. Called once.
func _build() -> void:
	_built = true
	collision_layer = 1
	collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(HALF_WIDTH * 2.0, 1.4, HALF_LENGTH * 2.0)
	shape.shape = box
	shape.position.y = 0.7
	add_child(shape)

	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(HALF_WIDTH * 2.0, 1.0, HALF_LENGTH * 2.0)
	mesh.mesh = box_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.72, 0.18, 0.16)
	material.roughness = 0.5
	mesh.material_override = material
	mesh.position.y = 0.7
	add_child(mesh)


## Moves the body to its current offset in its lane and faces it forward.
func _place() -> void:
	if path == null or path.curve == null:
		return
	length = path.curve.get_baked_length() if length <= 0.0 else length
	if length <= 0.0:
		return
	offset = fposmod(start_offset + dir * ahead, length)
	var point: Vector3 = path.curve.sample_baked(offset)
	var next: Vector3 = path.curve.sample_baked(fposmod(offset + 3.0, length))
	var tangent: Vector3 = next - point
	if tangent.length() < 0.0001:
		tangent = Vector3(0.0, 0.0, -1.0)
	tangent = tangent.normalized()
	var forward: Vector3 = tangent * dir
	var right: Vector3 = forward.cross(Vector3.UP).normalized()
	var local_pos: Vector3 = point + right * lane_offset
	global_position = path.to_global(local_pos)
	# look_at aims -Z at the target, which is the box's long axis.
	if (global_position + forward).distance_to(global_position) > 0.0001:
		look_at(global_position + forward, Vector3.UP)