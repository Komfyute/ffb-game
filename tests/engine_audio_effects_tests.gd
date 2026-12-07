extends SceneTree
## Shift and backfire one-shots: when they trigger, how their samples are
## prepared, and their level in the mix (captured from the mixer).
## Run in real time: godot --headless -s res://tests/engine_audio_effects_tests.gd

const DT := 1.0 / 60.0

var errors: Array[String] = []
var events: Array = []
var car: Car
var audio: EngineAudio
var effects: EngineAudioEffects
var sample_a: AudioStreamWAV
var sample_b: AudioStreamWAV


func _initialize() -> void:
	# The audio mixer runs in real time; with --fixed-fps the game clock races
	# ahead of it and the captured buffers come back empty.
	if OS.get_cmdline_args().has("--fixed-fps"):
		printerr("FAIL: run audio tests in real time, without --fixed-fps")
		quit(1)
		return
	_run.call_deferred()


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	car = load("res://scenes/car/car.tscn").instantiate()
	# The car's own effects node is replaced by one with test samples below.
	var default_effects := car.get_node("EngineAudio/Effects")
	default_effects.get_parent().remove_child(default_effects)
	default_effects.free()
	car.freeze = true
	world.add_child(car)
	car.set_physics_process(false)
	audio = car.get_node("EngineAudio")
	await process_frame
	await process_frame
	_check(audio._running and car.engine != null, "Real Car/EngineAudio did not start")
	# Keep EngineAudio logically running but isolate the one-shots in capture.
	_silence_engine()
	sample_a = _sample(440.0)
	sample_b = _sample(660.0)
	sample_a.loop_mode = AudioStreamWAV.LOOP_FORWARD
	effects = EngineAudioEffects.new()
	effects.shift_up = [null, sample_a, sample_b]
	effects.shift_down = [sample_b]
	effects.backfire = [sample_a, sample_b]
	audio.add_child(effects)
	effects.set_physics_process(false)
	effects.set_process(false)
	effects.effect_started.connect(func(kind: StringName, stream: AudioStreamWAV): events.append([kind, stream]))
	_test_pcm_processing()
	car.engine_rpm = 4500.0
	car.linear_velocity = Vector3(0, 0, -15)
	car.throttle_position = 1.0
	car.engine.manifold_pressure = CarEngine.AMBIENT_PRESSURE * 0.8
	_tick()
	_check(events.is_empty(), "Startup must prime without an event")

	# Use the real automatic transmission, including its shift timer.
	_set_output_rpm(2200.0)
	car._shift_load = 1.0
	car._update_transmission(DT)
	_check(car.transmission_gear == 2 and car.is_shifting(), "Real transmission did not upshift")
	_tick()
	_check(_count(&"shift_up") == 1 and events.back()[1] == sample_a, "Real upshift/first deterministic sample missed")
	_check(effects._players[0].get_parent() == effects and effects._players[0].unit_size == 1.0, "Effect is not spatially attached")
	_check((effects._players[0].stream as AudioStreamWAV).loop_mode == AudioStreamWAV.LOOP_DISABLED and sample_a.loop_mode == AudioStreamWAV.LOOP_FORWARD, "Looping source was not safely copied")
	_check(not effects._play(0, &"shift_up", effects.shift_up, 1.0), "An active voice must not be stolen")
	for i in 30:
		_tick()
	_check(_count(&"shift_up") == 1, "A held shift retriggered")
	_end_shots()
	car._shift_timer = 0.0
	car._shift_cooldown_timer = 0.0
	_set_output_rpm(900.0)
	car._update_transmission(DT)
	_check(car.transmission_gear == 1 and car.is_shifting(), "Real transmission did not downshift")
	_tick()
	_check(_count(&"shift_down") == 1, "Real downshift missed")
	_end_shots()
	car._shift_timer = 0.0
	car._shift_cooldown_timer = 0.0
	_set_output_rpm(2200.0)
	car._update_transmission(DT)
	_tick()
	_check(_count(&"shift_up") == 2 and events.back()[1] == sample_b, "Up samples must advance deterministically")
	_end_shots()

	# Direction transitions, stationary changes and unaccompanied changes are not shifts.
	var before := events.size()
	car._direction = -1
	car._update_transmission(DT)
	_tick()
	car._direction = 1
	car._shift_timer = 0.0
	car._shift_cooldown_timer = 1.0
	car._update_transmission(DT)
	_tick()
	car.linear_velocity = Vector3.ZERO
	car.transmission_gear = 3
	car._shift_timer = 0.2
	_tick()
	car.linear_velocity = Vector3(0, 0, -15)
	car._shift_timer = 0.0
	car.transmission_gear = 2
	_tick()
	car._shift_timer = 0.2
	car.engine_rpm = car.engine_idle_rpm
	car.transmission_gear = 1
	_tick()
	car.engine_rpm = 4500.0
	car.linear_velocity = Vector3(0, 0, 15)
	car.transmission_gear = 2
	_tick()
	car.linear_velocity = Vector3(0, 0, -15)
	_check(events.size() == before, "Reverse, stop, idle or non-shift triggered an effect")

	# Charge from real manifold load, then gradually close throttle and enter
	# overrun fuel cut through CarEngine.torque, with falling RPM.
	car._shift_timer = 0.0
	car.engine_rpm = 4500.0
	car.engine.fuel_cut = false
	car.engine.manifold_pressure = CarEngine.AMBIENT_PRESSURE * 0.8
	car.throttle_position = 1.0
	_tick()
	for i in 12:
		_tick()
	car.throttle_position = 0.25
	car.engine_rpm = 4490.0
	_tick()
	car.throttle_position = 0.0
	car.engine_rpm = 4480.0
	car.engine.torque(DT, car.engine_rpm * TAU / 60.0, 0.0)
	_tick()
	_check(car.engine.fuel_cut and _count(&"backfire") == 1 and events.back()[1] == sample_a, "Loaded overrun fuel-cut release missed")
	for i in 100:
		car.engine_rpm -= 2.0
		_tick()
	_check(_count(&"backfire") == 1, "Sustained overrun repeated backfire")
	_end_shots()

	# Insufficient load, brief load, RPM/idle and shift transitions cannot arm.
	var backfires := _count(&"backfire")
	_charge(1.0, 0.2, 20)
	_release()
	_charge(1.0, 0.8, 3)
	_release()
	_charge(1.0, 0.8, 12)
	car._shift_timer = 0.2
	_release()
	car._shift_timer = 0.0
	_release()
	car.engine_rpm = car.engine_idle_rpm
	_tick()
	_check(_count(&"backfire") == backfires, "Brief/low-load, shift or idle caused backfire")
	_charge(1.0, 0.8, 12)
	car.throttle_position = 0.0
	car.engine_rpm -= 10.0
	_tick()
	_check(_count(&"backfire") == backfires, "Release without fuel cut caused backfire")
	car.engine.torque(DT, car.engine_rpm * TAU / 60.0, 0.0)
	car.engine_rpm += 10.0
	_tick()
	_check(_count(&"backfire") == backfires, "Rising RPM caused backfire")
	car._shift_timer = 0.2
	_tick()
	car._shift_timer = 0.0
	car.engine.torque(DT, car.engine_redline_rpm * TAU / 60.0, 1.0)
	# Stay inside the backfire RPM window so only the limiter blocks the charge.
	car.engine_rpm = car.engine_redline_rpm * 0.9
	car.throttle_position = 1.0
	car.engine.manifold_pressure = CarEngine.AMBIENT_PRESSURE * 0.8
	for i in 12:
		_tick()
	_check(not effects._armed, "Limiter cut incorrectly charged backfire")
	car.engine.torque(DT, 4500.0 * TAU / 60.0, 1.0)

	# Cooldown suppresses a second complete loaded release, then permits one.
	_charge(1.0, 0.8, 12)
	_release()
	_check(_count(&"backfire") == backfires + 1 and events.back()[1] == sample_b, "Second valid backfire/sample missed")
	_end_shots()
	_charge(1.0, 0.8, 12)
	_release()
	_check(_count(&"backfire") == backfires + 1, "Cooldown did not suppress release")
	for i in 70:
		_tick()
	_charge(1.0, 0.8, 12)
	_release()
	_check(_count(&"backfire") == backfires + 2 and events.back()[1] == sample_a, "Cooldown did not expire or round-robin changed")
	_end_shots()

	# Missing streams, bank replacement and an audio restart all prime rather
	# than synthesizing transitions.
	before = events.size()
	effects.shift_up = [null]
	car.transmission_gear = 2
	car._shift_timer = 0.2
	_tick()
	_check(events.size() == before, "Null sample should be optional")
	effects.shift_up = [sample_a]
	audio.stop_audio()
	_tick()
	car.transmission_gear = 3
	_check(audio.start_audio(), "Engine audio failed to restart")
	_silence_engine()
	_tick()
	_check(events.size() == before, "Engine restart synthesized a shift")
	effects.shift_up = []
	effects.shift_down = []
	effects.backfire = []
	car.transmission_gear = 6
	_tick()
	_check(events.size() == before, "Bank replacement synthesized a shift")

	# A pending release cannot leak through a pause/reconnection or timeout.
	effects.backfire = [sample_a]
	car._shift_timer = 0.0
	_charge(1.0, 0.8, 12)
	audio.stop_audio()
	_tick()
	_check(audio.start_audio(), "Engine audio failed to restart after charge")
	_silence_engine()
	_release()
	_check(events.size() == before, "Backfire charge survived audio restart")
	_charge(1.0, 0.8, 12)
	car.throttle_position = 0.25
	for i in 60:
		car.engine_rpm -= 1.0
		_tick()
	_release()
	_check(events.size() == before, "Expired backfire charge triggered")

	await _test_output(world)
	world.queue_free()
	await create_timer(0.2).timeout
	if errors.is_empty():
		print("Engine audio effects tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


func _test_output(world: Node3D) -> void:
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.global_position = audio.global_position + Vector3(0, 0, 0.1)
	camera.make_current()
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 1.0
	var index := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0, capture)
	_end_shots()
	await create_timer(0.2).timeout
	effects.shift_up = [sample_a]
	car.engine_rpm = 4500.0
	car._shift_timer = 0.2
	car.transmission_gear = 2
	_tick()
	car.transmission_gear = 3
	_tick()
	effects.set_process(true)
	capture.clear_buffer()
	await create_timer(0.16).timeout
	var near := _peak(capture.get_buffer(capture.get_frames_available()))
	await create_timer(0.2).timeout
	camera.global_position = audio.global_position + Vector3(0, 0, 100)
	car.transmission_gear = 4
	_tick()
	capture.clear_buffer()
	await create_timer(0.16).timeout
	var far := _peak(capture.get_buffer(capture.get_frames_available()))
	camera.global_position = audio.global_position + Vector3(0, 0, 0.1)
	_check(near > 0.001 and near < 0.2 and far < near * 0.15, "3D capture/headroom failed: near %f far %f" % [near, far])
	await create_timer(0.2).timeout

	# Correlated full-scale engine and both one-shots exercise the shared budget.
	audio.stop_audio()
	var engine_profile := EngineAudioProfile.new()
	engine_profile.acceleration = _sample(440.0, 1.0)
	engine_profile.deceleration = engine_profile.acceleration
	audio.profile = engine_profile
	car.throttle_position = 1.0
	_check(audio.start_audio(), "Full-scale engine failed to start")
	audio.set_process(true)
	await create_timer(0.2).timeout
	effects._play(0, &"shift_up", [sample_a], 1.0)
	effects._play(1, &"backfire", [sample_a], 1.0)
	capture.clear_buffer()
	await create_timer(0.16).timeout
	var mixed := _peak(capture.get_buffer(capture.get_frames_available()))
	_check(mixed > near and mixed < 0.9, "Full-scale engine/effect mix exceeded headroom: %f" % mixed)

	# Losing the source begins a short release rather than stealing a voice.
	_check(effects._players[0].playing, "Expected an active effect voice")
	audio.stop_audio()
	_tick()
	_check(effects._releasing[0] and effects._players[0].playing, "Source loss did not fade the active voice")
	await create_timer(0.1).timeout
	_check(not effects._players[0].playing, "Released voice did not stop")

	# Square waves stress full-scale interpolation overshoot. Both quiet effects
	# require the maximum 8x normalization and may overlap the engine.
	var theoretical := db_to_linear(EngineAudio.MAX_3D_DB) * (audio.HEADROOM + 2.0 * effects.EFFECT_HEADROOM)
	_check(theoretical < 0.9, "Engine and effect budgets exceed the near-field cap")
	engine_profile.acceleration = _square(1.0, 32767, true)
	engine_profile.deceleration = engine_profile.acceleration
	_check(audio.start_audio(), "Square-wave engine failed to start")
	await create_timer(0.25).timeout
	var quiet_square := _square(0.8, 4096, true)
	var square_bank: Array[AudioStreamWAV] = [quiet_square]
	capture.clear_buffer()
	_check(effects._play(0, &"square_shift", square_bank, 1.0), "Square shift failed")
	_check(effects._play(1, &"square_backfire", square_bank, 1.0), "Square backfire failed")
	var full_gain: float = EngineAudioEffects.EFFECT_HEADROOM * EngineAudio.MAX_NORMALIZATION_GAIN * EngineAudio.VOLUME
	_check(is_equal_approx(effects._gain[0], full_gain) and is_equal_approx(effects._gain[1], full_gain), "Square effects not normalized to maximum")
	await create_timer(0.5).timeout
	var square_mix := _peak(capture.get_buffer(capture.get_frames_available()))
	_check(square_mix > 0.3 and square_mix < 0.9, "Full-scale simultaneous square mix clipped or was silent: %f" % square_mix)
	audio.stop_audio()
	_end_shots()
	print("Effects capture peaks: near ", near, ", far ", far, ", mixed ", mixed, ", square mix ", square_mix, ", theoretical cap ", theoretical)
	AudioServer.remove_bus_effect(0, index)


