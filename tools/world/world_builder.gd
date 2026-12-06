extends "res://tools/world/road_network.gd"
## Builds the Driving Park as an editor-friendly scene from the level design in
## tools/world/layout.gd:
##
## - Terrain3D: sculpted heightmap (hills, river channel, embankments under
##   the roads) and painted textures (grass, gravel verges, forest floor,
##   rock on steep slopes, dirt banks). Forests are Terrain3D instances.
## - Road Generator: one RoadContainer with RoadPoints along every road and a
##   RoadIntersection at every junction, drawn with the road shader, then
##   baked (bake_roads): the saved scene holds plain meshes and colliders.
## - City blocks: kerbed pavement slabs with buildings, street lamps, street
##   trees and traffic lights as scene instances.
## - Guardrails along bridges and embankments (GuardrailRun paths).
## - Routes, hazard spots, the training pad and the spawn as before.
##
## Everything is an ordinary node with a real transform: move, add or delete
## things in the editor afterwards. Re-running the builder overwrites the scene.

## Where the sun is in sky_clear.hdr, as the light's rotation (measured from
## the sun disc in Godot's panorama: azimuth 214.3 deg from -Z towards +X,
## elevation 47.6 deg). Shadows must fall away from the sun the sky shows.
const HDRI_SUN_ROTATION := Vector3(-47.55, -34.35, 0)

const TERRAIN_REGION := 512
const TERRAIN_ORIGIN := Vector2i(-1024, -1024)
const TERRAIN_SIZE := 2048
const TERRAIN_TEXTURES := ["grass", "gravel", "forest_floor", "rock", "dirt"]
## Albedo multipliers bringing the scanned textures to one consistent, natural palette.
const TERRAIN_TINTS := {"grass": Color(0.74, 0.74, 0.86), "dirt": Color(0.68, 0.66, 0.66), "gravel": Color(0.9, 0.9, 0.9)}
enum Tex { GRASS, GRAVEL, FOREST, ROCK, DIRT }
## Instancer mesh assets: id -> [prop scene, near range (m), impostor range (m)
## or 0, casts shadows]. Each kind costs a draw call per instancer cell in view,
## so the short-range kinds (flowers, ferns) only draw around the camera.
const INSTANCED := {
	"pine_a": ["trees/pine_a", 70.0, 500.0, true],
	"pine_c": ["trees/pine_c", 70.0, 500.0, true],
	"pine_b": ["trees/pine_b", 70.0, 500.0, true],
	"oak_a": ["trees/oak_a", 70.0, 500.0, true],
	"aspen_a": ["trees/aspen_a", 70.0, 500.0, true],
	"ash_a": ["trees/ash_a", 70.0, 500.0, true],
	"oak_b": ["trees/oak_b", 70.0, 500.0, true],
	"bush_a": ["trees/bush_a", 40.0, 0.0, true],
	"fern": ["nature/fern", 40.0, 0.0, false],
	"dandelion": ["nature/dandelion", 30.0, 0.0, false],
	"shrub_b": ["nature/shrub_b", 120.0, 0.0, true],
	"stump": ["nature/stump", 90.0, 0.0, true],
	"log": ["nature/log", 110.0, 0.0, true],
	"rock_moss_a": ["nature/rock_moss_a", 220.0, 0.0, true],
	"rock_moss_b": ["nature/rock_moss_b", 220.0, 0.0, true],
	"boulder": ["nature/boulder", 220.0, 0.0, true],
	"rock_a": ["street/rock_a", 500.0, 0.0, true],
	"rock_b": ["street/rock_b", 500.0, 0.0, true],
	"bench": ["street/bench", 90.0, 0.0, true],
	"trash_can": ["street/trash_can", 80.0, 0.0, true],
	"planter": ["street/planter", 90.0, 0.0, true],
	"fire_hydrant": ["street/fire_hydrant", 70.0, 0.0, true],
	"utility_box": ["street/utility_box", 90.0, 0.0, true],
	"power_pole": ["street/power_pole", 600.0, 0.0, true],
	"fence_wood": ["street/fence_wood", 160.0, 0.0, true],
	"hay_bale": ["street/hay_bale", 200.0, 0.0, true],
	"mailbox": ["street/mailbox", 80.0, 0.0, true],
	"power_box": ["street/power_box", 70.0, 0.0, true],
	"weeds": ["street/shrub", 35.0, 0.0, false],
	"road_barrier": ["street/road_barrier", 180.0, 0.0, true],
	"traffic_cone": ["street/traffic_cone", 80.0, 0.0, true],
}
const RIVER_WATER_Y := -1.6
const CURB := 0.15

const WORLD_CONDITIONS := preload("res://scripts/world/world_conditions.gd")
const ROAD_SHADER := preload("res://assets/shaders/road.gdshader")
const WATER_SHADER := preload("res://assets/shaders/water.gdshader")
const GUARDRAIL_RUN := preload("res://scripts/world/guardrail_run.gd")
const TERRAIN_SURFACES := preload("res://scripts/surface/terrain_surfaces.gd")
const PROPS := "res://scenes/props"

## Lanes per side, shoulder width, gutter profile per road kind.
const ROAD_STYLE := {
	"ring": {"shoulder": 2.0, "gutter": Vector2(1.5, -0.35)},
	"country": {"shoulder": 0.8, "gutter": Vector2(1.2, -0.3)},
	"access": {"shoulder": 0.8, "gutter": Vector2(1.0, -0.2)},
	"city": {"shoulder": 0.5, "gutter": Vector2(0.3, -0.05)},
}
## Hills (centre x, z, height, radius) shaping the countryside.
const HILLS := [
	[-420.0, -40.0, 7.0, 120.0], [-330.0, -390.0, 13.0, 150.0], [-120.0, -470.0, 6.0, 120.0],
	[150.0, -400.0, 10.0, 220.0], [520.0, -420.0, 8.0, 160.0], [-720.0, 300.0, 12.0, 200.0],
	[720.0, 300.0, 10.0, 180.0], [100.0, 540.0, 9.0, 200.0],
]

var data_dir: String
var _heights := PackedFloat32Array()
var _control := PackedFloat32Array()
var _road_d := PackedFloat32Array() # distance to the nearest road edge (m), INF far away
var _road_y := PackedFloat32Array() # height of that road
var _bridge := PackedByteArray() # 1 under a bridge deck
var _road_gutter := PackedVector2Array() # that road's gutter profile (width, drop)
## Everything drawn by the Terrain3D instancer (trees, clutter, roadside and
## street furniture): INSTANCED id -> Array of Transform3D. What a car can hit
## collides through one PropColliders body (_trunks, _boxes).
var _instanced: Dictionary = {}
var _colliders: Dictionary = {} # prop scene -> its collider (see _collider_of)
var _trunks := PackedVector4Array() # instanced props' cylinder colliders (see PropColliders)
var _boxes := PackedFloat32Array() # instanced props' box colliders
var _forest := PackedFloat32Array() # 0..1 forest density
var _terrain: Node3D
var _container: Node3D
var _scene_cache: Dictionary = {}
var _road_material: ShaderMaterial
var _flat_zones: Array[Rect2] = []
var _lawns: Array[Rect2] = [] # city block interiors, level with the pavement
var _occluders: Array[Rect2] = [] # building footprints (for baked ground shading)
var _canopies: Array[Vector3] = [] # tree x, z and crown radius (for baked ground shading)
const PAVEMENT_WIDTH := 6.0


func build_world(output_dir: String, tree_root: Node) -> Node3D:
	data_dir = output_dir
	_rng.seed = SEED
	root = Node3D.new()
	root.name = "DrivingPark"
	tree_root.add_child(root)
	_nodes = Layout.all_nodes()
	_prepare_roads()
	_compute_trims()
	_flat_zones = [
		Rect2(Layout.CITY_X[0] - 40.0, Layout.CITY_Z[0] - 40.0, Layout.CITY_X[-1] - Layout.CITY_X[0] + 80.0, Layout.CITY_Z[-1] - Layout.CITY_Z[0] + 80.0),
		Layout.PAD_RECT.grow(20.0),
		Rect2(_nodes.hub.x - 60.0, _nodes.hub.z - 60.0, 260.0, 120.0),
	]
	for rect in _city_block_rects():
		_lawns.append(rect.grow(-PAVEMENT_WIDTH))
	_new_environment()
	print("  terrain: heights")
	_sculpt_terrain()
	print("  terrain: node")
	_build_terrain_node()
	print("  roads")
	_build_road_network()
	_build_river()
	_build_pad_slab(_child(root, "TrainingPad"))
	_build_road_paths(_child(root, "RoadPaths"))
	_build_routes(_child(root, "Routes"))
	_build_spots(_child(root, "Spots"))
	print("  city")
	_build_city_blocks(_child(root, "City"))
	print("  roadside")
	_build_guardrails(_child(root, "Guardrails"))
	_build_road_furniture(_child(root, "RoadFurniture"))
	print("  countryside")
	_build_countryside(_child(root, "Countryside"))
	print("  vegetation")
	_build_vegetation(_child(root, "Vegetation"))
	var spawns := _child(root, "Spawns")
	var hub := Marker3D.new()
	hub.name = "hub"
	spawns.add_child(hub)
	var start: Vector3 = Layout.PAD_STRAIGHT[0]
	hub.transform = Transform3D(Basis(Vector3.UP, -PI * 0.5), start + Vector3(0, ROAD_LIFT + 0.01, 0))
	_set_owner(root, root)
	return root


# --- Hooks for builders of other worlds (tools/marina_bay) -----------------------

## Terrain3D textures, by id (packed under assets/textures/terrain/).
func _terrain_textures() -> Array:
	return TERRAIN_TEXTURES


func _terrain_tints() -> Dictionary:
	return TERRAIN_TINTS


## Tyre surface key of each terrain texture id (TerrainSurfaces.keys).
func _terrain_surface_keys() -> Array[StringName]:
	return [&"grass", &"gravel", &"grass", &"gravel", &"gravel"]


## Instancer spec of a kind: [prop scene, near range, impostor range, shadows].
func _spec(id: String) -> Array:
	return INSTANCED[id]


# --- Environment ----------------------------------------------------------------

func _new_environment() -> void:
	var env_node := WorldEnvironment.new()
	env_node.name = "WorldEnvironment"
	var env := Environment.new()
	var sky := Sky.new()
	var sky_material := PanoramaSkyMaterial.new()
	sky_material.panorama = load("res://assets/sky/sky_clear.hdr")
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	# Light balance: the sky (HDRI) fills, the sun leads. A clear day is about
	# 5-10x brighter in direct sun than in shade; a strong sky ambient flattens
	# everything, so the sky contributes at reduced energy and the sun is warm.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.65
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0
	# Contact shading only; SSIL and SDFGI stay off (integrated GPU budget).
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 1.6
	env.ssao_power = 1.3
	env.ssao_detail = 0.4
	env.ssao_light_affect = 0.0
	env.glow_enabled = true
	env.glow_intensity = 0.5
	env.glow_strength = 0.9
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.2
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	# Depth layering: haze from 60 m that takes the sun's colour when looking
	# towards it, thickest near the ground (height falloff).
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = 120.0
	env.fog_depth_end = 2200.0
	env.fog_depth_curve = 1.8
	env.fog_light_color = Color(0.62, 0.7, 0.8)
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.25
	env.fog_density = 0.35
	env.fog_height = 30.0
	env.fog_height_density = 0.0
	env.fog_sky_affect = 0.15
	env.fog_aerial_perspective = 0.35
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.0
	env.adjustment_contrast = 1.08
	env.adjustment_brightness = 1.0
	env_node.environment = env
	root.add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = HDRI_SUN_ROTATION
	sun.light_color = Color(1.0, 0.93, 0.82)
	sun.light_energy = 2.3
	sun.light_angular_distance = 0.5
	sun.shadow_enabled = true
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.5
	sun.shadow_blur = 1.0
	# Two cascades out to 120 m: crisp near the car, cheap on integrated GPUs.
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 120.0
	# Tall buildings reach far above the near split: a short pancake squashes
	# their depth and the soft shadow (PCSS) under them goes pale and blotchy
	# as the camera comes close.
	sun.directional_shadow_pancake_size = 100.0
	sun.directional_shadow_split_1 = 0.25
	sun.directional_shadow_blend_splits = false
	sun.directional_shadow_fade_start = 0.85
	root.add_child(sun)

	var conditions := Node.new()
	conditions.name = "WorldConditions"
	conditions.set_script(WORLD_CONDITIONS)
	root.add_child(conditions)
	conditions.set(&"environment", env_node)
	conditions.set(&"sun", sun)
	conditions.set(&"clear_panorama", sky_material.panorama)
	conditions.set(&"overcast_panorama", load("res://assets/sky/sky_overcast.hdr"))


