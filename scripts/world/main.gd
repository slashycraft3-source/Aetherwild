extends Node3D
## World bootstrap, streaming, weather/water wiring and the runtime performance governor.
## Chunk data (mesh arrays, collision faces, vegetation transforms) is built on worker threads as plain arrays;
## only node / mesh / shape creation happens on the main thread, within a per-frame time budget.

const CHUNK_SIZE := 64.0
const COLLISION_RADIUS := 1
const DAY_LENGTH_SECONDS := 600.0
const MAX_PENDING := 2
const MAX_INTEGRATE_PER_FRAME := 4
const INTEGRATE_BUDGET_USEC := 3000
const FAR_CELLS := 8
const TREE_LOD_FROM := 2          # chunk ring (Chebyshev distance) from which low-poly trees are used
const DETAIL_RING := 3            # terrain fine-detail texture reads only within this ring
const SKY_UPDATE_SECONDS := 1.5   # sky-material changes force a radiance re-filter, so they are throttled
const SIM_INTERVAL := 0.5
const SIM_STEPS := 1
const SIM_DT := 0.5                # one 0.5 s step per 0.5 s => real time (validated in water_test.gd)
const MIN_SCALE := 0.5

var terrain: TerrainGen
var veg: Vegetation
var weather: Weather
var player: CharacterBody3D
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ShaderMaterial
var sky: Sky
var water: MeshInstance3D
var terrain_mat: ShaderMaterial
var water_mat: ShaderMaterial
var rain_mat: ShaderMaterial
var rain_fx: GPUParticles3D
var splash_fx: GPUParticles3D
var jet_fx: GPUParticles3D
var _pmats: Array[ShaderMaterial] = []   # particle materials (rain, rings, jets) sharing the height map
var _light_mats: Array[ShaderMaterial] = []
var _height_tex: ImageTexture
var _height_bytes := PackedByteArray()
var _height_org := Vector2.ZERO
var _height_new := false
var _height_ready := false
var bench: Benchmark
var bench_running := false
var sim_enabled := true
var rain_enabled := true
var chunk_ms_avg := 0.0
var chunk_count_built := 0
var hydro_clock := 20.0             # vertical-process clock compression of the water simulation (1 = real time)
var audio: WeatherAudio
var hud: Label
var water_full: Shader
var water_simple: Shader

var time_of_day := 0.34             # 0..1, 0.25 sunrise, 0.5 noon, 0.75 sunset
var quality_level := 1
var start_weather := ""             # optional: tests / screenshots can force a weather state at start
var preset: Dictionary
var auto_quality := true
var debug_hud := false
var res_scale := 1.0

var chunks: Dictionary = {}         # Vector2i -> {node, opts, mi}
var _pending: Dictionary = {}
var _task_ids: Array[int] = []
var _results: Array = []
var _mutex := Mutex.new()
var _generation := 0
var _spawn_ready := false
var _touch: Control
var _missing := 999999

# streaming cache
var _offsets: Array = []
var _offsets_far := -1
var _last_pc := Vector2i(1 << 30, 1 << 30)
var _stream_dirty := true
var _stream_timer := 0.0

# sky throttle
var _sky_timer := 0.0
var _day := 1.0
var _elev := 0.5

# water simulation (runs on a worker; main thread only reads copies)
var sim: WaterSim
var _sim_task := -1
var _sim_timer := 0.0
var _sim_center := Vector2(1e9, 1e9)
var _sim_bytes := PackedByteArray()
var _sim_origin_out := Vector2.ZERO
var _sim_stats := {"volume": 0.0, "ledger": 0.0, "ms": 0.0}
var _sim_new := false
var _sim_img: Image
var _sim_tex: ImageTexture
var _sim_ready_once := false

# governor
var _gov_timer := 0.0
var _gov_low := 0
var _gov_high := 0
var _gov_grace_until := 0
var _fps := 60.0
var _hud_timer := 0.0
var _rain_wind := Vector3.ZERO
var _audio_timer := 0.0

