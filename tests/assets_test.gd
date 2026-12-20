extends SceneTree
func _aabb(n: Node, acc := AABB(), first := [true]) -> AABB:
	if n is MeshInstance3D:
		var b: AABB = n.global_transform * n.get_aabb()
		if first[0]: acc = b; first[0] = false
		else: acc = acc.merge(b)
	for c in n.get_children(): acc = _aabb(c, acc, first)
	return acc
func _initialize() -> void:
	var bad := 0
	for n in ["tree_oak","tree_pine","tree_oak_lod","tree_pine_lod","cottage","deer","rock_a","rock_b"]:
		var ps = load("res://assets/models/%s.glb" % n)
		if ps == null: print("FAIL load ", n); bad += 1; continue
		var inst: Node3D = ps.instantiate()
		root.add_child(inst)
		var b := _aabb(inst)
		print("PASS %-10s size=(%.1f x %.1f x %.1f) m, base_y=%.2f" % [n, b.size.x, b.size.y, b.size.z, b.position.y])
		if b.size.length() < 0.5 or b.size.y > 20: bad += 1
	quit(bad)
