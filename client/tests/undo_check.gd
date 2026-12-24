extends "res://tests/build_check.gd"
# Undo and redo change only what the step changed (scene_view.gd apply_data). This makes edits of
# every kind and compares, after undo and redo, what is saved and what stands with what was there:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/undo_check.tscn -- --scene=town|dungeon|cave [--steps=60] [--only=soft]
# First each kind by itself, then a long chain of random ones, walked back and forth, which
# at the end is compared with the same scene loaded from nothing. Also what players get.

const COLOURS := ["ffffff", "aa8866", "88aacc"]
var bad := 0
var told: Array = []           # the snapshots of the chain
var times := {}                # kind -> [milliseconds of undo and redo]


func _tools() -> void:
	var steps := 60
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--steps="):
			steps = int(a.trim_prefix("--steps="))
	rng.seed = 5
	_furnish()
	await _wait(5)
	await _load(v.to_data())  # everything in it as it is saved: rounded
	dm._undo_forget()
	var kinds := _kinds()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):  # the kinds with this in their names
			for k in kinds.keys():
				if not k.contains(a.trim_prefix("--only=")):
					kinds.erase(k)
	for k in kinds:
		await _one(k, kinds[k])
	print("each kind: ", "all good" if bad == 0 else "%d wrong" % bad)
	for k in times:
		var l: Array = times[k]
		print("  %-22s %4d ms at most" % [k, l.max()])
	await _chain(kinds, steps)
	await _players()
	print("ALL GOOD" if bad == 0 else "%d WRONG" % bad)


# Something of everything, so that there is something to change.
func _furnish() -> void:
	var near := _nearest(12)
	v.add_sound(Vector3(2, 0, 2), "fire", 8.0, 0.8)
	v.add_sound(Vector3(4, 0, 2), "wind", 8.0, 0.5)
	for i in 3:
		v.add_effect(i, 3, ["fire", "smoke", "sparkles"][i], 0.0)
		v.add_roof(i - 20, 40, _spec())
	v.attach_prop(near[1], near[0])
	v.attach_prop(near[2], near[1])
	v.add_line(Vector2(30, 60), Vector2(36, 60))
	v.add_line(Vector2(36, 60), Vector2(36, 66), 3.0, _spec())
	v.add_door(Vector2(33, 60), "door", false, "Gate")
	v.add_ramp(Vector2(40, 60), Vector2(44, 60), 1.5, 0.0, 2.0, "stairs", _spec())
	v.terrain.brush(Vector2(-30, 60), 6.0, 2.0)
	v.rebuild_rooms()
	for i in 3:
		v.sticker_fx.add(v.Stickers.from_data({"t": "moss", "p": [i * 2.0, v.terrain_y(Vector2(i * 2.0, 6.0)), 6.0], "n": [0, 1, 0], "r": 0.0, "w": 1.0, "h": 1.0}))
	v.spawn = Vector3(1, 0, 1)
	dm.triggers = [{"id": "a", "name": "One", "cells": {"1,1": true}, "script": ""}, {"id": "b", "name": "Two", "cells": {"5,5": true}, "script": "WHEN player ENTERS"}]
	dm.checkpoints = [{"name": "Camp", "x": 3, "z": 3, "y": 0.0}]


func _spec() -> Dictionary:
	return {"t": ["moss", "wood", "sand", "rock", "bricks"][rng.randi_range(0, 4)], "s": float(rng.randi_range(1, 4)), "r": 0, "c": COLOURS[rng.randi_range(0, 2)]}


func _prop() -> int:
	var ids: Array = v.scene_props()
	return ids[rng.randi_range(0, ids.size() - 1)]


func _at() -> Vector2:
	return Vector2(rng.randf_range(-30, 30), rng.randf_range(-30, 30)).snapped(Vector2(0.01, 0.01))  # (saved as finely as this)


func _picked(sel: Array, f: Callable) -> void:
	dm.builder.sel = sel
	dm.builder._take_snapshot()
	f.call()


