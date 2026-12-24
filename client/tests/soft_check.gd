extends "res://tests/ground_check.gd"
# Checks soft edges and masks: the Soft edges setting, the Smooth edges tool on ground,
# floors and walls, both kinds of mask, the eyedropper, undo, saving, and what players get:
#   godot --headless --path client res://tests/soft_check.tscn


# Is the edge soft there?
func soft(x: float, z: float) -> bool:
	return dm.view.soft.any(func(s): return s["k"] == "" and Rooms.inside([s], Vector2(x, z)))


# Is a band drawn there, by the ground's tiles or a floor's?
func band(x: float, z: float) -> bool:
	var fx = dm.view.soft_fx
	return ([fx.ground] + fx.floors).any(func(s): return s.tiles.values().any(func(t):
		return is_instance_valid(t.node) and t.node.visible and Array(t.spots).any(func(p): return p.distance_to(Vector2(x, z)) < 0.36)))


const Rooms := preload("res://rooms.gd")


# What the band shows at its point nearest to there: a texture's id, "mix" where two show, "" = no band.
func shows(x: float, z: float) -> String:
	var fx = dm.view.soft_fx
	var best := 0.36
	var out := ""
	for s in [fx.ground] + fx.floors:
		for t in s.tiles.values():
			for i in t.spots.size():
				var d: float = t.spots[i].distance_to(Vector2(x, z))
				if d >= best:
					continue
				best = d
				out = ""
				for l in t.layers:
					if not i in l[2]:
						continue
					var key: String = str(fx._mats.find_key(l[0])).rsplit("|", true, 2)[0]
					var full := 1.0 if l[0].render_priority < -126 else clampf(l[1][i].x / maxf(l[1][i].y, 0.0001) + 0.5, 0.0, 1.0)
					if full > 0.999:
						out = str(fx.specs.get(key, {}).get("t", ""))
					elif full > 0.001:
						out = "mix"
	return out


func _wall_at(p: Vector2) -> int:
	for i in dm.view.wall_parts.size():
		var w: Dictionary = dm.view.wall_parts[i]
		if Geometry2D.get_closest_point_to_segment(p, w["a"], w["b"]).distance_to(p) < 0.02:
			return i
	return -1


func _same(a, b) -> bool:
	a = JSON.parse_string(JSON.stringify(a))
	b = JSON.parse_string(JSON.stringify(b))
	for k in a.keys() + b.keys():  # (lighting: an older word for the same)
		if not k in ["lighting", "mask"] and JSON.stringify(a.get(k)) != JSON.stringify(b.get(k)):
			print("  differs: ", k, " ", a.get(k), " / ", b.get(k))
			return false
	return true


func _joints_soft() -> int:
	return dm.view.soft_fx.find_joints().filter(func(j): return j["w"] > 0.0).size()


