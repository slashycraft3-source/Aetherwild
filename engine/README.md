# Aether engine

A small game engine written in Rust for this project, built for frame rate. The Godot game in
the repository root is unchanged.

## What it does
- Procedural terrain in 64 m chunks with three levels of detail, streamed on worker threads and culled on the CPU.
- Blender-made trees and rocks (`../blender`, `../assets`); full model near you, a lighter one further out,
  and a flat picture (drawn once by a small CPU rasteriser at start-up) in the distance.
- Textured ground, grass tufts near the camera, moving clouds, water shaded by depth with shore foam.
- Hill and tree shadows calculated once on the CPU when a chunk is built, so they cost nothing per frame.
- Per-vertex lighting, adjustable internal resolution (`RES` button), no frame limiter.

## Not there yet (compared with the Godot version)
Weather, rain, water simulation, normal maps, moving shadows, audio, animals, buildings, collision with
trees and rocks. **Frame rate has not been measured on a phone.**

## Build
The models are not stored in git. Generate them first: `python blender/make_models.py assets/models`
(from the repository root; needs `pip install bpy`).

- Desktop: `cargo run --release`; offscreen frame: `cargo run --release -- --shot frame.png` (`VIEW=forest|shore|hills`)
- Tests: `cargo test --release`
- Android: `android/build_apk.sh` (CI: the "Rust engine APK" workflow, artifact `AetherEngine-apk`)

Controls: left half moves, right half looks, `JUMP`, `RUN`, `RES`.
The overlay shows FPS, frame time, worst frame, CPU time, triangles, draws and chunks.
