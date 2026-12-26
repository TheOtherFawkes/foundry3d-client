extends "res://tests/place_check.gd"
# The view of a scene that is opened: over what is built, wherever the camera was before.
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/view_check.tscn


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1600, 900)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	await _views()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _open(name: String, data: Dictionary) -> void:
	m._open_scene(name)
	_msg({"type": "scene", "name": name, "scene": data})
	for i in 600:
		await _wait(1)
		if dm.loaded_scene == name and m.load_state == "":
			break
	await _wait(5)


func _sees(p: Vector3) -> bool:
	return not dm.camera.is_position_behind(p) and Rect2(Vector2.ZERO, Vector2(1600, 900)).has_point(dm.camera.unproject_position(p))


func _lost() -> void:
	dm.focus = Vector3(3, 0, -3870)
	dm.zoom = 400.0
	dm.cam_pitch = 0.3
	dm.cam_yaw = 2.0
	dm.builder.level_spin.value = 12.0
	dm._update_camera()
	await _wait(3)


func _views() -> void:
	var room := func(x: float, z: float, y := 0.0): return {"p": [[x, z], [x + 8, z], [x + 8, z + 6], [x, z + 6]], "h": 2.5, "y": y}
	await _lost()
	await _open("house", {"format": 1, "rooms": [room.call(0.0, 0.0)]})
	_is("a house: in view (%s, zoom %.0f)" % [dm.focus, dm.zoom], _sees(Vector3(4, 0, 3)) and dm.zoom < 40.0 and dm.view.edit_level == 0.0)
	await _lost()
	await _open("far", {"format": 1, "rooms": [room.call(60.0, 40.0, 5.0), room.call(120.0, 80.0, 5.0)]})
	_is("a house far from the middle, high up (%s, zoom %.0f)" % [dm.focus, dm.zoom], _sees(Vector3(60, 5, 40)) and _sees(Vector3(128, 5, 86)))
	await _lost()
	var props: Array = []
	for i in 50:
		props.append(["crate", i % 10, i / 10, 0, 1.0])
	props.append(["crate", 3000, -3000, 0, 1.0])
	await _open("stray", {"format": 1, "props": props})
	_is("one thing got lost far away: the view is where the others are (%s, zoom %.0f)" % [dm.focus, dm.zoom], _sees(Vector3(5, 0, 2)) and dm.zoom < 40.0)
	await _lost()
	await _open("camp", {"format": 1, "props": [["crate", -8, -3872, 0, 1.0], ["crate", -4, -3868, 0, 1.0]], "travel": {"on": 1}})
	_is("a camp far along the road (%s)" % dm.focus, _sees(Vector3(-6, 0, -3870)) and dm.zoom < 40.0)
	dm._new_scene()
	await _wait(5)
	_is("a new scene: the middle of the map (%s)" % dm.focus, _sees(Vector3.ZERO) and dm.zoom < 40.0)
	await _lost()
	await _open("road", {"format": 1, "travel": {"on": 1}})
	_is("an empty road: its start (%s)" % dm.focus, _sees(Vector3.ZERO))
	_msg({"type": "travel", "scene": "road", "on": true, "s": 900.0, "v": 1.0})
	await _wait(3)
	_is("... then the party on it (%s)" % dm.focus, absf(dm.focus.z + 900.0) < 5.0)
	var was: Vector3 = dm.focus
	dm.focus.x += 6.0
	_msg({"type": "travel", "scene": "road", "on": true, "s": 900.0, "v": 1.0})
	await _wait(3)
	_is("... only once", absf(dm.focus.x - was.x - 6.0) < 0.01)
	await _open("house", {"format": 1, "rooms": [room.call(0.0, 0.0)]})
	_is("from the road into a house (%s)" % dm.focus, _sees(Vector3(4, 0, 3)))
	for keys in [[KEY_HOME, true], [KEY_F, false]]:
		await _lost()
		if keys[1]:
			await _key(KEY_SHIFT, true)
		await _key(keys[0], true)
		await _key(keys[0], false)
		if keys[1]:
			await _key(KEY_SHIFT, false)
		await get_tree().create_timer(0.5).timeout
		_is("%s brings it back (%s, zoom %.0f)" % ["Shift + Home" if keys[1] else "F", dm.focus, dm.zoom], _sees(Vector3(4, 0, 3)) and dm.zoom < 40.0)
	# Loaded anew: the view stays.
	dm.focus = Vector3(2, 0, 1)
	dm.reload_keep = {"name": "house", "undo": [], "redo": [], "state": dm._snapshot(), "level": 0.0, "focus": dm.focus}
	m._open_scene("house")
	_msg({"type": "scene", "name": "house", "scene": {"format": 1, "rooms": [room.call(0.0, 0.0)]}})
	for i in 600:
		await _wait(1)
		if m.load_state == "":
			break
	_is("Reload scene leaves it alone (%s)" % dm.focus, dm.focus.is_equal_approx(Vector3(2, 0, 1)))