func _test_pcm_processing() -> void:
	var eight := AudioStreamWAV.new()
	eight.format = AudioStreamWAV.FORMAT_8_BITS
	eight.mix_rate = 1000
	eight.stereo = true
	var data := PackedByteArray()
	data.resize(200)
	for frame in 100:
		data.encode_s8(frame * 2, 16)
		data.encode_s8(frame * 2 + 1, -64)
	eight.data = data
	var prepared := effects._prepare_pcm(eight)
	var output: PackedByteArray = prepared.stream.data
	_check(is_equal_approx(prepared.gain, 2.0), "8-bit stereo peak normalization failed")
	_check(output.decode_s8(1) == 0 and output.decode_s8(9) == -64 and output.decode_s8(199) == 0, "PCM fades are not sample-accurate")
	_check(eight.data == data, "PCM processing changed the source")
	_check(effects._prepare_pcm(eight).stream == prepared.stream, "PCM playback copy was not cached")
	var sixteen := AudioStreamWAV.new()
	sixteen.format = AudioStreamWAV.FORMAT_16_BITS
	sixteen.mix_rate = 1000
	sixteen.stereo = true
	data.resize(400)
	for frame in 100:
		data.encode_s16(frame * 4, 100)
		data.encode_s16(frame * 4 + 2, -16384)
	sixteen.data = data
	_check(is_equal_approx(effects._prepare_pcm(sixteen).gain, 2.0), "16-bit stereo negative peak normalization failed")
	data.fill(0)
	sixteen = sixteen.duplicate() as AudioStreamWAV
	sixteen.data = data
	_check(is_equal_approx(effects._prepare_pcm(sixteen).gain, 1.0), "Silent PCM normalization is unsafe")
	data.encode_s16(42, 1)
	sixteen = sixteen.duplicate() as AudioStreamWAV
	sixteen.data = data
	_check(is_equal_approx(effects._prepare_pcm(sixteen).gain, 8.0), "Quiet PCM normalization was not capped")
	var compressed := AudioStreamWAV.new()
	compressed.format = AudioStreamWAV.FORMAT_IMA_ADPCM
	compressed.mix_rate = 1000
	var compressed_data := PackedByteArray()
	compressed_data.resize(500)
	compressed.data = compressed_data
	var compressed_bank: Array[AudioStreamWAV] = [compressed]
	# (Reported with push_warning: expected in the output.)
	_check(not effects._play(0, &"shift_up", compressed_bank, 1.0), "Compressed WAV data must not be played as PCM")


