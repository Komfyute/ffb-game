class_name GameSettings
extends RefCounted
## Player settings kept between runs (user://settings.cfg): graphics preset,
## camera shake and the steering wheel's on/off, port and centre calibration.
## Driving assists (ABS, TCS, power steering) are not stored: each drive
## starts with what the car and the level set, and the pause menu changes
## them for that drive.

const PATH := "user://settings.cfg"

var graphics: GraphicsQuality.Quality = GraphicsQuality.Quality.HIGH
## Driver's-eye camera sway and shake (HeadCamera.strength), 0 = off.
var camera_shake: float = 1.0
## Serial port of the wheel; "" = find it by its USB vendor id; null = the
## ArduinoLink's own default.
var arduino_port: Variant = null
## Use the wheel at all. Turned off by itself when connecting fails.
var wheel_enabled: bool = true
## Raw steering sensor reading at straight ahead; -1 = the ArduinoLink default.
var steering_raw_center: int = -1


static func load_from_disk() -> GameSettings:
	var settings := GameSettings.new()
	var config := ConfigFile.new()
	if config.load(PATH) != OK:
		return settings
	settings.graphics = clampi(int(config.get_value("graphics", "quality", settings.graphics)),
		GraphicsQuality.Quality.LOW, GraphicsQuality.Quality.HIGH) as GraphicsQuality.Quality
	settings.camera_shake = clampf(float(config.get_value("graphics", "camera_shake", 1.0)), 0.0, 2.0)
	if config.has_section_key("wheel", "port"):
		settings.arduino_port = config.get_value("wheel", "port")
	settings.wheel_enabled = bool(config.get_value("wheel", "enabled", true))
	settings.steering_raw_center = int(config.get_value("wheel", "steering_raw_center", -1))
	return settings


func save() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", "quality", graphics)
	config.set_value("graphics", "camera_shake", camera_shake)
	if arduino_port != null:
		config.set_value("wheel", "port", arduino_port)
	config.set_value("wheel", "steering_raw_center", steering_raw_center)
	config.set_value("wheel", "enabled", wheel_enabled)
	config.save(PATH)


## Puts the wheel settings on the link (before or after it connects).
func apply_to_wheel(link: ArduinoLink) -> void:
	if arduino_port != null:
		link.port = arduino_port
	if steering_raw_center >= 0:
		link.steering_raw_center = steering_raw_center
	link.enabled = wheel_enabled
