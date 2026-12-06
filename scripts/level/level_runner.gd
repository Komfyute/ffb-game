class_name LevelRunner
extends Node3D
## Runs a level: places its props, tracks the car along the level route, fires
## stage events, checks the objective and the rules every physics tick, moves
## through the stages and grades the attempt. It reads the car and never
## changes its physics; traffic and obstacles it spawns are its own children,
## so restarting the level rebuilds everything.
##
## Collisions are classified by node metadata: anything with "surface" metadata
## is ground; otherwise the "kind" metadata ("traffic", "obstacle", "cone",
## "barrier") says what was hit, and anything else counts as a wall.

signal stage_started(index: int, stage: LevelStage)
## A popup for the HUD; kind is "info", "warning" or "danger".
signal message(text: String, kind: String, seconds: float)
signal finished(passed: bool, reason: String)

enum State { IDLE, RUNNING, PASSED, FAILED }

const KIND_META := &"kind"
## Collision speeds below this (m/s, relative) are scrapes, not crashes.
const CRASH_SPEED := 1.5
## Wall or guardrail impacts slower than this (m/s, about 25 km/h) only cost
## points; harder ones end the attempt.
const WALL_FAIL_SPEED := 7.0

var level: Level
var car: Car
var world: Node

var state: State = State.IDLE
var elapsed: float = 0.0
var stage_index: int = -1
var stage_elapsed: float = 0.0
var route: RouteTracker
var metrics := DrivingMetrics.new()

## Time trial: route s at which the lap ends (the start line after a full lap).
var finish_s: float = 0.0

# Result.
var result_reason: String = ""
var score: int = 0
var stars: int = 0

var _traffic: Dictionary[StringName, TrafficCar] = {}
var _obstacles: Dictionary[StringName, Node3D] = {}
var _props_root: Node3D
var _prepared: bool = false


## Call before adding the runner to the tree. `source` is deep-copied so each
## attempt starts with fresh objective, rule and event state.
func setup(source: Level, target_car: Car, target_world: Node) -> void:
	level = source.duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL) as Level
	car = target_car
	world = target_world
	name = "LevelRunner"


func _ready() -> void:
	prepare()


## Finds the route and builds the props. Idempotent; tests call it directly.
func prepare() -> void:
	if _prepared or level == null:
		return
	_prepared = true
	var path: Path3D = find_route(level.route)
	route = RouteTracker.new(path)
	_props_root = Node3D.new()
	_props_root.name = "Props"
	add_child(_props_root)
	for prop in level.props:
		if prop != null:
			prop.build(self, _props_root)
	if car != null:
		car.contact_monitor = true
		car.max_contacts_reported = maxi(car.max_contacts_reported, 8)
		if not car.body_entered.is_connected(_on_body_entered):
			car.body_entered.connect(_on_body_entered)


## Starts the attempt (after the briefing).
func begin() -> void:
	prepare()
	elapsed = 0.0
	metrics.reset()
	if route != null and route.is_valid() and car != null:
		route.begin(car.global_position, level.spawn_s)
	for traffic_car in _traffic.values():
		traffic_car.active = true
	if level.time_trial:
		# From the grid behind the line, the lap runs from the next line crossing
		# (or this one, when starting on it) to the one after it.
		finish_s = (ceilf(route.s / route.length - 0.001) + 1.0) * route.length
	if level.is_free_drive() or level.time_trial:
		state = State.RUNNING
		return
	for rule in level.rules:
		if rule != null:
			rule.start(self)
	state = State.RUNNING
	_start_stage(0)


func _physics_process(delta: float) -> void:
	advance(delta)


## One tick. Public so headless tests can drive it without a physics loop.
func advance(delta: float) -> void:
	if state != State.RUNNING or car == null:
		return
	elapsed += delta
	stage_elapsed += delta
	if route != null and route.is_valid():
		route.update(car.global_position)
	metrics.update(car, delta)
	if level.time_trial:
		if car_s() >= finish_s:
			_finish(true, "완주")
		return
	if level.is_free_drive():
		return
	var stage: LevelStage = current_stage()
	if stage == null:
		return
	for event in stage.events:
		if event != null and event.should_fire(self):
			event.fired = true
			event.fire(self)
	for rule in level.rules:
		if _check_rule(rule, delta):
			return
	for rule in stage.rules:
		if _check_rule(rule, delta):
			return
	if stage.objective == null:
		_next_stage()
		return
	match stage.objective.update(self, delta):
		LevelObjective.Status.DONE:
			_next_stage()
		LevelObjective.Status.FAILED:
			fail(stage.objective.fail_reason)


