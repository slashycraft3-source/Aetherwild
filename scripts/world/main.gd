extends Node3D
## World bootstrap + streaming. Chunk data (mesh, collision shape, vegetation transforms) is built on
## worker threads; only node creation happens on the main thread, max N chunks per frame.

const CHUNK_SIZE := 64.0
const COLLISION_RADIUS := 1
const DAY_LENGTH_SECONDS := 600.0
const MAX_PENDING := 2
const MAX_INTEGRATE_PER_FRAME := 2
const FAR_CELLS := 8

var terrain: TerrainGen
var veg: Vegetation
var player: CharacterBody3D
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ShaderMaterial
var sky: Sky
var water: MeshInstance3D
var terrain_mat: ShaderMaterial
var water_mat: ShaderMaterial
var time_of_day := 0.34             # 0..1, 0.25 sunrise, 0.5 noon, 0.75 sunset
var quality_level := 1
var preset: Dictionary
var cloud_cover := 0.5

var chunks: Dictionary = {}         # Vector2i -> {node: Node3D, opts: Dictionary}
var _pending: Dictionary = {}       # Vector2i -> true
var _task_ids: Array[int] = []
var _results: Array = []
var _mutex := Mutex.new()
var _generation := 0
var _spawn_ready := false
var _touch: Control
var _missing := 999999

func _ready() -> void:
	terrain = TerrainGen.new(1337)
	veg = Vegetation.new()
	_setup_materials()
	_setup_environment()
	_setup_water()
	_spawn_player()
	_setup_ui()
	set_quality(quality_level)

func _exit_tree() -> void:
	for id in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)

# ---------------------------------------------------------------- setup

func _setup_materials() -> void:
	var low := ProcTex.noise_texture(11, 0.012, 4, 512)
	var hi := ProcTex.noise_texture(12, 0.05, 4, 512)
	var nrm := ProcTex.normal_texture(13, 0.06, 4, 512, 5.0)
	terrain_mat = ShaderMaterial.new()
	terrain_mat.shader = load("res://shaders/terrain.gdshader")
	terrain_mat.set_shader_parameter("noise_low", low)
	terrain_mat.set_shader_parameter("noise_hi", hi)
	terrain_mat.set_shader_parameter("nrm_hi", nrm)
	terrain_mat.set_shader_parameter("water_level", TerrainGen.WATER_LEVEL)
	water_mat = ShaderMaterial.new()
	water_mat.shader = load("res://shaders/water.gdshader")
	water_mat.set_shader_parameter("normal_a", ProcTex.normal_texture(21, 0.03, 4, 256, 6.0))
	water_mat.set_shader_parameter("normal_b", ProcTex.normal_texture(22, 0.05, 3, 256, 5.0))

func _setup_environment() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky.gdshader")
	sky_mat.set_shader_parameter("cloud_noise", ProcTex.noise_texture(31, 0.012, 5, 512))
	sky = Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.glow_strength = 0.9
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.07
	env.adjustment_saturation = 1.1
	env.fog_enabled = true
	env.fog_density = 0.0011
	env.fog_aerial_perspective = 0.4
	env.fog_sky_affect = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 1.5
	add_child(sun)

func _setup_water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(6000, 6000)
	plane.material = water_mat
	water = MeshInstance3D.new()
	water.mesh = plane
	water.position.y = TerrainGen.WATER_LEVEL
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)

func _spawn_player() -> void:
	player = preload("res://scripts/player/player.gd").new()
	add_child(player)
	var h := terrain.height_at(0.0, 0.0)
	player.position = Vector3(0.0, maxf(h, TerrainGen.WATER_LEVEL) + 1.0, 0.0)
	player.process_mode = Node.PROCESS_MODE_DISABLED   # frozen until the ground under it exists

func _setup_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_touch = preload("res://scripts/ui/touch_controls.gd").new()
	_touch.player = player
	_touch.main = self
	layer.add_child(_touch)

# ---------------------------------------------------------------- quality

func cycle_quality() -> void:
	set_quality((quality_level + 1) % Quality.PRESETS.size())

