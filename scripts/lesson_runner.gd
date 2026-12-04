class_name LessonRunner
extends Node
## Grades a driving lesson. It watches the car's position along the track
## centreline and its handling telemetry, tracks the course's objective
## (gates, overtaken traffic, following gap), decides pass/fail and awards stars.
## It only reads the car and the traffic, so it never changes the physics.
##
## Distances are measured as cumulative metres along the centreline from where
## the car started, in the direction it is facing, so checkpoints and traffic are
## placed relative to the start rather than hand-authored per circuit.

signal finished(passed: bool, message: String)

enum State { IDLE, RUNNING, PASSED, FAILED }

## Lateral distance from the centreline (m) beyond which the car is off the road.
const ROAD_EDGE := 5.6

var car: Car
var path: Path3D
var course: Course

var state: State = State.IDLE
var elapsed: float = 0.0
var start_offset: float = 0.0
var dir: float = 1.0
var length: float = 0.0

## Cumulative metres driven forward from the start.
var s_cum: float = 0.0
## Signed lateral offset from the centreline (m, positive = right of travel).
var lateral: float = 0.0

# Skill / limits.
var gates_passed: int = 0
var off_track_hits: int = 0
var spinout_seen: bool = false
var understeer_s: float = 0.0
var oversteer_s: float = 0.0

# Traffic.
var traffic: Array[TrafficCar] = []
var overtaken: int = 0
var collisions: int = 0
var _passed_flags: Array[bool] = []

# Defensive following.
var gap_m: float = 0.0
var in_band_s: float = 0.0
var out_band_s: float = 0.0

# Result.
var message: String = ""
var stars: int = 0

var _prev_offset: float = 0.0
var _was_off: bool = false
var _geometry_ready: bool = false


func _ready() -> void:
	if not _geometry_ready:
		_compute_geometry()
	_build_gates()
	_spawn_traffic()
	_watch_collisions()


func begin() -> void:
	if not _geometry_ready:
		_compute_geometry()
	_prev_offset = _offset_of(car.global_position)
	s_cum = 0.0
	elapsed = 0.0
	state = State.RUNNING
	gates_passed = 0
	off_track_hits = 0
	spinout_seen = false
	understeer_s = 0.0
	oversteer_s = 0.0
	overtaken = 0
	collisions = 0
	in_band_s = 0.0
	out_band_s = 0.0
	_was_off = false
	_passed_flags.resize(traffic.size())
	for i in traffic.size():
		_passed_flags[i] = false
	for traffic_car in traffic:
		traffic_car.active = true


## Advances one physics tick. Public so the headless tests can drive it without
## a live physics loop.
func advance(delta: float) -> void:
	if state != State.RUNNING or course == null or car == null:
		return
	elapsed += delta
	_update_track_position()
	_update_hazards(delta)
	_update_traffic()
	match course.kind:
		Course.Kind.SKILL:
			_update_skill()
		Course.Kind.OVERTAKE:
			_update_overtake()
		Course.Kind.DEFENSIVE:
			_update_defensive(delta)
	_check_limits()


func _physics_process(delta: float) -> void:
	advance(delta)


# --- Geometry ---------------------------------------------------------------

func _compute_geometry() -> void:
	if car == null or path == null or path.curve == null:
		return
	length = path.curve.get_baked_length()
	start_offset = _offset_of(car.global_position)
	var tangent := _tangent(start_offset)
	var forward: Vector3 = -car.global_basis.z
	dir = 1.0 if tangent.dot(forward) >= 0.0 else -1.0
	_geometry_ready = true


func _offset_of(world_pos: Vector3) -> float:
	return path.curve.get_closest_offset(path.to_local(world_pos))


func _tangent(offset: float) -> Vector3:
	var a: Vector3 = path.curve.sample_baked(offset)
	var b: Vector3 = path.curve.sample_baked(fposmod(offset + 1.0, length))
	var t: Vector3 = b - a
	if t.length() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return t.normalized()


func _update_track_position() -> void:
	var offset: float = _offset_of(car.global_position)
	s_cum += wrap_pm(offset - _prev_offset, length) * dir
	_prev_offset = offset

	var point: Vector3 = path.to_global(path.curve.sample_baked(offset))
	var travel: Vector3 = _tangent(offset) * dir
	var right: Vector3 = travel.cross(Vector3.UP).normalized()
	lateral = (car.global_position - point).dot(right)

	var off: bool = absf(lateral) > ROAD_EDGE
	if off and not _was_off:
		off_track_hits += 1
	_was_off = off


