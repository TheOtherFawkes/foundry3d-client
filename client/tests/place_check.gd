extends Node
# Placing with Alt held (off the grid) and turning with Ctrl+wheel, through the real mouse
# path. On a screen of its own:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/place_check.tscn
# With a window manager that keeps Alt+click for moving windows (Cinnamon's; needs python3-xlib):
#   xvfb-run -a dbus-run-session sh -c 'muffin --x11 & sleep 3; godot ... res://tests/place_check.tscn -- --real'
# --real: the clicks come from the X server instead of from inside the game.

const HERE := Vector2(640, 380)

var m
var dm
var v
var real := false
var bad := 0


func _ready() -> void:
	real = "--real" in OS.get_cmdline_user_args()
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	dm.focus = Vector3.ZERO
	dm.zoom = 6.0
	dm._update_camera()
	await _wait(5)
	await _alt()
	await _alt_tools()
	await _turning()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _alt() -> void:
	dm._on_prop_picked("table")
	await _click(HERE + Vector2(13, 7))
	_is("a click places an object", v.props.size() == 1)
	if v.props.size() == 1:
		var p: Dictionary = v.props.values()[0]
		_is("on the grid", is_equal_approx(p["x"], snappedf(p["x"], 0.25)) and is_equal_approx(p["z"], snappedf(p["z"], 0.25)))
	var n: int = v.props.size()
	var spot := HERE + Vector2(237, 61)
	await _key(KEY_ALT, true)
	await _click(spot)
	_is("Alt + click places an object", v.props.size() == n + 1)
	if v.props.size() == n + 1:
		var p: Dictionary = v.props.values()[-1]
		var want: Vector3 = dm._surface_point(spot)
		_is("where the mouse is", Vector2(p["x"] - want.x, p["z"] - want.z).length() < 0.03)
	await _key(KEY_ALT, false)
	await _wait(3)
	_is("the mouse is free again after Alt", Input.mouse_mode == Input.MOUSE_MODE_VISIBLE)


# Dragging with Alt: a wall, and an object with Select.
func _alt_tools() -> void:
	dm._set_tool("walls")
	await _key(KEY_ALT, true)
	await _drag(HERE + Vector2(30, 150), HERE + Vector2(219, 173))
	_is("Alt + drag draws a wall", v.lines.size() == 1)
	dm._set_tool("paint")
	_is("Alt: Surfaces paints the whole wall", dm._scope() == 1)
	dm._set_tool("select")
	dm.builder.clear_selection()
	var id: int = v.props.keys()[0]
	var was := Vector2(v.props[id]["x"], v.props[id]["z"])
	await _drag(_screen(id), _screen(id) + Vector2(-71, -53))
	var now := Vector2(v.props[id]["x"], v.props[id]["z"])
	_is("Alt + drag moves an object", now.distance_to(was) > 0.1)
	await _key(KEY_ALT, false)


