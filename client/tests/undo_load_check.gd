extends "res://tests/ground_check.gd"
# One Ctrl+Z takes back exactly the last step and nothing else: right after a scene was opened, opened anew or
# joined, and while a building, a map or a big step back is still being built (load_data takes many frames):
# It also stops them with Esc: then the scene is what it was before.
#   godot --headless --path client res://tests/undo_load_check.tscn

var v
var ended := 0
const Gen := preload("res://dungeon_gen.gd")


func _world(props: int, storeys: int) -> Dictionary:
	var rooms: Array = []
	for y in storeys:
		for i in 4:
			rooms.append({
				"p": [[20 + i * 6, 20], [26 + i * 6, 20], [26 + i * 6, 28], [20 + i * 6, 28]],
				"cut": 0, "roof": 0, "f": 0, "w": 1, "r": 1, "h": 3,
				"b": [0, 1], "g": 0, "y": y * 3
			})
	var list: Array = []
	for i in props:
		list.append(["crate", -90 + (i % 60) * 3, -90 + (i / 60) * 3, 0.0, 1.0, -1])
	return {
		"format": 1,
		"sky": {"k": "day"},
		"textures": [
			{"t": "planks", "s": 1, "r": 0, "c": "ffffff"},
			{"t": "bricks", "s": 1, "r": 0, "c": "ffffff"},
			{"t": "moss", "s": 1, "r": 0, "c": "ffffff"},
			{"t": "dirt", "s": 1, "r": 0, "c": "ffffff"}
		],
		"base": 2,
		"rooms": rooms,
		"grounds": [{"p": [[-100, -100], [100, -100], [100, 100], [-100, 100]], "f": 3, "y": 0, "u": 1}],
		"props": list
	}


func _house(each := 40) -> Dictionary:
	var rooms: Array = []
	var list: Array = []
	for y in 8:
		rooms.append({
			"p": [[-4, -4], [4, -4], [4, 4], [-4, 4]],
			"cut": 0, "roof": 0, "f": 0, "w": 0, "r": 0, "h": 3,
			"b": [0, 1], "g": 0, "y": y * 3
		})
		for i in each:
			list.append(["crate", -3.5 + (i % 8), -3 + (i / 8) % 6, 0.0, 0.5, -1, 0, i, y * 3])
	return {
		"textures": [{"t": "plaster", "s": 1, "r": 0, "c": "ffffff"}],
		"rooms": rooms,
		"lines": [],
		"doors": [],
		"props": list
	}


func _open(data: Dictionary) -> void:
	await dm.on_message({"type": "scene", "name": "world", "scene": data, "logic": {}})
	await _wait(5)


func _over() -> void:
	for i in 3:
		while v.scene_loading or dm.generator._reading:
			await _wait(1)
		await _wait(5)


func _same(what: String, was: Dictionary) -> void:
	var now: Dictionary = dm._snapshot()
	var other: Dictionary = dm._scene_diff(was["scene"], now["scene"])
	ok(what, dm._same_state(now, was), "%d rooms, %d objects, it was %d, %d; other: %s%s" % [now["scene"]["rooms"].size(), now["scene"]["props"].size(), was["scene"]["rooms"].size(), was["scene"]["props"].size(),
			str(other).left(600), "" if now["logic"] == was["logic"] else " logic"])


func _step(x: float) -> void:
	dm.undo_mark("Place object")
	v.add_prop("table", x, 5.0, 0.0, 1.0)
	dm.undo_commit()
	await _wait(3)


func _click(p: Vector2) -> void:
	_at(p)
	await _wait(1)
	_press(p, MOUSE_BUTTON_LEFT, true)
	await _wait(2)
	_press(p, MOUSE_BUTTON_LEFT, false)
	await _wait(1)


func _opened() -> void:
	await _open(_world(3000, 8))
	var a: Dictionary = dm._snapshot()
	await dm.undo_step(false)
	await _over()
	_same("undo right after opening changes nothing", a)
	await _step(3.0)
	var b: Dictionary = dm._snapshot()
	await dm.undo_step(false)
	_same("undo takes the object back", a)
	await dm.undo_step(true)
	_same("redo puts it there again", b)
	v.set_sky({"k": "dusk"})
	var c: Dictionary = dm._snapshot()
	await dm.undo_step(false)
	_same("a change without a step of its own is one step", b)
	await dm.undo_step(true)
	_same("and redo brings it", c)
	dm.reload_keep = {"name": "world", "undo": dm.undo_stack.duplicate(), "redo": [], "state": dm._snapshot(), "level": 0.0, "focus": dm.focus}
	await _open(c["scene"].duplicate(true))
	_same("opened anew it is the same", c)
	await dm.undo_step(false)
	_same("undo after opening it anew", b)
	ended += 1


