extends Node
# Checks the GM's menus against docs/ui-rules.md. Run it with tools/check_menus.sh.
#
# It starts the game as a GM without a server, goes through every tool and every
# kind of selection, and writes down which controls show. It fails when
# - a control shows that is not in tests/menu_list.txt, or one in the list is gone
#   (after a wanted change: check_menus.sh --write, then read the difference),
# - the same button shows in two places at once,
# - a control has no tooltip,
# - a window covers the top bar, the tool strip or the bottom line, or is wider than
#   a quarter of the screen, or needs scrolling sideways,
# - a game script reports an error (check_menus.sh looks for those).
# With SHOTS=<folder> it saves a picture of every state.

const LIST := "res://tests/menu_list.txt"
const DmFrame := preload("res://dm_frame.gd")
# The same word on two buttons that do different things, and why that is right.
const TWICE := {
	"Reset this trigger": "World: the one chosen in its list; Selection: the zone that was clicked",
	"Play": "the mode button; in Music each sound has its own play button",
	"×": "every window and row has its own",
	"▼": "every window's list of what to show",
	"Objects": "the tool; in the Library, show only objects",
	"Set for all": "one for hit points, one for height, each beside its number",
	"Remove": "in Music: the picked tracks out of their playlist, and one for each row of a scene's mix or combat music",
	"Up": "in Music: one for each row of the fights' tracks, here and everywhere",
	"Loop": "in Music: one for the picked tracks, one for each row of a scene's mix",
	"Music": "the window's button; in it, what a playlist is",
	"In": "one for each character", "Out": "one for each character",
}

var m
var dm
var found := {}                # "where | control" -> {state: true}
var problems: Array = []
var shots := OS.get_environment("SHOTS")


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--size="):  # (without a screen --resolution does nothing)
			var xy := a.trim_prefix("--size=").split("x")
			get_window().size = Vector2i(int(xy[0]), int(xy[1]))
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack", "abilities", "morale", "reaction", "giveBetter", "partyInitiative", "misery", "graves"], "initiative": "party",
		"initiativeWords": {"party": "party d6", "individual": "individual d20", "hint": "Click to switch."},
		"gmRolls": [{"rule": "misery", "name": "Misery check", "hint": "The daily roll."}, {"rule": "giveBetter", "name": "Party gets better", "hint": "One more for everybody.", "party": true}],
		"creatureRolls": [{"rule": "morale", "name": "Morale check", "hint": "Whether it flees."}, {"rule": "reaction", "name": "Reaction", "hint": "How it takes to the players."}, {"rule": "giveBetter", "name": "Gets better", "hint": "One more for each.", "many": true}]})
	_msg({"type": "enemy-types", "types": [{"id": "skeleton-minion", "name": "Skeleton Minion"}, {"id": "skeleton-warrior", "name": "Skeleton Warrior"}]})
	await _wait(20)
	dm = m.dm
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.clean({"rooms": 5, "clutter": 0.4, "roofs": false})
	o["seed"] = 4
	await dm.view.load_data(Gen.generate(o)["scene"])
	dm.loaded_scene = "crypt"
	dm.shown_scene = "crypt"
	dm._mark_saved()
	await _wait(30)
	await _scene_tools()
	await _scene_selections()
	await _play()
	await _windows()
	_check_list()
	for p in problems:
		print("PROBLEM: ", p)
	print("MENU CHECK: %d controls, %d problems" % [found.size(), problems.size()])
	get_tree().quit(1 if not problems.is_empty() else 0)


