extends SceneTree
## Checks that the Driving Park's road edges sit on the ground: walks every
## road path, steps sideways from the centre until the ray leaves the road,
## and measures how far the road's outer lip stands above the terrain right
## under it. A lip in the air shows as a floating road edge (and once was a
## 5 m drop at the bridge ends).
##   godot --headless --fixed-fps 60 -s res://tests/road_edge_tests.gd

const MAX_GAP := 0.5 # m: no lip higher than this above the ground
const MAX_GAPPY := 60 # samples (every 3 m on both sides) with a lip over 0.15 m


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var world: Node3D = load("res://scenes/world/driving_park.tscn").instantiate()
	root.add_child(world)
	for f in 10:
		await physics_frame
	var terrain: Node = world.find_children("*", "Terrain3D", true, false).front()
	var data: Object = terrain.get(&"data")
	var roads: Node = world.get_node("RoadManager")
	var space := world.get_world_3d().direct_space_state
	var worst := 0.0
	var worst_at := Vector3.ZERO
	var gappy := 0
	for path: Path3D in world.get_node("RoadPaths").get_children():
		var curve: Curve3D = path.curve
		var s := 0.0
		while s < curve.get_baked_length():
			var xf: Transform3D = path.global_transform * curve.sample_baked_with_rotation(s)
			s += 3.0
			var side := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z).normalized()
			for sgn in [-1.0, 1.0]:
				var lip_y := NAN
				var lip := Vector3.ZERO
				var off := 0.0
				while off < 14.0:
					var p: Vector3 = xf.origin + side * sgn * off
					off += 0.25
					var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3.UP * 20.0, p + Vector3.DOWN * 30.0))
					if hit.is_empty():
						break
					if hit.collider == terrain:
						if not is_nan(lip_y):
							var gap: float = lip_y - data.call(&"get_height", lip)
							if gap > 0.15:
								gappy += 1
							if gap > worst:
								worst = gap
								worst_at = lip
						break
					if not roads.is_ancestor_of(hit.collider):
						break # pavement or a prop
					lip_y = hit.position.y
					lip = p
	var ok := worst <= MAX_GAP and gappy <= MAX_GAPPY
	print("%s: road edges on the ground (worst lip %.2f m at (%.0f, %.0f), %d samples over 0.15 m)" % [
		"PASS" if ok else "FAIL", worst, worst_at.x, worst_at.z, gappy])
	if ok:
		print("Road edge tests passed")
	quit(0 if ok else 1)
