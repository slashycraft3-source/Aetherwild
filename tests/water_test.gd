extends SceneTree
## Water-simulation quality gates, including comparisons with analytic solutions. Exit code 0 = all pass.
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

## Blank n x n domain: flat, impermeable, no springs, all land. Tests then shape it.
func _blank(n: int, closed: bool) -> WaterSim:
	var sim := WaterSim.new(TerrainGen.new(1337), n, 3.0)
	sim.closed = closed
	for k in range(n * n):
		sim.z[k] = 0.0; sim.ks[k] = 0.0; sim.spring[k] = 0.0; sim.man[k] = 0.05; sim.sink[k] = 0
	return sim

func _real(closed: bool, n := 48) -> WaterSim:
	var sim := WaterSim.new(TerrainGen.new(1337), n, 3.0)
	sim.closed = closed
	sim.recenter(Vector2(0, 0))
	return sim

## Green-Ampt implicit solution for cumulative infiltration F at time t (ponded surface, F0 initial).
func _ga_analytic(ks: float, a: float, f0: float, t: float) -> float:
	var lo := f0; var hi := f0 + ks * t + 1.0
	for i in range(200):
		var mid := 0.5 * (lo + hi)
		var g := (mid - f0) - a * log((a + mid) / (a + f0)) - ks * t
		if g > 0.0: hi = mid
		else: lo = mid
	return 0.5 * (lo + hi)

