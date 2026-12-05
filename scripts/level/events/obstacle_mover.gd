class_name ObstacleMover
extends Node
## Moves its parent body sideways across a route: from from_lateral to
## to_lateral over cross_seconds, lingers, then carries on across the road.

var body: AnimatableBody3D
var path: Path3D
var s: float = 0.0
var from_lateral: float = 6.0
var to_lateral: float = 0.0
var cross_seconds: float = 1.6
var linger_seconds: float = -1.0

var _time: float = 0.0


func _ready() -> void:
	_place(from_lateral)


func _physics_process(delta: float) -> void:
	if body == null:
		return
	var previous: Vector3 = body.global_position
	_time += delta
	var lateral: float
	if _time <= cross_seconds:
		lateral = lerpf(from_lateral, to_lateral, smoothstep(0.0, 1.0, _time / maxf(cross_seconds, 0.01)))
	elif linger_seconds < 0.0 or _time <= cross_seconds + linger_seconds:
		lateral = to_lateral
	else:
		var beyond: float = to_lateral + (to_lateral - from_lateral)
		var t: float = (_time - cross_seconds - linger_seconds) / maxf(cross_seconds, 0.01)
		lateral = lerpf(to_lateral, beyond, clampf(t, 0.0, 1.0))
	_place(lateral)
	body.set_meta(&"velocity", (body.global_position - previous) / delta)


func _place(lateral: float) -> void:
	if body != null and path != null:
		body.global_transform = RouteTracker.frame_at(path, s, lateral)
