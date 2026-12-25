// Lighting and fog are evaluated per VERTEX; fragment shaders mostly just read textures.
struct Globals {
    view_proj: mat4x4f,
    inv_view_proj: mat4x4f,
    cam: vec4f,       // xyz eye, w time
    sun: vec4f,       // xyz direction to sun, w fog density
    sky_top: vec4f,
    sky_hor: vec4f,
}
@group(0) @binding(0) var<uniform> g: Globals;
@group(0) @binding(1) var tex: texture_2d_array<f32>;
@group(0) @binding(2) var samp: sampler;

const BARK = 1; const ROCK = 4; const GROUND = 5; const SAND = 6; const GRASS = 7; const CLOUDS = 8;
const SUN_COLOR = vec3f(1.28, 1.10, 0.82);

fn ambient(ny: f32) -> vec3f {
    return mix(vec3f(0.30, 0.27, 0.21), vec3f(0.46, 0.56, 0.74), ny * 0.5 + 0.5);
}

// rgb = colour the haze adds, a = how much of the surface still shows
fn fog(world: vec3f) -> vec4f {
    let to = world - g.cam.xyz;
    let dist = length(to);
    let d = dist * g.sun.w;
    let keep = exp(-d * d);
    let glow = pow(max(dot(to / max(dist, 0.001), g.sun.xyz), 0.0), 6.0);
    let haze = mix(g.sky_hor.rgb, vec3f(0.96, 0.84, 0.64), glow * 0.6);
    return vec4f(haze * (1.0 - keep), keep);
}

// gentle filmic curve: deeper shadows, soft highlights
fn grade(c: vec3f) -> vec3f {
    let x = clamp(c, vec3f(0.0), vec3f(1.4));
    let s = x * x * (3.0 - 2.0 * min(x, vec3f(1.0)));
    return min(mix(x, s, 0.35), vec3f(1.0));
}

// ---------- terrain ----------
struct Ground {
    @builtin(position) clip: vec4f,
    @location(0) world: vec2f,
    @location(1) weights: vec4f,     // rock, sand, snow, sunlight
    @location(2) sun: vec3f,
    @location(3) amb: vec3f,
    @location(4) haze: vec4f,
    @location(5) dry: f32,
}

@vertex fn vs_terrain(@location(0) pos: vec3f, @location(1) n: vec3f, @location(2) color: vec4f, @location(5) uv: vec2f) -> Ground {
    let sun = SUN_COLOR * max(dot(n, g.sun.xyz), 0.0) * color.a;
    return Ground(g.view_proj * vec4f(pos, 1.0), pos.xz, color, sun, ambient(n.y) * (0.75 + 0.25 * color.a), fog(pos), uv.x);
}

@fragment fn fs_terrain(v: Ground) -> @location(0) vec4f {
    let p = v.world;
    // two scales of the same texture hide the repetition
    let near = textureSample(tex, samp, p / 3.3, GROUND).rgb;
    let wide = textureSample(tex, samp, p.yx / 41.0, GROUND).rgb;
    let stone = textureSample(tex, samp, p / 5.0, ROCK).rgb;
    let sand = textureSample(tex, samp, p / 2.7, SAND).rgb;
    var col = near * (wide.g * 1.4 + 0.54);
    col = mix(col, col * vec3f(1.45, 1.18, 0.75), clamp(v.dry, 0.0, 1.0));
    col = mix(col, col * vec3f(0.82, 0.96, 0.82), clamp(-v.dry, 0.0, 1.0));
    col = mix(col, stone * 0.95, v.weights.r);
    col = mix(col, sand, v.weights.g);
    col = mix(col, vec3f(0.90, 0.92, 0.97) * (0.85 + 0.3 * near.g), v.weights.b);
    let lit = grade(col * (v.sun + v.amb));
    return vec4f(lit * v.haze.a + v.haze.rgb, 1.0);
}

// ---------- trees, rocks, grass ----------
struct Prop {
    @builtin(position) clip: vec4f,
    @location(0) uv: vec2f,
    @location(1) light: vec3f,
    @location(2) haze: vec4f,
    @location(3) @interpolate(flat) layer: i32,
}

@vertex fn vs_prop(@location(0) pos: vec3f, @location(1) n: vec3f, @location(2) color: vec4f, @location(5) uv: vec2f,
                   @location(3) pos_scale: vec4f, @location(4) yaw_tint: vec2f) -> Prop {
    let layer = i32(color.a * 255.0 + 0.5);
    let c = cos(yaw_tint.x);
    let s = sin(yaw_tint.x);
    var size = pos_scale.w;
    var bend = 0.012 * max(pos.y - 1.0, 0.0);
    if (layer == GRASS) {
        // tufts shrink into the ground texture instead of popping out
        size *= 1.0 - smoothstep(34.0, 52.0, distance(pos_scale.xz, g.cam.xz));
        bend = 0.09 * pos.y;
    }
    let p = pos * size;
    let t = g.cam.w * 1.4 + pos_scale.x * 0.3 + pos_scale.z * 0.2;
    let sway = (sin(t) + 0.4 * sin(t * 2.7 + pos.x * 1.9 + pos.z * 1.3)) * bend;
    let world = vec3f(c * p.x + s * p.z + sway, p.y, -s * p.x + c * p.z + sway * 0.6) + pos_scale.xyz;
    let wn = normalize(vec3f(c * n.x + s * n.z, n.y, -s * n.x + c * n.z));
    var diffuse = max(dot(wn, g.sun.xyz), 0.0);
    var through = 0.0;
    if (layer != BARK && layer != ROCK) {
        // leaves wrap light around and glow when the sun is behind them
        diffuse = max(dot(wn, g.sun.xyz) * 0.6 + 0.4, 0.0);
        through = pow(max(dot(normalize(world - g.cam.xyz), g.sun.xyz), 0.0), 4.0) * 0.5;
    }
    let light = (ambient(wn.y) + SUN_COLOR * (diffuse + through) * smoothstep(0.55, 1.0, yaw_tint.y)) * color.rgb * yaw_tint.y;
    return Prop(g.view_proj * vec4f(world, 1.0), uv, light, fog(world), layer);
}