func _moved(sel: Array) -> void:
	_picked(sel, func(): dm.builder._move_by(Vector2(rng.randi_range(-3, 3), rng.randi_range(1, 3)), 0.0, Vector2.ZERO))


func _some(n: int) -> Array:
	var ids: Array = v.scene_props()
	var out := {}
	for i in mini(n, ids.size()):
		out[ids[rng.randi_range(0, ids.size() - 1)]] = true
	return out.keys().map(func(i): return {"t": "prop", "i": i})


# Kind of edit -> what makes one.
func _kinds() -> Dictionary:
	var b = dm.builder
	return {
		"object placed": func(): v.add_prop("table", _at().x, _at().y, 0.3, 1.0, _spec()),
		"object moved": func(): _moved([{"t": "prop", "i": _prop()}]),
		"object lifted": func(): v.set_prop_h(_prop(), rng.randf_range(0.1, 2.0)),
		"object turned": func(): v.turn_prop(_prop(), rng.randf_range(-3, 3)),
		"object tilted": func(): v.set_prop_tilt(_prop(), rng.randf_range(-1, 1), 0.2),
		"object resized": func(): v.size_prop(_prop(), rng.randf_range(0.3, 3.0)),
		"object stretched": func(): v.stretch_prop(_prop(), rng.randf_range(0.3, 3.0)),
		"object painted": func(): v.paint_prop(_prop(), _spec()),
		"object named": func(): v.props[_prop()]["name"] = "Thing %d" % rng.randi(),
		"object blocks": func():
			var id := _prop()
			v.set_prop_block(id, not v.blocks(id)),
		"object replaced": func():
			var id := _prop()
			var o: Dictionary = v.props[id]
			v.remove_prop(id)
			v.add_prop("chair", o["x"], o["z"], o["rot"], 1.0),
		"object deleted": func(): _picked([{"t": "prop", "i": _prop()}], b.delete_selection),
		"objects attached": func():
			var two := _some(3)
			b.sel = two
			b.picked_last = two[-1]
			b.attach_selection(),
		"parent moved": func():
			for id in v.scene_props():
				if not v.children_of(id).is_empty():
					_moved([{"t": "prop", "i": id}])
					return,
		"objects detached": func():
			for id in v.scene_props():
				if int(v.props[id].get("p", 0)) != 0:
					v.detach_prop(id)
					return,
		"objects grouped": func(): _picked(_some(5), b.lock_selection),
		"300 objects moved": func(): _moved(_some(300)),
		"300 objects deleted": func(): _picked(_some(300), b.delete_selection),
		"room drawn": func(): v.add_room(v.Rooms.circle(_at(), Vector2(50, 50)) if rng.randf() < 0.1 else v.Rooms.rect(_at().snapped(Vector2.ONE), _at().snapped(Vector2.ONE) + Vector2(4, 5)), rng.randf() < 0.3, true, _spec(), _spec()),
		"room moved": func(): _moved([{"t": "room", "i": _any(v.rooms)}]),
		"room corner moved": func():
			var r: Dictionary = v.rooms[_any(v.rooms)]
			v.keep_bumps(r)
			r["pts"][0] += Vector2(0.25, 0.5)
			v.rebuild_rooms(),
		"room deleted": func(): _picked([{"t": "room", "i": _any(v.rooms)}], b.delete_selection),
		"room painted": func(): v.set_room(_any(v.rooms), ["f", "w", "r"][rng.randi_range(0, 2)], _spec()),
		"room height": func(): v.set_room(_any(v.rooms), "h", snappedf(rng.randf_range(2, 5), 0.01)),
		"wall drawn": func(): v.add_line(Vector2(50, 50), Vector2(50, 50) + (_at() / 8.0).snapped(Vector2(0.25, 0.25)), 3.0, _spec()),
		"wall moved": func(): _moved([{"t": "line", "i": _any(v.lines)}]),
		"wall deleted": func(): _picked([{"t": "line", "i": _any(v.lines)}], b.delete_selection),
		"wall section": func():
			var wp: Dictionary = v.wall_parts[_any(v.wall_parts)]
			var e: Dictionary = b._seg_entry(wp)
			v.set_piece_type([e["edge"]], ["none", "window", "glass"][rng.randi_range(0, 2)]),
		"wall side painted": func():
			var e: Dictionary = b._seg_entry(v.wall_parts[_any(v.wall_parts)])
			v.set_piece_face([e["edge"]], rng.randi_range(0, 1), _spec()),
		"door placed": func():
			for i in 50:
				var wp: Dictionary = v.wall_parts[_any(v.wall_parts)]
				if float(wp["y"]) < 0.01 and v.add_door(((wp["a"] + wp["b"]) / 2.0).snapped(Vector2(0.01, 0.01)), "door"):
					return,
		"door changed": func():
			var i := _any(v.doors)
			v.set_door(i, "lock", not v.door_info[i]["lock"]),
		"door deleted": func(): _picked([{"t": "door", "i": _any(v.doors)}], b.delete_selection),
		"stairs placed": func(): v.add_ramp(_at(), _at(), 1.5, 0.0, 2.0, ["ramp", "stairs", "spiral"][rng.randi_range(0, 2)], _spec()),
		"stairs moved": func(): _moved([{"t": "ramp", "i": _any(v.ramps)}]),
		"stairs deleted": func(): _picked([{"t": "ramp", "i": _any(v.ramps)}], b.delete_selection),
		"roof placed": func(): v.add_roof(int(_at().x), int(_at().y), _spec()),
		"roof removed": func(): v.remove_roof(int(v.roofs.values()[0]["x"]), int(v.roofs.values()[0]["z"])),
		"ground laid": func(): v.lay_ground([{"outer": v.Rooms.circle(_at(), Vector2(40, 40)), "holes": []}] if false else [{"outer": v.Rooms.rect(_at(), _at() + Vector2(70, 60)), "holes": []}], _spec(), 0.0),
		"ground erased": func():
			var c := _at()
			v.erase_ground([{"outer": v.Rooms.rect(c, c + Vector2(5, 6)), "holes": []}], 0.0),
		"world's ground": func(): v.set_base(_spec()),
		"terrain": func():
			v.terrain.brush(_at(), 5.0, rng.randf_range(-1.5, 1.5))
			v.rebuild_terrain(),
		"light placed": func(): v.add_light(Vector3(_at().x, 0, _at().y), 4.0, 8.0, "ffcc88", 0),
		"light moved": func(): _moved([{"t": "light", "i": _any(v.lights)}]),
		"light changed": func():
			var l: Dictionary = v.lights[_any(v.lights)]
			l["e"] = rng.randf_range(10, 300)
			v.fx.moved = true,
		"light deleted": func(): _picked([{"t": "light", "i": _any(v.lights)}], b.delete_selection),
		"sound moved": func(): _moved([{"t": "sound", "i": _any(v.sounds)}]),
		"sound placed": func(): v.add_sound(Vector3(_at().x, 0, _at().y), "drip", 6.0, 0.7),
		"effect placed": func(): v.add_effect(int(_at().x), int(_at().y), "fire", 0.0),
		"effect removed": func(): v.remove_effect(int(v.effects.values()[0]["x"]), int(v.effects.values()[0]["z"])),
		"sticker placed": func():
			var p := _at()
			v.sticker_fx.add(v.Stickers.from_data({"t": "wood", "p": [p.x, v.terrain_y(p), p.y], "n": [0, 1, 0], "r": 0.4, "w": 1.5, "h": 1.0})),
		"sticker changed": func():
			var s: Dictionary = v.stickers[_any(v.stickers)]
			s["w"] = rng.randf_range(0.5, 3.0)
			v.sticker_fx.redo(s),
		"sticker order": func(): v.stickers.append(v.stickers.pop_front()),
		"sticker deleted": func(): v.sticker_fx.remove(_any(v.stickers)),
		"soft edges": func():
			v.soft.append({"outer": v.Rooms.rect(Vector2(-8, -8), Vector2(8, 8)), "holes": [], "y": 0.0, "w": rng.randf_range(0.3, 2.0), "mask": {}, "k": ""})
			v.soft_changed(Rect2(-8, -8, 16, 16)),
		"soft joins": func():
			var c := Vector2(rng.randf_range(-20, 20), rng.randf_range(-20, 20))
			v.soft_fx.put([v.Regions.piece(v.Rooms.rect(c - Vector2(8, 8), c + Vector2(8, 8)))], 0.0, rng.randf_range(0.0, 1.0), {}, ["floor", "foot", "corner", "roof"][rng.randi() % 4])
			v.soft_changed(Rect2(c - Vector2(8, 8), Vector2(16, 16))),
		"soft object": func():
			var ids: Array = v.props.keys()
			v.set_prop_soft(ids[rng.randi() % ids.size()], [0.0, 0.4][rng.randi() % 2]),
		"sky": func(): v.set_sky({"k": ["day", "dusk", "night"][rng.randi_range(0, 2)], "h": float(rng.randi_range(0, 23))}),
		"draw distance": func(): v.set_distance({"on": 1, "d": float(rng.randi_range(30, 300)), "trees": rng.randi_range(0, 1), "clouds": 1}),
		"always visible": func():
			var id: int = v.scene_props()[_any(v.scene_props())]
			v.set_prop_far(id, not v.props[id].get("far", false) or rng.randf() < 0.5, 0.2 + rng.randf() * 0.8),
		"lighting": func():
			v.lighting = {"on": 1, "amb": rng.randi_range(0, 100)}
			v.fx.dirty = true,
		"mist": func(): v.set_fog({} if not v.fog.is_empty() else {"on": true, "st": float(rng.randi_range(0, 90))}),
		"weather": func(): v.set_weather({"k": ["rain", "snow"][rng.randi_range(0, 1)], "a": rng.randf()}),
		"music": func(): v.mix = [{"id": "x", "s": "a.ogg", "n": "A", "l": "music", "v": rng.randf(), "loop": 1}],
		"mask": func(): v.gm_mask = {"m": 1, "t": ["moss", "wood"].slice(0, rng.randi_range(1, 2))},
		"spawn point": func(): v.spawn = Vector3(rng.randi_range(-9, 9), 0, 2),
		"zone painted": func(): dm.triggers[_any(dm.triggers)]["cells"]["%d,%d" % [rng.randi_range(-9, 9), rng.randi_range(-9, 9)]] = true,
		"trigger script": func(): dm.triggers[_any(dm.triggers)]["script"] = "SAY \"%d\"" % rng.randi(),
		"trigger made": func(): dm.triggers.append({"id": "t%d" % rng.randi(), "name": "New", "cells": {}, "script": ""}),
		"checkpoint moved": func(): dm.checkpoints[_any(dm.checkpoints)]["x"] += 1,
		"everything at once": func(): _moved(_some(20) + [{"t": "room", "i": _any(v.rooms)}, {"t": "light", "i": _any(v.lights)}, {"t": "door", "i": _any(v.doors)},
				{"t": "ramp", "i": _any(v.ramps)}, {"t": "sound", "i": 0}, {"t": "line", "i": _any(v.lines)}].filter(func(r): return r["t"] == "prop" or int(r["i"]) >= 0)),
	}