func _ready() -> void:
	terrain = TerrainGen.new(1337)
	weather = Weather.new(7)
	if start_weather != "":
		weather.set_state(start_weather, 100000.0)
		weather.snap()
	if DisplayServer.is_touchscreen_available():
		Engine.max_fps = 60          # steady 60 is smoother and cooler than an unlocked 90/120 on a phone
	veg = Vegetation.new()
	_setup_materials()
	_setup_environment()
	_setup_water()
	_setup_rain()
	audio = WeatherAudio.new()
	add_child(audio)
	_spawn_player()
	_setup_ui()
	set_quality(quality_level)

func _exit_tree() -> void:
	for id in _task_ids:
		WorkerThreadPool.wait_for_task_completion(id)
	if _sim_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_sim_task)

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
	water_full = load("res://shaders/water.gdshader")
	water_simple = load("res://shaders/water_simple.gdshader")
	water_mat = ShaderMaterial.new()
	water_mat.shader = water_simple
	water_mat.set_shader_parameter("normal_a", ProcTex.normal_texture(21, 0.03, 4, 256, 6.0))
	water_mat.set_shader_parameter("normal_b", ProcTex.normal_texture(22, 0.05, 3, 256, 5.0))
	# empty simulation texture until the first tick arrives
	_sim_tex = ImageTexture.create_from_image(Image.create(2, 2, false, Image.FORMAT_RGBA8))
	terrain_mat.set_shader_parameter("sim_tex", _sim_tex)

func _setup_environment() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky.gdshader")
	sky_mat.set_shader_parameter("cloud_noise", ProcTex.noise_texture(31, 0.012, 5, 512))
	sky = Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_64
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0
	env.glow_intensity = 0.35
	env.glow_strength = 0.9
	env.glow_bloom = 0.04
	env.glow_hdr_threshold = 1.1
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

func _setup_rain() -> void:
	# empty height map until the first simulation tick
	_height_tex = ImageTexture.create_from_image(Image.create(2, 2, false, Image.FORMAT_RF))
	var pshader: Shader = load("res://shaders/rain_particles.gdshader")
	# 1) drops
	rain_mat = ShaderMaterial.new()
	rain_mat.shader = load("res://shaders/rain.gdshader")
	var quad := QuadMesh.new()
	quad.size = Vector2(0.022, 0.6)
	quad.material = rain_mat
	rain_fx = _make_particles(pshader, 0, quad, 1.1)
	# 2) splash rings on the ground
	var ring_mat := ShaderMaterial.new()
	ring_mat.shader = load("res://shaders/splash_ring.gdshader")
	var ring := QuadMesh.new()
	ring.size = Vector2(0.34, 0.34)
	ring.orientation = PlaneMesh.FACE_Y
	ring.material = ring_mat
	splash_fx = _make_particles(pshader, 1, ring, 0.4)
	# 3) droplets thrown up by the splash
	var jet_mat := ShaderMaterial.new()
	jet_mat.shader = load("res://shaders/splash_jet.gdshader")
	var dot := QuadMesh.new()
	dot.size = Vector2(0.03, 0.03)
	dot.material = jet_mat
	jet_fx = _make_particles(pshader, 2, dot, 0.45)
	_light_mats = [rain_mat, ring_mat, jet_mat]

