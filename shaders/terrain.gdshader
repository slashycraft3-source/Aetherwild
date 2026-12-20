shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
#include "res://shaders/ripples.gdshaderinc"
// Procedural PBR-ish terrain: weights from slope / height / moisture, detail + normals from noise textures.
// Weather: global wetness darkens/glosses the ground; the water simulation texture (sim_tex) adds soil
// moisture, standing water / puddles and moving runoff; rain adds ripples on standing water.
// Far chunks set `detail` = 0 (per-instance) and skip the fine-detail texture reads.
// Approximation: world-space top-down UVs (stretches on cliffs; rock gets extra low-frequency variation to hide it).

global uniform float g_wet;
global uniform float g_rain;

uniform sampler2D noise_low : repeat_enable, filter_linear_mipmap;
uniform sampler2D noise_hi : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D nrm_hi : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D sim_tex : repeat_disable, filter_linear;   // R depth/0.6m, GB velocity, A soil
uniform vec2 sim_origin = vec2(0.0);
uniform float sim_extent = 0.0;                              // 0 = no simulation data yet
uniform float water_level = 2.0;
uniform float snow_line = 62.0;
instance uniform float detail = 1.0;

varying vec3 w_pos;
varying vec3 w_nrm;
varying vec2 v_mf;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_mf = COLOR.rg;
}

void fragment() {
	vec3 N = normalize(w_nrm);
	float slope = 1.0 - N.y;
	vec2 p = w_pos.xz;
	float nl = texture(noise_low, p * 0.004).r;
	float nm = texture(noise_low, p * 0.031 + vec2(0.5)).r;
	float fine = 0.5;
	float nh = 0.5;
	if (detail > 0.5) {
		nh = texture(noise_hi, p * 0.35).r;
		float nh2 = texture(noise_hi, p * 0.11 + vec2(0.37, 0.71)).r;
		fine = mix(nh, nh2, 0.5);
	}
	float moist = v_mf.x;

	float sand_w = 1.0 - smoothstep(water_level + 0.5 + nm * 0.8, water_level + 1.8 + nm * 1.2, w_pos.y);
	float rock_w = smoothstep(0.2, 0.4, slope + (nm - 0.5) * 0.2 + (fine - 0.5) * 0.06);
	float snow_w = smoothstep(snow_line, snow_line + 10.0, w_pos.y + (nm - 0.5) * 14.0) * (1.0 - smoothstep(0.35, 0.55, slope));
	float mud_w = (1.0 - smoothstep(water_level + 1.0, water_level + 3.2, w_pos.y)) * smoothstep(0.5, 0.8, moist) * (1.0 - sand_w);

	// --- water simulation lookup
	float depth = 0.0;
	float soil = 0.0;
	vec2 vel = vec2(0.0);
	if (sim_extent > 0.0) {
		vec2 suv = (p - sim_origin) / sim_extent;
		float inside = step(0.0, suv.x) * step(suv.x, 1.0) * step(0.0, suv.y) * step(suv.y, 1.0);
		// fade out near the window edge so the boundary is not visible
		vec2 e = min(suv, 1.0 - suv);
		inside *= smoothstep(0.0, 0.06, min(e.x, e.y));
		vec4 s = texture(sim_tex, clamp(suv, vec2(0.001), vec2(0.999)));
		depth = s.r * 0.6 * inside;
		vel = (s.gb - 0.5) * 6.0 * inside;
		soil = s.a * inside;
	}
	float wet = clamp(g_wet * 0.8 + soil * 0.6, 0.0, 1.0);

	vec3 grass_wet = vec3(0.10, 0.24, 0.05);
	vec3 grass_dry = vec3(0.34, 0.38, 0.13);
	vec3 grass = mix(grass_dry, grass_wet, smoothstep(0.25, 0.7, moist + (nl - 0.5) * 0.5));
	grass *= 0.7 + 0.6 * fine;
	grass = mix(grass, grass * vec3(1.25, 1.1, 0.7), smoothstep(0.6, 0.85, nm));
	vec3 rock = mix(vec3(0.29, 0.28, 0.26), vec3(0.50, 0.47, 0.43), nm) * (0.65 + 0.7 * fine);
	rock *= 0.85 + 0.25 * (0.5 + 0.5 * sin(w_pos.y * 2.2 + nl * 9.0));
	vec3 sand = vec3(0.50, 0.42, 0.29) * (0.85 + 0.3 * fine);
	vec3 mud = vec3(0.17, 0.12, 0.08) * (0.8 + 0.4 * fine);
	vec3 snow = vec3(0.92, 0.94, 0.97);

	vec3 col = grass;
	col = mix(col, mud, mud_w);
	col = mix(col, sand, sand_w);
	col = mix(col, rock, rock_w);
	col = mix(col, snow, snow_w);
	col *= 1.0 - 0.45 * wet * (1.0 - snow_w);

	float rough = mix(0.93, 0.86, rock_w);
	rough = mix(rough, 0.95, sand_w);
	rough = mix(rough, 0.5, snow_w);
	rough = mix(rough, 0.3, wet * (1.0 - snow_w));

	vec3 Nw = N;
	if (detail > 0.5) {
		vec3 t1 = texture(nrm_hi, p * 0.35).xyz * 2.0 - 1.0;
		vec3 t2 = texture(nrm_hi, p * 0.09 + vec2(0.2, 0.6)).xyz * 2.0 - 1.0;
		float k = mix(0.7, 1.3, rock_w) * 0.6;
		Nw = normalize(N + vec3(t1.x + t2.x * 0.7, 0.0, t1.y + t2.y * 0.7) * k);
	}

	// --- standing water / puddles / runoff film
	float film = smoothstep(0.004, 0.03, depth);        // water present
	if (film > 0.0 && detail > 0.5) {
		float speed = length(vel);
		vec2 flow = vel * TIME * 0.35;
		vec3 w1 = texture(nrm_hi, p * 0.9 - flow).xyz * 2.0 - 1.0;
		vec3 w2 = texture(nrm_hi, p * 1.7 + vec2(0.3) - flow * 1.6).xyz * 2.0 - 1.0;
		vec2 rip = rain_ripples(p, TIME, g_rain) * g_rain * 0.5;
		float calm = 1.0 - smoothstep(0.1, 0.6, speed);
		vec3 wn = normalize(vec3(N.x + (w1.x + w2.x * 0.6) * (0.04 + speed * 0.1) + rip.x * calm, N.y, N.z + (w1.y + w2.y * 0.6) * (0.04 + speed * 0.1) + rip.y * calm));
		Nw = normalize(mix(Nw, wn, film));
	} else if (film > 0.0) {
		Nw = normalize(mix(Nw, N, film));
	}
	float deep = smoothstep(0.02, 0.35, depth);
	vec3 water_col = mix(col * 0.55, vec3(0.05, 0.16, 0.18), deep);
	col = mix(col, water_col, film * 0.85);
	rough = mix(rough, 0.04, film);
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = mix(0.35, 0.6, film);
	NORMAL = normalize((VIEW_MATRIX * vec4(Nw, 0.0)).xyz);
}
