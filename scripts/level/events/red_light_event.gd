class_name RedLightEvent
extends LevelEvent
## A driver running a red light on a crossing route. The car is placed, and
## keeps adjusting its speed, to reach the crossing at the same moment as the
## player, and it does not yield. Only a player who brakes hard (or stops)
## lets it through first.

@export var traffic_name: StringName = &"runner"
## Route the car drives on.
@export var route: StringName = &""
## Level-route distance where `route` crosses it.
@export var meet_s: float = 0.0
@export var speed_kmh: float = 50.0
@export var color: Color = Color(0.72, 0.18, 0.16)


func fire(runner: LevelRunner) -> void:
	var traffic_car := TrafficCar.new()
	traffic_car.path = runner.find_route(route)
	var chaser := Chaser.new()
	chaser.runner = runner
	chaser.traffic_car = traffic_car
	chaser.meet_s = meet_s
	chaser.cruise_kmh = speed_kmh
	var meet: Vector3 = runner.route_frame(meet_s, runner.car_lateral()).origin
	chaser.own_meet_s = traffic_car.path.curve.get_closest_offset(traffic_car.path.to_local(meet))
	traffic_car.s = maxf(chaser.own_meet_s + Chaser.LEAD_M - speed_kmh / 3.6 * chaser.eta(), 0.0)
	traffic_car.lateral = RoadSpec.LANE_CENTRE
	traffic_car.yields = false
	traffic_car.color = color
	traffic_car.drive_at(speed_kmh)
	traffic_car.speed = speed_kmh / 3.6
	runner.add_traffic(traffic_name, traffic_car)
	traffic_car.add_child(chaser)


## Paces a car to arrive at the crossing together with the player. Its speed
## stays within a band around its cruise speed, so a player who slows right
## down sees it cross ahead; past the crossing it drives on at cruise speed.
class Chaser extends Node:
	const SLOWEST := 0.6
	const FASTEST := 1.5
	## Speed changes (m/s^2) it uses to stay on time.
	const RATE := 5.0
	## Aims to be this far (m) past the crossing point when the player gets
	## there: across the player's nose, so speeding up does not slip past.
	const LEAD_M := 3.0

	var runner: LevelRunner
	var traffic_car: TrafficCar
	var meet_s: float
	var own_meet_s: float
	var cruise_kmh: float

	var _last_speed: float = -1.0
	var _accel: float = 0.0

	## Seconds until the player reaches the crossing, keeping its acceleration.
	func eta() -> float:
		var distance: float = meet_s - runner.car_s()
		var speed: float = maxf(runner.car.linear_velocity.length(), 0.5)
		if _accel > 0.1:
			return (sqrt(speed * speed + 2.0 * _accel * distance) - speed) / _accel
		return distance / speed

	func _physics_process(delta: float) -> void:
		var speed: float = runner.car.linear_velocity.length()
		if _last_speed >= 0.0:
			_accel = lerpf(_accel, (speed - _last_speed) / delta, 0.1)
		_last_speed = speed
		var own_left: float = own_meet_s + LEAD_M - traffic_car.s
		if own_left <= LEAD_M or runner.car_s() >= meet_s:
			traffic_car.drive_at(cruise_kmh)
			queue_free()
			return
		var kmh: float = own_left / eta() * 3.6
		traffic_car.drive_at(clampf(kmh, cruise_kmh * SLOWEST, cruise_kmh * FASTEST), RATE)
