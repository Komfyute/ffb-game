extends SceneTree
## Headless checks for the tyre-skid audio: slip-to-intensity mapping and the
## seamless loop build. Run:
##   godot --headless --fixed-fps 60 -s res://tests/tire_skid_tests.gd

const SKID_WAV := "res://assets/audio/engine/effects/skid_00.wav"
const TEST_SCENE := preload("res://scenes/test/test.tscn")

var errors: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	_test_intensity()
	_test_loop()
	await _test_car_integration()
	if errors.is_empty():
		print("Tyre skid tests passed")
		quit(0)
	else:
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)


func _test_intensity() -> void:
	_check(is_equal_approx(TireSkidAudio.slip_intensity(0.0, 0.0, 3000.0, 20.0, true), 0.0), "no slip must be silent")
	_check(is_equal_approx(TireSkidAudio.slip_intensity(40.0, 0.0, 3000.0, 20.0, true), 1.0), "large slip angle must be full")
	_check(is_equal_approx(TireSkidAudio.slip_intensity(0.0, 0.7, 3000.0, 0.4, true), 1.0), "a burnout at low speed must still sound")
	_check(is_equal_approx(TireSkidAudio.slip_intensity(0.4, 0.0, 40.0, 20.0, true), 0.0), "an unloaded wheel must be silent")
	_check(is_equal_approx(TireSkidAudio.slip_intensity(40.0, 0.0, 3000.0, 0.2, true), 0.0), "a lateral-only scrub at walking pace must be silent")
	_check(is_equal_approx(TireSkidAudio.slip_intensity(0.4, 0.0, 3000.0, 20.0, false), 0.0), "a wheel off the ground must be silent")
	var mid := TireSkidAudio.slip_intensity(0.21, 0.0, 3000.0, 20.0, true)
	_check(absf(mid - 0.5) < 0.03, "half-way slip angle should map near 0.5 (got %.3f)" % mid)


func _test_loop() -> void:
	var wav := load(SKID_WAV) as AudioStreamWAV
	_check(wav != null, "skid_00.wav must load as an AudioStreamWAV")
	if wav == null:
		return
	_check(
		wav.format == AudioStreamWAV.FORMAT_8_BITS or wav.format == AudioStreamWAV.FORMAT_16_BITS,
		"skid WAV must be uncompressed PCM for seamless looping (format=%d)" % wav.format
	)
	var loop := TireSkidAudio.build_loop(wav) as AudioStreamWAV
	_check(loop != null, "build_loop must return a stream")
	if loop == null:
		return
	_check(loop.loop_mode == AudioStreamWAV.LOOP_FORWARD, "built skid loop must use LOOP_FORWARD")
	var channels := 2 if wav.stereo else 1
	var bytes := 1 if wav.format == AudioStreamWAV.FORMAT_8_BITS else 2
	var frame_size := channels * bytes
	var frames := floori(float(wav.data.size()) / frame_size)
	_check(loop.loop_end > 0 and loop.loop_end < frames, "loop_end must be inside the sample")
	_check(loop.data.size() < wav.data.size(), "the loop must drop the merged tail")
	_check(loop.loop_end == frames - int(wav.mix_rate * TireSkidAudio.LOOP_SEAM_SECONDS), "loop_end must match the merged overlap")
	_check(wav.loop_mode == AudioStreamWAV.LOOP_DISABLED or wav.loop_mode == loop.loop_mode, "the source resource must not be reused directly")


func _test_car_integration() -> void:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var car: Car = world.get_node("Car")
	# Ice: scale the tyres' grip (surfaces are resolved per contact in levels).
	for child in car.get_children():
		if child is Wheel:
			(child as Wheel).friction *= 0.15
	root.add_child(world)
	for i in 5:
		await process_frame
	var skid := car.get_node_or_null("EngineAudio/Skid") as TireSkidAudio
	_check(skid != null, "the car must have an EngineAudio/Skid node")
	if skid == null:
		world.queue_free()
		await process_frame
		return
	_check(skid._running, "the skid audio must start with the car")
	Input.action_press("accelerate")
	var peak := 0.0
	for i in 150:
		await physics_frame
		peak = maxf(peak, skid._target)
	Input.action_release("accelerate")
	_check(peak > 0.3, "spinning wheels on ice must raise the skid target (peak %.2f)" % peak)
	_check(skid._player != null and skid._player.volume_linear > 0.0, "the skid gain must rise above zero with slip")
	world.queue_free()
	await process_frame