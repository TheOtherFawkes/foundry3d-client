extends "res://tests/ground_check.gd"
# Checks that whatever is placed by clicking a carved cave's floor lands on that floor, and that
# what shows at the mouse before the click (ghost, blue marker) is in the same place, at any
# height and where passages cross, whatever the build level is:
#   godot --headless --path client res://tests/cave_place_check.tscn

const Pathfind := preload("res://pathfind.gd")
var v
var cave := {}
var spot := Vector3.ZERO       # what _screen() points at
var wait_sent: Array = []      # messages to the rules bot


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	get_window().size = Vector2i(1920, 1080)
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.PRESETS["Carved cave"].duplicate()
	o.merge({"seed": 4, "climb": 14.0, "loops": 1.0, "clutter": 0.0}, true)
	var made: Dictionary = Gen.generate(o)
	await v.load_data(made["scene"])
	while not v.rock.work():
		await get_tree().process_frame
	await _wait(3)
	cave = made["cave"]
	var spots := _spots(cave)
	print("%d spots, floors from %.1f to %.1f, %d of them over another passage" % [spots.size(), spots.map(func(p): return p.y).min(), spots.map(func(p): return p.y).max(), spots.filter(_over).size()])
	ok("floors at other heights, and passages that cross", spots.any(func(p): return p.y > 6.0) and spots.any(_over))
	for level in [0.0, 6.0]:
		dm.builder.level_spin.value = level
		dm.builder._set_level()
		await _all(spots, level)
	await _kept(spots)
	print("CAVE PLACE CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


# The middle of every chamber, and places along the tunnels, those over another passage first; only
# what one sees from above, away from the walls.
func _spots(cave_: Dictionary) -> Array:
	var out: Array = []
	for t in cave_["tunnels"]:
		for i in range(t["from"] + 2, t["to"] - 1, 3):
			out.append(Vector3(t["pts"][i].x, t["y"][i], t["pts"][i].y))
	for i in cave_["chambers"].size():
		var c: Vector2 = cave_["chambers"][i]["c"]
		out.append(Vector3(c.x, load("res://carved_gen.gd")._floor(cave_, i, c), c.y))
	out = out.map(func(p): return Vector3(roundf(p.x), p.y, roundf(p.z)))
	out = out.map(func(p): return Vector3(p.x, v.rock.near(Vector2(p.x, p.z), p.y + 0.2, 1.0), p.z)).filter(func(p):
		return p.y > -INF and v.rock.gap(p, 0.4) >= 0.0 and v.rock.floor_at(Vector2(p.x, p.z), 60.0) < p.y + 0.1 \
				and v.rock.near(Vector2(p.x, p.z), 100.0, 98.0 - p.y) == -INF)
	out.sort_custom(func(a, b): return _over(a) and not _over(b))
	return out.slice(0, 6) + out.slice(-4)


func _over(p: Vector3) -> bool:
	return v.rock.near(Vector2(p.x, p.z), p.y - 21.8, 20.0) > -INF


func _screen(_p: Vector2) -> Vector2:
	return dm.camera.unproject_position(spot)


func _click(p: Vector3, button := MOUSE_BUTTON_LEFT) -> void:
	spot = p
	dm.focus = p
	dm._update_camera()
	await _wait(1)
	await _drag(Vector2.ZERO, Vector2.ZERO, button)


# The mouse over p, no click yet.
func _hover(p: Vector3) -> void:
	spot = p
	dm.focus = p
	dm._update_camera()
	await _wait(1)
	_at(Vector2.ZERO)
	await _wait(2)


# Where the blue marker lies for this tool: its height, or null.
func _marked():
	var f: Array = dm.marker.area(_screen(Vector2.ZERO)).get("floors", [])
	return f[0]["y"] if f.size() == 1 and (f[0]["rect"] as Rect2).has_point(Vector2(spot.x, spot.z)) else null


func _near(a: float, b: float, by := 0.15) -> bool:
	return absf(a - b) < by


func _all(spots: Array, level: float) -> void:
	var wrong := {}
	var note := func(what: String, good: bool, p: Vector3, got) -> void:
		if not good:
			wrong.get_or_add(what, []).append("%s: %s" % [p, got])
	for p: Vector3 in spots:
		for what in ["spawn", "checkpoint", "trigger", "hard", "objects"]:
			await _tool(what)
			if what == "objects":
				dm.scatter_check.button_pressed = true
			await _hover(p)
			var y = _marked()
			note.call("markers", y != null and _near(y, p.y), p, [what, y])
		dm.scatter_check.button_pressed = false
		await _tool("spawn")
		await _click(p)
		note.call("spawn point", v.spawn != null and v.spawn.distance_to(p) < 0.3 and v.can_stand(v.spawn, 0.25), p, v.spawn)
		await _tool("checkpoint")
		dm.checkpoints.clear()
		await _click(p)
		note.call("checkpoint", dm.checkpoints.size() == 1 and Vector2(dm.checkpoints[0]["x"], dm.checkpoints[0]["z"]) == Vector2(p.x, p.z) and _near(dm.checkpoints[0]["y"], p.y), p, dm.checkpoints)
		dm.checkpoints.clear()
		await _tool("trigger")
		dm.brush_spin.value = 1
		dm._on_new_trigger()
		await _click(p)
		var t: Dictionary = dm.triggers[dm.trig_index]
		note.call("trigger zone", t["cells"].size() == 1 and t["cells"].has("%d,%d" % [p.x, p.z]) and t["cells"].values()[0] is float and _near(t["cells"].values()[0], p.y), p, t["cells"])
		dm.triggers.clear()
		dm._refresh_trigger_ui()
		await _tool("hard")
		await _click(p)
		var a: Array = dm.hard_ui.data()
		note.call("difficult ground", a.size() == 1 and a[0]["cells"].size() == 1 and Vector2(a[0]["cells"][0][0], a[0]["cells"][0][1]) == Vector2(p.x, p.z)
				and _near(a[0]["cells"][0][2] if a[0]["cells"][0].size() > 2 else a[0]["y"], p.y), p, a)
		dm.triggers.clear()
		dm._refresh_trigger_ui()
		for what in ["light", "sound"]:
			await _tool(what)
			var list: Array = v.lights if what == "light" else v.sounds
			list.clear()
			dm.fx_panel.sound_file.text = "x.ogg"
			await _click(p)
			note.call(what, list.size() == 1 and Vector3(list[0]["x"], list[0]["y"], list[0]["z"]).distance_to(p) < 0.3, p, list)
			await _click(p, MOUSE_BUTTON_RIGHT)
			note.call(what + ", taken away again", list.is_empty(), p, list)
			list.clear()
		await _tool("effect")
		await _hover(p)
		note.call("ghosts", dm.preview.visible and _near(dm.preview.position.y, p.y + 0.15), p, ["effect", dm.preview.position])
		await _click(p)
		var e: Array = v.effects.values()
		note.call("effect", e.size() == 1 and Vector2(e[0]["x"], e[0]["z"]) == Vector2(p.x, p.z) and _near(e[0]["node"].position.y, p.y), p, e)
		await _click(p, MOUSE_BUTTON_RIGHT)
		note.call("effect, taken away again", v.effects.is_empty(), p, v.effects)
		for k in v.effects.keys():
			v._remove(v.effects, k)
		for kind in ["rock", "stalactite_gen", "column_gen", "chest"]:
			await _tool("objects")
			dm.scatter_check.button_pressed = false
			dm._on_prop_picked(kind)
			await _wait(1)
			if dm._prop_kind() != kind:
				note.call(kind + " (not picked)", false, p, dm._prop_kind())
				continue
			var had: Array = v.props.keys()
			await _hover(p)
			var ghost: Transform3D = dm.prop_preview.transform if dm.prop_preview != null and dm.prop_preview.visible else Transform3D(Basis(), Vector3.INF)
			await _click(p)
			var new: Array = v.props.keys().filter(func(id): return not had.has(id))
			if new.size() != 1:
				note.call(kind, false, p, "%d placed" % new.size())
				continue
			var q: Vector3 = v.props[new[0]]["node"].position
			var made: Transform3D = v.props[new[0]]["node"].transform
			note.call("ghosts", ghost.origin.distance_to(made.origin) < 0.02 and ghost.basis.get_scale().distance_to(made.basis.get_scale()) < 0.02, p, [kind, ghost.origin, made.origin])
			var up: float = v.rock.ceiling(Vector2(p.x, p.z), p.y)
			note.call(kind, Vector2(q.x - p.x, q.z - p.z).length() < 0.6 and (_near(q.y, up, 1.0) if kind == "stalactite_gen" else _near(q.y, p.y, 0.5)), p, [q, up])
			v.remove_prop(new[0])
		# Creatures: the square they are put on.
		var on: Vector3 = dm._creature_spot(_screen(Vector2.ZERO), Vector3.ZERO)
		note.call("creature", _near(on.y, p.y) and Vector2(on.x, on.z) == Vector2(p.x, p.z), p, on)
		var item = dm._floor_point(_screen(Vector2.ZERO), true)
		note.call("item", item != null and item.distance_to(p) < 0.3, p, item)
	for what in ["markers", "ghosts", "spawn point", "checkpoint", "trigger zone", "difficult ground", "light", "light, taken away again", "sound", "sound, taken away again", "effect", "effect, taken away again", "rock", "stalactite_gen", "column_gen", "chest", "creature", "item"]:
		ok("build level %s: %s" % [level, what], not wrong.has(what), "%d of %d: %s" % [wrong.get(what, []).size(), spots.size(), wrong.get(what, []).slice(0, 2)])
	for what in wrong:
		if what.contains("picked"):
			ok(what, false, wrong[what].slice(0, 1))


# Saved and loaded, and what players get while the GM builds: everything stays at its height. On a
# spot over another passage, an effect and a zone can be in both.
func _kept(spots: Array) -> void:
	var up: Vector3 = spots.filter(_over)[0]
	var low := Vector3(up.x, v.rock.near(Vector2(up.x, up.z), up.y - 21.8, 20.0), up.z)
	var before: Dictionary = v.to_data()
	v.add_effect(roundi(up.x), roundi(up.z), "fire", 0.0, 0, up.y)
	v.add_effect(roundi(up.x), roundi(up.z), "fire", 0.0, 0, low.y)
	v.spawn = up
	var heights := func() -> Array:
		var l: Array = v.effects.values().map(func(e): return snappedf(e["node"].position.y, 0.1))
		l.sort()
		return l
	var want := [snappedf(low.y, 0.1), snappedf(up.y, 0.1)]
	ok("a fire in both passages", heights.call() == want, [heights.call(), want])
	var data: Dictionary = v.to_data()
	var by_file: Dictionary = JSON.parse_string(JSON.stringify(data))
	v.apply_data(data, before, true)
	ok("undone", v.effects.is_empty(), heights.call())
	v.apply_data(before, data, true)
	ok("redone", heights.call() == want and JSON.stringify(v.to_data()) == JSON.stringify(data), [heights.call(), data.keys().filter(func(k): return JSON.stringify(v.to_data().get(k)) != JSON.stringify(data[k])).map(func(k): return [k, str(data[k]).left(120), str(v.to_data().get(k)).left(120)])])
	await v.load_data(by_file)
	while not v.rock.work():
		await get_tree().process_frame
	ok("saved and loaded", heights.call() == want and v.spawn.distance_to(up) < 0.1 and v.can_stand(v.spawn, 0.25), [heights.call(), v.spawn])
	dm.triggers.clear()
	dm._on_new_trigger()
	dm._paint_zone(Vector2i(roundi(up.x), roundi(up.z)), true, up.y)
	var logic: Dictionary = JSON.parse_string(JSON.stringify(dm._logic_data()))
	dm._set_logic(logic)
	var cells: Dictionary = dm.triggers[0]["cells"]
	ok("a zone keeps its height", cells.size() == 1 and _near(cells.values()[0], up.y), logic)
