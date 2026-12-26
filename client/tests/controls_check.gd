extends "res://tests/menu_check.gd"
# Uses every control of the GM's windows with the mouse and the keyboard, in every state the menu
# check knows, and writes down what each did: to the scene, to the rules bot (messages), to the
# screen (windows, texts), to the game's own values, and to what the tool in use makes next.
# Run with tools/check_controls.sh (it needs a screen). Report: --out=<file>, one line per action:
#   where | kind | control | what was done | what changed
# "NOTHING" = nobody but the control itself noticed; "COVERED" = the click went to something else.

class Link extends "res://foundry_link.gd":
	var sent: Array = []
	var answer := Callable()   # (flicker_check.gd: what the rules bot says to it)

	func send_module(data: Dictionary) -> void:
		sent.append(data)
		if answer.is_valid():
			answer.call(data)

const InputActions := preload("res://input_actions.gd")
const SKIP := ["Quit", "Quit game", "Leave game...", "Reload scene"]  # (the last one waits for the rules bot: tools/check_reload.js)
# Values that change by themselves or say nothing.
const NOISE := ["quiet", "status_time", "undo_last", "undo_check", "frame_took", "now_state", "undo_pending_label", "undo_floors", "undo_grounds", "changed_controls", "_t_dark"]
const NOISY := ["marker", "picker", "assets", "link", "gizmo", "splash"]  # scripts
var PARTS := ["_scene_tools", "_scene_selections", "_play", "_windows", "_dialogs", "_player"]
const HERE := [Vector2(900, 480), Vector2(1010, 560)]

var out: FileAccess
var used := {}
var only := ""
var only_state := ""           # --state=<part of its name>: only those
var home := {}                 # the scene everything starts from
var gestures := {}             # state -> what the tool makes there with its settings as they are
var nothing := 0
var actions := 0
var state_now := ""
var bad := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = FileAccess.open(a.trim_prefix("--out="), FileAccess.WRITE)
		elif a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		elif a.begins_with("--state="):
			only_state = a.trim_prefix("--state=")
	get_window().size = Vector2i(1920, 1200)
	get_window().gui_embed_subwindows = true
	RenderingServer.render_loop_enabled = false
	m = load("res://main.tscn").instantiate()
	add_child(m)
	var link := Link.new()
	link.user_id = "gm"
	link.base_url = "http://127.0.0.1:9"
	m.add_child(link)
	m.link = link
	await _wait(20)
	await _start()
	dm = m.dm
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.clean({"rooms": 5, "clutter": 0.4, "roofs": false})
	o["seed"] = 4
	await dm.view.load_data(Gen.generate(o)["scene"])
	dm.loaded_scene = "crypt"
	dm.shown_scene = "crypt"
	dm._mark_saved()
	await _wait(30)
	var r: Dictionary = dm.view.rooms[0]
	var mid := Vector2.ZERO
	for p in r["pts"]:
		mid += p
	mid /= r["pts"].size()
	dm.focus = Vector3(mid.x, 0, mid.y)
	dm.zoom = 12.0
	dm._update_camera()
	home = dm._snapshot()
	for part in PARTS:
		if only == "" or only == part:
			await call(part)
	_done()
	print("CONTROLS CHECK: %d controls, %d actions, %d that changed nothing" % [used.size(), actions, nothing])
	get_tree().quit(bad)


func _done() -> void:
	pass


func _start() -> void:
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack", "abilities", "morale", "reaction", "partyInitiative", "misery", "graves"], "initiative": "party",
		"initiativeWords": {"party": "party d6", "individual": "individual d20", "hint": "Click to switch."},
		"gmRolls": [{"rule": "misery", "name": "Misery check", "hint": "The daily roll."}],
		"creatureRolls": [{"rule": "morale", "name": "Morale check", "hint": "Whether it flees."}, {"rule": "reaction", "name": "Reaction", "hint": "How it takes to the players."}]})
	_msg({"type": "enemy-types", "types": [{"id": "skeleton-minion", "name": "Skeleton Minion"}, {"id": "skeleton-warrior", "name": "Skeleton Warrior"}]})
	_msg({"type": "chat-people", "list": [{"id": "p1", "name": "Mike", "who": "Gret", "gm": false, "on": true}]})
	await _wait(20)


func _play() -> void:
	dm.content._picks["items"] = {"src": "world", "id": "i1", "name": "Rope", "type": "misc"}
	dm.content._show_picks()
	await super()


# ---------------- Every state: all controls in it that were not used yet ----------------

