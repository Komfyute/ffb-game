class_name ArduinoLink
extends Node
## Serial link to the Arduino in the steering wheel, over the gdserial addon.
##
## Binary frames (see protocol.h in the ffb-firmware repository):
##   0xA5, type, payload..., CRC-8/SMBUS over type and payload, little-endian
##   STATE  0x01 Arduino -> PC  int32 encoder, uint16 throttle ADC,
##                              uint16 brake ADC, uint8 buttons, uint8 last FORCE sequence
##   FORCE  0x02 PC -> Arduino  uint8 sequence, int16 force (positive = clockwise)
##   CENTER 0x03 PC -> Arduino  the current wheel position becomes centre
## The firmware sends STATE every 1 ms and turns the motor off if no FORCE
## frame arrives for 200 ms. Without STATE frames the car keeps the keyboard
## steering and this node still sends FORCE every physics tick.
##
## Latency: this node polls the port before the Car runs (physics priority -1),
## so the Car uses inputs from the same tick, and the Car sends the force with
## send_force() as soon as it has computed it.

signal connected(port: String)
signal disconnected(port: String)

const SYNC := 0xA5
const STATE := 0x01
const FORCE := 0x02
const CENTER := 0x03
const STATE_SIZE := 13
const FORCE_SIZE := 6
const CENTER_SIZE := 3
const ARDUINO_VENDOR_IDS := ["2341", "2A03", "1A86", "10C4", "0403"]
const RECONNECT_INTERVAL := 2.0

## Serial port such as "COM3". Empty: use the first port that looks like an
## Arduino (USB vendor IDs of Arduino, CH340, CP210x and FTDI chips).
@export var port: String = ""
## Must match BAUD_RATE in the firmware.
@export var baud_rate: int = 1000000
## gdserial's reader thread holds the port lock while it waits up to this
## long for bytes, and every send_force() write waits for that lock: at 50 ms
## a quiet port (no STATE frames, or the Arduino still booting) held the game
## near 20 fps. The same value is the write timeout, so it stays above the
## 1 ms USB frame.
@export_range(1, 50, 1) var timeout_ms: int = 2

@export_category("Calibration")
## Encoder counts per degree of steering wheel rotation (an AS5600 read on
## its analog OUT pin gives 1024 counts per sensor turn = 2.844 per degree;
## multiply by the gear ratio if the sensor turns faster than the wheel).
@export var counts_per_degree: float = 2.844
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
## Last steering-wheel torque given to send_force(), in N*m, positive = clockwise.
var force_torque: float = 0.0
## Last motor command sent, -32767..32767.
var force_command: int = 0

## Link statistics for the HUD.
var frames_per_second: int = 0
var crc_errors: int = 0
## Time from sending a FORCE frame to seeing its sequence come back in a STATE
## frame, as the game sees it (it includes the wait for the next poll).
var round_trip_ms: float = 0.0
## Time the last send_force() spent in the serial write.
var write_ms: float = 0.0

static var _crc_table := _make_crc_table()

var _manager: GdSerialManager
var _open_port: String = ""
var _retry_timer: float = 0.0
var _last_frame_msec: int = 0
var _rx := PackedByteArray()
var _sequence: int = 0
var _sent_usec := PackedInt64Array()
var _last_ack: int = -1
var _frame_count: int = 0
var _count_start_msec: int = 0


func _ready() -> void:
	process_physics_priority = -1
	_sent_usec.resize(256)
	_manager = GdSerialManager.new()
	_manager.data_received.connect(_on_data)
	_manager.port_disconnected.connect(_on_port_lost)


func _exit_tree() -> void:
	if is_link_open():
		send_force(0.0)
		_manager.close(_open_port)


func is_link_open() -> bool:
	return _open_port != "" and _manager.is_open(_open_port)


## True while the Arduino has sent input within the last half second.
func is_receiving() -> bool:
	return is_link_open() and Time.get_ticks_msec() - _last_frame_msec < 500


func get_port_name() -> String:
	return _open_port


## Makes the current wheel position the straight-ahead position.
func recenter() -> void:
	if is_link_open():
		_manager.write(_open_port, encode_frame(CENTER, PackedByteArray()))


## Sends a steering-wheel torque (N*m, positive = clockwise) to the motor.
func send_force(torque: float) -> void:
	force_torque = torque
	var sign: float = -1.0 if invert_force else 1.0
	force_command = roundi(clampf(sign * gain * torque / full_scale_torque, -1.0, 1.0) * 32767.0)
	if not is_link_open():
		return
	_sequence = (_sequence + 1) & 0xFF
	var start: int = Time.get_ticks_usec()
	_sent_usec[_sequence] = start
	_manager.write(_open_port, encode_force(_sequence, force_command))
	write_ms = (Time.get_ticks_usec() - start) / 1000.0


