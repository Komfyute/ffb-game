class_name EngineAudioProfile
extends Resource
## ACC is a low-to-high RPM sweep, DCC a high-to-low RPM sweep.
## Positions are fractions of each recording, not calibrated RPM measurements.

## Uncompressed PCM recordings imported as AudioStreamWAV resources.
@export var acceleration: AudioStreamWAV
@export var deceleration: AudioStreamWAV
## Optional PCM loops. If absent or invalid, the ACC/DCC mix remains available.
@export var idle: AudioStreamWAV
@export var limiter: AudioStreamWAV

## RPM/redline above the car's idle RPM over which idle fades into ACC/DCC.
@export_range(0.001, 1.0, 0.001) var idle_fade_range: float = 0.08

## Vehicle RPM / redline at the low and high recording positions.
@export_range(0.0, 1.0, 0.001) var low_rpm_ratio: float = 0.0
@export_range(0.0, 1.0, 0.001) var high_rpm_ratio: float = 1.0

## Recording positions corresponding to the two RPM ratios above.
@export_range(0.0, 1.0, 0.001) var acceleration_low_position: float = 0.0
@export_range(0.0, 1.0, 0.001) var acceleration_high_position: float = 1.0
@export_range(0.0, 1.0, 0.001) var deceleration_low_position: float = 1.0
@export_range(0.0, 1.0, 0.001) var deceleration_high_position: float = 0.0
