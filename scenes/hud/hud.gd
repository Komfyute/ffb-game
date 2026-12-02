class_name DrivingHud
extends CanvasLayer
## Driving HUD. The cluster (speed, rpm, gear, pedals, steering force) is always
## on; F3 (the toggle_debug action) shows the telemetry: engine, drivetrain,
## chassis, steering and serial link text, the tyre panel and a strip chart.

const PANEL := Color(0.05, 0.06, 0.07, 0.8)
const TEXT := Color(0.93, 0.94, 0.95)
const DIM := Color(0.56, 0.6, 0.64)
const GRID := Color(1.0, 1.0, 1.0, 0.13)
const AMBER := Color(1.0, 0.71, 0.2)
const RED := Color(0.95, 0.3, 0.24)
const GREEN := Color(0.38, 0.82, 0.46)
const BLUE := Color(0.4, 0.66, 1.0)
const G := 9.81

@export var car: Car
@export var show_debug: bool = false
## Telemetry text refreshes per second. Shaping text is the costly part of the HUD.
@export_range(1.0, 60.0, 1.0) var text_rate: float = 15.0

## Body-frame acceleration in g, filtered: x = right, y = up, z = forward.
var acceleration_g := Vector3.ZERO

@onready var _debug: Control = $Debug
@onready var _left: Label = $Debug/TextPanel/Columns/Left
@onready var _right: Label = $Debug/TextPanel/Columns/Right
@onready var _graph: HudStripChart = $Debug/Graph

var _previous_velocity := Vector3.ZERO
var _text_timer: float = 0.0


func _ready() -> void:
	# Runs after the Car so it samples the state of the tick just computed.
	process_physics_priority = 10
	_debug.visible = show_debug
	if car != null:
		_previous_velocity = car.linear_velocity


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		show_debug = not show_debug
		_debug.visible = show_debug


func _physics_process(delta: float) -> void:
	if car == null or delta <= 0.0:
		return
	var velocity: Vector3 = car.linear_velocity
	var body: Vector3 = car.global_basis.inverse() * ((velocity - _previous_velocity) / delta)
	_previous_velocity = velocity
	acceleration_g = acceleration_g.lerp(Vector3(body.x, body.y, -body.z) / G, 0.15)
	_graph.push([car.steering_feedback_torque, acceleration_g.x, acceleration_g.z])


func _process(delta: float) -> void:
	if car == null or not show_debug:
		return
	_text_timer -= delta
	if _text_timer <= 0.0:
		_text_timer = 1.0 / text_rate
		var columns: PackedStringArray = telemetry_columns()
		_left.text = columns[0]
		_right.text = columns[1]


func forward_speed() -> float:
	return car.linear_velocity.dot(-car.global_basis.z)


func gear_name() -> String:
	match car.transmission_gear:
		-1:
			return "R"
		0:
			return "N"
	return str(car.transmission_gear)


## Telemetry as two text columns: powertrain and steering, then chassis and link.
func telemetry_columns() -> PackedStringArray:
	var engine: CarEngine = car.engine
	var drivetrain: Drivetrain = car.drivetrain
	var speed: float = car.linear_velocity.length()
	var basis: Basis = car.global_basis
	var link: ArduinoLink = car.arduino
	var handwheel: float = rad_to_deg(car.steering_angle) * car.steering_ratio
	var motor: float = 0.0
	if link != null:
		motor = link.force_command / 327.67
	var lines := PackedStringArray()

	lines.append("ENGINE")
	lines.append("  speed      %6d rpm" % roundi(car.engine_rpm))
	lines.append("  torque     %6.1f Nm" % car.crank_torque)
	lines.append("  manifold   %6.1f kPa%s" % [
		engine.manifold_pressure / 1000.0, "  FUEL CUT" if engine.fuel_cut else ""
	])
	lines.append("  pedals     T %3d %%   B %3d %%" % [
		roundi(car.throttle_position * 100.0), roundi(car.brake_position * 100.0)
	])
	lines.append("")
	lines.append("DRIVETRAIN")
	lines.append("  gear       %s%s" % [gear_name(), "  shifting" if car.is_shifting() else ""])
	lines.append("  converter  SR %4.2f   turbine %5.0f Nm" % [
		drivetrain.converter_speed_ratio, drivetrain.turbine_torque
	])
	lines.append("  lock-up    %3d %%" % roundi(car.lockup_amount * 100.0))
	lines.append("  gearbox    in %5.0f Nm   out %6.0f Nm" % [
		drivetrain.gearbox_torque, drivetrain.output_torque
	])
	lines.append("  turbine    %5d rpm   output %5d rpm" % [
		roundi(drivetrain.get_turbine_speed() * 60.0 / TAU),
		roundi(drivetrain.get_output_speed() * 60.0 / TAU),
	])
	lines.append("")
	lines.append("STEERING")
	lines.append("  wheel      %+6.1f deg   road %+5.1f deg" % [handwheel, rad_to_deg(car.steering_angle)])
	lines.append("  feedback   %+6.2f Nm    motor %+4d %%" % [car.steering_feedback_torque, roundi(motor)])
	var left: String = "\n".join(lines)
	lines.clear()
	lines.append("CHASSIS")
	lines.append("  speed      %6.1f km/h" % (forward_speed() * 3.6))
	lines.append("  accel      long %+5.2f g   lat %+5.2f g" % [acceleration_g.z, acceleration_g.x])
	lines.append("  yaw rate   %+6.1f deg/s" % rad_to_deg(car.angular_velocity.dot(basis.y)))
	lines.append("  roll       %+5.1f deg   pitch %+5.1f deg" % [
		rad_to_deg(-asin(clampf(basis.x.y, -1.0, 1.0))),
		rad_to_deg(asin(clampf(-basis.z.y, -1.0, 1.0))),
	])
	lines.append("  aero drag  %6.0f N" % (0.5 * car.air_density * car.drag_area * speed * speed))
	lines.append("")
	lines.append("SERIAL")
	if link == null:
		lines.append("  no ArduinoLink")
	elif not link.is_link_open():
		lines.append("  looking for an Arduino")
	else:
		lines.append("  %s  %d bps  %d frames/s" % [link.get_port_name(), link.baud_rate, link.frames_per_second])
		lines.append("  round trip %5.1f ms   crc errors %d" % [link.round_trip_ms, link.crc_errors])
	lines.append("")
	lines.append("PERF")
	lines.append("  car script %5.2f ms   %d fps" % [car.step_usec / 1000.0, Engine.get_frames_per_second()])
	return PackedStringArray([left, "\n".join(lines)])
