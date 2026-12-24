extends "res://tests/place_check.gd"
# Bodies, cameras and objects on uneven ground (footing.gd), with the real mouse path:
#   xvfb-run -a godot --audio-driver Dummy --rendering-method gl_compatibility --path client res://tests/feet_check.tscn
# SHOTS=<folder> also takes pictures. (Hands and _is: place_check.gd.)

const Gen := preload("res://dungeon_gen.gd")
const CAVE := {"kind": "cave", "rooms": 8, "size": 9.0, "vary": 0.4, "height": 3.5, "hall_len": 5.0, "hall_w": 2.5, "levels": 1, "clutter": 1.0,
		"round": 1.0, "rough": 1.0, "doors": 0.0, "roofs": true, "floor": "dirt", "wall": "rock", "theme": "cave", "seed": 4}
const HALL := {"format": 1, "rooms": [{"p": [[-10, -10], [10, -10], [10, 10], [-10, 10]], "h": 3.0, "b": [1.0, 1.5]}]}
const MID := Vector2(960, 540)


func _ready() -> void:
	get_window().size = Vector2i(1920, 1080)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	await _player()
	m.queue_free()
	await _wait(10)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	await _surface()
	await _objects()
	await _changes()
	await _hills()
	await _scatter()
	await _old_scene()
	await _generated()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


# Straight down on what is really drawn there.
func _seen(x: float, z: float, from := 3.0) -> float:
	var hit: Dictionary = v.surface_hit(Vector3(x, from, z), Vector3.DOWN)
	return -9.0 if hit.is_empty() else float(hit["position"].y)


func _lump(at: Vector2, r: float, up: float) -> void:
	v.terrain.begin()
	v.terrain.brush(at, r, up)
	v.rebuild_terrain()


# ---------------- On a player's screen ----------------

func _player() -> void:
	v = m.view
	_msg({"type": "joined", "character": {"name": "Mike", "hp": 5, "maxHp": 5, "abilities": {}}, "position": {"x": 0, "z": 0}, "world": "check"})
	await v.load_data(HALL)
	m.load_state = ""
	m.load_name = "hall"
	m._show_only(null)
	await _wait(20)
	m.token.position = Vector3(-7, 0, 0)
	m.token.rotation.y = -PI / 2.0
	_msg({"type": "positions", "scene": "hall", "playersScene": "hall", "players": [{"userId": "p2", "name": "Ann", "x": -7, "y": 0, "z": -2, "rot": -1.57}],
			"enemies": [{"id": "e1", "name": "Rat", "type": "skeleton-minion", "model": "", "lk": "", "x": -7, "y": 0, "z": 2, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false, "h": 50}]})
	await _wait(60)
	_msg({"type": "enemy-path", "id": "e1", "points": [[-7, 2, 0], [6, 2, 0]], "speed": 4.0})
	var e := InputEventKey.new()
	e.physical_keycode = KEY_W
	e.keycode = KEY_W
	e.pressed = true
	Input.parse_input_event(e)
	var cam := []
	var worst := 0.0
	var steps := []
	var sunk := []
	var last: float = m.camera.position.y
	var t := 0.0
	var fed := 0
	while t < 3.0:
		await _wait(1)
		t += get_process_delta_time()
		if t > fed * 0.2:  # what Ann's game sends
			var pts := []
			for k in 2:
				pts.append([-7.0 + (fed * 2 + k) * 0.4, -2.0, -1.57, 0.0])
			_msg({"type": "path", "userId": "p2", "points": pts})
			fed += 1
		cam.append(m.camera.position.y)
		steps.append(absf(m.camera.position.y - last))
		last = m.camera.position.y
		if t < 0.5:
			continue
		for id in [["others", "p2"], ["enemies", "e1"]]:
			var n: Node3D = m.get(id[0])[id[1]]["node"]
			var feet: float = n.ground.global_position.y
			sunk.append(feet - v.footing.top(v.shapes[0], Vector2(n.position.x, n.position.z)))
	e = e.duplicate()
	e.pressed = false
	Input.parse_input_event(e)
	print("       walked to x %.1f; camera between %.3f and %.3f, longest step %.4f" % [m.token.position.x, cam.min(), cam.max(), steps.max()])
	_is("we walked", m.token.position.x > 0.0)
	_is("the camera doesn't shake over bumps", cam.max() - cam.min() < 0.005)
	print("       feet over the ground while walking: %.3f to %.3f (%d looks)" % [sunk.min(), sunk.max(), sunk.size()])
	_is("walking feet are on the bumps", sunk.min() > -0.06 and sunk.max() < 0.06)
	await get_tree().create_timer(1.0).timeout
	for id in [["others", "p2"], ["enemies", "e1"]]:
		var n: Node3D = m.get(id[0])[id[1]]["node"]
		_is("%s stands on what is drawn" % id[0], absf(n.ground.global_position.y - _seen(n.position.x, n.position.z, 0.45)) < 0.005)
		_is("its own height is the level", n.position.y == 0.0)
	_is("our own body's shadow stands on the bumps", absf(m.my_shadow.ground.global_position.y - v.footing.top(v.shapes[0], Vector2(m.token.position.x, m.token.position.z))) < 0.01)
	m.link.user_id = "me"
	_msg({"type": "turn-state", "active": true, "turnId": 1, "round": 1, "current": {"kind": "player", "userId": m.link.user_id, "name": "Mike"},
			"order": [{"userId": m.link.user_id, "name": "Mike"}], "allowance": 3.0, "attacked": false})
	m.look_pitch = -0.6
	await _wait(5)
	_is("our turn's ring shows", m.move_ring != null and m.move_ring.visible)
	await _shot("player")
	m.look_pitch = 0.0
	_msg({"type": "turn-state", "active": false})
	var ann: Node3D = m.others["p2"]["node"]
	m.set_process(false)
	m.camera.look_at_from_position(ann.position + Vector3(1.6, 0.55, 1.2), ann.position + Vector3(0, 0.4, 0))
	await _shot("other")
	m.set_process(true)
	# From the bumps out onto a hill and over it.
	await v.load_data({"format": 1})
	await _wait(10)
	for i in 40:
		_lump(Vector2(-4 + i * 0.45, 0.3 * (i % 3)), 0.6, 0.12 * (i % 4))
	m.token.position = Vector3(-7, 0, 0)
	await _wait(30)
	e = e.duplicate()
	e.pressed = true
	Input.parse_input_event(e)
	cam = []
	var own := []
	t = 0.0
	while t < 3.0:
		await _wait(1)
		t += get_process_delta_time()
		cam.append(Vector2(m.token.position.x, m.camera.position.y))
		own.append(Vector2(m.token.position.x, m.token.position.y))
	e = e.duplicate()
	e.pressed = false
	Input.parse_input_event(e)
	print("       over small hills: ups and downs of the ground %.2f, of the camera %.2f" % [_ups(own), _ups(cam)])
	_is("over small hills the camera is much calmer than the ground", _ups(cam) < _ups(own) * 0.5)


