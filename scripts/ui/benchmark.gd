class_name Benchmark
extends Node
## On-device profiler: switches one feature off at a time, measures real frame times for each case and shows a
## table. The difference from "everything on" is what that feature costs on THIS device.
## Weather, time of day and the fps governor are frozen while it runs. The player should not touch the screen.

const SETTLE := 1.0
const MEASURE := 3.0
const CASES := ["everything on", "no water sim", "no rain particles", "no sound", "plain sky",
	"plain ground", "no trees/grass/rocks", "no sea", "resolution 0.35", "3D off (scripts only)"]

var main: Node
var label: Label
var running := false
var _i := -1          # -1 = waiting for the world to finish loading
var _t := 0.0
var _frames := 0
var _sum := 0.0
var _worst := 0.0
var _rows: Array[String] = []
var _base_ms := 0.0
var _flat: StandardMaterial3D

func start() -> void:
	running = true
	_i = -1
	_t = 0.0
	_rows.clear()
	main.bench_running = true
	label.visible = true
	label.text = "Benchmark: waiting for the world to load...\nPlease do not touch the screen."

func stop() -> void:
	if running and _i >= 0:
		_apply(CASES[_i], false)
	running = false
	main.bench_running = false
	label.visible = false

func _process(delta: float) -> void:
	if not running:
		return
	_t += delta
	if _i < 0:
		if main.is_idle() or _t > 45.0:
			if not main.is_idle():
				_rows.append("(world still loading after 45 s - numbers include streaming)")
			_next()
		else:
			label.text = "Benchmark: loading world (%.0f s, %d chunks)...\nPlease do not touch the screen." % [_t, main.chunks.size()]
		return
	if _t > SETTLE:
		_frames += 1
		_sum += delta
		_worst = maxf(_worst, delta)
	if _t >= SETTLE + MEASURE and _frames > 0:
		var ms := _sum / _frames * 1000.0
		if _i == 0:
			_base_ms = ms
		var diff := "" if _i == 0 else "   saves %.0f ms" % (_base_ms - ms)
		_rows.append("%s:  %.0f ms  (%.0f fps, worst %.0f)%s" % [CASES[_i], ms, 1000.0 / ms, _worst * 1000.0, diff])
		_apply(CASES[_i], false)
		_next()

func _next() -> void:
	_i += 1
	_t = 0.0
	_frames = 0
	_sum = 0.0
	_worst = 0.0
	if _i >= CASES.size():
		running = false
		main.bench_running = false
		label.text = _report() + "\n\nSend a screenshot of this. Tap the gauge button to close."
		print(_report())
		return
	_apply(CASES[_i], true)
	label.text = "Benchmark %d/%d: %s\n" % [_i + 1, CASES.size(), CASES[_i]] + "\n".join(_rows)

func _report() -> String:
	var size := DisplayServer.window_get_size()
	var head := "%s | %s | %d cores | %dx%d | %s | %s build" % [OS.get_model_name(),
		RenderingServer.get_video_adapter_name(), OS.get_processor_count(), size.x, size.y,
		Quality.NAMES[main.quality_level], "debug" if OS.is_debug_build() else "release"]
	return head + "\n" + "\n".join(_rows) + "\nchunk build %.0f ms avg (%d)  |  water tick %.0f ms" % [
		main.chunk_ms_avg, main.chunk_count_built, main.sim_tick_ms()]

func _apply(case_name: String, on: bool) -> void:
	match case_name:
		"no water sim":
			main.sim_enabled = not on
		"no rain particles":
			main.rain_enabled = not on
		"no sound":
			main.audio.set_paused(on)
		"plain sky":
			main.env.background_mode = Environment.BG_COLOR if on else Environment.BG_SKY
			main.env.background_color = Color(0.55, 0.62, 0.72)
		"plain ground":
			if _flat == null:
				_flat = StandardMaterial3D.new()
				_flat.albedo_color = Color(0.25, 0.35, 0.15)
				_flat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
			for ch in main.chunks.values():
				(ch["mi"] as MeshInstance3D).material_override = _flat if on else null
		"no trees/grass/rocks":
			for ch in main.chunks.values():
				for c in (ch["node"] as Node3D).get_children():
					if c is MultiMeshInstance3D:
						c.visible = not on
		"no sea":
			main.water.visible = not on
		"resolution 0.35":
			get_viewport().scaling_3d_scale = 0.35 if on else main.res_scale
		"3D off (scripts only)":
			get_viewport().disable_3d = on
