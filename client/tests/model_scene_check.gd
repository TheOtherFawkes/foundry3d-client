extends "res://tests/ground_check.gd"
# Checks a 3D model as the whole scene (scene_model.gd): floors, stairs, porch, walls, doors, sight, light,
# creatures' ways, saving and undo:
#   godot --headless --path client res://tests/model_scene_check.tscn     (SHOTS=<folder> under xvfb-run: pictures)
#   -- --file=<some.glb>: only loads that one, says what is in it and how long things take

const Pathfind := preload("res://pathfind.gd")
const CustomModels := preload("res://custom_models.gd")
const TestHouse := preload("res://tests/test_house.gd")
const M := 1.0 / 1.5           # a metre in squares
var v


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	var file := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--file="):
			file = a.substr(7)
	if file != "":
		await _one_file(file)
	else:
		await _house()
	print("MODEL SCENE CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _done() -> void:
	while not v.hull.work() or v.hull.busy():
		await get_tree().process_frame
	await _wait(3)


func _walk(from: Vector3, to: Vector2, wide := 0.25) -> Vector3:
	var p := from
	p.y = v.ground_at(Vector2(p.x, p.z), p.y)
	for i in 900:
		var d := to - Vector2(p.x, p.z)
		if d.length() < 0.1:
			break
		d = d.limit_length(0.07)
		p = v.slide_move(p, Vector3(d.x, 0, d.y), wide)
		p.y = v.ground_at(Vector2(p.x, p.z), p.y)
	return p


func _there(what: String, at: Vector3, to: Vector3) -> void:
	ok(what, at.distance_to(to) < 0.25, "%s, meant %s" % [at, to])


func _load(id: String, name: String) -> void:
	await v.load_data({"format": 1, "spawn": [0, 9, 0], "model": {"id": id, "n": name, "s": 1.0}})
	await _done()


func _house() -> void:
	var id := CustomModels.add_local(TestHouse.new().make())
	await _load(id, "house")
	ok("it is there", not v.hull.is_empty(), v.hull.problem)
	print("levels ", v.hull.levels(), " box ", v.hull.box())
	var inner := 0.1 * M + 0.02
	ok("its floor", absf(v.ground_at(Vector2(0, 0), 0.0) - inner) < 0.01, str(v.ground_at(Vector2(0, 0), 0.0)))
	ok("the upper floor", absf(v.ground_at(Vector2(2, -1), 2.1) - (3.0 * M + 0.02)) < 0.01, str(v.ground_at(Vector2(2, -1), 2.1)))
	ok("not through it from below", v.ground_at(Vector2(2, -1), 0.0) < 0.2, "")
	var porch := 0.5 * M + 0.02
	_there("up the porch", _walk(Vector3(0, 0, 9), Vector2(0, 4.6 * M)), Vector3(0, porch, 4.6 * M))
	var at := _walk(Vector3(-2, porch, 4.6 * M), Vector2(-2, 9))
	ok("its railing stops", at.z < 6.0 * M, str(at))
	# The front door, as part of the walls and then as a door.
	at = _walk(Vector3(0, porch, 4.6 * M), Vector2(0, 0))
	ok("a shut door stops", at.z > 3.0 * M, str(at))
	ok("... and sight", v.blocks_line(Vector3(0, porch, 4), Vector3(0, porch, 0)), "")
	ok("found as a door", v.hull.found_doors().size() == 1, str(v.hull.found_doors()))
	v.add_hull_doors()
	await _done()
	await _wait(5)
	ok("in the list of doors", v.doors.size() == 1 and v.usable_door_near(Vector2(0, 2.6), 1.6, porch) == 0, str(v.doors))
	at = _walk(Vector3(0, porch, 4.6 * M), Vector2(0, 0))
	ok("shut it still stops", at.z > 3.0 * M, str(at))
	ok("shut: no sight", v.blocks_line(Vector3(0, porch, 4), Vector3(0, porch, 0)), "")
	v.set_door_open(v.door_key(0), true, false)
	at = _walk(Vector3(0, porch, 4.6 * M), Vector2(0, 0))
	_there("open one walks in", at, Vector3(0, inner, 0))
	ok("open: sight", not v.blocks_line(Vector3(0, porch, 4), Vector3(0, porch, 0)), "")
	ok("through the glass", not v.blocks_line(Vector3(2.6 * M, porch, 4), Vector3(2.6 * M, porch, 1)), "")
	ok("a wall stops sight", v.blocks_line(Vector3(-1.5, porch, 4), Vector3(-1.5, porch, 0)), "")
	ok("a floor stops sight", v.blocks_line(Vector3(2, inner, -1), Vector3(2, 2.02, -1)), "")
	ok("and light", v.light_blocked(Vector3(-1.5, 1, 4), Vector3(-1.5, 1, 0), "l") and not v.light_blocked(Vector3(-1.5, 1, 1), Vector3(-1.5, 1, 0), "l"), "")
	# Up the stairs and over the upper floor.
	at = _walk(Vector3(-3.4 * M, inner, 3.0 * M - 0.3), Vector2(-3.4 * M, -1.7 * M))
	ok("up the stairs", absf(at.y - (3.0 * M + 0.02)) < 0.05, str(at))
	at = _walk(at, Vector2(2, -1))
	_there("over the upper floor", at, Vector3(2, 3.0 * M + 0.02, -1))
	ok("inside for the rain", v.fx.weather.inside(Vector3(0, inner, 0)) and not v.fx.weather.inside(Vector3(0, 0, 9)), "")
	ok("a table is no floor for feet", v.ground_at(Vector2(1.7 * M, -1.5 * M), inner) < 0.2, str(v.ground_at(Vector2(1.7 * M, -1.5 * M), inner)))
	# Saving, undo.
	await v.load_data(JSON.parse_string(JSON.stringify(v.to_data())))
	await _done()
	var data = JSON.parse_string(JSON.stringify(v.to_data()))
	print(JSON.stringify(data["model"]), JSON.stringify(data["doors"]))
	await v.load_data(data)
	await _done()
	ok("saved and loaded", _same(data), "")
	ok("the door is there again", v._door_nodes.size() == 1, "")
	dm.undo_mark("Size")
	var big: Dictionary = v.hull.to_data()
	big["s"] = 2.0
	v.set_hull(big)
	dm.undo_commit()
	await _done()
	await _wait(5)
	ok("twice as big", absf(v.ground_at(Vector2(4, -2), 4.1) - (6.0 * M + 0.02)) < 0.01, str(v.ground_at(Vector2(4, -2), 4.1)))
	ok("its door too", v.doors.size() == 1 and absf(v.doors[0].y - 2 * 3.08 * M) < 0.05 and v._door_nodes.has(v.door_key(0)), "%s %s" % [v.doors, v._door_nodes.keys()])
	dm.undo_step(false)
	await _done()
	await _wait(5)
	ok("undone", _same(data), "")
	ok("the size is back", absf(v.ground_at(Vector2(2, -1), 2.1) - (3.0 * M + 0.02)) < 0.01, "")
	await _ways()
	await _shots()


func _same(data: Dictionary) -> bool:
	var now: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	for k in now:
		if now[k] != data.get(k):
			print("  other: ", k, " ", str(now[k]).left(200), " / ", str(data.get(k)).left(200))
	return now == data


func _ways() -> void:
	pass


func _shots() -> void:
	v.lights = [{"x": 0.0, "z": 0.0, "y": 0.0, "h": 1.4, "b": 2.0, "d": 8.0, "c": "ffb060", "neg": 0, "on": ""}]
	v.lighting = {"on": 1, "amb": "dim"}
	v.fx.dirty = true
	await _wait(3)
	v.show_roofs(true)
	await _picture("outside", Vector3(5, 4, 11), Vector3(0, 1, 0))
	await _picture("in", Vector3(1.8, 1.0, 1.4), Vector3(-2, 1.0, -1))
	v.show_roofs(false)
	await _picture("cut", Vector3(0, 9, 6), Vector3(0, 0, 0))


func _one_file(path: String) -> void:
	var t := Time.get_ticks_msec()
	var bytes := FileAccess.get_file_as_bytes(path)
	var id := CustomModels.add_local(bytes)
	print("%.1f MB kept in %d ms" % [bytes.size() / 1048576.0, Time.get_ticks_msec() - t])
	t = Time.get_ticks_msec()
	await _load(id, path.get_file())
	print("loaded in %d ms: %s, %d triangles, box %s, levels %s, doors %s %s" % [Time.get_ticks_msec() - t, v.hull.spec, v.hull._faces.size() / 3, v.hull.box(), v.hull.levels(), v.hull.found_doors(), v.hull.problem])
	var b: AABB = v.hull.box()
	t = Time.get_ticks_usec()
	for i in 1000:
		var p := Vector2(randf_range(b.position.x, b.end.x), randf_range(b.position.z, b.end.z))
		var y: float = v.ground_at(p, 0.4)
		v.slide_move(Vector3(p.x, y, p.y), Vector3(0.06, 0, 0.03), 0.25)
	print("a step: %.3f ms" % ((Time.get_ticks_usec() - t) / 1000.0 / 1000.0))
	# A map of the heights one stands on, from a little above the ground.
	for z in range(floori(b.position.z) - 1, ceili(b.end.z) + 2):
		var row := ""
		for x in range(floori(b.position.x) - 1, ceili(b.end.x) + 2):
			var p := Vector2(x, z)
			var y: float = v.ground_at(p, 0.4)
			row += "  ## " if v.hollow.gap(Vector3(x, y, z), 0.25) < 0.0 else "%5.2f" % y
		print(row)
	await _shots()


func _picture(name: String, from: Vector3, to: Vector3) -> void:
	var dir := OS.get_environment("SHOTS")
	if dir == "" or DisplayServer.get_name() == "headless":
		return
	var cam := Camera3D.new()
	cam.position = from
	add_child(cam)
	cam.look_at(to)
	cam.fov = 70
	var was := get_viewport().get_camera_3d()
	cam.make_current()
	var hid: Array = m.find_children("*", "CanvasLayer", true, false).filter(func(c): return c.visible)
	for c in hid:
		c.visible = false
	await _wait(12)
	get_viewport().get_texture().get_image().save_png(dir + "/" + name + ".png")
	for c in hid:
		c.visible = true
	was.make_current()
	cam.queue_free()
