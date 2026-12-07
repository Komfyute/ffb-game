extends "res://tools/world/world_builder.gd"
## Builds the Marina Bay street circuit (tools/marina_bay/build_marina_bay.gd):
##
## - Centerline: the lap from tools/marina_bay/track_centerline.json (real
##   layout, invented hills), the first Path3D of the scene (levels and the
##   route tracker follow it).
## - Track, in 200 m chunks (frustum culling, visibility ranges): asphalt from
##   wall to wall with edge lines and a rubbered racing line (road shader),
##   red and white kerbs in the corners, concrete walls with a chain-link catch
##   fence on posts (MultiMesh), trimesh colliders for road, kerbs and walls.
##   The walls stand closer where another part of the lap runs alongside and
##   further out on the outside of slow corners (run-off).
## - The bridge over the bay: deck, fascia and piers.
## - Terrain3D: hills that follow the lap, the bay and the sea around the city,
##   painted streets, pavements, plazas and park lawns.
## - A virtual city on a street grid: towers near the bay, offices further out,
##   parks; palms and trees, lamps along the track (Terrain3D instancer).
## - Grandstands, the pit building, the start gantry, the grid, an observation
##   wheel, reflection probes; the day sky and weather (WorldConditions).
##
## Everything is an ordinary node: move or delete things in the editor; a
## rebuild overwrites the scene.

const CENTERLINE := "res://tools/marina_bay/track_centerline.json"
## Moves the lap (whose start is at the origin) into the middle of the terrain.
const OFFSET := Vector3(683, 0, -111)
const STEP := 2.0 # m between track samples
const CHUNK_SAMPLES := 100 # samples per track chunk (200 m)
const EDGE := 6.0 # painted edge line (road half width)
const RUNOFF := 8.5 # asphalt out to the walls' foot
const CORNER_RUNOFF := 11.0 # outside of slow corners
const BRIDGE_RUNOFF := 7.2
const KERB_WIDTH := 1.3
const WALL_HEIGHT := 1.05
const FENCE_HEIGHT := 3.4
const BRIDGE := Vector2(3060.0, 3420.0) # lap distance of the bridge over the bay
## The bay (x, z before OFFSET), and the open sea south of it.
const BAY := [Vector2(-1190, 470), Vector2(-1190, 170), Vector2(-1040, 150), Vector2(-900, 265),
	Vector2(-300, 330), Vector2(-20, 390), Vector2(-60, 900), Vector2(-60, 1300), Vector2(-1500, 1300), Vector2(-1500, 470)]
const WATER_Y := -1.2
const SEA_NEAR := 2640.0 # side of the sea's subdivided, waving part (m)
const SEA_BED := -6.0
const COAST := 70.0 # land falls into the sea over this border of the terrain
## City street grid.
const GRID_X := 130.0
const GRID_Z := 112.0
const STREET := 16.0
const GRID_ORIGIN := Vector2(-1000.0, -1000.0)
const CIRCUIT_TEXTURES := ["grass", "asphalt", "sidewalk", "concrete", "dirt"]
enum Ground { GRASS, ASPHALT, SIDEWALK, CONCRETE, DIRT }
const CIRCUIT_TINTS := {"grass": Color(0.78, 0.82, 0.78), "asphalt": Color(0.78, 0.78, 0.8), "concrete": Color(0.92, 0.92, 0.9)}
const TOWERS := ["tower_glass", "tower_slim", "tower_blue", "tower_bands", "tower_res_a", "tower_res_b"]
const OFFICES := ["office_concrete", "office_glass", "office_white", "office_dark", "office_flat", "office_modern", "office_low", "apartment_tall"]
const CIRCUIT_INSTANCED := {
	# Each kind costs a draw call per instancer cell in view (and again per
	# shadow cascade): few kinds, modest ranges.
	"palm_a": ["trees/palm_a", 240.0, 0.0, true],
	"palm_bent": ["trees/palm_bent", 240.0, 0.0, true],
	"street_lamp": ["street/street_lamp", 250.0, 0.0, true],
}
const GRANDSTANDS := [
	# [lap distance (m), length (m), side: 1 right, -1 left, 0 outside of the bend]
	[70.0, 150.0, 1], [240.0, 70.0, 0], [1250.0, 70.0, 0], [1850.0, 50.0, 0],
	[3700.0, 60.0, 0], [4170.0, 60.0, 0], [4440.0, 50.0, 0],
]

var _lap: float = 0.0
var _n: int = 0
var _curve: Curve3D
var _pos := PackedVector3Array() # centre line samples (with height)
var _fwd := PackedVector3Array() # flat, unit
var _right := PackedVector3Array() # flat, unit
var _k := PackedFloat32Array() # curvature (1/m, + = turning left), smoothed
var _wall_l := PackedFloat32Array() # wall offsets (m) left and right
var _wall_r := PackedFloat32Array()
var _kerb_l := PackedByteArray()
var _kerb_r := PackedByteArray()
var _line := PackedFloat32Array() # racing line offset (m, + = right)
var _rubber := PackedFloat32Array()
var _track_i := PackedInt32Array() # per terrain cell: nearest sample, -1 far away
var _track_d := PackedFloat32Array() # per terrain cell: distance to the centre line
var _water := PackedFloat32Array() # per terrain cell: 0 land .. 1 open water (smooth)
var _keep: Array[Rect2] = [] # kept free of buildings and trees (grandstands, pits...)
var _footprints: Array[Rect2] = []
var _parks: Array[Rect2] = []
var _block_kind: Dictionary = {} # Vector2i block -> "tower", "office" or "park"
var _materials: Dictionary = {}


func build_world(output_dir: String, tree_root: Node) -> Node3D:
	data_dir = output_dir
	_rng.seed = SEED
	root = Node3D.new()
	root.name = "MarinaBay"
	tree_root.add_child(root)
	_new_environment()
	_tune_environment()
	print("  track: centre line")
	_load_centerline()
	_sample_track()
	print("  terrain: heights")
	_sculpt()
	_plan_city()
	_paint()
	_build_terrain_node()
	# No endless flat ground past the terrain: the sea shows there.
	_terrain.get(&"material").set(&"world_background", 0)
	print("  track: meshes")
	_build_track(_child(root, "Track"))
	_build_bridge(_child(root, "Bridge"))
	_build_water()
	print("  landmarks")
	var landmarks := _child(root, "Landmarks")
	_build_grandstands(landmarks)
	_build_pits(landmarks)
	_build_start(landmarks)
	_build_wheel(landmarks)
	print("  city")
	_build_city(_child(root, "City"))
	print("  vegetation")
	_build_greenery()
	var total: int = _register_instances(_child(root, "Vegetation"))
	print("    %d instances of %d kinds" % [total, _instanced.size()])
	_build_probes()
	_build_player()
	_set_owner(root, root)
	return root


# --- Hooks ------------------------------------------------------------------------

func _terrain_textures() -> Array:
	return CIRCUIT_TEXTURES


func _terrain_tints() -> Dictionary:
	return CIRCUIT_TINTS


func _terrain_surface_keys() -> Array[StringName]:
	return [&"grass", &"asphalt", &"sidewalk", &"sidewalk", &"gravel"]


func _spec(id: String) -> Array:
	return CIRCUIT_INSTANCED[id] if CIRCUIT_INSTANCED.has(id) else INSTANCED[id]


## Tropical midday: a slightly stronger sun (same sky, so the same direction)
## and humid haze.
func _tune_environment() -> void:
	(root.get_node("Sun") as DirectionalLight3D).light_energy = 2.4
	var env: Environment = (root.get_node("WorldEnvironment") as WorldEnvironment).environment
	env.fog_light_color = Color(0.7, 0.75, 0.8)
	env.fog_depth_begin = 150.0
	env.fog_depth_end = 2600.0


# --- Centre line and track samples --------------------------------------------------

func _load_centerline() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CENTERLINE))
	var pts := PackedVector3Array()
	for p in data.points:
		pts.append(Vector3(p[0], p[1], p[2]) + OFFSET)
	var m: int = pts.size()
	_curve = Curve3D.new()
	_curve.bake_interval = 0.5
	for i in m + 1:
		var h: Vector3 = (pts[(i + 1) % m] - pts[(i - 1 + m) % m]) / 6.0 # Catmull-Rom handles
		_curve.add_point(pts[i % m], -h, h)
	var path := Path3D.new()
	path.name = "Centerline"
	path.curve = _curve
	root.add_child(path)
	# The scene's first Path3D is the route levels follow by default.
	root.move_child(path, 0)
	_lap = _curve.get_baked_length()


