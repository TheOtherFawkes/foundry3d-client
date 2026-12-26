extends Node
# Place surface (resting.gd, place_surface.gd) and the gizmo on laid items in Play mode, with real clicks:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/resting_check.tscn
#   SHOTS=<folder>  pictures

const Resting := preload("res://resting.gd")
const Props := preload("res://props.gd")

var m
var dm
var v
var bad := 0
var sent: Array = []


func _ready() -> void:
	seed(4)
	_sides()
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 800)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	dm.send = func(msg): sent.append(msg)
	dm.panels.open_all(false)
	await _window()
	await _placing()
	await _walls()
	await _laid()
	await _gizmo()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


# ---------------- Sides and places ----------------

func _sides() -> void:
	var box := PackedVector3Array()
	for x in [-0.5, 0.5]:
		for y in [0.0, 2.0]:
			for z in [-0.2, 0.2]:
				box.append(Vector3(x, y, z))
	var s := Resting.flat_sides(box)
	_is("a box has 6 sides", s.size() == 6 and is_equal_approx(s[0]["area"], 4.0) and absf(s[0]["n"].z) > 0.999)
	var paper := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)])
	_is("paper has 2", Resting.flat_sides(paper).size() == 2)
	var ball := SphereMesh.new()
	var t := Time.get_ticks_msec()
	var round: Array = Resting.flat_sides(ball.get_mesh_arrays()[Mesh.ARRAY_VERTEX])
	_is("a ball has many, quickly (%d ms)" % (Time.get_ticks_msec() - t), round.size() > 50 and Time.get_ticks_msec() - t < 1500)
	_is("... all of them face outwards", round.all(func(f): return f["n"].dot(f["tris"][0]) > 0.0))
	for kind in ["table", "torch", "chandelier", "banner", "chair"]:
		if not Props.KINDS.has(kind):
			continue
		for surface in Resting.SURFACES:
			var how := Resting.usual(kind, surface)
			var n := Resting.normal_of(surface)
			var out: Vector3 = Resting.frame(n) * how[0] * Resting.SIDES[Props.mount(kind)]
			_is("%s on a %s as always" % [kind, surface], out.distance_to(n) < 0.001 and how[0].determinant() > 0.99)
	for n in [Vector3.UP, Vector3.DOWN, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD, Vector3(0.7, 0.1, 0.7).normalized()]:
		var f := Resting.frame(n)
		_is("the axes of a surface facing %s" % n, f.determinant() > 0.999 and f.y.distance_to(n) < 0.001 and (absf(n.y) > 0.5 or (-f.z).y > 0.9))


# ---------------- The window ----------------

func _window() -> void:
	dm._set_tool("objects")
	dm._on_prop_picked("table")
	dm.open_place_surface("table", [])
	var w = dm.place_surface
	await _wait(10)
	await _shot("window_floor")
	var top: Dictionary = w._sides.filter(func(s): return s["n"].y > 0.99)[0]
	w.lay_on(top)
	await _wait(3)
	_is("a table on its top: feet up", (w._thing.transform.basis * Vector3.UP).y < -0.999)
	_is("... touching the floor", absf(_low(w)) < 0.002)
	await _shot("window_on_top")
	# A real click on the side one sees.
	w.show_surface("wall")
	await _wait(3)
	var at: Vector2 = w._box.size * Vector2(0.5, 0.5)
	for i in 400:
		at = w._box.size * Vector2(randf_range(0.2, 0.8), randf_range(0.2, 0.8))
		if not w.side_at(at).is_empty() and not w._gizmo._transform_gizmo_select(at, true):
			break
	var side: Dictionary = w.side_at(at)
	_is("a side is seen", not side.is_empty())
	var screen: Vector2 = w._box.global_position + Vector2(w.position) + at
	await _click(screen)
	_is("clicking it puts it on the wall", w.draft.has("wall") and (w._thing.transform.basis * side["n"]).z < -0.99)
	await _shot("window_wall")
	w._lift.value = 0.3
	_is("off the surface", absf(w.draft["wall"][1] * dm.Models.SQUARE - 0.3) < 0.01)
	# The ring: a real drag turns it.
	var before: Basis = w._now()[0]
	await _wait(3)
	var hit := false
	for r in range(40, 200, 2):
		for a in 24:
			var q: Vector2 = w._camera.unproject_position(w._hand.position) + Vector2.from_angle(a * TAU / 24.0) * r
			w._gizmo._unhandled_input(_motion(q, Vector2.ZERO, 0))
			if w._gizmo.hovering and not hit:
				hit = true
				at = q
		if hit:
			break
	_is("the gizmo is there", hit)
	screen = w._box.global_position + Vector2(w.position) + at
	for by in [Vector2(70, 50), Vector2(-50, 70)]:  # (along the ring one of the two)
		await _drag(screen, screen + by)
		if not before.is_equal_approx(w._now()[0]):
			break
	_is("pulling it changes how it lies", not before.is_equal_approx(w._now()[0]) or absf(w._now()[1] * dm.Models.SQUARE - 0.3) > 0.01)
	await _shot("window_turned")
	w.draft.erase("wall")
	w.show_surface("floor")
	w.get_ok_button().pressed.emit()
	w.hide()
	await _wait(3)
	var told := sent.filter(func(x): return x["type"] == "resting-set")
	_is("the rules bot is told", told.size() == 1 and told[0]["kind"] == "table" and told[0]["set"].keys() == ["floor"])


