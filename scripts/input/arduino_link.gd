class_name ArduinoLink
extends Node
## Serial link to the Arduino in the steering wheel, over the gdserial addon.
##
## Binary frames, little-endian, without a type byte or checksum:
##   Arduino -> PC: 0xA5, uint16 steering ADC, uint16 throttle ADC, uint16 brake ADC
##   PC -> Arduino: 0xA5, int16 force (positive = clockwise)
## The Arduino applies the force as it comes: the end stop of the steering
## range is worked out here (end_stop()), where the centre and range are known.
## The firmware reports every 1 ms and turns the motor off if no command
## arrives for 200 ms. Without reports the car keeps the keyboard steering.
## 0xA5 can also occur in the payload, so after a damaged or dropped byte a
## sync byte may not start a report. Nine bytes that cannot be one (see
## _is_report()) are skipped; what gets through is a wrong reading for 1 ms,
## which the paddles ignore (PADDLE_DEBOUNCE_REPORTS).
##
## Latency: this node polls the port before the Car runs (physics priority -1),
## so the Car uses inputs from the same tick, and the Car sends the force with
## send_force() as soon as it has computed it.

signal connected(port: String)
signal disconnected(port: String)
## Gave up connecting after CONNECT_ATTEMPTS tries; `enabled` is now false.
signal connect_failed
## The motor guard cut a large force back (see MotorGuard).
signal motor_protected
## A paddle behind the wheel was pressed (once per press).
signal shift_up
signal shift_down

const SYNC := 0xA5
## A report: sync, steering, throttle and brake (u16 each), then the right
## (shift up) and left (shift down) paddle, one byte each, 1 = pressed.
const STATE_SIZE := 9

const STEERING_ADC_RANGE := 1024
## Largest reading of the Arduino's 10-bit ADC (steering and both pedals).
const ADC_MAX := 1023
## Reports in a row (1 ms apart) a paddle must read pressed, or released,
## before it counts. A single odd report is not a press: noise on a paddle
## wire and a bouncing switch last a few milliseconds, a finger far longer.
const PADDLE_DEBOUNCE_REPORTS := 20
const PADDLE_HISTORY_MASK := (1 << PADDLE_DEBOUNCE_REPORTS) - 1
const ARDUINO_VENDOR_IDS := ["2341", "2A03", "1A86", "10C4", "0403"]
const RECONNECT_INTERVAL := 2.0
## Tries (RECONNECT_INTERVAL apart) before giving up and switching off.
const CONNECT_ATTEMPTS := 3
## Must match BAUD_RATE in the firmware.
const BAUD_RATE := 1000000
## gdserial's reader thread holds the port lock while it waits up to this
## long for bytes, and every send_force() write waits for that lock: at 50 ms
## a quiet port (no STATE frames, or the Arduino still booting) held the game
## near 20 fps. The same value is the write timeout, so it stays above the
## 1 ms USB frame.
const TIMEOUT_MS := 2
## Raw pedal readings at both ends of the travel. The throttle reads MAX at
## rest and MIN fully pressed, the brake the other way round. The throttle
## sensor's travel crosses the top of the 10-bit ADC, so its low readings
## count as 1024 more.
const THROTTLE_RAW_MIN := 1002
const THROTTLE_RAW_MAX := 1100
const BRAKE_RAW_MIN := 240
const BRAKE_RAW_MAX := 335
## ADC counts per degree of steering wheel rotation (an AS5600 read on
## its analog OUT pin gives 1024 counts per sensor turn = 2.844 per degree;
## multiply by the gear ratio if the sensor turns faster than the wheel).
const COUNTS_PER_DEGREE := 2.844
## End stop at both ends of steering_range_degrees (the wheel has no
## mechanical stop). Over this many degrees before an end, force that pushes
## the wheel further out fades away, so at the end the motor never pushes
## outward. The fade keeps the motor from switching on and off at the end.
const END_STOP_FADE_DEGREES := 15.0
## Past an end the motor pushes the wheel back in, rising to full output this
## many degrees past it. This force comes first: it does not depend on `gain`
## and the road cannot push against it.
const END_STOP_FULL_FORCE_DEGREES := 20.0

