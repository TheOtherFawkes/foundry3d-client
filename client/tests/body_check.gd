extends Node
# Checks bodies on the player's and the GM's screen: E, Take, Take all, Close, the GM's Delete,
# and what very many of them cost. No Foundry and no bot: their messages are played in.
#   godot --headless --path client res://tests/body_check.tscn          (--shot=file.png: a picture, with a screen)

const SCENE := {"format": 1, "rooms": [{"p": [[-9, -7], [9, -7], [9, 7], [-9, 7]], "h": 2.5}],
	"lines": [{"a": [0, -7], "b": [0, 7], "h": 2.5}], "doors": [[0, 0, 1, 0, "gate", 0]]}

var m
var sent: Array = []
var bad := 0
var shot := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			shot = a.trim_prefix("--shot=")
	get_window().size = Vector2i(1920, 1080)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	await _player()
	m.queue_free()
	await _wait(10)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	await _gm()
	print("BODY CHECK: %d problems" % bad)
	get_tree().quit(1 if bad else 0)


func _check(ok: bool, text: String) -> void:
	print(("ok       " if ok else "PROBLEM  ") + text)
	if not ok:
		bad += 1


func _wait(n := 6) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(JSON.parse_string(JSON.stringify(d)))


func _key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = k
		e.keycode = k
		e.pressed = down
		get_viewport().push_input(e)
	await _wait(3)


func _press(b: Button) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = b.get_global_rect().get_center()
		e.global_position = e.position
		get_viewport().push_input(e, true)
		await _wait(2)


func _find(text: String) -> Array:
	return m.loot_window.panel.find_children("*", "Button", true, false).filter(func(b): return b.text == text)


func _people(p2 := {}) -> void:
	_msg({"type": "positions", "scene": "hall", "playersScene": "hall", "enemies": [], "players": [
		{"userId": "p1", "name": "Mike", "x": -5, "y": 0, "z": 3, "rot": 0.0},
		{"userId": "p2", "name": "Ann", "x": -5, "y": 0, "z": -3, "rot": 0.0}.merged(p2, true)]})


func _dead(id: String, name_: String, x: float, z: float, more := {}) -> Dictionary:
	return {"id": id, "name": name_, "type": "skeleton-minion", "model": "", "lk": "", "x": x, "z": z, "y": 0, "rot": 0.0, "hp": 0, "maxHp": 4, "dead": true, "h": 50}.merged(more, true)


func _show_scene() -> void:
	await m.view.load_data(SCENE)
	m.load_state = ""
	m.load_name = "hall"
	await _wait(30)
	if "scene_name" in m:
		m.set("scene_name", "hall")


const FULL := {"type": "body", "who": {"id": "a"}, "name": "Skeleton", "note": "",
	"money": [{"path": "system.silver", "label": "Silver", "n": 12}],
	"items": [{"id": "i1", "name": "Sword", "type": "Weapon", "n": 1, "text": "Sharp."}, {"id": "i2", "name": "Arrows", "type": "Ammo", "n": 7, "text": ""}]}


