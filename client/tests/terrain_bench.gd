extends Node
# How long shaping the terrain takes, through the GM's real mouse path:
#   godot --headless --path client res://tests/terrain_bench.tscn -- --scene=small|large|huge
# Prints the milliseconds of frames while the button is held, on letting go, and of undo;
# then the same for painting the ground.

var m
var dm


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	var which := "small"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			which = a.trim_prefix("--scene=")
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.clean({"kind": "town", "rooms": 60 if which != "small" else 5, "size": 7.0, "vary": 0.5, "clutter": 0.6, "hills": 2.0,
			"roofs": true, "theme": "village", "style": "theme", "doors": 0.9, "floor": "planks", "wall": "plaster"})
	o["seed"] = 4
	if "--soft" in OS.get_cmdline_user_args():
		o["soft"] = 1.0  # paths with soft edges
	var data: Dictionary = Gen.generate(o)["scene"]
	if which == "huge":  # the same town in hills 512 squares across
		var t = load("res://terrain.gd").new()
		t.setup(Rect2(-255, -255, 511, 511), 1.0)
		t.fill_noise(5, 1.3, 13.0)
		t.run_out()
		data["terrain"] = t.to_data()
	var t0 := Time.get_ticks_msec()
	await dm.view.load_data(data)
	dm.loaded_scene = "hills"
	dm.shown_scene = "hills"
	dm._mark_saved()
	dm._undo_forget()
	await _wait(60)
	var v = dm.view
	print("SCENE %s: terrain %dx%d, %d rooms, %d grounds, %d objects, %d ramps; loaded in %d ms" % [which, v.terrain.w, v.terrain.h,
			v.rooms.size(), v.grounds.size(), v.props.size(), v.ramps.size(), Time.get_ticks_msec() - t0])
	dm.focus = Vector3(12, 0, 6)
	await _wait(30)
	print("idle frame: ", await _frames(60))
	for tool in ["terrain", "floor"]:
		print(tool.to_upper())
		dm._set_tool(tool)
		dm.brush_spin.value = 1.5
		await _stroke()
	await _parts()
	await _same_as_new()
	await _player()
	get_tree().quit()


func _stroke() -> void:
	var v = dm.view
	_motion(Vector2(640, 360))
	await _wait(3)
	_button(true)
	await _wait(1)
	var held: Array = []
	for i in 120:
		_motion(Vector2(500 + i * 2.5, 360 + 60.0 * sin(i * 0.1)))
		held.append(await _frame())
	print("held:       ", _sum(held))
	_button(false)
	print("let go:     ", await _frames(5))
	print("2 s after:  ", await _frames(120))
	var before: String = JSON.stringify(v.to_data()).md5_text()
	var u := Time.get_ticks_usec()
	await dm.undo_step(false)
	print("undo: %.0f ms" % ((Time.get_ticks_usec() - u) / 1000.0), "  after: ", await _frames(60))
	u = Time.get_ticks_usec()
	await dm.undo_step(true)
	print("redo: %.0f ms" % ((Time.get_ticks_usec() - u) / 1000.0), "  same ground: ", JSON.stringify(v.to_data()).md5_text() == before)


# Strokes with several brushes (one of them raises hills past the houses' floors), then
# everything built anew: both must be the same.
func _same_as_new() -> void:
	var v = dm.view
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	for i in 150:
		var at := Vector2(rng.randf_range(-60, 60), rng.randf_range(-60, 60))
		v.terrain.brush(at, rng.randf_range(0.5, 12.0), rng.randf_range(-0.6, 0.6))
		var t := Time.get_ticks_usec()
		v.rebuild_terrain()
		worst = maxf(worst, (Time.get_ticks_usec() - t) / 1000.0)
	print("150 random strokes: worst %.1f ms" % worst)
	worst = 0.0
	for i in 60:
		var at := Vector2(rng.randf_range(-60, 60), rng.randf_range(-60, 60))
		var area := [v.Regions.piece(v.Rooms.circle(at, at + Vector2(rng.randf_range(0.5, 6.0), 0)))]
		var t := Time.get_ticks_usec()
		if i % 5 == 4:
			v.erase_ground(area, 0.0)
		else:
			v.lay_ground(area, {"t": ["dirt", "stone", "grass"][i % 3], "s": 1.0, "r": 0, "c": "ffffff"}, 0.0, i % 2 == 0)
		worst = maxf(worst, (Time.get_ticks_usec() - t) / 1000.0)
	print("60 random patches of ground: worst %.1f ms" % worst)
	await _wait(5)
	var a := _drawn()
	v.rebuild_rooms()
	await _wait(5)
	var b := _drawn()
	var off := 0
	for k in b:
		if not a.has(k) or a[k] != b[k]:
			off += 1
			if off < 6:
				print("  differs: ", k, " ", a.get(k), " / ", b[k])
	print("same as built anew: ", off == 0 and a.size() == b.size(), " (%d things)" % b.size())