# Makes one edit as a step. False: it changed nothing.
func _edit(what: String, f: Callable) -> bool:
	if (what.contains("stairs") and what != "stairs placed" and v.ramps.is_empty()) or (what.contains("door") and what != "door placed" and v.doors.is_empty()) \
			or (what.contains("wall") and not what in ["wall drawn", "wall section", "wall side painted"] and v.lines.is_empty()) \
			or (what.contains("room") and what != "room drawn" and v.rooms.is_empty()) \
			or (what == "roof removed" and v.roofs.is_empty()) or (what == "effect removed" and v.effects.is_empty()) or (what.contains("sticker") and what != "sticker placed" and v.stickers.is_empty()):
		return false
	var had = dm.undo_stack.back() if not dm.undo_stack.is_empty() else null
	dm.undo_mark(what)
	f.call()
	await _wait(2)
	dm.undo_commit()
	await _wait(3)
	return not dm.undo_stack.is_empty() and not is_same(dm.undo_stack.back(), had)


func _one(what: String, f: Callable) -> void:
	for again in 3:
		var a: Dictionary = dm._snapshot()
		var a_stood := await _all()
		if not await _edit(what, f):
			if again == 2 or not what in times:
				print("  (%s: changed nothing)" % what)
			continue
		var b: Dictionary = dm._snapshot()
		var b_stood := await _all()
		var picks: Array = dm.builder.sel.duplicate(true)
		await _step(false, what)
		await _same("undo " + what, a, a_stood)
		await _step(true, what)
		await _same("redo " + what, b, b_stood)
		if what.contains("moved") and not picks.is_empty() and str(dm.builder.sel) != str(picks):
			bad += 1
			print("  not picked any more after %s: %s, was %s" % [what, str(dm.builder.sel).left(200), str(picks).left(200)])
		if again == 1:
			await _step(false, what)  # the next one starts from an undone one