func _wait(n := 6) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _scene_tools() -> void:
	for g in DmFrame.TOOLS["scene"]:
		for t in g[1]:
			dm._set_tool(t[0])
			await _look("Scene, tool " + t[1])
	dm._on_template(dm.trigger_templates.find("MUSIC \"Sound\""))
	dm._set_tool("trigger")
	await _look("Scene, tool Trigger zone, a music line")
	dm._on_template(0)
	dm._set_tool("light")
	for k in [1, 2, 0]:
		dm.fx_panel.kind.select(k)
		dm.fx_panel._pick_kind(k)
		if k > 0:
			await _look("Scene, tool Light with " + ["Darkness", "Smoke or fog"][k - 1])
	dm._set_tool("objects")
	dm.scatter_check.button_pressed = true
	await _look("Scene, tool Objects with Scatter")
	dm.scatter_check.button_pressed = false
	for down in [false, true]:  # a scene in the hand, and put down
		dm.join.arrived({"name": "Mill", "scene": {"sky": {"k": "day"}, "rooms": [{"p": [[0, 0], [4, 0], [4, 4], [0, 4]], "h": 2.5}]}})
		if down:
			await dm.join.put_down()
		await _look("Scene, a scene added" + (", put down" if down else ""))
		if down:
			dm.undo_step(false)
		dm.join.let_go()
	dm._set_tool("smooth")
	dm.smoother.mask.mode.select(1)
	dm.smoother.mask.mode.item_selected.emit(1)
	dm.smoother.mask.pick({"t": "grass"})
	await _look("Scene, tool Smooth edges with a mask")
	dm.smoother.mask.mode.select(0)
	dm.smoother.mask.mode.item_selected.emit(0)
	for k in 3:
		dm._set_tool("walls")
		dm.builder.new_walls.use({"type": k})
		dm.builder.new_walls.show_used()
		await _look("Scene, tool Walls, type %d" % k)
	dm.builder.new_walls.use({"type": 0})


func _scene_selections() -> void:
	dm._set_tool("select")
	var view = dm.view
	var props: Array = view.props.keys()
	var edge: Array = view.wall_parts[0]["edge"] if view.wall_parts[0].has("edge") else []
	var picks := {"object": [{"t": "prop", "i": props[0]}], "two objects": [{"t": "prop", "i": props[0]}, {"t": "prop", "i": props[1]}]}
	if not view.rooms.is_empty():
		picks["room"] = [{"t": "room", "i": 0}]
	if not view.lines.is_empty():
		picks["wall"] = [{"t": "line", "i": 0}]
	if view.lines.size() > 1:
		picks["two walls"] = [{"t": "line", "i": 0}, {"t": "line", "i": 1}]
	if not edge.is_empty():
		picks["wall section"] = [dm.builder._seg_entry(view.wall_parts[0])]
		picks["two wall sections"] = [dm.builder._seg_entry(view.wall_parts[0]), dm.builder._seg_entry(view.wall_parts[1])]
	if not view.doors.is_empty():
		picks["door"] = [{"t": "door", "i": 0}]
	for what in picks:
		for e in picks[what]:  # (an object that was gone for a while has another number)
			if e["t"] == "prop" and not view.props.has(e["i"]):
				e["i"] = view.props.keys()[props.find(e["i"])]
		props = view.props.keys()
		dm.builder.show_pick(picks[what][0])
		dm.builder.sel = picks[what]
		dm.builder._sync_controls()
		await _look("Scene, picked " + what)
	dm.builder.clear_selection()


