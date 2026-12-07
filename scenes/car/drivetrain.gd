class_name Drivetrain
extends RefCounted
## Rotating parts from the crankshaft to the wheels: engine, torque converter
## turbine, gearbox output shaft, differential carriers, wheels and brakes.
## Every substep the parts are coupled by velocity constraints solved with
## sequential impulses (projected Gauss-Seidel):
## - gear meshes and open differentials are rigid linear constraints,
## - gear clutches, the lock-up clutch, brakes and clutch-type limited-slip
##   differentials are rigid but pass a limited torque, so they slip above it,
## - viscous couplings are soft constraints (torque = c * speed difference).
## The torque converter is a fluid coupling and acts as a pair of torques.

enum DiffType { OPEN, LOCKED, CLUTCH_LSD, VISCOUS }

const ITERATIONS := 8
const GROUND := 0
const OUTPUT := 1
const ENGINE := 2
const TURBINE := 3

## Speed ratio where the stator freewheels and multiplication ends.
const COUPLING_POINT := 0.85
## Converter capacity when the wheels drive the engine, relative to drive.
const OVERRUN_CAPACITY := 0.5
## Gear mesh efficiency of the gearbox (losses scale with transmitted torque).
const GEAR_EFFICIENCY := 0.92
## Turbine and gearbox input inertia (kg*m^2).
const TURBINE_INERTIA := 0.05
## Gearbox output shaft and propeller shaft inertia, at output speed (kg*m^2).
const OUTPUT_SHAFT_INERTIA := 0.05
## Differential carrier and ring gear inertia, at carrier speed (kg*m^2).
const DIFFERENTIAL_INERTIA := 0.1
## Viscous coupling torque of a VISCOUS axle differential per rad/s of speed
## difference (the centre differential has its own, Car.center_viscous_coefficient).
const LSD_VISCOUS_COEFFICIENT := 0.0

## Torque the gearbox output passed to the differentials in the last substep.
var output_torque: float = 0.0
## Converter speed ratio, turbine / engine (1 = coupled).
var converter_speed_ratio: float = 0.0
## Fluid torque on the converter turbine in the last substep (N*m).
var turbine_torque: float = 0.0
## Torque through the gear clutch at the gearbox input in the last substep (N*m).
var gearbox_torque: float = 0.0

var _converter_capacity: float
var _stall_torque_ratio: float
var _gear_row: int
var _lockup_row: int
var _loss_row: int

var _wheels: Array[Wheel] = []
var _wheel_body := PackedInt32Array()
var _speed := PackedFloat64Array()
var _inverse_inertia := PackedFloat64Array()

# Constraint rows: J = ja*w[a] + jb*w[b] + jc*w[c].
var _a := PackedInt32Array()
var _b := PackedInt32Array()
var _c := PackedInt32Array()
var _ja := PackedFloat64Array()
var _jb := PackedFloat64Array()
var _jc := PackedFloat64Array()
var _k := PackedFloat64Array()        # J M^-1 J^T
# J times inverse inertia, the speed change per unit impulse of each body.
var _wa := PackedFloat64Array()
var _wb := PackedFloat64Array()
var _wc := PackedFloat64Array()
var _viscous := PackedFloat64Array()  # c in N*m*s/rad, 0 for rigid rows
var _limit := PackedFloat64Array()    # torque limit in N*m, INF for rigid rows
var _impulse := PackedFloat64Array()  # accumulated impulse, warm-starts the next substep

var _brake_rows := PackedInt32Array()
# Clutch LSD rows and their carriers. Every differential gets its torque from
# the input row: torque entering it = coefficient * impulse of _input_row / h.
var _lsd_rows := PackedInt32Array()
var _lsd_carriers := PackedInt32Array()
var _lsd_input_coefficient := PackedFloat64Array()
var _lsd_preload := PackedFloat64Array()
var _lsd_power := PackedFloat64Array()
var _lsd_coast := PackedFloat64Array()
var _input_row: int = -1

