//! Platform-independent game state: player movement, camera, touch controls, frame statistics.
use crate::hud::Hud;
use crate::terrain::{Terrain, WATER};
use glam::{Mat4, Vec2, Vec3};

pub const SCALES: [f32; 4] = [1.0, 0.75, 0.6, 0.5];

pub struct Game {
    pub terrain: Terrain,
    pub pos: Vec3,
    pub yaw: f32,
    pub pitch: f32,
    pub time: f32,
    vel_y: f32,
    on_ground: bool,
    pub run: bool,
    pub jump: bool,
    pub keys: [bool; 4], // W S A D
    stick: Option<(u64, Vec2, Vec2)>,
    look: Option<(u64, Vec2)>,
    pub scale_index: usize,
}

impl Game {
    pub fn new(seed: u32) -> Self {
        let terrain = Terrain { seed };
        let h = terrain.height(0.0, 0.0).max(WATER);
        Self {
            terrain,
            pos: Vec3::new(0.0, h + 1.7, 0.0),
            yaw: 0.0,
            pitch: -0.08,
            time: 0.0,
            vel_y: 0.0,
            on_ground: true,
            run: false,
            jump: false,
            keys: [false; 4],
            stick: None,
            look: None,
            scale_index: 1,
        }
    }

    pub fn scale(&self) -> f32 {
        SCALES[self.scale_index]
    }

    pub fn forward(&self) -> Vec3 {
        Vec3::new(-self.yaw.sin(), 0.0, -self.yaw.cos())
    }

    pub fn update(&mut self, dt: f32) {
        let dt = dt.min(0.05);
        self.time += dt;
        let mut mv = Vec2::new(
            (self.keys[3] as i32 - self.keys[2] as i32) as f32,
            (self.keys[0] as i32 - self.keys[1] as i32) as f32,
        );
        if let Some((_, origin, at)) = self.stick {
            let d = (at - origin) / 110.0;
            mv = Vec2::new(d.x, -d.y);
        }
        let mv = mv.clamp_length_max(1.0);
        let f = self.forward();
        let r = Vec3::new(-f.z, 0.0, f.x);
        let speed = if self.run { 11.0 } else { 4.5 };
        self.pos += (f * mv.y + r * mv.x) * speed * dt;
        let floor = self.terrain.height(self.pos.x, self.pos.z).max(WATER - 1.0) + 1.7;
        if self.jump && self.on_ground {
            self.vel_y = 5.0;
        }
        self.vel_y -= 12.0 * dt;
        self.pos.y += self.vel_y * dt;
        // stick to the ground when walking downhill
        if self.pos.y <= floor || (self.on_ground && self.vel_y <= 0.0 && self.pos.y - floor < 0.4) {
            self.pos.y = floor;
            self.vel_y = 0.0;
            self.on_ground = true;
        } else {
            self.on_ground = false;
        }
    }

    pub fn view_proj(&self, aspect: f32) -> Mat4 {
        let dir = Vec3::new(-self.yaw.sin() * self.pitch.cos(), self.pitch.sin(), -self.yaw.cos() * self.pitch.cos());
        Mat4::perspective_rh(68f32.to_radians(), aspect, 0.3, 2000.0) * Mat4::look_to_rh(self.pos, dir, Vec3::Y)
    }

    pub fn turn(&mut self, delta: Vec2) {
        self.yaw -= delta.x * 0.0045;
        self.pitch = (self.pitch - delta.y * 0.0045).clamp(-1.4, 1.4);
    }

    /// [x, y, w, h] of the JUMP, RUN and RES buttons for a screen size.
    pub fn buttons(size: Vec2) -> [[f32; 4]; 3] {
        let u = size.y / 1080.0;
        [
            [size.x - 250.0 * u, size.y - 270.0 * u, 200.0 * u, 200.0 * u],
            [size.x - 470.0 * u, size.y - 200.0 * u, 160.0 * u, 140.0 * u],
            [size.x - 250.0 * u, 40.0 * u, 200.0 * u, 110.0 * u],
        ]
    }

    pub fn touch_start(&mut self, id: u64, p: Vec2, size: Vec2) {
        for (i, b) in Self::buttons(size).iter().enumerate() {
            if p.x >= b[0] && p.x <= b[0] + b[2] && p.y >= b[1] && p.y <= b[1] + b[3] {
                match i {
                    0 => self.jump = true,
                    1 => self.run = !self.run,
                    _ => self.scale_index = (self.scale_index + 1) % SCALES.len(),
                }
                return;
            }
        }
        if p.x < size.x * 0.5 && self.stick.is_none() {
            self.stick = Some((id, p, p));
        } else if self.look.is_none() {
            self.look = Some((id, p));
        }
    }

    pub fn touch_move(&mut self, id: u64, p: Vec2) {
        if let Some(s) = self.stick.as_mut().filter(|s| s.0 == id) {
            s.2 = p;
        }
        if let Some((lid, last)) = self.look {
            if lid == id {
                self.turn(p - last);
                self.look = Some((id, p));
            }
        }
    }

    pub fn touch_end(&mut self, id: u64) {
        self.jump = false;
        if self.stick.is_some_and(|s| s.0 == id) {
            self.stick = None;
        }
        if self.look.is_some_and(|l| l.0 == id) {
            self.look = None;
        }
    }

    pub fn draw_controls(&self, hud: &mut Hud, size: Vec2) {
        let b = Self::buttons(size);
        hud.button(b[0], "JUMP", self.jump);
        hud.button(b[1], "RUN", self.run);
        hud.button(b[2], &format!("RES {:.0}%", self.scale() * 100.0), false);
        if let Some((_, o, at)) = self.stick {
            let u = size.y / 1080.0;
            hud.rect(o.x - 60.0 * u, o.y - 60.0 * u, 120.0 * u, 120.0 * u, [255, 255, 255, 50]);
            hud.rect(at.x - 30.0 * u, at.y - 30.0 * u, 60.0 * u, 60.0 * u, [255, 255, 255, 130]);
        }
    }
}

/// Frame statistics over half-second windows.
#[derive(Default)]
pub struct Stats {
    acc: f32,
    frames: u32,
    worst: f32,
    cpu_acc: f32,
    pub fps: f32,
    pub ms: f32,
    pub worst_ms: f32,
    pub cpu_ms: f32,
}

impl Stats {
    pub fn frame(&mut self, dt: f32, cpu: f32) {
        self.acc += dt;
        self.frames += 1;
        self.worst = self.worst.max(dt);
        self.cpu_acc += cpu;
        if self.acc >= 0.5 {
            self.fps = self.frames as f32 / self.acc;
            self.ms = self.acc / self.frames as f32 * 1000.0;
            self.worst_ms = self.worst * 1000.0;
            self.cpu_ms = self.cpu_acc / self.frames as f32 * 1000.0;
            (self.acc, self.frames, self.worst, self.cpu_acc) = (0.0, 0, 0.0, 0.0);
        }
    }
}
