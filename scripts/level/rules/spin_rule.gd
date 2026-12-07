class_name SpinRule
extends LevelRule
## Fail when the car spins (large yaw rate with a large body slip angle).


func check(runner: LevelRunner, _delta: float) -> String:
	return "차가 돌았습니다 (스핀)" if runner.car.telemetry.spun_out else ""