func _ups(list: Array) -> float:
	var sum := 0.0
	for i in range(1, list.size()):
		sum += absf(list[i].y - list[i - 1].y)
	return sum


# ---------------- On the GM's screen ----------------

func _open(data: Dictionary, level := 0.0) -> void:
	await v.load_data(data)
	v.edit_level = level
	v.show_levels(level)
	dm._undo_forget()
	dm.focus = Vector3.ZERO
	dm.zoom = 6.0
	dm._update_camera()
	await _wait(10)


# What footing.gd says is what a ray meets, everywhere.
func _surface() -> void:
	for w in [["bumpy hall", HALL], ["cave", Gen.generate(Gen.clean(CAVE.merged({"clutter": 0.0}, true)))["scene"]],
			["town", Gen.generate(Gen.clean({"kind": "town", "rooms": 6, "clutter": 0.0, "hills": 2.0, "hill_size": 12.0, "seed": 4}))["scene"]]]:
		await _open(w[1], 0.0)
		v.show_levels(INF)
		var off := []
		var took := 0
		var n := 0
		var box: Rect2 = v.shapes.map(func(sh): return v._shape_box(sh)).reduce(func(a, b): return a.merge(b)).grow(4.0)
		for i in 4000:
			var p := box.position + Vector2(randf(), randf()) * box.size
			var y: float = v.terrain_y(p)
			if v.wall_clearance(p, y) < (0.3 if v.Rooms.inside(v.shapes, p) else 2.0):  # (rough walls bulge outwards)
				continue
			var began := Time.get_ticks_usec()
			var up: float = v.footing.foot(p, y)
			took += Time.get_ticks_usec() - began
			n += 1
			if v.on_ramp:
				continue
			off.append(absf(_seen(p.x, p.y, v.ground_at(p, y) + 0.45) - y - up))
		off.sort()
		print("       %s: feet differ from what is drawn by %.4f at most (99%%: %.4f); %.1f us each" % [w[0], off[-1], off[off.size() * 99 / 100], float(took) / n])
		_is("%s: feet are where the ground is drawn" % w[0], off[off.size() * 99 / 100] < 0.005)


