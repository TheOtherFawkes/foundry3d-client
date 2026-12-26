extends "res://tests/controls_check.gd"
# Looks at every picture that is drawn right after a click on any control of the GM's and the
# players' windows, and on the map. What was already there may change once, to how it stays:
# a place that shows something else for a picture or two in between is a flicker, and fails.
#   tools/check_flicker.sh
# With SHOTS=<folder> it saves the pictures of every flicker.

const AFTER := 9               # pictures looked at after a click
const SMALL := 40              # pixels (of the halved picture) that may differ

var watched := 0
var flickers := 0
var seen_bad := {}


func _init() -> void:
	PARTS.push_front("_map")


func _start() -> void:
	await super()
	m.link.answer = _answer
	dm = m.dm
	dm.frame.strip.name = "strip"
	dm.top_bar.name = "top"
	dm.frame.line.name = "line"
	m.panels.slot_cols["left"].name = "left"
	m.panels.slot_cols["right"].name = "right"


func _done() -> void:
	print("FLICKER CHECK: %d clicks, %d with a flicker" % [watched, flickers])
	bad = 1 if flickers > 0 else 0


# The rules bot, three pictures later.
func _answer(d: Dictionary) -> void:
	var out := {}
	match str(d["type"]):
		"enemy-sheet": out = {"type": "enemy-sheet", "sheet": {"id": d["id"], "lines": ["Armor -d2", "Sword d6", "Morale 7", "Rattles."]}}
		"abilities-get": out = {"type": "abilities", "userId": "", "id": str(d.get("id", "")), "list": [{"id": "attack", "name": "Attack"},
			{"id": "test:strength", "name": "Strength", "alone": true}, {"id": "test:agility", "name": "Agility", "alone": true}]}
		"content-list": out = {"type": "content-list", "kind": d["kind"], "packs": {}, "itemTypes": ["misc", "weapon"], "for": d.get("for", ""),
			"list": range(30).map(func(i): return {"src": "world", "id": "i%d" % i, "name": "Thing %d" % i, "type": "misc"})}
	if not out.is_empty():
		await _wait(3)
		_msg(out)


func _image() -> Image:
	await RenderingServer.frame_post_draw
	var i := get_viewport().get_texture().get_image()
	i.convert(Image.FORMAT_L8)
	i.resize(i.get_width() / 2, i.get_height() / 2, Image.INTERPOLATE_NEAREST)
	return i


# Every window's place, for the report.
func _places() -> Dictionary:
	var out := {}
	for c in [dm.top_bar, dm.frame.strip, dm.frame.line, m.panels.slot_cols["left"], m.panels.slot_cols["right"]]:
		if c.is_visible_in_tree():
			out[c.name] = c.get_global_rect()
	for id in m.panels.panels:
		var p: Control = m.panels.panels[id]["panel"]
		if p.is_visible_in_tree():
			out[id] = p.get_global_rect()
	return out


# The same click as in controls_check.gd, but watched.
func _click_at(c: Control, at: Vector2) -> void:
	await _show(c)
	var spot := _corner(c) + at
	await _mouse(spot)
	var on: Control = c.get_window().gui_get_hovered_control()
	if on != c and (on == null or not c.is_ancestor_of(on)):
		covered = "nothing" if on == null else on.get_class()
	await _watch("%s, %s \"%s\"" % [state_now, c.get_class(), _label(c)], spot, Rect2(_corner(c), c.size))


func _event(at: Vector2, on: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = on
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if on else 0
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)
	Input.flush_buffered_events()


# own: the clicked control's place, which may light up and go dark again.
func _watch(what: String, at: Vector2, own := Rect2()) -> void:
	RenderingServer.render_loop_enabled = true
	get_viewport().disable_3d = true  # only the windows count
	await _wait(3)
	watched += 1
	var pics: Array = [await _image()]
	var skips: Array = [Rect2(own.position / 2.0, own.size / 2.0).grow(2)]
	for v in get_tree().root.find_children("*", "SubViewportContainer", true, false) + get_tree().root.find_children("*", "TextureRect", true, false).filter(func(t): return t.texture is ViewportTexture):
		if v.is_visible_in_tree():  # figures move by themselves
			skips.append(Rect2(_corner(v) / 2.0, v.size / 2.0).grow(2))
	var places: Array = [_places()]
	for i in AFTER + 2:
		if i == 0:
			_event(at, true)
		elif i == 2:
			_event(at, false)
		pics.append(await _image())
		places.append(_places())
	RenderingServer.render_loop_enabled = false
	get_viewport().disable_3d = false
	_judge(what, pics, places, skips)


