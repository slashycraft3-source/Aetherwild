//! Deterministic procedural terrain: height function, chunk meshes (3 levels of detail) and prop placement.
//! Pure CPU code, safe to run on any thread.
use bytemuck::{Pod, Zeroable};
use glam::{Vec2, Vec3};

pub const CHUNK: f32 = 64.0;
pub const WATER: f32 = 2.0;
/// Direction to the sun (afternoon), used for baked shadows and by the shaders.
pub const SUN: Vec3 = Vec3::new(0.62, 0.56, 0.40);

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable, Debug, PartialEq)]
pub struct Vertex {
    pub pos: [f32; 3],
    pub normal: [f32; 3],
    pub color: [u8; 4],
    pub uv: [f32; 2],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable, Debug, PartialEq)]
pub struct Instance {
    /// xyz = position, w = scale
    pub pos_scale: [f32; 4],
    /// x = yaw (radians), y = colour tint
    pub yaw_tint: [f32; 2],
}

pub struct ChunkData {
    pub cx: i32,
    pub cz: i32,
    pub lod: u8,
    pub vertices: Vec<Vertex>,
    pub indices: Vec<u32>,
    pub oaks: Vec<Instance>,
    pub pines: Vec<Instance>,
    /// two rock shapes
    pub rocks: [Vec<Instance>; 2],
    pub grass: Vec<Instance>,
    pub water: Vec<Vertex>,
    pub water_indices: Vec<u32>,
    pub min_y: f32,
    pub max_y: f32,
}

pub fn hash2(x: i32, z: i32, seed: u32) -> u32 {
    let mut h = (x as u32).wrapping_mul(0x8da6_b343) ^ (z as u32).wrapping_mul(0xd816_3841) ^ seed.wrapping_mul(0xcb1a_b31f);
    h = (h ^ (h >> 13)).wrapping_mul(0x5bd1_e995);
    h ^ (h >> 15)
}

pub fn rand01(x: i32, z: i32, seed: u32) -> f32 {
    (hash2(x, z, seed) & 0x00ff_ffff) as f32 / 16_777_216.0
}

fn noise(p: Vec2, seed: u32) -> f32 {
    let i = p.floor();
    let f = p - i;
    let u = f * f * (Vec2::splat(3.0) - 2.0 * f);
    let (x, z) = (i.x as i32, i.y as i32);
    let a = rand01(x, z, seed);
    let b = rand01(x + 1, z, seed);
    let c = rand01(x, z + 1, seed);
    let d = rand01(x + 1, z + 1, seed);
    let top = a + (b - a) * u.x;
    let bot = c + (d - c) * u.x;
    (top + (bot - top) * u.y) * 2.0 - 1.0
}

fn fbm(mut p: Vec2, seed: u32, octaves: u32) -> f32 {
    let (mut sum, mut amp) = (0.0, 0.5);
    for o in 0..octaves {
        sum += noise(p, seed.wrapping_add(o)) * amp;
        // rotate between octaves to hide the value-noise grid
        p = Vec2::new(1.6 * p.x - 1.2 * p.y, 1.2 * p.x + 1.6 * p.y);
        amp *= 0.5;
    }
    sum
}

