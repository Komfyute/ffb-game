class_name TrafficCar
extends Node3D
## An AI car: the same physics Car as the player's (tyres, suspension, engine,
## automatic gearbox, ABS), driven along a route by a RouteAutopilot. It steers
## toward its lane ahead, slows for corners, keeps a safe distance to anything
## in its lane (the player included) and brakes for it.
##
## Levels give it orders: a speed to drive at (and how hard to get there), a
## lane change, a stop. The order sets the speed the AI driver aims for; the
## car gets there through its pedals, so a sudden stop takes real braking
## distance. `s` is its distance along the route (the same measure the level
## uses), so gaps and overtakes compare directly with the player's position.
## It holds its brakes until `active` is set, so it waits through the briefing.
##
## The node itself follows the car (it is moved to the car's transform every
## tick); the Car body is a top-level child, so the physics owns its motion.

const HALF_LENGTH := 2.2
const HALF_WIDTH := 0.92
## Deceleration (m/s^2) when easing off for `pace`: a lift, not a brake.
const PACE_LIFT_DECEL := 1.0
## Still used by props that only need the shape of a car.
const BODY_MESH := preload("res://assets/vehicles/sedan/body.glb")
const DEFAULT_PRESET := "res://resources/vehicles/sedan.tres"
## Spawn height above the route (m): the car settles onto its springs.
const SPAWN_LIFT := 0.12
## Engine and tyre sound level relative to the player's car, and the distance
## (m) from the camera within which a car makes sound at all: the engine sound
## costs more CPU than the car's physics, and a far car is not heard anyway.
const AUDIO_VOLUME := 0.45
const AUDIO_RANGE := 60.0
## Beyond this distance (m) from the camera the tyres are integrated with half
## the substeps (120 Hz instead of 240 Hz): within 2 % on braking and cornering,
## and nobody is close enough to see the difference.
const DETAIL_RANGE := 150.0
## What counts as "in my lane" when looking ahead (m either side of the nose
## line), and how far ahead the driver looks (m).
const LANE_HALF_WIDTH := 2.0
## Extra width (m) for the car being followed before it counts as gone.
const FOLLOW_STICKY_M := 1.2
const LOOK_AHEAD := 80.0
## Distance (m) the driver stops short of what it follows, bumper to bumper.
const STANDSTILL_GAP := 3.0
## Firm braking (m/s^2) the driver assumes the car ahead can do, and how hard
## it is willing to brake itself.
const ASSUMED_LEAD_DECEL := 6.0

var path: Path3D
## Car to build; null = the default sedan.
var preset: VehiclePreset
## Distance along the route (m). Set before adding to the tree to place the car.
var s: float:
	get:
		return pilot.tracker.s if pilot != null and pilot.tracker != null else _start_s
	set(value):
		_start_s = value
## Offset right of the route centreline (m).
var lateral: float = 1.75
## Forward speed (m/s). Setting it before the car is in the tree makes it start
## rolling at that speed when it becomes active.
var speed: float:
	get:
		return car.get_forward_speed() if car != null else _start_speed
	set(value):
		_start_speed = maxf(value, 0.0)
		_command = _start_speed
## Speed the level ordered (m/s), with the rates used to get there (m/s^2).
var target_speed: float = 0.0
var acceleration: float = 2.0
var deceleration: float = 4.0
var color: Color = Color(0.72, 0.18, 0.16)
var active: bool = false:
	set = set_active
## Scales the target speed (0..1). A level lowers it to let the player catch
## up — the car waits like a lead driver watching the mirror — without
## touching the speed orders given by events.
var pace: float = 1.0
## Brake lights are on while the brake pedal is pressed.
var braking: bool = false
## Other cars this one watches in its lane (the player's car and the other
## traffic); filled from the "vehicles" group when empty.
var watch_vehicles: bool = true

var car: Car
var pilot: RouteAutopilot

