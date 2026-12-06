extends SceneTree
## Wraps every optimised model (assets/models/<name>/<name>.res) in a reusable
## scene under scenes/props/: a MeshInstance3D with a visibility range sized to
## the object, and (where it matters for driving) a StaticBody3D with a simple
## collider. Trees get their impostor as the far LOD and wind-swayed leaves.
## The scenes are ordinary .tscn files: edit them freely afterwards; rerun
## only to regenerate from scratch.
##   godot --headless -s res://tools/world/make_prop_scenes.gd [-- name ...]
## With names, only those scenes are regenerated.

const MODELS := "res://assets/models"
const OUT := "res://scenes/props"
const FOLIAGE := preload("res://assets/shaders/foliage.gdshader")

## name: [collider, visibility end (m), cast shadows]
## collider: "box" (AABB), "pole:<radius>" (vertical cylinder at the origin), "" (none)
const PROPS := {
	"street_lamp": ["pole:0.12", 400.0, true],
	"traffic_light": ["pole:0.14", 400.0, true],
	"sign_speed": ["pole:0.04", 250.0, true],
	"sign_warning": ["pole:0.05", 250.0, true],
	"sign_gantry": ["", 900.0, true],
	"guardrail": ["box", 300.0, true],
	"guardrail_end": ["box", 200.0, true],
	"road_barrier": ["box", 250.0, true],
	"traffic_cone": ["box", 150.0, true],
	"power_box": ["box", 120.0, true],
	"trash_can": ["box", 100.0, true],
	"rock_a": ["box", 400.0, true],
	"rock_b": ["box", 300.0, true],
	"shrub": ["", 120.0, false],
	"bench": ["box", 90.0, true],
	"fire_hydrant": ["pole:0.15", 70.0, true],
	"utility_box": ["box", 90.0, true],
	"planter": ["box", 90.0, true],
	"mailbox": ["pole:0.08", 80.0, true],
	"billboard": ["box", 900.0, true],
	"fence_wood": ["box", 160.0, true],
	"hay_bale": ["box", 200.0, true],
	"power_pole": ["pole:0.15", 600.0, true],
}
## Ground clutter (drawn by the Terrain3D instancer; the builder adds
## colliders for the ones near roads): name: [collider, view end, shadows].
const NATURE := {
	"stump": ["pole:0.4", 90.0, true],
	"log": ["box", 110.0, true],
	"rock_moss_a": ["box", 220.0, true],
	"rock_moss_b": ["box", 220.0, true],
	"boulder": ["box", 220.0, true],
	"fern": ["", 40.0, false],
	"shrub_b": ["", 120.0, true],
	"dandelion": ["", 30.0, false],
}
## Palms (Marina Bay): id -> [trunk radius (m), view distance (m)]. One mesh
## (Godot's automatic LODs simplify it with distance); fronds get the foliage
## shader (wind, light through the leaves).
const PALMS := {"palm_a": [0.25, 450.0], "palm_bent": [0.22, 450.0]}
const BUILDINGS := ["apartment_tall", "office_concrete", "office_glass", "office_white", "office_dark",
	"office_flat", "office_modern", "office_low", "house_modern", "house_small", "house_onestory", "house_wood",
	"tower_glass", "tower_slim", "tower_blue", "tower_bands", "tower_res_a", "tower_res_b"]
const TREES := {
	# id: [trunk radius (m) or 0 for no collider, LOD switch distance (m)]
	"oak_a": [0.3, 70.0], "oak_b": [0.3, 70.0], "ash_a": [0.3, 70.0], "aspen_a": [0.2, 70.0],
	"pine_a": [0.25, 70.0], "pine_b": [0.25, 70.0], "pine_c": [0.35, 80.0], "bush_a": [0.0, 40.0],
}


func _initialize() -> void:
	var only := OS.get_cmdline_user_args()
	var want := func(name: String) -> bool: return only.is_empty() or name in only
	for name in PROPS:
		if want.call(name):
			var spec: Array = PROPS[name]
			_save(_prop(name, spec[0], spec[1], spec[2]), "%s/street/%s.tscn" % [OUT, name])
	for name in NATURE:
		if want.call(name):
			var spec: Array = NATURE[name]
			_save(_prop(name, spec[0], spec[1], spec[2]), "%s/nature/%s.tscn" % [OUT, name])
	for name in BUILDINGS:
		if want.call(name):
			# Towers are the skyline: drawn out to where the haze hides them.
			var view_end: float = 3000.0 if name.begins_with("tower_") else 1500.0
			_save(_with_occluder(_prop(name, "box", view_end, true)), "%s/buildings/%s.tscn" % [OUT, name])
	for id in TREES:
		if want.call(id):
			_save(_tree(id, TREES[id][0], TREES[id][1]), "%s/trees/%s.tscn" % [OUT, id])
	for id in PALMS:
		if want.call(id):
			_save(_palm(id, PALMS[id][0], PALMS[id][1]), "%s/trees/%s.tscn" % [OUT, id])
	if want.call("grass_clump"):
		_save(_grass_clump(), "%s/ground/grass_clump.tscn" % OUT)
	quit()


