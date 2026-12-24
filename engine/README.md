# Aether engine

A small game engine written in Rust for this project, built for frame rate. The Godot game in
the repository root is unchanged.

## What it does
- Procedural terrain with three levels of detail, trees, rocks, a flat water plane and a sky.
- Chunks are generated on worker threads (CPU cores minus one) and culled on the CPU; the GPU draws.
- Per-vertex lighting, adjustable internal resolution (`RES` button), HUD at native resolution.
- No frame limiter. The screen may still cap what is shown.

## Not there yet (compared with the Godot version)
Weather, rain, water simulation, textures, shadows, grass, audio, icons, collision with trees and
rocks. **Frame rate has not been measured on a phone.**

## Build
- Desktop: `cargo run --release`; offscreen frame: `cargo run --release -- --shot frame.png`
- Tests: `cargo test --release`
- Android: `android/build_apk.sh` (CI: the "Rust engine APK" workflow, artifact `AetherEngine-apk`)

Controls: left half moves, right half looks, `JUMP`, `RUN`, `RES`.
The overlay shows FPS, frame time, worst frame, CPU time, triangles, draws and chunks.
