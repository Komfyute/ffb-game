class_name LevelHud
extends CanvasLayer
## The level's screen: a briefing (situation, technique, stages, weather and car)
## that holds the car until Space/Enter; then the live readout (surface under
## the tyres, grip, speed, handling state), the current stage and its progress,
## event popups and a coach line that reacts to what the car is doing; finally
## a result panel with pass/fail, stars, score and what went right or wrong.
## R restarts; Esc pauses (on the result panel: back to the menu). It only
## reads the session and emits requests; Game does the scene changes.
## A time trial skips the briefing: once shown (shown()) it counts down 3-2-1,
## times the lap, then ranks it in the top ten (records).

signal menu_requested
signal pause_requested
signal restart_requested
signal finished(passed: bool)

const COLOR_TEXT := Color(0.92, 0.94, 0.97)
const COLOR_DIM := Color(0.6, 0.65, 0.72)
const COLOR_ACCENT := Color(0.55, 0.85, 1.0)
const COLOR_WARN := Color(1.0, 0.72, 0.22)
const COLOR_DANGER := Color(0.98, 0.42, 0.36)
const COLOR_GOOD := Color(0.42, 0.86, 0.5)

var session: DrivingSession
## Where time-trial laps are saved; null = not saved (tests).
var records: LapRecords

const COUNTDOWN := 3.0

var _started: bool = false
var _result_shown: bool = false

var _brief: Control
var _live: Control
var _status: Label
var _stage: Label
var _progress: Label
var _coach: Label
var _popup: Label
var _popup_time: float = 0.0
var _result: Control
var _result_title: Label
var _result_stars: Label
var _result_body: Label
var _shown: bool = false
var _coach_color := Color.TRANSPARENT
var _countdown: float = -1.0 # seconds left; < 0 = not counting
var _big: Label # countdown digits, then the lap timer
var _best: Label


func _ready() -> void:
	layer = 10
	if session != null and session.car != null:
		# Keep the physics running so the suspension settles, but hold the car.
		session.car.controls_enabled = false
	_build()
	if session != null and session.runner != null:
		session.runner.message.connect(_on_message)
		session.runner.stage_started.connect(_on_stage_started)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept") and _shown and not _started and not _is_time_trial():
		start()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		# On the result panel Esc leaves; during the drive it pauses.
		if _result_shown:
			menu_requested.emit()
		else:
			pause_requested.emit()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_R:
		restart_requested.emit()
		get_viewport().set_input_as_handled()


## Called once the drive is on screen (the loading cover is gone): the
## briefing takes Enter from now on, a time trial starts its countdown.
func shown() -> void:
	_shown = true
	if _is_time_trial() and not _started and _countdown < 0.0:
		_countdown = COUNTDOWN
		_big.visible = true
		var best: Array[Dictionary] = records.top(session.level.id) if records != null else []
		_best.text = "최고 기록  " + LapRecords.format_time(float(best[0].time)) if not best.is_empty() else "첫 기록에 도전하세요"


func _is_time_trial() -> bool:
	return session != null and session.level.time_trial


## Leaves the briefing and starts the attempt.
func start() -> void:
	if _started:
		return
	_started = true
	if session != null:
		session.car.controls_enabled = true
		session.runner.begin()
	_brief.visible = false
	_live.visible = true


func _process(delta: float) -> void:
	if _popup_time > 0.0:
		_popup_time -= delta
		_popup.modulate.a = clampf(_popup_time / 0.4, 0.0, 1.0)
		if _popup_time <= 0.0:
			_popup.visible = false
	if _countdown >= 0.0:
		_countdown -= delta
		_big.text = str(ceili(_countdown)) if _countdown > 0.0 else ""
		if _countdown <= 0.0:
			_countdown = -1.0
			start()
			_on_message("GO!", "info", 0.8)
	if not _started or session == null:
		return
	var runner: LevelRunner = session.runner
	if runner.is_finished() and not _result_shown:
		_show_result()
	if _result_shown:
		return
	_update_live(runner)


func _update_live(runner: LevelRunner) -> void:
	var car: Car = session.car
	var metrics: DrivingMetrics = runner.metrics
	var surface_name: String = metrics.surface.display_name if metrics.surface != null else "-"
	var state: String = car.telemetry.state_label() if car.telemetry != null else ""
	_status.text = "%s   ·   접지 %.2f   ·   %.0f km/h   ·   %s" % [
		surface_name, metrics.grip, absf(car.get_forward_speed()) * 3.6, state
	]
	if session.level.time_trial:
		_big.text = LapRecords.format_time(runner.elapsed)
		_progress.text = "랩 %d%%" % floori(runner.lap_progress() * 100.0)
		return
	_progress.text = runner.progress_text()
	var coach: Array = _coach_line(car, metrics)
	_coach.text = coach[0]
	# A theme override re-lays the label out: only set it when it changes.
	if coach[1] != _coach_color:
		_coach_color = coach[1]
		_coach.add_theme_color_override("font_color", _coach_color)


