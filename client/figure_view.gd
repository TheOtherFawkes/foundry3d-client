extends SubViewportContainer
# The player's character in the Character window, in a small world of its own: drag turns it, the wheel comes
# closer. It is drawn only while it can be seen, and made anew only when the character looks different.

const Avatar := preload("res://avatar.gd")
const LookCamera := preload("res://look_camera.gd")

var main                       # main.gd
var body: Avatar
var zoom := 1.0                # 1 = all of it, bigger = closer
var _port := SubViewport.new()
var _camera := Camera3D.new()
var _key := ""
var _held := false


func _init() -> void:
	stretch = true
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	tooltip_text = "Drag: turn.  Wheel: closer.  Double click: as before."
	_port.own_world_3d = true
	_port.transparent_bg = true
	_port.msaa_3d = Viewport.MSAA_2X
	_port.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_port)
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.6
	_camera.environment = env
	_camera.fov = 30.0
	_port.add_child(_camera)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.6, PI - 0.5, 0)
	_port.add_child(sun)


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT:
			_held = e.pressed
			if e.double_click and body != null:
				body.rotation.y = 0.0
				zoom = 1.0
			accept_event()
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			zoom = clampf(zoom * (1.15 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15), 0.5, 6.0)
			accept_event()
	elif e is InputEventMouseMotion and _held and body != null:
		body.rotation.y += e.relative.x * 0.01
		accept_event()


# Another character, or none.
func forget() -> void:
	if body != null:
		body.queue_free()
	body = null
	_key = ""


func _process(delta: float) -> void:
	if not is_visible_in_tree() or size.x < 1.0 or size.y < 1.0:  # (or not laid out yet)
		if body != null:
			body.process_mode = Node.PROCESS_MODE_DISABLED
		_held = false
		return
	var src: Avatar = main.my_source()
	if src != null and src.model == null:
		return  # (it isn't in the scene yet)
	var key: String = "o%d|%s" % [src.model.get_instance_id(), src.scale] if src != null else "m%d|%s" % [hash(main.my_look), main.token_label.text]
	if key != _key or body == null:
		_key = key
		if body == null:
			body = Avatar.new()
			_port.add_child(body)
			zoom = 1.0
		main._dress(body, src)
	body.process_mode = Node.PROCESS_MODE_INHERIT
	body.lively = src == null or src.lively
	body.set_motion(0.0, false, delta)
	# All of it in the picture; coming closer goes for the face.
	var has: Vector2 = LookCamera.extent(body)
	var half := tan(deg_to_rad(_camera.fov) / 2.0)
	var shape := size.x / maxf(size.y, 1.0)
	var far := maxf(has.y, has.x / shape) * 1.15 / (2.0 * half) / zoom + has.x * 0.3
	var at := Vector3(0, lerpf(has.y / 2.0, float(body.eye_height()), clampf(zoom - 1.0, 0.0, 1.0)), 0)
	_camera.look_at_from_position(at + Vector3(0, 0.06, -1).normalized() * far, at)
	_camera.near = maxf(far * 0.02, 0.01)
	_camera.far = far * 4.0 + 10.0
