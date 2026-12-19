shader_type spatial;
render_mode diffuse_burley;
// Tree leaves/needles: wind sway (stronger higher up) and per-tree colour variation.

uniform vec3 albedo : source_color = vec3(0.12, 0.30, 0.08);
uniform float wind_strength = 0.14;
uniform vec2 wind_dir = vec2(1.0, 0.3);
uniform float wind_speed = 1.4;
uniform float tree_height = 8.0;

varying float v_var;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float ph = dot(wp.xz, vec2(0.35, 0.27));
	float gust = sin(TIME * wind_speed + ph) * 0.6 + sin(TIME * wind_speed * 2.3 + ph * 1.7) * 0.4;
	float h = clamp(VERTEX.y / tree_height, 0.0, 1.0);
	VERTEX.xz += wind_dir * gust * wind_strength * h * h;
	v_var = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	ALBEDO = albedo * (0.8 + 0.4 * v_var);
	ROUGHNESS = 0.78;
	BACKLIGHT = ALBEDO * 0.25;
}
