extends SceneTree
## Renders the driving park from a few fixed viewpoints (needs a display).
##   godot --resolution 1600x900 -s res://tools/world/screenshots.gd -- out_dir [conditions_id] [view] [low|medium|high] [park|marina]
## `view` is a name from VIEWS (Driving Park only), or an ad-hoc view
## "@x,z,h,tx,tz,th" whose heights h/th are metres above the ground.
## Views: driver's-eye in the city, country road, ring bridge, training pad,
## and an aerial overview. Writes stats_<conditions>.tsv with draw calls,
## primitives and GPU time per view (keep them low enough for integrated GPUs).

const VIEWS := {
	"city": [Vector3(80, 1.3, 135.5), Vector3(200, 1.0, 138.5)],
	"city_cross": [Vector3(130, 1.3, 151.5), Vector3(140, 1.0, 230)],
	"country": [Vector3(-300.5, 1.3, 95), Vector3(-320, 3.0, 0)],
	"descent": [Vector3(-262, 14.5, -392), Vector3(-185, 6, -450)],
	"ring_bridge": [Vector3(638, 2.3, -60), Vector3(640, 6.0, -230)],
	"pad": [Vector3(-585, 1.3, 292), Vector3(-410, 0.5, 240)],
	"pad_high": [Vector3(-620, 40, 340), Vector3(-480, 0, 245)],
	"city_air": [Vector3(60, 110, 60), Vector3(170, 0, 180)],
	"aerial": [Vector3(-200, 220, 520), Vector3(50, 0, -50)],
	# Heights above ground (third element true): close-ups of surfaces.
	"river": [Vector3(120, 4, -170), Vector3(200, -3, -215), true],
	"verge": [Vector3(-296, 5, 100), Vector3(-306, -1, 80), true],
	"forest_far": [Vector3(-560, 2, 150), Vector3(-300, 10, -150), true],
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "user://screenshots"
	var conditions_id: String = args[1] if args.size() > 1 else "dry"
	var only: String = args[2] if args.size() > 2 else ""
	# Optional 4th argument: graphics preset (low / medium / high), for this run only.
	var quality := (["low", "medium", "high"].find(args[3]) if args.size() > 3 else 2) as GraphicsQuality.Quality
	SurfaceResolver.conditions = load("res://resources/conditions/%s.tres" % conditions_id)
	DirAccess.make_dir_recursive_absolute(out)
	# Optional 5th argument: the world. Marina Bay has no named views: use "@...".
	var marina: bool = args.size() > 4 and args[4] == "marina"
	var world: Node3D = load("res://scenes/world/marina_bay/marina_bay.tscn" if marina else "res://scenes/world/driving_park.tscn").instantiate()
	root.add_child(world)
	GraphicsQuality.apply_viewport(root, quality)
	GraphicsQuality.apply_tree(world, quality)
	var camera := Camera3D.new()
	camera.fov = 70.0
	camera.far = 4000.0
	world.add_child(camera)
	camera.current = true
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	var stats: PackedStringArray = ["view\tdraw calls\tprimitives (k)\tGPU ms"]
	var views: Dictionary = VIEWS
	if only.begins_with("@"):
		var v: PackedFloat64Array = only.substr(1).split_floats(",")
		views = {"custom": [Vector3(v[0], v[2], v[1]), Vector3(v[3], v[5], v[4]), true]}
		only = ""
	var terrain: Node = world.find_children("*", "Terrain3D", true, false).front()
	for name in views:
		if only != "" and name != only:
			continue
		var view: Array = views[name]
		var eye: Vector3 = view[0]
		var target: Vector3 = view[1]
		if view.size() > 2 and view[2]:
			var data: Object = terrain.get(&"data")
			eye.y += data.call(&"get_height", eye)
			target.y += data.call(&"get_height", target)
		camera.position = eye
		camera.look_at(target)
		var gpu_ms: float = 0.0
		for f in 45:
			await process_frame
			if f >= 25:
				gpu_ms += RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()) / 20.0
		stats.append("%s\t%d\t%d\t%.2f" % [name,
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
			RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000,
			gpu_ms])
		var path := "%s/%s_%s.jpg" % [out, name, conditions_id]
		root.get_texture().get_image().save_jpg(path, 0.9)
		print("saved ", path)
	var log := FileAccess.open("%s/stats_%s.tsv" % [out, conditions_id], FileAccess.WRITE)
	log.store_string("\n".join(stats) + "\n")
	log.close()
	print("\n".join(stats))
	quit()
