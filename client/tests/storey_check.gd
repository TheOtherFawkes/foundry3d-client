extends Node
# Shift+PgUp / PgDn, dragging out how far a light reaches, Recently used in the lists and the
# recent servers. On a screen of its own:
#   xvfb-run -a godot --audio-driver Dummy --rendering-method gl_compatibility --path client res://tests/storey_check.tscn

const HERE := Vector2(640, 380)

var m
var dm
var v
var bad := 0


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_servers()
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	dm.focus = Vector3.ZERO
	dm.zoom = 6.0
	dm._update_camera()
	await _wait(5)
	await _storeys()
	await _light()
	await _recent()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _servers() -> void:
	m.launch.set_value("last", "urls", [])
	for u in ["http://one:30000", "http://two:30000/", "http://one:30000"]:
		m.url_edit.text = u
		m._note_server()
	m._fill_recent()
	var pop = m.url_recent.get_popup()
	_is("two recent servers, the last first", pop.item_count == 2 and pop.get_item_text(0) == "http://one:30000" and m.url_recent.visible)


func _storeys() -> void:
	dm.builder.height_spin.value = 2.0
	dm._set_tool("select")
	v.apply_data(v.to_data(), v.to_data().merged({"rooms": [{"p": [[-2, -2], [2, -2], [2, 2], [-2, 2]], "h": 2.0, "f": 0, "w": 0, "b": [0, 1]}]}, true), true)
	await _wait(10)
	var id: int = v.add_prop("table", 0.0, 0.0, 0.0, 1.0, {})
	v.footing.put(id)
	v.add_light(Vector3(1, 0, 1), 2, 4, "ffcc88", 0)
	await _wait(5)
	var first: Dictionary = v.to_data().duplicate(true)
	var h: float = v.props[id]["h"]
	dm.builder.select_all()
	_is("all picked (%d)" % dm.builder.sel.size(), dm.builder.sel.size() >= 3)
	await _press(KEY_PAGEUP)
	_is("the room is a storey higher", is_equal_approx(v.rooms[0]["y"], 2.0))
	_is("the table with it", is_equal_approx(v.props[id]["y"], 2.0) and absf(float(v.props[id]["h"]) - h) < 0.02 and absf(v.props[id]["node"].position.y - 2.0 - h) < 0.02)
	_is("the light too", is_equal_approx(v.lights[0]["y"], 2.0))
	_is("the build level goes along", is_equal_approx(dm.builder.level_spin.value, 2.0) and not dm.builder.sel.is_empty())
	await _press(KEY_PAGEDOWN)
	_is("and down again", is_equal_approx(v.rooms[0]["y"], 0.0) and is_equal_approx(v.props[id]["y"], 0.0) and is_equal_approx(v.lights[0]["y"], 0.0))
	await _press(KEY_PAGEDOWN)
	_is("and a storey below the ground", is_equal_approx(v.rooms[0]["y"], -2.0) and is_equal_approx(v.props[id]["y"], -2.0) and is_equal_approx(v.lights[0]["y"], -2.0))
	await _press(KEY_PAGEUP)
	_is("up again from there", is_equal_approx(v.rooms[0]["y"], 0.0) and is_equal_approx(v.props[id]["y"], 0.0) and is_equal_approx(v.lights[0]["y"], 0.0))
	dm.builder.show_pick({"t": "prop", "i": id})
	await _press(KEY_PAGEUP)
	_is("the table alone goes up: %s" % [v.props[id]["y"]], float(v.props[id]["y"]) > 1.5)
	for k in 5:  # (five moves)
		await dm.undo_step(false)
	await _wait(5)
	var now: Dictionary = v.to_data()
	_is("undo brings everything back", now["rooms"] == first["rooms"] and now["props"] == first["props"] and now["lights"] == first["lights"])


func _light() -> void:
	dm.builder.clear_selection()
	dm.builder.level_spin.value = 0.0
	dm._set_tool("light")
	await _wait(5)
	var n: int = v.lights.size()
	await _mouse(HERE, true)
	for k in 10:
		await _move(HERE + Vector2(k * 20, 0), true)
	await _mouse(HERE + Vector2(180, 0), false)
	var e: Dictionary = v.lights[-1]
	var want: float = Vector2(dm._ground_point(HERE + Vector2(180, 0)).x - e["x"], dm._ground_point(HERE + Vector2(180, 0)).z - e["z"]).length()
	_is("one light, dragged to %.2f (%.2f)" % [e["d"], want], v.lights.size() == n + 1 and absf(float(e["d"]) - want) < 0.2 and absf(float(e["b"]) * 2.0 - float(e["d"])) < 0.02)
	await _mouse(HERE + Vector2(20, 120), true)
	await _mouse(HERE + Vector2(20, 120), false)
	_is("a click has the window's numbers", is_equal_approx(v.lights[-1]["d"], dm.fx_panel.dim.value))


func _recent() -> void:
	var b = dm.library
	_is("a list is there", b != null)
	if b == null:
		return
	b.use([b._order[3]], b._order[3])
	b.use([b._order[1]], b._order[1])
	b._fill()
	var top: TreeItem = b._tree.get_root().get_first_child()
	_is("Recently used comes first: " + top.get_text(b.NAME), top.get_text(b.NAME).begins_with("Recently used"))
	_is("the last one first", b._keys_in(b.RECENT)[0] == b._order[1])


func _press(k: int) -> void:
	for on in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.shift_pressed = true
		e.pressed = on
		get_viewport().push_input(e)
		await _wait(6)


func _mouse(at: Vector2, on: bool) -> void:
	await _move(at, false)
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = on
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)
	await _wait(3)


func _move(at: Vector2, held: bool) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	Input.parse_input_event(e)
	await _wait(2)


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _is(what: String, ok: bool) -> void:
	print(("ok     " if ok else "WRONG  ") + what)
	if not ok:
		bad += 1