## What to tell the driver right now: [text, colour], most urgent first.
func _coach_line(car: Car, metrics: DrivingMetrics) -> Array:
	var t: VehicleTelemetry = car.telemetry
	if t == null:
		return ["", COLOR_DIM]
	var speed_kmh: float = car.linear_velocity.length() * 3.6
	var profile: SurfaceProfile = metrics.surface
	if t.spun_out:
		return ["스핀 — 브레이크를 끝까지 밟고, 차가 멈출 때까지 기다리세요.", COLOR_DANGER]
	if profile != null and profile.aquaplane_start_kmh > 0.0 and speed_kmh > profile.aquaplane_start_kmh:
		return ["수막현상 — 액셀에서 발을 떼고 핸들은 똑바로. 급제동·급조향 금지.", COLOR_DANGER]
	if t.oversteer:
		return ["오버스티어 — 미끄러지는 쪽으로 핸들을 살짝(카운터스티어), 액셀은 부드럽게.", COLOR_WARN]
	if t.understeer:
		return ["언더스티어 — 핸들을 더 꺾지 말고 액셀을 떼서 속도를 줄이세요.", COLOR_WARN]
	if car.abs_active != 0:
		return ["ABS 작동 중 — 브레이크를 계속 밟은 채, 피할 방향으로 조향하세요.", COLOR_ACCENT]
	if t.lockup:
		return ["바퀴 잠김 — 브레이크를 살짝 풀었다가 다시 밟으세요.", COLOR_DANGER]
	if t.wheelspin:
		return ["바퀴가 헛돕니다 — 액셀을 살짝 떼고 천천히 출발하세요.", COLOR_WARN]
	if t.sliding:
		return ["미끄러짐 — 조향·가속·제동을 부드럽게, 시선은 가려는 방향으로.", COLOR_WARN]
	if metrics.off_road:
		return ["도로 밖 — 급하게 핸들을 꺾지 말고 속도를 줄여 천천히 복귀하세요.", COLOR_WARN]
	if metrics.grip < 0.3:
		return ["접지력이 매우 낮습니다 — 조작을 최소한으로, 일정하게 유지하세요.", COLOR_ACCENT]
	return ["", COLOR_DIM]


func _on_message(text: String, kind: String, seconds: float) -> void:
	_popup.text = text
	var color: Color = COLOR_TEXT
	match kind:
		"warning":
			color = COLOR_WARN
		"danger":
			color = COLOR_DANGER
	_popup.add_theme_color_override("font_color", color)
	_popup.visible = true
	_popup.modulate.a = 1.0
	_popup_time = seconds


func _on_stage_started(index: int, stage: LevelStage) -> void:
	var count: int = session.level.stages.size()
	_stage.text = "%d/%d  %s\n%s" % [index + 1, count, stage.title, stage.instruction]
	if index > 0 or count > 1:
		_on_message(stage.title, "info", 2.0)


func _show_result() -> void:
	_result_shown = true
	var runner: LevelRunner = session.runner
	if session.level.time_trial:
		_show_lap_result(runner)
		return
	var passed: bool = runner.state == LevelRunner.State.PASSED
	_result_title.text = "성공!" if passed else "실패"
	_result_title.add_theme_color_override("font_color", COLOR_GOOD if passed else COLOR_DANGER)
	_result_stars.text = ("★".repeat(runner.stars) + "☆".repeat(3 - runner.stars)) if passed else ""
	var lines := PackedStringArray([runner.result_reason, ""])
	lines.append_array(runner.result_lines())
	_result_body.text = "\n".join(lines)
	_result.visible = true
	_live.visible = false
	finished.emit(passed)


func _show_lap_result(runner: LevelRunner) -> void:
	var level_id: String = session.level.id
	var weather: String = session.conditions.display_name if session.conditions != null else ""
	var rank: int = records.add(level_id, runner.elapsed, session.preset.display_name, weather) if records != null else 0
	_result_title.text = "기록  " + LapRecords.format_time(runner.elapsed)
	_result_title.add_theme_color_override("font_color", COLOR_TEXT)
	_result_stars.text = "신기록!" if rank == 1 else ("%d위" % rank if rank > 0 else "")
	var lines := PackedStringArray(["TOP 10"])
	if records != null:
		var list: Array[Dictionary] = records.top(level_id)
		for i in list.size():
			var entry: Dictionary = list[i]
			lines.append("%s%2d.  %s   %s · %s · %s" % ["▶ " if i + 1 == rank else "   ", i + 1,
				LapRecords.format_time(float(entry.time)), entry.car, entry.weather, entry.date])
	_result_body.text = "\n".join(lines)
	_result.visible = true
	_live.visible = false
	_big.visible = false
	finished.emit(true)


