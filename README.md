# Driving school simulator

A road-condition trainer for Godot 4.7: drive the same open map in dry, wet,
snowy and icy conditions, with free level selection and vehicle presets.
Entry scene: `scenes/menu/main_menu.tscn`. Autoload: `Game` (`scripts/game_manager.gd`).

Starting a level shows a loading screen (`scenes/menu/loading_screen.gd`)
while the world loads on a background thread (levels refer to their world by
`world_path`, so the menu loads none of them). Esc during a drive opens the
pause menu (`pause_menu.gd`) with the settings (`settings_panel.gd`, also
behind "설정" in the main menu): graphics preset, ABS/TCS and power steering
for this drive, and the steering wheel: port, live wheel and pedal readout
and centre calibration (the current sensor reading becomes straight ahead). Graphics and wheel settings persist in `user://settings.cfg`
(`scripts/game_settings.gd`).

A level with `time_trial` set (타임 트라이얼, e.g. `time_trial_marina_bay`) has
no briefing, traffic or grading: a 3-2-1 countdown, then one timed lap of its
closed route from the grid to the start line after a full lap. The ten best
laps per level (time, car, weather, date) are kept in
`user://lap_records.cfg` (`scripts/level/lap_records.gd`).

## Folders

| Folder | Contents |
|---|---|
| `addons/` | Plugins: Terrain3D, Road Generator (build time only), BlendKit (editor only), gdserial (Arduino link) |
| `assets/` | Art used by the game |
| `assets/models/` | Optimised props, buildings and trees (`<name>/<name>.gltf` + `.bin` + textures, and the saved mesh `.res`), made by `tools/assets/optimize.py` and `trees/` |
| `assets/fonts/` | UI font: Noto Sans KR subset (project default font, OFL) |
| `assets/textures/`, `assets/sky/`, `assets/shaders/` | Terrain packs, asphalt / concrete / sidewalk / snow, water normals, road markings; sky HDRIs; road, terrain, foliage and water shaders |
| `assets/third_party/` | Raw downloads (Poly Haven, ambientCG, BlendKit, EZ-Tree): pipeline input only, not imported and not in git (`fetch_assets.py` gets them again). Licences: `assets/third_party/CREDITS.md` |
| `assets/vehicles/`, `assets/audio/` | Car models; engine and tyre sounds |
| `resources/` | Data: `levels/`, `conditions/`, `surfaces/`, `vehicles/`, `engine/`, `materials/` |
| `scenes/car`, `scenes/wheel` | The car: physics, drivetrain, engine audio, camera |
| `scenes/hud`, `scenes/menu` | Driving HUD, level HUD, main menu |
| `scenes/props/` | Reusable prop, building and tree scenes (instanced by the map) |
| `scenes/world/` | Maps: `driving_park.tscn` (+ `driving_park/`: terrain data, and `res/`: its generated meshes, curves and shapes), `marina_bay/` (`marina_bay.tscn`, laid out the same way) |
| `scenes/test/` | Flat test ground used by tests and for tuning |
| `scripts/` | `level/` (levels, objectives, rules, events), `surface/` (tyre surfaces), `vehicle/`, `world/`, `input/`, `util/` |
| `tests/` | Headless test suites |
| `tools/` | Build pipelines (below) |
| `bk_assets/` | BlendKit add-on download folder (editor use only, not in git) |

## Tools

```sh
tools/run_tests.sh [suite ...]                          # all test suites
godot --headless -s res://tools/world/build_driving_park.gd  # rebuild the Driving Park (~1 min)
godot --headless -s res://tools/marina_bay/build_marina_bay.gd  # rebuild Marina Bay (~15 s)
godot --resolution 1600x900 -s res://tools/world/screenshots.gd -- <out_dir> [dry|wet|snow|black_ice] [view]
python3 -I tools/move_paths.py OLD=NEW ...              # move files and rewrite every res:// reference
```

`screenshots.gd` takes an optional fourth argument, `low|medium|high`, and a view
`@x,z,h,tx,tz,th` (heights above the ground) for a one-off camera; it writes
draw calls, primitives and GPU time per view to `stats_<conditions>.tsv`.

The Driving Park comes from `tools/world/layout.gd`: road network,
routes and spots in `road_network.gd`, and the world in `world_builder.gd`
(Terrain3D, Road Generator roads, city, farms, vegetation). The Road Generator
network is baked before saving (`bake_roads`): the scene holds merged road
meshes and colliders in 256 m chunks (`Roads`), nothing is regenerated when a
level loads. Levels refer to routes by
name and distance, so keep route names stable when editing the layout.
Rebuilding overwrites `scenes/world/driving_park.tscn`; edits made in the
editor are lost unless they are also made in the layout or builder.

Marina Bay (`tools/marina_bay/`): `track_centerline.json` is the lap (real
circuit layout from f1-circuits, invented hills; regenerate with
`make_track_curve.py`), `marina_bay_builder.gd` extends the Driving Park
builder and builds the rest: the track in 200 m chunks (asphalt with edge
lines and a rubbered racing line, kerbs, concrete walls, catch fence,
trimesh colliders), the bridge, terrain with the bay and the sea, a street
grid city (towers towards the bay), palms, grandstands, pit building, start
gantry and grid, an observation wheel. Like the Driving Park, a rebuild
overwrites the scene.

Asset pipeline (`tools/assets/`): `fetch_assets.py` (downloads from
`manifest.json`), `optimize.py` (Blender: join, decimate, resize textures),
`trees/` (EZ-Tree generation + impostors), `setup_imports.py` /
`setup_texture_imports.py` (import settings), `pack_terrain_textures.gd`,
`grass_card.py` (grass clump card), then `tools/world/make_prop_scenes.gd`
for the prop scenes. Blender exports GLB; `glb_to_gltf.py` splits it into
glTF + images so Godot uses the textures in place (no extracted second copy).
Buildings and street furniture get their textures baked into one atlas, with
glass found by its low roughness and given a reflective, metallic look.

## Rendering and performance

- Trees, bushes and ground clutter (ferns, stumps, logs, rocks, flowers) are
  drawn by the Terrain3D instancer (MultiMesh per cell, near mesh + impostor);
  their colliders are one `PropColliders` body (`scripts/world/prop_colliders.gd`)
  of cylinders and boxes. Lamps, traffic lights and signs stay ordinary nodes.
- Buildings carry a box `OccluderInstance3D` (occlusion culling is on):
  about 40 % fewer draw calls on city streets.
- City streets have `ReflectionProbe`s (update once) for the glass facades.
- Marina Bay has no baked lighting (no LightmapGI): the same sky, sun and
  weather as the Driving Park. Track pieces, grandstands and props have
  visibility ranges with fade; buildings occlude.
- Graphics presets (`scripts/graphics_quality.gd`, settings "그래픽"): render
  scale with FSR 1, mesh LOD threshold, shadow size and distance, SSAO, glow.
  "낮음" costs about half the GPU time of "높음".
- Model textures import at most 2048 px (`process/size_limit`, set by
  `setup_texture_imports.py`).

## Export

`export_presets.cfg` has Windows and Linux (x86_64) presets writing to
`build/`. They export all resources (levels, cars and weather are found by
listing their folders, and Terrain3D loads its region files from the data
folder), minus `tests/`, `tools/`, the editor-only BlendKit and the
build-time Road Generator. Install the Godot 4.7 export templates first
(Editor → Manage Export Templates).

