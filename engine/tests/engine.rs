use aether::terrain::{Terrain, CHUNK};
use aether::world::{Frustum, Streamer};
use glam::{Mat4, Vec3};

const T: Terrain = Terrain { seed: 1337 };

#[test]
fn same_seed_same_world_other_seed_differs() {
    let (a, b) = (T.build_chunk(3, -2, 0), T.build_chunk(3, -2, 0));
    assert_eq!(a.vertices, b.vertices);
    assert_eq!(a.oaks, b.oaks);
    assert_ne!(a.vertices, Terrain { seed: 7 }.build_chunk(3, -2, 0).vertices);
}

#[test]
fn neighbouring_chunks_share_their_edge() {
    let (a, b) = (T.build_chunk(0, 0, 0), T.build_chunk(1, 0, 0));
    let edge = |c: &aether::terrain::ChunkData| {
        let mut v: Vec<_> = c.vertices[..33 * 33].iter().filter(|v| v.pos[0] == CHUNK).map(|v| v.pos).collect();
        v.sort_by(|p, q| p[2].total_cmp(&q[2]));
        v
    };
    assert_eq!(edge(&a).len(), 33);
    assert_eq!(edge(&a), edge(&b));
}

#[test]
fn surface_triangles_face_up_and_indices_are_valid() {
    for lod in 0..3u8 {
        let c = T.build_chunk(1, 1, lod);
        let cells = [32usize, 16, 8][lod as usize];
        assert!(c.indices.iter().all(|&i| (i as usize) < c.vertices.len()));
        for t in c.indices[..cells * cells * 6].chunks(3) {
            let p: Vec<Vec3> = t.iter().map(|&i| Vec3::from(c.vertices[i as usize].pos)).collect();
            assert!((p[1] - p[0]).cross(p[2] - p[0]).y > 0.0);
        }
    }
}

#[test]
fn trees_stay_put_across_detail_levels() {
    let (near, mid) = (T.build_chunk(2, 1, 0), T.build_chunk(2, 1, 1));
    assert_eq!(near.oaks, mid.oaks);
    assert_eq!(near.pines, mid.pines);
}

#[test]
fn frustum_keeps_what_is_ahead_and_drops_what_is_behind() {
    let vp = Mat4::perspective_rh(1.2, 2.0, 0.3, 2000.0) * Mat4::look_to_rh(Vec3::ZERO, Vec3::NEG_Z, Vec3::Y);
    let f = Frustum::new(vp);
    assert!(f.sees(Vec3::new(-1.0, -1.0, -20.0), Vec3::new(1.0, 1.0, -10.0)));
    assert!(!f.sees(Vec3::new(-1.0, -1.0, 10.0), Vec3::new(1.0, 1.0, 20.0)));
    assert!(!f.sees(Vec3::new(500.0, -1.0, -20.0), Vec3::new(510.0, 1.0, -10.0)));
}

#[test]
fn streamer_loads_every_chunk_once() {
    let mut s = Streamer::new(T);
    let start = std::time::Instant::now();
    while !s.idle() {
        s.update(Vec3::ZERO);
        s.finished(64);
        assert!(start.elapsed().as_secs() < 120, "streaming stalled at {}", s.loaded.len());
        std::thread::sleep(std::time::Duration::from_millis(1));
    }
    assert_eq!(s.loaded.len(), 441);
}
