shader_type spatial;
render_mode cull_disabled;
// River surface: two scrolling wave normal layers, Fresnel
// reflection of the sky, depth-faded colour against the river bed, and rain
// ripples when the weather is wet.

global uniform float road_wetness;

uniform vec3 shallow_color : source_color = vec3(0.22, 0.32, 0.28);
uniform vec3 deep_color : source_color = vec3(0.05, 0.12, 0.14);
uniform float depth_fade = 2.5;
uniform vec2 flow = vec2(0.25, 0.04);
// Seamless wave normal map (assets/textures/water/water_normal.tres), scrolled
// in two layers of different size and direction so it never visibly repeats.
uniform sampler2D wave_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wave_tile = 8.0; // metres per repeat of the larger layer
uniform float wave_strength : hint_range(0.0, 2.0) = 0.6;
uniform sampler2D depth_texture : hint_depth_texture, filter_linear_mipmap;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = world_pos.xz / wave_tile;
	vec2 slope = texture(wave_normal, uv + flow * TIME * 0.1).xy * 2.0 - 1.0;
	slope += (texture(wave_normal, uv * 0.43 + vec2(0.37, 0.71) - flow.yx * TIME * 0.06).xy * 2.0 - 1.0) * 0.8;
	// Rain roughens the surface with a fine, fast layer.
	slope += (texture(wave_normal, uv * 3.7 + flow * TIME * 0.5).xy * 2.0 - 1.0) * road_wetness * 0.8;
	vec3 n_world = normalize(vec3(slope.x * wave_strength, 1.0, slope.y * wave_strength));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	float depth = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 world = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	world.xyz /= world.w;
	float water_depth = clamp((VERTEX.z - world.z) / depth_fade, 0.0, 1.0);

	ALBEDO = mix(shallow_color, deep_color, water_depth);
	ALPHA = mix(0.55, 0.95, water_depth);
	ROUGHNESS = 0.04;
	METALLIC = 0.0;
	SPECULAR = 0.6;
}
