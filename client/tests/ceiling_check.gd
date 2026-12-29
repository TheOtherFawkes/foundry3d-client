extends "res://tests/place_check.gd"
# Ceilings: seen from inside, painted, and with objects placed on them, with Roofs on and off.
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/ceiling_check.tscn
# SHOTS=<folder> for pictures.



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
	for b in [0.0, 0.15]:
		await _room(b)
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _shot(name: String) -> void:
	if OS.get_environment("SHOTS") == "":
		return
	await _wait(8)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS").path_join(name + ".png"))


func _inside() -> void:
	dm.focus = Vector3(4, 1.2, 3)
	dm.zoom = 1.2
	dm.cam_yaw = 0.0
	dm.cam_pitch = 0.15
	dm._update_camera()
	await _wait(5)


func _above() -> void:
	dm.focus = Vector3(4, 0, 3)
	dm.zoom = 12.0
	dm.cam_yaw = 0.0
	dm.cam_pitch = 1.2
	dm._update_camera()
	await _wait(5)


func _at(p: Vector3) -> Vector2:
	return dm.camera.unproject_position(p)


func _look() -> String:
	return str(v.rooms[0]["r"].get("t", ""))


func _paint_with(id: String) -> void:
	dm._set_tool("paint")
	dm.paint_look.set_spec({"t": id, "s": 1.0, "r": 0, "c": "ffffff"})
	dm.scope_list.selected = 0
	await _wait(5)


