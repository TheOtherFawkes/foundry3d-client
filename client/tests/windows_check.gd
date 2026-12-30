extends Node
# Moves and sizes the game's windows with the mouse, as the GM and as a player would, and
# checks that they keep it: godot --headless --path client res://tests/windows_check.tscn
# With SHOTS=<folder> (in a window: xvfb-run) it saves pictures of them wide and narrow.
# Use an own XDG_DATA_HOME, or it changes your own layout.

const GameWindow := preload("res://game_window.gd")
const Edges := preload("res://window_edges.gd")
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
	await _browsers()
	await _grabbing()
	await _room()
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
	m.thing_window.set_process(false)  # (or it closes, as nothing was clicked)
	var c: Dictionary = {"player.character": m.sheet.panel, "player.look": m.look_editor.panel, "player.character_look": m.look_editor.panel, "player.macros": m.macro_editor.panel,
		"player.import": m.sheet_import.panel, "player.rolls": m.roll_log.panel, "player.characters": m.char_creator.panel,
		"gm.new_creature": m.dm.npc_dialog.panel, "settings": m.settings._settings_panel, "player.body": m.loot_window.panel, "player.hud_editor": m.hud.editor.window,
		"player.trade": m.trade_window.panel, "player.shop": m.shop_window.panel, "player.thing": m.thing_window.panel, "player.handouts": m.handouts.panel}
	for id in c:
		var w: Control = c[id]
		var up := w.get_parent()
		var was: bool = up.visible
		up.visible = true
		if id == "player.character":
			m.sheet.status.text = ""
			m.sheet.show_data({"name": "Gret", "left": [{"text": "Gret", "size": 26, "tone": "head"}, {"line": true},
				{"row": [{"text": "HP  3 / 5", "size": 18, "width": 150}, {"button": "-1", "action": {"kind": "hp", "delta": -1}}, {"button": "+1", "action": {"kind": "hp", "delta": 1}}]},
				{"row": [{"choice": [["short", "Short rest"], ["long", "Long rest"]], "form": "rest", "field": "length"}, {"tick": "Infected", "form": "rest", "field": "infected"}, {"button": "Rest", "action": {"kind": "rest", "length": "short"}, "form": "rest"}]},
				{"text": "Raised by wolves. ".repeat(12), "size": 13, "wrap": true}],
				"right": [{"section": "EQUIPMENT"}] + range(12).map(func(i): return {"row": [{"text": "Rope, thing number %d" % i, "grow": true, "tip": "A rope."}, {"button": "Use", "action": {"kind": "use", "itemId": str(i)}}]})})
		if id == "player.look":
			m.look_editor.open({})
		if id == "player.character_look":
			m.look_editor.open({}, "", false, {}, m.sheet.tab_names())
		if id == "player.import":
			m.sheet_import.on_message({"type": "import-preview", "result": {"source": "form", "name": "Gret", "character": "Gret", "class": "Fanged Deserter", "hp": 3, "hpMax": 5,
				"form": [{"id": "class", "label": "Class", "kind": "text"}, {"id": "hp", "label": "HP now", "kind": "number", "min": 0, "max": 9}, {"id": "hpMax", "label": "HP max", "kind": "number", "min": 1, "max": 9},
					{"id": "weapons", "label": "Weapons", "kind": "list", "rows": 3}, {"id": "equipment", "label": "Equipment", "kind": "list", "rows": 5}, {"id": "description", "label": "Description", "kind": "long", "rows": 6}],
				"weapons": ["Mace d6"], "equipment": ["Rope", "Torch x4"], "description": "Long text. ".repeat(40)}})
		if id == "player.rolls":
			m.roll_log.on_message({"type": "roll-log", "start": true, "list": range(8).map(func(i): return {"id": str(i), "who": "Gret", "what": "Attack", "vs": "Skeleton",
				"rolls": [{"formula": "d20+1", "d": [[20, 13, 1]], "plus": 1, "total": 14}], "dr": 12, "result": "Hit", "good": true, "text": "A long note about what happened here, told in many words. ".repeat(3)})})
		if id == "player.body":
			_body(12)
		if id == "player.trade":
			var things := range(12).map(func(i): return {"id": str(i), "name": "Rusty thing with a long name, number %d" % i, "type": "misc", "n": 1 + i, "part": i > 0, "give": 0})
			m.trade_window.on_message({"type": "trade", "id": 1, "seq": 0, "v": 1, "with": {"name": "Karva"}, "mine": {"items": things, "money": [{"label": "Silver", "path": "s", "n": 12, "give": 0}]}, "theirs": {"items": things.slice(0, 3)}})
		if id == "player.shop":
			m.shop_window.id = "x"
			m.shop_window.on_message({"type": "shop", "id": "x", "name": "Old Karva", "money": {"label": "Silver", "path": "s", "n": 40},
				"wares": range(12).map(func(i): return {"id": str(i), "name": "Rusty thing with a long name, number %d" % i, "type": "misc", "n": 1 + i, "stack": i > 0, "price": 5 * i}),
				"mine": range(3).map(func(i): return {"id": "m%d" % i, "name": "Rope, thing number %d" % i, "type": "misc", "n": 1, "price": 2})})
		if id == "player.thing":
			m.thing_window.title.text = "Rusty thing with a long name, lying about"
			m.thing_window.card.show_words(["Old and rusty, and told about in many words. ".repeat(20)])
		if id == "player.handouts":
			m.handouts.is_gm = func(): return false
			m.handouts.on_message({"type": "handouts", "first": true, "last": true, "list": range(6).map(func(i): return {"id": str(i), "name": "A letter, number %d" % i, "pages": []})})
			m.handouts._asked = "1"
			m.handouts.on_message({"type": "handout", "id": "1", "name": "A letter found on the body of the miller", "first": true, "last": true, "list": [{"t": "Dear brother, they come at night. ".repeat(60)}]})
		if id == "settings":
			m.settings.open()
		elif id == "gm.new_creature":
			m.dm.npc_dialog.open()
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
		var mine := {"x": 20.0, "y": 20.0, "w": maxf(r.size.x, 320.0), "h": r.size.y}
		GameWindow.all()[keeper.id] = mine
		var grow := func(d: Vector2):
			mine["w"] += d.x
			mine["h"] += d.y
			await _wait(4)
		var tabs := w.find_children("*", "TabContainer", true, false)
		if tabs.is_empty():
			await _uses_room(id, w, grow)
		else:
			for i in tabs[0].get_tab_count():
				tabs[0].current_tab = i
				await _wait(3)
				mine["w"] = maxf(r.size.x, keeper._need(Vector2(30, 0)).x)  # (below that it scrolls sideways)
				await _uses_room(id + ", " + tabs[0].get_tab_title(i), w, grow)
				mine["w"] += 300.0
				await _shot(id + "_tab%d" % i)
				mine["w"] -= 300.0
			tabs[0].current_tab = 0
		GameWindow.all()[keeper.id] = {"x": 20.0, "y": 20.0, "w": vp.x - 60.0, "h": vp.y - 60.0}
		await _shot(id + "_big")
		GameWindow.all()[keeper.id] = {"x": 20.0, "y": 20.0, "w": 260.0, "h": 200.0}
		await _shot(id + "_small")
		# The title stays where it is while everything else scrolls.
		await _wait(4)
		var title_at: Vector2 = titles[0].get_global_rect().position
		var inside: Control = keeper._scroll.get_child(0)
		var inside_at := inside.global_position.y
		keeper._scroll.scroll_vertical = 100000
		await _wait(3)
		_ok(id + " very small: its contents scroll", inside.global_position.y < inside_at - 5.0 or inside.size.y <= keeper._scroll.size.y + 1.0, [w.size, inside.size])
		_ok(id + " very small: its title stays", titles[0].get_global_rect().position.is_equal_approx(title_at) and w.get_global_rect().grow(1).encloses(titles[0].get_global_rect()) \
			and keeper._scroll.get_global_rect().position.y >= titles[0].get_global_rect().end.y - 1, [title_at, titles[0].get_global_rect(), w.get_global_rect()])
		keeper._scroll.scroll_vertical = 0
		GameWindow.all().erase(keeper.id)
		if id == "settings":
			m.settings.close()
		if id == "player.shop":
			m.shop_window.forget()
		w.visible = false
		up.visible = was
		await _wait()
	# The same window as the GM's editor of somebody's data.
	var who := [{"id": "x"}]
	m.sheet.edit.open(who)
	m.sheet.edit.on_message({"type": "stats", "who": who, "all": false, "names": ["Skeleton"], "count": 1, "kinds": [{"name": "Skeleton", "count": 1}], "itemTypes": [["weapon", "Weapon"]],
		"fields": [{"p": "a", "l": "Hit points", "k": "text", "v": "4", "g": ""}, {"p": "b", "l": "Attack", "k": "text", "v": "d6", "g": "Fight"}, {"p": "c", "l": "Description", "k": "html", "v": "Bones. ".repeat(60), "g": "Fight"}], "items": []})
	var stats := {"x": 20.0, "y": 20.0, "w": 700.0, "h": 540.0}
	GameWindow.all()["gm.stats"] = stats
	await _uses_room("gm.stats", m.sheet.panel, func(d: Vector2):
		stats["w"] += d.x
		stats["h"] += d.y
		await _wait(4))
	stats["w"] = 1100.0
	await _shot("gm.stats_big")
	stats["w"] = 300.0
	await _shot("gm.stats_small")
	GameWindow.all().erase("gm.stats")
	m.sheet.edit.close()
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
	await _godot_room()
	p.reset_layout()
	_ok("Reset layout: all sizes gone", GameWindow.all().is_empty())


