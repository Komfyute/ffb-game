extends SceneTree
## The engine sound on a driven car: idle and limiter loops, shift and backfire
## shots, and limiter pulses shorter than a frame.
## Run in real time: godot --headless -s res://tests/engine_audio_integration_tests.gd

const TEST_SCENE := preload("res://scenes/test/test.tscn")
const DT := 1.0 / 60.0
var errors: Array[String] = []
var events: Array[StringName] = []


func _initialize() -> void:
	# The audio mixer runs in real time; with --fixed-fps the game clock races
	# ahead of it and the captured buffers come back empty.
	if OS.get_cmdline_args().has("--fixed-fps"):
		printerr("FAIL: run audio tests in real time, without --fixed-fps")
		quit(1)
		return
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _run() -> void:
	var world: Node = TEST_SCENE.instantiate()
	world.get_node("ArduinoLink").process_mode = Node.PROCESS_MODE_DISABLED
	var car: Car = world.get_node("Car")
	var audio: EngineAudio = car.get_node("EngineAudio")
	var effects: EngineAudioEffects = audio.get_node("Effects")
	effects.effect_started.connect(func(kind: StringName, _stream: AudioStream): events.append(kind))
	root.add_child(world)

	# Let the engine settle at idle in drive (no pedal, so the idle loop runs).
	await _ticks(120)
	_check(audio._running and audio._idle_player.playing, "Default idle loop did not start")
	_check(audio._limiter_player.playing, "Default limiter loop did not start")
	_check(audio._idle_mix > 0.9, "Idle RPM did not select the idle loop")
	_check(effects.shift_up.size() > 0 and effects.shift_down.size() > 0 and effects.backfire.size() > 0, "Default effect banks are missing")

	Input.action_press("accelerate")
	var elapsed := 0.0
	while car.get_forward_speed() * 3.6 < 80.0 and elapsed < 15.0:
		await physics_frame
		elapsed += DT
	_check(car.get_forward_speed() * 3.6 >= 80.0, "Vehicle did not reach test speed")
	_check(events.has(&"shift_up"), "Real acceleration did not trigger an upshift sound")
	Input.action_release("accelerate")
	await _ticks(60)
	_check(events.has(&"backfire"), "Loaded throttle release did not trigger backfire")

	Input.action_press("brake")
	await _ticks(180)
	Input.action_release("brake")
	_check(events.has(&"shift_down"), "Real deceleration did not trigger a downshift sound: %s" % [events])

	# Force a limiter pulse through the real drivetrain, not just the telemetry
	# setter. The limiter may switch off again within the same physics tick.
	car.set_physics_process(false)
	audio.set_physics_process(false)
	audio.set_process(false)
	effects.set_physics_process(false)
	car.engine.torque(1e-9, car.engine_idle_rpm * TAU / 60.0, 1.0)
	car.drivetrain._speed[Drivetrain.ENGINE] = car.engine_redline_rpm * TAU / 60.0
	car.throttle_position = 0.0
	car._integrate(DT)
	_check(car.limiter_active_this_tick, "Limiter activity within drivetrain substeps was lost")
	_check(not car.engine.is_limiting(), "Limiter pulse fixture did not clear inside the physics tick")
	audio._physics_process(DT)
	car.limiter_active_this_tick = false
	# A second physics tick can run before the next rendered frame.
	audio._physics_process(DT)
	audio._process(DT)
	_check(audio._limiting and audio._limiter_mix > 0.0, "Short limiter pulse was not retained for audio")
	for i in 20:
		audio._process(DT)
	_check(not audio._limiting and audio._limiter_mix == 0.0, "Limiter audio did not release after the pulse")

	# A limiter pulse must cancel a previously charged backfire even if the
	# engine's instantaneous limiter flag has already cleared.
	car.linear_velocity = Vector3(0.0, 0.0, -15.0)
	car.engine_rpm = 4500.0
	car.transmission_gear = 2
	car._shift_timer = 0.0
	car.engine.fuel_cut = false
	car.engine.manifold_pressure = CarEngine.AMBIENT_PRESSURE * 0.8
	car.throttle_position = 1.0
	effects._physics_process(DT)
	for i in 12:
		effects._physics_process(DT)
	_check(effects._armed, "Backfire fixture did not charge")
	car.limiter_active_this_tick = true
	effects._physics_process(DT)
	_check(not effects._armed, "Limiter pulse did not cancel the backfire charge")

	Input.action_release("accelerate")
	Input.action_release("brake")
	world.queue_free()
	await create_timer(0.2).timeout
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
	else:
		print("Engine audio integration tests passed: ", events)
		quit()


func _ticks(count: int) -> void:
	for i in count:
		await physics_frame
