extends Control
## Main menu: every level, grouped by category, all free to pick. Selecting one
## shows its situation, weather and recommended car; the car can be changed,
## and for free driving the weather too. Levels, cars and weather all come from
## resource folders (LevelCatalog, VehicleCatalog), so new content needs no
## menu changes.

## Space under each category in the level list.
const CATEGORY_GAP := 8.0

var _levels: Array[Level] = LevelCatalog.all()
var _presets: Array[VehiclePreset] = VehicleCatalog.all()
var _conditions: Array[RoadConditions] = LevelCatalog.conditions()
var _selected: Level

var _title: Label
var _meta: Label
var _summary: Label
var _briefing: Label
var _vehicle: OptionButton
var _vehicle_spec: Label
var _weather_row: Control
var _weather: OptionButton
var _level_buttons: Dictionary[Level, Button] = {}
var _settings_overlay: Control = null


func _ready() -> void:
	_build()
	_select(_levels[0])


func _unhandled_input(event: InputEvent) -> void:
	if _settings_overlay != null:
		if event.is_action_pressed("ui_cancel"):
			_close_settings()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_accept"):
		_on_start()
		get_viewport().set_input_as_handled()


func _build() -> void:
	add_child(Ui.backdrop(Ui.COLOR_BG))

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	add_child(margin)

	var outer := Ui.vbox(18)
	margin.add_child(outer)
	var header := HBoxContainer.new()
	var app_title := Ui.label("숭실운전교실", 36, Ui.COLOR_TEXT)
	app_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(app_title)
	var settings_button := Ui.button("설정", 18, Vector2(120, 44))
	settings_button.pressed.connect(_open_settings)
	header.add_child(settings_button)
	outer.add_child(header)
	outer.add_child(Ui.label("상황을 골라 대처법을 익혀 보세요. 모든 레벨을 자유롭게 고를 수 있습니다.", 16, Ui.COLOR_DIM))

	var columns := Ui.hbox(28)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(columns)

	# Left: the level list.
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(430, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	columns.add_child(scroll)
	var list := Ui.vbox(6)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for category in LevelCatalog.categories(_levels):
		list.add_child(Ui.label(category, 15, Ui.COLOR_DIM))
		for level in _levels:
			if level.category == category:
				var button := _level_button(level)
				list.add_child(button)
				_level_buttons[level] = button
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0, CATEGORY_GAP)
		list.add_child(gap)

	# Right: details and setup.
	var detail_panel := Ui.panel(Ui.COLOR_PANEL, 10, 24)
	detail_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_child(detail_panel)
	var detail := Ui.vbox(12)
	detail_panel.add_child(detail)
	_title = Ui.label("", 28, Ui.COLOR_TEXT)
	detail.add_child(_title)
	_meta = Ui.label("", 15, Ui.COLOR_DIM)
	detail.add_child(_meta)
	_summary = Ui.wrapped("", 18, Ui.COLOR_ACCENT)
	detail.add_child(_summary)
	_briefing = Ui.wrapped("", 16, Ui.COLOR_TEXT)
	_briefing.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail.add_child(_briefing)

	var vehicle_row := Ui.hbox(12)
	vehicle_row.add_child(Ui.label("차량", 16, Ui.COLOR_TEXT))
	_vehicle = Ui.option()
	_vehicle.item_selected.connect(func(_i: int) -> void: _update_vehicle_spec())
	vehicle_row.add_child(_vehicle)
	_vehicle_spec = Ui.label("", 14, Ui.COLOR_DIM)
	vehicle_row.add_child(_vehicle_spec)
	detail.add_child(vehicle_row)

	_weather_row = Ui.hbox(12)
	_weather_row.add_child(Ui.label("날씨", 16, Ui.COLOR_TEXT))
	_weather = Ui.option()
	for c in _conditions:
		_weather.add_item(c.display_name)
	_weather_row.add_child(_weather)
	detail.add_child(_weather_row)

	var start := Ui.button("시작  (Enter)", 20, Vector2(0, 52))
	start.pressed.connect(_on_start)
	detail.add_child(start)
	detail.add_child(Ui.label("안전벨트를 매고, 조작은 부드럽게.", 14, Ui.COLOR_DIM))


## Settings over the menu (graphics, steering wheel); Esc or 닫기 closes.
func _open_settings() -> void:
	if _settings_overlay != null:
		return
	_settings_overlay = Ui.backdrop(Color(0.02, 0.03, 0.05, 0.8))
	add_child(_settings_overlay)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_overlay.add_child(center)
	var panel := Ui.panel(Ui.COLOR_PANEL, 12, 28)
	center.add_child(panel)
	var box := Ui.vbox(12)
	panel.add_child(box)
	box.add_child(Ui.label("설정", 28, Ui.COLOR_TEXT))
	var settings := SettingsPanel.new()
	settings.custom_minimum_size = Vector2(780, 0)
	box.add_child(settings)
	var close := Ui.button("닫기  (Esc)", 18, Vector2(0, 46))
	close.pressed.connect(_close_settings)
	box.add_child(close)
	close.grab_focus.call_deferred()


func _close_settings() -> void:
	if _settings_overlay != null:
		_settings_overlay.queue_free()
		_settings_overlay = null


func _level_button(level: Level) -> Button:
	var text := level.title
	if level.time_trial:
		var laps: Array[Dictionary] = Game.lap_records.top(level.id)
		if not laps.is_empty():
			text += "   " + LapRecords.format_time(float(laps[0].time))
	elif not level.is_free_drive():
		var stars: int = Game.best_result(level.id).stars
		text += "   " + "★".repeat(stars) + "☆".repeat(3 - stars)
	var button := Ui.button(text, 17, Vector2(0, 44))
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.toggle_mode = true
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
	var preset: VehiclePreset = _presets[_vehicle.selected]
	_vehicle_spec.text = preset.spec_text()
	_vehicle_spec.tooltip_text = preset.description


func _on_start() -> void:
	# Only free driving offers the weather; other levels use their own.
	var conditions: RoadConditions = _conditions[_weather.selected] if _selected.is_free_drive() else null
	Game.start_level(_selected, _presets[_vehicle.selected], conditions)

