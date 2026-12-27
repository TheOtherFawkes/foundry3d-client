extends "res://tests/body_check.gd"
# The most important check there is: a real click on every kind of thing, as the GM in Scene and in Play mode and
# as a player, on open land and in a carved cave, with the Selection window closed, with all four places taken,
# and pushed off the screen. Every time the window has to be there, on the screen, with name, facts and picture.
# Needs a screen (or xvfb-run) and an own settings folder: tools/check_clicks.sh, which build.sh runs.
#   SHOTS=<folder>: pictures     ONLY=land_gm, cave_gm, land_player or cave_player: that part

const LAND := {"format": 1, "sky": {"k": "day"},
	"rooms": [{"p": [[-6, -6], [6, -6], [6, 6], [-6, 6]], "h": 2.5}],
	"lines": [{"a": [14, -4], "b": [14, 4], "h": 2.0}, {"a": [20, -4], "b": [20, 4], "h": 2.0, "st": "kit:plaster"}],
	"doors": [[0, 6, 1, 0, "secret name", 0], [14, 0, 2, 0, "hidden one", 0], [14, -2.5, 1, 1, "", 0]],
	"ramps": [{"a": [26, 0], "b": [29, 0], "w": 2, "y0": 0, "y1": 2, "k": "stairs"}],
	"props": [["chest", 2, 2, 0, 1, -1], ["crate", -2, 2, 0, 1, -1, 0, 1, 0, "Script name"], ["barrel", 10, 3, 0, 1, -1]],
	"effects": [[3, -3, "fire", 0]],
	"lighting": {"on": false, "amb": 0.6},
	"lights": [{"x": -3, "z": -3, "y": 0, "b": 3, "d": 6, "c": "ffcc88", "neg": 0, "on": ""}],
	"sounds": [{"x": 0, "z": -4, "y": 0, "s": "drip", "r": 6, "v": 0.5, "on": ""}],
	"stickers": [{"t": "stone", "p": [-4, 0, 0], "n": [0, 1, 0], "r": 0, "w": 1.5, "h": 1.5}],
	"spawn": [4, 0, 0]}
const TITLES := {"laid": "Rope"}

var dm
var clicks := 0
var shots := OS.get_environment("SHOTS")
var one := ""                  # what is being clicked, for the report


func _ready() -> void:
	get_window().size = Vector2i(1600, 900)
	RenderingServer.render_loop_enabled = false  # (picking needs no picture, and drawing without a graphics card is slow)
	var parts := {"land_gm": _land_gm, "cave_gm": _cave_gm, "land_player": _land_player, "cave_player": _cave_player}
	var only := OS.get_environment("ONLY")
	for part in parts.values() if only == "" else [parts[only]]:
		m = load("res://main.tscn").instantiate()
		add_child(m)
		await _wait(20)
		dm = m.dm
		await part.call()
		m.queue_free()
		await _wait(10)
	print("CLICK CHECK: %d clicks, %d problems" % [clicks, bad])
	get_tree().quit(1 if bad else 0)


func _mid(c: Control) -> Vector2:
	return c.get_global_rect().get_center()


func _shot(id: String) -> void:
	if shots == "":
		return
	RenderingServer.render_loop_enabled = true
	await _wait(6)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(shots.path_join(id + ".png"))
	RenderingServer.render_loop_enabled = false


# A click as the mouse makes one.
func _click(at: Vector2, shift := false) -> void:
	clicks += 1
	Input.warp_mouse(at)  # (what asks where the mouse is gets the real one)
	await _wait(1)
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	Input.parse_input_event(move)
	Input.flush_buffered_events()
	await _wait(1)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		e.pressed = down
		e.shift_pressed = shift
		e.position = at
		e.global_position = at
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await _wait(1)
	await _wait(2)


func _drag(from: Vector2, to: Vector2) -> void:
	for step in [[from, false, null], [from, true, true], [from.lerp(to, 0.5), true, null], [to, true, null], [to, false, false]]:
		Input.warp_mouse(step[0])
		await _wait(1)
		var e: InputEventMouse
		if step[2] == null:
			e = InputEventMouseMotion.new()
		else:
			e = InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_LEFT
			e.pressed = step[2]
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if step[1] else 0
		e.position = step[0]
		e.global_position = step[0]
		Input.parse_input_event(e)
		Input.flush_buffered_events()
		await _wait(2)


