class_name TrafficProp
extends LevelProp
## A traffic car placed on the level route before the drive starts, so it is
## already there during the briefing. It starts moving when the attempt begins.
## Levels give it orders with TrafficCommandEvent.

@export var traffic_name: StringName = &"lead"
@export var start_s: float = 50.0
@export var lateral: float = RoadSpec.LANE_CENTRE
@export var speed_kmh: float = 40.0
@export var color: Color = Color(0.72, 0.18, 0.16)


func build(runner: LevelRunner, _parent: Node3D) -> void:
	var traffic_car := TrafficCar.new()
	traffic_car.path = runner.route.path
	traffic_car.s = start_s
	traffic_car.lateral = lateral
	traffic_car.color = color
	traffic_car.drive_at(speed_kmh)
	traffic_car.speed = speed_kmh / 3.6 # already rolling when the attempt begins
	runner.add_traffic(traffic_name, traffic_car)
