class_name TerrainGen
extends RefCounted
## Deterministic terrain, biome fields and per-chunk data builder.
## All fields are pure functions of world (x, z) + seed, so chunks agree on shared edges and the
## builder can run on worker threads (FastNoiseLite reads are thread-safe; no scene nodes touched).

const WATER_LEVEL := 2.0
const TREE_CELL := 5.0
const ROCK_CELL := 13.0
const GRASS_CELL := 1.6

var seed_value: int
var _continent: FastNoiseLite
var _hills: FastNoiseLite
var _ridges: FastNoiseLite
var _detail: FastNoiseLite
var _warp: FastNoiseLite
var _moist: FastNoiseLite
var _forest: FastNoiseLite

func _init(p_seed: int = 1337) -> void:
	seed_value = p_seed
	_continent = _make_noise(p_seed, 0.0016, 4, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_hills = _make_noise(p_seed + 1, 0.006, 5, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_ridges = _make_noise(p_seed + 2, 0.0035, 4, FastNoiseLite.TYPE_SIMPLEX)
	_ridges.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_detail = _make_noise(p_seed + 3, 0.05, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_warp = _make_noise(p_seed + 4, 0.004, 2, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_moist = _make_noise(p_seed + 5, 0.0022, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_forest = _make_noise(p_seed + 6, 0.012, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)

func _make_noise(s: int, freq: float, octaves: int, type: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = s
	n.noise_type = type
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.fractal_gain = 0.5
	n.fractal_lacunarity = 2.0
	return n

func height_at(x: float, z: float) -> float:
	# Domain warp breaks the grid-aligned look of plain noise and gives winding valleys.
	var wx := x + _warp.get_noise_2d(x, z) * 70.0
	var wz := z + _warp.get_noise_2d(x + 917.0, z - 331.0) * 70.0
	var c := _continent.get_noise_2d(wx, wz) * 0.5 + 0.5
	var lowland := 1.0 - smoothstep(0.45, 0.7, c)
	var h := _hills.get_noise_2d(wx, wz) * lerpf(16.0, 7.0, lowland)
	var mountain_mask := smoothstep(0.52, 0.85, c)
	var r := _ridges.get_noise_2d(wx, wz) * 0.5 + 0.5
	var m := pow(r, 2.2) * 105.0 * mountain_mask
	var base := lerpf(-7.0, 17.0, smoothstep(0.15, 0.58, c))
	return base + h + m + _detail.get_noise_2d(x, z) * 0.9

func normal_at(x: float, z: float) -> Vector3:
	var e := 0.5
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()

func moisture_at(x: float, z: float, h: float) -> float:
	var m := _moist.get_noise_2d(x, z) * 0.5 + 0.5
	m += clampf((14.0 - h) / 40.0, 0.0, 0.3)   # low ground / near water is wetter
	m -= clampf((h - 45.0) / 80.0, 0.0, 0.35)  # high ground is drier
	return clampf(m, 0.0, 1.0)

func forest_at(x: float, z: float) -> float:
	return _forest.get_noise_2d(x, z)  # about -1..1; > ~0.05 means woodland

## Builds everything for one chunk without touching the scene tree.
## opts: collision, trees, rocks, grass (bool), grass_density (float).
func build_chunk_data(cx: int, cz: int, size: float, cells: int, opts: Dictionary) -> Dictionary:
	var origin := Vector2(cx * size, cz * size)
	var step := size / float(cells)
	var n1 := cells + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	verts.resize(n1 * n1)
	norms.resize(n1 * n1)
	cols.resize(n1 * n1)
	for j in range(n1):
		for i in range(n1):
			var wx := origin.x + i * step
			var wz := origin.y + j * step
			var h := height_at(wx, wz)
			var k := j * n1 + i
			verts[k] = Vector3(i * step, h, j * step)
			norms[k] = normal_at(wx, wz)
			cols[k] = Color(moisture_at(wx, wz, h), clampf(forest_at(wx, wz) * 0.5 + 0.5, 0.0, 1.0), 0.0, 1.0)
	var idx := PackedInt32Array()
	idx.resize(cells * cells * 6)
	var t := 0
	for j in range(cells):
		for i in range(cells):
			var a := j * n1 + i
			var b := a + 1
			var c := a + n1
			var d := c + 1
			# Godot front faces are clockwise
			idx[t] = a; idx[t + 1] = b; idx[t + 2] = c
			idx[t + 3] = b; idx[t + 4] = d; idx[t + 5] = c
			t += 6
	_add_skirts(verts, norms, cols, idx, cells, n1)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	# NOTE: no RenderingServer/PhysicsServer calls here. This runs on worker threads, and server calls that
	# return values would block until the main thread processes a frame. The main thread builds the
	# ArrayMesh / ConcavePolygonShape3D from these plain arrays.
	var data := {"arrays": arrays, "cx": cx, "cz": cz, "opts": opts}
	if opts.get("collision", false):
		var nf := cells * cells * 6          # grid triangles only (skirts excluded)
		var faces := PackedVector3Array()
		faces.resize(nf)
		for q in range(nf):
			faces[q] = verts[idx[q]]
		data["faces"] = faces
	_scatter(data, origin, size, opts)
	return data

const SKIRT_DEPTH := 7.0

## Vertical skirts around the chunk edge hide cracks between neighbouring chunks of different detail.
## Winding is chosen per quad so the skirt faces outward (Godot front face = clockwise).
func _add_skirts(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray, idx: PackedInt32Array, cells: int, n1: int) -> void:
	var edges := [
		[range(0, n1), Vector3(0, 0, -1)],                                         # j = 0
		[range((n1 - 1) * n1, n1 * n1), Vector3(0, 0, 1)],                          # j = cells
		[range(0, n1 * n1, n1), Vector3(-1, 0, 0)],                                 # i = 0
		[range(n1 - 1, n1 * n1, n1), Vector3(1, 0, 0)],                             # i = cells
	]
	for e in edges:
		var ids: Array = e[0]
		var outward: Vector3 = e[1]
		var skirt_ids := []
		for k in ids:
			verts.append(verts[k] - Vector3(0, SKIRT_DEPTH, 0))
			norms.append(norms[k])
			cols.append(cols[k])
			skirt_ids.append(verts.size() - 1)
		for q in range(ids.size() - 1):
			var e0: int = ids[q]
			var e1: int = ids[q + 1]
			var s0: int = skirt_ids[q]
			var s1: int = skirt_ids[q + 1]
			for tri in [[e0, e1, s0], [e1, s1, s0]]:
				var nrm := (verts[tri[1]] - verts[tri[0]]).cross(verts[tri[2]] - verts[tri[0]])
				if nrm.dot(outward) > 0.0:
					idx.append_array([tri[0], tri[2], tri[1]])
				else:
					idx.append_array([tri[0], tri[1], tri[2]])

func _rng_for(cx: int, cz: int, salt: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector3i(seed_value + salt, cx, cz))
	return r

static func _push(buf: PackedFloat32Array, pos: Vector3, yaw: float, s: float) -> void:
	var b := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))
	# MultiMesh buffer layout (TRANSFORM_3D): three rows of [basis row, origin component]
	buf.append_array([b.x.x, b.y.x, b.z.x, pos.x, b.x.y, b.y.y, b.z.y, pos.y, b.x.z, b.y.z, b.z.z, pos.z])

func _scatter(data: Dictionary, origin: Vector2, size: float, opts: Dictionary) -> void:
	var cx: int = data["cx"]
	var cz: int = data["cz"]
	var oak := PackedFloat32Array()
	var pine := PackedFloat32Array()
	var oak_lod := PackedFloat32Array()      # same trees, low-poly meshes (used for outer chunks)
	var pine_lod := PackedFloat32Array()
	var tree_lod: bool = opts.get("tree_lod", false)
	var tree_density: float = opts.get("tree_density", 1.0)
	var rock_a := PackedFloat32Array()
	var rock_b := PackedFloat32Array()
	var grass := PackedFloat32Array()
	var colliders := PackedFloat32Array()   # x, y, z, radius, height per collider (chunk-local)
	if opts.get("trees", false):
		var rng := _rng_for(cx, cz, 11)
		var cells := int(size / TREE_CELL)
		for j in range(cells):
			for i in range(cells):
				var lx := (i + rng.randf()) * TREE_CELL
				var lz := (j + rng.randf()) * TREE_CELL
				var roll := rng.randf()
				var kind := rng.randf()
				var yaw := rng.randf() * TAU
				var sc := rng.randf_range(0.8, 1.45)
				var wx := origin.x + lx
				var wz := origin.y + lz
				var f := forest_at(wx, wz)
				var dens := smoothstep(-0.05, 0.35, f) * 0.92 + 0.012   # sparse lone trees outside forests
				if roll > dens * tree_density:
					continue
				var h := height_at(wx, wz)
				if h < WATER_LEVEL + 1.3 or h > 64.0:
					continue
				if (1.0 - normal_at(wx, wz).y) > 0.3:
					continue
				var m := moisture_at(wx, wz, h)
				var pine_p := clampf(0.15 + (h - 22.0) / 30.0 + (0.5 - m) * 0.8, 0.0, 1.0)
				var pos := Vector3(lx, h - 0.1, lz)
				if kind < pine_p:
					_push(pine_lod if tree_lod else pine, pos, yaw, sc)
					colliders.append_array([lx, h, lz, 0.38 * sc, 10.0 * sc])
				else:
					_push(oak_lod if tree_lod else oak, pos, yaw, sc)
					colliders.append_array([lx, h, lz, 0.42 * sc, 4.5 * sc])
	if opts.get("rocks", false):
		var rng2 := _rng_for(cx, cz, 23)
		var cells2 := int(size / ROCK_CELL)
		for j in range(cells2):
			for i in range(cells2):
				var lx := (i + rng2.randf()) * ROCK_CELL
				var lz := (j + rng2.randf()) * ROCK_CELL
				var roll := rng2.randf()
				var which := rng2.randf()
				var yaw := rng2.randf() * TAU
				var sc := rng2.randf_range(0.45, 1.6)
				var wx := origin.x + lx
				var wz := origin.y + lz
				var h := height_at(wx, wz)
				if h < WATER_LEVEL - 0.5:
					continue
				var slope := 1.0 - normal_at(wx, wz).y
				var p := 0.22 + clampf(slope * 2.5, 0.0, 0.6)
				if roll > p:
					continue
				var pos := Vector3(lx, h - 0.12 * sc, lz)
				if which < 0.6:
					_push(rock_a, pos, yaw, sc)
					colliders.append_array([lx, h - 0.12 * sc, lz, 1.05 * sc, 1.0 * sc])
				else:
					_push(rock_b, pos, yaw, sc)
					colliders.append_array([lx, h - 0.12 * sc, lz, 1.7 * sc, 1.5 * sc])
	var gd: float = opts.get("grass_density", 0.0)
	if opts.get("grass", false) and gd > 0.0:
		var rng3 := _rng_for(cx, cz, 37)
		var cells3 := int(size / GRASS_CELL)
		for j in range(cells3):
			for i in range(cells3):
				var lx := (i + rng3.randf()) * GRASS_CELL
				var lz := (j + rng3.randf()) * GRASS_CELL
				var roll := rng3.randf()
				var yaw := rng3.randf() * TAU
				var sc := rng3.randf_range(0.7, 1.3)
				var wx := origin.x + lx
				var wz := origin.y + lz
				var h := height_at(wx, wz)
				if h < WATER_LEVEL + 0.9 or h > 52.0:
					continue
				var m := moisture_at(wx, wz, h)
				if roll > (0.25 + 0.6 * m) * gd:
					continue
				if (1.0 - normal_at(wx, wz).y) > 0.33:
					continue
				_push(grass, Vector3(lx, h - 0.03, lz), yaw, sc)
	data["oak"] = oak
	data["pine"] = pine
	data["oak_lod"] = oak_lod
	data["pine_lod"] = pine_lod
	data["rock_a"] = rock_a
	data["rock_b"] = rock_b
	data["grass"] = grass
	data["colliders"] = colliders

## Synchronous convenience (tests, tools): mesh (+ optional collision) as a scene node.
func build_chunk(cx: int, cz: int, size: float, cells: int, with_collision: bool) -> MeshInstance3D:
	var d := build_chunk_data(cx, cz, size, cells, {"collision": with_collision})
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, d["arrays"])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(cx * size, 0.0, cz * size)
	if with_collision:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(d["faces"])
		cs.shape = shape
		body.add_child(cs)
		mi.add_child(body)
	return mi