func _initialize() -> void:
	# ---- 1. lake at rest over irregular bed: must stay exactly at rest
	var s0 := _blank(40, true)
	for k in range(40 * 40):
		var x := float(k % 40); var y := float(k / 40)
		s0.z[k] = 1.0 + 0.8 * sin(x * 0.45) * cos(y * 0.37) + 0.3 * sin(x * 1.3 + y * 0.9)
		s0.d[k] = maxf(1.2 - s0.z[k], 0.0)
	var d_before := s0.d.duplicate()
	var v_before := s0.total_volume()
	for i in range(600): s0.step(0.25, 0.0, 0.0)
	var qmax := 0.0; var dmax := 0.0
	for k in range(40 * 40):
		qmax = maxf(qmax, maxf(absf(s0.qx[k]), absf(s0.qz[k])))
		dmax = maxf(dmax, absf(s0.d[k] - d_before[k]))
	check("lake at rest stays at rest (well-balanced)", qmax < 1e-9 and dmax < 1e-9, "max flux %s, max depth change %s" % [str(qmax), str(dmax)])
	check("lake at rest conserves volume", absf(s0.total_volume() - v_before) < 1e-9 * v_before)

	# ---- 2. closed bowl: conservation, positivity, pooling at the bottom
	var s1 := _blank(48, true)
	for k in range(48 * 48):
		var x1 := (k % 48) - 24.0; var y1 := (k / 48) - 24.0
		s1.z[k] = 0.002 * (x1 * x1 + y1 * y1)
		s1.d[k] = 0.4 if (absf(x1 - 8.0) < 4.0 and absf(y1 + 6.0) < 4.0) else 0.0
	var v0 := s1.total_volume()
	for i in range(3000): s1.step(0.25, 0.0, 0.0)
	var st := _stats(s1)
	var v1 := s1.total_volume()
	check("closed basin conserves mass", absf(v1 - v0) < 1e-9 * v0, "v0=%.6f v1=%.6f" % [v0, v1])
	check("depth never negative / NaN", st["min"] >= 0.0 and st["bad"] == 0)
	var cx := 0.0; var cy := 0.0
	for k in range(48 * 48):
		cx += s1.d[k] * ((k % 48) - 24.0); cy += s1.d[k] * ((k / 48) - 24.0)
	cx /= (v1 / s1.area); cy /= (v1 / s1.area)
	check("water pools at the bottom of the basin", absf(cx) < 0.75 and absf(cy) < 0.75, "centroid=(%.2f, %.2f) cells" % [cx, cy])

	# ---- 3. no uphill flow on a slope
	var s2 := _blank(48, true)
	for k in range(48 * 48):
		var x2 := k % 48
		s2.z[k] = 0.15 * x2
		s2.d[k] = 0.3 if (x2 > 20 and x2 < 28 and (k / 48) > 20 and (k / 48) < 28) else 0.0
	var pe_prev := 1e30; var pe_ok := true; var cx0 := 0.0
	for k in range(48 * 48): cx0 += s2.d[k] * (k % 48)
	cx0 /= (s2.total_volume() / s2.area)
	for i in range(600):
		s2.step(0.25, 0.0, 0.0)
		if i % 10 == 0:
			var pe := 0.0
			for k in range(48 * 48): pe += s2.d[k] * (s2.z[k] + 0.5 * s2.d[k])
			if pe > pe_prev + 1e-9: pe_ok = false
			pe_prev = pe
	var cx1 := 0.0
	for k in range(48 * 48): cx1 += s2.d[k] * (k % 48)
	cx1 /= (s2.total_volume() / s2.area)
	check("potential energy never increases (no uphill flow)", pe_ok)
	check("water on a slope moves downhill", cx1 < cx0 - 3.0, "x centroid %.1f -> %.1f cells" % [cx0, cx1])

	# ---- 4. Manning plane at equilibrium (analytic): h(x) = (n * i * x / sqrt(S))^(3/5), outflow = i * L
	var N := 48; var S := 0.02; var nman := 0.05; var rain := 50.0 / 3.6e6   # 50 mm/h in m/s
	var sp := _blank(N, false)
	sp.edge_min_slope = 0.0
	for k in range(N * N):
		sp.z[k] = S * 3.0 * (N - 1 - (k % N)); sp.man[k] = nman
	var edge_mark := 0.0; var rain_mark := 0.0
	for i in range(6000):                     # 1500 s
		sp.step(0.25, rain, 0.0)
		if i == 4799:
			edge_mark = sp.m_edge; rain_mark = sp.m_rain
	var q_out := (sp.m_edge - edge_mark) / (sp.m_rain - rain_mark)
	check("Manning plane: steady outflow equals inflow", q_out > 0.95 and q_out < 1.05, "outflow/inflow = %.3f over the last 300 s" % q_out)
	var worst := 0.0; var line := ""
	for i: int in [8, 16, 24, 32, 40]:
		var x: float = (i + 0.5) * 3.0
		var h_an: float = pow(nman * rain * x / sqrt(S), 0.6)
		var h_num: float = sp.d[(N / 2) * N + i]
		worst = maxf(worst, absf(h_num - h_an) / h_an)
		line += " x=%dm %.2f/%.2fmm" % [int(x), h_num * 1000.0, h_an * 1000.0]
	check("Manning plane: depth profile within 12% of analytic", worst < 0.12, "worst %.1f%%;%s (numeric/analytic)" % [worst * 100.0, line])
	check("Manning plane: safety limiter never needed", sp.limiter_hits == 0, "hits=%d" % sp.limiter_hits)

	# ---- 4b. the game steps with dt = 0.5 s: same plane benchmark at that step
	var sp5 := _blank(N, false)
	sp5.edge_min_slope = 0.0
	for k in range(N * N):
		sp5.z[k] = S * 3.0 * (N - 1 - (k % N)); sp5.man[k] = nman
	for i in range(3000): sp5.step(0.5, rain, 0.0)
	var worst5 := 0.0
	for i: int in [8, 16, 24, 32, 40]:
		var h5: float = pow(nman * rain * (i + 0.5) * 3.0 / sqrt(S), 0.6)
		worst5 = maxf(worst5, absf(sp5.d[(N / 2) * N + i] - h5) / h5)
	check("Manning plane at the game's dt=0.5 s within 12%", worst5 < 0.12, "worst %.1f%%" % (worst5 * 100.0))

	# ---- 5. Green-Ampt cumulative infiltration (analytic), real time and compressed clock
	var ksv := 3.67e-6; var gav := 0.0267
	for cfg in [[1.0, 0.5, [600.0, 1800.0, 3600.0]], [20.0, 0.25, [600.0, 1800.0, 3600.0]]]:
		var gs := _blank(4, true)
		for k in range(16): gs.ks[k] = ksv; gs.ga[k] = gav; gs.d[k] = 1.0
		gs.clock = cfg[0]
		var dtv: float = cfg[1]
		var t := 0.0; var okga := true; var info := ""
		for target: float in cfg[2]:
			while t < target / gs.clock - 1e-9:
				gs.step(dtv, 0.0, 0.0); t += dtv
			var f_an: float = _ga_analytic(ksv, gav, 1.0e-4, target)
			var rel: float = absf(gs.gF[5] - f_an) / f_an
			if rel > 0.03: okga = false
			info += " t=%ds %.1f/%.1fmm" % [int(target), gs.gF[5] * 1000.0, f_an * 1000.0]
		check("Green-Ampt infiltration within 3%% (clock x%d)" % int(cfg[0]), okga, info + " (numeric/analytic)")

	# ---- 6. ledger and sanity on real terrain: 50 mm/h on the compressed clock, springs, evaporation, sea, open edges
	var s3 := _real(false, 64)
	s3.clock = 20.0
	for i in range(800): s3.step(0.25, 50.0 / 3.6e6, 6.0e-8)
	var st3 := _stats(s3)
	var in_total := s3.m_rain + s3.m_spring
	var err := absf(s3.ledger_error())
	check("ledger balances (in - out - stored)", err < 1e-7 * in_total, "err=%s m3 of %.1f m3 in" % [str(err), in_total])
	check("no negative / NaN depth", st3["min"] >= 0.0 and st3["bad"] == 0)
	check("depth bounded", st3["max"] < 20.0, "max depth=%.3f m" % st3["max"])
	print("   ledger: rain=%.1f spring=%.1f infil=%.1f evap=%.1f sink=%.1f edge=%.1f stored=%.1f m3, limiter hits=%d" % [s3.m_rain, s3.m_spring, s3.m_infil, s3.m_evap, s3.m_sink, s3.m_edge, s3.total_volume(), s3.limiter_hits])
	var land: Array = []
	for k in range(s3.n * s3.n):
		if s3.sink[k] == 0: land.append([s3.z[k], s3.d[k]])
	land.sort_custom(func(a, b): return a[0] < b[0])
	var q5 := land.size() / 5
	var low := 0.0; var high := 0.0
	for i in range(q5): low += land[i][1]; high += land[land.size() - 1 - i][1]
	check("runoff collects in low ground (low > high)", low > high * 1.5, "mean depth low=%.2f mm, high=%.2f mm" % [low / q5 * 1000.0, high / q5 * 1000.0])

	# ---- 7. stress: extreme 400 mm/h, no infiltration capacity
	var s4 := _real(false, 64)
	s4.clock = 20.0
	for k in range(s4.n * s4.n): s4.ks[k] = 0.0
	for i in range(1500): s4.step(0.25, 400.0 / 3.6e6, 0.0)
	var st4 := _stats(s4)
	check("stable under extreme rain", st4["min"] >= 0.0 and st4["bad"] == 0 and st4["max"] < 50.0, "max=%.2f m, limiter hits=%d" % [st4["max"], s4.limiter_hits])
	check("ledger balances under stress", absf(s4.ledger_error()) < 1e-7 * (s4.m_rain + s4.m_spring))

	# ---- 8. re-centring keeps water still inside the window
	var s5 := _real(false, 48)
	for k in range(s5.n * s5.n): s5.d[k] = 0.05 if s5.sink[k] == 0 else 0.0
	var before := s5.total_volume()
	s5.recenter(Vector2(60.0, 0.0))
	check("recentre accounts for dropped water", absf((s5.total_volume() + s5.m_shift) - before) < 1e-6 * before, "kept %.1f + dropped %.1f = %.1f" % [s5.total_volume(), s5.m_shift, before])

	# ---- 9. speed (desktop, single thread) - informational only
	var t0 := Time.get_ticks_usec()
	for i in range(20): s3.step(0.25, 6.0e-6, 6.0e-8)
	print("   step time n=64: %.2f ms (desktop CPU, GDScript)" % ((Time.get_ticks_usec() - t0) / 20000.0))
	quit(fails)
