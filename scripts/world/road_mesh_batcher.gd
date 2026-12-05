class_name RoadMeshBatcher
extends Node3D
## Draws a Road Generator network in a few large batches instead of one draw
## per segment: when the game starts (and after any rebuild), every road mesh
## under `roads` is merged, by material, into chunks of `chunk_size` metres
## and the segments' own meshes are hidden. Collision stays on the segments.
## Roads are flat, so the batches don't cast shadows (they still receive them).
## Does nothing in the editor, where the segments must stay live for editing.

@export var roads: Node3D
@export var chunk_size: float = 256.0
@export var cast_shadows: bool = false

var _pending := false


func _ready() -> void:
	if Engine.is_editor_hint() or roads == null:
		return
	for container in roads.find_children("*", "Node3D", true, false):
		if container.has_signal(&"on_road_updated"):
			container.connect(&"on_road_updated", _queue_rebatch.unbind(1))
	_queue_rebatch()


func _queue_rebatch() -> void:
	if _pending:
		return
	_pending = true
	_rebatch.call_deferred()


func _rebatch() -> void:
	_pending = false
	for child in get_children():
		child.free()
	# chunk key -> material -> SurfaceTool
	var chunks: Dictionary = {}
	var inverse: Transform3D = global_transform.affine_inverse()
	for mi: MeshInstance3D in roads.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var to_local: Transform3D = inverse * mi.global_transform
		var centre: Vector3 = mi.global_transform * mi.get_aabb().get_center()
		var key := Vector2i(floori(centre.x / chunk_size), floori(centre.z / chunk_size))
		var by_material: Dictionary = chunks.get_or_add(key, {})
		for s in mi.mesh.get_surface_count():
			var material: Material = mi.get_active_material(s)
			if not by_material.has(material):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				by_material[material] = st
			(by_material[material] as SurfaceTool).append_from(mi.mesh, s, to_local)
		mi.visible = false
	for key in chunks:
		var mesh := ArrayMesh.new()
		for material in chunks[key]:
			var st: SurfaceTool = chunks[key][material]
			st.commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, material)
		var batch := MeshInstance3D.new()
		batch.name = "Batch_%d_%d" % [key.x, key.y]
		batch.mesh = mesh
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(batch)
