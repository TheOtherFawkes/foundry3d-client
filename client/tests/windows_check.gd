extends Node
# Moves and sizes the game's windows with the mouse, as the GM and as a player would, and
# checks that they keep it: godot --headless --path client res://tests/windows_check.tscn
# With SHOTS=<folder> (in a window: xvfb-run) it saves pictures of them wide and narrow.
# Use an own XDG_DATA_HOME, or it changes your own layout.

const GameWindow := preload("res://game_window.gd")
const WHERE := "dm.scene"

var m
var p                          # ui_panels.gd
var bad := 0
var shots := OS.get_environment("SHOTS")


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--size="):
			var xy := a.trim_prefix("--size=").split("x")
			get_window().size = Vector2i(int(xy[0]), int(xy[1]))
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	m._on_module_message({"type": "joined", "role": "dm", "name": "GM", "to": "all", "from": "bot"})
	await _wait(20)
	p = m.panels
	p.reset_layout()
	await _wait()
	await _gm()
	await _own()
	await _godots()
	print("WINDOWS CHECK: %d problems" % bad)
	get_tree().quit(1 if bad > 0 else 0)


func _wait(n := 5) -> void:
	for i in n:
		await get_tree().process_frame


func _ok(what: String, yes: bool, more = "") -> void:
	if not yes:
		bad += 1
		print("PROBLEM: ", what, "  ", more)


func _shot(name: String) -> void:
	if shots != "":
		await _wait()
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shots.path_join("%d_%s.png" % [get_window().size.x, name]))


func _mouse(at: Vector2, press = null, twice := false) -> void:
	var e: InputEventMouse
	if press == null:
		e = InputEventMouseMotion.new()
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	else:
		held = press
		e = InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = press
		e.double_click = twice
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if press else 0
	e.position = at
	e.global_position = at
	get_viewport().push_input(e, true)
	await _wait(2)

var held := false


func _drag(from: Vector2, to: Vector2) -> void:
	await _mouse(from)
	await _mouse(from, true)
	for i in 4:
		await _mouse(from.lerp(to, (i + 1) / 4.0))
	await _mouse(to, false)
	await _wait()


func _twice(at: Vector2) -> void:
	await _mouse(at)
	await _mouse(at, true)
	await _mouse(at, false)
	await _mouse(at, true, true)
	await _mouse(at, false)
	await _wait()


func _near(a: float, b: float) -> bool:
	return absf(a - b) < 3.0


func _middle(r: Rect2, x: float, y: float) -> Vector2:
	return r.position + r.size * Vector2(x, y)


# ---------------- The GM's windows ----------------