func _step(redo: bool, what: String) -> void:
	var t := Time.get_ticks_msec()
	await dm.undo_step(redo)
	times.get_or_add(what, []).append(Time.get_ticks_msec() - t)
	await _wait(3)


func _same(what: String, data: Dictionary, stood) -> void:
	var now: Dictionary = dm._snapshot()
	if not dm._same_state(now, data):
		bad += 1
		print("  %s: other data: %s %s" % [what, str(dm._scene_diff(data["scene"], now["scene"])).left(500), "" if now["logic"] == data["logic"] else "logic"])
	if stood != null:
		var old := bad
		_compare(what, stood, await _all())
		if bad > old and OS.has_environment("WHO"):
			var mine := await _all()
			var keep: Dictionary = data["scene"]
			await _load(keep)
			var fresh := await _all()
			print("  >>> before the step against fresh:"); _compare("before", fresh, stood)
			print("  >>> after undo/redo against fresh:"); _compare("after", fresh, mine)
			print("  <<<")


func _compare(what: String, a: Dictionary, b: Dictionary) -> void:
	var list := []
	# Objects: one by one, in the scene's order; places are saved rounded.
	for i in maxi(a["objects"].size(), b["objects"].size()):
		var x: Array = a["objects"][i] if i < a["objects"].size() else [Transform3D(), "none"]
		var y: Array = b["objects"][i] if i < b["objects"].size() else [Transform3D(), "none"]
		if x[1] != y[1] or x[0].origin.distance_to(y[0].origin) > 0.02 or not (x[0].basis.x.is_equal_approx(y[0].basis.x) or x[0].basis.x.distance_to(y[0].basis.x) < 0.02) or x[0].basis.y.distance_to(y[0].basis.y) > 0.02:
			list.append("object %d: %s, not %s" % [i, y, x])
	for k in a:
		if k == "chunks":
			for at in a[k]:
				if b[k].has(at) and a[k][at] != b[k][at]:
					var n := DOTS * DOTS
					for off in [Vector2(0.37, 0.41), Vector2(0.78, 0.83)]:  # (an edge can run along one row of dots, within the rounding)
						if n > 4:
							var x := _covered(a[k][at], v.sheet._square(at), off)
							var y := _covered(b[k][at], v.sheet._square(at), off)
							n = 0
							for i in x.size():
								n += absi(x[i] - y[i])
								if x[i] != y[i] and OS.has_environment("WHO"): print("DOT ", (Vector2(i % DOTS, i / DOTS) + off) * v.sheet._square(at).size.x / DOTS + v.sheet._square(at).position, x[i], y[i])
					if n > 4:
						list.append("ground %s: %d of %d places covered on one side only" % [at, n, DOTS * DOTS])
			continue
		if k == "objects":
			continue
		var more := []
		for x in b[k]:
			for i in b[k][x] - a[k].get(x, 0):
				more.append(x)
		for x in a[k]:
			for i in a[k][x] - b[k].get(x, 0):
				var at := more.find_custom(func(y): return _near(x, y, k == "ground"))
				if at >= 0:
					more.remove_at(at)
				else:
					list.append("missing %s: %s" % [k, x])
		for x in more:
			list.append("too much %s: %s" % [k, x])
	if not list.is_empty():
		bad += 1
		print("  %s: %d things stand differently" % [what, list.size()])
		for x in list.slice(0, 4):
			print("    ", x.left(700))


