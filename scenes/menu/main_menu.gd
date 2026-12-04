extends Control
## Main menu: pick a driving situation (or free practice), choose a car class and
## drivetrain, then start. Each button builds a Scenario and asks Game to run it.

const WORLD_SCENE := preload("res://scenes/track/marina_bay.tscn")

var _font := SystemFont.new()
var _surfaces: Dictionary = {}
var _car_class_option: OptionButton
var _drive_option: OptionButton


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_font.font_names = PackedStringArray([
		"Noto Sans CJK KR", "Noto Sans KR", "Malgun Gothic",
		"Apple SD Gothic Neo", "NanumGothic", "DejaVu Sans",
	])
	_build_surfaces()
	_build_ui()


func _build_surfaces() -> void:
	_surfaces = {
		"dry": _surface("마른 노면", 1.0, 1.0, "기준 접지력."),
		"wet": _surface("빗길", 0.75, 1.2, "접지력이 약 25% 줄고 제동거리가 늘어납니다."),
		"ice": _surface("블랙아이스", 0.15, 1.0, "눈에 보이지 않는 극저마찰 노면."),
		"snow": _surface("눈길", 0.45, 1.8, "저마찰에 구름저항까지 높습니다."),
	}


func _surface(display_name: String, friction: float, rolling: float, description: String) -> SurfaceProfile:
	var profile := SurfaceProfile.new()
	profile.display_name = display_name
	profile.friction_multiplier = friction
	profile.rolling_resistance_multiplier = rolling
	profile.description = description
	return profile


