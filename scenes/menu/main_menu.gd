extends Control
## Main menu: every level, grouped by category, all free to pick. Selecting one
## shows its situation, weather and recommended car; the car can be changed,
## and for free driving the weather too. Levels, cars and weather all come from
## resource folders (LevelCatalog, VehicleCatalog), so new content needs no
## menu changes.

const COLOR_TEXT := Color(0.94, 0.95, 0.98)
const COLOR_DIM := Color(0.62, 0.67, 0.74)
const COLOR_ACCENT := Color(0.55, 0.85, 1.0)
const COLOR_STAR := Color(1.0, 0.82, 0.25)

var _levels: Array[Level] = []
var _presets: Array[VehiclePreset] = []
var _conditions: Array[RoadConditions] = []
var _selected: Level

var _title: Label
var _meta: Label
var _summary: Label
var _briefing: Label
var _vehicle: OptionButton
var _vehicle_spec: Label
var _weather_row: Control
var _weather: OptionButton
var _start: Button
var _level_buttons: Dictionary[Level, Button] = {}
var _settings_overlay: Control = null


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_levels = LevelCatalog.all()
	_presets = VehicleCatalog.all()
	_conditions = LevelCatalog.conditions()
	_build()
	if not _levels.is_empty():
		_select(_levels[0])


func _unhandled_input(event: InputEvent) -> void:
	if _settings_overlay != null:
		if event.is_action_pressed("ui_cancel"):
			_close_settings()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_accept") and _selected != null:
		_on_start()
		get_viewport().set_input_as_handled()


func _build() -> void:
	var background := ColorRect.new()
	background.color = Color(0.05, 0.06, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	add_child(margin)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 18)
	margin.add_child(outer)
	var header := HBoxContainer.new()
	var app_title := _label("운전교실 시뮬레이터", 36, COLOR_TEXT)
	app_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(app_title)
	var settings_button := Button.new()
	settings_button.text = "설정"
	settings_button.custom_minimum_size = Vector2(120, 44)
	settings_button.add_theme_font_size_override("font_size", 18)
	settings_button.pressed.connect(_open_settings)
	header.add_child(settings_button)
	outer.add_child(header)
	outer.add_child(_label("상황을 골라 대처법을 익혀 보세요. 모든 레벨을 자유롭게 고를 수 있습니다.", 16, COLOR_DIM))

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 28)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(columns)

	# Left: the level list.
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(430, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	columns.add_child(scroll)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for category in LevelCatalog.categories(_levels):
		list.add_child(_label(category, 15, COLOR_DIM))
		for level in _levels:
			if level.category == category:
				var button := _level_button(level)
				list.add_child(button)
				_level_buttons[level] = button
		list.add_child(_spacer(8))

	# Right: details and setup.
	var detail_panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.11)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(24)
	detail_panel.add_theme_stylebox_override("panel", style)
	detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_child(detail_panel)
	var detail := VBoxContainer.new()
	detail.add_theme_constant_override("separation", 12)
	detail_panel.add_child(detail)
	_title = _label("", 28, COLOR_TEXT)
	detail.add_child(_title)
	_meta = _label("", 15, COLOR_DIM)
	detail.add_child(_meta)
	_summary = _wrapped("", 18, COLOR_ACCENT)
	detail.add_child(_summary)
	_briefing = _wrapped("", 16, COLOR_TEXT)
	_briefing.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.add_child(_briefing)

	var vehicle_row := HBoxContainer.new()
	vehicle_row.add_theme_constant_override("separation", 12)
	vehicle_row.add_child(_label("차량", 16, COLOR_TEXT))
	_vehicle = _option()
	_vehicle.item_selected.connect(func(_i: int) -> void: _update_vehicle_spec())
	vehicle_row.add_child(_vehicle)
	_vehicle_spec = _label("", 14, COLOR_DIM)
	vehicle_row.add_child(_vehicle_spec)
	detail.add_child(vehicle_row)

	var weather_row := HBoxContainer.new()
	weather_row.add_theme_constant_override("separation", 12)
	weather_row.add_child(_label("날씨", 16, COLOR_TEXT))
	_weather = _option()
	for c in _conditions:
		_weather.add_item(c.display_name)
	weather_row.add_child(_weather)
	detail.add_child(weather_row)
	_weather_row = weather_row


	_start = Button.new()
	_start.text = "시작  (Enter)"
	_start.custom_minimum_size = Vector2(0, 52)
	_start.add_theme_font_size_override("font_size", 20)
	_start.pressed.connect(_on_start)
	detail.add_child(_start)
	detail.add_child(_label("안전벨트를 매고, 조작은 부드럽게.", 14, COLOR_DIM))


