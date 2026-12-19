extends SceneTree
## Renders real frames (needs a display + Vulkan; e.g. xvfb + lavapipe) and saves PNGs.
## usage: godot --rendering-driver vulkan -s tests/shot.gd -- out_dir quality px pz yaw_deg pitch_deg tod [more views: px pz yaw pitch tod ...]
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0]
	var q := int(args[1])
	var main: Node = load("res://scripts/world/main.gd").new()
	main.quality_level = q          # read by main._ready()
	root.add_child(main)
	await process_frame            # lets _ready() run
	var views := []
	var i := 2
	while i + 4 < args.size() + 0:
		views.append([float(args[i]), float(args[i+1]), float(args[i+2]), float(args[i+3]), float(args[i+4])])
		i += 5
	var n := 0
	for v in views:
		main.player.process_mode = Node.PROCESS_MODE_DISABLED
		var h: float = main.terrain.height_at(v[0], v[1])
		main.player.position = Vector3(v[0], maxf(h, 2.0) + 0.1, v[1])
		main.player.rotation = Vector3(0, deg_to_rad(v[2]), 0)
		main.player.head.rotation.x = deg_to_rad(v[3])
		main.time_of_day = v[4]
		var frames := 0
		while (not main.is_idle() or frames < 20) and frames < 1500:
			await process_frame
			frames += 1
		for k in range(8):
			await process_frame
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s/shot_%d.png" % [out_dir, n]
		img.save_png(path)
		print("saved ", path, " frames=", frames, " chunks=", main.chunks.size(), " size=", img.get_size())
		n += 1
	quit()