func _look(state: String, more := {}) -> void:
	if only_state != "" and not state.contains(only_state):
		return
	state_now = state
	if state == "Play, tool Item":
		_msg({"type": "content-list", "kind": "items", "packs": {}, "itemTypes": ["misc", "weapon"], "list": [{"src": "world", "id": "i1", "name": "Rope", "type": "misc"}, {"src": "world", "id": "i2", "name": "Axe", "type": "weapon"}]})
	await _wait(6)
	var places: Array = more.keys().map(func(n): return [str(n).strip_edges(), more[n]])
	if more.is_empty():
		places = [["Top bar", dm.top_bar], ["Tool strip", dm.frame.strip], ["Bottom line", dm.frame.line]]
		for id in m.panels.panels:
			if str(id).begins_with("dm."):
				places.append([m.panels.panels[id]["title"], m.panels.panels[id]["panel"]])
	var before := _hold()
	keep = _open_windows()
	if "--tools" in OS.get_cmdline_user_args():  # only what each tool makes
		if dm.edit_mode:
			gestures[state] = await _gesture()
			_say("Tool settings | The tool | -", "drag on the map", ", ".join(_diff_text({}, gestures[state])))
		return
	for p in places:
		var tried := {}
		while true:  # (using one may make the others anew)
			var next = null
			if opener.is_valid() and (not is_instance_valid(p[1]) or not (p[1].visible if p[1] is Window else p[1].is_visible_in_tree())):
				p[1] = await opener.call()
				await _wait(6)
				if p[1] == null:
					_say(state + " | Window | -", "open again", "NOTHING opened")
					break
			for c in _controls(p[1]):
				var key := "%s | %s | %s" % [p[0], c.get_class(), _label(c)]
				# The settings of a tool or of what is picked mean something else in each state.
				var full := key if not p[0] in ["Tool settings", "Selection"] else state + key
				if not tried.has(key) and not used.has(full):
					tried[key] = true
					used[full] = true
					next = [key, c]
					break
			if next == null:
				break
			if next[0].get_slice(" | ", 2) in SKIP:
				continue
			await _use(next[0], next[1], p[0])
			await _back(before)


func _controls(n: Node) -> Array:
	var list: Array = []
	for c in n.get_children(n is Window):
		if not c is Control or not c.is_visible_in_tree() or c is ScrollBar:
			continue
		if c is BaseButton or c is Range and not c is ProgressBar or (c is LineEdit and not n is SpinBox) or c is TextEdit or c is ItemList or c is Tree:
			list.append(c)
			if c is SpinBox:
				continue
		list.append_array(_controls(c))
	return list


func _label(c: Control) -> String:
	var t: String = c.text if c is Button and not c is OptionButton else ""
	return t if t != "" and not c.has_meta("id") else _name_of(c)


func _say(key: String, what: String, changed: String) -> void:
	actions += 1
	if changed.begins_with("NOTHING"):
		nothing += 1
	var line := "%s | %s | %s | %s" % [key, what, state_now, changed]
	if out != null:
		out.store_line(line.replace("\n", " "))
		out.flush()


# ---------------- Dialogs, and the players' windows ----------------

# Opens one with `open` and uses everything in the window that came (or in what `open` returns).
func _one(state: String, open: Callable) -> void:
	if only_state != "" and not state.contains(only_state):
		return
	opener = func():
		var before := _open_windows()
		var got = await open.call()
		await _wait(8)
		if got is Control:
			return got
		var new := _open_windows().filter(func(w): return not w in before)
		if new.is_empty():
			return null
		return new[0]
	var root = await opener.call()
	if root == null:
		_say(state + " | Window | -", "open", "NOTHING opened")
	else:
		overlay = root is Control and root.get_window() == get_window()
		root_now = root
		await _look(state, {state: root})
	opener = Callable()
	overlay = false
	root_now = null
	keep = []
	await _close()


