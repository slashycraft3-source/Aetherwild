// Rain ripples: expanding rings on random points of a jittered grid. Returns a horizontal normal offset.
// `intensity` 0..1 sets how many cells are active. Two grid scales so rings overlap irregularly.
vec2 rain_ripples(vec2 p, float t, float intensity) {
	vec2 acc = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		float sc = (k == 0) ? 2.3 : 3.9;
		vec2 q = p * sc + float(k) * 17.3;
		vec2 id = floor(q);
		vec2 f = fract(q);
		float h1 = fract(sin(dot(id, vec2(127.1, 311.7))) * 43758.5453);
		float h2 = fract(sin(dot(id, vec2(269.5, 183.3))) * 43758.5453);
		float h3 = fract(sin(dot(id, vec2(419.2, 371.9))) * 43758.5453);
		vec2 c = vec2(0.25) + vec2(h1, h2) * 0.5;
		float age = fract(t * (0.55 + 0.5 * h3) + h1 * 7.0);
		vec2 dv = f - c;
		float r = length(dv);
		float ring = age * 0.42;
		float env = exp(-pow((r - ring) / 0.03, 2.0)) * (1.0 - age) * (1.0 - age);
		float on = step(h3, intensity);
		acc += dv / (r + 1e-4) * env * on * cos((r - ring) * 60.0);
	}
	return acc;
}