func _play() -> void:
	dm._set_edit_mode(false)
	_msg({"type": "positions", "scene": "crypt", "players": [], "enemies": [
		{"id": "a", "name": "Skeleton 1", "type": "skeleton-minion", "x": 0.0, "z": 0.0, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false},
		{"id": "b", "name": "Skeleton 2", "type": "skeleton-warrior", "x": 1.0, "z": 0.0, "rot": 0.0, "hp": 6, "maxHp": 6, "dead": false}]})
	await _wait(10)
	for t in [["select", "Select"], ["measure", "Measure"], ["place", "Creature"], ["item", "Item"]]:
		dm._use_gm_tool(t[0])
		await _look("Play, tool " + t[1])
	dm._use_gm_tool("select")
	dm._set_selection(["a"])
	for f in dm.creature_box.find_children("*", "FoldableContainer", true, false):
		f.folded = false  # what is under "More" counts too
	await _look("Play, picked creature")
	dm.open_status()
	_msg({"type": "status-list", "first": true, "last": true, "list": [{"id": "stun", "name": "Stunned", "img": ""}]})
	await _look("Play, Status effects...", {"Status effects": dm.status_window.get_child(0, false)})
	dm.status_window.hide()
	_msg({"type": "groups", "scene": "crypt", "first": true, "list": [["r", "Rats"]], "who": [["e:a", ["r"]]]})
	dm.open_groups()
	await _look("Play, Groups...", {"Groups": dm.groups_window.get_child(0, false)})
	dm.groups_window.hide()
	dm.open_turn_rules()
	_msg({"type": "turn-rules", "scene": "crypt", "all": {}, "here": {}, "fight": null, "config": null, "usual": {
		"counts": [{"id": "attacks", "name": "Attacks", "hint": ""}, {"id": "actions", "name": "Actions", "hint": ""}],
		"character": {"move": "9", "attacks": "1 per hand", "actions": "no limit"}, "creature": {"move": "9", "attacks": "1", "actions": "no limit"}}})
	await _look("Play, Turn rules...", {"Turn rules": dm.turn_rules.get_child(0, false)})
	dm.turn_rules.hide()
	dm.open_fill()
	_msg({"type": "fill-info", "first": true, "last": true, "strength": 20, "party": [{"name": "Gret", "strength": 20}], "money": {"path": "system.silver", "label": "Silver"},
		"levels": [{"id": "easy", "name": "Easy", "fight": 10, "treasure": 20}], "sources": [{"id": "world:Actor", "of": "Actor", "kind": "world", "name": "All creatures of this world"}]})
	for i in 3:
		dm.fill._tabs.current_tab = i
		await _look("Play, Fill the scene..., " + dm.fill._tabs.get_tab_title(i), {"Fill the scene": dm.fill.get_child(0, false)})
	dm.fill.hide()
	dm._on_edit_look()
	await _look("Play, Change look...", {"Character editor": m.look_editor.default_button.get_parent(), "Character editor ": m.look_editor.placed_check.get_parent()})
	m._close_npc_edit()
	dm._open_looks({"id": "a"}, "Skeleton")
	_msg({"type": "looks", "who": {"id": "a"}, "name": "Skeleton", "art": "", "draw": "3d", "first": true, "last": true, "list": [{"id": "e", "w": 1, "model": "mage", "look": null}]})
	await _look("Play, Looks of its kind...", {"Looks of its kind": dm.looks_window.get_child(0, false)})
	dm.looks_window.hide()
	dm._set_selection(["a", "b"])
	# (the second one looks like an object, which has no animations of its own)
	var folk := func(model: String) -> Dictionary: return {"type": "positions", "scene": "crypt", "players": [], "enemies": [
		{"id": "a", "name": "Skeleton 1", "type": "skeleton-minion", "x": 0.0, "z": 0.0, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false},
		{"id": "b", "name": "Skeleton 2", "type": "skeleton-warrior", "model": model, "x": 1.0, "z": 0.0, "rot": 0.0, "hp": 6, "maxHp": 6, "dead": false}]}
	_msg(folk.call("table"))
	await _look("Play, picked two creatures")
	_msg(folk.call(""))
	dm._set_selection(["a"])
	for o in [["wanders and runs away", {"move": "wander", "centre": [0, 0, 0], "flee": {"on": 1, "from": "groups", "except": 1, "groups": ["r"]}}, "wander"], ["patrols, stopped", {"move": "patrol", "points": [[0, 0, 0], [1, 0, 0]]}, "held"]]:
		var own: Dictionary = dm.Behave.START.duplicate(true)
		for k in o[1]:
			if k == "flee":
				own["flee"].merge(o[1][k], true)
			else:
				own[k] = o[1][k]
		_msg({"type": "behaviours", "scene": "crypt", "first": true, "list": [{"id": "a", "own": own, "doing": o[2], "script": false}]})
		await _look("Play, a creature that " + o[0])
	dm._set_selection([])
	dm._set_edit_mode(true)


