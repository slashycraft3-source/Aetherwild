//! Aether: a small frame-rate-first engine for Project Earth (wgpu + winit).
pub mod game;
pub mod hud;
pub mod assets;
pub mod render;
pub mod terrain;
pub mod world;

use game::{Game, Stats};
use glam::Vec2;
use hud::Hud;
use render::{FrameInfo, Renderer};
use std::sync::Arc;
use std::time::Instant;
use winit::application::ApplicationHandler;
use winit::event::{DeviceEvent, ElementState, TouchPhase, WindowEvent};
use winit::event_loop::{ActiveEventLoop, ControlFlow, EventLoop};
use winit::keyboard::{KeyCode, PhysicalKey};
use winit::window::{Window, WindowId};

/// Text shown top-left on every platform.
pub fn draw_stats(hud: &mut Hud, size: Vec2, s: &Stats, info: FrameInfo, mode: &str, workers: usize) {
    let px = (size.y / 270.0).floor().max(2.0);
    let lines = [
        format!("{:.0} FPS  {:.1} MS  WORST {:.1}", s.fps, s.ms, s.worst_ms),
        format!("CPU {:.1} MS  {} THREADS  {}", s.cpu_ms, workers + 1, mode),
        format!("TRIS {}K  DRAWS {}  CHUNKS {}", info.triangles / 1000, info.draws, info.chunks_drawn),
    ];
    for (i, l) in lines.iter().enumerate() {
        hud.text(px * 6.0, px * 6.0 + i as f32 * px * 10.0, px, l);
    }
}

struct Gfx {
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    config: wgpu::SurfaceConfiguration,
    renderer: Renderer,
    mode: &'static str,
}

struct App {
    instance: wgpu::Instance,
    gfx: Option<Gfx>,
    game: Game,
    streamer: world::Streamer,
    hud: Hud,
    stats: Stats,
    info: FrameInfo,
    last: Instant,
    mouse_down: bool,
}

impl App {
    fn new() -> Self {
        let game = Game::new(1337);
        let streamer = world::Streamer::new(game.terrain);
        Self { instance: wgpu::Instance::new(&Default::default()), gfx: None, game, streamer, hud: Hud::default(), stats: Stats::default(), info: FrameInfo::default(), last: Instant::now(), mouse_down: false }
    }

    fn create_gfx(&mut self, el: &ActiveEventLoop) -> Result<Gfx, String> {
        let window = Arc::new(el.create_window(Window::default_attributes().with_title("Aether")).map_err(|e| e.to_string())?);
        let surface = self.instance.create_surface(window.clone()).map_err(|e| e.to_string())?;
        let (renderer, adapter) = pollster::block_on(Renderer::new(&self.instance, Some(&surface)))?;
        let caps = surface.get_capabilities(&adapter);
        // uncapped where the driver allows it: Mailbox (no tearing), then Immediate, else screen sync
        use wgpu::PresentMode as P;
        let (present_mode, mode) = [(P::Mailbox, "MAILBOX"), (P::Immediate, "IMMEDIATE")]
            .into_iter()
            .find(|(m, _)| caps.present_modes.contains(m))
            .unwrap_or((P::Fifo, "VSYNC ONLY"));
        let size = window.inner_size();
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format: renderer.format,
            width: size.width.max(1),
            height: size.height.max(1),
            present_mode,
            desired_maximum_frame_latency: 2,
            alpha_mode: caps.alpha_modes[0],
            view_formats: vec![],
        };
        surface.configure(&renderer.device, &config);
        Ok(Gfx { window, surface, config, renderer, mode })
    }

    fn frame(&mut self) {
        let Some(gfx) = self.gfx.as_mut() else { return };
        let now = Instant::now();
        let dt = (now - self.last).as_secs_f32();
        self.last = now;
        let frame = match gfx.surface.get_current_texture() {
            Ok(f) => f,
            Err(_) => {
                gfx.surface.configure(&gfx.renderer.device, &gfx.config);
                return;
            }
        };
        let cpu = Instant::now();
        self.game.update(dt);
        for key in self.streamer.update(self.game.pos) {
            gfx.renderer.remove_chunk(key);
        }
        for chunk in self.streamer.finished(4) {
            gfx.renderer.add_chunk(chunk);
        }
        let size = Vec2::new(gfx.config.width as f32, gfx.config.height as f32);
        self.hud.clear();
        draw_stats(&mut self.hud, size, &self.stats, self.info, gfx.mode, self.streamer.workers);
        self.game.draw_controls(&mut self.hud, size);
        let view = frame.texture.create_view(&Default::default());
        self.info = gfx.renderer.render(&view, gfx.config.width, gfx.config.height, self.game.scale(), self.game.view_proj(size.x / size.y), self.game.pos, self.game.time, &self.hud);
        self.stats.frame(dt, cpu.elapsed().as_secs_f32());
        frame.present();
    }
}