func _building() -> void:
	await _open(_world(3000, 8))
	var a: Dictionary = dm._snapshot()
	dm.start_stamp(_house())
	await _click(Vector2.ZERO)
	ok("the building is still going up", v.scene_loading)
	await _over()
	var b: Dictionary = dm._snapshot()
	ok("the building stands", b["scene"]["rooms"].size() == a["scene"]["rooms"].size() + 8 and b["scene"]["props"].size() == a["scene"]["props"].size() + 320, b["scene"]["props"].size())
	await dm.undo_step(false)
	await _over()
	_same("undo takes only the building", a)
	await dm.undo_step(true)
	await _over()
	_same("redo puts it there again", b)
	await dm.undo_step(false)
	await _over()
	# Then undo while it is still going up.
	await _click(Vector2.ZERO)
	while v.scene_loading and v.props.size() < 100:
		await _wait(1)
	ok("the objects are still going up", v.scene_loading and v.rooms.size() > 0, v.props.size())
	dm.undo_step(false)
	await _over()
	_same("undo while the building goes up takes only the building", a)
	# Then two clicks, one right after the other.
	await _click(Vector2.ZERO)
	await _click(Vector2(0, -20))
	await _over()
	ok("two buildings stand", v.rooms.size() == a["scene"]["rooms"].size() + 16 and v.props.size() == a["scene"]["props"].size() + 640, [v.rooms.size(), v.props.size()])
	await dm.undo_step(false)
	await _over()
	ok("undo takes the second one", v.rooms.size() == a["scene"]["rooms"].size() + 8, v.rooms.size())
	await dm.undo_step(false)
	await _over()
	_same("and then the first", a)
	dm._stop_stamp()
	ended += 1


func _small() -> void:
	await _open(_world(3, 1))
	var a: Dictionary = dm._snapshot()
	dm.start_stamp(_house(500))
	await _click(Vector2.ZERO)
	while v.scene_loading and v.props.size() < 300:
		await _wait(1)
	ok("a building with many objects is still going up", v.scene_loading and v.rooms.size() > 1, v.props.size())
	dm.undo_step(false)
	await _over()
	_same("undo meanwhile leaves none of its objects and takes no ground", a)
	dm._stop_stamp()
	ended += 1


func _map() -> void:
	await _open(_world(3000, 8))
	v.set_sky({"k": "dusk"})
	dm._undo_forget()
	var a: Dictionary = dm._snapshot()
	var g = dm.generator
	g._apply(Gen.clean({"kind": "rooms", "rooms": 60, "size": 8.0, "vary": 0.4, "height": 4.0, "levels": 2, "clutter": 1.0, "doors": 0.8, "roofs": true, "floor": "tiles", "wall": "bricks", "theme": "castle"}))
	g._seed.value = 4
	g._generate()
	await _loading()
	await _click(Vector2.ZERO)
	await _over()
	var b: Dictionary = dm._snapshot()
	ok("the map stands", b["scene"]["rooms"].size() > 40, b["scene"]["rooms"].size())
	await dm.undo_step(false)
	await _over()
	_same("undo takes only the map", a)
	dm.undo_step(true)
	await _loading()
	await _click(Vector2.ZERO)
	await _over()
	_same("redo with a click meanwhile", b)
	await _step(3.0)
	var c: Dictionary = dm._snapshot()
	await dm.undo_step(false)
	await _over()
	_same("and the next undo takes only the last step", b)
	await dm.undo_step(true)
	await _over()
	_same("which redo brings back", c)
	dm.undo_step(false)
	dm.undo_step(false)
	await _over()
	_same("two quick undos are two steps back", a)
	var sky := str(v.sky)
	g._generate()
	await _loading()
	g._seed.value = 5
	g._generate()
	await _over()
	ok("two quick maps keep the scene's sky", str(v.sky) == sky, v.sky)
	await dm.undo_step(false)
	await _over()
	await dm.undo_step(false)
	await _over()
	_same("and two undos take both", a)
	ended += 1


func _loading() -> void:
	while dm.generator._reading:  # a map is being made first
		await _wait(1)
	for i in 600:
		if v.scene_loading:
			return
		else:
			await _wait(1)
	ok("a scene is being built", false)


func _joined() -> void:
	await _open(_world(100, 2))
	await _step(3.0)
	dm.deactivate()
	v.clear()
	dm.activate("GM")
	await _wait(5)
	var a: Dictionary = dm._snapshot()
	await dm.undo_step(false)
	await _over()
	_same("undo after joining anew brings nothing of the last scene", a)
	ended += 1


func _played() -> void:
	await _open(_world(100, 2))
	dm.undo_mark("Move")
	v.add_prop("table", 1.0, 5.0, 0.0, 1.0)
	dm.suspend()
	await _wait(2)
	dm.resume()
	await _wait(2)
	var b: Dictionary = dm._snapshot()
	await _step(3.0)
	await dm.undo_step(false)
	_same("undo after Play as takes only the last step", b)
	ended += 1