# The browsers, sized by hand: they open as big again, also after the game was closed.
func _browsers() -> void:
	var dm = m.dm
	var opens := {
		"Browse": func():
			dm.library.browse()
			return dm.library._viewer,
		"Clutter": func():
			dm.generator._edit_clutter()
			return dm.generator._clutter,
		"Sounds": func():
			dm.mixer.picker.open("")
			return dm.mixer.picker,
	}
	var ids := {"Browse": "gm.browse", "Clutter": "gm.clutter", "Sounds": "gm.sounds"}
	for what: String in opens:
		var w: Window = opens[what].call()
		await _wait(8)
		var r := Rect2(w.position, w.size)
		await _drag(r.end + Vector2(2, 2), r.end + Vector2(-118, -78))
		var size: Vector2i = w.size
		_ok(what + ": its corner sizes it", _near(size.x, r.size.x - 120) and size.y < r.size.y - 40.0, [r.size, size])
		await get_tree().create_timer(0.8).timeout
		GameWindow._all = null  # (the game was ended by force: only what stands in the file is left)
		_ok(what + ": saved while it is open", _near(float(GameWindow.all().get(ids[what], {}).get("w", 0.0)), size.x), GameWindow.all())
		w.hide()
		await _wait(8)
		GameWindow._all = null
		opens[what].call()
		await _wait(8)
		_ok(what + ": opens as big again", w.size == size, [size, w.size])
		w.hide()
		await _wait(8)
	p.reset_layout()
	var key: String = p._slot_key()
	p.slots[key] = ["", "", "", ""]
	p.floats[key] = [{"id": "dm.library", "x": 300.0, "y": 100.0}]
	p._layout_slots()
	await _wait(8)
	var r: Rect2 = p.float_frames["dm.library"]["frame"].get_global_rect()
	await _drag(r.end + Vector2(2, 2), r.end + Vector2(82, 62))
	var big: Vector2 = p.float_frames["dm.library"]["frame"].size
	_ok("Library: its corner sizes it", _near(big.x, r.size.x + 80) and _near(big.y, r.size.y + 60), [r.size, big])
	p.close_window("dm.library")
	await _wait(8)
	p.places = {}
	p.floats = {}
	p._load()
	p.open_window("dm.library")
	await _wait(8)
	var now: Vector2 = p.float_frames["dm.library"]["frame"].size if p.float_frames.has("dm.library") else Vector2.ZERO
	_ok("Library: opens as big again", now.is_equal_approx(big), [big, now])
	p.reset_layout()


