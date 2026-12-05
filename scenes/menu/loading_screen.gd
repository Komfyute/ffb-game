class_name LoadingScreen
extends CanvasLayer
## Full-screen cover shown while Game builds a level: the level's title, one of
## its tips, and a progress bar. It stays up a moment after the world appears,
## while the car settles on its springs and the first frames compile their
## shaders, then fades out and frees itself.

const COLOR_BG := Color(0.05, 0.06, 0.08)
const COLOR_TEXT := Color(0.94, 0.95, 0.98)
const COLOR_DIM := Color(0.62, 0.67, 0.74)
const COLOR_ACCENT := Color(0.55, 0.85, 1.0)
const FADE_TIME := 0.35

var title: String = ""
var tip: String = ""

var _font := SystemFont.new()
var _root: Control
var _bar: ProgressBar
var _status: Label
var _shown: float = 0.0
var _target: float = 0.0


func _init(level_title: String = "", level_tip: String = "") -> void:
	title = level_title
	tip = level_tip
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	_font.font_names = PackedStringArray([
		"Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic",
		"Apple SD Gothic Neo", "NanumGothic", "DejaVu Sans",
	])
	_root = ColorRect.new()
	(_root as ColorRect).color = COLOR_BG
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(720, 0)
	box.add_theme_constant_override("separation", 16)
	center.add_child(box)
	box.add_child(_label(title, 34, COLOR_TEXT))
	if tip != "":
		var tip_label := _label("팁 · " + tip, 18, COLOR_ACCENT)
		tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(tip_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 10)
	_bar.show_percentage = false
	_bar.max_value = 1.0
	box.add_child(_bar)
	_status = _label("불러오는 중", 15, COLOR_DIM)
	box.add_child(_status)


func _process(delta: float) -> void:
	# Ease the bar towards the reported progress so steps don't jump.
	_shown = move_toward(_shown, _target, delta * 1.5)
	_bar.value = _shown


## Progress 0..1 and what is happening now.
func set_progress(value: float, status: String = "") -> void:
	_target = maxf(_target, clampf(value, 0.0, 1.0))
	if status != "":
		_status.text = status


## Fills the bar, fades out and frees the screen.
func finish() -> void:
	set_progress(1.0, "준비 완료")
	_shown = 1.0
	_bar.value = 1.0
	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, FADE_TIME)
	tween.tween_callback(queue_free)


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", _font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label
