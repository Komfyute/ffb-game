class_name AmbientTrafficProp
extends LevelProp
## Background traffic for free driving: `count` AI cars (TrafficCar: physics
## cars with an AI driver) spread along a route ahead of the player, each
## cruising at its own speed between min_kmh and max_kmh. They slow for corners
## and queue behind slower cars and the player.
##
## A closed route is driven round and round. An open route whose ends meet (a
## lap drawn as an open curve, like the Marina Bay centre line) is closed for
## them; on any other open route a car that reaches the end is put back at the
## start once the player is not near it.

## Route to drive on; empty = the level route.
@export var route: StringName = &""
@export_range(1, 32, 1) var count: int = 6
## First car this far (m along the route) ahead of the player, then one every
## spacing_m.
@export var first_ahead_m: float = 80.0
@export var spacing_m: float = 150.0
## Lane: metres right of the route centreline.
@export var lateral: float = 1.75
@export var min_kmh: float = 45.0
@export var max_kmh: float = 65.0
## Ends of an open route closer than this (m) make it a loop.
@export var loop_join_m: float = 30.0
@export var colors: PackedColorArray = PackedColorArray([
	Color(0.85, 0.85, 0.83), Color(0.08, 0.08, 0.09), Color(0.45, 0.47, 0.5),
	Color(0.12, 0.2, 0.42), Color(0.55, 0.08, 0.07), Color(0.62, 0.6, 0.55),
])


func build(runner: LevelRunner, parent: Node3D) -> void:
	var source: Path3D = runner.find_route(route) if route != &"" else runner.route.path
	if source == null or source.curve == null:
		push_warning("AmbientTrafficProp: no route '%s'" % route)
		return
	var path: Path3D = _drivable_path(source, parent)
	var length: float = path.curve.get_baked_length()
	var tracker := RouteTracker.new(path)
	tracker.begin(runner.car.global_position if runner.car != null else path.global_position)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(String(route) + str(count))
	var cars: Array[TrafficCar] = []
	for i in count:
		var at_s: float = tracker.s + first_ahead_m + i * spacing_m
		if path.curve.closed:
			at_s = fposmod(at_s, length)
		elif at_s > length - 40.0:
			break
		var traffic_car := TrafficCar.new()
		traffic_car.path = path
		traffic_car.s = at_s
		traffic_car.lateral = lateral
		traffic_car.color = colors[rng.randi() % colors.size()] if not colors.is_empty() else Color.WHITE
		traffic_car.drive_at(rng.randf_range(min_kmh, max_kmh))
		runner.add_traffic(StringName("ambient_%s_%d" % [path.name, i]), traffic_car)
		cars.append(traffic_car)
	if not path.curve.closed and not cars.is_empty():
		var recycler := Recycler.new()
		recycler.name = "Recycle_%s" % path.name
		recycler.cars = cars
		recycler.player = runner.car
		recycler.start = path.global_transform * path.curve.sample_baked(0.0)
		recycler.length = length
		parent.add_child(recycler)


## The route as the cars drive it: a copy closed into a loop when its ends
## meet, the route itself otherwise.
func _drivable_path(source: Path3D, parent: Node3D) -> Path3D:
	var curve: Curve3D = source.curve
	if curve.closed or curve.point_count < 3:
		return source
	var first: Vector3 = curve.get_point_position(0)
	var last: Vector3 = curve.get_point_position(curve.point_count - 1)
	if first.distance_to(last) > loop_join_m:
		return source
	var loop := Path3D.new()
	loop.name = "%s_loop" % source.name
	var closed: Curve3D = curve.duplicate()
	if first.distance_to(last) < 1.0:
		closed.remove_point(closed.point_count - 1)
	closed.closed = true
	loop.curve = closed
	parent.add_child(loop)
	loop.global_transform = RouteTracker.path_transform(source)
	return loop


## Puts cars that reached the end of an open route back at its start, once the
## player is not there to see it.
class Recycler extends Node:
	const PLAYER_CLEAR_M := 60.0

	var cars: Array[TrafficCar] = []
	var player: Node3D
	var start: Vector3
	var length: float

	func _physics_process(_delta: float) -> void:
		for traffic_car in cars:
			if not is_instance_valid(traffic_car) or not traffic_car.active:
				continue
			if traffic_car.s < length - 8.0 or absf(traffic_car.speed) > 0.5:
				continue
			if player != null and player.global_position.distance_to(start) < PLAYER_CLEAR_M:
				continue
			if not _start_clear(traffic_car):
				continue
			traffic_car.respawn(0.0)

	func _start_clear(me: TrafficCar) -> bool:
		for other in cars:
			if other != me and is_instance_valid(other) and other.global_position.distance_to(start) < 15.0:
				return false
		return true