# The windows that don't change with the tool: opened one by one, and every kind of map.
func _windows() -> void:
	var tracks := {"mode": "loop", "list": [{"id": "a.b", "s": "battle.ogg", "n": "Battle", "v": 0.4}]}
	_msg({"type": "music-list", "files": [], "combat": tracks.merged({"on": true}),
		"lists": [{"id": "a", "name": "Tavern", "layer": "music", "way": "order", "ids": ["a.a", "a.b"]}, {"id": "r", "name": "Rain", "layer": "ambience", "way": "all", "ids": []}],
		"list": [{"id": "a.a", "p": "a", "path": "drums.ogg", "name": "Drums", "list": "Tavern", "layer": "music", "v": 0.4, "playing": true},
			{"id": "a.b", "p": "a", "path": "battle.ogg", "name": "Battle", "list": "Tavern", "layer": "music", "v": 0.4}]})
	_msg({"type": "hush", "on": true})
	dm.mixer._tracks = ["a.a"]
	dm.mixer._dirty = true
	for f in dm.mixer._track_tree.get_viewport().find_children("*", "FoldableContainer", true, false):
		f.folded = false
	dm.view.mix = [{"p": "a", "n": "Tavern", "l": "music"}, {"id": "a.b", "s": "battle.ogg", "n": "Battle", "l": "music", "v": 0.4, "loop": 0}]
	dm.view.combat = tracks.duplicate(true)
	dm.mixer.sync_scene()
	for mode in DmFrame.WINDOWS:
		dm._set_edit_mode(mode == "scene")
		for w in DmFrame.WINDOWS[mode]:
			m.panels.open_all(false)
			m.panels.open_window(w[0])
			await _look("%s, window %s" % [mode.capitalize(), w[1]])
			if not m.panels.is_open(w[0]):
				problems.append("%s: the window %s does not open" % [mode, w[1]])
	dm._set_edit_mode(true)
	m.panels.open_all(false)
	m.panels.open_window("dm.generator")
	for i in dm.generator._kind.item_count:
		dm.generator._kind.select(i)
		dm.generator._show_kind()
		await _look("Generator, " + dm.generator._kind.get_item_text(i).get_slice(" (", 0))
		if dm.generator._made.visible:
			var now: String = dm.generator._pick(dm.generator._made)
			dm.generator._select(dm.generator._made, "procedural" if now == "modular" else "modular")
			dm.generator._change_made()
			await _look("Generator, %s, %s" % [dm.generator._kind.get_item_text(i).get_slice(" (", 0), dm.generator._pick(dm.generator._made)])
			dm.generator._select(dm.generator._made, now)
			dm.generator._change_made()
	dm.generator._apply(dm.generator.Gen.PRESETS["Town"])
	await _look("Generator, village houses")
	dm.generator._more.button_pressed = true
	await _look("Generator, village houses, more")
	dm.generator._more.button_pressed = false
	dm.generator._apply(dm.generator.Gen.PRESETS["Forest"])
	dm.generator._more_land.button_pressed = true
	await _look("Generator, Landscape, more")
	dm.generator._more_land.button_pressed = false
	dm.generator._apply(dm.generator.Gen.PRESETS["Town"])
	dm.fx_panel.lighting_on.button_pressed = true
	m.panels.open_window("dm.world")
	await _look("World with lighting")
	m.panels.close_window("dm.generator")
	m.panels.open_window("dm.chat")
	m.roll_log.gm_chat.table_button.button_pressed = true
	m.roll_log.gm_chat.table_button.pressed.emit()
	await _look("Chat and dice with roll tables")
	m.roll_log.gm_chat.table_button.button_pressed = false
	m.roll_log.gm_chat.table_button.pressed.emit()
	m.panels.close_window("dm.chat")
	m.panels.open_window("dm.handouts")
	_msg({"type": "chat-people", "list": [{"id": "p1", "name": "Mike", "who": "Gret", "gm": false, "on": true}]})
	dm.handout_ui.whom.select(1)
	dm.handout_ui._update()
	await _look("Handouts, for some players")
	dm.handout_ui.whom.select(0)
	dm.handout_ui._update()
	_msg({"type": "chat-people", "list": []})
	m.panels.close_window("dm.handouts")
	dm.open_splash()
	_msg({"type": "splash", "picture": "", "usual": ""})
	await _wait(3)
	_walk(dm.splash, "Log-in picture", "File > Log-in picture...", {})
	dm.splash.hide()
	dm.view.set_sky({})
	dm.builder.sync_sky()
	await _look("World with a sky")
	dm.view.set_sky({"h": 9.0})
	dm.builder.sync_sky()
	await _look("World with a fixed hour")
	dm.view.set_sky({"c": 1})
	_msg({"type": "clock", "t": 66600, "hours": 24, "mins": 60, "secs": 60, "run": "speed", "speed": 1.0, "sky": null, "light": null})
	dm.builder.sync_sky()
	await _look("World with the world clock")
	dm.builder.clock_ui.open_curves()
	await _wait(3)
	_walk(dm.builder.clock_ui.curves_window, "Day and night", "World > Day and night curves...", {})
	if shots != "":
		await RenderingServer.frame_post_draw
		dm.builder.clock_ui.curves_window.get_texture().get_image().save_png(shots.path_join("curves.png"))
	dm.builder.clock_ui.curves_window.hide()
	dm.view.set_sky({})
	dm.builder.sync_sky()
	dm.view.set_weather({"k": "rain"})
	dm.builder.sync_weather()
	await _look("World with rain")
	var house := FileAccess.open("user://house.glb", FileAccess.WRITE)
	house.store_buffer(load("res://tests/test_house.gd").new().make())
	house.close()
	dm.model_ui.read("user://house.glb", dm.model_ui._use)
	while dm.model_ui._task >= 0 or dm.view.hull.busy():
		await get_tree().process_frame
	await _look("World of a 3D model")
	dm.view.set_hull({})
	dm.model_ui.sync()
	dm.travel_ui._on.button_pressed = true
	await _look("World of a travel scene")
	dm._set_edit_mode(false)
	await _look("Play, World of a travel scene")
	dm._set_edit_mode(true)
	dm.travel_ui._on.button_pressed = false
	dm._set_edit_mode(false)
	dm.view.set_weather_over({"k": "snow"})
	dm.builder.sync_weather()
	m.panels.open_window("dm.world")
	await _look("Play, World with other weather")
	dm._set_logic({"triggers": [{"id": "t1", "name": "Trap", "cells": [[0, 0]], "script": "WHEN player ENTERS\nONCE\nSAY \"Hm\""}]})
	_msg({"type": "trigger-state", "scene": "crypt", "ran": {"t1": {"n": 1, "spent": true, "who": []}}})
	_msg({"type": "graves", "on": true, "first": true, "last": true, "list": [{"id": "a", "n": 0, "name": "Gret", "what": "", "how": ""}]})
	await _look("Play, World with triggers")
	m.panels.open_window("dm.selection")
	dm.play_pick = {"t": "zone", "i": 0}
	await _look("Play, picked trigger zone")
	dm.play_pick = {}
	dm._set_logic(null)
	dm._set_edit_mode(true)
	m.panels.reset_layout()