@fragment fn fs_solid(v: Prop) -> @location(0) vec4f {
    let col = textureSample(tex, samp, v.uv, v.layer).rgb;
    return vec4f(grade(col * v.light) * v.haze.a + v.haze.rgb, 1.0);
}

@fragment fn fs_cutout(v: Prop) -> @location(0) vec4f {
    let col = textureSample(tex, samp, v.uv, v.layer);
    if (col.a < 0.5) { discard; }
    return vec4f(grade(col.rgb * v.light) * v.haze.a + v.haze.rgb, 1.0);
}

// ---------- water ----------
struct Water { @builtin(position) clip: vec4f, @location(0) world: vec3f, @location(1) depth: f32 }

@vertex fn vs_water(@location(0) pos: vec3f, @location(5) uv: vec2f) -> Water {
    return Water(g.view_proj * vec4f(pos, 1.0), pos, uv.x);
}

@fragment fn fs_water(v: Water) -> @location(0) vec4f {
    let p = v.world.xz;
    let t = g.cam.w;
    // ripples: two drifting samples of the noise texture used as slopes
    let a = textureSample(tex, samp, p / 17.0 + vec2f(t * 0.018, t * 0.011), CLOUDS).r;
    let b = textureSample(tex, samp, p.yx / 7.0 - vec2f(t * 0.031, -t * 0.014), CLOUDS).r;
    let c = textureSample(tex, samp, p / 7.0 + vec2f(0.37 - t * 0.022, t * 0.027), CLOUDS).r;
    let to_eye = g.cam.xyz - v.world;
    let view = normalize(to_eye);
    let calm = 1.0 / (1.0 + length(to_eye) * 0.012);
    let n = normalize(vec3f((a - b) * 0.55 * calm, 1.0, (c - a) * 0.55 * calm));
    let fres = 0.03 + 0.97 * pow(1.0 - max(dot(n, view), 0.0), 5.0);
    let r = reflect(-view, n);
    let sky = mix(g.sky_hor.rgb, g.sky_top.rgb, clamp(r.y * 2.0, 0.0, 1.0));
    let spec = pow(max(dot(r, g.sun.xyz), 0.0), 220.0) * 2.0;
    let depth = max(v.depth, 0.0);
    let body = mix(vec3f(0.16, 0.34, 0.30), vec3f(0.015, 0.09, 0.13), clamp(depth / 5.0, 0.0, 1.0));
    var col = mix(body, sky, fres) + SUN_COLOR * spec;
    // a broken line of foam along the shore
    let foam = (1.0 - smoothstep(0.0, 0.35, depth)) * smoothstep(0.42, 0.66, b);
    col = mix(col, vec3f(0.92, 0.95, 0.96), foam);
    var alpha = clamp(0.35 + depth * 0.35 + fres, 0.0, 0.96);
    alpha = max(alpha, foam) * smoothstep(-0.05, 0.12, v.depth);
    let h = fog(v.world);
    return vec4f(col * h.a + h.rgb, alpha);
}

// ---------- sky ----------
struct Sky { @builtin(position) clip: vec4f, @location(0) ndc: vec2f }

@vertex fn vs_sky(@builtin(vertex_index) i: u32) -> Sky {
    let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u)) * 2.0 - 1.0;
    return Sky(vec4f(uv, 1.0, 1.0), uv);
}

@fragment fn fs_sky(v: Sky) -> @location(0) vec4f {
    let far = g.inv_view_proj * vec4f(v.ndc, 1.0, 1.0);
    let dir = normalize(far.xyz / far.w - g.cam.xyz);
    let up = clamp(dir.y, 0.0, 1.0);
    var col = mix(g.sky_hor.rgb, g.sky_top.rgb, pow(up, 0.6));
    let s = max(dot(dir, g.sun.xyz), 0.0);
    col += vec3f(0.30, 0.20, 0.08) * pow(s, 8.0);
    // clouds on a flat layer overhead
    let uv = dir.xz / (up + 0.12) * 0.22 + vec2f(g.cam.w * 0.0025, 0.0);
    let shape = textureSampleLevel(tex, samp, uv, CLOUDS, 0.0).r;
    let detail = textureSampleLevel(tex, samp, uv * 3.1, CLOUDS, 1.0).r;
    let cover = smoothstep(0.50, 0.74, shape + (detail - 0.5) * 0.35) * smoothstep(0.015, 0.14, dir.y);
    let cloud = mix(vec3f(0.99, 0.97, 0.94), vec3f(0.62, 0.66, 0.74), smoothstep(0.56, 0.85, shape)) + vec3f(0.3, 0.22, 0.1) * pow(s, 12.0);
    col = mix(col, cloud, cover * 0.92);
    col += vec3f(1.0, 0.92, 0.72) * pow(s, 1400.0) * (1.0 - cover) * 2.0;
    return vec4f(col, 1.0);
}
