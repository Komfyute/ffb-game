class_name LoadingScreen
extends CanvasLayer
## Full-screen cover shown while Game builds a level: the level's title, one of
## its tips, and a progress bar. It stays up a moment after the world appears,
## while the car settles on its springs and the first frames compile their
## shaders, then fades out and frees itself.

const FADE_TIME := 0.35

var _title: String
var _tip: String
var _root: Control
var _bar: ProgressBar
var _status: Label
var _shown: float = 0.0
var _target: float = 0.0


func _init(title: String, tip: String) -> void:
	_title = title
	_tip = tip
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	_root = Ui.backdrop(Ui.COLOR_BG) # a ColorRect stops the mouse: no clicks reach the menu below
	add_child(_root)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var box := Ui.vbox(16)
	box.custom_minimum_size = Vector2(720, 0)
	center.add_child(box)
	box.add_child(_label(_title, 34, Ui.COLOR_TEXT))
	if _tip != "":
		var tip_label := _label("팁 · " + _tip, 18, Ui.COLOR_ACCENT)
		tip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(tip_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 10)
	_bar.show_percentage = false
	_bar.max_value = 1.0
	box.add_child(_bar)
	_status = _label("불러오는 중", 15, Ui.COLOR_DIM)
	box.add_child(_status)


func _process(delta: float) -> void:
	# Ease the bar towards the reported progress so steps don't jump.
	_shown = move_toward(_shown, _target, delta * 1.5)
	_bar.value = _shown


## Progress 0..1 and what is happening now.
func set_progress(value: float, status: String = "") -> void:
	_target = maxf(_target, value)
	if status != "":
		_status.text = status


## Fills the bar, fades out and frees the screen.
func finish() -> void:
	set_progress(1.0, "준비 완료")
	_shown = 1.0
	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, FADE_TIME)
	tween.tween_callback(queue_free)


func _label(text: String, size: int, color: Color) -> Label:
	var label := Ui.label(text, size, color)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return label
