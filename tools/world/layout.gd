extends RefCounted
## The Driving Park layout: the level design behind the generated map.
## Coordinates are metres: x = east, z = south (north is -Z), y = height.
## Edit this file and run tools/world/build_driving_park.gd to rebuild the map.
##
##   +------------------- ring road (4 lanes, clockwise numbering) -----------+
##   |   country road climbs north from the hub, over the river,            |
##   |   up a hill and down a shaded descent to the ring                    |
##   |~~~~~~~~~~~~~~~~~~~~~~~~~~~~~ river ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~|  bridges
##   |   training pad   hub ===== city avenue (5 crossings) ====== ring    |
##   |   (skid pan,              city grid 5 x 3 streets                  |
##   |    straight)                         |                             |
##   +--------------------------------------+-----------------------------+
##
## Map features feed the levels:
## - Hazard spots (SurfaceZone spot tags) on the roads: "bridge" decks,
##   "shade" (a north-facing wooded descent), "puddle" (dips and kerbside
##   lanes). The weather decides what they become (ice, standing water, nothing).
## - Routes: directed paths that levels are laid out along.

const RIVER_Z := Vector2(-230.0, -190.0)
const GROUND_X := Vector2(-820.0, 820.0)
const GROUND_Z := Vector2(-680.0, 580.0)

## Junctions: shared by the roads that meet there.
const NODES := {
	"hub": Vector3(-300, 0, 140),
	"ring_n": Vector3(-150, 0, -520),
	"ring_e": Vector3(640, 0, 140),
	"ring_s": Vector3(260, 0, 430),
}

## City grid: streets at these x (north-south) and z (east-west).
const CITY_X := [-100.0, 20.0, 140.0, 260.0, 380.0]
const CITY_Z := [20.0, 140.0, 260.0]

## Road kinds: lanes, verge surface and look.
##   lanes: number of 3.5 m lanes; verge: width of the shoulder / pavement;
##   verge_surface: its surface key; edge_rail: guardrails where the road is
##   raised more than this (m), or always on bridges.
const KINDS := {
	"ring": {"lanes": 4, "verge": 2.5, "verge_surface": "gravel", "rail_height": 1.5, "lamps": 0.0},
	"country": {"lanes": 2, "verge": 1.2, "verge_surface": "gravel", "rail_height": 2.0, "lamps": 0.0},
	"city": {"lanes": 2, "verge": 3.5, "verge_surface": "sidewalk", "rail_height": 99.0, "lamps": 32.0},
	"access": {"lanes": 2, "verge": 1.5, "verge_surface": "gravel", "rail_height": 99.0, "lamps": 0.0},
}


