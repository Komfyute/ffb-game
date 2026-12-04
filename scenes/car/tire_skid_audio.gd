class_name TireSkidAudio
extends Node3D
## Continuous tyre-scrub sound. Add directly beneath EngineAudio at local origin
## (the default car_path is then the Car two levels up). It reads the per-wheel
## slip the Car's physics just computed and fades a looping skid sample in and
## out with how hard the tyres are scrubbing. It only observes the wheels, so it
## never changes the physics.

## Linear fraction of the master signal at full slip, before EngineAudio.volume.
const HEADROOM := 0.22
const MAX_3D_DB := 3.0
const MAX_NORMALIZATION_GAIN := 8.0
## Fade times (seconds) for the loop gain, long enough to avoid zipper noise
## between a tyre catching and letting go.
const ATTACK_SECONDS := 0.06
const RELEASE_SECONDS := 0.22
## Overlap merged across the loop seam so the sample repeats without a click.
const LOOP_SEAM_SECONDS := 0.02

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

@export var skid_stream: AudioStream = preload("res://assets/audio/engine/effects/skid_00.wav")
@export var car_path: NodePath = NodePath("../..")
## Skid level. 1.0 uses the full headroom budget; changes apply during playback.
@export_range(0.0, 1.0, 0.01) var volume: float = 0.7
## Vehicle speed (m/s) where the loop reaches its highest pitch.
@export_range(5.0, 40.0, 0.5) var speed_full_pitch: float = 25.0

var _car: Car
var _audio: EngineAudio
var _player: AudioStreamPlayer3D
var _normalization: float = 1.0
var _target: float = 0.0
var _level: float = 0.0
var _pitch_target: float = 1.0
var _pitch: float = 1.0
var _running: bool = false


func _ready() -> void:
	_audio = get_parent() as EngineAudio
	var car := get_node_or_null(car_path) as Car
	if car != null:
		process_physics_priority = car.process_physics_priority + 1
	set_physics_process(true)
	set_process(true)
	call_deferred("_start")


func _exit_tree() -> void:
	_running = false
	if _player != null:
		_player.stop()
		_player.stream = null
	request_ready()


func _start() -> void:
	if not is_inside_tree():
		return
	_car = get_node_or_null(car_path) as Car
	if _car == null or skid_stream == null:
		return
	if _player == null:
		_player = AudioStreamPlayer3D.new()
		_player.unit_size = 1.0
		_player.max_polyphony = 1
		add_child(_player)
	var loop := build_loop(skid_stream)
	if loop == null:
		return
	_normalization = _normalization_gain(loop)
	_player.stream = loop
	_player.pitch_scale = 1.0
	_set_gain(0.0)
	_player.play()
	_running = true


## Reads the wheels after the Car's physics update and stores the loudest scrub.
func _physics_process(_delta: float) -> void:
	if not _running or not is_instance_valid(_car):
		_target = 0.0
		return
	var speed: float = _car.linear_velocity.length()
	var best := 0.0
	for wheel in _car.get_wheels():
		var intensity := slip_intensity(
			wheel.current_slip_angle, wheel.current_slip_ratio,
			wheel.current_normal_load, speed, wheel.is_in_contact()
		)
		best = maxf(best, intensity)
	_target = best
	_pitch_target = lerpf(0.9, 1.35, clampf(speed / maxf(speed_full_pitch, 0.01), 0.0, 1.0))
	_pitch_target *= lerpf(1.0, 1.08, best)


func _process(delta: float) -> void:
	if not _running or not is_finite(delta) or delta <= 0.0:
		return
	var rate: float = ATTACK_SECONDS if _target > _level else RELEASE_SECONDS
	_level = move_toward(_level, _target, delta / maxf(rate, 0.001))
	_pitch = lerpf(_pitch, _pitch_target, clampf(delta * 8.0, 0.0, 1.0))
	var parent_volume: float = _audio.volume if is_instance_valid(_audio) else 1.0
	_set_gain(HEADROOM * _normalization * volume * parent_volume * _level)
	if _player != null:
		_player.pitch_scale = _pitch


