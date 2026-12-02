extends SceneTree
## Run from the project folder: godot --headless -s res://tests/engine_air_tests.gd
## Uses an explicitly configured Car, not a vehicle scene or torque resource.

const ENGINE_SCRIPT := preload("res://scenes/car/engine.gd")
const PA := 101325.0
const RT := 287.05 * 298.0
const GAMMA := 1.4
const VOLUME := 0.003
const DISPLACEMENT := 0.0024
const VE := 0.9
const BORE_AREA := PI * 0.06 * 0.06 / 4.0
const DISCHARGE := 0.8

var errors: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _new_engine() -> CarEngine:
	var car := Car.new()
	car.engine_idle_rpm = 800.0
	car.engine_redline_rpm = 6500.0
	car.engine_displacement_liters = 2.4
	car.throttle_diameter_mm = 60.0
	car.throttle_discharge_coefficient = DISCHARGE
	car.intake_manifold_volume_liters = 3.0
	car.volumetric_efficiency = VE
	car.engine_friction_static = 12.0
	car.engine_friction_linear = 0.02
	car.engine_friction_quadratic = 0.00002
	var curve := Curve.new()
	curve.min_value = 0.0
	curve.max_value = 400.0
	curve.add_point(Vector2(0.0, 200.0))
	curve.add_point(Vector2(1.0, 200.0))
	car.engine_torque_curve = curve
	var engine: CarEngine = ENGINE_SCRIPT.new(car)
	car.free()
	return engine


func _check(condition: bool, message: String) -> void:
	if not condition:
		errors.append(message)


func _near(actual: float, expected: float, tolerance: float, label: String) -> void:
	_check(is_finite(actual) and absf(actual - expected) <= tolerance,
		"%s: got %.6f, expected %.6f ± %.6f" % [label, actual, expected, tolerance])


func _omega(rpm: float) -> float:
	return rpm * TAU / 60.0


# Independent ODE reference, using the exact ideal-gas orifice equations.
func _reference_slope(p: float, area: float, omega: float) -> float:
	var ratio := clampf(p / PA, 0.0, 1.0)
	var critical := pow(2.0 / (GAMMA + 1.0), GAMMA / (GAMMA - 1.0))
	var effective_ratio := maxf(ratio, critical)
	var flow_function := sqrt(2.0 * GAMMA / (GAMMA - 1.0) * (
		pow(effective_ratio, 2.0 / GAMMA)
		- pow(effective_ratio, (GAMMA + 1.0) / GAMMA)))
	var intake := DISCHARGE * area * PA / sqrt(RT) * flow_function
	var cylinder := VE * DISPLACEMENT * maxf(omega, 0.0) * p / (4.0 * PI * RT)
	return RT / VOLUME * (intake - cylinder)


func _reference(initial: float, area: float, omega: float, duration: float) -> float:
	# Small-step RK4 provides an independent transient, not just an equilibrium.
	var count := ceili(duration / 0.00001)
	var h := duration / float(count)
	var p := initial
	for i in count:
		var k1 := _reference_slope(p, area, omega)
		var k2 := _reference_slope(p + 0.5 * h * k1, area, omega)
		var k3 := _reference_slope(p + 0.5 * h * k2, area, omega)
		var k4 := _reference_slope(p + h * k3, area, omega)
		p += h * (k1 + 2.0 * k2 + 2.0 * k3 + k4) / 6.0
	return p


func _reference_mean(initial: float, area: float, omega: float, duration: float) -> float:
	var count := ceili(duration / 0.00001)
	var h := duration / float(count)
	var pressure := initial
	var integral := 0.0
	for i in count:
		var k1 := _reference_slope(pressure, area, omega)
		var k2 := _reference_slope(pressure + 0.5 * h * k1, area, omega)
		var k3 := _reference_slope(pressure + 0.5 * h * k2, area, omega)
		var k4 := _reference_slope(pressure + h * k3, area, omega)
		var next := pressure + h * (k1 + 2.0 * k2 + 2.0 * k3 + k4) / 6.0
		integral += 0.5 * (pressure + next) * h
		pressure = next
	return integral / duration