## Serial port such as "COM3". Empty: use the first port that looks like an
## Arduino (USB vendor IDs of Arduino, CH340, CP210x and FTDI chips).
@export var port: String = ""
## Whether to use the wheel at all. Switching on tries to connect (also after
## the wheel is unplugged); after CONNECT_ATTEMPTS failed tries it switches
## itself off again (connect_failed), so a missing wheel costs nothing.
@export var enabled: bool = true:
	set = set_enabled

@export_category("Calibration")
## Steering ADC reading at the straight-ahead position at startup.
@export_range(0, 1023, 1) var steering_raw_center: int = 330
## Lock-to-lock rotation of the steering wheel in degrees. The car being
## driven sets it to its own lock-to-lock (about three turns for a road car).
@export_range(90.0, 1440.0, 10.0) var steering_range_degrees: float = 1080.0

@export_category("Force Feedback")
## Steering-wheel torque (N*m) that maps to full motor output.
@export_range(0.5, 30.0, 0.5) var full_scale_torque: float = 8.0
@export_range(0.0, 2.0, 0.05) var gain: float = 1.0
@export var invert_force: bool = false

## Latest inputs. steering: -1 (full right) .. +1 (full left), the same sign
## as Input.get_axis("steer_right", "steer_left").
var steering: float = 0.0
## Steering wheel angle in degrees (positive = left). Unlike `steering` it is
## not cut off at the ends of the range, so it shows how far past an end the
## wheel has turned.
var handwheel_degrees: float = 0.0
var throttle: float = 0.0
var brake: float = 0.0
## The paddles, true while held: right (shift up) and left (shift down).
var paddle_up: bool = false
var paddle_down: bool = false
## Steering wheel speed (deg/s, positive = turning left), smoothed.
var handwheel_speed: float = 0.0
## Last motor command sent, -32767..32767.
var force_command: int = 0
## Limits large and lasting motor output; its settings are the player's.
var guard := MotorGuard.new()

## Reports received per second, for the HUD.
var frames_per_second: int = 0
## Time the last send_force() spent in the serial write.
var write_ms: float = 0.0

var _manager: GdSerialManager
var _open_port: String = ""
var _retry_timer: float = 0.0
var _attempts_left: int = CONNECT_ATTEMPTS
var _last_frame_msec: int = 0
var _rx := PackedByteArray()
var _has_state: bool = false
var _last_steering_raw: int = 0
var _speed_from_degrees: float = 0.0
var _steering_counts: int = 0
# The last PADDLE_DEBOUNCE_REPORTS readings of each paddle, one bit per report
# (1 = pressed), the newest in bit 0.
var _paddle_up_history: int = 0
var _paddle_down_history: int = 0
var _frame_count: int = 0
var _count_start_msec: int = 0


func _init() -> void:
	# Keep reading while the game is paused: the pause menu shows the wheel
	# and calibrates its centre. (Set here so a scene or test can override it.)
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	process_physics_priority = -1
	_manager = GdSerialManager.new()
	_manager.data_received.connect(_on_data)
	_manager.port_disconnected.connect(_on_port_lost)


func _exit_tree() -> void:
	if is_link_open():
		stop_motor()
		_manager.close(_open_port)


func is_link_open() -> bool:
	return _open_port != "" and _manager.is_open(_open_port)


## True while the Arduino has sent input within the last half second.
func is_receiving() -> bool:
	return is_link_open() and _has_state and Time.get_ticks_msec() - _last_frame_msec < 500


func get_port_name() -> String:
	return _open_port


## Takes the sensor reading right now as straight ahead, also for the next
## connection: sets steering_raw_center (store it to keep it). Returns false
## without a reading from the wheel.
func calibrate_center() -> bool:
	if not _has_state:
		return false
	steering_raw_center = _last_steering_raw
	_steering_counts = 0
	steering = 0.0
	handwheel_degrees = 0.0
	return true


## Steering wheel angle in degrees (positive = left), as the car reads it.
func steering_degrees() -> float:
	return steering * steering_range_degrees * 0.5


## Names of the serial ports present now.
func list_port_names() -> PackedStringArray:
	return _port_names(_manager.list_ports())


static func _port_names(ports: Dictionary) -> PackedStringArray:
	var names := PackedStringArray()
	for key in ports:
		var name: String = str((ports[key] as Dictionary).get("port_name", ""))
		if name != "":
			names.append(name)
	names.sort()
	return names


## Closes the link and connects again, to `new_port` ("" = find the Arduino).
func reconnect(new_port: String) -> void:
	_close()
	port = new_port
	set_enabled(true)


