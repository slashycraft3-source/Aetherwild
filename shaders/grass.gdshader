shader_type spatial;
render_mode cull_disabled, diffuse_burley;
// Grass tufts (instanced). UV.y: 0 at root, 1 at tip.

uniform vec3 base_color : source_color = vec3(0.13, 0.26, 0.07);
uniform vec3 tip_color : source_color = vec3(0.42, 0.55, 0.19);
uniform float wind_strength = 0.28;
uniform vec2 wind_dir = vec2(1.0, 0.3);
uniform float wind_speed = 1.8;

varying float v_var;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float ph = dot(wp.xz, vec2(0.6, 0.45));
	float gust = sin(TIME * wind_speed + ph) * 0.6 + sin(TIME * wind_speed * 2.7 + ph * 1.9) * 0.4;
	VERTEX.xz += wind_dir * gust * wind_strength * UV.y * UV.y;
	v_var = fract(sin(dot(MODEL_MATRIX[3].xz, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	ALBEDO = mix(base_color, tip_color, UV.y) * (0.75 + 0.5 * v_var);
	ROUGHNESS = 0.85;
	BACKLIGHT = ALBEDO * 0.3;
}