func _low(w) -> float:
	var low := INF
	for p in w._pts:
		low = minf(low, (w._thing.transform * p).y)
	return low


# ---------------- Objects ----------------

func _placing() -> void:
	dm.focus = Vector3.ZERO
	dm._update_camera()
	await _wait(3)
	var screen: Vector2 = dm.camera.unproject_position(Vector3(1, 0, 1))
	await _click(screen)
	var id: int = v.props.keys().back() if not v.props.is_empty() else -1
	_is("the Objects tool places it", id >= 0)
	if id < 0:
		return
	_is("... feet up, on the ground", _up(id).y < -0.99 and absf(_lowest(id)) < 0.02)
	_is("... and it knows that it stands there", v.footing.rests(id) and v.resting.status(id) == "floor")
	v.footing.keep(id, func(): v.move_prop(id, 3, 2))
	_is("moved, it still lies like that", _up(id).y < -0.99 and absf(_lowest(id)) < 0.02)
	# On top of it: attached, and laid as on a floor.
	dm._on_prop_picked("table")
	screen = dm.camera.unproject_position(v.props[id]["node"].position + Vector3.UP * 0.0 + Vector3(0, 0.05, 0))
	var data = v.to_data()
	v.apply_data(data, data, true)
	var again: Dictionary = v.to_data()
	_is("saved as it is", JSON.stringify(again) == JSON.stringify(data))
	v.props[id]["as"] = 2
	_is("an object can be a wall", v.resting.status(id) == "wall")
	var saved: Array = v.to_data()["props"]
	_is("... which is saved", saved[0].size() == 23 and saved[0][22] == 2)
	v.props[id].erase("as")
	# The picked one is laid anew when it is changed.
	dm._set_tool("select")
	dm._inspect_select(id)
	await _wait(20)
	_is("Selection has the button", dm.place_button.visible)
	await _shot("selection")
	dm.open_place_surface("table", dm._picked_kind()[1])
	var w = dm.place_surface
	w._change(Basis(Vector3.RIGHT, PI / 2.0), 0.1)
	w.get_ok_button().pressed.emit()
	w.hide()
	_is("Save lays the picked one anew", absf(_up(id).y) < 0.01 and absf(_lowest(id) - 0.1) < 0.02)
	v.footing.keep(id, func(): v.move_prop(id, 1, 1))
	_is("... and it keeps its distance when moved", absf(_lowest(id) - 0.1) < 0.02)
	dm.undo_step(false)
	await _wait(3)
	dm.undo_step(false)
	await _wait(3)


