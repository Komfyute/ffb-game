class_name ScenarioOverlay
extends CanvasLayer
## Scenario UI. A briefing with the coping technique and a start prompt, then a
## live readout: road surface, effective grip, speed and handling state, the
## objective progress and a coach hint. When a graded lesson finishes it shows a
## reward panel with pass/fail, stars and a summary.
## Space/Enter starts, R retries, Esc returns to the menu. The overlay only emits
## requests (and polls the LessonRunner); Game connects the scene changes.

signal menu_requested
signal restart_requested

var scenario: Scenario
var car: Car
var lesson: LessonRunner

var _font := SystemFont.new()
var _brief: Control
var _info: Control
var _status: Label
var _objective: Label
var _hint: Label
var _controls: Label
var _started: bool = false

var _result: Control
var _result_title: Label
var _result_stars: Label
var _result_body: Label
var _result_shown: bool = false


func _ready() -> void:
	_font.font_names = PackedStringArray([
		"Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic",
		"Apple SD Gothic Neo", "NanumGothic", "DejaVu Sans",
	])
	layer = 10
	if car != null:
		# Keep the physics running (the raycast suspension must stay settled) but
		# lock the controls and hold the brakes, so the car neither moves nor
		# jumps when the lesson starts.
		car.controls_enabled = false
	_build()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_build_briefing(root)

	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 6)
	info.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 20)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(info)
	_status = _label("", 18, Color(0.9, 0.93, 0.97), true)
	info.add_child(_status)
	_objective = _label("", 17, Color(0.55, 0.85, 1.0), true)
	info.add_child(_objective)
	_hint = _label("", 20, Color(1.0, 0.71, 0.2), true)
	info.add_child(_hint)
	info.visible = false

	_controls = _label("Esc 메뉴   ·   R 재시작", 14, Color(0.62, 0.67, 0.73), true)
	_controls.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 20)
	_controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_controls.visible = false
	root.add_child(_controls)

	_build_result(root)

	_info = info


func _build_briefing(root: Control) -> void:
	_brief = Control.new()
	_brief.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_brief.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_brief)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.02, 0.03, 0.65)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_brief.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_brief.add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.96)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(26)
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(760.0, 0.0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)

	box.add_child(_label(_scenario_name(), 30, Color(0.95, 0.96, 0.98), false))
	if scenario != null and scenario.surface != null:
		box.add_child(_label(
			"노면: %s   ·   마찰 ×%.2f" % [
				scenario.surface.display_name, scenario.surface.friction_multiplier
			],
			16, Color(0.7, 0.75, 0.82), false
		))
	var body := _label(_briefing_text(), 18, Color(0.88, 0.9, 0.93), false)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(712.0, 0.0)
	box.add_child(body)
	box.add_child(_label(
		"Space / Enter 로 시작     ·     R 재시작     ·     Esc 메뉴",
		15, Color(0.55, 0.6, 0.66), false
	))


func _build_result(root: Control) -> void:
	_result = Control.new()
	_result.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_result.visible = false
	root.add_child(_result)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.02, 0.03, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_result.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_result.add_child(center)

	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.97)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(520.0, 0.0)
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)

	_result_title = _label("", 34, Color(0.95, 0.96, 0.98), false)
	box.add_child(_result_title)
	_result_stars = _label("", 30, Color(1.0, 0.82, 0.25), false)
	box.add_child(_result_stars)
	_result_body = _label("", 18, Color(0.86, 0.89, 0.93), false)
	box.add_child(_result_body)
	box.add_child(_label("R 다시 도전     ·     Esc 메뉴", 15, Color(0.55, 0.6, 0.66), false))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept") and not _started:
		_start()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		menu_requested.emit()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and event.physical_keycode == KEY_R:
		restart_requested.emit()
		get_viewport().set_input_as_handled()


func _start() -> void:
	_started = true
	if car != null:
		car.controls_enabled = true
	if lesson != null:
		lesson.begin()
	if _brief != null:
		_brief.visible = false
	if _info != null:
		_info.visible = true
	if _controls != null:
		_controls.visible = true


