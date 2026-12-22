class_name Vegetation
extends RefCounted
## Shared meshes + materials for instancing. Trees/rocks come from the Blender .glb files; their materials are
## replaced here BY NAME (Bark / Leaf / Needles / Rock) with textured Godot materials. Main thread only.

var oak: Mesh
var pine: Mesh
var oak_lod: Mesh      # ~40% of the triangles, used beyond the near ring
var pine_lod: Mesh
var rock_a: Mesh
var rock_b: Mesh
var tuft: Mesh
var foliage_shader: Shader
var grass_material: ShaderMaterial
var bark_mat: ShaderMaterial     # bark + rock use prop_wet.gdshader so they get wet in the rain
var rock_mat: ShaderMaterial
var leaf_mat: ShaderMaterial
var needle_mat: ShaderMaterial

func _tex(path: String) -> Texture2D:
	var t = load(path)
	if t == null:
		push_warning("Vegetation: missing texture " + path + " (run tools/make_textures.py)")
	return t

func _init() -> void:
	foliage_shader = load("res://shaders/foliage.gdshader")
	var wet_shader: Shader = load("res://shaders/prop_wet.gdshader")
	bark_mat = ShaderMaterial.new()
	bark_mat.shader = wet_shader
	bark_mat.set_shader_parameter("albedo_tex", _tex("res://assets/textures/bark_albedo.png"))
	bark_mat.set_shader_parameter("normal_tex", _tex("res://assets/textures/bark_normal.png"))
	bark_mat.set_shader_parameter("normal_scale", 1.2)
	bark_mat.set_shader_parameter("roughness_dry", 0.95)
	bark_mat.set_shader_parameter("roughness_wet", 0.4)
	bark_mat.set_shader_parameter("wet_darken", 0.45)
	rock_mat = ShaderMaterial.new()
	rock_mat.shader = wet_shader
	rock_mat.set_shader_parameter("albedo_tex", _tex("res://assets/textures/rock_albedo.png"))
	rock_mat.set_shader_parameter("normal_tex", _tex("res://assets/textures/rock_normal.png"))
	rock_mat.set_shader_parameter("normal_scale", 1.0)
	rock_mat.set_shader_parameter("triplanar", true)
	rock_mat.set_shader_parameter("tri_scale", 0.35)
	rock_mat.set_shader_parameter("roughness_dry", 0.9)
	rock_mat.set_shader_parameter("roughness_wet", 0.22)
	rock_mat.set_shader_parameter("wet_darken", 0.42)
	leaf_mat = ShaderMaterial.new()
	leaf_mat.shader = foliage_shader
	leaf_mat.set_shader_parameter("card_tex", _tex("res://assets/textures/leaf_oak.png"))
	leaf_mat.set_shader_parameter("crown_center", Vector3(0, 5.0, 0))
	leaf_mat.set_shader_parameter("tree_height", 7.5)
	needle_mat = ShaderMaterial.new()
	needle_mat.shader = foliage_shader
	needle_mat.set_shader_parameter("card_tex", _tex("res://assets/textures/needles_pine.png"))
	needle_mat.set_shader_parameter("vertical_follow", 1.0)
	needle_mat.set_shader_parameter("up_bias", 0.9)
	needle_mat.set_shader_parameter("tree_height", 11.6)
	needle_mat.set_shader_parameter("wind_strength", 0.10)
	needle_mat.set_shader_parameter("translucency", 0.25)
	oak = _merge_glb("res://assets/models/tree_oak.glb")
	pine = _merge_glb("res://assets/models/tree_pine.glb")
	oak_lod = _merge_glb("res://assets/models/tree_oak_lod.glb")
	pine_lod = _merge_glb("res://assets/models/tree_pine_lod.glb")
	rock_a = _merge_glb("res://assets/models/rock_a.glb")
	rock_b = _merge_glb("res://assets/models/rock_b.glb")
	grass_material = ShaderMaterial.new()
	grass_material.shader = load("res://shaders/grass.gdshader")
	grass_material.set_shader_parameter("card_tex", _tex("res://assets/textures/grass_clump.png"))
	tuft = _make_tuft()
	tuft.surface_set_material(0, grass_material)

func _collect(n: Node, out: Array) -> void:
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		out.append(n)
	for c in n.get_children():
		_collect(c, out)

func _material_for(name: String, original: Material) -> Material:
	if name.begins_with("Bark"):
		return bark_mat
	if name.begins_with("Leaf"):
		return leaf_mat
	if name.begins_with("Needle"):
		return needle_mat
	if name.begins_with("Rock"):
		return rock_mat
	return original

func _merge_glb(path: String) -> Mesh:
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
			var mat := m.surface_get_material(s)
			var mname: String = mat.resource_name if mat != null else ""
			if mname.begins_with("Bark") and arrays[Mesh.ARRAY_TEX_UV] != null:
				arrays = _with_tangents(arrays)      # glTF import has no tangents without a normal map; bark needs them
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(out.get_surface_count() - 1, _material_for(mname, mat))
	root.free()
	return out

func _with_tangents(arrays: Array) -> Array:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.create_from_arrays(arrays, Mesh.PRIMITIVE_TRIANGLES)
	st.generate_tangents()
	return st.commit_to_arrays()

func _make_tuft() -> ArrayMesh:
	# 3 crossed quads (0/60/120 degrees). UV.y = 0 at the TOP of the card, 1 at the root (image convention).
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var w := 1.0
	var h := 0.75
	for q in range(3):
		var a := q * PI / 3.0
		var dir := Vector3(cos(a), 0.0, sin(a)) * (w * 0.5)
		var base := verts.size()
		verts.append_array([-dir, dir, dir + Vector3(0, h, 0), -dir + Vector3(0, h, 0)])
		for i in range(4):
			norms.append(Vector3.UP)
		uvs.append_array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
		idx.append_array([base, base + 2, base + 1, base, base + 3, base + 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