# --- Detection --------------------------------------------------------------

func _update_hazards(delta: float) -> void:
	var telemetry: VehicleTelemetry = car.telemetry
	if telemetry == null:
		return
	if telemetry.understeer:
		understeer_s += delta
	if telemetry.oversteer:
		oversteer_s += delta
	if telemetry.spun_out:
		spinout_seen = true


## Distance along the track (from the start, in the travel direction) of a
## traffic car, from its current curve offset.
func _s_of(offset: float) -> float:
	return wrap_pm(offset - start_offset, length) * dir


func _update_traffic() -> void:
	if traffic.is_empty():
		return
	match course.kind:
		Course.Kind.OVERTAKE:
			for i in traffic.size():
				if _passed_flags[i]:
					continue
				if s_cum > _s_of(traffic[i].offset):
					_passed_flags[i] = true
					overtaken += 1
		Course.Kind.DEFENSIVE:
			gap_m = _s_of(traffic[0].offset) - s_cum


# --- Objectives -------------------------------------------------------------

func _update_skill() -> void:
	var gates := course.gate_count()
	for i in gates:
		if gates_passed == i and s_cum >= course.gate_distances_m[i]:
			gates_passed += 1
	if gates > 0 and gates_passed >= gates:
		_finish(true, "코스 완주")


func _update_overtake() -> void:
	if not traffic.is_empty() and overtaken >= traffic.size():
		_finish(true, "모두 추월했습니다")


func _update_defensive(delta: float) -> void:
	if traffic.is_empty():
		return
	var in_band: bool = gap_m >= course.follow_min_gap_m and gap_m <= course.follow_max_gap_m
	if in_band:
		in_band_s += delta
	else:
		out_band_s += delta
	if in_band_s >= course.follow_seconds:
		_finish(true, "안전거리를 유지했습니다")
	elif out_band_s > course.follow_grace_s:
		_finish(false, "안전거리를 벗어났습니다")


func _check_limits() -> void:
	if state != State.RUNNING:
		return
	if course.time_limit > 0.0 and elapsed > course.time_limit:
		_finish(false, "제한 시간을 초과했습니다")
	elif course.max_off_track_hits >= 0 and off_track_hits > course.max_off_track_hits:
		_finish(false, "코스를 이탈했습니다")
	elif course.fail_on_spinout and spinout_seen:
		_finish(false, "차가 돌았습니다")
	elif (
		course.kind == Course.Kind.SKILL
		and course.hazard_limit_s > 0.0
		and understeer_s + oversteer_s > course.hazard_limit_s
	):
		_finish(false, "차가 과도하게 미끄러졌습니다")


func _watch_collisions() -> void:
	if car == null:
		return
	car.contact_monitor = true
	car.max_contacts_reported = 8
	car.body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node) -> void:
	if state != State.RUNNING or body == null:
		return
	if body is TrafficCar:
		collisions += 1
		_finish(false, "차량과 충돌했습니다")
		return
	if _is_ground(body):
		return
	collisions += 1
	_finish(false, "벽과 충돌했습니다")


## Ground bodies report contact when the chassis bottoms out on a bump; those
## must not count as a crash. Everything else the body hits is a wall or traffic.
func _is_ground(body: Node) -> bool:
	var n: String = String(body.name).to_lower()
	return (
		n.contains("road") or n.contains("skirt") or n.contains("floor")
		or n.contains("ground") or n.contains("box")
	)


func _spawn_traffic() -> void:
	if course == null or path == null:
		return
	if course.kind != Course.Kind.OVERTAKE and course.kind != Course.Kind.DEFENSIVE:
		return
	for i in course.traffic_count():
		var traffic_car := TrafficCar.new()
		traffic_car.path = path
		traffic_car.length = length
		traffic_car.start_offset = start_offset
		traffic_car.dir = dir
		traffic_car.ahead = course.traffic_start_ahead_m[i]
		traffic_car.speed = course.traffic_speed_kmh / 3.6
		traffic_car.lane_offset = course.traffic_lane_offset
		# Child of the runner (not the world): adding to our own node during
		# _ready is allowed, while the world is still setting up its children.
		add_child(traffic_car)
		traffic.append(traffic_car)