# --- Terrain: heights and paint -------------------------------------------------

func _cell(x: int, z: int) -> int:
	return z * TERRAIN_SIZE + x


func _world_of(x: int, z: int) -> Vector2:
	# Terrain3D puts pixel (0, 0) of an imported map on the vertex at the
	# import position, so cells are vertices at whole metres (no half offset).
	return Vector2(TERRAIN_ORIGIN.x + x, TERRAIN_ORIGIN.y + z)


func _sculpt_terrain() -> void:
	var n: int = TERRAIN_SIZE * TERRAIN_SIZE
	_heights.resize(n)
	_road_d.resize(n)
	_road_d.fill(INF)
	_road_y.resize(n)
	_bridge.resize(n)
	_road_gutter.resize(n)
	_forest.resize(n)
	_stamp_roads()
	var noise := FastNoiseLite.new()
	noise.seed = SEED
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0 / 180.0
	noise.fractal_octaves = 4
	var forest_noise := FastNoiseLite.new()
	forest_noise.seed = SEED + 7
	forest_noise.frequency = 1.0 / 90.0
	forest_noise.fractal_octaves = 3
	var river: Vector2 = Layout.RIVER_Z
	var country: Dictionary = _roads["country"]
	for z in TERRAIN_SIZE:
		for x in TERRAIN_SIZE:
			var p := _world_of(x, z)
			var i: int = _cell(x, z)
			var h: float = noise.get_noise_2d(p.x, p.y) * 2.5
			for hill in HILLS:
				var d2: float = (p - Vector2(hill[0], hill[1])).length_squared()
				h += hill[2] * exp(-d2 / (hill[3] * hill[3]))
			# Rising ground beyond the ring road frames the map.
			var edge: float = minf(minf(p.x - Layout.GROUND_X.x, Layout.GROUND_X.y - p.x), minf(p.y - Layout.GROUND_Z.x, Layout.GROUND_Z.y - p.y))
			h += (1.0 - smoothstep(-100.0, 160.0, edge)) * (18.0 + noise.get_noise_2d(p.x * 3.0, p.y * 3.0) * 10.0)
			# Flat ground for the city, the hub and the pad.
			var flat: float = 0.0
			for zone in _flat_zones:
				flat = maxf(flat, 1.0 - smoothstep(0.0, 40.0, _rect_distance(zone, p)))
			h = lerpf(h, -0.1, flat)
			for lawn in _lawns:
				if lawn.grow(0.5).has_point(p):
					h = ROAD_LIFT + CURB - 0.03
			# River channel.
			var bank: float = maxf(river.x - p.y, p.y - river.y)
			if bank < 18.0:
				var depth: float = lerpf(-3.8, h, smoothstep(-2.0, 18.0, bank))
				h = minf(h, depth)
			# Embankments and cuttings under the roads (not under bridge decks).
			var d: float = _road_d[i]
			# Bridges keep the ground low only over the channel; their approaches
			# sit on embankments that run up to the deck.
			var embank: float = 1.0 if _bridge[i] == 0 else smoothstep(3.0, 9.0, bank)
			if d < INF and embank > 0.0:
				# Well below the paved width (wheels only ever see the road there),
				# then just under the gutter's surface, meeting its outer lip so
				# the road's edge never stands above the ground.
				var gutter: Vector2 = _road_gutter[i]
				var surface: float = _road_y[i] + ROAD_LIFT
				var road_h: float
				if d < 0.0:
					road_h = surface - lerpf(0.4, 0.12, smoothstep(-1.5, 0.0, d))
				elif d < gutter.x:
					road_h = surface + gutter.y * d / gutter.x - 0.08
				else:
					road_h = surface + gutter.y + 0.03
				var reach: float = gutter.x + 3.5 + absf(road_h - h) * 2.2
				var w: float = (1.0 - smoothstep(gutter.x + 0.6, reach, d)) * embank
				h = lerpf(h, road_h, w)
			_heights[i] = h
			# Forest: noise patches away from the city, denser along the country road.
			var f: float = smoothstep(0.05, 0.35, forest_noise.get_noise_2d(p.x, p.y)) * (1.0 - flat)
			_forest[i] = f
	_plan_farms()
	_paint_terrain(country)


## Marks, for every terrain cell near a road, the distance to the road's
## paved edge and the road's height there.
func _stamp_roads() -> void:
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		var half: float = road.half + ROAD_STYLE[road.def.kind].shoulder
		var gutter: Vector2 = ROAD_STYLE[road.def.kind].gutter
		var points: PackedVector3Array = road.points
		for k in points.size() - 1:
			# The trimmed ends lie inside a junction, whose own patch (below)
			# follows the junction's shape; stamping the straight road on into
			# the corner would dig under the outside of the junction.
			if road.dist[k + 1] < road.trim_start or road.dist[k] > road.length - road.trim_end:
				continue
			var a: Vector3 = points[k]
			var b: Vector3 = points[k + 1]
			var on_bridge: bool = _on_bridge(road, road.dist[k])
			var a2 := Vector2(a.x, a.z)
			var b2 := Vector2(b.x, b.z)
			var lo := Vector2i(int(floor(minf(a.x, b.x) - half - 18.0)), int(floor(minf(a.z, b.z) - half - 18.0))) - TERRAIN_ORIGIN
			var hi := Vector2i(int(ceil(maxf(a.x, b.x) + half + 18.0)), int(ceil(maxf(a.z, b.z) + half + 18.0))) - TERRAIN_ORIGIN
			for z in range(maxi(lo.y, 0), mini(hi.y, TERRAIN_SIZE - 1) + 1):
				for x in range(maxi(lo.x, 0), mini(hi.x, TERRAIN_SIZE - 1) + 1):
					var w := _world_of(x, z)
					# Distance to this centreline segment, and the road height there.
					var ab: Vector2 = b2 - a2
					var t: float = clampf((w - a2).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
					var d: float = w.distance_to(a2 + ab * t) - half
					var i: int = _cell(x, z)
					if d < _road_d[i]:
						_road_d[i] = d
						_road_y[i] = lerpf(a.y, b.y, t)
						_road_gutter[i] = gutter
						_bridge[i] = 1 if on_bridge and d < 6.0 else 0
	# Junction patches are road too.
	for node_name in _node_roads:
		var c: Vector3 = _nodes[node_name]
		# The junction patch reaches about as far as its widest road's edge
		# (beyond that the approach roads' own stamps take over).
		# At a bend (two roads) the junction mesh is only the inner wedge; its
		# outer edge runs through the node, so there the patch has no radius.
		var reach: float = 0.0
		if _node_roads[node_name].size() >= 3:
			for entry in _node_roads[node_name]:
				var r: Dictionary = _roads[entry[0]]
				reach = maxf(reach, r.half + ROAD_STYLE[r.def.kind].shoulder)
		var cx: int = roundi(c.x) - TERRAIN_ORIGIN.x
		var cz: int = roundi(c.z) - TERRAIN_ORIGIN.y
		for dz in range(-14, 15):
			for dx in range(-14, 15):
				var i: int = _cell(cx + dx, cz + dz)
				var off := Vector2(cx + dx + TERRAIN_ORIGIN.x - c.x, cz + dz + TERRAIN_ORIGIN.y - c.z)
				var d: float = off.length() - reach
				if d < _road_d[i]:
					_road_d[i] = d
					_road_y[i] = c.y
					_road_gutter[i] = Vector2(0.5, -0.1)


func _rect_distance(rect: Rect2, p: Vector2) -> float:
	var dx: float = maxf(maxf(rect.position.x - p.x, 0.0), p.x - rect.end.x)
	var dz: float = maxf(maxf(rect.position.y - p.y, 0.0), p.y - rect.end.y)
	return Vector2(dx, dz).length()


func _paint_terrain(_country: Dictionary) -> void:
	_control.resize(TERRAIN_SIZE * TERRAIN_SIZE)
	var patch := FastNoiseLite.new()
	patch.seed = SEED + 3
	patch.frequency = 1.0 / 25.0
	var river: Vector2 = Layout.RIVER_Z
	for z in TERRAIN_SIZE:
		for x in TERRAIN_SIZE:
			var i: int = _cell(x, z)
			var p := _world_of(x, z)
			# Every texture gets a smooth weight; each vertex keeps the two
			# strongest. Continuous weights (no thresholds) keep the 1 m vertex
			# grid from showing as stepped edges between materials.
			var weights: PackedFloat32Array = [1.0, 0.0, 0.0, 0.0, 0.0] # Tex order
			weights[Tex.FOREST] = clampf(_forest[i] * 1.4, 0.0, 1.0) * 1.2
			# Dry patches (not on the mown city lawns).
			var dirt: float = smoothstep(0.4, 0.75, patch.get_noise_2d(p.x, p.y))
			for lawn in _lawns:
				if lawn.has_point(p):
					dirt = 0.0
			weights[Tex.DIRT] = dirt * 0.9
			# Steep slopes show rock.
			weights[Tex.ROCK] = smoothstep(0.45, 0.8, _slope(x, z)) * 2.0
			# Gravel verges beside the country roads (ragged edge from noise);
			# river banks are dirt.
			var d: float = _road_d[i] + patch.get_noise_2d(p.x * 3.0, p.y * 3.0) * 0.6
			if _bridge[i] == 0:
				weights[Tex.GRAVEL] = (1.0 - smoothstep(1.2, 2.8, d)) * 2.0
				weights[Tex.DIRT] = maxf(weights[Tex.DIRT], (1.0 - smoothstep(2.0, 4.0, d)) * 0.8)
			var bank: float = maxf(river.x - p.y, p.y - river.y)
			weights[Tex.DIRT] = maxf(weights[Tex.DIRT], (1.0 - smoothstep(2.0, 8.0, bank)) * 1.6)
			weights[Tex.GRAVEL] = maxf(weights[Tex.GRAVEL], (1.0 - smoothstep(-2.0, 2.0, bank)) * 2.0)
			var base: int = 0
			var overlay: int = 0
			for t in weights.size():
				if weights[t] > weights[base]:
					base = t
			overlay = 1 if base == 0 else 0
			for t in weights.size():
				if t != base and weights[t] > weights[overlay]:
					overlay = t
			var blend: float = weights[overlay] / maxf(weights[base] + weights[overlay], 1e-4)
			var bits: int = Terrain3DUtil.enc_base(base) | Terrain3DUtil.enc_overlay(overlay) | Terrain3DUtil.enc_blend(int(blend * 255.0))
			_control[i] = Terrain3DUtil.as_float(bits)


func _slope(x: int, z: int) -> float:
	var x0: int = maxi(x - 1, 0)
	var x1: int = mini(x + 1, TERRAIN_SIZE - 1)
	var z0: int = maxi(z - 1, 0)
	var z1: int = mini(z + 1, TERRAIN_SIZE - 1)
	var gx: float = (_heights[_cell(x1, z)] - _heights[_cell(x0, z)]) / float(x1 - x0)
	var gz: float = (_heights[_cell(x, z1)] - _heights[_cell(x, z0)]) / float(z1 - z0)
	return Vector2(gx, gz).length()


## Ground height between vertices, interpolated across the terrain triangle
## pair the way the mesh is (bilinear is close enough for placing props).
func height_at(p: Vector2) -> float:
	var fx: float = clampf(p.x - TERRAIN_ORIGIN.x, 0.0, TERRAIN_SIZE - 1.001)
	var fz: float = clampf(p.y - TERRAIN_ORIGIN.y, 0.0, TERRAIN_SIZE - 1.001)
	var x: int = int(fx)
	var z: int = int(fz)
	var tx: float = fx - x
	var tz: float = fz - z
	var top: float = lerpf(_heights[_cell(x, z)], _heights[_cell(x + 1, z)], tx)
	var bottom: float = lerpf(_heights[_cell(x, z + 1)], _heights[_cell(x + 1, z + 1)], tx)
	return lerpf(top, bottom, tz)


func _build_terrain_node() -> void:
	var terrain_dir: String = data_dir + "/terrain"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(terrain_dir))
	for file in DirAccess.get_files_at(terrain_dir):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(terrain_dir + "/" + file))
	_terrain = ClassDB.instantiate(&"Terrain3D")
	_terrain.name = "Terrain3D"
	_terrain.set(&"data_directory", terrain_dir)
	root.add_child(_terrain)
	_terrain.call(&"change_region_size", TERRAIN_REGION)
	_terrain.set(&"vertex_spacing", 1.0)
	_terrain.set(&"collision_mode", 3) # FULL_GAME: the whole map is drivable
	_terrain.set(&"physics_material", null)
	_terrain.set(&"cast_shadows", GeometryInstance3D.SHADOW_CASTING_SETTING_ON)
	_terrain.set_meta(&"kind", "ground")
	# Textures.
	var assets: Resource = ClassDB.instantiate(&"Terrain3DAssets")
	var names: Array = _terrain_textures()
	for id in names.size():
		var name: String = names[id]
		var tex: Resource = ClassDB.instantiate(&"Terrain3DTextureAsset")
		tex.set(&"name", name)
		tex.set(&"albedo_texture", load("res://assets/textures/terrain/%s_albedo_height.png" % name))
		tex.set(&"normal_texture", load("res://assets/textures/terrain/%s_normal_rough.png" % name))
		tex.set(&"uv_scale", 0.22 if name != "rock" else 0.12)
		# Detiling rotates the texture per vertex; with the softer blend below it
		# breaks up repeats without showing the vertex grid.
		tex.set(&"detiling_rotation", 0.12)
		tex.set(&"detiling_shift", 0.25)
		tex.set(&"normal_depth", 1.0)
		tex.set(&"albedo_color", _terrain_tints().get(name, Color.WHITE))
		assets.call(&"set_texture_asset", id, tex)
	_terrain.set(&"assets", assets)
	var material: Object = _terrain.get(&"material")
	material.set(&"macro_variation_enabled", true)
	material.set(&"auto_shader_enabled", false)
	# Softer height blending between vertices (0.5 makes the 1 m grid visible).
	material.call(&"set_shader_param", &"blend_sharpness", 0.2)
	# Terrain3D's shader plus snow and wet ground (assets/shaders/terrain.gdshader).
	material.set(&"shader_override_enabled", true)
	material.set(&"shader_override", load("res://assets/shaders/terrain.gdshader"))
	material.call(&"set_shader_param", &"snow_albedo", load("res://assets/textures/snow/snow_albedo.jpg"))
	material.call(&"set_shader_param", &"snow_normal", load("res://assets/textures/snow/snow_normal.jpg"))
	# Heights and paint.
	var height_img := Image.create_from_data(TERRAIN_SIZE, TERRAIN_SIZE, false, Image.FORMAT_RF, _heights.to_byte_array())
	var control_img := Image.create_from_data(TERRAIN_SIZE, TERRAIN_SIZE, false, Image.FORMAT_RF, _control.to_byte_array())
	var images: Array[Image] = [height_img, control_img, null]
	var data: Object = _terrain.get(&"data")
	data.call(&"import_images", images, Vector3(TERRAIN_ORIGIN.x, 0, TERRAIN_ORIGIN.y), 0.0, 1.0)
	data.call(&"save_directory", terrain_dir)
	ResourceSaver.save(assets, data_dir + "/terrain_assets.tres")
	_terrain.set(&"assets", load(data_dir + "/terrain_assets.tres"))
	# Tyre surfaces for the painted textures.
	var surfaces := Node.new()
	surfaces.name = "TerrainSurfaces"
	surfaces.set_script(TERRAIN_SURFACES)
	root.add_child(surfaces)
	surfaces.set(&"terrain", _terrain)
	surfaces.set(&"keys", _terrain_surface_keys())


