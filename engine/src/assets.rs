//! Models made with Blender (../blender) and textures, built into the binary and prepared on the CPU.
use crate::terrain::{rand01, Vertex};
use glam::{Vec2, Vec3};

pub const TEX: u32 = 512;
pub mod layer {
    pub const WHITE: u8 = 0;
    pub const BARK: u8 = 1;
    pub const LEAF: u8 = 2;
    pub const NEEDLES: u8 = 3;
    pub const ROCK: u8 = 4;
    pub const GROUND: u8 = 5;
    pub const SAND: u8 = 6;
    pub const GRASS: u8 = 7;
    pub const CLOUDS: u8 = 8;
    pub const OAK_FAR: u8 = 9;
    pub const PINE_FAR: u8 = 10;
    pub const COUNT: u8 = 11;
}

#[derive(Default)]
pub struct Mesh {
    pub vertices: Vec<Vertex>,
    pub indices: Vec<u32>,
}

/// Solid triangles and alpha-cut triangles are separate so solid ones keep early depth rejection.
#[derive(Default)]
pub struct Model {
    pub solid: Mesh,
    pub cutout: Mesh,
}

fn load_glb(bytes: &[u8]) -> Model {
    let doc = gltf::Gltf::from_slice(bytes).expect("built-in model");
    let blob = doc.blob.as_deref().expect("binary glTF");
    let mut model = Model::default();
    for mesh in doc.meshes() {
        for prim in mesh.primitives() {
            let reader = prim.reader(|_| Some(blob));
            let pos: Vec<Vec3> = reader.read_positions().expect("positions").map(Vec3::from).collect();
            let nrm: Vec<Vec3> = reader.read_normals().expect("normals").map(Vec3::from).collect();
            let uv: Vec<[f32; 2]> = reader.read_tex_coords(0).map(|t| t.into_f32().collect()).unwrap_or_else(|| vec![[0.0; 2]; pos.len()]);
            let idx: Vec<u32> = reader.read_indices().expect("indices").into_u32().collect();
            let name = prim.material().name().unwrap_or("").to_string();
            let tex = match name.as_str() {
                "Bark" => layer::BARK,
                "Leaf" => layer::LEAF,
                "Needles" => layer::NEEDLES,
                "Rock" => layer::ROCK,
                _ => layer::WHITE,
            };
            let foliage = tex == layer::LEAF || tex == layer::NEEDLES;
            // Leaf cards are lit as one rounded crown, not as thousands of flat quads.
            let (lo, hi) = pos.iter().fold((Vec3::MAX, Vec3::MIN), |(a, b), p| (a.min(*p), b.max(*p)));
            let centre = (lo + hi) * 0.5;
            let mesh_out = if foliage { &mut model.cutout } else { &mut model.solid };
            let base = mesh_out.vertices.len() as u32;
            for i in 0..pos.len() {
                let p = pos[i];
                let n = if foliage { ((p - centre) * Vec3::new(1.0, 0.7, 1.0) + Vec3::Y * 1.2).normalize_or(Vec3::Y) } else { nrm[i] };
                // darker inside and at the bottom of the crown, and at the foot of trunks and rocks
                let ao = if foliage {
                    let r = ((p - centre) / (hi - lo).max(Vec3::splat(0.1)) * 2.0).length().min(1.0);
                    0.55 + 0.45 * r
                } else {
                    (0.65 + p.y * 0.35).clamp(0.65, 1.0)
                };
                // one continuous slanted projection for rocks, so triangles never switch mapping
                let uv = if tex == layer::ROCK { [(p.x + p.y * 0.71) * 0.45, (p.z + p.y * 0.53) * 0.45] } else { uv[i] };
                // the leaf texture is very saturated: pull it towards an olive green
                let tone = if tex == layer::LEAF { [0.92, 0.82, 0.85] } else { [1.0; 3] };
                let [r, g, b] = tone.map(|k: f32| (ao * k * 255.0) as u8);
                mesh_out.vertices.push(Vertex { pos: p.to_array(), normal: n.to_array(), color: [r, g, b, tex], uv });
            }
            mesh_out.indices.extend(idx.iter().map(|i| base + i));
        }
    }
    model
}

