class_name PauseMenu
extends CanvasLayer
## Pause menu over a drive (Esc): resume, restart, back to the level menu,
## and the settings (graphics, ABS/TCS of this car, steering wheel). Game
## pauses the tree while it is open; this layer keeps running.

signal resume_requested
signal restart_requested
signal menu_requested

const COLOR_TEXT := Color(0.94, 0.95, 0.98)
const COLOR_DIM := Color(0.62, 0.67, 0.74)

var car: Car = null

var _font := SystemFont.new()
var _resume: Button


func _init(driven_car: Car = null) -> void:
	car = driven_car
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	_font.font_names = PackedStringArray([
		"Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic",
		"Apple SD Gothic Neo", "NanumGothic", "DejaVu Sans",
	])
	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.03, 0.05, 0.72)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.09, 0.11)
	style.set_corner_radius_all(12)
	style.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 36)
	panel.add_child(columns)

	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 10)
	left.custom_minimum_size = Vector2(220, 0)
	columns.add_child(left)
	left.add_child(_label("일시정지", 30, COLOR_TEXT))
	left.add_child(_label("Esc로 계속", 14, COLOR_DIM))
	_resume = _button("계속하기", resume_requested)
	left.add_child(_resume)
	left.add_child(_button("다시 시작", restart_requested))
	left.add_child(_button("레벨 선택으로", menu_requested))

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(780, 540)
	columns.add_child(scroll)
	var settings := SettingsPanel.new()
	settings.car = car
	settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(settings)
	_resume.grab_focus.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		resume_requested.emit()
		get_viewport().set_input_as_handled()


func _button(text: String, pressed: Signal) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 46)
	button.add_theme_font_override("font", _font)
	button.add_theme_font_size_override("font_size", 18)
	button.pressed.connect(func() -> void: pressed.emit())
	return button


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", _font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label