func _make_particles(pshader: Shader, mode: int, mesh: Mesh, life: float) -> GPUParticles3D:
	var pm := ShaderMaterial.new()
	pm.shader = pshader
	pm.set_shader_parameter("mode", mode)
	pm.set_shader_parameter("water_level", TerrainGen.WATER_LEVEL)
	pm.set_shader_parameter("height_tex", _height_tex if _height_tex != null else null)
	_pmats.append(pm)
	var fx := GPUParticles3D.new()
	fx.process_material = pm
	fx.draw_pass_1 = mesh
	fx.lifetime = life
	fx.preprocess = life
	fx.local_coords = false
	fx.visibility_aabb = AABB(Vector3(-22, -40, -22), Vector3(44, 80, 44))
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.emitting = false
	add_child(fx)
	return fx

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
	hud = Label.new()
	hud.position = Vector2(16, 10)
	var fs := 26 if DisplayServer.is_touchscreen_available() else 16
	hud.add_theme_font_size_override("font_size", fs)
	hud.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	hud.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	hud.add_theme_constant_override("outline_size", 6)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(hud)
	var bl := Label.new()
	bl.position = Vector2(16, 10)
	bl.add_theme_font_size_override("font_size", maxi(fs - 2, 15))
	bl.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	bl.add_theme_constant_override("outline_size", 7)
	bl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bl.visible = false
	layer.add_child(bl)
	bench = Benchmark.new()
	bench.main = self
	bench.label = bl
	add_child(bench)

# ---------------------------------------------------------------- input / buttons

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_F1: cycle_quality()
			KEY_F2: next_weather()
			KEY_F3: toggle_debug()
			KEY_F4: auto_quality = not auto_quality
			KEY_F5: audio.enabled = not audio.enabled
			KEY_F6: cycle_hydro_clock()
			KEY_F7: toggle_benchmark()

func next_weather() -> void:
	weather.next_state_manual()
	_sky_timer = 0.0

## Water-simulation clock: 1 = real time, 20 = default game compression, 60 = fast.
func cycle_hydro_clock() -> void:
	hydro_clock = 1.0 if hydro_clock >= 60.0 else (20.0 if hydro_clock < 20.0 else 60.0)
	if sim != null:
		sim.clock = hydro_clock