func _place(kind: String, at: Vector2, size := 1.0, turns := 0.0) -> Dictionary:
	dm._on_prop_picked(kind)
	dm.prop_size.value = size
	dm.prop_rot = turns
	var had: Array = v.props.keys()
	await _click(at)
	var new: Array = v.props.keys().filter(func(k): return not k in had)
	return {} if new.is_empty() else v.props[new[0]].merged({"id": new[0]})


func _objects() -> void:
	await _open(HALL)
	dm.free_place = false
	var spec := {}
	var bench: Dictionary = await _place("table", MID, 2.0)
	_is("a big table is placed", not bench.is_empty())
	var ups := []
	for i in 400:
		var q := Vector2(randf_range(-1, 1), randf_range(-1, 1)) * Vector2(v.footing.bounds("table").size.x, v.footing.bounds("table").size.z)
		ups.append(v.footing.top(v.shapes[0], Vector2(bench["x"], bench["z"]) + q))
	var mean: float = ups.reduce(func(a, b): return a + b) / ups.size()
	print("       big table: at %.3f, the ground under it %.3f to %.3f, on average %.3f" % [bench["h"], ups.min(), ups.max(), mean])
	_is("it stands level", bench["rx"] == 0.0 and bench["rz"] == 0.0)
	_is("at the ground's average height", absf(bench["h"] - mean) < 0.03)
	var leaning := 0
	var fits := []
	for i in 12:
		var o: Dictionary = await _place("skull" if v.Props.KINDS.has("skull") else "chest", MID + Vector2(-500 + i * 90, 260), 0.35, i * 0.5)
		if o.is_empty():
			continue
		leaning += 1 if absf(o["rx"]) + absf(o["rz"]) > 0.01 else 0
		_is_quiet("small %d faces the way it was turned" % i, absf(wrapf(o["rot"] - i * 0.5, -PI, PI)) < 0.001)
		fits.append(absf(o["h"] - v.footing.top(v.shapes[0], Vector2(o["x"], o["z"]))))
	print("       small chests: %d of 12 lean, at most %.3f off the ground under their middle" % [leaning, fits.max()])
	_is("small ones lean with the ground", leaning >= 9)
	_is("and lie on it", fits.max() < 0.04)
	await _shot("objects")
	# Tilted and level by hand.
	var id: int = bench["id"]
	v.footing.set_sit(id, 2)
	_is("told to, the big one leans too", absf(v.props[id]["rx"]) + absf(v.props[id]["rz"]) > 0.001)
	var data: Dictionary = v.to_data()
	await _open(JSON.parse_string(JSON.stringify(data)))
	_same("saved and loaded: the same", v.to_data(), data)
	id = v.props.keys()[0]
	v.footing.set_sit(id, 0)
	_is("back to automatic: level again", v.props[id]["rx"] == 0.0 and not v.props[id].has("sit"))
	# Dragged with Select.
	dm._set_tool("select")
	await _wait(5)
	var from: Vector2 = dm.camera.unproject_position(Vector3(v.props[id]["x"], v.props[id]["h"] + 0.8, v.props[id]["z"]))
	await _click(from)
	_is("Select picks it", dm.builder.sel.size() == 1 and dm.builder.sel[0]["t"] == "prop")
	var x: float = v.props[id]["x"]
	dm.builder._take_snapshot(dm.builder.sel)
	dm.builder._move_by(Vector2(2.3, 1.1), 0.0, Vector2.ZERO)
	_is("moved, it stands on the ground there", v.footing.rests(id) and v.props[id]["x"] != x and v.props[id]["h"] == v.footing._seat_of(v.props[id])["h"])
	# What floats, or was tilted by hand, keeps that.
	v.set_prop_h(id, 1.5)
	dm.builder.last_move = []
	dm.builder._take_snapshot(dm.builder.sel)
	dm.builder._move_by(Vector2(-1.0, 0.0), 0.0, Vector2.ZERO)
	_is("what floats goes on floating", v.props[id]["h"] == 1.5)
	# Laid down by a script.
	v.set_world_props([["barrel", 3.0, 3.0, 0.0, 1.0, -1, 0, -1, 0.0]])
	var w: Array = v.props.values().filter(func(o): return o.has("world"))
	_is("PLACE puts things on the bumps", w.size() == 1 and absf(w[0]["h"] - v.footing.top(v.shapes[0], Vector2(3, 3))) < 0.08)


