class_name HudStripChart
extends Control
## The last few seconds of a few values, one line each, each with its own scale.

@export var font: Font
## Seconds of history, sampled once per physics tick.
@export var seconds: float = 4.0
@export var trace_names := PackedStringArray(["FFB Nm", "lat g", "long g"])
## Value at the top edge of the plot for each trace (the bottom is minus this).
@export var trace_scales := PackedFloat32Array([8.0, 1.5, 1.5])
@export var trace_colors := PackedColorArray([DrivingHud.AMBER, DrivingHud.BLUE, DrivingHud.GREEN])

var _samples: Array[PackedFloat32Array] = []
var _head: int = 0
var _panel := StyleBoxFlat.new()


func _ready() -> void:
	if font == null:
		font = ThemeDB.fallback_font
	_panel.bg_color = DrivingHud.PANEL
	_panel.set_corner_radius_all(6)
	var count: int = maxi(int(seconds * Engine.physics_ticks_per_second), 2)
	for i in trace_names.size():
		var samples := PackedFloat32Array()
		samples.resize(count)
		_samples.append(samples)


## Adds one sample per trace, in trace order.
func push(values: Array) -> void:
	for i in mini(values.size(), _samples.size()):
		_samples[i][_head] = values[i]
	if not _samples.is_empty():
		_head = (_head + 1) % _samples[0].size()


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	draw_style_box(_panel, Rect2(Vector2.ZERO, size))
	var plot := Rect2(Vector2(10.0, 26.0), size - Vector2(20.0, 36.0))
	var mid: float = plot.position.y + plot.size.y * 0.5
	draw_line(Vector2(plot.position.x, mid), Vector2(plot.end.x, mid), DrivingHud.GRID, 1.0)
	for second in range(1, int(seconds)):
		var x: float = plot.end.x - plot.size.x * second / seconds
		draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), DrivingHud.GRID, 1.0)

	var legend_x: float = 10.0
	for i in _samples.size():
		var label: String = "%s  ±%s" % [trace_names[i], str(trace_scales[i])]
		draw_string(font, Vector2(legend_x, 17.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, trace_colors[i])
		legend_x += font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x + 18.0

		var samples: PackedFloat32Array = _samples[i]
		var count: int = samples.size()
		var points := PackedVector2Array()
		points.resize(count)
		for j in count:
			var value: float = samples[(_head + j) % count] / trace_scales[i]
			points[j] = Vector2(
				plot.position.x + plot.size.x * j / (count - 1),
				mid - clampf(value, -1.0, 1.0) * plot.size.y * 0.5
			)
		draw_polyline(points, trace_colors[i], 1.5, true)