# Which places of a chunk have ground at all, whatever it is painted with.
const DOTS := 80

func _covered(mesh: Mesh, box: Rect2, off: Vector2) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(DOTS * DOTS)
	var step := box.size.x / DOTS
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var p: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		for k in range(0, ix.size(), 3):
			var t: Array = [ix[k], ix[k + 1], ix[k + 2]].map(func(i): return (Vector2(p[i].x, p[i].z) - box.position) / step - off)
			var lo: Vector2 = t[0].min(t[1]).min(t[2]).ceil().max(Vector2.ZERO)
			var hi: Vector2 = t[0].max(t[1]).max(t[2]).floor().min(Vector2(DOTS - 1, DOTS - 1))
			for y in range(int(lo.y), int(hi.y) + 1):
				for x in range(int(lo.x), int(hi.x) + 1):
					if out[y * DOTS + x] == 0 and Geometry2D.point_is_inside_triangle(Vector2(x, y), t[0], t[1], t[2]):
						out[y * DOTS + x] = 1
	return out


func _load(data: Dictionary) -> void:
	await v.load_data(JSON.parse_string(JSON.stringify(data)))
	v.show_roofs(false)
	await _wait(5)


# What stands, the rest of the scene too.
func _all() -> Dictionary:
	_hashes.clear()  # (it would keep every mesh there ever was)
	while not v.sticker_fx.work():
		await _wait(1)
	await _wait(2)
	while v.soft_fx.waiting() > 0 or v.soft_fx.joins.waiting():
		await _wait(1)
	var out := _state()
	# The world's own ground goes on unseen under the areas laid on it, more or less far:
	# only what shows counts (_covered). Flat chunks at the rim come when the ground grows.
	out["ground"] = {}
	out["chunks"] = {}
	for c in v.sheet.chunks.values():
		if c.level == 0.0 and c.parts.keys() == [""] and not v.sheet.layers.any(func(l): return l["key"] == null and v.sheet._square(c.at).intersects(l["bb"])):
			continue
		out["chunks"][c.at] = c.mi.mesh
		for i in c.mi.mesh.get_surface_count():
			var m = v._mats.find_key(c.mi.mesh.surface_get_material(i))
			if c.parts.keys()[i] != "":
				_add(out["ground"], "%s %s %.1f" % [c.at, m, _area_of(c.mi.mesh, i)])
			else:
				_add(out["ground"], "%s base %s" % [c.at, m])
	out["objects"] = []
	for k in ["square", "light", "sticker"]:
		out[k] = {}
	for id in v.scene_props():
		var o: Dictionary = v.props[id]
		var tex := ""
		for mi in ([o["node"]] if o["node"] is MeshInstance3D else []) + o["node"].find_children("*", "MeshInstance3D", true, false):
			tex += str(v._mats.find_key(mi.material_override)) + (" far %s " % v._fogged.filter(func(f): return f[0].get_ref() == mi.material_override).map(func(f): return f[1]) if mi.material_override is BaseMaterial3D and mi.material_override.disable_fog else " ")
		out["objects"].append([o["node"].transform, "%s vis=%s kids=%d %s" % [o["kind"], o["node"].visible, v.children_of(id).size(), tex]])
	for list in [v.walls, v.roofs, v.effects]:
		for k in list:
			_add(out["square"], "%s %s %s" % [k, _t(list[k]["node"].transform), list[k].get("spec", "")])
	for e in v.fx._sources:
		_add(out["light"], "%.2v %s %s %s" % [e["pos"], e["b"], e["d"], e["neg"]])
	for s in v.stickers:
		var n := 0.0
		for q in s.get("pieces", []):
			n += _area_of(q.mesh, 0) if q is MeshInstance3D and q.mesh != null else 0.0
		_add(out["sticker"], "%.2v %.2f %.2f" % [s["p"], s["w"], n])
	return out


