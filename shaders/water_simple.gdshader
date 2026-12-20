shader_type spatial;
render_mode specular_schlick_ggx, depth_draw_opaque;
#include "res://shaders/ripples.gdshaderinc"
// Cheap sea / lake surface for Low + Medium: no depth or screen texture reads (those force extra
// full-screen copies on mobile). Opaque colour + animated normals + sky reflection + rain ripples.
// Not implemented here: shoreline foam, refraction.
global uniform vec2 g_wind;
global uniform float g_rain;

uniform sampler2D normal_a : repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_b : repeat_enable, filter_linear_mipmap;
uniform vec3 shallow_color : source_color = vec3(0.09, 0.42, 0.44);
uniform vec3 deep_color : source_color = vec3(0.02, 0.10, 0.17);
uniform float wave_speed = 0.035;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = w_pos.xz;
	float ws = length(g_wind);
	vec2 wd = ws > 0.01 ? g_wind / ws : vec2(1.0, 0.3);
	vec2 t = TIME * wd * wave_speed * (0.6 + ws * 0.15);
	vec3 n1 = texture(normal_a, uv * 0.045 + t).xyz;
	vec3 n2 = texture(normal_b, uv * 0.13 - t * 1.4 + vec2(0.37)).xyz;
	vec2 nxy = ((n1.xy - 0.5) * 2.0 + (n2.xy - 0.5) * 1.2) * (0.55 + ws * 0.09);
	nxy += rain_ripples(uv, TIME, g_rain) * g_rain * 0.45;
	vec3 nm = normalize(vec3(nxy, 1.0));
	NORMAL_MAP = vec3(nm.xy * 0.5 + 0.5, nm.z * 0.5 + 0.5);
	NORMAL_MAP_DEPTH = 0.9;
	ALBEDO = mix(shallow_color, deep_color, 0.65);
	ROUGHNESS = 0.05;
	SPECULAR = 0.6;
}
