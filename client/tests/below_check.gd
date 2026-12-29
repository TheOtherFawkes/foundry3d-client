extends "res://tests/ground_check.gd"
# Building below 0: the GM's tools there, saving and loading, and walking down and up again, for players and creatures:
#   godot --headless --path client res://tests/below_check.tscn
# SHOTS=<folder> (under xvfb-run, --rendering-method gl_compatibility) takes a picture from inside.


func _level(y: float) -> void:
	dm.builder.level_spin.value = y
	await _wait(3)


func _build() -> void:
	var v = dm.view
	await _level(-3.0)
	ok("the build level goes below 0", is_equal_approx(v.edit_level, -3.0), v.edit_level)
	ok("Hide above hides the ground there", not v._ground_root.visible)
	await _tool("room")
	_look("planks")
	await _drag(Vector2(-4, -4), Vector2(4, 4))
	ok("a room", v.rooms.size() == 1 and is_equal_approx(v.rooms[0]["y"], -3.0), v.rooms)
	await _tool("walls")
	await _drag(Vector2(-4, -2), Vector2(-1, -2))
	ok("a wall", v.lines.size() == 1 and is_equal_approx(v.lines[0]["y"], -3.0), v.lines)
	await _tool("floor")
	dm.floor_mode_list.select(2)
	_look("marble")
	await _drag(Vector2(-3, 2), Vector2(-2, 3))
	ok("laid floor", v.grounds.any(func(g): return is_equal_approx(g["y"], -3.0)), v.grounds)
	dm._on_prop_picked("table")
	await _wait(2)
	await _drag(Vector2(-3, -3), Vector2(-3, -3))
	ok("an object", v.props.size() == 1 and is_equal_approx(v.props.values()[0]["y"], -3.0) and not v.props.values()[0].get("t", false), v.props)
	await _tool("light")
	await _drag(Vector2(-3, 1), Vector2(-3, 1))
	ok("a light", v.lights.size() == 1 and v.lights[0]["y"] < 0.0, v.lights)
	await _tool("checkpoint")
	await _drag(Vector2(-3, 3), Vector2(-3, 3))
	ok("a checkpoint", dm.checkpoints.size() == 1 and is_equal_approx(dm.checkpoints[0]["y"], -3.0), dm.checkpoints)
	await _tool("spawn")
	await _drag(Vector2(-3, 3), Vector2(-3, 3))
	ok("the spawn point", v.spawn != null and is_equal_approx(v.spawn.y, -3.0), v.spawn)
	await _level(-1.0)
	dm._on_prop_picked("crate")
	await _wait(2)
	await _drag(Vector2(10, 10), Vector2(10, 10))
	ok("an object at exactly -1", v.props.size() == 2 and is_equal_approx(v.props.values()[-1]["y"], -1.0), v.props)
	await _level(0.0)
	ok("back at 0 the ground is there", v._ground_root.visible)
	await _tool("stairs")
	dm.builder.ramp_climb.value = -3.0
	await _drag(Vector2(3.5, 0), Vector2(-2.5, 0))
	ok("stairs down", v.ramps.size() == 1 and is_equal_approx(v.ramps[0]["y0"], 0.0) and is_equal_approx(v.ramps[0]["y1"], -3.0), v.ramps)


func _saved() -> void:
	var v = dm.view
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	data = JSON.parse_string(JSON.stringify(v.to_data()))
	await v.load_data(data)
	await _wait(5)
	var again: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	ok("saved and loaded: the same", JSON.stringify(again) == JSON.stringify(data), dm._scene_diff(data, again))
	ok("the object at -1 is still there, and not on the ground", v.props.values().any(func(p): return is_equal_approx(p["y"], -1.0) and not p.get("t", false)), v.props)


func _check() -> void:
	await _build()
	await _saved()
	await _walk()
	await _picture()


func _walk() -> void:
	var v = dm.view
	var ways = load("res://tests/ways_check.gd").new()
	var top := Vector3(6, 0, 0)
	var low := Vector3(-3.5, -3, 1.5)
	var down: Array = [Vector3(3.5, 0, 0), Vector3(-2.5, -3, 0), low]
	var got = ways._on_foot(v, top, down)
	ok("a player walks down the stairs", got == null, got)
	got = ways._on_foot(v, low, [Vector3(-2.5, -3, 0), Vector3(3.5, 0, 0), top])
	ok("and up again", got == null, got)
	got = ways._on_foot(v, Vector3(-6, 0, 3), [Vector3(0, 0, 3), Vector3(6, 0, 3)])
	ok("over the cellar one walks on the ground", got == null and absf(v.ground_at(Vector2(0, 3), 0.0)) < 0.01, [got, v.ground_at(Vector2(0, 3), 0.0)])
	ok("in it one stands on its floor", absf(v.ground_at(Vector2(0, 3), -3.0) + 3.0) < 0.01 and absf(m._follow_ground(Vector2(0, 3), -3.0, 0.02) + 3.0) < 0.01, v.ground_at(Vector2(0, 3), -3.0))
	ways.free()
	var pf = load("res://pathfind.gd").new(v)
	ok("there is a map for creatures", await pf.ready(get_tree()))
	var way: Dictionary = pf.find(top, low)
	ok("a creature finds the way down", way["reached"] and absf(way["points"][-1].y + 3.0) < 0.1, way)
	way = pf.find(low, top)
	ok("and up", way["reached"] and absf(way["points"][-1].y) < 0.1, way)
	way = pf.find(Vector3(-6, 0, 3), Vector3(6, 0, 3))
	ok("and over the cellar on the ground", way["reached"] and way["points"].all(func(p): return absf(p.y) < 0.1), way)


func _picture() -> void:
	if OS.get_environment("SHOTS") == "": return
	var v = dm.view
	v.show_levels(INF)
	var cam := Camera3D.new()
	add_child(cam)
	cam.fov = 75.0
	cam.look_at_from_position(Vector3(-3.4, -1.6, 3.4), Vector3(1.5, -2.2, -1.5))
	cam.make_current()
	await _wait(30)
	get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS").path_join("below_inside.png"))
	cam.look_at_from_position(Vector3(9, 5, 7), Vector3(0, -1, 0))
	await _wait(30)
	get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS").path_join("below_above.png"))
