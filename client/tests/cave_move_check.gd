extends "res://tests/cave_place_check.gd"
# Checks that whatever gets another place in a carved cave stands on the floor there, never at the
# bottom of the world: dragged, typed, walked, pulled, copied, pasted, laid down, brought along, loaded.
#   godot --headless --path client res://tests/cave_move_check.tscn
# With the rules bot and players: node tools/check_cave_moves.js

const CHEST := "chest"
var sent: Array = []


func _all(spots: Array, level: float) -> void:
	if level > 0.0:
		return
	var low: Vector3 = spots.reduce(func(a, b): return a if a.y < b.y else b)
	var high: Vector3 = spots.reduce(func(a, b): return a if a.y > b.y else b)
	print("from %s to %s" % [low, high])
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):  # only the cave, for tools/check_cave_moves.js
			var f := FileAccess.open(a.trim_prefix("--out="), FileAccess.WRITE)
			f.store_string(JSON.stringify({"scene": v.to_data(), "way": _steep().map(func(p): return [p.x, p.z, p.y]), "spots": spots.map(func(p): return [p.x, p.z, p.y])}))
			f.close()
			get_tree().quit(0)
			await _wait(100000)
	dm.loaded_scene = "cave"
	dm.shown_scene = "cave"
	dm._mark_saved()
	dm.send = func(d): sent.append(d)
	dm._set_edit_mode(false)
	await _creatures(low, high, spots)
	await _way(low, high)
	await _near_walls(spots)
	dm._set_edit_mode(true)
	await _built(low, high)


func _kept(_spots) -> void:
	pass


func _bones(p: Vector3, more := {}) -> void:
	var e := {"id": "a", "name": "Bones", "type": "skeleton-minion", "x": p.x, "y": p.y, "z": p.z, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false}
	e.merge(more, true)
	_msg({"type": "positions", "scene": "cave", "playersScene": "cave", "players": [], "enemies": [e]})


func _on(q: Vector3, p: Vector3, by := 0.3) -> bool:
	return Vector2(q.x - p.x, q.z - p.z).length() < by and _near(q.y, p.y, 0.3)


func _body() -> Vector3:
	return m.enemies["a"]["node"].position


func _creatures(low: Vector3, high: Vector3, spots: Array) -> void:
	_bones(low)
	await _wait(5)
	ok("loaded: it stands where it was", _on(_body(), low), _body())
	# As the rules bot tells it: put there, then its place once a second.
	_msg({"type": "teleport", "scene": "cave", "id": "a", "x": high.x, "z": high.z, "y": high.y})
	await _wait(2)
	ok("put straight on a high floor: there at once", _on(_body(), high), _body())
	_bones(high)
	await _wait(60)
	ok("... and it stays", _on(_body(), high), _body())
	_bones(low)
	await _wait(3)
	ok("only its new place is told: it doesn't slide through the rock", _on(_body(), low), _body())
	_bones(high)
	await _wait(60)
	ok("... straight up again too", _on(_body(), high), _body())
	var wrong: Array = []
	for p: Vector3 in spots:
		dm.focus = p
		dm._update_camera()
		await _wait(1)
		dm.selection = ["a"]
		dm.selected_id = "a"
		dm.drag_floor = _body()
		dm.drag_group = [{"id": "a", "player": false, "from": m.enemies["a"]["target"]}]
		sent.clear()
		dm._drop_group(dm._floor_point(dm.camera.unproject_position(p), true))
		var got: Array = sent.filter(func(d): return d["type"] == "enemy-move")
		if got.size() != 1 or not _on(Vector3(got[0]["x"], got[0]["y"], got[0]["z"]), p, 0.8):
			wrong.append([p, got])
	ok("dragged by the mouse to any floor", wrong.is_empty(), wrong)
	dm.drag_group = []
	sent.clear()
	dm._on_duplicate()
	var copy: Array = sent.filter(func(d): return d["type"] == "enemy-place")
	var e: Dictionary = copy[0]["enemies"][0] if copy.size() == 1 else {"x": 0, "y": -9.0, "z": 0}
	ok("a duplicate beside it is on the floor", _near(e["y"], v.rock.near(Vector2(e["x"], e["z"]), high.y, 1.5)), e)