func _walls() -> void:
	v.clear()
	v.resting.on_message({"first": true, "kinds": {"table": {"wall": Resting.written(Basis(Vector3.RIGHT, PI / 2.0), 0.0)}}})
	for n in [Vector3.BACK, Vector3.LEFT, Vector3.FORWARD]:
		var pl: Dictionary = dm._lying("table", "wall", Vector3(0, 1, 0), n, 0.0, 1.0, false)
		var b := Basis.from_euler(Vector3(pl["rx"], pl["rot"], pl["rz"]))
		var near := INF
		for p in v.resting.hull("table"):
			near = minf(near, (Vector3(pl["x"], pl["y"] + pl["h"], pl["z"]) + b * p - Vector3(0, 1, 0)).dot(n))
		_is("on a wall facing %s it touches it" % n, absf(near) < 0.001)
		var id: int = v.add_prop("table", pl["x"], pl["z"], pl["rot"], 1.0, {}, 0, -1, pl["y"])
		dm._dress_prop(id, pl)
		_is("... and counts as on a wall", v.resting.status(id) == "wall")
		var hung: int = v.add_prop("chair", 0, 0, 0, 1.0)
		v.attach_prop(hung, id)
		_is("... also what is on it", v.resting.status(hung) == "wall")
	# A real click on a real wall, and one on the object that hangs there.
	v.clear()
	v.apply_data(v.to_data(), v.to_data().merged({"lines": [{"a": [-4, 0], "b": [4, 0], "h": 3.0}]}, true), true)
	await _wait(5)
	dm.focus = Vector3(0, 0, 1)
	dm.zoom = 9.0
	dm.cam_pitch = 0.5
	dm._update_camera()
	dm._set_tool("objects")
	dm._on_prop_picked("table")
	await _wait(5)
	await _click(dm.camera.unproject_position(Vector3(0, 1.2, 0.1)))
	_is("a click on a wall puts it there", v.props.size() == 1)
	if v.props.size() == 1:
		var id: int = v.props.keys()[0]
		_is("... with its top down the wall, as it was set", _up(id).y < -0.99)
		_is("... as on a wall (%s, %s)" % [v.resting.status(id), v.props[id].get("m", "")], v.resting.status(id) == "wall" and str(v.props[id].get("m", "")).contains(","))
		await _shot("on_wall")
		v.resting.on_message({"kinds": {"stool": {"wall": Resting.written(Basis(Vector3.RIGHT, PI / 2.0), 0.0), "floor": Resting.written(Basis(Vector3.RIGHT, PI), 0.0)}}})
		dm._on_prop_picked("stool")
		await _wait(3)
		var high := 0.0  # (its board: the wall shows between its legs)
		for q in v.resting.hull("table"):
			high = maxf(high, q.y)
		await _click(dm.camera.unproject_position((v.props[id]["node"] as Node3D).transform * Vector3(0, high - 0.03, 0)))
		_is("one put on it", v.props.size() == 2)
		if v.props.size() == 2:
			var on: int = v.props.keys()[1]
			# (it lies on the side of the table that was clicked, turned to it as to a wall: its top along that side)
			var side: Vector3 = v.props[on]["node"].basis.orthonormalized() * Resting.side(str(v.props[on].get("m", "")))
			_is("... belongs to it and lies as on a wall (%s)" % side, int(v.props[on].get("p", 0)) > 0 and v.resting.status(on) == "wall" and absf(_up(on).dot(side)) < 0.01)
	_is("only the wall is set: it counts on the floor too", not v.resting.of("table", "floor").is_empty() and v.resting.of("chair", "floor").is_empty())
	v.clear()


# ---------------- Laid items ----------------

func _laid() -> void:
	dm.loaded_scene = "Test"
	v.resting.on_message({"first": true, "kinds": {"crate": {"floor": Resting.written(Basis(Vector3.FORWARD, PI / 2.0), 0.0)}}})
	var list := [{"id": "1", "name": "Rope", "count": 1, "x": 0.0, "z": 0.0, "y": 0.0, "look": "stool"},
		{"id": "2", "name": "Sword", "count": 1, "x": 2.0, "z": 0.0, "y": 0.0, "look": "stool", "r": [0.0, 0.5, PI / 2.0], "s": 2.0},
		{"id": "3", "name": "Lamp", "count": 1, "x": -2.0, "z": 0.0, "y": 0.0, "look": "stool", "h": 1.2, "r": [0.0, 0.3, 0.0]}]
	_loot(list)
	await _wait(3)
	var a: int = v.laid["1"]
	var b: int = v.laid["2"]
	var c: int = v.laid["3"]
	_is("one lies on its side, on the floor", absf(_up(b).y) < 0.01 and absf(_lowest(b)) < 0.03 and is_equal_approx(v.props[b]["size"], v.props[a]["size"] * 2.0))
	_is("one hangs in the air", absf(v.props[c]["node"].position.y - 1.2) < 0.01)
	list[0] = list[0].merged({"x": 0.5}, true)
	_loot(list)
	_is("only the changed one is made anew", v.laid["2"] == b and v.laid["3"] == c and v.laid["1"] != a)