func toggle_debug() -> void:
	debug_hud = not debug_hud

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
	_stream_dirty = true
	_last_pc = Vector2i(1 << 30, 1 << 30)
	# shadows
	sun.shadow_enabled = bool(preset["shadows"])
	sun.directional_shadow_max_distance = float(preset["shadow_dist"])
	match int(preset["shadow_splits"]):
		1: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		2: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_: sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	RenderingServer.directional_shadow_atlas_set_size(int(preset["shadow_atlas"]), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(int(preset["shadow_filter"]) as RenderingServer.ShadowQuality)
	# post effects only where the GPU can afford them
	env.glow_enabled = bool(preset["glow"])
	env.adjustment_enabled = bool(preset["glow"])
	# water shader variant + cloud detail
	water_mat.shader = water_full if int(preset["water"]) == 1 else water_simple
	sky_mat.set_shader_parameter("cloud_detail", 1.0 if int(preset["cloud_quality"]) > 0 else 0.0)
	rain_fx.amount = int(preset["rain_amount"])
	splash_fx.amount = maxi(40, int(preset["rain_amount"] * 0.12))
	jet_fx.amount = maxi(30, int(preset["rain_amount"] * 0.07))
	# internal render resolution (bilinear upscale)
	_set_res_scale(float(preset["scale"]))
	_gov_low = 0
	_gov_high = 0
	_gov_grace_until = Time.get_ticks_msec() + 8000
	_restart_sim()
	_sky_timer = 0.0
	print("Quality set to ", Quality.NAMES[level], " ", preset)

func _set_res_scale(s: float) -> void:
	res_scale = clampf(s, MIN_SCALE, 1.0)
	var vp := get_viewport()
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR   # FSR 1 is Forward+ only; the Mobile renderer has bilinear
	vp.scaling_3d_scale = res_scale

## Runtime governor: samples fps once per second. Persistent low fps -> lower render scale, then drop a preset.
## Persistent 60 fps -> give resolution back (never past the preset's own scale; presets are never raised automatically).
func _governor(delta: float) -> void:
	_gov_timer += delta
	if _gov_timer < 1.0:
		return
	_gov_timer = 0.0
	_fps = Engine.get_frames_per_second()
	if not auto_quality or Time.get_ticks_msec() < _gov_grace_until or not _spawn_ready:
		return
	if _fps < 42.0:
		_gov_low += 1
		_gov_high = 0
	elif _fps > 56.0:
		_gov_high += 1
		_gov_low = 0
	else:
		_gov_low = 0
		_gov_high = 0
	if _gov_low >= 3:
		_gov_low = 0
		if res_scale > MIN_SCALE + 0.01:
			_set_res_scale(res_scale - 0.08)
			_gov_grace_until = Time.get_ticks_msec() + 3000
			print("Governor: fps %.0f -> render scale %.2f" % [_fps, res_scale])
		elif quality_level > 0:
			print("Governor: fps %.0f at minimum scale -> dropping to ", Quality.NAMES[quality_level - 1])
			set_quality(quality_level - 1)
	elif _gov_high >= 12 and res_scale < float(preset["scale"]) - 0.01:
		_gov_high = 0
		_set_res_scale(minf(res_scale + 0.04, float(preset["scale"])))
		_gov_grace_until = Time.get_ticks_msec() + 3000

# ---------------------------------------------------------------- frame loop

func _process(delta: float) -> void:
	if not bench_running:
		time_of_day = fposmod(time_of_day + delta / DAY_LENGTH_SECONDS, 1.0)
	_elev = sin((time_of_day - 0.25) * TAU)
	if not bench_running:
		weather.update(delta, _elev)
	_update_sky_and_sun(false, delta)
	_stream_chunks(delta)
	_integrate_results()
	_update_sim(delta)
	_update_rain()
	_update_audio(delta)
	water.position.x = player.position.x
	water.position.z = player.position.z
	if not bench_running:
		_governor(delta)
	_update_hud(delta)

func _update_sky_and_sun(force := true, delta := 0.0) -> void:
	var a := (time_of_day - 0.25) * TAU
	var elev := sin(a)
	_elev = elev
	_day = smoothstep(-0.12, 0.28, elev)
	var day := _day
	var w := weather
	# sun + ambient follow time of day and cloud / storm cover every frame (cheap: no sky-material change)
	sun.rotation = Vector3(-asin(clampf(elev, -1.0, 1.0)), deg_to_rad(40.0) + a * 0.15, 0.0)
	var cloud_block := clampf(1.0 - 0.55 * w.cloud - 0.35 * w.storm, 0.06, 1.0)
	sun.light_energy = lerpf(0.0, 1.5, smoothstep(-0.05, 0.3, elev)) * cloud_block
	sun.light_color = Color(1.0, 0.62, 0.38).lerp(Color(1.0, 0.97, 0.9), smoothstep(0.0, 0.55, elev))
	env.ambient_light_energy = lerpf(0.12, 0.9, day) * (1.0 - 0.3 * w.storm) + w.flash * 1.6
	env.background_energy_multiplier = 1.0 + w.flash * 2.2
	var fog_t := clampf(0.15 * w.cloud + w.rain * 0.8 + w.storm * 0.4, 0.0, 1.4)
	env.fog_density = 0.0011 + 0.0042 * fog_t
	# global shader parameters shared by terrain / foliage / grass / water
	var wv := w.wind_vector()
	RenderingServer.global_shader_parameter_set("g_wind", wv)
	RenderingServer.global_shader_parameter_set("g_rain", w.rain)
	RenderingServer.global_shader_parameter_set("g_wet", w.wetness)
	# sky material: throttled (re-filters the radiance map when it changes)
	_sky_timer -= delta
	if force or _sky_timer <= 0.0:
		_sky_timer = SKY_UPDATE_SECONDS
		var golden := 1.0 - smoothstep(0.0, 0.45, absf(elev))
		var top := Color(0.015, 0.025, 0.07).lerp(Color(0.22, 0.45, 0.85), day)
		var hor := Color(0.04, 0.05, 0.09).lerp(Color(0.62, 0.74, 0.88), day).lerp(Color(1.0, 0.55, 0.3), golden * 0.55 * day * (1.0 - w.cloud * 0.7))
		var grey := Color(0.40, 0.43, 0.48) * (0.15 + 0.85 * day) * (1.0 - 0.5 * w.storm)
		top = top.lerp(grey, clampf(w.cloud * 0.85, 0.0, 0.9))
		hor = hor.lerp(grey * 1.12, clampf(w.cloud * 0.75, 0.0, 0.85))
		sky_mat.set_shader_parameter("top_color", top)
		sky_mat.set_shader_parameter("horizon_color", hor)
		sky_mat.set_shader_parameter("ground_color", hor.darkened(0.45))
		sky_mat.set_shader_parameter("cloud_cover", w.cloud)
		sky_mat.set_shader_parameter("cloud_dark", clampf(w.storm * 0.75 + w.rain * 0.35, 0.0, 1.0))
		sky_mat.set_shader_parameter("night", 1.0 - day)
		env.fog_light_color = hor
		var ll := clampf(day * (1.0 - 0.4 * w.cloud) + 0.12, 0.0, 1.0)
		for m in _light_mats:
			m.set_shader_parameter("light_level", ll)

# ---------------------------------------------------------------- rain particles

func _update_rain() -> void:
	var r := weather.rain
	var on := r > 0.02 and rain_enabled
	rain_fx.emitting = on
	splash_fx.emitting = on
	jet_fx.emitting = on
	if not on:
		return
	var pos := player.global_position
	rain_fx.global_position = pos
	splash_fx.global_position = pos
	jet_fx.global_position = pos
	var ratio := clampf(r, 0.05, 1.0)
	rain_fx.amount_ratio = ratio
	splash_fx.amount_ratio = ratio
	jet_fx.amount_ratio = ratio
	var wv := weather.wind_vector()
	var w3 := Vector3(wv.x, 0.0, wv.y)
	if w3.distance_to(_rain_wind) > 0.3:
		_rain_wind = w3
		for pm in _pmats:
			pm.set_shader_parameter("wind", w3)
	if not _height_ready:
		for pm in _pmats:
			pm.set_shader_parameter("fallback_ground", pos.y - 1.0)

# ---------------------------------------------------------------- audio

func _update_audio(delta: float) -> void:
	_audio_timer -= delta
	if _audio_timer <= 0.0:
		_audio_timer = 0.5
		audio.water_near = _water_nearby()
	audio.update(delta, weather, _day)

func _water_nearby() -> float:
	var px := player.position.x
	var pz := player.position.z
	var hits := 0
	for ring in [8.0, 18.0]:
		for k in range(8):
			var ang := k * TAU / 8.0
			if terrain.height_at(px + cos(ang) * ring, pz + sin(ang) * ring) < TerrainGen.WATER_LEVEL + 0.2:
				hits += 1
	var shore := clampf(hits / 6.0, 0.0, 1.0)
	# running runoff from the simulation (copy of the last tick)
	var flow := 0.0
	if _sim_ready_once and sim != null:
		var n := sim.n
		var ci := int((px - _sim_origin_out.x) / sim.cell)
		var cj := int((pz - _sim_origin_out.y) / sim.cell)
		var wet := 0
		var tot := 0
		for dj in range(-3, 4):
			for di in range(-3, 4):
				var i := ci + di
				var j := cj + dj
				if i < 0 or j < 0 or i >= n or j >= n:
					continue
				tot += 1
				if _sim_bytes[(j * n + i) * 4] > 12:
					wet += 1
		if tot > 0:
			flow = clampf(float(wet) / tot * 3.0, 0.0, 0.8)
	return maxf(shore, flow)

# ---------------------------------------------------------------- water simulation

func _restart_sim() -> void:
	if _sim_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_sim_task)
		_sim_task = -1
	var n := int(preset["sim_n"])
	sim = WaterSim.new(terrain, n, 3.0)
	sim.clock = hydro_clock
	_height_ready = false
	_height_new = false
	_sim_center = Vector2(1e9, 1e9)
	_sim_ready_once = false
	_sim_new = false
	_sim_timer = 0.0
	_sim_img = Image.create(n, n, false, Image.FORMAT_RGBA8)
	_sim_tex = ImageTexture.create_from_image(_sim_img)
	terrain_mat.set_shader_parameter("sim_tex", _sim_tex)
	terrain_mat.set_shader_parameter("sim_extent", 0.0)
	for pm in _pmats:
		pm.set_shader_parameter("h_n", 0.0)