## How hard this wheel is scrubbing, 0..1, from its slip angle and slip ratio.
static func slip_intensity(
	slip_angle: float, slip_ratio: float, normal_load: float, speed: float, contact: bool
) -> float:
	if not contact or normal_load < MIN_NORMAL_LOAD:
		return 0.0
	if not is_finite(slip_angle) or not is_finite(slip_ratio) or not is_finite(speed):
		return 0.0
	var lat := smoothstep(LAT_START, LAT_FULL, absf(slip_angle))
	var lon := smoothstep(LON_START, LON_FULL, absf(slip_ratio))
	var intensity: float = maxf(lat, lon)
	# At walking pace a lateral-only scrub is a parking shuffle, not a skid; a
	# spinning drive wheel still counts because its slip ratio is large.
	if speed < MIN_SCRUB_SPEED and lon <= 0.0:
		intensity = 0.0
	return clampf(intensity, 0.0, 1.0)


## Builds a gapless looping copy of the recording. PCM WAVs get their tail
## merged into the head; compressed streams are duplicated and looped as-is.
static func build_loop(recording: AudioStream) -> AudioStream:
	if recording == null:
		return null
	if recording is AudioStreamWAV:
		var wav := recording as AudioStreamWAV
		if wav.format == AudioStreamWAV.FORMAT_8_BITS or wav.format == AudioStreamWAV.FORMAT_16_BITS:
			return _pcm_loop(wav)
		var compressed := wav.duplicate() as AudioStreamWAV
		compressed.loop_mode = AudioStreamWAV.LOOP_FORWARD
		compressed.loop_begin = 0
		compressed.loop_end = maxi(0, roundi(wav.get_length() * wav.mix_rate))
		return compressed
	var stream := recording.duplicate()
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	return stream


static func _pcm_loop(wav: AudioStreamWAV) -> AudioStreamWAV:
	if wav.mix_rate <= 0:
		return null
	var channels := 2 if wav.stereo else 1
	var bytes := 1 if wav.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var frame_size := channels * bytes
	var source := wav.data
	var frames := floori(float(source.size()) / frame_size)
	if frames < 4:
		return null
	var overlap := mini(maxi(2, int(wav.mix_rate * LOOP_SEAM_SECONDS)), floori(frames * 0.5))
	var output := source.slice(0, (frames - overlap) * frame_size)
	for frame in overlap:
		var mix := float(frame) / float(overlap - 1)
		for channel in channels:
			var offset := frame * frame_size + channel * bytes
			var tail := (frames - overlap + frame) * frame_size + channel * bytes
			if bytes == 1:
				output.encode_s8(offset, roundi(lerpf(source.decode_s8(tail), output.decode_s8(offset), mix)))
			else:
				output.encode_s16(offset, roundi(lerpf(source.decode_s16(tail), output.decode_s16(offset), mix)))
	var loop := wav.duplicate() as AudioStreamWAV
	loop.data = output
	loop.loop_begin = 0
	loop.loop_end = frames - overlap
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	return loop


## Peak-normalize up to MAX_NORMALIZATION_GAIN so volume is predictable.
func _normalization_gain(stream: AudioStream) -> float:
	if not (stream is AudioStreamWAV):
		return 1.0
	var wav := stream as AudioStreamWAV
	var data := wav.data
	if wav.format == AudioStreamWAV.FORMAT_8_BITS:
		var peak_8 := 0
		for i in data.size():
			peak_8 = maxi(peak_8, absi(data.decode_s8(i)))
		return minf(1.0 / (float(peak_8) / 128.0), MAX_NORMALIZATION_GAIN) if peak_8 > 0 else 1.0
	var peak := 0
	for i in range(0, data.size() - 1, 2):
		peak = maxi(peak, absi(data.decode_s16(i)))
	return minf(1.0 / (float(peak) / 32768.0), MAX_NORMALIZATION_GAIN) if peak > 0 else 1.0


func _set_gain(gain: float) -> void:
	if _player == null:
		return
	_player.max_db = MAX_3D_DB + linear_to_db(gain) if gain > 0.0 else -80.0
	_player.volume_linear = gain