func _dialogs() -> void:
	dm._set_tool("select")
	await _one("New scene", func(): dm._on_new())
	await _one("Open", func():
		dm._on_open()
		_msg({"type": "scene-list", "scenes": ["crypt", "hall", "mill"]}))
	await _one("Save as", func(): dm._on_save_as())
	await _one("Add a scene", func():
		dm.join.ask()
		_msg({"type": "scene-list", "scenes": ["crypt", "hall", "mill"]}))
	await _one("Remove all enemies", func(): dm._on_remove_all())
	await _one("Texture popup", func(): dm._open_look("wall"))
	await _one("Edit tags", func(): dm.library._editor.open(""))
	await _one("Clutter", func(): dm.generator._edit_clutter())
	await _one("Clean up", func():
		dm.open_clean_up()
		_msg({"type": "cleanup", "first": true, "last": true, "list": [{"id": "x", "name": "Old Gret", "kind": "character", "dead": true}]}))
	dm._set_edit_mode(false)
	await _one("Fill the scene", func():
		dm.open_fill()
		_msg({"type": "fill-info", "first": true, "last": true, "strength": 20, "party": [{"name": "Gret", "strength": 20}], "money": {"path": "system.silver", "label": "Silver"},
			"levels": [{"id": "easy", "name": "Easy", "fight": 10, "treasure": 20}], "sources": [{"id": "world:Actor", "of": "Actor", "kind": "world", "name": "All creatures of this world"}]}))
	await _one("New creature", func():
		dm.npc_dialog.open()
		_msg({"type": "char-options", "npc": true, "system": "morkborg", "systemTitle": "MB", "types": [{"id": "creature", "label": "Creature"}, {"id": "follower", "label": "Follower"}], "defaultType": "creature", "builder": null, "owned": []})
		return dm.npc_dialog.panel)
	dm._set_edit_mode(true)


func _player() -> void:
	dm.ui.visible = false
	await _one("Settings", func():
		m.settings.open()
		return m.settings._settings_panel)
	await _one("Game menu", func():
		m.settings.open_menu()
		return m.settings._menu_panel)
	await _one("Sheet", func():
		m.sheet.toggle()
		m.sheet.show_data(SHEET.duplicate(true))
		return m.sheet.panel)
	for tab in ["items", "abilities", "story"]:
		await _one("Sheet, " + tab, func():
			if not m.sheet.is_open():
				m.sheet.toggle()
			var with := SHEET.duplicate(true)
			var things := [{"id": "i1", "name": "Rope", "note": "x3", "groups": ["Usable"], "row": [{"button": "Use", "action": {"kind": "use", "itemId": "i1"}}]},
				{"id": "i2", "name": "Sword", "note": "d6", "on": true, "groups": ["Weapons"], "row": [], "more": [{"button": "To left hand", "action": {"kind": "hand", "itemId": "i2"}}]}]
			with["tabs"] = [{"id": "character", "name": "Character", "left": with["left"]}, {"id": "items", "name": "Items", "items": things, "search": true}, {"id": "abilities", "name": "Abilities", "left": with["right"], "items": things}]
			m.sheet.show_data(with)
			m.sheet.show_tab(tab)
			if m.sheet.lists.has(tab):
				m.sheet.lists[tab].picked = ""
				m.sheet.lists[tab].pick("i2")
				_msg({"type": "item-text", "itemId": "i2", "list": [{"h": "Sword", "n": 2}, {"t": "Sharp."}], "first": true, "last": true})
			if tab == "story":
				m.sheet.on_message({"type": "story", "of": "a:x", "who": "Me", "notes": "", "rich": false, "fixed": false, "list": [], "first": true, "last": true})
			return m.sheet.panel)
	await _one("Macros", func():
		if not m.macro_editor.is_open():
			m.macro_editor.toggle()
		_msg({"type": "macro-list", "macros": [{"id": "a", "name": "Spell", "script": "SAY \"Hm\""}]})
		return m.macro_editor.panel)
	await _one("Dice and chat", func():
		if not m.roll_log.is_open():
			m.roll_log.toggle()
		return m.roll_log.panel)
	await _one("Characters", func():
		m.char_creator.open()
		_msg({"type": "char-options", "npc": false, "system": "morkborg", "systemTitle": "MB", "types": [{"id": "character", "label": "Character"}], "defaultType": "character",
			"builder": {"label": "Class", "choices": [{"id": "c0", "name": "Scum", "group": ""}, {"id": "c1", "name": "Deserter", "group": ""}]},
			"owned": [{"actorId": "a1", "tokenId": "", "userId": "gm", "name": "Gret", "type": "character", "dead": false, "here": false, "current": true, "by": ""}, {"actorId": "a2", "tokenId": "", "userId": "", "name": "Karva", "type": "character", "dead": false, "here": false, "current": false, "by": ""}]})
		return m.char_creator.panel)
	await _one("Import", func():
		m.sheet_import.on_message({"type": "import-preview", "result": {"source": "form", "name": "Gret", "character": "Gret", "class": "Fanged Deserter", "hp": 3, "hpMax": 5,
			"form": [{"id": "class", "label": "Class", "kind": "text"}, {"id": "hp", "label": "HP now", "kind": "number", "min": 0, "max": 9}, {"id": "weapons", "label": "Weapons", "kind": "list", "rows": 3}],
			"weapons": ["Mace d6"], "equipment": ["Rope"], "description": "Long text."}})
		m.sheet_import.panel.get_parent().visible = true
		m.sheet_import.panel.visible = true
		return m.sheet_import.panel)
	await _one("Body", func():
		m.loot_window.who = {"id": "x"}
		_open(m.loot_window.panel)
		m.loot_window.on_message({"type": "body", "who": {"id": "x"}, "name": "Skeleton", "money": [{"label": "Silver", "n": 12, "path": "s"}], "items": [{"id": "1", "name": "Rope", "type": "misc", "n": 3}]})
		return m.loot_window.panel)
	await _one("Trade", func():
		m.trade_window.on_message({"type": "trade", "id": 1, "seq": 0, "v": 1, "with": {"name": "Karva"}, "mine": {"items": [{"id": "1", "name": "Rope", "type": "misc", "n": 3, "part": true, "give": 0}], "money": [{"label": "Silver", "path": "s", "n": 12, "give": 0}]}, "theirs": {"items": []}})
		_open(m.trade_window.panel)
		return m.trade_window.panel)
	await _one("Edit HUD", func():
		m.hud.editor.open()
		return m.hud.editor.window)
	for tab in 4:
		await _one("Character editor, tab %d" % tab, func():
			if not m.look_editor.is_open():
				m.look_editor.open({})
			var tabs: Array = m.look_editor.panel.find_children("*", "TabContainer", true, false)
			if not tabs.is_empty() and tab < tabs[0].get_tab_count():
				tabs[0].current_tab = tab
			return m.look_editor.panel)
	m.look_editor.close()
	dm.ui.visible = true


