extends "res://tests/ground_check.gd"
# Checks landscapes from the Generator and water: the same number gives the same land, nothing is
# below 0, paths are free and dry, saving, undo, what players get, and the Terrain tool's Water:
#   godot --headless --path client res://tests/land_check.tscn      (xvfb-run and SHOTS=<folder>: pictures)

const Gen := preload("res://dungeon_gen.gd")
const Water := preload("res://water.gd")
const Models := preload("res://models.gd")
var shots := OS.get_environment("SHOTS")


func _check() -> void:
	var v = dm.view
	var g = dm.generator
	for preset in ["Forest", "Lake and hills", "Dead marsh"]:
		for i in 6 if shots == "" else 0:
			var o: Dictionary = Gen.PRESETS[preset].duplicate(true)
			o["seed"] = i + 1
			var t := Time.get_ticks_msec()
			var r := Gen.generate(o)
			t = Time.get_ticks_msec() - t
			var s: Dictionary = r["scene"]
			var land = r["land"]
			ok("%s %d: %d trees, %d objects, %d sheets of water, %d kB, made in %d ms" % [preset, i + 1, r["rooms"], s["props"].size(), s.get("water", []).size(), JSON.stringify(s).length() / 1000, t],
					r["rooms"] > 50 and s["props"].size() > r["rooms"] and s.has("water"))
			if i == 0:
				ok("the same again", JSON.stringify(Gen.generate(o)["scene"]) == JSON.stringify(s))
			ok("no ground below 0", Array(land.ter.heights).min() >= 0.0)
			var wet := 0
			var steep := 0.0
			for line in land.trails:
				for k in line.size() - 1:
					if land.ter.height_at(line[k].x, line[k].y) < land.lift - 0.25:
						wet += 1
					steep = maxf(steep, absf(land.ter.height_at(line[k].x, line[k].y) - land.ter.height_at(line[k + 1].x, line[k + 1].y)))
			ok("its %d paths are dry or wade fords (steepest %.2f)" % [land.trails.size(), steep], wet <= 24 and not land.trails.is_empty(), wet)
			var at := Vector2(s["spawn"][0], s["spawn"][1])
			ok("spawn on dry land", land.to_shore(at) > 0.5 and absf(land.ter.height_at(at.x, at.y) - s["spawn"][2]) < 0.02, s["spawn"])
	_rivers()
	_bare()
	# Through the window, with undo.
	for preset in ["Forest", "Lake and hills", "Dead marsh"]:
		await v.load_data({"format": 1})
		var empty := JSON.stringify(v.to_data())
		g._apply(Gen.PRESETS[preset])
		g._seed.value = 3
		await _wait(3)
		var t := Time.get_ticks_msec()
		await g._generate()
		ok("%s through the window in %d ms: %s" % [preset, Time.get_ticks_msec() - t, g._status.text], v.water.list.size() > 0 and v.props.size() > 100)
		var made := JSON.stringify(v.to_data())
		if shots != "":
			await _pictures(preset)
		t = Time.get_ticks_msec()
		dm.undo_step(false)
		for i in 200:
			await _wait(5)
			if v.props.is_empty() and not v.scene_loading:
				break
		ok("undo", v.water.list.is_empty(), Time.get_ticks_msec() - t)
		var again: Dictionary = JSON.parse_string(made)
		await v.load_data(again)
		var a = JSON.parse_string(made)
		var b = JSON.parse_string(JSON.stringify(v.to_data()))
		var not_same: Array = a.keys().filter(func(k): return k != "lighting" and JSON.stringify(a[k]) != JSON.stringify(b.get(k)))
		ok("saved and loaded", not_same.is_empty(), not_same)
	await _water_tool()