func _at(s: float) -> Vector3:
	return _curve.sample_baked(fposmod(s, _lap), true)


func _wrap(i: int) -> int:
	return posmod(i, _n)


func _sample_track() -> void:
	_n = roundi(_lap / STEP)
	var step: float = _lap / _n
	var raw_k := PackedFloat32Array()
	for i in _n:
		var s: float = i * step
		_pos.append(_at(s))
		var f: Vector3 = _at(s + 1.0) - _at(s - 1.0)
		f.y = 0.0
		f = f.normalized()
		_fwd.append(f)
		_right.append(f.cross(Vector3.UP))
	for i in _n:
		var a: Vector3 = _fwd[_wrap(i - 3)]
		var b: Vector3 = _fwd[_wrap(i + 3)]
		raw_k.append(a.signed_angle_to(b, Vector3.UP) / (6.0 * step))
	_k = _smooth(raw_k, 6)

	# Wall offsets: run-off on the outside of slow corners, narrow on the
	# bridge, and closer in where another part of the lap runs alongside.
	_wall_l.resize(_n)
	_wall_r.resize(_n)
	var near := _neighbours()
	for i in _n:
		var s: float = i * step
		var radius: float = 1.0 / maxf(absf(_k[i]), 1e-4)
		var outside: float = CORNER_RUNOFF if radius < 80.0 else RUNOFF
		var left: float = outside if _k[i] < 0.0 else RUNOFF # right turns run wide to the left
		var right: float = outside if _k[i] > 0.0 else RUNOFF
		if s > BRIDGE.x and s < BRIDGE.y:
			left = BRIDGE_RUNOFF
			right = BRIDGE_RUNOFF
		# Inside of a bend: keep the wall well inside the radius.
		if _k[i] > 0.0:
			left = minf(left, maxf(radius * 0.8, EDGE + 0.6))
		else:
			right = minf(right, maxf(radius * 0.8, EDGE + 0.6))
		var other: Vector2 = near[i] # (distance, side)
		if other.x < 2.0 * CORNER_RUNOFF + 3.0:
			var room: float = maxf(other.x * 0.5 - 0.9, EDGE + 0.6)
			if other.y > 0.0:
				right = minf(right, room)
			else:
				left = minf(left, room)
		_wall_l[i] = left
		_wall_r[i] = right
	_wall_l = _smooth(_min_filter(_wall_l, 6), 6)
	_wall_r = _smooth(_min_filter(_wall_r, 6), 6)

	# Kerbs: inside of corners tighter than 110 m, outside of the slow ones.
	_kerb_l.resize(_n)
	_kerb_r.resize(_n)
	for i in _n:
		var radius: float = 1.0 / maxf(absf(_k[i]), 1e-4)
		var inside: bool = radius < 110.0
		var exit: bool = radius < 55.0
		_kerb_l[i] = 1 if (_k[i] > 0.0 and inside) or (_k[i] < 0.0 and exit) else 0
		_kerb_r[i] = 1 if (_k[i] < 0.0 and inside) or (_k[i] > 0.0 and exit) else 0
	_kerb_l = _dilate(_kerb_l, 4)
	_kerb_r = _dilate(_kerb_r, 4)
	for i in _n:
		if _wall_l[i] < EDGE + KERB_WIDTH + 0.4:
			_kerb_l[i] = 0
		if _wall_r[i] < EDGE + KERB_WIDTH + 0.4:
			_kerb_r[i] = 0

	# Racing line: towards the inside at the apex; rubber where cars brake
	# and corner.
	var line := PackedFloat32Array()
	var rubber := PackedFloat32Array()
	for i in _n:
		var apex: float = clampf(absf(_k[i]) * 400.0, 0.0, 1.0)
		line.append(-signf(_k[i]) * apex * 4.0)
		var ahead: float = clampf(absf(_k[_wrap(i + 30)]) * 60.0, 0.0, 1.0)
		rubber.append(maxf(0.35 + 0.55 * clampf(absf(_k[i]) * 60.0, 0.0, 1.0), 0.85 * ahead))
	_line = _smooth(line, 15)
	_rubber = _smooth(rubber, 6)
	for i in _n:
		_line[i] = clampf(_line[i], -_wall_l[i] + 2.0, _wall_r[i] - 2.0)
	var tight: float = INF
	for i in _n:
		tight = minf(tight, (near[i] as Vector2).x)
	print("    lap %.0f m, %d samples, closest other part of the lap %.1f m" % [_lap, _n, tight])


## For each sample: (distance, side) of the nearest sample at least 60 m away
## along the lap; side 1 = to the right.
func _neighbours() -> Array[Vector2]:
	const CELL := 25.0
	var grid: Dictionary = {}
	for i in _n:
		var key := Vector2i(floori(_pos[i].x / CELL), floori(_pos[i].z / CELL))
		var list: PackedInt32Array = grid.get(key, PackedInt32Array())
		list.append(i)
		grid[key] = list
	var out: Array[Vector2] = []
	var skip: int = int(60.0 / STEP)
	for i in _n:
		var p: Vector3 = _pos[i]
		var key := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
		var best := Vector2(INF, 0.0)
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				for j in grid.get(key + Vector2i(dx, dz), PackedInt32Array()):
					var gap: int = absi(j - i)
					if mini(gap, _n - gap) < skip:
						continue
					var d: Vector3 = _pos[j] - p
					d.y = 0.0
					var dist: float = d.length()
					if dist < best.x:
						best = Vector2(dist, signf(d.dot(_right[i])))
		out.append(best)
	return out


