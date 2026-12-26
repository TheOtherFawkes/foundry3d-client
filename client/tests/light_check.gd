extends "res://tests/ground_check.gd"
# Checks the three light levels of the rules (scene_fx.gd light_at): each light's own bright and dim
# range, what stops light, and what Selection says:
#   godot --headless --path client res://tests/light_check.tscn

const NAMES := ["darkness", "low light", "fully lit"]


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	var v = dm.view
	var room := [[-12, -12], [12, -12], [12, 12], [-12, 12]]
	var scene := {"format": 1, "rooms": [{"p": room, "h": 3.0}, {"p": room, "h": 3.0, "y": 3.0}],
		"lines": [{"a": [-4, 2], "b": [4, 2], "h": 3.0, "w": -1, "bump": [0, 0], "g": 0}],
		"doors": [[3, 2, 1, 0, "Gate", 0]],
		"lights": [{"x": 0, "z": 0, "y": 0, "b": 2.0, "d": 6.0, "c": "ffcc88"}, {"x": -10, "z": -10, "y": 0, "b": 0.0, "d": 3.0, "c": "ffcc88"}],
		"lighting": {"on": 1, "amb": 0}}
	await v.load_data(scene)
	await _wait(5)
	_lit("beside the torch", Vector3(1, 0, 0), 2)
	_lit("in its dim range", Vector3(4, 0, 0), 1)
	_lit("beyond it", Vector3(9, 0, 0), 0)
	_lit("beside a lamp that only gives dim light", Vector3(-9, 0, -10), 1)
	v.lights.append({"x": 8.0, "z": 0.0, "y": 0.0, "b": 2.0, "d": 6.0, "c": "ffcc88", "neg": 0})
	v.fx.dirty = true
	_lit("in the dim range of two torches", Vector3(4, 0, 0), 1)
	v.lights.pop_back()
	v.fx.dirty = true
	_lit("behind a wall", Vector3(0, 0, 3), 0)
	_lit("around the wall's end, still behind it", Vector3(-3, 0, 3.5), 0)
	_lit("on the floor above", Vector3(0, 3, 0), 0)
	_lit("behind the shut door", Vector3(3.8, 0, 3), 0)
	v.door_open[v.door_key(0)] = true
	v.fx.dirty = true
	_lit("behind the open door", Vector3(3.8, 0, 3), 1)
	for base in [[5, 0], [30, 1], [80, 2]]:
		v.lighting["amb"] = base[0]
		v.fx.dirty = true
		_lit("no light, Base light %d %%" % base[0], Vector3(9, 0, 9), base[1])
	v.lighting = {"on": 0, "amb": 0}
	v.fx.dirty = true
	_lit("without lighting", Vector3(9, 0, 9), 2)
	v.lighting = {"on": 1, "amb": 0}
	v.fx.dirty = true
	# What Selection says.
	dm.loaded_scene = "hall"
	dm.shown_scene = "hall"
	dm._mark_saved()
	dm._set_edit_mode(false)
	var list := []
	for i in 3:
		list.append({"id": "abc"[i], "name": "Rat %d" % i, "type": "skeleton-minion", "x": [1.0, 4.0, 9.0][i], "z": 0.0, "hp": 4, "maxHp": 4})
	_msg({"type": "positions", "scene": "hall", "playersScene": "hall", "players": [], "enemies": list})
	m.panels.open_window("dm.selection")
	await _wait(10)
	for i in 3:
		dm._set_selection(["abc"[i]])
		await _wait(5)
		ok("Selection: " + dm.light_label.text, dm.light_label.is_visible_in_tree() and dm.light_label.text == "Light: " + NAMES[2 - i], "")
	dm._set_selection(["a", "b", "c"])
	await _wait(5)
	ok("Selection: " + dm.light_label.text, dm.light_label.text == "Light: 1 fully lit, 1 low light, 1 darkness", "")
	print("LIGHT CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _lit(what: String, p: Vector3, want: int) -> void:
	var got: int = dm.view.fx.light_at(p)
	ok("%s: %s" % [what, NAMES[got]], got == want, "should be " + NAMES[want])
