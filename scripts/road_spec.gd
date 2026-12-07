class_name RoadSpec
extends Object
## Sizes that level, traffic and autopilot code share, in metres: the base car
## (the one traffic drives and stages are laid out for) and the lane.

const CAR_LENGTH := 4.4
## Car centre to its front or rear bumper.
const CAR_HALF_LENGTH := CAR_LENGTH * 0.5
const CAR_WIDTH := 1.8
const CAR_WHEELBASE := 2.578

const LANE_WIDTH := 3.5
## Lateral offset of the first lane's centre from the road's centre line.
const LANE_CENTRE := LANE_WIDTH * 0.5
