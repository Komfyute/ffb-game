class_name WorldConditions
extends Node
## Makes the world look like its RoadConditions: sky colour, sun strength, fog,
## wet or snowy road shading (global shader parameters read by the ground
## shader), rain or snow falling around the camera, and which hazard-spot
## visuals (puddles, ice glaze) show. Physics does not depend on any of it.
##
## Works in any world: if `environment` or `sun` are not set it finds the first
## WorldEnvironment and DirectionalLight3D in the scene.

@export var environment: WorldEnvironment
@export var sun: DirectionalLight3D
## HDRI skies (PanoramaSkyMaterial): clear weather and overcast/rain/snow.
@export var clear_panorama: Texture2D
@export var overcast_panorama: Texture2D

var _conditions := RoadConditions.new()
var _particles: GPUParticles3D
## Set by the graphics preset (GraphicsQuality): share of the rain / snow
## particles drawn, and whether snow drifts on turbulence (noise per particle).
var _precipitation_share: float = 1.0
var _turbulence: bool = true
var _base_sun_energy: float = 1.0
var _base_sun_known: bool = false
var _base_ambient: float = 1.0
var _base_ambient_known: bool = false
var _base_fog := Vector2.ZERO
var _base_fog_known: bool = false


func _ready() -> void:
	var root: Node = get_parent()
	if environment == null:
		var environments: Array[Node] = root.find_children("*", "WorldEnvironment", true, false)
		environment = environments.front() if not environments.is_empty() else null
	if sun == null:
		var suns: Array[Node] = root.find_children("*", "DirectionalLight3D", true, false)
		sun = suns.front() if not suns.is_empty() else null
	apply(SurfaceResolver.conditions)


## Applies a condition set (null = clear and dry).
func apply(new_conditions: RoadConditions) -> void:
	_conditions = new_conditions if new_conditions != null else RoadConditions.new()
	var c: RoadConditions = _conditions
	RenderingServer.global_shader_parameter_set(&"road_wetness", c.wetness)
	RenderingServer.global_shader_parameter_set(&"snow_cover", c.snow_cover)
	RenderingServer.global_shader_parameter_set(&"road_snow", c.road_snow)
	if sun != null:
		if not _base_sun_known:
			_base_sun_energy = sun.light_energy
			_base_sun_known = true
		sun.light_energy = _base_sun_energy * c.sun_energy
		sun.shadow_enabled = c.sun_energy > 0.35
	if environment != null and environment.environment != null:
		var env: Environment = environment.environment
		# The scene's ambient energy is tuned for a clear day, where the sun
		# leads; under cloud the sky is the only light, so it fills in.
		if not _base_ambient_known:
			_base_ambient = env.ambient_light_energy
			_base_ambient_known = true
		env.ambient_light_energy = lerpf(maxf(_base_ambient, 1.0), _base_ambient, clampf(c.sun_energy, 0.0, 1.0))
		if env.fog_mode == Environment.FOG_MODE_DEPTH:
			# Depth fog doubles as aerial perspective: always on, closer in bad weather.
			if not _base_fog_known:
				_base_fog = Vector2(env.fog_depth_begin, env.fog_depth_end)
				_base_fog_known = true
			var murk: float = clampf(c.fog_density / 0.02, 0.0, 1.0)
			env.fog_depth_begin = lerpf(_base_fog.x, 10.0, murk)
			env.fog_depth_end = lerpf(_base_fog.y, 260.0, murk)
			if murk > 0.0:
				env.fog_light_color = c.sky_horizon_color
		else:
			env.fog_enabled = c.fog_density > 0.0
			env.fog_density = c.fog_density
			env.fog_light_color = c.sky_horizon_color
		if env.sky != null and env.sky.sky_material is PanoramaSkyMaterial:
			var panorama: PanoramaSkyMaterial = env.sky.sky_material
			var overcast: bool = c.weather != RoadConditions.Weather.CLEAR or c.fog_density > 0.0
			var wanted: Texture2D = overcast_panorama if overcast and overcast_panorama != null else clear_panorama
			if wanted != null:
				panorama.panorama = wanted
		if env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
			var sky: ProceduralSkyMaterial = env.sky.sky_material
			sky.sky_top_color = c.sky_top_color
			sky.sky_horizon_color = c.sky_horizon_color
			sky.ground_horizon_color = c.sky_horizon_color
	_update_precipitation()
	for zone in SurfaceResolver.zones:
		zone.refresh()


## Graphics preset: fewer particles and no turbulence on weak GPUs.
func set_precipitation_quality(share: float, turbulence: bool) -> void:
	if is_equal_approx(share, _precipitation_share) and turbulence == _turbulence:
		return
	_precipitation_share = share
	_turbulence = turbulence
	if is_node_ready():
		_update_precipitation()


func _process(_delta: float) -> void:
	if _particles == null or not _particles.emitting:
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera != null:
		_particles.global_position = camera.global_position + Vector3.UP * 8.0


func _update_precipitation() -> void:
	var c: RoadConditions = _conditions
	var raining: bool = c.weather == RoadConditions.Weather.RAIN
	var snowing: bool = c.weather == RoadConditions.Weather.SNOW
	if c.precipitation_rate <= 0.0 or not (raining or snowing):
		if _particles != null:
			_particles.emitting = false
			_particles.visible = false
		return
	if _particles == null:
		_particles = GPUParticles3D.new()
		_particles.name = "Precipitation"
		_particles.top_level = true
		add_child(_particles)
	var lifetime: float = 1.2 if raining else 6.0
	_particles.lifetime = lifetime
	_particles.amount = clampi(roundi(c.precipitation_rate * lifetime * _precipitation_share), 64, 40000)
	_particles.visibility_aabb = AABB(Vector3(-40, -30, -40), Vector3(80, 50, 80))
	_particles.local_coords = false
	_particles.preprocess = lifetime

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(35.0, 6.0, 35.0)
	process.direction = Vector3(0.05, -1.0, 0.0)
	process.spread = 3.0 if raining else 25.0
	process.initial_velocity_min = 16.0 if raining else 1.0
	process.initial_velocity_max = 20.0 if raining else 2.0
	process.gravity = Vector3(0.0, -9.8, 0.0) if raining else Vector3(0.3, -0.6, 0.1)
	if snowing and _turbulence:
		process.turbulence_enabled = true
		process.turbulence_noise_strength = 0.6
	_particles.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(0.015, 0.5) if raining else Vector2(0.06, 0.06)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.75, 0.8, 0.9, 0.35) if raining else Color(1, 1, 1, 0.85)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y if raining else BaseMaterial3D.BILLBOARD_ENABLED
	material.billboard_keep_scale = true
	quad.material = material
	_particles.draw_pass_1 = quad
	_particles.visible = true
	_particles.emitting = true