func _gizmo() -> void:
	dm._set_edit_mode(false)
	await _wait(5)
	_is("Play mode", not dm.edit_mode)
	dm.focus = Vector3.ZERO
	dm.zoom = 8.0
	dm.cam_pitch = 0.6
	dm._update_camera()
	await _wait(5)
	for id in ["1", "2", "3"]:
		dm.laid.pick(id)
		dm.focus = v.props[v.laid[id]]["node"].position * Vector3(1, 0, 1)
		dm._update_camera()
		await _wait(4)
		var g = dm.gizmo
		_is("%s has the gizmo" % id, g._items.size() == 1 and g._items[0]["laid"] == id)
		sent.clear()
		var from: Vector3 = v.props[v.laid[id]]["node"].position
		var at = _handle(g, 2, 1 if id == "3" else 0)
		_is("... an arrow to pull", at != null)
		if at == null:
			continue
		await _drag(at, at + (Vector2(70, 10) if id != "3" else Vector2(0, -50)))
		var o: Dictionary = v.props[v.laid[id]]
		_is("... it moves (%s)" % str(o["node"].position - from), o["node"].position.distance_to(from) > 0.1)
		var told := sent.filter(func(x): return x["type"] == "loot-move" and not x.get("live", false))
		_is("... the rules bot is told once", told.size() == 1 and told[0]["items"].size() == 1)
		if told.size() != 1:
			continue
		var it: Dictionary = told[0]["items"][0]
		_is("... all of it", Vector3(it["x"], it["y"] + it.get("h", 0.0), it["z"]).distance_to(dm.laid.place(id)) < 0.02)
		var was: Transform3D = o["node"].transform
		_answer(it)
		await _wait(3)
		var now: Transform3D = v.props[v.laid[id]]["node"].transform
		_is("... and looks the same after its answer", now.origin.distance_to(was.origin) < 0.03 and now.basis.is_equal_approx(was.basis))
	await _shot("play_gizmo")
	# A ring.
	dm.laid.pick("1")
	await _wait(4)
	var ring = _handle(dm.gizmo, 1, 1)
	_is("a ring", ring != null)
	if ring != null:
		sent.clear()
		await _drag(ring, ring + Vector2(50, 0))
		var told := sent.filter(func(x): return x["type"] == "loot-move" and not x.get("live", false))
		_is("... turns it", told.size() == 1 and told[0]["items"][0].has("r"))
		sent.clear()
		dm.undo_step(false)
		_is("undo says how it was", sent.size() == 1 and not sent[0]["items"][0].has("r") and sent[0]["items"][0]["lies"])


# A point of the screen where the gizmo takes hold: mode 2 = an arrow, 1 = a ring; axis 0-2.
func _handle(g, mode: int, axis: int):
	var mid: Vector2 = dm.camera.unproject_position(g._items[0]["node"].global_position)
	for r in range(10, 220, 3):
		for a in 48:
			var q := mid + Vector2.from_angle(a * TAU / 48.0) * r
			if g._transform_gizmo_select(q, false) and g._edit.mode == mode and g._edit.plane == axis + 1:
				g._edit.mode = 0
				return q
	g._edit.mode = 0
	return null


func _answer(it: Dictionary) -> void:
	var list: Array = dm.content.loot.duplicate(true)
	for l in list:
		if l["id"] == it["id"]:
			for k in ["r", "h", "s", "m"]:
				l.erase(k)
			l.merge(it, true)
			l.erase("lies")
	_loot(list)


func _loot(list: Array) -> void:
	_msg({"type": "loot", "scene": dm.loaded_scene, "shown": true, "items": list})


# ---------------- Helpers ----------------

func _up(id: int) -> Vector3:
	return (v.props[id]["node"] as Node3D).basis.orthonormalized().y


func _lowest(id: int) -> float:
	var low := INF
	for p in v.resting.hull(v.props[id]["kind"]):
		low = minf(low, ((v.props[id]["node"] as Node3D).transform * p).y)
	return low


func _motion(at: Vector2, by: Vector2, held: int) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.relative = by
	e.button_mask = held
	return e


func _button(at: Vector2, down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = at
	e.global_position = at
	e.pressed = down
	e.button_mask = 1 if down else 0
	Input.parse_input_event(e)


func _click(at: Vector2) -> void:
	Input.parse_input_event(_motion(at, Vector2.ONE, 0))
	await _wait(3)
	_button(at, true)
	await _wait(3)
	_button(at, false)
	await _wait(5)


func _drag(from: Vector2, to: Vector2) -> void:
	Input.parse_input_event(_motion(from, Vector2.ONE, 0))
	await _wait(3)
	_button(from, true)
	await _wait(2)
	for i in 8:
		Input.parse_input_event(_motion(from.lerp(to, (i + 1) / 8.0), (to - from) / 8.0, 1))
		await _wait(2)
	_button(to, false)
	await _wait(5)


func _shot(name: String) -> void:
	var to := OS.get_environment("SHOTS")
	if to == "":
		return
	await _wait(5)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(to.path_join(name + ".png"))


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _is(what: String, ok: bool) -> void:
	if not ok:
		bad += 1
	print(("ok     " if ok else "WRONG  ") + what)
