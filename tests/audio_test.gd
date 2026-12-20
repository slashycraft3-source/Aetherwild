extends SceneTree
## Numeric sanity checks of the procedural audio (cannot judge how it SOUNDS - that needs ears).
var fails := 0
func check(name: String, ok: bool, info := "") -> void:
	print(("PASS " if ok else "FAIL ") + name + " " + info)
	if not ok: fails += 1

func _rms(a: PackedFloat32Array, i0: int, i1: int) -> float:
	var s := 0.0
	for i in range(i0, i1): s += a[i] * a[i]
	return sqrt(s / maxf(1.0, i1 - i0))

func _stats(name: String, a: PackedFloat32Array, loop: bool, min_len_s: float) -> void:
	var peak := 0.0; var bad := 0
	for v in a:
		peak = maxf(peak, absf(v))
		if is_nan(v) or is_inf(v): bad += 1
	var r := _rms(a, 0, a.size())
	check(name + " finite, peak in (0.3, 1.0]", bad == 0 and peak > 0.3 and peak <= 1.0, "peak=%.2f rms=%.3f" % [peak, r])
	check(name + " length >= %.1fs" % min_len_s, a.size() >= int(min_len_s * 22050.0), "%.2fs" % (a.size() / 22050.0))
	if loop:
		# loop point: jump between last and first sample must be no bigger than typical sample-to-sample steps
		var jump := absf(a[a.size() - 1] - a[0])
		var step := 0.0
		for i in range(1, 4000): step += absf(a[i] - a[i - 1])
		step /= 3999.0
		check(name + " loop seam smooth", jump < step * 6.0 + 0.02, "jump=%.4f typical step=%.4f" % [jump, step])
		# no slow level step between start and end of the buffer
		var rs := _rms(a, 0, 20000); var re := _rms(a, a.size() - 20000, a.size())
		check(name + " loop level continuous", absf(rs - re) < 0.35 * maxf(rs, re) + 0.01, "rms start=%.3f end=%.3f" % [rs, re])

func _initialize() -> void:
	var t0 := Time.get_ticks_msec()
	var rain := WeatherAudio.make_rain(); var wind := WeatherAudio.make_wind(); var water := WeatherAudio.make_water()
	var thunder := WeatherAudio.make_thunder(); var birds := WeatherAudio.make_birds()
	print("   synthesis time: %d ms (desktop, all 5 clips)" % (Time.get_ticks_msec() - t0))
	_stats("rain", rain, true, 4.0); _stats("wind", wind, true, 6.0); _stats("water", water, true, 3.0)
	_stats("thunder", thunder, false, 5.0); _stats("birds", birds, false, 5.0)
	check("deterministic", WeatherAudio.make_birds(4) == birds and WeatherAudio.make_rain(1) == rain)
	check("different seeds differ", WeatherAudio.make_birds(9) != birds)
	# thunder: rumble decays (first second louder than last second) and has a loud onset
	check("thunder decays", _rms(thunder, 0, 22050) > 4.0 * _rms(thunder, 22050 * 4, 22050 * 5), "%.3f -> %.3f" % [_rms(thunder, 0, 22050), _rms(thunder, 22050 * 4, 22050 * 5)])
	var w := WeatherAudio.to_wav(rain, true)
	check("wav stream created", w.data.size() == rain.size() * 2 and w.loop_mode == AudioStreamWAV.LOOP_FORWARD and absf(w.get_length() - rain.size() / 22050.0) < 0.01, "%.2fs" % w.get_length())
	quit(fails)