fn smooth(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Size of one tree/rock placement cell.
const CELL: f32 = 6.0;

#[derive(Clone, Copy)]
pub struct Terrain {
    pub seed: u32,
}

impl Terrain {
    pub fn height(&self, x: f32, z: f32) -> f32 {
        let p = Vec2::new(x, z);
        let base = fbm(p / 260.0, self.seed, 4) * 26.0;
        let hills = fbm(p / 70.0, self.seed + 11, 3) * 7.0;
        let mask = smooth(0.05, 0.45, fbm(p / 700.0, self.seed + 23, 3));
        let ridge = 1.0 - fbm(p / 190.0, self.seed + 37, 4).abs() * 2.0;
        9.0 + base + hills + mask * ridge.max(0.0).powi(2) * 90.0
    }

    pub fn normal(&self, x: f32, z: f32, e: f32) -> Vec3 {
        let dx = self.height(x + e, z) - self.height(x - e, z);
        let dz = self.height(x, z + e) - self.height(x, z - e);
        Vec3::new(-dx, 2.0 * e, -dz).normalize()
    }

    pub fn forest(&self, x: f32, z: f32) -> f32 {
        fbm(Vec2::new(x, z) / 120.0, self.seed + 51, 3)
    }

    /// Share of direct sunlight reaching a point: hills between it and the sun cast shadows.
    pub fn sunlight(&self, x: f32, z: f32, h: f32) -> f32 {
        let sun = SUN.normalize();
        let mut block = -10.0f32;
        for t in [4.0, 9.0, 16.0, 26.0, 40.0, 60.0, 90.0, 130.0] {
            block = block.max(self.height(x + sun.x * t, z + sun.z * t) - (h + sun.y * t));
        }
        1.0 - smooth(-1.5, 2.5, block)
    }

    /// The tree or rock of one placement cell. Returns (kind: 0 oak, 1 pine, 2/3 rock, instance).
    fn prop_at(&self, gx: i32, gz: i32) -> Option<(usize, Instance)> {
        let x = (gx as f32 + rand01(gx, gz, self.seed + 101) * 0.8) * CELL;
        let z = (gz as f32 + rand01(gx, gz, self.seed + 102) * 0.8) * CELL;
        let roll = rand01(gx, gz, self.seed + 103);
        let wooded = roll < smooth(-0.05, 0.3, self.forest(x, z)) * 0.8 + 0.01;
        if !wooded && roll <= 0.975 {
            return None;
        }
        let h = self.height(x, z);
        if h < WATER + 1.0 || self.normal(x, z, 1.0).y < 0.82 {
            return None;
        }
        let kind = if wooded {
            if h >= 46.0 {
                return None;
            }
            usize::from(h > 24.0 || rand01(gx, gz, self.seed + 107) < 0.25)
        } else {
            2 + (hash2(gx, gz, self.seed + 108) & 1) as usize
        };
        let sc = 0.7 + 0.7 * rand01(gx, gz, self.seed + 106);
        let inst = Instance {
            pos_scale: [x, h - 0.15, z, sc],
            yaw_tint: [rand01(gx, gz, self.seed + 104) * std::f32::consts::TAU, 0.85 + 0.3 * rand01(gx, gz, self.seed + 105)],
        };
        Some((kind, inst))
    }

    /// Ground description for the shader: rock, sand and snow amounts, then sunlight.
    fn ground(&self, h: f32, x: f32, z: f32, n: Vec3, light: f32) -> [u8; 4] {
        let v = fbm(Vec2::new(x, z) / 23.0, self.seed + 71, 3);
        let slope = 1.0 - n.y;
        let rock = smooth(0.14, 0.30, slope + v * 0.08);
        let sand = 1.0 - smooth(WATER + 0.4, WATER + 1.6, h + v * 0.8);
        let snow = smooth(52.0, 62.0, h + v * 9.0) * (1.0 - smooth(0.4, 0.6, slope));
        [rock, sand, snow, light].map(|c| (c.clamp(0.0, 1.0) * 255.0) as u8)
    }

    /// Macro colour variation across the landscape, -1 (lush) to 1 (dry).
    fn dryness(&self, x: f32, z: f32) -> f32 {
        (fbm(Vec2::new(x, z) / 85.0, self.seed + 73, 3) * 2.5).clamp(-1.0, 1.0)
    }

    /// lod 0 = 32 cells, grass, trees, rocks; 1 = 16 cells and trees; 2 = 8 cells and trees.
    /// Vertices are in world space. A downward skirt hides cracks between neighbouring detail levels.
    pub fn build_chunk(&self, cx: i32, cz: i32, lod: u8) -> ChunkData {
        let cells: usize = match lod { 0 => 32, 1 => 16, _ => 8 };
        let step = CHUNK / cells as f32;
        let (ox, oz) = (cx as f32 * CHUNK, cz as f32 * CHUNK);
        let n = cells + 1;
        let sun = SUN.normalize();
        let mut data = ChunkData { cx, cz, lod, vertices: Vec::with_capacity(n * n + 4 * n), indices: vec![], oaks: vec![], pines: vec![], rocks: [vec![], vec![]], grass: vec![], water: vec![], water_indices: vec![], min_y: 0.0, max_y: 0.0 };

        // trees and rocks, including neighbours whose shadows reach into this chunk
        const MARGIN: f32 = 14.0;
        let mut shade = Vec::new();
        for gz in ((oz - MARGIN) / CELL).floor() as i32..=((oz + CHUNK + MARGIN) / CELL).ceil() as i32 {
            for gx in ((ox - MARGIN) / CELL).floor() as i32..=((ox + CHUNK + MARGIN) / CELL).ceil() as i32 {
                let Some((kind, inst)) = self.prop_at(gx, gz) else { continue };
                let [x, _, z, sc] = inst.pos_scale;
                if kind < 2 {
                    // canopy shadow lands away from the sun
                    let off = Vec2::new(sun.x, sun.z) / sun.y * 4.5 * sc;
                    shade.push((Vec2::new(x, z) - off, if kind == 0 { 3.4 * sc } else { 2.6 * sc }, 0.7));
                    shade.push((Vec2::new(x, z), 1.8 * sc, 0.45));
                }
                // same placement at every level, so trees do not move when a chunk changes level
                let inside = |v: f32, o: f32| (v / CHUNK).floor() == (o / CHUNK).floor();
                if !inside(x, ox) || !inside(z, oz) {
                    continue;
                }
                let h = inst.pos_scale[1];
                let mut lit = inst;
                lit.yaw_tint[1] *= 0.55 + 0.45 * self.sunlight(x, z, h + 4.0);
                match kind {
                    0 => data.oaks.push(lit),
                    1 => data.pines.push(lit),
                    _ if lod == 0 => data.rocks[kind - 2].push(lit),
                    _ => {}
                }
            }
        }

        let (mut min_y, mut max_y) = (f32::MAX, f32::MIN);
        let mut heights = Vec::with_capacity(n * n);
        let mut light = Vec::with_capacity(n * n);
        for j in 0..n {
            for i in 0..n {
                let (x, z) = (ox + i as f32 * step, oz + j as f32 * step);
                let h = self.height(x, z);
                let nrm = self.normal(x, z, 1.0);
                min_y = min_y.min(h);
                max_y = max_y.max(h);
                let mut lit = self.sunlight(x, z, h);
                if lod < 2 {
                    for &(c, r, dark) in &shade {
                        let d = c.distance(Vec2::new(x, z));
                        if d < r * 1.3 {
                            lit *= 1.0 - dark * (1.0 - smooth(r * 0.5, r * 1.3, d));
                        }
                    }
                }
                heights.push(h);
                light.push(lit);
                data.vertices.push(Vertex { pos: [x, h, z], normal: nrm.to_array(), color: self.ground(h, x, z, nrm, lit), uv: [self.dryness(x, z), 0.0] });
            }
        }
        for j in 0..cells {
            for i in 0..cells {
                let a = (j * n + i) as u32;
                let (b, c, d) = (a + 1, a + n as u32, a + n as u32 + 1);
                data.indices.extend_from_slice(&[a, c, b, b, c, d]);
            }
        }
        // skirts (drawn double-sided by the terrain pipeline)
        let drop = 3.0 + lod as f32 * 3.0;
        let edges: [Box<dyn Fn(usize) -> usize>; 4] = [
            Box::new(|i| i),
            Box::new(move |i| (n - 1) * n + i),
            Box::new(move |i| i * n),
            Box::new(move |i| i * n + n - 1),
        ];
        for edge in &edges {
            let base = data.vertices.len() as u32;
            for i in 0..n {
                let mut v = data.vertices[edge(i)];
                v.pos[1] -= drop;
                data.vertices.push(v);
            }
            for i in 0..cells {
                let (a, b) = (edge(i) as u32, edge(i + 1) as u32);
                let (c, d) = (base + i as u32, base + i as u32 + 1);
                data.indices.extend_from_slice(&[a, c, b, b, c, d]);
            }
        }
        data.min_y = min_y - drop;
        data.max_y = max_y + 14.0;
        if min_y < WATER {
            self.water(&mut data);
        }
        if lod == 0 {
            self.grass(&mut data, &heights, &light, n, step);
        }
        data
    }

    /// Water surface of one chunk; each vertex carries the depth below it.
    fn water(&self, d: &mut ChunkData) {
        const CELLS: usize = 16;
        let step = CHUNK / CELLS as f32;
        let n = CELLS + 1;
        for j in 0..n {
            for i in 0..n {
                let (x, z) = (d.cx as f32 * CHUNK + i as f32 * step, d.cz as f32 * CHUNK + j as f32 * step);
                d.water.push(Vertex { pos: [x, WATER, z], normal: [0.0, 1.0, 0.0], color: [0; 4], uv: [WATER - self.height(x, z), 0.0] });
            }
        }
        for j in 0..CELLS {
            for i in 0..CELLS {
                let a = j * n + i;
                let corners = [a, a + 1, a + n, a + n + 1];
                if corners.iter().any(|&c| d.water[c].uv[0] > -0.3) {
                    let [a, b, c, e] = corners.map(|c| c as u32);
                    d.water_indices.extend_from_slice(&[a, c, b, b, c, e]);
                }
            }
        }
    }

    fn grass(&self, d: &mut ChunkData, heights: &[f32], light: &[f32], n: usize, step: f32) {
        const SPACING: f32 = 1.25;
        let (ox, oz) = (d.cx as f32 * CHUNK, d.cz as f32 * CHUNK);
        let count = (CHUNK / SPACING) as i32;
        let base_x = d.cx * count;
        let base_z = d.cz * count;
        for j in 0..count {
            for i in 0..count {
                let (kx, kz) = (base_x + i, base_z + j);
                let lx = (i as f32 + rand01(kx, kz, self.seed + 201)) * SPACING;
                let lz = (j as f32 + rand01(kx, kz, self.seed + 202)) * SPACING;
                // height and light from the chunk grid, on the same triangles the ground is drawn with
                let (fx, fz) = (lx / step, lz / step);
                let (ix, iz) = ((fx as usize).min(n - 2), (fz as usize).min(n - 2));
                let (u, v) = (fx - ix as f32, fz - iz as f32);
                let at = |g: &[f32]| {
                    let (a, b, c, e) = (g[iz * n + ix], g[iz * n + ix + 1], g[(iz + 1) * n + ix], g[(iz + 1) * n + ix + 1]);
                    if u + v <= 1.0 { a + (b - a) * u + (c - a) * v } else { e + (c - e) * (1.0 - u) + (b - e) * (1.0 - v) }
                };
                let h = at(heights);
                if !(WATER + 1.1..46.0).contains(&h) || self.normal(ox + lx, oz + lz, 1.0).y < 0.86 {
                    continue;
                }
                let scale = 0.4 + 0.45 * rand01(kx, kz, self.seed + 203) * rand01(kx, kz, self.seed + 204) + 0.2 * rand01(kx, kz, self.seed + 205);
                d.grass.push(Instance {
                    pos_scale: [ox + lx, h - 0.05, oz + lz, scale],
                    yaw_tint: [rand01(kx, kz, self.seed + 206) * std::f32::consts::TAU, (0.72 + 0.33 * at(light)) * (0.9 + 0.2 * rand01(kx, kz, self.seed + 207))],
                });
            }
        }
    }
}
