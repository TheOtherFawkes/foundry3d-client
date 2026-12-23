extends Node
# How long the GM's mouse takes in Scene mode, through the real mouse path:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/mouse_bench.tscn -- --scene=town|dungeon|cave [--only=drag]
# (--headless gives meshes no size, so the mouse would find nothing. Drawing itself is
# switched off: only what the game works out counts.)
# Prints the milliseconds of frames while the mouse moves: every tool's preview, the outline
# in Select, and drags by mouse and gizmo. "first" = the first move (nothing worked out yet).
#   --picks=<file>  writes what the mouse is on at many points of the screen instead; the
#                   file must stay the same when only the speed was worked on.

const SPOT := Vector2(640, 380)
const LAMPS := 60

var m
var dm
var v
var only := ""
var drawn := DisplayServer.get_name() != "headless"


func _ready() -> void:
	if not drawn:
		print("This needs a screen, or xvfb-run.")
		get_tree().quit(1)
		return
	RenderingServer.render_loop_enabled = false
	m = load("res://main.tscn").instantiate()
	add_child(m)
	Engine.max_fps = 0
	OS.low_processor_usage_mode_sleep_usec = 1  # (headless waits this long after every frame)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	var which := "town"
	var picks := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			which = a.trim_prefix("--scene=")
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		if a.begins_with("--picks="):
			picks = a.trim_prefix("--picks=")
	await _scene(which)
	if picks != "":
		await _picks(picks)
	else:
		print("idle: ", _sum(await _held(60, func(_i): pass)))
		await _tools()
		await _drags()
	get_tree().quit()


func _scene(which: String) -> void:
	var Gen = load("res://dungeon_gen.gd")
	var o := {"kind": "town", "rooms": 60, "size": 7.0, "vary": 0.5, "clutter": 0.8, "hills": 2.0, "roofs": true,
			"theme": "village", "style": "theme", "doors": 0.9, "floor": "planks", "wall": "plaster"}
	if which == "dungeon":
		o = {"kind": "rooms", "rooms": 60, "size": 8.0, "vary": 0.4, "height": 4.0, "levels": 2, "clutter": 1.0, "doors": 0.8,
				"roofs": true, "floor": "tiles", "wall": "bricks", "theme": "castle", "style": "arch"}
	elif which == "cave":
		o = {"kind": "cave", "rooms": 40, "size": 9.0, "vary": 0.6, "height": 3.5, "clutter": 1.0, "round": 1.0, "rough": 0.6,
				"roofs": true, "floor": "dirt", "wall": "rock", "theme": "cave"}
	o = Gen.clean(o)
	o["seed"] = 4
	seed(4)
	var data: Dictionary = Gen.generate(o)["scene"]
	data["fog"] = {"on": true}
	data["lighting"] = {"on": true, "amb": 0.3}
	var t0 := Time.get_ticks_msec()
	await v.load_data(data)
	# Lamps, stickers and imported models with very many triangles, spread over the scene.
	var ids: Array = v.props.keys()
	for i in mini(LAMPS, ids.size()):
		var p: Dictionary = v.props[ids[i * ids.size() / LAMPS]]
		v.add_light(Vector3(p["x"], p["y"], p["z"]), 6.0, 12.0, "ffcc88", 0)
	dm.loaded_scene = "bench"
	dm.shown_scene = "bench"
	dm._mark_saved()
	dm._undo_forget()
	dm.view.show_roofs(false)
	var on: Dictionary = v.props[ids[ids.size() / 2]]
	dm.focus = Vector3(on["x"], 0, on["z"])
	dm._update_camera()
	await _wait(60)
	print("SCENE %s: %d rooms, %d wall parts, %d grounds, %d objects, %d lights; loaded in %d ms" % [which, v.rooms.size(), v.wall_parts.size(),
			v.grounds.size(), v.props.size(), v.lights.size(), Time.get_ticks_msec() - t0])


# Every tool's preview while the mouse wanders over the map.
func _tools() -> void:
	var move := func(i: int): _motion(_way(i))
	for tool in ["select", "objects", "scatter", "effect", "paint", "paint wall", "paint room", "paint all", "floor", "floor fill", "stickers", "stickers 3", "stickers 10", "terrain", "smooth",
			"light", "sound", "room", "walls", "stairs", "doors_windows", "roof", "trigger", "checkpoint", "spawn", "mask"]:
		if only != "" and not tool.begins_with(only):
			continue
		_set_up(tool)
		_motion(_way(0) + Vector2(3, 3))
		await _wait(2)
		_report(tool, await _held(150, move))
	_set_up("select")


