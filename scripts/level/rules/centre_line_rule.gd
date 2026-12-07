class_name CentreLineRule
extends LevelRule
## Keep to your side of a two-way road. The route centreline is the road's
## centre line: the car's left wheels on it is a warning, the car's centre over
## it fails the attempt.

var _on_line: bool = false


func check(runner: LevelRunner, _delta: float) -> String:
	var lateral: float = runner.car_lateral()
	if lateral < 0.0:
		return "중앙선을 넘었습니다"
	var on_line: bool = lateral < RoadSpec.CAR_WIDTH * 0.5
	if on_line and not _on_line:
		runner.say("중앙선 침범 — 차로로 돌아가세요", "danger", 2.0)
	_on_line = on_line
	return ""
