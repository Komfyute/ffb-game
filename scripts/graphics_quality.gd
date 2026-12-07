class_name GraphicsQuality
extends RefCounted
## Graphics presets for weaker GPUs. "High" is the look the world is built
## for; lower presets render at a lower 3D resolution (FSR 1 upscaling), trim
## shadows, SSAO and glow, and switch meshes to their simpler LODs sooner.
## "Low" is for integrated GPUs: the cheapest sun shadow there is (one hard
## cascade), no reflection probes, thinner rain and snow.
## The Game autoload applies the preset to the window and to the world of
## each drive (its WorldEnvironment, sun, reflection probes and weather).

enum Quality { LOW, MEDIUM, HIGH }

const NAMES := ["낮음", "보통", "높음"]

## Per level: 3D render scale, MSAA, FXAA, mesh LOD threshold (px), shadow
## atlas size, sun shadow distance (m), the simplest sun shadow (see
## apply_node), SSAO, glow, reflection probes, rain / snow particle share.
## "High" keeps the project's 4x MSAA; multisampling costs integrated GPUs the
## most, so the others use less, and "low" smooths edges with FXAA instead.
const PRESETS := {
	Quality.LOW: {"scale": 0.67, "msaa": Viewport.MSAA_DISABLED, "fxaa": true, "lod": 4.0, "shadow_size": 1024, "shadow_distance": 50.0, "simple_shadow": true, "ssao": false, "glow": false, "probes": false, "precipitation": 0.4},
	Quality.MEDIUM: {"scale": 0.83, "msaa": Viewport.MSAA_2X, "fxaa": false, "lod": 2.0, "shadow_size": 2048, "shadow_distance": 100.0, "simple_shadow": false, "ssao": false, "glow": true, "probes": true, "precipitation": 0.7},
	Quality.HIGH: {"scale": 1.0, "msaa": Viewport.MSAA_4X, "fxaa": false, "lod": 1.0, "shadow_size": 2048, "shadow_distance": 120.0, "simple_shadow": false, "ssao": true, "glow": true, "probes": true, "precipitation": 1.0},
}

## Node / resource metadata holding the scene's own values of what a preset
## changed ({property: value}), so the next preset starts from them. Runtime
## only: the worlds are never saved from the running game.
const _BASE := &"_graphics_quality_base"


## Window-wide settings.
static func apply_viewport(viewport: Viewport, level: Quality) -> void:
	var preset: Dictionary = PRESETS[level]
	viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if preset.scale >= 1.0 else Viewport.SCALING_3D_MODE_FSR
	viewport.scaling_3d_scale = preset.scale
	viewport.msaa_3d = preset.msaa
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if preset.fxaa else Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.mesh_lod_threshold = preset.lod
	RenderingServer.directional_shadow_atlas_set_size(preset.shadow_size, true)
	# Hard: one shadow map sample per pixel. Otherwise the project's setting.
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD if preset.simple_shadow
			else ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality"))


## Settings that live on scene nodes (the world's environment, sun, reflection
## probes and weather). Changes the scene's resources in memory only.
static func apply_node(node: Node, level: Quality) -> void:
	var preset: Dictionary = PRESETS[level]
	if node is WorldEnvironment and node.environment:
		var env: Environment = node.environment
		_restore(env)
		_override(env, &"ssao_enabled", env.ssao_enabled and preset.ssao)
		_override(env, &"glow_enabled", env.glow_enabled and preset.glow)
	elif node is DirectionalLight3D:
		_restore(node)
		_override(node, &"directional_shadow_max_distance", minf(node.directional_shadow_max_distance, preset.shadow_distance))
		if preset.simple_shadow:
			# One cascade, no penumbra search (PCSS runs whenever the sun
			# has an angular size), no blending between cascades.
			_override(node, &"directional_shadow_mode", DirectionalLight3D.SHADOW_ORTHOGONAL)
			_override(node, &"light_angular_distance", 0.0)
			_override(node, &"directional_shadow_blend_splits", false)
	elif node is ReflectionProbe:
		# Hidden probes are not rendered (they update once, when first shown).
		_restore(node)
		_override(node, &"visible", node.visible and preset.probes)
	elif node is WorldConditions:
		node.set_precipitation_quality(preset.precipitation, level != Quality.LOW)


## Applies the preset to every environment, sun, reflection probe and weather
## node under `root`.
static func apply_tree(root: Node, level: Quality) -> void:
	for type in ["WorldEnvironment", "DirectionalLight3D", "ReflectionProbe", "WorldConditions"]:
		for node in root.find_children("*", type, true, false):
			apply_node(node, level)


## Puts back what the last preset changed on `object`.
static func _restore(object: Object) -> void:
	var base: Dictionary = object.get_meta(_BASE, {})
	for property in base:
		object.set(property, base[property])
	object.remove_meta(_BASE)


## Sets a property, remembering the value it had (after _restore: the scene's).
static func _override(object: Object, property: StringName, value: Variant) -> void:
	var was: Variant = object.get(property)
	if was == value:
		return
	var base: Dictionary = object.get_meta(_BASE, {})
	base[property] = was
	object.set_meta(_BASE, base)
	object.set(property, value)