# ---------------- The GM ----------------

func _start_gm(scene_name: String) -> void:
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack"], "initiative": "party"})
	await _wait(10)
	dm.loaded_scene = scene_name
	dm.shown_scene = scene_name
	dm._mark_saved()
	dm.send = func(d): sent.append(d)


func _folk(scene_name: String, at: Array) -> void:
	_msg({"type": "bodies", "scene": scene_name, "all": true, "first": true, "gone": [], "list": [
		_dead("d", "Dead Skeleton", at[1].x, at[1].z, {"y": at[1].y})]})
	_msg({"type": "positions", "scene": scene_name, "playersScene": scene_name,
		"enemies": [{"id": "a", "name": "Bones", "type": "skeleton-minion", "x": at[0].x, "y": at[0].y, "z": at[0].z, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false, "ns": 1}],
		"players": [{"userId": "p1", "name": "Mike", "x": at[4].x, "y": at[4].y, "z": at[4].z, "rot": 0.0},
			{"userId": "p2", "name": "Ann", "x": at[2].x, "y": at[2].y, "z": at[2].z, "rot": 0.0},
			{"userId": "p3", "name": "Dead Berta", "x": at[3].x, "y": at[3].y, "z": at[3].z, "rot": 0.0, "down": "dead"}]})
	_msg({"type": "loot", "scene": scene_name, "shown": true, "items": [{"id": "1", "name": "Rope", "count": 2, "x": at[5].x, "z": at[5].z, "y": at[5].y, "look": "crate"}]})


const CHARS := [["creature", {"t": "char", "i": "a", "p": false}], ["dead creature", {"t": "char", "i": "d", "p": false}],
	["player", {"t": "char", "i": "p2", "p": true}], ["dead player", {"t": "char", "i": "p3", "p": true}], ["laid item", {"t": "laid", "i": "1"}]]


func _land_gm() -> void:
	await _start_gm("land")
	_check(await dm.view.load_data(LAND), "(the scene is there)")
	dm.triggers = [{"id": "t1", "name": "Trap", "cells": {"10,-3": true, "11,-3": true}, "script": "WHEN player ENTERS\nSAY \"Hi\""}]
	dm.checkpoints = [{"name": "Start", "x": 10.0, "z": 0.0, "y": 0.0}]
	dm._redraw_logic()
	_folk("land", [Vector3(8, 0, 9), Vector3(10, 0, 9), Vector3(12, 0, 9), Vector3(14, 0, 9), Vector3(-9, 0, 9), Vector3(-9, 0, 3)])
	await _wait(40)
	var v = dm.view
	var built := [["object", {"t": "prop", "i": _prop("chest")}], ["light", {"t": "light", "i": 0}], ["sound", {"t": "sound", "i": 0}],
		["effect", {"t": "effect", "i": v.effects.keys()[0]}], ["door", {"t": "door", "i": 0}], ["hidden door", {"t": "door", "i": 1}],
		["stairs", {"t": "ramp", "i": 0}], ["sticker", {"t": "sticker", "i": 0}], ["spawn point", {"t": "spawn", "i": 0}],
		["checkpoint", {"t": "checkpoint", "i": 0}], ["trigger", {"t": "zone", "i": 0}], ["floor", {"t": "room", "i": 0}], ["wall", {"t": "seg", "i": -1}]]
	for play in [false, true]:
		dm._set_edit_mode(not play)
		await _wait(5)
		for thing in CHARS + built:
			for how in ["closed", "replaced", "off the screen"]:
				await _gm_click(thing[0], thing[1], how, play)
		await _extras(play)


func _prop(kind: String) -> int:
	for id in dm.view.props:
		if dm.view.props[id]["kind"] == kind:
			return id
	return -1