# --- Roads ---------------------------------------------------------------------------

func _build_road_network() -> void:
	_road_material = ShaderMaterial.new()
	_road_material.shader = ROAD_SHADER
	var ph := "res://assets/textures"
	_road_material.set_shader_parameter(&"asphalt_albedo", load(ph + "/asphalt/asphalt_albedo.jpg"))
	_road_material.set_shader_parameter(&"asphalt_normal", load(ph + "/asphalt/asphalt_normal.jpg"))
	_road_material.set_shader_parameter(&"asphalt_roughness", load(ph + "/asphalt/asphalt_roughness.jpg"))
	_road_material.set_shader_parameter(&"marking_mask", load("res://assets/textures/road/lane_markings_mask.png"))
	_road_material.set_shader_parameter(&"snow_albedo", load(ph + "/snow/snow_albedo.jpg"))
	_road_material.set_shader_parameter(&"snow_normal", load(ph + "/snow/snow_normal.jpg"))
	ResourceSaver.save(_road_material, "res://resources/materials/road_asphalt.tres")
	_road_material = load("res://resources/materials/road_asphalt.tres")
	var underside := StandardMaterial3D.new()
	underside.albedo_texture = load(ph + "/concrete/concrete_albedo.jpg")
	underside.normal_enabled = true
	underside.normal_texture = load(ph + "/concrete/concrete_normal.jpg")
	underside.uv1_triplanar = true
	underside.uv1_world_triplanar = true
	underside.uv1_scale = Vector3.ONE * 0.25
	ResourceSaver.save(underside, "res://resources/materials/concrete.tres")

	var manager: Node3D = ClassDB.instantiate(&"RoadManager") if ClassDB.class_exists(&"RoadManager") else load("res://addons/road-generator/nodes/road_manager.gd").new()
	manager.name = "RoadManager"
	root.add_child(manager)
	_container = load("res://addons/road-generator/nodes/road_container.gd").new()
	_container.name = "Roads"
	manager.add_child(_container)
	_container.set(&"material_resource", _road_material)
	_container.set(&"material_underside", load("res://resources/materials/concrete.tres"))
	_container.set(&"collider_meta_name", "surface")
	_container.set(&"generate_ai_lanes", false)

	var ends: Dictionary = {} # node name -> Array of edge RoadPoints
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		var points: Array = _road_points(road)
		for k in points.size() - 1:
			points[k].connect_roadpoint(RoadPoint.PointInit.NEXT, points[k + 1], RoadPoint.PointInit.PRIOR)
		var def: Dictionary = road.def
		var first: Variant = def.points[0]
		var last: Variant = def.points[def.points.size() - 1]
		if first is String and _node_roads[first].size() >= 2:
			ends.get_or_add(first, []).append(points[0])
		if last is String and _node_roads[last].size() >= 2:
			ends.get_or_add(last, []).append(points[points.size() - 1])
	for node_name in ends:
		var junction: Node3D = load("res://addons/road-generator/nodes/road_intersection.gd").new()
		junction.name = "X_" + node_name
		_container.add_child(junction)
		junction.owner = root
		junction.position = _nodes[node_name] + Vector3.UP * ROAD_LIFT
		for rp in ends[node_name]:
			junction.add_branch(rp)
	_container.call(&"rebuild_segments", true)


## Road chunk size (m) for the baked road meshes and colliders.
const ROAD_CHUNK := 256.0


## Replaces the Road Generator network with what it generated: the segment and
## junction meshes merged by material into ROAD_CHUNK-metre chunks (a few
## draws instead of one per segment), and their trimesh colliders merged into
## one concave shape per chunk, tagged as paved road like the originals. The
## game then loads plain meshes instead of regenerating ~1000 road points on
## the main thread (about 1.5 s of loading). Call a frame after build_world,
## once the plugin has generated everything. Edit roads in layout.gd and
## rebuild.
func bake_roads() -> void:
	var manager: Node3D = root.get_node_or_null(^"RoadManager")
	if manager == null:
		return
	var materials: Dictionary = {} # chunk -> {material -> SurfaceTool}
	var faces: Dictionary = {} # chunk -> PackedVector3Array (world space)
	var body_template: StaticBody3D = null
	var mesh_count: int = 0
	for mi: MeshInstance3D in manager.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		mesh_count += 1
		var key: Vector2i = _road_chunk(mi.global_transform * mi.get_aabb().get_center())
		var by_material: Dictionary = materials.get_or_add(key, {})
		for surface in mi.mesh.get_surface_count():
			var material: Material = mi.get_active_material(surface)
			if not by_material.has(material):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				by_material[material] = st
			(by_material[material] as SurfaceTool).append_from(mi.mesh, surface, mi.global_transform)
	for body: StaticBody3D in manager.find_children("*", "StaticBody3D", true, false):
		if body_template == null:
			body_template = body
		for shape: CollisionShape3D in body.find_children("*", "CollisionShape3D", false, false):
			var concave := shape.shape as ConcavePolygonShape3D
			if concave == null:
				push_warning("bake_roads: %s has a %s collider, skipped" % [body.name, shape.shape])
				continue
			var xform: Transform3D = body.global_transform * shape.transform
			var points: PackedVector3Array = concave.get_faces()
			for k in points.size():
				points[k] = xform * points[k]
			var centre := Vector3.ZERO
			for k in points.size():
				centre += points[k]
			centre /= maxf(points.size(), 1.0)
			var list: PackedVector3Array = faces.get_or_add(_road_chunk(centre), PackedVector3Array())
			list.append_array(points)
			faces[_road_chunk(centre)] = list

	var baked := _child(root, "Roads")
	baked.owner = root
	var keys: Array = materials.keys()
	for key in faces:
		if not keys.has(key):
			keys.append(key)
	keys.sort()
	for key: Vector2i in keys:
		var chunk := _child(baked, "Chunk_%d_%d" % [key.x, key.y])
		if materials.has(key):
			var mesh := ArrayMesh.new()
			for material in materials[key]:
				(materials[key][material] as SurfaceTool).commit(mesh)
				mesh.surface_set_material(mesh.get_surface_count() - 1, material)
			var draw := MeshInstance3D.new()
			draw.name = "Mesh"
			draw.mesh = mesh
			# Flat: receives shadows, casting them is wasted work.
			draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			chunk.add_child(draw)
		if faces.has(key):
			var body := StaticBody3D.new()
			body.name = "Body"
			if body_template != null:
				body.collision_layer = body_template.collision_layer
				body.collision_mask = body_template.collision_mask
				body.physics_material_override = body_template.physics_material_override
			body.set_meta(SurfaceResolver.SURFACE_META, body_template.get_meta(SurfaceResolver.SURFACE_META, true) if body_template != null else true)
			chunk.add_child(body)
			var shape := CollisionShape3D.new()
			shape.name = "Shape"
			var concave := ConcavePolygonShape3D.new()
			concave.set_faces(faces[key])
			shape.shape = concave
			body.add_child(shape)
	root.remove_child(manager)
	manager.free()
	_set_owner(baked, root)
	print("    baked %d road meshes into %d chunks" % [mesh_count, keys.size()])


func _road_chunk(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / ROAD_CHUNK), floori(p.z / ROAD_CHUNK))


## RoadPoints along a road: as few as keep the Bézier within 3 cm of the
## designed centreline, oriented along it, with matching handle lengths.
func _road_points(road: Dictionary) -> Array:
	var pts: PackedVector3Array = road.points
	var dist: PackedFloat32Array = road.dist
	var first: int = _index_at(road, road.trim_start + 3.0) if road.trim_start > 0.0 else 0
	var last: int = _index_at(road, road.length - road.trim_end - 3.0) if road.trim_end > 0.0 else pts.size() - 1
	var keys: Array[int] = [first]
	var i: int = first
	while i < last:
		var j: int = mini(i + 4, last)
		while j < last:
			var next: int = mini(j + 4, last)
			if not _fits(pts, i, next, road):
				break
			j = next
		keys.append(j)
		i = j
	var style: Dictionary = ROAD_STYLE[road.def.kind]
	var out: Array = []
	for k in keys.size():
		var idx: int = keys[k]
		var rp: Node3D = load("res://addons/road-generator/nodes/road_point.gd").new()
		rp.name = "%s_%02d" % [road.def.name, k]
		_container.add_child(rp)
		rp.owner = root
		var tangent: Vector3 = _tangent(pts, idx)
		rp.transform = Transform3D(_basis_along(tangent), pts[idx] + Vector3.UP * ROAD_LIFT)
		var lanes_each: int = road.kind.lanes / 2
		var dirs: Array[RoadPoint.LaneDir] = []
		var types: Array[RoadPoint.LaneType] = []
		for n in lanes_each:
			dirs.append(RoadPoint.LaneDir.REVERSE)
			types.append(RoadPoint.LaneType.SLOW)
		for n in lanes_each:
			dirs.append(RoadPoint.LaneDir.FORWARD)
			types.append(RoadPoint.LaneType.SLOW)
		rp.set(&"traffic_dir", dirs)
		rp.set(&"lanes", types)
		rp.set(&"auto_lanes", true)
		rp.set(&"lane_width", LANE)
		rp.set(&"shoulder_width_l", style.shoulder)
		rp.set(&"shoulder_width_r", style.shoulder)
		rp.set(&"gutter_profile", style.gutter)
		var on_bridge: bool = _on_bridge(road, dist[idx])
		rp.set(&"flatten_terrain", not on_bridge)
		if on_bridge:
			rp.set(&"underside_thickness", 1.2)
		var prev_len: float = dist[idx] - dist[keys[k - 1]] if k > 0 else 5.0
		var next_len: float = dist[keys[k + 1]] - dist[idx] if k < keys.size() - 1 else 5.0
		rp.set(&"prior_mag", _handle(pts, keys[k - 1] if k > 0 else idx, idx, prev_len))
		rp.set(&"next_mag", _handle(pts, idx, keys[k + 1] if k < keys.size() - 1 else idx, next_len))
		out.append(rp)
	return out