/// A tuft of grass: three crossed quads.
fn grass_clump() -> Model {
    let mut m = Mesh::default();
    for k in 0..3 {
        let a = k as f32 * std::f32::consts::PI / 3.0;
        let side = Vec3::new(a.cos(), 0.0, a.sin()) * 0.55;
        let base = m.vertices.len() as u32;
        for (p, uv) in [(-side, [0.0, 1.0]), (side, [1.0, 1.0]), (side + Vec3::Y * 0.75, [1.0, 0.0]), (-side + Vec3::Y * 0.75, [0.0, 0.0])] {
            // darker at the root; tinted olive to sit with the ground
            let rgb: [u8; 3] = if uv[1] > 0.5 { [135, 135, 100] } else { [200, 175, 135] };
            m.vertices.push(Vertex { pos: p.to_array(), normal: [0.0, 1.0, 0.0], color: [rgb[0], rgb[1], rgb[2], layer::GRASS], uv });
        }
        m.indices.extend([0, 1, 2, 0, 2, 3].map(|i| base + i));
    }
    Model { solid: Mesh::default(), cutout: m }
}

/// Two crossed quads showing a picture of the tree, for the distance.
fn impostor(half_w: f32, height: f32, tex: u8) -> Model {
    let mut m = Mesh::default();
    for side in [Vec3::X * half_w, Vec3::Z * half_w] {
        let base = m.vertices.len() as u32;
        for (p, uv) in [(-side, [0.0, 1.0]), (side, [1.0, 1.0]), (side + Vec3::Y * height, [1.0, 0.0]), (-side + Vec3::Y * height, [0.0, 0.0])] {
            let n = (p - Vec3::Y * height * 0.4).normalize_or(Vec3::Y) + Vec3::Y * 0.8;
            m.vertices.push(Vertex { pos: p.to_array(), normal: n.normalize().to_array(), color: [235, 235, 235, tex], uv });
        }
        m.indices.extend([0, 1, 2, 0, 2, 3].map(|i| base + i));
    }
    Model { solid: Mesh::default(), cutout: m }
}

/// Draws a side view of a model into a texture with a tiny CPU rasteriser.
fn bake_impostor(model: &Model, textures: &[Vec<u8>]) -> (Vec<u8>, f32, f32) {
    let all = || model.solid.vertices.iter().chain(&model.cutout.vertices);
    let half_w = all().map(|v| v.pos[0].abs()).fold(0.1, f32::max);
    let height = all().map(|v| v.pos[1]).fold(0.1, f32::max);
    let size = TEX as usize;
    let mut img = vec![0u8; size * size * 4];
    // transparent texels keep a foliage colour so filtering does not add dark fringes
    for p in img.chunks_exact_mut(4) {
        p.copy_from_slice(&[50, 74, 30, 0]);
    }
    let mut depth = vec![f32::MIN; size * size];
    for mesh in [&model.solid, &model.cutout] {
        for t in mesh.indices.chunks_exact(3) {
            let v = [mesh.vertices[t[0] as usize], mesh.vertices[t[1] as usize], mesh.vertices[t[2] as usize]];
            let s = v.map(|v| Vec2::new((v.pos[0] / half_w * 0.5 + 0.5) * (size - 1) as f32, (1.0 - v.pos[1] / height).clamp(0.0, 1.0) * (size - 1) as f32));
            let area = (s[1] - s[0]).perp_dot(s[2] - s[0]);
            if area.abs() < 1e-3 {
                continue;
            }
            let lo = s[0].min(s[1]).min(s[2]).max(Vec2::ZERO);
            let hi = s[0].max(s[1]).max(s[2]).min(Vec2::splat((size - 1) as f32));
            for y in lo.y as usize..=hi.y as usize {
                for x in lo.x as usize..=hi.x as usize {
                    let p = Vec2::new(x as f32 + 0.5, y as f32 + 0.5);
                    let w1 = (p - s[0]).perp_dot(s[2] - s[0]) / area;
                    let w2 = (s[1] - s[0]).perp_dot(p - s[0]) / area;
                    let w0 = 1.0 - w1 - w2;
                    if w0 < 0.0 || w1 < 0.0 || w2 < 0.0 {
                        continue;
                    }
                    let z = w0 * v[0].pos[2] + w1 * v[1].pos[2] + w2 * v[2].pos[2];
                    let uv = Vec2::from(v[0].uv) * w0 + Vec2::from(v[1].uv) * w1 + Vec2::from(v[2].uv) * w2;
                    let tx = (uv.x.rem_euclid(1.0) * (size - 1) as f32) as usize;
                    let ty = (uv.y.rem_euclid(1.0) * (size - 1) as f32) as usize;
                    let texel = &textures[v[0].color[3] as usize][(ty * size + tx) * 4..][..4];
                    if texel[3] < 128 || z <= depth[y * size + x] {
                        continue;
                    }
                    depth[y * size + x] = z;
                    let shade = (w0 * v[0].color[0] as f32 + w1 * v[1].color[0] as f32 + w2 * v[2].color[0] as f32) / 255.0;
                    let o = &mut img[(y * size + x) * 4..][..4];
                    for c in 0..3 {
                        o[c] = (texel[c] as f32 * shade) as u8;
                    }
                    o[3] = 255;
                }
            }
        }
    }
    (img, half_w, height)
}

