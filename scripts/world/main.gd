extends Node3D
## Milestone 1 bootstrap: sky, sun (day/night), water plane, chunk streaming, player, touch UI.
## Everything is built in code so there are no hand-written scene files to drift.

const CHUNK_SIZE := 64.0
const CHUNK_CELLS := 32
const VIEW_RADIUS := 4            # chunks; collision only within COLLISION_RADIUS
const COLLISION_RADIUS := 1
const DAY_LENGTH_SECONDS := 600.0

var terrain: TerrainGen
var chunks: Dictionary = {}       # Vector2i -> MeshInstance3D
var player: CharacterBody3D
var sun: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var water: MeshInstance3D
var time_of_day := 0.30           # 0..1, 0.25 = sunrise

func _ready() -> void:
	terrain = TerrainGen.new(1337)
	_setup_environment()
	_setup_water()
	_spawn_player()
	_setup_ui()
	_update_chunks(true)

func _setup_environment() -> void:
	sky_mat = ProceduralSkyMaterial.new()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_density = 0.0012
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 120.0
	add_child(sun)

func _setup_water() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(4000, 4000)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.08, 0.25, 0.35, 0.75)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.roughness = 0.05
	m.metallic_specular = 0.9
	plane.material = m
	water = MeshInstance3D.new()
	water.mesh = plane
	water.position.y = TerrainGen.WATER_LEVEL
	add_child(water)  # Placeholder surface. Real water system is Milestone 3.

func _spawn_player() -> void:
	player = preload("res://scripts/player/player.gd").new()
	add_child(player)
	var h := terrain.height_at(0.0, 0.0)
	player.position = Vector3(0.0, maxf(h, TerrainGen.WATER_LEVEL) + 3.0, 0.0)

func _setup_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var touch := preload("res://scripts/ui/touch_controls.gd").new()
	touch.player = player
	layer.add_child(touch)

func _process(delta: float) -> void:
	time_of_day = fposmod(time_of_day + delta / DAY_LENGTH_SECONDS, 1.0)
	_update_sun()
	_update_chunks(false)
	water.position.x = player.position.x
	water.position.z = player.position.z

func _update_sun() -> void:
	var a := (time_of_day - 0.25) * TAU           # 0.25 sunrise, 0.5 noon, 0.75 sunset
	var elev := sin(a)
	sun.rotation = Vector3(-asin(clampf(elev, -1.0, 1.0)), deg_to_rad(40.0) + a * 0.15, 0.0)
	var day := smoothstep(-0.1, 0.25, elev)
	sun.light_energy = lerpf(0.0, 1.4, day)
	sun.light_color = Color(1.0, 0.65, 0.4).lerp(Color(1.0, 0.97, 0.9), smoothstep(0.0, 0.5, elev))
	sky_mat.sky_top_color = Color(0.02, 0.03, 0.08).lerp(Color(0.25, 0.48, 0.85), day)
	sky_mat.sky_horizon_color = Color(0.05, 0.05, 0.1).lerp(Color(0.62, 0.72, 0.85), day)
	sky_mat.ground_horizon_color = sky_mat.sky_horizon_color
	env.ambient_light_energy = lerpf(0.15, 1.0, day)
	env.fog_light_color = sky_mat.sky_horizon_color

func _update_chunks(initial: bool) -> void:
	var pc := Vector2i(floori(player.position.x / CHUNK_SIZE), floori(player.position.z / CHUNK_SIZE))
	var want := {}
	var built := 0
	for dz in range(-VIEW_RADIUS, VIEW_RADIUS + 1):
		for dx in range(-VIEW_RADIUS, VIEW_RADIUS + 1):
			var key := Vector2i(pc.x + dx, pc.y + dz)
			want[key] = true
			if chunks.has(key):
				continue
			if not initial and built >= 1:
				continue  # at most 1 new chunk per frame to limit hitches
			var near := absi(dx) <= COLLISION_RADIUS and absi(dz) <= COLLISION_RADIUS
			var mi := terrain.build_chunk(key.x, key.y, CHUNK_SIZE, CHUNK_CELLS, near)
			add_child(mi)
			chunks[key] = mi
			built += 1
	for key in chunks.keys():
		if not want.has(key):
			chunks[key].queue_free()
			chunks.erase(key)