func _same(what: String, a: Dictionary, b: Dictionary) -> void:
	var one: Dictionary = JSON.parse_string(JSON.stringify(a))
	var two: Dictionary = JSON.parse_string(JSON.stringify(b))
	_is(what, one["props"] == two["props"])
	for i in mini(one["props"].size(), two["props"].size()):
		if one["props"][i] != two["props"][i]:
			print("       ", one["props"][i], "\n   not ", two["props"][i])
			break


func _is_quiet(what: String, ok: bool) -> void:
	if not ok:
		_is(what, false)


# The floor under them is changed, or they are copied with what hangs on them.
func _changes() -> void:
	var plain := HALL.duplicate(true)
	plain["rooms"][0]["b"] = [0.0, 1.5]
	plain["props"] = [["chest", 5.0, 5.0, 0.0, 0.4, -1, 0, 8]]  # an older one, on the bare level
	await _open(JSON.parse_string(JSON.stringify(plain)))
	var chest: Dictionary = await _place("chest", MID, 0.4)
	_is("on a smooth floor it lies flat", chest["h"] == 0.03 and chest["rx"] == 0.0)
	await _wait(20)
	var before: Dictionary = v.to_data()
	dm._undo_forget()
	dm.undo_mark("Roughness")
	v.rooms[0]["b"] = [0.8, 1.5]
	v.request_rebuild()
	dm.undo_commit()
	var id: int = chest["id"]
	var on := func(i: int) -> float: return v.props[i].get("h", 0.0) - v.footing.top(v.shapes[0], Vector2(v.props[i]["x"], v.props[i]["z"]))
	_is("the floor was made rough: it lies on the bumps (%.3f)" % on.call(id), absf(on.call(id)) < 0.04 and v.props[id]["h"] > 0.05)
	_is("the older one does too", absf(on.call(v.props.keys()[0])) < 0.05)
	await _wait(90)
	_is("that is one step", dm.undo_stack.size() == 1)
	await dm.undo_step(false)
	await _wait(5)
	_same("undone: as before", v.to_data(), before)
	await dm.undo_step(true)
	await _wait(5)
	_is("redone: on the bumps again", absf(on.call(id)) < 0.04)
	# Building something beside it moves nothing.
	var had: Dictionary = v.to_data()
	v.add_line(Vector2(-8, -2), Vector2(8, -2), 2.0, {}, [0.0, 1.0], "")
	v.build_now()
	_same("a wall is built beside them: nothing moves", v.to_data(), had)
	# A copy with what is attached.
	var kid: int = v.add_prop("barrel", v.props[id]["x"], v.props[id]["z"], 0.0, 0.2)
	v.set_prop_h(kid, v.props[id]["h"] + 0.3)
	v.attach_prop(kid, id)
	dm._set_tool("select")
	dm.builder._add_sel({"t": "prop", "i": id})
	var was: float = v.props[kid]["h"] - v.props[id]["h"]
	var ids: Array = v.props.keys()
	dm.builder.duplicate_selection(Vector2(2.3, 3.1))
	var new: Array = v.props.keys().filter(func(k): return not k in ids)
	_is("both are copied", new.size() == 2)
	if new.size() == 2:
		var top: int = new.filter(func(k): return v.props[k]["kind"] == "barrel")[0]
		var low: int = new.filter(func(k): return v.props[k]["kind"] != "barrel")[0]
		_is("the copy stands on the bumps, what is on it comes along", absf(on.call(low)) < 0.05 and absf(v.props[top]["h"] - v.props[low]["h"] - was) < 0.06)


