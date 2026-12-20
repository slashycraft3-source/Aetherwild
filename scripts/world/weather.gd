class_name Weather
extends RefCounted
## Shared weather state. Everything that reacts to weather (sky, fog, sun, rain particles, wet materials,
## water simulation, audio) reads these variables, so they cannot disagree with each other.
## Weather evolves continuously: a Markov chain picks the next "target" state; every variable then moves
## smoothly towards it (no preset switching).

const STATES := {
	"clear":    {"cloud": 0.15, "rain": 0.0,  "wind": 2.0,  "storm": 0.0},
	"partly":   {"cloud": 0.50, "rain": 0.0,  "wind": 3.5,  "storm": 0.0},
	"overcast": {"cloud": 0.85, "rain": 0.0,  "wind": 5.0,  "storm": 0.2},
	"rain":     {"cloud": 0.95, "rain": 0.55, "wind": 7.0,  "storm": 0.45},
	"storm":    {"cloud": 1.0,  "rain": 1.0,  "wind": 12.0, "storm": 1.0},
}
const NEXT := {
	"clear": ["clear", "partly", "partly"],
	"partly": ["clear", "overcast", "partly"],
	"overcast": ["partly", "rain", "rain", "clear"],
	"rain": ["overcast", "storm", "rain", "partly"],
	"storm": ["rain", "rain", "overcast"],
}
const ORDER := ["clear", "partly", "overcast", "rain", "storm"]

var state := "partly"
var cloud := 0.4
var rain := 0.0            # 0..1 current intensity
var storm := 0.0           # 0..1 (dark clouds, lightning)
var wind_speed := 3.0      # m/s
var wind_dir := Vector2(1.0, 0.3).normalized()
var gust := 0.0            # 0..1
var wetness := 0.0         # 0..1 how wet surfaces are (rises in rain, dries slowly, faster in sun)
var temperature := 16.0    # deg C
var flash := 0.0           # lightning brightness 0..1
var thunder: Array = []    # pending thunder: {"delay": seconds, "loud": 0..1}

var _rng := RandomNumberGenerator.new()
var _timer := 100.0
var _t := 0.0
var _flash_timer := 6.0
var _flash_double := 0.0

func _init(p_seed: int = 7) -> void:
	_rng.seed = p_seed

## Force a state now (debug button / tests) and hold it for `hold` seconds.
func set_state(name: String, hold: float = 150.0) -> void:
	state = name
	_timer = hold

## Jump all variables to the current state's targets at once (tests / screenshots).
func snap() -> void:
	var tgt: Dictionary = STATES[state]
	cloud = tgt["cloud"]; rain = tgt["rain"]; storm = tgt["storm"]; wind_speed = tgt["wind"]
	wetness = 1.0 if rain > 0.0 else 0.0

func next_state_manual() -> void:
	set_state(ORDER[(ORDER.find(state) + 1) % ORDER.size()])

func update(dt: float, sun_elev: float) -> void:
	_t += dt
	_timer -= dt
	if _timer <= 0.0:
		var opts: Array = NEXT[state]
		state = opts[_rng.randi() % opts.size()]
		_timer = _rng.randf_range(70.0, 170.0)
	var tgt: Dictionary = STATES[state]
	cloud = move_toward(cloud, tgt["cloud"], dt / 45.0)
	rain = move_toward(rain, tgt["rain"], dt / 18.0)
	storm = move_toward(storm, tgt["storm"], dt / 25.0)
	wind_speed = move_toward(wind_speed, tgt["wind"], dt / 10.0)
	wind_dir = wind_dir.rotated(sin(_t * 0.013) * dt * 0.03).normalized()
	gust = clampf(0.5 + 0.5 * sin(_t * 0.7) * sin(_t * 1.9 + 1.3), 0.0, 1.0)
	var sun := clampf(sun_elev, 0.0, 1.0) * (1.0 - cloud * 0.7)
	if rain > 0.02:
		wetness = move_toward(wetness, 1.0, rain * dt / 18.0)
	else:
		wetness = move_toward(wetness, 0.0, dt / (170.0 / (0.35 + sun * 1.5)))
	var day_t := clampf(sun_elev * 0.5 + 0.5, 0.0, 1.0)
	temperature = 6.0 + 15.0 * day_t - 3.0 * cloud - 2.5 * rain
	# lightning
	flash = maxf(0.0, flash - dt * 3.5)
	if _flash_double > 0.0:
		_flash_double -= dt
		if _flash_double <= 0.0:
			flash = 0.7
	if storm > 0.6:
		_flash_timer -= dt
		if _flash_timer <= 0.0:
			flash = 1.0
			_flash_double = _rng.randf_range(0.12, 0.3)
			var dist_km := _rng.randf_range(0.3, 5.0)
			thunder.append({"delay": dist_km * 2.94, "loud": clampf(1.2 / (1.0 + dist_km), 0.15, 1.0)})  # sound: ~340 m/s
			_flash_timer = _rng.randf_range(5.0, 18.0)
	for ev in thunder:
		ev["delay"] -= dt

## Returns the loudness of a thunderclap that has just arrived (0 if none).
func pop_thunder() -> float:
	for i in range(thunder.size()):
		if thunder[i]["delay"] <= 0.0:
			var l: float = thunder[i]["loud"]
			thunder.remove_at(i)
			return l
	return 0.0

func wind_vector() -> Vector2:
	return wind_dir * wind_speed * (0.75 + 0.5 * gust)
