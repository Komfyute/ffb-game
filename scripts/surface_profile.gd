class_name SurfaceProfile
extends Resource
## A road surface: how it scales the tyre model. The scenario applies it to
## every wheel before the car spawns. `friction_multiplier` is the magic-formula
## lambda_mu multiplier; `rolling_resistance_multiplier` scales the tyre's q_sy1.

@export var display_name: String = "마른 노면"
## Tyre friction multiplier (1.0 dry asphalt; wet about 0.75; snow 0.45; ice 0.15).
@export_range(0.05, 1.5, 0.01) var friction_multiplier: float = 1.0
## Rolling resistance multiplier (snow and slush add drag).
@export_range(0.5, 3.0, 0.01) var rolling_resistance_multiplier: float = 1.0
## Short description shown in the scenario overlay.
@export_multiline var description: String = ""


## Multiplies every wheel's tyre friction and rolling resistance on this car.
## Must run before the car enters the tree so the new values are used from the
## first physics tick.
func apply_to(car: Node) -> void:
	if car == null:
		return
	for child in car.get_children():
		if child is Wheel:
			var wheel: Wheel = child
			wheel.friction *= friction_multiplier
			wheel.q_sy1 *= rolling_resistance_multiplier