class_name MotorGuard
extends RefCounted
## Keeps the steering wheel's motor from breaking the wheel, between the force
## the game asks for and the motor (ArduinoLink.send_output). Output is a share
## of full motor output, -1..1.
##
## Below the knee (`protect_from` x `limit`) it changes nothing: ordinary
## steering weight, bumps and kerbs reach the hands as the physics computed
## them. Only the part above the knee is treated:
## 1. a jump above the knee rises over `soften_ms` instead of at once (a crash
##    is a push, not a hammer blow); it falls at once;
## 2. it is squeezed smoothly under `limit` (never a flat clip: more force
##    asked still gives a little more);
## 3. it is allowed for `burst_seconds` in total (less when weaker), or only
##    STALL_SECONDS while the shaft does not turn the way the motor pushes
##    (hands holding it, or the motor coupling slipping). Then the output sinks
##    to the knee and stays there until the game asks for less than the knee.

const STALL_SECONDS := 0.3
## The shaft follows the motor when it turns at least this fast (deg/s).
const STALL_SPEED := 20.0
## Seconds below the knee that give a used-up burst back.
const RECOVER_SECONDS := 2.0
## Seconds the room above the knee takes to close, and to open again.
const CLOSE_SECONDS := 0.2
const OPEN_SECONDS := 1.0

## Most motor output ever sent.
var limit: float = 1.0
## Share of `limit` where the protection starts (the knee).
var protect_from: float = 0.5
var burst_seconds: float = 0.5
var soften_ms: float = 100.0

## The burst is used up: output is held at the knee.
var protecting: bool = false
## Share of the burst used, 0..1.
var used: float = 0.0

var _excess: float = 0.0 # softened output above the knee
var _open: float = 1.0 # share of the room above the knee in use
var _stalled: float = 0.0


func knee() -> float:
	return limit * protect_from


## The output to send for a `wanted` one. `follow_speed` is how fast the shaft
## turns the way `wanted` pushes (deg/s, negative = the other way).
func filter(wanted: float, follow_speed: float, delta: float) -> float:
	var floor_level: float = knee()
	var room: float = maxf(limit - floor_level, 0.0001)
	var size: float = absf(wanted)
	var over: float = maxf(size - floor_level, 0.0)
	if over > _excess and soften_ms > 0.0:
		_excess = minf(over, _excess + room * delta / (soften_ms * 0.001))
	else:
		_excess = over
	var open_room: float = room * _open
	var above: float = open_room * tanh(_excess / open_room) if open_room > 0.0001 else 0.0

	if over > 0.0:
		used += above / room * delta / maxf(burst_seconds, 0.001)
		_stalled = _stalled + delta if follow_speed < STALL_SPEED else 0.0
		if _stalled >= STALL_SECONDS:
			used = 1.0
	else:
		used -= delta / RECOVER_SECONDS
		_stalled = 0.0
	used = clampf(used, 0.0, 1.0)
	if used >= 1.0:
		protecting = true
	elif used <= 0.0:
		protecting = false
	_open = move_toward(_open, 0.0 if protecting else 1.0, delta / (CLOSE_SECONDS if protecting else OPEN_SECONDS))
	return signf(wanted) * (minf(size, floor_level) + above)