## Builds a visible arch at each gate so the learner can see where to aim. The
## gates are still graded by distance along the centreline, not by touching the
## arch, so the visuals can never make a run unfair.
func _build_gates() -> void:
	if course == null or course.kind != Course.Kind.SKILL or path == null:
		return
	if course.gate_count() == 0:
		return
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.72, 0.12)
	material.emission_enabled = true
	material.emission = Color(1.0, 0.6, 0.1)
	material.emission_energy_multiplier = 0.6
	for i in course.gate_count():
		var offset: float = fposmod(start_offset + dir * course.gate_distances_m[i], length)
		var point: Vector3 = path.to_global(path.curve.sample_baked(offset))
		var tangent: Vector3 = _tangent(offset) * dir
		var right: Vector3 = tangent.cross(Vector3.UP).normalized()
		var basis := Basis(right, Vector3.UP, -tangent)
		_add_gate_bar(point + right * 5.5 + Vector3.UP * 1.75, Vector3(0.16, 3.5, 0.16), basis, material)
		_add_gate_bar(point - right * 5.5 + Vector3.UP * 1.75, Vector3(0.16, 3.5, 0.16), basis, material)
		_add_gate_bar(point + Vector3.UP * 3.5, Vector3(11.2, 0.16, 0.16), basis, material)


func _add_gate_bar(pos: Vector3, size: Vector3, basis: Basis, material: Material) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = material
	add_child(mesh)
	mesh.global_transform = Transform3D(basis, pos)


# --- Result -----------------------------------------------------------------

func _finish(passed: bool, reason: String) -> void:
	if state != State.RUNNING:
		return
	state = State.PASSED if passed else State.FAILED
	message = reason
	stars = _compute_stars() if passed else 0
	finished.emit(passed, reason)


func _compute_stars() -> int:
	if course == null:
		return 1
	if course.kind == Course.Kind.DEFENSIVE:
		if out_band_s < 1.5:
			return 3
		if out_band_s < 3.0:
			return 2
		return 1
	var s := 1
	if course.star2_time > 0.0 and elapsed <= course.star2_time:
		s = 2
	if course.star3_time > 0.0 and elapsed <= course.star3_time:
		s = 3
	if off_track_hits > 0:
		s = maxi(1, s - 1)
	return s


func is_running() -> bool:
	return state == State.RUNNING


func is_finished() -> bool:
	return state == State.PASSED or state == State.FAILED


## One line of live progress for the HUD.
func progress_text() -> String:
	if course == null:
		return ""
	match course.kind:
		Course.Kind.SKILL:
			return "게이트 %d/%d   ·   %.1f초" % [gates_passed, course.gate_count(), elapsed]
		Course.Kind.OVERTAKE:
			return "추월 %d/%d   ·   %.1f초" % [overtaken, traffic.size(), elapsed]
		Course.Kind.DEFENSIVE:
			return "안전거리 %.1f/%.0f초   ·   간격 %.0fm" % [
				in_band_s, course.follow_seconds, gap_m
			]
	return ""


## Multi-line summary for the reward panel.
func result_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	lines.append("시간        %.1f초" % elapsed)
	match course.kind:
		Course.Kind.SKILL:
			lines.append("게이트      %d/%d" % [gates_passed, course.gate_count()])
			lines.append("코스 이탈   %d회" % off_track_hits)
			if understeer_s > 0.5:
				lines.append("언더스티어  %.1f초" % understeer_s)
			if oversteer_s > 0.5:
				lines.append("오버스티어  %.1f초" % oversteer_s)
		Course.Kind.OVERTAKE:
			lines.append("추월        %d/%d" % [overtaken, traffic.size()])
			lines.append("충돌        %d회" % collisions)
			lines.append("코스 이탈   %d회" % off_track_hits)
		Course.Kind.DEFENSIVE:
			lines.append("유지 시간   %.1f/%.0f초" % [in_band_s, course.follow_seconds])
			lines.append("이탈 시간   %.1f초" % out_band_s)
			lines.append("충돌        %d회" % collisions)
	return lines


## Signed shortest difference between two offsets, in [-length/2, length/2].
static func wrap_pm(x: float, length: float) -> float:
	if length <= 0.0:
		return x
	return x - length * roundf(x / length)