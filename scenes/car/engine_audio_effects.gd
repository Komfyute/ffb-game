class_name EngineAudioEffects
extends Node3D
## Add directly beneath EngineAudio at local origin. By default the Car is
## the EngineAudio parent; car_path may instead point to another Car.
## Observes telemetry only, after the Car's physics update.

const EffectsProfile = preload("res://scenes/car/engine_audio_effects_profile.gd")
# At the +3 dB near-field cap, 0.4 engine + two 0.11 normalized effects
# total about 0.876 before resampling overshoot or unrelated bus sources.
const EFFECT_HEADROOM := 0.11
const MAX_NORMALIZATION_GAIN := 8.0
const MAX_3D_DB := 3.0
const ATTACK_SECONDS := 0.004
const RELEASE_SECONDS := 0.008
# Compressed playback cannot be edited sample-by-sample. Allow at least one
# release update at 60 fps; the audio mixer interpolates the gain change.
const COMPRESSED_RELEASE_SECONDS := 0.02
const INTERRUPT_FADE_SECONDS := 0.04
const MAX_SHOT_SECONDS := 3.0
const MAX_CACHED_SAMPLES := 16
const RELEASE_THROTTLE := 0.01

signal effect_started(kind: StringName, stream: AudioStream)

@export var profile: EffectsProfile
@export var car_path: NodePath = NodePath("../..")

var _car: Car
var _engine: CarEngine
var _audio: EngineAudio
var _primed := false
var _last_gear := 0
var _last_rpm := 0.0
var _charge := 0.0
var _armed := false
var _release_left := 0.0
var _cooldown := 0.0
var _bank_positions := [0, 0, 0]
var _players: Array[AudioStreamPlayer3D] = []
var _elapsed := [0.0, 0.0]
var _duration := [0.0, 0.0]
var _level := [0.0, 0.0]
var _normalization := [1.0, 1.0]
var _pcm_shot := [false, false]
var _pcm_cache: Dictionary = {}
var _releasing := [false, false]
var _release_elapsed := [0.0, 0.0]
var _release_envelope := [0.0, 0.0]
var _last_profile: EffectsProfile


func _ready() -> void:
	_audio = get_parent() as EngineAudio
	if _audio == null:
		push_warning("EngineAudioEffects must be a direct child of EngineAudio.")
	if _audio != null:
		var car := get_node_or_null(car_path) as Car
		if car != null:
			process_physics_priority = car.process_physics_priority + 1
	set_physics_process(true)
	set_process(true)


func _exit_tree() -> void:
	_reset_state()
	_stop_voices()
	_car = null
	_engine = null
	_audio = null
	_last_profile = null
	_pcm_cache.clear()
	request_ready()