# Many edits of all kinds, walked back and forth.
func _chain(kinds: Dictionary, steps: int) -> void:
	dm._undo_forget()
	var was := bad
	var names := kinds.keys()
	var states: Array = [dm._snapshot()]
	var at := 0
	for n in steps:
		if rng.randf() < 0.6 or states.size() == 1:
			if await _edit("", kinds[_doable(names)]):
				states = states.slice(maxi(0, at + 1 - dm.UNDO_MAX), at + 1) + [dm._snapshot()]
				at = states.size() - 1
		for i in rng.randi_range(0, 6):
			var redo := rng.randf() < 0.45
			if (redo and at == states.size() - 1) or (not redo and at == 0):
				continue
			await dm.undo_step(redo)
			at += 1 if redo else -1
			await _wait(1)
			await _same("step %d of the chain (%s)" % [n, "redo" if redo else "undo"], states[at], null)
	told = states
	var a := await _all()
	var data: Dictionary = dm._snapshot()["scene"]
	await _load(data)
	_compare("the chain against a fresh load", await _all(), a)
	print("chain of %d: %s" % [steps, "all good" if bad == was else "%d wrong" % (bad - was)])


func _doable(names: Array) -> String:
	while true:
		var k: String = names[rng.randi_range(0, names.size() - 1)]
		if (k.contains("stairs") and v.ramps.is_empty()) or (k.contains("door") and v.doors.is_empty()) or (k.contains("wall") and v.lines.is_empty()) \
				or (k.contains("room") and v.rooms.is_empty()) or (k.contains("roof") and v.roofs.is_empty()) or (k.contains("effect") and v.effects.is_empty()) \
				or (k.contains("sticker") and v.stickers.is_empty()) or (k.contains("light") and v.lights.is_empty()):
			continue
		return k
	return ""


