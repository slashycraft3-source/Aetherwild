class_name TerrainGen
extends RefCounted
## Deterministic terrain height + chunk mesh builder.
## Height is a pure function of world (x, z) and seed, so neighbouring chunks
## sample identical values on shared edges (no cracks) and normals come from the
## analytic gradient (no lighting seams).

const WATER_LEVEL := 2.0

var seed_value: int
var _continent: FastNoiseLite
var _hills: FastNoiseLite
var _ridges: FastNoiseLite
var _detail: FastNoiseLite

func _init(p_seed: int = 1337) -> void:
	seed_value = p_seed
	_continent = _make_noise(p_seed, 0.0016, 4, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_hills = _make_noise(p_seed + 1, 0.006, 5, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)
	_ridges = _make_noise(p_seed + 2, 0.004, 4, FastNoiseLite.TYPE_SIMPLEX)
	_ridges.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_detail = _make_noise(p_seed + 3, 0.05, 3, FastNoiseLite.TYPE_SIMPLEX_SMOOTH)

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
	var c := _continent.get_noise_2d(x, z) * 0.5 + 0.5          # 0..1 broad landmass
	var h := _hills.get_noise_2d(x, z) * 14.0
	# Ridged mountains only where the continent value is high -> coherent ranges.
	var mountain_mask := smoothstep(0.55, 0.85, c)
	var r := (_ridges.get_noise_2d(x, z) * 0.5 + 0.5)
	var m := r * r * 90.0 * mountain_mask
	var base := lerpf(-6.0, 18.0, smoothstep(0.15, 0.6, c))
	return base + h + m + _detail.get_noise_2d(x, z) * 0.8

func normal_at(x: float, z: float) -> Vector3:
	var e := 0.5
	var dx := height_at(x + e, z) - height_at(x - e, z)
	var dz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-dx, 2.0 * e, -dz).normalized()

## Vertex colour is a placeholder biome tint (grass/rock/sand/snow by slope+height),
## NOT final PBR terrain materials (Milestone 2).
func _tint(h: float, n: Vector3) -> Color:
	var slope := 1.0 - n.y
	if h < WATER_LEVEL + 0.8:
		return Color(0.76, 0.70, 0.5)
	if slope > 0.32:
		return Color(0.42, 0.40, 0.38)
	if h > 70.0:
		return Color(0.92, 0.94, 0.96)
	var g := clampf(0.35 + _detail.get_noise_2d(h * 3.1, slope * 40.0) * 0.1, 0.2, 0.5)
	return Color(0.2, g, 0.12)

func build_chunk(cx: int, cz: int, size: float, cells: int, with_collision: bool) -> MeshInstance3D:
	var origin := Vector2(cx * size, cz * size)
	var step := size / float(cells)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	verts.resize((cells + 1) * (cells + 1))
	norms.resize(verts.size())
	cols.resize(verts.size())
	for j in range(cells + 1):
		for i in range(cells + 1):
			var wx := origin.x + i * step
			var wz := origin.y + j * step
			var h := height_at(wx, wz)
			var n := normal_at(wx, wz)
			var k := j * (cells + 1) + i
			verts[k] = Vector3(i * step, h, j * step)  # local to chunk node
			norms[k] = n
			cols[k] = _tint(h, n)
	for j in range(cells):
		for i in range(cells):
			var a := j * (cells + 1) + i
			var b := a + 1
			var c := a + (cells + 1)
			var d := c + 1
			idx.append_array([a, b, c, b, d, c])  # clockwise winding as seen from above (Godot front face)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.95
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = Vector3(origin.x, 0.0, origin.y)
	if with_collision:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		cs.shape = mesh.create_trimesh_shape()
		body.add_child(cs)
		mi.add_child(body)
	return mi
