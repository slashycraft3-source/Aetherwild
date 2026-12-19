class_name Vegetation
extends RefCounted
## Builds the shared meshes used for instancing: trees/rocks (merged from the Blender .glb files)
## and a grass tuft built in code. Must be created on the main thread.

var oak: Mesh
var pine: Mesh
var rock_a: Mesh
var rock_b: Mesh
var tuft: Mesh
var foliage_shader: Shader
var grass_material: ShaderMaterial

func _init() -> void:
	foliage_shader = load("res://shaders/foliage.gdshader")
	oak = _merge_glb("res://assets/models/tree_oak.glb", 7.9)
	pine = _merge_glb("res://assets/models/tree_pine.glb", 9.8)
	rock_a = _merge_glb("res://assets/models/rock_a.glb", 1.2)
	rock_b = _merge_glb("res://assets/models/rock_b.glb", 2.5)
	tuft = _make_tuft()
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://shaders/grass.gdshader")
	tuft.surface_set_material(0, grass_material)

func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)

func _merge_glb(path: String, height: float) -> Mesh:
	var ps = load(path)
	if ps == null:
		push_warning("Vegetation: missing model %s (run blender/make_models.py)" % path)
		return null
	var root: Node = ps.instantiate()
	var found := []
	_collect(root, found)
	var out := ArrayMesh.new()
	for mi: MeshInstance3D in found:
		var m: Mesh = mi.mesh
		for s in range(m.get_surface_count()):
			var arrays := m.surface_get_arrays(s)
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var mat := m.surface_get_material(s)
			var surf := out.get_surface_count() - 1
			if mat is BaseMaterial3D and (mat.resource_name.begins_with("Leaf") or mat.resource_name.begins_with("Needle")):
				var sm := ShaderMaterial.new()
				sm.shader = foliage_shader
				sm.set_shader_parameter("albedo", (mat as BaseMaterial3D).albedo_color)
				sm.set_shader_parameter("tree_height", height)
				out.surface_set_material(surf, sm)
			elif mat != null:
				out.surface_set_material(surf, mat)
	root.free()
	return out

func _make_tuft() -> ArrayMesh:
	# 4 tapered blades (3 segments each), slightly different lean/heading. UV.y = 0 root .. 1 tip.
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for b in range(4):
		var yaw := b * TAU / 4.0 + rng.randf() * 0.5
		var lean := rng.randf_range(0.1, 0.35)
		var hgt := rng.randf_range(0.28, 0.5)
		var wid := rng.randf_range(0.022, 0.032)
		var dir := Vector3(cos(yaw), 0.0, sin(yaw))
		var side := Vector3(-dir.z, 0.0, dir.x)
		var off := dir * rng.randf_range(0.0, 0.08) + side * rng.randf_range(-0.06, 0.06)
		var base_i := verts.size()
		for s in range(4):
			var t := s / 3.0
			var w := wid * (1.0 - t * 0.85)
			var center := off + dir * (lean * t * t * hgt) + Vector3(0.0, hgt * t, 0.0)
			verts.append(center - side * w)
			verts.append(center + side * w)
			norms.append(Vector3.UP)
			norms.append(Vector3.UP)
			uvs.append(Vector2(0.0, t))
			uvs.append(Vector2(1.0, t))
		for s in range(3):
			var a := base_i + s * 2
			idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