# Scratch rows of step(), sized once so a substep allocates nothing.
var _active := PackedInt32Array()
var _max_impulse := PackedFloat64Array()
var _inverse_k := PackedFloat64Array()
var _softness := PackedFloat64Array()


## axles: [[left, right], ...] front first. Reads the drivetrain settings of car.
func _init(car: Car, axles: Array) -> void:
	_add_body(0.0)  # GROUND, never moves
	_add_body(OUTPUT_SHAFT_INERTIA)  # OUTPUT
	_add_body(car.engine_inertia)  # ENGINE: crankshaft, flywheel, converter impeller
	_add_body(TURBINE_INERTIA)  # TURBINE: turbine and gearbox input
	_speed[ENGINE] = car.engine_idle_rpm * TAU / 60.0

	# Converter capacity from its stall speed: at stall the impeller absorbs
	# the engine's full-throttle torque, T = C * w^2.
	var stall_omega: float = car.converter_stall_rpm * TAU / 60.0
	var stall_torque: float = car.engine_torque_curve.sample(car.converter_stall_rpm / car.engine_redline_rpm)
	_converter_capacity = stall_torque / (stall_omega * stall_omega)
	_stall_torque_ratio = car.converter_stall_torque_ratio
	_gear_row = _add_row(TURBINE, OUTPUT, GROUND, 1.0, 0.0, 0.0)
	_limit[_gear_row] = 0.0
	_lockup_row = _add_row(ENGINE, TURBINE, GROUND, 1.0, -1.0, 0.0)
	_limit[_lockup_row] = 0.0
	_loss_row = _add_row(TURBINE, GROUND, GROUND, 1.0, 0.0, 0.0)
	_limit[_loss_row] = 0.0

	var driven_carriers: Array[int] = []
	var driven_axles: Array[int] = []
	for i in axles.size():
		var left: Wheel = axles[i][0]
		var right: Wheel = axles[i][1]
		var left_body: int = _add_wheel(left)
		var right_body: int = _add_wheel(right)
		if not (left.is_drive and right.is_drive):
			continue
		var carrier: int = _add_body(DIFFERENTIAL_INERTIA)
		driven_carriers.append(carrier)
		driven_axles.append(i)
		# Open differential: carrier speed is the mean of the two wheels.
		_add_row(carrier, left_body, right_body, 1.0, -0.5, -0.5)
		var diff_type: DiffType = car.front_differential if i == 0 else car.rear_differential
		_add_coupling(diff_type, left_body, right_body, carrier, LSD_VISCOUS_COEFFICIENT, car)

	var final_drive: float = car.final_drive_ratio
	if driven_carriers.size() == 1:
		_input_row = _add_row(OUTPUT, driven_carriers[0], GROUND, 1.0, -final_drive, 0.0)
	elif driven_carriers.size() >= 2:
		# Centre differential: output = split * front pinion + (1 - split) * rear pinion,
		# which sends split of the torque to the front.
		var split: float = car.center_front_split
		var front: int = driven_carriers[0]
		var rear: int = driven_carriers[1]
		_input_row = _add_row(
			OUTPUT, front, rear, 1.0, -split * final_drive, -(1.0 - split) * final_drive
		)
		# The centre differential's "carrier" is the output shaft.
		_add_coupling(car.center_differential, front, rear, OUTPUT, car.center_viscous_coefficient, car)
	for carrier in _lsd_carriers:
		_lsd_input_coefficient.append(_input_coefficient(carrier))

	for wheel_index in _wheels.size():
		_brake_rows.append(_add_row(_wheel_body[wheel_index], GROUND, GROUND, 1.0, 0.0, 0.0))
		_limit[_brake_rows[wheel_index]] = 0.0

	_active.resize(_a.size())
	_max_impulse.resize(_a.size())
	_inverse_k.resize(_a.size())
	_softness.resize(_a.size())


