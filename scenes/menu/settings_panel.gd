class_name SettingsPanel
extends VBoxContainer
## Settings, used by the pause menu and the main menu:
## - graphics preset, full screen or window, camera shake;
## - how the car is driven: gearbox, paddles as pedals, engine stalling;
## - driving assists (ABS, TCS, power steering) of the car being driven, for
##   this drive only (only when a car is given);
## - the steering wheel: connection status and port, live readout of wheel
##   and pedals, centre calibration (the current sensor reading becomes
##   straight ahead), and two self-tests of the motor (WheelTest).
## Changes apply at once; graphics, driving and wheel settings are saved
## through Game.

const AUTO_PORT := "자동 찾기"
## Width of a row's title; the row's buttons are as wide.
const TITLE_WIDTH := 110.0
const BUTTON_SIZE := Vector2(TITLE_WIDTH, 0)
## Motor outputs offered for the force test (share of full).
const TEST_OUTPUTS: PackedFloat32Array = [0.25, 0.5, 0.75, 1.0]

## The car being driven (null in the main menu: no assist section).
var car: Car = null

var _link_status: Label
var _wheel_toggle: CheckButton
## Set when connecting failed and the wheel switched itself off.
var _failed: bool = false
var _ports: OptionButton
var _readout: Label
var _steer_bar: HSlider
var _status_color := Color.TRANSPARENT
var _shake_changed: bool = false
var _throttle_bar: ProgressBar
var _brake_bar: ProgressBar
var _center_button: Button
var _center_note: Label
var _test: WheelTest = null
var _range_test: Button
var _force_test: Button
var _test_note: Label
var _force_share: OptionButton


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_theme_constant_override("separation", 10)
	_build()


func _on_connect_failed() -> void:
	_failed = true


