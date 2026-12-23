# Aetherwild (Project Earth)

Godot 4.4.1 (GDScript, Mobile/Vulkan renderer). See `docs/DECISION_REPORT.md` for why.

## Status: Milestone 3 (weather + water + lag fixes) implemented; phone performance NOT yet measured

**Verified by automated tests (headless, desktop CPU)** - run with `godot --headless -s tests/<name>.gd`
- `m1_test` (13 checks): terrain determinism, seams, winding, skirts, streaming (81 near chunks), vegetation, player on ground.
- `assets_test`: all 8 models import (incl. the two low-poly tree LODs).
- `water_test` (19 checks), including comparisons with **analytic solutions**: lake at rest stays exactly at rest (flux 0.0); closed-basin mass conservation; no uphill flow; **Manning plane at equilibrium** (50 mm/h on a 2 % slope: depth profile within 3.6 % of h=(n i x/sqrt(S))^0.6, outflow/inflow = 1.000); **Green-Ampt cumulative infiltration** equals the analytic implicit solution at real time and on the x20 clock; ledger balances (1e-7 m3 of 1774 m3); no negative/NaN depth under 400 mm/h; re-centring accounting. One step of a 64x64 grid costs about 6-10 ms on a desktop CPU (GDScript); phone cost unmeasured.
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
| Water simulation | **Physically based**, see below. Window of 120-290 m around the player (by preset), worker thread, flow in real time (2 x 0.25 s steps per 0.5 s). Feeds the terrain shader: puddles, moving runoff, soil moisture, rain ripples |
| Rain collision + splashes | Drops spawn 13 m above the local ground and die when they reach the terrain or sea level (ground height looked up in a heightmap texture taken from the simulation grid). Where they land: expanding splash rings and small droplet jets. All GPU particles (`rain_particles.gdshader`) |
| Wet props | Rocks (triplanar) and bark use `prop_wet.gdshader`: darker and glossier as wetness rises, upward faces wetter |
| UI icons | SVG icons (`assets/ui/`, hand-authored, rendered/checked with rsvg-convert) on the touch buttons; the weather button shows the current weather |
| Audio | Procedurally synthesised rain, wind, thunder, birds, running water (F5 mutes) |

## Hydrology model (what is real, what is not)
- **Flow**: shallow-water equations in the local-inertial form of de Almeida et al. (2012, as in LISFLOOD-FP) with semi-implicit **Manning** friction. Roughness n from the TR-55 sheet-flow table: sand 0.03, rock 0.035, clay/bare 0.05, short grass 0.15, forest 0.40.
- **Infiltration**: **Green-Ampt**, solved implicitly each step; Ks and suction*moisture-deficit per surface class from the Rawls et al. (1983) textbook table (loam 1.3 cm/h, sand 11.8 cm/h, clay 0.06 cm/h; quoted from memory, not re-checked; rock Ks is an assumed order of magnitude). Capacity recovers with an **assumed** 6 h time constant.
- **Rain / evaporation in real units**: 40 mm/h x intensity^2 (moderate rain 12 mm/h, storm 40 mm/h); evaporation ~5 mm/day scaled by sun and cloud. Springs 2 L/s each.
- **Clock compression**: rain, infiltration, evaporation and capacity recovery run `hydro_clock` x faster than flow (default **20**; F6 cycles 1 / 20 / 60). At 1 a 2-minute shower is 2 minutes of rain and nothing visible happens on grass (physically correct: loam absorbs 13 mm/h); at 20 it behaves like ~40 minutes of rain. Flow speeds are always real.
- Consequence you can see: grass slopes absorb moderate rain; **rock, sand-to-clay lowlands and saturated ground run off first**, and heavy storms form puddles and rivulets.
- **Not real**: no calibration against any real catchment or gauge data; 3 m cells (small streams unresolved); local window (water leaving it is gone); no erosion, sediment, groundwater flow, snow; no convective acceleration (wrong for hydraulic jumps); a positivity/CFL safety limiter clips fluxes on steep terrain (about 0.02 % of face updates in the 800-step test run, none in the plane test).

## Finding the lag: on-device benchmark
Tap the gauge button (F7 on desktop), do not touch the screen for about a minute, then screenshot the table. It measures average and worst frame time with one feature switched off at a time (water sim, rain, sound, sky, ground shader, vegetation, sea, resolution, all 3D). Phone readings so far (debug build, 2400x1080, rain): Medium 17 fps, Low 19-20 fps; cause not yet identified. The APK is now a **release** export (faster scripts), signed with a throw-away key: uninstall the old app before installing.

## NOT verified / known issues
- **No frame-time, memory or thermal measurements on a phone.** Preset numbers are guesses; the governor is untested on a device.
- Water simulation: see the hydrology section. Phone cost of the 6-10 ms (desktop) step is unmeasured; the window re-computes terrain on re-centring on the worker thread.
- Puddles are drawn in the terrain shader (not a separate water mesh): no refraction or foam on them, only on the sea/lakes (High+).
- Rain collides with the terrain and sea only: it still falls through tree canopies, rocks and roofs. Splash rings/jets are unlit, camera-independent decorations, not physically simulated droplets. The wet-prop effect is darkening + gloss only (no running water, no puddle on rock tops).
- Audio is simple filtered-noise synthesis and non-spatial; not auditioned by a person. Thunder has no direction.
- Trees: LOD swap pops; no impostors. Grass is sparse tufts. Textures are procedural, not scanned PBR; steep rock slopes stretch.
- Not photoreal: no GI / SSAO / SSR on the Mobile renderer, no volumetric clouds, no HDR output.
- Terrain shadows are not restricted to near chunks (shadow distance bounds them).
- Settings/pause menu and save state are not implemented. Animals (a deer model exists, no behaviour), human NPCs and AI dialogue are not started (Milestones 4-5).

## Build the APK (cloud)
1. Create a GitHub repo and push this folder to `main`.
2. Actions → "Android debug APK" → Run workflow.
3. Download `ProjectEarth-apk` and install it on the phone.

Permissions: none requested (INTERNET is enabled only when the AI dialogue milestone needs it).