fn decode(bytes: &[u8]) -> Vec<u8> {
    let mut dec = png::Decoder::new(bytes);
    dec.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = dec.read_info().expect("built-in texture");
    let mut buf = vec![0; reader.output_buffer_size()];
    let info = reader.next_frame(&mut buf).expect("built-in texture");
    let (w, h) = (info.width as usize, info.height as usize);
    let ch = info.color_type.samples();
    // resample to TEX x TEX RGBA
    let size = TEX as usize;
    let mut out = vec![255u8; size * size * 4];
    for y in 0..size {
        for x in 0..size {
            let s = (y * h / size * w + x * w / size) * ch;
            out[(y * size + x) * 4..][..ch].copy_from_slice(&buf[s..s + ch]);
        }
    }
    out
}

/// Value noise that repeats every `period` cells.
fn tile_noise(x: f32, y: f32, period: i32, seed: u32) -> f32 {
    let (ix, iy) = (x.floor() as i32, y.floor() as i32);
    let (fx, fy) = (x - ix as f32, y - iy as f32);
    let (ux, uy) = (fx * fx * (3.0 - 2.0 * fx), fy * fy * (3.0 - 2.0 * fy));
    let r = |i: i32, j: i32| rand01(i.rem_euclid(period), j.rem_euclid(period), seed);
    let top = r(ix, iy) + (r(ix + 1, iy) - r(ix, iy)) * ux;
    let bot = r(ix, iy + 1) + (r(ix + 1, iy + 1) - r(ix, iy + 1)) * ux;
    top + (bot - top) * uy
}

fn tile_fbm(u: f32, v: f32, base: i32, octaves: u32, seed: u32) -> f32 {
    let (mut sum, mut amp, mut p) = (0.0, 0.5, base);
    for o in 0..octaves {
        sum += tile_noise(u * p as f32, v * p as f32, p, seed + o) * amp;
        amp *= 0.5;
        p *= 2;
    }
    sum / (1.0 - amp * 2.0)
}

fn paint(f: impl Fn(f32, f32) -> Vec3) -> Vec<u8> {
    let size = TEX as usize;
    let mut out = Vec::with_capacity(size * size * 4);
    for y in 0..size {
        for x in 0..size {
            let c = f(x as f32 / size as f32, y as f32 / size as f32) * 255.0;
            out.extend([c.x.clamp(0.0, 255.0) as u8, c.y.clamp(0.0, 255.0) as u8, c.z.clamp(0.0, 255.0) as u8, 255]);
        }
    }
    out
}

fn ground() -> Vec<u8> {
    let mut img = paint(|u, v| {
        let patch = tile_fbm(u, v, 5, 4, 7);
        let fine = tile_fbm(u, v, 64, 3, 19);
        let soil = ((tile_fbm(u, v, 9, 3, 31) - 0.56) * 6.0).clamp(0.0, 1.0);
        let grass = Vec3::new(0.23, 0.29, 0.11).lerp(Vec3::new(0.35, 0.39, 0.17), ((patch - 0.35) * 2.5).clamp(0.0, 1.0));
        grass.lerp(Vec3::new(0.31, 0.25, 0.16), soil) * (0.7 + 0.6 * fine)
    });
    // thousands of short blade strokes give the surface a grain
    let size = TEX as i32;
    for i in 0..14_000 {
        let (x, y) = (rand01(i, 0, 3) * size as f32, rand01(i, 1, 3) * size as f32);
        let lean = (rand01(i, 2, 3) - 0.5) * 0.9;
        let light = 0.75 + rand01(i, 3, 3) * 0.7;
        let len = 5 + (rand01(i, 4, 3) * 9.0) as i32;
        for s in 0..len {
            let px = (x + lean * s as f32) as i32;
            let py = y as i32 - s;
            let o = ((py.rem_euclid(size) * size + px.rem_euclid(size)) * 4) as usize;
            let k = light * (0.8 + 0.4 * s as f32 / len as f32);
            for (c, base) in [72.0f32, 100.0, 34.0].into_iter().enumerate() {
                img[o + c] = (img[o + c] as f32 * 0.45 + base * k * 0.55).min(255.0) as u8;
            }
        }
    }
    img
}