func _simulate(engine: CarEngine, omega: float, pedal: float, duration: float, step: float) -> void:
	var count := roundi(duration / step)
	var h := duration / float(count)
	for i in count:
		engine.torque(h, omega, pedal)


func _test_transients() -> void:
	var omega := _omega(3000.0)
	var initial := 0.4 * PA
	var engine := _new_engine()
	engine.manifold_pressure = initial
	engine.update_air(1.0, omega, 1.0 / 60.0)
	var critical := pow(2.0 / (GAMMA + 1.0), GAMMA / (GAMMA - 1.0))
	var just_below: float = engine._throttle_flow((critical - 0.00000001) * PA)
	var just_above: float = engine._throttle_flow((critical + 0.00000001) * PA)
	_check(absf(just_below - just_above) < 1.0e-10,
		"throttle flow must be continuous at the choked-flow boundary")
	var reference_4ms := _reference(initial, BORE_AREA, omega, 1.0 / 240.0)
	var reference_10ms := _reference(initial, BORE_AREA, omega, 0.01)
	var reference_100ms := _reference(initial, BORE_AREA, omega, 0.1)
	var old_draw_rate := VE * DISPLACEMENT * omega / (4.0 * PI * VOLUME)
	var old_4ms := initial + (reference_100ms - initial) * (1.0 - exp(-old_draw_rate / 240.0))
	print("WOT reference: 4.167 ms %.1f kPa, 10 ms %.1f kPa, 100 ms %.1f kPa; old lag at 4.167 ms ~%.1f kPa" % [
		reference_4ms / 1000.0, reference_10ms / 1000.0, reference_100ms / 1000.0, old_4ms / 1000.0])
	_check(reference_4ms > initial + 20000.0, "WOT reference should fill rapidly")
	for step in [1.0 / 240.0, 1.0 / 480.0, 1.0 / 960.0]:
		engine.manifold_pressure = initial
		_simulate(engine, omega, 1.0, 1.0 / 240.0, step)
		print("WOT at 4.167 ms, dt %.3f ms: %.1f kPa" % [1000.0 * step, engine.manifold_pressure / 1000.0])
		_near(engine.manifold_pressure, reference_4ms, 500.0, "WOT early transient at dt %.6f" % step)
	for step in [1.0 / 30.0, 1.0 / 60.0, 1.0 / 120.0, 1.0 / 240.0, 1.0 / 1000.0]:
		engine.manifold_pressure = initial
		_simulate(engine, omega, 1.0, 0.1, step)
		print("WOT dt %.3f ms: %.1f kPa" % [1000.0 * step, engine.manifold_pressure / 1000.0])
		_near(engine.manifold_pressure, reference_100ms, 1200.0, "WOT at dt %.6f" % step)
	engine.manifold_pressure = initial
	_simulate(engine, omega, 1.0, 0.01, 0.001)
	_near(engine.manifold_pressure, reference_10ms, 300.0, "WOT at 10 ms")

	# Part-throttle transient exercises both choked and unchoked flow.
	var partial := _new_engine()
	partial.manifold_pressure = 0.2 * PA
	partial.update_air(0.35, omega, 1.0 / 60.0)
	var area: float = partial._throttle_area
	var expected := _reference(partial.manifold_pressure, area, omega, 0.1)
	_simulate(partial, omega, 0.35, 0.1, 1.0 / 240.0)
	_near(partial.manifold_pressure, expected, 150.0, "partial throttle transient")

	# A near-closed plate has a slower transient, so compare intermediate
	# pressures even at a coarse physics tick, not only the final equilibrium.
	var part_start := 0.8 * PA
	partial._idle_air = 0.0
	partial.update_air(0.03, omega, 1.0 / 60.0)
	area = partial._throttle_area
	expected = _reference(part_start, area, omega, 1.0 / 30.0)
	for step in [1.0 / 30.0, 1.0 / 60.0, 1.0 / 240.0]:
		partial.manifold_pressure = part_start
		_simulate(partial, omega, 0.03, 1.0 / 30.0, step)
		_near(partial.manifold_pressure, expected, 300.0, "near-closed transient at dt %.6f" % step)

	# A short step directly checks dp/dt against the mass balance away from equilibrium.
	for fraction in [0.3, 0.528, 0.7, 0.95, 0.99]:
		engine.manifold_pressure = fraction * PA
		var start := engine.manifold_pressure
		engine.torque(0.00001, omega, 1.0)
		var slope := (engine.manifold_pressure - start) / 0.00001
		var expected_slope := _reference_slope(start, BORE_AREA, omega)
		_near(slope, expected_slope, absf(expected_slope) * 0.015 + 3000.0,
			"instantaneous mass balance at %.2f atm" % fraction)


