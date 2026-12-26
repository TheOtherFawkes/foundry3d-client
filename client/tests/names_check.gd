extends Node
# Checks who sees which names, and that no hit points stand above creatures.
# Run it with: node tools/check_names.js (that puts the rules bot's part in between).
# --part=press: presses the GM's switches as with a mouse, and writes what the game sends.
# --part=screens: what the bot made of it, on a player's and on the GM's screen.

const ROOM := {"p": [[-9, -7], [9, -7], [9, 7], [-9, 7]], "h": 2.5}

var m
var dm
var sent: Array = []
var bad := 0
var part := ""
var file := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.trim_prefix("--part=")
		if a.begins_with("--file="):
			file = a.trim_prefix("--file=")
	get_window().size = Vector2i(1920, 1080)
	if part == "press":
		await _press_all()
	else:
		var steps: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
		await _player(steps["player"])
		m.queue_free()
		await _wait(10)
		await _gm_screen(steps["gm"])
	print("NAMES CHECK (%s): %d problems" % [part, bad])
	get_tree().quit(1 if bad else 0)


func _check(ok: bool, text: String) -> void:
	print(("ok       " if ok else "PROBLEM  ") + text)
	if not ok:
		bad += 1


func _wait(n := 6) -> void:
	for i in n:
		await get_tree().process_frame


func _start(user: String) -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	dm = m.dm
	m.link.user_id = user


func _msg(d: Dictionary) -> void:
	d["from"] = "bot"
	m._on_module_message(d)


func _start_gm() -> void:
	await _start("gm")
	_msg({"to": "gm", "type": "joined", "role": "dm", "name": "GM"})
	_msg({"to": "gm", "type": "system", "can": ["attack"], "initiative": "party"})
	await _wait(10)
	await dm.view.load_data({"format": 1, "rooms": [ROOM]})
	dm.loaded_scene = "hall"
	dm.shown_scene = "hall"
	dm._mark_saved()
	dm._set_edit_mode(false)


func _label(id: String) -> String:
	return m.enemies[id]["node"].label.text


func _press(b: BaseButton) -> void:
	_check(b != null and b.is_visible_in_tree() and not b.disabled, "  the switch is there")
	if b.toggle_mode:
		b.button_pressed = not b.button_pressed
	else:
		b.pressed.emit()
	await _wait(3)


func _button(under: Node, text: String) -> BaseButton:
	for b in under.find_children("*", "BaseButton", true, false):
		if b is Button and b.text == text and b.is_visible_in_tree():
			return b
	return null


func _press_all() -> void:
	await _start_gm()
	dm.send = func(d): sent.append(d)
	var list := []
	for i in 3:
		list.append({"id": "abc"[i], "name": "Skeleton Minion %d" % (i + 1), "type": "skeleton-minion", "x": -2.0 + i, "z": 2.0, "hp": 4, "maxHp": 4, "nn": i + 1, "ns": 0})
	_msg({"to": "all", "type": "positions", "scene": "hall", "playersScene": "hall", "players": [], "enemies": list})
	await _wait()
	var out := {}
	m.panels.open_window("dm.selection")
	m.panels.open_window("dm.world")
	for step in [["one", ["a"]], ["group", ["b", "c"]]]:
		dm._set_selection(step[1])
		await _wait()
		_check(not dm.name_check.button_pressed, "%s picked: its name is hidden" % step[0])
		sent.clear()
		await _press(dm.name_check)
		out[step[0]] = sent.filter(func(d): return d["type"] == "enemy-names")
		_check(dm.name_check.button_pressed, "  and stays switched")
	for b in [["all", "Show all names"], ["none", "Hide all names"]]:
		sent.clear()
		await _press(_button(m.panels.panels["dm.world"]["panel"], b[1]))
		out[b[0]] = sent.filter(func(d): return d["type"] == "enemy-names")
	FileAccess.open(file, FileAccess.WRITE).store_string(JSON.stringify(out))


# Everything written on a screen, above heads and in windows.
func _texts(n: Node = null) -> String:
	var out := ""
	for c in (m if n == null else n).find_children("*", "", true, false):
		if c is Label3D or c is Label or c is Button or c is RichTextLabel:
			out += "%s: %s\n" % [c.get_path(), str(c.text).replace("\n", " / ")]
	return out


