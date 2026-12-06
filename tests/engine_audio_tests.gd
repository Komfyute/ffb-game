extends SceneTree
## Run with: godot --headless -s res://tests/engine_audio_tests.gd


class TestLimiterEngine extends CarEngine:
	var limiting := false

	func is_limiting() -> bool:
		return limiting


func _initialize() -> void:
	# The audio mixer runs in real time; with --fixed-fps the game clock races
	# ahead of it and the captured buffers come back empty.
	if OS.get_cmdline_args().has("--fixed-fps"):
		printerr("FAIL: run audio tests in real time, without --fixed-fps")
		quit(1)
		return
	_run.call_deferred()


func _run() -> void:
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 2.0
	var capture_index := AudioServer.get_bus_effect_count(0)
	AudioServer.add_bus_effect(0, capture)
	var world := Node3D.new()
	root.add_child(world)
	var car: Car = load("res://scenes/car/car.tscn").instantiate()
	var default_effects := car.get_node_or_null("EngineAudio/Effects")
	if default_effects != null:
		default_effects.get_parent().remove_child(default_effects)
		default_effects.free()
	car.freeze = true
	world.add_child(car)
	car.set_physics_process(false)
	await create_timer(0.8).timeout

	var audio: EngineAudio = car.get_node("EngineAudio")
	var errors: Array[String] = []
	_check(audio._running, "Engine audio did not start", errors)
	# Keep the original ACC/DCC regression independent of optional default loops.
	var original_profile := audio.profile
	audio.stop_audio()
	var grain_profile := original_profile.duplicate() as EngineAudioProfile
	grain_profile.idle = null
	grain_profile.limiter = null
	audio.profile = grain_profile
	_check(audio.start_audio(), "ACC/DCC-only profile did not start", errors)
	await create_timer(0.3).timeout
	_check(audio._players.size() == 4, "Expected four 3D audio voices", errors)
	for player in audio._players:
		_check(player.get_parent() == audio and is_equal_approx(player.unit_size, 1.0) and player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE, "Engine 3D placement or attenuation changed", errors)
	_check(is_equal_approx(audio._rpm_position, car.engine_rpm / car.engine_redline_rpm), "Idle RPM was not read", errors)
	_check(audio._dcc_mix > 0.99, "Idle must use the deceleration recording", errors)
	var scan_start := Time.get_ticks_msec()
	var acc_peak := audio._recording_peak(audio.profile.acceleration)
	var dcc_peak := audio._recording_peak(audio.profile.deceleration)
	var scan_ms := Time.get_ticks_msec() - scan_start
	_check(acc_peak > dcc_peak and is_equal_approx(audio._normalization_gain, 1.0 / acc_peak), "Both recordings must share the louder recording's normalization", errors)
	var samples := capture.get_buffer(capture.get_frames_available())
	var peak := 0.0
	for sample in samples:
		peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
	_check(not samples.is_empty() and peak > 0.1, "Default engine output is too quiet (peak: %f)" % peak, errors)
	_check(audio._normalization_gain > 4.0 and audio._normalization_gain < 5.0, "WAV peak normalization was not applied", errors)

	# Compare actual output at the same position and RPM, after mixer ramps settle.
	audio.volume = 0.2
	var quiet := await _capture_stats(capture, 0.5)
	audio.volume = 0.8
	var loud := await _capture_stats(capture, 0.5)
	_check(quiet[1] > 0.0001 and loud[1] > quiet[1] * 3.3 and loud[1] < quiet[1] * 4.7, "Live volume did not scale captured RMS: quiet %f, loud %f" % [quiet[1], loud[1]], errors)
	audio.volume = 0.0
	var muted := await _capture_stats(capture, 0.3)
	_check(muted[0] < 0.00001, "Zero volume did not mute engine audio", errors)
	audio.volume = 2.0
	_check(audio.volume == 1.0, "Volume was not clamped to the safe range", errors)
	audio.volume = NAN
	_check(audio.volume == 1.0, "Non-finite volume must be ignored", errors)
	audio.volume = 0.8

	var camera: Camera3D = car.get_node("Camera3D")
	# The listener is placed by hand here: stop the driver's head motion.
	camera.set_physics_process(false)
	camera.position = Vector3(0.0, 1.0, 100.0)
	await create_timer(0.3).timeout
	capture.clear_buffer()
	await create_timer(0.5).timeout
	var far_samples := capture.get_buffer(capture.get_frames_available())
	var far_peak := 0.0
	for sample in far_samples:
		far_peak = maxf(far_peak, maxf(absf(sample.x), absf(sample.y)))
	_check(not far_samples.is_empty() and far_peak < peak * 0.1, "3D audio did not attenuate with distance (near: %f, far: %f)" % [peak, far_peak], errors)

	car.engine_rpm = car.engine_redline_rpm * 0.7
	car.throttle_position = 1.0
	await create_timer(0.3).timeout
	_check(is_equal_approx(audio._rpm_position, 0.7), "RPM changes were not read", errors)
	_check(audio._dcc_mix < 0.01, "Throttle did not select the acceleration recording", errors)

	car.throttle_position = 0.0
	await create_timer(0.3).timeout
	_check(audio._dcc_mix > 0.99, "Throttle release did not select the deceleration recording", errors)

	# Exercise both real recordings across their RPM range at the closest listener
	# position and maximum engine volume, including throttle transitions.
	camera.position = audio.position + Vector3(0.0, 0.0, 0.1)
	audio.volume = 1.0
	var max_real_peak := 0.0
	for rpm in [0.0, 0.25, 0.5, 0.75, 1.0]:
		car.engine_rpm = car.engine_redline_rpm * rpm
		for throttle in [0.0, 1.0]:
			car.throttle_position = throttle
			var stats := await _capture_stats(capture, 0.25)
			max_real_peak = maxf(max_real_peak, stats[0])
	_check(max_real_peak > 0.01 and max_real_peak < 0.9, "Real WAV near-field peak exceeds headroom or is silent: %f" % max_real_peak, errors)

	# Signed PCM peak detection covers both formats and all stereo samples.
	var eight_bit := AudioStreamWAV.new()
	eight_bit.format = AudioStreamWAV.FORMAT_8_BITS
	eight_bit.stereo = true
	eight_bit.data = PackedByteArray([0, 127, 128, 1])
	_check(is_equal_approx(audio._recording_peak(eight_bit), 1.0), "8-bit stereo PCM peak was not measured correctly", errors)
	var sixteen_bit := AudioStreamWAV.new()
	sixteen_bit.format = AudioStreamWAV.FORMAT_16_BITS
	sixteen_bit.stereo = true
	sixteen_bit.data = PackedByteArray([1, 0, 0, 128])
	_check(is_equal_approx(audio._recording_peak(sixteen_bit), 1.0), "16-bit stereo negative PCM peak was not measured correctly", errors)

	audio.stop_audio()
	_check(not audio._running, "Audio did not stop", errors)
	var replacement := audio.profile.duplicate() as EngineAudioProfile
	replacement.low_rpm_ratio = 0.2
	replacement.high_rpm_ratio = 0.8
	audio.profile = replacement
	_check(audio.start_audio(), "Audio could not restart with a replacement profile", errors)
	_check(is_equal_approx(audio._low_rpm_ratio, 0.2) and is_equal_approx(audio._high_rpm_ratio, 0.8), "Replacement RPM mapping was not applied", errors)
	world.remove_child(car)
	_check(not audio._running, "Audio did not stop when the car left the tree", errors)
	world.add_child(car)
	await create_timer(0.2).timeout
	_check(audio._running, "Audio did not restart when the car re-entered the tree", errors)

	# Full-scale, identical stereo sources stress correlated grain and load fades.
	audio.stop_audio()
	var mono_scale := _full_scale_recording(false)
	var mono_profile := EngineAudioProfile.new()
	mono_profile.acceleration = mono_scale
	mono_profile.deceleration = mono_scale
	audio.profile = mono_profile
	car.engine_rpm = car.engine_redline_rpm * 0.5
	car.throttle_position = 0.0
	_check(audio.start_audio(), "Could not start full-scale mono recordings", errors)
	audio.set_process(false)
	audio._phase = 0.0
	audio._dcc_mix = 1.0
	audio._apply_gains()
	var mono_single := await _capture_stats(capture, 0.2)
	_check(mono_single[0] > 0.1 and mono_single[0] < 0.9, "Full-scale mono near-field peak is unsafe: %f" % mono_single[0], errors)
	audio.stop_audio()
	var full_scale := _full_scale_recording(true)
	_check(audio._recording_peak(full_scale) > 0.99, "16-bit stereo PCM peak was not measured correctly", errors)
	var stress_profile := EngineAudioProfile.new()
	stress_profile.acceleration = full_scale
	stress_profile.deceleration = full_scale
	audio.profile = stress_profile
	car.engine_rpm = car.engine_redline_rpm * 0.5
	car.throttle_position = 0.0
	_check(audio.start_audio(), "Could not start full-scale test recordings", errors)
	var stress_steady := await _capture_stats(capture, 0.4)
	capture.clear_buffer()
	car.throttle_position = 1.0
	await create_timer(0.4).timeout
	var stress := _stats(capture.get_buffer(capture.get_frames_available()))
	_check(stress_steady[0] > 0.1 and stress_steady[0] < 0.9, "Full-scale stereo grain fade exceeded headroom or was silent: %f" % stress_steady[0], errors)
	_check(stress[0] > 0.1 and stress[0] < 0.9, "Full-scale stereo load/grain fade exceeded headroom or was silent: %f" % stress[0], errors)
	audio.volume = 0.25
	var near_quiet := await _capture_stats(capture, 0.4)
	audio.volume = 1.0
	var near_loud := await _capture_stats(capture, 0.4)
	_check(near_quiet[1] > 0.001 and near_loud[1] > near_quiet[1] * 3.0 and near_loud[1] < near_quiet[1] * 5.0, "Near-field max_db cap bypassed volume or fades: %s -> %s" % [near_quiet, near_loud], errors)

	# An abrupt full-scale waveform also exercises resampling overshoot.
	audio.stop_audio()
	var square := _full_scale_recording(true, true)
	stress_profile.acceleration = square
	stress_profile.deceleration = square
	_check(audio.start_audio(), "Could not start full-scale square recordings", errors)
	var square_stats := await _capture_stats(capture, 0.4)
	_check(square_stats[0] > 0.1 and square_stats[0] < 0.9, "Full-scale square grain fade exceeded headroom or was silent: %f" % square_stats[0], errors)

	# Optional loops honor valid markers and splice the end into the beginning.
	var marked := AudioStreamWAV.new()
	marked.format = AudioStreamWAV.FORMAT_8_BITS
	marked.mix_rate = 100
	marked.data = PackedByteArray([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
	marked.loop_mode = AudioStreamWAV.LOOP_FORWARD
	marked.loop_begin = 1
	marked.loop_end = 11
	var marked_loop := audio._make_loop(marked)
	_check(marked_loop != null and marked_loop.loop_begin == 0 and marked_loop.loop_end == 8 and marked_loop.loop_mode == AudioStreamWAV.LOOP_FORWARD, "Loop marker range was not preserved when splicing", errors)
	if marked_loop != null:
		_check(marked_loop.data.decode_s8(0) == 9 and marked_loop.data.decode_s8(1) == 2 and marked_loop.data.decode_s8(7) == 8, "Loop seam was not crossfaded across its markers", errors)
	_check(marked.loop_begin == 1 and marked.loop_end == 11 and marked.data.size() == 12 and marked.data[1] == 1, "Loop preparation modified the shared source", errors)
	marked.loop_end = 100
	var fallback_loop := audio._make_loop(marked)
	_check(fallback_loop != null and fallback_loop.loop_end == 10, "Invalid markers must fall back to the full recording", errors)
	var tiny := AudioStreamWAV.new()
	tiny.format = AudioStreamWAV.FORMAT_8_BITS
	tiny.data = PackedByteArray([0, 1])
	_check(audio._make_loop(tiny) == null, "Too-short optional loop was accepted", errors)

	# Exercise all six spatial voices and the actual captured combined signal.
	audio.stop_audio()
	var loop_profile := EngineAudioProfile.new()
	loop_profile.acceleration = full_scale
	loop_profile.deceleration = full_scale
	loop_profile.idle = full_scale
	loop_profile.limiter = full_scale
	audio.profile = loop_profile
	var real_engine := car.engine
	var test_engine := TestLimiterEngine.new(car)
	car.engine = test_engine
	car.engine_rpm = car.engine_idle_rpm
	car.throttle_position = 0.0
	audio._update_inputs()
	_check(audio.start_audio(), "Could not start profile with optional loops", errors)
	for player in [audio._idle_player, audio._limiter_player]:
		_check(player.get_parent() == audio and player.playing and player.unit_size == 1.0 and player.attenuation_model == AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE, "Optional loop is not a running spatial voice", errors)
	_check(audio._idle_mix > 0.99 and audio._limiter_mix == 0.0, "Idle RPM must select idle without limiter", errors)
	car.engine_rpm = car.engine_idle_rpm + car.engine_redline_rpm * loop_profile.idle_fade_range * 0.5
	audio._update_inputs()
	_check(is_equal_approx(audio._idle_target(), 0.5), "Idle-to-engine RPM crossfade midpoint is incorrect", errors)
	car.engine_rpm = car.engine_idle_rpm
	var idle_stats := await _capture_stats(capture, 0.3)
	_check(idle_stats[0] > 0.1 and idle_stats[0] < 0.9, "Idle loop was silent or clipped: %s" % [idle_stats], errors)

	# Even fuel-cut overrun and RPM above redline do not imply limiting.
	car.engine_rpm = car.engine_redline_rpm * 1.05
	test_engine.fuel_cut = true
	await create_timer(0.25).timeout
	_check(audio._idle_mix < 0.01 and audio._limiter_mix < 0.01, "RPM or overrun fuel cut incorrectly triggered limiter", errors)
	car.throttle_position = 1.0
	await create_timer(0.2).timeout
	_check(audio._dcc_mix < 0.01 and audio._limiter_mix < 0.01, "Throttle must not trigger limiter", errors)
	car.throttle_position = 0.0
	await create_timer(0.2).timeout
	_check(audio._dcc_mix > 0.99 and audio._limiter_mix < 0.01, "Throttle release incorrectly triggered limiter", errors)

	# Limiter status, including below redline, is authoritative. Check every
	# transition step for a complementary sum, including overlapping idle fades.
	audio.set_process(false)
	car.engine_rpm = car.engine_idle_rpm
	test_engine.limiting = true
	for i in 8:
		audio._process(0.015)
		var sum := audio._idle_player.volume_linear + audio._limiter_player.volume_linear
		for player in audio._players:
			sum += player.volume_linear
		_check(sum <= audio.HEADROOM * audio._normalization_gain * audio.volume + 0.0001, "Overlapping fades exceeded the shared gain budget", errors)
	_check(audio._limiter_mix > 0.99 and audio._limiter_player.volume_linear > 0.0, "Actual limiter state did not select limiter loop", errors)
	var limiter_stats := await _capture_stats(capture, 0.3)
	_check(limiter_stats[0] > 0.1 and limiter_stats[0] < 0.9, "Limiter loop was silent or clipped: %s" % [limiter_stats], errors)
	camera.position = audio.position + Vector3(0.0, 0.0, 100.0)
	var loop_far := await _capture_stats(capture, 0.3)
	_check(loop_far[0] < limiter_stats[0] * 0.1, "Limiter loop did not attenuate in 3D", errors)
	camera.position = audio.position + Vector3(0.0, 0.0, 0.1)
	audio.volume = 0.0
	audio._apply_gains()
	var loop_muted := await _capture_stats(capture, 0.2)
	_check(loop_muted[0] < 0.00001, "Volume did not mute optional loops", errors)
	audio.volume = 1.0
	test_engine.limiting = false
	audio._process(0.015)
	_check(audio._limiter_mix > 0.0 and audio._limiter_mix < 1.0, "Limiter release did not fade smoothly", errors)
	car.engine = null
	for i in 8:
		audio._process(0.015)
	_check(audio._limiter_mix == 0.0 and audio._idle_mix > 0.99, "Null engine did not safely fade back to idle", errors)
	car.engine = test_engine
	audio.set_process(true)
	capture.clear_buffer()
	for i in 6:
		test_engine.limiting = i % 2 == 0
		car.engine_rpm = car.engine_idle_rpm if i % 3 == 0 else car.engine_redline_rpm * 0.7
		car.throttle_position = float(i % 2)
		await create_timer(0.08).timeout
	var combined := _stats(capture.get_buffer(capture.get_frames_available()))
	_check(combined[0] > 0.1 and combined[0] < 0.9, "Concurrent loop, load and grain fades clipped or were silent: %s" % [combined], errors)
	car.engine = real_engine
	# When the physics getter is integrated, check it against real limiter and
	# overrun states as well as the controlled test double above.
	if real_engine.has_method("is_limiting"):
		real_engine.torque(0.0, car.engine_redline_rpm * TAU / 60.0, 1.0)
		audio._update_inputs()
		_check(audio._limiting, "Real engine limiter state was not read", errors)
		real_engine.torque(0.0, (car.engine_redline_rpm - 200.0) * TAU / 60.0, 0.0)
		audio._update_inputs()
		_check(real_engine.fuel_cut and not audio._limiting, "Real engine overrun was mistaken for limiter", errors)
	world.remove_child(car)
	_check(not audio._running and not audio._idle_player.playing and not audio._limiter_player.playing, "Active loops survived leaving the tree", errors)
	world.add_child(car)
	await create_timer(0.2).timeout
	_check(audio._running and audio._idle_player.playing and audio._limiter_player.playing, "Active loops did not restart after tree re-entry", errors)
	audio.stop_audio()
	_check(not audio._idle_player.playing and not audio._limiter_player.playing and audio._idle_player.stream == null and audio._limiter_player.stream == null, "Stopping audio left loop players running", errors)
	# Invalid optional loops do not break the required ACC/DCC fallback.
	loop_profile.idle = tiny
	loop_profile.limiter = null
	_check(audio.start_audio() and audio._idle_player.stream == null and audio._limiter_player.stream == null, "Invalid or missing loops must fall back to ACC/DCC", errors)
	world.remove_child(car)
	_check(not audio._running and not audio._idle_player.playing and not audio._limiter_player.playing, "Loop playback survived leaving the tree", errors)
	world.add_child(car)
	await create_timer(0.2).timeout
	_check(audio._running and audio._idle_player.stream == null, "Loop fallback did not survive tree re-entry", errors)

	# Quiet and silent profiles must not produce unbounded normalization gains.
	audio.stop_audio()
	audio.profile = stress_profile
	var quiet_recording := AudioStreamWAV.new()
	quiet_recording.format = AudioStreamWAV.FORMAT_8_BITS
	quiet_recording.mix_rate = 1000
	var quiet_data := PackedByteArray()
	quiet_data.resize(1000)
	quiet_data.fill(1)
	quiet_recording.data = quiet_data
	stress_profile.acceleration = quiet_recording
	stress_profile.deceleration = quiet_recording
	stress_profile.idle = full_scale
	_check(audio.start_audio() and audio._normalization_gain < 1.01, "Optional loop peak was excluded from shared normalization", errors)
	audio.stop_audio()
	stress_profile.idle = null
	_check(audio.start_audio() and is_equal_approx(audio._normalization_gain, audio.MAX_NORMALIZATION_GAIN), "Quiet recording normalization was not capped", errors)
	audio.stop_audio()
	quiet_data.fill(0)
	quiet_recording.data = quiet_data
	_check(audio.start_audio() and is_equal_approx(audio._normalization_gain, 1.0), "Silent recording normalization is not safe", errors)

	world.queue_free()
	await create_timer(0.2).timeout
	AudioServer.remove_bus_effect(0, capture_index)
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
		return
	print("Engine audio tests passed; default near peak: ", peak, ", far peak: ", far_peak, ", volume RMS: ", quiet[1], " -> ", loud[1], ", real near-field peak: ", max_real_peak, ", full-scale fade peak: ", stress[0], ", square peak: ", square_stats[0], ", WAV scan ms: ", scan_ms)
	quit()


func _capture_stats(capture: AudioEffectCapture, seconds: float) -> Array[float]:
	await create_timer(0.25).timeout
	capture.clear_buffer()
	await create_timer(seconds).timeout
	return _stats(capture.get_buffer(capture.get_frames_available()))


func _stats(samples: PackedVector2Array) -> Array[float]:
	var peak := 0.0
	var sum_squares := 0.0
	for sample in samples:
		peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
		sum_squares += (sample.x * sample.x + sample.y * sample.y) * 0.5
	return [peak, sqrt(sum_squares / samples.size()) if not samples.is_empty() else 0.0]


func _full_scale_recording(stereo: bool, square: bool = false) -> AudioStreamWAV:
	var recording := AudioStreamWAV.new()
	recording.format = AudioStreamWAV.FORMAT_16_BITS
	recording.mix_rate = 22050
	recording.stereo = stereo
	var frame_size := 4 if stereo else 2
	var data := PackedByteArray()
	data.resize(recording.mix_rate * frame_size)
	for i in recording.mix_rate:
		var wave := sin(TAU * 440.0 * i / recording.mix_rate)
		var value := int(32767.0 * (signf(wave) if square else wave))
		data.encode_s16(i * frame_size, value)
		if stereo:
			data.encode_s16(i * frame_size + 2, value)
	recording.data = data
	return recording


func _check(condition: bool, message: String, errors: Array[String]) -> void:
	if not condition:
		errors.append(message)
