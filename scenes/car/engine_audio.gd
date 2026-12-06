class_name EngineAudio
extends Node3D
## Place this node at the engine as a child of the car. RPM and throttle are
## read from the car without altering its physics.


const GRAIN_FADE_SECONDS := 0.15
const LOAD_FADE_SECONDS := 0.09
const LOOP_FADE_SECONDS := 0.09
const LOOP_SEAM_SECONDS := 0.02
## Keep brief limiter cuts audible even when they occur between rendered frames.
const LIMITER_HOLD_SECONDS := 0.15
# Both fades are linear, so their combined gain never exceeds this budget.
# Leave room for near-field spatialization and other sounds on the output bus.
const HEADROOM := 0.4
const MAX_3D_DB := 3.0
const MAX_NORMALIZATION_GAIN := 8.0
const MIN_RECORDING_SECONDS := GRAIN_FADE_SECONDS * 3.0

@export var profile: EngineAudioProfile
## Engine-only level. 1.0 uses the full headroom budget; changes apply during playback.
@export_range(0.0, 1.0, 0.01) var volume: float = 0.8:
	set(value):
		if is_finite(value):
			volume = clampf(value, 0.0, 1.0)

var _rpm_position: float = 0.0
var _throttle: float = 0.0
var _dcc_mix: float = 1.0
var _phase: float = 0.0
var _outgoing: int = 0
var _players: Array[AudioStreamPlayer3D] = []
var _streams: Array[AudioStreamWAV] = []
var _positions := PackedFloat32Array()
var _low_rpm_ratio: float = 0.0
var _high_rpm_ratio: float = 1.0
var _normalization_gain: float = 1.0
var _idle_player: AudioStreamPlayer3D
var _limiter_player: AudioStreamPlayer3D
var _idle_mix: float = 0.0
var _limiter_mix: float = 0.0
var _idle_rpm_ratio: float = 0.0
var _idle_fade_range: float = 0.08
var _limiting: bool = false
var _limiter_hold: float = 0.0
var _running: bool = false
var _car: Car


## RPM is normalized to the vehicle's maximum RPM; throttle is in 0..1.
func set_inputs(rpm_position: float, throttle: float) -> void:
	if is_finite(rpm_position):
		_rpm_position = clampf(rpm_position, 0.0, 1.0)
	if is_finite(throttle):
		_throttle = clampf(throttle, 0.0, 1.0)


## Returns false if either recording is missing, unsupported, or too short.
func start_audio() -> bool:
	if _running:
		return true
	if not is_inside_tree():
		push_warning("EngineAudio must be in the scene tree before starting.")
		return false
	if profile == null:
		push_warning("EngineAudio requires a recording profile.")
		return false
	var acc := _load_recording(profile.acceleration)
	var dcc := _load_recording(profile.deceleration)
	if acc == null or dcc == null:
		push_warning("EngineAudio requires both ACC and DCC PCM WAV recordings.")
		return false
	if acc.get_length() < MIN_RECORDING_SECONDS or dcc.get_length() < MIN_RECORDING_SECONDS:
		push_warning("EngineAudio recordings must each be at least %.2f seconds long." % MIN_RECORDING_SECONDS)
		return false
	if not _valid_positions():
		push_warning("EngineAudio profile values must be in 0..1 with low RPM below high RPM.")
		return false

	# Keep the playing configuration stable until the next start.
	_positions = PackedFloat32Array([
		profile.acceleration_low_position, profile.acceleration_high_position,
		profile.deceleration_low_position, profile.deceleration_high_position,
	])
	_low_rpm_ratio = profile.low_rpm_ratio
	_high_rpm_ratio = profile.high_rpm_ratio
	_idle_fade_range = profile.idle_fade_range if is_finite(profile.idle_fade_range) and profile.idle_fade_range > 0.0 else 0.08
	var idle := _make_loop(profile.idle)
	var limiter := _make_loop(profile.limiter)
	# A single gain preserves relative levels and bounds every complementary fade.
	var peak := maxf(_recording_peak(acc), _recording_peak(dcc))
	for loop in [idle, limiter]:
		if loop != null:
			peak = maxf(peak, _recording_peak(loop))
	_normalization_gain = minf(1.0 / peak, MAX_NORMALIZATION_GAIN) if peak > 0.0 else 1.0
	# Do not change loop settings on the caller's shared resources.
	_streams = [acc.duplicate(), dcc.duplicate()]
	for stream in _streams:
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	if _players.is_empty():
		for i in 4:
			_players.append(_make_player())
	if _idle_player == null:
		_idle_player = _make_player()
		_limiter_player = _make_player()
	for i in 4:
		_players[i].stream = _streams[i >> 1]
		_set_player_gain(_players[i], 0.0)

	_idle_player.stream = idle
	_limiter_player.stream = limiter
	for player in [_idle_player, _limiter_player]:
		_set_player_gain(player, 0.0)
		if player.stream != null:
			player.play()
	_phase = 0.0
	_outgoing = 0
	_dcc_mix = 1.0 if _throttle <= 0.05 else 0.0
	_idle_mix = _idle_target()
	_limiter_mix = 1.0 if limiter != null and _limiting else 0.0
	_running = true
	for voice in 2:
		_launch_grain(voice, 0)
		_launch_grain(voice, 1)
	_apply_gains()
	set_process(true)
	return true