func set_enabled(on: bool) -> void:
	enabled = on
	if on:
		_attempts_left = CONNECT_ATTEMPTS
		_retry_timer = 0.0
	else:
		_close()


## Connection tries left before giving up.
func attempts_left() -> int:
	return _attempts_left


func _close() -> void:
	if is_link_open():
		stop_motor()
		var old: String = _open_port
		_manager.close(old)
		_on_port_lost(old)


## Sends a steering-wheel torque (N*m, positive = clockwise) to the motor,
## after the end stop (see end_stop()) and the motor guard.
func send_force(torque: float) -> void:
	send_output(gain * torque / full_scale_torque)


## Sends a motor output (1 = full, positive = clockwise), after the end stop
## and, unless `guarded` is off (the motor self-tests), the motor guard. Call
## it once per physics tick.
func send_output(output: float, guarded: bool = true) -> void:
	# A wheel angle that is no longer being reported says nothing about the end.
	if is_receiving():
		output = end_stop(output, handwheel_degrees)
	if guarded:
		var was_protecting: bool = guard.protecting
		# Clockwise output turns the wheel right, toward negative degrees.
		output = guard.filter(output, -signf(output) * handwheel_speed, get_physics_process_delta_time())
		if guard.protecting and not was_protecting:
			motor_protected.emit()
	_send_command(roundi((-1.0 if invert_force else 1.0) * clampf(output, -1.0, 1.0) * 32767.0))


## Switches the motor off, whatever the wheel angle.
func stop_motor() -> void:
	_send_command(0)


## Motor output (1 = full, positive = clockwise) for a wanted `output` with the
## steering wheel at `degrees` (positive = left). Near an end of the steering
## range it removes the part that pushes the wheel further out; past the end
## it adds a push back into the range.
func end_stop(output: float, degrees: float) -> float:
	# Degrees left before the end; negative = degrees past it.
	var margin: float = steering_range_degrees * 0.5 - absf(degrees)
	# Clockwise output turns the wheel right, toward negative degrees, so the
	# output that pushes back to the centre has the sign of `degrees`.
	var inward: float = signf(degrees)
	if output * inward < 0.0:
		output *= clampf(margin / END_STOP_FADE_DEGREES, 0.0, 1.0)
	if margin < 0.0:
		output += inward * -margin / END_STOP_FULL_FORCE_DEGREES
	return output


func _send_command(command: int) -> void:
	force_command = command
	if not is_link_open():
		return
	var frame := PackedByteArray([SYNC, 0, 0])
	frame.encode_s16(1, command)
	var start: int = Time.get_ticks_usec()
	_manager.write(_open_port, frame)
	write_ms = (Time.get_ticks_usec() - start) / 1000.0


func _physics_process(delta: float) -> void:
	if not enabled:
		return
	if not is_link_open():
		_retry_timer -= delta
		if _retry_timer <= 0.0:
			_retry_timer = RECONNECT_INTERVAL
			if not _try_open():
				_attempts_left -= 1
				if _attempts_left <= 0:
					set_enabled(false)
					connect_failed.emit()
		return
	_manager.poll_events()
	handwheel_speed = lerpf(handwheel_speed, (handwheel_degrees - _speed_from_degrees) / delta, 0.4)
	_speed_from_degrees = handwheel_degrees
	var now: int = Time.get_ticks_msec()
	if now - _count_start_msec >= 1000:
		frames_per_second = roundi(_frame_count * 1000.0 / (now - _count_start_msec))
		_frame_count = 0
		_count_start_msec = now


func _try_open() -> bool:
	# One enumeration per attempt (it is slow on Windows).
	var ports: Dictionary = _manager.list_ports()
	var name: String = port if port != "" else _find_arduino_port(ports)
	# Only open a port that is there: opening a missing one logs an error.
	if name == "" or not _port_names(ports).has(name):
		return false
	if _manager.open(name, BAUD_RATE, TIMEOUT_MS,GdSerialManager.MODE_RAW):
		_open_port = name
		_attempts_left = CONNECT_ATTEMPTS # tries again if it is unplugged later
		_rx.clear()
		_has_state = false
		_frame_count = 0
		_count_start_msec = Time.get_ticks_msec()
		connected.emit(name)
		return true
	return false


