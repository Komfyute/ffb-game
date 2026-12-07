class_name HudStripChart
extends Control
## The last few seconds of a few values, one line each, each with its own scale.

## Seconds of history, sampled once per physics tick.
const SECONDS := 4.0
const TRACE_NAMES: PackedStringArray = ["FFB Nm", "lat g", "long g"]
## Value at the top edge of the plot for each trace (the bottom is minus this).
const TRACE_SCALES: PackedFloat32Array = [8.0, 1.5, 1.5]
const TRACE_COLORS: PackedColorArray = [DrivingHud.AMBER, DrivingHud.BLUE, DrivingHud.GREEN]

@export var font: Font
@export var panel: StyleBox

var _samples: Array[PackedFloat32Array] = []
var _head: int = 0


func _ready() -> void:
	for i in TRACE_NAMES.size():
		var samples := PackedFloat32Array()
		samples.resize(int(SECONDS * Engine.physics_ticks_per_second))
		_samples.append(samples)


## Adds one sample per trace, in trace order.
func push(values: Array[float]) -> void:
	for i in values.size():
		_samples[i][_head] = values[i]
	_head = (_head + 1) % _samples[0].size()


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	draw_style_box(panel,Rect2(Vector2.ZERO, size))
	var plot := Rect2(Vector2(10.0, 26.0), size - Vector2(20.0, 36.0))
	var mid: float = plot.position.y + plot.size.y * 0.5
	draw_line(Vector2(plot.position.x, mid), Vector2(plot.end.x, mid), DrivingHud.GRID, 1.0)
	for second in range(1, int(SECONDS)):
		var x: float = plot.end.x - plot.size.x * second / SECONDS
		draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), DrivingHud.GRID, 1.0)

	var legend_x: float = 10.0
	for i in _samples.size():
		var label: String = "%s  ±%s" % [TRACE_NAMES[i], str(TRACE_SCALES[i])]
		draw_string(font, Vector2(legend_x, 17.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, TRACE_COLORS[i])
		legend_x += font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x + 18.0

		var samples: PackedFloat32Array = _samples[i]
		var count: int = samples.size()
		var points := PackedVector2Array()
		points.resize(count)
		for j in count:
			var value: float = samples[(_head + j) % count] / TRACE_SCALES[i]
			points[j] = Vector2(
				plot.position.x + plot.size.x * j / (count - 1),
				mid - clampf(value, -1.0, 1.0) * plot.size.y * 0.5
			)
		draw_polyline(points, TRACE_COLORS[i], 1.5, true)
