shader_type particles;
// Rain, splash rings and splash jets, all as GPU particles that collide with the TERRAIN (and sea level) by
// looking the ground height up in a heightmap texture (R32F, the water simulation's bed grid, bilinear by hand).
// Not collided: tree canopies, rocks, roofs (rain falls through them).
// mode 0 = rain drops (spawn 13 m above local ground, die on impact), 1 = splash rings, 2 = splash jets.
uniform int mode = 0;
uniform sampler2D height_tex : filter_nearest, repeat_disable;
uniform vec2 h_origin = vec2(0.0);
uniform float h_cell = 3.0;
uniform float h_n = 0.0;                 // 0 = no heightmap yet -> flat fallback
uniform float fallback_ground = 0.0;
uniform float water_level = 2.0;
uniform vec3 wind = vec3(0.0);           // horizontal drift, m/s (x, 0, z)
uniform float radius = 15.0;             // half-size of the area around the player that is filled

uint hash(uint x) {
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = ((x >> uint(16)) ^ x) * uint(73244475);
	x = (x >> uint(16)) ^ x;
	return x;
}
float rand_from_seed(inout uint seed) {
	int k;
	int s = int(seed);
	if (s == 0) { s = 305420679; }
	k = s / 127773;
	s = 16807 * (s - k * 127773) - 2836 * k;
	if (s < 0) { s += 2147483647; }
	seed = uint(s);
	return float(seed % uint(65536)) / 65535.0;
}

float ground_h(vec2 p) {
	float g = fallback_ground;
	if (h_n >= 1.0) {
		vec2 c = (p - h_origin) / h_cell - 0.5;
		vec2 ci = floor(c);
		vec2 f = c - ci;
		float mx = h_n - 1.0;
		vec2 g0 = clamp(ci, vec2(0.0), vec2(mx));
		vec2 g1 = clamp(ci + 1.0, vec2(0.0), vec2(mx));
		float a = texelFetch(height_tex, ivec2(g0), 0).r;
		float b = texelFetch(height_tex, ivec2(vec2(g1.x, g0.y)), 0).r;
		float cc = texelFetch(height_tex, ivec2(vec2(g0.x, g1.y)), 0).r;
		float d = texelFetch(height_tex, ivec2(g1), 0).r;
		g = mix(mix(a, b, f.x), mix(cc, d, f.x), f.y);
	}
	return max(g, water_level);
}

void start() {
	uint seed = hash(NUMBER + uint(1)) ^ RANDOM_SEED;
	float r1 = rand_from_seed(seed);
	float r2 = rand_from_seed(seed);
	float r3 = rand_from_seed(seed);
	float r4 = rand_from_seed(seed);
	vec3 center = EMISSION_TRANSFORM[3].xyz;
	float rad = (mode == 0) ? radius : radius * 0.6;
	vec2 wxz = center.xz + (vec2(r1, r2) * 2.0 - 1.0) * rad;
	float g = ground_h(wxz);
	vec3 wpos;
	if (mode == 0) {
		wpos = vec3(wxz.x, g + 13.0, wxz.y);
		VELOCITY = vec3(wind.x * 0.8, -(11.0 + 3.0 * r3), wind.z * 0.8);
	} else if (mode == 1) {
		wpos = vec3(wxz.x, g + 0.03, wxz.y);
		VELOCITY = vec3(0.0);
	} else {
		wpos = vec3(wxz.x, g + 0.03, wxz.y);
		VELOCITY = vec3((r3 - 0.5) * 1.2, 1.1 + 1.4 * r4, (r4 - 0.5) * 1.2);
	}
	TRANSFORM = mat4(vec4(1.0, 0.0, 0.0, 0.0), vec4(0.0, 1.0, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(wpos, 1.0));
	CUSTOM = vec4(r3, 0.0, 0.0, 0.0);      // y = age 0..1, x = per-particle random
	ACTIVE = true;
}

void process() {
	CUSTOM.y += DELTA / LIFETIME;
	vec3 p = TRANSFORM[3].xyz;
	if (mode == 0) {
		if (p.y <= ground_h(p.xz) + 0.02) { ACTIVE = false; }
	} else if (mode == 2) {
		VELOCITY.y -= 9.81 * DELTA;
		if (CUSTOM.y >= 1.0 || p.y < ground_h(p.xz)) { ACTIVE = false; }
	} else {
		if (CUSTOM.y >= 1.0) { ACTIVE = false; }
	}
}