func _physics_process(delta: float) -> void:
	var car := get_node_or_null(car_path) as Car
	if car != _car or (is_instance_valid(car) and car.engine != _engine) or profile != _last_profile:
		_reset_state()
		_fade_voices()
		_bank_positions = [0, 0, 0]
		_pcm_cache.clear()
		_car = car
		_engine = car.engine if is_instance_valid(car) else null
		_last_profile = profile
	if not is_instance_valid(_audio) or not is_instance_valid(_car) or _engine == null or profile == null or not _audio._running:
		_reset_state()
		_fade_voices()
		return
	if not is_finite(delta) or delta <= 0.0:
		return

	var rpm := _car.engine_rpm
	var redline := _car.engine_redline_rpm
	var throttle := _car.throttle_position
	var speed := _car.get_forward_speed()
	var pressure := _engine.manifold_pressure
	if not is_finite(rpm) or not is_finite(redline) or redline <= 0.0 or not is_finite(throttle) or not is_finite(speed) or not is_finite(pressure):
		_reset_state()
		_fade_voices()
		return

	var gear := _car.transmission_gear
	var shifting := _car.is_shifting()
	var moving := speed >= maxf(profile.minimum_forward_speed, 0.01)
	var rpm_ratio := rpm / redline
	_cooldown = maxf(0.0, _cooldown - delta)
	if not _primed:
		_last_gear = gear
		_last_rpm = rpm
		_primed = true
		return

	var gear_changed := gear != _last_gear
	if gear_changed and gear > 0 and _last_gear > 0 and moving and shifting and rpm > _car.engine_idle_rpm:
		if gear > _last_gear:
			_play(0, 0, &"shift_up", profile.shift_up, profile.shift_up_level)
		else:
			_play(0, 1, &"shift_down", profile.shift_down, profile.shift_down_level)

	# Charge on sustained cylinder air load, not pedal alone. Fuel cut and the
	# limiter cannot charge it. A shift, stop or direction change cancels it.
	var valid_run := moving and gear > 0 and not shifting and not gear_changed and not (_engine.is_limiting() or _car.limiter_active_this_tick) and rpm > _car.engine_idle_rpm
	var rpm_ok := rpm_ratio >= profile.backfire_min_rpm and rpm_ratio <= profile.backfire_max_rpm
	if not valid_run or not rpm_ok:
		_clear_charge()
	else:
		var loaded := throttle >= profile.backfire_min_throttle and pressure / CarEngine.AMBIENT_PRESSURE >= profile.backfire_min_manifold_load and not _engine.fuel_cut
		if loaded:
			_charge = minf(_charge + delta, maxf(profile.backfire_charge_time, 0.01))
			if _charge >= maxf(profile.backfire_charge_time, 0.01):
				_armed = true
			_release_left = maxf(profile.backfire_release_window, 0.0)
		elif _armed:
			_release_left -= delta
			if _release_left <= 0.0:
				_clear_charge()
			elif throttle <= RELEASE_THROTTLE and _engine.fuel_cut and rpm < _last_rpm:
				if _cooldown <= 0.0 and _play(1, 2, &"backfire", profile.backfire, profile.backfire_level):
					_cooldown = maxf(profile.backfire_cooldown, 0.0)
				_clear_charge()
		else:
			_charge = 0.0

	_last_gear = gear
	_last_rpm = rpm


func _process(delta: float) -> void:
	if not is_finite(delta) or delta <= 0.0:
		return
	for i in _players.size():
		var player := _players[i]
		if not player.playing:
			continue
		_elapsed[i] += delta
		var remaining: float = _duration[i] - _elapsed[i]
		if _releasing[i]:
			_release_elapsed[i] += delta
		if (not _pcm_shot[i] and remaining <= 0.0) or (_releasing[i] and _release_elapsed[i] >= INTERRUPT_FADE_SECONDS):
			player.stop()
			player.stream = null
			_releasing[i] = false
			continue
		# PCM shots have sample-accurate fades baked into their private copy.
		var envelope: float = 1.0 if _pcm_shot[i] else minf(clampf(_elapsed[i] / ATTACK_SECONDS, 0.0, 1.0), clampf(remaining / COMPRESSED_RELEASE_SECONDS, 0.0, 1.0))
		if _releasing[i]:
			envelope = minf(envelope, _release_envelope[i] * (1.0 - _release_elapsed[i] / INTERRUPT_FADE_SECONDS))
		var parent_volume := _audio.volume if is_instance_valid(_audio) else 0.0
		_set_gain(player, EFFECT_HEADROOM * _normalization[i] * _level[i] * parent_volume * envelope)