# Along the steepest tunnel, as the rules bot sends ways: few points, heights between them.
func _way(_low: Vector3, _high: Vector3) -> void:
	var way := _steep()
	_bones(way[0])
	await _wait(3)
	_msg({"type": "enemy-path", "scene": "cave", "id": "a", "speed": 8.0, "points": way.slice(1).map(func(p): return [p.x, p.z, p.y])})
	var worst := 0.0
	for k in 1500:
		await _wait(1)
		var at := _body()
		worst = maxf(worst, absf(at.y - v.rock.near(Vector2(at.x, at.z), at.y, 1.5)))
		if m.enemies["a"]["path"].is_empty():
			break
	ok("walked up a tunnel", worst < 0.4 and _on(_body(), way[-1]), [worst, _body(), way[-1]])


func _steep() -> Array:
	var t: Dictionary = cave["tunnels"].reduce(func(a, c): return a if absf(a["y"][a["from"]] - a["y"][a["to"]]) > absf(c["y"][c["from"]] - c["y"][c["to"]]) else c)
	return range(t["from"], t["to"]).map(func(i): return Vector3(t["pts"][i].x, t["y"][i], t["pts"][i].y))


# In the cave's walls and just behind them: on the floor beside, never below.
func _near_walls(spots: Array) -> void:
	var wrong: Array = []
	for p: Vector3 in spots:
		for i in 8:
			var to := Vector2(p.x, p.z) + Vector2.from_angle(i * TAU / 8.0) * 4.0
			var at: Vector3 = v.spot_towards(p, to)
			if v.rock.gap(at, 0.2) < 0.0 or absf(v.rock.near(Vector2(at.x, at.z), at.y, 1.0) - at.y) > 0.1:
				wrong.append([p, to, at])
	ok("whoever is brought along beside somebody is never in a wall or below", wrong.is_empty(), wrong.slice(0, 3))
	wrong = []
	for p: Vector3 in spots:
		_bones(p)
		m.enemies["a"]["node"].position = p
		var en: Dictionary = m.enemies["a"]
		en["tow_by"] = ""
		# (pulled by somebody who was put here from far away)
		en["node"].position = p + Vector3(30, 0, 30)
		m.riding._tow(en, {"by": "p:x", "g": 2.0}, p, 0.7, 0.016)
		var at: Vector3 = _body()
		if v.rock.gap(at, 0.2) < 0.0 or absf(v.rock.near(Vector2(at.x, at.z), at.y, 1.0) - at.y) > 0.3:
			wrong.append([p, at])
	ok("a cart whose puller was put elsewhere", wrong.is_empty(), wrong.slice(0, 3))
	var item: Array = []
	for p: Vector3 in spots:
		if absf(v.laid_y({"x": p.x, "z": p.z, "y": p.y}) - p.y) > 0.2:
			item.append(p)
	ok("laid items", item.is_empty(), item)


