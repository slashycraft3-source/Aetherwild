class_name WeatherAudio
extends Node
## Procedural ambience (no audio files): rain, wind, thunder, birds, running water are synthesised once at start-up
## on a worker thread (16-bit mono, 22.05 kHz) and then played as loops / one-shots whose volume follows the weather.
## APPROXIMATION: simple filtered-noise synthesis - plausible, not recorded. Non-spatial (no per-source panning).
## The generator functions are static and deterministic so tests can check them numerically.

const RATE := 22050

# ------------------------------------------------------------------ synthesis (pure functions)

static func _make_loop(raw: PackedFloat32Array, xf: int) -> PackedFloat32Array:
	# raw has length N + xf; cross-fade its tail into its head so the loop point is seamless.
	var n := raw.size() - xf
	var out := PackedFloat32Array()
	out.resize(n)
	for i in range(n):
		out[i] = raw[i]
	for i in range(xf):
		var w := float(i) / float(xf)
		out[i] = raw[i] * w + raw[n + i] * (1.0 - w)
	return out

static func _normalize(a: PackedFloat32Array, peak: float) -> void:
	var m := 1e-9
	for v in a:
		m = maxf(m, absf(v))
	var g := peak / m
	for i in range(a.size()):
		a[i] *= g

static func make_rain(seed_v: int = 1) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var xf := RATE / 4
	var n := RATE * 5 + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp := 0.0
	var drop := 0.0
	for i in range(n):
		var w := rng.randf() * 2.0 - 1.0
		lp += (w - lp) * 0.55                 # remove the harshest top end
		hp += (lp - hp) * 0.04                # remove rumble
		var s := (lp - hp) * 0.55
		if rng.randf() < 0.0022:              # individual drop impacts
			drop = rng.randf_range(0.4, 1.0)
		s += drop * (rng.randf() * 2.0 - 1.0) * 0.8
		drop *= 0.86
		out[i] = s
	var loop := _make_loop(out, xf)
	_normalize(loop, 0.8)
	return loop

static func make_wind(seed_v: int = 2) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var xf := RATE / 2
	var n := RATE * 8 + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var l1 := 0.0
	var l2 := 0.0
	var bp_l := 0.0
	var bp_b := 0.0
	for i in range(n):
		var t := float(i) / RATE
		var w := rng.randf() * 2.0 - 1.0
		l1 += (w - l1) * 0.04
		l2 += (l1 - l2) * 0.08
		# resonant band (the "whistle"), centre frequency wanders slowly
		var f := 0.035 + 0.02 * sin(t * TAU * 0.125) + 0.008 * sin(t * TAU * 0.375)   # whole cycles per 8 s loop
		bp_l += f * bp_b
		var hpv := w - bp_l - 0.18 * bp_b
		bp_b += f * hpv
		var gust := 0.55 + 0.3 * sin(t * TAU * 0.125) + 0.15 * sin(t * TAU * 0.375 + 1.0)
		out[i] = (l2 * 3.0 + bp_b * 0.55) * gust
	# modulators use whole cycles per loop; the cross-fade then hides the noise discontinuity
	var loop := _make_loop(out, xf)
	_normalize(loop, 0.7)
	return loop

static func make_thunder(seed_v: int = 3) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var n := RATE * 6
	var out := PackedFloat32Array()
	out.resize(n)
	var b := 0.0
	var l := 0.0
	for i in range(n):
		var t := float(i) / RATE
		var w := rng.randf() * 2.0 - 1.0
		b += (w - b) * 0.012                  # brown-ish rumble
		l += (b - l) * 0.25
		var env := exp(-t / 1.7) * smoothstep(0.0, 0.12, t)
		var roll := 0.6 + 0.4 * sin(t * TAU * (1.3 + 0.4 * sin(t * 0.9)) + 1.7)
		var crack := w * exp(-t / 0.07) * 0.5 * smoothstep(0.0, 0.004, t)
		out[i] = (l * 5.0 * env * roll + crack) * (1.0 - smoothstep(5.0, 6.0, t))
	_normalize(out, 0.95)
	return out

static func make_birds(seed_v: int = 4) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var n := RATE * 6
	var out := PackedFloat32Array()
	out.resize(n)
	var phrases := rng.randi_range(2, 3)
	for p in range(phrases):
		var start := rng.randf_range(0.2, 4.0)
		var f0 := rng.randf_range(2400.0, 4200.0)
		var notes := rng.randi_range(2, 5)
		var t0 := start
		for k in range(notes):
			var dur := rng.randf_range(0.06, 0.16)
			var sweep := rng.randf_range(-0.35, 0.55)
			var amp := rng.randf_range(0.5, 1.0)
			var ph := 0.0
			var i0 := int(t0 * RATE)
			var cnt := int(dur * RATE)
			for j in range(cnt):
				var u := float(j) / cnt
				var f := f0 * (1.0 + sweep * u) * (1.0 + 0.03 * sin(u * 40.0))
				ph += TAU * f / RATE
				var env := sin(u * PI)
				if i0 + j < n:
					out[i0 + j] += sin(ph) * env * amp * 0.5
			t0 += dur + rng.randf_range(0.04, 0.12)
	_normalize(out, 0.6)
	return out