func _physics_process(delta: float) -> void:
	if not is_link_open():
		_retry_timer -= delta
		if _retry_timer <= 0.0:
			_retry_timer = RECONNECT_INTERVAL
			_try_open()
		return
	_manager.poll_events()
	var now: int = Time.get_ticks_msec()
	if now - _count_start_msec >= 1000:
		frames_per_second = roundi(_frame_count * 1000.0 / (now - _count_start_msec))
		_frame_count = 0
		_count_start_msec = now


func _try_open() -> void:
	var name: String = port if port != "" else _find_arduino_port()
	if name == "":
		return
	if _manager.open(name, baud_rate, timeout_ms, GdSerialManager.MODE_RAW):
		_open_port = name
		_rx.clear()
		_last_frame_msec = Time.get_ticks_msec()
		_count_start_msec = _last_frame_msec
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
	if from_port == _open_port:
		feed(data)


func _on_port_lost(lost_port: String) -> void:
	if lost_port == _open_port:
		_open_port = ""
		steering = 0.0
		throttle = 0.0
		brake = 0.0
		buttons = 0
		frames_per_second = 0
		disconnected.emit(lost_port)


## Takes received bytes in any chunking, applies every complete STATE frame
## and returns how many there were. Broken frames are skipped by sliding to
## the next sync byte.
func feed(data: PackedByteArray) -> int:
	_rx.append_array(data)
	var size: int = _rx.size()
	var start: int = 0
	var frames: int = 0
	while size - start >= 2:
		if _rx[start] != SYNC:
			start += 1
			continue
		var frame_size: int = _frame_size(_rx[start + 1])
		if frame_size == 0:
			start += 1
			continue
		if size - start < frame_size:
			break
		if _crc8(_rx, start + 1, frame_size - 2) != _rx[start + frame_size - 1]:
			crc_errors += 1
			start += 1
			continue
		if _rx[start + 1] == STATE:
			_read_state(start)
			frames += 1
		start += frame_size
	_rx = _rx.slice(start)
	if frames > 0:
		_last_frame_msec = Time.get_ticks_msec()
		_frame_count += frames
	return frames


## Converts raw readings into steering, throttle, brake and buttons.
func apply_state(encoder: int, throttle_raw: int, brake_raw: int, button_bits: int) -> void:
	var degrees: float = encoder / maxf(counts_per_degree, 0.001)
	var direction: float = 1.0 if invert_steering else -1.0
	# Encoder counts grow clockwise (to the right); steering is +1 at full left.
	steering = clampf(direction * degrees / (steering_range_degrees * 0.5), -1.0, 1.0)
	throttle = _pedal(throttle_raw, throttle_raw_min, throttle_raw_max)
	brake = _pedal(brake_raw, brake_raw_min, brake_raw_max)
	buttons = button_bits


func _read_state(start: int) -> void:
	apply_state(
		_rx.decode_s32(start + 2), _rx.decode_u16(start + 6), _rx.decode_u16(start + 8), _rx[start + 10]
	)
	var ack: int = _rx[start + 11]
	if ack != _last_ack:
		_last_ack = ack
		if _sent_usec[ack] > 0:
			round_trip_ms = (Time.get_ticks_usec() - _sent_usec[ack]) / 1000.0


func _pedal(raw: int, low: int, high: int) -> float:
	if high == low:
		return 0.0
	return clampf(float(raw - low) / float(high - low), 0.0, 1.0)


static func encode_force(sequence: int, command: int) -> PackedByteArray:
	var payload := PackedByteArray([sequence & 0xFF, 0, 0])
	payload.encode_s16(1, clampi(command, -32767, 32767))
	return encode_frame(FORCE, payload)


static func encode_frame(type: int, payload: PackedByteArray) -> PackedByteArray:
	var frame := PackedByteArray([SYNC, type])
	frame.append_array(payload)
	frame.append(_crc8(frame, 1, frame.size() - 1))
	return frame


static func _frame_size(type: int) -> int:
	match type:
		STATE:
			return STATE_SIZE
		FORCE:
			return FORCE_SIZE
		CENTER:
			return CENTER_SIZE
	return 0


static func _crc8(bytes: PackedByteArray, from: int, length: int) -> int:
	var crc: int = 0
	for i in range(from, from + length):
		crc = _crc_table[crc ^ bytes[i]]
	return crc


static func _make_crc_table() -> PackedByteArray:
	var table := PackedByteArray()
	table.resize(256)
	for value in 256:
		var crc: int = value
		for bit in 8:
			crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
		table[value] = crc
	return table
