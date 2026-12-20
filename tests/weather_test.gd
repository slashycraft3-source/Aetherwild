extends SceneTree
var fails := 0
func check(n: String, ok: bool, i := "") -> void:
	print(("PASS " if ok else "FAIL ") + n + " " + i)
	if not ok: fails += 1
func _initialize() -> void:
	var w := Weather.new(7)
	var seen := {}
	var maxstep := 0.0
	var prev := w.rain
	var thunder := 0
	var ok_range := true
	for i in range(int(86400 / 0.5)):          # one simulated day
		w.update(0.5, sin(float(i) * 0.5 / 600.0 * TAU))
		seen[w.state] = true
		maxstep = maxf(maxstep, absf(w.rain - prev)); prev = w.rain
		if w.pop_thunder() > 0.0: thunder += 1
		for v in [w.cloud, w.rain, w.storm, w.wetness, w.flash]:
			if v < 0.0 or v > 1.0: ok_range = false
	check("all variables stay in 0..1", ok_range)
	check("visits all 5 states in a day", seen.size() == 5, str(seen.keys()))
	check("rain changes smoothly (no jumps)", maxstep < 0.05, "max step %.4f per 0.5 s" % maxstep)
	check("thunder is produced in storms", thunder > 0, "%d claps" % thunder)
	var a := Weather.new(7); var b := Weather.new(7)
	for i in range(2000): a.update(0.5, 0.5); b.update(0.5, 0.5)
	check("deterministic for a seed", a.state == b.state and is_equal_approx(a.rain, b.rain))
	var d := Weather.new(1); d.set_state("storm"); d.snap()
	check("snap reaches storm values", d.rain == 1.0 and d.wind_speed == 12.0 and d.wetness == 1.0)
	var dry := Weather.new(1); dry.set_state("clear", 1e9); dry.snap(); dry.wetness = 1.0
	for i in range(2000): dry.update(1.0, 0.8)
	check("surfaces dry out in sun", dry.wetness < 0.05, "%.3f" % dry.wetness)
	quit(fails)
