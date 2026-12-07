class_name HeadCamera
extends Camera3D
## Driver's-eye camera with head inertia: the view is pushed against the car's
## acceleration (forward on braking, outward in a bend) and springs back.
## A hit is a short acceleration spike, so it shows as a small wobble.

## Settings multiplier (0 = off).
static var strength: float = 1.0

## Head movement in metres per m/s² of acceleration.
const POSITION_AMOUNT := 0.002
## Head tilt in radians per m/s² of acceleration.
const ROTATION_AMOUNT := 0.0015
## 1 = settles without overshoot, lower = more wobble.
const POSITION_DAMPING := 0.5
const ROTATION_DAMPING := 0.4
const STIFFNESS := 400.0 ## spring rate in (rad/s)², about 3 Hz
const MAX_ACCEL := 40.0 ## m/s², so a crash kicks the view instead of throwing it

var _last_velocity := Vector3.ZERO
var _pos := Vector3.ZERO
var _pos_rate := Vector3.ZERO
var _rot := Vector3.ZERO
var _rot_rate := Vector3.ZERO

@onready var _rest: Transform3D = transform
@onready var _car: RigidBody3D = get_parent() as RigidBody3D
@onready var _last_position: Vector3 = _car.global_position


func _physics_process(delta: float) -> void:
	var velocity: Vector3 = _car.linear_velocity
	var accel: Vector3 = (velocity - _last_velocity) / delta
	if _car.global_position.distance_to(_last_position) > 5.0:
		accel = Vector3.ZERO # a respawn moved the car: not a hit
	_last_velocity = velocity
	_last_position = _car.global_position
	accel = (_car.global_basis.inverse() * accel).limit_length(MAX_ACCEL) * strength

	# Car forward is -Z: braking (accel +Z) moves the head forward and tips it down.
	var tilt := Vector3(-accel.z, 0.0, accel.x) * ROTATION_AMOUNT
	_pos_rate += ((-accel * POSITION_AMOUNT - _pos) * STIFFNESS - _pos_rate * POSITION_DAMPING * 2.0 * sqrt(STIFFNESS)) * delta
	_rot_rate += ((tilt - _rot) * STIFFNESS - _rot_rate * ROTATION_DAMPING * 2.0 * sqrt(STIFFNESS)) * delta
	_pos += _pos_rate * delta
	_rot += _rot_rate * delta
	transform = Transform3D(_rest.basis * Basis.from_euler(_rot), _rest.origin + _pos)


## Offset from the rest pose: [position (m), pitch/yaw/roll (rad)].
func get_offset() -> Array:
	return [_pos, _rot]
