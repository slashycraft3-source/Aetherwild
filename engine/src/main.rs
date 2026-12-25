//! Desktop runner. `--shot FILE` renders one frame without a window and prints timings.
#[cfg(not(target_os = "android"))]
fn main() {
    env_logger::init();
    let args: Vec<String> = std::env::args().collect();
    if args.get(1).map(String::as_str) == Some("--shot") {
        shot(args.get(2).map(String::as_str).unwrap_or("shot.png"));
    } else {
        aether::run(winit::event_loop::EventLoop::new().expect("event loop"));
    }
}

#[cfg(target_os = "android")]
fn main() {}

#[cfg(not(target_os = "android"))]
fn shot(path: &str) {
    use aether::{game::Game, hud::Hud, render::Renderer, world::Streamer};
    use std::time::Instant;
    let (w, h) = (1600u32, 720u32);
    let mut game = Game::new(1337);
    if let Ok(y) = std::env::var("YAW") {
        game.yaw = y.parse().unwrap_or(0.0);
    }
    // VIEW=forest|shore|hills moves the camera to the nearest such place
    if let Ok(want) = std::env::var("VIEW") {
        use aether::terrain::WATER;
        let t = game.terrain;
        'search: for i in 0..40_000 {
            let (a, d) = (i as f32 * 2.4, (i as f32).sqrt() * 6.0);
            let (x, z) = (a.cos() * d, a.sin() * d);
            let h = t.height(x, z);
            let found = match want.as_str() {
                "forest" => t.forest(x, z) > 0.22 && h > WATER + 3.0 && h < 22.0,
                "shore" => (WATER + 0.3..WATER + 1.0).contains(&h),
                _ => h > 45.0,
            };
            if found {
                game.pos = glam::Vec3::new(x, h.max(WATER) + 1.7, z);
                if want == "shore" {
                    // face the deepest direction
                    let depth = |k: usize| {
                        let y = k as f32 * std::f32::consts::TAU / 32.0;
                        let dir = glam::Vec2::new(-y.sin(), -y.cos());
                        (1..12).map(|s| WATER - t.height(x + dir.x * s as f32 * 5.0, z + dir.y * s as f32 * 5.0)).sum::<f32>()
                    };
                    let best = (0..32).max_by(|&a, &b| depth(a).total_cmp(&depth(b))).unwrap_or(0);
                    game.yaw = best as f32 * std::f32::consts::TAU / 32.0;
                }
                break 'search;
            }
        }
    }
    let instance = wgpu::Instance::new(&Default::default());
    let (mut r, adapter) = pollster::block_on(Renderer::new(&instance, None)).expect("renderer");
    println!("adapter: {}", adapter.get_info().name);
    let mut streamer = Streamer::new(game.terrain);
    let t0 = Instant::now();
    while !streamer.idle() {
        streamer.update(game.pos);
        for c in streamer.finished(64) {
            r.add_chunk(c);
        }
        std::thread::sleep(std::time::Duration::from_millis(2));
    }
    println!("streamed {} chunks in {:.2} s on {} workers", streamer.loaded.len(), t0.elapsed().as_secs_f32(), streamer.workers);
    let tex = r.device.create_texture(&wgpu::TextureDescriptor { label: None, size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 }, mip_level_count: 1, sample_count: 1, dimension: wgpu::TextureDimension::D2, format: r.format, usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC, view_formats: &[] });
    let view = tex.create_view(&Default::default());
    let size = glam::Vec2::new(w as f32, h as f32);
    let mut hud = Hud::default();
    let mut info = Default::default();
    let mut ms = 0.0;
    for i in 0..4 {
        let t = Instant::now();
        hud.clear();
        aether::draw_stats(&mut hud, size, &Default::default(), info, "OFFSCREEN", streamer.workers);
        game.draw_controls(&mut hud, size);
        info = r.render(&view, w, h, game.scale(), game.view_proj(size.x / size.y), game.pos, 3.0, &hud);
        r.device.poll(wgpu::Maintain::Wait);
        if i > 0 {
            ms += t.elapsed().as_secs_f32() * 1000.0 / 3.0;
        }
    }
    println!("triangles {}  draws {}  chunks drawn {}  frame {:.1} ms (this machine)", info.triangles, info.draws, info.chunks_drawn, ms);

    let row = (w * 4).div_ceil(256) * 256;
    let buf = r.device.create_buffer(&wgpu::BufferDescriptor { label: None, size: (row * h) as u64, usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ, mapped_at_creation: false });
    let mut enc = r.device.create_command_encoder(&Default::default());
    enc.copy_texture_to_buffer(tex.as_image_copy(), wgpu::TexelCopyBufferInfo { buffer: &buf, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(row), rows_per_image: None } }, wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 });
    r.queue.submit([enc.finish()]);
    buf.slice(..).map_async(wgpu::MapMode::Read, |res| res.expect("map"));
    r.device.poll(wgpu::Maintain::Wait);
    let data = buf.slice(..).get_mapped_range();
    let pixels: Vec<u8> = data.chunks(row as usize).flat_map(|line| line[..(w * 4) as usize].to_vec()).collect();
    let mut e = png::Encoder::new(std::fs::File::create(path).expect("create png"), w, h);
    e.set_color(png::ColorType::Rgba);
    e.set_depth(png::BitDepth::Eight);
    e.write_header().and_then(|mut wr| wr.write_image_data(&pixels)).expect("write png");
    println!("saved {path}");
}