## Selects a gearbox ratio (negative for reverse) and the
## torque capacity of its clutch. Ramping the capacity up after a ratio
## change lets the clutch slip until the turbine is synchronised.
func set_gear(ratio: float, clutch_capacity: float) -> void:
	_jb[_gear_row] = -ratio
	_wb[_gear_row] = -ratio * _inverse_inertia[OUTPUT]
	_k[_gear_row] = _inverse_inertia[TURBINE] + ratio * ratio * _inverse_inertia[OUTPUT]
	_limit[_gear_row] = clutch_capacity


func set_lockup(clutch_capacity: float) -> void:
	_limit[_lockup_row] = clutch_capacity


## Advances the drivetrain by h seconds. engine_torque is the crankshaft brake
## torque; brake_torques[i] is the brake capacity of wheel i, in the order the
## axles were given (front axle first, left then right, as Car.get_wheels()).
func step(h: float, engine_torque: float, brake_torques: PackedFloat64Array) -> void:
	for i in _wheels.size():
		_speed[_wheel_body[i]] = _wheels[i].angular_speed
		_limit[_brake_rows[i]] = brake_torques[i]

	var impeller: float = 0.0
	var turbine: float = 0.0
	var engine_speed: float = _speed[ENGINE]
	var turbine_speed: float = _speed[TURBINE]
	if engine_speed >= turbine_speed:
		# Drive: the impeller absorbs C * w_e^2; below the coupling point the
		# stator multiplies the torque on the turbine.
		if engine_speed > 1.0:
			var ratio: float = clampf(turbine_speed / engine_speed, 0.0, 1.0)
			impeller = _converter_load(ratio) * engine_speed * engine_speed
			turbine = impeller * lerpf(_stall_torque_ratio, 1.0, minf(ratio / COUPLING_POINT, 1.0))
			converter_speed_ratio = ratio
	elif turbine_speed > 1.0:
		# Overrun: the wheels drive the engine through the coupling.
		var ratio: float = clampf(engine_speed / turbine_speed, 0.0, 1.0)
		turbine = -OVERRUN_CAPACITY * _converter_load(ratio) * turbine_speed * turbine_speed
		impeller = turbine
		converter_speed_ratio = 1.0 / maxf(ratio, 0.01)
	turbine_torque = turbine
	_speed[ENGINE] += h * (engine_torque - impeller) * _inverse_inertia[ENGINE]
	_speed[TURBINE] += h * turbine * _inverse_inertia[TURBINE]

	# Gear mesh friction: a share of the torque through the gearbox.
	_limit[_loss_row] = (1.0 - GEAR_EFFICIENCY) * absf(_impulse[_gear_row]) / h

	# Clutch LSD capacity: preload plus a ramp on the torque entering the
	# differential (power side when driving, coast side when braking by engine).
	for i in _lsd_rows.size():
		var carrier_torque: float = 0.0
		if _input_row >= 0:
			carrier_torque = _lsd_input_coefficient[i] * _impulse[_input_row] / h
		var driving: bool = carrier_torque * _speed[_lsd_carriers[i]] >= 0.0
		var ratio: float = _lsd_power[i] if driving else _lsd_coast[i]
		_limit[_lsd_rows[i]] = _lsd_preload[i] + ratio * absf(carrier_torque)

	# Rows that can pass no torque (released brakes, open lock-up) are skipped.
	# The rest start from last substep's impulse (warm start).
	var count: int = 0
	for row in _a.size():
		if _limit[row] <= 0.0:
			_impulse[row] = 0.0
			continue
		var gamma: float = 1.0 / (_viscous[row] * h) if _viscous[row] > 0.0 else 0.0
		var limit: float = _limit[row] * h
		var impulse: float = clampf(_impulse[row], -limit, limit)
		_impulse[row] = impulse
		_speed[_a[row]] += _wa[row] * impulse
		_speed[_b[row]] += _wb[row] * impulse
		_speed[_c[row]] += _wc[row] * impulse
		_active[count] = row
		_max_impulse[count] = limit
		_inverse_k[count] = 1.0 / (_k[row] + gamma)
		_softness[count] = gamma
		count += 1

	var speed: PackedFloat64Array = _speed
	for iteration in ITERATIONS:
		for i in count:
			var row: int = _active[i]
			var a: int = _a[row]
			var b: int = _b[row]
			var c: int = _c[row]
			var old: float = _impulse[row]
			var relative: float = _ja[row] * speed[a] + _jb[row] * speed[b] + _jc[row] * speed[c]
			var total: float = clampf(
				old - (relative + _softness[i] * old) * _inverse_k[i], -_max_impulse[i], _max_impulse[i]
			)
			var delta: float = total - old
			_impulse[row] = total
			speed[a] += _wa[row] * delta
			speed[b] += _wb[row] * delta
			speed[c] += _wc[row] * delta
	_speed = speed

	_speed[GROUND] = 0.0
	_speed[ENGINE] = maxf(_speed[ENGINE], 0.0)
	output_torque = _impulse[_input_row] / h if _input_row >= 0 else 0.0
	gearbox_torque = _impulse[_gear_row] / h
	for i in _wheels.size():
		_wheels[i].angular_speed = _speed[_wheel_body[i]]


