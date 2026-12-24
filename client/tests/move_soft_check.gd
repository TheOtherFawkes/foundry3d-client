extends "res://tests/join_check.gd"
# Soft edges go along when rooms and walls move (soft_moves.gd), and come back with undo:
#   godot --headless --path client res://tests/move_soft_check.tscn

const TWO := {"format": 1, "sky": {"k": "day"}, "textures": [
		{"t": "planks", "s": 1, "r": 0, "c": "ffffff"}, {"t": "bricks", "s": 1, "r": 0, "c": "ffffff"},
		{"t": "plaster", "s": 1, "r": 0, "c": "ffffff"}, {"t": "rock", "s": 1, "r": 0, "c": "ffffff"}, {"t": "dirt", "s": 1, "r": 0, "c": "ffffff"}],
	"rooms": [
		{"p": [[-3, -3], [3, -3], [3, 3], [-3, 3]], "cut": 0, "roof": 1, "f": 0, "w": 1, "r": 2, "h": 2, "b": [0, 1], "g": 0, "y": 0},
		{"p": [[8, -3], [14, -3], [14, 3], [8, 3]], "cut": 0, "roof": 1, "f": 4, "w": 3, "r": 2, "h": 2, "b": [0, 1], "g": 0, "y": 0}],
	"lines": [{"a": [0, -3], "b": [0, 0], "h": 2, "w": 2, "bump": [0, 1], "g": 0, "y": 0}],
	"grounds": [{"p": [[-2, 1], [-1, 1], [-1, 2], [-2, 2]], "f": 4, "y": 0, "u": 0}, {"p": [[-2, -1], [2, -1], [2, 0], [-2, 0]], "f": 3, "y": 0, "u": 1}],
	"pieces": [{"a": [-3, 3], "b": [3, 3], "t": "none", "f": [-1, -1, -1, -1, -1, -1], "y": 0}],
	"walls": []}


# How much of the bands lies on each side of the middle of r (faint ends count less): to compare.
func drawn_in(r: Rect2) -> Dictionary:
	var out := {}
	for on in ["wall", "up", "down"]:
		for n in bands(on):
			var arr: Array = n.mesh.surface_get_arrays(0)
			var pts: PackedVector3Array = n.global_transform * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			for i in range(0, pts.size(), 3):
				var c := (pts[i] + pts[i + 1] + pts[i + 2]) / 3.0
				var wide: float = (arr[Mesh.ARRAY_TEX_UV2][i].y + arr[Mesh.ARRAY_TEX_UV2][i + 1].y + arr[Mesh.ARRAY_TEX_UV2][i + 2].y) / 3.0
				if r.has_point(Vector2(c.x, c.z)):
					var key := "%s %d" % [on, roundi((Vector2(c.x, c.z) - r.get_center()).angle() / (PI / 2.0))]
					out[key] = out.get(key, 0.0) + (pts[i + 1] - pts[i]).cross(pts[i + 2] - pts[i]).length() * wide
	return out


# How different two of them are: 0 = the same, 1 = nothing in common.
func other(a: Dictionary, b: Dictionary) -> float:
	var off := 0.0
	var all := 0.0001
	for k in a.merged(b):
		off += absf(a.get(k, 0.0) - b.get(k, 0.0))
		all += a.get(k, 0.0) + b.get(k, 0.0)
	return off / all


func sum(a: Dictionary) -> float:
	return a.values().reduce(func(x, y): return x + y, 0.0)


func steps(sel: Array, by: Array, turn := 0.0, pivot := Vector2.ZERO) -> void:
	await _tool("select")
	dm.builder.sel = sel
	dm.undo_mark("Move")
	dm.builder._take_snapshot()
	for d in by:
		dm.builder._move_by(d, turn, pivot)
		await _wait(2)
	dm.undo_commit()
	await _wait(2)
	await settle()


func soft_in(r: Rect2) -> Array:
	return v.soft.filter(func(z): return v.Regions.overlap([z], [v.Regions.piece(Rooms.rect(r.position, r.end))], 0.02))


