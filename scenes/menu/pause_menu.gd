class_name PauseMenu
extends CanvasLayer
## Pause menu over a drive (Esc): resume, restart, back to the level menu,
## quit the game, and the settings (graphics, this car's driving assists,
## steering wheel). Game pauses the tree while it is open; this layer keeps
## running.

signal resume_requested
signal restart_requested
signal menu_requested
signal quit_requested

var _car: Car


func _init(car: Car) -> void:
	_car = car
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	add_child(Ui.backdrop(Color(0.02, 0.03, 0.05, 0.72)))

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := Ui.panel(Ui.COLOR_PANEL, 12, 28)
	center.add_child(panel)

	var columns := Ui.hbox(36)
	panel.add_child(columns)

	var left := Ui.vbox(10)
	left.custom_minimum_size = Vector2(220, 0)
	columns.add_child(left)
	left.add_child(Ui.label("일시정지", 30, Ui.COLOR_TEXT))
	left.add_child(Ui.label("Esc로 계속", 14, Ui.COLOR_DIM))
	var resume := _button("계속하기", resume_requested)
	left.add_child(resume)
	left.add_child(_button("다시 시작", restart_requested))
	left.add_child(_button("레벨 선택으로", menu_requested))
	left.add_child(_button("게임 종료", quit_requested))

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(780, 540)
	columns.add_child(scroll)
	var settings := SettingsPanel.new()
	settings.car = _car
	settings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(settings)
	resume.grab_focus.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		resume_requested.emit()
		get_viewport().set_input_as_handled()


func _button(text: String, pressed: Signal) -> Button:
	var button := Ui.button(text, 18, Vector2(0, 46))
	button.pressed.connect(pressed.emit)
	return button