func _player() -> void:
	m.link.user_id = "p1"
	_msg({"type": "joined", "role": "player", "character": {"name": "Mike", "hp": 5, "maxHp": 5}, "position": {"x": -5, "z": 3, "y": 0}})
	await _show_scene()
	_check(m._scene_here() == "hall", "(the scene is there)")
	var w = m.loot_window
	w.send = func(d): sent.append(d)
	_msg({"type": "bodies", "scene": "hall", "list": [_dead("x", "Too early", -5, 3)], "gone": []})
	_people()
	_check(m.enemies.is_empty(), "changes before the whole list are left alone")
	_msg({"type": "bodies", "scene": "hall", "all": true, "first": true, "list": [_dead("a", "Skeleton", -5, 2)], "gone": []})
	_people()
	await _wait(5)
	_check(m.enemies.has("a") and m.enemies["a"]["node"].dead, "a body lies there")
	_check(m.hud.hint.text.contains("search Skeleton") if "hint" in m.hud else true, "the hint says so")
	m.token.rotation.y = PI
	await _wait(3)
	_check(m._body_near(true) == "" and m._body_near(false) == "e:a", "beside a door it has to be looked at, else not")
	m.token.rotation.y = 0.0
	_check(m._body_near(true) == "e:a", "... looked at, it wins")
	await _key(KEY_E)
	_check(sent.size() == 1 and sent[0]["type"] == "body-look" and sent[0]["who"] == {"id": "a"}, "E asks what is on it: %s" % str(sent))
	_msg(FULL.duplicate(true))
	await _wait(5)
	_check(w.is_open() and _find("Take").size() == 3 and not _find("Take all")[0].disabled, "the window shows silver, sword and arrows")
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "... with the mouse free")
	var screen := get_viewport().get_visible_rect()
	_check(screen.encloses(w.panel.get_global_rect()), "... on the screen: %s" % str(w.panel.get_global_rect()))
	if shot != "":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shot)
	sent.clear()
	await _press(_find("Take")[1])
	_check(sent.size() == 1 and sent[0].get("items") == ["i1"] and not sent[0].has("all"), "Take takes that one: %s" % str(sent))
	await _press(_find("Take")[2])
	_check(sent.size() == 1, "... a second click waits for the answer")
	var less: Dictionary = FULL.duplicate(true)
	less["items"].pop_front()
	less["note"] = "You took Sword."
	_msg(less)
	await _wait(5)
	_check(_find("Take").size() == 2 and w.status.visible and w.status.text == "You took Sword.", "... and the list follows")
	sent.clear()
	await _press(_find("Take")[0])
	_check(sent.size() == 1 and sent[0].get("money") == ["system.silver"], "Take on the silver")
	_msg({"type": "error", "message": "Wait for your turn."})
	await _wait(3)
	_check(w.status.text.contains("Wait for your turn"), "a refusal shows in the window")
	sent.clear()
	await _press(_find("Take all")[0])
	_check(sent.size() == 1 and sent[0].get("all") == true, "Take all")
	_msg({"type": "body", "who": {"id": "a"}, "name": "Skeleton", "note": "You took 7 x Arrows.", "money": [], "items": []})
	await _wait(5)
	_check(w.is_open() and _find("Take").is_empty() and _find("Take all")[0].disabled, "empty: it says so, nothing to press")
	_people()
	_check(m.enemies.has("a"), "... and the body stays")
	sent.clear()
	await _press(_find("Close")[0])
	_check(not w.is_open() and sent[0]["type"] == "body-close", "Close closes")
	for how in [KEY_ESCAPE, KEY_E]:
		await _key(KEY_E)
		_msg(FULL.duplicate(true))
		await _wait(2)
		_check(w.is_open(), "(open again)")
		await _key(how)
		_check(not w.is_open(), "%s closes it" % OS.get_keycode_string(how))
	await _key(KEY_E)
	_msg(FULL.duplicate(true))
	await _wait(2)
	m.token.position.z = 6.0
	await _wait(3)
	_check(not w.is_open(), "walking away closes it")
	_check(m._body_near(false) == "", "... out of reach")
	# Another player.
	m.token.position = Vector3(-5, 0, -2)
	_people()
	_check(m._body_near(false) == "", "a living player is no body")
	_msg({"type": "look", "userId": "p2", "look": {"v": 1, "size": 1.2}})
	_people({"down": "out"})
	_check(m._body_near(false) == "", "... nor one who is only down")
	_people({"down": "dead"})
	_check(m._body_near(false) == "p:p2", "a dead one is")
	sent.clear()
	await _key(KEY_E)
	_check(sent.size() == 1 and sent[0]["who"] == {"userId": "p2"}, "... and E searches it")
	# They go on with a new character: the body stays behind.
	_msg({"type": "bodies", "scene": "hall", "list": [_dead("b", "Ann", -5, -3, {"body": 1, "type": "actor:x", "hp": -2})], "gone": []})
	_people({"name": "Berta", "x": -8, "z": 5})
	_people({"name": "Berta", "x": -8, "z": 5})
	_check(m.enemies.has("b") and m.enemies["b"]["node"].dead and m.enemies["b"]["node"].last_look != null, "the body stays when they go on, as the character it was")
	_check(m._body_near(false) == "e:b", "... and can be searched")
	m.token.position = Vector3(-0.5, 0, 3)
	_msg({"type": "bodies", "scene": "hall", "list": [_dead("c", "Behind", 0.5, 3)], "gone": ["b"]})
	_people()
	_check(not m.enemies.has("b"), "removed by the GM: gone")
	_check(m._body_near(false) == "", "not through a wall")
	m.token.position = Vector3(-5, 0, 2)
	await _wait(30)
	# Very many.
	var before := await _frame_ms()
	var list: Array = []
	var draws := Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	for i in 1000:
		list.append(_dead("n%d" % i, "Dead %d" % i, -8.0 + (i % 40) * 0.18, -6.0 + int(i / 40.0) * 0.4))
	var t := Time.get_ticks_usec()
	_msg({"type": "bodies", "scene": "hall", "list": list, "gone": []})
	_people()
	print("         1000 bodies at once: %.0f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	for i in 5:
		await _wait(20)
		t = Time.get_ticks_usec()
		_people()
	var again := (Time.get_ticks_usec() - t) / 1000.0
	_check(again < 10.0, "the second's news with 1000 bodies takes %.1f ms" % again)
	print("         a frame: %.1f ms before, %.1f ms with 1000 bodies; drawn pieces %d and %d" % [before, await _frame_ms(), draws, Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)])


