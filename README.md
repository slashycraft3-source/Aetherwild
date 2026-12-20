# Aetherwild (Project Earth)

Godot 4.4.1 (GDScript, Mobile/Vulkan renderer). See `docs/DECISION_REPORT.md` for why.

## Status: Milestone 3 (weather + water + lag fixes) implemented; phone performance NOT yet measured

**Verified by automated tests (headless, desktop CPU)** - run with `godot --headless -s tests/<name>.gd`
- `m1_test` (13 checks): terrain determinism, seams, winding, skirts, streaming (81 near chunks), vegetation, player on ground.
- `assets_test`: all 8 models import (incl. the two low-poly tree LODs).
- `water_test` (12 checks): mass conserved exactly in a closed basin; potential energy never increases (no uphill flow); water on a slope moves downhill; with rain/springs/infiltration/evaporation/open edges the ledger balances to 5e-9 m3 against ~3900 m3 of inflow; no negative or NaN depth under violent rain; water collects in depressions; re-centring accounts for dropped water. One step of a 64x64 grid costs 4.6 ms on a desktop CPU (GDScript), so a phone cost is unmeasured.
- `weather_test`: all five states visited in a simulated day, variables bounded, no jumps, thunder produced, deterministic, surfaces dry in sun.
- `audio_test`: synthesised clips are finite, loop seams smooth, deterministic. **Nobody has listened to them**; this is numeric only.
- Software-GPU renders (llvmpipe) of rain / overcast and Low preset: shaders compile and draw (`docs/m3_rain.png`). Says nothing about phone speed.

**Lag fixes (cause analysis from code + desktop profiling; effect on your phone is unmeasured)**
- Textures were imported uncompressed with no mipmaps: now VRAM-compressed with mipmaps (`project.godot` importer defaults).
- Sky material was re-written every frame, forcing environment re-filtering: now every 1.5 s, smaller radiance map.
- Chunk streaming re-sorted ~441 chunks every frame: now cached offsets, runs only on chunk change or when work is outstanding. Chunk integration is time-budgeted (3 ms).
- Render resolution scale per preset (Low 0.6, Medium 0.72, High 0.85, Ultra 1.0). Bilinear upscale - FSR1 is Forward+ only and the Mobile renderer cannot use it (found by running it), so it is a bit blurrier than FSR.
- Glow/adjustments only on High+, cheap water (no depth/screen copies) on Low/Medium, smaller shadow atlas / fewer cascades / distance per preset, fewer trees on Low/Medium, 60 fps cap on touch devices.
- Low-poly tree meshes (oak 1610 -> 620 tris, pine 684 -> 228) beyond 2 chunks; terrain fine-detail texture reads only within 3 chunks.
- **Automatic governor**: once a second it samples fps; 3 low samples (<42 fps) lower the render scale by 0.08 (floor 0.5), then drop a preset; a long stretch at >56 fps gives resolution back. Presets are never raised automatically.
- HUD (top-left) shows fps, preset, scale, weather. **Info button / F3** adds frame ms, draw calls, triangles, memory, chunk and water-sim stats. Please send me a screenshot of that from your phone.

**Milestone 3 - weather and water**
| Feature | Notes |
|---|---|
| Weather | Markov chain over clear / partly / overcast / rain / storm with smoothly moving variables (cloud, rain, storm, wind, gust, wetness, temperature); one shared state drives everything below. Button "weather" / F2 steps to the next state |
| Sky, sun, fog | Cloud cover, grey/dark sky, sun dimming, fog density follow the weather; lightning flashes the sky/ambient; thunder arrives after a distance delay (sound ~340 m/s) |
| Rain | GPU particle streaks that follow the player, density scales with intensity and preset |
| Wind | Global wind vector bends trees and grass (lean + flutter), roughens water |
| Wet world | Surfaces darken and gloss with wetness; foliage darkens |
| Water simulation | Shallow-water face-flux model on a 120-290 m window around the player (by preset), on a worker thread, real time (2 x 0.25 s steps every 0.5 s). Rain, springs, soil infiltration, evaporation, sea absorbs. Feeds the terrain shader: puddles, moving runoff, soil moisture, rain ripples |
| Audio | Procedurally synthesised rain, wind, thunder, birds, running water (F5 mutes) |

## NOT verified / known issues
- **No frame-time, memory or thermal measurements on a phone.** Preset numbers are guesses; the governor is untested on a device.
- Water simulation is a game-scale approximation: accelerated hydrology rates (not real mm/h), local window only (water leaving it is lost), springs placed procedurally, no erosion or sediment, a sim cell is 3 m so small streams are not resolved. The window re-computes terrain on re-centring (about n*n height samples) on the worker thread; cost on a phone is unmeasured.
- Puddles are drawn in the terrain shader (not a separate water mesh): no refraction or foam on them, only on the sea/lakes (High+).
- Rain streaks do not collide with terrain or roofs and there are no splash particles; rain falls through overhangs. Rocks and bark do not get wet (they use the standard material, which cannot read the weather globals).
- Audio is simple filtered-noise synthesis and non-spatial; not auditioned by a person. Thunder has no direction.
- Trees: LOD swap pops; no impostors. Grass is sparse tufts. Textures are procedural, not scanned PBR; steep rock slopes stretch.
- Not photoreal: no GI / SSAO / SSR on the Mobile renderer, no volumetric clouds, no HDR output.
- Terrain shadows are not restricted to near chunks (shadow distance bounds them).
- Settings/pause menu and save state are not implemented. Animals (a deer model exists, no behaviour), human NPCs and AI dialogue are not started (Milestones 4-5).

## Build the APK (cloud)
1. Create a GitHub repo and push this folder to `main`.
2. Actions → "Android debug APK" → Run workflow.
3. Download `ProjectEarth-debug-apk` and install it on the phone.

Permissions: none requested (INTERNET is enabled only when the AI dialogue milestone needs it).