# Writes down what shows now, and checks it.
# more = {name: control}: only these, which are in none of the GM's windows.
func _look(state: String, more := {}) -> void:
	await _wait(6)
	var seen := {}
	for name in more:
		_walk(more[name], name.strip_edges(), state, seen)
	for p in [["Top bar", dm.top_bar], ["Tool strip", dm.frame.strip], ["Bottom line", dm.frame.line]] if more.is_empty() else []:
		_walk(p[1], p[0], state, seen)
	for id in m.panels.panels if more.is_empty() else {}:
		if str(id).begins_with("dm."):
			_walk(m.panels.panels[id]["panel"], m.panels.panels[id]["title"], state, seen)
	for text in seen:
		if seen[text].size() > 1 and not TWICE.has(text):
			problems.append("%s: \"%s\" shows %d times (%s)" % [state, text, seen[text].size(), ", ".join(seen[text])])
	_fits(state)
	if shots != "":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(shots.path_join(state.replace(", ", "_").replace(" ", "-").replace("/", "") + ".png"))


func _walk(n: Node, where: String, state: String, seen: Dictionary) -> void:
	for c in n.get_children():
		if not (c is Control) or not c.is_visible_in_tree():
			continue
		if c is ScrollBar or c.get_script() != null and str(c.get_script().resource_path).contains("addons"):
			continue  # (the inspector's own fields differ per thing)
		if c is BaseButton or c is Range or (c is LineEdit and not n is SpinBox) or c is TextEdit or c is ItemList or c is Tree:
			var text: String = c.text if c is Button and not c is OptionButton else ""
			var label := text
			if label == "" or c.has_meta("id"):
				label = _name_of(c)
			var key := "%s | %s | %s" % [where, c.get_class(), label]
			if not found.has(key):
				found[key] = {}
			found[key][state] = true
			if (c as Control).tooltip_text == "" and not _inherited_tip(c):
				var p := "no tooltip: " + key
				if not p in problems:
					problems.append(p)
			if text != "" and not c.has_meta("id"):
				if not seen.has(text):
					seen[text] = []
				seen[text].append(where)
			if c is SpinBox:
				continue
		_walk(c, where, state, seen)


