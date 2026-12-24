extends "res://tests/join_check.gd"
# Checks the later kinds of soft edges (soft_joins.gd): the outside edge of roofs, stairs, door
# leaves, objects on objects, and Soft edges while building:
#   godot --headless --path client res://tests/edges_check.tscn
# SHOTS=<folder> under xvfb-run takes pictures.

const HOUSE := {"format": 1, "sky": {"k": "day"}, "textures": [
		{"t": "planks", "s": 1, "r": 0, "c": "ffffff"}, {"t": "bricks", "s": 1, "r": 0, "c": "ffffff"},
		{"t": "plaster", "s": 1, "r": 0, "c": "ffffff"}, {"t": "rock", "s": 1, "r": 0, "c": "ffffff"}, {"t": "moss", "s": 1, "r": 0, "c": "ffffff"}],
	"rooms": [
		{"p": [[-3, -3], [3, -3], [3, 3], [-3, 3]], "cut": 0, "roof": 1, "f": 0, "w": 1, "r": 4, "h": 2, "b": [0, 1], "g": 0, "y": 0},
		{"p": [[8, -3], [14, -3], [14, 3], [8, 3]], "cut": 0, "roof": 1, "f": 0, "w": 3, "r": 4, "h": 2, "b": [0.3, 1], "g": 0, "y": 0, "st": "plain"},
		{"p": [[-3, -14], [3, -14], [3, -8], [-3, -8]], "cut": 0, "roof": 1, "f": 0, "w": 1, "r": 4, "h": 2, "b": [0, 1], "g": 0, "y": 0, "st": "kit:plaster.brick.frame.on.flat.wood.1.wideflat.none.post.on"},
		{"p": [[-3, 8], [3, 8], [3, 14], [-3, 14]], "cut": 0, "roof": 0, "f": 0, "w": 1, "r": 4, "h": 2, "b": [0, 1], "g": 0, "y": 2}],
	"doors": [[0, 3, 1, 0, "", 0], [3, 0, 2, 0, "", 0], [0, -8, 1, 0, "", 0], [3, -11, 2, 0, "", 0]],
	"ramps": [{"a": [0, 4], "b": [0, 8], "w": 1.5, "y0": 0, "y1": 2, "k": "stairs", "s": 1, "fill": 1}, {"a": [-7, 0], "b": [-6, 0], "w": 1, "y0": 0, "y1": 2, "k": "spiral", "s": 1, "fill": 0}],
	"props": [["table", -7, -5, 0, 1, -1], ["crate", -7, -5, 0.3, 0.6, 3, 0, -1, 0, "", -1, 0.75], ["crate", -9, -5, 0, 1, -1]]}


func _check() -> void:
	v = dm.view
	await _tool("smooth")
	await v.load_data(JSON.parse_string(JSON.stringify(HOUSE)))
	await settle()
	var table: float = v.footing.bounds("table").end.y
	var ids: Array = v.props.keys()
	v.set_prop_h(ids[1], table)
	await _wait(2)
	await use([], 0.5, "eave")
	ok("roof outside: over the wall, its top, and the wall over the roof", over("wall", Vector3(-3.05, 1.9, -1)) and over("up", Vector3(-3.03, 2, -1), 0.1) and over("up", Vector3(-2.8, 2, -1), 0.15), v.soft)
	ok("... not inside", not over("wall", Vector3(-2.95, 1.9, -1), 0.05) and bands("down").is_empty())
	ok("... the rough room", over("up", Vector3(7.7, 2.01, 0), 0.1))
	await use([], 0.5, "foot")
	var on_leaf := bands("wall").filter(func(n): return n.get_parent().has_meta("swing"))
	ok("door leaves", on_leaf.size() >= 8, on_leaf.size())
	await use([], 0.5, "stairs")
	ok("stairs", over("prop", Vector3(0, 0.1, 4)) and over("prop", Vector3(0, 2, 7.9)) and over("prop", Vector3(-7, 0.1, 0), 0.6), bands("prop").size())
	await use([], 0.12, "prop")
	ok("an object on an object", over("prop", Vector3(-7, table + 0.05, -5), 0.4), [table, bands("prop").size()])
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	FileAccess.open("user://edges.json", FileAccess.WRITE).store_string(JSON.stringify(data))
	for x in [["house", Vector3(3, 1, 3), 0.6, 0.6, 5], ["roof", Vector3(3, 2, 3), 0.6, 0.7, 2.5], ["cave_roof", Vector3(8, 2, 3), -0.6, 0.6, 3],
			["kit", Vector3(3, 1, -8), 0.6, 0.5, 5], ["door", Vector3(0, 0.6, 3), 0.1, 0.25, 2], ["hidden", Vector3(3, 0.6, 0), 1.5, 0.3, 2.5], ["stairs", Vector3(0, 0.6, 5), 0.9, 0.5, 3.5],
			["top", Vector3(0, 2, 8), -0.4, 0.7, 2.5], ["crates", Vector3(-7, 0.8, -5), 0.4, 0.5, 1.6]]:
		v.show_roofs(true)
		await look(x[0], x[1], x[2], x[3], x[4])
	var count: int = v.soft_fx.joins._recs.size()
	await v.load_data(data)
	await settle()
	ok("saved and loaded", _same(v.to_data(), data) and v.soft_fx.joins._recs.size() == count, [count, v.soft_fx.joins._recs.size()])
	await use([], 0.0)
	ok("all sharp", v.soft.is_empty() and v.soft_fx.joins._recs.is_empty() and not JSON.stringify(v.to_data()["ramps"]).contains("se"), v.soft_fx.joins._recs.keys())
	# Building with the mouse, Soft edges on.
	await v.load_data({"format": 1, "sky": {"k": "day"}})
	dm.cam_pitch = 1.5
	dm.focus = Vector3.ZERO
	dm.zoom = 20
	dm._update_camera()
	dm.smoother.soft_check.button_pressed = false
	await _tool("room")
	ok("Room: the setting shows, the mask doesn't", dm.smoother.soft_check.is_visible_in_tree() and not dm.smoother.mask.is_visible_in_tree())
	await _drag(Vector2(-8, -3), Vector2(-4, 1))
	ok("off: sharp", v.rooms.size() == 1 and v.soft.is_empty(), v.rooms.size())
	dm.smoother.soft_check.button_pressed = true
	dm.smoother.width.value = 0.6
	await _drag(Vector2(0, -3), Vector2(4, 1))
	await settle()
	ok("a room", v.rooms.size() == 2 and not bands("wall").is_empty() and v.soft.all(func(z): return z["bb"].position.x > -2 if z.has("bb") else true), v.soft.size())
	await _tool("walls")
	await _drag(Vector2(0, 5), Vector2(4, 5))
	await settle()
	ok("a wall", v.lines.size() == 1 and over("wall", Vector3(2, 0.1, 5)))
	await _tool("stairs")
	await _drag(Vector2(-6, 4), Vector2(-6, 7))
	await settle()
	ok("stairs drawn", v.ramps.size() == 1 and v.ramps[0].has("se") and not bands("prop").is_empty(), v.ramps)
	dm.undo_step(false)
	await _wait(20)
	dm.undo_step(false)
	await _wait(20)
	await settle()
	ok("undo", v.lines.is_empty() and v.rooms.size() == 2 and not over("wall", Vector3(2, 0.1, 5), 0.2), [v.lines.size(), v.rooms.size(), v.ramps.size()])
