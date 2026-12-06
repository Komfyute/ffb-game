shader_type spatial;
// Kerbs of the circuit (tools/marina_bay): red and white blocks along the
// track (UV.y = metres along, UV.x = 0 at the road edge .. 1 outside), worn
// paint and tyre rubber on the road-side edge, darker and glossy in the rain,
// snow settling on them like on the road.

global uniform float road_wetness;
global uniform float road_snow;

uniform vec3 red_paint : source_color = vec3(0.62, 0.06, 0.05);
uniform vec3 white_paint : source_color = vec3(0.82, 0.82, 0.8);
uniform float block_length = 1.5; // m per colour block
uniform sampler2D concrete_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_albedo : source_color, filter_linear_mipmap, repeat_enable;

varying vec3 world_pos;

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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float block = mod(floor(UV.y / block_length), 2.0);
	vec3 paint = mix(red_paint, white_paint, block);
	vec3 grain = texture(concrete_albedo, world_pos.xz * 0.5).rgb;
	// Paint worn through to the concrete in patches, most where wheels ride.
	float wear = smoothstep(0.55, 0.85, vnoise(world_pos.xz * 3.0) + (1.0 - UV.x) * 0.25);
	vec3 albedo = mix(paint * (0.85 + 0.3 * grain), grain * 0.7, wear * 0.6);
	float rubber = smoothstep(0.55, 0.0, UV.x) * (0.5 + 0.5 * vnoise(world_pos.xz * 0.7));
	albedo *= 1.0 - rubber * 0.45;
	float rough = mix(0.55, 0.75, wear);

	float wet = clamp(road_wetness, 0.0, 1.0);
	albedo *= mix(1.0, 0.7, wet);
	rough = mix(rough, 0.1, wet * 0.9); // painted kerbs get slippery when wet

	float snow = clamp(road_snow, 0.0, 1.0);
	if (snow > 0.0) { // with no snow, settle is always 0
		float settle = clamp(snow * 1.6 - 0.4 + (vnoise(world_pos.xz * 1.3) - 0.5) * 0.6, 0.0, 1.0);
		albedo = mix(albedo, texture(snow_albedo, world_pos.xz / 3.0).rgb, settle);
		rough = mix(rough, 0.6, settle);
	}

	ALBEDO = albedo;
	ROUGHNESS = rough;
	NORMAL_MAP = texture(concrete_normal, world_pos.xz * 0.5).rgb;
	NORMAL_MAP_DEPTH = 0.6 * (1.0 - wet * 0.6);
}