var _start_s: float = 0.0
var _start_speed: float = 0.0
## Speed the AI driver aims for right now (m/s): the order, ramped at the
## ordered rate, times pace.
var _command: float = 0.0
var _lane_from: float = 0.0
var _lane_to: float = 0.0
var _lane_time: float = 0.0
var _lane_duration: float = 0.0
var _brake_material: StandardMaterial3D
var _length: float = 0.0
var _closed: bool = false
var _audio: Node
var _followed: Car
var _audio_check: float = 0.0
var _full_substeps: int = 4


func _ready() -> void:
	if path != null and path.curve != null:
		_length = path.curve.get_baked_length()
		_closed = path.curve.closed
	_build()
	# Each tick: orders, then the driver's pedals, then the car's physics.
	process_physics_priority = -2
	pilot.process_physics_priority = -1
	_apply_active()


func _physics_process(delta: float) -> void:
	if car == null:
		return
	if active and path != null:
		_update_orders(delta)
	braking = car.brake_position > 0.05 or not active
	if _brake_material != null:
		_brake_material.emission_energy_multiplier = 3.0 if braking else 0.0
	global_transform = car.global_transform
	set_meta(&"velocity", car.linear_velocity)
	_audio_check -= delta
	if _audio_check <= 0.0:
		_audio_check = 0.5
		_update_audio()


## Sound and full simulation detail only near the camera. A disabled node
## pauses its audio players with it.
func _update_audio() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var distance: float = camera.global_position.distance_to(car.global_position) if camera != null else INF
	car.substeps = _full_substeps if distance < DETAIL_RANGE else maxi(_full_substeps / 2, 1)
	if _audio != null:
		_audio.process_mode = Node.PROCESS_MODE_INHERIT if distance < AUDIO_RANGE else Node.PROCESS_MODE_DISABLED


## Sets the speed to aim for (km/h) and how hard to get there.
func drive_at(kmh: float, rate: float = -1.0) -> void:
	target_speed = maxf(kmh / 3.6, 0.0)
	if rate > 0.0:
		if target_speed < _command:
			deceleration = rate
		else:
			acceleration = rate


## Moves to another lateral offset over `seconds`.
func change_lane(to_lateral: float, seconds: float) -> void:
	_lane_from = lateral
	_lane_to = to_lateral
	_lane_time = 0.0
	_lane_duration = maxf(seconds, 0.01)


func set_active(value: bool) -> void:
	var starting: bool = value and not active
	active = value
	if is_inside_tree():
		_apply_active(starting)


## Puts the car back on the route at `at_s` (standing, brakes released when
## active). Used to recycle free-drive traffic.
func respawn(at_s: float) -> void:
	if car == null:
		return
	_start_s = at_s
	car.global_transform = _spawn_transform()
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	for wheel in car.get_wheels():
		wheel.angular_speed = 0.0
	_command = 0.0
	pilot.tracker.begin(car.global_position, at_s)


func _update_orders(delta: float) -> void:
	var goal: float = target_speed * clampf(pace, 0.0, 1.0)
	if _command < goal:
		_command = minf(_command + acceleration * delta, goal)
	elif _command > goal:
		# Slowing only because of `pace` is a lift off the throttle; slowing
		# for an order uses the ordered rate.
		var rate: float = deceleration if _command > target_speed else PACE_LIFT_DECEL
		_command = maxf(_command - rate * delta, goal)
	pilot.target_kmh = _command * 3.6
	if _lane_duration > 0.0 and _lane_time < _lane_duration:
		_lane_time = minf(_lane_time + delta, _lane_duration)
		lateral = lerpf(_lane_from, _lane_to, smoothstep(0.0, 1.0, _lane_time / _lane_duration))
	pilot.lateral = lateral


func _apply_active(starting: bool = false) -> void:
	if car == null:
		return
	car.controls_enabled = active
	if starting and _start_speed > 0.1 and car.linear_velocity.length() < 0.5:
		# Already moving when the drive starts: roll at the ordered speed.
		car.linear_velocity = -car.global_basis.z * _start_speed
		for wheel in car.get_wheels():
			wheel.angular_speed = _start_speed / maxf(wheel.radius, 0.1)