func _build() -> void:
	add_child(_heading("그래픽"))
	var graphics := Ui.option()
	for quality_name in GraphicsQuality.NAMES:
		graphics.add_item(quality_name)
	graphics.selected = Game.settings.graphics
	graphics.item_selected.connect(Game.set_graphics_quality)
	add_child(_row("품질", graphics, "내장 그래픽이면 '보통'이나 '낮음'"))
	var fullscreen := _toggle(Game.settings.fullscreen)
	fullscreen.toggled.connect(Game.set_fullscreen)
	add_child(_row("전체 화면", fullscreen, "끄면 창 모드"))
	var shake := _slider(0.0, 2.0, 0.1, Game.settings.camera_shake)
	var shake_value := _label("", 15, Ui.COLOR_DIM)
	var show_shake := func(v: float) -> void:
		shake_value.text = "끔  ·  멀미가 나면 끄세요" if v <= 0.0 else "%d%%" % roundi(v * 100.0)
	show_shake.call(shake.value)
	shake.value_changed.connect(func(v: float) -> void:
		Game.set_camera_shake(v) # saved once, when the panel closes
		_shake_changed = true
		show_shake.call(v))
	var shake_row := _row("카메라 흔들림", shake)
	shake_row.add_child(shake_value)
	add_child(shake_row)

	add_child(_heading("변속과 조작"))
	var gearbox := Ui.option()
	gearbox.add_item("자동")
	gearbox.add_item("수동")
	gearbox.selected = int(Game.settings.manual_transmission)
	gearbox.item_selected.connect(func(index: int) -> void: Game.set_driving("manual_transmission", index == 1))
	add_child(_row("변속기", gearbox, "자동은 패들로 전진과 후진, 수동은 패들로 한 단씩"))
	var paddle_pedals := _toggle(Game.settings.paddle_pedals)
	paddle_pedals.toggled.connect(func(on: bool) -> void: Game.set_driving("paddle_pedals", on))
	add_child(_row("패들로 페달", paddle_pedals, "오른쪽 패들 가속, 왼쪽 패들 브레이크 (멈춰서 길게 누르면 후진)"))
	var stall := _toggle(Game.settings.engine_stall_enabled)
	stall.toggled.connect(func(on: bool) -> void: Game.set_driving("engine_stall_enabled", on))
	add_child(_row("엔진 꺼짐", stall, "시험 기능. 수동에서 회전수가 너무 떨어지면 시동이 꺼집니다"))

	if car != null:
		add_child(_heading("운전 보조  (이번 주행에만 적용)"))
		var abs_toggle := _toggle(car.abs_enabled)
		abs_toggle.toggled.connect(func(on: bool) -> void: car.abs_enabled = on)
		add_child(_row("ABS", abs_toggle, "급제동 때 바퀴 잠김 방지"))
		var tcs_toggle := _toggle(car.tcs_enabled)
		tcs_toggle.toggled.connect(func(on: bool) -> void: car.tcs_enabled = on)
		add_child(_row("TCS", tcs_toggle, "출발·가속 때 바퀴 헛돌림 방지"))
		# Power steering: the share of the steering-axis torque the assist
		# takes, so the wheel's force feedback gets lighter as it rises.
		var assist := _slider(0.0, 0.95, 0.05, car.power_steering_assist)
		var assist_value := _label("", 15, Ui.COLOR_DIM)
		var show_assist := func(v: float) -> void:
			assist_value.text = "%d%%  ·  높을수록 핸들이 가벼움" % roundi(v * 100.0)
		show_assist.call(assist.value)
		assist.value_changed.connect(func(v: float) -> void:
			car.power_steering_assist = v
			show_assist.call(v))
		var assist_row := _row("파워핸들", assist)
		assist_row.add_child(assist_value)
		add_child(assist_row)

	add_child(_heading("핸들 (아두이노)"))
	_wheel_toggle = _toggle(Game.arduino.enabled)
	_wheel_toggle.toggled.connect(func(on: bool) -> void:
		_failed = false
		Game.set_wheel_enabled(on))
	# A method, not a lambda: the connection goes away with this panel.
	Game.arduino.connect_failed.connect(_on_connect_failed)
	add_child(_row("사용", _wheel_toggle, "켜면 연결을 시도하고, 안 되면 이번 실행 동안 꺼집니다"))
	_link_status = _label("", 16, Ui.COLOR_DIM)
	add_child(_row("상태", _link_status))
	_ports = Ui.option()
	var refresh := Ui.button("새로고침", 16, BUTTON_SIZE)
	refresh.pressed.connect(_fill_ports)
	var connect := Ui.button("연결", 16, BUTTON_SIZE)
	connect.pressed.connect(_on_connect)
	var port_row := _row("포트", _ports)
	port_row.add_child(refresh)
	port_row.add_child(connect)
	add_child(port_row)
	_fill_ports()

	# A slider whose knob shows the wheel (centre = straight ahead).
	_steer_bar = _slider(-1.0, 1.0, 0.0, 0.0)
	_steer_bar.editable = false
	_steer_bar.focus_mode = Control.FOCUS_NONE
	_steer_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout = _label("", 15, Ui.COLOR_DIM)
	var steer_row := _row("핸들", _steer_bar)
	steer_row.add_child(_readout)
	add_child(steer_row)
	_throttle_bar = _bar()
	_brake_bar = _bar()
	var pedals := Ui.hbox(12)
	pedals.add_child(_throttle_bar)
	pedals.add_child(_label("브레이크", 16, Ui.COLOR_TEXT))
	pedals.add_child(_brake_bar)
	add_child(_row("가속", pedals))

	_center_button = Ui.button("중앙 보정", 16, BUTTON_SIZE)
	_center_button.pressed.connect(_on_calibrate)
	_center_note = _label("핸들을 똑바로 놓고 누르세요", 14, Ui.COLOR_DIM)
	var center_row := _row("", _center_button)
	center_row.add_child(_center_note)
	add_child(center_row)

	_range_test = Ui.button("각도 테스트", 16, BUTTON_SIZE)
	_range_test.pressed.connect(_toggle_test.bind(WheelTest.Kind.RANGE))
	_force_test = Ui.button("힘 테스트", 16, BUTTON_SIZE)
	_force_test.pressed.connect(_toggle_test.bind(WheelTest.Kind.FORCE))
	_force_share = Ui.option()
	_force_share.custom_minimum_size = BUTTON_SIZE
	for share in TEST_OUTPUTS:
		_force_share.add_item("출력 %d%%" % roundi(share * 100.0))
	_force_share.selected = 0 # start weak; raise it step by step
	var test_row := _row("모터 테스트", _range_test)
	test_row.add_child(_force_test)
	test_row.add_child(_force_share)
	add_child(test_row)
	_test_note = _label("핸들이 스스로 돕니다. 손을 떼고 누르세요 · 아무 키나 누르면 정지", 14, Ui.COLOR_DIM)
	add_child(_row("", _test_note))
	if car == null:
		var tuning := Ui.button("힘 튜닝", 16, BUTTON_SIZE)
		tuning.pressed.connect(Game.open_wheel_tuning)
		add_child(_row("", tuning, "핸들 힘의 세기와 보호 한계를 조절하고 바로 느껴 봅니다"))