## Buildings hide what is behind them (occlusion culling): a box a little
## inside the model, so balconies, glass and roof edges never over-hide.
func _with_occluder(building: Node3D) -> Node3D:
	var aabb: AABB = (building.get_node("Mesh") as MeshInstance3D).mesh.get_aabb()
	var occluder := OccluderInstance3D.new()
	occluder.name = "Occluder"
	var box := BoxOccluder3D.new()
	box.size = aabb.size * Vector3(0.85, 0.9, 0.85)
	occluder.occluder = box
	occluder.position = Vector3(aabb.get_center().x, aabb.position.y + box.size.y * 0.5, aabb.get_center().z)
	building.add_child(occluder)
	return building


func _prop(name: String, collider: String, view_end: float, shadows: bool) -> Node3D:
	var mesh: Mesh = load("%s/%s/%s.res" % [MODELS, name, name])
	var root: Node3D = StaticBody3D.new() if collider != "" else Node3D.new()
	root.name = name.to_pascal_case()
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	mi.visibility_range_end = view_end
	mi.visibility_range_end_margin = view_end * 0.1
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	if collider == "box":
		var aabb := mesh.get_aabb()
		var shape := CollisionShape3D.new()
		shape.name = "Collider"
		var box := BoxShape3D.new()
		box.size = aabb.size
		shape.shape = box
		shape.position = aabb.get_center()
		root.add_child(shape)
	elif collider.begins_with("pole:"):
		var aabb := mesh.get_aabb()
		var shape := CollisionShape3D.new()
		shape.name = "Collider"
		var cyl := CylinderShape3D.new()
		cyl.radius = float(collider.get_slice(":", 1))
		cyl.height = aabb.size.y
		shape.shape = cyl
		shape.position = Vector3(0, aabb.size.y * 0.5, 0)
		root.add_child(shape)
	return root


func _tree(id: String, trunk_radius: float, lod_distance: float) -> Node3D:
	var mesh: Mesh = load("%s/trees/%s.res" % [MODELS, id])
	var impostor: Mesh = load("%s/trees/%s_impostor.res" % [MODELS, id])
	var root: Node3D = StaticBody3D.new() if trunk_radius > 0.0 else Node3D.new()
	root.name = id.to_pascal_case()
	# Terrain3D's instancer reads MeshInstance3D children in order as LODs.
	var near := MeshInstance3D.new()
	near.name = "LOD0"
	near.mesh = mesh
	near.visibility_range_end = lod_distance
	near.visibility_range_end_margin = 10.0
	near.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	near.mesh = _with_material(mesh, 1, _leaf_material(mesh.surface_get_material(1), false, mesh.get_aabb()), "trees/meshes/%s.res" % id)
	root.add_child(near)
	var far := MeshInstance3D.new()
	far.name = "LOD1"
	far.mesh = impostor
	far.visibility_range_begin = lod_distance
	far.visibility_range_begin_margin = 10.0
	far.visibility_range_end = 500.0
	far.visibility_range_end_margin = 50.0
	far.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	# Flat cards cast wrong (and costly) shadows; the full tree casts up close.
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	far.mesh = _with_material(impostor, 0, _leaf_material(impostor.surface_get_material(0), true, mesh.get_aabb()), "trees/meshes/%s_impostor.res" % id)
	root.add_child(far)
	if trunk_radius > 0.0:
		var shape := CollisionShape3D.new()
		shape.name = "Trunk"
		var cyl := CylinderShape3D.new()
		cyl.radius = trunk_radius
		cyl.height = 4.0
		shape.shape = cyl
		shape.position = Vector3(0, 2.0, 0)
		root.add_child(shape)
	return root


func _palm(id: String, trunk_radius: float, view_end: float) -> Node3D:
	var mesh: Mesh = load("%s/%s/%s.res" % [MODELS, id, id])
	var root := StaticBody3D.new()
	root.name = id.to_pascal_case()
	var copy: ArrayMesh = mesh.duplicate()
	for i in copy.get_surface_count():
		var source: Material = copy.surface_get_material(i)
		if source is BaseMaterial3D and (source as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			var leaf := _leaf_material(source, false, mesh.get_aabb())
			leaf.set_shader_parameter(&"crown_occlusion", 0.35) # open fronds: little self-shade
			leaf.set_shader_parameter(&"wind_strength", 0.2)
			copy.surface_set_material(i, leaf)
	var full := "%s/trees/meshes/%s.res" % [OUT, id]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(full.get_base_dir()))
	ResourceSaver.save(copy, full)
	var mi := MeshInstance3D.new()
	mi.name = "LOD0"
	mi.mesh = load(full)
	mi.visibility_range_end = view_end
	mi.visibility_range_end_margin = view_end * 0.1
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	root.add_child(mi)
	var shape := CollisionShape3D.new()
	shape.name = "Trunk"
	var cyl := CylinderShape3D.new()
	cyl.radius = trunk_radius
	cyl.height = 4.0
	shape.shape = cyl
	shape.position = Vector3(0, 2.0, 0)
	root.add_child(shape)
	return root


