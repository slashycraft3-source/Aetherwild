// Frame-rate first: lighting and fog are evaluated per VERTEX; fragment shaders do almost nothing.
struct Globals {
    view_proj: mat4x4f,
    inv_view_proj: mat4x4f,
    cam: vec4f,       // xyz eye, w time
    sun: vec4f,       // xyz direction to sun, w fog density
    sky_top: vec4f,
    sky_hor: vec4f,
}
@group(0) @binding(0) var<uniform> g: Globals;

struct V2F { @builtin(position) clip: vec4f, @location(0) color: vec3f }

fn shade(world: vec3f, n: vec3f, base: vec3f) -> vec3f {
    let sun = max(dot(n, g.sun.xyz), 0.0);
    let amb = mix(vec3f(0.30, 0.28, 0.24), vec3f(0.48, 0.56, 0.68), n.y * 0.5 + 0.5);
    let lit = base * (amb + vec3f(1.05, 0.97, 0.82) * sun);
    let d = distance(world, g.cam.xyz) * g.sun.w;
    return mix(g.sky_hor.rgb, lit, exp(-d * d));
}

@vertex fn vs_terrain(@location(0) pos: vec3f, @location(1) n: vec3f, @location(2) color: vec4f) -> V2F {
    return V2F(g.view_proj * vec4f(pos, 1.0), shade(pos, n, color.rgb));
}

@vertex fn vs_prop(@location(0) pos: vec3f, @location(1) n: vec3f, @location(2) color: vec4f,
                   @location(3) pos_scale: vec4f, @location(4) yaw_tint: vec2f) -> V2F {
    let c = cos(yaw_tint.x);
    let s = sin(yaw_tint.x);
    let p = pos * pos_scale.w;
    // gentle wind sway grows with height
    let sway = sin(g.cam.w * 1.4 + pos_scale.x * 0.3 + pos_scale.z * 0.2) * 0.012 * max(pos.y - 1.0, 0.0);
    let world = vec3f(c * p.x + s * p.z + sway, p.y, -s * p.x + c * p.z) + pos_scale.xyz;
    let wn = vec3f(c * n.x + s * n.z, n.y, -s * n.x + c * n.z);
    return V2F(g.view_proj * vec4f(world, 1.0), shade(world, wn, color.rgb * yaw_tint.y));
}

@fragment fn fs_color(v: V2F) -> @location(0) vec4f {
    return vec4f(v.color, 1.0);
}

struct Water { @builtin(position) clip: vec4f, @location(0) world: vec3f }

@vertex fn vs_water(@builtin(vertex_index) i: u32) -> Water {
    var q = array<vec2f, 6>(vec2f(-1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0));
    let w = vec3f(g.cam.x + q[i].x * 1500.0, 2.0, g.cam.z + q[i].y * 1500.0);
    return Water(g.view_proj * vec4f(w, 1.0), w);
}

@fragment fn fs_water(v: Water) -> @location(0) vec4f {
    let p = v.world.xz;
    let t = g.cam.w;
    let n = normalize(vec3f(sin(p.x * 0.9 + t * 1.3) * 0.04 + sin(p.y * 0.37 - t) * 0.05,
                            1.0,
                            cos(p.y * 0.8 + t * 1.1) * 0.04 + cos(p.x * 0.29 + t * 0.7) * 0.05));
    let to_eye = g.cam.xyz - v.world;
    let dist = length(to_eye);
    let view = to_eye / dist;
    let fres = pow(1.0 - max(dot(n, view), 0.0), 4.0);
    let spec = pow(max(dot(reflect(-g.sun.xyz, n), view), 0.0), 120.0);
    let col = mix(vec3f(0.04, 0.20, 0.26), g.sky_hor.rgb, fres) + vec3f(spec);
    let d = dist * g.sun.w;
    return vec4f(mix(g.sky_hor.rgb, col, exp(-d * d)), 1.0);
}

struct Sky { @builtin(position) clip: vec4f, @location(0) ndc: vec2f }

@vertex fn vs_sky(@builtin(vertex_index) i: u32) -> Sky {
    let uv = vec2f(f32((i << 1u) & 2u), f32(i & 2u)) * 2.0 - 1.0;
    return Sky(vec4f(uv, 1.0, 1.0), uv);
}

@fragment fn fs_sky(v: Sky) -> @location(0) vec4f {
    let far = g.inv_view_proj * vec4f(v.ndc, 1.0, 1.0);
    let dir = normalize(far.xyz / far.w - g.cam.xyz);
    var col = mix(g.sky_hor.rgb, g.sky_top.rgb, clamp(dir.y * 2.2, 0.0, 1.0));
    col += vec3f(1.0, 0.92, 0.7) * pow(max(dot(dir, g.sun.xyz), 0.0), 700.0);
    return vec4f(col, 1.0);
}
