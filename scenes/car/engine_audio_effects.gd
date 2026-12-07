class_name EngineAudioEffects
extends Node3D
## Shift and backfire one-shots. A child of a Car's EngineAudio; it only reads
## the car, after the Car's physics update.

# At the +3 dB near-field cap, 0.4 engine + two 0.11 normalized effects
# total about 0.876 before resampling overshoot or unrelated bus sources.
const EFFECT_HEADROOM := 0.11
const ATTACK_SECONDS := 0.004
const RELEASE_SECONDS := 0.008
## Fade of a shot cut short because the engine sound stopped.
const INTERRUPT_FADE_SECONDS := 0.04
## Throttle at or below this counts as released.
const RELEASE_THROTTLE := 0.01
## Linear fractions of the normalized effects headroom, before EngineAudio.VOLUME.
const SHIFT_LEVEL := 0.8
const BACKFIRE_LEVEL := 0.7
## Forward speed in m/s. Stationary, reverse, and direction changes do not trigger.
const MIN_FORWARD_SPEED := 1.0
## RPM / redline window in which load can charge a backfire.
const BACKFIRE_MIN_RPM := 0.4
const BACKFIRE_MAX_RPM := 0.95
## Throttle and manifold pressure / ambient required to build load.
const BACKFIRE_MIN_THROTTLE := 0.45
const BACKFIRE_MIN_MANIFOLD_LOAD := 0.45
## Sustained load needed to arm a backfire.
const BACKFIRE_CHARGE_SECONDS := 0.15
## After load drops, allow a short time for gradual throttle release and fuel cut.
const BACKFIRE_RELEASE_SECONDS := 0.8
const BACKFIRE_COOLDOWN_SECONDS := 1.0

signal effect_started(kind: StringName, stream: AudioStreamWAV)

## One-shot banks of 8/16-bit PCM, played in round-robin order. Each sample is
## peak-normalized and given sample-level fades in a private copy.
@export var shift_up: Array[AudioStreamWAV] = []
@export var shift_down: Array[AudioStreamWAV] = []
@export var backfire: Array[AudioStreamWAV] = []

var _car: Car
var _audio: EngineAudio
var _primed := false
var _last_gear := 0
var _last_rpm := 0.0
var _charge := 0.0
var _armed := false
var _release_left := 0.0
var _cooldown := 0.0
## Next sample of each bank, by effect kind.
var _bank_positions: Dictionary[StringName, int] = {}
## Two voices: 0 = shifts, 1 = backfire.
var _players: Array[AudioStreamPlayer3D] = []
var _gain := [0.0, 0.0]
var _pcm_cache: Dictionary[AudioStreamWAV, Dictionary] = {}
var _releasing := [false, false]
var _release_elapsed := [0.0, 0.0]


func _ready() -> void:
	_audio = get_parent() as EngineAudio
	_car = _audio.get_parent() as Car
	process_physics_priority = _car.process_physics_priority + 1