# The edges can be grabbed 5 % of the shorter side beside the window, and no further.
func _grabbing() -> void:
	_ok("5 % of the shorter side", is_equal_approx(Edges.beside(Vector2(1000, 600)), 30.0) and is_equal_approx(Edges.beside(Vector2(100, 900)), 6.0))
	var key: String = p._slot_key()
	p.slots[key] = ["", "", "", ""]
	p.floats[key] = [{"id": "dm.library", "x": 300.0, "y": 100.0, "w": 600.0, "h": 500.0}]
	p._layout_slots()
	await _wait(8)
	var f: Control = p.float_frames["dm.library"]["frame"]
	await _drag(_middle(f.get_global_rect(), 1, 0.5) + Vector2(24, 0), _middle(f.get_global_rect(), 1, 0.5) + Vector2(64, 0))
	_ok("Library: grabbed 24 px beside it", _near(f.size.x, 640) and _near(f.size.y, 500), f.size)
	await _drag(f.get_global_rect().end + Vector2(20, -10), f.get_global_rect().end + Vector2(60, 20))
	_ok("Library: grabbed at its corner", _near(f.size.x, 680) and _near(f.size.y, 530), f.size)
	await _drag(_middle(f.get_global_rect(), 1, 0.5) + Vector2(34, 0), _middle(f.get_global_rect(), 1, 0.5) + Vector2(64, 0))
	_ok("Library: not grabbed 34 px beside it", _near(f.size.x, 680), f.size)
	p.reset_layout()
	var w: Window = m.dm.mixer.picker
	w.open("")
	await _wait(8)
	var r := Rect2(w.position, w.size)
	await _drag(r.end + Vector2(20, 20), r.end + Vector2(60, 50))
	_ok("Sounds: grabbed 20 px beside its corner", _near(w.size.x, r.size.x + 40) and _near(w.size.y, r.size.y + 30), [r.size, w.size])
	w.hide()
	await _wait(8)
	p.reset_layout()