# Where to click to get this one: its middle on the screen, with the camera on it.
func _aim(r: Dictionary) -> Vector2:
	var at := Vector3.ZERO
	match r["t"]:
		"room":
			at = Vector3(1.5, 0, 0)
		"seg":
			at = Vector3(14, 1.0, 1.8)
		"zone":
			at = Vector3(10, 0.37, -3)
		_:
			var lines: PackedVector3Array = dm.picker.outline(r)
			if lines.is_empty():
				return Vector2(-1, -1)
			var box := AABB(lines[0], Vector3.ZERO)
			for q in lines:
				box = box.expand(q)
			at = box.get_center()
	dm.focus = at
	dm._update_camera()
	return dm.camera.unproject_position(at)


func _hide_window(how: String) -> void:
	dm._set_selection([])
	dm.builder.clear_selection()
	dm.laid.clear()
	var p = dm.panels
	p.close_window("dm.selection")
	if how == "replaced":
		var four: Array = ["dm.tool", "dm.library", "dm.world", "dm.keys"]
		for id in four:
			p.close_window(id)
		for i in 4:
			p._slot_list()[i] = four[i]
		p._layout_slots()
	elif how == "off the screen":
		p._float_list().append({"id": "dm.selection", "x": 5000.0, "y": 3000.0})
		p._layout_slots()
	await _wait(2)
	dm.picker.forget()


func _gm_click(what: String, r: Dictionary, how: String, play: bool) -> void:
	await _hide_window(how)
	var others_before: Array = dm.panels.slot_ids.duplicate()
	var at := _aim(r)
	await _wait(2)
	await _click(at)
	one = "%s, %s, window %s" % ["Play" if play else "Scene", what, how]
	var picked: Array = _picked(play)
	var right: bool = picked.size() == 1 and picked[0]["t"] == r["t"] and (r["i"] is int and r["i"] == -1 or str(picked[0]["i"]) == str(r["i"]))
	var why := _window_wrong()
	if how == "replaced" and dm.panels.slot_ids != others_before:
		why += " it took the place of another window"
	_check(right and why == "", one + ("" if right else ": picked %s" % str(picked)) + ("" if why == "" else ":" + why))
	if how == "closed":
		await _shot(("play_" if play else "scene_") + what.replace(" ", "_"))


func _picked(play: bool) -> Array:
	var out: Array = dm.selection.map(func(i): return {"t": "char", "i": i}) + dm.picked_players.map(func(i): return {"t": "char", "i": i}) + dm.laid.picked.map(func(i): return {"t": "laid", "i": i})
	return out + ([dm.play_pick] if play and not dm.play_pick.is_empty() else dm.builder.sel if not play else [])


# "" = Selection is on the screen and says what it is about.
func _window_wrong() -> String:
	var out := ""
	var card = dm.card
	var box: Control = card.get_parent()
	if not dm.panels.is_open("dm.selection") or not box.is_visible_in_tree():
		return " no window"
	var screen := get_viewport().get_visible_rect()
	var r: Rect2 = card.get_global_rect()
	if not card.visible or not screen.grow(2).encloses(Rect2(r.position, Vector2(r.size.x, minf(r.size.y, 60.0)))):
		out += " its top isn't on the screen (%s)" % r
	if not dm.inspect_type.is_visible_in_tree() or dm.inspect_type.text.strip_edges() == "":
		out += " it doesn't say what it is"
	return out