## Real units: rain 40 mm/h * intensity^2 (0.55 -> 12 mm/h "moderate", 1.0 -> 40 mm/h "very heavy"),
## potential evaporation ~5 mm/day scaled by daylight and cloud. Returns m/s. (The vertical clock compression
## `hydro_clock` is applied inside WaterSim.)
func _sim_rates() -> Vector2:
	var sun_f := clampf(_elev, 0.0, 1.0) * (1.0 - weather.cloud * 0.7)
	var mm_h := 40.0 * weather.rain * weather.rain
	return Vector2(mm_h / 3.6e6, 5.8e-8 * (0.2 + 1.6 * sun_f))

func _update_sim(delta: float) -> void:
	# pick up a finished tick
	if _sim_task >= 0 and WorkerThreadPool.is_task_completed(_sim_task):
		WorkerThreadPool.wait_for_task_completion(_sim_task)
		_sim_task = -1
	if _sim_new:
		_mutex.lock()
		var bytes := _sim_bytes
		var org := _sim_origin_out
		_sim_new = false
		var hb := _height_bytes
		var hnew := _height_new
		var horg := _height_org
		_height_new = false
		_mutex.unlock()
		_apply_sim_texture(bytes, org)
		if hnew:
			_apply_height_texture(hb, horg)
	_sim_timer -= delta
	if _sim_timer <= 0.0 and _sim_task < 0 and _spawn_ready and sim_enabled:
		_sim_timer = SIM_INTERVAL
		var rates := _sim_rates()
		var c := Vector2(player.position.x, player.position.z)
		_sim_task = WorkerThreadPool.add_task(_sim_work.bind(c, rates.x, rates.y, SIM_STEPS))

