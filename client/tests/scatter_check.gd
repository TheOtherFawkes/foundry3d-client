extends "res://tests/place_check.gd"
# Scatter in the Objects tool, with the real mouse path:
#   xvfb-run -a godot --audio-driver Dummy --rendering-method gl_compatibility --path client res://tests/scatter_check.tscn
# SHOTS=<folder> also takes pictures. (Hands and _is: place_check.gd.)

const Gen := preload("res://dungeon_gen.gd")
const A := Vector2(850, 400)
const B := Vector2(1350, 700)


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1920, 1080)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	await _open({"format": 1})
	await _empty()
	await _sizes()
	await _mix()
	await _indoors()
	await _grounds()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _open(data: Dictionary, level := 0.0) -> void:
	await v.load_data(data)
	v.edit_level = level
	v.show_levels(level)
	dm._undo_forget()
	dm.focus = Vector3.ZERO
	dm.zoom = 14.0
	dm._update_camera()
	dm._on_prop_picked("table")
	await _wait(10)


func _empty() -> void:
	var c: CheckBox = dm.scatter_check
	await _click(c.get_global_rect().position + Vector2(12, 12))
	_is("a click ticks Scatter", c.button_pressed)
	dm.brush_spin.value = 6.0
	dm.scatter.density.value = 40.0
	await _move(A)
	var on: Vector3 = dm._surface_point(A)
	var area: Dictionary = dm.marker.area(A)
	_is("the circle shows what the brush covers", area["floors"][0]["rect"].is_equal_approx(Rect2(on.x - 3, on.z - 3, 6, 6)) and area["floors"][0]["look"] == 1)
	await _click(A)
	var n: int = v.props.size()
	var most := ceili(PI * 9.0 * 2.25 * 0.4)
	_is("a click strews (%d objects)" % n, n > most / 2 and n <= most)
	_is("all inside the circle", v.props.values().all(func(o): return Vector2(o["x"] - on.x, o["z"] - on.z).length() <= 3.05))
	for i in 5:
		await _click(A)
	_is("clicking on fills up to the density and no further (%d of %d)" % [v.props.size(), most], v.props.size() <= most)
	print("       it says: ", dm.status_label.text if dm.get("status_label") else "?")
	n = v.props.size()
	var was := JSON.stringify(v.to_data())
	# A slow stroke: one step for all of it, also over the check for unsaved changes.
	await _move(A)
	await _button(1, true, A)
	for i in 30:
		await _move(A.lerp(B, i / 29.0))
		await get_tree().create_timer(0.08).timeout
	await _button(1, false, B)
	var got: int = v.props.size() - n
	_is("a drag strews along its way (%d more)" % got, got > 10)
	await _shot("stroke")
	await _undo()
	_is("one undo takes the whole stroke back", JSON.stringify(v.to_data()) == was)
	dm.scatter.density.value = 5.0
	await _drag(A + Vector2(0, 250), B + Vector2(0, 250))
	_is("a lower density strews fewer (%d)" % (v.props.size() - n), v.props.size() - n < got / 2 and v.props.size() > n)


# What kept it from placing anything: a big size used to keep everything away.
func _sizes() -> void:
	dm.scatter.density.value = 20.0
	for kind in ["table", "tree_gen", "grass"]:
		for size in [0.2, 1.0, 5.0, 10.0]:
			await _open({"format": 1})
			dm._on_prop_picked(kind)
			dm.prop_size.value = size
			await _drag(A, B)
			_is("%s, size %s: %d placed" % [kind, size, v.props.size()], v.props.size() > 0)
	dm.prop_size.value = 1.0


func _mix() -> void:
	await _open({"format": 1})
	dm.scatter.add("tree")
	dm.scatter.add("rock")
	dm.scatter.add("kind:barrel")
	dm.scatter.density.value = 30.0
	dm.brush_spin.value = 8.0
	var worst := 0
	var t := Time.get_ticks_msec()
	while dm.scatter._reading:
		var f := Time.get_ticks_usec()
		await _wait(1)
		worst = maxi(worst, Time.get_ticks_usec() - f)
	print("       its models took %d ms to read, the longest frame meanwhile %d ms" % [Time.get_ticks_msec() - t, worst / 1000])
	t = Time.get_ticks_msec()
	await _drag(A, B)
	print("       the first stroke took %d ms" % (Time.get_ticks_msec() - t))
	var AR = load("res://asset_roles.gd")
	var kinds: Array = v.props.values().map(func(o): return o["kind"])
	_is("a mix strews from each (%d objects)" % kinds.size(), kinds.has("barrel") and kinds.any(func(k): return AR.resolve("tree").has(k)) and kinds.any(func(k): return AR.resolve("rock").has(k)))
	await _shot("mix")
	dm.scatter._open()
	await _wait(5)
	await _shot("window")
	dm.scatter._list.hide()
	dm.scatter.add("")
	_is("back to the Library's pick", dm.scatter.mix.is_empty())


