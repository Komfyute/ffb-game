class_name GameSettings
extends RefCounted
## Player settings kept between runs (user://settings.cfg): graphics preset,
## full screen or window, camera shake and the steering wheel's on/off, port
## and centre calibration, and the wheel's force: its strength (gain) and the
## motor guard's limits (MotorGuard), tuned in the wheel tuning screen, and
## how the player drives: gearbox, paddles as pedals, engine stalling.
## Driving assists (ABS, TCS, power steering) are not stored: each drive
## starts with what the car and the level set, and the pause menu changes
## them for that drive.

const PATH := "user://settings.cfg"
const FORCE_KEYS: PackedStringArray = ["force_gain", "force_limit", "protect_from", "burst_seconds", "soften_ms"]
## The Car properties of the same names, put on the player's car.
const DRIVING_KEYS: PackedStringArray = ["manual_transmission", "paddle_pedals", "engine_stall_enabled"]

## Low by default: it runs on integrated graphics; faster PCs turn it up.
var graphics: GraphicsQuality.Quality = GraphicsQuality.Quality.LOW
var fullscreen: bool = true
## Driver's-eye camera sway and shake (HeadCamera.strength), 0 = off.
var camera_shake: float = 1.0
## Serial port of the wheel; "" = find it by its USB vendor id.
var arduino_port: String = ""
## Use the wheel at all (the player's choice; a failed connection only
## switches the link off until the next run).
var wheel_enabled: bool = true
## Raw steering sensor reading at straight ahead; -1 = the ArduinoLink default.
var steering_raw_center: int = -1
## ArduinoLink.gain (at most 1: the wheel can be made lighter, not stronger)
## and the MotorGuard values of the same names.
var force_gain: float = 1.0
var force_limit: float = 1.0
var protect_from: float = 0.5
var burst_seconds: float = 0.5
var soften_ms: float = 100.0
var manual_transmission: bool = false
var paddle_pedals: bool = false
var engine_stall_enabled: bool = false


static func load_from_disk() -> GameSettings:
	var settings := GameSettings.new()
	var config := ConfigFile.new()
	config.load(PATH) # without a file every value below is its default
	settings.graphics = clampi(int(config.get_value("graphics", "quality", settings.graphics)),
		GraphicsQuality.Quality.LOW, GraphicsQuality.Quality.HIGH) as GraphicsQuality.Quality
	settings.fullscreen = bool(config.get_value("graphics", "fullscreen", settings.fullscreen))
	settings.camera_shake = clampf(float(config.get_value("graphics", "camera_shake", settings.camera_shake)), 0.0, 2.0)
	settings.arduino_port = str(config.get_value("wheel", "port", settings.arduino_port))
	settings.wheel_enabled = bool(config.get_value("wheel", "enabled", settings.wheel_enabled))
	settings.steering_raw_center = int(config.get_value("wheel", "steering_raw_center", settings.steering_raw_center))
	for key in FORCE_KEYS:
		settings.set(key, float(config.get_value("wheel", key, settings.get(key))))
	settings.force_gain = minf(settings.force_gain, 1.0)
	for key in DRIVING_KEYS:
		settings.set(key, bool(config.get_value("driving", key, settings.get(key))))
	return settings


func save() -> void:
	var config := ConfigFile.new()
	config.set_value("graphics", "quality", graphics)
	config.set_value("graphics", "fullscreen", fullscreen)
	config.set_value("graphics", "camera_shake", camera_shake)
	config.set_value("wheel", "port", arduino_port)
	config.set_value("wheel", "steering_raw_center", steering_raw_center)
	config.set_value("wheel", "enabled", wheel_enabled)
	for key in FORCE_KEYS:
		config.set_value("wheel", key, get(key))
	for key in DRIVING_KEYS:
		config.set_value("driving", key, get(key))
	config.save(PATH)


## Puts the driving choices on the player's car (each new car, and on a change).
func apply_to_car(car: Car) -> void:
	for key in DRIVING_KEYS:
		car.set(key, get(key))


## Puts the wheel settings on the link, at startup.
func apply_to_wheel(link: ArduinoLink) -> void:
	link.port = arduino_port
	if steering_raw_center >= 0:
		link.steering_raw_center = steering_raw_center
	link.enabled = wheel_enabled
	apply_force(link)


## Puts only the force values on the link (the tuning screen, on every slider
## change): setting `enabled` again would restart the connection attempts.
func apply_force(link: ArduinoLink) -> void:
	link.gain = force_gain
	link.guard.limit = force_limit
	link.guard.protect_from = protect_from
	link.guard.burst_seconds = burst_seconds
	link.guard.soften_ms = soften_ms