func get_output_speed() -> float:
	return _speed[OUTPUT]


func get_engine_speed() -> float:
	return _speed[ENGINE]


func get_turbine_speed() -> float:
	return _speed[TURBINE]


## Capacity factor C(SR): constant up to the coupling point, then falling to
## zero as the speed ratio reaches one (no slip, no fluid torque).
func _converter_load(ratio: float) -> float:
	if ratio <= COUPLING_POINT:
		return _converter_capacity
	return _converter_capacity * (1.0 - ratio) / (1.0 - COUPLING_POINT)


func _add_body(inertia: float) -> int:
	_speed.append(0.0)
	_inverse_inertia.append(1.0 / inertia if inertia > 0.0 else 0.0)
	return _speed.size() - 1


func _add_wheel(wheel: Wheel) -> int:
	var body: int = _add_body(wheel.inertia)
	_wheels.append(wheel)
	_wheel_body.append(body)
	return body


func _add_row(a: int, b: int, c: int, ja: float, jb: float, jc: float) -> int:
	_a.append(a)
	_b.append(b)
	_c.append(c)
	_ja.append(ja)
	_jb.append(jb)
	_jc.append(jc)
	_k.append(
		ja * ja * _inverse_inertia[a] + jb * jb * _inverse_inertia[b] + jc * jc * _inverse_inertia[c]
	)
	_wa.append(ja * _inverse_inertia[a])
	_wb.append(jb * _inverse_inertia[b])
	_wc.append(jc * _inverse_inertia[c])
	_viscous.append(0.0)
	_limit.append(INF)
	_impulse.append(0.0)
	return _a.size() - 1


## Couples the two sides of a differential (bodies a and b) according to its
## type; an open differential adds nothing.
func _add_coupling(
	diff_type: DiffType, a: int, b: int, carrier: int, viscous_coefficient: float, car: Car
) -> void:
	if diff_type == DiffType.OPEN:
		return
	var row: int = _add_row(a, b, GROUND, 1.0, -1.0, 0.0)
	match diff_type:
		DiffType.VISCOUS:
			_viscous[row] = maxf(viscous_coefficient, 0.001)
		DiffType.CLUTCH_LSD:
			# Capacity is set every substep from the torque into the differential.
			_limit[row] = 0.0
			_lsd_rows.append(row)
			_lsd_carriers.append(carrier)
			_lsd_preload.append(car.lsd_preload_torque)
			_lsd_power.append(car.lsd_power_ratio)
			_lsd_coast.append(car.lsd_coast_ratio)


## Torque into a differential per unit of input-row torque: the carrier's
## coefficient in the input row, or -1 for the centre differential, which
## receives what the output shaft gives away.
func _input_coefficient(carrier: int) -> float:
	if _input_row < 0:
		return 0.0
	if carrier == OUTPUT:
		return -1.0
	if _b[_input_row] == carrier:
		return _jb[_input_row]
	return _jc[_input_row]
