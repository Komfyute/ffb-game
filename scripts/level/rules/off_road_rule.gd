class_name OffRoadRule
extends LevelRule
## Stay on the road. Off the road means two or more tyres on a non-road surface
## (grass, gravel, deep snow) — or, when `corridor_half_width` is set, the car
## centre more than that far from the route centreline (for courses marked out
## on a wide paved area). Each trip off costs points; with `max_excursions` set
## (0 or more), one trip more than that fails the attempt.

## Trips off the road allowed before failing; negative = never fail.
@export var max_excursions: int = -1
## Lateral limit from the route centre (m); 0 = surfaces only.
@export var corridor_half_width: float = 0.0
@export var corridor_center: float = 0.0

var excursions: int = 0
var _was_out: bool = false


func start(_runner: LevelRunner) -> void:
	excursions = 0
	_was_out = false


func check(runner: LevelRunner, _delta: float) -> String:
	var out: bool = runner.metrics.off_road
	if corridor_half_width > 0.0:
		out = out or absf(runner.car_lateral() - corridor_center) > corridor_half_width
	if out and not _was_out:
		excursions += 1
		if max_excursions >= 0 and excursions > max_excursions:
			return "도로를 벗어났습니다"
		runner.say("도로를 벗어났습니다", "warning", 2.0)
	_was_out = out
	return ""


func penalty_points() -> float:
	# The metrics already charge for surface excursions; charge corridor ones here.
	return excursions * 5.0 if corridor_half_width > 0.0 else 0.0