func _judge(what: String, pics: Array, places: Array, skips: Array) -> void:
	var steps: Array = [0]     # the pictures that differ from the one before
	for i in range(1, pics.size()):
		if pics[i].get_data() != pics[steps[-1]].get_data():
			steps.append(i)
	if steps.size() < 3:
		return
	var w: int = pics[0].get_width()
	var data: Array = steps.map(func(i): return pics[i].get_data())
	var last: PackedByteArray = data[-1]
	var count := 0
	var box := Rect2i()
	for k in range(1, data.size() - 1):
		var a: PackedByteArray = data[k - 1]
		var b: PackedByteArray = data[k]
		for i in b.size():
			if b[i] != last[i] and b[i] != a[i]:
				var p := Vector2i(i % w, i / w)
				if skips.any(func(r): return r.has_point(p)):
					continue
				box = box.expand(p) if count > 0 else Rect2i(p, Vector2i.ONE)
				count += 1
	if count <= SMALL:
		return
	flickers += 1
	print("PROBLEM: %s: %d pixels flicker in %s (pictures %s)" % [what, count, Rect2i(box.position * 2, box.size * 2), steps])
	var was: Dictionary = places[0]
	for i in range(1, places.size()):
		for id in places[i]:
			if was.has(id) and places[i][id] != was[id]:
				print("    picture %d: %s %s -> %s" % [i, id, was[id], places[i][id]])
		for id in was.keys() + places[i].keys():
			if was.has(id) != places[i].has(id):
				print("    picture %d: %s %s" % [i, id, "goes" if was.has(id) else "comes"])
		was = places[i]
	if shots != "":
		for i in steps:
			pics[i].save_png(shots.path_join("%03d_%s_%02d.png" % [watched, what.validate_filename().replace(" ", "-"), i]))



func _press(what: String, b: Control) -> void:
	state_now = what
	await _click_at(b, b.size / 2)


# Tools, windows, modes, and things on the map, one after the other.
func _map() -> void:
	dm.zoom = 30.0
	dm._update_camera()
	for id in dm.tool_buttons:
		await _press("tool " + id, dm.tool_buttons[id])
	await _press("tool select", dm.tool_buttons["select"])
	var n := 0
	for i in dm.view.props.keys():
		var at: Vector2 = m.camera.unproject_position(dm.view.props[i]["node"].global_position)
		if Rect2(600, 100, 800, 900).has_point(at):
			await _watch("object %d" % n, at)
			print("  picked: ", dm.builder.sel)
			n += 1
			if n > 8:
				break
	await _watch("nothing", Vector2(960, 1100))
	for id in dm.frame.windows["scene"]:
		await _press("window %s" % id, dm.frame.windows["scene"][id])
		await _press("window %s again" % id, dm.frame.windows["scene"][id])
	m.panels.reset_layout()
	await _wait(10)
	await _press("Play mode", dm.mode_buttons[false])
	var list := []
	for i in 4:
		list.append({"id": "c%d" % i, "name": "Skeleton %d" % i, "type": "skeleton-minion", "x": dm.focus.x + i, "z": dm.focus.z, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false})
	_msg({"type": "positions", "scene": "crypt", "players": [], "enemies": list})
	await _wait(20)
	dm._use_gm_tool("item")
	await _wait(10)
	dm._use_gm_tool("place")
	await _wait(10)
	for t in dm.gm_tool_buttons:
		await _press("play tool " + t, dm.gm_tool_buttons[t])
	await _press("play tool select", dm.gm_tool_buttons["select"])
	dm._set_selection(["c3"])  # (what comes from the rules bot for the first time can only come a moment later)
	await _wait(10)
	for id in ["c0", "c1", "c2", "c0", "c1"]:
		await _watch("creature " + id, m.camera.unproject_position(m.enemies[id]["node"].position + Vector3(0, 0.4, 0)))
		print("  picked: ", dm.selection)
	await _watch("nobody", Vector2(960, 1100))
	await _press("Scene mode", dm.mode_buttons[true])
