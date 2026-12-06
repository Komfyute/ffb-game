shader_type spatial;
// Road Generator surfaces (lanes, shoulders, intersections).
//
// - Asphalt: tiled PBR textures in world space, so lanes, segments and
//   intersections join without seams; two noise scales break up the tiling.
// - Paint: lane_markings_mask (R = white, G = yellow) laid out like the
//   addon's road atlas (8 lane-type columns across UV.x, one tile =
//   uv_tile_m metres along UV.y). Paint is smoother and slightly raised in
//   tone, and wears off a little at random.
// - Wheel tracks: darker, polished strips at 1/4 and 3/4 of each lane.
// - Weather (global parameters set by WorldConditions): rain darkens the
//   asphalt, drops its roughness and fills low spots with puddles; snow
//   settles between the wheel tracks and on the shoulders first.

global uniform float road_wetness;
global uniform float road_snow;

group_uniforms asphalt;
uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
// Metres covered by one texture tile.
uniform float asphalt_tile_m = 4.0;
uniform vec3 asphalt_tint : source_color = vec3(0.86, 0.86, 0.88);
uniform float normal_strength : hint_range(0.0, 2.0) = 0.8;
// Large-scale variation (patching, age).
uniform float variation : hint_range(0.0, 0.5) = 0.18;

group_uniforms markings;
uniform sampler2D marking_mask : hint_default_black, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 white_paint : source_color = vec3(0.86, 0.86, 0.84);
uniform vec3 yellow_paint : source_color = vec3(0.92, 0.66, 0.12);
uniform float paint_roughness : hint_range(0.0, 1.0) = 0.55;
uniform float paint_wear : hint_range(0.0, 1.0) = 0.25;

group_uniforms wheel_tracks;
uniform float track_darkening : hint_range(0.0, 0.4) = 0.12;
uniform float track_polish : hint_range(0.0, 0.5) = 0.12;
// Circuit meshes (tools/marina_bay): the whole width is one lane and the
// rubbered racing line comes from the mesh: UV2.x = metres from the centre
// line, COLOR.r = racing line offset (0.5 + m / 20), COLOR.g = how much
// rubber lies there (braking zones and corners).
uniform bool racing_line = false;

group_uniforms snow;
uniform sampler2D snow_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D snow_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float snow_tile_m = 3.0;

varying vec3 world_pos;
varying vec3 world_normal;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
		mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	return vnoise(p) * 0.5 + vnoise(p * 2.03) * 0.3 + vnoise(p * 4.1) * 0.2;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Tangent-space normal from a world-XZ planar map, to view space.
vec3 planar_normal(vec3 ts, vec3 n, mat4 view) {
	vec3 t = normalize(cross(n, vec3(0.0, 0.0, 1.0)));
	vec3 b = cross(t, n);
	vec3 w = normalize(t * ts.x + b * -ts.y + n * ts.z);
	return normalize((view * vec4(w, 0.0)).xyz);
}