# --- Layout ------------------------------------------------------------------

func _build() -> void:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_build_briefing(root)
	_build_live(root)
	_build_result(root)
	_big = _label("", 64, COLOR_TEXT, true)
	_big.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_big.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_big.offset_top = 24.0
	_big.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_big.visible = false
	root.add_child(_big)
	if _is_time_trial():
		_brief.visible = false
		_best = _label("", 20, COLOR_DIM, true)
		_best.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_best.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_best.offset_top = 104.0
		_best.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_live.add_child(_best)
		_popup.offset_top = 170.0


func _build_briefing(root: Control) -> void:
	_brief = _overlay(root, 0.68)
	var box := _panel(_brief, 820.0)
	var level: Level = session.level if session != null else null
	if level == null:
		return
	var header := "%s   ·   %s" % [level.category, level.title] if not level.category.is_empty() else level.title
	box.add_child(_label(header, 30, COLOR_TEXT, false))
	var conditions_name: String = session.conditions.display_name if session.conditions != null else "맑음"
	box.add_child(_label("날씨: %s     차량: %s" % [conditions_name, session.preset.display_name], 16, COLOR_DIM, false))
	if not level.briefing.is_empty():
		box.add_child(_wrapped(level.briefing, 18, COLOR_TEXT, 772.0))
	if not level.tips.is_empty():
		var tips := PackedStringArray()
		for tip in level.tips:
			tips.append("·  " + tip)
		box.add_child(_wrapped("\n".join(tips), 17, COLOR_ACCENT, 772.0))
	if level.stages.size() > 0:
		var stages := PackedStringArray()
		for i in level.stages.size():
			stages.append("%d. %s" % [i + 1, level.stages[i].title])
		box.add_child(_wrapped("과제\n" + "\n".join(stages), 16, COLOR_DIM, 772.0))
	else:
		box.add_child(_label("자유 주행 — 목표와 채점 없이 마음껏 달려 보세요.", 16, COLOR_DIM, false))
	box.add_child(_label("Space / Enter 시작     ·     R 재시작     ·     Esc 일시정지", 15, COLOR_DIM, false))


func _build_live(root: Control) -> void:
	_live = Control.new()
	_live.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.visible = false
	root.add_child(_live)

	var info := VBoxContainer.new()
	info.add_theme_constant_override("separation", 6)
	info.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT, Control.PRESET_MODE_MINSIZE, 20)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.add_child(info)
	_status = _label("", 18, COLOR_TEXT, true)
	info.add_child(_status)
	_stage = _label("", 18, COLOR_TEXT, true)
	info.add_child(_stage)
	_progress = _label("", 18, COLOR_ACCENT, true)
	info.add_child(_progress)
	_coach = _label("", 20, COLOR_WARN, true)
	info.add_child(_coach)

	_popup = _label("", 30, COLOR_TEXT, true)
	_popup.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_popup.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_popup.offset_top = 120.0
	_popup.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_popup.visible = false
	root.add_child(_popup)

	var keys := _label("Esc 일시정지   ·   R 재시작", 14, COLOR_DIM, true)
	keys.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 20)
	_live.add_child(keys)


func _build_result(root: Control) -> void:
	_result = _overlay(root, 0.55)
	_result.visible = false
	var box := _panel(_result, 560.0)
	_result_title = _label("", 34, COLOR_TEXT, false)
	box.add_child(_result_title)
	_result_stars = _label("", 30, Color(1.0, 0.82, 0.25), false)
	box.add_child(_result_stars)
	_result_body = _label("", 18, COLOR_TEXT, false)
	box.add_child(_result_body)
	box.add_child(_label("R 다시 도전     ·     Esc 메뉴", 15, COLOR_DIM, false))


func _overlay(root: Control, dim_alpha: float) -> Control:
	var overlay := Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(overlay)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.02, 0.03, dim_alpha)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(dim)
	return overlay


func _panel(overlay: Control, width: float) -> VBoxContainer:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.07, 0.09, 0.96)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(26)
	panel.add_theme_stylebox_override("panel", style)
	panel.custom_minimum_size = Vector2(width, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	panel.add_child(box)
	return box


func _wrapped(text: String, size: int, color: Color, width: float) -> Label:
	var label := _label(text, size, color, false)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(width, 0.0)
	return label


func _label(text: String, size: int, color: Color, outline: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if outline:
		label.add_theme_constant_override("outline_size", 4)
		label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	return label
