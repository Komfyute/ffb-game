extends Control
## One cell per tyre, laid out like the car seen from above. Each cell shows
## the friction ellipse (force divided by the peak force at the current load,
## so the circle is the grip limit), a load bar and the tyre numbers.

const CIRCLE_RADIUS := 34.0

@export var hud: DrivingHud
@export var font: Font

var _panel := StyleBoxFlat.new()


func _ready() -> void:
	if font == null:
		font = ThemeDB.fallback_font
	_panel.bg_color = DrivingHud.PANEL
	_panel.set_corner_radius_all(6)


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	if hud == null or hud.car == null:
		return
	var car: Car = hud.car
	var wheels: Array[Wheel] = car.get_wheels()
	# Front row first (lower z is forward), left (lower x) before right.
	var order: Array = range(wheels.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var pa: Vector3 = wheels[a].position
		var pb: Vector3 = wheels[b].position
		if not is_equal_approx(pa.z, pb.z):
			return pa.z < pb.z
		return pa.x < pb.x
	)
	var cell_size := Vector2((size.x - 8.0) * 0.5, (size.y - 8.0) * 0.5)
	var static_load: float = car.mass * DrivingHud.G / maxf(wheels.size(), 1)
	for slot in order.size():
		var index: int = order[slot]
		var origin := Vector2((slot & 1) * (cell_size.x + 8.0), (slot >> 1) * (cell_size.y + 8.0))
		_draw_cell(Rect2(origin, cell_size), wheels[index], car, index, static_load)


func _draw_cell(cell: Rect2, wheel: Wheel, car: Car, index: int, static_load: float) -> void:
	draw_style_box(_panel, cell)
	draw_string(font, cell.position + Vector2(10.0, 20.0), wheel.name, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, DrivingHud.TEXT)

	var load: float = wheel.current_normal_load
	var peak: Vector2 = wheel.get_peak_forces()
	var center: Vector2 = cell.position + Vector2(50.0, 74.0)
	draw_arc(center, CIRCLE_RADIUS, 0.0, TAU, 48, DrivingHud.DIM, 1.0, true)
	draw_line(center - Vector2(CIRCLE_RADIUS, 0.0), center + Vector2(CIRCLE_RADIUS, 0.0), DrivingHud.GRID, 1.0)
	draw_line(center - Vector2(0.0, CIRCLE_RADIUS), center + Vector2(0.0, CIRCLE_RADIUS), DrivingHud.GRID, 1.0)
	if wheel.is_in_contact() and load > 1.0 and peak.x > 1.0 and peak.y > 1.0:
		# Right = lateral force to the wheel's right, up = forward force.
		var usage := Vector2(wheel.current_lateral_force / peak.y, -wheel.current_longitudinal_force / peak.x)
		var length: float = usage.length()
		var color: Color = DrivingHud.TEXT
		if length > 0.98:
			color = DrivingHud.RED
		elif length > 0.8:
			color = DrivingHud.AMBER
		var tip: Vector2 = center + usage.limit_length(1.25) * CIRCLE_RADIUS
		draw_line(center, tip, color, 2.0, true)
		draw_circle(tip, 4.0, color)
	else:
		draw_string(font, center + Vector2(-30.0, 5.0), "air", HORIZONTAL_ALIGNMENT_CENTER, 60.0, 12, DrivingHud.DIM)

	# Load bar: full width is twice the static load, the tick is the static load.
	var bar := Rect2(cell.position + Vector2(14.0, cell.size.y - 20.0), Vector2(72.0, 6.0))
	draw_rect(bar, DrivingHud.GRID)
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * clampf(load / (2.0 * static_load), 0.0, 1.0), bar.size.y)), DrivingHud.BLUE)
	draw_line(bar.position + Vector2(bar.size.x * 0.5, -3.0), bar.position + Vector2(bar.size.x * 0.5, bar.size.y + 3.0), DrivingHud.DIM, 1.0)

	var brake: float = car.brake_torques[index] if index < car.brake_torques.size() else 0.0
	var abs_on: bool = (car.abs_active >> index) & 1 == 1
	var lines := [
		["Fz", "%5d N" % roundi(load)],
		["κ", "%+5.1f %%" % (wheel.current_slip_ratio * 100.0)],
		["α", "%+5.1f deg" % rad_to_deg(wheel.current_slip_angle)],
		["Fx", "%+6d N" % roundi(wheel.current_longitudinal_force)],
		["Fy", "%+6d N" % roundi(wheel.current_lateral_force)],
		["v", "%5.1f km/h" % (wheel.angular_speed * wheel.radius * 3.6)],
		["brk", "%5d Nm" % roundi(brake)],
		["sus", "%4d mm" % roundi(wheel.compression * 1000.0)],
	]
	var text_x: float = cell.position.x + 100.0
	for i in lines.size():
		var y: float = cell.position.y + 20.0 + i * 15.0
		draw_string(font, Vector2(text_x, y), lines[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, DrivingHud.DIM)
		var color: Color = DrivingHud.RED if i == 6 and abs_on else DrivingHud.TEXT
		draw_string(font, Vector2(text_x + 26.0, y), lines[i][1], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, color)
	if abs_on:
		draw_string(font, cell.position + Vector2(10.0, 36.0), "ABS", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, DrivingHud.RED)
