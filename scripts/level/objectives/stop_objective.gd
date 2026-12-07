class_name StopObjective
extends LevelObjective
## Stop the car at a line. The line is marked by a gantry over the road and
## two posts beside it (visible from the driver's seat, unlike paint), and the
## HUD counts down the distance. Any stop from ZONE_LENGTH metres before the
## line onward completes the task, recorded where it was; within PERFECT_M of
## the line costs nothing, further away costs points per metre.

## Route distance of the stop line (where the car's nose should stop).
@export var line_s: float = 150.0
## Accepted stopping zone before the line (m).
const ZONE_LENGTH := 20.0
## Overrun past the line (m) that gets a warning.
const OVERRUN_M := 4.0
## Distance from the line (either side) that still counts as perfect (m).
const PERFECT_M := 2.0
const PENALTY_PER_METRE := 1.0
## Speed below which the car counts as stopped (km/h), held for HOLD_SECONDS.
const STOPPED_KMH := 1.5
const HOLD_SECONDS := 0.5
const ROAD_WIDTH := 7.0

var stopped_at: float = -INF
var _hold: float = 0.0
var _marker: Node3D


func start(runner: LevelRunner) -> void:
	_marker = (load("res://scenes/props/stop_gantry.tscn") as PackedScene).instantiate()
	_marker.set(&"width", ROAD_WIDTH)
	runner.props.add_child(_marker)
	_marker.global_transform = runner.route_frame(line_s)


func update(runner: LevelRunner, delta: float) -> Status:
	var nose: float = runner.car_s() + RoadSpec.CAR_HALF_LENGTH
	if absf(runner.forward_kmh()) <= STOPPED_KMH:
		_hold += delta
		if _hold >= HOLD_SECONDS and nose >= line_s - ZONE_LENGTH:
			stopped_at = nose
			if nose > line_s + OVERRUN_M:
				runner.say("정지선을 %.0f m 지나쳤습니다" % (nose - line_s), "warning", 2.5)
			_marker.queue_free()
			return Status.DONE
	else:
		_hold = 0.0
	return Status.RUNNING


func progress_text(runner: LevelRunner) -> String:
	var to_line: float = line_s - (runner.car_s() + RoadSpec.CAR_HALF_LENGTH)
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
	return maxf(absf(stopped_at - line_s) - PERFECT_M, 0.0) * PENALTY_PER_METRE
