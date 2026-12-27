extends "res://tests/ground_check.gd"
# Checks a 3D model as the whole scene (scene_model.gd): floors, stairs, porch, walls, doors, sight, light,
# creatures' ways, saving and undo:
#   godot --headless --path client res://tests/model_scene_check.tscn     (SHOTS=<folder> under xvfb-run: pictures)
#   -- --file=<some.glb> [--picture=<for an .obj>] [--size=<%>] [--walk=x,z,x,z...]: only loads that one, says what is in it and how long things take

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


# One picture for walls and windows: only what is see-through in it is glass.
func _one_picture() -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	img.fill_rect(Rect2i(32, 0, 32, 64), Color(1, 1, 1, 0.3))
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.UP, Vector3.RIGHT, Vector3.BACK, Vector3.UP, Vector3.RIGHT])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(0.45, 0), Vector2(0, 1), Vector2(0.55, 0), Vector2(1, 0), Vector2(1, 1)])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	var got: ArrayMesh = v.hull._split_glass(mesh, {mat.albedo_texture: img}, {})
	ok("walls and glass on one picture are told apart", got.get_surface_count() == 2 and not v.hull._see_through(got.surface_get_material(0)) \
			and v.hull._see_through(got.surface_get_material(1)) and got.surface_get_arrays(0)[Mesh.ARRAY_INDEX] == PackedInt32Array([0, 1, 2]), "")


# The same house as .stl and .obj, as other programs save it; .stl has Z up.
func _formats() -> void:
	var root: Node = null
	var state := GLTFState.new()
	var doc := GLTFDocument.new()
	doc.append_from_buffer(TestHouse.new().make(), "", state)
	root = doc.generate_scene(state)
	var stl := "solid house\n"
	var obj := ""
	var n := 0
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var f: PackedVector3Array = mi.mesh.get_faces()
		for i in range(0, f.size(), 3):
			stl += "facet normal 0 0 0\nouter loop\n"
			for k in 3:
				var p := f[i + 2 - k]
				stl += "vertex %f %f %f\n" % [p.x, -p.z, p.y]
				obj += "v %f %f %f\n" % [p.x, p.y, p.z]
			n += 3
			stl += "endloop\nendfacet\n"
			obj += "f %d %d %d\n" % [n - 2, n - 1, n]
	root.free()
	for kind in [["stl", stl + "endsolid house\n"], ["obj", obj]]:
		var path: String = "user://house." + kind[0]
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(kind[1])
		f.close()
		dm.model_ui.read(path, dm.model_ui._use)
		await _read_done()
		var foot: Vector3 = v.hull.box().get_center()
		var at := _walk(Vector3(-1.27, 0, 9), Vector2(-1.27, 2.0))
		ok("a .%s file: upright, and one walks up its porch" % kind[0], absf(v.hull.box().size.y - 6.4 * M) < 0.1 and absf(at.y - (0.5 * M + 0.02)) < 0.05, "%s %s %s" % [v.hull.box(), foot, at])
	# Laid on its side and stood up again; a quarter turn.
	dm.model_ui._stand_up(1)
	await _read_done()
	ok("another axis up", absf(v.hull.box().size.y - 9.6 * M) < 0.1 and absf(v.hull.box().position.y - 0.02) < 0.01, str(v.hull.box()))
	dm.undo_step(false)
	await _read_done()
	ok("undone", absf(v.hull.box().size.y - 6.4 * M) < 0.1, str(v.hull.box()))
	var was: Vector3 = v.hull.box().size
	dm.model_ui._turn.value = 90.0
	await _read_done()
	var now: Vector3 = v.hull.box().size
	ok("turned by 90 degrees", absf(now.x - was.z) < 0.02 and absf(now.z - was.x) < 0.02, "%s %s" % [was, now])


