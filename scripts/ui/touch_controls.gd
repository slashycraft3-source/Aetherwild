extends Control
## Two-thumb Android controls: left-half virtual joystick, right-half drag-to-look,
## small buttons (jump / run / crouch) at the bottom right. Each finger is tracked by index.

var player: CharacterBody3D
var main: Node

const STICK_RADIUS := 110.0
var _stick_id := -1
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _look_id := -1
var _buttons := {}   # name -> {rect: Rect2, id: int}
var _icons := {}     # name -> Texture2D (SVG, imported at 2x)
var _wx_state := ""

func _icon(name: String) -> Texture2D:
	if not _icons.has(name):
		_icons[name] = load("res://assets/ui/%s.svg" % name)
	return _icons[name]

func _process(_d: float) -> void:
	if main != null and main.weather != null and main.weather.state != _wx_state:
		_wx_state = main.weather.state
		queue_redraw()

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if not DisplayServer.is_touchscreen_available():
		visible = false
		set_process_input(false)
		return
	_layout_buttons()
	get_viewport().size_changed.connect(func(): _layout_buttons(); queue_redraw())
	queue_redraw()

func _layout_buttons() -> void:
	var s := get_viewport_rect().size
	_buttons = {
		"jump": {"rect": Rect2(s.x - 190, s.y - 200, 130, 130), "id": -1},
		"run": {"rect": Rect2(s.x - 330, s.y - 130, 100, 100), "id": -1},
		"crouch": {"rect": Rect2(s.x - 330, s.y - 250, 100, 100), "id": -1},
		"quality": {"rect": Rect2(s.x - 140, 24, 100, 100), "id": -1},
		"weather": {"rect": Rect2(s.x - 140, 140, 100, 100), "id": -1},
		"info": {"rect": Rect2(s.x - 140, 256, 100, 100), "id": -1},
		"bench": {"rect": Rect2(s.x - 140, 372, 100, 100), "id": -1},
	}

func _input(event: InputEvent) -> void:
	if _buttons.is_empty():
		_layout_buttons()
	var half := get_viewport_rect().size.x * 0.5
	if event is InputEventScreenTouch:
		if event.pressed:
			for b in _buttons:
				if _buttons[b]["rect"].has_point(event.position):
					_buttons[b]["id"] = event.index
					_apply_button(b, true)
					return
			if event.position.x < half and _stick_id == -1:
				_stick_id = event.index
				_stick_origin = event.position
				_stick_pos = event.position
			elif event.position.x >= half and _look_id == -1:
				_look_id = event.index
		else:
			for b in _buttons:
				if _buttons[b]["id"] == event.index:
					_buttons[b]["id"] = -1
					_apply_button(b, false)
			if event.index == _stick_id:
				_stick_id = -1
				player.touch_move = Vector2.ZERO
			if event.index == _look_id:
				_look_id = -1
		queue_redraw()
	elif event is InputEventScreenDrag:
		if event.index == _stick_id:
			_stick_pos = event.position
			var d := (_stick_pos - _stick_origin).limit_length(STICK_RADIUS)
			player.touch_move = d / STICK_RADIUS
		elif event.index == _look_id:
			player.apply_look(event.relative, player.touch_sensitivity)
		queue_redraw()

func _apply_button(name: String, down: bool) -> void:
	match name:
		"jump": if down: player.touch_jump = true
		"run": player.touch_run = down
		"crouch": player.touch_crouch = down
		"quality": if down and main != null: main.cycle_quality()
		"weather": if down and main != null: main.next_weather()
		"info": if down and main != null: main.toggle_debug()
		"bench": if down and main != null: main.toggle_benchmark()

func _draw() -> void:
	if _stick_id != -1:
		draw_arc(_stick_origin, STICK_RADIUS, 0, TAU, 48, Color(1, 1, 1, 0.35), 3.0)
		draw_circle(_stick_origin + (_stick_pos - _stick_origin).limit_length(STICK_RADIUS), 36, Color(1, 1, 1, 0.35))
	for b in _buttons:
		var r: Rect2 = _buttons[b]["rect"]
		var down: bool = _buttons[b]["id"] != -1
		draw_circle(r.get_center(), r.size.x * 0.5, Color(0, 0, 0, 0.30 if not down else 0.5))
		draw_arc(r.get_center(), r.size.x * 0.5 - 1.5, 0, TAU, 40, Color(1, 1, 1, 0.55 if not down else 0.9), 3.0)
		var icon_name: String = b
		if b == "weather":
			icon_name = "w_" + (_wx_state if _wx_state != "" else "clear")
		var tex := _icon(icon_name)
		if tex != null:
			var isz := r.size.x * 0.58
			draw_texture_rect(tex, Rect2(r.get_center() - Vector2(isz, isz) * 0.5, Vector2(isz, isz)), false, Color(1, 1, 1, 0.9 if not down else 1.0))
		else:
			draw_string(ThemeDB.fallback_font, r.position + Vector2(8, r.size.y * 0.55), b.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 16, 20, Color(1, 1, 1, 0.8))