func _open(panel: Control) -> void:
	panel.get_parent().visible = true
	panel.visible = true


const SHEET := {"name": "Gret", "left": [{"text": "Gret", "size": 26, "tone": "head"}, {"line": true},
	{"row": [{"text": "HP  3 / 5", "size": 18, "width": 150}, {"button": "-1", "action": {"kind": "hp", "delta": -1}}]},
	{"row": [{"choice": [["short", "Short rest"], ["long", "Long rest"]], "form": "rest", "field": "length"}, {"tick": "Infected", "form": "rest", "field": "infected"}, {"button": "Rest", "action": {"kind": "rest", "length": "short"}, "form": "rest"}]}],
	"right": [{"section": "EQUIPMENT"}, {"row": [{"text": "Rope", "grow": true, "tip": "A rope."}, {"button": "Use", "action": {"kind": "use", "itemId": "1"}}]}]}


# ---------------- Using one ----------------

func _use(key: String, c: Control, where: String) -> void:
	if (c is BaseButton and c.disabled) or ((c is LineEdit or c is Range or c is TextEdit) and "editable" in c and not c.editable):
		_say(key, "-", "disabled")
		return
	if not await _show(c):
		return
	if not is_instance_valid(c) or not c.is_visible_in_tree():
		return
	var makes: bool = where == "Tool settings" and (dm.edit_mode or dm.gm_tool in ["place", "item"]) or where == "Generator"
	if makes and not gestures.has(state_now):
		gestures[state_now] = await _gesture()
		_say("Tool settings | The tool | -", "drag on the map", "makes " + ", ".join(_diff_text({}, gestures[state_now])) if gestures[state_now] != {} else "NOTHING made (%s)" % why)
		await _wait(2)
		if is_instance_valid(c):
			await _show(c)
	if c is OptionButton or c is MenuButton:
		var pop: PopupMenu = c.get_popup()
		if pop.item_count == 0:
			await _step(key, "open", c, func(): await _click(c), false)
			if pop.item_count == 0:
				return
		var was = c.selected if c is OptionButton else -1
		for i in mini(pop.item_count, 40):
			if not is_instance_valid(c) or not c.is_visible_in_tree():
				return
			pop = c.get_popup()
			if i >= pop.item_count or pop.is_item_separator(i) or c is OptionButton and i == was:
				continue
			var text := pop.get_item_text(i)
			if text in SKIP:
				continue
			await _step(key, "pick " + text, c, func(): await _choose(c, i), makes)
		if c is OptionButton and is_instance_valid(c) and c.is_visible_in_tree() and was >= 0 and c.selected != was:
			await _choose(c, was)
	elif c is ColorPickerButton:
		var was: Color = c.color
		await _step(key, "colour", c, func():
			await _click(c)
			c.color = Color.RED
			c.color_changed.emit(Color.RED)
			c.get_popup().hide(), makes)
		if is_instance_valid(c):
			c.color = was
			c.color_changed.emit(was)
	elif c is SpinBox:
		var was: float = c.value
		var next: float = was + maxf(c.step, (minf(c.max_value, was * 2 + 4) - was) * 0.5)
		if next > c.max_value and not c.allow_greater:
			next = (c.min_value + was) / 2
		await _step(key, "type %s (was %s)" % [snappedf(next, 0.01), was], c, func(): await _type(c.get_line_edit(), str(snappedf(next, maxf(c.step, 0.01)))), makes)
		if is_instance_valid(c) and c.is_visible_in_tree():
			await _type(c.get_line_edit(), str(was))
			if c.value != was:
				c.value = was
	elif c is Range:
		var was: float = c.value
		var r: float = (was - c.min_value) / (c.max_value - c.min_value)
		await _step(key, "slide", c, func(): await _click(c, Vector2(0.3 if r > 0.5 else 0.8, 0.5)), makes)
		if is_instance_valid(c):
			c.value = was
	elif c is LineEdit:
		var was: String = c.text
		await _step(key, "type", c, func(): await _type(c, "Skel"), makes)
		if is_instance_valid(c) and c.text != was and c.is_visible_in_tree():
			await _type(c, was)
	elif c is TextEdit:
		await _step(key, "type", c, func(): await _click(c); await _keys("X"), false)
	elif c is Tree:
		await _tree(key, c, makes)
	elif c is ItemList:
		if c.item_count == 0:
			_say(key, "-", "empty list")
			return
		await _step(key, "click a row", c, func():
			var at: Rect2 = c.get_item_rect(mini(1, c.item_count - 1))
			await _click_at(c, at.position + Vector2(20, at.size.y / 2)), makes)
	else:
		var toggles: bool = c.toggle_mode
		await _step(key, "click", c, func(): await _click(c), makes)
		if toggles and is_instance_valid(c) and c.is_visible_in_tree() and c.button_group == null:
			await _step(key, "click again", c, func(): await _click(c), false)


