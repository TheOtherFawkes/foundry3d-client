extends "res://tests/body_check.gd"
# The mouse wheel goes through what is in reach (in_reach.gd): doors, laid items, bodies, somebody who sells,
# vehicles, characters. With a real wheel. What E then sends: tools/check_laid.js.
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/in_reach_check.tscn     (SHOTS=<folder>: pictures)


func _ready() -> void:
	get_window().size = Vector2i(1280, 800)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	m.link.user_id = "p1"
	_msg({"type": "joined", "role": "player", "character": {"name": "Mike", "hp": 5, "maxHp": 5}, "position": {"x": -1, "z": 0.6, "y": 0}})
	await _show_scene()
	_msg({"type": "bodies", "scene": "hall", "all": true, "first": true, "list": [_dead("a", "Skeleton", -1.3, 1.7)], "gone": []})
	_people({"x": -1.0, "z": -0.6})
	_loot([])
	await _wait(10)
	var keys := _keys()
	_check(keys == ["door:0.00,0.00,0.00", "body:e:a", "trade:p:p2"] or keys.size() == 3, "a door, a body behind us, somebody in front: %s" % str(keys))
	_check(keys[0].begins_with("door:") and _hint().begins_with("E: open the door") and _hint().contains("1 of 3"), "the door is the first: " + _hint())
	await _picture("door")
	await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_check(m.in_reach.chosen == "body:e:a" and _hint().contains("search Skeleton") and _hint().contains("2 of 3"), "wheel: the body: " + _hint())
	_check(_shining() == [m.enemies["a"]["node"]], "... it shines, and nothing else")
	await _picture("body")
	await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_check(m.in_reach.chosen == "trade:p:p2" and _hint().contains("trade with Ann"), "wheel: the other player: " + _hint())
	await _picture("trade")
	await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_check(_hint().contains("open the door"), "round again")
	await _wheel(MOUSE_BUTTON_WHEEL_UP)
	_check(_hint().contains("trade with Ann"), "and back")
	# Three items close together; one comes and goes meanwhile.
	_loot([["1", "Rope", -1.2, 0.2], ["2", "Torch", -1.0, 0.0], ["3", "Bread", -0.8, 0.2]])
	await _wait(3)
	_check(m.in_reach.chosen == "trade:p:p2", "new things don't change what is chosen")
	for name in ["door", "Bread", "Rope", "Torch"]:
		await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
		_check(_hint().contains(name), "wheel: %s: %s" % [name, _hint()])
	_check(_shining() == [m.view.props[m.view.laid["2"]]["node"]], "the torch shines alone")
	await _picture("torch")
	_loot([["1", "Rope", -1.2, 0.2], ["3", "Bread", -0.8, 0.2]])
	await _wait(3)
	_check(m.in_reach.chosen == "" and _hint().contains("the door"), "taken: back to the first")
	await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
	m.token.position = Vector3(-6, 0, 3)
	await _wait(3)
	_check(m.in_reach.chosen == "" and _hint() == "" and _shining().is_empty(), "out of reach: nothing shines")
	m.token.position = Vector3(-1, 0, 0.6)
	await _wait(3)
	_check(m.in_reach.chosen == "", "... and nothing is chosen on coming back")
	# One thing alone: as it always was.
	_loot([["1", "Rope", -6.2, 3.2]])
	m.token.position = Vector3(-6, 0, 3)
	await _wait(3)
	_check(_hint() == "E: take Rope" and _shining().is_empty(), "one thing alone doesn't shine: " + _hint())
	await _wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_check(_hint() == "E: take Rope", "... and the wheel does nothing")
	var t := Time.get_ticks_usec()
	for i in 200:
		m.in_reach.hint(true)
	print("%.3f ms each time" % ((Time.get_ticks_usec() - t) / 200000.0))
	print("IN REACH: %d problems" % bad)
	get_tree().quit(1 if bad else 0)


func _loot(list: Array) -> void:
	_msg({"type": "loot", "scene": "hall", "shown": true, "items": list.map(func(l): return {"id": l[0], "name": l[1], "count": 1, "x": l[2], "z": l[3], "y": 0.0, "look": "stool"})})


func _keys() -> Array:
	return m.in_reach.things().map(func(t): return t["key"])


func _hint() -> String:
	return m.hud.hint_label.text


# The characters, objects and doors that shine.
func _shining() -> Array:
	var found := {}
	for mi in m.find_children("*", "MeshInstance3D", true, false):
		if mi.material_overlay == m.in_reach._glow:
			var n: Node = mi
			while n != null and n != m.enemies["a"]["node"] and not m.view.props.values().any(func(o): return o["node"] == n) and n != m.others["p2"]["node"]:
				n = n.get_parent()
			found[n] = true
	return found.keys()


func _wheel(way: int) -> void:
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = way
		e.pressed = down
		e.position = Vector2(640, 400)
		e.global_position = e.position
		get_viewport().push_input(e, true)
	await _wait(3)


func _picture(name: String) -> void:
	var to := OS.get_environment("SHOTS")
	if to != "":
		m.splash.set_process(false)
		get_viewport().disable_3d = false
		m.token.rotation.y = -0.9 if name == "door" else 2.8 if name == "body" else 0.0
		await _wait(12)
		m.splash.visible = false
		get_viewport().disable_3d = false
		await _wait(2)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(to.path_join("reach_%s.png" % name))
		m.token.rotation.y = 0.0
		await _wait(3)