impl ApplicationHandler for App {
    fn resumed(&mut self, el: &ActiveEventLoop) {
        // Android destroys the window when backgrounded, so graphics are rebuilt here each time
        match self.create_gfx(el) {
            Ok(g) => {
                self.gfx = Some(g);
                // the new device holds no chunks: stream them again
                self.streamer.loaded.clear();
                self.last = Instant::now();
            }
            Err(e) => {
                log::error!("graphics init failed: {e}");
                el.exit();
            }
        }
    }

    fn suspended(&mut self, _el: &ActiveEventLoop) {
        self.gfx = None;
    }

    fn window_event(&mut self, el: &ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        match event {
            WindowEvent::CloseRequested => el.exit(),
            WindowEvent::Resized(s) => {
                if let Some(g) = self.gfx.as_mut() {
                    g.config.width = s.width.max(1);
                    g.config.height = s.height.max(1);
                    g.surface.configure(&g.renderer.device, &g.config);
                }
            }
            WindowEvent::Touch(t) => {
                let Some(g) = self.gfx.as_ref() else { return };
                let size = Vec2::new(g.config.width as f32, g.config.height as f32);
                let p = Vec2::new(t.location.x as f32, t.location.y as f32);
                match t.phase {
                    TouchPhase::Started => self.game.touch_start(t.id, p, size),
                    TouchPhase::Moved => self.game.touch_move(t.id, p),
                    TouchPhase::Ended | TouchPhase::Cancelled => self.game.touch_end(t.id),
                }
            }
            WindowEvent::KeyboardInput { event, .. } => {
                let down = event.state == ElementState::Pressed;
                if let PhysicalKey::Code(c) = event.physical_key {
                    match c {
                        KeyCode::KeyW => self.game.keys[0] = down,
                        KeyCode::KeyS => self.game.keys[1] = down,
                        KeyCode::KeyA => self.game.keys[2] = down,
                        KeyCode::KeyD => self.game.keys[3] = down,
                        KeyCode::Space => self.game.jump = down,
                        KeyCode::ShiftLeft => self.game.run = down,
                        KeyCode::F1 if down => self.game.scale_index = (self.game.scale_index + 1) % game::SCALES.len(),
                        KeyCode::Escape => el.exit(),
                        _ => {}
                    }
                }
            }
            WindowEvent::MouseInput { state, .. } => self.mouse_down = state == ElementState::Pressed,
            WindowEvent::RedrawRequested => self.frame(),
            _ => {}
        }
    }

    fn device_event(&mut self, _el: &ActiveEventLoop, _id: winit::event::DeviceId, event: DeviceEvent) {
        if let DeviceEvent::MouseMotion { delta } = event {
            if self.mouse_down && !cfg!(target_os = "android") {
                self.game.turn(Vec2::new(delta.0 as f32, delta.1 as f32));
            }
        }
    }

    fn about_to_wait(&mut self, _el: &ActiveEventLoop) {
        if let Some(g) = &self.gfx {
            g.window.request_redraw(); // no frame limiter
        }
    }
}

pub fn run(event_loop: EventLoop<()>) {
    event_loop.set_control_flow(ControlFlow::Poll);
    if let Err(e) = event_loop.run_app(&mut App::new()) {
        log::error!("event loop: {e}");
    }
}

#[cfg(target_os = "android")]
#[no_mangle]
fn android_main(app: winit::platform::android::activity::AndroidApp) {
    use winit::platform::android::EventLoopBuilderExtAndroid;
    android_logger::init_once(android_logger::Config::default().with_max_level(log::LevelFilter::Info));
    let event_loop = EventLoop::builder().with_android_app(app).build().expect("event loop");
    run(event_loop);
}
