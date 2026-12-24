extends "res://tests/ground_check.gd"
# Checks which wall sections targeting and attacks get through (Sight, scene JSON "vb"): by type
# and by setting, that walking stays as the type says, and that it is saved, undone and sent:
#   godot --headless --path client res://tests/sight_check.tscn

const THROUGH := {"wall": false, "none": true, "window": true, "glass": false, "force": false, "phantom": true, "invisible": true}
const WALK := ["none", "phantom"]


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	var v = dm.view
	var lines := []
	var pieces := []
	var types: Array = THROUGH.keys()
	for i in types.size():
		lines.append({"a": [0, i * 6], "b": [0, i * 6 + 4], "h": 2.5, "w": -1, "bump": [0, 0], "g": 0})
		pieces.append({"a": [0, i * 6], "b": [0, i * 6 + 4], "t": types[i], "f": [-1, -1, -1, -1, -1, -1], "y": 0})
	await v.load_data({"format": 1, "lines": lines, "pieces": pieces, "spawn": [-5, 0, 0]})
	await _wait(3)
	for set_to in [-1, 0, 1]:
		for i in types.size():
			v.set_piece_pass([[Vector2(0, i * 6), Vector2(0, i * 6 + 4), 0.0]], "vb", set_to)
		await _wait(2)
		var wrong := _wrong(v, types, set_to)
		ok("Sight " + ["as its type", "passes", "blocked"][set_to + 1], wrong.is_empty(), ", ".join(wrong))
		var data = JSON.parse_string(JSON.stringify(v.to_data()))
		await v.load_data(data)
		await _wait(2)
		wrong = _wrong(v, types, set_to)
		ok("... saved and loaded", wrong.is_empty(), ", ".join(wrong))
	# The dropdown, and undo.
	for i in types.size():
		v.set_piece_pass([[Vector2(0, i * 6), Vector2(0, i * 6 + 4), 0.0]], "vb", -1)
	await _wait(2)
	for wp in v.wall_parts:
		if wp["t"] == "invisible":
			dm.builder.sel = [dm.builder._seg_entry(wp)]
	dm.builder._sync_controls()
	var o: OptionButton = dm.builder.pass_opts["vb"]
	var z := types.find("invisible") * 6 + 2
	dm.undo_mark("Sight")
	o.select(2)
	o.item_selected.emit(2)
	dm.undo_commit()
	await _wait(2)
	ok("the dropdown blocks it", v.blocks_line(Vector3(-1, 0, z), Vector3(1, 0, z)), "")
	dm.undo_step(false)
	await _wait(3)
	ok("Undo lets it through again", not v.blocks_line(Vector3(-1, 0, z), Vector3(1, 0, z)), "")
	dm.undo_step(true)
	await _wait(3)
	ok("Redo blocks it", v.blocks_line(Vector3(-1, 0, z), Vector3(1, 0, z)), "")
	# Over a wall that is lower than the line, and beside it.
	ok("beside a wall", not v.blocks_line(Vector3(-1, 0, 5), Vector3(1, 0, 5)), "")
	ok("above a wall", not v.blocks_line(Vector3(-1, 3, 2), Vector3(1, 3, 2)), "")
	print("SIGHT CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _wrong(v, types: Array, set_to: int) -> Array:
	var out := []
	for i in types.size():
		var from := Vector3(-1, 0, i * 6 + 2)
		var to := Vector3(1, 0, i * 6 + 2)
		var want: bool = THROUGH[types[i]] if set_to < 0 else set_to == 0
		if v.blocks_line(from, to) == want:
			out.append("%s %s attacks" % [types[i], "stops" if want else "lets through"])
		var walked: bool = v.slide_move(from, to - from, 0.25).distance_to(to) < 0.1
		if walked != (types[i] in WALK):
			out.append("%s %s walking" % [types[i], "lets through" if walked else "stops"])
	return out