func _room(rough: float) -> void:
	var what := "rough" if rough > 0.0 else "flat"
	dm.hide_above_button.button_pressed = rough == 0.0
	dm.builder._set_level()
	var pts := [[0, 0], [8, 0], [8, 6], [0, 6]]
	v.clear()
	v.load_data({"format": 1, "rooms": [{"p": pts, "roof": 1, "h": 2.5, "y": 0.0, "b": [rough, 1.0]}, {"p": [[20, 0], [24, 0], [24, 4], [20, 4]], "roof": 1, "h": 2.5, "y": 0.0}]})
	await _wait(60)
	var top := Vector3(5, 2.5, 1.5)
	for on in [true, false]:
		for id in v.props.keys():
			v.remove_prop(id)
		dm.roofs_button.button_pressed = on
		var with := "%s, Roofs %s: " % [what, "on" if on else "off"]
		await _above()
		_is(with + "from above the roof %s" % ("shows" if on else "is hidden"), v.sees_roof(2.5) == on)
		await _paint_with("planks" if on else "moss")
		var was := _look()
		await _click(_at(top))
		await _wait(5)
		_is(with + "a click from above paints %s" % ("the roof" if on else "the floor, not the hidden roof"), _look() == ("planks" if on else was))
		await _shot(what + "_above_" + str(on))
		await _inside()
		_is(with + "from inside the ceiling shows", v.sees_roof(2.5) and v.find_children("*", "MeshInstance3D", true, false).any(func(n): return n.has_meta("roof") and n.is_visible_in_tree()))
		await _paint_with("bricks" if on else "tiles")
		var spot := _at(Vector3(4, 2.5, 0.8))
		await _move(spot)
		await _wait(3)
		_is(with + "the marker is on the ceiling", not dm.marker.area(spot).get("floors", []).is_empty() and absf(float(dm.marker.area(spot)["floors"][0]["y"]) - 2.5) < 0.01)
		await _shot(what + "_inside_" + str(on))
		await _click(spot)
		await _wait(5)
		_is(with + "a click from inside paints the ceiling (%s)" % _look(), _look() == ("bricks" if on else "tiles"))
		_is(with + "the other house keeps its own", v.rooms[1]["r"].is_empty())
		await _button(2, true, spot)
		await _button(2, false, spot)
		_is(with + "right click copies it", str(dm.paint_look.spec()["t"]) == _look())
		await _click(_at(Vector3(4, 1.0, 0)))
		await _wait(5)
		_is(with + "the wall is still painted as a wall", _look() == ("bricks" if on else "tiles"))
		# Objects.
		for kind in ["table", "stalactite_gen"]:
			dm._on_prop_picked(kind)
			await _wait(5)
			await _inside()
			for id in v.props.keys():
				v.remove_prop(id)
			var n: int = v.props.size()
			await _click(spot)
			_is(with + "%s: placed on the ceiling from inside" % kind, v.props.size() == n + 1)
			if v.props.size() > n:
				_ceil(with + kind, v.props.values()[-1], rough)
			await _shot("%s_%s_%s" % [what, kind, on])
		await _above()
		dm._on_prop_picked("stalactite_gen")
		await _wait(5)
		var c: int = v.props.size()
		await _click(_at(top if on else Vector3(5, 0, 1.5)))
		_is(with + "stalactite: hung up from above", v.props.size() == c + 1)
		if v.props.size() > c:
			var o: Dictionary = v.props.values()[-1]
			_ceil(with + "stalactite from above", o, rough)
			_is(with + "... where it was pointed at (%.2f, %.2f)" % [o["x"], o["z"]], Vector2(o["x"] - 5.0, o["z"] - 1.5).length() < 0.4)
		dm._on_prop_picked("table")
		await _click(_at(Vector3(6.5, 2.5 if on else 0.0, 4.5)))
		var t: Dictionary = v.props.values()[-1]
		_is(with + "a table from above stands %s" % ("on the roof" if on else "on the floor"), absf((t["node"] as Node3D).global_position.y - (2.5 if on else 0.0)) < 0.35)
		dm.undo_step(false)
		await _wait(5)
	# Whole scene.
	dm.roofs_button.button_pressed = true
	await _above()
	await _paint_with("wood")
	dm.scope_list.selected = 3
	await _click(_at(Vector3(7, 2.5, 5)))
	await _wait(5)
	_is(what + ": whole scene paints every roof", _look() == "wood" and str(v.rooms[1]["r"].get("t", "")) == "wood")
	dm.undo_step(false)
	await _wait(10)
	_is(what + ": undo", _look() != "wood" and v.rooms[1]["r"].is_empty())
	# Looking up.
	dm.roofs_button.button_pressed = false
	await _inside()
	dm.orbit_at = dm._orbit_point(_at(Vector3(4, 2.5, 1.5)))
	var from: Vector2 = _at(Vector3(4, 2.5, 1.5))
	await _move(from)
	await _button(3, true, from)
	for i in 20:
		var e := InputEventMouseMotion.new()
		e.position = from + Vector2(0, -10.0 * i)
		e.relative = Vector2(0, -10)
		e.button_mask = MOUSE_BUTTON_MASK_MIDDLE
		Input.parse_input_event(e)
		await _wait(1)
	await _button(3, false, from + Vector2(0, -200))
	_is(what + ": middle drag on the ceiling looks up at it (pitch %.2f, camera %.2f high)" % [dm.cam_pitch, dm.camera.position.y], dm.cam_pitch < 0.0 and dm.camera.position.y > 0.1 and dm.camera.position.y < 2.5)
	await _shot(what + "_up")
	for i in 30:
		dm._zoom_at(Vector2(800, 450), 1.15)
	_is(what + ": zooming out goes on, also under the ground (camera %.2f)" % dm.camera.position.y, dm.camera.position.y < 0.0 and dm.cam_pitch < 0.0)


func _ceil(with: String, o: Dictionary, rough: float) -> void:
	var box := AABB()
	for mi: MeshInstance3D in (o["node"] as Node).find_children("*", "MeshInstance3D", true, false):
		var b := mi.global_transform * mi.get_aabb()
		box = b if not box.has_volume() else box.merge(b)
	_is("%s: right under the ceiling (%.2f to %.2f)" % [with, box.position.y, box.end.y], box.end.y > 2.35 - rough * 2.0 and box.end.y < 2.9 and box.position.y < 2.4 and box.position.y > 0.2)