## Settings over the menu (graphics, steering wheel); Esc or 닫기 closes.
func _open_settings() -> void:
	if _settings_overlay != null:
		return
	_settings_overlay = ColorRect.new()
	(_settings_overlay as ColorRect).color = Color(0.02, 0.03, 0.05, 0.8)
	_settings_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_settings_overlay)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.11)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	box.add_child(_label("설정", 28, COLOR_TEXT))
	var settings := SettingsPanel.new()
	settings.custom_minimum_size = Vector2(780, 0)
	box.add_child(settings)
	var close := Button.new()
	close.text = "닫기  (Esc)"
	close.custom_minimum_size = Vector2(0, 46)
	close.add_theme_font_size_override("font_size", 18)
	close.pressed.connect(_close_settings)
	box.add_child(close)
	close.grab_focus.call_deferred()


func _close_settings() -> void:
	if _settings_overlay != null:
		_settings_overlay.queue_free()
		_settings_overlay = null


func _level_button(level: Level) -> Button:
	var button := Button.new()
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(0, 44)
	button.add_theme_font_size_override("font_size", 17)
	button.toggle_mode = true
	var best: Dictionary = Game.best_result(level.id) if not level.is_free_drive() else {"stars": 0}
	var stars: String = ""
	if level.time_trial:
		var laps: Array[Dictionary] = Game.lap_records.top(level.id)
		stars = "   " + LapRecords.format_time(float(laps[0].time)) if not laps.is_empty() else ""
	elif not level.is_free_drive():
		stars = "   " + "★".repeat(best.stars) + "☆".repeat(3 - best.stars)
	button.text = level.title + stars
	button.pressed.connect(func() -> void: _select(level))
	return button


func _select(level: Level) -> void:
	_selected = level
	for other in _level_buttons:
		_level_buttons[other].button_pressed = other == level
	_title.text = level.title
	var weather_name: String = level.conditions.display_name if level.conditions != null else "맑음"
	_meta.text = "%s   ·   날씨: %s" % [level.category, weather_name]
	if not level.is_free_drive() and not level.time_trial:
		var best: Dictionary = Game.best_result(level.id)
		if best.stars > 0:
			_meta.text += "   ·   최고 %s  %d점" % ["★".repeat(best.stars), best.score]
	_summary.text = level.summary
	var text := level.briefing
	if not level.tips.is_empty():
		text += "\n\n· " + "\n· ".join(level.tips)
	if level.time_trial:
		text += "\n\nTOP 10"
		var laps: Array[Dictionary] = Game.lap_records.top(level.id)
		for i in laps.size():
			text += "\n%2d.  %s   %s · %s · %s" % [i + 1, LapRecords.format_time(float(laps[i].time)),
				laps[i].car, laps[i].weather, laps[i].date]
		if laps.is_empty():
			text += "\n아직 기록이 없습니다."
	_briefing.text = text

	_vehicle.clear()
	var recommended: int = 0
	for i in _presets.size():
		var preset: VehiclePreset = _presets[i]
		var is_recommended: bool = level.recommended_vehicle != null and preset.id == level.recommended_vehicle.id
		_vehicle.add_item(preset.display_name + ("  (권장)" if is_recommended else ""))
		if is_recommended:
			recommended = i
	_vehicle.select(recommended)
	_update_vehicle_spec()

	_weather_row.visible = level.is_free_drive()
	var weather_index: int = 0
	for i in _conditions.size():
		if level.conditions != null and _conditions[i].id == level.conditions.id:
			weather_index = i
	_weather.select(weather_index)


func _update_vehicle_spec() -> void:
	var preset: VehiclePreset = _selected_preset()
	_vehicle_spec.text = preset.spec_text() if preset != null else ""
	_vehicle_spec.tooltip_text = preset.description if preset != null else ""


func _selected_preset() -> VehiclePreset:
	if _vehicle == null or _vehicle.selected < 0 or _vehicle.selected >= _presets.size():
		return null
	return _presets[_vehicle.selected]


func _on_start() -> void:
	if _selected == null:
		return
	var conditions: RoadConditions = null
	if _selected.is_free_drive() and _weather.selected >= 0 and _weather.selected < _conditions.size():
		conditions = _conditions[_weather.selected]
	Game.start_level(_selected, _selected_preset(), conditions)


func _option() -> OptionButton:
	var option := OptionButton.new()
	option.add_theme_font_size_override("font_size", 16)
	option.custom_minimum_size = Vector2(220, 0)
	return option


func _spacer(height: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, float(height))
	return spacer


func _wrapped(text: String, size: int, color: Color) -> Label:
	var label := _label(text, size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label
