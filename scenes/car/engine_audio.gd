class_name EngineAudio
extends Node3D
## Engine sound: crossfaded grains of an accelerating and a decelerating RPM
## sweep, with optional idle and rev-limiter loops. A child of the Car, placed
## at the engine; it only reads the car.


const GRAIN_FADE_SECONDS := 0.15
const LOAD_FADE_SECONDS := 0.09
const LOOP_FADE_SECONDS := 0.09
## Overlap merged across a loop seam so the sample repeats without a click.
const LOOP_SEAM_SECONDS := 0.02
## Keep brief limiter cuts audible even when they occur between rendered frames.
const LIMITER_HOLD_SECONDS := 0.15
# Both fades are linear, so their combined gain never exceeds this budget.
# Leave room for near-field spatialization and other sounds on the output bus.
const HEADROOM := 0.4
## Near-field boost allowed above a voice's own gain (see set_gain).
const MAX_3D_DB := 3.0
## Quiet recordings are peak-normalized by at most this factor.
const MAX_NORMALIZATION_GAIN := 8.0
const MIN_RECORDING_SECONDS := GRAIN_FADE_SECONDS * 3.0
## RPM/redline above the car's idle RPM over which idle fades into ACC/DCC.
const IDLE_FADE_RANGE := 0.08
## Throttle at or below this plays the deceleration recording.
const OVERRUN_THROTTLE := 0.05
## Level of the engine, effect and skid voices; 1.0 uses their full headroom.
const VOLUME := 0.8

@export var profile: EngineAudioProfile

var _rpm_position: float = 0.0
var _throttle: float = 0.0
var _dcc_mix: float = 1.0
var _phase: float = 0.0
var _outgoing: int = 0
var _players: Array[AudioStreamPlayer3D] = []
var _normalization_gain: float = 1.0
var _idle_player: AudioStreamPlayer3D
var _limiter_player: AudioStreamPlayer3D
var _idle_mix: float = 0.0
var _limiter_mix: float = 0.0
var _idle_rpm_ratio: float = 0.0
var _limiting: bool = false
var _limiter_hold: float = 0.0
var _running: bool = false
var _car: Car


## Returns false if either recording is missing, unsupported, or too short.
func start_audio() -> bool:
	if profile == null:
		push_warning("EngineAudio requires a recording profile.")
		return false
	var acc := profile.acceleration
	var dcc := profile.deceleration
	if acc == null or dcc == null or not _is_pcm(acc) or not _is_pcm(dcc):
		push_warning("EngineAudio requires both ACC and DCC PCM WAV recordings.")
		return false
	if acc.get_length() < MIN_RECORDING_SECONDS or dcc.get_length() < MIN_RECORDING_SECONDS:
		push_warning("EngineAudio recordings must each be at least %.2f seconds long." % MIN_RECORDING_SECONDS)
		return false

	var idle := make_loop(profile.idle)
	var limiter := make_loop(profile.limiter)
	# A single gain preserves relative levels and bounds every complementary fade.
	var peak := maxf(pcm_peak(acc), pcm_peak(dcc))
	for loop in [idle, limiter]:
		if loop != null:
			peak = maxf(peak, pcm_peak(loop))
	_normalization_gain = normalization_gain(peak)
	# Do not change loop settings on the profile's shared resources.
	var streams: Array[AudioStreamWAV] = [acc.duplicate(), dcc.duplicate()]
	for stream in streams:
		stream.loop_mode = AudioStreamWAV.LOOP_DISABLED
	if _players.is_empty():
		for i in 4:
			_players.append(add_voice(self))
		_idle_player = add_voice(self)
		_limiter_player = add_voice(self)
	for i in 4:
		_players[i].stream = streams[i >> 1]
		set_gain(_players[i], 0.0)

	_idle_player.stream = idle
	_limiter_player.stream = limiter
	for player in [_idle_player, _limiter_player]:
		set_gain(player, 0.0)
		if player.stream != null:
			player.play()
	_phase = 0.0
	_outgoing = 0
	_dcc_mix = 1.0 if _throttle <= OVERRUN_THROTTLE else 0.0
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


func _ready() -> void:
	set_process(false)
	_car = get_parent() as Car
	process_physics_priority = _car.process_physics_priority + 1
	call_deferred("_start_for_car")


func _start_for_car() -> void:
	if is_inside_tree():
		_update_inputs()
		start_audio()


func _update_inputs() -> void:
	var redline := _car.engine_redline_rpm
	_rpm_position = clampf(_car.engine_rpm / redline, 0.0, 1.0)
	_throttle = _car.throttle_position
	_idle_rpm_ratio = _car.engine_idle_rpm / redline
	# Overrun fuel cut and RPM near redline are not the rev limiter.
	_limiting = _car.engine.is_limiting() or _limiter_hold > 0.0


