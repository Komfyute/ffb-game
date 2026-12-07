class_name WheelTest
extends Node
## Drives the steering wheel's motor by itself to test the hardware (settings
## panel). Nobody should be holding the wheel.
## - RANGE: turns slowly to the left end, the right end and back, until stopped.
## - FORCE: once: slowly to the left end, then `force_output` of the motor (1 =
##   full) to the right, cut and braked before the right end. Reports how fast
##   the wheel turned.
## Every command goes through the link's end stop, so the wheel never passes
## the steering range; the motor guard is bypassed (this measures the motor).
## The test stops at once, with the motor off, when
## - any key is pressed;
## - the sensor misbehaves: a jump, moving against the motor, no reports;
## - the motor pushes but the shaft does not turn, or slows down under full
##   output (the motor-to-shaft coupling is slipping);
## - a move takes too long.
## It ends by emitting `finished`; free it to stop it from outside.

signal finished(ok: bool, message: String)

enum Kind { RANGE, FORCE }
enum Step { WAIT, SLOW_LEFT, SLOW_RIGHT, REST, FULL_RIGHT, BRAKE }

## Seconds before the wheel moves, to let go of it.
const START_DELAY := 2.0
## The slow moves stop this far (degrees) inside the ends.
const END_MARGIN := 20.0
## Slow moves: speed (deg/s) and the most motor output they may use.
const SLOW_SPEED := 120.0
const SLOW_MAX_OUTPUT := 0.5
## Output added per second for each deg/s the wheel is slower than wanted.
const SLOW_GAIN := 0.012
## A slow move slows down over this many degrees before its target, to no
## less than SLOW_MIN_SPEED.
const SLOW_APPROACH := 60.0
const SLOW_MIN_SPEED := 30.0
## Longest a single move may take (s).
const MOVE_TIMEOUT := 20.0
## Full output is cut at least this far (degrees) before the right end, and
## earlier at speed: where the wheel would be after CUT_SECONDS.
const CUT_MARGIN := 120.0
const CUT_SECONDS := 0.3
## Braking after the cut: full opposite output at this speed (deg/s).
const BRAKE_FULL_SPEED := 300.0
const STOPPED_SPEED := 15.0
## Sensor noise is about one ADC count (0.35 degrees); a real fault is far
## larger. A change of more than JUMP degrees in one tick is a jump.
const JUMP := 90.0
## Checked every WATCH_SECONDS while the motor pushes with at least
## WATCH_OUTPUT: moving back by WRONG_WAY degrees is a sensor fault, moving
## less than STUCK degrees a shaft that does not turn.
const WATCH_SECONDS := 0.5
const WATCH_OUTPUT := 0.3
const WRONG_WAY := 10.0
const STUCK := 3.0
## Under full output the wheel only gets faster; falling below this share of
## its peak speed (once above SLIP_MIN_SPEED) means the shaft is slipping.
const SLIP_SHARE := 0.6
const SLIP_MIN_SPEED := 200.0

var kind: Kind
var link: ArduinoLink
## Motor output of the FORCE test's fast turn.
var force_output: float = 1.0
## One line for the panel: what the test is doing now.
var status: String = ""

var _step: Step = Step.WAIT
var _time: float = 0.0 # in this step
var _output: float = 0.0 # leftward, -1..1
var _last_degrees: float = 0.0
var _speed: float = 0.0 # deg/s, leftward, smoothed
var _watch_time: float = 0.0
var _watch_degrees: float = 0.0
var _pushing: bool = false # the motor pushed all through the watch window
# Results.
var _left_reached: float = 0.0
var _right_reached: float = 0.0
var _laps: int = 0
var _force_start_degrees: float = 0.0
var _force_time: float = 0.0
var _peak_speed: float = 0.0


func _init(test_kind: Kind, wheel: ArduinoLink) -> void:
	kind = test_kind
	link = wheel
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	if not link.is_receiving():
		_end.call_deferred(false, "핸들 신호가 없습니다")
		return
	_last_degrees = link.handwheel_degrees
	_enter(Step.WAIT)


func _exit_tree() -> void:
	link.stop_motor()


func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		get_viewport().set_input_as_handled()
		_end(false, "키 입력으로 정지했습니다")


