class_name VehiclePreset
extends Resource
## A selectable car setup: mass, drivetrain layout and engine size. Applied to
## the spawned car before it enters the tree, so the drivetrain and engine are
## built with the chosen layout from the first tick.

enum Drive { FWD, RWD, AWD }

@export var display_name: String = "승용차"
@export var mass_kg: float = 1520.0
@export var drive_layout: Drive = Drive.FWD
@export var engine_displacement_liters: float = 2.0
@export var engine_redline_rpm: float = 6700.0
## Base tyre friction of the compound, before the surface multiplier (dry grip).
@export_range(0.5, 1.2, 0.01) var tire_friction: float = 0.9


## Applies mass, engine size and drivetrain layout to the car. Front wheels are
## the steered ones. Must run before the car enters the tree so the drivetrain
## is rebuilt with the new driven axles.
func apply_to(car: Node) -> void:
	if car == null:
		return
	car.mass = mass_kg
	car.engine_displacement_liters = engine_displacement_liters
	car.engine_redline_rpm = engine_redline_rpm
	for child in car.get_children():
		if child is Wheel:
			var wheel: Wheel = child
			var front: bool = wheel.is_steer
			match drive_layout:
				Drive.FWD:
					wheel.is_drive = front
				Drive.RWD:
					wheel.is_drive = not front
				Drive.AWD:
					wheel.is_drive = true
			wheel.friction = tire_friction