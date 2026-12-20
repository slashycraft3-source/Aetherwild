shader_type spatial;
render_mode specular_schlick_ggx, depth_draw_opaque;
#include "res://shaders/ripples.gdshaderinc"
// Sea / lake surface (High + Ultra presets): animated normals, depth colour, Fresnel via sky reflection,
// shoreline foam, screen-space refraction, wind-driven wave strength, rain ripples.
// Reads depth + screen textures (extra full-screen copies) - Low/Medium use water_simple.gdshader instead.
// Not implemented: vertex displacement waves, caustics.
global uniform vec2 g_wind;
global uniform float g_rain;

uniform sampler2D normal_a : repeat_enable, filter_linear_mipmap;
uniform sampler2D normal_b : repeat_enable, filter_linear_mipmap;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear_mipmap;
uniform vec3 shallow_color : source_color = vec3(0.09, 0.42, 0.44);
uniform vec3 deep_color : source_color = vec3(0.02, 0.10, 0.17);
uniform float wave_speed = 0.035;
uniform float foam_width = 0.9;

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

	float d = texture(depth_tex, SCREEN_UV).x;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, d);
	vec4 view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	view.xyz /= view.w;
	float depth_m = max(-view.z + VERTEX.z, 0.0);

	float deep_t = 1.0 - exp(-depth_m * 0.22);
	vec3 col = mix(shallow_color, deep_color, deep_t);
	float foam_noise = texture(normal_a, uv * 0.3 + t * 2.0).z * 0.5 + texture(normal_b, uv * 0.17 - t).x * 0.5;
	float foam = smoothstep(foam_width, 0.0, depth_m) * smoothstep(0.25, 0.8, foam_noise + (foam_width - depth_m) * 0.25);
	col = mix(col, vec3(0.95), clamp(foam, 0.0, 1.0));

	// Refraction: sample the already-rendered scene with a normal-driven offset; fade it out with depth.
	float opacity = clamp(0.25 + (1.0 - exp(-depth_m * 0.9)) * 0.7 + foam, 0.0, 1.0);
	vec2 off = nm.xy * 0.035 * (1.0 - exp(-depth_m * 0.7));
	vec3 refr = textureLod(screen_tex, SCREEN_UV + off, 0.0).rgb;
	refr *= mix(vec3(1.0), vec3(0.55, 0.8, 0.85), clamp(depth_m * 0.25, 0.0, 1.0));
	ALBEDO = col * opacity;
	EMISSION = refr * (1.0 - opacity);
	ALPHA = 1.0;
	ROUGHNESS = mix(0.04, 0.5, foam);
	SPECULAR = 0.6;
	METALLIC = 0.0;
}
