shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Procedural PBR-ish terrain: weights from slope / height / moisture, detail + normals from noise textures.
// Approximation: world-space top-down UVs (stretches on cliffs; rock gets extra low-frequency variation to hide it).

uniform sampler2D noise_low : repeat_enable, filter_linear_mipmap;
uniform sampler2D noise_hi : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D nrm_hi : repeat_enable, filter_linear_mipmap_anisotropic;
uniform float water_level = 2.0;
uniform float snow_line = 62.0;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;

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
	float nh = texture(noise_hi, p * 0.35).r;
	float nh2 = texture(noise_hi, p * 0.11 + vec2(0.37, 0.71)).r;
	float fine = mix(nh, nh2, 0.5);
	float moist = v_mf.x;

	float sand_w = 1.0 - smoothstep(water_level + 0.5 + nm * 0.8, water_level + 1.8 + nm * 1.2, w_pos.y);
	float rock_w = smoothstep(0.2, 0.4, slope + (nm - 0.5) * 0.2 + (fine - 0.5) * 0.06);
	float snow_w = smoothstep(snow_line, snow_line + 10.0, w_pos.y + (nm - 0.5) * 14.0) * (1.0 - smoothstep(0.35, 0.55, slope));
	float mud_w = (1.0 - smoothstep(water_level + 1.0, water_level + 3.2, w_pos.y)) * smoothstep(0.5, 0.8, moist) * (1.0 - sand_w);

	vec3 grass_wet = vec3(0.10, 0.24, 0.05);
	vec3 grass_dry = vec3(0.34, 0.38, 0.13);
	vec3 grass = mix(grass_dry, grass_wet, smoothstep(0.25, 0.7, moist + (nl - 0.5) * 0.5));
	grass *= 0.7 + 0.6 * fine;
	grass = mix(grass, grass * vec3(1.25, 1.1, 0.7), smoothstep(0.6, 0.85, nm));
	vec3 rock = mix(vec3(0.29, 0.28, 0.26), vec3(0.50, 0.47, 0.43), nm) * (0.65 + 0.7 * fine);
	rock *= 0.85 + 0.25 * (0.5 + 0.5 * sin(w_pos.y * 2.2 + nl * 9.0));
	vec3 sand = vec3(0.74, 0.66, 0.48) * (0.85 + 0.3 * fine);
	vec3 mud = vec3(0.17, 0.12, 0.08) * (0.8 + 0.4 * fine);
	vec3 snow = vec3(0.92, 0.94, 0.97);

	vec3 col = grass;
	col = mix(col, mud, mud_w);
	col = mix(col, sand, sand_w);
	col = mix(col, rock, rock_w);
	col = mix(col, snow, snow_w);
	col *= 1.0 - 0.45 * wetness;
	ALBEDO = col;

	float rough = mix(0.93, 0.86, rock_w);
	rough = mix(rough, 0.95, sand_w);
	rough = mix(rough, 0.5, snow_w);
	rough = mix(rough, 0.3, wetness * (1.0 - snow_w));
	ROUGHNESS = rough;
	SPECULAR = 0.35;

	vec3 t1 = texture(nrm_hi, p * 0.35).xyz * 2.0 - 1.0;
	vec3 t2 = texture(nrm_hi, p * 0.09 + vec2(0.2, 0.6)).xyz * 2.0 - 1.0;
	float k = mix(0.7, 1.3, rock_w) * 0.6;
	vec3 Nw = normalize(N + vec3(t1.x + t2.x * 0.7, 0.0, t1.y + t2.y * 0.7) * k);
	NORMAL = normalize((VIEW_MATRIX * vec4(Nw, 0.0)).xyz);
}