# ---------------- Contents use the room ----------------

# Lists, text fields, sliders and pictures that are to be as wide as their window lets them.
func _growing(c: Node, out: Array) -> Array:
	for k in c.get_children():
		if not k is Control or not k.is_visible_in_tree() or k is SpinBox or k is ScrollBar:
			continue
		if k is LineEdit and k.max_length in range(1, 9):
			continue  # (a time of day: more room is no use to it)
		if k is Slider or k is LineEdit or k is TextEdit or k is ItemList or k is Tree or k is TabContainer:
			out.append(k)
			if k is TabContainer:
				_growing(k, out)
		else:
			_growing(k, out)
	return out


func _name_it(c: Control) -> String:
	var before := ""
	for i in c.get_index():
		var b := c.get_parent().get_child(i)
		if b is Label:
			before = b.text
	return "%s \"%s\"" % [c.get_class(), before if before != "" else c.tooltip_text.left(40)]


# size_it: makes the window that much bigger than it is now.
func _uses_room(what: String, window: Node, size_it: Callable) -> void:
	await _wait(3)
	var was := {}
	for c in _growing(window, []):
		was[c] = c.size
	await size_it.call(Vector2(300, 0))
	for c in was:
		if is_instance_valid(c) and c.is_visible_in_tree():
			_ok("%s: wider with its window: %s" % [what, _name_it(c)], c.size.x > was[c].x + 5.0, [was[c].x, c.size.x])
	await size_it.call(Vector2(-300, 0))
	# (on a low screen some windows are too full to get by without scrolling)
	if get_viewport().get_visible_rect().size.y > 1000 and was.keys().any(func(c): return c is ItemList or c is Tree or c is TextEdit or c is TabContainer):
		await size_it.call(Vector2(0, 500))  # (some have to scroll before that)
		_ok("%s: a list gets higher with its window" % what, was.keys().any(func(c): return is_instance_valid(c) and not c is LineEdit and c.size.y > was[c].y + 40.0))
		await size_it.call(Vector2(0, -500))


