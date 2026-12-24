//! Deterministic procedural terrain: height function, chunk meshes (3 levels of detail) and prop placement.
//! Pure CPU code, safe to run on any thread.
use bytemuck::{Pod, Zeroable};
use glam::{Vec2, Vec3};

pub const CHUNK: f32 = 64.0;
pub const WATER: f32 = 2.0;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable, Debug, PartialEq)]
pub struct Vertex {
    pub pos: [f32; 3],
    pub normal: [f32; 3],
    pub color: [u8; 4],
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
    pub rocks: Vec<Instance>,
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

    fn color(&self, x: f32, z: f32, h: f32, n: Vec3) -> [u8; 4] {
        let v = fbm(Vec2::new(x, z) / 23.0, self.seed + 71, 3);
        let slope = 1.0 - n.y;
        let mut c = Vec3::new(0.16, 0.30, 0.08).lerp(Vec3::new(0.36, 0.38, 0.14), smooth(-0.25, 0.35, v));
        c = c.lerp(Vec3::new(0.52, 0.45, 0.31), 1.0 - smooth(WATER + 0.6, WATER + 1.8, h));
        c = c.lerp(Vec3::new(0.34, 0.32, 0.30), smooth(0.18, 0.34, slope));
        c = c.lerp(Vec3::new(0.90, 0.92, 0.96), smooth(52.0, 62.0, h + v * 9.0) * (1.0 - smooth(0.4, 0.6, slope)));
        c *= 0.92 + 0.16 * rand01((x * 2.0) as i32, (z * 2.0) as i32, self.seed + 5);
        [(c.x * 255.0).clamp(0.0, 255.0) as u8, (c.y * 255.0).clamp(0.0, 255.0) as u8, (c.z * 255.0).clamp(0.0, 255.0) as u8, 255]
    }

    /// lod 0 = 32 cells + props, 1 = 16 cells + trees, 2 = 8 cells, terrain only.
    /// Vertices are in world space. A downward skirt hides cracks between neighbouring detail levels.
    pub fn build_chunk(&self, cx: i32, cz: i32, lod: u8) -> ChunkData {
        let cells: usize = match lod { 0 => 32, 1 => 16, _ => 8 };
        let step = CHUNK / cells as f32;
        let (ox, oz) = (cx as f32 * CHUNK, cz as f32 * CHUNK);
        let n = cells + 1;
        let mut vertices = Vec::with_capacity(n * n + 4 * n);
        let (mut min_y, mut max_y) = (f32::MAX, f32::MIN);
        for j in 0..n {
            for i in 0..n {
                let (x, z) = (ox + i as f32 * step, oz + j as f32 * step);
                let h = self.height(x, z);
                let nrm = self.normal(x, z, 1.0);
                min_y = min_y.min(h);
                max_y = max_y.max(h);
                vertices.push(Vertex { pos: [x, h, z], normal: nrm.to_array(), color: self.color(x, z, h, nrm) });
            }
        }
        let mut indices = Vec::with_capacity(cells * cells * 6 + cells * 24);
        for j in 0..cells {
            for i in 0..cells {
                let a = (j * n + i) as u32;
                let (b, c, d) = (a + 1, a + n as u32, a + n as u32 + 1);
                indices.extend_from_slice(&[a, c, b, b, c, d]);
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
            let base = vertices.len() as u32;
            for i in 0..n {
                let mut v = vertices[edge(i)];
                v.pos[1] -= drop;
                vertices.push(v);
            }
            for i in 0..cells {
                let (a, b) = (edge(i) as u32, edge(i + 1) as u32);
                let (c, d) = (base + i as u32, base + i as u32 + 1);
                indices.extend_from_slice(&[a, c, b, b, c, d]);
            }
        }
        let mut data = ChunkData { cx, cz, lod, vertices, indices, oaks: vec![], pines: vec![], rocks: vec![], min_y: min_y - drop, max_y: max_y + 14.0 };
        if lod < 2 {
            self.scatter(&mut data);
        }
        data
    }

    /// Jittered grid placement, identical at every detail level so trees do not move when the chunk changes level.
    fn scatter(&self, d: &mut ChunkData) {
        const CELL: f32 = 6.0;
        let (ox, oz) = (d.cx as f32 * CHUNK, d.cz as f32 * CHUNK);
        let first_x = (ox / CELL).ceil() as i32;
        let first_z = (oz / CELL).ceil() as i32;
        let last_x = ((ox + CHUNK) / CELL).ceil() as i32;
        let last_z = ((oz + CHUNK) / CELL).ceil() as i32;
        for gz in first_z..last_z {
            for gx in first_x..last_x {
                let x = (gx as f32 + rand01(gx, gz, self.seed + 101) * 0.8) * CELL;
                let z = (gz as f32 + rand01(gx, gz, self.seed + 102) * 0.8) * CELL;
                let h = self.height(x, z);
                if h < WATER + 1.0 || self.normal(x, z, 1.0).y < 0.82 {
                    continue;
                }
                let roll = rand01(gx, gz, self.seed + 103);
                let inst = |scale: f32| Instance {
                    pos_scale: [x, h - 0.15, z, scale],
                    yaw_tint: [rand01(gx, gz, self.seed + 104) * std::f32::consts::TAU, 0.85 + 0.3 * rand01(gx, gz, self.seed + 105)],
                };
                let sc = 0.7 + 0.7 * rand01(gx, gz, self.seed + 106);
                if h < 46.0 && roll < smooth(-0.05, 0.3, self.forest(x, z)) * 0.8 + 0.01 {
                    if h > 24.0 || rand01(gx, gz, self.seed + 107) < 0.25 {
                        d.pines.push(inst(sc));
                    } else {
                        d.oaks.push(inst(sc));
                    }
                } else if d.lod == 0 && roll > 0.975 {
                    d.rocks.push(inst(sc));
                }
            }
        }
    }
}
