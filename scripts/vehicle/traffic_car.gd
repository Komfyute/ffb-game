class_name TrafficCar
extends Node3D
## An AI car: the same physics Car as the player's (tyres, suspension, engine,
## automatic gearbox, ABS), driven along a route by a RouteAutopilot. It makes
## no sound and computes nothing only its own driver would read. It steers
## toward its lane ahead, slows for corners, keeps a safe distance to anything
## in its lane (the player included) and brakes for it.
##
## Levels give it orders: a speed to drive at (and how hard to get there), a
## stop. The order sets the speed the AI driver aims for; the
## car gets there through its pedals, so a sudden stop takes real braking
## distance. `s` is its distance along the route (the same measure the level
## uses), so gaps and overtakes compare directly with the player's position.
## It holds its brakes until `active` is set, so it waits through the briefing.
##
## The node itself follows the car (it is moved to the car's transform every
## tick); the Car body is a top-level child, so the physics owns its motion.

## Deceleration (m/s^2) when easing off for `pace`: a lift, not a brake.
const PACE_LIFT_DECEL := 1.0
## For props that only need the shape of a car.
const BODY_MESH := preload("res://assets/vehicles/sedan/body.glb")
## Beyond this distance (m) from the camera the tyres are integrated with half
## the substeps (120 Hz instead of 240 Hz): within 2 % on braking and cornering,
## and nobody is close enough to see the difference. The wheel meshes stop
## turning there too.
const DETAIL_RANGE := 150.0
## Seconds between checks of that distance.
const DETAIL_CHECK_SECONDS := 0.5
## What counts as "in my lane" when looking ahead (m either side of the nose
## line), and how far ahead the driver looks (m).
const LANE_HALF_WIDTH := 2.0
const LOOK_AHEAD := 80.0
## Extra width (m) for the car being followed before it counts as gone.
const FOLLOW_STICKY_M := 1.2
## Distance (m) the driver stops short of what it follows, bumper to bumper.
const STANDSTILL_GAP := 3.0
## Firm braking (m/s^2) the driver assumes the car ahead can do.
const ASSUMED_LEAD_DECEL := 6.0

var path: Path3D
## Distance along the route (m). Set before adding to the tree to place the car.
var s: float:
	get:
		return pilot.tracker.s if pilot != null and pilot.tracker != null else _start_s
	set(value):
		_start_s = value
## Offset right of the route centreline (m).
var lateral: float = RoadSpec.LANE_CENTRE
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
## Keeps a safe distance to what is ahead in its lane. Off for a reckless
## driver (the red-light runner).
var yields: bool = true
## Brake lights are on while the brake pedal is pressed.
var braking: bool = false

var car: Car
var pilot: RouteAutopilot

var _start_s: float = 0.0
var _start_speed: float = 0.0
## Speed the AI driver aims for right now (m/s): the order, ramped at the
## ordered rate, times pace.
var _command: float = 0.0
var _brake_material: StandardMaterial3D
var _followed: Car
var _detail_check: float = 0.0
var _full_substeps: int = 4


func _ready() -> void:
	_build()
	# Each tick: orders, then the driver's pedals, then the car's physics.
	process_physics_priority = -2
	pilot.process_physics_priority = -1
	_apply_active()


func _physics_process(delta: float) -> void:
	if active:
		_update_orders(delta)
	var was_braking: bool = braking
	braking = car.brake_position > 0.05 or not active
	# Only touch the material when the lights change (each set re-uploads it).
	if braking != was_braking:
		_brake_material.emission_energy_multiplier = 3.0 if braking else 0.0
	global_transform = car.global_transform
	_detail_check -= delta
	if _detail_check <= 0.0:
		_detail_check = DETAIL_CHECK_SECONDS
		_update_detail()


## Full simulation detail only near the camera.
func _update_detail() -> void:
	var camera: Camera3D = get_viewport().get_camera_3d()
	var distance: float = camera.global_position.distance_to(car.global_position) if camera != null else INF
	var near: bool = distance < DETAIL_RANGE
	car.substeps = _full_substeps if near else maxi(_full_substeps / 2, 1)
	for wheel in car.get_wheels():
		wheel.set_process(near)


## Sets the speed to aim for (km/h) and how hard to get there.
func drive_at(kmh: float, rate: float = -1.0) -> void:
	target_speed = maxf(kmh / 3.6, 0.0)
	if rate > 0.0:
		if target_speed < _command:
			deceleration = rate
		else:
			acceleration = rate


func set_active(value: bool) -> void:
	var starting: bool = value and not active
	active = value
	if is_inside_tree():
		_apply_active(starting)


## Puts the car back on the route at `at_s` (standing, brakes released when
## active). Used to recycle free-drive traffic.
func respawn(at_s: float) -> void:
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
	pilot.lateral = lateral


func _apply_active(starting: bool = false) -> void:
	car.controls_enabled = active
	if starting and _start_speed > 0.1 and car.linear_velocity.length() < 0.5:
		# Already moving when the drive starts: roll at the ordered speed.
		car.linear_velocity = -car.global_basis.z * _start_speed
		for wheel in car.get_wheels():
			wheel.angular_speed = _start_speed / wheel.radius


func _build() -> void:
	car = (load(DrivingSession.DEFAULT_PRESET) as VehiclePreset).instantiate_car()
	car.name = "Body"
	car.top_level = true
	car.set_meta(LevelRunner.KIND_META, "traffic")
	car.ai_driven = true
	# No driver's view and no sound: taken out before the car enters the tree,
	# so the audio nodes never load a recording or create a player.
	car.get_node("Camera3D").free()
	car.get_node("EngineAudio").free()
	_full_substeps = car.substeps
	_paint(car.get_node("Body") as MeshInstance3D)
	car.transform = _spawn_transform()
	add_child(car)
	global_transform = car.global_transform

	pilot = RouteAutopilot.new()
	pilot.name = "Driver"
	pilot.car = car
	pilot.path = path
	pilot.lateral = lateral
	pilot.target_kmh = _command * 3.6
	if yields:
		pilot.hazard_distance = _lane_hazard
	add_child(pilot)
	if not pilot.tracker.closed and pilot.tracker.length > 0.0:
		pilot.stop_at_s = pilot.tracker.length - 1.0
	pilot.tracker.begin(car.global_position, _start_s)


func _spawn_transform() -> Transform3D:
	var frame: Transform3D = RouteTracker.frame_at(path, _start_s, lateral)
	frame.origin.y += DrivingSession.SPAWN_LIFT
	return frame


## Paint on the car_paint surface; the red lamp glass becomes the brake light.
func _paint(body: MeshInstance3D) -> void:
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
	var inverse: Transform3D = car.global_transform.affine_inverse()
	var nearest: float = INF
	var followed: Car = null
	for other in Car.all:
		if other == car:
			continue
		var local: Vector3 = inverse * other.global_position
		var ahead: float = -local.z - RoadSpec.CAR_LENGTH
		if ahead < -RoadSpec.CAR_HALF_LENGTH or ahead > LOOK_AHEAD:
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
		# RouteAutopilot keeps HAZARD_MARGIN in hand; give it the stopping point.
		var gap: float = maxf(room, 0.0) + RouteAutopilot.HAZARD_MARGIN
		if gap < nearest:
			nearest = gap
			followed = other
	_followed = followed
	return nearest