func _build() -> void:
	var source: VehiclePreset = preset if preset != null else load(DEFAULT_PRESET)
	car = source.instantiate_car()
	car.name = "Body"
	car.top_level = true
	car.set_meta(&"kind", "traffic")
	car.set_meta(&"traffic_car", self)
	var camera: Node = car.get_node_or_null("Camera3D")
	if camera != null:
		car.remove_child(camera)
		camera.free()
	for audio in car.find_children("*", "", true, false):
		if &"volume" in audio:
			audio.set(&"volume", float(audio.get(&"volume")) * AUDIO_VOLUME)
	_full_substeps = car.substeps
	_audio = car.get_node_or_null("EngineAudio")
	if _audio != null:
		_audio.process_mode = Node.PROCESS_MODE_DISABLED
	_paint(car.get_node_or_null("Body") as MeshInstance3D)
	car.transform = _spawn_transform()
	add_child(car)
	global_transform = car.global_transform

	pilot = RouteAutopilot.new()
	pilot.name = "Driver"
	pilot.car = car
	pilot.path = path
	pilot.lateral = lateral
	pilot.target_kmh = _command * 3.6
	pilot.hazard_distance = _lane_hazard
	if not _closed and _length > 0.0:
		pilot.stop_at_s = _length - 1.0
	add_child(pilot)
	pilot.tracker.begin(car.global_position, _start_s)


func _spawn_transform() -> Transform3D:
	var frame: Transform3D = RouteTracker.frame_at(path, _start_s, lateral)
	frame.origin.y += SPAWN_LIFT
	return frame


## Paint on the car_paint surface; the red lamp glass becomes the brake light.
func _paint(body: MeshInstance3D) -> void:
	if body == null or body.mesh == null:
		return
	for i in body.mesh.get_surface_count():
		var source := body.mesh.surface_get_material(i) as StandardMaterial3D
		if source == null:
			continue
		match source.resource_name:
			"car_paint":
				var paint := source.duplicate() as StandardMaterial3D
				paint.albedo_color = color
				body.set_surface_override_material(i, paint)
			"red_glass":
				_brake_material = source.duplicate() as StandardMaterial3D
				_brake_material.emission_enabled = true
				_brake_material.emission = Color(1.0, 0.06, 0.03)
				_brake_material.emission_energy_multiplier = 0.0
				body.set_surface_override_material(i, _brake_material)


## The driver's view of its lane: the distance (m) at which it must be stopped
## to stay safe behind whatever is ahead in its lane, INF if the lane is clear.
## The car ahead could brake too, so its own stopping distance counts as room.
## The RouteAutopilot turns this into a speed it can still stop from.
func _lane_hazard() -> float:
	if not watch_vehicles:
		return INF
	var inverse: Transform3D = car.global_transform.affine_inverse()
	var nearest: float = INF
	var followed: Car = null
	for node in get_tree().get_nodes_in_group(Car.VEHICLE_GROUP):
		var other := node as Car
		if other == null or other == car:
			continue
		var local: Vector3 = inverse * other.global_position
		var ahead: float = -local.z - 2.0 * HALF_LENGTH
		if ahead < -HALF_LENGTH or ahead > LOOK_AHEAD:
			continue
		# Its lane position a second from now: a car cutting in counts early.
		# The car already followed keeps counting until it is well clear, so
		# one drifting across the lane line does not switch on and off.
		var later: Vector3 = inverse * (other.global_position + other.linear_velocity)
		var half: float = LANE_HALF_WIDTH + (FOLLOW_STICKY_M if other == _followed else 0.0)
		if absf(local.x) > half and absf(later.x) > half:
			continue
		var along: float = maxf(other.linear_velocity.dot(-car.global_basis.z), 0.0)
		var room: float = ahead - STANDSTILL_GAP + along * along / (2.0 * ASSUMED_LEAD_DECEL)
		# RouteAutopilot keeps 4 m in hand; give it the stopping point.
		var gap: float = maxf(room, 0.0) + 4.0
		if gap < nearest:
			nearest = gap
			followed = other
	_followed = followed
	return nearest