func set_quality(level: int) -> void:
	quality_level = level
	preset = Quality.get_preset(level)
	_generation += 1
	for key in chunks.keys():
		chunks[key]["node"].queue_free()
	chunks.clear()
	_pending.clear()
	sun.directional_shadow_max_distance = preset["shadow_dist"]
	match int(preset["shadow_splits"]):
		1: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		2: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	print("Quality set to ", Quality.NAMES[level], " ", preset)

# ---------------------------------------------------------------- frame loop

func _process(delta: float) -> void:
	time_of_day = fposmod(time_of_day + delta / DAY_LENGTH_SECONDS, 1.0)
	_update_sky_and_sun()
	_stream_chunks()
	_integrate_results()
	water.position.x = player.position.x
	water.position.z = player.position.z

func _update_sky_and_sun() -> void:
	var a := (time_of_day - 0.25) * TAU
	var elev := sin(a)
	sun.rotation = Vector3(-asin(clampf(elev, -1.0, 1.0)), deg_to_rad(40.0) + a * 0.15, 0.0)
	var day := smoothstep(-0.12, 0.28, elev)
	var golden := 1.0 - smoothstep(0.0, 0.45, absf(elev))
	sun.light_energy = lerpf(0.0, 1.5, smoothstep(-0.05, 0.3, elev)) * (1.0 - 0.6 * cloud_cover * cloud_cover)
	sun.light_color = Color(1.0, 0.62, 0.38).lerp(Color(1.0, 0.97, 0.9), smoothstep(0.0, 0.55, elev))
	var top := Color(0.015, 0.025, 0.07).lerp(Color(0.22, 0.45, 0.85), day)
	var hor := Color(0.04, 0.05, 0.09).lerp(Color(0.62, 0.74, 0.88), day).lerp(Color(1.0, 0.55, 0.3), golden * 0.55 * day)
	sky_mat.set_shader_parameter("top_color", top)
	sky_mat.set_shader_parameter("horizon_color", hor)
	sky_mat.set_shader_parameter("ground_color", hor.darkened(0.45))
	sky_mat.set_shader_parameter("cloud_cover", cloud_cover)
	sky_mat.set_shader_parameter("night", 1.0 - day)
	env.ambient_light_energy = lerpf(0.12, 0.9, day)
	env.fog_light_color = hor

func _wanted_opts(dx: int, dz: int) -> Dictionary:
	var d := maxi(absi(dx), absi(dz))
	if d > int(preset["view"]):
		return {"cells": FAR_CELLS, "collision": false, "trees": false, "rocks": false, "grass": false, "grass_density": 0.0}
	return {
		"cells": int(preset["cells"]),
		"collision": d <= COLLISION_RADIUS,
		"trees": d <= int(preset["tree"]),
		"rocks": d <= int(preset["rock"]),
		"grass": d <= int(preset["grass"]) and float(preset["grass_density"]) > 0.0,
		"grass_density": float(preset["grass_density"]),
	}

func _covers(have: Dictionary, want: Dictionary) -> bool:
	for k in ["collision", "trees", "rocks", "grass"]:
		if want[k] and not have.get(k, false):
			return false
	return int(have.get("cells", 0)) >= int(want["cells"])

func _stream_chunks() -> void:
	var pc := Vector2i(floori(player.position.x / CHUNK_SIZE), floori(player.position.z / CHUNK_SIZE))
	var far := int(preset["far"])
	var want: Array = []
	for dz in range(-far, far + 1):
		for dx in range(-far, far + 1):
			want.append([dx * dx + dz * dz, Vector2i(pc.x + dx, pc.y + dz), dx, dz])
	want.sort_custom(func(a, b): return a[0] < b[0])
	var wanted_keys := {}
	for w in want:
		wanted_keys[w[1]] = true
	_missing = 0
	for w in want:
		var key: Vector2i = w[1]
		var opts := _wanted_opts(w[2], w[3])
		if chunks.has(key) and _covers(chunks[key]["opts"], opts):
			continue
		_missing += 1
		if _pending.size() >= MAX_PENDING or _pending.has(key):
			continue
		_request(key, opts)
	for key in chunks.keys():
		if not wanted_keys.has(key):
			chunks[key]["node"].queue_free()
			chunks.erase(key)