func _pictures(preset: String) -> void:
	var v = dm.view
	dm.focus = Vector3.ZERO
	dm.cam_pitch = 0.9
	dm.zoom = 70.0
	dm._update_camera()
	await _shot(preset + " above")
	dm.zoom = 22.0
	var w: Dictionary = v.water.list[0]
	dm.focus = Vector3(v.spawn.x, v.spawn.y, v.spawn.z)
	dm.cam_pitch = 0.35
	dm._update_camera()
	await _shot(preset + " spawn")
	var mid := Vector2.ZERO
	for q in w["outer"]:
		mid += q / w["outer"].size()
	dm.focus = Vector3(mid.x, w["y"], mid.y)
	dm._update_camera()
	await _shot(preset + " water")
	# As a player sees it.
	var cam := Camera3D.new()
	v.add_child(cam)
	cam.fov = 75
	cam.far = 400
	for i in 2:
		var from: Vector3 = v.spawn + Vector3(0, 1.1, 0)
		cam.position = from
		var to := Vector3(0, from.y, 0) if i == 0 else Vector3(mid.x, w["y"], mid.y)
		if i == 1:
			from = to + (Vector3(1, 0, 1)).normalized() * (Vector2(mid).distance_to(w["outer"][0]) + 3.0)
			from.y = v.terrain.height_at(from.x, from.z) + 1.1
			cam.position = from
		from.y = maxf(from.y, to.y + 1.0)
		cam.position = from
		cam.look_at(to)
		cam.make_current()
		await _shot("%s eye %d" % [preset, i])
	cam.queue_free()
	dm.camera.make_current()


func _shot(called: String) -> void:
	await _wait(25)
	get_viewport().get_texture().get_image().save_png(shots.path_join(called.replace(" ", "_") + ".png"))
	print("       draw calls ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), " triangles ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))


func _water_tool() -> void:
	var v = dm.view
	var g = dm.ground_tools
	await v.load_data({"format": 1})
	dm.focus = Vector3.ZERO
	dm.cam_pitch = 1.55
	dm.zoom = 40.0
	dm._update_camera()
	v.terrain.brush(Vector2(0, 0), 6.0, -2.0)
	v.rebuild_terrain()
	await _tool("terrain")
	g.terrain_list.select(g.WATER)
	g.terrain_list.item_selected.emit(g.WATER)
	await _wait(3)
	ok("its settings show", g.depth.is_visible_in_tree() and g.tint.is_visible_in_tree() and not g.radius.is_visible_in_tree())
	g.depth.value = 1.5
	await _click(Vector2(0, 0))
	ok("a click fills the hollow", v.water.list.size() == 1 and absf(v.water.depth(Vector2.ZERO) - 1.0) < 0.05 and v.water.depth(Vector2(8, 0)) == 0.0, [v.water.list.size(), v.water.depth(Vector2.ZERO)])
	var one := JSON.stringify(v.to_data())
	g.depth.value = 2.1
	await _click(Vector2(1, 0))
	ok("another click changes its level", v.water.list.size() == 1 and v.water.depth(Vector2(1, 0)) > 1.3, v.water.depth(Vector2(1, 0)))
	dm.undo_step(false)
	await _wait(5)
	ok("undo brings the old one back", JSON.stringify(v.to_data()) == one)
	await _click(Vector2(14, 0))
	ok("on open land nothing happens", v.water.list.size() == 1, v.water.list.size())
	await _click(Vector2(0, 0), MOUSE_BUTTON_RIGHT)
	ok("right click takes it away", v.water.list.is_empty() and not v.to_data().has("water"))
	dm.undo_step(false)
	await _wait(5)
	ok("and undo", v.water.list.size() == 1)
	# What a player gets.
	var full: Dictionary = v.to_data()
	var less := full.duplicate(true)
	less.erase("water")
	v.apply_data(full, less)
	ok("a change that takes it", v.water.list.is_empty())
	v.apply_data(less, full)
	ok("a change that brings it", v.water.list.size() == 1 and v.water.list[0]["node"].get_child(0).mesh != null)
	await _ditch()