func _process(_delta: float) -> void:
	var link: ArduinoLink = Game.arduino
	var receiving: bool = link.is_receiving()
	_wheel_toggle.set_pressed_no_signal(link.enabled)
	if not link.enabled:
		_link_status.text = "연결 실패 · 꺼짐 (핸들 연결과 포트를 확인하세요)" if _failed else "꺼짐 (키보드로 조작)"
		_set_status_color(Ui.COLOR_WARN if _failed else Ui.COLOR_DIM)
	elif receiving:
		_link_status.text = "연결됨 · %s · %d Hz" % [link.get_port_name(), link.frames_per_second]
		_set_status_color(Ui.COLOR_GOOD)
	elif link.is_link_open():
		_link_status.text = "%s 열림 · 신호 없음" % link.get_port_name()
		_set_status_color(Ui.COLOR_WARN)
	else:
		var target: String = link.port if link.port != "" else AUTO_PORT
		_link_status.text = "%s 연결 시도 중 · 남은 시도 %d회" % [target, link.attempts_left()]
		_set_status_color(Ui.COLOR_WARN)
	_steer_bar.value = -link.steering if receiving else 0.0 # bar grows to the right for right turns
	_throttle_bar.value = link.throttle if receiving else 0.0
	_brake_bar.value = link.brake if receiving else 0.0
	_readout.text = ("%+.0f°" % -link.steering_degrees()) if receiving else "-"
	_center_button.disabled = not receiving or _test != null
	_range_test.disabled = not receiving and _test == null
	_force_test.disabled = not receiving and _test == null
	if _test != null:
		_test_note.text = _test.status


func _exit_tree() -> void:
	if _shake_changed:
		Game.settings.save()


## A theme override re-lays the label out: only set it when it changes.
func _set_status_color(color: Color) -> void:
	if color != _status_color:
		_status_color = color
		_link_status.add_theme_color_override("font_color", color)


func _fill_ports() -> void:
	_ports.clear()
	_ports.add_item(AUTO_PORT)
	var current: String = Game.arduino.port
	var names: PackedStringArray = Game.arduino.list_port_names()
	if current != "" and not names.has(current):
		names.append(current) # keep the configured port listed even if absent
	for port_name in names:
		_ports.add_item(port_name)
		if port_name == current:
			_ports.selected = _ports.item_count - 1
	if current == "":
		_ports.selected = 0


func _on_connect() -> void:
	_failed = false
	Game.set_wheel_port("" if _ports.selected <= 0 else _ports.get_item_text(_ports.selected))


## Starts a motor test, or stops the one that is running.
func _toggle_test(kind: WheelTest.Kind) -> void:
	if _test != null:
		_end_test(false, "정지했습니다")
		return
	_test = WheelTest.new(kind, Game.arduino)
	_test.force_output = TEST_OUTPUTS[_force_share.selected]
	_test.finished.connect(_end_test)
	add_child(_test)
	_range_test.text = "정지"
	_force_test.text = "정지"
	_test_note.add_theme_color_override("font_color", Ui.COLOR_ACCENT)


func _end_test(ok: bool, message: String) -> void:
	_test.queue_free() # leaving the tree switches the motor off
	_test = null
	_range_test.text = "각도 테스트"
	_force_test.text = "힘 테스트"
	_test_note.text = message
	_test_note.add_theme_color_override("font_color", Ui.COLOR_GOOD if ok else Ui.COLOR_WARN)


func _on_calibrate() -> void:
	if Game.calibrate_wheel_center():
		_center_note.text = "보정 완료 · 센서값 %d을(를) 중앙으로 저장" % Game.arduino.steering_raw_center
		_center_note.add_theme_color_override("font_color", Ui.COLOR_GOOD)
	else:
		_center_note.text = "핸들 신호가 없습니다"
		_center_note.add_theme_color_override("font_color", Ui.COLOR_WARN)


func _heading(text: String) -> Label:
	var label := _label(text, 18, Ui.COLOR_TEXT)
	label.custom_minimum_size = Vector2(0, 34)
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	return label


func _row(title: String, control: Control, note: String = "") -> HBoxContainer:
	var row := Ui.hbox(12)
	var title_label := _label(title, 16, Ui.COLOR_TEXT)
	title_label.custom_minimum_size = Vector2(TITLE_WIDTH, 0)
	row.add_child(title_label)
	row.add_child(control)
	if note != "":
		row.add_child(_label(note, 14, Ui.COLOR_DIM))
	return row


## Labels here sit in rows next to taller controls: centre them on the row.
func _label(text: String, size: int, color: Color) -> Label:
	var label := Ui.label(text, size, color)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func _slider(low: float, high: float, step: float, value: float) -> HSlider:
	var slider := HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(Ui.CONTROL_WIDTH, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return slider


func _toggle(on: bool) -> CheckButton:
	var toggle := CheckButton.new()
	toggle.button_pressed = on
	return toggle


## A 0..1 pedal bar.
func _bar() -> ProgressBar:
	var bar := ProgressBar.new()
	bar.max_value = 1.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(Ui.CONTROL_WIDTH, 14)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.16, 0.18, 0.22)
	back.set_corner_radius_all(3)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Ui.COLOR_ACCENT
	fill.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", back)
	bar.add_theme_stylebox_override("fill", fill)
	return bar
