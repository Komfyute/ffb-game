class_name Blinker
extends Node
## Flashes a light on and off (hazard lights, road-works lamps).

var light: Light3D
var period: float = 0.8
var energy: float = 2.0

var _time: float = 0.0


func _process(delta: float) -> void:
	if light == null:
		return
	_time = fposmod(_time + delta, period)
	light.light_energy = energy if _time < period * 0.5 else 0.0
