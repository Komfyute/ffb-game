class_name EngineAudioEffectsProfile
extends Resource
## Optional one-shot banks. Non-null, finite-length streams are played in
## round-robin order; looping WAV/MP3/Ogg resources are copied, not modified.
## 8/16-bit PCM is peak-normalized (up to 8x) and given sample-level fades.
## Compressed streams retain unity normalization and frame-driven fades.

@export_group("Samples")
@export var shift_up: Array[AudioStream] = []
@export var shift_down: Array[AudioStream] = []
@export var backfire: Array[AudioStream] = []

@export_group("Levels")
## Linear fractions of the normalized effects headroom budget, before EngineAudio.volume.
@export_range(0.0, 1.0, 0.01) var shift_up_level: float = 0.8
@export_range(0.0, 1.0, 0.01) var shift_down_level: float = 0.8
@export_range(0.0, 1.0, 0.01) var backfire_level: float = 0.7

@export_group("Driving and Backfire")
## Forward speed in m/s. Stationary, reverse, and direction changes do not trigger.
@export_range(0.0, 20.0, 0.1, "suffix:m/s") var minimum_forward_speed: float = 1.0
## RPM / redline and manifold pressure / ambient required to build load.
@export_range(0.0, 1.0, 0.01) var backfire_min_rpm: float = 0.4
@export_range(0.0, 1.0, 0.01) var backfire_max_rpm: float = 0.95
@export_range(0.0, 1.0, 0.01) var backfire_min_throttle: float = 0.45
@export_range(0.0, 1.0, 0.01) var backfire_min_manifold_load: float = 0.45
@export_range(0.01, 3.0, 0.01, "suffix:s") var backfire_charge_time: float = 0.15
## After load drops, allow a short time for gradual throttle release and fuel cut.
@export_range(0.05, 3.0, 0.05, "suffix:s") var backfire_release_window: float = 0.8
@export_range(0.0, 5.0, 0.05, "suffix:s") var backfire_cooldown: float = 1.0
