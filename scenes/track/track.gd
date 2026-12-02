@tool
class_name RaceTrack
extends Path3D
## Flat road and guardrails built along the closed curve, with collision.
## The curve runs in the race direction and its first point is the
## start/finish line. Meshes are generated, not saved in the scene.

@export var width: float = 12.0:
	set(value):
		width = value
		_rebuild()
@export var wall_height: float = 1.0:
	set(value):
		wall_height = value
		_rebuild()
@export var wall_thickness: float = 0.4:
	set(value):
		wall_thickness = value
		_rebuild()
## Distance between cross-sections along the centre line (m).
@export var step: float = 1.0:
	set(value):
		step = maxf(value, 0.1)
		_rebuild()
@export var road_material: Material
@export var wall_material: Material
## Placed this far behind the start line, facing the race direction.
@export var car: Node3D
@export var start_distance: float = 15.0
## Turned to look the same way as the car at the start.
@export var camera_origin: Node3D

var _built: Node3D


func _ready() -> void:
	if Engine.is_editor_hint() and curve != null:
		curve.changed.connect(_rebuild)
	_rebuild()
	if Engine.is_editor_hint():
		return
	var start := start_transform(start_distance)
	if car != null:
		car.global_transform = start.translated_local(Vector3.UP * 0.1)
	if camera_origin != null:
		camera_origin.global_transform = start


## Transform on the centre line, `distance` metres before the start line:
## -Z looks along the race direction, +X to the right.
func start_transform(distance: float) -> Transform3D:
	var length := curve.get_baked_length()
	return global_transform * curve.sample_baked_with_rotation(fposmod(-distance, length), true)


func _rebuild() -> void:
	if not is_node_ready() or curve == null or curve.point_count < 3:
		return
	if _built != null:
		_built.free()
	_built = Node3D.new()
	_built.name = "Built"
	add_child(_built, false, Node.INTERNAL_MODE_BACK)

	var length := curve.get_baked_length()
	var count := maxi(int(length / step), 3)
	var centres := PackedVector3Array()
	var rights := PackedVector3Array()
	for i in count:
		var t := curve.sample_baked_with_rotation(length * i / count, true)
		centres.append(t.origin)
		rights.append(t.basis.x.normalized())

	var half := width * 0.5
	var road := _strip(centres, rights, -half, 0.0, half, 0.0, Vector3.UP)
	var walls := ArrayMesh.new()
	for side: float in [-1.0, 1.0]:
		var face := half * side
		var back := (half + wall_thickness) * side
		# Road-side face, top, back face.
		_strip(centres, rights, face, 0.0, face, wall_height, Vector3.ZERO, -side, walls)
		_strip(centres, rights, face, wall_height, back, wall_height, Vector3.UP, 0.0, walls)
		_strip(centres, rights, back, wall_height, back, 0.0, Vector3.ZERO, side, walls)

	for mesh_and_material: Array in [[road, road_material], [walls, wall_material]]:
		var mesh: ArrayMesh = mesh_and_material[0]
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.material_override = mesh_and_material[1]
		_built.add_child(instance)
		var body := StaticBody3D.new()
		var shape := CollisionShape3D.new()
		shape.shape = mesh.create_trimesh_shape()
		body.add_child(shape)
		_built.add_child(body)


## Adds one ribbon to `mesh` (a new one when null), from the cross-section
## point (x0, y0) to (x1, y1), where x is the offset along each right vector.
## The normal is `up`, or right * normal_side when up is zero.
func _strip(centres: PackedVector3Array, rights: PackedVector3Array, x0: float, y0: float,
		x1: float, y1: float, up: Vector3, normal_side: float = 0.0, mesh: ArrayMesh = null) -> ArrayMesh:
	var count := centres.size()
	# Front faces are clockwise in Godot: the face normal of (a, b, c) is
	# (c - a) x (b - a). Wind every quad so that it faces the normal.
	var across := rights[0] * (x1 - x0) + Vector3.UP * (y1 - y0)
	var along := centres[1] - centres[0]
	var normal0 := up if up != Vector3.ZERO else rights[0] * normal_side
	var flip := across.cross(along).dot(normal0) < 0.0
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for i in count:
		var c := centres[i]
		var r := rights[i]
		vertices.append(c + r * x0 + Vector3.UP * y0)
		vertices.append(c + r * x1 + Vector3.UP * y1)
		var n := up if up != Vector3.ZERO else r * normal_side
		normals.append(n)
		normals.append(n)
		var a := i * 2
		var b := ((i + 1) % count) * 2
		if flip:
			indices.append_array([a, a + 1, b, a + 1, b + 1, b])
		else:
			indices.append_array([a, b, a + 1, a + 1, b, b + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	if mesh == null:
		mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