## Ground cover: three crossed cards carrying the grass card texture
## (tools/assets/grass_card.py), normals pointing up so the clump is lit like
## the ground it grows from. Near the camera only, no shadows.
func _grass_clump() -> Node3D:
	const WIDTH := 1.0
	const HEIGHT := 0.38 # the card texture's aspect (1024 x 384 over 1 m)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var dir := Vector3(cos(k * PI / 3.0), 0, sin(k * PI / 3.0)) * WIDTH * 0.5
		var corners := [[-dir, Vector2(0, 1)], [dir, Vector2(1, 1)], [dir + Vector3.UP * HEIGHT, Vector2(1, 0)], [-dir + Vector3.UP * HEIGHT, Vector2(0, 0)]]
		for i in [0, 1, 2, 0, 2, 3]:
			st.set_normal(Vector3.UP)
			st.set_uv(corners[i][1])
			st.add_vertex(corners[i][0])
	var mesh := st.commit()
	var root := Node3D.new()
	root.name = "GrassClump"
	var mi := MeshInstance3D.new()
	mi.name = "LOD0"
	mi.mesh = mesh
	mi.visibility_range_end = 45.0
	mi.visibility_range_end_margin = 10.0
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = FOLIAGE
	mat.set_shader_parameter(&"albedo_texture", load("res://assets/textures/foliage/grass_card.png"))
	mat.set_shader_parameter(&"tint", Color(0.66, 0.7, 0.6))
	mat.set_shader_parameter(&"impostor", true)
	mat.set_shader_parameter(&"alpha_cutoff", 0.35)
	mat.set_shader_parameter(&"wind_strength", 3.0)
	mat.set_shader_parameter(&"crown_center_y", 0.45)
	mat.set_shader_parameter(&"crown_radius", 0.45)
	mat.set_shader_parameter(&"crown_occlusion", 0.0)
	mat.set_shader_parameter(&"snow_burial", 1.0)
	mat.set_shader_parameter(&"backlight_color", Color(0.12, 0.15, 0.05))
	mi.mesh = _with_material(mesh, 0, mat, "ground/meshes/grass_clump.res")
	root.add_child(mi)
	return root


## A copy of `mesh` with `material` on `surface`, saved under scenes/props.
## Materials live in the mesh (not as overrides on the MeshInstance3D) because
## Terrain3D's instancer draws the scene's meshes and ignores node overrides.
func _with_material(mesh: Mesh, surface: int, material: Material, path: String) -> Mesh:
	var copy: ArrayMesh = mesh.duplicate()
	copy.surface_set_material(surface, material)
	var full := "%s/%s" % [OUT, path]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(full.get_base_dir()))
	ResourceSaver.save(copy, full, ResourceSaver.FLAG_COMPRESS)
	return load(full)


func _leaf_material(source: Material, impostor: bool, bounds: AABB) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FOLIAGE
	# The crown fills roughly the upper two thirds of the tree.
	mat.set_shader_parameter(&"crown_center_y", bounds.position.y + bounds.size.y * 0.62)
	mat.set_shader_parameter(&"crown_radius", maxf(maxf(bounds.size.x, bounds.size.z) * 0.5, bounds.size.y * 0.3))
	if source is BaseMaterial3D:
		mat.set_shader_parameter(&"albedo_texture", (source as BaseMaterial3D).albedo_texture)
		var c: Color = (source as BaseMaterial3D).albedo_color
		mat.set_shader_parameter(&"tint", Color(c.r, c.g, c.b))
	mat.set_shader_parameter(&"impostor", impostor)
	if impostor:
		mat.set_shader_parameter(&"wind_strength", 0.04)
		mat.set_shader_parameter(&"alpha_cutoff", 0.4)
		# The card was rendered under a bright sky (lighting baked in); the game
		# lights it again, so pull it back to the full tree's brightness.
		var c: Color = (source as BaseMaterial3D).albedo_color if source is BaseMaterial3D else Color.WHITE
		mat.set_shader_parameter(&"tint", Color(c.r * 0.62, c.g * 0.62, c.b * 0.62))
		mat.set_shader_parameter(&"backlight_color", Color(0.12, 0.15, 0.06))
	return mat


func _save(node: Node, path: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	for child in node.get_children():
		child.owner = node
	var packed := PackedScene.new()
	packed.pack(node)
	var err := ResourceSaver.save(packed, path)
	print("saved ", path, " ", err)
	node.free()
