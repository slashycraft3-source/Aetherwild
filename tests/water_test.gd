extends SceneTree
## Water-simulation quality gates. Exit code 0 = all pass.
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("PASS " if ok else "FAIL ") + name + " " + info)
	if not ok: fails += 1

func _stats(sim: WaterSim) -> Dictionary:
	var mn := 1e30; var mx := -1e30; var bad := 0
	for i in range(sim.n * sim.n):
		var v := sim.d[i]
		if is_nan(v) or is_inf(v): bad += 1
		mn = minf(mn, v); mx = maxf(mx, v)
	return {"min": mn, "max": mx, "bad": bad}

func _make(closed: bool, n := 48) -> WaterSim:
	var sim := WaterSim.new(TerrainGen.new(1337), n, 3.0)
	sim.closed = closed
	sim.recenter(Vector2(0, 0))
	return sim

func _initialize() -> void:
	# ---- 1. conservation in a closed basin (no rain/evap/infiltration)
	var s1 := _make(true)
	for k in range(s1.n * s1.n):
		var x := (k % s1.n) - s1.n * 0.5
		var y := (k / s1.n) - s1.n * 0.5
		s1.z[k] = 0.002 * (x * x + y * y)            # bowl
		s1.infil[k] = 0.0
		s1.spring[k] = 0.0
		s1.d[k] = 0.4 if (absf(x - 8.0) < 4.0 and absf(y + 6.0) < 4.0) else 0.0
	var v0 := s1.total_volume()
	for i in range(3000):   # 750 s simulated; damped sloshing needs time to settle
		s1.step(0.25, 0.0, 0.0)
	var st := _stats(s1)
	var v1 := s1.total_volume()
	check("closed basin conserves mass", absf(v1 - v0) < 1e-9 * v0, "v0=%.6f v1=%.6f" % [v0, v1])
	check("depth never negative / NaN", st["min"] >= 0.0 and st["bad"] == 0, "min=%s" % st["min"])
	# water must have settled towards the bowl centre (lowest point) - i.e. moved downhill
	var cx := 0.0; var cy := 0.0
	for k in range(s1.n * s1.n):
		cx += s1.d[k] * ((k % s1.n) - s1.n * 0.5)
		cy += s1.d[k] * ((k / s1.n) - s1.n * 0.5)
	cx /= (v1 / s1.area); cy /= (v1 / s1.area)
	check("water pools at the bottom of the basin", absf(cx) < 0.75 and absf(cy) < 0.75, "centroid=(%.2f, %.2f) cells from centre" % [cx, cy])

	# ---- 2. never flows uphill: potential energy must not increase on a tilted plane
	var s2 := _make(true)
	for k in range(s2.n * s2.n):
		var x2 := (k % s2.n)
		s2.z[k] = 0.15 * x2
		s2.infil[k] = 0.0; s2.spring[k] = 0.0
		s2.d[k] = 0.3 if (x2 > 20 and x2 < 28 and (k / s2.n) > 20 and (k / s2.n) < 28) else 0.0
	var pe_prev := 1e30; var pe_ok := true; var cx0 := 0.0
	for k in range(s2.n * s2.n): cx0 += s2.d[k] * (k % s2.n)
	cx0 /= (s2.total_volume() / s2.area)
	for i in range(600):
		s2.step(0.25, 0.0, 0.0)
		if i % 10 == 0:
			var pe := 0.0
			for k in range(s2.n * s2.n): pe += s2.d[k] * (s2.z[k] + 0.5 * s2.d[k])
			if pe > pe_prev + 1e-9: pe_ok = false
			pe_prev = pe
	var cx1 := 0.0
	for k in range(s2.n * s2.n): cx1 += s2.d[k] * (k % s2.n)
	cx1 /= (s2.total_volume() / s2.area)
	check("potential energy never increases (no uphill flow)", pe_ok)
	check("water on a slope moves downhill", cx1 < cx0 - 3.0, "x centroid %.1f -> %.1f cells (low side is x=0)" % [cx0, cx1])

	# ---- 3. ledger on real terrain with rain, springs, infiltration, evaporation, lakes, open edges
	var s3 := _make(false, 64)
	for i in range(800):
		s3.step(0.25, 6.0e-4, 1.0e-4)
	var st3 := _stats(s3)
	var in_total := s3.m_rain + s3.m_spring
	var err := absf(s3.ledger_error())
	check("rain ledger balances (in - out - stored)", err < 1e-7 * in_total, "err=%s m3 of %.1f m3 in" % [err, in_total])
	check("no negative/NaN depth after rain", st3["min"] >= 0.0 and st3["bad"] == 0)
	check("depth stays bounded", st3["max"] < 20.0, "max depth=%.3f m" % st3["max"])
	print("   ledger: rain=%.1f spring=%.1f infil=%.1f evap=%.1f sink=%.1f edge=%.1f stored=%.1f m3" % [s3.m_rain, s3.m_spring, s3.m_infil, s3.m_evap, s3.m_sink, s3.m_edge, s3.total_volume()])
	# runoff collects in low ground: mean depth of the lowest land cells > highest cells
	var land: Array = []
	for k in range(s3.n * s3.n):
		if s3.sink[k] == 0: land.append([s3.z[k], s3.d[k]])
	land.sort_custom(func(a, b): return a[0] < b[0])
	var q := land.size() / 5
	var low := 0.0; var high := 0.0
	for i in range(q): low += land[i][1]; high += land[land.size() - 1 - i][1]
	check("water accumulates in depressions (low > high)", low > high * 1.5, "mean depth low=%.4f m, high=%.4f m" % [low / q, high / q])

	# ---- 4. stress / stability: violent rain, no infiltration
	var s4 := _make(false, 64)
	for k in range(s4.n * s4.n): s4.infil[k] = 0.0
	for i in range(1500):
		s4.step(0.25, 2.0e-3, 0.0)
	var st4 := _stats(s4)
	check("stable under violent rain", st4["min"] >= 0.0 and st4["bad"] == 0 and st4["max"] < 50.0, "max=%.2f m" % st4["max"])
	check("ledger balances under stress", absf(s4.ledger_error()) < 1e-7 * (s4.m_rain + s4.m_spring))

	# ---- 5. re-centring keeps water that is still inside the window
	var s5 := _make(false, 48)
	for k in range(s5.n * s5.n): s5.d[k] = 0.05 if s5.sink[k] == 0 else 0.0
	var before := s5.total_volume()
	s5.recenter(Vector2(60.0, 0.0))
	check("recentre accounts for dropped water", absf((s5.total_volume() + s5.m_shift) - before) < 1e-6 * before, "kept %.1f + dropped %.1f = %.1f" % [s5.total_volume(), s5.m_shift, before])

	# ---- 6. speed (desktop, single thread) - informational only
	var t0 := Time.get_ticks_usec()
	for i in range(20): s3.step(0.25, 6.0e-4, 1.0e-4)
	print("   step time n=64: %.2f ms (desktop CPU, GDScript)" % ((Time.get_ticks_usec() - t0) / 20000.0))
	quit(fails)
