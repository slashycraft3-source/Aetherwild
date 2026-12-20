# Aetherwild (Project Earth)

Godot 4.4.1 (GDScript, Mobile/Vulkan renderer). See `docs/DECISION_REPORT.md` for why.

## Status: Milestone 2 (visual realism) in progress, partially verified

**Verified**
- Your phone: the Milestone 1 APK built in CI and launched (user screenshot). Black side bars were a stretch-aspect bug, fixed here with `window/stretch/aspect="expand"` (not yet re-verified on the phone).
- Headless tests (`tests/m1_test.gd`, `tests/assets_test.gd`): terrain determinism, seam match, winding, skirts, async chunk streaming (81 near + 360 far chunks), vegetation instances, player rests on terrain, all 6 models import.
- Real renders: `tests/shot.gd` renders frames with Godot's Mobile renderer on software Vulkan (llvmpipe) under Xvfb. See `docs/m2_low_vista.png`. This proves shaders compile and the scene draws; it says nothing about phone performance.

**Realism pass (user feedback: "more realism")**
- Trees rebuilt in Blender as real branching structures (root flare, tapered limbs, recursive branches) with textured, alpha-cut leaf / needle cards, soft "crown" normals so cards shade like a rounded volume, leaf-shaped shadows, wind sway + flutter.
- Procedural, licence-free textures (`tools/make_textures.py`): bark, rock (albedo + normal), oak leaf card, pine needle card, grass clump. Rocks are displaced + decimated meshes with triplanar texturing.
- Grass: crossed-quad clump cards with a blade texture (replaces the 4-blade geometry), dry/green patches.
- Colour grading (contrast/saturation) + glow; water now refracts the scene behind it; sand/grass tones corrected after review of renders.
- **Streaming bug fixed**: worker threads called RenderingServer functions that block until the main thread draws a frame (every chunk build stalled for frames). Workers now return plain arrays; the main thread builds the mesh/collision. Full 441-chunk load went from many seconds of frame-gated work to ~3 s independent of frame rate.
- Evidence: `docs/m2_realism_pass.png` (software-GPU renders, 960x540). Not phone captures.

**Implemented in Milestone 2**
| Feature | Notes |
|---|---|
| Terrain v2 | Domain-warped layered noise, ridged mountains, moisture + forest fields |
| Terrain material | Shader: grass / dry grass / mud / sand / rock strata / snow by slope, height, moisture; procedural tiling noise + normal detail; anti-tiling by multi-scale sampling |
| Far terrain | Coarse chunks out to 6-20 chunks (by preset) with skirts to hide LOD cracks |
| Threaded streaming | Chunk mesh, collision, vegetation built on worker threads; player frozen until ground exists |
| Vegetation | Instanced oaks, pines, rocks (from Blender models), wind-swaying foliage shader, grass tufts, collision cylinders near player |
| Sky | Sky shader: gradient, sun disc, scrolling clouds, stars; continuous day/night |
| Water v1 | Depth-coloured, animated normals, shoreline foam, sky reflection |
| Quality | Low / Medium / High / Ultra presets (view range, vegetation radii, grass density, shadows). On Android a "quality" button (top right) cycles them |

## NOT verified / known issues
- No frame-time, memory or thermal measurements on a phone. Preset numbers are guesses. Medium may be too heavy for some devices; use the quality button to drop to Low.
- Trees have no LOD or impostors; pop-in at the tree radius edge. New tree meshes are ~3-5x heavier than the old blobs (still unprofiled on the phone; use the quality button).
- Leaf cards thin out with distance (mipmapped alpha cutouts); no alpha-to-coverage or impostors yet.
- Not photoreal: textures are procedural, vegetation is stylised-realistic, no global illumination / SSAO / SSR on the Mobile renderer.
- Grass is sparse instanced tufts (cost limit), not a dense meadow. The terrain shader supplies the ground-grass look.
- Water is a flat plane: no refraction, no vertex waves, no flow/runoff, no rain ripples (Milestone 3). Shader is untested on Android's actual GPU driver.
- Terrain texture is procedural noise, not scanned PBR sets; steep rock slopes show UV stretching.
- Colour pipeline: HDR/exposure adaptation, SSR, volumetric clouds/fog and 4K/HDR output are not implemented.
- Sound, settings/pause menu, head-bob toggle UI, and save state are not implemented.
- Deer/humans/NPCs/AI dialogue not started.

## Build the APK (cloud)
1. Create a GitHub repo and push this folder to `main`.
2. Actions → "Android debug APK" → Run workflow.
3. Download `ProjectEarth-debug-apk` and install it on the phone.

Permissions: none requested (INTERNET is enabled only when the AI dialogue milestone needs it).
