extends SceneTree
# Headless Milestone 1 checks. Exit code 0 = all pass.
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("PASS " if ok else "FAIL ") + name + " " + info)
	if not ok: fails += 1

func _initialize() -> void:
	var a := TerrainGen.new(1337)
	var b := TerrainGen.new(1337)
	var c := TerrainGen.new(99)
	check("deterministic same seed", a.height_at(123.4, -56.7) == b.height_at(123.4, -56.7))
	check("different seed differs", a.height_at(123.4, -56.7) != c.height_at(123.4, -56.7))
	# range / plausibility over a 4km sample
	var lo := 1e9; var hi := -1e9; var water := 0; var n := 0
	for i in range(0, 4000, 40):
		for j in range(0, 4000, 40):
			var h := a.height_at(i - 2000.0, j - 2000.0)
			lo = minf(lo, h); hi = maxf(hi, h); n += 1
			if h < TerrainGen.WATER_LEVEL: water += 1
	print("height range %.1f .. %.1f, below-water fraction %.2f" % [lo, hi, float(water) / n])
	check("height range varied", hi - lo > 30.0)
	check("has both land and water", water > 0 and water < n)
	# seam test: right edge of chunk (0,0) == left edge of chunk (1,0)
	var m0 := a.build_chunk(0, 0, 64.0, 32, false)
	var m1 := a.build_chunk(1, 0, 64.0, 32, false)
	var v0: PackedVector3Array = (m0.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var v1: PackedVector3Array = (m1.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var maxd := 0.0
	for j in range(33):
		maxd = maxf(maxd, absf(v0[j * 33 + 32].y - v1[j * 33 + 0].y))
	check("chunk seam height match", maxd < 1e-4, "maxdiff=%f" % maxd)
	check("chunk has collision", m0.get_child_count() == 0)  # built without collision
	var m2 := a.build_chunk(0, 0, 64.0, 32, true)
	check("collision body attached", m2.get_child_count() == 1)
	# winding: triangle normals from geometry should face up on flat-ish ground
	var idx: PackedInt32Array = (m0.mesh as ArrayMesh).surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	var up := 0
	for t in range(0, idx.size(), 3):
		var nn := (v0[idx[t+1]] - v0[idx[t]]).cross(v0[idx[t+2]] - v0[idx[t]]).normalized()
		if nn.y < 0.0: up += 1  # Godot front face = clockwise, so cross(b-a,c-a) points AWAY from viewer
	check("triangles face up (Godot clockwise winding)", up > (idx.size() / 3) * 0.95, "up=%d/%d" % [up, idx.size() / 3])
	# physics: player dropped onto terrain must come to rest on the ground
	var main: Node = load("res://scripts/world/main.gd").new()
	root.add_child(main)
	for f in range(300):
		await physics_frame
	var p: CharacterBody3D = main.player
	var ground: float = main.terrain.height_at(p.position.x, p.position.z)
	print("player y=%.2f ground=%.2f floor=%s" % [p.position.y, ground, p.is_on_floor()])
	check("player rests on terrain", p.is_on_floor() and absf(p.position.y - ground) < 0.3)
	check("chunks streamed", main.chunks.size() >= 81, "n=%d" % main.chunks.size())
	quit(fails)