/// Speckled grey stone with darker cracks and a little lichen.
fn rock_surface() -> Vec<u8> {
    paint(|u, v| {
        let broad = tile_fbm(u, v, 4, 5, 61);
        let speck = tile_fbm(u, v, 96, 2, 67);
        let crack = 1.0 - (1.0 - ((tile_fbm(u, v, 7, 4, 71) - 0.5).abs() * 14.0)).clamp(0.0, 1.0) * 0.45;
        let lichen = ((tile_fbm(u, v, 11, 4, 79) - 0.6) * 7.0).clamp(0.0, 1.0);
        let stone = Vec3::new(0.40, 0.38, 0.35) * (0.55 + 0.6 * broad + 0.45 * speck) * crack;
        stone.lerp(Vec3::new(0.42, 0.45, 0.24) * (0.6 + 0.8 * speck), lichen * 0.7)
    })
}

pub struct Assets {
    /// One RGBA image (TEX x TEX) per texture layer.
    pub textures: Vec<Vec<u8>>,
    /// [kind: oak, pine, rock a, rock b, grass][detail: near, middle, far]
    pub models: Vec<[Model; 3]>,
}

macro_rules! file {
    ($p:literal) => {
        include_bytes!(concat!("../../assets/", $p)) as &[u8]
    };
}

pub fn load() -> Assets {
    let sand = paint(|u, v| Vec3::new(0.66, 0.58, 0.41) * (0.75 + 0.35 * tile_fbm(u, v, 96, 2, 41) + 0.2 * tile_fbm(u, v, 6, 3, 43)));
    let clouds = paint(|u, v| Vec3::splat(tile_fbm(u, v, 6, 6, 53)));
    let empty = vec![0u8; (TEX * TEX * 4) as usize];
    let mut textures = vec![
        vec![255u8; (TEX * TEX * 4) as usize],
        decode(file!("textures/bark_albedo.png")),
        decode(file!("textures/leaf_oak.png")),
        decode(file!("textures/needles_pine.png")),
        rock_surface(),
        ground(),
        sand,
        decode(file!("textures/grass_clump.png")),
        clouds,
        empty.clone(),
        empty,
    ];
    let oak = load_glb(file!("models/tree_oak.glb"));
    let pine = load_glb(file!("models/tree_pine.glb"));
    let (img, w, h) = bake_impostor(&oak, &textures);
    textures[layer::OAK_FAR as usize] = img;
    let oak_far = impostor(w, h, layer::OAK_FAR);
    let (img, w, h) = bake_impostor(&pine, &textures);
    textures[layer::PINE_FAR as usize] = img;
    let pine_far = impostor(w, h, layer::PINE_FAR);
    let rock = |b: &[u8]| [load_glb(b), load_glb(b), load_glb(b)];
    let models = vec![
        [oak, load_glb(file!("models/tree_oak_lod.glb")), oak_far],
        [pine, load_glb(file!("models/tree_pine_lod.glb")), pine_far],
        rock(file!("models/rock_a.glb")),
        rock(file!("models/rock_b.glb")),
        [grass_clump(), grass_clump(), grass_clump()],
    ];
    Assets { textures, models }
}

/// Smaller copies of a texture. Cut-out textures keep the same share of visible texels,
/// otherwise foliage would thin out and vanish in the distance.
pub fn mips(base: &[u8], keep_coverage: bool) -> Vec<Vec<u8>> {
    let coverage = |d: &[u8], k: f32| d.chunks_exact(4).filter(|p| p[3] as f32 * k >= 128.0).count() as f32 / (d.len() / 4) as f32;
    let target = coverage(base, 1.0);
    let mut out = vec![base.to_vec()];
    let mut size = TEX as usize;
    let mut plain = base.to_vec();
    while size > 1 {
        let half = size / 2;
        let mut next = vec![0u8; half * half * 4];
        for y in 0..half {
            for x in 0..half {
                for c in 0..4 {
                    let at = |i: usize, j: usize| plain[((y * 2 + j) * size + x * 2 + i) * 4 + c] as u32;
                    next[(y * half + x) * 4 + c] = ((at(0, 0) + at(1, 0) + at(0, 1) + at(1, 1) + 2) / 4) as u8;
                }
            }
        }
        plain = next.clone();
        size = half;
        if keep_coverage && target < 0.99 {
            let (mut lo, mut hi) = (0.5f32, 8.0f32);
            for _ in 0..12 {
                let k = (lo + hi) * 0.5;
                if coverage(&next, k) < target { lo = k } else { hi = k }
            }
            for p in next.chunks_exact_mut(4) {
                p[3] = (p[3] as f32 * hi).min(255.0) as u8;
            }
        }
        out.push(next);
    }
    out
}