func _extras(play: bool) -> void:
	var mode := "Play: " if play else "Scene: "
	# A click on nothing, and one with the window closed by hand, open nothing.
	await _hide_window("closed")
	dm.focus = Vector3(60, 0, 60)
	dm._update_camera()
	await _wait(2)
	await _click(get_viewport().get_visible_rect().size / 2.0)
	_check(_picked(play).is_empty() and not dm.panels.is_open("dm.selection"), mode + "a click on open land picks nothing and opens nothing: %s" % str(_picked(play)))
	# The same thing again, after the window was closed.
	var at := _aim(CHARS[0][1])
	await _wait(2)
	await _click(at)
	dm.panels.close_window("dm.selection")
	await _wait(2)
	await _click(at)
	_check(dm.panels.is_open("dm.selection"), mode + "a click on what is picked already brings the closed window back")
	# The box takes the dead too.
	await _hide_window("closed")
	dm.focus = Vector3(11, 0, 9)
	dm.zoom = 14.0
	dm._update_camera()
	await _wait(2)
	var a: Vector2 = dm.camera.unproject_position(Vector3(6.8, 0, 7.4))
	var b: Vector2 = dm.camera.unproject_position(Vector3(15.4, 0, 10.8))
	await _drag(a, b)
	await _wait(3)
	if play:
		_check(dm.selection.has("a") and dm.selection.has("d") and dm.picked_players.has("p2") and dm.picked_players.has("p3"), "Play: the box picks the living and the dead: %s %s" % [dm.selection, dm.picked_players])
		_check(dm.panels.is_open("dm.selection"), "Play: ... and shows the window")
	# Everyone.
	await _hide_window("replaced")
	dm.focus = Vector3(60, 0, 60)
	dm._update_camera()
	dm._fill_folk()
	var pop: PopupMenu = dm.folk_menu.get_popup()
	var names := range(pop.item_count).map(func(i): return pop.get_item_text(i))
	var i: int = range(pop.item_count).filter(func(k): return str(pop.get_item_metadata(k)) == "p:p3")[0]
	_check(names.any(func(t): return t.begins_with("Bones")) and names.has("Dead Skeleton") and names.has("Mike") and names.has("Ann"), mode + "Everyone lists them all: %s" % str(names))
	pop.index_pressed.emit(i)
	await _wait(4)
	while not dm.cam_glide.is_empty():
		await _wait(1)
	_check(dm.picked_players == ["p3"] and dm.focus.distance_to(m.others["p3"]["node"].position) < 1.5 and _window_wrong() == "", mode + "a click there picks Dead Berta, goes there and shows the window" + _window_wrong())
	await _shot("everyone_play" if play else "everyone_scene")


func _cave() -> Dictionary:
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.PRESETS["Carved cave"].duplicate()
	o.merge({"seed": 4, "climb": 14.0, "loops": 1.0, "clutter": 0.0}, true)
	var made: Dictionary = Gen.generate(o)
	await dm.view.load_data(made["scene"])
	while not dm.view.rock.work():
		await get_tree().process_frame
	await _wait(3)
	return made["cave"]


# Places in the chambers, the highest and the lowest among them.
func _cave_spots(cave: Dictionary) -> Array:
	var out: Array = []
	var rock = dm.view.rock
	for i in cave["chambers"].size():
		var c: Vector2 = cave["chambers"][i]["c"]
		var y: float = load("res://carved_gen.gd")._floor(cave, i, c)
		for by in [Vector2.ZERO, Vector2(1.6, 0), Vector2(-1.6, 0), Vector2(0, 1.6), Vector2(0, -1.6), Vector2(1.6, 1.6)]:
			var q: Vector2 = c + by
			var p := Vector3(q.x, rock.near(q, y + 0.2, 1.0), q.y)
			if p.y > -INF and rock.gap(p, 0.4) >= 0.0:
				out.append(p)
	return out


func _cave_gm() -> void:
	await _start_gm("cave")
	var spots := _cave_spots(await _cave())
	var step := maxi(1, spots.size() / 6)
	var at: Array = range(6).map(func(k): return spots[k * step])
	print("in the cave at heights %s" % str(at.map(func(p): return snappedf(p.y, 0.1))))
	_folk("cave", at)
	await _wait(40)
	for play in [false, true]:
		dm._set_edit_mode(not play)
		await _wait(5)
		for thing in CHARS:
			for how in ["closed", "replaced", "off the screen"]:
				await _gm_click("cave, " + thing[0], thing[1], how, play)


# ---------------- A player ----------------

