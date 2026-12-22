shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;
// Rocks (triplanar) and bark (UV + tangent normal map) that react to the weather: they darken and gloss up as the
// global wetness (g_wet) rises; upward-facing surfaces get wetter (water collects there).
global uniform float g_wet;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float normal_scale = 1.0;
uniform float roughness_dry = 0.9;
uniform float roughness_wet = 0.3;
uniform float wet_darken = 0.38;
uniform bool triplanar = false;
uniform float tri_scale = 0.35;
uniform float tri_sharp = 4.0;

varying vec3 v_pos;
varying vec3 v_nrm;
varying float v_up;

void vertex() {
	v_pos = VERTEX;
	v_nrm = NORMAL;
	v_up = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz).y;
}

void fragment() {
	vec3 col;
	if (triplanar) {
		vec3 n = normalize(v_nrm);
		vec3 w = pow(abs(n), vec3(tri_sharp));
		w /= (w.x + w.y + w.z);
		vec2 ux = v_pos.zy * tri_scale;
		vec2 uy = v_pos.xz * tri_scale;
		vec2 uz = v_pos.xy * tri_scale;
		col = texture(albedo_tex, ux).rgb * w.x + texture(albedo_tex, uy).rgb * w.y + texture(albedo_tex, uz).rgb * w.z;
		vec3 tx = texture(normal_tex, ux).xyz * 2.0 - 1.0;
		vec3 ty = texture(normal_tex, uy).xyz * 2.0 - 1.0;
		vec3 tz = texture(normal_tex, uz).xyz * 2.0 - 1.0;
		// UDN blend: tangent-plane offsets of each projection, in object space
		vec3 pert = vec3(0.0, tx.y, tx.x) * w.x + vec3(ty.x, 0.0, ty.y) * w.y + vec3(tz.x, tz.y, 0.0) * w.z;
		vec3 no = normalize(n + pert * normal_scale);
		NORMAL = normalize((VIEW_MATRIX * vec4(normalize(mat3(MODEL_MATRIX) * no), 0.0)).xyz);
	} else {
		col = texture(albedo_tex, UV).rgb;
		NORMAL_MAP = texture(normal_tex, UV).xyz;
		NORMAL_MAP_DEPTH = normal_scale;
	}
	float wet = clamp(g_wet * (0.65 + 0.35 * clamp(v_up, 0.0, 1.0)), 0.0, 1.0);
	ALBEDO = col * (1.0 - wet_darken * wet);
	ROUGHNESS = mix(roughness_dry, roughness_wet, wet);
	SPECULAR = mix(0.5, 0.75, wet);
}