func _room() -> void:
	var DmFrame = load("res://dm_frame.gd")
	var dm = m.dm
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.clean({"rooms": 5, "clutter": 0.4, "roofs": false})
	o["seed"] = 4
	await dm.view.load_data(Gen.generate(o)["scene"])
	dm.loaded_scene = "crypt"
	dm.shown_scene = "crypt"
	dm._mark_saved()
	await _wait(20)
	for g in DmFrame.TOOLS["scene"]:
		for t in g[1]:
			dm._set_tool(t[0])
			await _gm_room("dm.tool", "Tool settings of " + t[1])
	dm._set_tool("trigger")
	dm._set_logic({"triggers": [{"id": "t1", "name": "Trap", "cells": [[0, 0]], "script": "WHEN player ENTERS\nSAY \"Hm\""}]})
	await _gm_room("dm.tool", "A trigger")
	dm._set_logic(null)
	dm._set_tool("select")
	var view = dm.view
	var picks := {"object": {"t": "prop", "i": view.props.keys()[0]}, "room": {"t": "room", "i": 0}, "wall": {"t": "line", "i": 0}, "door": {"t": "door", "i": 0}}
	view.lights.append({"x": 0.0, "z": 0.0, "y": 1.5, "b": 4.0, "d": 8.0, "c": "ffffff", "neg": 0, "on": 1})
	picks["light"] = {"t": "light", "i": view.lights.size() - 1}
	for k in picks:
		dm.builder.show_pick(picks[k])
		dm.builder.sel = [picks[k]]
		dm.builder._sync_controls()
		await _gm_room("dm.selection", "Selection of a " + k)
	dm.builder.clear_selection()
	for i in dm.generator._kind.item_count:
		dm.generator._kind.select(i)
		dm.generator._show_kind()
		await _gm_room("dm.generator", "Generator, " + dm.generator._kind.get_item_text(i))
	await _gm_room("dm.library", "Library")
	dm.fx_panel.lighting_on.button_pressed = true
	view.set_sky({"k": "day", "h": 12.0})
	dm.builder.sync_sky()
	view.set_weather({"k": "rain"})
	dm.builder.sync_weather()
	dm.travel_ui._on.button_pressed = true
	for c in m.panels.panels["dm.world"]["panel"].find_children("*", "CheckBox", true, false):
		if c.text == "Fog in this scene":
			c.button_pressed = true
	await _gm_room("dm.world", "World with everything on")
	dm.travel_ui._on.button_pressed = false
	dm._set_edit_mode(false)
	m._on_module_message({"type": "positions", "to": "all", "from": "bot", "scene": "crypt", "players": [], "enemies": [
		{"id": "a", "name": "Skeleton 1", "type": "skeleton-minion", "x": 0.0, "z": 0.0, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false}]})
	await _wait(10)
	for t in ["select", "place", "item"]:
		dm._use_gm_tool(t)
		await _gm_room("dm.tool", "Play, tool " + t)
	dm._use_gm_tool("select")
	dm._set_selection(["a"])
	await _gm_room("dm.selection", "Selection of a creature")
	dm._set_selection([])
	for w in ["dm.library", "dm.combat", "dm.world", "dm.chat", "dm.handouts"]:
		await _gm_room(w, "Play, " + w)
	dm._set_edit_mode(true)
	p.reset_layout()


