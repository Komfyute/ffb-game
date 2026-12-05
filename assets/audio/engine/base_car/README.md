# BaseCar engine recordings

`acc.wav`, `dcc.wav`, `idle.wav`, and `limit.wav` come from
`addons/bungee/sounds/Vehicles/BaseCar/` in the `bungee-engine-audio` reference
project. The shift and backfire recordings in `../effects/` come from its
`addons/bungee/sounds/Effects/` directory. The source repository does not identify
the recordings' individual origin or distribution rights; verify those rights
before distributing them.

The car uses `res://resources/engine/base_car_engine_audio.tres`. To use different
recordings, create or duplicate an `EngineAudioProfile` resource and assign it
10	to the `EngineAudio` node in the car scene. Import the ACC/DCC WAVs and optional
idle/limiter loops as uncompressed 8-bit or 16-bit PCM; mono is recommended for
3D audio. ACC/DCC recordings must be at least 0.45 seconds long. The separate
`res://resources/engine/base_car_engine_effects.tres` profile assigns shift and backfire
sample banks, effect levels, and backfire conditions to `EngineAudio/Effects`.

The profile maps normalized engine RPM (`engine_rpm / engine_redline_rpm`)
linearly to positions in the two recordings. Set `low_rpm_ratio` and
`high_rpm_ratio` to the RPM range of the recordings divided by the car's
redline. Set the low and high positions to the fractions of each recording
corresponding to those RPM ratios. ACC normally runs low to high and DCC high
to low. The default positions and RPM ratios are estimates:
the reference recordings do not provide RPM timestamps. A recording whose RPM
changes nonlinearly over time cannot be precisely calibrated with this mapping.

Playback crossfades short sections of each recording rather than using Bungee's
native time-stretching algorithm. It can produce phasing or repetition at a
steady RPM; long main-thread stalls can interrupt playback.