func _gm() -> void:
	var vp := get_viewport().get_visible_rect().size
	for side in ["left", "right"]:
		var col: Control = p.slot_cols[side]
		var out := 1.0 if side == "left" else -1.0
		var r := col.get_global_rect()
		_ok(side + " starts at a sensible width", r.size.x <= vp.x * 0.25 + 1, r)
		await _drag(_middle(r, 1 if side == "left" else 0, 0.3), _middle(r, 1 if side == "left" else 0, 0.3) + Vector2(150 * out, 0))
		_ok(side + " gets wider", _near(col.size.x, r.size.x + 150), [r.size.x, col.size.x])
	await _shot("columns_wide")
	var col: Control = p.slot_cols["left"]
	var r := col.get_global_rect()
	await _drag(_middle(r, 1, 0.3), Vector2(vp.x + 200, 300))
	_ok("it pushes the other side together", _near(p.slot_cols["right"].size.x, 180), p.slot_cols["right"].size.x)
	_ok("and is not under it", _near(col.get_global_rect().end.x, p.slot_cols["right"].get_global_rect().position.x), col.get_global_rect())
	r = p.slot_cols["right"].get_global_rect()
	await _drag(_middle(r, 0, 0.3), Vector2(vp.x - 400, 300))
	_ok("and back", _near(p.slot_cols["right"].size.x, 400) and _near(col.get_global_rect().end.x, vp.x - 400), [col.size, p.widths])
	await _drag(Vector2(vp.x - 400, 300), Vector2(vp.x - 300, 300))
	r = col.get_global_rect()
	await _drag(_middle(r, 1, 0.3), Vector2(r.position.x + 20, 300))
	_ok("the least width", _near(col.size.x, 180), col.size.x)
	await _shot("column_narrow")
	r = col.get_global_rect()
	await _twice(_middle(r, 1, 0.3))
	_ok("double click: the usual width", not p.widths.has("left") and col.size.x <= vp.x * 0.25 + 1 and col.size.x > 200, col.size.x)

	var a: Control = p.slot_frames[0]["frame"]
	var b: Control = p.slot_frames[1]["frame"]
	var bar := Vector2(a.get_global_rect().get_center().x, (a.get_global_rect().end.y + b.get_global_rect().position.y) / 2)
	var high := a.size.y
	await _drag(bar, bar + Vector2(0, -100))
	_ok("the bar between two windows", _near(a.size.y, high - 100), [high, a.size.y])
	_ok("its share is kept", p.shares.has(WHERE + " left"))

	# Pulled loose, sized, moved, put back.
	var id: String = p.slot_ids[2]
	var t: Control = p.slot_frames[2]["title"]
	await _drag(t.get_global_rect().get_center(), Vector2(vp.x * 0.5, vp.y * 0.3))
	_ok("pulled loose by its title", p.float_frames.has(id) and p.slot_ids[2] == "", p.slot_ids)
	if not p.float_frames.has(id):
		return
	var box: Control = p.float_frames[id]["frame"]
	r = box.get_global_rect()
	_ok("it comes along with the mouse", r.has_point(Vector2(vp.x * 0.5, vp.y * 0.3)), r)
	await _drag(r.end + Vector2(1, 1), r.end + Vector2(80, 90))
	_ok("a corner sizes both ways", _near(box.size.x, r.size.x + 80) and _near(box.size.y, r.size.y + 90), [r.size, box.size])
	r = box.get_global_rect()
	await _drag(_middle(r, 0, 0.5) - Vector2(3, 0), _middle(r, 0, 0.5) - Vector2(63, 0))
	_ok("the left edge moves alone", _near(box.size.x, r.size.x + 60) and _near(box.get_global_rect().end.x, r.end.x), [r, box.get_global_rect()])
	await _shot("floating")
	r = box.get_global_rect()
	p.close_window(id)
	await _wait()
	p.open_window(id)
	await _wait()
	_ok("closed and opened: the same place and size", p.float_frames.has(id) and p.float_frames[id]["frame"].get_global_rect().is_equal_approx(r), r)
	var other = load("res://ui_panels.gd").new()
	other._load()
	var same: Array = other.floats.get(WHERE, []).filter(func(e): return e["id"] == id)
	_ok("saved for the next start", not same.is_empty() and _near(same[0]["w"], r.size.x) and _near(same[0]["x"], r.position.x) and _near(other.widths.get("right", 0), p.widths["right"]), other.floats)
	other.free()
	box = p.float_frames[id]["frame"]
	await _twice(_middle(box.get_global_rect(), 1, 0.5) + Vector2(3, 0))
	_ok("double click: the usual size", not p.float_frames[id]["entry"].has("w"), p.float_frames[id]["entry"])
	var there: String = p.slot_ids[0]
	var title: Control = p.float_frames[id]["title"]
	await _drag(title.get_global_rect().get_center(), Vector2(p.margins["left"] + 10, p.margins["top"] + 60))
	_ok("dropped at the edge it goes to the side", p.slot_ids[0] == id, p.slot_ids)
	_ok("and nothing is closed", p.is_open(there), p.slot_ids)
	m.dm._set_edit_mode(false)
	await _wait()
	_ok("Play mode keeps its own windows", p.slot_ids[0] == "dm.tool", p.slot_ids)
	m.dm._set_edit_mode(true)
	await _wait()
	_ok("and Scene mode too", p.slot_ids[0] == id, p.slot_ids)
	for w in ["dm.library", "dm.generator", "dm.music", "dm.world", "dm.keys", "dm.selection", "dm.tool"]:
		p.reset_layout()
		p.open_all(false)
		p.slots[WHERE] = ["", "", "", ""]
		p.floats[WHERE] = [{"id": w, "x": 200.0, "y": 60.0, "w": vp.x * 0.6, "h": vp.y * 0.7}]
		p._layout_slots()
		await _shot("wide_" + w)
	m.dm._set_edit_mode(false)
	p.floats["dm.play"] = [{"id": "dm.combat", "x": 200.0, "y": 60.0, "w": vp.x * 0.4, "h": vp.y * 0.7}, {"id": "dm.library", "x": vp.x * 0.6, "y": 60.0, "w": vp.x * 0.35, "h": vp.y * 0.7}]
	p._layout_slots()
	await _shot("wide_play")
	m.dm._set_edit_mode(true)
	p.reset_layout()
	await _wait()


# ---------------- Our other windows ----------------

