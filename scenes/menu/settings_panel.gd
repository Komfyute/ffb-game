class_name SettingsPanel
extends VBoxContainer
## Settings, used by the pause menu and the main menu:
## - graphics preset;
## - driving assists (ABS, TCS, power steering) of the car being driven, for
##   this drive only (only when a car is given);
## - the steering wheel: connection status and port, live readout of wheel
##   and pedals, centre calibration (the current sensor reading becomes
##   straight ahead).
## Changes apply at once; graphics and wheel settings are saved through Game.

const COLOR_TEXT := Color(0.94, 0.95, 0.98)
const COLOR_DIM := Color(0.62, 0.67, 0.74)
const COLOR_GOOD := Color(0.42, 0.86, 0.5)
const COLOR_WARN := Color(1.0, 0.72, 0.22)
const AUTO_PORT := "자동 찾기"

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


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_theme_constant_override("separation", 10)
	_build()


func _on_connect_failed() -> void:
	_failed = true


func _build() -> void:
	add_child(_heading("그래픽"))
	var graphics := _option()
	for quality_name in GraphicsQuality.NAMES:
		graphics.add_item(quality_name)
	graphics.selected = Game.graphics_quality
	graphics.item_selected.connect(func(i: int) -> void: Game.graphics_quality = i as GraphicsQuality.Quality)
	add_child(_row("품질", graphics, "내장 그래픽이면 '보통'이나 '낮음'"))
	var shake := HSlider.new()
	shake.min_value = 0.0
	shake.max_value = 2.0
	shake.step = 0.1
	shake.value = Game.settings.camera_shake
	shake.custom_minimum_size = Vector2(220, 0)
	shake.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var shake_value := _label("", 15, COLOR_DIM)
	var show_shake := func(v: float) -> void:
		shake_value.text = "끔  ·  멀미가 나면 끄세요" if v <= 0.0 else "%d%%" % roundi(v * 100.0)
	show_shake.call(shake.value)
	shake.value_changed.connect(func(v: float) -> void:
		Game.set_camera_shake(v, false) # saved once, when the panel closes
		_shake_changed = true
		show_shake.call(v))
	var shake_row := _row("카메라 흔들림", shake)
	shake_row.add_child(shake_value)
	add_child(shake_row)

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
		var assist := HSlider.new()
		assist.min_value = 0.0
		assist.max_value = 0.95
		assist.step = 0.05
		assist.value = car.power_steering_assist
		assist.custom_minimum_size = Vector2(220, 0)
		assist.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var assist_value := _label("", 15, COLOR_DIM)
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
	add_child(_row("사용", _wheel_toggle, "켜면 연결을 시도하고, 안 되면 다시 꺼집니다"))
	_link_status = _label("", 16, COLOR_DIM)
	add_child(_row("상태", _link_status))
	_ports = _option()
	var refresh := _button("새로고침")
	refresh.pressed.connect(_fill_ports)
	var connect := _button("연결")
	connect.pressed.connect(_on_connect)
	var port_row := _row("포트", _ports)
	port_row.add_child(refresh)
	port_row.add_child(connect)
	add_child(port_row)
	_fill_ports()

	# A slider whose knob shows the wheel (centre = straight ahead).
	_steer_bar = HSlider.new()
	_steer_bar.min_value = -1.0
	_steer_bar.max_value = 1.0
	_steer_bar.step = 0.0
	_steer_bar.editable = false
	_steer_bar.focus_mode = Control.FOCUS_NONE
	_steer_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_steer_bar.custom_minimum_size = Vector2(220, 0)
	_steer_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_readout = _label("", 15, COLOR_DIM)
	var steer_row := _row("핸들", _steer_bar)
	steer_row.add_child(_readout)
	add_child(steer_row)
	_throttle_bar = _bar(0.0, 1.0)
	_brake_bar = _bar(0.0, 1.0)
	var pedals := HBoxContainer.new()
	pedals.add_theme_constant_override("separation", 12)
	pedals.add_child(_throttle_bar)
	pedals.add_child(_label("브레이크", 16, COLOR_TEXT))
	pedals.add_child(_brake_bar)
	add_child(_row("가속", pedals))

	_center_button = _button("중앙 보정")
	_center_button.pressed.connect(_on_calibrate)
	_center_note = _label("핸들을 똑바로 놓고 누르세요", 14, COLOR_DIM)
	var center_row := _row("", _center_button)
	center_row.add_child(_center_note)
	add_child(center_row)