func _test_closed_and_stopped() -> void:
	var omega := _omega(3000.0)
	var engine := _new_engine()
	engine.manifold_pressure = PA
	engine._idle_air = 0.0
	engine.update_air(0.0, omega, 1.0 / 60.0)
	_near(engine._throttle_area, 0.0, 1.0e-12, "closed throttle area")
	var expected := PA * exp(-VE * DISPLACEMENT * omega / (4.0 * PI * VOLUME) * 0.3)
	_simulate(engine, omega, 0.0, 0.3, 1.0 / 240.0)
	_near(engine.manifold_pressure, expected, 15.0, "closed throttle analytical solution")
	_simulate(engine, omega, 0.0, 5.0, 1.0 / 60.0)
	_check(engine.manifold_pressure >= 0.0 and engine.manifold_pressure < 10.0,
		"closed throttle must approach vacuum without a 1 kPa floor")

	# With no pumping and a closed plate, even a very long step cannot change mass.
	engine.manifold_pressure = 0.4 * PA
	engine.torque(10.0, 0.0, 0.0)
	_near(engine.manifold_pressure, 0.4 * PA, 0.001, "zero rpm and closed throttle")

	# No cylinders are drawing air at zero rpm. A wide-open manifold fills to
	# ambient, and never overshoots or oscillates even with a coarse time step.
	engine.update_air(1.0, 0.0, 0.0)
	engine.manifold_pressure = 0.2 * PA
	for i in 20:
		var before: float = engine.manifold_pressure
		engine.torque(0.2, 0.0, 1.0)
		_check(is_finite(engine.manifold_pressure) and engine.manifold_pressure >= before - 0.01
			and engine.manifold_pressure <= PA, "zero rpm fill must be monotonic and bounded")
	_near(engine.manifold_pressure, PA, 1.0, "zero rpm WOT fills to ambient")
	engine.manifold_pressure = PA
	engine.torque(1.0, 0.0, 1.0)
	_near(engine.manifold_pressure, PA, 0.001, "ambient with zero rpm")


func _test_substep_speed_and_torque() -> void:
	var engine := _new_engine()
	var slow := _omega(1000.0)
	var fast := _omega(5000.0)
	engine.manifold_pressure = 0.65 * PA
	engine.update_air(0.4, slow, 1.0 / 60.0)
	var area: float = engine._throttle_area
	var expected := _reference(engine.manifold_pressure, area, slow, 0.02)
	expected = _reference(expected, area, fast, 0.02)
	_simulate(engine, slow, 0.4, 0.02, 0.001)
	_simulate(engine, fast, 0.4, 0.02, 0.001)
	_near(engine.manifold_pressure, expected, 80.0, "changing rpm within a physics tick")

	# WOT curve remains brake torque at atmospheric pressure; no air step occurs.
	engine.manifold_pressure = PA
	var torque: float = engine.torque(0.0, _omega(3000.0), 1.0)
	_near(torque, 200.0, 0.01, "WOT torque curve meaning")
	engine.manifold_pressure = 0.5 * PA
	var w := _omega(3000.0)
	var friction := 12.0 + 0.02 * w + 0.00002 * w * w
	var pumping_loss := 0.5 * PA * DISPLACEMENT / (4.0 * PI)
	_near(engine.torque(0.0, w, 1.0), (200.0 + friction) * 0.5 - friction - pumping_loss,
		0.01, "partial-pressure torque calculation")
	engine.torque(0.0, _omega(6500.0), 1.0)
	_check(engine._limiter, "rev limiter must still engage")
	engine.torque(0.0, _omega(3000.0), 0.0)
	_check(engine.fuel_cut, "overrun fuel cut must still engage")