func stop_audio() -> void:
	_running = false
	_limiting = false
	_limiter_hold = 0.0
	set_process(false)
	for player in _players:
		player.stop()
		player.stream = null
	for player in [_idle_player, _limiter_player]:
		if player != null:
			player.stop()
			player.stream = null
	_streams.clear()


func _ready() -> void:
	set_process(false)
	_car = get_parent() as Car
	if _car == null:
		push_warning("EngineAudio must be a child of a Car.")
		return
	process_physics_priority = _car.process_physics_priority + 1
	call_deferred("_start_for_car")


func _start_for_car() -> void:
	if not is_inside_tree() or not is_instance_valid(_car) or get_parent() != _car:
		return
	_update_inputs()
	start_audio()


func _update_inputs() -> void:
	if not is_instance_valid(_car) or get_parent() != _car:
		_limiting = false
		return
	var redline := maxf(_car.engine_redline_rpm, 1.0)
	set_inputs(_car.engine_rpm / redline, _car.throttle_position)
	_idle_rpm_ratio = clampf(_car.engine_idle_rpm / redline, 0.0, 1.0)
	# Overrun fuel cut and RPM near redline are not the rev limiter.
	var engine := _car.engine
	_limiting = engine != null and (engine.is_limiting() or _limiter_hold > 0.0)


func _physics_process(_delta: float) -> void:
	if _running and is_instance_valid(_car) and _car.limiter_active_this_tick:
		_limiter_hold = LIMITER_HOLD_SECONDS


func _exit_tree() -> void:
	stop_audio()
	request_ready()


func _process(delta: float) -> void:
	if not _running:
		return
	_update_inputs()
	_limiter_hold = maxf(_limiter_hold - delta, 0.0)
	_dcc_mix = move_toward(_dcc_mix, 1.0 if _throttle <= 0.05 else 0.0, delta / LOAD_FADE_SECONDS)
	_idle_mix = move_toward(_idle_mix, _idle_target(), delta / LOOP_FADE_SECONDS)
	_limiter_mix = move_toward(_limiter_mix, 1.0 if _limiter_player.stream != null and _limiting else 0.0, delta / LOOP_FADE_SECONDS)
	_phase += delta / GRAIN_FADE_SECONDS
	if _phase >= 1.0:
		# After a late frame, restart once rather than issuing a burst of seeks.
		_phase = fmod(_phase, 1.0)
		var restart := _outgoing
		_outgoing = 1 - _outgoing
		for voice in 2:
			_set_player_gain(_players[voice * 2 + restart], 0.0)
			_launch_grain(voice, restart)
	_apply_gains()


func _apply_gains() -> void:
	var gain := HEADROOM * _normalization_gain * volume
	# Limiter has priority over idle, even when both fades overlap.
	var idle_weight := _idle_mix * (1.0 - _limiter_mix)
	var engine_weight := (1.0 - _idle_mix) * (1.0 - _limiter_mix)
	for voice in 2:
		var voice_gain := _dcc_mix if voice == 1 else 1.0 - _dcc_mix
		_set_player_gain(_players[voice * 2 + _outgoing], gain * engine_weight * voice_gain * (1.0 - _phase))
		_set_player_gain(_players[voice * 2 + 1 - _outgoing], gain * engine_weight * voice_gain * _phase)
	_set_player_gain(_idle_player, gain * idle_weight)
	_set_player_gain(_limiter_player, gain * _limiter_mix)


func _idle_target() -> float:
	if _idle_player == null or _idle_player.stream == null:
		return 0.0
	return 1.0 - smoothstep(_idle_rpm_ratio, _idle_rpm_ratio + _idle_fade_range, _rpm_position)


func _make_player() -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.unit_size = 1.0
	player.max_polyphony = 1
	add_child(player)
	return player