func _process(_delta: float) -> void:
	var link: ArduinoLink = Game.arduino
	if link == null:
		return
	_wheel_toggle.set_pressed_no_signal(link.enabled)
	if not link.enabled:
		_link_status.text = "연결 실패 · 꺼짐 (핸들 연결과 포트를 확인하세요)" if _failed else "꺼짐 (키보드로 조작)"
		_set_status_color(COLOR_WARN if _failed else COLOR_DIM)
	elif link.is_receiving():
		_link_status.text = "연결됨 · %s · %d Hz" % [link.get_port_name(), link.frames_per_second]
		_set_status_color(COLOR_GOOD)
	elif link.is_link_open():
		_link_status.text = "%s 열림 · 신호 없음" % link.get_port_name()
		_set_status_color(COLOR_WARN)
	else:
		var target: String = link.port if link.port != "" else AUTO_PORT
		_link_status.text = "%s 연결 시도 중 · 남은 시도 %d회" % [target, link.attempts_left()]
		_set_status_color(COLOR_WARN)
	var receiving: bool = link.is_receiving()
	_steer_bar.value = -link.steering if receiving else 0.0 # bar grows to the right for right turns
	_throttle_bar.value = link.throttle if receiving else 0.0
	_brake_bar.value = link.brake if receiving else 0.0
	_readout.text = ("%+.0f°" % -link.steering_degrees()) if receiving else "-"
	_center_button.disabled = not receiving


func _exit_tree() -> void:
	if _shake_changed:
		Game.settings.save()
		_shake_changed = false


## A theme override re-lays the label out: only set it when it changes.
func _set_status_color(color: Color) -> void:
	if color != _status_color:
		_status_color = color
		_link_status.add_theme_color_override("font_color", color)


func _fill_ports() -> void:
	var link: ArduinoLink = Game.arduino
	_ports.clear()
	_ports.add_item(AUTO_PORT)
	var current: String = link.port if link != null else ""
	var names: PackedStringArray = link.list_port_names() if link != null else PackedStringArray()
	if current != "" and not names.has(current):
		names.append(current) # keep the configured port listed even if absent
	for name in names:
		_ports.add_item(name)
		if name == current:
			_ports.selected = _ports.item_count - 1
	if current == "":
		_ports.selected = 0


func _on_connect() -> void:
	var name: String = "" if _ports.selected <= 0 else _ports.get_item_text(_ports.selected)
	_failed = false
	Game.set_wheel_port(name)


func _on_calibrate() -> void:
	if Game.calibrate_wheel_center():
		_center_note.text = "보정 완료 · 센서값 %d을(를) 중앙으로 저장" % Game.arduino.steering_raw_center
		_center_note.add_theme_color_override("font_color", COLOR_GOOD)
	else:
		_center_note.text = "핸들 신호가 없습니다"
		_center_note.add_theme_color_override("font_color", COLOR_WARN)


func _heading(text: String) -> Label:
	var label := _label(text, 18, COLOR_TEXT)
	label.custom_minimum_size = Vector2(0, 34)
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	return label


func _row(title: String, control: Control, note: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var name := _label(title, 16, COLOR_TEXT)
	name.custom_minimum_size = Vector2(110, 0)
	row.add_child(name)
	row.add_child(control)
	if note != "":
		row.add_child(_label(note, 14, COLOR_DIM))
	return row


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func _option() -> OptionButton:
	var option := OptionButton.new()
	option.add_theme_font_size_override("font_size", 16)
	option.custom_minimum_size = Vector2(220, 0)
	return option


func _button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.add_theme_font_size_override("font_size", 16)
	button.custom_minimum_size = Vector2(110, 0)
	return button


func _toggle(on: bool) -> CheckButton:
	var toggle := CheckButton.new()
	toggle.button_pressed = on
	return toggle


func _bar(low: float, high: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.min_value = low
	bar.max_value = high
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(220, 14)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.16, 0.18, 0.22)
	back.set_corner_radius_all(3)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.55, 0.85, 1.0)
	fill.set_corner_radius_all(3)
	bar.add_theme_stylebox_override("background", back)
	bar.add_theme_stylebox_override("fill", fill)
	return bar