func _test_transient_torque() -> void:
	var engine := _new_engine()
	var omega := _omega(800.0)
	var duration := 1.0 / 240.0
	engine.manifold_pressure = 0.4 * PA
	engine.update_air(1.0, omega, 1.0 / 60.0)
	var mean_pressure := _reference_mean(engine.manifold_pressure, BORE_AREA, omega, duration)
	var friction := 12.0 + 0.02 * omega + 0.00002 * omega * omega
	var pumping_loss := (PA - mean_pressure) * DISPLACEMENT / (4.0 * PI)
	var expected := (200.0 + friction) * mean_pressure / PA - friction - pumping_loss
	var actual := engine.torque(duration, omega, 1.0)
	_near(actual, expected, 1.0, "average torque during rapid manifold filling")
	print("WOT transient mean torque: %.2f Nm (reference %.2f Nm)" % [actual, expected])


func _test_large_steps() -> void:
	var engine := _new_engine()
	for pedal in [0.0, 0.15, 0.5, 1.0]:
		for rpm in [0.0, 800.0, 3000.0, 12000.0]:
			var w := _omega(rpm)
			engine.update_air(pedal, w, 1.0 / 60.0)
			for fraction in [0.0, 0.4, 1.0]:
				engine.manifold_pressure = fraction * PA
				var previous_direction := 0
				for i in 10:
					var before: float = engine.manifold_pressure
					engine.torque(0.5, w, pedal)
					var after: float = engine.manifold_pressure
					_check(is_finite(after) and after >= 0.0 and after <= PA,
						"large-step pressure out of bounds: pedal %.2f rpm %.0f" % [pedal, rpm])
					var direction := signi(roundi((after - before) * 10.0))
					if direction != 0 and previous_direction != 0:
						_check(direction == previous_direction,
							"large-step pressure oscillated: pedal %.2f rpm %.0f" % [pedal, rpm])
					if direction != 0:
						previous_direction = direction


func _benchmark() -> void:
	var engine := _new_engine()
	var w := _omega(3000.0)
	engine.update_air(1.0, w, 1.0 / 60.0)
	var start := Time.get_ticks_usec()
	for i in 20000:
		engine.torque(1.0 / 240.0, w, 1.0)
	var elapsed := Time.get_ticks_usec() - start
	print("20,000 steady torque/air substeps: %.2f ms (%.2f µs/substep)" % [elapsed / 1000.0, elapsed / 20000.0])
	start = Time.get_ticks_usec()
	for i in 5000:
		engine.manifold_pressure = 0.4 * PA
		engine.torque(1.0 / 240.0, w, 1.0)
	elapsed = Time.get_ticks_usec() - start
	print("5,000 rapid-fill torque/air substeps: %.2f ms (%.2f µs/substep)" % [elapsed / 1000.0, elapsed / 5000.0])


func _run() -> void:
	_test_transients()
	_test_closed_and_stopped()
	_test_substep_speed_and_torque()
	_test_transient_torque()
	_test_large_steps()
	_benchmark()
	if not errors.is_empty():
		for error in errors:
			printerr("FAIL: ", error)
		quit(1)
		return
	print("Engine air tests passed")
	quit()