func _set_player_gain(player: AudioStreamPlayer3D, gain: float) -> void:
	# Godot caps the sum of attenuation and volume at max_db. Move the cap
	# with the fade so close sources cannot bypass their crossfade gains.
	player.max_db = MAX_3D_DB + linear_to_db(gain) if gain > 0.0 else -80.0
	player.volume_linear = gain


func _launch_grain(voice: int, slot: int) -> void:
	var low: float = _positions[voice * 2]
	var high: float = _positions[voice * 2 + 1]
	var length := _streams[voice].get_length()
	var rpm_position := clampf((_rpm_position - _low_rpm_ratio) / (_high_rpm_ratio - _low_rpm_ratio), 0.0, 1.0)
	var target := lerpf(low, high, rpm_position) * length
	# The new grain must last until its next fade-out completes.
	var start := clampf(target - GRAIN_FADE_SECONDS, 0.0, length - GRAIN_FADE_SECONDS * 2.0)
	_players[voice * 2 + slot].play(start)


## Preserve valid imported loop markers without changing the shared resource.
## Overlap the tail and head in PCM so even unmatched endpoints loop smoothly.
func _make_loop(recording: AudioStreamWAV) -> AudioStreamWAV:
	if recording == null:
		return null
	if _load_recording(recording) == null or recording.mix_rate <= 0:
		return null
	var channels := 2 if recording.stereo else 1
	var bytes_per_sample := 1 if recording.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var frame_size := channels * bytes_per_sample
	var source := recording.data
	var frames := floori(float(source.size()) / frame_size)
	var begin := recording.loop_begin
	var end := recording.loop_end
	if recording.loop_mode == AudioStreamWAV.LOOP_DISABLED or begin < 0 or end <= begin or end > frames:
		begin = 0
		end = frames
	var length := end - begin
	if length < 4:
		push_warning("EngineAudio optional loop needs at least four PCM frames.")
		return null
	var overlap := mini(maxi(2, int(recording.mix_rate * LOOP_SEAM_SECONDS)), floori(length * 0.5))
	var output := source.slice(begin * frame_size, (end - overlap) * frame_size)
	for frame in overlap:
		var mix := float(frame) / float(overlap - 1)
		for channel in channels:
			var offset := frame * frame_size + channel * bytes_per_sample
			var tail := (end - overlap + frame) * frame_size + channel * bytes_per_sample
			if bytes_per_sample == 1:
				output.encode_s8(offset, roundi(lerpf(source.decode_s8(tail), output.decode_s8(offset), mix)))
			else:
				output.encode_s16(offset, roundi(lerpf(source.decode_s16(tail), output.decode_s16(offset), mix)))
	var loop := recording.duplicate() as AudioStreamWAV
	loop.data = output
	loop.loop_begin = 0
	loop.loop_end = length - overlap
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	return loop


func _load_recording(recording: AudioStreamWAV) -> AudioStreamWAV:
	if recording != null and recording.format != AudioStreamWAV.FORMAT_8_BITS and recording.format != AudioStreamWAV.FORMAT_16_BITS:
		push_warning("EngineAudio requires uncompressed 8-bit or 16-bit PCM WAV data.")
		return null
	return recording


## Peak sample (0..1) of 8- or 16-bit PCM, both channels. Scanning a
## recording in GDScript takes a while, and every car (traffic too) starts the
## same ones, so peaks are cached by their sample data.
static var _peak_cache: Dictionary = {}


static func pcm_peak(recording: AudioStreamWAV) -> float:
	var data: PackedByteArray = recording.data
	var key: Array = [recording.format, data]
	if _peak_cache.has(key):
		return _peak_cache[key]
	var peak := 0
	var result: float
	if recording.format == AudioStreamWAV.FORMAT_8_BITS:
		for i in data.size():
			peak = maxi(peak, absi(data.decode_s8(i)))
		result = peak / 128.0
	else:
		for i in range(0, data.size() - 1, 2):
			peak = maxi(peak, absi(data.decode_s16(i)))
		result = peak / 32768.0
	_peak_cache[key] = result
	return result


func _recording_peak(recording: AudioStreamWAV) -> float:
	return pcm_peak(recording)


func _valid_positions() -> bool:
	for value in [profile.low_rpm_ratio, profile.high_rpm_ratio, profile.acceleration_low_position, profile.acceleration_high_position, profile.deceleration_low_position, profile.deceleration_high_position]:
		if not is_finite(value) or value < 0.0 or value > 1.0:
			return false
	return profile.low_rpm_ratio < profile.high_rpm_ratio