func _many() -> void:
	await _open(_world(10, 1))
	var kept: Dictionary = {}
	for i in dm.UNDO_MAX + 5:
		if i == 5:
			kept = dm._snapshot()
		dm.undo_mark("Place object")
		v.add_prop("table", 0.1 * i, 5.0, 0.0, 1.0)
		dm.undo_commit()
	ok("as many steps as are kept", dm.undo_stack.size() == dm.UNDO_MAX, dm.undo_stack.size())
	for i in dm.UNDO_MAX:
		await dm.undo_step(false)
	_same("undo to the oldest step that is kept", kept)
	await dm.undo_step(false)
	_same("and no further", kept)
	ended += 1


func _esc() -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = down
		Input.parse_input_event(e)
	await _wait(2)


func _land(across: float, trees: float) -> void:
	dm.generator._apply(Gen.PRESETS["Forest"].merged({"land": across, "trees": trees}, true))


func _stopped() -> void:
	await _open(_world(3000, 8))
	var a: Dictionary = dm._snapshot()
	var g = dm.generator
	# A building.
	dm.start_stamp(_house())
	await _click(Vector2.ZERO)
	while v.scene_loading and v.props.size() < 100:
		await _wait(1)
	ok("a building is going up", v.scene_loading)
	await _esc()
	await _over()
	_same("Esc while a building goes up: as before it", a)
	ok("and no step of it is left", dm.undo_stack.is_empty(), dm.undo_stack.size())
	dm._stop_stamp()
	# A large map while it is being made: the game goes on, and Esc ends it soon.
	_land(400.0, 1.0)
	g._generate()
	var longest := 0
	var last := Time.get_ticks_msec()
	for i in 100:
		await _wait(1)
		longest = maxi(longest, Time.get_ticks_msec() - last)
		last = Time.get_ticks_msec()
	ok("a large map is being made", g._reading and not v.scene_loading)
	ok("the picture goes on meanwhile", longest < 1000, longest)
	await _esc()
	last = Time.get_ticks_msec()
	await _over()
	ok("Esc ends it soon", Time.get_ticks_msec() - last < 3000, Time.get_ticks_msec() - last)
	_same("Esc while a map is made: as before it", a)
	# Another Generate takes the place of the one that is being made.
	g._generate()
	await _wait(20)
	_land(60.0, 4.0)
	g._generate()
	await _over()
	var b: Dictionary = dm._snapshot()
	ok("only the small map was made", v.props.size() > 50 and v.props.size() < 1500 and dm.undo_stack.size() == 1, [v.props.size(), dm.undo_stack.size()])
	# A big undo and a big redo.
	dm.undo_step(false)
	await _loading()
	await _esc()
	await _over()
	_same("Esc during an undo: as before it", b)
	await dm.undo_step(false)
	await _over()
	_same("and the undo can be taken again", a)
	dm.undo_step(true)
	await _loading()
	await _esc()
	await _over()
	_same("Esc during a redo: as before it", a)
	await dm.undo_step(true)
	await _over()
	_same("and the redo can be taken again", b)
	await dm.undo_step(false)
	await _over()
	# While the map is being built, and at once another one.
	_land(300.0, 2.0)
	g._generate()
	await _loading()
	await _wait(10)
	await _esc()
	_land(60.0, 4.0)
	g._generate()
	await _over()
	ok("a small map right after stopping a large one", v.props.size() > 50 and v.props.size() < 1500, v.props.size())
	await dm.undo_step(false)
	await _over()
	_same("and undo takes it back", a)
	# Save as while something is being built takes all of it.
	_land(60.0, 4.0)
	g._generate()
	await _loading()
	dm._save_named("later")
	await _over()
	var now: Dictionary = dm._snapshot()
	ok("Save as takes the whole scene", dm.save_pending_state.get("scene", {}).get("props", []).size() == now["scene"]["props"].size() and now["scene"]["props"].size() > 50, dm.save_pending_state.get("scene", {}).get("props", []).size())
	dm.save_pending = ""
	ended += 1


func _saved_late() -> void:
	# Another scene is opened while the save still waits: it isn't saved under the first one's name.
	await _open(_world(3000, 8))
	dm.start_stamp(_house())
	await _click(Vector2.ZERO)
	ok("a building is going up before the save", v.scene_loading)
	dm.save_pending = ""
	dm._save_named("first")
	await _open(_world(3, 1))
	await _over()
	ok("the other scene isn't saved under the first one's name", dm.save_pending == "", dm.save_pending)
	# The GM only stops the build: the scene as it was before is saved.
	await _open(_world(100, 2))
	dm.start_stamp(_house())
	await _click(Vector2.ZERO)
	ok("a building is going up again", v.scene_loading)
	dm._save_named("second")
	await _esc()
	await _over()
	ok("after Esc the scene is saved as it was", dm.save_pending == "second" and dm.save_pending_state["scene"]["props"].size() == 100, dm.save_pending)
	dm.save_pending = ""
	dm._stop_stamp()
	ended += 1


func _check() -> void:
	v = dm.view
	await _opened()
	await _building()
	await _small()
	await _map()
	await _joined()
	await _played()
	await _many()
	await _stopped()
	await _saved_late()
	ok("every part ran to its end", ended == 9, ended)  # (a script error stops one)