func _tangent(pts: PackedVector3Array, i: int) -> Vector3:
	var a: Vector3 = pts[maxi(i - 2, 0)]
	var b: Vector3 = pts[mini(i + 2, pts.size() - 1)]
	return (b - a).normalized()


func _basis_along(tangent: Vector3) -> Basis:
	var z: Vector3 = tangent
	var x: Vector3 = Vector3.UP.cross(z).normalized()
	var y: Vector3 = z.cross(x).normalized()
	return Basis(x, y, z)


## Handle length between two key samples: the circular-arc rule
## (4/3 tan(θ/4) R) when they turn, a third of the chord otherwise.
func _handle(pts: PackedVector3Array, a: int, b: int, length: float) -> float:
	if a == b:
		return 5.0
	var ta: Vector3 = _tangent(pts, a)
	var tb: Vector3 = _tangent(pts, b)
	var theta: float = ta.angle_to(tb)
	var chord: float = pts[a].distance_to(pts[b])
	if theta < 0.01:
		return chord / 3.0
	var radius: float = chord / (2.0 * sin(theta * 0.5))
	return 4.0 / 3.0 * tan(theta * 0.25) * radius


func _fits(pts: PackedVector3Array, a: int, b: int, _road: Dictionary) -> bool:
	var chord: float = pts[a].distance_to(pts[b])
	if chord > 120.0:
		return false
	var h0: float = _handle(pts, a, b, chord)
	var p0: Vector3 = pts[a]
	var p3: Vector3 = pts[b]
	var p1: Vector3 = p0 + _tangent(pts, a) * h0
	var p2: Vector3 = p3 - _tangent(pts, b) * h0
	for k in range(a + 1, b, 2):
		# Closest point on the cubic by sampling.
		var best: float = INF
		for s in 17:
			var t: float = s / 16.0
			var u: float = 1.0 - t
			var q: Vector3 = u * u * u * p0 + 3.0 * u * u * t * p1 + 3.0 * u * t * t * p2 + t * t * t * p3
			best = minf(best, q.distance_squared_to(pts[k]))
		if best > 0.03 * 0.03 * 9.0:
			return false
	return true


# --- River and pad -------------------------------------------------------------------

func _build_river() -> void:
	var water := MeshInstance3D.new()
	water.name = "River"
	var plane := PlaneMesh.new()
	var river: Vector2 = Layout.RIVER_Z
	plane.size = Vector2(Layout.GROUND_X.y - Layout.GROUND_X.x + 600.0, river.y - river.x + 20.0)
	plane.subdivide_width = 0
	water.mesh = plane
	water.position = Vector3((Layout.GROUND_X.x + Layout.GROUND_X.y) * 0.5, RIVER_WATER_Y, (river.x + river.y) * 0.5)
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	material.set_shader_parameter(&"wave_normal", load("res://assets/textures/water/water_normal.tres"))
	water.material_override = material
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(water)


func _build_pad_slab(parent: Node3D) -> void:
	var rect: Rect2 = Layout.PAD_RECT
	var body := StaticBody3D.new()
	body.name = "Slab"
	body.set_meta(&"surface", "concrete")
	parent.add_child(body)
	body.position = Vector3(rect.get_center().x, ROAD_LIFT + 0.002, rect.get_center().y)
	var shape := CollisionShape3D.new()
	shape.name = "Collider"
	var box := BoxShape3D.new()
	box.size = Vector3(rect.size.x, 1.0, rect.size.y)
	shape.shape = box
	shape.position = Vector3(0, -0.5, 0)
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	mesh.name = "Mesh"
	var box_mesh := BoxMesh.new()
	box_mesh.size = box.size
	mesh.mesh = box_mesh
	mesh.position = shape.position
	mesh.material_override = _pad_material()
	body.add_child(mesh)
	# Paint as decals: movable and resizable in the editor.
	var paint := _child(parent, "Paint")
	var a: Vector3 = Layout.PAD_STRAIGHT[0]
	var b: Vector3 = Layout.PAD_STRAIGHT[1]
	var top: float = ROAD_LIFT + 0.002
	for offset in [-4.0, 4.0, 7.5]:
		_line_decal(paint, "Line%+.0f" % offset, (a + b) * 0.5 + Vector3(0, top, offset), Vector2(a.distance_to(b), 0.15))
	var x: float = a.x
	var n: int = 0
	while x <= b.x:
		_line_decal(paint, "Board%d" % n, Vector3(x, top, a.z + 5.75), Vector2(0.15, 3.5))
		x += 25.0
		n += 1
	# Skid pan rings: flattened tori, 20 cm wide.
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.92, 0.92, 0.9)
	ring_mat.roughness = 0.6
	for radius in [Layout.PAD_CIRCLE_RADIUS - 9.0, Layout.PAD_CIRCLE_RADIUS + 9.0]:
		var ring := MeshInstance3D.new()
		ring.name = "SkidPanRing%.0f" % radius
		var torus := TorusMesh.new()
		torus.inner_radius = radius - 0.1
		torus.outer_radius = radius + 0.1
		torus.rings = 128
		torus.ring_segments = 6
		torus.material = ring_mat
		ring.mesh = torus
		ring.scale = Vector3(1.0, 0.04, 1.0)
		ring.position = Layout.PAD_CIRCLE_CENTRE + Vector3(0, top, 0)
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		paint.add_child(ring)
	# Control building and floodlights.
	# Control building beside the pad, facing it, wherever there is room.
	var size: Vector3 = _scene_size("buildings/office_low")
	var reach: float = maxf(size.x, size.z) * 0.5
	for spot in [Vector2(rect.position.x - reach - 6.0, rect.get_center().y), Vector2(rect.get_center().x, rect.position.y - reach - 6.0),
			Vector2(rect.position.x - reach - 6.0, rect.position.y + reach)]:
		if _road_clear(spot, reach + 4.0):
			var office: Node3D = _place(parent, "buildings/office_low", Vector3(spot.x, height_at(spot), spot.y), _yaw_towards(rect.get_center() - spot, "buildings/office_low"))
			office.name = "ControlBuilding"
			break
	var corners: Array[Vector2] = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
	for k in 4:
		var inset: Vector2 = (rect.get_center() - corners[k]).normalized() * 4.0
		var light: Node3D = _place(parent, "street/street_lamp", Vector3(corners[k].x + inset.x, top, corners[k].y + inset.y), _yaw_towards(inset, "street/street_lamp"))
		light.name = "Floodlight%d" % k
	# Concrete barriers along the edge the access road comes in at, open at
	# the gate, with spare cones stacked at the gate posts. Off the slab, so
	# the exercises never meet them.
	var gate: Vector3 = _roads["pad_access"].points[-1]
	var barrier_w: float = _scene_size("street/road_barrier").x + 0.05
	var edge_z: float = rect.position.y - 1.2
	var bx: float = rect.position.x + 6.0
	while bx < rect.end.x - 6.0:
		var q := Vector2(bx, edge_z)
		bx += barrier_w
		if absf(q.x - gate.x) < 14.0 or not _road_clear(q, 0.5):
			continue
		_instance("road_barrier", _ground_at(q, -0.02), 0.0, 1.0, true)
	for sgn in [-1.0, 1.0]:
		var post := Vector2(gate.x + sgn * 15.5, edge_z - 2.0)
		for k in 4:
			var cone: Vector2 = post + Vector2(sgn * (k % 2) * 0.6, -float(k / 2) * 0.6)
			_instance("traffic_cone", _ground_at(cone), _rng.randf() * TAU, 1.0, true)


## Nothing of the road network within `radius` of `q`.
func _road_clear(q: Vector2, radius: float) -> bool:
	for item in _keep_out:
		if Geometry2D.get_closest_point_to_segment(q, item[0], item[1]).distance_to(q) < item[2] + radius:
			return false
	return not (q.y > Layout.RIVER_Z.x - radius and q.y < Layout.RIVER_Z.y + radius)


func _pad_material() -> StandardMaterial3D:
	var ph := "res://assets/textures/concrete"
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(ph + "/concrete_albedo.jpg")
	mat.normal_enabled = true
	mat.normal_texture = load(ph + "/concrete_normal.jpg")
	mat.roughness_texture = load(ph + "/concrete_roughness.jpg")
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.2
	return mat


func _line_decal(parent: Node3D, decal_name: String, centre: Vector3, size: Vector2) -> void:
	var decal := Decal.new()
	decal.name = decal_name
	decal.texture_albedo = _white_texture()
	decal.size = Vector3(size.x, 0.6, size.y)
	decal.position = centre
	decal.modulate = Color(0.92, 0.92, 0.9)
	parent.add_child(decal)


var _white: Texture2D
func _white_texture() -> Texture2D:
	if _white == null:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(img)
	return _white


# --- City ------------------------------------------------------------------------------

## Kerb lines of the city blocks (between the street pavements).
func _city_block_rects() -> Array[Rect2]:
	var xs: Array = Layout.CITY_X
	var zs: Array = Layout.CITY_Z
	var inset: float = LANE + ROAD_STYLE.city.shoulder
	var out: Array[Rect2] = []
	for i in xs.size() - 1:
		for j in zs.size() - 1:
			out.append(Rect2(xs[i] + inset, zs[j] + inset, xs[i + 1] - xs[i] - inset * 2.0, zs[j + 1] - zs[j] - inset * 2.0))
	return out


func _build_city_blocks(parent: Node3D) -> void:
	var pavement := _pavement_material()
	var kerb := load("res://resources/materials/concrete.tres")
	var buildings := ["office_glass", "office_white", "office_dark", "office_flat", "office_modern", "office_low", "apartment_tall", "office_concrete"]
	var rects := _city_block_rects()
	# Reflection probes captured once at load: glass and car paint in the city
	# reflect the real street (facades, pavement) instead of the HDRI's dark
	# lower half. They add no ambient light (the sky stays the ambient source).
	var city_box := Rect2(Layout.CITY_X[0], Layout.CITY_Z[0], 0, 0)
	for r in rects:
		city_box = city_box.merge(r)
	city_box = city_box.grow(30.0)
	var probes: int = maxi(1, ceili(city_box.size.x / 200.0))
	for k in probes:
		var probe := ReflectionProbe.new()
		probe.name = "Reflections_%d" % k
		var w: float = city_box.size.x / probes
		probe.position = Vector3(city_box.position.x + w * (k + 0.5), 12.0, city_box.get_center().y)
		probe.size = Vector3(w + 20.0, 90.0, city_box.size.y)
		# Capture from above the middle street (never from inside a building).
		var street_z: float = Layout.CITY_Z[Layout.CITY_Z.size() / 2]
		probe.origin_offset = Vector3(0.0, -4.0, street_z - city_box.get_center().y)
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
		probe.max_distance = 600.0
		probe.blend_distance = 10.0
		probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
		probe.enable_shadows = false
		probe.mesh_lod_threshold = 4.0
		parent.add_child(probe)
	for n in rects.size():
		var rect: Rect2 = rects[n]
		var block := _child(parent, "Block_%d" % n)
		_kerbed_slab(block, rect, PAVEMENT_WIDTH, pavement, kerb)
		var top: float = ROAD_LIFT + CURB
		# Buildings around the lawn, fronts to the street. Each side runs along
		# its edge; a building's local X runs along the side.
		var lot: Rect2 = rect.grow(-PAVEMENT_WIDTH - 1.0)
		var sides := [[lot.position, Vector2(1, 0), PI], [Vector2(lot.end.x, lot.position.y), Vector2(0, 1), PI * 0.5],
			[lot.end, Vector2(-1, 0), 0.0], [Vector2(lot.position.x, lot.end.y), Vector2(0, -1), -PI * 0.5]]
		var placed: Array[Rect2] = []
		for side in sides:
			var dir: Vector2 = side[1]
			var inward := Vector2(-dir.y, dir.x)
			var length: float = lot.size.x if absf(dir.x) > 0.5 else lot.size.y
			var cursor: float = 0.0
			while cursor < length - 10.0:
				_shuffle(buildings)
				var fitted := false
				for pick in buildings:
					var size: Vector3 = _scene_size("buildings/" + pick)
					var along: float = size.x + 0.5
					var depth: float = size.z + 0.5
					if cursor + along > length:
						continue
					var c2: Vector2 = side[0] + dir * (cursor + along * 0.5) + inward * (depth * 0.5)
					var extent := Vector2(along, depth) if absf(dir.x) > 0.5 else Vector2(depth, along)
					var footprint := Rect2(c2 - extent * 0.5, extent)
					if not lot.grow(0.1).encloses(footprint):
						continue
					var clash := false
					for other in placed:
						if other.grow(2.0).intersects(footprint):
							clash = true
					if clash:
						continue
					var b: Node3D = _place(block, "buildings/" + pick, Vector3(c2.x, top - 0.03, c2.y), side[2])
					b.name = "%s_%d" % [pick.to_pascal_case(), placed.size()]
					placed.append(footprint)
					_occluders.append(footprint)
					cursor += along + _rng.randf_range(3.0, 8.0)
					fitted = true
					break
				if not fitted:
					cursor += 4.0
		# Trees on the open lawn.
		var lawn: Rect2 = rect.grow(-PAVEMENT_WIDTH - 2.0)
		for k in 14:
			var q := Vector2(_rng.randf_range(lawn.position.x, lawn.end.x), _rng.randf_range(lawn.position.y, lawn.end.y))
			var free := true
			for other in placed:
				if other.grow(3.0).has_point(q):
					free = false
			if free:
				_plant(["oak_a", "oak_b", "ash_a"][_rng.randi_range(0, 2)], Vector3(q.x, top - 0.05, q.y), _rng.randf_range(0.7, 0.95))
		# Street lamps and trees along the kerbs.
		_line_furniture(block, rect, top)