func _start_player(scene_name: String, load_it: Callable, at: Array) -> void:
	m.link.user_id = "p1"
	var hud = JSON.parse_string(FileAccess.get_file_as_string("res://../rules-bot/systems/morkborg/data/hud.json"))
	_msg({"type": "system", "id": "morkborg", "can": ["attack"], "initiative": "party", "hud": hud})
	_msg({"type": "joined", "role": "player", "character": {"name": "Mike", "hp": 5, "maxHp": 5}, "position": {"x": at[4].x, "z": at[4].z, "y": at[4].y}})
	m.sheet.show_data({"name": "Mike", "weapons": [{"id": "w1", "name": "Sword", "equipped": true, "range": null}], "left": [{"text": "Mike"}], "right": [{"row": [{"button": "Attack", "action": {"kind": "attack", "itemId": "w1"}}, {"button": "Use", "action": {"kind": "use", "itemId": "u1"}}]}]})
	if load_it.is_valid():
		await load_it.call()
	m.load_state = ""
	m.load_name = scene_name
	m.in_scene = true
	m.look_mode = false
	m.thing_window.send = func(d): sent.append(d)
	await _wait(30)
	_folk(scene_name, at)
	await _wait(40)


# The player stands before it and looks at it. from: the side to look from.
func _face(at: Vector3, from: Vector3) -> Vector2:
	m.token.position = from
	var to := at - from
	m.token.rotation.y = atan2(-to.x, -to.z)
	m.look_pitch = 0.0
	m._update_camera()
	var eye: Vector3 = m.camera.global_position
	m.look_pitch = clampf(atan2(at.y - eye.y, Vector2(at.x - eye.x, at.z - eye.z).length()), -1.4, 1.4)
	m._update_camera()
	return m.camera.unproject_position(at)


func _player_click(what: String, r: Dictionary, from: Vector3, title: String) -> void:
	for how in ["closed", "open on something else", "off the screen"]:
		var w = m.thing_window
		w.close()
		m._clear_targets()
		m.roll_prompt.panel.visible = false
		if how == "open on something else":
			w.show_char("p:p2" if str(r["i"]) != "p2" else "e:a")
		var all: Dictionary = load("res://game_window.gd").all()
		all.erase("player.thing")
		if how == "off the screen":
			all["player.thing"] = {"x": 9000.0, "y": 9000.0}
		var lines: PackedVector3Array = w.picker.outline(r)
		var box := AABB(lines[0] if not lines.is_empty() else Vector3.ZERO, Vector3.ZERO)
		for q in lines:
			box = box.expand(q)
		m.look_mode = false
		var at := _face(box.get_center(), from)
		await _wait(3)
		sent.clear()
		await _click(at)
		await _wait(4)
		var why := ""
		var right: bool = str(w.thing.get("t", "")) == r["t"] and str(w.thing.get("i", "")) == str(r["i"])
		if not w.is_open():
			why = " no window"
		elif not get_viewport().get_visible_rect().grow(1).encloses(w.panel.get_global_rect()):
			why = " not on the screen: %s" % w.panel.get_global_rect()
		if w.title.text != title:
			why += " it says \"%s\"" % w.title.text
		if not w.card.is_visible_in_tree() or not w.card.facts.visible:
			why += " no facts"
		_check(right and why == "", "Player: %s, window %s" % [what, how] + ("" if right else ": picked %s" % str(w.thing)) + ("" if why == "" else ":" + why))
		if how == "closed":
			await _shot("player_" + what.replace(" ", "_").replace(",", ""))


