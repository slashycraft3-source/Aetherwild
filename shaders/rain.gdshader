shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix, shadows_disabled, fog_disabled;
// Rain streaks: vertical (Y-axis) billboards, one per particle. Brightness follows the light level.
uniform float light_level : hint_range(0.0, 1.0) = 1.0;
uniform float alpha = 0.22;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], MODEL_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	float edge = 1.0 - abs(UV.x - 0.5) * 2.0;
	float along = smoothstep(0.0, 0.25, UV.y) * (1.0 - smoothstep(0.7, 1.0, UV.y));
	float near_fade = smoothstep(0.4, 2.5, length(VERTEX));   // no streaks right in front of the lens
	ALBEDO = vec3(0.72, 0.78, 0.88) * (0.25 + 0.75 * light_level);
	ALPHA = alpha * edge * along * near_fade;
}
