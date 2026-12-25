extends "res://tests/ground_check.gd"
# Checks where creatures are put at random (Fill the scene, Place at random) and with the mouse: on the floor
# that is there, also in houses that stand on a hill, never below it.
#   godot --headless --path client res://tests/stand_check.tscn [-- --file=<a scene's .json>]

func _check() -> void:
	var v = dm.view
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--file="):
			await v.load_data(JSON.parse_string(FileAccess.get_file_as_string(a.get_slice("=", 1))))
			await _wait(5)
			for sh in v.shapes:
				dm.focus = Vector3(sh["outer"][0].x, 0, sh["outer"][0].y)
				_all_stand("a scene of one's own, around %s" % dm.focus, 0.0)
			return
	# A house on a hill, with a floor above, and a wall in the open.
	var hs := PackedFloat32Array()
	for i in 60 * 60:
		hs.append(2.0)
	await v.load_data({"format": 1, "terrain": {"origin": [-30, -30], "cell": 1.0, "w": 60, "h": 60, "heights": Marshalls.raw_to_base64(hs.to_byte_array())}, "rooms": [{"p": [[-3, -3], [3, -3], [3, 3], [-3, 3]], "h": 2.5, "y": 2.0}, {"p": [[-3, -3], [3, -3], [3, 3], [-3, 3]], "h": 2.5, "y": 4.5}],
		"lines": [{"a": [-6, -5], "b": [6, -5], "h": 2.0, "y": 2.0}], "spawn": [0, 5, 2]})
	await _wait(5)
	dm.focus = Vector3.ZERO
	var n := _all_stand("around a house on a hill", 0.0)
	ok("in the house too, on its floor", n["in"] > 5, n)
	ok("and outside", n["out"] > 20, n)
	_all_stand("on the floor above", 4.5)
	_all_stand("on the house's own floor", 2.0)


# Everybody who would be put down there stands on the highest floor up to a storey above the build level.
func _all_stand(what: String, lv: float) -> Dictionary:
	var v = dm.view
	v.edit_level = lv
	var wrong: Array = []
	var got := {"in": 0, "out": 0}
	for c in dm.free_cells():
		var p := Vector2(c)
		var y: float = dm.floor_for(p, lv)
		var inside: bool = dm.SceneView.Rooms.inside(v._terrain_shapes(), p)
		got["in" if inside else "out"] += 1
		var least: float = maxf(v.terrain_y(p), lv) if lv < 0.01 or v._on_terrain(lv) else lv
		if absf(v.ground_at(p, y) - y) > 0.02 or y < v.terrain_y(p) - 0.02 or absf(y - least) > 0.6:
			wrong.append([c, y, v.ground_at(p, y), v.terrain_y(p)])
	ok("%s: %d places, all on a floor" % [what, got["in"] + got["out"]], wrong.is_empty() and got["in"] + got["out"] > 0, wrong.slice(0, 5))
	return got