func _silence_engine() -> void:
	audio.set_process(false)
	for player in audio._players:
		player.stop()
	audio._idle_player.stop()
	audio._limiter_player.stop()


func _charge(throttle: float, manifold_load: float, ticks: int) -> void:
	car.engine_rpm = 4500.0
	car.throttle_position = throttle
	car.engine.fuel_cut = false
	car.engine.manifold_pressure = CarEngine.AMBIENT_PRESSURE * manifold_load
	for i in ticks:
		_tick()


func _release() -> void:
	car.throttle_position = 0.0
	car.engine_rpm -= 10.0
	car.engine.torque(DT, car.engine_rpm * TAU / 60.0, 0.0)
	_tick()


func _tick() -> void:
	effects._physics_process(DT)


func _end_shots() -> void:
	for i in effects._players.size():
		effects._players[i].stop()
		effects._releasing[i] = false


func _set_output_rpm(rpm: float) -> void:
	car.drivetrain._speed[Drivetrain.OUTPUT] = rpm * TAU / 60.0


func _count(kind: StringName) -> int:
	var count := 0
	for event in events:
		if event[0] == kind:
			count += 1
	return count


func _sample(frequency: float, seconds: float = 0.25) -> AudioStreamWAV:
	var result := AudioStreamWAV.new()
	result.format = AudioStreamWAV.FORMAT_16_BITS
	result.mix_rate = 22050
	var frames := roundi(result.mix_rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		data.encode_s16(i * 2, roundi(32767.0 * sin(TAU * frequency * i / 22050.0)))
	result.data = data
	result.loop_begin = 0
	result.loop_end = frames
	return result


func _square(seconds: float, amplitude: int, stereo: bool) -> AudioStreamWAV:
	var result := AudioStreamWAV.new()
	result.format = AudioStreamWAV.FORMAT_16_BITS
	result.mix_rate = 22050
	result.stereo = stereo
	var channels := 2 if stereo else 1
	var frames := roundi(result.mix_rate * seconds)
	var data := PackedByteArray()
	data.resize(frames * channels * 2)
	for frame in frames:
		var sample := amplitude if sin(TAU * 440.0 * frame / result.mix_rate) >= 0.0 else -amplitude
		for channel in channels:
			data.encode_s16((frame * channels + channel) * 2, sample)
	result.data = data
	return result


func _peak(samples: PackedVector2Array) -> float:
	var peak := 0.0
	for sample in samples:
		peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
	return peak


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)
