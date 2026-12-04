extends Control
## Instrument cluster: rev arc with red zone, speed, gear, pedal bars and the
## steering force bar, all drawn here.

const ARC_START := deg_to_rad(135.0)
const ARC_SWEEP := deg_to_rad(270.0)
const RADIUS := 96.0

@export var hud: DrivingHud
@export var font: Font

var _panel := StyleBoxFlat.new()


func _ready() -> void:
	if font == null:
		font = ThemeDB.fallback_font
	_panel.bg_color = DrivingHud.PANEL
	_panel.set_corner_radius_all(6)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if hud == null or hud.car == null:
		return
	var car: Car = hud.car
	draw_style_box(_panel, Rect2(Vector2.ZERO, size))
	var center := Vector2(124.0, 116.0)
	_draw_revs(car, center)

	var kmh: int = roundi(absf(car.get_forward_speed()) * 3.6)
	draw_string(font, center + Vector2(-70.0, 12.0), str(kmh), HORIZONTAL_ALIGNMENT_CENTER, 140.0, 50, DrivingHud.TEXT)
	draw_string(font, center + Vector2(-70.0, 32.0), "km/h", HORIZONTAL_ALIGNMENT_CENTER, 140.0, 13, DrivingHud.DIM)
	var box := Rect2(center + Vector2(-17.0, 44.0), Vector2(34.0, 32.0))
	var gear_color: Color = DrivingHud.AMBER if car.is_shifting() else DrivingHud.TEXT
	draw_rect(box, DrivingHud.GRID, false, 1.5)
	draw_string(font, box.position + Vector2(0.0, 25.0), hud.gear_name(), HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 24, gear_color)

	_draw_pedal(Vector2(248.0, 24.0), car.throttle_position, DrivingHud.GREEN, "THR")
	_draw_pedal(Vector2(286.0, 24.0), car.brake_position, DrivingHud.RED, "BRK")
	_draw_steering(car)
	_draw_force(car)


func _draw_revs(car: Car, center: Vector2) -> void:
	var top_rpm: float = ceilf((car.engine_redline_rpm + 500.0) / 1000.0) * 1000.0
	var red: float = car.engine_redline_rpm / top_rpm
	var revs: float = clampf(car.engine_rpm / top_rpm, 0.0, 1.0)
	draw_arc(center, RADIUS, ARC_START, ARC_START + ARC_SWEEP, 96, DrivingHud.GRID, 8.0, true)
	draw_arc(center, RADIUS, ARC_START + ARC_SWEEP * red, ARC_START + ARC_SWEEP, 24, Color(DrivingHud.RED, 0.45), 8.0, true)
	if revs > 0.002:
		var color: Color = DrivingHud.RED if car.engine_rpm >= car.engine_redline_rpm else DrivingHud.TEXT
		draw_arc(center, RADIUS, ARC_START, ARC_START + ARC_SWEEP * revs, maxi(int(revs * 96.0), 2), color, 8.0, true)
	var steps: int = int(top_rpm / 1000.0)
	for i in steps + 1:
		var angle: float = ARC_START + ARC_SWEEP * float(i) / steps
		var direction := Vector2.from_angle(angle)
		var tick_color: Color = DrivingHud.RED if i * 1000.0 >= car.engine_redline_rpm else DrivingHud.DIM
		draw_line(center + direction * (RADIUS - 16.0), center + direction * (RADIUS - 8.0), tick_color, 2.0, true)
		var label: Vector2 = center + direction * (RADIUS - 28.0)
		draw_string(font, label + Vector2(-10.0, 5.0), str(i), HORIZONTAL_ALIGNMENT_CENTER, 20.0, 13, tick_color)
	draw_string(font, center + Vector2(-40.0, RADIUS - 2.0), "x1000 rpm", HORIZONTAL_ALIGNMENT_CENTER, 80.0, 11, DrivingHud.DIM)


func _draw_pedal(origin: Vector2, amount: float, color: Color, label: String) -> void:
	var bar := Rect2(origin, Vector2(18.0, 160.0))
	draw_rect(bar, DrivingHud.GRID)
	var height: float = bar.size.y * clampf(amount, 0.0, 1.0)
	draw_rect(Rect2(bar.position + Vector2(0.0, bar.size.y - height), Vector2(bar.size.x, height)), color)
	draw_string(font, bar.position + Vector2(-8.0, bar.size.y + 16.0), label, HORIZONTAL_ALIGNMENT_CENTER, bar.size.x + 16.0, 11, DrivingHud.DIM)


## Steering input, centred at zero, full width = full lock (steering left fills
## to the left, like the FFB bar below it).
func _draw_steering(car: Car) -> void:
	var full_lock: float = maxf(car.max_steering_angle_degrees * car.steering_ratio, 1.0)
	var norm: float = clampf(car.get_handwheel_degrees() / full_lock, -1.0, 1.0)
	var bar := Rect2(Vector2(16.0, size.y - 56.0), Vector2(size.x - 32.0, 8.0))
	var mid: float = bar.position.x + bar.size.x * 0.5
	var amount: float = -norm * bar.size.x * 0.5
	draw_rect(bar, DrivingHud.GRID)
	draw_rect(Rect2(Vector2(minf(mid, mid + amount), bar.position.y), Vector2(absf(amount), bar.size.y)), DrivingHud.BLUE)
	draw_line(Vector2(mid, bar.position.y - 3.0), Vector2(mid, bar.end.y + 3.0), DrivingHud.DIM, 1.0)


## Steering wheel torque from the road, centred at zero, full width = full scale.
func _draw_force(car: Car) -> void:
	var full_scale: float = car.arduino.full_scale_torque if car.arduino != null else 8.0
	var bar := Rect2(Vector2(16.0, size.y - 22.0), Vector2(size.x - 32.0, 8.0))
	var mid: float = bar.position.x + bar.size.x * 0.5
	var amount: float = clampf(car.steering_feedback_torque / full_scale, -1.0, 1.0) * bar.size.x * 0.5
	draw_rect(bar, DrivingHud.GRID)
	draw_rect(Rect2(Vector2(minf(mid, mid + amount), bar.position.y), Vector2(absf(amount), bar.size.y)), DrivingHud.AMBER)
	draw_line(Vector2(mid, bar.position.y - 3.0), Vector2(mid, bar.end.y + 3.0), DrivingHud.DIM, 1.0)
	draw_string(font, bar.position + Vector2(0.0, -6.0), "FFB %+5.1f Nm" % car.steering_feedback_torque, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, DrivingHud.TEXT)
	draw_string(font, bar.position + Vector2(0.0, -6.0), "wheel %+4d deg" % roundi(car.get_handwheel_degrees()), HORIZONTAL_ALIGNMENT_RIGHT, bar.size.x, 12, DrivingHud.DIM)
