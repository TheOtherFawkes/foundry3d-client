extends SubViewportContainer
# The player's character in the Character window, in a small world of its own: moved around as
# on the Look tab. It is drawn only while it can be seen, and made anew only when the character looks different.

const Avatar := preload("res://avatar.gd")
const LookCamera := preload("res://look_camera.gd")

var main                       # main.gd
var body: Avatar
var _yaw := PI
var _pitch := 0.1
var _far := 0.0                # how far away the camera is, 0 = from the front with all of it in the picture
var _offset := Vector3.ZERO    # what it looks at, from the middle of the body
var _pan := false
var _port := SubViewport.new()
var _camera := Camera3D.new()
var _key := ""
var _drag := 0                 # the mouse button held


func _init() -> void:
	stretch = true
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	tooltip_text = "Drag: turn and tilt.  Right drag or Shift: move.  Wheel: zoom.  Double click: as before."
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


# The same as on the Look tab (look_camera.gd): drag = turn and tilt, right drag (or Shift) = move, wheel = zoom.
func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		if e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			if e.double_click and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				_far = 0.0
			elif e.pressed and _drag == 0:
				_drag = e.button_index
				_pan = e.button_index == MOUSE_BUTTON_RIGHT or e.shift_pressed
			elif not e.pressed and e.button_index == _drag:
				_drag = 0
			accept_event()
		elif e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_far = LookCamera.zoomed(_far, e.button_index)
			accept_event()
	elif e is InputEventMouseMotion and _drag != 0 and body != null:
		if _pan:  # what is under the mouse stays under it
			var per_px := 2.0 * _far * tan(deg_to_rad(_camera.fov) / 2.0) / maxf(size.y, 1.0)
			var has: Vector2 = LookCamera.extent(body)
			_offset = LookCamera.in_reach(_offset + (_camera.global_basis.y * e.relative.y - _camera.global_basis.x * e.relative.x) * per_px, has.y, has.x)
		else:
			var by: Vector2 = LookCamera.turn_of(main, e.relative)
			_yaw += by.x
			_pitch = clampf(_pitch + by.y, -1.5, 1.5)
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
		_drag = 0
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
			_far = 0.0
		main._dress(body, src)
	body.process_mode = Node.PROCESS_MODE_INHERIT
	body.lively = src == null or src.lively
	body.set_motion(0.0, false, delta)
	if _far == 0.0:
		var has: Vector2 = LookCamera.extent(body)
		_far = maxf(has.y, has.x / (size.x / maxf(size.y, 1.0))) * 1.15 / (2.0 * tan(deg_to_rad(_camera.fov) / 2.0)) + has.x * 0.3
		_yaw = PI
		_pitch = 0.1
		_offset = Vector3.ZERO
	var at := Vector3(0, LookCamera.extent(body).y / 2.0, 0) + _offset
	_camera.position = at + LookCamera._back(_yaw, _pitch) * _far
	_camera.rotation = Vector3(-_pitch, _yaw, 0)
	_camera.near = maxf(_far * 0.02, 0.01)
	_camera.far = _far * 4.0 + 10.0