## Every road. points: node names or Vector3 waypoints; radii: corner radius
## per point (0 = none, ends ignored). bridge: [first, last] waypoint index of
## the deck. spots: hazard spots as fractions (t0, t1) of the road length, with
## a lateral offset and half width (m).
static func roads() -> Array[Dictionary]:
	var list: Array[Dictionary] = []

	# --- Ring road, clockwise: north edge east, east edge south, south edge west.
	list.append({
		"name": "ring_ne", "kind": "ring",
		"points": ["ring_n", Vector3(640, 0, -520), Vector3(640, 0, -340), Vector3(640, 6, -265),
			Vector3(640, 6, -155), Vector3(640, 0, -80), "ring_e"],
		"radii": [0, 170, 0, 0, 0, 0, 0],
		"bridge": [3, 4],
		"spots": [
			{"tag": "puddle", "t": Vector2(0.18, 0.205), "lateral": 5.25, "half_width": 1.9},
		],
	})
	list.append({
		"name": "ring_es", "kind": "ring",
		"points": ["ring_e", Vector3(640, 0, 430), "ring_s"],
		"radii": [0, 170, 0],
		"spots": [
			{"tag": "puddle", "t": Vector2(0.62, 0.65), "lateral": 5.25, "half_width": 1.9},
		],
	})
	list.append({
		"name": "ring_sn", "kind": "ring",
		"points": ["ring_s", Vector3(-640, 0, 430), Vector3(-640, 0, -80), Vector3(-640, 6, -155),
			Vector3(-640, 6, -265), Vector3(-640, 0, -340), Vector3(-640, 0, -520), "ring_n"],
		"radii": [0, 170, 0, 0, 0, 0, 170, 0],
		"bridge": [3, 4],
		"spots": [
			{"tag": "puddle", "t": Vector2(0.16, 0.18), "lateral": 5.25, "half_width": 1.9},
			{"tag": "puddle", "t": Vector2(0.24, 0.255), "lateral": 1.75, "half_width": 1.9},
			{"tag": "shade", "t": Vector2(0.83, 0.9), "lateral": 0.0, "half_width": 7.5},
		],
	})

	# --- Country road: hub north over a crest, down to the river bridge, up a
	# hill, then a shaded wooded descent to the ring.
	list.append({
		"name": "country", "kind": "country",
		"points": ["hub", Vector3(-300, 0, 60), Vector3(-330, 7, -20), Vector3(-440, 9, -60),
			Vector3(-470, 3, -110), Vector3(-470, 3.5, -165), Vector3(-470, 3.5, -255),
			Vector3(-470, 5, -315), Vector3(-400, 12, -370), Vector3(-260, 13, -390),
			Vector3(-180, 5, -450), "ring_n"],
		"radii": [0, 60, 70, 80, 80, 0, 0, 60, 90, 100, 80, 0],
		"bridge": [5, 6],
		"spots": [
			{"tag": "puddle", "t": Vector2(0.335, 0.355), "lateral": 1.75, "half_width": 1.9},
			{"tag": "puddle", "t": Vector2(0.36, 0.375), "lateral": -1.75, "half_width": 1.9},
			{"tag": "shade", "t": Vector2(0.80, 0.93), "lateral": 0.0, "half_width": 4.5},
		],
		"forest": true,
	})

	# --- Hub to the training pad gate.
	list.append({
		"name": "pad_access", "kind": "access",
		"points": ["hub", Vector3(-480, 0, 140), Vector3(-480, 0, 172)],
		"radii": [0, 20, 0],
	})

	# --- City avenue (z = 140) from the hub to the ring, and the grid.
	var avenue_z: float = 140.0
	var previous: Variant = "hub"
	for x in CITY_X:
		var here := city_node(x, avenue_z)
		list.append({"name": "avenue_%d" % int(x), "kind": "city", "points": [previous, here], "radii": [0, 0]})
		previous = here
	list.append({"name": "avenue_east", "kind": "city", "points": [previous, "ring_e"], "radii": [0, 0],
		"spots": [{"tag": "puddle", "t": Vector2(0.4, 0.43), "lateral": 1.75, "half_width": 1.9}]})
	for z in CITY_Z:
		if z == avenue_z:
			continue
		for i in CITY_X.size() - 1:
			list.append({"name": "street_z%d_%d" % [int(z), i], "kind": "city",
				"points": [city_node(CITY_X[i], z), city_node(CITY_X[i + 1], z)], "radii": [0, 0]})
	for x in CITY_X:
		for j in CITY_Z.size() - 1:
			var spots: Array = []
			if x == 260.0 and j == 0:
				spots = [{"tag": "puddle", "t": Vector2(0.55, 0.6), "lateral": 1.75, "half_width": 1.9}]
			list.append({"name": "street_x%d_%d" % [int(x), j], "kind": "city",
				"points": [city_node(x, CITY_Z[j]), city_node(x, CITY_Z[j + 1])], "radii": [0, 0],
				"spots": spots})
	list.append({"name": "street_x260_south", "kind": "city",
		"points": [city_node(260, CITY_Z[CITY_Z.size() - 1]), "ring_s"], "radii": [0, 0]})
	return list


## Junction name for a city grid crossing.
static func city_node(x: float, z: float) -> String:
	return "c_%d_%d" % [int(x), int(z)]


static func all_nodes() -> Dictionary:
	var nodes: Dictionary = NODES.duplicate()
	for x in CITY_X:
		for z in CITY_Z:
			nodes[city_node(x, z)] = Vector3(x, 0, z)
	return nodes


## Routes for levels: road names in driving order (a "-" prefix drives a road
## backwards). closed routes loop.
static func routes() -> Array[Dictionary]:
	var avenue: Array = []
	for x in CITY_X:
		avenue.append("avenue_%d" % int(x))
	avenue.append("avenue_east")
	return [
		{"name": "route_ring", "roads": ["ring_ne", "ring_es", "ring_sn"], "closed": true},
		{"name": "route_country", "roads": ["country"], "closed": false},
		{"name": "route_country_south", "roads": ["-country"], "closed": false},
		{"name": "route_avenue", "roads": avenue, "closed": false},
		{"name": "route_cross", "roads": ["street_x260_0", "street_x260_1", "street_x260_south"], "closed": false},
		{"name": "route_cross_west", "roads": ["street_x-100_0", "street_x-100_1"], "closed": false},
	]


## The training pad: a concrete slab with a straight lane and a skid-pan circle.
const PAD_RECT := Rect2(-600, 170, 240, 150)
const PAD_STRAIGHT := [Vector3(-590, 0, 295), Vector3(-370, 0, 295)]
const PAD_CIRCLE_CENTRE := Vector3(-410, 0, 230)
const PAD_CIRCLE_RADIUS := 30.0
