shader_type spatial;
// Low-poly water, as cheap as a surface gets: opaque, two sine waves move
// the vertices, each triangle is shaded flat and mirrors the sky. No textures,
// no depth or screen reads, no blending. The mesh needs vertices to move
// (a subdivided PlaneMesh); waves are visual only, nothing collides with them.

global uniform float road_wetness;

uniform vec3 water_color : source_color = vec3(0.07, 0.17, 0.17);
uniform float wave_height = 0.12; // metres, each way
uniform float wave_length = 22.0; // metres; keep it above 3 triangles
uniform float wave_speed = 1.0;
// Waves die out between these distances (m, along x or z) from the mesh's
// centre, so a big plane can meet a flat one. (0, 0): waves everywhere.
uniform vec2 calm_edge = vec2(0.0, 0.0);

void vertex() {
	vec2 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	float k = 6.2832 / wave_length;
	float t = TIME * wave_speed;
	float wave = sin(dot(p, vec2(0.8, 0.6)) * k + t * 1.1)
			+ 0.6 * sin(dot(p, vec2(-0.45, 0.89)) * k * 1.7 + t * 1.7);
	float calm = calm_edge.y > 0.0 ? 1.0 - smoothstep(calm_edge.x, calm_edge.y, max(abs(VERTEX.x), abs(VERTEX.z))) : 1.0;
	// Rain makes it a little choppier.
	VERTEX.y += wave * wave_height * calm * (1.0 + 0.5 * road_wetness);
}

void fragment() {
	// One normal per triangle: the facets are the look.
	NORMAL = normalize(cross(dFdy(VERTEX), dFdx(VERTEX)));
	ALBEDO = water_color;
	ROUGHNESS = 0.12;
	METALLIC = 0.6;
	SPECULAR = 0.5;
}