func _land_player() -> void:
	var at := [Vector3(8, 0, 9), Vector3(10, 0, 9), Vector3(12, 0, 9), Vector3(14, 0, 9), Vector3(-9, 0, 9), Vector3(-9, 0, 3)]
	await _start_player("land", func(): await m.view.load_data(LAND), at)
	var front := Vector3(0, 0, 1.4)
	await _player_click("creature", CHARS[0][1], at[0] + front, "Bones")
	await _player_click("dead creature", CHARS[1][1], at[1] + front, "Dead Skeleton")
	await _player_click("player", CHARS[2][1], at[2] + front, "Ann")
	await _player_click("dead player", CHARS[3][1], at[3] + front, "Dead Berta")
	await _player_click("laid item", CHARS[4][1], at[5] + front, "Rope (x2)")
	await _player_click("object", {"t": "prop", "i": _prop("chest")}, Vector3(2, 0, 3.6), "Chest")
	await _player_click("object with a script name", {"t": "prop", "i": _prop("crate")}, Vector3(-2, 0, 3.8), "Crate")
	await _player_click("effect", {"t": "effect", "i": m.view.effects.keys()[0]}, Vector3(3, 0, -1), "Fire")
	await _player_click("sticker", {"t": "sticker", "i": 0}, Vector3(-4, 0, 1.4), dm.Textures.label("stone"))
	await _player_click("door", {"t": "door", "i": 0}, Vector3(0, 0, 4.6), "Door")
	var w = m.thing_window
	var labels := func() -> Array: return w._acts.get_children().filter(func(b): return not b.disabled).map(func(b): return b.text)
	_check(labels.call() == ["Open"], "Player: a door can be opened there: %s" % str(labels.call()))
	# A hidden door is a wall.
	w.close()
	await _click(_face(Vector3(14, 1.0, 0), Vector3(12, 0, 0)))
	_check(not w.is_open(), "Player: a hidden door gives nothing away")
	# What can be done, by real presses.
	await _click(_face(at[5] + Vector3(0, 0.2, 0), at[5] + front))
	await _wait(3)
	_check(labels.call().has("Take") and labels.call().has("Move it"), "Player: the item can be taken and moved: %s" % str(labels.call()))
	sent.clear()
	await _click(_mid(w._acts.get_children().filter(func(b): return b.text == "Take")[0]))
	_check(sent.any(func(d): return d["type"] == "loot-take" and d["id"] == "1"), "Player: Take takes it: %s" % str(sent))
	await _click(_face(at[1] + Vector3(0, 0.2, 0), at[1] + front))
	await _wait(3)
	_check(labels.call().has("Search"), "Player: a body can be searched: %s" % str(labels.call()))
	await _click(_face(at[0] + Vector3(0, 0.6, 0), at[0] + front))
	await _wait(3)
	_check(labels.call().any(func(t): return t.begins_with("Attack")) and m.my_targets == ["e:a"], "Player: a creature is the target and can be attacked: %s" % str(labels.call()))
	var all_words := " ".join(PackedStringArray(w.panel.find_children("*", "Label", true, false).map(func(l): return l.text)))
	_check(not all_words.contains("hit point") and not all_words.contains("4 of 4"), "Player: no hit points of creatures")
	# While looking around the click counts for the middle of the screen.
	w.close()
	m.look_mode = true
	_face(at[2] + Vector3(0, 0.6, 0), at[2] + front)
	await _wait(3)
	await _click(Vector2(100, 700))
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_check(w.is_open() and w.title.text == "Ann" and w.status.text.contains("frees the mouse"), "Player: looking around, too")
	await _key(KEY_ESCAPE)
	_check(not w.is_open(), "Player: Esc closes it")
	m.look_mode = false
	_msg({"type": "about", "key": "x", "list": [], "first": true, "last": true})


func _cave_player() -> void:
	m.link.user_id = "p1"
	var spots := _cave_spots(await _cave())
	var step := maxi(1, spots.size() / 6)
	var at: Array = range(6).map(func(k): return spots[k * step])
	await _start_player("cave", Callable(), at)
	for k in CHARS.size():
		var i: int = [0, 1, 2, 3, 5][k]
		var from := Vector3.INF
		for turn in 12:  # a side with room to stand on
			var q := Vector2(at[i].x, at[i].z) + Vector2.from_angle(turn * TAU / 12.0) * 1.4
			var p := Vector3(q.x, m.view.rock.near(q, at[i].y, 0.6), q.y)
			if p.y > -INF and m.view.rock.gap(p, 0.35) >= 0.0:
				from = p
				break
		if from == Vector3.INF:
			_check(false, "(no room beside spot %d)" % i)
			continue
		await _player_click("cave, " + CHARS[k][0], CHARS[k][1], from, ["Bones", "Dead Skeleton", "Ann", "Dead Berta", "Rope (x2)"][k])
