@tool
class_name PropColliders
extends StaticBody3D
## Collision for props drawn by the Terrain3D instancer (which has none):
## one static body holding a shape per prop, built from compact arrays so
## hundreds of props stay out of the scene tree while cars still hit them.
## The world builder fills these for what it places; props painted later in
## the editor have no collision unless added here.

## Upright cylinders: x, y, z of the base centre, w = radius.
@export var cylinders: PackedVector4Array:
	set(value):
		cylinders = value
		_queue_rebuild()
@export var cylinder_height: float = 4.0
## Boxes, 7 floats each: x, y, z of the base centre, yaw, size x, size y, size z.
@export var boxes: PackedFloat32Array:
	set(value):
		boxes = value
		_queue_rebuild()

var _shapes: Dictionary = {} # size key -> Shape3D
var _pending := false


func _ready() -> void:
	_rebuild()


func _queue_rebuild() -> void:
	if is_inside_tree() and not _pending:
		_pending = true
		_rebuild.call_deferred()


func _rebuild() -> void:
	_pending = false
	PhysicsServer3D.body_clear_shapes(get_rid())
	for c in cylinders:
		var radius: float = snappedf(c.w, 0.05)
		var shape: CylinderShape3D = _shape(Vector3(radius, cylinder_height, 0.0), func():
			var s := CylinderShape3D.new()
			s.radius = radius
			s.height = cylinder_height
			return s)
		var xform := Transform3D(Basis(), Vector3(c.x, c.y + cylinder_height * 0.5, c.z))
		PhysicsServer3D.body_add_shape(get_rid(), shape.get_rid(), xform)
	for i in range(0, boxes.size() - 6, 7):
		var size := Vector3(boxes[i + 4], boxes[i + 5], boxes[i + 6]).snappedf(0.05)
		var shape: BoxShape3D = _shape(size, func():
			var s := BoxShape3D.new()
			s.size = size
			return s)
		var xform := Transform3D(Basis(Vector3.UP, boxes[i + 3]), Vector3(boxes[i], boxes[i + 1] + size.y * 0.5, boxes[i + 2]))
		PhysicsServer3D.body_add_shape(get_rid(), shape.get_rid(), xform)


func _shape(key: Vector3, make: Callable) -> Shape3D:
	if not _shapes.has(key):
		_shapes[key] = make.call()
	return _shapes[key]