func _sim_work(center: Vector2, rain_rate: float, evap: float, steps: int) -> void:
	var t0 := Time.get_ticks_usec()
	var recentred := false
	if _sim_center.x > 1e8 or center.distance_to(_sim_center) > sim.extent() * 0.2:
		sim.recenter(center)
		_sim_center = center
		recentred = true
	for i in range(steps):
		sim.step(SIM_DT, rain_rate, evap)
	var bytes := sim.encode().duplicate()
	var st := {"volume": sim.total_volume(), "ledger": sim.ledger_error(), "ms": (Time.get_ticks_usec() - t0) / 1000.0}
	var hb := sim.height_bytes() if recentred else PackedByteArray()
	_mutex.lock()
	_sim_bytes = bytes
	_sim_origin_out = sim.origin
	_sim_stats = st
	_sim_new = true
	_sim_ready_once = true
	if recentred:
		_height_bytes = hb
		_height_org = sim.origin
		_height_new = true
	_mutex.unlock()

func _apply_sim_texture(bytes: PackedByteArray, org: Vector2) -> void:
	_sim_img.set_data(sim.n, sim.n, false, Image.FORMAT_RGBA8, bytes)
	_sim_tex.update(_sim_img)
	terrain_mat.set_shader_parameter("sim_origin", org)
	terrain_mat.set_shader_parameter("sim_extent", sim.extent())

func _apply_height_texture(bytes: PackedByteArray, org: Vector2) -> void:
	var img := Image.create_from_data(sim.n, sim.n, false, Image.FORMAT_RF, bytes)
	_height_tex = ImageTexture.create_from_image(img)    # new texture: the grid size can change with the preset
	for pm in _pmats:
		pm.set_shader_parameter("height_tex", _height_tex)
		pm.set_shader_parameter("h_origin", org)
		pm.set_shader_parameter("h_cell", sim.cell)
		pm.set_shader_parameter("h_n", float(sim.n))
	_height_ready = true

