@group(0) @binding(0) var<uniform> screen: vec4f;
struct V { @builtin(position) clip: vec4f, @location(0) color: vec4f }
@vertex fn vs(@location(0) p: vec2f, @location(1) color: vec4f) -> V {
    return V(vec4f(p.x / screen.x * 2.0 - 1.0, 1.0 - p.y / screen.y * 2.0, 0.0, 1.0), color);
}
@fragment fn fs(v: V) -> @location(0) vec4f { return v.color; }