func _click(p: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	_at(p)
	await _wait(2)
	_press(p, button, true)
	await _wait(3)
	_press(p, button, false)
	await _wait(6)


# Every river has the depth asked for and is one piece from its spring to its end.
func _rivers() -> void:
	for t in [[1.0, 0.6, 90.0], [2.0, 0.6, 90.0], [1.0, 0.1, 60.0], [1.5, 10.0, 90.0], [5.0, 0.6, 200.0], [1.0, 0.6, 420.0]]:
		var o: Dictionary = Gen.PRESETS["Forest"].duplicate(true)
		o.merge({"seed": 4, "rivers": 1, "lakes": 0, "river_w": t[0], "deep": t[1], "land": t[2], "forest": 0.0, "rocks": 0.0, "clutter": 0.0}, true)
		var r := Gen.generate(o)
		var land = r["land"]
		var y: float = land.lift - 0.08
		var most := 0.0
		var line: PackedVector2Array = land.wet.filter(func(w): return w.has("line"))[0]["line"]
		var parts: Array = r["scene"]["water"]
		for q in line:
			most = maxf(most, y - land.ter.drawn_at(q))
		var area: Array = Water.hollow(land.ter, line[2], y)
		var dry := Array(line).filter(func(q): return not Water.Regions.inside(area, q)).size()
		ok("a river %s m wide, %s m deep on %s m of land: %.2f m deep, whole" % [t[0], t[1], t[2], most * Models.SQUARE],
				absf(most * Models.SQUARE - t[1]) < maxf(t[1] * 0.12, 0.03) and dry == 0 and parts.size() == 1, [dry, parts.size()])


# "As the ground" among the textures of a setting lays nothing there, and the others still show.
func _bare() -> void:
	for often in [1.0, 5.0]:
		var o: Dictionary = Gen.PRESETS["Lake and hills"].duplicate(true)
		o.merge({"seed": 2, "shore": [["mud", 1.0], ["", often]], "shore_mix": ["even", 4.0]}, true)
		var s: Dictionary = Gen.generate(o)["scene"]
		var mud: int = s["textures"].map(func(t): return t["t"]).find("mud")
		var size := func(sc: Dictionary, i: int) -> float: return sc["grounds"].filter(func(g): return g["f"] == i).reduce(func(sum, g): return sum + absf(Water.Rooms.area(PackedVector2Array(g["p"].map(func(q): return Vector2(q[0], q[1]))))), 0.0)
		o["shore"] = "mud"
		var full: Dictionary = Gen.generate(o)["scene"]
		var share: float = size.call(s, mud) / size.call(full, full["textures"].map(func(t): return t["t"]).find("mud"))
		ok("shores of mud and as the ground (%s): %.2f of them mud, no empty texture" % [often, share],
				s["textures"].all(func(t): return t["t"] != "") and mud >= 0 and absf(share - 1.0 / (1.0 + often)) < 0.2, s["textures"])


# A narrow ditch fills as a whole; shaping the ground elsewhere leaves water alone.
func _ditch() -> void:
	var v = dm.view
	for cell in [0.5, 1.0]:
		await v.load_data({"format": 1})
		var ter = load("res://terrain.gd").new()
		ter.setup(Rect2(-60, -60, 120, 120), cell)
		v._replace_terrain(ter)
		await v.rebuild_rooms()
		for i in ter.heights.size():
			ter.heights[i] = 0.0
		ter._changed()
		var a := Vector2(-7.3, -4.1)
		var b := Vector2(8.2, 5.4)
		for i in 60:
			v.terrain.brush(a.lerp(b, i / 59.0), maxf(0.36, cell * 0.75), -0.5)
		v.rebuild_terrain()
		ok("fill the ditch (samples every %s)" % cell, v.water.fill(a, -0.15))
		var gaps := 0
		for i in 60:
			gaps += int(v.water.depth(a.lerp(b, i / 59.0)) <= 0.0)
		var sheet: Dictionary = v.water.list[0]
		var tris := 0
		for t in sheet["tiles"].values():
			tris += t.mesh.get_faces().size() / 3 if t.mesh != null else 0
		ok("water all along it, drawn: %d triangles" % tris, v.water.list.size() == 1 and gaps == 0 and tris > 40, gaps)
		var before: Array = sheet["tiles"].values().map(func(t): return t.mesh)
		v.terrain.brush(Vector2(45, 45), 4.0, 2.0)
		v.rebuild_terrain()
		await _wait(20)
		ok("shaping far away leaves it as it is", before == sheet["tiles"].values().map(func(t): return t.mesh))
		v.terrain.brush(a.lerp(b, 0.5), 2.0, 2.0)
		v.rebuild_terrain()
		await _wait(20)
		ok("shaping at it shows", before != sheet["tiles"].values().map(func(t): return t.mesh) and v.water.depth(a.lerp(b, 0.5)) == 0.0)