# What an edit costs to send, and to show at a player.
func _player() -> void:
	var v = dm.view
	var old: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(old)
	for i in 10:
		v.terrain.brush(Vector2(12 + i, 6), 2.0, 0.05)
	var now: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(old)
	var t := Time.get_ticks_usec()
	var patch: Dictionary = dm._scene_diff(old, now)
	print("patch of a stroke: %s, %.1f KB (whole terrain %.1f KB), made in %.1f ms" % [patch.keys(), JSON.stringify(patch).length() / 1024.0,
			JSON.stringify(now["terrain"]).length() / 1024.0, (Time.get_ticks_usec() - t) / 1000.0])
	var file := FileAccess.open("user://patch.json", FileAccess.WRITE)
	file.store_string(JSON.stringify({"old": old, "now": now, "patch": patch}))
	print("patch fits: ", v.Terrain.patched(old["terrain"], patch["terrain"]) == now["terrain"])
	t = Time.get_ticks_usec()
	v.apply_data(old, now)
	print("player shows it in %.1f ms, same ground: %s" % [(Time.get_ticks_usec() - t) / 1000.0, v.to_data()["terrain"] == now["terrain"]])


# The ground, chunk by chunk, and what stands on it: foundations, filled stairs, objects.
func _drawn() -> Dictionary:
	var v = dm.view
	var out := {}
	for at in v.sheet.chunks:
		var mesh: Mesh = v.sheet.chunks[at].mi.mesh
		for k in mesh.get_surface_count():
			var arr: Array = mesh.surface_get_arrays(k)
			var area := 0.0
			var sum := Vector3.ZERO
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			for i in range(0, idx.size(), 3):
				var p: Array = [0, 1, 2].map(func(q): return arr[Mesh.ARRAY_VERTEX][idx[i + q]])
				var size: float = (p[1] - p[0]).cross(p[2] - p[0]).length()
				area += size
				for q in 3:
					sum += (p[q] + arr[Mesh.ARRAY_NORMAL][idx[i + q]] * 7.0) * size
			out["ground %s %s" % [at, mesh.surface_get_material(k).get_rid()]] = [snappedf(area, 0.02), sum.snappedf(0.5)]
	for i in v._foundations:
		out["foundation %d" % i] = v._foundations[i].mesh.get_aabb()
	for i in v._filled_ramps:
		out["stairs %d" % i] = v._filled_ramps[i].mesh.get_aabb()
	for i in v.props:
		out["object %d" % i] = (v.props[i]["node"] as Node3D).position
	return out


func _parts() -> void:
	var v = dm.view
	var show := func(what: String, f: Callable) -> void:
		var t := Time.get_ticks_usec()
		f.call()
		print("  %-26s %.1f ms" % [what, (Time.get_ticks_usec() - t) / 1000.0])
	show.call("brush", func(): v.terrain.brush(Vector2(12, 6), 2.0, 0.01))
	show.call("terrain, all", func(): v.rebuild_terrain())
	show.call("objects to the ground", func(): v._settle_props())
	show.call("whole scene", func(): v.rebuild_rooms())
	show.call("snapshot", func(): dm._snapshot())
	show.call("snapshot as text", func(): JSON.stringify(dm._snapshot()))
	show.call("unsaved check", func(): dm._check_unsaved())
	show.call("mouse on the ground", func(): dm._terrain_point(Vector2(640, 360)))


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _frame() -> float:
	var t := Time.get_ticks_usec()
	await get_tree().process_frame
	return (Time.get_ticks_usec() - t) / 1000.0


func _frames(n: int) -> String:
	var list: Array = []
	for i in n:
		list.append(await _frame())
	return _sum(list)


func _sum(list: Array) -> String:
	var total := 0.0
	for x in list:
		total += x
	list.sort()
	return "average %.1f ms, middle %.1f, worst %.1f (%d frames, %.1f s)" % [total / list.size(), list[list.size() / 2], list[-1], list.size(), total / 1000.0]


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _motion(p: Vector2) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_MOUSE):
		Input.warp_mouse(p)
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	Input.parse_input_event(e)


func _button(down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = Vector2(640, 360)
	e.global_position = e.position
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	Input.parse_input_event(e)