func _find_arduino_port(ports: Dictionary) -> String:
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
		_has_state = false
		steering = 0.0
		handwheel_degrees = 0.0
		handwheel_speed = 0.0
		throttle = 0.0
		brake = 0.0
		paddle_up = false
		paddle_down = false
		_paddle_up_history = 0
		_paddle_down_history = 0
		frames_per_second = 0
		disconnected.emit(lost_port)


## Takes received bytes in any chunking and applies every complete report.
## Sync bytes inside a complete report are data, not frame boundaries.
func feed(data: PackedByteArray) -> void:
	_rx.append_array(data)
	var size: int = _rx.size()
	var start: int = 0
	var frames: int = 0
	while start < size:
		if _rx[start] != SYNC:
			start += 1
			continue
		if size - start < STATE_SIZE:
			break
		if not _is_report(start):
			# Bytes went missing: look for the next report from here.
			start += 1
			continue
		_read_state(start)
		frames += 1
		start += STATE_SIZE
	_rx = _rx.slice(start)
	if frames > 0:
		_last_frame_msec = Time.get_ticks_msec()
		_frame_count += frames


## Whether the STATE_SIZE bytes at `start` can be a report: three 10-bit
## readings, two paddle bytes of 0 or 1, and the next report (if it has
## arrived) right behind. With one byte lost, the next report's sync byte
## (0xA5) slides into the left paddle's place; taken as a report, that was a
## shift down nobody asked for.
func _is_report(start: int) -> bool:
	for offset: int in [1, 3, 5]:
		if _rx.decode_u16(start + offset) > ADC_MAX:
			return false
	var next: int = start + STATE_SIZE
	if next < _rx.size() and _rx[next] != SYNC:
		return false
	return _rx[start + 7] <= 1 and _rx[start + 8] <= 1


## Converts steering counts, pedal ADC readings and the paddles (held or not,
## already debounced) into inputs. A paddle going down emits shift_up /
## shift_down.
func apply_state(steering_counts: int, throttle_raw: int, brake_raw: int, up_held: bool = false, down_held: bool = false) -> void:
	if throttle_raw < 512:
		throttle_raw += 1024
	#print(throttle_raw, " ", brake_raw)
	# Steering counts grow clockwise (to the right); steering is +1 at full left.
	handwheel_degrees = -steering_counts / COUNTS_PER_DEGREE
	steering = clampf(handwheel_degrees / (steering_range_degrees * 0.5), -1.0, 1.0)
	# Readings past the calibrated ends (sensor drift, a firmer press) stay 0..1.
	throttle = 1.0 - _pedal(throttle_raw, THROTTLE_RAW_MIN, THROTTLE_RAW_MAX)
	brake = _pedal(brake_raw, BRAKE_RAW_MIN, BRAKE_RAW_MAX)
	var up_pressed: bool = up_held and not paddle_up
	var down_pressed: bool = down_held and not paddle_down
	paddle_up = up_held
	paddle_down = down_held
	if up_pressed:
		shift_up.emit()
	if down_pressed:
		shift_down.emit()


func _read_state(start: int) -> void:
	var raw: int = _rx.decode_u16(start + 1)
	if not _has_state:
		_steering_counts = raw - steering_raw_center
		_has_state = true
	else:
		var change: int = raw - _last_steering_raw
		if change > STEERING_ADC_RANGE / 2:
			change -= STEERING_ADC_RANGE
		elif change < -STEERING_ADC_RANGE / 2:
			change += STEERING_ADC_RANGE
		_steering_counts += change
	_last_steering_raw = raw
	_paddle_up_history = (_paddle_up_history << 1 | _rx[start + 7]) & PADDLE_HISTORY_MASK
	_paddle_down_history = (_paddle_down_history << 1 | _rx[start + 8]) & PADDLE_HISTORY_MASK
	apply_state(
		_steering_counts, _rx.decode_u16(start + 3), _rx.decode_u16(start + 5),
		_settled(_paddle_up_history, paddle_up), _settled(_paddle_down_history, paddle_down)
	)


## A paddle's state from its last readings: pressed or released once they all
## agree, and as it was (`held`) while they differ.
static func _settled(history: int, held: bool) -> bool:
	if history == PADDLE_HISTORY_MASK:
		return true
	if history == 0:
		return false
	return held


func _pedal(raw: int, low: int, high: int) -> float:
	return clampf(float(raw - low) / float(high - low), 0.0, 1.0)
