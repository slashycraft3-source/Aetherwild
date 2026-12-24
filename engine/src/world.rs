//! Chunk streaming on a worker pool (every spare core) and view-frustum culling.
use crate::terrain::{ChunkData, Terrain, CHUNK};
use glam::{Mat4, Vec3, Vec4};
use std::collections::HashMap;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};

pub const RADIUS: i32 = 10;

pub fn lod_for(dx: i32, dz: i32) -> u8 {
    match dx.abs().max(dz.abs()) {
        0..=2 => 0,
        3..=5 => 1,
        _ => 2,
    }
}

pub struct Streamer {
    jobs: Sender<(i32, i32, u8)>,
    done: Receiver<ChunkData>,
    pub workers: usize,
    /// detail level of the chunk currently on the GPU
    pub loaded: HashMap<(i32, i32), u8>,
    pending: HashMap<(i32, i32), u8>,
    offsets: Vec<(i32, i32)>,
}

impl Streamer {
    pub fn new(terrain: Terrain) -> Self {
        let workers = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).saturating_sub(1).max(1);
        let (jobs, job_rx) = channel::<(i32, i32, u8)>();
        let (done_tx, done) = channel();
        let job_rx = Arc::new(Mutex::new(job_rx));
        for _ in 0..workers {
            let (rx, tx) = (job_rx.clone(), done_tx.clone());
            std::thread::spawn(move || loop {
                let job = rx.lock().unwrap().recv();
                let Ok((cx, cz, lod)) = job else { break };
                if tx.send(terrain.build_chunk(cx, cz, lod)).is_err() {
                    break;
                }
            });
        }
        let mut offsets: Vec<(i32, i32)> = (-RADIUS..=RADIUS).flat_map(|z| (-RADIUS..=RADIUS).map(move |x| (x, z))).collect();
        offsets.sort_by_key(|(x, z)| x * x + z * z);
        Self { jobs, done, workers, loaded: HashMap::new(), pending: HashMap::new(), offsets }
    }

    /// Request missing chunks (nearest first) and return the keys that are now out of range.
    pub fn update(&mut self, pos: Vec3) -> Vec<(i32, i32)> {
        let pc = ((pos.x / CHUNK).floor() as i32, (pos.z / CHUNK).floor() as i32);
        for &(dx, dz) in &self.offsets {
            if self.pending.len() >= self.workers * 2 {
                break;
            }
            let key = (pc.0 + dx, pc.1 + dz);
            let lod = lod_for(dx, dz);
            if self.loaded.get(&key) != Some(&lod) && !self.pending.contains_key(&key) {
                self.pending.insert(key, lod);
                let _ = self.jobs.send((key.0, key.1, lod));
            }
        }
        let gone: Vec<_> = self.loaded.keys().copied().filter(|k| (k.0 - pc.0).abs().max((k.1 - pc.1).abs()) > RADIUS + 1).collect();
        for k in &gone {
            self.loaded.remove(k);
        }
        gone
    }

    pub fn finished(&mut self, max: usize) -> Vec<ChunkData> {
        let mut out = Vec::new();
        while out.len() < max {
            let Ok(c) = self.done.try_recv() else { break };
            self.pending.remove(&(c.cx, c.cz));
            self.loaded.insert((c.cx, c.cz), c.lod);
            out.push(c);
        }
        out
    }

    pub fn idle(&self) -> bool {
        self.pending.is_empty() && self.loaded.len() >= self.offsets.len()
    }
}

pub struct Frustum([Vec4; 6]);

impl Frustum {
    /// Planes of a right-handed view-projection with depth range 0..1.
    pub fn new(vp: Mat4) -> Self {
        let (r0, r1, r2, r3) = (vp.row(0), vp.row(1), vp.row(2), vp.row(3));
        Self([r3 + r0, r3 - r0, r3 + r1, r3 - r1, r2, r3 - r2])
    }

    pub fn sees(&self, min: Vec3, max: Vec3) -> bool {
        self.0.iter().all(|p| {
            let v = Vec3::new(
                if p.x >= 0.0 { max.x } else { min.x },
                if p.y >= 0.0 { max.y } else { min.y },
                if p.z >= 0.0 { max.z } else { min.z },
            );
            p.x * v.x + p.y * v.y + p.z * v.z + p.w >= 0.0
        })
    }
}