func _smooth(values: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(values.size())
	var n: int = values.size()
	var sum: float = 0.0
	for k in range(-radius, radius + 1):
		sum += values[posmod(k, n)]
	for i in n:
		out[i] = sum / (2 * radius + 1)
		sum += values[posmod(i + radius + 1, n)] - values[posmod(i - radius, n)]
	return out


func _min_filter(values: PackedFloat32Array, radius: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n: int = values.size()
	for i in n:
		var m: float = values[i]
		for k in range(-radius, radius + 1):
			m = minf(m, values[posmod(i + k, n)])
		out.append(m)
	return out


func _dilate(flags: PackedByteArray, radius: int) -> PackedByteArray:
	var out := PackedByteArray()
	var n: int = flags.size()
	out.resize(n)
	for i in n:
		if flags[i] == 1:
			for k in range(-radius, radius + 1):
				out[posmod(i + k, n)] = 1
	return out


func _bridge_sample(i: int) -> bool:
	var s: float = i * _lap / _n
	return s > BRIDGE.x and s < BRIDGE.y


func _wall_at(i: int, side: float) -> float:
	return _wall_r[i] if side > 0.0 else _wall_l[i]


# --- Terrain ---------------------------------------------------------------------------

func _sculpt() -> void:
	var cells: int = TERRAIN_SIZE * TERRAIN_SIZE
	_heights.resize(cells)
	_road_d.resize(cells)
	_road_d.fill(INF)
	_road_y.resize(cells)
	_forest.resize(cells)
	_track_i.resize(cells)
	_track_i.fill(-1)
	_track_d.resize(cells)
	_track_d.fill(INF)

	# Nearest centre line sample of every cell within REACH of the lap.
	const REACH := 36
	for i in _n:
		var p: Vector3 = _pos[i]
		var cx: int = roundi(p.x) - TERRAIN_ORIGIN.x
		var cz: int = roundi(p.z) - TERRAIN_ORIGIN.y
		for z in range(maxi(cz - REACH, 0), mini(cz + REACH + 1, TERRAIN_SIZE)):
			var dz: float = TERRAIN_ORIGIN.y + z - p.z
			var row: int = z * TERRAIN_SIZE
			for x in range(maxi(cx - REACH, 0), mini(cx + REACH + 1, TERRAIN_SIZE)):
				var dx: float = TERRAIN_ORIGIN.x + x - p.x
				var d2: float = dx * dx + dz * dz
				var c: int = row + x
				if d2 < _track_d[c]:
					_track_d[c] = d2
					_track_i[c] = i
	for c in cells:
		if _track_i[c] >= 0:
			var i: int = _track_i[c]
			var d: float = sqrt(_track_d[c])
			_track_d[c] = d
			var off := Vector3(TERRAIN_ORIGIN.x + c % TERRAIN_SIZE, 0, TERRAIN_ORIGIN.y + c / TERRAIN_SIZE) - _pos[i]
			off.y = 0.0
			_road_d[c] = d - _wall_at(i, signf(off.dot(_right[i])))
			_road_y[c] = _pos[i].y

	# Land: hills that follow the lap's heights (a Gaussian-weighted average of
	# nearby track heights, settling to sea level far away), on a coarse grid.
	const COARSE := 8
	var cn: int = TERRAIN_SIZE / COARSE
	var sum_w := PackedFloat32Array()
	var sum_h := PackedFloat32Array()
	sum_w.resize(cn * cn)
	sum_h.resize(cn * cn)
	const SIGMA := 110.0
	var reach: int = int(SIGMA * 2.8 / COARSE)
	for i in range(0, _n, 5):
		if _bridge_sample(i):
			continue
		var p: Vector3 = _pos[i]
		var gx: int = int((p.x - TERRAIN_ORIGIN.x) / COARSE)
		var gz: int = int((p.z - TERRAIN_ORIGIN.y) / COARSE)
		for z in range(maxi(gz - reach, 0), mini(gz + reach + 1, cn)):
			for x in range(maxi(gx - reach, 0), mini(gx + reach + 1, cn)):
				var w := Vector2(TERRAIN_ORIGIN.x + (x + 0.5) * COARSE - p.x, TERRAIN_ORIGIN.y + (z + 0.5) * COARSE - p.z)
				var weight: float = exp(-w.length_squared() / (2.0 * SIGMA * SIGMA))
				sum_w[z * cn + x] += weight
				sum_h[z * cn + x] += weight * p.y
	var land := PackedFloat32Array()
	land.resize(cn * cn)
	for c in cn * cn:
		land[c] = sum_h[c] / (sum_w[c] + 0.4) + 0.3
	var land_img := Image.create_from_data(cn, cn, false, Image.FORMAT_RF, land.to_byte_array())
	land_img.resize(TERRAIN_SIZE, TERRAIN_SIZE, Image.INTERPOLATE_CUBIC)
	var hills: PackedFloat32Array = land_img.get_data().to_float32_array()

	_water = _water_mask()
	var noise := FastNoiseLite.new()
	noise.seed = SEED
	noise.frequency = 1.0 / 160.0
	for z in TERRAIN_SIZE:
		for x in TERRAIN_SIZE:
			var c: int = _cell(x, z)
			var p := _world_of(x, z)
			var h: float = hills[c] + noise.get_noise_2d(p.x, p.y) * 0.6
			# The terrain's border drops into the sea.
			var border: float = minf(minf(x, TERRAIN_SIZE - 1 - x), minf(z, TERRAIN_SIZE - 1 - z))
			var sea: float = maxf(_water[c], 1.0 - smoothstep(0.0, COAST, border))
			var i: int = _track_i[c]
			var on_track: bool = i >= 0 and not (_bridge_sample(i) and sea > 0.4)
			if on_track:
				var d: float = _track_d[c]
				var wall: float = d - _road_d[c] # that side's wall offset
				# Under the asphalt and walls: just below them; behind the walls:
				# pavement a little under the road; then the hills take over.
				var road_h: float = _pos[i].y - (0.3 if d < wall + 0.8 else 0.08)
				h = lerpf(h, road_h, 1.0 - smoothstep(wall + 4.0, wall + 26.0, d))
				if d < wall + 4.0:
					sea = minf(sea, 0.0)
			if sea > 0.45:
				h = lerpf(minf(h, WATER_Y - 0.4), SEA_BED, smoothstep(0.45, 0.9, sea))
			_water[c] = sea
			_heights[c] = h


## Smooth 0..1 water cover from the bay outline: scanline fill, then a blur
## so the shore slopes over ~10 m.
func _water_mask() -> PackedFloat32Array:
	var mask := PackedFloat32Array()
	mask.resize(TERRAIN_SIZE * TERRAIN_SIZE)
	var poly: Array[Vector2] = []
	for p: Vector2 in BAY:
		poly.append(p + Vector2(OFFSET.x, OFFSET.z))
	for z in TERRAIN_SIZE:
		var wz: float = TERRAIN_ORIGIN.y + z
		var xs: Array[float] = []
		for k in poly.size():
			var a: Vector2 = poly[k]
			var b: Vector2 = poly[(k + 1) % poly.size()]
			if (a.y > wz) != (b.y > wz):
				xs.append(a.x + (wz - a.y) * (b.x - a.x) / (b.y - a.y))
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			for x in range(maxi(ceili(xs[k]) - TERRAIN_ORIGIN.x, 0), mini(floori(xs[k + 1]) - TERRAIN_ORIGIN.x + 1, TERRAIN_SIZE)):
				mask[z * TERRAIN_SIZE + x] = 1.0
	var img := Image.create_from_data(TERRAIN_SIZE, TERRAIN_SIZE, false, Image.FORMAT_RF, mask.to_byte_array())
	img.resize(TERRAIN_SIZE / 8, TERRAIN_SIZE / 8, Image.INTERPOLATE_BILINEAR)
	img.resize(TERRAIN_SIZE, TERRAIN_SIZE, Image.INTERPOLATE_CUBIC)
	return img.get_data().to_float32_array()


func _water_at(q: Vector2) -> float:
	var x: int = clampi(roundi(q.x) - TERRAIN_ORIGIN.x, 0, TERRAIN_SIZE - 1)
	var z: int = clampi(roundi(q.y) - TERRAIN_ORIGIN.y, 0, TERRAIN_SIZE - 1)
	return _water[_cell(x, z)]


func _block_of(q: Vector2) -> Vector2i:
	return Vector2i(floori((q.x - GRID_ORIGIN.x) / GRID_X), floori((q.y - GRID_ORIGIN.y) / GRID_Z))


## The ground of block `b` (inside its streets).
func _block_rect(b: Vector2i) -> Rect2:
	return Rect2(GRID_ORIGIN.x + b.x * GRID_X + STREET * 0.5, GRID_ORIGIN.y + b.y * GRID_Z + STREET * 0.5, GRID_X - STREET, GRID_Z - STREET)


## Block kinds: towers around the bay, offices further out, a park now and
## then and wherever the lap cuts through most of a block.
func _plan_city() -> void:
	var downtown := Vector2(OFFSET.x - 600.0, OFFSET.z + 250.0)
	var nb := Vector2i(ceili(2048.0 / GRID_X), ceili(2048.0 / GRID_Z))
	for bz in nb.y:
		for bx in nb.x:
			var b := Vector2i(bx, bz)
			var rect: Rect2 = _block_rect(b)
			var centre: Vector2 = rect.get_center()
			if _water_at(centre) > 0.3 or rect.end.x > 1024.0 - COAST or rect.end.y > 1024.0 - COAST \
					or rect.position.x < -1024.0 + COAST or rect.position.y < -1024.0 + COAST:
				continue
			var cut: int = 0
			for u in 5:
				for v in 5:
					var q: Vector2 = rect.position + rect.size * Vector2(u / 4.0, v / 4.0)
					if _road_distance(q) < 12.0 or _water_at(q) > 0.3:
						cut += 1
			var tower: float = 0.75 * (1.0 - smoothstep(300.0, 1000.0, centre.distance_to(downtown))) + 0.12
			var r: float = _rng.randf()
			if cut > 12 or r < 0.1:
				_block_kind[b] = "park"
				_parks.append(rect)
			elif _rng.randf() < tower:
				_block_kind[b] = "tower"
			else:
				_block_kind[b] = "office"


## Streets, pavements, plazas, lawns; concrete under the track, pavement behind
## its walls, mud under the water.
func _paint() -> void:
	_control.resize(TERRAIN_SIZE * TERRAIN_SIZE)
	for z in TERRAIN_SIZE:
		for x in TERRAIN_SIZE:
			var c: int = _cell(x, z)
			var p := _world_of(x, z)
			var tex: int = Ground.GRASS
			var d: float = _road_d[c]
			if _water[c] > 0.45:
				tex = Ground.DIRT
			elif d < 0.8:
				tex = Ground.CONCRETE
			elif d < 5.0:
				tex = Ground.SIDEWALK
			elif _water[c] > 0.2:
				tex = Ground.SIDEWALK # promenade along the water
			else:
				var b: Vector2i = _block_of(p)
				var rect: Rect2 = _block_rect(b)
				if not rect.has_point(p):
					tex = Ground.ASPHALT
				elif not _block_kind.has(b):
					tex = Ground.GRASS
				elif not rect.grow(-5.0).has_point(p):
					tex = Ground.SIDEWALK
				elif _block_kind[b] == "park":
					tex = Ground.GRASS
				elif _block_kind[b] == "tower":
					tex = Ground.CONCRETE
				else:
					tex = Ground.GRASS if rect.grow(-12.0).has_point(p) else Ground.SIDEWALK
			var bits: int = Terrain3DUtil.enc_base(tex) | Terrain3DUtil.enc_overlay(tex) | Terrain3DUtil.enc_blend(0)
			_control[c] = Terrain3DUtil.as_float(bits)


# --- Materials -------------------------------------------------------------------------

func _material(key: String) -> Material:
	if _materials.has(key):
		return _materials[key]
	var tex := "res://assets/textures"
	var mat: Material
	match key:
		"asphalt":
			var road := ShaderMaterial.new()
			road.shader = ROAD_SHADER
			road.set_shader_parameter(&"asphalt_albedo", load(tex + "/asphalt/asphalt_albedo.jpg"))
			road.set_shader_parameter(&"asphalt_normal", load(tex + "/asphalt/asphalt_normal.jpg"))
			road.set_shader_parameter(&"asphalt_roughness", load(tex + "/asphalt/asphalt_roughness.jpg"))
			road.set_shader_parameter(&"marking_mask", _circuit_markings())
			road.set_shader_parameter(&"snow_albedo", load(tex + "/snow/snow_albedo.jpg"))
			road.set_shader_parameter(&"snow_normal", load(tex + "/snow/snow_normal.jpg"))
			road.set_shader_parameter(&"asphalt_tint", Color(0.58, 0.6, 0.64)) # cooler, darker than the town roads
			road.set_shader_parameter(&"racing_line", true)
			road.set_shader_parameter(&"track_darkening", 0.3)
			road.set_shader_parameter(&"track_polish", 0.06)
			# Fine relief only: strong normals glitter against a low sun.
			road.set_shader_parameter(&"normal_strength", 0.45)
			road.set_shader_parameter(&"paint_wear", 0.15)
			mat = road
		"kerb":
			var kerb := ShaderMaterial.new()
			kerb.shader = load("res://assets/shaders/kerb.gdshader")
			kerb.set_shader_parameter(&"concrete_albedo", load(tex + "/concrete/concrete_albedo.jpg"))
			kerb.set_shader_parameter(&"concrete_normal", load(tex + "/concrete/concrete_normal.jpg"))
			kerb.set_shader_parameter(&"snow_albedo", load(tex + "/snow/snow_albedo.jpg"))
			mat = kerb
		"concrete", "wall":
			# Painted / cast concrete: flat grey (the concrete photo texture
			# reads as sand at this size); relief from its normal map.
			var c := StandardMaterial3D.new()
			c.albedo_color = Color(0.52, 0.53, 0.54) if key == "wall" else Color(0.5, 0.5, 0.5)
			c.normal_enabled = true
			c.normal_texture = load(tex + "/concrete/concrete_normal.jpg")
			c.roughness_texture = load(tex + "/concrete/concrete_roughness.jpg")
			c.uv1_triplanar = true
			c.uv1_world_triplanar = true
			c.uv1_scale = Vector3.ONE * 0.35
			mat = c
		"fence":
			var f := StandardMaterial3D.new()
			f.albedo_texture = load(tex + "/fence/catch_fence_albedo.png")
			f.albedo_color = Color(0.75, 0.77, 0.8)
			# Blended, not cut out: the wires are thinner than a texel a few
			# metres away, where the mipmaps' averaged alpha draws the mesh as
			# the faint veil a real catch fence is.
			f.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			f.cull_mode = BaseMaterial3D.CULL_DISABLED
			f.metallic = 0.7
			f.roughness_texture = load(tex + "/fence/catch_fence_roughness.jpg")
			f.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			mat = f
		"metal", "white", "dark", "seats_a", "seats_b", "seats_c", "glass", "red_light":
			var m := StandardMaterial3D.new()
			var colours := {"metal": Color(0.62, 0.64, 0.67), "white": Color(0.88, 0.89, 0.9), "dark": Color(0.12, 0.13, 0.15),
				"seats_a": Color(0.1, 0.25, 0.55), "seats_b": Color(0.6, 0.12, 0.1), "seats_c": Color(0.85, 0.85, 0.85),
				"glass": Color(0.1, 0.16, 0.22), "red_light": Color(0.3, 0.02, 0.02)}
			m.albedo_color = colours[key]
			m.roughness = 0.08 if key == "glass" else 0.45
			m.metallic = 0.6 if key in ["metal", "glass"] else 0.0
			if key == "red_light":
				m.emission_enabled = true
				m.emission = Color(1.0, 0.1, 0.05)
				m.emission_energy_multiplier = 2.0
			mat = m
		"water":
			var w := ShaderMaterial.new()
			w.shader = WATER_SHADER
			# A slow sea swell on 12 m facets, flat beyond the inner plane.
			w.set_shader_parameter(&"water_color", Color(0.05, 0.16, 0.2))
			w.set_shader_parameter(&"wave_height", 0.25)
			w.set_shader_parameter(&"wave_length", 48.0)
			w.set_shader_parameter(&"calm_edge", Vector2(SEA_NEAR * 0.5 - 200.0, SEA_NEAR * 0.5))
			mat = w
	var path := "res://resources/materials/marina_%s.tres" % key
	ResourceSaver.save(mat, path)
	_materials[key] = load(path)
	return _materials[key]


## The circuit's paint: a white line at each edge of the 12 m track. UV.x
## spans -10..10 m across the road (one texel per centimetre).
func _circuit_markings() -> Texture2D:
	const PATH := "res://assets/textures/road/circuit_markings_mask.png"
	var img := Image.create(2048, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 1))
	for x in 2048:
		var lat: float = x / 2048.0 * 20.0 - 10.0
		if absf(absf(lat) - (EDGE - 0.08)) < 0.08:
			for y in 4:
				img.set_pixel(x, y, Color(1, 0, 0, 1))
	img.save_png(PATH)
	if ResourceLoader.exists(PATH):
		return load(PATH)
	return ImageTexture.create_from_image(img)


# --- Track meshes ---------------------------------------------------------------------

## Cross-section rows -> triangles. rows[r] holds the vertices of one row
## across; each row also has a normal per vertex. Winding follows the normals.
func _grid(st: SurfaceTool, rows: Array, normals: Array, uvs: Array, extra: Callable = Callable()) -> void:
	var base: int = _st_count.get(st, 0)
	for r in rows.size():
		var row: PackedVector3Array = rows[r]
		for k in row.size():
			if extra.is_valid():
				extra.call(st, r, k)
			st.set_normal(normals[r][k])
			st.set_uv(uvs[r][k])
			st.add_vertex(row[k])
	var w: int = (rows[0] as PackedVector3Array).size()
	for r in rows.size() - 1:
		for k in w - 1:
			var a: int = base + r * w + k
			var b: int = a + 1
			var c: int = a + w
			var d: int = c + 1
			_tri(st, rows, normals, a - base, c - base, b - base, w, base)
			_tri(st, rows, normals, b - base, c - base, d - base, w, base)
	_st_count[st] = base + rows.size() * w


var _st_count: Dictionary = {}


func _tri(st: SurfaceTool, rows: Array, normals: Array, a: int, b: int, c: int, w: int, base: int) -> void:
	var pa: Vector3 = rows[a / w][a % w]
	var pb: Vector3 = rows[b / w][b % w]
	var pc: Vector3 = rows[c / w][c % w]
	var n: Vector3 = normals[a / w][a % w]
	# Godot's front faces wind clockwise: their normal is (c - a) x (b - a).
	if (pc - pa).cross(pb - pa).dot(n) < 0.0:
		var t: int = b
		b = c
		c = t
	st.add_index(base + a)
	st.add_index(base + b)
	st.add_index(base + c)


func _new_st() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_st_count[st] = 0
	return st


func _commit(st: SurfaceTool, material: Material, tangents: bool = false) -> ArrayMesh:
	if tangents:
		st.generate_tangents()
	st.set_material(material)
	var mesh: ArrayMesh = st.commit()
	_st_count.erase(st)
	return mesh


## The lap in chunks: asphalt (wall to wall), kerbs, walls with the catch
## fence on top and its posts, and their colliders.
func _build_track(parent: Node3D) -> void:
	var chunks: int = ceili(float(_n) / CHUNK_SAMPLES)
	for ch in chunks:
		var first: int = ch * CHUNK_SAMPLES
		var last: int = mini(first + CHUNK_SAMPLES, _n) # inclusive; wraps to 0 at the end
		var chunk := _child(parent, "Chunk%02d" % ch)
		var road: ArrayMesh = _road_mesh(first, last)
		_mesh_node(chunk, "Road", road, 2000.0, false)
		_body(chunk, "RoadBody", road, "asphalt")
		var kerb: ArrayMesh = _kerb_mesh(first, last)
		if kerb != null:
			_mesh_node(chunk, "Kerbs", kerb, 600.0, false)
			_body(chunk, "KerbBody", kerb, "asphalt") # part of the track: not "off road"
		var walls: ArrayMesh = _wall_mesh(first, last)
		_mesh_node(chunk, "Walls", walls, 1500.0, true)
		_body(chunk, "WallBody", walls, "") # (the posts' boxes sit on top: out of reach)
		_mesh_node(chunk, "Fence", _fence_mesh(first, last), 400.0, false)
	_build_lamps()


func _mesh_node(parent: Node3D, node_name: String, mesh: Mesh, view_end: float, shadows: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.visibility_range_end = view_end
	mi.visibility_range_end_margin = view_end * 0.1
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## A static body with the mesh's triangles; `surface` = tyre surface key
## ("" = a wall: kind meta for the level rules).
func _body(parent: Node3D, node_name: String, mesh: Mesh, surface: String) -> void:
	var body := StaticBody3D.new()
	body.name = node_name
	if surface != "":
		body.set_meta(&"surface", surface)
	else:
		body.set_meta(LevelRunner.KIND_META, "wall")
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	shape.shape = mesh.create_trimesh_shape()
	body.add_child(shape)
	parent.add_child(body)


func _up_normal(j: int) -> Vector3:
	var along: Vector3 = (_pos[_wrap(j + 1)] - _pos[_wrap(j - 1)]).normalized()
	return _right[j].cross(along).normalized()


func _road_mesh(first: int, last: int) -> ArrayMesh:
	var st := _new_st()
	var rows: Array = []
	var normals: Array = []
	var uvs: Array = []
	var meta: Array = []
	for i in range(first, last + 1):
		var j: int = _wrap(i)
		var lats := PackedFloat32Array([-_wall_l[j], -EDGE, -3.0, 0.0, 3.0, EDGE, _wall_r[j]])
		var row := PackedVector3Array()
		var nrm: Array[Vector3] = []
		var uv: Array[Vector2] = []
		var up: Vector3 = _up_normal(j)
		for lat in lats:
			row.append(_pos[j] + _right[j] * lat)
			nrm.append(up)
			uv.append(Vector2((lat + 10.0) / 20.0, i * STEP / 8.0))
		rows.append(row)
		normals.append(nrm)
		uvs.append(uv)
		meta.append([lats, Color(0.5 + _line[j] / 20.0, _rubber[j], 0.0, 1.0)])
	_grid(st, rows, normals, uvs, func(s: SurfaceTool, r: int, k: int) -> void:
		s.set_color(meta[r][1])
		s.set_uv2(Vector2(meta[r][0][k], 0.0)))
	return _commit(st, _material("asphalt"))


func _kerb_mesh(first: int, last: int) -> ArrayMesh:
	var st := _new_st()
	var any := false
	for side in [-1.0, 1.0]:
		var flags: PackedByteArray = _kerb_r if side > 0.0 else _kerb_l
		var i: int = first
		while i < last:
			if flags[_wrap(i)] == 0:
				i += 1
				continue
			var run_end: int = i
			while run_end < last and flags[_wrap(run_end + 1)] == 1:
				run_end += 1
			if run_end > i:
				_kerb_run(st, i, run_end, side)
				any = true
			i = run_end + 1
	if not any:
		return null
	return _commit(st, _material("kerb"), true)


## One kerb from sample a to b: a low ramp up from the road edge, a flat top,
## a short drop to the run-off. Ends taper down.
func _kerb_run(st: SurfaceTool, a: int, b: int, side: float) -> void:
	var profile := [Vector2(0.0, 0.0), Vector2(0.25, 0.045), Vector2(KERB_WIDTH - 0.1, 0.05), Vector2(KERB_WIDTH, 0.0)]
	var rows: Array = []
	var normals: Array = []
	var uvs: Array = []
	for i in range(a, b + 1):
		var j: int = _wrap(i)
		var taper: float = clampf(minf(i - a, b - i) / 2.0, 0.0, 1.0)
		var row := PackedVector3Array()
		var nrm: Array[Vector3] = []
		var uv: Array[Vector2] = []
		var up: Vector3 = _up_normal(j)
		for k in profile.size():
			var pr: Vector2 = profile[k]
			row.append(_pos[j] + _right[j] * side * (EDGE + pr.x) + up * (pr.y * taper + 0.004))
			var slope: float = 0.0
			if k == 0 or k == 1:
				slope = -0.18 * taper
			elif k == 3:
				slope = 0.3 * taper
			nrm.append((up + _right[j] * side * slope).normalized())
			uv.append(Vector2(pr.x / KERB_WIDTH, i * STEP))
		rows.append(row)
		normals.append(nrm)
		uvs.append(uv)
	_grid(st, rows, normals, uvs)


## Concrete walls on both sides: a sloped inner face, a flat top, an outer
## face reaching well below the road (it hides the terrain edge).
func _wall_mesh(first: int, last: int) -> ArrayMesh:
	var st := _new_st()
	for side in [-1.0, 1.0]:
		# Profile across (offset from the wall line, height); each face is its
		# own strip so the edges stay hard.
		var profile := [Vector2(0.0, -0.05), Vector2(0.06, 0.3), Vector2(0.14, WALL_HEIGHT), Vector2(0.46, WALL_HEIGHT), Vector2(0.46, -1.8)]
		for f in profile.size() - 1:
			var p0: Vector2 = profile[f]
			var p1: Vector2 = profile[f + 1]
			# Face normal in (across, up): the profile runs outward and up.
			var face := Vector2(-(p1.y - p0.y), p1.x - p0.x).normalized()
			var rows: Array = []
			var normals: Array = []
			var uvs: Array = []
			for i in range(first, last + 1):
				var j: int = _wrap(i)
				var o: float = _wall_at(j, side)
				var across: Vector3 = _right[j] * side
				var n: Vector3 = (across * face.x + Vector3.UP * face.y).normalized()
				rows.append(PackedVector3Array([_pos[j] + across * (o + p0.x) + Vector3.UP * p0.y, _pos[j] + across * (o + p1.x) + Vector3.UP * p1.y]))
				normals.append([n, n])
				uvs.append([Vector2(0, 0), Vector2(0, 0)])
			_grid(st, rows, normals, uvs)
	# The fence posts (every 4 m) share the walls' mesh and material: one draw.
	for i in range(first, last, 2):
		var j: int = _wrap(i)
		for side in [-1.0, 1.0]:
			var p: Vector3 = _pos[j] + _right[j] * side * (_wall_at(j, side) + 0.36)
			_box(st, p + Vector3.UP * (WALL_HEIGHT + FENCE_HEIGHT * 0.5), Vector3(0.09, FENCE_HEIGHT + 0.1, 0.09), _basis_along(_fwd[j]))
	return _commit(st, _material("wall"))


func _fence_mesh(first: int, last: int) -> ArrayMesh:
	var st := _new_st()
	for side in [-1.0, 1.0]:
		var rows: Array = []
		var normals: Array = []
		var uvs: Array = []
		for i in range(first, last + 1):
			var j: int = _wrap(i)
			var p: Vector3 = _pos[j] + _right[j] * side * (_wall_at(j, side) + 0.3)
			var n: Vector3 = -_right[j] * side
			rows.append(PackedVector3Array([p + Vector3.UP * WALL_HEIGHT, p + Vector3.UP * (WALL_HEIGHT + FENCE_HEIGHT)]))
			normals.append([n, n])
			uvs.append([Vector2(i * STEP, FENCE_HEIGHT), Vector2(i * STEP, 0.0)])
		_grid(st, rows, normals, uvs)
	return _commit(st, _material("fence"))


## Street lamps behind the walls, alternating sides (Terrain3D instances).
func _build_lamps() -> void:
	var side: float = 1.0
	for i in range(0, _n, 22):
		var o: float = _wall_at(i, side) + 1.6
		var p: Vector3 = _pos[i] + _right[i] * side * o
		var q := Vector2(p.x, p.z)
		if _bridge_sample(i) or _water_at(q) > 0.3 or _road_distance(q) < 1.0:
			side = -side
			continue
		var inward := Vector2(-_right[i].x * side, -_right[i].z * side)
		_instance("street_lamp", Vector3(p.x, height_at(q) - 0.05, p.z), _yaw_towards(inward, "street/street_lamp"), 1.0, false)
		side = -side


# --- Bridge and water --------------------------------------------------------------

func _build_bridge(parent: Node3D) -> void:
	var first: int = ceili(BRIDGE.x / _lap * _n)
	var last: int = floori(BRIDGE.y / _lap * _n)
	var st := _new_st()
	var profile := [Vector2(-1.0, 0.0), Vector2(-1.0, -1.6), Vector2(1.0, -1.6), Vector2(1.0, 0.0)]
	for f in 3:
		var rows: Array = []
		var normals: Array = []
		var uvs: Array = []
		for i in range(first, last + 1):
			var j: int = _wrap(i)
			var row := PackedVector3Array()
			var nrm: Array[Vector3] = []
			for k in [f, f + 1]:
				var pr: Vector2 = profile[k]
				var o: float = (_wall_r[j] + 0.46) if pr.x > 0.0 else -(_wall_l[j] + 0.46)
				row.append(_pos[j] + _right[j] * o + Vector3.UP * (pr.y - 0.05))
			var n: Vector3 = [-_right[j], Vector3.DOWN, _right[j]][f]
			nrm.append(n)
			nrm.append(n)
			rows.append(row)
			normals.append(nrm)
			uvs.append([Vector2.ZERO, Vector2.ZERO])
		_grid(st, rows, normals, uvs)
	# Piers every 40 m where the deck stands over water.
	for i in range(first, last, 20):
		var q := Vector2(_pos[i].x, _pos[i].z)
		if _water_at(q) < 0.5:
			continue
		var top: float = _pos[i].y - 1.6
		_box(st, _pos[i] + Vector3.UP * ((top + SEA_BED) * 0.5 - _pos[i].y), Vector3(10.0, top - SEA_BED, 2.4), _basis_along(_fwd[i]).rotated(Vector3.UP, PI * 0.5))
	_mesh_node(parent, "Deck", _commit(st, _material("concrete")), 1800.0, true)


## A box into `st`: centre, size (x, y, z), basis.
func _box(st: SurfaceTool, centre: Vector3, size: Vector3, basis: Basis) -> void:
	var h: Vector3 = size * 0.5
	for axis in 3:
		for sgn in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[axis] = sgn
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = 1.0
			var v := Vector3.ZERO
			v[(axis + 2) % 3] = 1.0
			var c: Vector3 = n * h[axis]
			var corners: Array[Vector3] = []
			for e in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				corners.append(c + u * e.x * h[(axis + 1) % 3] + v * e.y * h[(axis + 2) % 3])
			var wn: Vector3 = basis * n
			var rows: Array = [PackedVector3Array([centre + basis * corners[0], centre + basis * corners[1]]),
				PackedVector3Array([centre + basis * corners[3], centre + basis * corners[2]])]
			_grid(st, rows, [[wn, wn], [wn, wn]], [[Vector2.ZERO, Vector2.ZERO], [Vector2.ZERO, Vector2.ZERO]])


func _build_water() -> void:
	# Waves need vertices: a subdivided plane around the map (12 m facets,
	# about 97k triangles), whose waves die out at its edge (calm_edge), over a
	# flat two-triangle plane out to the horizon, below the deepest trough.
	for far in [false, true]:
		var water := MeshInstance3D.new()
		water.name = "SeaFar" if far else "Sea"
		var plane := PlaneMesh.new()
		plane.size = Vector2(9000, 9000) if far else Vector2(SEA_NEAR, SEA_NEAR)
		if not far:
			plane.subdivide_width = roundi(SEA_NEAR / 12.0) - 1
			plane.subdivide_depth = roundi(SEA_NEAR / 12.0) - 1
		water.mesh = plane
		water.position = Vector3(0, WATER_Y - (0.6 if far else 0.0), 0)
		water.material_override = _material("water")
		water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(water)


# --- Landmarks ---------------------------------------------------------------------------

## Frame at lap distance s: origin on the centre line, -Z along the track,
## +X to the right.
func _frame(s: float) -> Transform3D:
	var i: int = _wrap(roundi(s / _lap * _n))
	return Transform3D(Basis(_right[i], Vector3.UP, -_fwd[i]), _pos[i])


func _outside(s: float) -> float:
	var i: int = _wrap(roundi(s / _lap * _n))
	var k: float = 0.0
	for d in range(-15, 16):
		k += _k[_wrap(i + d)]
	return -1.0 if k < 0.0 else 1.0 # left turns: outside is right


## Stepped stands behind the wall with a roof on columns. Pushed back until
## clear of the rest of the lap.
func _build_grandstands(parent: Node3D) -> void:
	var colours := ["seats_a", "seats_b", "seats_c"]
	for g in GRANDSTANDS.size():
		var spec: Array = GRANDSTANDS[g]
		var s: float = spec[0]
		var length: float = spec[1]
		var side: float = spec[2] if spec[2] != 0 else _outside(s)
		var frame: Transform3D = _frame(s)
		var i: int = _wrap(roundi(s / _lap * _n))
		var depth := 15.0
		var placed := false
		var origin := Vector3.ZERO
		for push in range(0, 30, 3):
			var o: float = _wall_at(i, side) + 2.5 + push
			origin = frame.origin + frame.basis.x * side * o
			if _clear_rect(origin, frame.basis, side, length, depth):
				placed = true
				break
		if not placed:
			print("    no room for grandstand %d" % g)
			continue
		var node := Node3D.new()
		node.name = "Grandstand%d" % g
		parent.add_child(node)
		# Local: x along the track (flipped on the left: stays right-handed),
		# z away from it, y up from the road height.
		var basis := Basis(-frame.basis.z * side, Vector3.UP, frame.basis.x * side)
		node.transform = Transform3D(basis, origin)
		var seats := _new_st()
		var concrete := _new_st()
		var roof := _new_st()
		var ground: float = -1.5
		for r in 6:
			var top: float = 1.0 + 0.8 * r
			var z0: float = r * 2.4
			_box(concrete, Vector3(0, (top - 0.25 + ground) * 0.5, z0 + 1.2), Vector3(length, top - 0.25 - ground, 2.4), Basis.IDENTITY)
			_box(seats, Vector3(0, top - 0.125, z0 + 1.2), Vector3(length, 0.25, 2.4), Basis.IDENTITY)
		_box(concrete, Vector3(0, (6.8 + ground) * 0.5, depth - 0.3), Vector3(length, 6.8 - ground, 0.6), Basis.IDENTITY)
		var roof_y: float = 11.5
		_box(roof, Vector3(0, roof_y, depth * 0.5), Vector3(length + 2.0, 0.35, depth + 3.0), Basis.IDENTITY)
		for c in ceili(length / 25.0) + 1:
			var x: float = -length * 0.5 + c * length / ceilf(length / 25.0)
			_box(roof, Vector3(x, (roof_y + ground) * 0.5, depth - 0.3), Vector3(0.5, roof_y - ground, 0.5), Basis.IDENTITY)
		_mesh_node(node, "Seats", _commit(seats, _material(colours[g % 3])), 1200.0, true)
		_mesh_node(node, "Stand", _commit(concrete, _material("concrete")), 1200.0, true)
		_mesh_node(node, "Roof", _commit(roof, _material("metal")), 1500.0, true)
		_reserve(origin, basis, length, depth)


func _clear_rect(origin: Vector3, frame_basis: Basis, side: float, length: float, depth: float) -> bool:
	for u in 7:
		for v in 4:
			var p: Vector3 = origin + (-frame_basis.z) * (u / 6.0 - 0.5) * length + frame_basis.x * side * (v / 3.0 * depth)
			var q := Vector2(p.x, p.z)
			if _road_distance(q) < 2.0 or _water_at(q) > 0.3:
				return false
	return true


## Marks an oriented rectangle (local x = length, z = 0..depth) as taken.
func _reserve(origin: Vector3, basis: Basis, length: float, depth: float) -> void:
	var r := Rect2(Vector2(origin.x, origin.z), Vector2.ZERO)
	for e in [Vector2(-0.5, 0), Vector2(0.5, 0), Vector2(-0.5, 1), Vector2(0.5, 1)]:
		var p: Vector3 = origin + basis.x * e.x * length + basis.z * e.y * depth
		r = r.expand(Vector2(p.x, p.z))
	_keep.append(r.grow(4.0))


## Pit building inside the start straight: garages facing the track, a glass
## band above, a deck roof.
func _build_pits(parent: Node3D) -> void:
	var s: float = _lap - 90.0
	var frame: Transform3D = _frame(s)
	var i: int = _wrap(roundi(s / _lap * _n))
	var side: float = -1.0
	var origin: Vector3 = frame.origin + frame.basis.x * side * (_wall_at(i, side) + 3.0)
	var basis := Basis(-frame.basis.z * side, Vector3.UP, frame.basis.x * side)
	var node := Node3D.new()
	node.name = "PitBuilding"
	parent.add_child(node)
	node.transform = Transform3D(basis, origin)
	var length := 170.0
	var white := _new_st()
	var glass := _new_st()
	var dark := _new_st()
	_box(white, Vector3(0, 4.0, 8.0), Vector3(length, 10.0, 14.0), Basis.IDENTITY)
	_box(white, Vector3(0, 9.4, 7.0), Vector3(length + 4.0, 0.6, 17.0), Basis.IDENTITY)
	_box(glass, Vector3(0, 6.6, 0.95), Vector3(length - 4.0, 3.0, 0.1), Basis.IDENTITY)
	for g in 20:
		var x: float = -length * 0.5 + (g + 0.5) * length / 20.0
		_box(dark, Vector3(x, 1.8, 0.95), Vector3(length / 20.0 - 1.2, 3.6, 0.1), Basis.IDENTITY)
	_mesh_node(node, "Block", _commit(white, _material("white")), 1500.0, true)
	_mesh_node(node, "Glass", _commit(glass, _material("glass")), 1000.0, false)
	_mesh_node(node, "Garages", _commit(dark, _material("dark")), 600.0, false)
	var body := StaticBody3D.new()
	body.name = "Body"
	body.set_meta(LevelRunner.KIND_META, "wall")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(length, 10.0, 14.0)
	shape.shape = box
	shape.position = Vector3(0, 4.0, 8.0)
	body.add_child(shape)
	node.add_child(body)
	var occluder := OccluderInstance3D.new()
	occluder.name = "Occluder"
	var occ := BoxOccluder3D.new()
	occ.size = Vector3(length - 4.0, 8.0, 12.0)
	occluder.occluder = occ
	occluder.position = Vector3(0, 4.0, 8.0)
	node.add_child(occluder)
	_reserve(origin, basis, length + 10.0, 20.0)


## Start gantry over the line with five red lights, the start line and the
## grid slots (decals).
func _build_start(parent: Node3D) -> void:
	var node := Node3D.new()
	node.name = "Start"
	parent.add_child(node)
	var frame: Transform3D = _frame(0.0)
	node.transform = frame
	var metal := _new_st()
	var lights := _new_st()
	var wl: float = _wall_l[0] + 0.5
	var wr: float = _wall_r[0] + 0.5
	_box(metal, Vector3(-wl, 4.0, 0), Vector3(0.6, 8.0, 0.6), Basis.IDENTITY)
	_box(metal, Vector3(wr, 4.0, 0), Vector3(0.6, 8.0, 0.6), Basis.IDENTITY)
	_box(metal, Vector3((wr - wl) * 0.5, 7.6, 0), Vector3(wl + wr + 0.6, 0.8, 0.8), Basis.IDENTITY)
	_box(metal, Vector3(0, 6.6, 0), Vector3(4.4, 1.2, 0.4), Basis.IDENTITY)
	for k in 5:
		_box(lights, Vector3((k - 2) * 0.8, 6.6, 0.22), Vector3(0.45, 0.45, 0.1), Basis.IDENTITY)
	_mesh_node(node, "Gantry", _commit(metal, _material("metal")), 1200.0, true)
	_mesh_node(node, "Lights", _commit(lights, _material("red_light")), 600.0, false)
	_decal(node, "StartLine", Transform3D(Basis.IDENTITY, Vector3(0, 0, 0)), Vector2(EDGE * 2.0, 0.5))
	for k in 12:
		var f: Transform3D = frame.affine_inverse() * _frame(_lap - 10.0 - 8.0 * k)
		var lateral: float = 2.8 if k % 2 == 0 else -2.8
		var t := Transform3D(f.basis, f.origin + f.basis.x * lateral)
		_decal(node, "Grid%02d" % k, t, Vector2(2.6, 0.22))


func _decal(parent: Node3D, decal_name: String, xform: Transform3D, size: Vector2) -> void:
	var decal := Decal.new()
	decal.name = decal_name
	decal.texture_albedo = _white_texture()
	decal.size = Vector3(size.x, 0.6, size.y)
	decal.transform = xform
	decal.modulate = Color(0.92, 0.92, 0.9)
	decal.cull_mask = 1
	decal.distance_fade_enabled = true
	decal.distance_fade_begin = 250.0
	decal.distance_fade_length = 50.0
	parent.add_child(decal)


## An observation wheel beside the start straight: a skyline landmark.
func _build_wheel(parent: Node3D) -> void:
	const RADIUS := 70.0
	var s: float = _lap - 330.0
	var frame: Transform3D = _frame(s)
	var side: float = -1.0
	var origin := Vector3.ZERO
	var found := false
	for push in range(80, 260, 20):
		for sd in [side, -side]:
			origin = frame.origin + frame.basis.x * sd * push
			var q := Vector2(origin.x, origin.z)
			if _road_distance(q) > 40.0 and _water_at(q) < 0.2 and _free(q, 45.0):
				found = true
				break
		if found:
			break
	if not found:
		print("    no room for the wheel")
		return
	origin.y = height_at(Vector2(origin.x, origin.z))
	var node := Node3D.new()
	node.name = "ObservationWheel"
	parent.add_child(node)
	# The wheel's plane runs along the track (its axis points across).
	node.transform = Transform3D(Basis(Vector3.UP, atan2(frame.basis.x.x, frame.basis.x.z)), origin)
	var hub_y: float = RADIUS + 12.0
	var ring := TorusMesh.new()
	ring.inner_radius = RADIUS - 1.2
	ring.outer_radius = RADIUS + 1.2
	ring.rings = 96
	ring.ring_segments = 8
	ring.material = _material("white")
	var rim := MeshInstance3D.new()
	rim.name = "Rim"
	rim.mesh = ring
	rim.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, hub_y, 0))
	node.add_child(rim)
	var frame_st := _new_st()
	for k in 32:
		var a: float = k * TAU / 32.0
		var dir := Vector3(cos(a), sin(a), 0.0)
		_box(frame_st, Vector3(0, hub_y, 0) + dir * RADIUS * 0.5, Vector3(RADIUS, 0.25, 0.25), Basis(Vector3.BACK, a))
	for sd in [-1.0, 1.0]:
		for lean in [-1.0, 1.0]:
			var foot := Vector3(lean * 28.0, 0, sd * 9.0)
			var top := Vector3(0, hub_y, sd * 3.0)
			var mid: Vector3 = (foot + top) * 0.5
			var len: float = foot.distance_to(top)
			var dir: Vector3 = (top - foot).normalized()
			var b := Basis(Quaternion(Vector3.UP, dir))
			_box(frame_st, mid, Vector3(1.6, len, 1.6), b)
	_box(frame_st, Vector3(0, hub_y, 0), Vector3(3.0, 3.0, 8.0), Basis.IDENTITY)
	_mesh_node(node, "Frame", _commit(frame_st, _material("white")), 3000.0, true)
	var cabins := _new_st()
	for k in 28:
		var a: float = k * TAU / 28.0
		var c := Vector3(cos(a) * RADIUS, hub_y + sin(a) * RADIUS - 3.0, 0.0)
		_box(cabins, c, Vector3(3.2, 3.6, 7.0), Basis.IDENTITY)
	_mesh_node(node, "Cabins", _commit(cabins, _material("glass")), 2000.0, false)
	_keep.append(Rect2(Vector2(origin.x, origin.z) - Vector2(45, 45), Vector2(90, 90)))