func _tree(key: String, c: Tree, makes: bool) -> void:
	var it := c.get_root()
	if it == null or it.get_first_child() == null:
		_say(key, "-", "empty list")
		return
	it = it.get_first_child()
	for n in 4:  # (tags with things in them are shut at first)
		if it.get_first_child() != null:
			it.collapsed = false
			it = it.get_first_child()
	for n in 40:
		if it == null or it.is_selectable(0) and not it.is_selected(0) and it.get_first_child() == null:
			break
		it = it.get_next_visible()
	if it == null:
		_say(key, "-", "nothing to pick in it")
		return
	await _step(key, "click " + it.get_text(0), c, func():
		c.scroll_to_item(it)
		await _wait(2)
		var at := c.get_item_area_rect(it, 0)
		await _click_at(c, at.position - Vector2(0, c.get_scroll().y) + Vector2(minf(40, at.size.x / 2), at.size.y / 2)), makes)


# Does it, and says what is different afterwards.
func _step(key: String, what: String, c: Control, act: Callable, makes: bool) -> void:
	var idle := _state(c)
	await _wait(3)
	var before := _state(c)
	m.link.sent.clear()
	covered = ""
	await act.call()
	await _wait(5)
	var after := _state(c if is_instance_valid(c) else null)
	var said: Array = []
	if covered != "":
		said.append("COVERED by " + covered)
	if before["scene"] != after["scene"]:
		said.append("scene: " + ", ".join(_scene_keys(before["scene"], after["scene"])))
	if not m.link.sent.is_empty():
		var types := {}
		for d in m.link.sent:
			types[str(d.get("type", "")) + (":" + str(d["what"]) if d.has("what") else "")] = true
		said.append("sent: " + ", ".join(types.keys()))
	for part in ["windows", "screen", "values"]:
		var diff: Array = []
		for k in after[part]:
			if after[part][k] != before[part].get(k) and idle[part].get(k) == before[part].get(k):
				diff.append(k)
		for k in before[part]:
			if part != "values" and not after[part].has(k) and idle[part].has(k):
				diff.append("-" + str(k))
		if not diff.is_empty():
			said.append("%s: %s%s" % [part, ", ".join(diff.slice(0, 6)), "" if diff.size() < 7 else " (+%d)" % (diff.size() - 6)])
	if makes and gestures.get(state_now) != null:
		if before["scene"] != after["scene"]:
			await _scene_back()
		if _open_windows().is_empty():
			var made = await _gesture()
			if made != gestures[state_now]:
				said.append("MAKES: " + ("nothing any more" if made == {} else ", ".join(_diff_text(gestures[state_now], made))))
			else:
				said.append("makes the same")
	_say(key, what, "; ".join(said) if not said.is_empty() and said != ["makes the same"] else ("NOTHING" + ("" if said.is_empty() else ", " + said[0])))
	await _close()