# An .obj with named parts and no .mtl: its picture, its door, and two ladders up to a loft, one of them upright.
func _barn() -> void:
	var dir := "user://barn"
	DirAccess.make_dir_recursive_absolute(dir)
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	var text := PackedStringArray(["mtllib gone.mtl", "vt 0.1 0.1", "vt 0.9 0.1", "vt 0.9 0.9"])
	var n := [0]
	var quad := func(name: String, c: Array):
		text.append("g " + name)
		text.append("usemtl M")
		for p in c:
			text.append("v %f %f %f" % [p.x, p.y, p.z])
		for o in [[1, 2, 3], [1, 3, 4], [3, 2, 1], [4, 3, 1]]:  # both sides, as one saves it for games
			text.append("f %d/1 %d/2 %d/3" % [n[0] + o[0], n[0] + o[1], n[0] + o[2]])
		n[0] += 4
	quad.call("Wall one", [Vector3(-6, 0, -4), Vector3(6, 0, -4), Vector3(6, 5, -4), Vector3(-6, 5, -4)])
	quad.call("Barn door", [Vector3(-1, 0, 4), Vector3(1, 0, 4), Vector3(1, 2.5, 4), Vector3(-1, 2.5, 4)])
	quad.call("Loft", [Vector3(-6, 3, -4), Vector3(0, 3, -4), Vector3(0, 3, 4), Vector3(-6, 3, 4)])
	quad.call("Loft", [Vector3(-6, 2.7, -4), Vector3(0, 2.7, -4), Vector3(0, 2.7, 4), Vector3(-6, 2.7, 4)])
	quad.call("Loft", [Vector3(0, 2.7, -4), Vector3(0, 3, -4), Vector3(0, 3, 4), Vector3(0, 2.7, 4)])
	quad.call("Ladders", [Vector3(1.2, 0, 1), Vector3(1.2, 0, 2.2), Vector3(0, 3.2, 2.2), Vector3(0, 3.2, 1)])
	quad.call("Ladders", [Vector3(0.05, 0, -2.6), Vector3(0.05, 0, -2), Vector3(0.05, 4, -2), Vector3(0.05, 4, -2.6)])
	var f := FileAccess.open(dir + "/barn.obj", FileAccess.WRITE)
	f.store_string("\n".join(text))
	f.close()
	ok("an .obj without its picture is noticed", CustomModels.keep(dir + "/barn.obj")["bare"])
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	img.save_png(dir + "/atlas.png")
	v.set_hull({})
	dm.model_ui.read(dir + "/barn.obj", dm.model_ui._use)
	await _read_done()
	var red := 0
	for part in v.hull._file["parts"]:
		var m = part["node"].get_active_material(0)
		if m is BaseMaterial3D and m.albedo_texture != null:
			red += 1
	ok("the only picture beside it is its own", red >= 4, str(red))
	ok("its named parts give a door", v.hull.found_doors().size() == 1 and v.door_info.any(func(i): return i.has("m")), str(v.hull.found_doors()))
	ok("two ladders", v.hull._ladders.size() == 2, str(v.hull._ladders))
	for z in [1.6, -2.3]:
		var foot := Vector3(2.5 * M, 0, z * M)
		var up := _walk(foot, Vector2(-2.0 * M, z * M))
		ok("up the ladder to the loft", absf(up.y - 3.0 * M) < 0.05 and absf(up.x + 2.0 * M) < 0.1, str(up))
		var down := _walk(up, Vector2(2.5 * M, z * M))
		ok("... and down again", down.y < 0.05 and absf(down.x - 2.5 * M) < 0.1, str(down))
	ok("one walks past under the ladder's head", _walk(Vector3(-1.0, 0, 0.4), Vector2(-1.0, 2.0)).y < 0.05)
	var pf := Pathfind.new(v)
	await pf.ready(get_tree())
	var loft := Vector3(-2.0 * M, 3.0 * M + 0.02, 1.6 * M)
	var way: Dictionary = pf.find(Vector3(2.5 * M, 0, 1.6 * M), loft)
	var end := _along(Vector3(2.5 * M, 0, 1.6 * M), way["points"])
	ok("a creature climbs to the loft", way["reached"] and end.distance_to(loft) < 0.6, "%s %s" % [end, way])


func _read_done() -> void:
	while dm.model_ui._task >= 0:
		await _wait(1)
	await _done()
	await _wait(3)


func _house() -> void:
	_one_picture()
	if not OS.get_cmdline_user_args().has("--barn"):
		await _formats()
	await _barn()
	if OS.get_cmdline_user_args().has("--barn"):
		return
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
	var far := PackedFloat32Array()
	far.resize(256)
	far.fill(99.0)
	v.hull.first_walls(Vector3(-1.5, 1, 0.5), 8.0, 1.0, far)
	ok("areas and light in mist end at its walls", absf(far[64] - (3.0 * M - 0.5)) < 0.05 and far[0] < 5.0, "%s %s" % [far[64], far[0]])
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