func _check() -> void:
	var v = dm.view
	var g = dm.ground_tools
	var s = dm.smoother
	var mask = s.mask
	ok("off in the beginning", not s.soft_check.button_pressed and not mask.on() and not v.to_data().has("soft"))
	await _tool("floor")
	dm.floor_mode_list.select(2)
	g.snap_check.button_pressed = true
	_look("dirt")
	await _drag(Vector2(-5, -5), Vector2(5, 5))
	ok("laid without it: sharp", v.soft.is_empty() and v.soft_fx.ground.tiles.is_empty())
	var plain := JSON.stringify(v.to_data())
	# The tool.
	await _tool("smooth")
	ok("its settings show", s.width_row.is_visible_in_tree() and mask.is_visible_in_tree() and dm.brush_row.visible and not s.soft_check.visible)
	g.snap_check.button_pressed = false
	g.shape_list.select(0)
	dm.brush_spin.value = 1.5
	await _drag(Vector2(-3, 5), Vector2(1, 5))
	ok("Smooth edges, brush", soft(-1, 5) and band(-1, 5) and not soft(4, 5) and not band(4.5, 5) and not soft(0, 0), [v.soft.size(), v.soft_fx.ground.tiles.size()])
	await _drag(Vector2(-3, 5), Vector2(-1.5, 5), MOUSE_BUTTON_RIGHT)
	ok("the right button makes them sharp", not soft(-2, 5) and not band(-2.6, 5) and soft(0.5, 5) and band(0.5, 5), [soft(-2, 5), band(-2.6, 5), soft(0.5, 5), band(0.5, 5)])
	await dm.undo_step(false)
	ok("undo", soft(-2, 5) and band(-2, 5))
	await dm.undo_step(false)
	await _wait(3)
	ok("undo to nothing", JSON.stringify(v.to_data()) == plain and v.soft_fx.ground.tiles.is_empty())
	await dm.undo_step(true)
	ok("redo", soft(-1, 5) and band(-1, 5))
	s.reach_list.select(1)
	await _drag(Vector2(0, 0), Vector2(0, 0))
	ok("whole patch", band(5, 0) and band(-5, 0) and band(0, -5) and not band(0, 0))
	# Laying with Soft edges.
	await _tool("floor")
	dm.floor_mode_list.select(0)
	s.soft_check.button_pressed = true
	dm.brush_spin.value = 1
	_look("stone")
	await _drag(Vector2(-8, 0), Vector2(8, 0))
	ok("a soft path", at(0, 0) == "stone" and soft(7, 0.5) and band(0, 0.5) and band(7, 0.5))
	s.soft_check.button_pressed = false
	_look("sand")
	await _drag(Vector2(0, -8), Vector2(0, 8))
	ok("a sharp one across it", at(0, 6) == "sand" and not soft(0.5, 0) and not soft(-0.5, 0) and not soft(0.5, 6) and soft(3, 0.5), [soft(.5, 0), soft(3, .5)])
	await dm.undo_step(false)
	ok("undone", soft(0, 0.5) and band(0, 0.5) and at(0, 6) == "grass")
	# Saved, loaded, and what players get.
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	await _wait(3)
	ok("saved and loaded", _same(v.to_data(), data), dm._scene_diff(data, v.to_data()))
	ok("... and drawn", band(5, 3) and band(7, 0.5))
	await v.load_data(JSON.parse_string(plain))
	await _wait(2)
	ok("without: none", v.soft_fx.ground.tiles.is_empty())
	v.apply_data(JSON.parse_string(plain), data)
	await _wait(3)
	ok("a player shows the change", band(5, 3) and band(7, 0.5) and _same(v.to_data(), data))
	# Shaping the terrain moves the band along.
	v.terrain.begin()
	v.terrain.brush(Vector2(5, 3), 2.0, 1.0)
	v.rebuild_terrain()
	var t = v.soft_fx.ground.tiles.values().filter(func(q): return Array(q.spots).any(func(p): return p.distance_to(Vector2(5, 3)) < 0.3))[0]
	var high := 0.0
	for i in t.spots.size():
		if t.spots[i].distance_to(Vector2(5, 3)) < 0.3:
			high = t.verts[i].y
	ok("the band lies on the hills", high > 0.5, high)
	await v.load_data(data)
	dm._undo_forget()
	# Masks.
	await _tool("floor")
	mask.mode.select(2)
	mask._refresh()
	ok("a mask with nothing chosen does nothing", not mask.on() and mask.rows.visible)
	mask.pick_button.button_pressed = true
	await _drag(Vector2(3, 3), Vector2(3, 3))
	ok("eyedropper", mask.chosen == ["dirt"] and mask.picking() and at(3, 3) == "dirt", mask.chosen)
	await _drag(Vector2(7, 7), Vector2(7, 7))
	await _drag(Vector2(7, 7), Vector2(7, 7))
	ok("... and out again", mask.chosen == ["dirt"], mask.chosen)
	mask.stop_picking()
	dm.floor_mode_list.select(2)
	g.snap_check.button_pressed = true
	_look("moss")
	s.soft_check.button_pressed = true
	await _drag(Vector2(1, 1), Vector2(9, 9))
	ok("Never: dirt stays, the rest changes", at(3, 3) == "dirt" and at(7, 7) == "moss" and at(8.5, 2) == "moss" and at(6, 0) != "moss", [at(3, 3), at(7, 7)])
	ok("... and fades beside the dirt, not into it", shows(4.8, 3) == "dirt" and shows(5.2, 3) == "mix" and soft(9, 5), [shows(4.8, 3), shows(5.2, 3), soft(9, 5)])
	await dm.undo_step(false)
	mask.mode.select(1)
	mask._refresh()
	await _drag(Vector2(1, 1), Vector2(9, 9))
	ok("Only: just the dirt changes", at(3, 3) == "moss" and at(7, 7) == "grass" and at(0, 0) == "stone", [at(3, 3), at(7, 7)])
	g.does_list.select(1)
	await _drag(Vector2(-9, -9), Vector2(9, 9))
	ok("erasing keeps to it too", at(-3, -3) == "grass" and at(3, 3) == "moss" and at(0, 0) == "stone", [at(-3, -3), at(3, 3), at(0, 0)])
	g.does_list.select(0)
	await dm.undo_step(false)
	await dm.undo_step(false)
	ok("undone", _same(v.to_data(), data))
	# The mask belongs to the scene.
	var masked: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(JSON.parse_string(plain))
	ok("a scene without a mask", not mask.on() and mask.chosen.is_empty() and not v.to_data().has("mask"), [mask.mode.selected, mask.chosen])
	await v.load_data(masked)
	ok("the mask is saved and loaded", mask.mode.selected == 1 and mask.chosen == ["dirt"], [mask.mode.selected, mask.chosen])
	dm._undo_forget()
	mask.mode.select(2)
	mask.mode.item_selected.emit(2)
	mask._add("moss")
	await dm.undo_step(false)
	ok("undo in the mask", mask.mode.selected == 2 and mask.chosen == ["dirt"], [mask.mode.selected, mask.chosen])
	await dm.undo_step(false)
	ok("... and once more", mask.mode.selected == 1 and mask.chosen == ["dirt"], [mask.mode.selected, mask.chosen])
	await _tool("smooth")
	s.reach_list.select(2)
	await _drag(Vector2(0, 7), Vector2(0, 7), MOUSE_BUTTON_RIGHT)
	mask.mode.select(0)
	mask._refresh()
	ok("Only, whole scene, sharp: edges of dirt", not soft(5, 3) and soft(7.5, 0.5), [soft(5, 3), soft(7.5, .5)])
	await _drag(Vector2(0, 7), Vector2(0, 7), MOUSE_BUTTON_RIGHT)
	ok("whole scene, sharp", v.soft.is_empty() and v.soft_fx.ground.tiles.is_empty(), [v.soft, v.grounds.map(func(a): return v.Areas.bbox(a["outer"]))])
	await _drag(Vector2(0, 7), Vector2(0, 7))
	ok("whole scene, soft", band(5, 3) and band(7.5, 0.5) and band(-5, -3))
	await _drag(Vector2(0, 7), Vector2(0, 7), MOUSE_BUTTON_RIGHT)
	for m in [[2, "grass"], [1, "dirt"]]:
		mask.chosen = [m[1]]
		mask.mode.select(m[0])
		mask._refresh()
		await _drag(Vector2(0, 7), Vector2(0, 7))
		await _wait(5)
		ok("smooth, mask %d: the grass stays whole" % m[0], shows(5.2, 3) == "grass" and shows(4.8, 3) == "mix", [shows(5.2, 3), shows(4.8, 3)])
	ok("... saved and kept by a player", v.to_data()["soft"].any(func(z): return z.has("mask")))
	mask.mode.select(0)
	mask.chosen = []
	mask._refresh()
	# A room: its floor and its walls.
	await v.load_data({"format": 1, "floors": [], "walls": []})
	dm._undo_forget()
	v.add_room(Rooms.rect(Vector2(-4, -4), Vector2(4, 4)), false, false, _spec("planks"), _spec("plaster"), {})
	await _wait(3)
	await _tool("floor")
	_look("dirt")
	s.soft_check.button_pressed = true
	await _drag(Vector2(-2, -2), Vector2(2, 2))
	ok("on a room's floor", at(0, 0) == "dirt" and band(2, 0) and v.soft_fx.floors.size() == 1, [at(0, 0), v.soft_fx.floors.size()])
	var i := _wall_at(Vector2(0, -4))
	s.rules("paint", func(): v.paint_part_face(i, 0, _spec("bricks"), 2.0, 4.0))
	await _wait(3)
	ok("a painted piece of wall fades", _joints_soft() == 2 and v.soft_fx._walls.size() == 2, [_joints_soft(), v.soft_fx._walls.size()])
	data = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	await _wait(3)
	data["soft"].append({"p": [[0, 0], [1, 0], [1, 1]], "y": 0, "w": 0.25})
	FileAccess.open("user://soft.json", FileAccess.WRITE).store_string(JSON.stringify(data))  # (for a look at what bot.js cleanScene keeps)
	data["soft"].pop_back()
	ok("saved and loaded", _same(v.to_data(), data) and _joints_soft() == 2 and band(2, 0), dm._scene_diff(data, v.to_data()))
	i = _wall_at(Vector2(-1, -4))
	var target := {"part": i, "face": 0, "kit": -1, "point": Vector3(-2, 1, -4)}
	ok("the brush finds the edge", s.joints(target, true).size() == 1 and s.joints(target, false).size() == 2, [s.joints(target, true).size(), s.joints(target, false).size()])
	s.set_joints(s.joints(target, true), 0.0)
	await _wait(3)
	ok("one wall edge sharp", _joints_soft() == 1 and v.soft_fx._walls.size() == 1, _joints_soft())
	s.set_joints(v.soft_fx.find_joints(), 0.5)
	await _wait(3)
	ok("all soft", _joints_soft() == 2, _joints_soft())
	s.set_joints(v.soft_fx.find_joints(), 0.0)
	await _wait(3)
	ok("all sharp: nothing is saved", _joints_soft() == 0 and not JSON.stringify(v.to_data()["pieces"]).contains("\"s\""))
	mask.chosen = ["bricks"]
	mask.mode.select(2)
	mask._refresh()
	s.rules("paint", func():
		v.paint_all_walls(_spec("moss"))
		v.paint_all_floors(_spec("stone")))
	await _wait(3)
	ok("mask, all walls: bricks stay", v.soft_fx.look(_wall_at(Vector2(-1, -4)), 0)["t"] == "bricks" and v.soft_fx.look(_wall_at(Vector2(-4, 0)), 0)["t"] == "moss" and at(0, 0) == "stone")
	s.rules("paint", func(): v.paint_part_face(_wall_at(Vector2(2, -4)), 0, _spec("wood")))
	await _wait(3)
	var beside: Array = v.soft_fx.find_joints().filter(func(j): return j["w"] > 0.0)
	ok("... and the wood fades beside them, not into them", beside.size() == 1 and beside[0]["only"] >= 0 and beside[0]["sides"][beside[0]["only"]]["spec"]["t"] == "wood", beside.map(func(j): return j["only"]))
	data = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	await _wait(3)
	ok("... also after loading", _same(v.to_data(), data) and v.soft_fx.find_joints().filter(func(j): return j["w"] > 0.0 and j["only"] >= 0).size() == 1)
	mask.mode.select(0)
	mask._refresh()
