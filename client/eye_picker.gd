extends PanelContainer
# "Set eye height": the character from the front, standing still. A click on its
# eyes sets how high the first-person camera sits for everyone who uses this model
# (eyes.gd). Opened by the character editor.

signal picked(key: String, y)   # y: the clicked height, or null = back to automatic

const Parts := preload("res://character_parts.gd")
const Eyes := preload("res://eyes.gd")
const VIEW := Vector2i(520, 540)

var key := ""
var _model: Node3D
var _port: SubViewport
var _cam: Camera3D
var _line: ColorRect
var _text: Label
var _picture: TextureRect
var _top := 2.3


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.97)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(12)
	add_theme_stylebox_override("panel", bg)
	var box := VBoxContainer.new()
	add_child(box)
	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(VIEW.x, 0)
	box.add_child(_text)
	_port = SubViewport.new()
	_port.size = VIEW
	_port.own_world_3d = true
	_port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_port)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.background_mode = Environment.BG_COLOR
	we.environment.background_color = Color(0.3, 0.32, 0.36)
	we.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	we.environment.ambient_light_color = Color(0.75, 0.75, 0.75)
	_port.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, 25, 0)
	sun.light_energy = 0.6
	_port.add_child(sun)
	_cam = Camera3D.new()
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_port.add_child(_cam)
	_picture = TextureRect.new()
	_picture.texture = _port.get_texture()
	_picture.custom_minimum_size = VIEW
	_picture.mouse_filter = Control.MOUSE_FILTER_STOP
	_picture.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_picture.clip_contents = true
	_picture.gui_input.connect(_on_input)
	box.add_child(_picture)
	_line = ColorRect.new()
	_line.color = Color(1.0, 0.85, 0.2, 0.8)
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line.size = Vector2(VIEW.x, 2)
	_picture.add_child(_line)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Turn", func(): if _model != null: _model.rotation.y += PI / 2.0)
	_button(row, "Automatic", _pick.bind(null))
	_button(row, "Close", close)


func _button(row: Node, text: String, action: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	row.add_child(b)


func open(look: Dictionary) -> void:
	_clear()
	_model = Parts.build(Parts.clean(look))
	if _model == null:
		return
	key = Eyes.key_of(_model)
	for a in _model.find_children("*", "AnimationPlayer", true, false):
		a.free()
	for m in _model.find_children("*", "MeshInstance3D", true, false):
		if Eyes.on_head(m, _model):
			m.visible = false  # hats and hair could hide the eyes
	_port.add_child(_model)
	_port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_top = maxf(float(_model.get_meta("top", 2.3)), 0.1) * 1.2  # hats stand above it
	_cam.size = _top * 1.05
	_cam.position = Vector3(0, _top * 0.5, 50)
	_cam.far = 200.0
	visible = true
	reset_size()
	_show()


func close() -> void:
	visible = false
	_clear()


func _clear() -> void:
	if _model != null:
		_model.queue_free()
		_model = null
	if _port != null:
		_port.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _show() -> void:
	if _model == null:
		return
	var e := Eyes.of(_model)
	var y := float(Eyes.saved.get(key, e["y"]))
	_line.position.y = (0.5 - (y - _cam.position.y) / _cam.size) * VIEW.y - 1.0
	if Eyes.saved.has(key):
		_text.text = "The yellow line is the eye height you clicked. It is saved for everyone who uses this model. Click again to change it."
	elif e["how"] == "none":
		_text.text = "The eyes of this model could not be found. Click them once. The mouse wheel zooms."
	else:
		_text.text = "The yellow line is the eye height found automatically. If it isn't at the eyes, click them. The mouse wheel zooms."


func _on_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed or _model == null:
		return
	var y: float = _cam.position.y + (0.5 - event.position.y / VIEW.y) * _cam.size
	match event.button_index:
		MOUSE_BUTTON_LEFT:
			_pick(y)
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			# Zoom towards the mouse.
			var size: float = clampf(_cam.size * (0.85 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.85), _top * 0.05, _top * 3.0)
			_cam.position.y = y + (_cam.position.y - y) * size / _cam.size
			_cam.size = size
			_show()
	_picture.accept_event()


func _pick(y) -> void:
	if key == "":
		return
	if y == null:
		Eyes.saved.erase(key)
	else:
		Eyes.saved[key] = snappedf(y, 0.0001)
	picked.emit(key, Eyes.saved.get(key))
	_show()