func _player(steps: Array) -> void:
	await _start("p1")
	for d in steps[0]["messages"].slice(0, 2):
		_msg(d)
	await m.view.load_data({"format": 1, "rooms": [ROOM]})
	m.load_state = ""
	m.load_name = "hall"
	await _wait(30)
	for step in steps:
		for l in m.hud.feed.get_children():
			l.free()  # what was said before a switch was said
		for d in step["messages"]:
			_msg(d)
		await _wait(8)
		var name := str(step["step"])
		for id in step["labels"]:
			_check(_label(id) == str(step["labels"][id]), "player, %s: above %s stands \"%s\"" % [name, id, _label(id)])
		var log := JSON.stringify(m.roll_log.entries)
		for t in step["log"]:
			_check(log.contains(t), "player, %s: the dice log says \"%s\"" % [name, t])
		if step["never"] != "":
			var where := []
			for l in (_texts() + "log " + log).split("\n"):
				if l.contains(step["never"]):
					where.append(l.left(300))
			_check(where.is_empty(), "player, %s: \"%s\" stands nowhere%s" % [name, step["never"], "" if where.is_empty() else ": " + str(where)])
		if step["target"] != "":
			m.my_targets = ["e:a"]
			m._label_targets()
			_check(m._target_names() == step["target"], "player, %s: the target is called \"%s\"" % [name, m._target_names()])
			_check(not _label("a").contains("nknown") and _label("a").contains(">"), "  and is marked, without a name")
			m.my_targets = []
			m._label_targets()
	_dead_ones("player", _shown_name(), true)


func _shown_name() -> String:
	return "" if m.enemies["a"]["unknown"] else str(m.enemies["a"]["name"])


# Nothing stands above the dead, but for a body a player aims at.
func _dead_ones(who: String, name: String, aims: bool) -> void:
	var other: Dictionary = m.others.values()[0] if not m.others.is_empty() else {}
	m.enemies["a"]["dead"] = true
	if not other.is_empty():
		other["down"] = "dead"
	m._label_targets()
	_check(_label("a") == "" and (other.is_empty() or other["node"].label.text == ""), "%s: nothing stands above the dead" % who)
	if aims:
		m.my_targets = ["e:a"] + ([] if other.is_empty() else ["p:" + str(m.others.keys()[0])])
		m._label_targets()
		_check(name != "" and _label("a") == "> %s <" % name, "%s: aimed at, a body has the name that was shown: %s" % [who, _label("a")])
		_check(other.is_empty() or str(other["node"].label.text).contains(str(other["name"])), "%s: a dead character too" % who)
		m.my_targets = []
	m.enemies["a"]["dead"] = false
	if not other.is_empty():
		other["down"] = ""
	m._label_targets()



func _gm_screen(steps: Array) -> void:
	await _start_gm()
	var hp := RegEx.create_from_string("\\d+ ?/ ?\\d+|HP")
	for step in steps:
		for d in step["messages"]:
			_msg(d)
		await _wait(8)
		for id in step["labels"]:
			_check(_label(id) == str(step["labels"][id]), "GM, %s: above %s stands \"%s\"" % [step["step"], id, _label(id)])
	_dead_ones("GM", "Skeleton Minion 1", false)
	_check(not steps[0]["labels"].keys().any(func(id): return hp.search(_label(id)) != null), "GM: no hit points above creatures")
	dm._set_selection(["a"])
	await _wait()
	_check(int(m.enemies["a"]["hp"]) > 0 and int(dm.hp_spin.value) == int(m.enemies["a"]["hp"]), "GM: Selection still has them")
	var was := _label("a")
	await _press(dm.names_button)
	_check(_label("a") == "" and m.others["p1"]["node"].label.text == "", "GM: Names off, nothing stands above anybody")
	m.possessing = true
	m._label_targets()
	_check(_label("a") == was, "  but not while playing somebody: then it is what players see")
	m.possessing = false
	await _press(dm.names_button)
	_check(_label("a") == was and m.others["p1"]["node"].label.text == "Mike", "GM: Names on, they are back")