func _frame_ms() -> float:
	Engine.max_fps = 0
	var t := Time.get_ticks_usec()
	for i in 20:
		await get_tree().process_frame
	return (Time.get_ticks_usec() - t) / 20000.0


func _gm() -> void:
	var dm = m.dm
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack"], "initiative": "party"})
	await _wait(10)
	await dm.view.load_data(SCENE)
	dm.loaded_scene = "hall"
	dm.shown_scene = "hall"
	dm._mark_saved()
	dm._set_edit_mode(false)
	sent.clear()
	dm.send = func(d): sent.append(d)
	_msg({"type": "bodies", "scene": "hall", "all": true, "first": true, "list": [_dead("a", "Skeleton", -5, 2), _dead("b", "Old Ann", -2, 2, {"body": 1})], "gone": []})
	_people({"down": "dead"})
	await _wait(20)
	_check(m.enemies.size() == 2, "the GM sees both bodies")
	for id in ["a", "b"]:
		var at: Vector2 = dm.camera.unproject_position(m.enemies[id]["node"].position + Vector3(0, 0.3, 0))
		for down in [true, false]:
			var e := InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_LEFT
			e.pressed = down
			e.position = at
			e.global_position = at
			Input.parse_input_event(e)
			Input.flush_buffered_events()
			await _wait(2)
		_check(dm.selection == [id], "a click picks the body")
		sent.clear()
		await _key(KEY_DELETE)
		var del := sent.filter(func(d): return d["type"] == "enemy-delete")
		_check(del.size() == 1 and del[0]["ids"] == [id], "... Delete removes it")
	dm._set_selection([], ["p2"])
	await _wait(3)
	_check(not dm.creature_buttons["delete"].disabled, "Delete is there for a connected player's dead character")
	sent.clear()
	await _key(KEY_DELETE)
	_check(sent.any(func(d): return d["type"] == "player-remove" and d["userId"] == "p2"), "... and removes it")
	dm._set_selection([], ["p1"])
	await _wait(3)
	_check(dm.creature_buttons["delete"].disabled, "... but not for a living one")