func _check() -> void:
	v = dm.view
	await _tool("smooth")
	var s = dm.smoother
	s.width.value = 0.75
	var home := Rect2(-4, -4, 8, 8)
	var next := Rect2(7, -4, 8, 8)
	for way in ["whole scene", "the room only"]:
		print("-- ", way)
		await v.load_data(JSON.parse_string(JSON.stringify(TWO)))
		await settle()
		if way == "whole scene":
			await use([], 0.5)
		else:
			s.edge_list.select(0)
			s.reach_list.select(1)
			dm.brush_spin.value = 1.5
			for p in [Vector2(-3, 0), Vector2(3, 0), Vector2(0, -3)]:
				for face in 2:
					var wall := _wall_at(p) if p.x != 0.0 else _wall_at(Vector2(1, -3))
					s.set_joints(s.joints({"kind": "room-wall", "part": wall, "face": face, "point": Vector3.ZERO}, false), 0.5)
					v.soft_fx.joins.put(s.wall_edges({"kind": "room-wall", "part": wall, "face": face, "point": Vector3.ZERO}, Vector2.ZERO), 0.5, {})
			s._patch(Vector2(2, 2), 0.5)
			await settle()
		dm._undo_forget()
		var start := JSON.stringify(v.to_data())
		var was := drawn_in(home)
		var beside := drawn_in(next)
		ok("something is soft", sum(was) > 10.0 and soft(-1, 1.5), was.size())
		var d := Vector2(-9, 12)
		await steps([{"t": "room", "i": 0}, {"t": "line", "i": 0}], [Vector2(1, 0), Vector2(-3, 5), d])
		var now := drawn_in(Rect2(home.position + d, home.size))
		ok("the room's soft edges go along", other(was, now) < 0.01, [was, now])
		ok("the paint on its floor is still soft", soft(-10, 13.5) and band(-10, 13.5))
		ok("nothing stays behind", drawn_in(home).is_empty() and soft_in(Rect2(-2.5, 0.5, 5, 2)).all(func(z): return z["k"] == "" and way == "whole scene"), [drawn_in(home).size(), soft_in(Rect2(-2.5, 0.5, 5, 2)).map(func(z): return [z["k"], z["outer"]])])
		ok("the room beside it stays as it is", other(drawn_in(next), beside) < 0.001)
		if way == "whole scene":
			ok("the road under it is still soft there", soft(0, 0) and band(0, 0))
		else:
			ok("the road is as hard as it was", not band(0, 0))
		var moved := JSON.stringify(v.to_data())
		await dm.undo_step(false)
		await settle()
		ok("undo", JSON.stringify(v.to_data()) == start and other(was, drawn_in(home)) < 0.01 and drawn_in(Rect2(home.position + d, home.size)).is_empty(), dm._scene_diff(JSON.parse_string(start), v.to_data()))
		await dm.undo_step(true)
		await settle()
		ok("redo", JSON.stringify(v.to_data()) == moved and other(was, drawn_in(Rect2(home.position + d, home.size))) < 0.01)
		# What players get.
		await v.load_data(JSON.parse_string(start))
		v.apply_data(JSON.parse_string(start), JSON.parse_string(moved))
		await settle()
		ok("players see it there", other(was, drawn_in(Rect2(home.position + d, home.size))) < 0.01 and drawn_in(home).is_empty())
		await v.load_data(JSON.parse_string(start))
		await settle()
		dm._undo_forget()
		# Back to where it was within one drag: nothing has changed.
		await steps([{"t": "room", "i": 0}, {"t": "line", "i": 0}], [Vector2(1, 0), Vector2.ZERO])
		ok("there and back changes nothing", JSON.stringify(v.to_data()["soft"]) == JSON.stringify(JSON.parse_string(start)["soft"]), dm._scene_diff(JSON.parse_string(start), v.to_data()))
		start = JSON.stringify(v.to_data())
		# The wall inside stays while the room goes.
		await steps([{"t": "room", "i": 0}], [d])
		ok("a wall that stays keeps its soft foot", over("wall", Vector3(-0.05, 0.1, -1.5)) or way != "whole scene")  # (it wasn't soft in the other)
		await dm.undo_step(false)
		await settle()
		# Turned by 90 degrees, and onto another level.
		await steps([{"t": "room", "i": 0}, {"t": "line", "i": 0}], [Vector2(0, 12)], PI / 2.0)
		ok("turned", absf(sum(drawn_in(Rect2(-4, 8, 8, 8))) / sum(was) - 1.0) < 0.01 and drawn_in(home).is_empty(), [sum(was), sum(drawn_in(Rect2(-4, 8, 8, 8)))])
		await dm.undo_step(false)
		await settle()
		await _tool("select")
		dm.builder.sel = [{"t": "room", "i": 0}]
		dm.undo_mark("Move")
		dm.builder._take_snapshot()
		dm.builder._move_by(Vector2.ZERO, 0.0, Vector2.ZERO, 3.0)
		dm.undo_commit()
		await _wait(2)
		await settle()
		ok("raised by 3 m", over("wall", Vector3(-2.95, 3.1, -1)) and over("up", Vector3(-2.8, 3.03, -1)) and over("down", Vector3(-2.8, 5, -1)), v.soft.map(func(z): return [z["k"], z["y"]]))
		await dm.undo_step(false)
		await settle()
		# One side of the room.
		await steps([{"t": "edge", "i": 0, "e": 3}], [Vector2(-1, 0), Vector2(-4, 0)])
		ok("one side moved: soft there", over("wall", Vector3(-6.95, 0.1, -1)) and over("up", Vector3(-6.8, 0.03, -1)) and over("wall", Vector3(-6.95, 1.9, -1)), v.rooms[0]["pts"])
		ok("and all along the walls that got longer", over("wall", Vector3(-5, 0.1, -2.95)) and over("wall", Vector3(-3, 0.1, -2.95)) and over("wall", Vector3(1.5, 0.1, -2.95)))
		ok("not where it was", not v.soft_fx.joins._soft_on("foot", 0.0, Vector2(-2.85, -2), Vector2(-2.85, 2)).size() > 0)
		if way == "whole scene":
			ok("in its corners too", over("wall", Vector3(-0.1, 1.2, -2.95)))
		await dm.undo_step(false)
		await settle()
		ok("undone", JSON.stringify(v.to_data()) == start and other(was, drawn_in(home)) < 0.01)
		# The numbers in Selection: another place, another size.
		var to := PackedVector2Array(Array(v.rooms[0]["pts"]).map(func(q): return q + d))
		dm._inspect_reshape(v.rooms[0], to, 0.0)
		await settle()
		ok("moved by typing", over("wall", Vector3(d.x - 2.95, 0.1, d.y - 1)) and over("wall", Vector3(d.x + 3.05, 0.1, d.y - 1)), v.rooms[0]["pts"])
		dm._inspect_reshape(v.rooms[0], PackedVector2Array(Array(to).map(func(q): return d + (q - d) * 1.5)), 0.0)
		await settle()
		ok("made bigger by typing", over("wall", Vector3(d.x - 4.45, 0.1, d.y - 1)) and over("wall", Vector3(d.x + 4.55, 0.1, d.y - 1)) and over("wall", Vector3(d.x + 1, 0.1, d.y - 4.45)), v.rooms[0]["pts"])
	# A line wall and one of its ends.
	await v.load_data(JSON.parse_string(JSON.stringify(TWO)))
	await use([], 0.5)
	await steps([{"t": "line", "i": 0}], [Vector2(-1.5, 0)])
	ok("a line wall", over("wall", Vector3(-1.55, 0.1, -1.5)) and over("wall", Vector3(-1.45, 0.1, -1.5)) and over("wall", Vector3(-1.6, 1.2, -2.95)), v.lines)
	ok("and the wall it stood at keeps its foot", over("wall", Vector3(0, 0.1, -2.95)))
	await steps([{"t": "end", "i": 0, "e": 1}], [Vector2(0, 2)])
	ok("a longer one", over("wall", Vector3(-1.55, 0.1, 1.6)) and over("wall", Vector3(-1.55, 0.1, -1.5)))
