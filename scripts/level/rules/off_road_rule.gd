class_name OffRoadRule
extends LevelRule
## Stay on the road: warns when two or more tyres are on a non-road surface
## (grass, gravel, deep snow); DrivingMetrics charges for those trips. With
## `corridor_half_width` set (a course marked out on a wide paved area) the car
## centre must also stay that close to the route centreline, and each time it
## leaves costs points here.

const PENALTY_POINTS := 5.0

## Lateral limit from the route centre (m); 0 = surfaces only.
@export var corridor_half_width: float = 0.0

var _corridor_exits: int = 0
var _was_out: bool = false


func check(runner: LevelRunner, _delta: float) -> String:
	var out_of_corridor: bool = corridor_half_width > 0.0 and absf(runner.car_lateral()) > corridor_half_width
	var out: bool = runner.metrics.off_road or out_of_corridor
	if out and not _was_out:
		runner.say("도로를 벗어났습니다", "warning", 2.0)
		if out_of_corridor:
			_corridor_exits += 1
	_was_out = out
	return ""


func penalty_points() -> float:
	return _corridor_exits * PENALTY_POINTS
