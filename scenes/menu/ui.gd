class_name Ui
extends RefCounted
## The colours and control builders the menus and the level HUD share, so
## every screen makes its labels, buttons and panels the same way.

const COLOR_BG := Color(0.05, 0.06, 0.08)
const COLOR_PANEL := Color(0.08, 0.09, 0.11)
const COLOR_TEXT := Color(0.94, 0.95, 0.98)
const COLOR_DIM := Color(0.62, 0.67, 0.74)
const COLOR_ACCENT := Color(0.55, 0.85, 1.0)
const COLOR_GOOD := Color(0.42, 0.86, 0.5)
const COLOR_WARN := Color(1.0, 0.72, 0.22)
const COLOR_OUTLINE := Color(0, 0, 0, 0.85)
const OUTLINE_SIZE := 4
## Width of a setting's control (dropdown, slider, bar).
const CONTROL_WIDTH := 220.0
const OPTION_FONT_SIZE := 16


## outline: a dark edge, for text drawn straight over the 3D view.
static func label(text: String, size: int, color: Color, outline: bool = false) -> Label:
	var node := Label.new()
	node.text = text
	node.add_theme_font_size_override("font_size", size)
	node.add_theme_color_override("font_color", color)
	if outline:
		node.add_theme_constant_override("outline_size", OUTLINE_SIZE)
		node.add_theme_color_override("font_outline_color", COLOR_OUTLINE)
	return node


## A label that wraps its text; width > 0 fixes the line length.
static func wrapped(text: String, size: int, color: Color, width: float = 0.0) -> Label:
	var node := label(text, size, color)
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.custom_minimum_size = Vector2(width, 0.0)
	return node


static func button(text: String, font_size: int, min_size: Vector2) -> Button:
	var node := Button.new()
	node.text = text
	node.custom_minimum_size = min_size
	node.add_theme_font_size_override("font_size", font_size)
	return node


static func option() -> OptionButton:
	var node := OptionButton.new()
	node.add_theme_font_size_override("font_size", OPTION_FONT_SIZE)
	node.custom_minimum_size = Vector2(CONTROL_WIDTH, 0)
	return node


## A rounded, padded panel.
static func panel(color: Color, corner_radius: int, margin: float) -> PanelContainer:
	var node := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(corner_radius)
	style.set_content_margin_all(margin)
	node.add_theme_stylebox_override("panel", style)
	return node


## A colour filling the whole screen (or parent).
static func backdrop(color: Color) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return rect


static func vbox(separation: int) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box


static func hbox(separation: int) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", separation)
	return box