func _physics_process(delta: float) -> void:
	if not _audio._running:
		_reset_state()
		_fade_voices()
		return

	var engine: CarEngine = _car.engine
	var rpm := _car.engine_rpm
	var throttle := _car.throttle_position
	var gear := _car.transmission_gear
	var shifting := _car.is_shifting()
	var moving := _car.get_forward_speed() >= MIN_FORWARD_SPEED
	var rpm_ratio := rpm / _car.engine_redline_rpm
	_cooldown = maxf(0.0, _cooldown - delta)
	if not _primed:
		_last_gear = gear
		_last_rpm = rpm
		_primed = true
		return

	var gear_changed := gear != _last_gear
	if gear_changed and gear > 0 and _last_gear > 0 and moving and shifting and rpm > _car.engine_idle_rpm:
		if gear > _last_gear:
			_play(0, &"shift_up", shift_up, SHIFT_LEVEL)
		else:
			_play(0, &"shift_down", shift_down, SHIFT_LEVEL)

	# Charge on sustained cylinder air load, not pedal alone. Fuel cut and the
	# limiter cannot charge it. A shift, stop or direction change cancels it.
	var valid_run := moving and gear > 0 and not shifting and not gear_changed and not (engine.is_limiting() or _car.limiter_active_this_tick) and rpm > _car.engine_idle_rpm
	var rpm_ok := rpm_ratio >= BACKFIRE_MIN_RPM and rpm_ratio <= BACKFIRE_MAX_RPM
	if not valid_run or not rpm_ok:
		_clear_charge()
	else:
		var loaded := throttle >= BACKFIRE_MIN_THROTTLE and engine.manifold_pressure / CarEngine.AMBIENT_PRESSURE >= BACKFIRE_MIN_MANIFOLD_LOAD and not engine.fuel_cut
		if loaded:
			_charge = minf(_charge + delta, BACKFIRE_CHARGE_SECONDS)
			if _charge >= BACKFIRE_CHARGE_SECONDS:
				_armed = true
			_release_left = BACKFIRE_RELEASE_SECONDS
		elif _armed:
			_release_left -= delta
			if _release_left <= 0.0:
				_clear_charge()
			elif throttle <= RELEASE_THROTTLE and engine.fuel_cut and rpm < _last_rpm:
				if _cooldown <= 0.0 and _play(1, &"backfire", backfire, BACKFIRE_LEVEL):
					_cooldown = BACKFIRE_COOLDOWN_SECONDS
				_clear_charge()
		else:
			_charge = 0.0

	_last_gear = gear
	_last_rpm = rpm


## Fades out the shots that _fade_voices() cut short.
func _process(delta: float) -> void:
	for i in _players.size():
		if not _releasing[i]:
			continue
		_release_elapsed[i] += delta
		if _release_elapsed[i] >= INTERRUPT_FADE_SECONDS:
			_players[i].stop()
			_players[i].stream = null
			_releasing[i] = false
		else:
			EngineAudio.set_gain(_players[i], _gain[i] * (1.0 - _release_elapsed[i] / INTERRUPT_FADE_SECONDS))


## Plays the next playable sample of a bank on a voice; false if it could not.
func _play(slot: int, kind: StringName, streams: Array[AudioStreamWAV], level: float) -> bool:
	if _players.is_empty():
		for i in 2:
			_players.append(EngineAudio.add_voice(self))
	var player := _players[slot]
	# Never steal a voice mid-waveform; a new shift/backfire may be omitted.
	if player.playing:
		return false
	var first: int = _bank_positions.get(kind, 0)
	for offset in streams.size():
		var index: int = (first + offset) % streams.size()
		var prepared := _prepare_pcm(streams[index])
		if prepared.is_empty():
			continue
		_bank_positions[kind] = (index + 1) % streams.size()
		_releasing[slot] = false
		_gain[slot] = EFFECT_HEADROOM * prepared.gain * level * EngineAudio.VOLUME
		player.stream = prepared.stream
		EngineAudio.set_gain(player, _gain[slot])
		player.play()
		effect_started.emit(kind, streams[index])
		return true
	return false


## The playback copy of a sample (faded in and out, never looping) and the gain
## that brings its peak to full scale: {"stream", "gain"}, or empty if it cannot
## be played. Cached: the scan takes a while.
func _prepare_pcm(source: AudioStreamWAV) -> Dictionary:
	if source == null or not EngineAudio._is_pcm(source):
		return {}
	if _pcm_cache.has(source):
		return _pcm_cache[source]
	var data := source.data
	var bytes_per_sample := 1 if source.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var channels := 2 if source.stereo else 1
	var frame_bytes := bytes_per_sample * channels
	var frames := floori(float(data.size()) / frame_bytes)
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
	var result := {"stream": stream, "gain": EngineAudio.normalization_gain(float(peak) / (128.0 if bytes_per_sample == 1 else 32768.0))}
	_pcm_cache[source] = result
	return result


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