# A control inside a row that has the tooltip.
func _inherited_tip(c: Control) -> bool:
	var p := c.get_parent()
	return p is Control and p.tooltip_text != ""


# What a control without a text of its own is called: the label before it, else its tooltip.
func _name_of(c: Control) -> String:
	var p := c.get_parent()
	for i in range(c.get_index() - 1, -1, -1):
		var b := p.get_child(i)
		if b is Label and b.text != "" and b.visible:
			return b.text
		if b is BaseButton or b is Range or b is LineEdit:
			break
	return c.tooltip_text.get_slice("\n", 0).left(60)


func _fits(state: String) -> void:
	var size := get_viewport().get_visible_rect().size
	var room := Rect2(dm.frame.strip.size.x, dm.top_bar.size.y, size.x, size.y - dm.top_bar.size.y - dm.frame.line.size.y).grow(1.0)
	if dm.frame.strip.get_combined_minimum_size().y > dm.frame.strip.size.y + 1.0:
		_once("the tool strip is cut off at %s" % size)
	for bar in [dm.top_bar, dm.frame.line, dm.frame.strip]:
		if bar.get_global_rect().end.x > size.x + 1.0 or bar.get_global_rect().end.y > size.y + 1.0:
			_once("a bar reaches past the screen at %s" % size)
	for id in m.panels.panels:
		var p: Control = m.panels.panels[id]["panel"]
		if not str(id).begins_with("dm.") or not p.is_visible_in_tree():
			continue
		var s := p.get_parent()
		while s != null and not s is ScrollContainer:
			s = s.get_parent()
		if s == null:
			continue
		var r: Rect2 = s.get_global_rect()
		if not room.encloses(r):
			_once("%s: window %s %s is not between the bars %s" % [state, id, r, room])
		if r.size.x > size.x * m.panels._share(id, size) + 20.0 * float(m.panels.WIDE.has(id)) + 1.0:
			_once("%s: window %s is wider than it may be (%d)" % [state, id, r.size.x])
		if p.get_combined_minimum_size().x > r.size.x + 1.0:
			_once("window %s needs scrolling sideways at %d wide (%d > %d; %s; because of %s)" % [id, size.x, p.get_combined_minimum_size().x, r.size.x, state, _widest(p)])


# The innermost control that makes `c` as wide as it is.
func _widest(c: Control) -> String:
	for k in c.get_children():
		if k is Control and k.visible and k.get_combined_minimum_size().x > c.get_combined_minimum_size().x - 24.0:
			return _widest(k)
	return "%s \"%s\" %s" % [c.get_class(), c.get("text") if "text" in c else c.name, c.get_combined_minimum_size()]


func _once(text: String) -> void:
	if not text in problems:
		problems.append(text)


# The list of every control, with where it is and when it shows.
func _check_list() -> void:
	var lines: Array = []
	for key in found:
		var on: Array = found[key].keys()
		lines.append(key + (" | " + "; ".join(on) if on.size() < 12 else " | (often)"))
	lines.sort()
	if "--write" in OS.get_cmdline_user_args():
		var f := FileAccess.open(LIST, FileAccess.WRITE)
		f.store_string("\n".join(lines) + "\n")
		print("Written: ", LIST)
		return
	var old := FileAccess.get_file_as_string(LIST).strip_edges().split("\n")
	for l in lines:
		if not l in old:
			problems.append("not in menu_list.txt: " + l)
	for l in old:
		if not l in lines:
			problems.append("in menu_list.txt but not found: " + l)
