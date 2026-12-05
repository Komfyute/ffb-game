@tool
class_name BoxSurfaceZone
extends SurfaceZone
## A rectangular surface patch, oriented with the node. `size` is the footprint
## in metres (x = width, y = length along local -Z); the zone also extends
## `height` metres up and down.

@export var size: Vector2 = Vector2(6.0, 10.0):
	set(value):
		size = value
		if is_inside_tree():
			rebuild()

var _inverse: Transform3D


func _rebuild() -> void:
	_inverse = global_transform.affine_inverse()
	var half := Vector3(size.x * 0.5, height, size.y * 0.5)
	var box := AABB(-half, half * 2.0)
	bounds = global_transform * box


func _weight_at(point: Vector3) -> float:
	var local: Vector3 = _inverse * point
	if absf(local.y) > height:
		return 0.0
	var inside_x: float = size.x * 0.5 - absf(local.x)
	var inside_z: float = size.y * 0.5 - absf(local.z)
	return _feather_weight(minf(inside_x, inside_z))