var _aabbs: Dictionary = {}


func _scene_aabb(path: String) -> AABB:
	if not _aabbs.has(path):
		_aabbs[path] = super(path)
	return _aabbs[path]


func _free(q: Vector2, radius: float) -> bool:
	for r in _keep:
		if r.grow(radius).has_point(q):
			return false
	for r in _footprints:
		if r.grow(radius).has_point(q):
			return false
	return true


# --- City -------------------------------------------------------------------------------

## Next tower model to use (see _build_city).
var _tower_turn: int = 0
## Smallest scale a tower may be shrunk to so it fits its block.
const MIN_TOWER_SCALE := 0.85


func _build_city(parent: Node3D) -> void:
	var count: int = 0
	var blocks: Array = _block_kind.keys()
	blocks.sort()
	for b: Vector2i in blocks:
		var kind: String = _block_kind[b]
		if kind == "park":
			continue
		var rect: Rect2 = _block_rect(b).grow(-6.0)
		var tries: int = 8
		var placed: int = 0
		for t in tries:
			var id: String
			if kind == "tower" and t == 0:
				# Towers take turns so every model appears; the draw is still
				# made so the rest of the layout stays where it was.
				_rng.randi()
				id = TOWERS[_tower_turn % TOWERS.size()]
				_tower_turn += 1
			else:
				id = OFFICES[_rng.randi() % OFFICES.size()]
			var path: String = "buildings/" + id
			var aabb: AABB = _scene_aabb(path)
			var quarter: int = _rng.randi() % 4
			var yaw: float = quarter * PI * 0.5
			var size := Vector2(aabb.size.x, aabb.size.z) if quarter % 2 == 0 else Vector2(aabb.size.z, aabb.size.x)
			var scale: float = 1.0
			if kind == "tower" and t == 0 and (size.x > rect.size.x or size.y > rect.size.y):
				# A tower a little too long for any block (tower_blue's slab):
				# turn it along the block and scale it down slightly.
				var long_x: bool = aabb.size.x >= aabb.size.z
				quarter = 0 if long_x == (rect.size.x >= rect.size.y) else 1
				yaw = quarter * PI * 0.5
				size = Vector2(aabb.size.x, aabb.size.z) if quarter % 2 == 0 else Vector2(aabb.size.z, aabb.size.x)
				scale = minf(rect.size.x / size.x, rect.size.y / size.y)
				if scale < MIN_TOWER_SCALE:
					continue
				size *= scale
			if size.x > rect.size.x or size.y > rect.size.y:
				continue
			var at := Vector2(_rng.randf_range(rect.position.x + size.x * 0.5, rect.end.x - size.x * 0.5),
				_rng.randf_range(rect.position.y + size.y * 0.5, rect.end.y - size.y * 0.5))
			if t == 0:
				at = rect.get_center() # the block's main building in the middle
			var foot := Rect2(at - size * 0.5, size)
			if not _site_clear(foot):
				continue
			var ground: float = INF
			for e in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1), Vector2(0.5, 0.5)]:
				ground = minf(ground, height_at(foot.position + foot.size * e))
			var centre := Vector3(aabb.get_center().x, 0, aabb.get_center().z).rotated(Vector3.UP, yaw) * scale
			var node: Node3D = _place(parent, path, Vector3(at.x - centre.x, ground - 0.3 - aabb.position.y * scale, at.y - centre.z), yaw)
			node.scale = Vector3.ONE * scale
			node.name = "%s_%d_%d_%d" % [id, b.x, b.y, t]
			_footprints.append(foot)
			_occluders.append(foot)
			placed += 1
			count += 1
			if placed >= 4:
				break
		if placed == 0:
			_parks.append(_block_rect(b))
	print("    %d buildings" % count)


