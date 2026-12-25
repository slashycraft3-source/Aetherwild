//! wgpu renderer. 3D is drawn at an internal resolution and upscaled; the HUD is drawn at native resolution.
use crate::hud::{Hud, HudVertex};
use crate::assets::{self, Mesh, Model, TEX};
use crate::terrain::{ChunkData, Instance, Vertex, CHUNK, SUN, WATER};
use crate::world::Frustum;
use bytemuck::{Pod, Zeroable};
use glam::{Mat4, Vec3};
use std::collections::HashMap;
use wgpu::util::DeviceExt;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct Globals {
    view_proj: [[f32; 4]; 4],
    inv_view_proj: [[f32; 4]; 4],
    cam: [f32; 4],
    sun: [f32; 4],
    sky_top: [f32; 4],
    sky_hor: [f32; 4],
}

struct GpuMesh {
    vb: wgpu::Buffer,
    ib: wgpu::Buffer,
    count: u32,
}

struct GpuChunk {
    mesh: GpuMesh,
    water: Option<GpuMesh>,
    min: Vec3,
    max: Vec3,
    /// oak, pine, rock a, rock b, grass
    inst: [Option<(wgpu::Buffer, u32)>; 5],
}

/// [solid, cut-out]
type GpuModel = [Option<GpuMesh>; 2];

#[derive(Default, Clone, Copy)]
pub struct FrameInfo {
    pub triangles: u64,
    pub draws: u32,
    pub chunks_drawn: u32,
}

pub struct Renderer {
    pub device: wgpu::Device,
    pub queue: wgpu::Queue,
    pub format: wgpu::TextureFormat,
    globals: wgpu::Buffer,
    globals_bg: wgpu::BindGroup,
    terrain_pl: wgpu::RenderPipeline,
    /// [solid, cut-out]
    prop_pl: [wgpu::RenderPipeline; 2],
    water_pl: wgpu::RenderPipeline,
    sky_pl: wgpu::RenderPipeline,
    blit_pl: wgpu::RenderPipeline,
    blit_layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    hud_pl: wgpu::RenderPipeline,
    hud_buf: wgpu::Buffer,
    hud_bg: wgpu::BindGroup,
    hud_vb: wgpu::Buffer,
    target: Option<(u32, u32, wgpu::TextureView, wgpu::TextureView, wgpu::BindGroup)>,
    /// [kind][near, middle, far]
    models: Vec<[GpuModel; 3]>,
    chunks: HashMap<(i32, i32), GpuChunk>,
}

const DEPTH: wgpu::TextureFormat = wgpu::TextureFormat::Depth24Plus;
const HUD_MAX: u64 = 120_000;
/// Metres: full tree models inside the first distance, lighter ones to the second, flat pictures beyond.
const NEAR_TREES: f32 = 40.0;
const MID_TREES: f32 = 120.0;
const GRASS_RANGE: f32 = 55.0;
const GRASS: usize = 4;

fn upload_textures(device: &wgpu::Device, queue: &wgpu::Queue, layers: &[Vec<u8>]) -> wgpu::TextureView {
    let levels = TEX.ilog2() + 1;
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: TEX, height: TEX, depth_or_array_layers: layers.len() as u32 },
        mip_level_count: levels,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    use assets::layer::*;
    for (i, data) in layers.iter().enumerate() {
        let cutout = [LEAF, NEEDLES, GRASS, OAK_FAR, PINE_FAR].contains(&(i as u8));
        for (level, mip) in assets::mips(data, cutout).iter().enumerate() {
            let size = TEX >> level;
            queue.write_texture(
                wgpu::TexelCopyTextureInfo { texture: &texture, mip_level: level as u32, origin: wgpu::Origin3d { x: 0, y: 0, z: i as u32 }, aspect: wgpu::TextureAspect::All },
                mip,
                wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(size * 4), rows_per_image: Some(size) },
                wgpu::Extent3d { width: size, height: size, depth_or_array_layers: 1 },
            );
        }
    }
    texture.create_view(&wgpu::TextureViewDescriptor { dimension: Some(wgpu::TextureViewDimension::D2Array), ..Default::default() })
}