func _hills() -> void:
	await _open({"format": 1})
	dm._on_prop_picked("chest")
	_lump(Vector2(0, 0), 4.0, 1.2)
	await _wait(10)
	var o: Dictionary = await _place("chest", MID + Vector2(230, 0), 0.6)
	_is("a chest on a slope leans", absf(o["rx"]) + absf(o["rz"]) > 0.05)
	var up := Basis.from_euler(Vector3(o["rx"], o["rot"], o["rz"])).y
	_is("as the slope does (%.1f degrees off)" % rad_to_deg(up.angle_to(v.terrain.normal_at(o["x"], o["z"]))), up.angle_to(v.terrain.normal_at(o["x"], o["z"])) < 0.1)
	var tree: Dictionary = await _place("tree", MID + Vector2(-230, 0), 1.0)
	_is("a tree there stands upright", tree["rx"] == 0.0 and tree["rz"] == 0.0)
	await _shot("hill")
	# Shaping the ground under them.
	var at := Vector2(o["x"], o["z"])
	v.footing.note(Rect2(at, Vector2.ZERO).grow(4.0))
	_lump(at + Vector2(0.8, 0.8), 2.0, 0.6)
	v.footing.shaped()
	var c: Dictionary = v.props[o["id"]]
	var now := Basis.from_euler(Vector3(c["rx"], c["rot"], c["rz"])).y
	_is("the ground was shaped: it leans the new way", now.angle_to(up) > 0.02 and now.angle_to(v.terrain.normal_at(o["x"], o["z"])) < 0.15)


func _scatter() -> void:
	for level in [HALL, {"format": 1}]:
		await _open(level)
		dm.zoom = 14.0
		dm._update_camera()
		if not level.has("rooms"):
			_lump(Vector2(0, 0), 5.0, 1.5)
			await _wait(5)
		dm._on_prop_picked("mushrooms")
		dm.prop_size.value = 0.5
		dm.scatter_check.button_pressed = true
		dm.brush_spin.value = 6.0
		dm.scatter.density.value = 40.0
		await _click(MID)
		var hidden := 0
		for o in v.props.values():
			var on = v.footing.what(Vector2(o["x"], o["z"]), 0.0, true)
			var box: AABB = v.footing.bounds(o["kind"])
			if float(o["y"]) + float(o["h"]) + box.end.y * float(o["size"]) * 0.5 < v.footing.top(on, Vector2(o["x"], o["z"])):
				hidden += 1
		_is("scattered: %d, none of them in the ground (%d)" % [v.props.size(), hidden], v.props.size() > 10 and hidden == 0)
		await _shot("scatter_" + ("hall" if level.has("rooms") else "hill"))
		dm.scatter_check.button_pressed = false
		dm.prop_size.value = 1.0


# A scene made before: nothing in it moves by itself.
func _old_scene() -> void:
	var old := HALL.duplicate(true)
	old["props"] = [["table", 1.0, 1.0, 0.5, 1.0, -1, 0, 7], ["chest", -2.0, 1.0, 0.0, 0.5, -1, 0, 8, -1.0, "", -1, 0.3, 0.2, 0.1]]
	await _open(JSON.parse_string(JSON.stringify(old)))
	var a: Array = v.props.values()
	_is("objects of an older scene stay as they are", a[0].get("h", 0.0) == 0.0)
	_is("tilted ones too", a[1]["h"] == 0.3 and a[1]["rx"] == 0.2)
	var id: int = v.props.keys()[0]
	v.footing.keep(id, func(): v.move_prop(id, 2.0, 2.0))
	_is("until they are moved", v.props[id].get("h", 0.0) > 0.03)
	id = v.props.keys()[1]
	v.footing.keep(id, func(): v.move_prop(id, 2.0, -2.0))
	_is("(not what was placed by hand in the air)", v.props[id]["h"] == 0.3 and v.props[id]["rx"] == 0.2)


func _generated() -> void:
	var data: Dictionary = Gen.generate(Gen.clean(CAVE))["scene"]
	v.Footing.mark_new(data)
	await _open(JSON.parse_string(JSON.stringify(data)))
	var on_it := 0
	var all := 0
	for o in v.props.values():
		if v.Footing.stands(o["kind"]) and not v.Props.is_stone(o["kind"]):
			all += 1
			on_it += 1 if o["h"] > 0.02 else 0
	_is("a generated cave's %d objects stand on its bumps (%d)" % [all, on_it], all > 5 and on_it > all * 0.95)
	_is("nothing is left to do", v.props.values().all(func(o): return not o.has("sit")))
	var one: Dictionary = v.to_data()
	await _open(JSON.parse_string(JSON.stringify(data)))
	_same("everybody gets the same", v.to_data(), one)
	await _open(JSON.parse_string(JSON.stringify(one)))
	_same("saved: it stays so", v.to_data(), one)


func _shot(title: String) -> void:
	var dir := OS.get_environment("SHOTS")
	if dir != "":
		await _wait(20)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(dir.path_join("feet_" + title + ".png"))