## A raised pavement ring around a block: chamfered street kerb outside,
## a low edge to the lawn (terrain) inside.
func _kerbed_slab(parent: Node3D, rect: Rect2, width: float, top_mat: Material, side_mat: Material) -> void:
	var c: float = width # corner chamfer matches the pavement width
	var outer: Array[Vector2] = [
		rect.position + Vector2(c, 0), Vector2(rect.end.x - c, rect.position.y), Vector2(rect.end.x, rect.position.y + c),
		Vector2(rect.end.x, rect.end.y - c), Vector2(rect.end.x - c, rect.end.y), Vector2(rect.position.x + c, rect.end.y),
		Vector2(rect.position.x, rect.end.y - c), Vector2(rect.position.x, rect.position.y + c)]
	var lawn: Rect2 = rect.grow(-width)
	var tl: Vector2 = lawn.position
	var tr := Vector2(lawn.end.x, lawn.position.y)
	var br: Vector2 = lawn.end
	var bl := Vector2(lawn.position.x, lawn.end.y)
	var inner: Array[Vector2] = [tl, tr, tr, br, br, bl, bl, tl]
	var centre: Vector2 = rect.get_center()
	var y1: float = ROAD_LIFT + CURB
	var y0: float = -0.6
	var top := SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := SurfaceTool.new()
	sides.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in outer.size():
		var n: int = (k + 1) % outer.size()
		var a: Vector2 = outer[k] - centre
		var b: Vector2 = outer[n] - centre
		var ia: Vector2 = inner[k] - centre
		var ib: Vector2 = inner[n] - centre
		top.set_normal(Vector3.UP)
		# Same winding as the outline's (centre, a, b) fan.
		var quad: Array[Vector2] = [a, b, ia]
		if ia != ib:
			quad = [a, b, ib, a, ib, ia]
		for v in quad:
			top.set_uv((v + centre) * 0.5)
			top.add_vertex(Vector3(v.x, y1, v.y))
		_wall(sides, a, b, y1, y0) # street kerb
		if ia != ib:
			_wall(sides, ib, ia, y1, y1 - 0.4) # lawn edge
	top.generate_tangents()
	sides.generate_tangents()
	var mesh := top.commit()
	sides.commit(mesh)
	mesh.surface_set_material(0, top_mat)
	mesh.surface_set_material(1, side_mat)
	var body := StaticBody3D.new()
	body.name = "Pavement"
	body.set_meta(&"surface", "sidewalk")
	parent.add_child(body)
	body.position = Vector3(centre.x, 0, centre.y)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	body.add_child(mi)
	var shape := CollisionShape3D.new()
	shape.name = "Collider"
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)


## A vertical face from a to b, facing right of a->b (outward for a clockwise
## outline seen from above).
func _wall(st: SurfaceTool, a: Vector2, b: Vector2, y_top: float, y_bottom: float) -> void:
	var normal: Vector3 = Vector3(b.y - a.y, 0, -(b.x - a.x)).normalized()
	var length: float = a.distance_to(b)
	st.set_normal(normal)
	for v in [[a, y_top, 0.0], [b, y_bottom, length], [b, y_top, length], [a, y_top, 0.0], [a, y_bottom, 0.0], [b, y_bottom, length]]:
		st.set_uv(Vector2(v[2], v[1]) * 0.5)
		st.add_vertex(Vector3(v[0].x, v[1], v[0].y))


func _pavement_material() -> StandardMaterial3D:
	var ph := "res://assets/textures/sidewalk"
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(ph + "/sidewalk_albedo.jpg")
	mat.normal_enabled = true
	mat.normal_texture = load(ph + "/sidewalk_normal.jpg")
	mat.roughness_texture = load(ph + "/sidewalk_roughness.jpg")
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.5
	ResourceSaver.save(mat, "res://resources/materials/pavement.tres")
	return load("res://resources/materials/pavement.tres")


func _line_furniture(block: Node3D, rect: Rect2, top: float) -> void:
	var edges := [[rect.position, Vector2(rect.end.x, rect.position.y)], [Vector2(rect.end.x, rect.position.y), rect.end],
		[rect.end, Vector2(rect.position.x, rect.end.y)], [Vector2(rect.position.x, rect.end.y), rect.position]]
	var lamp_n: int = 0
	var tree_n: int = 0
	for edge in edges:
		var a: Vector2 = edge[0]
		var b: Vector2 = edge[1]
		var along: Vector2 = (b - a).normalized()
		var outward := Vector2(along.y, -along.x) # towards the street
		var length: float = a.distance_to(b)
		var s: float = 16.0
		var k: int = 0
		while s < length - 14.0:
			var p: Vector2 = a + along * s - outward * 0.9
			if k % 2 == 0:
				# Lamp arm reaches over the street.
				var lamp: Node3D = _place(block, "street/street_lamp", Vector3(p.x, top, p.y), _yaw_towards(outward, "street/street_lamp"))
				lamp.name = "Lamp%d" % lamp_n
				lamp_n += 1
			else:
				var q: Vector2 = p - outward * 0.8
				_plant(["oak_b", "ash_a", "aspen_a"][_rng.randi_range(0, 2)], Vector3(q.x, top, q.y), _rng.randf_range(0.6, 0.75))
				tree_n += 1
			# Street furniture halfway between, set back on the pavement, and a
			# hydrant at the kerb now and then.
			if s + 8.5 < length - 14.0:
				var f: Vector2 = a + along * (s + 8.5) - outward * 3.4
				var facing: float = atan2(outward.x, outward.y)
				var kind: String = ["bench", "trash_can", "planter", "bench", "utility_box", "trash_can", "power_box"][_rng.randi_range(0, 6)]
				_instance(kind, Vector3(f.x, top, f.y), facing, 1.0, true)
				if _rng.randf() < 0.3:
					var h: Vector2 = a + along * (s + 5.0) - outward * 0.7
					_instance("fire_hydrant", Vector3(h.x, top, h.y), _rng.randf() * TAU, 1.0, true)
			s += 17.0
			k += 1


## Yaw that turns a prop's reaching arm (its mesh offset from the origin) to `dir`.
func _yaw_towards(dir: Vector2, scene: String) -> float:
	var aabb: AABB = _scene_aabb(scene)
	var arm := Vector2(aabb.get_center().x, aabb.get_center().z)
	if arm.length() < 0.1:
		arm = Vector2(1, 0)
	# Node yaw r maps local (x, z) to world (x cos r + z sin r, -x sin r + z cos r).
	return atan2(dir.x, dir.y) - atan2(arm.x, arm.y)


# --- Roadside -------------------------------------------------------------------------

func _build_guardrails(parent: Node3D) -> void:
	var section: Mesh = load("res://assets/models/guardrail/guardrail.res")
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		if road.def.kind == "city":
			continue
		var edge: float = road.half + ROAD_STYLE[road.def.kind].shoulder + 0.3
		for side in [-1.0, 1.0]:
			var run: PackedVector3Array = PackedVector3Array()
			var runs: Array[PackedVector3Array] = []
			var pts: PackedVector3Array = road.points
			for k in range(0, pts.size(), 2):
				var p: Vector3 = pts[k] + road.rights[k] * side * edge
				var drop: float = pts[k].y - height_at(Vector2(p.x, p.z) + Vector2(road.rights[k].x, road.rights[k].z) * side * 3.0)
				var needed: bool = _on_bridge(road, road.dist[k]) or drop > 1.4
				var in_junction: bool = road.dist[k] < road.trim_start + 6.0 or road.dist[k] > road.length - road.trim_end - 6.0
				if needed and not in_junction:
					run.append(p + Vector3.UP * (ROAD_LIFT - 0.05))
				elif run.size() > 0:
					runs.append(run)
					run = PackedVector3Array()
			if run.size() > 0:
				runs.append(run)
			for r in runs.size():
				if runs[r].size() < 6:
					continue
				var path: Path3D = GUARDRAIL_RUN.new()
				path.name = "%s_%s_%d" % [road_name, "R" if side > 0 else "L", r]
				var curve := Curve3D.new()
				curve.bake_interval = 0.5
				# Rails face the road: the run goes along the road on the right, against it on the left.
				var seq: PackedVector3Array = runs[r]
				if side < 0.0:
					seq.reverse()
				for k in range(0, seq.size(), 3):
					curve.add_point(seq[k])
				curve.add_point(seq[seq.size() - 1])
				path.curve = curve
				path.set(&"section_mesh", section)
				parent.add_child(path)


func _build_road_furniture(parent: Node3D) -> void:
	# Traffic lights at city crossings: right-hand kerb of each approach.
	var signals := _child(parent, "Signals")
	for node_name in _node_roads:
		if not node_name.begins_with("c_"):
			continue
		var list: Array = _node_roads[node_name]
		if list.size() < 3:
			continue
		for entry in list:
			var road: Dictionary = _roads[entry[0]]
			var i: int = road.i0 if road.has("i0") else 0
			var s: float = road.trim_start if entry[1] else road.length - road.trim_end
			i = _index_at(road, s)
			var p: Vector3 = road.points[i]
			var r: Vector3 = road.rights[i]
			# Arriving traffic drives towards the node: along the road at its end, against it at its start.
			var forward: Vector3 = (_nodes[node_name] - p)
			forward.y = 0.0
			forward = forward.normalized()
			var right: Vector3 = forward.cross(Vector3.UP).normalized()
			var foot: Vector3 = p + right * (road.half + ROAD_STYLE.city.shoulder + 1.0) - forward * 1.0
			var yaw: float = _yaw_towards(Vector2(-right.x, -right.z), "street/traffic_light")
			var light: Node3D = _place(signals, "street/traffic_light", Vector3(foot.x, ROAD_LIFT + CURB, foot.z), yaw)
			light.name = "Signal_%s_%s" % [node_name, entry[0]]
	# Warning signs before bridges, speed signs on the ring.
	var signs := _child(parent, "Signs")
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		if road.bridge_range.x < 0.0:
			continue
		for end in [0, 1]:
			var s: float = road.bridge_range.x - 70.0 if end == 0 else road.bridge_range.y + 70.0
			var i: int = _index_at(road, s)
			var forward: Vector3 = _tangent(road.points, i) * (1.0 if end == 0 else -1.0)
			forward.y = 0.0
			var right: Vector3 = forward.normalized().cross(Vector3.UP)
			var p: Vector3 = road.points[i] + right * (road.half + ROAD_STYLE[road.def.kind].shoulder + 1.8)
			var board: Node3D = _place(signs, "street/sign_warning", Vector3(p.x, height_at(Vector2(p.x, p.z)), p.z), atan2(-forward.x, -forward.z))
			board.name = "IceWarning_%s_%d" % [road_name, end]
	for k in 3:
		var road: Dictionary = _roads[["ring_ne", "ring_es", "ring_sn"][k]]
		var i: int = _index_at(road, road.trim_start + 60.0)
		var forward: Vector3 = _tangent(road.points, i)
		forward.y = 0.0
		var right: Vector3 = forward.normalized().cross(Vector3.UP)
		var p: Vector3 = road.points[i] + right * (road.half + ROAD_STYLE.ring.shoulder + 1.8)
		var speed: Node3D = _place(signs, "street/sign_speed", Vector3(p.x, height_at(Vector2(p.x, p.z)), p.z), atan2(-forward.x, -forward.z))
		speed.name = "Speed_%d" % k
	_build_sign_gantries(signs)


