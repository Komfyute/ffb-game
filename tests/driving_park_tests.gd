extends SceneTree
## Drives every route of the generated Driving Park with the autopilot and
## checks the map is drivable: the car stays on all four wheels, never leaves
## the road or hits anything, the ride has no step or gap (vertical jolts), and
## the hazard spots under the wheels turn into the surface the weather says.
##   godot --headless --fixed-fps 60 -s res://tests/driving_park_tests.gd [-- only=route_ring]

const WORLD := preload("res://scenes/world/driving_park.tscn")
const DRY := preload("res://resources/conditions/dry.tres")
const ICE := preload("res://resources/conditions/black_ice.tres")

## [route, lateral, km/h, conditions, max metres to drive]
var cases: Array = [
	["route_pad_straight", 0.0, 60.0, DRY, 210.0],
	["route_pad_circle", 0.0, 35.0, DRY, 150.0],
	["route_avenue", 1.75, 50.0, DRY, 4000.0],
	["route_cross", 1.75, 50.0, DRY, 4000.0],
	["route_country", 1.75, 60.0, DRY, 4000.0],
	["route_country_south", 1.75, 60.0, DRY, 4000.0],
	["route_ring", 5.25, 80.0, DRY, 4400.0],
	# Black ice on the east bridge: straight, so a steady 60 km/h holds the lane.
	["route_ring", 1.75, 60.0, ICE, 1250.0],
]

var _failures: int = 0
var _only: PackedStringArray = PackedStringArray()


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("only="):
			_only = arg.trim_prefix("only=").split(",")
	_run.call_deferred()


## The world driven (tests/marina_bay_tests.gd drives another).
func _world() -> PackedScene:
	return WORLD


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("FAIL: " + message)


func _run() -> void:
	for c in cases:
		if not _only.is_empty() and not _only.has(c[0]):
			continue
		await _drive(c[0], c[1], c[2], c[3], c[4])
	if _failures == 0:
		print("%s passed" % _suite_name())
	quit(1 if _failures > 0 else 0)


func _suite_name() -> String:
	return "Driving park tests"


func _drive(route_name: String, lateral: float, kmh: float, conditions: RoadConditions, max_m: float) -> void:
	var level := Level.new()
	level.id = "test_" + route_name
	level.world_scene = _world()
	level.route = StringName(route_name)
	level.spawn_s = 3.0
	level.spawn_lateral = lateral
	level.conditions = conditions
	var session := DrivingSession.create(level, null, null, null, false)
	root.add_child(session.world)
	var car: Car = session.car
	var runner: LevelRunner = session.runner
	var pilot := RouteAutopilot.new()
	pilot.car = car
	pilot.path = runner.find_route(level.route)
	pilot.lateral = lateral
	pilot.target_kmh = kmh
	pilot.expected_mu = 0.8 if conditions == DRY else 0.85
	session.world.add_child(pilot)
	for i in 30:
		await physics_frame
	runner.begin()

	var length: float = pilot.tracker.length
	var goal: float = minf(length - 25.0, max_m) if not pilot.tracker.closed else max_m
	var airborne_ticks: int = 0
	var max_jolt: float = 0.0
	var last_vy: float = 0.0
	var surfaces: Dictionary = {}
	var ticks: int = 0
	var crashed: bool = false
	var was_off: bool = false
	var limit_ticks: int = int((goal / maxf(kmh / 3.6 * 0.45, 3.0)) * 60.0) + 600
	while runner.car_s() < goal and ticks < limit_ticks:
		await physics_frame
		ticks += 1
		var touching: int = 0
		for wheel in car.get_wheels():
			if wheel.is_in_contact():
				touching += 1
			if wheel.surface.profile != null:
				surfaces[wheel.surface.profile.id] = true
		if touching < 4:
			airborne_ticks += 1
		var vy: float = car.linear_velocity.y
		if ticks > 5:
			max_jolt = maxf(max_jolt, absf(vy - last_vy) * 60.0)
		last_vy = vy
		if runner.metrics.off_road and not was_off:
			var under: Array = []
			for wheel in car.get_wheels():
				under.append(wheel.surface.profile.id if wheel.surface.profile != null else &"-")
			print("  off road at s=%.0f %s wheels %s" % [runner.car_s(), car.global_position.snapped(Vector3.ONE * 0.1), under])
		was_off = runner.metrics.off_road
		if runner.metrics.collisions > 0:
			crashed = true
			break
	var m: DrivingMetrics = runner.metrics
	print("RESULT %s %s" % [route_name, JSON.stringify({
		"length_m": snappedf(length, 0.1),
		"driven_m": snappedf(runner.car_s(), 0.1),
		"seconds": snappedf(ticks / 60.0, 0.1),
		"max_kmh": snappedf(m.max_speed * 3.6, 0.1),
		"off_road": m.off_road_count,
		"collisions": m.collisions,
		"wheels_up_share": snappedf(float(airborne_ticks) / maxi(ticks, 1), 0.001),
		"max_vertical_jolt": snappedf(max_jolt, 0.1),
		"lateral_now": snappedf(runner.car_lateral(), 0.01),
		"surfaces": surfaces.keys(),
	})])
	_check(runner.car_s() >= goal - 1.0, "%s: did not reach %.0f m (got %.0f)" % [route_name, goal, runner.car_s()])
	_check(not crashed, "%s: collided" % route_name)
	_check(m.off_road_count == 0, "%s: left the road %d times" % [route_name, m.off_road_count])
	_check(float(airborne_ticks) / maxi(ticks, 1) < 0.01, "%s: wheels off the ground %.1f%% of the time" % [route_name, 100.0 * airborne_ticks / maxi(ticks, 1)])
	_check(max_jolt < 60.0, "%s: vertical jolt %.0f m/s^2 (step or gap in the road)" % [route_name, max_jolt])
	if conditions == ICE and route_name == "route_ring" and goal > 1150.0:
		_check(surfaces.has("black_ice"), "%s: never touched the ice on the bridges" % route_name)
	session.world.queue_free()
	await process_frame
	SurfaceResolver.reset()