func _physics_process(_delta: float) -> void:
	if _running and _car.limiter_active_this_tick:
		_limiter_hold = LIMITER_HOLD_SECONDS


func _process(delta: float) -> void:
	if not _running:
		return
	_update_inputs()
	_limiter_hold = maxf(_limiter_hold - delta, 0.0)
	_dcc_mix = move_toward(_dcc_mix, 1.0 if _throttle <= OVERRUN_THROTTLE else 0.0, delta / LOAD_FADE_SECONDS)
	_idle_mix = move_toward(_idle_mix, _idle_target(), delta / LOOP_FADE_SECONDS)
	_limiter_mix = move_toward(_limiter_mix, 1.0 if _limiter_player.stream != null and _limiting else 0.0, delta / LOOP_FADE_SECONDS)
	_phase += delta / GRAIN_FADE_SECONDS
	if _phase >= 1.0:
		# After a late frame, restart once rather than issuing a burst of seeks.
		_phase = fmod(_phase, 1.0)
		var restart := _outgoing
		_outgoing = 1 - _outgoing
		for voice in 2:
			set_gain(_players[voice * 2 + restart], 0.0)
			_launch_grain(voice, restart)
	_apply_gains()


func _apply_gains() -> void:
	# A stalled engine falls silent as it stops turning.
	var turning := smoothstep(0.0, _idle_rpm_ratio * CarEngine.STALL_SPEED, _rpm_position)
	var gain := HEADROOM * _normalization_gain * VOLUME * turning
	# Limiter has priority over idle, even when both fades overlap.
	var idle_weight := _idle_mix * (1.0 - _limiter_mix)
	var engine_weight := (1.0 - _idle_mix) * (1.0 - _limiter_mix)
	for voice in 2:
		var voice_gain := _dcc_mix if voice == 1 else 1.0 - _dcc_mix
		set_gain(_players[voice * 2 + _outgoing], gain * engine_weight * voice_gain * (1.0 - _phase))
		set_gain(_players[voice * 2 + 1 - _outgoing], gain * engine_weight * voice_gain * _phase)
	set_gain(_idle_player, gain * idle_weight)
	set_gain(_limiter_player, gain * _limiter_mix)


func _idle_target() -> float:
	if _idle_player.stream == null:
		return 0.0
	return 1.0 - smoothstep(_idle_rpm_ratio, _idle_rpm_ratio + IDLE_FADE_RANGE, _rpm_position)


func _launch_grain(voice: int, slot: int) -> void:
	var player := _players[voice * 2 + slot]
	var length := player.stream.get_length()
	# ACC sweeps low to high RPM over its length, DCC high to low.
	var target := (_rpm_position if voice == 0 else 1.0 - _rpm_position) * length
	# The new grain must last until its next fade-out completes.
	var start := clampf(target - GRAIN_FADE_SECONDS, 0.0, length - GRAIN_FADE_SECONDS * 2.0)
	player.play(start)


# The helpers below are shared with the effects and skid voices under this node.

## A spatial voice with a 1 m reference distance that never overlaps itself.
static func add_voice(parent: Node) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.unit_size = 1.0
	player.max_polyphony = 1
	parent.add_child(player)
	return player


static func set_gain(player: AudioStreamPlayer3D, gain: float) -> void:
	# Godot caps the sum of attenuation and volume at max_db. Move the cap
	# with the fade so close sources cannot bypass their crossfade gains.
	player.max_db = MAX_3D_DB + linear_to_db(gain) if gain > 0.0 else -80.0
	player.volume_linear = gain


## Gain that brings a recording with this peak (0..1) to full scale.
static func normalization_gain(peak: float) -> float:
	return minf(1.0 / peak, MAX_NORMALIZATION_GAIN) if peak > 0.0 else 1.0


## Gapless looping copy of a PCM recording, or null if it cannot be looped.
## Preserve valid imported loop markers without changing the shared resource.
## Overlap the tail and head in PCM so even unmatched endpoints loop smoothly.
static func make_loop(recording: AudioStreamWAV) -> AudioStreamWAV:
	if recording == null or not _is_pcm(recording) or recording.mix_rate <= 0:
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
		push_warning("EngineAudio loop needs at least four PCM frames.")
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


static func _is_pcm(recording: AudioStreamWAV) -> bool:
	if recording.format == AudioStreamWAV.FORMAT_8_BITS or recording.format == AudioStreamWAV.FORMAT_16_BITS:
		return true
	push_warning("EngineAudio requires uncompressed 8-bit or 16-bit PCM WAV data.")
	return false


## Scanning a recording in GDScript takes a while and every level load starts
## the same ones, so peaks are cached by their sample data.
static var _peak_cache: Dictionary = {}


## Peak sample (0..1) of 8- or 16-bit PCM, both channels.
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
