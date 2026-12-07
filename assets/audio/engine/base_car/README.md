# BaseCar engine recordings

`acc.wav`, `dcc.wav`, `idle.wav`, and `limit.wav` come from
`addons/bungee/sounds/Vehicles/BaseCar/` in the `bungee-engine-audio` reference
project. The shift and backfire recordings in `../effects/` come from its
`addons/bungee/sounds/Effects/` directory. The source repository does not identify
the recordings' individual origin or distribution rights; verify those rights
before distributing them.

The car uses `res://resources/engine/base_car_engine_audio.tres`. To use different
recordings, create or duplicate an `EngineAudioProfile` resource and assign it
to the `EngineAudio` node in the car scene. Import the ACC/DCC WAVs and optional
idle/limiter loops as uncompressed 8-bit or 16-bit PCM; mono is recommended for
3D audio. ACC/DCC recordings must be at least 0.45 seconds long. The shift and
backfire sample banks (PCM WAV too) are set on the `EngineAudio/Effects` node
in the car scene; effect levels and backfire conditions are constants in
`scenes/car/engine_audio_effects.gd`. The tyre-skid loop (`../effects/skid_00.wav`)
is preloaded by `scenes/car/tire_skid_audio.gd`.

Normalized engine RPM (`engine_rpm / engine_redline_rpm`) maps linearly to
positions in the two recordings: ACC must run from zero RPM to the redline over
its whole length and DCC from the redline down to zero. This is an estimate for
the reference recordings, which do not provide RPM timestamps.

Playback crossfades short sections of each recording rather than using Bungee's
native time-stretching algorithm. It can produce phasing or repetition at a
steady RPM; long main-thread stalls can interrupt playback.