func _site_clear(foot: Rect2) -> bool:
	for r in _footprints:
		if r.grow(5.0).intersects(foot):
			return false
	for r in _keep:
		if r.intersects(foot):
			return false
	for u in 5:
		for v in 5:
			var q: Vector2 = foot.position + foot.size * Vector2(u / 4.0, v / 4.0)
			if _road_distance(q) < 7.0 or _water_at(q) > 0.15:
				return false
	return true


## Palms behind the walls and along the streets, trees and bushes in the
## parks (Terrain3D instances).
func _build_greenery() -> void:
	var palms := ["palm_a", "palm_bent"]
	# Behind the walls, every ~18 m on alternating sides.
	for i in range(0, _n, 9):
		var side: float = 1.0 if (i / 9) % 2 == 0 else -1.0
		var p: Vector3 = _pos[i] + _right[i] * side * (_wall_at(i, side) + 3.4)
		var q := Vector2(p.x, p.z)
		if _bridge_sample(i) or _road_distance(q) < 2.5 or _water_at(q) > 0.2 or not _free(q, 3.0):
			continue
		_plant(palms[_rng.randi() % 2], Vector3(q.x, height_at(q) - 0.1, q.y), _rng.randf_range(0.85, 1.15))
	# Street trees on the block edges.
	for b: Vector2i in _block_kind:
		var rect: Rect2 = _block_rect(b).grow(-2.5)
		var along: Array = []
		var x: float = rect.position.x
		while x < rect.end.x:
			along.append(Vector2(x, rect.position.y))
			along.append(Vector2(x, rect.end.y))
			x += 22.0
		var z: float = rect.position.y + 22.0
		while z < rect.end.y - 10.0:
			along.append(Vector2(rect.position.x, z))
			along.append(Vector2(rect.end.x, z))
			z += 22.0
		for q: Vector2 in along:
			# Only where they are seen from the track.
			if _road_distance(q) < 3.0 or _road_distance(q) > 250.0 or _water_at(q) > 0.15 or not _free(q, 2.5):
				continue
			var id: String = palms[_rng.randi() % 2] if _rng.randf() < 0.7 else "oak_a"
			_plant(id, Vector3(q.x, height_at(q) - 0.1, q.y), _rng.randf_range(0.8, 1.1))
	# Parks.
	for rect in _parks:
		var inner: Rect2 = rect.grow(-6.0)
		var count: int = int(inner.get_area() / 260.0)
		for k in count:
			var q := Vector2(_rng.randf_range(inner.position.x, inner.end.x), _rng.randf_range(inner.position.y, inner.end.y))
			if _road_distance(q) < 4.0 or _water_at(q) > 0.15 or not _free(q, 2.0):
				continue
			var r: float = _rng.randf()
			var y: float = height_at(q)
			if r < 0.35:
				_plant(palms[_rng.randi() % 2], Vector3(q.x, y - 0.1, q.y), _rng.randf_range(0.8, 1.2))
			elif r < 0.6:
				_plant("oak_a", Vector3(q.x, y - 0.1, q.y), _rng.randf_range(0.7, 1.0))
			else:
				_instance("bush_a", Vector3(q.x, y - 0.05, q.y), _rng.randf() * TAU, _rng.randf_range(0.8, 1.4), false)