fn upload(device: &wgpu::Device, v: &[Vertex], i: &[u32]) -> GpuMesh {
    GpuMesh {
        vb: device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: None, contents: bytemuck::cast_slice(v), usage: wgpu::BufferUsages::VERTEX }),
        ib: device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: None, contents: bytemuck::cast_slice(i), usage: wgpu::BufferUsages::INDEX }),
        count: i.len() as u32,
    }
}

impl Renderer {
    pub async fn new(instance: &wgpu::Instance, surface: Option<&wgpu::Surface<'_>>) -> Result<(Self, wgpu::Adapter), String> {
        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, compatible_surface: surface, force_fallback_adapter: false })
            .await
            .ok_or("no graphics adapter")?;
        let (device, queue) = adapter
            .request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::downlevel_defaults().using_resolution(adapter.limits()), memory_hints: wgpu::MemoryHints::Performance }, None)
            .await
            .map_err(|e| e.to_string())?;
        // non-sRGB target: the shaders output display-ready colours
        let format = match surface {
            Some(s) => {
                let caps = s.get_capabilities(&adapter);
                *caps.formats.iter().find(|f| !f.is_srgb()).or(caps.formats.first()).ok_or("surface has no formats")?
            }
            None => wgpu::TextureFormat::Rgba8Unorm,
        };

        let shader = device.create_shader_module(wgpu::include_wgsl!("shader.wgsl"));
        let blit = device.create_shader_module(wgpu::include_wgsl!("blit.wgsl"));
        let hud_shader = device.create_shader_module(wgpu::include_wgsl!("hud.wgsl"));

        let uniform_entry = wgpu::BindGroupLayoutEntry { binding: 0, visibility: wgpu::ShaderStages::VERTEX_FRAGMENT, ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None }, count: None };
        let uniform_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: None, entries: &[uniform_entry] });
        let world_bg_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: None,
            entries: &[
                uniform_entry,
                wgpu::BindGroupLayoutEntry { binding: 1, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable: true }, view_dimension: wgpu::TextureViewDimension::D2Array, multisampled: false }, count: None },
                wgpu::BindGroupLayoutEntry { binding: 2, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering), count: None },
            ],
        });
        let uniform = |size: u64| device.create_buffer(&wgpu::BufferDescriptor { label: None, size, usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
        let bind = |b: &wgpu::Buffer| device.create_bind_group(&wgpu::BindGroupDescriptor { label: None, layout: &uniform_layout, entries: &[wgpu::BindGroupEntry { binding: 0, resource: b.as_entire_binding() }] });
        let globals = uniform(std::mem::size_of::<Globals>() as u64);
        let loaded = assets::load();
        let textures = upload_textures(&device, &queue, &loaded.textures);
        let tex_sampler = device.create_sampler(&wgpu::SamplerDescriptor { address_mode_u: wgpu::AddressMode::Repeat, address_mode_v: wgpu::AddressMode::Repeat, mag_filter: wgpu::FilterMode::Linear, min_filter: wgpu::FilterMode::Linear, mipmap_filter: wgpu::FilterMode::Linear, anisotropy_clamp: 4, ..Default::default() });
        let globals_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &world_bg_layout,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: globals.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&textures) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::Sampler(&tex_sampler) },
            ],
        });
        let hud_buf = uniform(16);
        let hud_bg = bind(&hud_buf);

        let blit_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: None,
            entries: &[
                wgpu::BindGroupLayoutEntry { binding: 0, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable: true }, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false }, count: None },
                wgpu::BindGroupLayoutEntry { binding: 1, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering), count: None },
            ],
        });
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor { mag_filter: wgpu::FilterMode::Linear, min_filter: wgpu::FilterMode::Linear, ..Default::default() });

        let layout_of = |l: &wgpu::BindGroupLayout| device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: None, bind_group_layouts: &[l], push_constant_ranges: &[] });
        let world_layout = layout_of(&world_bg_layout);
        let hud_layout = layout_of(&uniform_layout);
        let blit_pl_layout = layout_of(&blit_layout);

        let vertex_attrs = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3, 2 => Unorm8x4, 5 => Float32x2];
        let inst_attrs = wgpu::vertex_attr_array![3 => Float32x4, 4 => Float32x2];
        let hud_attrs = wgpu::vertex_attr_array![0 => Float32x2, 1 => Unorm8x4];
        let vlayout = wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<Vertex>() as u64, step_mode: wgpu::VertexStepMode::Vertex, attributes: &vertex_attrs };
        let ilayout = wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<Instance>() as u64, step_mode: wgpu::VertexStepMode::Instance, attributes: &inst_attrs };
        let hlayout = wgpu::VertexBufferLayout { array_stride: std::mem::size_of::<HudVertex>() as u64, step_mode: wgpu::VertexStepMode::Vertex, attributes: &hud_attrs };

        let pipeline = |module: &wgpu::ShaderModule, layout: &wgpu::PipelineLayout, vs: &str, fs: &str, buffers: &[wgpu::VertexBufferLayout], depth: Option<(bool, wgpu::CompareFunction)>, cull: Option<wgpu::Face>, blend: Option<wgpu::BlendState>| {
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: None,
                layout: Some(layout),
                vertex: wgpu::VertexState { module, entry_point: Some(vs), buffers, compilation_options: Default::default() },
                fragment: Some(wgpu::FragmentState { module, entry_point: Some(fs), targets: &[Some(wgpu::ColorTargetState { format, blend, write_mask: wgpu::ColorWrites::ALL })], compilation_options: Default::default() }),
                primitive: wgpu::PrimitiveState { cull_mode: cull, ..Default::default() },
                depth_stencil: depth.map(|(write, cmp)| wgpu::DepthStencilState { format: DEPTH, depth_write_enabled: write, depth_compare: cmp, stencil: Default::default(), bias: Default::default() }),
                multisample: Default::default(),
                multiview: None,
                cache: None,
            })
        };
        let less = Some((true, wgpu::CompareFunction::Less));
        let terrain_pl = pipeline(&shader, &world_layout, "vs_terrain", "fs_terrain", std::slice::from_ref(&vlayout), less, None, None);
        let props_in = [vlayout.clone(), ilayout];
        let prop_pl = [
            pipeline(&shader, &world_layout, "vs_prop", "fs_solid", &props_in, less, Some(wgpu::Face::Back), None),
            pipeline(&shader, &world_layout, "vs_prop", "fs_cutout", &props_in, less, None, None),
        ];
        let water_pl = pipeline(&shader, &world_layout, "vs_water", "fs_water", std::slice::from_ref(&vlayout), Some((false, wgpu::CompareFunction::Less)), None, Some(wgpu::BlendState::ALPHA_BLENDING));
        let sky_pl = pipeline(&shader, &world_layout, "vs_sky", "fs_sky", &[], Some((false, wgpu::CompareFunction::LessEqual)), None, None);
        let blit_pl = pipeline(&blit, &blit_pl_layout, "vs", "fs", &[], None, None, None);
        let hud_pl = pipeline(&hud_shader, &hud_layout, "vs", "fs", &[hlayout], None, None, Some(wgpu::BlendState::ALPHA_BLENDING));

        let make = |m: &Mesh| (!m.indices.is_empty()).then(|| upload(&device, &m.vertices, &m.indices));
        let model = |m: &Model| [make(&m.solid), make(&m.cutout)];
        let models = loaded.models.iter().map(|k| [model(&k[0]), model(&k[1]), model(&k[2])]).collect();
        let hud_vb = device.create_buffer(&wgpu::BufferDescriptor { label: None, size: HUD_MAX * std::mem::size_of::<HudVertex>() as u64, usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });

        Ok((Self { device, queue, format, globals, globals_bg, terrain_pl, prop_pl, water_pl, sky_pl, blit_pl, blit_layout, sampler, hud_pl, hud_buf, hud_bg, hud_vb, target: None, models, chunks: HashMap::new() }, adapter))
    }

    pub fn add_chunk(&mut self, c: ChunkData) {
        let inst = |v: &[Instance]| {
            (!v.is_empty()).then(|| (self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: None, contents: bytemuck::cast_slice(v), usage: wgpu::BufferUsages::VERTEX }), v.len() as u32))
        };
        let (x, z) = (c.cx as f32 * CHUNK, c.cz as f32 * CHUNK);
        let gpu = GpuChunk {
            mesh: upload(&self.device, &c.vertices, &c.indices),
            water: (!c.water_indices.is_empty()).then(|| upload(&self.device, &c.water, &c.water_indices)),
            min: Vec3::new(x - 3.0, c.min_y, z - 3.0),
            max: Vec3::new(x + CHUNK + 3.0, c.max_y.max(WATER + 1.0), z + CHUNK + 3.0),
            inst: [inst(&c.oaks), inst(&c.pines), inst(&c.rocks[0]), inst(&c.rocks[1]), inst(&c.grass)],
        };
        self.chunks.insert((c.cx, c.cz), gpu);
    }

    pub fn remove_chunk(&mut self, key: (i32, i32)) {
        self.chunks.remove(&key);
    }

    fn ensure_target(&mut self, w: u32, h: u32) {
        if self.target.as_ref().is_some_and(|t| t.0 == w && t.1 == h) {
            return;
        }
        let tex = |format, usage| {
            self.device
                .create_texture(&wgpu::TextureDescriptor { label: None, size: wgpu::Extent3d { width: w, height: h, depth_or_array_layers: 1 }, mip_level_count: 1, sample_count: 1, dimension: wgpu::TextureDimension::D2, format, usage, view_formats: &[] })
                .create_view(&Default::default())
        };
        let color = tex(self.format, wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING);
        let depth = tex(DEPTH, wgpu::TextureUsages::RENDER_ATTACHMENT);
        let bg = self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &self.blit_layout,
            entries: &[wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&color) }, wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::Sampler(&self.sampler) }],
        });
        self.target = Some((w, h, color, depth, bg));
    }

    /// Draws one frame into `view` (screen size w x h).
    #[allow(clippy::too_many_arguments)]
    pub fn render(&mut self, view: &wgpu::TextureView, w: u32, h: u32, scale: f32, view_proj: Mat4, eye: Vec3, time: f32, hud: &Hud) -> FrameInfo {
        let (iw, ih) = (((w as f32 * scale) as u32).max(1), ((h as f32 * scale) as u32).max(1));
        self.ensure_target(iw, ih);
        let sun = SUN.normalize();
        let globals = Globals {
            view_proj: view_proj.to_cols_array_2d(),
            inv_view_proj: view_proj.inverse().to_cols_array_2d(),
            cam: [eye.x, eye.y, eye.z, time],
            sun: [sun.x, sun.y, sun.z, 0.0021],
            sky_top: [0.22, 0.42, 0.74, 1.0],
            sky_hor: [0.68, 0.76, 0.84, 1.0],
        };
        self.queue.write_buffer(&self.globals, 0, bytemuck::bytes_of(&globals));
        self.queue.write_buffer(&self.hud_buf, 0, bytemuck::cast_slice(&[w as f32, h as f32, 0.0, 0.0]));
        let hud_n = hud.vertices.len().min(HUD_MAX as usize);
        self.queue.write_buffer(&self.hud_vb, 0, bytemuck::cast_slice(&hud.vertices[..hud_n]));

        // CPU culling; draw near chunks first so the GPU rejects hidden pixels early
        let frustum = Frustum::new(view_proj);
        let mut visible: Vec<&GpuChunk> = self.chunks.values().filter(|c| frustum.sees(c.min, c.max)).collect();
        visible.sort_by_cached_key(|c| (((c.min + c.max) * 0.5 - eye).length_squared()) as u64);

        let mut info = FrameInfo { chunks_drawn: visible.len() as u32, ..Default::default() };
        let (_, _, color, depth, blit_bg) = self.target.as_ref().unwrap();
        let mut enc = self.device.create_command_encoder(&Default::default());
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: None,
                color_attachments: &[Some(wgpu::RenderPassColorAttachment { view: color, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store } })],
                // depth is never read afterwards: discarding it saves bandwidth on tile-based phone GPUs
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment { view: depth, depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(1.0), store: wgpu::StoreOp::Discard }), stencil_ops: None }),
                ..Default::default()
            });
            pass.set_bind_group(0, &self.globals_bg, &[]);
            pass.set_pipeline(&self.terrain_pl);
            for c in &visible {
                pass.set_vertex_buffer(0, c.mesh.vb.slice(..));
                pass.set_index_buffer(c.mesh.ib.slice(..), wgpu::IndexFormat::Uint32);
                pass.draw_indexed(0..c.mesh.count, 0, 0..1);
                info.draws += 1;
                info.triangles += c.mesh.count as u64 / 3;
            }
            for (part, pipeline) in self.prop_pl.iter().enumerate() {
                pass.set_pipeline(pipeline);
                for c in &visible {
                    // distance over the ground from the eye to the chunk
                    let dx = (c.min.x - eye.x).max(eye.x - c.max.x).max(0.0);
                    let dz = (c.min.z - eye.z).max(eye.z - c.max.z).max(0.0);
                    let dist = (dx * dx + dz * dz).sqrt();
                    let detail = if dist < NEAR_TREES { 0 } else if dist < MID_TREES { 1 } else { 2 };
                    for (kind, inst) in c.inst.iter().enumerate() {
                        let Some((buf, n)) = inst else { continue };
                        if kind == GRASS && dist > GRASS_RANGE {
                            continue;
                        }
                        let Some(mesh) = &self.models[kind][detail][part] else { continue };
                        pass.set_vertex_buffer(0, mesh.vb.slice(..));
                        pass.set_vertex_buffer(1, buf.slice(..));
                        pass.set_index_buffer(mesh.ib.slice(..), wgpu::IndexFormat::Uint32);
                        pass.draw_indexed(0..mesh.count, 0, 0..*n);
                        info.draws += 1;
                        info.triangles += (mesh.count as u64 / 3) * *n as u64;
                    }
                }
            }
            pass.set_pipeline(&self.sky_pl);
            pass.draw(0..3, 0..1);
            // transparent water last, far to near
            pass.set_pipeline(&self.water_pl);
            for c in visible.iter().rev() {
                let Some(w) = &c.water else { continue };
                pass.set_vertex_buffer(0, w.vb.slice(..));
                pass.set_index_buffer(w.ib.slice(..), wgpu::IndexFormat::Uint32);
                pass.draw_indexed(0..w.count, 0, 0..1);
                info.draws += 1;
                info.triangles += w.count as u64 / 3;
            }
        }
        {
            let mut pass = enc.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: None,
                color_attachments: &[Some(wgpu::RenderPassColorAttachment { view, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::BLACK), store: wgpu::StoreOp::Store } })],
                ..Default::default()
            });
            pass.set_pipeline(&self.blit_pl);
            pass.set_bind_group(0, blit_bg, &[]);
            pass.draw(0..3, 0..1);
            if hud_n > 0 {
                pass.set_pipeline(&self.hud_pl);
                pass.set_bind_group(0, &self.hud_bg, &[]);
                pass.set_vertex_buffer(0, self.hud_vb.slice(..));
                pass.draw(0..hud_n as u32, 0..1);
            }
        }
        self.queue.submit([enc.finish()]);
        info
    }
}