func _build_ui() -> void:
	var background := ColorRect.new()
	background.color = Color(0.05, 0.06, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.custom_minimum_size = Vector2(560.0, 0.0)
	center.add_child(box)

	box.add_child(_label("운전교실 시뮬레이터", 38, Color(0.96, 0.97, 0.99)))
	box.add_child(_label("상황을 골라 대처법을 익혀 보세요.", 17, Color(0.66, 0.71, 0.78)))
	box.add_child(_spacer(10))

	box.add_child(_scenario_button("자유 연습 — 마리나베이", "free"))
	box.add_child(_scenario_button("언더스티어 슬라럼", "slalom"))
	box.add_child(_scenario_button("오버스티어 컨트롤 (젖은 노면)", "oversteer"))
	box.add_child(_scenario_button("추월 연습", "overtake"))
	box.add_child(_scenario_button("방어운전 — 안전거리", "defensive"))

	box.add_child(_spacer(8))
	box.add_child(_label("노면 체험", 15, Color(0.62, 0.67, 0.74)))
	box.add_child(_scenario_button("빗길 주행", "wet"))
	box.add_child(_scenario_button("블랙아이스", "ice"))
	box.add_child(_scenario_button("눈길 주행", "snow"))

	box.add_child(_spacer(12))

	var car_row := HBoxContainer.new()
	car_row.add_theme_constant_override("separation", 12)
	car_row.add_child(_label("차종", 16, Color(0.8, 0.84, 0.9)))
	_car_class_option = _option_button(["승용차", "스포츠카"])
	car_row.add_child(_car_class_option)
	box.add_child(car_row)

	var drive_row := HBoxContainer.new()
	drive_row.add_theme_constant_override("separation", 12)
	drive_row.add_child(_label("구동 방식", 16, Color(0.8, 0.84, 0.9)))
	_drive_option = _option_button(["전륜(FWD)", "후륜(RWD)", "AWD"])
	drive_row.add_child(_drive_option)
	box.add_child(drive_row)

	box.add_child(_spacer(8))
	box.add_child(_label("안전벨트를 매고, 조작은 부드럽게.", 14, Color(0.5, 0.55, 0.62)))


func _scenario_button(text: String, key: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0.0, 46.0)
	button.add_theme_font_override("font", _font)
	button.add_theme_font_size_override("font_size", 18)
	button.pressed.connect(func() -> void: _start(key))
	return button


func _start(key: String) -> void:
	var scenario := Scenario.new()
	scenario.id = key
	scenario.world_scene = WORLD_SCENE
	scenario.surface = _surfaces.get(key, _surfaces["dry"])
	scenario.vehicle_preset = _current_preset()
	scenario.free_practice = key == "free"
	scenario.course = _make_course(key)
	if key == "oversteer":
		scenario.surface = _surfaces["wet"]
	match key:
		"free":
			scenario.display_name = "자유 연습 — 마리나베이"
			scenario.category = "자유"
			scenario.briefing = (
				"목표 없이 마리나베이 트랙을 자유롭게 주행하세요.\n\n"
				+ "W 가속 · S 제동/후진 · A/D 조향 · Esc 메뉴"
			)
		"slalom":
			scenario.display_name = "언더스티어 슬라럼"
			scenario.category = "주행 기술"
			scenario.briefing = "노면을 유지하며 게이트를 통과하세요."
		"oversteer":
			scenario.display_name = "오버스티어 컨트롤"
			scenario.category = "주행 기술"
			scenario.briefing = "젖은 노면에서 차를 잃지 않고 게이트를 통과하세요."
		"overtake":
			scenario.display_name = "추월 연습"
			scenario.category = "교통"
			scenario.briefing = "앞서가는 차량을 모두 안전하게 추월하세요."
		"defensive":
			scenario.display_name = "방어운전 — 안전거리"
			scenario.category = "교통"
			scenario.briefing = "앞차와 안전거리를 유지하며 따라가세요."
		"wet":
			scenario.display_name = "빗길 주행"
			scenario.category = "노면"
			scenario.briefing = (
				"빗길에서는 타이어 접지력이 약 25% 줄고 제동거리가 늘어납니다.\n\n"
				+ "· 속도를 낮추고 평소보다 넉넉한 차간거리를 두세요.\n"
				+ "· 조향·가속·제동을 부드럽게 하세요.\n"
				+ "· 물이 고인 곳에서는 수막현상으로 핸들이 가벼워질 수 있습니다."
			)
		"ice":
			scenario.display_name = "블랙아이스"
			scenario.category = "노면"
			scenario.briefing = (
				"블랙아이스는 눈에 보이지 않습니다. 접지력이 극도로 낮아 급조작하면 즉시 미끄러집니다.\n\n"
				+ "· 미리 감속하고, 핸들과 브레이크를 최소·부드럽게 사용하세요.\n"
				+ "· 시선은 멀리, 조작은 천천히."
			)
		"snow":
			scenario.display_name = "눈길 주행"
			scenario.category = "노면"
			scenario.briefing = (
				"눈길은 접지력이 크게 떨어지고 제동거리가 길어집니다.\n\n"
				+ "· 저속 유지, 부드러운 조작, 넉넉한 차간거리.\n"
				+ "· 출발 시 바퀴 헛돎에 주의하세요."
			)
	Game.start_scenario(scenario, scenario.vehicle_preset)


## Builds the graded objective for a menu key, or null for free/surface demos.
func _make_course(key: String) -> Course:
	match key:
		"slalom":
			var c := Course.new()
			c.kind = Course.Kind.SKILL
			c.title = "언더스티어 슬라럼"
			c.objective = (
				"게이트 6개를 순서대로 통과하세요.\n\n"
				+ "· 앞바퀴가 밀리면(언더스티어) 핸들을 더 꺾지 말고 속도를 줄이세요.\n"
				+ "· 노면을 벗어나거나 시간 안에 완주하지 못하면 실패입니다."
			)
			c.gate_distances_m = PackedFloat32Array([80, 160, 240, 320, 400, 480])
			c.time_limit = 90.0
			c.star3_time = 40.0
			c.star2_time = 55.0
			c.max_off_track_hits = 2
			c.hazard_limit_s = 8.0
			return c
		"oversteer":
			var c := Course.new()
			c.kind = Course.Kind.SKILL
			c.title = "오버스티어 컨트롤 (젖은 노면)"
			c.objective = (
				"젖은 노면에서 게이트 6개를 통과하세요.\n\n"
				+ "· 뒤가 흐르면(오버스티어) 카운터스티어로 자세를 잡고 액셀을 부드럽게.\n"
				+ "· 스핀이나 코스 이탈은 실패입니다. 후륜 구동을 권장합니다."
			)
			c.gate_distances_m = PackedFloat32Array([80, 160, 240, 320, 400, 480])
			c.time_limit = 110.0
			c.star3_time = 52.0
			c.star2_time = 70.0
			c.max_off_track_hits = 2
			c.fail_on_spinout = true
			c.hazard_limit_s = 8.0
			return c
		"overtake":
			var c := Course.new()
			c.kind = Course.Kind.OVERTAKE
			c.title = "추월 연습"
			c.objective = (
				"앞서가는 차량 3대를 모두 추월하세요.\n\n"
				+ "· 차량은 오른쪽 차로에 있습니다. 왼쪽으로 여유 있게 피해 추월하세요.\n"
				+ "· 충돌하거나 시간 안에 끝내지 못하면 실패입니다."
			)
			c.traffic_start_ahead_m = PackedFloat32Array([150, 260, 370])
			c.traffic_speed_kmh = 30.0
			c.traffic_lane_offset = 2.4
			c.time_limit = 120.0
			c.star3_time = 55.0
			c.star2_time = 75.0
			c.max_off_track_hits = 3
			return c
		"defensive":
			var c := Course.new()
			c.kind = Course.Kind.DEFENSIVE
			c.title = "방어운전 — 안전거리"
			c.objective = (
				"앞차를 20초 동안 안전거리(8~55 m)로 따라가세요.\n\n"
				+ "· 급가속·급제동 없이 앞차와 같은 속도로 일정한 간격을 유지하세요.\n"
				+ "· 충돌하거나 안전거리를 크게 벗어나면 실패입니다."
			)
			c.traffic_start_ahead_m = PackedFloat32Array([28])
			c.traffic_speed_kmh = 45.0
			c.traffic_lane_offset = 2.0
			c.follow_seconds = 20.0
			c.follow_min_gap_m = 8.0
			c.follow_max_gap_m = 55.0
			c.follow_grace_s = 8.0
			c.time_limit = 75.0
			c.max_off_track_hits = 2
			return c
	return null


func _current_preset() -> VehiclePreset:
	var preset := VehiclePreset.new()
	var sports: bool = _car_class_option != null and _car_class_option.selected == 1
	if sports:
		preset.display_name = "스포츠카"
		preset.mass_kg = 1350.0
		preset.engine_displacement_liters = 3.0
		preset.engine_redline_rpm = 7500.0
		preset.tire_friction = 1.0
	else:
		preset.display_name = "승용차"
		preset.mass_kg = 1520.0
		preset.engine_displacement_liters = 2.0
		preset.engine_redline_rpm = 6700.0
		preset.tire_friction = 0.9
	var drive: int = _drive_option.selected if _drive_option != null else 0
	if drive == 1:
		preset.drive_layout = VehiclePreset.Drive.RWD
	elif drive == 2:
		preset.drive_layout = VehiclePreset.Drive.AWD
	else:
		preset.drive_layout = VehiclePreset.Drive.FWD
	return preset


func _option_button(items: Array) -> OptionButton:
	var option := OptionButton.new()
	for item in items:
		option.add_item(str(item))
	option.add_theme_font_override("font", _font)
	option.add_theme_font_size_override("font_size", 16)
	return option


func _spacer(height: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, float(height))
	return spacer


func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_override("font", _font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label