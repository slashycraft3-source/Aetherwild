shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
// Expanding ring where a raindrop hit the ground. INSTANCE_CUSTOM.y = age 0..1 (from rain_particles.gdshader).
uniform float light_level : hint_range(0.0, 1.0) = 1.0;
varying float v_age;
void vertex() {
	v_age = INSTANCE_CUSTOM.y;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float ring_r = 0.15 + 0.85 * sqrt(clamp(v_age, 0.0, 1.0));
	float ring = exp(-pow((r - ring_r) / 0.09, 2.0));
	ALBEDO = vec3(0.85, 0.9, 0.97) * (0.3 + 0.7 * light_level);
	ALPHA = ring * (1.0 - v_age) * (1.0 - v_age) * 0.38 * step(r, 1.0);
}