func _request(key: Vector2i, opts: Dictionary) -> void:
	_pending[key] = true
	var gen := _generation
	var id := WorkerThreadPool.add_task(_work.bind(key, opts, gen, int(opts["cells"])))
	_task_ids.append(id)

func _work(key: Vector2i, opts: Dictionary, gen: int, cells: int) -> void:
	var data := terrain.build_chunk_data(key.x, key.y, CHUNK_SIZE, cells, opts)
	_mutex.lock()
	_results.append({"key": key, "gen": gen, "data": data})
	_mutex.unlock()

func _integrate_results() -> void:
	var done := 0
	while done < MAX_INTEGRATE_PER_FRAME:
		_mutex.lock()
		var res = _results.pop_front() if not _results.is_empty() else null
		_mutex.unlock()
		if res == null:
			break
		var key: Vector2i = res["key"]
		_pending.erase(key)
		if res["gen"] != _generation:
			continue
		var node := _make_chunk_node(res["data"])
		if chunks.has(key):
			chunks[key]["node"].queue_free()
		add_child(node)
		chunks[key] = {"node": node, "opts": res["data"]["opts"]}
		done += 1
		_check_spawn_ready(key)
	# prune finished task ids occasionally
	if _task_ids.size() > 64:
		var alive: Array[int] = []
		for id in _task_ids:
			if not WorkerThreadPool.is_task_completed(id):
				alive.append(id)
		_task_ids = alive

func _check_spawn_ready(key: Vector2i) -> void:
	if _spawn_ready:
		return
	var pc := Vector2i(floori(player.position.x / CHUNK_SIZE), floori(player.position.z / CHUNK_SIZE))
	if key == pc and chunks[key]["opts"].get("collision", false):
		_spawn_ready = true
		player.process_mode = Node.PROCESS_MODE_INHERIT

func _make_chunk_node(d: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.position = Vector3(d["cx"] * CHUNK_SIZE, 0.0, d["cz"] * CHUNK_SIZE)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d["arrays"])
	mesh.surface_set_material(0, terrain_mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	if d.has("faces"):
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(d["faces"])
		cs.shape = shape
		body.add_child(cs)
		root.add_child(body)
		var cols: PackedFloat32Array = d["colliders"]
		if cols.size() > 0:
			var vbody := StaticBody3D.new()
			for i in range(0, cols.size(), 5):
				var c := CollisionShape3D.new()
				var cyl := CylinderShape3D.new()
				cyl.radius = cols[i + 3]
				cyl.height = cols[i + 4]
				c.shape = cyl
				c.position = Vector3(cols[i], cols[i + 1] + cols[i + 4] * 0.5, cols[i + 2])
				vbody.add_child(c)
			root.add_child(vbody)
	_add_multimesh(root, veg.oak, d["oak"], 0.0)
	_add_multimesh(root, veg.pine, d["pine"], 0.0)
	_add_multimesh(root, veg.rock_a, d["rock_a"], 0.0)
	_add_multimesh(root, veg.rock_b, d["rock_b"], 0.0)
	_add_multimesh(root, veg.tuft, d["grass"], 85.0)
	return root

func _add_multimesh(root: Node3D, mesh: Mesh, buf: PackedFloat32Array, vis_end: float) -> void:
	if mesh == null or buf.size() == 0:
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = buf.size() / 12
	mm.buffer = buf
	mm.custom_aabb = AABB(Vector3(-4, -20, -4), Vector3(CHUNK_SIZE + 8, 160, CHUNK_SIZE + 8))
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	if vis_end > 0.0:
		inst.visibility_range_end = vis_end
		inst.visibility_range_end_margin = 10.0
		inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(inst)

## Test helper: wait until no work is pending or queued.
func is_idle() -> bool:
	_mutex.lock()
	var empty := _results.is_empty()
	_mutex.unlock()
	return _pending.is_empty() and empty and _missing == 0
