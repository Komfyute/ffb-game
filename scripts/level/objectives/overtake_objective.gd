class_name OvertakeObjective
extends LevelObjective
## Pass the named traffic cars. A car counts as passed once the player is
## CLEAR_M metres ahead of it along the route and back within LANE_TOLERANCE
## of the return lane, so cutting in too early does not count yet.

@export var traffic: Array[StringName] = []
const CLEAR_M := 8.0
## Lateral position of the lane to return to (m, right of centre).
@export var return_lateral: float = RoadSpec.LANE_CENTRE
const LANE_TOLERANCE := 1.6
## Must be done before this route distance; 0 = no limit.
@export var before_s: float = 0.0

var passed: Dictionary[StringName, bool] = {}


func update(runner: LevelRunner, _delta: float) -> Status:
	var car_s: float = runner.car_s()
	var back_in_lane: bool = absf(runner.car_lateral() - return_lateral) <= LANE_TOLERANCE
	for traffic_name in traffic:
		if passed.get(traffic_name, false):
			continue
		var other: TrafficCar = runner.get_traffic(traffic_name)
		if other == null:
			push_error("OvertakeObjective: no traffic car named '%s'" % traffic_name)
			return fail("추월할 차량이 없습니다")
		if car_s - other.s >= CLEAR_M and back_in_lane:
			passed[traffic_name] = true
			runner.say("추월 완료", "info", 1.5)
	if passed.size() >= traffic.size():
		return Status.DONE
	if before_s > 0.0 and car_s > before_s:
		return fail("구간 안에 추월하지 못했습니다")
	return Status.RUNNING


func progress_text(_runner: LevelRunner) -> String:
	return "추월 %d / %d" % [passed.size(), traffic.size()]


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	return PackedStringArray(["추월          %d / %d" % [passed.size(), traffic.size()]])