## Test / screenshot helper: advance the simulation synchronously by `seconds` of simulated time.
func warm_sim(seconds: float) -> void:
	_restart_sim()
	var rates := _sim_rates()
	sim.recenter(Vector2(player.position.x, player.position.z))
	_sim_center = Vector2(player.position.x, player.position.z)
	for i in range(int(seconds / 0.25)):
		sim.step(0.25, rates.x, rates.y)
	_sim_bytes = sim.encode().duplicate()
	_sim_origin_out = sim.origin
	_sim_ready_once = true
	_apply_sim_texture(_sim_bytes, sim.origin)
	_apply_height_texture(sim.height_bytes(), sim.origin)

# ---------------------------------------------------------------- HUD

func sim_tick_ms() -> float:
	return float(_sim_stats["ms"])

func toggle_benchmark() -> void:
	if bench.label.visible:
		bench.stop()
	else:
		debug_hud = false
		bench.start()

func _update_hud(delta: float) -> void:
	hud.visible = bench == null or not bench.label.visible
	_hud_timer -= delta
	if _hud_timer > 0.0:
		return
	_hud_timer = 0.5
	var f := Engine.get_frames_per_second()
	var t := "%d fps  |  %s  |  scale %.2f%s\n%s  rain %.0f%%  wind %.1f m/s  %.0f C" % [
		f, Quality.NAMES[quality_level], res_scale, "" if auto_quality else " (auto off)",
		weather.state, weather.rain * 100.0, weather.wind_speed, weather.temperature]
	if debug_hud:
		var st: Dictionary = _sim_stats
		t += "\navg %.0f ms  worst %.0f ms (physics %.1f)  draws %d  tris %dk  mem %d MB" % [
			1000.0 / maxf(f, 1.0),
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0),
			int(OS.get_static_memory_usage() / 1048576.0)]
		t += "\nchunks %d  pending %d  |  sim n=%d  tick %.1f ms  water %.1f m3  ledger err %s m3  hydro x%d" % [
			chunks.size(), _pending.size(), sim.n, st["ms"], st["volume"], String.num_scientific(st["ledger"]), int(hydro_clock)]
	hud.text = t

# ---------------------------------------------------------------- streaming

func _build_offsets(far: int) -> void:
	_offsets.clear()
	for dz in range(-far, far + 1):
		for dx in range(-far, far + 1):
			_offsets.append([dx * dx + dz * dz, dx, dz])
	_offsets.sort_custom(func(a, b): return a[0] < b[0])
	_offsets_far = far

func _wanted_opts(dx: int, dz: int) -> Dictionary:
	var d := maxi(absi(dx), absi(dz))
	if d > int(preset["view"]):
		return {"cells": FAR_CELLS, "collision": false, "trees": false, "rocks": false, "grass": false,
			"grass_density": 0.0, "tree_lod": false, "tree_density": 1.0}
	return {
		"cells": int(preset["cells"]),
		"collision": d <= COLLISION_RADIUS,
		"trees": d <= int(preset["tree"]),
		"rocks": d <= int(preset["rock"]),
		"grass": d <= int(preset["grass"]) and float(preset["grass_density"]) > 0.0,
		"grass_density": float(preset["grass_density"]),
		"tree_lod": d >= TREE_LOD_FROM,
		"tree_density": float(preset["tree_density"]),
	}

func _covers(have: Dictionary, want: Dictionary) -> bool:
	for k in ["collision", "trees", "rocks", "grass"]:
		if want[k] and not have.get(k, false):
			return false
	if want["trees"] and bool(have.get("tree_lod", false)) != bool(want["tree_lod"]):
		return false
	return int(have.get("cells", 0)) >= int(want["cells"])

func _player_chunk() -> Vector2i:
	return Vector2i(floori(player.position.x / CHUNK_SIZE), floori(player.position.z / CHUNK_SIZE))