func _own() -> void:
	var vp := get_viewport().get_visible_rect().size
	p.open_all(false)
	m.dm.ui.visible = false  # (a player has none of it, and some of ours are under it)
	m.set_process(false)
	var c: Dictionary = {"player.sheet": m.sheet.panel, "player.look": m.look_editor.panel, "player.macros": m.macro_editor.panel,
		"player.import": m.sheet_import.panel, "player.rolls": m.roll_log.panel, "player.characters": m.char_creator.panel,
		"gm.new_creature": m.dm.npc_dialog.panel, "settings": m.settings._settings_panel, "player.body": m.loot_window.panel, "player.hud_editor": m.hud.editor.window}
	for id in c:
		var w: Control = c[id]
		var up := w.get_parent()
		var was: bool = up.visible
		up.visible = true
		if id == "player.sheet":
			m.sheet.status.text = ""
			m.sheet.show_data({"name": "Gret", "hp": {"value": 3, "max": 5}, "abilities": {}, "items": []})
		if id == "player.body":
			_body(12)
		w.visible = true
		await _wait(8)
		var r := w.get_global_rect()
		_ok(id + " fits the screen", Rect2(Vector2.ZERO, vp).grow(1).encloses(r), r)
		await _shot(id)
		var keeper = w.get_children().filter(func(n): return n.get_script() == GameWindow)[0]
		await _drag(r.end + Vector2(1, 1), r.end + Vector2(-60, -50))
		_ok(id + " gets smaller", _near(w.size.x, r.size.x - 60) and _near(w.size.y, r.size.y - 50), [r.size, w.size])
		var small := w.get_global_rect()
		await _drag(_middle(small, 0, 0.5) - Vector2(3, 0), _middle(small, 0, 0.5) - Vector2(33, 0))
		_ok(id + " its left edge", small.position.x < 40 or _near(w.size.x, small.size.x + 30), [small, w.get_global_rect()])
		var titles := w.find_children("*", "Label", true, false).filter(func(l): return l.mouse_default_cursor_shape == Control.CURSOR_MOVE)
		small = w.get_global_rect()
		var at: Vector2 = titles[0].get_global_rect().position + Vector2(12, 8)
		await _drag(at, at + Vector2(25, 15))
		_ok(id + " is moved by its title", w.get_global_rect().position.is_equal_approx(small.position + Vector2(25, 15)), [small, w.get_global_rect()])
		await _twice(_middle(w.get_global_rect(), 1, 0.5) + Vector2(3, 0))
		_ok(id + " double click: as before", w.get_global_rect().is_equal_approx(r), [r, w.get_global_rect()])
		GameWindow.all()[keeper.id] = {"x": 20.0, "y": 20.0, "w": vp.x - 60.0, "h": vp.y - 60.0}
		await _shot(id + "_big")
		GameWindow.all()[keeper.id] = {"x": 20.0, "y": 20.0, "w": 260.0, "h": 200.0}
		await _shot(id + "_small")
		GameWindow.all().erase(keeper.id)
		w.visible = false
		up.visible = was
		await _wait()
	# A body with nothing on it is lower than most: it stops at the least height, and never jumps bigger.
	_body(0)
	var loot: Control = m.loot_window.panel
	loot.visible = true
	await _wait(8)
	var before := loot.get_global_rect()
	await _shot("player.body_empty")
	await _drag(before.end + Vector2(1, 1), before.end + Vector2(-400, -200))
	_ok("an empty body's window gets as small as windows go", _near(loot.size.x, 180) and _near(loot.size.y, 90), [before.size, loot.size])
	GameWindow.all().erase("player.body")
	m.loot_window.forget()
	m.dm.ui.visible = true
	m.set_process(true)


func _body(things: int) -> void:
	m.loot_window.who = {"id": "x"}
	m.loot_window.on_message({"type": "body", "who": {"id": "x"}, "name": "Skeleton Minion", "money": [{"label": "Silver", "n": 12, "path": "s"}] if things > 0 else [],
		"items": range(things).map(func(i): return {"id": str(i), "name": "Rusty thing with a long name, number %d" % i, "type": "misc", "n": 1 + i})})


# ---------------- Godot's own, and lists that pop up ----------------

func _godots() -> void:
	var tags = load("res://tag_editor.gd").new()
	m.dm.add_child(tags)
	tags.setup(load("res://asset_tags.gd").shared())
	tags.open("")
	await _wait()
	var r := Rect2(tags.position, tags.size)
	await _drag(r.end + Vector2(2, 2), r.end + Vector2(62, 42))
	_ok("a Godot window's corner", _near(tags.size.x, r.size.x + 60) and _near(tags.size.y, r.size.y + 40), [r.size, tags.size])
	var size: Vector2i = tags.size
	tags.hide()
	await _wait()
	tags.open("")
	await _wait()
	_ok("it opens as it was", tags.size == size, [size, tags.size])
	tags.hide()
	var dm = m.dm
	dm._make_look_popup()
	dm._popup_look(dm.top_bar)
	await _wait()
	var pop: Popup = dm.look_popup
	r = Rect2(pop.position, pop.size)
	await _drag(r.end - Vector2(3, 3), r.end + Vector2(57, -3))
	_ok("a list that pops up", pop.visible and _near(pop.size.x, r.size.x + 60), [r.size, pop.size])
	await _shot("popup")
	size = pop.size
	pop.hide()
	dm._popup_look(dm.top_bar)
	await _wait()
	if DisplayServer.get_name() != "headless":  # (there Godot's popup() ignores the size it is given)
		_ok("it opens as wide", pop.size.x == size.x, [size, pop.size])
	pop.hide()
	p.reset_layout()
	_ok("Reset layout: all sizes gone", GameWindow.all().is_empty())
