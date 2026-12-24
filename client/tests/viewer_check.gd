extends Node
# The "Browse..." window (asset_viewer.gd), with the mouse and keys, needs a screen:
#   SHOTS=<folder> xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/viewer_check.tscn
# Opens it from the Library, scrolls, searches, looks at a texture and an object alone,
# uses one, and does the same from the other small lists. Prints the longest frame of each part.

var m
var dm
var bad := 0
var shots := OS.get_environment("SHOTS")
var worst := 0.0
var last := 0


func _process(_d: float) -> void:
	var now := Time.get_ticks_usec()
	worst = maxf(worst, (now - last) / 1000.0)
	last = now


func _ready() -> void:
	get_tree().create_timer(170.0).timeout.connect(func(): get_tree().quit(1))  # (a script error ends the check without a word)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1600, 900)
	await _wait(20)
	for d in [{"type": "joined", "role": "dm", "name": "GM"}, {"type": "system", "can": [], "initiative": "party"}]:
		m._on_module_message(d.merged({"to": "all", "from": "bot"}))
	await _wait(60)
	dm = m.dm
	_part("before")
	var scene := JSON.stringify(dm.view.to_data())
	var lib = dm.library
	lib._kinds["texture"].pressed.emit()
	_open(lib)
	var v = lib._viewer
	await _wait(3)
	_part("open textures")
	await _loaded(v)
	_part("their pictures")
	_ok(v._keys.size() > 100, "%d textures" % v._keys.size())
	await _shot("grid")
	await _click(v, v._grid.get_global_transform() * (v._cell() * Vector2(1.5, 0.4)))
	_ok(v._alone and v._at == 1, "a click shows the second one alone")
	await _loaded(v)
	await _shot("alone")
	await _key(KEY_RIGHT)
	_ok(v._at == 2, "right arrow: the next")
	v._repeat.button_pressed = true
	await _loaded(v)
	await _shot("repeated")
	var focus: Vector3 = dm.focus
	Input.action_press("pan_left")
	await _wait(10)
	Input.action_release("pan_left")
	_ok(dm.focus == focus, "the map behind it stays still")
	await _key(KEY_ESCAPE)
	_ok(v.visible and not v._alone, "Esc: back to all")
	v._list._search.text = "brick"
	v._list._search.text_changed.emit("brick")
	await _wait(5)
	_ok(v._keys.size() > 0 and v._keys.size() < 60, "search: %d" % v._keys.size())
	await _loaded(v)
	await _shot("search")
	_ok(JSON.stringify(dm.view.to_data()) == scene, "the scene is as it was")
	await _click(v, v._grid.get_global_transform() * (v._cell() * Vector2(0.5, 0.4)))
	var id: String = v._keys[0].substr(2)
	await _key(KEY_ENTER)
	_ok(not v.visible and dm.paint_look.id == id and dm.tool == "paint", "Use this: Surfaces has " + id)
	_ok(v._pics._have.is_empty() and v._pics.bodies.is_empty(), "closed: nothing is kept")

	# Objects.
	lib._kinds["object"].pressed.emit()
	await _wait(5)
	_part("between")
	_open(lib)
	await _wait(3)
	_part("open objects")
	await _loaded(v)
	_part("their pictures")
	await _shot("objects")
	for i in 40:
		v._scroll.scroll_vertical += 400
		await _wait(2)
	_part("scrolling")
	await _loaded(v)
	_part("pictures after it")
	print("kept: %d pictures, %d objects" % [v._pics._have.size(), v._pics.bodies.size()])
	_ok(v._pics._have.size() < 200, "far ones are let go")
	await _shot("objects2")
	v._show_alone(v._in_view().x + 1)
	await _loaded(v)
	await _wait(5)
	await _shot("object")
	_ok(v._body != "", "the object itself")
	id = v._keys[v._at].substr(2)
	await _click(v, v._use.get_global_rect().get_center())
	_ok(not v.visible and dm.prop_kind == id and dm.tool == "objects", "Use this: Objects has " + id)

	# The other small lists.
	dm._set_tool("walls")
	await _wait(5)
	dm._open_look("wall")
	await _wait(5)
	_open(dm.look_browser)
	await _wait(10)
	v = dm.look_browser._viewer
	_ok(v.visible and dm.look_popup.visible, "from New walls")
	await _loaded(v)
	v._show_alone(3)
	await _loaded(v)
	await _shot("walls")
	id = v._keys[3].substr(2)
	await _click(v, v._use.get_global_rect().get_center())
	_ok(dm.looks["wall"].get("t") == id and dm.look_popup.visible, "New walls have " + id)
	await _shot("walls_after")
	dm.look_popup.hide()
	dm.generator._edit_clutter()
	await _wait(5)
	var small = dm.generator._clutter._browser
	_open(small)
	await _wait(10)
	v = small._viewer
	v._show_alone(2)
	await _key(KEY_ENTER)
	_ok(not v.visible and small.picked_ids() == [v._keys[2].substr(2)], "from the Clutter window")
	print("VIEWER CHECK: %d wrong" % bad)
	get_tree().quit(1 if bad > 0 else 0)


func _open(list) -> void:
	for b in list.find_children("*", "Button", true, false):
		if b.text == "Browse...":
			b.pressed.emit()
			return
	_ok(false, "no Browse button")


func _loaded(v) -> void:
	var t := Time.get_ticks_msec()
	await _wait(3)
	while Time.get_ticks_msec() - t < 60000:
		if v._pics._want.all(func(w): return v._pics._has(w[0], w[1]) or v._pics._none.has(w[0])):
			print("  all there after %d ms, unreadable: %s" % [Time.get_ticks_msec() - t, v._pics._none.keys()])
			return
		await _wait(1)
	_ok(false, "pictures never came")


func _part(what: String) -> void:
	print("  longest frame, %s: %.0f ms" % [what, worst])
	worst = 0.0


func _click(v, at: Vector2) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at + Vector2(v.position)
		e.global_position = e.position
		get_viewport().push_input(e)
		await _wait(3)


func _key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		get_viewport().push_input(e)
		await _wait(3)


func _ok(good: bool, what: String) -> void:
	print("ok: " if good else "WRONG: ", what)
	bad += 0 if good else 1


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _shot(name: String) -> void:
	if shots != "":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shots.path_join(name + ".png"))
		last = Time.get_ticks_usec()