## Runs only when the player changes chunk, the preset changes, or work is still outstanding (at ~5 Hz).
func _stream_chunks(delta := 1.0) -> void:
	var pc := _player_chunk()
	_stream_timer += delta
	var moved := pc != _last_pc
	if not moved and not _stream_dirty and (_missing == 0 or _stream_timer < 0.2):
		return
	_stream_timer = 0.0
	var far := int(preset["far"])
	if far != _offsets_far:
		_build_offsets(far)
	_missing = 0
	for w in _offsets:
		var key := Vector2i(pc.x + w[1], pc.y + w[2])
		var opts := _wanted_opts(w[1], w[2])
		if chunks.has(key) and _covers(chunks[key]["opts"], opts):
			continue
		_missing += 1
		if _pending.size() >= MAX_PENDING or _pending.has(key):
			continue
		_request(key, opts)
	if moved or _stream_dirty:
		for key in chunks.keys():
			var dd := maxi(absi(key.x - pc.x), absi(key.y - pc.y))
			if dd > far:
				chunks[key]["node"].queue_free()
				chunks.erase(key)
			else:
				_set_detail(chunks[key], dd)
	_last_pc = pc
	_stream_dirty = false

func _set_detail(ch: Dictionary, ring: int) -> void:
	var v := 1.0 if ring <= DETAIL_RING else 0.0
	if ch.get("detail", -1.0) != v:
		ch["detail"] = v
		(ch["mi"] as MeshInstance3D).set_instance_shader_parameter("detail", v)

func _request(key: Vector2i, opts: Dictionary) -> void:
	_pending[key] = true
	var gen := _generation
	var id := WorkerThreadPool.add_task(_work.bind(key, opts, gen, int(opts["cells"])))
	_task_ids.append(id)

func _work(key: Vector2i, opts: Dictionary, gen: int, cells: int) -> void:
	var t0 := Time.get_ticks_usec()
	var data := terrain.build_chunk_data(key.x, key.y, CHUNK_SIZE, cells, opts)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	_mutex.lock()
	_results.append({"key": key, "gen": gen, "data": data, "ms": ms})
	_mutex.unlock()

func _integrate_results() -> void:
	var t0 := Time.get_ticks_usec()
	var done := 0
	while done < MAX_INTEGRATE_PER_FRAME:
		if done > 0 and Time.get_ticks_usec() - t0 > INTEGRATE_BUDGET_USEC:
			break
		_mutex.lock()
		var res = _results.pop_front() if not _results.is_empty() else null
		_mutex.unlock()
		if res == null:
			break
		var key: Vector2i = res["key"]
		chunk_count_built += 1
		chunk_ms_avg += (float(res["ms"]) - chunk_ms_avg) / chunk_count_built
		_pending.erase(key)
		_stream_timer = 1.0          # keep the request pipeline full
		if res["gen"] != _generation:
			continue
		var node := _make_chunk_node(res["data"])
		if chunks.has(key):
			chunks[key]["node"].queue_free()
		add_child(node)
		var pc := _player_chunk()
		var ring := maxi(absi(key.x - pc.x), absi(key.y - pc.y))
		var rec := {"node": node, "opts": res["data"]["opts"], "mi": node.get_child(0)}
		_set_detail(rec, ring)
		chunks[key] = rec
		done += 1
		_check_spawn_ready(key)
	if _task_ids.size() > 64:
		var alive: Array[int] = []
		for id in _task_ids:
			if not WorkerThreadPool.is_task_completed(id):
				alive.append(id)
		_task_ids = alive

func _check_spawn_ready(key: Vector2i) -> void:
	if _spawn_ready:
		return
	if key == _player_chunk() and chunks[key]["opts"].get("collision", false):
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
	root.add_child(mi)                       # must stay child 0 (see _integrate_results)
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
	_add_multimesh(root, veg.oak_lod, d["oak_lod"], 0.0)
	_add_multimesh(root, veg.pine_lod, d["pine_lod"], 0.0)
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
