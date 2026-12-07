extends Control
## Wheel force tuning screen (no car, no map): five sliders for the strength of
## the steering wheel's force and the motor guard's limits (MotorGuard), and
## buttons that play typical forces through the real output path so each
## change can be felt at once: a centring spring like a fast corner, road
## bumps, a crash, a long hard push. The plot shows what was asked for and what
## the motor got. Values apply while dragging and are saved in the settings
## (user://settings.cfg). Any key stops the forces; Esc goes back to the menu.
## Without a wheel connected it still plots what would be sent.

## Seconds of history in the plot, one sample per physics tick.
const PLOT_SECONDS := 6.0
## The spring reaches full scale at this wheel angle (degrees).
const SPRING_FULL_DEGREES := 120.0

## Slider rows: settings key, title, min, max, step, value format, hint.
const ROWS: Array[Array] = [
	["force_gain", "세기", 0.1, 1.0, 0.05, "%.2f배", "모든 힘의 배율. 평소 느낌은 이것으로 맞춥니다"],
	["force_limit", "최대 출력", 0.1, 1.0, 0.05, "%.0f%%", "모터에 보내는 가장 큰 출력. 축이 버티는 값보다 낮게"],
	["protect_from", "보호 시작", 0.5, 1.0, 0.05, "%.0f%%", "최대 출력의 이 비율 아래는 물리 그대로, 위만 다듬습니다"],
	["burst_seconds", "큰 힘 허용", 0.1, 5.0, 0.1, "%.1f초", "보호 시작을 넘는 힘이 이어질 수 있는 시간"],
	["soften_ms", "충격 완화", 0.0, 200.0, 5.0, "%.0f ms", "큰 힘이 갑자기 올 때 올라가는 데 걸리는 시간 (0 = 즉시)"],
]

var _link: ArduinoLink = Game.arduino
var _spring: CheckButton
var _status: Label
var _plot: Control
var _wanted := PackedFloat32Array()
var _sent := PackedFloat32Array()
var _head: int = 0
# The force being played, as a share of full scale before the gain.
var _event_share: float = 0.0
var _event_left: float = 0.0
var _event_wave_hz: float = 0.0
var _clock: float = 0.0


func _ready() -> void:
	var count: int = int(PLOT_SECONDS * Engine.physics_ticks_per_second)
	_wanted.resize(count)
	_sent.resize(count)
	add_child(Ui.backdrop(Ui.COLOR_BG))
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 40)
	add_child(margin)
	var page := Ui.vbox(18)
	margin.add_child(page)

	var top := Ui.hbox(20)
	page.add_child(top)
	top.add_child(Ui.label("핸들 힘 튜닝", 30, Ui.COLOR_TEXT))
	_status = Ui.label("", 16, Ui.COLOR_DIM)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	top.add_child(_status)
	var back := Ui.button("메뉴로 (Esc)", 16, Vector2(140, 40))
	back.pressed.connect(Game.go_to_menu)
	top.add_child(back)

	var columns := Ui.hbox(40)
	page.add_child(columns)
	var sliders := Ui.vbox(12)
	columns.add_child(sliders)
	for row in ROWS:
		sliders.add_child(_slider_row(row))
	var defaults := Ui.button("기본값으로", 16, Vector2(140, 40))
	defaults.pressed.connect(_restore_defaults)
	sliders.add_child(defaults)

	var play := Ui.vbox(12)
	columns.add_child(play)
	play.add_child(Ui.label("힘 재현  ·  아무 키나 누르면 정지", 18, Ui.COLOR_TEXT))
	_spring = CheckButton.new()
	_spring.text = "센터링 (고속 코너): 핸들을 돌린 만큼 되돌리는 힘"
	play.add_child(_spring)
	play.add_child(_event_button("요철", "작고 빠른 힘이 2초 동안 좌우로", 0.4, 2.0, 12.0))
	play.add_child(_event_button("연석", "중간 크기 충격 한 번", 0.9, 0.12, 0.0))
	play.add_child(_event_button("충돌", "아주 큰 힘이 순간적으로", 2.5, 0.15, 0.0))
	play.add_child(_event_button("계속 미는 큰 힘", "최대 크기 힘이 5초 동안 (보호가 걸리는지 확인)", 1.5, 5.0, 0.0))
	var stop := Ui.button("정지", 16, Vector2(140, 40))
	stop.pressed.connect(_stop_forces)
	play.add_child(stop)

	_plot = Control.new()
	_plot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_plot.custom_minimum_size = Vector2(0, 260)
	_plot.draw.connect(_draw_plot)
	page.add_child(_plot)
	page.add_child(Ui.label("회색: 게임이 요청한 출력   ·   파랑: 모터에 보낸 출력   ·   점선: 최대 출력과 보호 시작", 14, Ui.COLOR_DIM))


func _exit_tree() -> void:
	_link.stop_motor()
	Game.settings.save()


