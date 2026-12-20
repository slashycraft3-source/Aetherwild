shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;
// Textured, alpha-cut leaf / needle cards.
// Lighting trick: card normals are replaced by a soft "crown" normal (radial from the crown centre), so a pile of
// flat cards shades like a rounded volume. Wind: slow sway weighted by height + fast flutter.

uniform sampler2D card_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 crown_center = vec3(0.0, 5.2, 0.0);
uniform float vertical_follow = 0.0;   // 1.0: use the vertex's own height as centre (conifers)
uniform float up_bias = 0.0;
uniform float tree_height = 8.0;
uniform float wind_strength = 0.16;
uniform float wind_speed = 1.3;
global uniform vec2 g_wind;   // m/s, from the weather system
global uniform float g_wet;
uniform float scissor = 0.5;
uniform float translucency = 0.35;

varying float v_var;
varying vec3 v_nrm_view;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float ws = length(g_wind);
	vec2 wd = ws > 0.01 ? g_wind / ws : vec2(1.0, 0.0);
	float ph = dot(wp.xz, vec2(0.35, 0.27));
	float spd = wind_speed * (0.7 + ws * 0.09);
	float gust = sin(TIME * spd + ph) * 0.6 + sin(TIME * spd * 2.3 + ph * 1.7) * 0.4;
	float h = clamp(VERTEX.y / tree_height, 0.0, 1.0);
	// steady lean downwind + oscillation; both grow with wind speed
	VERTEX.xz += wd * (ws * 0.012 + gust * wind_strength * (0.35 + ws * 0.18)) * h * h;
	VERTEX.y += sin(TIME * 5.0 + VERTEX.x * 4.0 + VERTEX.z * 6.0) * 0.025 * h;
	v_var = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
	vec3 c = vec3(crown_center.x, mix(crown_center.y, VERTEX.y, vertical_follow), crown_center.z);
	vec3 d = VERTEX - c;
	d.y += up_bias;
	v_nrm_view = normalize((MODELVIEW_NORMAL_MATRIX * normalize(d)));
}

void fragment() {
	vec4 t = texture(card_tex, UV);
	if (t.a < scissor) { discard; }
	ALPHA_SCISSOR_THRESHOLD = scissor;
	vec3 col = t.rgb * tint * (0.82 + 0.36 * v_var);
	col *= 1.0 - 0.28 * g_wet;
	ALBEDO = col;
	ROUGHNESS = mix(0.8, 0.5, g_wet);
	SPECULAR = 0.2;
	NORMAL = normalize(v_nrm_view);
	BACKLIGHT = col * translucency;
}
