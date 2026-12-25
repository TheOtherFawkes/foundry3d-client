extends "res://tests/ground_check.gd"
# Checks caves carved out of rock (carved.gd): digging, walking, sight, light, creatures' ways,
# saving, undo, patches, openings and generated ones:
#   godot --headless --path client res://tests/carved_check.tscn     (SHOTS=<folder> under xvfb-run: pictures)

const Pathfind := preload("res://pathfind.gd")
const Carved := preload("res://carved.gd")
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
	await v.load_data({"format": 1, "spawn": [0, 0, 0]})
	await _wait(3)
	await _field()
	await _edits()
	await _with_mouse()
	await _beside()
	await _pits()
	await _generated()
	print("CARVED CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _done() -> void:
	while not v.rock.work():
		await get_tree().process_frame
	await _wait(2)


# Two chambers, a tunnel between them, and one that climbs over it.
func _field() -> void:
	var r = v.rock
	var t := Time.get_ticks_usec()
	r.dig(Vector3(0, 0, 0), 4.0, 3.0, 0.5)
	print("one dig of 4 squares: %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	for i in 13:
		r.dig(Vector3(i, 0, 0), 1.6, 2.2, 0.4)
	r.dig(Vector3(15, 0, 0), 3.5, 2.5, 0.5)
	# Round and up, over the tunnel.
	for i in 40:
		var a := PI * 0.5 - i / 39.0 * PI
		r.dig(Vector3(6.5 + cos(a) * 8.0 - 4.0, minf(i / 19.0, 1.0) * 4.5, 8.0 * sin(a) + 1.0), 1.5, 2.2, 0.3)
	for i in 12:
		r.dig(Vector3(i * 0.22, 0, 2.0 + i * 0.6), 1.5, 2.2, 0.3)
	for i in 14:
		r.dig(Vector3(2.5 - i * 0.0, 4.5, -7.0 + i), 1.5, 2.2, 0.3)
	t = Time.get_ticks_usec()
	r.set_looks({"t": "rock", "s": 1.0, "r": 0, "c": "ffffff"}, {"t": "dirt", "s": 1.0, "r": 0, "c": "ffffff"})
	await _done()
	print("%d blocks, meshes in %.0f ms" % [r.blocks.size(), (Time.get_ticks_usec() - t) / 1000.0])
	ok("the floor is a little above 0", r.floor_at(Vector2(0, 0), 0.0) > 0.05 and r.floor_at(Vector2(0, 0), 0.0) < 0.6, str(r.floor_at(Vector2(0, 0), 0.0)))
	var most := 0.0
	var low := INF
	var high := -INF
	for i in 200:
		var p := Vector2(randf_range(-2, 2), randf_range(-2, 2))
		var y: float = r.floor_at(p, 0.5)
		low = minf(low, y)
		high = maxf(high, y)
		var tm: float = -INF
		for n: MeshInstance3D in r._nodes.values():
			var hit: Dictionary = v._tri_mesh(n.mesh).intersect_ray(Vector3(p.x, 1.2, p.y) - n.position, Vector3.DOWN)
			if not hit.is_empty():
				tm = maxf(tm, hit["position"].y + n.position.y)
		most = maxf(most, absf(tm - y))
	ok("feet are on what is drawn", most < 0.08, "off by %.3f at most" % most)
	ok("the floor is uneven", high - low > 0.03, "%.2f to %.2f" % [low, high])
	v.lights = [{"x": 0.0, "z": 1.0, "y": 0.0, "h": 1.6, "b": 1.4, "d": 9.0, "c": "ffb060", "neg": 0, "on": ""}, {"x": 9.0, "z": 0.0, "y": 0.0, "h": 1.2, "b": 1.0, "d": 7.0, "c": "ffb060", "neg": 0, "on": ""}]
	v.lighting = {"on": 1, "amb": "dim"}
	v.fx.dirty = true
	await _wait(3)
	await _picture("above", Vector3(4, 22, 12), Vector3(5, 0, 0))
	r.see_through(false)
	await _picture("inside", Vector3(-2.5, 1.0, 1.5), Vector3(9, 0.9, -0.5))
	await _picture("tunnel", Vector3(5, 1.0, 0), Vector3(12, 0.8, 0))
	await _picture("outside", Vector3(-12, 2.0, 10), Vector3(2, 1, 0))
	r.see_through(true)
	var wrong := 0
	for n: MeshInstance3D in r._nodes.values():
		for i in n.mesh.get_surface_count():
			var a: Array = n.mesh.surface_get_arrays(i)
			var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			for k in range(0, idx.size(), 3):
				var p0: Vector3 = a[0][idx[k]]
				var face: Vector3 = (a[0][idx[k + 2]] - p0).cross(a[0][idx[k + 1]] - p0).normalized()
				if [0, 1, 2].any(func(q): return face.dot(a[1][idx[k + q]]) < -0.05):
					wrong += 1
					if wrong < 6:
						print("  ", n.position + p0, " face ", face, " ", a[1][idx[k]], a[1][idx[k + 1]], a[1][idx[k + 2]])
	ok("all faces look into the cave", wrong == 0, "%d don't" % wrong)
	# Walking as a player does.
	var at := _walk(Vector3(0, 0.2, 0), Vector2(15, 0))
	ok("through the tunnel", at.distance_to(Vector3(15, at.y, 0)) < 0.5, str(at))
	at = _walk(Vector3(0, 0.2, 0), Vector2(0, 12))
	ok("walls stop", absf(at.z) < 6.0 and at.z > 2.0, str(at))
	ok("sight along the tunnel", not v.blocks_line(Vector3(0, 0.2, 0), Vector3(15, 0.2, 0)), "")
	ok("sight stops at rock", v.blocks_line(Vector3(0, 0.2, 0), Vector3(0, 0.2, 12)), "")
	ok("sight stops between passages", v.blocks_line(Vector3(2.5, 0.2, 0), Vector3(2.5, 4.7, 0)), "")
	ok("the wall's own column is covered", range(200).all(func(i): return _covered(i)), "")
	ok("light", v.light_blocked(Vector3(2.5, 1.2, 0), Vector3(2.5, 5.5, 0), "l") and not v.light_blocked(Vector3(0, 1.2, 0), Vector3(3, 1.2, 0), "l"), "")
	ok("inside", v.fx.weather.inside(Vector3(0, 0.2, 0)) and not v.fx.weather.inside(Vector3(0, 0.2, 30)), "")
	await _ways()


func _walk(from: Vector3, to: Vector2, wide := 0.25) -> Vector3:
	var p := from
	p.y = v.ground_at(Vector2(p.x, p.z), p.y)
	for i in 600:
		var d := to - Vector2(p.x, p.z)
		if d.length() < 0.1:
			break
		d = d.limit_length(0.07)
		p = v.slide_move(p, Vector3(d.x, 0, d.y), wide)
		p.y = v.ground_at(Vector2(p.x, p.z), p.y)
	return p


# Rain stays off every spot in a cave, right beside its walls too.
func _covered(i: int) -> bool:
	var p := Vector2(0, 0) + Vector2.from_angle(i * 0.7) * (i * 0.03)
	if v.rock.inside(p, 0.2, 0.0) and v.rock.top(p) < 0.6:
		print("  not covered: ", p, " ", v.rock.top(p), " ", v.rock.at(Vector3(p.x, 0.65, p.y)))
		return false
	return true


func _along(from: Vector3, way: Array) -> Vector3:
	var p := from
	for q in way:
		p = _walk(p, Vector2(q.x, q.z), 0.15)  # (creatures are a little narrower, and don't bump into things)
		if Vector2(p.x - q.x, p.z - q.z).length() > 0.3:
			print("  stuck at ", p, " before ", q, " gap ", v.rock.gap(p, 0.25), " there ", v.rock.gap(q, 0.25))
			return p
	return p


func _ways() -> void:
	var pf := Pathfind.new(v)
	var t := Time.get_ticks_usec()
	var made: bool = await pf.ready(get_tree())
	print("ways: %.0f ms, %d sheets, %d links" % [(Time.get_ticks_usec() - t) / 1000.0, pf._caves.sheets.size(), pf._caves.links.size()])
	ok("a map", made, "")
	for goal in [Vector3(15, 0.2, 0), Vector3(2.5, 4.7, 4.0)]:
		var way: Dictionary = pf.find(Vector3(-1, 0.2, 0), goal)
		var end := _along(Vector3(-1, 0.2, 0), way["points"])
		ok("a creature's way to %s" % goal, way["reached"] and end.distance_to(goal) < 1.0, "reached %s, length %.1f, a body gets to %s" % [way["reached"], way["length"], end])
	var out: Dictionary = pf.find(Vector3(-1, 0.2, 0), Vector3(-15, 0, 0))
	ok("no way through rock", not out["reached"], "")
	v.rock.add_open(Vector3(-4.0, 1.0, 0), 2.2)
	await _done()
	await pf.ready(get_tree())
	out = pf.find(Vector3(-1, 0.2, 0), Vector3(-15, 0, 0))
	var end := _along(Vector3(-1, 0.2, 0), out["points"])
	ok("out through an opening", out["reached"] and end.distance_to(Vector3(-15, 0, 0)) < 1.0, "%s %s" % [out["reached"], end])
	out = pf.find(Vector3(-15, 0, 0), Vector3(15, 0.2, 0))
	end = _along(Vector3(-15, 0, 0), out["points"])
	ok("and in again", out["reached"] and end.distance_to(Vector3(15, end.y, 0)) < 1.0, "%s %s" % [out["reached"], end])


func _edits() -> void:
	await v.load_data(JSON.parse_string(JSON.stringify(v.to_data())))
	var data = JSON.parse_string(JSON.stringify(v.to_data()))
	print("saved: %.1f KB" % (JSON.stringify(data["rock"]).length() / 1024.0))
	var t := Time.get_ticks_usec()
	await v.load_data(data)
	var back = JSON.parse_string(JSON.stringify(v.to_data()))
	for k in back:
		if back[k] != data.get(k):
			print("  other: ", k, " ", str(back[k]).left(200), " / ", str(data.get(k)).left(200))
	print("loaded in %.0f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	ok("saved and loaded", JSON.parse_string(JSON.stringify(v.to_data())) == data, "")
	dm.undo_mark("Dig")
	v.rock.dig(Vector3(0, 0, -6), 2.0, 2.0, 0.2)
	dm.undo_commit()
	await _done()
	var now = JSON.parse_string(JSON.stringify(v.to_data()))
	var patch: Dictionary = dm._scene_diff(data, now)
	ok("only what changed is sent", patch.keys() == ["rock"] and patch["rock"]["blocks"].size() <= 8, "%d of %d blocks" % [patch["rock"]["blocks"].size(), v.rock.blocks.size()])
	ok("dug", v.rock.near(Vector2(0, -6), 0.0) > -INF, "")
	dm.undo_step(false)
	await _done()
	ok("undone", JSON.parse_string(JSON.stringify(v.to_data())) == data, "")
	dm.undo_step(true)
	await _done()
	ok("done again", JSON.parse_string(JSON.stringify(v.to_data())) == now, "")
	v.rock.fill(Vector3(6.5, 0, 0), 2.5, 2.5, 0.2)
	await _done()
	var at := _walk(Vector3(0, 0.2, 0), Vector2(15, 0))
	ok("filled up again", at.x < 8.0, str(at))


func _box(x0: float, z0: float, x1: float, z1: float, y: float) -> Dictionary:
	return {"p": [[x0, z0], [x1, z0], [x1, z1], [x0, z1]], "cut": 0, "roof": 1, "f": -1, "w": -1, "r": 0, "h": 2.0, "b": [0, 1], "g": 0, "y": y}


# Rooms and open ground right beside, above and below caves; openings and doorways.
func _beside() -> void:
	# A cave with a room on top, one 0.3 squares beside it, and a furnished one below an upper cave.
	await v.load_data({"format": 1, "spawn": [0, 0, 0], "rooms": [_box(-6, -6, 6, 6, 2.0), _box(5.3, -3, 10.3, 3, 0.0), _box(-6, 20, 6, 30, 0.0)],
			"props": [["table", 0, 25, 0, 1, -1], ["tree", 3, 34, 0, 1, -1]]})
	await _wait(3)
	var r = v.rock
	for i in 11:
		r.dig(Vector3(i - 5, 0, 0), 2.0, 2.0, 0.33)
	for z in range(20, 40):
		for x in [-3, 0, 3]:
			r.dig(Vector3(x, 2.0, z), 2.5, 2.0, 0.33)
	v.rock_changed(Rect2(-100, -100, 200, 200))
	await _done()
	var edge := 0.0  # where the cave ends in x
	while r.inside(Vector2(edge, 0), 0.2):
		edge += 0.05
	print("the cave ends at %.2f, its ceiling is at %.2f" % [edge, r.ceiling(Vector2(0, 0), 0.2)])
	var at := _walk(Vector3(-5.5, 2.0, 0), Vector2(5.5, 0))
	ok("across a room above a cave", at.distance_to(Vector3(5.5, 2.0, 0)) < 0.2, str(at))
	ok("sight in the room above", not v.blocks_line(Vector3(-5, 2, 0), Vector3(5, 2, 0)), "")
	ok("not down into the cave", v.blocks_line(Vector3(-3, 2, 0), Vector3(3, 0.2, 0)), "")
	at = _walk(Vector3(9.5, 0, 0), Vector2(edge + 0.3, 0))
	ok("up to the wall of a room beside a cave", at.x < maxf(edge + 0.45, 5.75), str(at))
	at = _walk(Vector3(9.5, 0, 2.6), Vector2(5.8, 2.6))
	ok("all through that room", at.x < 5.95, str(at))
	ok("sight in the room beside", not v.blocks_line(Vector3(9.5, 0, -2.5), Vector3(5.7, 0, 2.5)), "")
	at = _walk(Vector3(-5, 0, 3.2), Vector2(5, 3.2))
	ok("open ground beside it", at.x > 4.8 and at.y < 0.05, str(at))
	at = _walk(Vector3(0, 0, 5), Vector2(0, 0))
	ok("but not in", at.z > 1.8 and not r.inside(Vector2(at.x, at.z), at.y), str(at))
	at = _walk(Vector3(0, 0.2, 0), Vector2(0, 5))
	ok("nor out", at.z < 2.3 and r.inside(Vector2(at.x, at.z), at.y), str(at))
	for id in v.props:
		ok("%s below an upper cave stays" % v.props[id]["kind"], float(v.props[id]["y"]) < 0.1, str(v.props[id]["y"]))
	var pf := Pathfind.new(v)
	await pf.ready(get_tree())
	for way in [[Vector3(-5.5, 2, 0), Vector3(5.5, 2, 0)], [Vector3(9.5, 0, 0), Vector3(5.9, 0, -2.5)], [Vector3(-4.5, 0, 25), Vector3(5, 0, 21)], [Vector3(-3, 2.2, 22), Vector3(3, 2.2, 38)]]:
		var got: Dictionary = pf.find(way[0], way[1])
		ok("a creature's way %s to %s" % way, got["reached"] and got["length"] < way[0].distance_to(way[1]) * 1.5, "%s %.1f" % [got["reached"], got["length"]])
	ok("levels for PgUp", r.levels() == [0.0, 2.0], str(r.levels()))
	dm._set_tool("select")
	dm.builder.level_spin.value = 0.0
	dm.builder.step_level(1)
	ok("PgUp goes there", absf(dm.builder.level_spin.value - 2.0) < 0.01, str(dm.builder.level_spin.value))
	dm.focus = Vector3(3, 2, 30)
	dm._update_camera()
	await _wait(3)
	var pointed = dm._floor_point(get_viewport().get_camera_3d().unproject_position(Vector3(3, r.near(Vector2(3, 30), 2.2), 30)))
	ok("the mouse finds a cave's floor", pointed != null and pointed.distance_to(Vector3(3, r.near(Vector2(3, 30), 2.2), 30)) < 0.15, str(pointed))
	dm.builder.step_level(-1)
	ok("PgDn back", dm.builder.level_spin.value < 0.01, str(dm.builder.level_spin.value))
	# Out through an opening of 2 m, and into the room next door once it has a doorway.
	dm._set_tool("carve")
	dm.carver.width.value = 2.0
	var hit: Dictionary = r.ray(Vector3(-2, 1.0, 0), Vector3(0, 0, 1))
	dm.carver._open_at(hit["position"], false)
	await _done()
	at = _walk(Vector3(-2, 0.2, 0), Vector2(-2, 4))
	ok("a player gets out through 2 m", at.z > 3.8, "%s, ball %s" % [at, r.open])
	at = _walk(Vector3(-2, 0, 4), Vector2(-2, 0))
	ok("... and in", at.z < 0.2, str(at))
	ok("the tool says so", dm.status_label.text.contains("One can walk through"), dm.status_label.text)
	ok("sight through it", not v.blocks_line(Vector3(-2, 0.2, 0), Vector3(-2, 0, 4)), "")
	ok("the floor in it is there", not r.ray(Vector3(-2, 1.0, hit["position"].z - 0.3), Vector3.DOWN).is_empty(), "")
	await pf.ready(get_tree())
	var out: Dictionary = pf.find(Vector3(-4, 0.2, 0), Vector3(-2, 0, 4))
	ok("a creature gets out through it", out["reached"] and _along(Vector3(-4, 0.2, 0), out["points"]).z > 3.7, str(out["reached"]))
	hit = r.ray(Vector3(3, 1.0, 0), Vector3(1, 0, 0))
	dm.carver._open_at(hit["position"], false)
	await _done()
	await pf.ready(get_tree())
	ok("no way through a house wall", not pf.find(Vector3(0, 0.2, 0), Vector3(9, 0, 0))["reached"], "")
	v.add_door(Vector2(5.3, 0))
	await _wait(5)
	await pf.ready(get_tree())
	out = pf.find(Vector3(0, 0.2, 0), Vector3(9, 0, 0))
	ok("the doorway cut later links the ways", out["reached"], "doors %s" % v.doors.size())
	at = _along(Vector3(0, 0.2, 0), out["points"])
	ok("... one can walk it", at.x > 8.7, str(at))
	# Stickers, a stone's looks, the levels and what is placed at random.
	hit = r.ray(Vector3(-2, 1.0, 0), Vector3(0, 0, -1))
	v.sticker_fx.add({"t": "wood", "p": hit["position"], "n": hit["normal"], "r": 0.0, "w": 1.0, "h": 1.0, "c": "ffffff", "a": 1.0, "name": "", "off": 0, "o": 1.0, "g": 0, "u": 0, "on": true})
	await _wait(20)
	ok("a sticker on a cave's wall stays", v.sticker_fx.has_surface(v.stickers[-1]) and v.sticker_fx.prune() == 0, "")
	var stone: int = v.add_prop("stalagmite_gen", 1.0, 0.5, 0.0, 1.0)
	await _wait(5)
	var before = v.stone_spec(v.props[stone])
	r.set_looks({"t": "moss", "s": 1.0, "r": 0, "c": "ffffff"}, r.f)
	ok("its stones are to be dressed anew", v._stone_moved.has(stone), "")
	await _wait(5)
	ok("... like the rock", before != v.stone_spec(v.props[stone]) and str(v.stone_spec(v.props[stone]).get("t")) == "moss", str(v.stone_spec(v.props[stone])))
	dm._set_tool("select")
	dm.focus = Vector3.ZERO
	v.edit_level = 0.0
	var wrong: Array = dm.free_cells().filter(func(c): return not r.inside(Vector2(c), 0.2) and not v.Rooms.inside(v.shapes_at(0.0), Vector2(c)))
	ok("free squares are in caves and rooms", wrong.is_empty() and dm.free_cells().size() > 20, "%d wrong of %d" % [wrong.size(), dm.free_cells().size()])
	# A ring of tunnels round a place in the open.
	await v.load_data({"format": 1, "spawn": [0, 0, 0]})
	for i in 60:
		v.rock.dig(Vector3(cos(i * TAU / 60.0), 0, sin(i * TAU / 60.0)) * 9.0, 1.5, 2.0, 0.2)
	await _done()
	await pf.ready(get_tree())
	ok("a creature in a ring of tunnels", pf.find(Vector3(-4, 0, 0), Vector3(4, 0, 2))["reached"], "")
	ok("... doesn't get out of it", not pf.find(Vector3(0, 0, 0), Vector3(20, 0, 0))["reached"], "")


# Many walks at random round pits in an upper cave's floor, with frames of every length.
func _pits() -> void:
	await v.load_data({"format": 1, "spawn": [0, 0, 0], "rooms": [_box(5.2, -20, 12, -14, 4.0)]})
	var r = v.rock
	for x in range(-8, 9):
		for z in range(-8, 9, 2):
			r.dig(Vector3(x, 4.0, z), 2.0, 2.5, 0.33)
	for q in [Vector3(-5, 2.0, -5), Vector3(5, 3.0, -4), Vector3(0, 1.0, 4), Vector3(-5, 3.4, 5)]:
		for i in 3:
			r.dig(q + Vector3(i * 0.4, 0, 0), [1.0, 1.5, 2.0][i], 3.0, [0.0, 0.33, 0.6][i])
	for x in range(-2, 4):
		r.dig(Vector3(x, 4.0, -17), 2.0, 2.0, 0.0)
	v.rock_changed(Rect2(-100, -100, 200, 200))
	await _done()
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var bad := []
	var low := INF
	var steps := 0
	var worst := 0.0
	for walk in 400:
		var p := Vector3(rng.randf_range(-7, 7), 4.2, rng.randf_range(-7, 7))
		p.y = v.ground_at(Vector2(p.x, p.z), p.y)
		var turn := rng.randf() * TAU
		for i in 120:
			var dt: float = [0.016, 0.05, 0.12, 0.3][rng.randi() % 4]
			turn += rng.randf_range(-0.5, 0.5)
			var was := p
			p = v.slide_move(p, Vector3(cos(turn), 0, sin(turn)) * 4.0 * dt, 0.25)
			var g: float = v.ground_at(Vector2(p.x, p.z), p.y)
			p.y = g if g >= p.y else maxf(g, p.y - 7.0 * dt)
			steps += 1
			low = minf(low, p.y)
			worst = maxf(worst, p.y - was.y)
			if v.on_floor == null or not v.on_floor.has("rock") or r.at(p + Vector3(0, 0.5, 0)) <= 0.0:
				bad.append([was, p, g, dt])
				break
	print("%d steps, lowest %.2f, highest step up %.2f" % [steps, low, worst])
	ok("nobody sinks into the rock at a pit", bad.is_empty() and low > 0.05 and low < 3.0, "%d of 400: %s" % [bad.size(), bad.slice(0, 5)])
	var top: float = r.near(Vector2(7, 7), 4.2)
	ok("out of the rock again", absf(v.ground_at(Vector2(7, 7), top - 1.2) - top) < 0.1, "%s, floor %s" % [v.ground_at(Vector2(7, 7), top - 1.2), top])
	ok("nobody joins deep in it", not v.can_stand(Vector3(7, top - 2.2, 7), 0.25) and v.can_stand(Vector3(7, top, 7), 0.25), "")
	# An opening that a gap parts from the room outside, and one that reaches it.
	dm._set_tool("carve")
	dm.carver.width.value = 3.0
	var pf := Pathfind.new(v)
	dm.builder.level_spin.value = 4.0
	dm.builder._set_level()
	ok("a doorway", v.add_door(Vector2(5.2, -17)), "")
	await _wait(3)
	for near in [false, true]:
		if near:
			r.dig(Vector3(3.6, 4.0, -17), 2.0, 2.0, 0.0)
			v.rock_changed(Rect2(-100, -100, 200, 200))
			await _done()
			r.open.clear()
		var hit: Dictionary = r.ray(Vector3(2, 5.0, -17), Vector3(1, 0, 0))
		dm.carver._open_at(hit["position"], false)
		await _done()
		await pf.ready(get_tree())
		print("wall at %.2f: %s" % [hit["position"].x, dm.status_label.text])
		var way: Dictionary = pf.find(Vector3(0, 4.2, -17), Vector3(9, 4, -17))
		var text: String = dm.status_label.text
		ok("reaching the room" if near else "a gap before the room is told", text.contains("One can walk through") if near else text.contains("gap"), text)
		ok("... and for creatures", way["reached"] == near, str(way["points"].slice(-1)))
		if near:
			var at := _walk(Vector3(0, 4.2, -17), Vector2(9, -17))
			ok("... and on foot", at.x > 8.8 and absf(at.y - 4.0) < 0.1, str(at))
	dm.builder.level_spin.value = 0.0
	dm.builder._set_level()


func _generated() -> void:
	var Gen = load("res://dungeon_gen.gd")
	# A column from the GM's own list of what lies about in caves (it comes without a height of its own).
	var CG = load("res://carved_gen.gd")
	var all0: Dictionary = Gen.generate(Gen.PRESETS["Carved cave"])
	var c0: Vector2 = all0["cave"]["chambers"][0]["c"]
	var with := {"props": [["column_gen", c0.x, c0.y, 0.0, 1.0, -1, 0, -1, CG._floor(all0["cave"], 0, c0)]]}
	CG._settle(with, CG.carve(all0["cave"], 0.5, 1))
	ok("a column from a clutter list reaches the ceiling", with["props"].size() == 1 and with["props"][0].size() == 18 and with["props"][0][17] > 0.0, str(with))
	for climb in [0.0, 8.0, 20.0, 12.0]:
		var o: Dictionary = Gen.PRESETS["Carved cave"].duplicate()
		o.merge({"seed": 4, "climb": climb}, true)
		if climb == 12.0:  # as different as it gets
			o.merge({"h_vary": 1.0, "w_vary": 1.0}, true)
		var t := Time.get_ticks_usec()
		var all: Dictionary = Gen.generate(o)
		var made: Dictionary = all["scene"]
		var took := (Time.get_ticks_usec() - t) / 1000.0
		ok("a generated cave", made.has("rock") and made["rooms"].is_empty() and made["ramps"].is_empty() and made["props"].size() > 20, "")
		ok("the same again", JSON.stringify(Gen.generate(o)["scene"]) == JSON.stringify(made), "")
		dm.Footing.mark_new(made)
		t = Time.get_ticks_usec()
		await v.load_data(made)
		await _done()
		print("climb %.0f: made in %.0f ms, loaded in %.0f ms, %d blocks, %d objects, %.0f KB" % [climb, took, (Time.get_ticks_usec() - t) / 1000.0, v.rock.blocks.size(), v.props.size(), JSON.stringify(made["rock"]).length() / 1024.0])
		_slopes(all["cave"], climb)
		_heights(all["cave"], o)
		ok("creatures at random land on its floors", _random_ok(), "")
		var c := Vector3(made["spawn"][0], made["spawn"][2], made["spawn"][1])
		ok("one can stand at the spawn point", v.can_stand(c, 0.25) and absf(v.ground_at(Vector2(c.x, c.z), c.y) - c.y) < 0.1, str(c))
		await _pictures(all["cave"], "climb%.0f" % climb)


# Low and vaulted chambers, narrow and wide tunnels in one cave; room for the head everywhere.
func _heights(cave: Dictionary, o: Dictionary) -> void:
	var tall: Array = cave["chambers"].map(func(c): return v.rock.ceiling(c["c"], load("res://carved_gen.gd")._floor(cave, cave["chambers"].find(c), c["c"]) + 0.3) - c["y"])
	var wide: Array = cave["tunnels"].map(func(t): return t["hw"] * 2.0)
	var least := INF
	for t in cave["tunnels"]:
		for i in range(t["from"], t["to"] + 1):
			var on: float = v.rock.near(t["pts"][i], t["y"][i] + 0.2, 0.8)
			least = minf(least, v.rock.ceiling(t["pts"][i], on) - on)
	print("chambers %.1f to %.1f high, tunnels %.1f to %.1f wide, lowest passage %.2f" % [tall.min(), tall.max(), wide.min(), wide.max(), least])
	ok("low and vaulted chambers", tall.max() - tall.min() > o["height"] * o["h_vary"] * 0.8, str(tall))
	ok("narrow and wide tunnels", wide.max() - wide.min() > o["hall_w"] * o["w_vary"] * 0.6, str(wide))
	ok("room for the head", least > 1.25, "%.2f" % least)


# Every tunnel is as steep as planned and no steeper, lies free of the others, and one walks
# through it both ways; sight and light don't get from one to another above it.
func _slopes(cave: Dictionary, climb: float) -> void:
	var steep := 0.0
	var stuck: Array = []
	var above := 0
	var through: Array = []
	var low := INF
	var high := -INF
	for t in cave["tunnels"]:
		var line: Array = []
		for i in range(t["from"], t["to"] + 1):
			var p: Vector2 = t["pts"][i]
			line.append(Vector3(p.x, v.rock.near(p, t["y"][i] + 0.2, 0.8), p.y))
			low = minf(low, line[-1].y)
			high = maxf(high, line[-1].y)
			if i > t["from"]:
				steep = maxf(steep, absf(line[-1].y - line[-2].y) / Vector2(line[-1].x - line[-2].x, line[-1].z - line[-2].z).length())
			for y in [t["y"][i] + 0.9]:
				var up: float = v.rock.ceiling(p, line[-1].y)
				var next: float = v.rock.floor_at(p, up + 1.5) if up > -INF else -INF
				if next > up:
					above += 1
					var a := Vector3(p.x, line[-1].y, p.y)
					var b := Vector3(p.x, next, p.y)
					if not v.blocks_line(a, b) or not v.light_blocked(a + Vector3(0, 1, 0), b + Vector3(0, 1, 0), "l"):
						through.append(a)
		for way in [line, line.duplicate()]:
			if way != line or stuck.size() % 2 == 1:
				way.reverse()
			var p: Vector3 = way[0]
			for q in way.slice(1):
				p = _walk(p, Vector2(q.x, q.z), 0.25)
				if Vector2(p.x - q.x, p.z - q.z).length() > 0.5 or absf(p.y - q.y) > 0.5:
					stuck.append([p, q])
					break
	print("steepest %.2f, floors from %.1f to %.1f, %d spots under another passage" % [steep, low, high, above])
	ok("gentle slopes", steep < 0.6, "%.2f" % steep)
	ok("no storeys", climb < 1.0 or high - low > climb * 0.5, "%.1f of %.1f" % [high - low, climb])
	ok("a player walks through every tunnel, both ways", stuck.is_empty(), str(stuck.slice(0, 4)))
	ok("rock between passages above each other", through.is_empty(), str(through.slice(0, 4)))


func _pictures(cave: Dictionary, name: String) -> void:
	if OS.get_environment("SHOTS") == "" or DisplayServer.get_name() == "headless":
		return
	v.lighting = {"on": 1, "amb": "dim"}
	v.lights = []
	for t in cave["tunnels"]:
		var i := int((t["from"] + t["to"]) / 2)
		v.lights.append({"x": t["pts"][i].x, "z": t["pts"][i].y, "y": t["y"][i], "h": 1.6, "b": 1.4, "d": 9.0, "c": "ffb060", "neg": 0, "on": ""})
	for i in cave["chambers"].size():
		var ch: Dictionary = cave["chambers"][i]
		v.lights.append({"x": ch["c"].x, "z": ch["c"].y, "y": ch["y"], "h": 2.4, "b": 1.4, "d": 11.0, "c": "ffd0a0", "neg": 0, "on": ""})
	v.fx.dirty = true
	await _wait(3)
	await _picture(name + " above", Vector3(0, 60, 45), Vector3(0, 0, 4))
	v.rock.see_through(false)
	var steepest: Array = cave["tunnels"].duplicate()
	steepest.sort_custom(func(a, b): return absf(a["y"][a["to"]] - a["y"][a["from"]]) > absf(b["y"][b["to"]] - b["y"][b["from"]]))
	for k in mini(3, steepest.size()):
		var t: Dictionary = steepest[k]
		var i: int = maxi(t["from"] - 3, 0)
		await _picture("%s tunnel%d" % [name, k], Vector3(t["pts"][i].x, t["y"][i] + 1.2, t["pts"][i].y), Vector3(t["pts"][i + 8].x, t["y"][i + 8] + 1.0, t["pts"][i + 8].y))
	var ch: Dictionary = cave["chambers"][0]
	await _picture(name + " chamber", Vector3(ch["c"].x - ch["r"] * 0.7, ch["y"] + 1.6, ch["c"].y), Vector3(ch["c"].x + 2, ch["y"] + 1.0, ch["c"].y))
	v.rock.see_through(true)


# Squares for creatures, and Scatter with rocks and stalactites, on every level.
func _random_ok() -> bool:
	var good := true
	v.show_roofs(false)
	for y in v.rock.levels():
		dm.builder.level_spin.value = y
		dm.builder._set_level()
		var list: Array = dm.free_cells()
		good = good and list.all(func(c): return v.rock.inside(Vector2(c), v.ground_at(Vector2(c), y)))
		if list.is_empty():
			continue
		var had: Array = v.props.keys()
		for kind in ["rock", "stalactite_gen"]:
			dm.scatter.mix = [["kind:" + kind, 1.0]]
			for c in list.slice(0, 12):
				dm.scatter.stroke(Vector2(c))
				dm.scatter.stroke(Vector2(c) + Vector2(2, 0))
				dm.scatter.end()
		var new: Array = v.props.keys().filter(func(id): return not had.has(id))
		var bad_ones := new.filter(func(id):
			var q := Vector2(v.props[id]["x"], v.props[id]["z"])
			return not v.rock.inside(q, v.ground_at(q, y)) and not v.rock.inside(q, float(v.props[id]["y"]) + float(v.props[id].get("h", 0.0))))  # (on a slope: higher than its level)
		var hang := new.filter(func(id): return v.props[id]["kind"] == "stalactite_gen")
		for id in bad_ones:
			var q: Dictionary = v.props[id]
			print("  ", q["kind"], " at ", q["x"], " ", q["z"], " y ", q["y"], " + ", q.get("h", 0.0), ", there: ", v.rock._col(roundi(q["x"] * 2.0), roundi(q["z"] * 2.0)))
		print("level %.2f: %d squares, %d scattered (%d hang), %d in rock" % [y, list.size(), new.size(), hang.size(), bad_ones.size()])
		good = good and bad_ones.is_empty() and (list.size() < 40 or new.size() > hang.size() and not hang.is_empty())
	dm.scatter.mix = []
	dm.builder.level_spin.value = 0.0
	dm.builder._set_level()
	return good


# (In a window under Xvfb made-up mouse events don't reach the game's idea of where the mouse is.)
func _drag(from: Vector2, to: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	if DisplayServer.get_name() == "headless":
		await super(from, to, button)
		return
	dm.undo_mark(dm.carver.label(button == MOUSE_BUTTON_RIGHT))
	dm.carver.press()
	for i in 14:
		dm.carver.stroke(_screen(from.lerp(to, i / 13.0)), button == MOUSE_BUTTON_RIGHT, 1 / 60.0)
	dm.carver.stroke_end()
	dm.undo_commit()


# The Carve tool, with the mouse.
func _with_mouse() -> void:
	get_window().size = Vector2i(1920, 1080)
	await v.load_data({"format": 1, "spawn": [0, 0, 0]})
	dm.focus = Vector3.ZERO
	dm.cam_pitch = 1.5
	dm.zoom = 40.0
	dm._update_camera()
	await _wait(3)
	dm._set_tool("carve")
	await _wait(3)
	ok("its settings show", dm.carver.does.is_visible_in_tree(), "")
	await _drag(Vector2(-6, 0), Vector2(6, 0))
	await _done()
	ok("... all of it", range(-6, 7).all(func(x): return v.rock.near(Vector2(x, 0), 0.2) > -INF), "")
	ok("a drag digs a passage", _walk(Vector3(-5, 0.2, 0), Vector2(5.5, 0)).x > 5.3, str(_walk(Vector3(-5, 0.2, 0), Vector2(5.5, 0))))
	ok("its looks", str(v.rock.w.get("t")) == "rock" and str(v.rock.f.get("t")) == "dirt", "")
	var steps: int = dm.undo_stack.size()
	await _drag(Vector2(0, -2), Vector2(0, 2), MOUSE_BUTTON_RIGHT)
	await _done()
	ok("the right button fills it up", _walk(Vector3(-5, 0.2, 0), Vector2(5.5, 0)).x < 0.0, "")
	ok("one undo step", dm.undo_stack.size() == steps + 1, "%d" % (dm.undo_stack.size() - steps))
	dm.undo_step(false)
	await _done()
	ok("undone", _walk(Vector3(-5, 0.2, 0), Vector2(5.5, 0)).x > 5.3, "")
	dm.carver.where.select(1)
	var was: float = v.rock.top(Vector2(-4, 0))
	var y: float = v.rock.near(Vector2(-4, 0), 0.2)
	await _drag(Vector2(-4, 0), Vector2(-4, 0.01), MOUSE_BUTTON_RIGHT)
	await _done()
	ok("filling where one points raises the floor", v.rock.near(Vector2(-4, 0), y, 3.0) > y + 0.3, "%s to %s, top %s" % [y, v.rock.near(Vector2(-4, 0), y, 3.0), was])
	dm.carver.does.select(2)
	await _drag(Vector2(7, 0), Vector2(7, 0))
	await _done()
	ok("an opening", v.rock.open.size() == 1, "")
	if DisplayServer.get_name() != "headless" and OS.get_environment("SHOTS") != "":
		dm.zoom = 25.0
		dm.cam_pitch = 1.0
		dm._update_camera()
		await _wait(10)
		get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS") + "/tool.png")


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
