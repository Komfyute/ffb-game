shader_type spatial;
render_mode cull_disabled;
// Leaves and tree impostors: alpha-clipped cards with light passing through
// them (backlight), a little colour variation per tree, and wind that sways
// the crown more the higher and further from the trunk a leaf is.

global uniform float snow_cover;

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform float alpha_cutoff : hint_range(0.0, 1.0) = 0.45;
uniform float roughness : hint_range(0.0, 1.0) = 0.75;
uniform vec3 backlight_color : source_color = vec3(0.35, 0.42, 0.18);
// Per-tree hue/brightness variation, by instance position.
uniform float variation : hint_range(0.0, 0.5) = 0.15;
// Wind: sway amplitude (m at the top of a 10 m tree) and gust speed.
uniform float wind_strength = 0.12;
uniform float wind_speed = 0.8;
uniform vec2 wind_direction = vec2(0.8, 0.6);
// Impostors face sideways: light them as if their normal pointed up.
uniform bool impostor = false;
// Crown shape (model space) for self-shading: leaves deep inside the crown and
// on its underside see little sky. Set per tree from its bounds.
uniform float crown_center_y = 7.0;
uniform float crown_radius = 4.0;
uniform float crown_occlusion : hint_range(0.0, 1.0) = 0.6;
// Ground cover sinks under lying snow (0 = trees, 1 = grass).
uniform float snow_burial : hint_range(0.0, 1.0) = 0.0;

varying float tree_variation;
varying float canopy_ao;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	// Self-shading from the rest position (before wind).
	vec3 rel = VERTEX - vec3(0.0, crown_center_y, 0.0);
	float depth_in = impostor ? length(rel.xy) / crown_radius : length(rel) / crown_radius;
	float underside = smoothstep(-crown_radius, crown_radius * 0.6, rel.y);
	canopy_ao = mix(1.0 - crown_occlusion, 1.0, clamp(depth_in, 0.0, 1.0)) * mix(0.65, 1.0, underside);
	tree_variation = hash(origin.xz) * 2.0 - 1.0;
	float height = max(VERTEX.y, 0.0);
	float reach = length(VERTEX.xz);
	float phase = dot(origin.xz, vec2(0.05, 0.07));
	float gust = sin(TIME * wind_speed + phase) * 0.6 + sin(TIME * wind_speed * 2.3 + phase * 1.7) * 0.4;
	float flutter = sin(TIME * 5.0 + dot(VERTEX, vec3(3.1, 2.3, 4.7))) * 0.03;
	float bend = wind_strength * pow(height / 10.0, 1.5) * (1.0 + reach * 0.05);
	VERTEX.xz += normalize(wind_direction) * (gust * bend) + vec2(flutter) * min(reach, 2.0) * 0.5;
	VERTEX.y *= 1.0 - clamp(snow_cover, 0.0, 1.0) * snow_burial;
}

void fragment() {
	// Impostor and grass cards are lit as if facing up, like the ground they
	// stand on. Set here rather than in vertex(): with cull_disabled Godot
	// flips the normal of back faces before fragment() runs, which would turn
	// "up" into "down" (unlit, nearly black) on every card seen from behind.
	if (impostor) {
		NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	}
	vec4 tex = texture(albedo_texture, UV);
	vec3 col = tex.rgb * tint;
	col *= 1.0 + tree_variation * variation;
	col.r *= 1.0 + tree_variation * variation * 0.5;
	// Snow dusting on upward-facing leaves.
	// Impostors light as if facing up; their dusting is the crown average instead.
	float up = impostor ? 0.35 : clamp((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y, 0.0, 1.0);
	col = mix(col, vec3(0.88, 0.9, 0.93), clamp(snow_cover * up * 1.2, 0.0, 0.8));
	ALBEDO = col * canopy_ao;
	ALPHA = tex.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cutoff;
	// Cards with up-facing normals are seen edge-on from the road; their
	// Fresnel reflection of the sky would wash them out, so they stay matte.
	ROUGHNESS = impostor ? 1.0 : roughness;
	SPECULAR = impostor ? 0.0 : 0.3;
	BACKLIGHT = backlight_color * canopy_ao * (1.0 - snow_cover * 0.5);
}