## Overhead direction signs across the ring road, one per ring section on a
## straight, its legs on the verges. The model is a little narrower than the
## ring, so the model is widened; its leg colliders sit beside it, unscaled.
func _build_sign_gantries(parent: Node3D) -> void:
	var aabb: AABB = _scene_aabb("street/sign_gantry")
	var n: int = 0
	for road_name in ["ring_ne", "ring_es", "ring_sn"]:
		var road: Dictionary = _roads[road_name]
		var leg: float = road.half + ROAD_STYLE.ring.shoulder + 1.2
		var s: float = road.length * 0.5
		while s < road.length - road.trim_end - 80.0:
			var i: int = _index_at(road, s)
			s += 20.0
			var forward: Vector3 = _tangent(road.points, i)
			forward.y = 0.0
			forward = forward.normalized()
			var ahead: Vector3 = _tangent(road.points, _index_at(road, road.dist[i] + 60.0))
			ahead.y = 0.0
			if _on_bridge(road, road.dist[i]) or _on_bridge(road, road.dist[i] + 60.0) or forward.angle_to(ahead.normalized()) > 0.05:
				continue
			var p: Vector3 = road.points[i] + Vector3.UP * (ROAD_LIFT - 0.3)
			# Sign faces (local +Z) towards the traffic driving along the road.
			var gantry := Node3D.new()
			gantry.name = "Gantry_%d" % n
			parent.add_child(gantry)
			gantry.transform = Transform3D(Basis(Vector3.UP, atan2(-forward.x, -forward.z)), p)
			var model: Node3D = _place(gantry, "street/sign_gantry", Vector3.ZERO, 0.0)
			model.scale.x = leg / (aabb.size.x * 0.5)
			var body := StaticBody3D.new()
			body.name = "Legs"
			body.set_meta(&"kind", "wall")
			gantry.add_child(body)
			for x in [-leg, leg]:
				var shape := CollisionShape3D.new()
				shape.name = "LegLeft" if x < 0.0 else "LegRight"
				var box := BoxShape3D.new()
				box.size = Vector3(0.5, aabb.size.y, aabb.size.z)
				shape.shape = box
				shape.position = Vector3(x, aabb.size.y * 0.5, aabb.get_center().z)
				body.add_child(shape)
			_keep_out.append([Vector2(p.x, p.z), Vector2(p.x, p.z), 2.0])
			n += 1
			break


# --- Countryside -----------------------------------------------------------------------

## Life along the country roads: a power line on poles beside the country
## road, a few farmhouses with mailboxes, fences and hay bales, and
## billboards facing the ring road.
func _build_countryside(parent: Node3D) -> void:
	_build_power_line(parent, _roads["country"])
	_build_farms(parent)
	_build_billboards(parent)


func _build_power_line(parent: Node3D, road: Dictionary) -> void:
	const SPACING := 40.0
	var size: Vector3 = _scene_size("street/power_pole")
	var tops: Array = [] # per pole: [left, middle, right] wire attach points, or null for a gap
	var s: float = 20.0
	while s < road.length - 20.0:
		var i: int = _index_at(road, s)
		s += SPACING
		var right: Vector3 = road.rights[i]
		var p: Vector3 = road.points[i] + right * (road.half + ROAD_STYLE[road.def.kind].shoulder + 5.5)
		var q := Vector2(p.x, p.z)
		if _on_bridge(road, road.dist[i]) or not _clear_of_everything(Vector3(q.x, 0, q.y), 0.0) or _road_distance(q) < 4.0:
			tops.append(null)
			continue
		var base := Vector3(q.x, height_at(q) - 0.2, q.y)
		# Cross-arm (local X) across the line, i.e. along the road's right.
		var yaw: float = atan2(-right.z, right.x)
		_instance("power_pole", base, yaw, 1.0, true)
		_keep_out.append([q, q, 1.0])
		var arm := Vector3(right.x, 0.0, right.z).normalized()
		var top_y: float = base.y + size.y
		tops.append([base + arm * -0.78 + Vector3.UP * (size.y - 0.55), base + Vector3.UP * (size.y - 0.1), base + arm * 0.78 + Vector3.UP * (size.y - 0.55)])
	# Wires: thin dark tubes sagging between neighbouring poles.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in tops.size() - 1:
		if tops[k] == null or tops[k + 1] == null:
			continue
		for w in 3:
			_wire(st, tops[k][w], tops[k + 1][w], 0.012, 0.9)
	var wires := MeshInstance3D.new()
	wires.name = "PowerLine"
	var mesh: ArrayMesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.06, 0.06, 0.06)
	mat.roughness = 0.6
	mesh.surface_set_material(0, mat)
	wires.mesh = mesh
	wires.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	wires.visibility_range_end = 400.0
	parent.add_child(wires)


## A sagging wire (catenary-like parabola) as a 4-sided tube.
func _wire(st: SurfaceTool, a: Vector3, b: Vector3, radius: float, sag: float) -> void:
	const SEGMENTS := 8
	var along: Vector3 = (b - a).normalized()
	var side: Vector3 = along.cross(Vector3.UP).normalized()
	var up: Vector3 = side.cross(along).normalized()
	var ring := [side * radius, up * radius, -side * radius, -up * radius]
	for n in SEGMENTS:
		var t0: float = float(n) / SEGMENTS
		var t1: float = float(n + 1) / SEGMENTS
		var p0: Vector3 = a.lerp(b, t0) + Vector3.DOWN * sag * 4.0 * t0 * (1.0 - t0)
		var p1: Vector3 = a.lerp(b, t1) + Vector3.DOWN * sag * 4.0 * t1 * (1.0 - t1)
		for r in 4:
			var c0: Vector3 = ring[r]
			var c1: Vector3 = ring[(r + 1) % 4]
			var normal: Vector3 = (c0 + c1).normalized()
			for v in [p0 + c0, p1 + c0, p1 + c1, p0 + c0, p1 + c1, p0 + c1]:
				st.set_normal(normal)
				st.add_vertex(v)


## Farmhouses, one of each kind in turn, along the country road and the ring.
const FARM_HOUSES := ["house_small", "house_onestory", "house_modern", "house_wood"]
const FARM_ROADS := ["country", "ring_ne", "ring_es", "ring_sn"]
const FARM_COUNT := 8
## Least distance between two farmhouses (m).
const FARM_SPACING := 160.0
## Most the ground may rise across a yard before levelling (m).
const FARM_MAX_RELIEF := 3.5
## Most forest a yard may clear (mean density 0..1).
const FARM_MAX_FOREST := 0.6
## The levelled yard blends into the land over this distance (m).
const FARM_BLEND := 12.0

## Planned farm sites (see _farm_site).
var _farms: Array[Dictionary] = []


## Picks the farm sites before the ground is painted: each yard is levelled to
## its house and cleared of forest, so it is painted as meadow and the trees
## and clutter planted later stay out of it.
func _plan_farms() -> void:
	for road_name in FARM_ROADS:
		var road: Dictionary = _roads[road_name]
		var s: float = road.trim_start + 50.0
		while s < road.length - road.trim_end - 50.0 and _farms.size() < FARM_COUNT:
			var i: int = _index_at(road, s)
			s += 25.0
			var house: String = FARM_HOUSES[_farms.size() % FARM_HOUSES.size()]
			for side in [-1.0, 1.0]:
				var site: Dictionary = _farm_site(road, i, side, house)
				if site.is_empty():
					continue
				_farms.append(site)
				_level_yard(site)
				_keep_out.append([site.centre, site.centre, maxf(site.size.x, site.size.z) * 0.5 + 8.0])
				s += FARM_SPACING
				break
	print("    %d farms planned" % _farms.size())


## A farmyard beside road point `i` on `side` (+1 right): the house fronting
## the road, a yard with hay bales to one side and a fence behind. Empty when
## the yard would touch a road, the river, a town or another farm, or sits on
## ground too steep or too wooded.
## {road, i, house, size, centre, out, along, yaw, ground, u (Vector2), v (Vector2)}
func _farm_site(road: Dictionary, i: int, side: float, house: String) -> Dictionary:
	if _on_bridge(road, road.dist[i]):
		return {}
	var size: Vector3 = _scene_size("buildings/" + house)
	var right: Vector3 = road.rights[i] * side
	var out := Vector2(right.x, right.z).normalized()
	var along := Vector2(-out.y, out.x)
	var centre: Vector2 = Vector2(road.points[i].x, road.points[i].z) + out * (road.half + ROAD_STYLE[road.def.kind].shoulder + 9.0 + size.z * 0.5)
	for other in _farms:
		if (other.centre as Vector2).distance_to(centre) < FARM_SPACING:
			return {}
	for node_name in _nodes:
		var n: Vector3 = _nodes[node_name]
		if Vector2(n.x, n.z).distance_to(centre) < 60.0:
			return {}
	# Yard extent in house coordinates: u along the road, v away from it.
	var u := Vector2(-size.x * 0.5 - 4.0, size.x * 0.5 + 16.0)
	var v := Vector2(-size.z * 0.5 - 3.0, size.z * 0.5 + 8.0)
	var lo: float = INF
	var hi: float = -INF
	var forest: float = 0.0
	var samples: int = 0
	var floor_sum: float = 0.0
	var floor_samples: int = 0
	var a: float = u.x
	while a <= u.y:
		var b: float = v.x
		while b <= v.y:
			var p: Vector2 = centre + along * a + out * b
			if not _yard_ground_ok(p):
				return {}
			var h: float = height_at(p)
			lo = minf(lo, h)
			hi = maxf(hi, h)
			forest += _forest_at(p)
			samples += 1
			if absf(a) <= size.x * 0.5 and absf(b) <= size.z * 0.5:
				floor_sum += h
				floor_samples += 1
			b += 2.0
		a += 2.0
	if hi - lo > FARM_MAX_RELIEF or forest / samples > FARM_MAX_FOREST:
		return {}
	return {
		"road": road, "i": i, "house": house, "size": size, "centre": centre,
		"out": out, "along": along, "u": u, "v": v,
		# Front (local +Z) faces the road.
		"yaw": atan2(-out.x, -out.y),
		"ground": floor_sum / maxf(floor_samples, 1.0),
	}


func _yard_ground_ok(p: Vector2) -> bool:
	if _road_distance(p) < 4.0:
		return false
	if p.y > Layout.RIVER_Z.x - 12.0 and p.y < Layout.RIVER_Z.y + 12.0:
		return false
	if p.x < Layout.GROUND_X.x + 40.0 or p.x > Layout.GROUND_X.y - 40.0 or p.y < Layout.GROUND_Z.x + 40.0 or p.y > Layout.GROUND_Z.y - 40.0:
		return false
	for zone in _flat_zones:
		if zone.grow(10.0).has_point(p):
			return false
	return true


## Levels a farmyard to its house floor, blending into the land around it
## (never on a road's embankment), and clears the forest there.
func _level_yard(site: Dictionary) -> void:
	var c: Vector2 = site.centre
	var u: Vector2 = site.u
	var v: Vector2 = site.v
	var reach: float = maxf(maxf(-u.x, u.y), maxf(-v.x, v.y)) + FARM_BLEND
	for z in range(floori(c.y - reach), ceili(c.y + reach) + 1):
		for x in range(floori(c.x - reach), ceili(c.x + reach) + 1):
			var cx: int = x - TERRAIN_ORIGIN.x
			var cz: int = z - TERRAIN_ORIGIN.y
			if cx < 0 or cz < 0 or cx >= TERRAIN_SIZE or cz >= TERRAIN_SIZE:
				continue
			var d: Vector2 = _world_of(cx, cz) - c
			var a: float = d.dot(site.along)
			var b: float = d.dot(site.out)
			var outside := Vector2(maxf(maxf(u.x - a, a - u.y), 0.0), maxf(maxf(v.x - b, b - v.y), 0.0))
			var w: float = 1.0 - smoothstep(0.0, FARM_BLEND, outside.length())
			if w <= 0.0:
				continue
			var i: int = _cell(cx, cz)
			w *= smoothstep(2.0, 6.0, _road_d[i])
			_heights[i] = lerpf(_heights[i], site.ground, w)
			_forest[i] *= 1.0 - w