func _turning() -> void:
	# In hand: only the next one changes, whatever is under the mouse.
	var id: int = v.props.keys()[0]
	dm._on_prop_picked("table")
	await _move(_screen(id))
	_is("the mouse is on the object", dm.picker.prop_at(get_viewport().get_mouse_position()) == id)
	var was := JSON.stringify(v.to_data())
	var rot: float = dm.prop_rot
	var size: float = dm.prop_size.value
	await _key(KEY_CTRL, true)
	await _wheel(true)
	await _key(KEY_CTRL, false)
	_is("Ctrl + wheel turns the one in hand by 15°", is_equal_approx(absf(angle_difference(rot, dm.prop_rot)), PI / 12.0))
	_is("Ctrl + wheel leaves the scene alone", JSON.stringify(v.to_data()) == was)
	await _key(KEY_SHIFT, true)
	await _wheel(true)
	await _key(KEY_SHIFT, false)
	_is("Shift + wheel resizes the one in hand", dm.prop_size.value > size)
	_is("Shift + wheel leaves the scene alone", JSON.stringify(v.to_data()) == was)
	rot = dm.prop_rot
	await _key(KEY_R, true)
	await _key(KEY_R, false)
	_is("R turns the one in hand by 90°", is_equal_approx(absf(angle_difference(rot, dm.prop_rot)), PI / 2.0))
	_is("R leaves the scene alone", JSON.stringify(v.to_data()) == was)
	# Placed on it: turned as in hand, and attached.
	rot = dm.prop_rot
	var ids: Array = v.props.keys()
	dm.prop_size.value = 0.4
	await _click(_screen(id))
	var added: Array = v.props.keys().filter(func(i): return not ids.has(i))
	_is("placed on the other object", added.size() == 1)
	if added.size() == 1:
		_is("with its turn", absf(angle_difference(v.props[added[0]]["rot"], rot)) < 0.01)
		_is("attached to it", int(v.props[added[0]].get("p", 0)) == int(v.props[id].get("u", -1)))
	# An effect in hand, the mouse on one in the scene.
	dm._set_tool("effect")
	await _click(HERE + Vector2(150, -120))
	await _wait(2)
	was = JSON.stringify(v.to_data())
	_is("an effect is placed", v.effects.size() == 1)
	rot = dm.effect_rot
	await _key(KEY_R, true)
	await _key(KEY_R, false)
	_is("R turns the effect in hand", absf(angle_difference(rot, dm.effect_rot)) > 1.0)
	_is("R leaves the placed effect alone", JSON.stringify(v.to_data()) == was)
	# A building in hand, with an object picked in the scene.
	dm._set_tool("select")
	dm.builder.sel = [{"t": "prop", "i": id}]
	dm.start_stamp({"rooms": [{"p": [[-1, -1], [1, -1], [1, 1], [-1, 1]]}], "lines": [], "doors": [], "props": [], "textures": []})
	was = JSON.stringify(v.to_data())
	await _key(KEY_CTRL, true)
	await _wheel(true)
	await _key(KEY_CTRL, false)
	_is("Ctrl + wheel turns the building in hand", dm.stamp_turns == 1)
	_is("and nothing in the scene", JSON.stringify(v.to_data()) == was)
	dm._stop_stamp()
	# Nothing in hand: Select turns what is picked, and only that.
	dm._set_tool("select")
	dm.builder.sel = [{"t": "prop", "i": id}]
	await _wait(2)
	rot = v.props[id]["rot"]
	await _key(KEY_CTRL, true)
	await _wheel(true)
	await _key(KEY_CTRL, false)
	_is("Select: Ctrl + wheel turns the picked object", is_equal_approx(absf(angle_difference(rot, v.props[id]["rot"])), PI / 12.0))


# ---------------- Hands ----------------

func _is(what: String, ok: bool) -> void:
	print(("ok     " if ok else "WRONG  ") + what)
	if not ok:
		bad += 1


func _screen(id: int) -> Vector2:
	return dm.camera.unproject_position((v.props[id]["node"] as Node3D).global_position)


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _x(args: Array) -> void:
	OS.execute("python3", [ProjectSettings.globalize_path("res://tests/xmouse.py")] + args)
	await _wait(6)


func _move(p: Vector2) -> void:
	if real:
		var at := Vector2i(p) + get_window().position
		await _x(["move", str(at.x), str(at.y)])
		return
	Input.warp_mouse(p)
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) else 0
	_mods(e)
	Input.parse_input_event(e)
	await _wait(3)


func _button(b: int, down: bool, p: Vector2) -> void:
	if real:
		await _x(["down" if down else "up", str(b)])
		return
	var e := InputEventMouseButton.new()
	e.button_index = b as MouseButton
	e.pressed = down
	e.position = p
	e.global_position = p
	_mods(e)
	Input.parse_input_event(e)
	await _wait(3)


func _mods(e: InputEventWithModifiers) -> void:
	e.alt_pressed = Input.is_key_pressed(KEY_ALT)
	e.ctrl_pressed = Input.is_key_pressed(KEY_CTRL)
	e.shift_pressed = Input.is_key_pressed(KEY_SHIFT)


func _click(p: Vector2) -> void:
	await _move(p)
	await _button(1, true, p)
	await _button(1, false, p)


func _drag(a: Vector2, b: Vector2) -> void:
	await _move(a)
	await _button(1, true, a)
	await _move(a.lerp(b, 0.5))
	await _move(b)
	await _button(1, false, b)


func _wheel(up: bool) -> void:
	var p := get_viewport().get_mouse_position()
	await _button(4 if up else 5, true, p)
	await _button(4 if up else 5, false, p)


func _key(k: Key, down: bool) -> void:
	if real:
		await _x(["key", {KEY_ALT: "Alt_L", KEY_CTRL: "Control_L", KEY_SHIFT: "Shift_L", KEY_R: "r"}[k], "press" if down else "release"])
	else:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		_mods(e)
		Input.parse_input_event(e)
	if k == KEY_ALT and down:
		await get_tree().create_timer(0.4).timeout  # (a hand takes that long to the click)
	await _wait(3)
