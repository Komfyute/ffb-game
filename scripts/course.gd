class_name Course
extends Resource
## One goal for a driving-lesson scenario. The kind picks the rules the
## LessonRunner applies, and the fields below fill in that kind's parameters.
## A scenario with a Course is graded; a scenario without one is free practice.
##
## All distances are metres measured forward along the track from where the car
## started, so courses work on any circuit without hand-placing triggers.

enum Kind {
	NONE,       ## No grading (free practice or a surface demo).
	SKILL,      ## Drive through a set of gates while staying on the road.
	OVERTAKE,   ## Pass a set number of slower traffic cars.
	DEFENSIVE,  ## Hold a safe following distance behind a lead car.
}

@export var kind: Kind = Kind.NONE
@export var title: String = ""
## Coping technique and rules shown on the briefing screen.
@export_multiline var objective: String = ""

@export_category("Limits (all kinds)")
## Fail if the course takes longer than this; 0 disables the limit.
@export var time_limit: float = 0.0
## Consecutive lateral excursions past the road edge that still count as clean.
@export var max_off_track_hits: int = 2
## Skill courses fail once accumulated understeer + oversteer time exceeds this
## (seconds); 0 disables it. This gives the handling drills teeth: sliding too
## much is a fail even if you reach every gate.
@export var hazard_limit_s: float = 0.0
## Fail the moment the car spins out.
@export var fail_on_spinout: bool = false

@export_category("Stars")
## Finish at or under these times for 2 and 3 stars. 0 disables that tier.
@export var star3_time: float = 0.0
@export var star2_time: float = 0.0

@export_category("Skill course")
## Gate positions as distance along the track from the start, ascending.
@export var gate_distances_m: PackedFloat32Array = PackedFloat32Array()

@export_category("Traffic (overtake / defensive)")
## Where each traffic car sits ahead of the start, in metres.
@export var traffic_start_ahead_m: PackedFloat32Array = PackedFloat32Array()
@export var traffic_speed_kmh: float = 35.0
## Lateral offset of traffic from the centreline (positive = right).
@export var traffic_lane_offset: float = 2.4

@export_category("Defensive driving")
## Time to hold the safe gap to succeed.
@export var follow_seconds: float = 20.0
@export var follow_min_gap_m: float = 10.0
@export var follow_max_gap_m: float = 45.0
## Seconds allowed outside the safe-gap band before failing.
@export var follow_grace_s: float = 5.0


func gate_count() -> int:
	return gate_distances_m.size()


func traffic_count() -> int:
	return traffic_start_ahead_m.size()