class_name ArduinoLink
extends Node
## Serial link to the Arduino in the steering wheel, over the gdserial addon.
##
## Protocol: text lines at `baud_rate`, ending in "\n".
##   Arduino -> PC  "I,<encoder>,<throttle_adc>,<brake_adc>,<buttons>"
##   PC -> Arduino  "F,<-255..255>"  force feedback, positive turns the wheel clockwise
##                  "Z"              set the current wheel position as centre
## The Arduino turns the motor off if no "F" line arrives for 200 ms.
## See arduino/ffb_wheel/ffb_wheel.ino for the matching sketch.

signal connected(port: String)
signal disconnected(port: String)

## Serial port such as "COM3". Empty: use the first port that looks like an
## Arduino (USB vendor IDs of Arduino, CH340, CP210x and FTDI chips).
@export var port: String = ""
@export var baud_rate: int = 115200

@export_category("Calibration")
## Encoder counts per degree of steering wheel rotation
## (a 600-pulse encoder read in 4x mode is 2400 counts per turn = 6.667 per degree).
@export var counts_per_degree: float = 6.667
## Lock-to-lock rotation of the steering wheel in degrees.
@export_range(90.0, 1440.0, 10.0) var steering_range_degrees: float = 900.0
@export var invert_steering: bool = false
## Raw ADC values (0..1023) of the pedals at rest and fully pressed.
@export var throttle_raw_min: int = 100
@export var throttle_raw_max: int = 900
@export var brake_raw_min: int = 100
@export var brake_raw_max: int = 900

@export_category("Force Feedback")
## Steering-wheel torque (N*m) that maps to full motor output.
@export_range(0.5, 30.0, 0.5) var full_scale_torque: float = 8.0
@export_range(0.0, 2.0, 0.05) var gain: float = 1.0
@export var invert_force: bool = false

## Latest inputs. steering: -1 (full right) .. +1 (full left), the same sign
## as Input.get_axis("steer_right", "steer_left").
var steering: float = 0.0
var throttle: float = 0.0
var brake: float = 0.0
var buttons: int = 0
## Steering-wheel torque to send, in N*m, positive = clockwise.
var force_torque: float = 0.0

const ARDUINO_VENDOR_IDS := ["2341", "2A03", "1A86", "10C4", "0403"]
const RECONNECT_INTERVAL := 2.0

var _manager: GdSerialManager
var _open_port: String = ""
var _retry_timer: float = 0.0
var _last_line_msec: int = 0


func _ready() -> void:
	_manager = GdSerialManager.new()
	_manager.data_received.connect(_on_data)
	_manager.port_disconnected.connect(_on_port_lost)


func _exit_tree() -> void:
	if is_link_open():
		_write("F,0\n")
		_manager.close(_open_port)


func is_link_open() -> bool:
	return _open_port != "" and _manager.is_open(_open_port)


## True while the Arduino has sent input within the last half second.
func is_receiving() -> bool:
	return is_link_open() and Time.get_ticks_msec() - _last_line_msec < 500


## Makes the current wheel position the straight-ahead position.
func recenter() -> void:
	if is_link_open():
		_write("Z\n")


func _physics_process(delta: float) -> void:
	if not is_link_open():
		_retry_timer -= delta
		if _retry_timer <= 0.0:
			_retry_timer = RECONNECT_INTERVAL
			_try_open()
		return
	_manager.poll_events()
	var sign: float = -1.0 if invert_force else 1.0
	var command: int = roundi(clampf(sign * gain * force_torque / full_scale_torque, -1.0, 1.0) * 255.0)
	_write("F,%d\n" % command)


func _try_open() -> void:
	var name: String = port if port != "" else _find_arduino_port()
	if name == "":
		return
	if _manager.open(name, baud_rate, 50, GdSerialManager.MODE_LINE_BUFFERED):
		_open_port = name
		_last_line_msec = Time.get_ticks_msec()
		connected.emit(name)


func _find_arduino_port() -> String:
	var ports: Dictionary = _manager.list_ports()
	for key in ports:
		var info: Dictionary = ports[key]
		var description: String = (str(info.get("port_type", "")) + " " + str(info.get("device_name", ""))).to_upper()
		for vendor in ARDUINO_VENDOR_IDS:
			if description.contains(vendor) or description.contains("ARDUINO"):
				return str(info.get("port_name", ""))
	return ""


func _on_data(from_port: String, data: PackedByteArray) -> void:
	if from_port != _open_port:
		return
	for line in data.get_string_from_utf8().split("\n", false):
		if parse_line(line.strip_edges()):
			_last_line_msec = Time.get_ticks_msec()


func _on_port_lost(lost_port: String) -> void:
	if lost_port == _open_port:
		_open_port = ""
		steering = 0.0
		throttle = 0.0
		brake = 0.0
		buttons = 0
		disconnected.emit(lost_port)


## Parses one "I,..." line into the input values. Returns false for other lines.
func parse_line(line: String) -> bool:
	var fields: PackedStringArray = line.split(",")
	if fields.size() < 5 or fields[0] != "I":
		return false
	var degrees: float = fields[1].to_float() / maxf(counts_per_degree, 0.001)
	var direction: float = 1.0 if invert_steering else -1.0
	# Encoder counts grow clockwise (to the right); steering is +1 at full left.
	steering = clampf(direction * degrees / (steering_range_degrees * 0.5), -1.0, 1.0)
	throttle = _pedal(fields[2].to_int(), throttle_raw_min, throttle_raw_max)
	brake = _pedal(fields[3].to_int(), brake_raw_min, brake_raw_max)
	buttons = fields[4].to_int()
	return true


func _pedal(raw: int, low: int, high: int) -> float:
	if high == low:
		return 0.0
	return clampf(float(raw - low) / float(high - low), 0.0, 1.0)


func _write(text: String) -> void:
	_manager.write(_open_port, text.to_utf8_buffer())
