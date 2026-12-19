# Aetherwild (Project Earth)

Godot 4.4.1 (GDScript, Mobile/Vulkan renderer). See `docs/DECISION_REPORT.md` for why.

## Status: Milestone 1 logic verified headless; Milestone 1 is NOT complete (no APK, no on-device test)

Verified in this workspace (Godot 4.4.1 headless, dummy renderer, no GPU):
- `tests/m1_test.gd` — 10/10 pass: seed determinism, plausible height range with land+water, zero height mismatch at chunk seams, Godot front-face winding, collision attached, player settles on terrain (is_on_floor, within 0.3 m), 81 chunks streamed.
- `tests/assets_test.gd` — all 6 .glb models import; sizes in metres, base at y=0.
- Blender (`bpy` 5.3.1, headless): `python3 blender/make_models.py assets/models` regenerates the models; `blender/preview.py` renders a CPU Cycles contact sheet.

NOT verified: anything visual in Godot (no GPU: no screenshot, no frame time), touch controls on a real screen, the GitHub Actions pipeline (never run), the APK, memory/performance.

| Item | State |
|---|---|
| Engine decision + environment audit | Done (`docs/DECISION_REPORT.md`) |
| Chunked terrain, streaming, collision | Tested headless |
| First-person controller | Floor contact tested; look/jump/crouch/touch untested |
| Touch controls | Written, untested |
| Sky, day/night, fog | Runs without errors; appearance unseen |
| Models (oak, pine, cottage, deer, 2 rocks) | Generated + imported; flat colours, low-poly, not photoreal; models are not yet placed in the world |
| GitHub Actions APK pipeline | Written, never run |

## Known issues / not done
- Models are not yet scattered in the world; deer has no rig/animation/antlers.
- Water is a flat plane, not the flow simulation (Milestone 3).
- Terrain uses vertex colours, no PBR textures (Milestone 2). Models use flat PBR values, no texture maps.
- No LOD, no background chunk thread (chunk build can hitch), no save state.
- Touch button layout uses fixed pixel positions.
- Android SDK/NDK versions in the workflow were chosen from memory and may need adjusting on the first run.
- Test runs print leaked-RID warnings at exit (headless dummy renderer + quit); harmless here but not investigated.

## Build the APK (cloud)
1. Create a GitHub repo and push this folder to `main`.
2. Actions → "Android debug APK" → Run workflow.
3. Download `ProjectEarth-debug-apk` and install it on the phone.

Permissions: none requested (INTERNET is enabled only when the AI dialogue milestone needs it).
