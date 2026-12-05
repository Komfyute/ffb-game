class_name SurfaceProfile
extends Resource
## One kind of ground under a tyre: how it scales the tyre model. Wheels look up
## the profile under their contact point every physics tick (SurfaceResolver),
## so a road can change from dry asphalt to a puddle or black ice mid-corner.
##
## `friction_multiplier` scales the magic-formula peak (lambda_mu) on top of the
## tyre compound's own `Wheel.friction`; `rolling_resistance_multiplier` scales
## the tyre's q_sy1. Standing water also loses grip with speed (aquaplaning).

## Stable key used in logs, tests and the HUD.
@export var id: String = "asphalt"
@export var display_name: String = "마른 아스팔트"
## Peak-grip multiplier: dry asphalt 1.0, wet about 0.7, packed snow 0.35,
## black ice about 0.1.
@export_range(0.02, 1.5, 0.01) var friction_multiplier: float = 1.0
## Rolling resistance multiplier: grass, gravel and loose snow add drag.
@export_range(0.5, 8.0, 0.01) var rolling_resistance_multiplier: float = 1.0
## Whether this counts as the road. Off-road detection uses it.
@export var is_road: bool = true

@export_group("Aquaplaning")
## Speed (km/h) where standing water starts to lift the tyre; 0 disables it.
@export_range(0.0, 200.0, 1.0) var aquaplane_start_kmh: float = 0.0
## Speed (km/h) where the tyre fully rides on the water film.
@export_range(0.0, 250.0, 1.0) var aquaplane_full_kmh: float = 0.0
## Grip left, as a fraction of friction_multiplier, once fully aquaplaning.
@export_range(0.0, 1.0, 0.01) var aquaplane_grip: float = 0.3
@export_group("")

## Short description for the briefing and the free-drive menu.
@export_multiline var description: String = ""
## Colour for debug views and HUD chips.
@export var debug_color: Color = Color(0.35, 0.35, 0.38)

@export_group("Zone look")
## How visible a SurfaceZone of this profile is drawn on the road: 0 invisible,
## 1 obvious. Black ice should stay faint; a puddle is easy to see.
@export_range(0.0, 1.0, 0.01) var zone_visibility: float = 0.0
@export var zone_tint: Color = Color(0.5, 0.6, 0.75)
@export_group("")


## Grip multiplier at a given ground speed (m/s).
func friction_at(speed: float) -> float:
	if aquaplane_start_kmh <= 0.0 or aquaplane_full_kmh <= aquaplane_start_kmh:
		return friction_multiplier
	var t: float = smoothstep(aquaplane_start_kmh, aquaplane_full_kmh, speed * 3.6)
	return friction_multiplier * lerpf(1.0, aquaplane_grip, t)
