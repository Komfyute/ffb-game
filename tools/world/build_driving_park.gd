extends SceneTree
## Builds scenes/world/driving_park.tscn from tools/world/layout.gd with
## tools/world/world_builder.gd (Terrain3D + Road Generator + prop scenes); the
## road network is baked into plain meshes and colliders before saving.
##   godot --headless -s res://tools/world/build_driving_park.gd
## Terrain data and terrain assets go to scenes/world/driving_park/; the
## heavy generated resources (meshes, curves, collision shapes) are saved as
## binary files under scenes/world/driving_park/res/, keeping the scene small.

const Builder := preload("res://tools/world/world_builder.gd")
const SCENE_PATH := "res://scenes/world/driving_park.tscn"
const DATA_DIR := "res://scenes/world/driving_park"
## Generated resource types saved to their own files instead of inline.
const EXTERNAL := ["ArrayMesh", "Curve3D", "Shape3D"]


func _initialize() -> void:
	_build.call_deferred(Builder.new(), SCENE_PATH, DATA_DIR)


## Builds a world with `builder` (build_world(data_dir, tree_root)) and saves
## it to `scene_path`, its generated resources under `data_dir`/res. Other
## world build scripts (tools/marina_bay) extend this one.
func _build(builder: Object, scene_path: String, data_dir: String) -> void:
	var res_dir: String = data_dir + "/res"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(data_dir))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://resources/materials"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(res_dir))
	for folder in [data_dir, res_dir]:
		var dir := DirAccess.open(folder)
		for file in dir.get_files():
			if file.ends_with(".res"):
				dir.remove(file)
	var started: int = Time.get_ticks_msec()
	var world: Node3D = builder.build_world(data_dir, root)
	await process_frame
	await process_frame
	if builder.has_method(&"bake_roads"):
		builder.bake_roads()
	print("  externalised %d resources" % _externalise(world, res_dir))
	var packed := PackedScene.new()
	var error: int = packed.pack(world)
	if error != OK:
		push_error("pack failed: %d" % error)
		quit(1)
		return
	error = ResourceSaver.save(packed, scene_path)
	print("world saved: %s (%s) in %.0f s" % [scene_path, error_string(error), (Time.get_ticks_msec() - started) / 1000.0])
	world.queue_free()
	await process_frame
	quit(0 if error == OK else 1)


## Saves every generated mesh, curve and shape the scene owns to `res_dir` and
## points it there, so the scene refers to the files instead of inlining them.
func _externalise(world: Node, res_dir: String) -> int:
	var saved: Dictionary = {}
	var nodes: Array[Node] = [world]
	nodes.append_array(world.find_children("*", "", true, true))
	for node in nodes:
		if node != world and node.owner != world:
			continue
		for prop in node.get_property_list():
			if prop.type != TYPE_OBJECT or not (prop.usage & PROPERTY_USAGE_STORAGE):
				continue
			var res: Resource = node.get(prop.name) as Resource
			if res == null or saved.has(res) or not _is_external_type(res):
				continue
			if res.resource_path != "" and not res.resource_path.contains("::"):
				continue
			var stem: String = str(world.get_path_to(node)).replace("/", "_").replace(".", "_").to_snake_case()
			var path := "%s/%s_%s.res" % [res_dir, stem, prop.name]
			ResourceSaver.save(res, path, ResourceSaver.FLAG_COMPRESS)
			res.take_over_path(path)
			saved[res] = path
	return saved.size()


func _is_external_type(res: Resource) -> bool:
	for type in EXTERNAL:
		if res.is_class(type):
			return true
	return false
