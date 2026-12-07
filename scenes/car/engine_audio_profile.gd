class_name EngineAudioProfile
extends Resource
## ACC is a sweep from zero RPM to the redline over its whole length, DCC one
## from the redline down to zero.

## Uncompressed PCM recordings imported as AudioStreamWAV resources.
@export var acceleration: AudioStreamWAV
@export var deceleration: AudioStreamWAV
## Optional PCM loops. If absent or invalid, the ACC/DCC mix remains available.
@export var idle: AudioStreamWAV
@export var limiter: AudioStreamWAV
