class_name SurfaceSample
extends RefCounted
## What one tyre stands on this tick. Each wheel owns one and refills it, so the
## lookup allocates nothing per tick.

## Dominant profile under the tyre (the zone once it is more than half blended in).
var profile: SurfaceProfile
## Effective grip multiplier, zone blend and aquaplaning included.
var friction: float = 1.0
## Effective rolling resistance multiplier.
var rolling: float = 1.0


func is_road() -> bool:
	return profile == null or profile.is_road