# ---------------- What there is to change ----------------

func _state(c) -> Dictionary:
	return {"scene": dm._snapshot() if dm != null else {}, "windows": _windows_text(), "screen": _screen(c), "values": _values()}


func _open_windows() -> Array:
	return get_window().get_embedded_subwindows().filter(func(w): return w.visible)


func _windows_text() -> Dictionary:
	var d := {}
	for w in _open_windows():
		d[w.title if w.title != "" else str(w.name)] = true
	return d


# Everything that can be read on the screen, but for `not_this`.
func _screen(not_this) -> Dictionary:
	var d := {}
	_read(get_window(), not_this, d)
	return d


func _read(n: Node, not_this, d: Dictionary) -> void:
	for c in n.get_children():
		if c == not_this or (c is CanvasLayer or c is Window) and not c.visible:
			continue
		if c is Control:
			if not c.visible:
				continue
			var t := ""
			if c is Label or c is RichTextLabel or c is LineEdit or c is TextEdit or c is Button:
				t = str(c.text)
			if c is BaseButton:
				t += " on" if c.button_pressed else ""
				t += " off" if c.disabled else ""
			if c is Range and not c is ScrollBar:
				t = str(c.value)
			if c is ItemList:
				t = str(range(c.item_count).map(func(i): return c.get_item_text(i)).hash()) + str(c.get_selected_items())
			if c is Tree and c.get_root() != null:
				t = "%s %s" % [_rows(c.get_root()), c.get_selected()]
			if t != "":
				d["%s \"%s\"" % [c.get_class(), t.left(40)]] = true
		_read(c, not_this, d)


func _rows(it: TreeItem) -> int:
	var h := hash([it.get_text(0), it.collapsed, it.is_checked(0)])
	for k in it.get_children():
		h = hash([h, _rows(k)])
	return h


# The variables of the game's own scripts.
func _values() -> Dictionary:
	var d := {}
	var seen := {}
	var list: Array = [["main", m]]
	while not list.is_empty():
		var o = list.pop_front()
		if seen.has(o[1].get_instance_id()) or seen.size() > 120:
			continue
		seen[o[1].get_instance_id()] = true
		if o[0] in NOISY:
			continue
		for p in o[1].get_property_list():
			if not (p["usage"] & PROPERTY_USAGE_SCRIPT_VARIABLE) or p["name"] in NOISE:
				continue
			var v = o[1].get(p["name"])
			var name := "%s.%s" % [o[0], p["name"]]
			if v is Object:
				if is_instance_valid(v) and v.get_script() != null and v != self and not v is Script:
					list.append([p["name"], v])
			elif v is Array or v is Dictionary:
				if not (o[1] == dm.view and p["name"] not in ["soft", "grounds"]):
					d[name] = v.hash()
			elif not v is Callable and not v is Signal:
				d[name] = v
		if o[1] is Camera3D:
			d[o[0]] = o[1].transform
	if dm != null and dm.generator != null:
		d["the generator's settings"] = dm.generator.settings().hash()
	d["camera"] = m.camera.transform if "camera" in m else null
	return d


func _scene_keys(a: Dictionary, b: Dictionary) -> Array:
	var keys: Array = []
	for part in ["scene", "logic"]:
		var x = a.get(part)
		var y = b.get(part)
		if x is Dictionary and y is Dictionary:
			for k in y:
				if x.get(k) != y[k]:
					keys.append(k)
			for k in x:
				if not y.has(k):
					keys.append("-" + k)
		elif x != y:
			keys.append(part)
	return keys


# With SHOTS: of what each tool makes; if the folder's name has "clicks" in it, of every click.
func _picture(name: String) -> void:
	RenderingServer.render_loop_enabled = true
	await _wait(3)
	await RenderingServer.frame_post_draw
	RenderingServer.render_loop_enabled = false
	get_viewport().get_texture().get_image().save_png(shots.path_join(name.validate_filename() + ".png"))


# ---------------- What the tool makes ----------------