## The planned farms: house, mailbox at the road, a fence across the back with
## weeds along it, hay bales in the yard and a power box on the wall.
func _build_farms(parent: Node3D) -> void:
	var fence_w: float = _scene_size("street/fence_wood").x
	for n in _farms.size():
		var site: Dictionary = _farms[n]
		var road: Dictionary = site.road
		var size: Vector3 = site.size
		var c: Vector2 = site.centre
		var out: Vector2 = site.out
		var along: Vector2 = site.along
		var yaw: float = site.yaw
		var b: Node3D = _place(parent, "buildings/" + site.house, Vector3(c.x, site.ground - 0.1, c.y), yaw)
		b.name = "Farm_%d" % n
		_occluders.append(Rect2(c - Vector2(size.x, size.z) * 0.5, Vector2(size.x, size.z)))
		var kerb: Vector2 = Vector2(road.points[site.i].x, road.points[site.i].z) + out * (road.half + ROAD_STYLE[road.def.kind].shoulder + 2.2)
		_instance("mailbox", _ground_at(kerb + along * 4.0), yaw, 1.0, true)
		var back: Vector2 = c + out * (size.z * 0.5 + 6.0)
		var half_n: int = ceili((size.x * 0.5 + 6.0) / fence_w)
		for k in range(-half_n, half_n + 1):
			var f: Vector2 = back + along * (k * fence_w)
			_instance("fence_wood", _ground_at(f, -0.05), yaw, 1.0, true)
			if _rng.randf() < 0.6:
				var w: Vector2 = f - out * 0.9 + along * _rng.randf_range(-0.8, 0.8)
				_instance("weeds", _ground_at(w), _rng.randf() * TAU, _rng.randf_range(0.8, 1.4), false)
		for k in _rng.randi_range(3, 6):
			var h: Vector2 = c + along * (size.x * 0.5 + _rng.randf_range(5.0, 13.0)) + out * _rng.randf_range(-size.z * 0.4, size.z * 0.5 + 3.0)
			_instance("hay_bale", _ground_at(h, -0.05), _rng.randf() * TAU, 1.0, true)
		var box: Vector2 = c - along * (size.x * 0.5 + 0.6) - out * (size.z * 0.2)
		_instance("power_box", _ground_at(box), yaw - PI * 0.5, 1.0, true)


func _ground_at(q: Vector2, lift: float = 0.0) -> Vector3:
	return Vector3(q.x, height_at(q) + lift, q.y)


## Billboards on the outside of the ring road, facing the traffic.
func _build_billboards(parent: Node3D) -> void:
	var ring: Array = []
	for road_name in _roads:
		if _roads[road_name].def.kind == "ring":
			ring.append(road_name)
	var n: int = 0
	for road_name in ring:
		var road: Dictionary = _roads[road_name]
		var s: float = road.length * 0.3
		while s < road.length - 60.0 and n < 8:
			var i: int = _index_at(road, s)
			s += road.length * 0.4
			for side in [1.0, -1.0]:
				var out: Vector3 = road.rights[i] * side
				var p: Vector3 = road.points[i] + out * (road.half + ROAD_STYLE.ring.shoulder + 9.0)
				var q := Vector2(p.x, p.z)
				if _on_bridge(road, road.dist[i]) or not _clear_of_everything(Vector3(q.x, 0, q.y), 3.0) or _road_distance(q) < 7.0:
					continue
				# Face back along the road, angled a little towards it.
				var tangent := Vector3(road.rights[i].z, 0.0, -road.rights[i].x)
				var face: Vector3 = (-tangent * 0.8 - out * 0.6).normalized()
				var b: Node3D = _place(parent, "street/billboard", Vector3(q.x, height_at(q) - 0.1, q.y), atan2(face.x, face.z))
				b.name = "Billboard_%d" % n
				_keep_out.append([q, q, 4.0])
				n += 1
				break


# --- Vegetation -----------------------------------------------------------------------

func _build_vegetation(parent: Node3D) -> void:
	# Roadside trees: instanced like the forest, but close enough to hit, so
	# their trunks get colliders.
	var roadside_ids := ["pine_a", "pine_b", "pine_c", "oak_a", "ash_a", "aspen_a"]
	var count: int = 0
	for road_name in _roads:
		var road: Dictionary = _roads[road_name]
		if road.def.kind == "city":
			continue
		var s: float = 15.0
		while s < road.length - 15.0:
			var i: int = _index_at(road, s)
			for side in [-1.0, 1.0]:
				var gap: float = road.half + ROAD_STYLE[road.def.kind].shoulder + _rng.randf_range(5.0, 14.0)
				var p: Vector3 = road.points[i] + road.rights[i] * side * gap
				var q := Vector2(p.x, p.z)
				var density: float = _forest_at(q)
				if _rng.randf() < 0.25 + density and _clear_of_everything(Vector3(q.x, 0, q.y), 1.5) and _slope_at(q) < 0.5:
					var id: String = roadside_ids[_rng.randi_range(0, roadside_ids.size() - 1)]
					_plant(id, Vector3(q.x, height_at(q) - 0.1, q.y), _rng.randf_range(0.85, 1.2))
					count += 1
			s += _rng.randf_range(9.0, 18.0)
	# The forest beyond: Terrain3D instances (paint more in the editor).
	# Few species: every species costs a draw per instancer cell in view.
	var forest := ["pine_a", "pine_c", "pine_b", "oak_a", "aspen_a"]
	var pines: int = 3 # forest[0..pines-1] are conifers
	var x: float = Layout.GROUND_X.x - 200.0
	var trees: int = 0
	while x < Layout.GROUND_X.y + 200.0:
		var z: float = Layout.GROUND_Z.x - 200.0
		while z < Layout.GROUND_Z.y + 200.0:
			var q := Vector2(x + _rng.randf_range(-3.5, 3.5), z + _rng.randf_range(-3.5, 3.5))
			var density: float = _forest_at(q)
			var near_road: float = _road_distance(q)
			if near_road > 16.0 and _rng.randf() < density * 0.9 and _clear_of_everything(Vector3(q.x, 0, q.y), 6.0) and _slope_at(q) < 0.7:
				var pick: int = _rng.randi_range(0, forest.size() - 1)
				# Pines on the hills, broadleaves low down.
				if height_at(q) > 6.0 and _rng.randf() < 0.7:
					pick = _rng.randi_range(0, pines - 1)
				_instance(forest[pick], Vector3(q.x, height_at(q) - 0.15, q.y), _rng.randf() * TAU, _rng.randf_range(0.8, 1.3), false)
				trees += 1
				if _rng.randf() < 0.5:
					var b := q + Vector2(_rng.randf_range(-4, 4), _rng.randf_range(-4, 4))
					_instance("bush_a", Vector3(b.x, height_at(b) - 0.05, b.y), _rng.randf() * TAU, _rng.randf_range(0.7, 1.4), false)
			z += 7.0
		x += 7.0
	_scatter_clutter()
	var total: int = _register_instances(parent)
	var ids: Array = _instanced.keys()
	print("    %d roadside trees, %d forest trees, %d instances of %d kinds, %d colliders" % [count, trees, total, ids.size(), _trunks.size() + _boxes.size() / 7])


## Hands everything planted and placed so far to the Terrain3D instancer (one
## mesh asset per kind), adds the PropColliders body for their colliders,
## bakes the ground shading, scatters grass and saves the terrain. Returns the
## number of instances.
func _register_instances(parent: Node3D) -> int:
	# Everything planted and placed above goes to the Terrain3D instancer.
	var assets: Object = _terrain.get(&"assets")
	var instancer: Object = _terrain.get(&"instancer")
	var ids: Array = _instanced.keys()
	var total: int = 0
	for k in ids.size():
		var spec: Array = _spec(ids[k])
		var mesh_asset: Resource = ClassDB.instantiate(&"Terrain3DMeshAsset")
		mesh_asset.set(&"name", ids[k])
		mesh_asset.set(&"scene_file", _scene(spec[0]))
		# Trees: full mesh near the road, impostor cards out to where the haze
		# swallows them; only the full mesh casts shadows.
		mesh_asset.set(&"lod0_range", spec[1])
		if spec[2] > 0.0:
			mesh_asset.set(&"lod1_range", spec[2])
		mesh_asset.set(&"fade_margin", minf(15.0, spec[1] * 0.2))
		mesh_asset.set(&"last_shadow_lod", 0)
		mesh_asset.set(&"cast_shadows", GeometryInstance3D.SHADOW_CASTING_SETTING_ON if spec[3] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
		assets.call(&"set_mesh_asset", k, mesh_asset)
		instancer.call(&"add_transforms", k, _instanced[ids[k]], PackedColorArray(), true)
		total += _instanced[ids[k]].size()
	var colliders: StaticBody3D = StaticBody3D.new()
	colliders.name = "InstanceColliders"
	colliders.set_script(load("res://scripts/world/prop_colliders.gd"))
	colliders.set_meta(&"kind", "wall")
	parent.add_child(colliders)
	colliders.set(&"cylinders", _trunks)
	colliders.set(&"boxes", _boxes)
	_bake_ground_shading()
	_scatter_grass(assets, ids.size())
	_terrain.get(&"data").call(&"save_directory", data_dir + "/terrain")
	ResourceSaver.save(assets, data_dir + "/terrain_assets.tres")
	return total


var _block_rects: Array[Rect2] = []


func _in_city_block(q: Vector2) -> bool:
	if _block_rects.is_empty():
		_block_rects = _city_block_rects()
	for r in _block_rects:
		if r.grow(1.0).has_point(q):
			return true
	return false


## Plants a tree drawn by the instancer, with a trunk collider and canopy shade.
func _plant(id: String, position: Vector3, scale: float) -> void:
	_instance(id, position, _rng.randf() * TAU, scale, true)


## Adds one instance of kind `id` (see _spec) for the Terrain3D instancer. With
## `collide`, the prop scene's collider (trunk cylinder or box) is added to
## the InstanceColliders body. Trees also shade the ground under them.
func _instance(id: String, position: Vector3, yaw: float, scale: float, collide: bool) -> void:
	var list: Array = _instanced.get_or_add(id, [] as Array[Transform3D])
	list.append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale), position))
	var spec: Array = _spec(id)
	if spec[0].begins_with("trees/") and id != "bush_a":
		_canopies.append(Vector3(position.x, position.z, 3.5 * scale))
	elif id == "bush_a":
		_canopies.append(Vector3(position.x, position.z, 1.2 * scale))
	if not collide:
		return
	var shape: Dictionary = _collider_of(spec[0])
	if shape.is_empty():
		return
	if shape.kind == "cylinder":
		_trunks.append(Vector4(position.x, position.y, position.z, shape.radius * scale))
	else:
		var centre: Vector3 = Basis(Vector3.UP, yaw) * (shape.centre * scale)
		var size: Vector3 = shape.size * scale
		_boxes.append_array([position.x + centre.x, position.y + centre.y - size.y * 0.5, position.z + centre.z, yaw, size.x, size.y, size.z])


## The collider of a prop scene: {kind: "cylinder", radius} or {kind: "box",
## centre, size}, or {} when it has none.
func _collider_of(path: String) -> Dictionary:
	if _colliders.has(path):
		return _colliders[path]
	var out: Dictionary = {}
	var scene: Node = _scene(path).instantiate()
	for cs: CollisionShape3D in scene.find_children("*", "CollisionShape3D", true, false):
		if cs.shape is CylinderShape3D:
			out = {"kind": "cylinder", "radius": (cs.shape as CylinderShape3D).radius}
		elif cs.shape is BoxShape3D:
			out = {"kind": "box", "centre": cs.position, "size": (cs.shape as BoxShape3D).size}
	scene.free()
	_colliders[path] = out
	return out