void fragment() {
	vec2 uv_w = world_pos.xz / asphalt_tile_m;
	// Rotate a second sample to hide repetition.
	vec2 uv_w2 = mat2(vec2(0.8, -0.6), vec2(0.6, 0.8)) * world_pos.xz / (asphalt_tile_m * 2.7);
	float blend = smoothstep(0.35, 0.65, vnoise(world_pos.xz * 0.05));
	// Sample a set only where it shows (blend is exactly 0 or 1 over much of
	// the road); explicit gradients keep the mip choice right inside branches.
	vec2 dx1 = dFdx(uv_w), dy1 = dFdy(uv_w), dx2 = dFdx(uv_w2), dy2 = dFdy(uv_w2);
	vec3 alb1 = vec3(0.0), alb2 = vec3(0.0);
	float rough1 = 0.0, rough2 = 0.0;
	vec2 nrm1 = vec2(0.0), nrm2 = vec2(0.0);
	if (blend < 1.0) {
		alb1 = textureGrad(asphalt_albedo, uv_w, dx1, dy1).rgb;
		rough1 = textureGrad(asphalt_roughness, uv_w, dx1, dy1).r;
		nrm1 = textureGrad(asphalt_normal, uv_w, dx1, dy1).rg;
	}
	if (blend > 0.0) {
		alb2 = textureGrad(asphalt_albedo, uv_w2, dx2, dy2).rgb;
		rough2 = textureGrad(asphalt_roughness, uv_w2, dx2, dy2).r;
		nrm2 = textureGrad(asphalt_normal, uv_w2, dx2, dy2).rg;
	}
	vec3 albedo = mix(alb1, alb2, blend) * asphalt_tint;
	float rough = mix(rough1, rough2, blend);
	// The normal maps are BC5 (RG only): x and y of the tangent-space normal.
	vec2 nts = (mix(nrm1, nrm2, blend) * 2.0 - 1.0) * normal_strength;

	float large = fbm(world_pos.xz * 0.04);
	albedo *= 1.0 - variation + 2.0 * variation * large;

	// Position across the lane (0..1) inside this lane-type column.
	float column = floor(UV.x * 8.0);
	float across = fract(UV.x * 8.0);
	bool lane = racing_line || (column >= 1.0 && column <= 6.0);
	float tracks = 0.0;
	if (racing_line) {
		float off = abs(UV2.x - (COLOR.r - 0.5) * 20.0);
		// Two wheel tracks 1.6 m apart, smeared wider where the cars slide.
		tracks = smoothstep(1.6, 0.3, abs(off - 0.8)) * COLOR.g;
		tracks *= 0.55 + 0.45 * vnoise(world_pos.xz * vec2(0.4, 0.4));
	} else if (lane) {
		tracks = smoothstep(0.12, 0.02, abs(across - 0.27)) + smoothstep(0.12, 0.02, abs(across - 0.73));
		tracks *= 0.6 + 0.4 * vnoise(world_pos.xz * 0.3);
	}
	albedo *= 1.0 - track_darkening * tracks;
	rough -= track_polish * tracks;

	// Paint.
	vec2 mask = texture(marking_mask, UV).rg;
	float paint = 0.0;
	if (mask.r + mask.g > 0.0) {
		float wear = smoothstep(0.35, 0.75, fbm(world_pos.xz * 1.7)) * paint_wear;
		paint = clamp((mask.r + mask.g) * (1.0 - wear), 0.0, 1.0);
	}
	vec3 paint_col = mask.g > mask.r ? yellow_paint : white_paint;
	albedo = mix(albedo, paint_col, paint);
	rough = mix(rough, paint_roughness, paint);
	nts *= 1.0 - paint * 0.7;

	// Rain: darker, glossier; puddles in low spots and along the tracks.
	float wet = clamp(road_wetness, 0.0, 1.0);
	float puddle = 0.0;
	if (wet > 0.4) {
		puddle = smoothstep(0.62, 0.7, fbm(world_pos.xz * 0.18) + tracks * 0.08) * smoothstep(0.4, 1.0, wet);
	}
	albedo *= mix(1.0, 0.55 + paint * 0.2, wet);
	rough = mix(rough, 0.12, wet * 0.85);
	rough = mix(rough, 0.02, puddle);
	nts *= 1.0 - max(wet * 0.5, puddle);
	albedo *= 1.0 - puddle * 0.15;

	// Snow: settles off the wheel tracks and on the shoulders first.
	float snow = clamp(road_snow, 0.0, 1.0);
	float settle = 0.0;
	vec2 snow_ts = vec2(0.0);
	if (snow > 0.0) {
		vec2 suv = world_pos.xz / snow_tile_m;
		float lane_bias = lane ? -tracks * 0.9 : 0.35;
		settle = clamp(snow * 1.5 - 0.5 + lane_bias + (fbm(world_pos.xz * 0.6) - 0.5) * 0.9, 0.0, 1.0);
		albedo = mix(albedo, texture(snow_albedo, suv).rgb, settle);
		rough = mix(rough, 0.6, settle);
		snow_ts = texture(snow_normal, suv).rg * 2.0 - 1.0;
		// Slush in the tracks: wet look.
		rough = mix(rough, 0.2, snow * tracks * (1.0 - settle));
		albedo *= mix(1.0, 0.7, snow * tracks * (1.0 - settle));
	}
	nts = mix(nts, snow_ts, settle);

	ALBEDO = albedo;
	ROUGHNESS = clamp(rough, 0.02, 1.0);
	SPECULAR = 0.1;
	// Bump depth: z = 0.2 * sqrt(1 + |xy|^2) is the tuned strength of these maps.
	NORMAL = planar_normal(normalize(vec3(nts, 0.2 * sqrt(1.0 + dot(nts, nts)))), normalize(world_normal), VIEW_MATRIX);
}
