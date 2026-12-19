class_name Quality
extends RefCounted
## Quality presets. Radii are in chunks (64 m). Counts are bounded so mobile stays predictable.
## These numbers are starting points; they have NOT been profiled on the target phone.

const NAMES := ["Low", "Medium", "High", "Ultra"]
const PRESETS := [
	{"view": 3, "far": 6, "tree": 1, "rock": 1, "grass": 0, "cells": 24, "shadow_dist": 50.0, "shadow_splits": 1, "grass_density": 0.0},
	{"view": 4, "far": 10, "tree": 2, "rock": 2, "grass": 1, "cells": 32, "shadow_dist": 90.0, "shadow_splits": 2, "grass_density": 0.8},
	{"view": 6, "far": 14, "tree": 3, "rock": 3, "grass": 2, "cells": 40, "shadow_dist": 140.0, "shadow_splits": 2, "grass_density": 1.1},
	{"view": 8, "far": 20, "tree": 4, "rock": 4, "grass": 3, "cells": 48, "shadow_dist": 220.0, "shadow_splits": 4, "grass_density": 1.5},
]

static func get_preset(level: int) -> Dictionary:
	return PRESETS[clampi(level, 0, PRESETS.size() - 1)]
