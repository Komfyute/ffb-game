class_name TrafficCar
extends AnimatableBody3D
## A scripted car that drives along a route in a lane. It is kinematic
## (AnimatableBody3D): solid to the player's car, but it needs no tyres or engine.
## Levels tell it what to do: drive at a speed, brake hard, change lanes, stop.
##
## `s` is its distance along the route (the same measure the level uses), so
## gaps and overtakes compare directly with the player's position. It does not
## move until `active` is set, so it waits through the briefing.

const HALF_LENGTH := 2.2
const HALF_WIDTH := 0.92
## Deceleration (m/s^2) when easing off for `pace`: a lift, not a brake.
const PACE_LIFT_DECEL := 1.0
const BODY_MESH := preload("res://assets/vehicles/sedan/body.glb")

var path: Path3D
## Distance along the route (m).
var s: float = 0.0
## Offset right of the route centreline (m).
var lateral: float = 1.75
## Current and target speed (m/s), with the rates used to get there (m/s^2).
var speed: float = 0.0
var target_speed: float = 0.0
var acceleration: float = 2.0
var deceleration: float = 4.0
var color: Color = Color(0.72, 0.18, 0.16)
var active: bool = false
## Scales the target speed (0..1). A level lowers it to let the player catch
## up — the car waits like a lead driver watching the mirror — without
## touching the speed orders given by events.
var pace: float = 1.0
## Brake lights are on while slowing down.
var braking: bool = false

var _lane_from: float = 0.0
var _lane_to: float = 0.0
var _lane_time: float = 0.0
var _lane_duration: float = 0.0
var _built: bool = false
var _brake_material: StandardMaterial3D
var _length: float = 0.0
var _closed: bool = false


func _ready() -> void:
	if not _built:
		_build()
	sync_to_physics = false
	if path != null and path.curve != null:
		_length = path.curve.get_baked_length()
		_closed = path.curve.closed
	_place()


func _physics_process(delta: float) -> void:
	if not active or path == null:
		set_meta(&"velocity", Vector3.ZERO)
		return
	var previous: Vector3 = global_position
	var goal: float = target_speed * clampf(pace, 0.0, 1.0)
	if speed < goal:
		speed = minf(speed + acceleration * delta, goal)
		braking = false
	elif speed > goal:
		# Slowing only because of `pace` is a gentle lift off the throttle, not a
		# brake; slowing for an order uses the ordered rate and the brake lights.
		var ordered: bool = speed > target_speed
		var rate: float = deceleration if ordered else PACE_LIFT_DECEL
		speed = maxf(speed - rate * delta, goal)
		braking = ordered
	else:
		braking = goal <= 0.01
	s += speed * delta
	if not _closed and s >= _length - HALF_LENGTH:
		s = _length - HALF_LENGTH
		speed = 0.0
		target_speed = 0.0
	if _lane_duration > 0.0 and _lane_time < _lane_duration:
		_lane_time = minf(_lane_time + delta, _lane_duration)
		lateral = lerpf(_lane_from, _lane_to, smoothstep(0.0, 1.0, _lane_time / _lane_duration))
	_place()
	set_meta(&"velocity", (global_position - previous) / delta)
	if _brake_material != null:
		_brake_material.emission_energy_multiplier = 4.0 if braking else 0.4


## Sets the speed to aim for (km/h) and how hard to get there.
func drive_at(kmh: float, rate: float = -1.0) -> void:
	target_speed = maxf(kmh / 3.6, 0.0)
	if rate > 0.0:
		if target_speed < speed:
			deceleration = rate
		else:
			acceleration = rate


## Moves to another lateral offset over `seconds`.
func change_lane(to_lateral: float, seconds: float) -> void:
	_lane_from = lateral
	_lane_to = to_lateral
	_lane_time = 0.0
	_lane_duration = maxf(seconds, 0.01)


func _build() -> void:
	_built = true
	collision_layer = 1
	collision_mask = 0
	set_meta(&"kind", "traffic")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(HALF_WIDTH * 2.0, 1.3, HALF_LENGTH * 2.0)
	shape.shape = box
	shape.position.y = 0.75
	add_child(shape)

	var body := MeshInstance3D.new()
	body.mesh = BODY_MESH
	body.rotation.y = PI
	var paint := StandardMaterial3D.new()
	paint.albedo_color = color
	paint.metallic = 0.4
	paint.roughness = 0.35
	body.material_override = paint
	add_child(body)

	_brake_material = StandardMaterial3D.new()
	_brake_material.albedo_color = Color(0.5, 0.02, 0.02)
	_brake_material.emission_enabled = true
	_brake_material.emission = Color(1.0, 0.05, 0.02)
	_brake_material.emission_energy_multiplier = 0.4
	for side in [-1.0, 1.0]:
		var lamp := MeshInstance3D.new()
		var lamp_mesh := BoxMesh.new()
		lamp_mesh.size = Vector3(0.32, 0.1, 0.05)
		lamp.mesh = lamp_mesh
		lamp.material_override = _brake_material
		lamp.position = Vector3(side * 0.62, 0.85, HALF_LENGTH + 0.02)
		add_child(lamp)


func _place() -> void:
	if path == null:
		return
	global_transform = RouteTracker.frame_at(path, s, lateral)
