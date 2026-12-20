extends SceneTree
## Renders real frames (needs a display + Vulkan; e.g. xvfb + lavapipe) and saves PNGs.
## usage: godot --rendering-driver vulkan -s tests/shot.gd -- out_dir quality px pz yaw_deg pitch_deg tod [more views: px pz yaw pitch tod ...]
func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out_dir := args[0]
	var q := int(args[1])
	var main: Node = load("res://scripts/world/main.gd").new()
	main.quality_level = q          # read by main._ready()
	var wx := OS.get_environment("WX")   # optional: clear|partly|overcast|rain|storm
	if wx != "": main.start_weather = wx
	var warm := float(OS.get_environment("WARM")) if OS.get_environment("WARM") != "" else 0.0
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
		# pump streaming without rendering (software GPUs are slow); then render a few frames only
		var frames := 0
		while frames < 6000 and not (main.is_idle() and frames > 5):
			main._stream_chunks()
			main._integrate_results()
			OS.delay_msec(2)
			frames += 1
		if warm > 0.0: main.warm_sim(warm)   # simulated seconds of rain/runoff before the picture
		main._update_sky_and_sun()
		for k in range(10):
			await process_frame
		var img := root.get_viewport().get_texture().get_image()
		var path := "%s/shot_%d.png" % [out_dir, n]
		img.save_png(path)
		print("saved ", path, " frames=", frames, " chunks=", main.chunks.size(), " size=", img.get_size())
		n += 1
	quit()
