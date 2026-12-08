# 숭실운전교실 (Soongsil Driving School)

A road-condition trainer for Godot 4.7: drive the same maps in dry, wet,
snowy and icy conditions, with free level selection and vehicle presets, on
the keyboard or a force-feedback steering wheel (Arduino).

Code name `ffb-game`: the repository and the `user://` folder keep that name;
the window title, the menu and the exported program use the product name.

## Running

```sh
godot                 # in the repository root: runs the game
godot -e              # opens the editor
```

Entry scene: `scenes/menu/main_menu.tscn`. Autoload: `Game`
(`scripts/game_manager.gd`). Running a map scene on its own from the editor
(F6) starts its free-drive level.

## Controls

| Key | Action |
|---|---|
| W / S | Accelerate / brake |
| A / D | Steer (keyboard; a connected wheel replaces it) |
| E / Q | Shift up / down, like the wheel's right / left paddle |
| Enter or Space | Start the level from its briefing |
| R | Restart (instant: the loaded world is kept) |
| Esc | Pause menu: settings, quit |
| F3 | Telemetry overlay |

Settings (pause menu, or "설정" in the main menu) persist in
`user://settings.cfg`: graphics preset (low by default), full screen or
window, camera shake, the gearbox and controls below, and the steering wheel.
ABS/TCS and power steering are chosen in the pause menu for the current drive
only.

## Gearbox and pedals

Three settings ("변속과 조작"), each a property of `Car` (`scenes/car/car.gd`):

- **변속기** (`manual_transmission`). 자동: the gearbox shifts by itself and the
  paddles select reverse (left) or drive (right), near a standstill only.
  수동: the paddles change gear one step at a time, with reverse below first,
  and the gearbox keeps the gear; a downshift past the redline is refused.
- **패들로 페달** (`paddle_pedals`), for driving with the wheel alone: the right
  paddle is the accelerator and the left paddle the brake, the pedals are
  ignored and the gearbox is automatic.
- **엔진 꺼짐** (`engine_stall_enabled`), a test feature: an engine dragged below
  40 % of its idle speed stops (`CarEngine.STALL_SPEED`). The gearbox normally
  prevents that by opening its lock-up clutch near idle speed; a manual with
  this on keeps the clutch closed from third gear up, so stopping in gear or
  a gear too high for a hill stalls the engine. Lifting off and pressing the
  accelerator again cranks and restarts it.

Without a gear selector (the keyboard alone, and the paddles as pedals) the
pedals choose the direction in the automatic: holding the brake at a
standstill for 0.8 s selects reverse, the accelerator selects drive again.

## Steering wheel

- The Arduino reports the wheel angle, two pedals and two paddles 1000 times a
  second (`scripts/input/arduino_link.gd`, firmware in the `ffb-firmware`
  repository). A report that cannot be one (a byte was lost on the way) is
  skipped, and a paddle counts once it has read pressed for 20 reports in a
  row, so neither noise on its wire nor a lost byte changes gear.
- Settings: serial port, live wheel and pedal readout, centre calibration
  (the current sensor reading becomes straight ahead), and two motor
  self-tests (`scenes/menu/wheel_test.gd`): a slow sweep between the ends of
  the steering range, and one full-output turn that reports how fast the
  wheel spun. They stop on any key, on a sensor fault, and when the motor
  pushes but the shaft does not follow (a loose coupling).
- `MotorGuard` (`scripts/input/motor_guard.gd`) limits every force the game
  sends: below a knee nothing changes; above it a sudden force rises over a
  few tens of ms, is squeezed under the limit and may last about half a
  second (0.3 s if the shaft does not turn with it) before it sinks to the
  knee. The HUD says when that happens.
- "힘 튜닝" in the main menu's settings opens `scenes/tuning/wheel_tuning.tscn`:
  sliders for strength, limit, knee, burst time and softening (saved with the
  settings), buttons that play test forces through the real output path, and
  a plot of asked versus sent output.
- A wheel that fails to connect is off for that run; if it drops out during a
  drive the HUD says so and the keyboard takes over.

## Levels

Levels are resources in `resources/levels/` (stages of objectives, rules,
events and props; editable in the inspector). They refer to their world by
`world_path` and to routes by name and distance. A level with `time_trial`
set has no briefing, traffic or grading: a countdown, then one timed lap; the
ten best laps per level are kept in `user://lap_records.cfg`.

Road rules (`scripts/level/rules/`): `SpeedLimitRule` warns above the limit
plus 10 km/h and fails the attempt after 4 s there; `CentreLineRule` warns
when the left wheels cross the route's centre line and fails when the car's
centre does; `OffRoadRule` charges for leaving the road or a marked course.

## Folders

