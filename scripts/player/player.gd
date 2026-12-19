extends CharacterBody3D
## First-person controller. Desktop: WASD, mouse, Space, Shift, Ctrl. Android: see touch_controls.gd.

const WALK_SPEED := 3.5
const RUN_SPEED := 7.0
const CROUCH_SPEED := 1.8
const ACCEL := 14.0
const DECEL := 18.0
const JUMP_VELOCITY := 4.6
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.1
const EYE_OFFSET := 0.15          # eyes sit below top of capsule

var gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var mouse_sensitivity := 0.0025
var touch_sensitivity := 0.006
var head_bob_enabled := true      # accessibility toggle (settings UI comes with Milestone 2)
var fov := 75.0

# Written by touch_controls.gd
var touch_move := Vector2.ZERO
var touch_run := false
var touch_jump := false
var touch_crouch := false

var camera: Camera3D
var head: Node3D
var _shape: CollisionShape3D
var _capsule: CapsuleShape3D
var _bob_t := 0.0
var _pitch := 0.0

func _ready() -> void:
	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.35
	_capsule.height = STAND_HEIGHT
	_shape = CollisionShape3D.new()
	_shape.shape = _capsule
	_shape.position.y = STAND_HEIGHT * 0.5
	add_child(_shape)
	head = Node3D.new()
	head.position.y = STAND_HEIGHT - EYE_OFFSET
	add_child(head)
	camera = Camera3D.new()
	camera.fov = fov
	camera.far = 1500.0
	head.add_child(camera)
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.4
	_ensure_input_map()
	if not _is_touch_device():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _is_touch_device() -> bool:
	return DisplayServer.is_touchscreen_available()

func _ensure_input_map() -> void:
	var map := {
		"move_forward": KEY_W, "move_back": KEY_S, "move_left": KEY_A, "move_right": KEY_D,
		"jump": KEY_SPACE, "run": KEY_SHIFT, "crouch": KEY_CTRL, "interact": KEY_E,
	}
	for action in map:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var ev := InputEventKey.new()
		ev.physical_keycode = map[action]
		InputMap.action_add_event(action, ev)

func apply_look(delta_pixels: Vector2, sensitivity: float) -> void:
	rotate_y(-delta_pixels.x * sensitivity)
	_pitch = clampf(_pitch - delta_pixels.y * sensitivity, deg_to_rad(-88.0), deg_to_rad(88.0))
	head.rotation.x = _pitch

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		apply_look(event.relative, mouse_sensitivity)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and not _is_touch_device():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _physics_process(delta: float) -> void:
	var crouching := Input.is_action_pressed("crouch") or touch_crouch
	var target_h := CROUCH_HEIGHT if crouching else STAND_HEIGHT
	if not crouching and not is_equal_approx(_capsule.height, STAND_HEIGHT):
		# Only stand up if there is headroom.
		var q := PhysicsRayQueryParameters3D.create(global_position + Vector3.UP * CROUCH_HEIGHT,
			global_position + Vector3.UP * (STAND_HEIGHT + 0.05), collision_mask, [get_rid()])
		if not get_world_3d().direct_space_state.intersect_ray(q).is_empty():
			target_h = CROUCH_HEIGHT
	_capsule.height = lerpf(_capsule.height, target_h, minf(1.0, delta * 12.0))
	_shape.position.y = _capsule.height * 0.5
	head.position.y = _capsule.height - EYE_OFFSET

	if not is_on_floor():
		velocity.y -= gravity * delta

	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	if touch_move.length() > 0.01:
		input = touch_move
	var running := (Input.is_action_pressed("run") or touch_run) and not crouching
	var speed := CROUCH_SPEED if crouching else (RUN_SPEED if running else WALK_SPEED)
	var wish := (transform.basis * Vector3(input.x, 0.0, input.y)).normalized() * speed * minf(1.0, input.length())
	var rate := ACCEL if input.length() > 0.01 else DECEL
	velocity.x = move_toward(velocity.x, wish.x, rate * delta)
	velocity.z = move_toward(velocity.z, wish.z, rate * delta)

	if (Input.is_action_just_pressed("jump") or touch_jump) and is_on_floor():
		velocity.y = JUMP_VELOCITY
	touch_jump = false

	move_and_slide()
	_head_bob(delta, running)

func _head_bob(delta: float, running: bool) -> void:
	var cam_y := 0.0
	if head_bob_enabled and is_on_floor():
		var h := Vector2(velocity.x, velocity.z).length()
		if h > 0.5:
			_bob_t += delta * h * 1.6
			cam_y = sin(_bob_t) * (0.035 if running else 0.02)
	camera.position.y = lerpf(camera.position.y, cam_y, minf(1.0, delta * 10.0))
