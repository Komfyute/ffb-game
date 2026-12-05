extends SceneTree
## Packs the terrain materials the way Terrain3D wants them:
## <name>_albedo_height.png (RGB albedo, A height) and
## <name>_normal_rough.png (RGB OpenGL normal, A roughness), all one size.
##   godot --headless -s res://tools/assets/pack_terrain_textures.gd
## Each world picks its own Terrain3D texture ids (see TerrainSurfaces.keys
## in the world scene).
##   ... pack_terrain_textures.gd -- asphalt sidewalk   (only those)

const SIZE := 1024
const OUT := "res://assets/textures/terrain"
const SOURCES := [
	["grass", "res://assets/third_party/ambientcg/grass"],
	["gravel", "res://assets/third_party/ambientcg/gravel"],
	["forest_floor", "res://assets/third_party/polyhaven/forest_floor"],
	["rock", "res://assets/third_party/polyhaven/rock"],
	["dirt", "res://assets/third_party/polyhaven/dirt"],
	# City ground (Marina Bay): streets, pavements, plazas.
	["asphalt", "res://assets/textures/asphalt"],
	["sidewalk", "res://assets/textures/sidewalk"],
	["concrete", "res://assets/textures/concrete"],
]
## Pack only these names when given on the command line (after --).


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var only: PackedStringArray = OS.get_cmdline_user_args()
	for entry in SOURCES:
		var name: String = entry[0]
		if not only.is_empty() and not only.has(name):
			continue
		var dir: String = entry[1]
		var albedo := _load("%s/%s_albedo.jpg" % [dir, name])
		var height := _load("%s/%s_height.jpg" % [dir, name])
		var normal := _load("%s/%s_normal.jpg" % [dir, name])
		var rough := _load("%s/%s_roughness.jpg" % [dir, name])
		var ah: Image = Terrain3DUtil.pack_image(albedo, height, null, false, false, true, 0, 0)
		var nr: Image = Terrain3DUtil.pack_image(normal, rough, null, false, false, false, 0, 0)
		ah.save_png("%s/%s_albedo_height.png" % [OUT, name])
		nr.save_png("%s/%s_normal_rough.png" % [OUT, name])
		print("packed ", name)
	quit()


func _load(path: String) -> Image:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGBA8)
	img.resize(SIZE, SIZE, Image.INTERPOLATE_LANCZOS)
	return img