# Drags with the tool in use across the map, and says what came of it.
func _gesture() -> Dictionary:
	if dm.edit_mode and state_now.contains("enerator"):
		return {"map": str(load("res://dungeon_gen.gd").generate(dm.generator.settings())["scene"]).hash()}
	if not _open_windows().is_empty():
		why = "open: %s" % [_windows_text().keys()]
		return {}
	var was: Dictionary = dm._snapshot()
	m.link.sent.clear()
	if dm.tool == "stickers" and str(dm.stickers_ui.picture) == "":
		dm.stickers_ui.use("grass")
	seed(1)
	var at: Vector2 = HERE[0]
	var to: Vector2 = HERE[1]
	if not dm.tool in ["room", "walls", "stairs", "floor", "paint", "smooth", "terrain", "trigger", "roof"]:
		to = at
	await _mouse(at)
	await _mouse(at, true)
	if to != at:
		for i in 4:
			await _mouse(at.lerp(to, (i + 1) / 4.0))
	if dm.tool == "terrain":
		await get_tree().create_timer(0.3).timeout
	var on := get_viewport().gui_get_hovered_control()
	why = "windows %s, under the mouse %s, camera %s, level %s, modal %s, mode %s" % [_windows_text().keys(), on, m.camera.position, dm.view.edit_level, InputActions.modal_open, Input.mouse_mode]
	await _mouse(to, false)
	await _wait(3)
	if shots != "" and not gestures.has(state_now):
		await _picture("tool_" + state_now)
	if not dm.edit_mode:
		var sent := {}
		for d in m.link.sent:
			if not str(d.get("type", "")) in ["here", "scene-view"]:
				sent[d["type"]] = str(d)
		return sent
	var now: Dictionary = dm._snapshot()
	var made := {}
	for part in ["scene", "logic"]:
		if not now.get(part) is Dictionary:
			continue
		for k in now[part]:
			var before = was[part].get(k) if was.get(part) is Dictionary else null
			if before != now[part][k]:
				made[k] = now[part][k]
				if before is Array and now[part][k] is Array:
					made[k] = now[part][k].filter(func(e): return not e in before)
	await _scene_back()
	return JSON.parse_string(RegEx.create_from_string("\"(t|join)[0-9]{12,}\"").sub(JSON.stringify(made), "\"id\"", true))


func _diff_text(a: Dictionary, b: Dictionary) -> Array:
	var list: Array = []
	for k in b:
		if a.get(k) != b[k]:
			list.append("%s %s" % [k, str(b[k]).left(90)])
	for k in a:
		if not b.has(k):
			list.append("no %s" % k)
	return list


func _scene_back() -> void:  # (as an undo does)
	var now: Dictionary = dm._snapshot()
	if not dm._same_state(now, home):
		await dm._go_to(now, home)
	dm._undo_forget()


# ---------------- Back to how it was ----------------

func _hold() -> Dictionary:
	home = dm._snapshot()
	return {"edit": dm.edit_mode, "tool": dm.tool, "gm": dm.gm_tool, "sel": dm.builder.sel.duplicate(true), "ids": dm.view.props.keys(), "picked": dm.selection.duplicate(),
		"panels": [m.panels.slots.duplicate(true), m.panels.floats.duplicate(true)], "focus": dm.focus, "zoom": dm.zoom, "yaw": dm.cam_yaw, "pitch": dm.cam_pitch,
		"level": dm.view.edit_level, "loaded": dm.loaded_scene, "shown": dm.shown_scene}


func _close() -> void:
	for w in _open_windows():
		if not w in keep:
			if w.has_method("close"):
				w.close()
			else:
				w.hide()
	for w in keep:
		if is_instance_valid(w) and not w.visible and not opener.is_valid():
			w.show()
	for o in [m.settings, m.look_editor, m.char_creator, m.macro_editor, dm.npc_dialog, m.hud.editor, m.sheet, m.roll_log, m.handouts, m.loot_window, m.sheet_import]:
		if o != null and o.is_open() and not (overlay and root_now is Control and (o == m.settings and m.settings.is_ancestor_of(root_now) or o.get("panel") == root_now or o.get("window") == root_now)):
			o.close()
	if m.panels.help_open():
		m.panels.toggle_help()
	await _wait(2)