static func make_water(seed_v: int = 5) -> PackedFloat32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var xf := RATE / 4
	var n := RATE * 4 + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp := 0.0
	var am := 0.0
	var am2 := 0.0
	for i in range(n):
		var w := rng.randf() * 2.0 - 1.0
		lp += (w - lp) * 0.3
		hp += (lp - hp) * 0.07
		am += ((rng.randf() * 2.0 - 1.0) - am) * 0.002      # slow random "burbling" amplitude
		am2 += ((rng.randf() * 2.0 - 1.0) - am2) * 0.02
		out[i] = (lp - hp) * (0.55 + 2.2 * absf(am) + 0.6 * absf(am2))
	var loop := _make_loop(out, xf)
	_normalize(loop, 0.7)
	return loop

static func to_wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in range(samples.size()):
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = samples.size()
	return w

# ------------------------------------------------------------------ runtime

var enabled := true
var _ready_flag := false
var _task := -1
var _result: Dictionary = {}
var _mutex := Mutex.new()
var _rain_p: AudioStreamPlayer
var _wind_p: AudioStreamPlayer
var _water_p: AudioStreamPlayer
var _thunder_p: Array[AudioStreamPlayer] = []
var _bird_p: AudioStreamPlayer
var _bird_clips: Array = []
var _thunder_clips: Array = []
var _bird_timer := 5.0
var _rng := RandomNumberGenerator.new()
var water_near := 0.0     # 0..1 set by main (distance to open water / stream)

func _ready() -> void:
	_rng.randomize()
	_task = WorkerThreadPool.add_task(_bake)

func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)

func _bake() -> void:
	var r := {
		"rain": to_wav(make_rain(), true), "wind": to_wav(make_wind(), true), "water": to_wav(make_water(), true),
		"thunder": [to_wav(make_thunder(3), false), to_wav(make_thunder(8), false)],
		"birds": [to_wav(make_birds(4), false), to_wav(make_birds(9), false), to_wav(make_birds(14), false)],
	}
	_mutex.lock()
	_result = r
	_mutex.unlock()

func _mk(stream: AudioStream, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.volume_db = db
	add_child(p)
	return p

func _finish_setup() -> void:
	_mutex.lock()
	var r := _result
	_mutex.unlock()
	if r.is_empty():
		return
	_rain_p = _mk(r["rain"], -80.0)
	_wind_p = _mk(r["wind"], -80.0)
	_water_p = _mk(r["water"], -80.0)
	for p in [_rain_p, _wind_p, _water_p]:
		p.play()
	_thunder_clips = r["thunder"]
	_bird_clips = r["birds"]
	for i in range(2):
		_thunder_p.append(_mk(_thunder_clips[0], 0.0))
	_bird_p = _mk(_bird_clips[0], -8.0)
	_ready_flag = true

static func _db(v: float) -> float:
	return -80.0 if v <= 0.0005 else clampf(linear_to_db(v), -80.0, 6.0)

func set_paused(paused: bool) -> void:
	for c in get_children():
		if c is AudioStreamPlayer:
			c.stream_paused = paused

## Called every frame by main.
func update(dt: float, w: Weather, daylight: float) -> void:
	if not _ready_flag:
		_finish_setup()
		return
	var on := 1.0 if enabled else 0.0
	_rain_p.volume_db = _db(pow(w.rain, 1.3) * 0.75 * on)
	_wind_p.volume_db = _db(clampf((w.wind_speed - 1.0) / 11.0, 0.0, 1.0) * (0.35 + 0.35 * w.gust) * on)
	_wind_p.pitch_scale = 0.8 + w.wind_speed * 0.035
	_water_p.volume_db = _db(water_near * 0.5 * on)
	var l := w.pop_thunder()
	if l > 0.0 and enabled:
		for p in _thunder_p:
			if not p.playing:
				p.stream = _thunder_clips[_rng.randi() % _thunder_clips.size()]
				p.volume_db = _db(l)
				p.pitch_scale = _rng.randf_range(0.85, 1.1)
				p.play()
				break
	_bird_timer -= dt
	if _bird_timer <= 0.0:
		_bird_timer = _rng.randf_range(7.0, 22.0)
		if enabled and daylight > 0.35 and w.rain < 0.05 and w.wind_speed < 8.0 and not _bird_p.playing:
			_bird_p.stream = _bird_clips[_rng.randi() % _bird_clips.size()]
			_bird_p.volume_db = _rng.randf_range(-14.0, -7.0)
			_bird_p.pitch_scale = _rng.randf_range(0.9, 1.15)
			_bird_p.play()