## Ground clutter drawn by the instancer: ferns, shrubs, stumps, fallen logs
## and mossy rocks in and around the forest; wild flowers along the roads;
## boulders in the fields and big rocks on the hills. Things a car can reach
## (near the roads) get colliders.
func _scatter_clutter() -> void:
	var noise := FastNoiseLite.new()
	noise.seed = SEED + 31
	noise.frequency = 1.0 / 30.0
	var x: float = Layout.GROUND_X.x - 150.0
	while x < Layout.GROUND_X.y + 150.0:
		var z: float = Layout.GROUND_Z.x - 150.0
		while z < Layout.GROUND_Z.y + 150.0:
			var q := Vector2(x + _rng.randf_range(-2.5, 2.5), z + _rng.randf_range(-2.5, 2.5))
			z += 5.0
			var road: float = _road_distance(q)
			if road < 5.0 or _in_city_block(q) or not _clear_of_everything(Vector3(q.x, 0, q.y), 2.0):
				continue
			var forest: float = _forest_at(q)
			var slope: float = _slope_at(q)
			var patch: float = noise.get_noise_2d(q.x, q.y) * 0.5 + 0.5
			var near: bool = road < 30.0
			var r: float = _rng.randf()
			var y: float = height_at(q)
			if forest > 0.25:
				if r < 0.35 * forest * patch:
					for n in _rng.randi_range(1, 3):
						var f := q + Vector2(_rng.randf_range(-1.5, 1.5), _rng.randf_range(-1.5, 1.5))
						_instance("fern", Vector3(f.x, height_at(f) - 0.05, f.y), _rng.randf() * TAU, _rng.randf_range(0.7, 1.3), false)
				elif r < 0.35 * forest * patch + 0.06 * forest:
					_instance("shrub_b", Vector3(q.x, y - 0.1, q.y), _rng.randf() * TAU, _rng.randf_range(0.6, 1.1), false)
				elif r < 0.35 * forest * patch + 0.075 * forest:
					_instance("stump", Vector3(q.x, y - 0.05, q.y), _rng.randf() * TAU, _rng.randf_range(0.8, 1.2), near)
				elif r < 0.35 * forest * patch + 0.09 * forest:
					_instance("log", Vector3(q.x, y - 0.05, q.y), _rng.randf() * TAU, _rng.randf_range(0.9, 1.4), near)
				elif r < 0.35 * forest * patch + 0.1 * forest:
					_instance(["rock_moss_a", "rock_moss_b"][_rng.randi() % 2], Vector3(q.x, y - 0.3, q.y), _rng.randf() * TAU, _rng.randf_range(0.5, 0.9), near)
			elif slope > 0.35 and r < 0.03:
				_instance(["rock_a", "rock_b"][_rng.randi() % 2], Vector3(q.x, y - 0.5, q.y), _rng.randf() * TAU, _rng.randf_range(0.5, 1.0), near)
			else:
				if near and r < 0.18 * patch:
					for n in _rng.randi_range(3, 7):
						var f := q + Vector2(_rng.randf_range(-2.0, 2.0), _rng.randf_range(-2.0, 2.0))
						_instance("dandelion", Vector3(f.x, height_at(f) - 0.02, f.y), _rng.randf() * TAU, _rng.randf_range(0.8, 1.3), false)
				elif r > 0.996:
					_instance("boulder", Vector3(q.x, y - 0.2, q.y), _rng.randf() * TAU, _rng.randf_range(0.8, 1.6), near)
				elif r > 0.985 and forest > 0.05:
					_instance("shrub_b", Vector3(q.x, y - 0.1, q.y), _rng.randf() * TAU, _rng.randf_range(0.6, 1.0), false)
		x += 5.0


## Grass clumps (Terrain3D instances, mesh asset `id`) wherever a car can see
## them up close: within 40 m of the open roads and on the city lawns. Patchy,
## thinner in the forest and on steep or bare ground. They draw within 45 m
## of the camera only; paint more or erase in the editor with the instancer.
func _scatter_grass(assets: Object, id: int) -> void:
	var mesh_asset: Resource = ClassDB.instantiate(&"Terrain3DMeshAsset")
	mesh_asset.set(&"name", "grass_clump")
	mesh_asset.set(&"scene_file", load("%s/ground/grass_clump.tscn" % PROPS))
	mesh_asset.set(&"lod0_range", 45.0)
	mesh_asset.set(&"fade_margin", 10.0)
	mesh_asset.set(&"cast_shadows", GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	assets.call(&"set_mesh_asset", id, mesh_asset)
	var patches := FastNoiseLite.new()
	patches.seed = SEED + 21
	patches.frequency = 1.0 / 14.0
	var river: Vector2 = Layout.RIVER_Z
	var transforms: Array[Transform3D] = []
	const STEP := 1.0
	var x: float = Layout.GROUND_X.x - 150.0
	while x < Layout.GROUND_X.y + 150.0:
		var z: float = Layout.GROUND_Z.x - 150.0
		while z < Layout.GROUND_Z.y + 150.0:
			var q := Vector2(x + _rng.randf_range(-0.6, 0.6), z + _rng.randf_range(-0.6, 0.6))
			z += STEP
			var on_lawn := false
			for lawn in _lawns:
				if lawn.grow(-1.4).has_point(q): # clumps spread ~1 m; keep off the pavement
					on_lawn = true
			var d: float = _road_distance(q)
			if not on_lawn and (d < 3.2 or d > 40.0 or _in_city_block(q)):
				continue
			if q.y > river.x - 8.0 and q.y < river.y + 8.0:
				continue
			if Layout.PAD_RECT.grow(3.0).has_point(q) or _slope_at(q) > 0.6:
				continue
			var chance: float = smoothstep(-0.35, 0.3, patches.get_noise_2d(q.x, q.y)) * (1.0 - _forest_at(q) * 0.7)
			# Thicker where the mower doesn't reach: away from the verge.
			chance *= 0.5 + 0.5 * smoothstep(3.2, 8.0, d) if not on_lawn else 0.7
			if _rng.randf() > chance:
				continue
			var spread: float = _rng.randf_range(1.4, 2.0)
			var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(spread, spread * _rng.randf_range(0.6, 0.95), spread))
			transforms.append(Transform3D(basis, Vector3(q.x, height_at(q) - 0.03, q.y)))
		x += STEP
	_terrain.get(&"instancer").call(&"add_transforms", id, transforms, PackedColorArray(), true)
	print("    %d grass clumps" % transforms.size())


## Fisher-Yates with the builder's seeded generator, so builds repeat exactly.
func _shuffle(list: Array) -> void:
	for i in range(list.size() - 1, 0, -1):
		var j: int = _rng.randi_range(0, i)
		var tmp: Variant = list[i]
		list[i] = list[j]
		list[j] = tmp


## Bakes ambient occlusion and large-scale colour variation into the Terrain3D
## colour map (multiplies the textures; free at runtime):
## - hollows and the foot of slopes (height against its 24 m blur),
## - the ground under tree crowns, densest at the trunk,
## - a skirt of shade around buildings,
## - two scales of patchy colour so the grass never reads as one flat sheet.
## Alpha stays 0.5 (neutral roughness; wetness is a shader global).
func _bake_ground_shading() -> void:
	var n: int = TERRAIN_SIZE
	var heights := Image.create_from_data(n, n, false, Image.FORMAT_RF, _heights.to_byte_array())
	var blurred := heights.duplicate() as Image
	blurred.resize(n / 24, n / 24, Image.INTERPOLATE_BILINEAR)
	blurred.resize(n, n, Image.INTERPOLATE_CUBIC)
	var blur: PackedFloat32Array = blurred.get_data().to_float32_array()
	var shade := PackedFloat32Array()
	shade.resize(n * n)
	shade.fill(1.0)
	for i in n * n:
		var cavity: float = blur[i] - _heights[i] # > 0 in hollows
		shade[i] = clampf(1.0 - cavity * 0.06, 0.72, 1.06)
	for c in _canopies:
		var r: float = c.z * 1.25
		var cx: int = int(c.x) - TERRAIN_ORIGIN.x
		var cz: int = int(c.y) - TERRAIN_ORIGIN.y
		var ri: int = int(ceil(r))
		for dz in range(-ri, ri + 1):
			var z: int = cz + dz
			if z < 0 or z >= n:
				continue
			for dx in range(-ri, ri + 1):
				var x: int = cx + dx
				if x < 0 or x >= n:
					continue
				var d: float = Vector2(dx, dz).length() / r
				if d < 1.0:
					var i: int = z * n + x
					shade[i] *= lerpf(0.55, 1.0, d * d)
	for rect in _occluders:
		var outer: Rect2 = rect.grow(5.0)
		for z in range(int(outer.position.y) - TERRAIN_ORIGIN.y, int(outer.end.y) - TERRAIN_ORIGIN.y):
			for x in range(int(outer.position.x) - TERRAIN_ORIGIN.x, int(outer.end.x) - TERRAIN_ORIGIN.x):
				var p := _world_of(x, z)
				var d: float = _rect_distance(rect, p) / 5.0
				shade[z * n + x] *= lerpf(0.6, 1.0, clampf(d, 0.0, 1.0))
	var broad := FastNoiseLite.new()
	broad.seed = SEED + 11
	broad.frequency = 1.0 / 220.0
	broad.fractal_octaves = 2
	var fine := FastNoiseLite.new()
	fine.seed = SEED + 12
	fine.frequency = 1.0 / 35.0
	var lush := Color(0.86, 0.95, 0.9)
	var dry := Color(1.12, 1.04, 0.86)
	var color := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for z in n:
		for x in n:
			var p := _world_of(x, z)
			var tone: float = clampf(broad.get_noise_2d(p.x, p.y) * 0.9 + 0.5, 0.0, 1.0)
			var c: Color = lush.lerp(dry, tone) * (1.0 + fine.get_noise_2d(p.x, p.y) * 0.1)
			var sh: float = shade[z * n + x]
			color.set_pixel(x, z, Color(c.r * sh, c.g * sh, c.b * sh, 0.5))
	var data: Object = _terrain.get(&"data")
	var images: Array[Image] = [null, null, color]
	data.call(&"import_images", images, Vector3(TERRAIN_ORIGIN.x, 0, TERRAIN_ORIGIN.y), 0.0, 1.0)


func _forest_at(q: Vector2) -> float:
	var x: int = clampi(int(floor(q.x)) - TERRAIN_ORIGIN.x, 0, TERRAIN_SIZE - 1)
	var z: int = clampi(int(floor(q.y)) - TERRAIN_ORIGIN.y, 0, TERRAIN_SIZE - 1)
	return _forest[_cell(x, z)]


func _road_distance(q: Vector2) -> float:
	var x: int = clampi(int(floor(q.x)) - TERRAIN_ORIGIN.x, 0, TERRAIN_SIZE - 1)
	var z: int = clampi(int(floor(q.y)) - TERRAIN_ORIGIN.y, 0, TERRAIN_SIZE - 1)
	return _road_d[_cell(x, z)]


func _slope_at(q: Vector2) -> float:
	var x: int = clampi(int(floor(q.x)) - TERRAIN_ORIGIN.x, 1, TERRAIN_SIZE - 2)
	var z: int = clampi(int(floor(q.y)) - TERRAIN_ORIGIN.y, 1, TERRAIN_SIZE - 2)
	return _slope(x, z)


# --- Scene instances ------------------------------------------------------------------

func _scene(path: String) -> PackedScene:
	if not _scene_cache.has(path):
		_scene_cache[path] = load("%s/%s.tscn" % [PROPS, path])
	return _scene_cache[path]


func _place(parent: Node, path: String, position: Vector3, yaw: float) -> Node3D:
	var node: Node3D = _scene(path).instantiate()
	parent.add_child(node)
	node.transform = Transform3D(Basis(Vector3.UP, yaw), position)
	if node is StaticBody3D and not node.has_meta(&"kind"):
		node.set_meta(&"kind", "wall")
	return node


func _scene_aabb(path: String) -> AABB:
	var node: Node3D = _scene(path).instantiate()
	var aabb := AABB()
	var first := true
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var box: AABB = mi.transform * mi.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	node.free()
	return aabb


func _scene_size(path: String) -> Vector3:
	return _scene_aabb(path).size


## Owner for everything we created, but not inside instanced scenes, nor what
## nodes generate for themselves at runtime (road segments, guardrail sections,
## Terrain3D internals).
func _set_owner(node: Node, owner: Node) -> void:
	for child in node.get_children():
		if child.has_meta(&"_generated") or child.has_method(&"is_road_segment"):
			continue
		if child.owner == null or child.owner == owner:
			child.owner = owner
		if child.scene_file_path.is_empty() and not child.is_class("Terrain3D") and not child is GuardrailRun:
			_set_owner(child, owner)