func _back(was: Dictionary) -> void:
	await _close()
	if not dm.active:
		m._return_to_gm()
	await _scene_back()
	if dm.edit_mode != was["edit"]:
		dm._set_edit_mode(was["edit"])
	if was["edit"] and dm.tool != was["tool"]:
		dm._set_tool(was["tool"])
	if not was["edit"] and dm.gm_tool != was["gm"]:
		dm._use_gm_tool(was["gm"])
	for e in was["sel"]:  # (an object that was gone for a while has another number)
		if e["t"] == "prop" and not dm.view.props.has(e["i"]):
			e["i"] = dm.view.props.keys()[was["ids"].find(e["i"])]
	was["ids"] = dm.view.props.keys()
	if was["edit"] and str(dm.builder.sel) != str(was["sel"]):
		dm.builder.sel = was["sel"].duplicate(true)
		if not dm.builder.sel.is_empty():
			dm.builder.show_pick(dm.builder.sel[0])
			dm.builder.sel = was["sel"].duplicate(true)
		dm.builder._sync_controls()
	if not was["edit"] and dm.selection != was["picked"]:
		dm._set_selection(was["picked"].duplicate())
	if m.panels.slots != was["panels"][0] or m.panels.floats != was["panels"][1]:
		m.panels.slots = was["panels"][0].duplicate(true)
		m.panels.floats = was["panels"][1].duplicate(true)
		m.panels._layout_slots()
	for k in [["focus", "focus"], ["zoom", "zoom"], ["yaw", "cam_yaw"], ["pitch", "cam_pitch"], ["loaded", "loaded_scene"], ["shown", "shown_scene"]]:
		dm.set(k[1], was[k[0]])
	if dm.level_spin.value != was["level"]:
		dm.level_spin.value = was["level"]
	if InputActions.modal_open and not overlay and keep.is_empty():
		_say("- | - | -", "back to the map", "NOTHING: the map still takes no keys (modal_open)")
		InputActions.modal_open = false
	dm.cam_glide = {} if dm.cam_glide is Dictionary else null
	dm._update_camera()
	get_viewport().gui_release_focus()
	await _wait(2)


# ---------------- Mouse and keys ----------------

var held := false
var covered := ""
var why := ""                  # the tool made nothing: how things stood
var keep: Array = []           # windows that belong to this state
var opener := Callable()       # opens the window this state is about, returns what is in it
var root_now = null
var overlay := false           # it is one of our own, drawn over the map

func _mouse(at: Vector2, press = null) -> void:
	var e: InputEventMouse
	if press == null:
		e = InputEventMouseMotion.new()
	else:
		held = press
		e = InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = press
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)  # (lists that open have to know that the button is held)
	Input.flush_buffered_events()
	await _wait(2)


func _show(c: Control) -> bool:
	var p := c.get_parent()
	while p != null and not p is Window:
		if p is ScrollContainer:
			p.ensure_control_visible(c)
		p = p.get_parent()
	await _wait(2)
	return true


func _corner(c: Control) -> Vector2:
	var at := c.get_global_transform_with_canvas().origin
	var w := c.get_window()
	return at if w == get_window() else at + Vector2(w.position)


func _click(c: Control, part := Vector2(0.5, 0.5)) -> void:
	if c is CheckBox:
		part.x = minf(0.5, 12.0 / c.size.x)
	await _click_at(c, c.size * part)


func _click_at(c: Control, at: Vector2) -> void:
	await _show(c)
	var spot := _corner(c) + at
	await _mouse(spot)
	if shots != "" and shots.contains("clicks"):
		await _picture("%03d %s" % [actions, _label(c)])
	var on: Control = c.get_window().gui_get_hovered_control()
	if on != c and (on == null or not c.is_ancestor_of(on)):
		covered = "nothing (%s)" % spot if on == null else "%s \"%s\"" % [on.get_class(), on.get("text") if "text" in on else on.name]
	await _mouse(spot, true)
	await _mouse(spot, false)


func _choose(c, i: int) -> void:
	await _click(c)
	if not is_instance_valid(c):
		covered += "nothing, but the click made the control anew (its list is gone)"
		return
	var pop: PopupMenu = c.get_popup()
	if not pop.visible:
		covered += " (its list did not open)"
		return
	if i >= pop.item_count:
		return
	pop.set_focused_item(i)
	await _key(KEY_ENTER)


func _type(c: LineEdit, text: String) -> void:
	await _click(c)
	if not c.has_focus():
		covered += " (no typing in it)"
		return
	c.select_all()
	if text == "":
		await _key(KEY_DELETE)
	await _keys(text)
	await _key(KEY_ENTER)


func _keys(text: String) -> void:
	for ch in text:
		await _key(OS.find_keycode_from_string(ch.to_upper()), ch.unicode_at(0))


func _key(code: int, letter := 0) -> void:
	for on in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code as Key
		e.physical_keycode = code as Key
		e.unicode = letter if on else 0
		e.pressed = on
		get_viewport().push_input(e)
	await _wait(1)