func _along(from: Vector3, way: Array) -> Vector3:
	var p := from
	for q in way:
		p = _walk(p, Vector2(q.x, q.z), 0.15)
		if Vector2(p.x - q.x, p.z - q.z).length() > 0.3:
			print("  stuck at ", p, " before ", q, " gap ", v.hull.gap(p, 0.2))
			return p
	return p


func _ways() -> void:
	var pf := Pathfind.new(v)
	var t := Time.get_ticks_usec()
	var made: bool = await pf.ready(get_tree())
	var mw = pf._caves.model
	print("ways: %.0f ms, %d sheets of %d polygons, %d links" % [(Time.get_ticks_usec() - t) / 1000.0, mw.sheets.size(), mw._polys.size(), mw.links.size()])
	ok("a map", made, "")
	var outside := Vector3(0, 0, 12)
	var hall := Vector3(0, 0.09, -1)
	var loft := Vector3(2, 2.02, -1.5)
	v.set_door_open(v.door_key(0), true, false)
	for g in [["onto the porch", outside, Vector3(-1.5, 0.35, 3)], ["into the hall", outside, hall], ["up to the loft", outside, loft],
			["down and out again", loft, outside], ["round the house", outside, Vector3(1, 0, -6)],
			["up the slope", outside, Vector3(3.1, 0.69, -1.3)]]:
		var way: Dictionary = pf.find(g[1], g[2])
		var end := _along(g[1], way["points"])
		ok(g[0], way["reached"] and end.distance_to(g[2]) < 0.6, "reached %s, length %.1f, a body gets to %s %s" % [way["reached"], way["length"], end, way["points"]])
	v.door_info[0]["lock"] = true
	v.set_door_open(v.door_key(0), false, false)
	await pf.ready(get_tree())
	var way: Dictionary = pf.find(outside, hall)
	ok("a locked door is in the way", not way["reached"] and way["locked"] == v.door_key(0), str(way))
	v.door_info[0]["lock"] = false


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
	var picture := ""
	var size := 1.0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--picture="):
			picture = a.substr(10)
		elif a.begins_with("--size="):
			size = float(a.substr(7)) / 100.0
	var kept: Dictionary = CustomModels.keep(path, picture)
	print("kept in %d ms: %s" % [Time.get_ticks_msec() - t, kept])
	t = Time.get_ticks_msec()
	await v.load_data({"format": 1, "spawn": [0, 9, 0], "model": {"id": kept["id"], "n": path.get_file(), "s": size}})
	await _done()
	print("ladders ", v.hull._ladders)
	print("loaded in %d ms: %s, %d triangles, box %s, levels %s, doors %s %s" % [Time.get_ticks_msec() - t, v.hull.spec, v.hull._faces.size() / 3, v.hull.box(), v.hull.levels(), v.hull.found_doors(), v.hull.problem])
	var b: AABB = v.hull.box()
	t = Time.get_ticks_usec()
	for i in 1000:
		var p := Vector2(randf_range(b.position.x, b.end.x), randf_range(b.position.z, b.end.z))
		var y: float = v.ground_at(p, 0.4)
		v.slide_move(Vector3(p.x, y, p.y), Vector3(0.06, 0, 0.03), 0.25)
	print("a step: %.3f ms" % ((Time.get_ticks_usec() - t) / 1000.0 / 1000.0))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--walk="):  # x,z,x,z ...: a player's way
			var n := a.trim_prefix("--walk=").split_floats(",")
			var at := Vector3(n[0], v.ground_at(Vector2(n[0], n[1]), 0.0), n[1])
			for i in range(2, n.size() - 1, 2):
				at = _walk(at, Vector2(n[i], n[i + 1]))
				print("walked to ", at)
			var pf := Pathfind.new(v)
			await pf.ready(get_tree())
			var way: Dictionary = pf.find(Vector3(n[0], v.ground_at(Vector2(n[0], n[1]), 0.0), n[1]), at)
			print("a creature's way there: ", way)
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