func _process(_delta: float) -> void:
	if not _started or _status == null or car == null:
		return
	if lesson != null and lesson.is_finished() and not _result_shown:
		_show_result()
	if _result_shown:
		return

	var telemetry := car.telemetry
	var surface_name: String = (
		scenario.surface.display_name if scenario != null and scenario.surface != null else "-"
	)
	if telemetry != null:
		_status.text = "%s   ·   접지 %.2f   ·   %.0f km/h   ·   %s" % [
			surface_name, _grip(), car.get_forward_speed() * 3.6, telemetry.state_label()
		]
		_hint.text = _hint_text(telemetry)
		_hint.add_theme_color_override("font_color", _hint_color(telemetry))
	else:
		_status.text = "%s   ·   접지 %.2f   ·   %.0f km/h" % [
			surface_name, _grip(), car.get_forward_speed() * 3.6
		]
		_hint.text = ""
	if lesson != null and _objective != null:
		_objective.text = lesson.progress_text()


func _show_result() -> void:
	_result_shown = true
	var passed: bool = lesson.state == LessonRunner.State.PASSED
	_result_title.text = "성공!" if passed else "실패"
	_result_title.add_theme_color_override(
		"font_color", Color(0.38, 0.82, 0.46) if passed else Color(0.95, 0.42, 0.36)
	)
	if passed:
		_result_stars.text = "★".repeat(lesson.stars) + "☆".repeat(maxi(0, 3 - lesson.stars))
	else:
		_result_stars.text = ""
	var lines := PackedStringArray()
	lines.append(lesson.message)
	lines.append("")
	lines.append_array(lesson.result_lines())
	_result_body.text = "\n".join(lines)
	_result.visible = true


## Guidance for the currently detected hazard, most severe first.
func _hint_text(telemetry: VehicleTelemetry) -> String:
	if telemetry.spun_out:
		return "차가 돌았습니다 — 조향을 풀고 브레이크로 감속하세요."
	if telemetry.oversteer:
		return "오버스티어 — 뒤가 흐릅니다. 카운터스티어, 액셀은 부드럽게."
	if telemetry.understeer:
		return "언더스티어 — 앞이 밀립니다. 핸들을 더 꺾지 말고 감속하세요."
	if telemetry.lockup:
		return "바퀴가 잠겼습니다 — 브레이크를 살짝 풀었다 다시 밟으세요."
	if telemetry.wheelspin:
		return "구동륜이 헛돕니다 — 가속 페달을 살짝 떼세요."
	if telemetry.sliding:
		return "미끄러짐 — 조향·가속·제동을 부드럽게, 시선은 가려는 방향으로."
	return ""


func _hint_color(telemetry: VehicleTelemetry) -> Color:
	if telemetry.spun_out or telemetry.sliding or telemetry.wheelspin or telemetry.lockup:
		return Color(0.95, 0.42, 0.36)
	if telemetry.understeer or telemetry.oversteer:
		return Color(1.0, 0.71, 0.2)
	return Color(0.7, 0.75, 0.82)


## Effective tyre friction (all wheels share the same value after the surface
## multiplier, so the first wheel is representative).
func _grip() -> float:
	var wheels := car.get_wheels()
	return wheels[0].friction if not wheels.is_empty() else 0.0


func _scenario_name() -> String:
	return scenario.display_name if scenario != null else "시뮬레이션"


func _briefing_text() -> String:
	if scenario != null and scenario.course != null and not scenario.course.objective.is_empty():
		var title: String = scenario.course.title
		var body: String = scenario.course.objective
		if title.is_empty():
			return body
		return title + "\n\n" + body
	if scenario != null and not scenario.briefing.is_empty():
		return scenario.briefing
	return "준비되면 시작하세요."


func _label(text: String, font_size: int, color: Color, outline: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", _font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if outline:
		label.add_theme_constant_override("outline_size", 4)
		label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	return label