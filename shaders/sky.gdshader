shader_type sky;
// Gradient sky + sun disc + scrolling cloud layer + stars. Clouds/stars are drawn only in the
// visible pass (not the radiance cubemap) so reflections stay cheap.

uniform sampler2D cloud_noise : repeat_enable, filter_linear_mipmap;
uniform vec3 top_color : source_color = vec3(0.25, 0.48, 0.85);
uniform vec3 horizon_color : source_color = vec3(0.62, 0.72, 0.85);
uniform vec3 ground_color : source_color = vec3(0.30, 0.32, 0.30);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.5;
uniform float cloud_dark : hint_range(0.0, 1.0) = 0.0;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float cloud_detail = 1.0;   // 0 = skip the second noise octave (Low preset)
uniform vec2 cloud_wind = vec2(0.012, 0.004);

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void sky() {
	vec3 dir = EYEDIR;
	float h = clamp(dir.y, 0.0, 1.0);
	vec3 col = mix(horizon_color, top_color, pow(h, 0.55));
	if (dir.y < 0.0) {
		col = mix(horizon_color, ground_color, smoothstep(0.0, 0.15, -dir.y));
	}
	float sd = max(dot(dir, LIGHT0_DIRECTION), 0.0);
	vec3 sun_col = LIGHT0_COLOR * LIGHT0_ENERGY;
	col += sun_col * pow(sd, 48.0) * 0.18;
	col += sun_col * smoothstep(0.99965, 0.99985, sd) * 6.0;

	if (!AT_CUBEMAP_PASS) {
		if (night > 0.01 && dir.y > 0.0) {
			vec3 q = floor(dir * 220.0);
			float s = hash21(q.xz + q.y * 17.0);
			col += vec3(step(0.9985, s)) * night * smoothstep(0.0, 0.2, dir.y);
		}
		if (dir.y > 0.01) {
			vec2 uv = dir.xz / (dir.y + 0.12) * 0.55 + cloud_wind * TIME;
			float c1 = texture(cloud_noise, uv).r;
			float c = c1;
			if (cloud_detail > 0.5) {
				c = c1 * 0.7 + texture(cloud_noise, uv * 2.7 + vec2(0.31, 0.77)).r * 0.3;
			}
			float cov = smoothstep(1.0 - cloud_cover, 1.0 - cloud_cover + 0.22, c);
			float lit = pow(sd, 3.0) * 0.8;
			vec3 bright = mix(vec3(1.0), sun_col * 0.9 + vec3(0.25), 0.35) * (0.75 + 0.6 * lit);
			vec3 dark = vec3(0.32, 0.36, 0.42);
			vec3 ccol = mix(bright, dark, clamp(cloud_dark + (1.0 - c) * 0.25, 0.0, 1.0));
			ccol *= mix(1.0, 0.08, night);
			col = mix(col, ccol, cov * smoothstep(0.01, 0.2, dir.y));
		}
	}
	COLOR = col;
}
