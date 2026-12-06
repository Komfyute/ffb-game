class_name GraphicsQuality
extends RefCounted
## Graphics presets for weaker GPUs. "High" is the look the world is built
## for; lower presets render at a lower 3D resolution (FSR 1 upscaling), trim
## shadows, SSAO and glow, and switch meshes to their simpler LODs sooner.
## The Game autoload applies the preset to the window and to the world of
## each drive (its WorldEnvironment and sun).

enum Quality { LOW, MEDIUM, HIGH }

const NAMES := ["낮음", "보통", "높음"]

## Per level: 3D render scale, MSAA, mesh LOD threshold (px), shadow atlas
## size, sun shadow distance (m), SSAO, glow. "High" keeps the project's 4x
## MSAA; multisampling costs integrated GPUs the most, so the others use less.
const PRESETS := {
	Quality.LOW: {"scale": 0.67, "msaa": Viewport.MSAA_DISABLED, "lod": 4.0, "shadow_size": 1024, "shadow_distance": 70.0, "ssao": false, "glow": false},
	Quality.MEDIUM: {"scale": 0.83, "msaa": Viewport.MSAA_2X, "lod": 2.0, "shadow_size": 2048, "shadow_distance": 100.0, "ssao": false, "glow": true},
	Quality.HIGH: {"scale": 1.0, "msaa": Viewport.MSAA_4X, "lod": 1.0, "shadow_size": 2048, "shadow_distance": 120.0, "ssao": true, "glow": true},
}


## Window-wide settings.
static func apply_viewport(viewport: Viewport, level: Quality) -> void:
	var preset: Dictionary = PRESETS[level]
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if preset.scale >= 1.0 else Viewport.SCALING_3D_MODE_FSR
	viewport.scaling_3d_scale = preset.scale
	viewport.msaa_3d = preset.msaa
	viewport.mesh_lod_threshold = preset.lod
	RenderingServer.directional_shadow_atlas_set_size(preset.shadow_size, true)


## The scene's own values, by environment / light instance id, so a preset
## can be undone. Kept here, not on the nodes, so nothing reaches saved scenes.
static var _originals: Dictionary = {}


## Settings that live on scene nodes (the world's environment and sun).
## Changes the scene's resources in memory only.
static func apply_node(node: Node, level: Quality) -> void:
	var preset: Dictionary = PRESETS[level]
	if node is WorldEnvironment and node.environment:
		var env: Environment = node.environment
		var base: Dictionary = _originals.get_or_add(env.get_instance_id(), {"ssao": env.ssao_enabled, "glow": env.glow_enabled})
		env.ssao_enabled = base.ssao and preset.ssao
		env.glow_enabled = base.glow and preset.glow
	elif node is DirectionalLight3D:
		var base_distance: float = _originals.get_or_add(node.get_instance_id(), node.directional_shadow_max_distance)
		node.directional_shadow_max_distance = minf(base_distance, preset.shadow_distance)


## Applies the preset to every environment and sun under `root`.
static func apply_tree(root: Node, level: Quality) -> void:
	for node in root.find_children("*", "WorldEnvironment", true, false) + root.find_children("*", "DirectionalLight3D", true, false):
		apply_node(node, level)