func _physics_process(delta: float) -> void:
	if not link.is_receiving():
		_end(false, "핸들 신호가 끊겼습니다")
		return
	var degrees: float = link.handwheel_degrees
	var moved: float = degrees - _last_degrees
	_last_degrees = degrees
	if absf(moved) > JUMP:
		_end(false, "센서 값이 갑자기 %.0f° 튀었습니다" % moved)
		return
	_speed = lerpf(_speed, moved / delta, 0.4)
	_time += delta
	if not _watch(degrees, delta):
		return

	var end: float = link.steering_range_degrees * 0.5
	match _step:
		Step.WAIT:
			_output = 0.0
			status = "%.0f초 뒤 시작 — 핸들에서 손을 떼세요 (아무 키나 누르면 정지)" % ceilf(START_DELAY - _time)
			if _time >= START_DELAY:
				_enter(Step.SLOW_LEFT)
		Step.SLOW_LEFT:
			status = "왼쪽 끝으로 이동 중  %+.0f°" % -degrees
			if _slow_to(end - END_MARGIN, degrees, delta):
				_left_reached = degrees
				_enter(Step.SLOW_RIGHT if kind == Kind.RANGE else Step.REST)
		Step.SLOW_RIGHT:
			status = "오른쪽 끝으로 이동 중  %+.0f°  (왕복 %d회)" % [-degrees, _laps]
			if _slow_to(-(end - END_MARGIN), degrees, delta):
				_right_reached = degrees
				_laps += 1
				_enter(Step.SLOW_LEFT)
		Step.REST:
			_output = 0.0
			status = "최대 힘 준비"
			if _time >= 0.7:
				_force_start_degrees = degrees
				_enter(Step.FULL_RIGHT)
		Step.FULL_RIGHT:
			status = "출력 %d%%로 오른쪽 회전 중" % roundi(force_output * 100.0)
			_output = -force_output
			var speed_right: float = -_speed
			_peak_speed = maxf(_peak_speed, speed_right)
			if _peak_speed > SLIP_MIN_SPEED and speed_right < _peak_speed * SLIP_SHARE:
				_end(false, "큰 힘에서 회전이 느려졌습니다 (최고 %.0f°/s → %.0f°/s) — 모터와 축 연결이 헛도는 것 같습니다" % [_peak_speed, speed_right])
				return
			if degrees + end < maxf(CUT_MARGIN, speed_right * CUT_SECONDS):
				_force_time = _time
				_right_reached = degrees
				_enter(Step.BRAKE)
		Step.BRAKE:
			status = "정지 중"
			var brake_output: float = maxf(force_output, SLOW_MAX_OUTPUT)
			_output = clampf(-_speed / BRAKE_FULL_SPEED, -brake_output, brake_output)
			if absf(_speed) < STOPPED_SPEED:
				var turned: float = _force_start_degrees - _right_reached
				_end(true, "출력 %d%%: %.0f°를 %.2f초에 회전 · 최고 %.0f°/s · 평균 %.0f°/s" % [
					roundi(force_output * 100.0), turned, _force_time, _peak_speed, turned / maxf(_force_time, 0.001)])
				return
	if _time > MOVE_TIMEOUT:
		_end(false, "시간 초과 — 핸들이 목표 각도에 닿지 못했습니다")
		return
	# Positive link output is clockwise, to the right.
	link.send_output(-_output, false)


## Turns toward `target` degrees at SLOW_SPEED, raising the output only as far
## as the wheel needs to keep moving. True on arrival.
func _slow_to(target: float, degrees: float, delta: float) -> bool:
	var remaining: float = target - degrees
	if absf(remaining) < 3.0:
		_output = 0.0
		return true
	var wanted: float = signf(remaining) * clampf(absf(remaining) / SLOW_APPROACH * SLOW_SPEED, SLOW_MIN_SPEED, SLOW_SPEED)
	_output = clampf(_output + (wanted - _speed) * SLOW_GAIN * delta, -SLOW_MAX_OUTPUT, SLOW_MAX_OUTPUT)
	return false


## Compares what the motor was told with what the sensor saw over the last
## WATCH_SECONDS. False = the test ended.
func _watch(degrees: float, delta: float) -> bool:
	_pushing = _pushing and absf(_output) >= WATCH_OUTPUT and _step != Step.BRAKE
	_watch_time += delta
	if _watch_time < WATCH_SECONDS:
		return true
	var toward: float = (degrees - _watch_degrees) * signf(_output)
	var pushed: bool = _pushing
	_watch_time = 0.0
	_watch_degrees = degrees
	_pushing = true
	if not pushed:
		return true
	if toward < -WRONG_WAY:
		_end(false, "센서 이상 — 모터가 미는 반대쪽으로 %.0f° 움직였습니다" % -toward)
		return false
	if toward < STUCK:
		_end(false, "모터 출력 %d%%에도 핸들이 돌지 않습니다 — 모터와 축 연결을 확인하세요" % roundi(absf(_output) * 100.0))
		return false
	return true


func _enter(step: Step) -> void:
	_step = step
	_time = 0.0
	_watch_time = 0.0
	_watch_degrees = _last_degrees
	_pushing = false
	if step == Step.FULL_RIGHT or step == Step.BRAKE:
		_output = 0.0


func _end(ok: bool, message: String) -> void:
	set_physics_process(false)
	set_process_input(false)
	link.stop_motor()
	if kind == Kind.RANGE and _laps > 0:
		message += "  ·  왼쪽 %+.0f° ~ 오른쪽 %+.0f°, 왕복 %d회" % [-_left_reached, -_right_reached, _laps]
	finished.emit(ok, message)
