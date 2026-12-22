shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
// Tiny droplet thrown up by a splash: camera-facing soft dot.
uniform float light_level : hint_range(0.0, 1.0) = 1.0;
varying float v_age;
void vertex() {
	v_age = INSTANCE_CUSTOM.y;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float r = length(UV * 2.0 - 1.0);
	ALBEDO = vec3(0.88, 0.93, 1.0) * (0.3 + 0.7 * light_level);
	ALPHA = smoothstep(1.0, 0.3, r) * (1.0 - v_age) * 0.55;
}