func _set_up(tool: String) -> void:
	var words := tool.split(" ")
	dm.scatter_check.button_pressed = tool == "scatter"
	dm._set_tool({"scatter": "objects", "mask": "paint"}.get(words[0], words[0]))
	dm.brush_spin.value = 3.0
	if words[0] == "paint":
		dm.scope_list.select(["", "wall", "room", "all"].find(words[1] if words.size() > 1 else ""))
	if words[0] == "floor":
		dm.floor_mode_list.select(1 if words.size() > 1 else 0)
	if tool == "objects":
		dm.prop_kind = "table"
	if words[0] == "stickers":
		dm.stickers_ui.use("moss")
		dm.stickers_ui._set_size(float((words + PackedStringArray(["1"]))[1]), float((words + PackedStringArray(["1"]))[1]))


func _drags() -> void:
	if only == "room":
		await _drag("drag room", [], [{"t": "room", "i": 0}])
		await _drag("drag room mid", [], [{"t": "room", "i": v.rooms.size() / 2}])
		return
	var jobs := {"drag one": 1, "drag 100": 100, "drag 1000": 1000}
	for job in jobs:
		if only == "" or only == "drag":
			await _drag(job, _nearest(jobs[job]))
	if only != "" and only != "drag":
		return
	# Twenty objects attached to one.
	var near := _nearest(21)
	for id in near.slice(1):
		v.attach_prop(id, near[0])
	await _drag("drag attached", [near[0]])
	v.remove_prop(_nearest(1)[0])
	var heavy: int = _heavy(_nearest(1)[0])
	await _wait(3)
	_set_up("select")
	_report("select, over heavy", await _held(100, func(i): _motion(_screen(heavy) + Vector2(sin(i * 0.3), cos(i * 0.2)) * 20.0)))
	await _drag("drag heavy model", [heavy])
	for r in [{"t": "room", "i": 0}, {"t": "light", "i": 0}]:
		await _drag("drag " + r["t"], [], [r])


# The objects nearest to the middle of the screen (undo gives them new numbers).
func _nearest(n: int) -> Array:
	var near: Array = v.props.keys().filter(func(id): return not v.props[id].has("world"))
	near.sort_custom(func(a, b): return _off(a) < _off(b))
	return near.slice(0, n)


# An object whose model has 400 000 triangles, as imported ones can have.
func _heavy(beside: int) -> int:
	var o: Dictionary = v.props[beside]
	var id: int = v.add_prop("rock", o["x"] + 0.5, o["z"] + 0.5, 0.0, 1.0)
	var ball := SphereMesh.new()
	ball.radial_segments = 1000
	ball.rings = 200
	ball.radius = 0.5
	ball.height = 1.0
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ball.get_mesh_arrays())
	var mi: MeshInstance3D = v.props[id]["node"] if v.props[id]["node"] is MeshInstance3D else v.props[id]["node"].find_children("*", "MeshInstance3D", true, false)[0]
	mi.mesh = mesh
	return id


func _off(id: int) -> float:
	return _screen(id).distance_to(SPOT)


func _screen(id: int) -> Vector2:
	return dm.camera.unproject_position((v.props[id]["node"] as Node3D).global_position)