| Folder | Contents |
|---|---|
| `addons/` | Terrain3D, Road Generator (build time only), BlendKit (editor only), gdserial (Arduino link) |
| `assets/` | Art used by the game: `models/` (optimised props, buildings and trees, made by `tools/assets/`), `textures/`, `sky/`, `shaders/`, `fonts/`, `vehicles/`, `audio/` |
| `assets/third_party/` | Raw downloads: pipeline input only, not imported and not in git (`tools/assets/fetch_assets.py` gets them again). Licences: `assets/third_party/CREDITS.md` |
| `resources/` | Data: `levels/`, `conditions/`, `surfaces/`, `vehicles/`, `engine/`, `materials/` |
| `scenes/` | Scenes with the scripts only they use: `car/`, `wheel/`, `hud/`, `menu/`, `tuning/`, `props/` (instanced by the maps), `test/` (flat ground for tests) |
| `scenes/world/` | Maps: `driving_park.tscn` (+ `driving_park/`: terrain data and generated meshes), `marina_bay/` |
| `scripts/` | Shared scripts: `level/`, `surface/`, `vehicle/`, `world/`, `input/`, `util/` |
| `tests/` | Headless test suites |
| `tools/` | Tests runner and build pipelines (below) |

## Tools

```sh
tools/run_tests.sh [quick|car|level|world|audio|<suite> ...] [-- only=<case>]  # no names = all (~3 min), quick = ~20 s
godot --headless -s res://tools/world/build_driving_park.gd      # rebuild the Driving Park (~1 min)
godot --headless -s res://tools/marina_bay/build_marina_bay.gd   # rebuild Marina Bay (~15 s)
godot --headless -s res://tools/world/make_prop_scenes.gd [-- name ...]  # regenerate scenes/props
godot --resolution 1600x900 -s res://tools/world/screenshots.gd -- <out_dir> [dry|wet|snow|black_ice] [view|@x,z,h,tx,tz,th] [low|medium|high] [park|marina]
python3 -I tools/move_paths.py OLD=NEW ...   # move files and rewrite every reference to them
```

Suites are the files in `tests/` (names without `.gd`). `screenshots.gd` also
writes draw calls, primitives and GPU time per view to
`stats_<conditions>.tsv`.

Both maps are generated; **a rebuild overwrites the scene**, so changes made
in the editor must also be made in the builder.

- Driving Park: the design is `tools/world/layout.gd`; `road_network.gd`
  turns it into roads, routes and hazard spots, `world_builder.gd` builds the
  world (Terrain3D, Road Generator roads baked into chunked meshes and
  colliders, city, farms, vegetation). Levels refer to routes by name and
  distance: keep route names stable.
- Marina Bay (`tools/marina_bay/`): `track_centerline.json` is the lap (real
  layout from f1-circuits, invented hills; regenerate with
  `make_track_curve.py`); `marina_bay_builder.gd` extends the Driving Park
  builder with the track, bridge, sea, city and landmarks.
- Asset pipeline (`tools/assets/`), in order: `fetch_assets.py` (downloads
  `manifest.json`), `optimize.py` (Blender: join, decimate, atlas, export
  glTF), `trees/` (EZ-Tree generation and impostors), `grass_card.py`,
  `pack_terrain_textures.gd`, then `godot --headless --import`,
  `setup_imports.py` and `setup_texture_imports.py` (import settings), import
  again, and `make_prop_scenes.gd`.

## Rendering

The target is 60 fps at 1080p on integrated graphics, so nothing is computed
that can be built in:

- Trees, bushes and ground clutter are Terrain3D instances (near mesh +
  impostor); their colliders are one `PropColliders` body.
- Buildings carry box occluders (occlusion culling is on); track pieces and
  props have visibility ranges; the terrain and small clutter cast no shadows.
- No SDFGI or lightmaps: ambient occlusion and colour variation are baked into
  the terrain colour map; reflection probes update once.
- Graphics presets (`scripts/graphics_quality.gd`): render scale with FSR 1,
  mesh LOD threshold, shadows, SSAO, glow. "낮음" (the default) uses one
  hard-edged sun shadow cascade, FXAA and fewer weather particles.
- Water is an opaque low-poly surface (`assets/shaders/water.gdshader`).
- At most 3 physics ticks run per frame: a slow frame slows the game down
  instead of snowballing.

## Export

`export_presets.cfg` has Windows and Linux (x86_64) presets writing to
`build/`. They export all resources (levels, cars and weather are found by
listing their folders; Terrain3D loads its region files from the data
folder) except `tests/`, `tools/`, BlendKit, Road Generator and three palm
textures no material uses. Install the Godot 4.7 export templates first
(Editor → Manage Export Templates).