# In _input, before the buttons: a key never presses a focused button here.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		_stop_forces()
		if event.is_action("ui_cancel"):
			Game.go_to_menu()
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	_clock += delta
	var share: float = 0.0
	if _spring.button_pressed and _link.is_receiving():
		# Turned left (positive degrees), the road pushes the wheel clockwise.
		share += _link.handwheel_degrees / SPRING_FULL_DEGREES
	if _event_left > 0.0:
		_event_left -= delta
		share += _event_share * (signf(sin(_clock * TAU * _event_wave_hz)) if _event_wave_hz > 0.0 else 1.0)
	_link.send_force(share * _link.full_scale_torque)
	_wanted[_head] = share * _link.gain
	_sent[_head] = float(_link.force_command) / 32767.0 * (-1.0 if _link.invert_force else 1.0)
	_head = (_head + 1) % _wanted.size()


func _process(_delta: float) -> void:
	var guard: MotorGuard = _link.guard
	var wheel: String = "핸들 %+.0f°" % -_link.handwheel_degrees if _link.is_receiving() else "핸들 연결 안 됨 (그래프만 표시)"
	_status.text = "%s   ·   큰 힘 사용 %d%%%s" % [wheel, roundi(guard.used * 100.0), "   ·   보호 중" if guard.protecting else ""]
	_status.add_theme_color_override("font_color", Ui.COLOR_WARN if guard.protecting else Ui.COLOR_DIM)
	_plot.queue_redraw()


func _slider_row(row: Array) -> Control:
	var key: String = row[0]
	var percent: bool = String(row[5]).ends_with("%%")
	var box := Ui.vbox(2)
	var line := Ui.hbox(12)
	box.add_child(line)
	var title := Ui.label(row[1], 17, Ui.COLOR_TEXT)
	title.custom_minimum_size = Vector2(110, 0)
	line.add_child(title)
	var slider := HSlider.new()
	slider.name = key
	slider.min_value = row[2]
	slider.max_value = row[3]
	slider.step = row[4]
	slider.custom_minimum_size = Vector2(320, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(slider)
	var value := Ui.label("", 17, Ui.COLOR_ACCENT)
	value.custom_minimum_size = Vector2(80, 0)
	line.add_child(value)
	box.add_child(Ui.label(row[6], 13, Ui.COLOR_DIM))
	slider.value_changed.connect(func(v: float) -> void:
		value.text = String(row[5]) % (v * 100.0 if percent else v)
		Game.settings.set(key, v)
		Game.settings.apply_force(_link))
	slider.value = Game.settings.get(key)
	slider.value_changed.emit(slider.value) # also shows a value equal to the minimum
	slider.drag_ended.connect(func(_changed: bool) -> void: Game.settings.save())
	return box


func _event_button(title: String, hint: String, share: float, seconds: float, wave_hz: float) -> Control:
	var line := Ui.hbox(12)
	var button := Ui.button(title, 16, Vector2(160, 40))
	button.pressed.connect(func() -> void:
		_event_share = share
		_event_left = seconds
		_event_wave_hz = wave_hz)
	line.add_child(button)
	var note := Ui.label(hint, 14, Ui.COLOR_DIM)
	note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(note)
	return line


func _stop_forces() -> void:
	_event_left = 0.0
	_spring.button_pressed = false


func _restore_defaults() -> void:
	var defaults := GameSettings.new()
	for row in ROWS:
		(find_child(row[0], true, false) as HSlider).value = defaults.get(row[0])
	Game.settings.save()


## Output over time: full height = full motor output either way.
func _draw_plot() -> void:
	var size: Vector2 = _plot.size
	var mid: float = size.y * 0.5
	_plot.draw_rect(Rect2(Vector2.ZERO, size), Ui.COLOR_PANEL)
	_plot.draw_line(Vector2(0, mid), Vector2(size.x, mid), Color(1, 1, 1, 0.15))
	var guard: MotorGuard = _link.guard
	for level in [guard.limit, guard.knee()]:
		for side in [-1.0, 1.0]:
			var y: float = mid - side * level * mid
			_plot.draw_dashed_line(Vector2(0, y), Vector2(size.x, y), Color(Ui.COLOR_WARN, 0.5), 1.0, 6.0)
	var count: int = _wanted.size()
	var wanted := PackedVector2Array()
	var sent := PackedVector2Array()
	for i in count:
		var index: int = (_head + i) % count
		var x: float = size.x * i / (count - 1)
		wanted.append(Vector2(x, mid - clampf(_wanted[index], -1.0, 1.0) * mid))
		sent.append(Vector2(x, mid - _sent[index] * mid))
	_plot.draw_polyline(wanted, Color(1, 1, 1, 0.35), 1.0)
	_plot.draw_polyline(sent, Ui.COLOR_ACCENT, 2.0)
