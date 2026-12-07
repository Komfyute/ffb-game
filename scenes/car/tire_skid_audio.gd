class_name TireSkidAudio
extends Node3D
## Continuous tyre-scrub sound. A child of a Car's EngineAudio. It reads the
## per-wheel slip the Car's physics just computed and fades a looping skid
## sample in and out with how hard the tyres are scrubbing.

## Linear fraction of full scale at full slip, before EngineAudio.VOLUME.
const HEADROOM := 0.22
## Fade times (seconds) for the loop gain, long enough to avoid zipper noise
## between a tyre catching and letting go.
const ATTACK_SECONDS := 0.06
const RELEASE_SECONDS := 0.22
## Uncompressed PCM, so its seam can be merged into a gapless loop.
const SKID_STREAM: AudioStreamWAV = preload("res://assets/audio/engine/effects/skid_00.wav")
## Loop pitch at standstill and at SPEED_FULL_PITCH (m/s) or faster.
const PITCH_SLOW := 0.9
const PITCH_FAST := 1.35
const SPEED_FULL_PITCH := 25.0
## Extra pitch factor at full slip intensity.
const PITCH_AT_FULL_SLIP := 1.08
## Rate (1/s) at which the pitch follows its target.
const PITCH_FOLLOW_RATE := 8.0

## Slip thresholds: tyre slip angle (rad) and slip ratio (unitless) at which the
## scrub starts and reaches full intensity.
const LAT_START := 0.10
const LAT_FULL := 0.32
const LON_START := 0.12
const LON_FULL := 0.55
## A wheel must carry this much load to sound (an unloaded wheel scrubs nothing).
const MIN_NORMAL_LOAD := 120.0
## Below this speed a purely lateral scrub is silenced (parking), but a spinning
## drive wheel (longitudinal slip, e.g. a burnout on ice) still sounds.
const MIN_SCRUB_SPEED := 1.0

var _car: Car
var _player: AudioStreamPlayer3D
var _normalization: float = 1.0
var _target: float = 0.0
var _level: float = 0.0
var _pitch_target: float = 1.0
var _pitch: float = 1.0


func _ready() -> void:
	_car = get_parent().get_parent() as Car
	process_physics_priority = _car.process_physics_priority + 1
	_player = EngineAudio.add_voice(self)
	var loop := EngineAudio.make_loop(SKID_STREAM)
	# Peak-normalize so volume is predictable.
	_normalization = EngineAudio.normalization_gain(EngineAudio.pcm_peak(loop))
	_player.stream = loop
	EngineAudio.set_gain(_player, 0.0)
	_player.play()


## Reads the wheels after the Car's physics update and stores the loudest scrub.
func _physics_process(_delta: float) -> void:
	var speed: float = _car.linear_velocity.length()
	var best := 0.0
	for wheel in _car.get_wheels():
		best = maxf(best, slip_intensity(
			wheel.current_slip_angle, wheel.current_slip_ratio,
			wheel.current_normal_load, speed, wheel.is_in_contact()
		))
	_target = best
	_pitch_target = lerpf(PITCH_SLOW, PITCH_FAST, clampf(speed / SPEED_FULL_PITCH, 0.0, 1.0))
	_pitch_target *= lerpf(1.0, PITCH_AT_FULL_SLIP, best)


func _process(delta: float) -> void:
	var rate: float = ATTACK_SECONDS if _target > _level else RELEASE_SECONDS
	_level = move_toward(_level, _target, delta / rate)
	_pitch = lerpf(_pitch, _pitch_target, clampf(delta * PITCH_FOLLOW_RATE, 0.0, 1.0))
	EngineAudio.set_gain(_player, HEADROOM * _normalization * EngineAudio.VOLUME * _level)
	_player.pitch_scale = _pitch


## How hard this wheel is scrubbing, 0..1, from its slip angle and slip ratio.
static func slip_intensity(
	slip_angle: float, slip_ratio: float, normal_load: float, speed: float, contact: bool
) -> float:
	if not contact or normal_load < MIN_NORMAL_LOAD:
		return 0.0
	var lat := smoothstep(LAT_START, LAT_FULL, absf(slip_angle))
	var lon := smoothstep(LON_START, LON_FULL, absf(slip_ratio))
	# At walking pace a lateral-only scrub is a parking shuffle, not a skid; a
	# spinning drive wheel still counts because its slip ratio is large.
	if speed < MIN_SCRUB_SPEED and lon <= 0.0:
		return 0.0
	return maxf(lat, lon)
