@tool
class_name GuardrailRun
extends Path3D
## A guardrail along this path: rail sections drawn with one MultiMesh and a
## handful of box colliders (one per straight-enough stretch), rebuilt whenever
## the curve changes. Edit the curve in the editor like any Path3D.

@export var section_mesh: Mesh:
	set(value):
		section_mesh = value
		_queue_rebuild()
## Length of one rail section along its local X axis (m).
@export var section_length: float = 2.0:
	set(value):
		section_length = maxf(value, 0.2)
		_queue_rebuild()
## Rail height and depth for the colliders (m).
@export var rail_height: float = 0.8
@export var rail_depth: float = 0.3
## Longest collider box (m); curves get shorter ones.
@export var collider_length: float = 12.0

var _pending := false


func _ready() -> void:
	if not curve_changed.is_connected(_queue_rebuild):
		curve_changed.connect(_queue_rebuild)
	_rebuild()


func _queue_rebuild() -> void:
	if _pending or not is_inside_tree():
		return
	_pending = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_pending = false
	for child in get_children():
		if child.has_meta(&"_generated"):
			child.free()
	if curve == null or section_mesh == null or curve.get_baked_length() < section_length:
		return
	var length: float = curve.get_baked_length()
	var count: int = int(length / section_length)
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = section_mesh
	multimesh.instance_count = count
	for i in count:
		multimesh.set_instance_transform(i, _frame((i + 0.5) * section_length))
	var visual := MultiMeshInstance3D.new()
	visual.name = "Sections"
	visual.multimesh = multimesh
	visual.visibility_range_end = 350.0
	visual.visibility_range_end_margin = 30.0
	visual.set_meta(&"_generated", true)
	add_child(visual)

	var body := StaticBody3D.new()
	body.name = "Body"
	body.set_meta(&"_generated", true)
	body.set_meta(&"kind", "wall")
	add_child(body)
	var start: float = 0.0
	while start < length - 0.5:
		var end: float = minf(start + collider_length, length)
		# Shorten the box while the rail bends more than ~4 degrees over it.
		while end - start > 2.0 and _frame(start).basis.x.angle_to(_frame(end).basis.x) > 0.07:
			end = start + (end - start) * 0.5
		var a: Vector3 = _frame(start).origin
		var b: Vector3 = _frame(end).origin
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(a.distance_to(b) + 0.2, rail_height, rail_depth)
		shape.shape = box
		var along: Vector3 = (b - a).normalized()
		shape.transform = Transform3D(Basis(along, Vector3.UP, along.cross(Vector3.UP)).orthonormalized(), (a + b) * 0.5 + Vector3.UP * rail_height * 0.5)
		body.add_child(shape)
		start = end


## Transform of a rail section centred at distance `s`: local X along the path.
func _frame(s: float) -> Transform3D:
	var t: Transform3D = curve.sample_baked_with_rotation(clampf(s, 0.0, curve.get_baked_length()), false, false)
	var forward: Vector3 = -t.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 1e-6 else Vector3.RIGHT
	return Transform3D(Basis(forward, Vector3.UP, forward.cross(Vector3.UP)), t.origin)
