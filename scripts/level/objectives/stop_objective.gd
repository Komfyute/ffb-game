class_name StopObjective
extends LevelObjective
## Stop the car at a line. The line is marked by a gantry over the road and
## two posts beside it (visible from the driver's seat, unlike paint), and the
## HUD counts down the distance. Stopping anywhere from `zone_length` metres
## before the line up to `overrun_m` past it completes the task; within
## `perfect_m` of the line costs nothing, further away costs points per metre.
## Driving on past the zone only fails when `fail_past_s` is set (an obstacle
## or a crossing is there); otherwise the stop is simply recorded where it was.

## Route distance of the stop line (where the car's nose should stop).
@export var line_s: float = 150.0
@export var lateral: float = 0.0
## Accepted stopping zone before the line (m).
@export var zone_length: float = 20.0
## Accepted overrun past the line (m).
@export var overrun_m: float = 4.0
## Distance from the line (either side) that still counts as perfect (m).
@export var perfect_m: float = 2.0
@export var penalty_per_metre: float = 1.0
## Fail when the nose passes this route distance; negative = never.
@export var fail_past_s: float = -1.0
@export var fail_message: String = "멈추지 못했습니다"
## Speed below which the car counts as stopped (km/h), held for hold_seconds.
@export var stopped_kmh: float = 1.5
@export var hold_seconds: float = 0.5
@export var road_width: float = 7.0
@export var show_marker: bool = true

## Car nose ahead of its centre (m).
const NOSE := 2.2

var stopped_at: float = -INF
var _hold: float = 0.0
var _marker: Node3D


func start(runner: LevelRunner) -> void:
	stopped_at = -INF
	_hold = 0.0
	if show_marker:
		_build_marker(runner)


func update(runner: LevelRunner, delta: float) -> Status:
	var nose: float = runner.car_s() + NOSE
	if fail_past_s >= 0.0 and nose > fail_past_s:
		return fail(fail_message)
	if absf(runner.forward_kmh()) <= stopped_kmh:
		_hold += delta
		if _hold >= hold_seconds and nose >= line_s - zone_length:
			stopped_at = nose
			if nose > line_s + overrun_m:
				runner.say("정지선을 %.0f m 지나쳤습니다" % (nose - line_s), "warning", 2.5)
			if is_instance_valid(_marker):
				_marker.queue_free()
			return Status.DONE
	else:
		_hold = 0.0
	return Status.RUNNING


func progress_text(runner: LevelRunner) -> String:
	var to_line: float = line_s - (runner.car_s() + NOSE)
	if to_line >= 0.0:
		return "정지선까지 %.0f m   ·   %.0f km/h" % [to_line, runner.speed_kmh()]
	return "정지선을 %.0f m 지남   ·   %.0f km/h" % [-to_line, runner.speed_kmh()]


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	if stopped_at == -INF:
		return PackedStringArray()
	var off: float = stopped_at - line_s
	return PackedStringArray(["정지 위치     정지선 %s %.1f m" % ["앞" if off < 0.0 else "뒤", absf(off)]])


func penalty_points() -> float:
	if stopped_at == -INF:
		return 0.0
	return maxf(absf(stopped_at - line_s) - perfect_m, 0.0) * penalty_per_metre


func _build_marker(runner: LevelRunner) -> void:
	_marker = (load("res://scenes/props/stop_gantry.tscn") as PackedScene).instantiate()
	_marker.set(&"width", road_width)
	runner.props_root().add_child(_marker)
	_marker.global_transform = runner.route_frame(line_s, lateral)