func _play(slot: int, bank: int, kind: StringName, streams: Array[AudioStream], level: float) -> bool:
	if not is_finite(level) or level <= 0.0 or streams.is_empty():
		return false
	_ensure_players()
	var player := _players[slot]
	# Never steal a voice mid-waveform; a new shift/backfire may be omitted.
	if player.playing:
		return false
	for offset in streams.size():
		var index: int = (_bank_positions[bank] + offset) % streams.size()
		var source := streams[index]
		if source == null:
			continue
		var length := source.get_length()
		if not is_finite(length) or length <= 0.0:
			continue
		var stream: AudioStream
		var normalization := 1.0
		var pcm := false
		if source is AudioStreamWAV and (source.format == AudioStreamWAV.FORMAT_8_BITS or source.format == AudioStreamWAV.FORMAT_16_BITS):
			var prepared := _prepare_pcm(source as AudioStreamWAV)
			if prepared.is_empty():
				continue
			stream = prepared.stream
			normalization = prepared.gain
			pcm = true
		else:
			stream = source.duplicate() as AudioStream
		if stream == null:
			continue
		if stream is AudioStreamWAV:
			(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
		elif stream is AudioStreamOggVorbis:
			(stream as AudioStreamOggVorbis).loop = false
		elif stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = false
		_bank_positions[bank] = (index + 1) % streams.size()
		_duration[slot] = stream.get_length() if pcm else minf(length, MAX_SHOT_SECONDS)
		_elapsed[slot] = 0.0
		_releasing[slot] = false
		_level[slot] = clampf(level, 0.0, 1.0)
		_normalization[slot] = normalization
		_pcm_shot[slot] = pcm
		player.stream = stream
		var parent_volume := _audio.volume if is_instance_valid(_audio) else 0.0
		_set_gain(player, EFFECT_HEADROOM * normalization * _level[slot] * parent_volume if pcm else 0.0)
		player.play()
		effect_started.emit(kind, source)
		return true
	return false


## Cache the immutable playback copy, but compare the original bytes and format
## on reuse so edited or replaced resources cannot retain stale normalization.
func _prepare_pcm(source: AudioStreamWAV) -> Dictionary:
	var data := source.data
	var cached: Dictionary = _pcm_cache.get(source, {})
	if not cached.is_empty() and cached.data == data and cached.format == source.format and cached.rate == source.mix_rate and cached.stereo == source.stereo:
		return cached
	if source.mix_rate <= 0:
		return {}
	var bytes_per_sample := 1 if source.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var channels := 2 if source.stereo else 1
	var frame_bytes := bytes_per_sample * channels
	var frames := mini(floori(float(data.size()) / frame_bytes), floori(source.mix_rate * MAX_SHOT_SECONDS))
	if frames <= 0:
		return {}
	var output := data.slice(0, frames * frame_bytes)
	var attack_frames := maxi(2, roundi(source.mix_rate * ATTACK_SECONDS))
	var release_frames := maxi(2, roundi(source.mix_rate * RELEASE_SECONDS))
	var peak := 0
	for frame in frames:
		var fade := minf(1.0, minf(float(frame) / (attack_frames - 1), float(frames - 1 - frame) / (release_frames - 1)))
		for channel in channels:
			var offset := frame * frame_bytes + channel * bytes_per_sample
			if bytes_per_sample == 1:
				var sample := data.decode_s8(offset)
				peak = maxi(peak, absi(sample))
				output.encode_s8(offset, roundi(sample * fade))
			else:
				var sample := data.decode_s16(offset)
				peak = maxi(peak, absi(sample))
				output.encode_s16(offset, roundi(sample * fade))
	var stream := source.duplicate() as AudioStreamWAV
	stream.data = output
	stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	var peak_linear := float(peak) / (128.0 if bytes_per_sample == 1 else 32768.0)
	var gain := minf(1.0 / peak_linear, MAX_NORMALIZATION_GAIN) if peak > 0 else 1.0
	var result := {"data": data, "format": source.format, "rate": source.mix_rate, "stereo": source.stereo, "stream": stream, "gain": gain}
	if _pcm_cache.size() >= MAX_CACHED_SAMPLES:
		_pcm_cache.clear()
	_pcm_cache[source] = result
	return result


func _ensure_players() -> void:
	if not _players.is_empty():
		return
	for i in 2:
		var player := AudioStreamPlayer3D.new()
		player.unit_size = 1.0
		player.max_polyphony = 1
		add_child(player)
		_players.append(player)


func _set_gain(player: AudioStreamPlayer3D, gain: float) -> void:
	player.max_db = MAX_3D_DB + linear_to_db(gain) if gain > 0.0 else -80.0
	player.volume_linear = gain


func _clear_charge() -> void:
	_charge = 0.0
	_armed = false
	_release_left = 0.0


func _reset_state() -> void:
	_primed = false
	_last_gear = 0
	_last_rpm = 0.0
	_cooldown = 0.0
	_clear_charge()


func _fade_voices() -> void:
	for i in _players.size():
		if _players[i].playing and not _releasing[i]:
			_releasing[i] = true
			_release_elapsed[i] = 0.0
			_release_envelope[i] = 1.0 if _pcm_shot[i] else minf(clampf(_elapsed[i] / ATTACK_SECONDS, 0.0, 1.0), clampf((_duration[i] - _elapsed[i]) / COMPRESSED_RELEASE_SECONDS, 0.0, 1.0))


func _stop_voices() -> void:
	for i in _players.size():
		_players[i].stop()
		_players[i].stream = null
		_releasing[i] = false