func _indoors() -> void:
	var o: Dictionary = Gen.clean({"kind": "rooms", "rooms": 20, "size": 8.0, "vary": 0.4, "height": 4.0, "levels": 2, "clutter": 1.0, "doors": 0.8,
			"roofs": true, "floor": "tiles", "wall": "bricks", "theme": "castle", "style": "arch"})
	o["seed"] = 4
	var data: Dictionary = Gen.generate(o)["scene"]
	dm.brush_spin.value = 5.0
	for level in [0.0, 4.5]:
		await _open(data, level)
		dm._on_prop_picked("barrel")
		var ids: Array = v.props.keys()
		await _drag(A, B)
		var new: Array = v.props.keys().filter(func(i): return not ids.has(i)).map(func(i): return v.props[i])
		_is("indoors at %.1f m: %d placed" % [level, new.size()], new.size() > 3)
		for p in new:
			var q := Vector2(p["x"], p["z"])
			if absf(p["y"] + p.get("h", 0.0) - level) >= 0.1 or not v.has_floor(q, level) or v.wall_clearance(q, level) <= 0.15:
				print("       %s at %s: y %.3f, h %.3f, floor %s, clear %.3f, size %.2f" % [p["kind"], q, p["y"], p.get("h", 0.0), v.has_floor(q, level), v.wall_clearance(q, level), p["size"]])
		_is("all on that floor, off the walls", new.all(func(p): return absf(p["y"] + p.get("h", 0.0) - level) < 0.1 and v.has_floor(Vector2(p["x"], p["z"]), level) and v.wall_clearance(Vector2(p["x"], p["z"]), level) > 0.15))
	dm._on_prop_picked("table")
	dm.prop_size.value = 30.0
	var n: int = v.props.size()
	await _click(A)
	_is("what can't fit isn't placed", v.props.size() == n)
	print("       it says: ", dm.status_label.text if dm.get("status_label") else "?")
	await _shot("full")
	dm.prop_size.value = 1.0


func _undo() -> void:
	dm.undo_step(false)
	while v.scene_loading:
		await _wait(1)
	await _wait(5)


func _shot(name: String) -> void:
	if OS.get_environment("SHOTS") != "":
		await _wait(5)
		get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS").path_join("scatter_%s.png" % name))


# Only on chosen ground, by Scatter's own mask and by that of a clutter list.
func _grounds() -> void:
	await _open({"format": 1, "textures": [{"t": "grass"}, {"t": "stone"}], "base": 0, "grounds": [{"p": [[0, -20], [20, -20], [20, 20], [0, 20]], "f": 1, "y": 0, "u": 1}]})
	dm.brush_spin.value = 6.0
	dm.scatter.density.value = 40.0
	var mask = dm.scatter.mask
	mask.mode.select(1)
	mask.mode.item_selected.emit(1)
	mask.pick_button.button_pressed = true
	await _click(A)
	_is("the eyedropper takes the ground clicked (%s) and strews nothing" % [mask.chosen], mask.chosen == ["grass"] and v.props.is_empty() and v.gm_mask.is_empty())
	mask.pick_button.button_pressed = false
	await _drag(A, B)
	_is("only on grass (%d)" % v.props.size(), v.props.size() > 3 and v.props.values().all(func(p): return p["x"] <= 0.0))
	await _shot("grass")
	mask.use({"m": 2, "t": ["grass"]})
	var n: int = v.props.size()
	await _drag(A, B)
	_is("never on grass (%d more)" % (v.props.size() - n), v.props.size() > n + 3 and v.props.values().slice(n).all(func(p): return p["x"] >= 0.0))
	mask.use({})
	var AR = load("res://asset_roles.gd")
	AR.set_grounds("tree", {"m": 1, "t": ["stone"]})
	AR.reread()
	_is("a clutter list keeps its grounds", AR.role("tree")["on"] == {"m": 1, "t": ["stone"]})
	n = v.props.size()
	dm.scatter.add("tree")
	while dm.scatter._reading:
		await _wait(1)
	dm.scatter.density.value = 90.0
	await _drag(A, B)
	_is("its objects only stand there (%d)" % (v.props.size() - n), v.props.size() > n and v.props.values().slice(n).all(func(p): return p["x"] >= 0.0))
	dm.scatter.add("")
	var o: Dictionary = Gen.PRESETS["Town"].duplicate()
	o["seed"] = 5
	var lists: Array = AR.theme("village")["outside"].map(func(e): return e[0]).filter(func(i): return AR.has_role(i))
	var stands := func(): return Gen.generate(o)["scene"]["props"].filter(func(p): return lists.any(func(i): return AR.resolve(i).has(p[0]))).size()
	var all: int = stands.call()
	for i in lists:
		AR.set_grounds(i, {"m": 2, "t": ["grass"]})
	var fewer: int = stands.call()
	_is("the Generator too (%d of %s, then %d)" % [all, lists, fewer], all > 20 and fewer < all / 2)
	for i in lists:
		AR.set_grounds(i, {})
	AR.set_grounds("tree", {"m": 2, "t": ["grass"]})
	dm.generator._edit_clutter()
	await _wait(5)
	dm.generator._clutter._show("roles", "tree")
	await _wait(5)
	_is("shown in the Clutter window", dm.generator._clutter._grounds.mask() == {"m": 2, "t": ["grass"]})
	await _shot("clutter")
	dm.generator._clutter.hide()
	AR.set_grounds("tree", {})
