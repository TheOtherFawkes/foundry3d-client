extends "res://tests/terrain_bench.gd"
# Checks the ground: laying, replacing, erasing, houses on it, the terrain tools, saving,
# undo and what players get:
#   godot --headless --path client res://tests/ground_check.tscn

var bad := 0


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1920, 1080)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	dm.focus = Vector3.ZERO
	dm.cam_pitch = 1.55
	dm.zoom = 60.0
	dm._update_camera()
	await _check()
	print("GROUND CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func ok(what: String, good: bool, more = "") -> void:
	if not good:
		bad += 1
	print("ok     " if good else "WRONG  ", what, "" if good else "  " + str(more))


func _spec(t: String) -> Dictionary:
	return {"t": t, "s": 1.0, "r": 0, "c": "ffffff"}


# What shows at (x, z) of the ground storey.
func at(x: float, z: float) -> String:
	var s = dm.view.floor_spec_at(Vector2(x, z), 0.0)
	return "none" if s == null else str(s.get("t", "plain"))


# The texture that is really drawn there.
func drawn(x: float, z: float) -> String:
	x += 0.013  # (not on the edge of a triangle)
	z += 0.007
	var v = dm.view
	var c = v.sheet.chunks.get(Vector2i(((Vector2(x, z) - v.terrain._at_zero()) / (v.terrain.cell * 32)).floor()))
	if c == null:
		return "none"
	var out := "none"
	for k in c.parts:
		var p = c.parts[k]
		for i in range(0, p.index.size(), 3):
			var t: Array = [0, 1, 2].map(func(q): return Vector2(p.verts[p.index[i + q]].x, p.verts[p.index[i + q]].z))
			if Geometry2D.point_is_inside_triangle(Vector2(x, z), t[0], t[1], t[2]) and (k != "" or out == "none"):
				out = "base" if k == "" else k.trim_prefix("=").get_slice("|", 0)
	return out


func _drag(from: Vector2, to: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	_at(from)
	await _wait(2)
	_press(from, button, true)
	await _wait(2)
	for i in 10:
		_at(from.lerp(to, (i + 1) / 10.0), button)
		await _wait(1)
	_press(to, button, false)
	await _wait(3)


func _screen(p: Vector2) -> Vector2:
	return dm.camera.unproject_position(Vector3(p.x, dm.view.terrain.height_at(p.x, p.y) if absf(dm.view.edit_level) < 0.01 else dm.view.edit_level, p.y))


func _at(p: Vector2, button := 0) -> void:
	var e := InputEventMouseMotion.new()
	e.position = _screen(p)
	e.global_position = e.position
	e.button_mask = {0: 0, MOUSE_BUTTON_LEFT: MOUSE_BUTTON_MASK_LEFT, MOUSE_BUTTON_RIGHT: MOUSE_BUTTON_MASK_RIGHT}[button]
	Input.parse_input_event(e)


func _press(p: Vector2, button: int, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = down
	e.position = _screen(p)
	e.global_position = e.position
	e.button_mask = (MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT) if down else 0
	Input.parse_input_event(e)


func _tool(name: String) -> void:
	dm._set_tool(name)
	await _wait(2)


func _look(t: String) -> void:
	dm.looks["floor"] = _spec(t)


func _check() -> void:
	var v = dm.view
	var g = dm.ground_tools
	ok("an empty scene is grass", at(0, 0) == "grass" and drawn(0, 0) in ["base", "none"])
	ok("an empty scene saves no ground", not v.to_data().has("grounds") and not v.to_data().has("terrain") and not v.to_data().has("base"))
	# A box, then a free stroke, then tiles, all in one layer.
	await _tool("floor")
	dm.floor_mode_list.select(2)
	g.snap_check.button_pressed = true
	_look("dirt")
	await _drag(Vector2(-5, -5), Vector2(5, 5))
	ok("box of dirt", at(0, 0) == "dirt" and drawn(0, 0) == "dirt" and at(5.5, 0) == "grass", [at(0, 0), drawn(0, 0), v.grounds])
	dm.floor_mode_list.select(0)
	g.snap_check.button_pressed = false
	g.shape_list.select(0)
	dm.brush_spin.value = 1.5
	_look("stone")
	await _drag(Vector2(-7, 0), Vector2(7, 1))
	ok("a round path over it", at(0, 0.5) == "stone" and drawn(0, 0.5) == "stone" and at(7, 1) == "stone" and drawn(6.9, 1) == "stone" and at(0, 2) == "dirt", [at(0, .5), drawn(0, .5)])
	ok("one layer: nothing lies under it", not v.grounds.any(func(a): return v.grounds.any(func(b): return not is_same(a, b) and v.Regions.overlap([a], [b]))))
	g.snap_check.button_pressed = true
	g.shape_list.select(1)
	dm.brush_spin.value = 1
	_look("dirt")
	await _drag(Vector2(0, 0), Vector2(0, 1))
	ok("tiles over the path", at(0.4, 0.4) == "dirt" and at(-0.4, 1.4) == "dirt" and at(0.7, 0.5) == "stone", [at(0.4, 0.4), at(0.7, 0.5)])
	var full: String = JSON.stringify(v.to_data())
	g.does_list.select(1)
	await _drag(Vector2(0, 0), Vector2(0, 1))
	ok("Erase brings the world's ground", at(0, 0) == "grass" and drawn(0, 0) == "base", [at(0, 0), drawn(0, 0)])
	g.does_list.select(0)
	await _drag(Vector2(3, 0), Vector2(4, 0), MOUSE_BUTTON_RIGHT)
	ok("the right button erases too", at(3, 0) == "grass" and at(4, 0) == "grass")
	await dm.undo_step(false)
	await dm.undo_step(false)
	ok("undo", JSON.stringify(v.to_data()) == full)
	await dm.undo_step(true)
	ok("redo", at(0, 0) == "grass" and at(3, 0) == "stone")
	# Saved and loaded.
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	await _wait(3)
	data = v.to_data()
	await v.load_data(JSON.parse_string(JSON.stringify(data)))
	ok("saved and loaded", v.to_data() == data and at(0, 0) == "grass" and drawn(2, 1) == "stone", dm._scene_diff(data, v.to_data()))
	# A house on ground.
	await _tool("room")
	_look("planks")
	await _drag(Vector2(-4, -4), Vector2(-1, -1))
	await _wait(3)
	ok("a house on laid ground shows its own floor", at(-2.5, -2.5) == "planks" and drawn(-2.5, -2.5) == "none", [at(-2.5, -2.5), drawn(-2.5, -2.5), v.rooms.size()])
	await _tool("floor")
	_look("marble")
	await _drag(Vector2(-3, -3), Vector2(-3, -3))
	ok("ground can be laid on its floor", at(-3, -3) == "marble" and at(-2, -2) == "planks", [at(-3, -3)])
	dm.floor_mode_list.select(2)
	_look("sand")
	await _drag(Vector2(-6, -6), Vector2(0, 0))
	ok("a box around it leaves its floor alone", at(-3, -3) == "marble" and at(-2, -2) == "planks" and at(-5, -5) == "sand" and at(-0.5, -0.5) == "sand", [at(-3, -3), at(-5, -5)])
	dm.floor_mode_list.select(0)
	await _tool("select")
	dm.builder.sel = [{"t": "room", "i": 0}]
	dm.undo_mark("Move")
	dm.builder._take_snapshot()
	dm.builder._move_by(Vector2(10, 0), 0.0, Vector2.ZERO)
	dm.undo_commit()
	await _wait(3)
	ok("a moved house takes the paint on its floor along", at(7, -3) == "marble" and at(8, -2) == "planks" and at(-3, -3) == "dirt" and drawn(-2.5, -2.5) == "dirt", [at(7, -3), at(-3, -3), drawn(-2.5, -2.5), at(-2.5, -2.5), v.grounds.filter(func(a): return v.Rooms.inside([a], Vector2(-2.5, -2.5)))])
	dm.undo_mark("Delete")
	dm.builder.sel = [{"t": "room", "i": 0}]
	dm.builder.delete_selection()
	dm.undo_commit()
	await _wait(3)
	ok("without the house its ground is there again", at(7, -3) == "grass" and at(8, -2) == "grass" and v.rooms.is_empty(), [at(7, -3), at(8, -2)])
	# A house built where ground was painted by an older version (u 0).
	v.grounds.append({"outer": v.Rooms.rect(Vector2(10, 10), Vector2(16, 16)), "holes": [], "f": _spec("moss"), "y": 0.0, "u": false})
	v.ground_changed(Rect2(10, 10, 6, 6))
	await _tool("room")
	_look("planks")
	dm._undo_forget()
	await _drag(Vector2(8, 8), Vector2(12, 12))
	await _wait(3)
	ok("a new house covers what was painted there before", at(11, 11) == "planks" and at(14, 14) == "moss" and drawn(11, 11) == "none", [at(11, 11), at(14, 14), drawn(11, 11)])
	await dm.undo_step(false)
	await _wait(3)
	ok("undone", at(11, 11) == "moss" and v.rooms.is_empty(), at(11, 11))
	# Painting with Surfaces.
	await _tool("paint")
	dm.paint_look.set_spec(_spec("cobble"))
	dm.scope_list.select(0)
	g.snap_check.button_pressed = false
	g.shape_list.select(0)
	dm.brush_spin.value = 2
	await _drag(Vector2(-9, 9), Vector2(-6, 9))
	ok("Paint works on bare ground", at(-7, 9) == "cobble" and drawn(-7, 9) == "cobble")
	dm.scope_list.select(2)
	await _drag(Vector2(-9, -9), Vector2(-9, -9))
	ok("Paint, Whole room, on open land: the world's ground", at(-9, -9) == "cobble" and v.base["t"] == "cobble" and v.to_data().has("base"), at(-9, -9))
	await dm.undo_step(false)
	ok("undone", at(-9, -9) == "grass")
	# Terrain.
	await _tool("terrain")
	g.terrain_list.select(0)
	await _drag(Vector2(0, 0), Vector2(6, 0))
	var high: float = v.terrain.height_at(5, 0)
	ok("Raise", high > 0.001, high)
	await _drag(Vector2(0, 8), Vector2(6, 8), MOUSE_BUTTON_RIGHT)
	ok("Lower", v.terrain.height_at(5, 8) < -0.001)
	ok("ground lies on the hills", drawn(5, 0) != "none", [drawn(5, 0), v.sheet.chunks.keys(), v.terrain._at_zero(), v.terrain.first])
	var before: Vector2 = v.terrain.span_of({"rect": Rect2(-3, -3, 12, 14)})
	g._boxed[3] = true
	g.terrain_list.select(3)
	g.area_list.select(1)
	g.soft.value = 0
	await _drag(Vector2(-3, -3), Vector2(9, 11))
	var after: Vector2 = v.terrain.span_of({"rect": Rect2(-3, -3, 12, 14)})
	ok("Lower to level", absf(after.x - before.x) < 0.02 and absf(after.y - after.x) < 0.02, [before, after])
	await dm.undo_step(false)
	ok("undone", v.terrain.span_of({"rect": Rect2(-3, -3, 12, 14)}).is_equal_approx(before))
	g.terrain_list.select(4)
	await _drag(Vector2(-3, -3), Vector2(9, 11))
	after = v.terrain.span_of({"rect": Rect2(-3, -3, 12, 14)})
	ok("Raise to level", absf(after.y - before.y) < 0.02 and absf(after.y - after.x) < 0.02, [before, after])
	await dm.undo_step(false)
	g.terrain_list.select(2)
	await _drag(Vector2(-3, -3), Vector2(9, 11))
	after = v.terrain.span_of({"rect": Rect2(-3, -3, 12, 14)})
	ok("Equalize", after.y - after.x < (before.y - before.x) * 0.9, [before, after])
	await dm.undo_step(false)
	g.terrain_list.select(1)
	g.area_list.select(0)
	var from: float = v.terrain.height_at(5, 0)
	await _drag(Vector2(5, 0), Vector2(5, 8))
	ok("Level", absf(v.terrain.height_at(5, 7) - from) < 0.01 and absf(v.terrain.height_at(5, 4) - from) < 0.01, [from, v.terrain.height_at(5, 7)])
	# Far away: no edge anywhere.
	dm.focus = Vector3(3000, 0, -2000)
	dm._update_camera()
	g.terrain_list.select(0)
	g.area_list.select(0)
	await _drag(Vector2(3000, -2000), Vector2(3003, -2000))
	ok("terrain 3000 squares away", v.terrain.height_at(3001, -2000) > 0.0, v.terrain.height_at(3001, -2000))
	data = JSON.parse_string(JSON.stringify(v.to_data()))
	print("       saved scene: %d KB" % (JSON.stringify(data).length() / 1024))
	var f := FileAccess.open("user://scene.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()
	var old: Dictionary = data
	# What players get.
	await _tool("floor")
	_look("snow" if false else "tiles")
	await _drag(Vector2(3000, -2000), Vector2(3002, -2000))
	var now: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(old)
	v.apply_data(old, now)
	await _wait(3)
	ok("a player shows the change", at(3001, -2000) == "tiles" and drawn(3001, -2000) == "tiles" and JSON.stringify(JSON.parse_string(JSON.stringify(v.to_data()))) == JSON.stringify(now), [at(3001, -2000), drawn(3001, -2000), dm._scene_diff(now, JSON.parse_string(JSON.stringify(v.to_data())))])
	# Older scenes: floor squares, a sheet of terrain, painted patches.
	var hs := PackedFloat32Array()
	hs.resize(20 * 20)
	hs.fill(1.0)
	await v.load_data({"format": 1, "textures": [_spec("wood"), _spec("grass")], "floors": [[0, 0, 0], [1, 0, 0], [3, 3]], "walls": [],
			"grounds": [{"p": [[-8, -8], [8, -8], [8, 8], [-8, 8]], "f": 1, "y": 0, "u": 1}],
			"terrain": {"origin": [-10, -10], "cell": 1.0, "w": 20, "h": 20, "heights": Marshalls.raw_to_base64(hs.to_byte_array())}})
	await _wait(3)
	ok("older scene: squares, ground and hills", at(0.4, 0) == "wood" and at(1.4, 0.4) == "wood" and at(3, 3) == "plain" and at(5, 5) == "grass" and absf(v.terrain.height_at(0, 0) - 1.0) < 0.001
			and drawn(1, 0) == "wood", [at(0.4, 0), at(3, 3), at(5, 5), v.terrain.height_at(0, 0), drawn(1, 0)])
	ok("... its hills run out to flat land", v.terrain.height_at(9 + 30, 0) == 0.0 and v.terrain.height_at(12, 0) > 0.5, v.terrain.height_at(12, 0))
