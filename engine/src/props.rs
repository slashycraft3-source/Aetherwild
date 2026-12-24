//! Low-poly tree and rock meshes generated in code (no asset files).
use crate::terrain::{rand01, Vertex};
use glam::Vec3;
use std::f32::consts::TAU;

#[derive(Default)]
pub struct Mesh {
    pub vertices: Vec<Vertex>,
    pub indices: Vec<u32>,
}

impl Mesh {
    fn tri(&mut self, p: [Vec3; 3], centre: Vec3, color: [u8; 4]) {
        // smooth "round" normals from the part's centre
        let base = self.vertices.len() as u32;
        for v in p {
            self.vertices.push(Vertex { pos: v.to_array(), normal: (v - centre).normalize_or(Vec3::Y).to_array(), color });
        }
        self.indices.extend_from_slice(&[base, base + 1, base + 2]);
    }

    fn cone(&mut self, y0: f32, y1: f32, r0: f32, r1: f32, sides: u32, color: [u8; 4]) {
        let centre = Vec3::new(0.0, (y0 + y1) * 0.5 - (y1 - y0) * 0.3, 0.0);
        for i in 0..sides {
            let a = i as f32 / sides as f32 * TAU;
            let b = (i + 1) as f32 / sides as f32 * TAU;
            let p0 = Vec3::new(a.cos() * r0, y0, a.sin() * r0);
            let p1 = Vec3::new(b.cos() * r0, y0, b.sin() * r0);
            let q0 = Vec3::new(a.cos() * r1, y1, a.sin() * r1);
            let q1 = Vec3::new(b.cos() * r1, y1, b.sin() * r1);
            self.tri([p0, q0, p1], centre, color);
            if r1 > 0.0 {
                self.tri([p1, q0, q1], centre, color);
            }
        }
    }

    /// Octahedron, optionally subdivided once, with deterministic radial jitter.
    fn blob(&mut self, centre: Vec3, radius: Vec3, detail: bool, jitter: f32, seed: u32, color: [u8; 4]) {
        let dirs = [Vec3::X, Vec3::Z, Vec3::NEG_X, Vec3::NEG_Z];
        let shape = |d: Vec3| {
            let d = d.normalize();
            let k = 1.0 + jitter * (rand01((d.x * 97.0) as i32, (d.z * 89.0 + d.y * 53.0) as i32, seed) - 0.5);
            centre + d * radius * k
        };
        for i in 0..4 {
            for (pole, flip) in [(Vec3::Y, false), (Vec3::NEG_Y, true)] {
                let (mut a, mut b) = (dirs[i], dirs[(i + 1) % 4]);
                if flip {
                    std::mem::swap(&mut a, &mut b);
                }
                let faces = if detail {
                    let (ab, bp, pa) = ((a + b).normalize(), (b + pole).normalize(), (pole + a).normalize());
                    vec![[a, pa, ab], [ab, bp, b], [ab, pa, bp], [pa, pole, bp]]
                } else {
                    vec![[a, pole, b]]
                };
                for f in faces {
                    self.tri([shape(f[0]), shape(f[1]), shape(f[2])], centre, color);
                }
            }
        }
    }
}

const BARK: [u8; 4] = [74, 52, 34, 255];

pub fn oak(near: bool) -> Mesh {
    let mut m = Mesh::default();
    m.cone(0.0, 3.2, 0.38, 0.22, if near { 7 } else { 4 }, BARK);
    let leaf = [52, 104, 34, 255];
    if near {
        m.blob(Vec3::new(0.0, 4.6, 0.0), Vec3::new(2.4, 1.9, 2.4), true, 0.5, 1, leaf);
        m.blob(Vec3::new(1.5, 3.8, 0.6), Vec3::new(1.5, 1.2, 1.5), true, 0.5, 2, [44, 90, 30, 255]);
        m.blob(Vec3::new(-1.3, 4.0, -0.8), Vec3::new(1.6, 1.3, 1.6), true, 0.5, 3, [62, 116, 38, 255]);
        m.blob(Vec3::new(0.2, 5.8, -0.2), Vec3::new(1.4, 1.1, 1.4), true, 0.5, 4, [66, 122, 40, 255]);
    } else {
        m.blob(Vec3::new(0.0, 4.5, 0.0), Vec3::new(2.9, 2.2, 2.9), false, 0.3, 1, leaf);
    }
    m
}

pub fn pine(near: bool) -> Mesh {
    let mut m = Mesh::default();
    let sides = if near { 9 } else { 5 };
    m.cone(0.0, 2.0, 0.3, 0.2, if near { 6 } else { 3 }, BARK);
    let green = [34, 80, 46, 255];
    if near {
        m.cone(1.4, 5.0, 2.2, 0.0, sides, green);
        m.cone(3.2, 6.8, 1.7, 0.0, sides, [38, 88, 50, 255]);
        m.cone(5.0, 8.6, 1.2, 0.0, sides, [44, 96, 54, 255]);
    } else {
        m.cone(1.4, 8.6, 2.1, 0.0, sides, green);
    }
    m
}

pub fn rock() -> Mesh {
    let mut m = Mesh::default();
    m.blob(Vec3::new(0.0, 0.35, 0.0), Vec3::new(1.2, 0.8, 1.0), true, 0.7, 9, [112, 108, 102, 255]);
    m
}
