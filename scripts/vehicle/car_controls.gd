class_name CarControls
extends RefCounted
## Driver inputs for a scripted driver (Car.autopilot): pedals 0..1 with the
## keyboard's meaning (brake also selects reverse at a standstill) and steering
## -1..1, positive = left.

var throttle: float = 0.0
var brake: float = 0.0
var steer: float = 0.0
