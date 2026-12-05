class_name SpawnTrafficEvent
extends LevelEvent
## Puts a traffic car on a route. By default it fires at stage start; with
## `relative_to_car` its position is measured from the player's car, so it
## appears the same distance ahead wherever the stage begins.

@export var traffic_name: StringName = &"lead"
## Route to drive on; empty = the level route.
@export var route: StringName = &""
@export var start_s: float = 50.0
@export var relative_to_car: bool = false
@export var lateral: float = 1.75
@export var speed_kmh: float = 40.0
## Start already at speed_kmh instead of accelerating from rest.
@export var start_moving: bool = true
@export var acceleration: float = 2.0
@export var color: Color = Color(0.72, 0.18, 0.16)


func fire(runner: LevelRunner) -> void:
	var traffic_car := TrafficCar.new()
	traffic_car.path = runner.find_route(route) if route != &"" else runner.route.path
	traffic_car.s = start_s + (runner.car_s() if relative_to_car else 0.0)
	traffic_car.lateral = lateral
	traffic_car.acceleration = acceleration
	traffic_car.color = color
	traffic_car.drive_at(speed_kmh)
	if start_moving:
		traffic_car.speed = speed_kmh / 3.6
	runner.add_traffic(traffic_name, traffic_car)
