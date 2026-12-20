shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// Grass clump cards (3 crossed quads per instance), alpha-cut texture, wind sway weighted by blade height.
// Normals are forced upward so grass shades like the ground beneath it (avoids dark flat cards).

uniform sampler2D card_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 dry_tint : source_color = vec3(1.15, 1.0, 0.7);
uniform float wind_strength = 0.22;
uniform float wind_speed = 1.8;
global uniform vec2 g_wind;
global uniform float g_wet;

float h_fade(float uvy) {
	return clamp(1.0 - uvy, 0.0, 1.0) * 0.8 + 0.2;
}

varying float v_var;
varying float v_dry;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float ws = length(g_wind);
	vec2 wd = ws > 0.01 ? g_wind / ws : vec2(1.0, 0.0);
	float ph = dot(wp.xz, vec2(0.6, 0.45));
	float spd = wind_speed * (0.7 + ws * 0.09);
	float gust = sin(TIME * spd + ph) * 0.6 + sin(TIME * spd * 2.7 + ph * 1.9) * 0.4;
	float h = 1.0 - UV.y;
	VERTEX.xz += wd * (ws * 0.02 + gust * wind_strength * (0.35 + ws * 0.18)) * h * h;
	v_var = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
	v_dry = smoothstep(0.55, 0.9, fract(sin(dot(floor(MODEL_MATRIX[3].xz * 0.08), vec2(7.13, 41.7))) * 9137.31));
}

void fragment() {
	vec4 t = texture(card_tex, UV);
	if (t.a < 0.5) { discard; }
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	vec3 col = t.rgb * mix(vec3(1.0), dry_tint, v_dry) * (0.62 + 0.4 * v_var);
	col *= mix(0.55, 1.0, h_fade(UV.y));
	col *= 1.0 - 0.3 * g_wet;
	ALBEDO = col;
	ROUGHNESS = 0.85;
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	BACKLIGHT = col * 0.3;
}