func _check_rule(rule: LevelRule, delta: float) -> bool:
	if rule == null:
		return false
	var reason: String = rule.check(self, delta)
	if reason.is_empty():
		return false
	fail(reason)
	return true


func _start_stage(index: int) -> void:
	stage_index = index
	stage_elapsed = 0.0
	var stage: LevelStage = current_stage()
	if stage == null:
		return
	for rule in stage.rules:
		if rule != null:
			rule.start(self)
	if stage.objective != null:
		stage.objective.start(self)
	stage_started.emit(index, stage)


func _next_stage() -> void:
	if stage_index + 1 >= level.stages.size():
		_finish(true, "모든 과제를 완료했습니다")
	else:
		_start_stage(stage_index + 1)


func fail(reason: String) -> void:
	_finish(false, reason)


func _finish(passed: bool, reason: String) -> void:
	if state != State.RUNNING:
		return
	state = State.PASSED if passed else State.FAILED
	result_reason = reason
	score = _compute_score()
	stars = _compute_stars() if passed else 0
	finished.emit(passed, reason)


func _compute_score() -> int:
	var points: float = metrics.penalty_points(level.penalize_harsh_inputs)
	for stage in level.stages:
		if stage == null:
			continue
		if stage.objective != null:
			points += stage.objective.penalty_points()
		for rule in stage.rules:
			if rule != null:
				points += rule.penalty_points()
	for rule in level.rules:
		if rule != null:
			points += rule.penalty_points()
	return clampi(roundi(100.0 - points), 0, 100)


func _compute_stars() -> int:
	var result: int = 1
	if score >= level.star2_score:
		result = 2
	if score >= level.star3_score and (level.star3_time <= 0.0 or elapsed <= level.star3_time):
		result = 3
	return result


# --- Queries used by objectives, rules and events ---------------------------

func current_stage() -> LevelStage:
	if level == null or stage_index < 0 or stage_index >= level.stages.size():
		return null
	return level.stages[stage_index]


## Car distance along the level route (m).
func car_s() -> float:
	return route.s if route != null else 0.0


## Car offset right of the route centreline (m).
func car_lateral() -> float:
	return route.lateral if route != null else 0.0


func speed_kmh() -> float:
	return car.linear_velocity.length() * 3.6 if car != null else 0.0


## Signed speed along the car's nose (km/h).
func forward_kmh() -> float:
	return car.get_forward_speed() * 3.6 if car != null else 0.0


func is_running() -> bool:
	return state == State.RUNNING


func is_finished() -> bool:
	return state == State.PASSED or state == State.FAILED


func props_root() -> Node3D:
	return _props_root


## World Path3D by node name; empty name or no match = the first Path3D found.
func find_route(route_name: StringName) -> Path3D:
	if world == null:
		return null
	if route_name != &"":
		var named: Node = world.find_child(String(route_name), true, false)
		if named is Path3D:
			return named
		push_warning("LevelRunner: route '%s' not found, using the first Path3D" % route_name)
	return _first_path(world)


func _first_path(node: Node) -> Path3D:
	if node is Path3D:
		return node
	for child in node.get_children():
		var found: Path3D = _first_path(child)
		if found != null:
			return found
	return null


## Frame on a route (the level route when route_name is empty).
func route_frame(at_s: float, lateral: float = 0.0, route_name: StringName = &"") -> Transform3D:
	var path: Path3D = route.path if route_name == &"" and route != null else find_route(route_name)
	return RouteTracker.frame_at(path, at_s, lateral)


# --- Traffic and obstacles ---------------------------------------------------