# A player gets the same steps as differences of the data (main.gd _on_scene_patch).
func _players() -> void:
	var was := bad
	var list := told.map(func(s): return JSON.parse_string(JSON.stringify(s["scene"])))
	await _load(list[0])
	v.prop_ids = v.scene_props()
	var ms := 0
	for i in range(1, list.size()):
		var t := Time.get_ticks_msec()
		v.apply_data(list[i - 1], list[i])
		ms = maxi(ms, Time.get_ticks_msec() - t)
		await _wait(1)
	await _wait(3)
	var a := await _all()
	await _load(list[-1])
	_compare("a player after %d changes against a fresh load" % (list.size() - 1), await _all(), a)
	print("players: %s, %d ms at most" % ["all good" if bad == was else "wrong", ms])


# The same but for the last decimals (what is saved is rounded). rough: areas of the ground,
# which come out a little differently where it is cut into other triangles.
var number := RegEx.create_from_string("-?\\d+\\.?\\d*(e-?\\d+)?")

func _near(x: String, y: String, rough: bool) -> bool:
	if number.sub(x, "#", true) != number.sub(y, "#", true):
		return false
	var p := number.search_all(x)
	var q := number.search_all(y)
	for i in p.size():
		var m := float(p[i].get_string())
		var n := float(q[i].get_string())
		var dot := p[i].get_string().find(".")
		var area := dot >= 0 and p[i].get_string().length() - dot == 2  # (one decimal: _mesh_hash)
		if absf(m - n) > (maxf(2.0, absf(m) * 0.01) if rough else (maxf(0.11, absf(m) * 0.01) if area else 0.03)):
			return false
	return true


func _mesh_hash(mesh: Mesh, i: int):
	var k := [mesh, i]
	if not _hashes.has(k):
		_hashes[k] = "%.1f %.2v %.2v" % [(_area_of(mesh, i) if mesh is PrimitiveMesh or (mesh is ArrayMesh and mesh.surface_get_primitive_type(i) == Mesh.PRIMITIVE_TRIANGLES) else 0.0), mesh.get_aabb().position, mesh.get_aabb().end]
	return _hashes[k]