# Picks things, then drags them: by the mouse, then by the gizmo's red arrow.
func _drag(title: String, ids: Array, others := []) -> void:
	_set_up("select")
	var b = dm.builder
	var was := JSON.stringify(v.to_data())
	for how in ["mouse", "gizmo"]:
		var g = dm.gizmo
		b.clear_selection()
		_motion(SPOT)
		await _wait(3)
		_button(true)
		await _wait(1)
		b.box_from = null
		dm.box_rect.visible = false
		b.sel = ids.map(func(id): return {"t": "prop", "i": id}) + others.duplicate(true)
		b.moving = false
		dm.gizmo.visible = how == "gizmo"
		await _wait(2)
		var list: Array = []
		var steps := 60 if ids.size() < 500 else 20
		var t := Time.get_ticks_usec()
		dm.undo_mark("Move")
		if how == "mouse":
			b.moving = true
			b.move_from = b._snap(dm._ground_point(SPOT))
			b._take_snapshot()
			print("   grab %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
			list = await _held(steps, func(i): _motion(SPOT + Vector2(3 + i * 3, 40.0 * sin(i * 0.2))))
		else:
			g._edit.mode = g.TransformMode.TRANSLATE
			g._edit.plane = g.TransformPlane.XZ
			g._editing = true
			g._on_begin(g.TransformMode.TRANSLATE)
			print("   grab %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
			list = await _held(steps, func(i):
				for it in g._items:
					var n: Node3D = it["node"]
					n.global_transform.origin = (g._start[n] as Transform3D).origin + Vector3(snappedf(0.25 + i * 0.1, 0.25), 0, snappedf(sin(i * 0.2), 0.25))
				g._on_changed(g.TransformMode.TRANSLATE, Vector3.ZERO))
			g._on_end(g.TransformMode.TRANSLATE)
			g._editing = false
			g._edit.mode = g.TransformMode.NONE
		_report("%s, %s" % [title, how], list)
		_button(false)
		_report("   let go", await _held(3, func(_i): pass))
		dm.gizmo.visible = true
		var moved := JSON.stringify(v.to_data()) != was
		await dm.undo_step(false)
		await _wait(3)
		print("   moved: ", moved, ", undone: ", JSON.stringify(v.to_data()) == was)
		if not ids.is_empty():
			ids = _nearest(ids.size())
	b.clear_selection()


# What the mouse is on, at a grid of points, from three sides.
func _picks(path: String) -> void:
	var out := PackedStringArray()
	for cam in [[0.0, 1.28], [0.7, 0.8], [2.5, 0.35]]:
		dm.cam_yaw = cam[0]
		dm.cam_pitch = cam[1]
		dm._update_camera()
		await _wait(5)
		for tool in ["select", "objects", "paint", "paint wall", "paint room", "floor", "floor fill", "terrain", "smooth"]:
			_set_up(tool)
			for i in 120:
				var p := Vector2(300 + (i % 15) * 45, 120 + (i / 15) * 65)
				var line := "%s %s %s: " % [cam, tool, p]
				if tool == "select":
					line += str(dm.picker.stack(p), dm.picker.stack(p, true), dm.picker.prop_at(p))
				elif tool == "objects":
					var pl: Dictionary = dm._placement(p)
					line += str(pl.keys(), pl.values().map(_short))
				else:
					line += _short(dm._surface_point(p)) + _short(dm.marker.area(p))
				out.append(line)
	FileAccess.open(path, FileAccess.WRITE).store_string("\n".join(out))
	print("%d points written" % out.size())


func _short(x) -> String:
	return str(x if not x is float else snappedf(x, 0.0001)).left(3000)


func _way(i: int) -> Vector2:
	return SPOT + Vector2(260.0 * sin(i * 0.071), 170.0 * sin(i * 0.113))


var _draws: Array = []


func _held(n: int, step: Callable) -> Array:
	var list: Array = []
	_draws = [0, 0, 0.0]
	var vp := get_viewport().get_viewport_rid()
	for i in n:
		var t := Time.get_ticks_usec()
		step.call(i)
		await get_tree().process_frame
		list.append((Time.get_ticks_usec() - t) / 1000.0)
		if drawn:
			_draws[0] += RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
			_draws[1] += RenderingServer.viewport_get_render_info(vp, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
			_draws[2] += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu()
	_draws = _draws.map(func(x): return x / n)
	return list


func _report(title: String, list: Array) -> void:
	print("%-26s first %6.1f, then %s" % [title, list[0], _sum(list.slice(1))] + ("  (drawn: %d, for shadows %d, %.1f ms)" % _draws if drawn else ""))


func _sum(list: Array) -> String:
	list = list.duplicate()
	list.sort()
	return "middle %6.1f, slowest tenth %6.1f, worst %7.1f ms" % [list[list.size() / 2], list[list.size() * 9 / 10], list[-1]]


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _motion(p: Vector2) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_MOUSE):
		Input.warp_mouse(p)
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	Input.parse_input_event(e)


func _button(down: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = SPOT
	e.global_position = e.position
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	Input.parse_input_event(e)