func _gm_room(id: String, what: String) -> void:
	var key: String = p._slot_key()
	p.slots[key] = ["", "", "", ""]
	p.floats[key] = [{"id": id, "x": 230.0, "y": 60.0, "w": 330.0, "h": 380.0}]
	p._layout_slots()
	await _wait(3)
	var e: Dictionary = p.float_frames[id]["entry"]
	await _uses_room(what, p.panels[id]["panel"], func(d: Vector2):
		e["w"] += d.x
		e["h"] += d.y
		await _wait(4))
	e["w"] = 700.0
	e["h"] = 600.0
	await _shot("room_" + what.replace(" ", "_").replace(",", "").replace("/", "").replace("(", "").replace(")", ""))


# Godot's windows and the lists under a button: the same question.
func _godot_room() -> void:
	var dm = m.dm
	var opens := {
		"Open scene": func(): dm._on_open(); return dm.open_dialog,
		"Tags": func():
			var t = load("res://tag_editor.gd").new()
			dm.add_child(t)
			t.setup(load("res://asset_tags.gd").shared())
			t.open("")
			return t,
		"Clean up": func(): dm.open_clean_up(); return dm.clean_up,
		"Status effects": func(): dm.open_status(); return dm.status_window,
		"Groups": func(): dm.open_groups(); return dm.groups_window,
		"Fill the scene": func(): dm.loaded_scene = "crypt"; dm._set_edit_mode(false); dm.open_fill(); return dm.fill,
		"Turn rules": func(): dm.open_turn_rules(); return dm.turn_rules,
		"Looks": func(): dm._open_looks({"type": "skeleton-minion"}, "Skeleton Minion"); return dm.looks_window,
		"Clutter": func(): dm.generator._edit_clutter(); return dm.generator._clutter,
		"Group": func(): dm.generator._open_group("wall"); return dm.generator._group_list,
		"Browse": func():
			var v = load("res://asset_viewer.gd").new()
			dm.library.add_child(v)
			v.open(dm.library)
			return v,
		"Day and night": func():
			var c = dm.builder.clock_ui
			c.open_curves()
			return c.curves_window,
		"Log-in picture": func(): dm.open_splash(); return dm.splash,
		"New handout": func(): dm.handout_ui._open_dialog("", {"text": "Dear brother"}); return dm.handout_ui.dialog,
		"Add sounds": func(): dm.mixer.picker.open(""); return dm.mixer.picker,
		"Texture list": func(): dm._open_look("wall"); return dm.look_popup,
		"Object list": func():
			var o = load("res://object_picker.gd").new()
			dm.add_child(o)
			o.open(dm.top_bar, "", func(_k): pass)
			return o,
		"Picture list": func():
			var o = load("res://picture_picker.gd").new()
			dm.add_child(o)
			o.open(dm.top_bar, "", "", func(_k): pass)
			return o,
	}
	for what in opens:
		var w: Window = opens[what].call()
		await _wait(8)
		if w == null or not w.visible:
			_ok(what + " opens", false)
			continue
		w.size = w.size.min(Vector2i(900, 480))
		var inside: Node = w
		await _wait(3)
		await _uses_room(what, inside, func(d: Vector2):
			w.size += Vector2i(d)
			await _wait(4))
		w.position = Vector2i(30, 50)
		w.size += Vector2i(300, 100)
		await _shot("godot_" + what.replace(" ", "_"))
		w.size = Vector2i(200, 200)
		await _shot("godot_" + what.replace(" ", "_") + "_small")
		w.hide()
		await _wait(3)
	dm._set_edit_mode(true)  # (Fill the scene is a window of Play mode)