func add_traffic(traffic_name: StringName, traffic_car: TrafficCar) -> void:
	if _traffic.has(traffic_name):
		_traffic[traffic_name].queue_free()
	traffic_car.name = String(traffic_name)
	traffic_car.set_meta(KIND_META, "traffic")
	_traffic[traffic_name] = traffic_car
	add_child(traffic_car)
	if state == State.RUNNING:
		traffic_car.active = true


func get_traffic(traffic_name: StringName) -> TrafficCar:
	return _traffic.get(traffic_name)


func all_traffic() -> Array[TrafficCar]:
	var list: Array[TrafficCar] = []
	list.assign(_traffic.values())
	return list


func add_obstacle(obstacle_name: StringName, node: Node3D) -> void:
	if _obstacles.has(obstacle_name):
		_obstacles[obstacle_name].queue_free()
	node.name = String(obstacle_name)
	_obstacles[obstacle_name] = node
	add_child(node)


func get_obstacle(obstacle_name: StringName) -> Node3D:
	return _obstacles.get(obstacle_name)


func say(text: String, kind: String = "info", seconds: float = 3.0) -> void:
	message.emit(text, kind, seconds)


# --- Collisions --------------------------------------------------------------

func _on_body_entered(body: Node) -> void:
	if state != State.RUNNING or body == null:
		return
	if body.has_meta(SurfaceResolver.SURFACE_META):
		return
	var kind: String = str(body.get_meta(KIND_META, "wall"))
	match kind:
		"cone":
			if not body.has_meta(&"hit"):
				body.set_meta(&"hit", true)
				metrics.cone_hits += 1
			return
		"ground":
			return
	var relative: float = car.linear_velocity.length()
	if body is RigidBody3D or body is AnimatableBody3D:
		var other_velocity: Vector3 = (
			body.linear_velocity if body is RigidBody3D else body.get_meta(&"velocity", Vector3.ZERO)
		)
		relative = (car.linear_velocity - other_velocity).length()
	if relative < CRASH_SPEED and kind == "wall":
		return
	metrics.collisions += 1
	on_collision(kind, relative)


## Crash handling: hitting a person, a car or an obstacle fails the attempt;
## scraping a wall or guardrail costs points unless the impact is hard.
func on_collision(kind: String, relative_speed: float) -> void:
	if level.time_trial:
		return # the clock is the only judge
	if level.is_free_drive():
		# Free driving has no attempt to fail: a crash is counted and shown.
		match kind:
			"traffic":
				say("다른 차량과 충돌했습니다", "danger", 2.0)
			"obstacle", "pedestrian":
				say("충돌했습니다", "danger", 2.0)
			_:
				say("벽에 세게 부딪혔습니다" if relative_speed >= WALL_FAIL_SPEED else "벽에 닿았습니다", "warning", 1.5)
		return
	match kind:
		"traffic":
			fail("다른 차량과 충돌했습니다")
		"obstacle":
			fail("장애물과 충돌했습니다")
		"pedestrian":
			fail("보행자와 충돌했습니다")
		_:
			if relative_speed >= WALL_FAIL_SPEED:
				fail("벽에 세게 부딪혔습니다")
			else:
				metrics.wall_hits += 1
				say("벽에 닿았습니다", "warning", 1.5)


# --- Text for the HUD ----------------------------------------------------------

## Share of the timed lap driven, 0..1 (time trial).
func lap_progress() -> float:
	if route == null or route.length <= 0.0:
		return 0.0
	return clampf(1.0 - (finish_s - car_s()) / route.length, 0.0, 1.0)


func progress_text() -> String:
	var stage: LevelStage = current_stage()
	if stage == null or stage.objective == null:
		return ""
	return stage.objective.progress_text(self)


func result_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	lines.append("시간          %.1f초" % elapsed)
	lines.append("점수          %d / 100" % score)
	for stage in level.stages:
		if stage == null:
			continue
		if stage.objective != null:
			lines.append_array(stage.objective.result_lines(self))
		for rule in stage.rules:
			if rule != null:
				lines.append_array(rule.result_lines(self))
	for rule in level.rules:
		if rule != null:
			lines.append_array(rule.result_lines(self))
	lines.append_array(metrics.result_lines())
	return lines
