class_name CarEngine
extends RefCounted
## Mean-value spark-ignition engine (Hendricks-style):
## - air flows through the throttle plate as compressible orifice flow,
## - the intake manifold fills and empties with the cylinder pumping rate,
## - indicated torque follows the cylinder air charge (manifold pressure),
## - friction (a + b w + c w^2) and pumping loss (p_amb - p_man) are subtracted,
## - an idle-air PI controller holds idle speed, the fuel is cut on overrun
##   and at the rev limiter.

const GAMMA := 1.4
const GAS_CONSTANT := 287.05  # J/(kg*K), dry air
const AMBIENT_PRESSURE := 101325.0  # Pa
const AMBIENT_TEMPERATURE := 298.0  # K
const CRITICAL_PRESSURE_RATIO := 0.5283
const CHOKED_FLOW_FUNCTION := 0.6847
const CLOSED_PLATE_ANGLE := 0.12  # rad, throttle plate angle at zero pedal
const IDLE_AIR_MAX := 0.05  # bypass area as a fraction of the throttle bore
const IDLE_GAIN_P := 0.0001  # bypass fraction per rpm of idle error
const IDLE_GAIN_I := 0.0003  # bypass fraction per rpm*s
const FUEL_CUT_MARGIN_RPM := 300.0
const LIMITER_HYSTERESIS_RPM := 150.0

## Manifold absolute pressure (Pa) and the fuel cut state, for telemetry.
var manifold_pressure: float = AMBIENT_PRESSURE * 0.4
var fuel_cut: bool = false

var _curve: Curve
var _idle_rpm: float
var _redline_rpm: float
var _displacement: float
var _bore_area: float
var _discharge: float
var _manifold_volume: float
var _volumetric_efficiency: float
var _friction: Vector3
var _idle_air: float = 0.01
var _limiter: bool = false
var _target_pressure: float = AMBIENT_PRESSURE * 0.4
var _throttle_area: float = 0.0


func _init(car: Node) -> void:
	_curve = car.engine_torque_curve
	_idle_rpm = car.engine_idle_rpm
	_redline_rpm = maxf(car.engine_redline_rpm, car.engine_idle_rpm + 500.0)
	_displacement = car.engine_displacement_liters * 0.001
	_bore_area = PI * pow(car.throttle_diameter_mm * 0.001, 2.0) * 0.25
	_discharge = car.throttle_discharge_coefficient
	_manifold_volume = car.intake_manifold_volume_liters * 0.001
	_volumetric_efficiency = car.volumetric_efficiency
	_friction = Vector3(
		car.engine_friction_static, car.engine_friction_linear, car.engine_friction_quadratic
	)


## Once per physics tick: throttle plate area, idle air control, and the
## manifold pressure at which throttle inflow equals cylinder outflow.
func update_air(pedal: float, omega: float, delta: float) -> void:
	var rpm: float = omega * 60.0 / TAU
	var error: float = _idle_rpm - rpm
	_idle_air = clampf(_idle_air + IDLE_GAIN_I * error * delta, 0.0, IDLE_AIR_MAX)
	var bypass: float = clampf(_idle_air + IDLE_GAIN_P * error, 0.0, IDLE_AIR_MAX)

	# Butterfly plate: open area = bore * (1 - cos(angle) / cos(closed angle)).
	var angle: float = lerpf(CLOSED_PLATE_ANGLE, PI * 0.5, clampf(pedal, 0.0, 1.0))
	var plate: float = 1.0 - cos(angle) / cos(CLOSED_PLATE_ANGLE)
	_throttle_area = _bore_area * (plate + bypass)

	# Inflow falls and outflow rises with manifold pressure: bisect the balance.
	var low: float = 1000.0
	var high: float = AMBIENT_PRESSURE
	var pumping: float = _cylinder_flow_per_pascal(omega)
	for i in 14:
		var middle: float = 0.5 * (low + high)
		if _throttle_flow(middle) > pumping * middle:
			low = middle
		else:
			high = middle
	_target_pressure = 0.5 * (low + high)


## Brake torque at the crankshaft (N*m) after filling the manifold for h s.
func torque(h: float, omega: float, pedal: float) -> float:
	# The manifold is a first-order lag whose time constant is its volume over
	# the volume the cylinders draw per second.
	var draw_rate: float = _cylinder_flow_per_pascal(maxf(omega, 10.0)) * GAS_CONSTANT * AMBIENT_TEMPERATURE
	manifold_pressure += (_target_pressure - manifold_pressure) * (
		1.0 - exp(-h * draw_rate / _manifold_volume)
	)

	var rpm: float = omega * 60.0 / TAU
	if rpm >= _redline_rpm:
		_limiter = true
	elif rpm < _redline_rpm - LIMITER_HYSTERESIS_RPM:
		_limiter = false
	if pedal > 0.01 or rpm < _idle_rpm + FUEL_CUT_MARGIN_RPM * 0.5:
		fuel_cut = false
	elif rpm > _idle_rpm + FUEL_CUT_MARGIN_RPM:
		fuel_cut = true

	var friction: float = _friction.x + _friction.y * omega + _friction.z * omega * omega
	var pumping_loss: float = (AMBIENT_PRESSURE - manifold_pressure) * _displacement / (4.0 * PI)
	var indicated: float = 0.0
	if not (fuel_cut or _limiter) and _curve != null:
		# The curve is brake torque at wide-open throttle; indicated torque
		# scales with the air charge, i.e. with manifold pressure.
		var wide_open: float = maxf(_curve.sample(clampf(rpm / _redline_rpm, 0.0, 1.0)), 0.0)
		indicated = (wide_open + friction) * manifold_pressure / AMBIENT_PRESSURE
	return indicated - friction - pumping_loss


## Compressible flow through the throttle (kg/s) for manifold pressure p.
func _throttle_flow(p: float) -> float:
	var ratio: float = clampf(p / AMBIENT_PRESSURE, 0.0, 1.0)
	var psi: float = CHOKED_FLOW_FUNCTION
	if ratio > CRITICAL_PRESSURE_RATIO:
		psi = sqrt(
			2.0 * GAMMA / (GAMMA - 1.0)
			* (pow(ratio, 2.0 / GAMMA) - pow(ratio, (GAMMA + 1.0) / GAMMA))
		)
	return _discharge * _throttle_area * AMBIENT_PRESSURE / sqrt(GAS_CONSTANT * AMBIENT_TEMPERATURE) * psi


## Cylinder air mass flow per pascal of manifold pressure (kg/(s*Pa)):
## a four-stroke engine draws its displacement every two revolutions.
func _cylinder_flow_per_pascal(omega: float) -> float:
	return (
		_volumetric_efficiency * _displacement * maxf(omega, 0.0)
		/ (4.0 * PI * GAS_CONSTANT * AMBIENT_TEMPERATURE)
	)
