class_name TrafficCommandEvent
extends LevelEvent
## Gives a traffic car a new speed (a sudden stop is speed 0 with a high rate).

@export var traffic_name: StringName = &"lead"
## New target speed (km/h).
@export var speed_kmh: float = 0.0
## Acceleration or deceleration to reach it (m/s^2); 8-9 is an emergency stop.
@export var rate: float = 8.0
## Optional warning shown when the command fires.
@export var message: String = ""


func fire(runner: LevelRunner) -> void:
	var traffic_car: TrafficCar = runner.get_traffic(traffic_name)
	if traffic_car == null:
		push_warning("TrafficCommandEvent: no traffic car '%s'" % traffic_name)
		return
	traffic_car.drive_at(speed_kmh, rate)
	if not message.is_empty():
		runner.say(message, "danger", 2.5)
