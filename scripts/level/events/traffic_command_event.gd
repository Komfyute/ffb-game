class_name TrafficCommandEvent
extends LevelEvent
## Changes what a traffic car does: a new speed (a sudden stop is speed 0 with a
## high rate) and optionally a lane change.

@export var traffic_name: StringName = &"lead"
## New target speed (km/h); negative keeps the current one.
@export var speed_kmh: float = 0.0
## Acceleration or deceleration to reach it (m/s^2); 8-9 is an emergency stop.
@export var rate: float = 8.0
## Change lane to `to_lateral` (m right of centre) over lane_change_seconds.
@export var change_lane: bool = false
@export var to_lateral: float = 1.75
@export var lane_change_seconds: float = 2.0
## Optional warning shown when the command fires.
@export var message: String = ""


func fire(runner: LevelRunner) -> void:
	var traffic_car: TrafficCar = runner.get_traffic(traffic_name)
	if traffic_car == null:
		push_warning("TrafficCommandEvent: no traffic car '%s'" % traffic_name)
		return
	if speed_kmh >= 0.0:
		traffic_car.drive_at(speed_kmh, rate)
	if change_lane:
		traffic_car.change_lane(to_lateral, lane_change_seconds)
	if not message.is_empty():
		runner.say(message, "danger", 2.5)
