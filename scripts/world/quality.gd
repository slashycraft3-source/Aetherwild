class_name Quality
extends RefCounted
## Quality presets. Radii are in chunks (64 m). All numbers are starting points, NOT profiled on a phone;
## the runtime governor (main.gd) lowers resolution scale automatically when fps drops.
## scale   : 3D render resolution scale (bilinear upscaled to the screen; FSR is not available on the Mobile renderer) - the biggest single performance lever
## shadows : directional shadows on/off, atlas size, split count, max distance
## water   : 0 = simple (no depth/screen copies), 1 = depth + refraction
## sim_n   : water-simulation grid size (cells per side; covers ~192 m)

const NAMES := ["Low", "Medium", "High", "Ultra"]
const PRESETS := [
	{"view": 3, "far": 5, "tree": 1, "rock": 1, "grass": 0, "cells": 20, "tree_density": 0.5, "grass_density": 0.0, "grass_range": 0.0,
	 "shadows": false, "shadow_atlas": 1024, "shadow_dist": 0.0, "shadow_splits": 1, "shadow_filter": 0,
	 "scale": 0.6, "glow": false, "water": 0, "sim_n": 40, "rain_amount": 700, "cloud_quality": 0},
	{"view": 4, "far": 8, "tree": 2, "rock": 2, "grass": 1, "cells": 28, "tree_density": 0.6, "grass_density": 0.7, "grass_range": 45.0,
	 "shadows": true, "shadow_atlas": 2048, "shadow_dist": 60.0, "shadow_splits": 2, "shadow_filter": 1,
	 "scale": 0.72, "glow": false, "water": 0, "sim_n": 56, "rain_amount": 1500, "cloud_quality": 1},
	{"view": 6, "far": 12, "tree": 3, "rock": 3, "grass": 2, "cells": 40, "tree_density": 0.9, "grass_density": 1.1, "grass_range": 70.0,
	 "shadows": true, "shadow_atlas": 2048, "shadow_dist": 120.0, "shadow_splits": 2, "shadow_filter": 2,
	 "scale": 0.85, "glow": true, "water": 1, "sim_n": 72, "rain_amount": 2500, "cloud_quality": 1},
	{"view": 8, "far": 16, "tree": 4, "rock": 4, "grass": 3, "cells": 48, "tree_density": 1.0, "grass_density": 1.5, "grass_range": 90.0,
	 "shadows": true, "shadow_atlas": 4096, "shadow_dist": 200.0, "shadow_splits": 4, "shadow_filter": 3,
	 "scale": 1.0, "glow": true, "water": 1, "sim_n": 96, "rain_amount": 4000, "cloud_quality": 1},
]

static func get_preset(level: int) -> Dictionary:
	return PRESETS[clampi(level, 0, PRESETS.size() - 1)]