## Grass clumps on the park lawns near the track (only seen up close).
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
	var transforms: Array[Transform3D] = []
	for rect in _parks:
		var inner: Rect2 = rect.grow(-6.0)
		var x: float = inner.position.x
		while x < inner.end.x:
			var z: float = inner.position.y
			while z < inner.end.y:
				var q := Vector2(x + _rng.randf_range(-0.6, 0.6), z + _rng.randf_range(-0.6, 0.6))
				z += 1.0
				var d: float = _road_distance(q)
				if d < 5.0 or d > 60.0 or _water_at(q) > 0.15:
					continue
				if _rng.randf() > smoothstep(-0.35, 0.3, patches.get_noise_2d(q.x, q.y)) * 0.6:
					continue
				var spread: float = _rng.randf_range(1.4, 2.0)
				var basis := Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(spread, spread * _rng.randf_range(0.6, 0.95), spread))
				transforms.append(Transform3D(basis, Vector3(q.x, height_at(q) - 0.03, q.y)))
			x += 1.0
	_terrain.get(&"instancer").call(&"add_transforms", id, transforms, PackedColorArray(), true)
	print("    %d grass clumps" % transforms.size())


# --- Probes and the player ------------------------------------------------------------

## Reflections of the city in the glass and the wet track: a few probes that
## render once when the level loads.
func _build_probes() -> void:
	var probes := _child(root, "ReflectionProbes")
	for s in [0.0, 1250.0, 2165.0, 3240.0, 4150.0]:
		var probe := ReflectionProbe.new()
		probe.name = "Probe%d" % int(s)
		probe.update_mode = ReflectionProbe.UPDATE_ONCE
		probe.size = Vector3(700, 220, 700)
		probe.max_distance = 600.0
		probe.mesh_lod_threshold = 4.0
		probe.position = _frame(s).origin + Vector3.UP * 6.0
		probe.blend_distance = 60.0
		probes.add_child(probe)


## The car on the grid with its wheel link and dashboard, so the scene drives
## on its own (F6). Levels replace them.
func _build_player() -> void:
	var link := Node.new()
	link.name = "ArduinoLink"
	link.set_script(load("res://scripts/input/arduino_link.gd"))
	var car: Node3D = (load("res://scenes/car/car.tscn") as PackedScene).instantiate()
	car.name = "Car"
	var frame: Transform3D = _frame(_lap - 18.0)
	car.transform = Transform3D(frame.basis, frame.origin + frame.basis.x * 2.8 + Vector3.UP * 0.5)
	root.add_child(car)
	root.add_child(link)
	car.set(&"arduino", link)
	var hud: Node = (load("res://scenes/hud/hud.tscn") as PackedScene).instantiate()
	hud.name = "HUD"
	root.add_child(hud)
	hud.set(&"car", car)