func _built(low: Vector3, high: Vector3) -> void:
	var b = dm.builder
	await _tool("select")
	for what in ["prop", "light", "sound", "effect", "checkpoint", "spawn"]:
		var i = 0
		dm.checkpoints.clear()
		match what:
			"prop": i = v.add_prop(CHEST, low.x, low.z, 0.0, 1.0, {}, 0, -1, low.y)
			"light": i = v.add_light(low, 2.0, 4.0, "ffcc88", 0)
			"sound": i = v.add_sound(low, "x.ogg", 5.0, 0.5)
			"effect":
				v.add_effect(roundi(low.x), roundi(low.z), "fire", 0.0, 0, low.y)
				i = v.effects.keys()[0]
			"checkpoint": dm.checkpoints.append({"name": "c", "x": roundi(low.x), "z": roundi(low.z), "y": low.y})
			"spawn": v.spawn = low
		if what == "prop":
			v.footing.put(i)
		var place := func() -> Vector3:
			match what:
				"prop": return Vector3(v.props[i]["x"], v.props[i]["y"], v.props[i]["z"])
				"light": return Vector3(v.lights[-1]["x"], v.lights[-1]["y"], v.lights[-1]["z"])
				"sound": return Vector3(v.sounds[-1]["x"], v.sounds[-1]["y"], v.sounds[-1]["z"])
				"effect":
					var e: Dictionary = v.effects.values()[0]
					return Vector3(e["x"], e["node"].position.y, e["z"])
				"checkpoint": return Vector3(dm.checkpoints[0]["x"], dm.checkpoints[0]["y"], dm.checkpoints[0]["z"])
			return v.spawn
		b.sel.clear()
		dm.focus = (low + high) / 2.0
		dm.zoom = 70.0
		dm._update_camera()
		await _wait(3)
		spot = low
		Input.action_press("no_snap")
		Input.parse_input_event(_held(true))
		Input.flush_buffered_events()
		b.sel.clear()
		b.box_from = null  # (the click itself found nothing: nothing is drawn here)
		dm.picker.pressed = {"t": what, "i": i}
		b._select_press(low, false, dm.camera.unproject_position(low))
		b._select_motion(high, dm.camera.unproject_position(high))
		ok(what + " dragged from a low floor to a high one", _on(place.call(), high, 0.9), [place.call(), high])
		b._select_motion(low, dm.camera.unproject_position(low))
		ok("... and back", _on(place.call(), low, 0.9), [place.call(), low])
		Input.parse_input_event(_held(false))
		Input.flush_buffered_events()
		b.moving = false
		b.cave_from = null
		b.cave_up = 0.0
		if not what in ["checkpoint", "spawn"]:
			b.sel.assign([{"t": what, "i": v.effects.keys()[0] if what == "effect" else i}])
			b.copy_selection()
			b.paste_at(high, dm.camera.unproject_position(high))
			var id = b.sel[0]["i"] if b.sel.size() == 1 else null
			var at := Vector3.INF
			match what:
				"prop": at = v.props[id]["node"].position
				"light": at = Vector3(v.lights[id]["x"], v.lights[id]["y"], v.lights[id]["z"])
				"sound": at = Vector3(v.sounds[id]["x"], v.sounds[id]["y"], v.sounds[id]["z"])
				"effect": at = v.effects[id]["node"].position if v.effects.has(id) else at
			ok(what + " copied, pasted on a high floor", _on(at, high, 0.9), [at, high])
		Input.action_release("no_snap")
	await _gizmo(low)


func _held(down: bool) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	e.position = dm.camera.unproject_position(spot)
	return e


# Moved bit by bit along the floor of a tunnel, as with the gizmo and by scripts.
func _gizmo(_low: Vector3) -> void:
	var way := _steep()
	for ground in [false, true]:
		var id: int = v.add_prop(CHEST, way[0].x, way[0].z, 0.0, 1.0, {}, 0, -1, maxf(0.0, way[0].y))
		v.footing.put(id)
		var worst := 0.0
		for k in way.size() * 10 - 10:
			var p: Vector3 = way[k / 10].lerp(way[k / 10 + 1], (k % 10) / 10.0)
			v.move_prop(id, p.x, p.z)
			v.footing.put(id)
			worst = maxf(worst, absf(v.props[id]["node"].position.y - v.rock.near(Vector2(p.x, p.z), p.y, 1.5)))
		ok("an object moved along a tunnel from %.1f to %.1f stays on its floor" % [way[0].y, way[-1].y], worst < 0.6, worst)
		way.reverse()
