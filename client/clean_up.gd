extends AcceptDialog
# "Clean up": all characters of the game, the bodies and (if the game system has them) the gravestones, for the GM to remove what
# has piled up. The rules bot makes the list and does the removing (rules-bot/cleanup.js). Nothing
# is ticked at first, nothing goes without a yes, and nothing is ever removed by itself.
# Opened from the World window in Play mode (dm_builder.gd).

# id, heading, tooltip
const GameWindow := preload("res://game_window.gd")
const GROUPS := [
	["dead", "Dead characters", "Removing one deletes the character from Foundry for good, with its body."],
	["graves", "Gravestones", "Removing one only takes the stone away. The character stays in Foundry."],
	["bodies", "Bodies", "Removing one takes the body out of its scene, with whatever it still carries. Of a player's character, only the body goes."],
	["living", "Living characters", "Removing one deletes a character that is still alive from Foundry for good. \"Everything dead\" never touches these."],
]

var send: Callable             # to the rules bot
var groups := {}               # group id -> [{id, name, ..}] as the bot sent them
var ticked := {}               # "<group id> <id>" -> true

var _coming: Array = []        # the list, as far as it has come
var _tree: Tree
var _note: Label
var _ticked_button: Button
var _all_button: Button
var _ask: ConfirmationDialog
var _want := {}                # what the question is about


func _init() -> void:
	title = "Clean up"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	_tree = Tree.new()
	_tree.columns = 3
	_tree.column_titles_visible = true
	_tree.hide_root = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.custom_minimum_size = Vector2(640, 380)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for i in 3:
		_tree.set_column_title(i, ["Name", "What", "Player or scene"][i])
		_tree.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		_tree.set_column_clip_content(i, true)
	_tree.item_edited.connect(_on_edited)
	box.add_child(_tree)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(640, 0)
	box.add_child(_note)
	var row := HBoxContainer.new()
	box.add_child(row)
	_ticked_button = _button(row, "Remove ticked...", func(): _question(_ticked_ones()),
		"Removes what is ticked above. Asks first.")
	_all_button = _button(row, "Remove everything dead...", func(): _question(_everything_dead()),
		"Removes all dead characters and everything left of them at once, in all scenes. Living characters stay. Asks first.")
	_ask = ConfirmationDialog.new()
	_ask.title = "Clean up"
	_ask.dialog_autowrap = true
	_ask.confirmed.connect(_go)
	add_child(_ask)


func open() -> void:
	groups = {}
	ticked = {}
	_fill()
	_note.text = "Asking Foundry ..."
	send.call({"type": "cleanup-get"})
	GameWindow.popup_kept(self, "gm.clean_up", Vector2i(700, 560))


# The rules bot's message "cleanup" (in parts).
func on_message(msg: Dictionary) -> void:
	if not visible or not msg.get("list") is Array:
		return
	if msg.get("first", false):
		_coming = []
	_coming.append_array(msg["list"].filter(func(e): return e is Dictionary and e.has("id") and e.has("name")))
	if not msg.get("last", false):
		return
	groups = {"dead": [], "graves": [], "bodies": [], "living": []}
	for e in _coming:
		match str(e.get("kind", "")):
			"character":
				groups["dead" if e.get("dead", false) else "living"].append(e)
			"grave":
				groups["graves"].append(e)
			"body":
				groups["bodies"].append(e)
	for g in groups:
		groups[g].sort_custom(func(a, b): return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	groups["living"].sort_custom(func(a, b): return float(a.get("changed", 0)) < float(b.get("changed", 0)))  # the oldest first
	var known := {}
	for g in groups:
		for e in groups[g]:
			known[_key(g, e)] = true
	for k in ticked.keys():
		if not known.has(k):
			ticked.erase(k)
	_fill()
	_note.text = str(msg.get("text", ""))
	if _note.text == "":
		_note.text = "Characters are deleted from Foundry for good, with everything left of them. Bodies%s can also go by themselves." % ("" if groups["graves"].is_empty() else " and gravestones")


static func _key(group: String, e: Dictionary) -> String:
	return group + " " + str(e["id"])


# The character of this gravestone or body goes, so it goes too.
func _goes_along(group: String, e: Dictionary) -> bool:
	var who := str(e["id"]) if group == "graves" else str(e.get("actorId", "")) if group == "bodies" else ""
	return who != "" and (ticked.has("dead " + who) or ticked.has("living " + who))


func _fill() -> void:
	var folded := {}
	if _tree.get_root() != null:
		for h in _tree.get_root().get_children():
			folded[h.get_metadata(0)] = h.collapsed
	_tree.clear()
	var root := _tree.create_item()
	for g in GROUPS:
		var list: Array = groups.get(g[0], [])
		if list.is_empty():
			continue
		var head := _tree.create_item(root)
		_check_cell(head, "%s (%d)" % [g[1], list.size()], g[0])
		head.set_tooltip_text(0, g[2])
		head.collapsed = folded.get(g[0], false)
		for i in 3:
			head.set_custom_bg_color(i, Color(1, 1, 1, 0.07))
		for e in list:
			var it := _tree.create_item(head)
			_check_cell(it, str(e["name"]), [g[0], e])
			it.set_text(1, _what(g[0], e))
			it.set_text(2, _where(g[0], e))
			for i in [1, 2]:
				it.set_tooltip_text(i, it.get_text(i))
			it.set_tooltip_text(0, g[2])
	_sync()


func _check_cell(it: TreeItem, text: String, meta) -> void:
	it.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	it.set_text(0, text)
	it.set_metadata(0, meta)


static func _what(group: String, e: Dictionary) -> String:
	match group:
		"dead":
			return "Dead" + (", " + str(e["what"]) if str(e.get("what", "")) != "" else "")
		"living":
			var at := float(e.get("changed", 0)) / 1000.0
			var days := int((Time.get_unix_time_from_system() - at) / 86400.0)
			return "ALIVE" + ("" if at <= 0.0 else ", changed today" if days < 1 else ", last changed %d day%s ago" % [days, "" if days == 1 else "s"])
		"graves":
			return "Gravestone" + (", killed by " + str(e["how"]) if str(e.get("how", "")) != "" else "")
	return "Body"


static func _where(group: String, e: Dictionary) -> String:
	if group == "graves":
		return "all scenes"
	if group == "bodies":
		return str(e.get("scene", ""))
	var out: Array = []
	var players: Array = e["players"] if e.get("players") is Array else []
	out.append("no player" if players.is_empty() else ", ".join(PackedStringArray(players)))
	if str(e.get("by", "")) != "":
		out.append("BEING PLAYED NOW")
	elif str(e.get("scene", "")) != "" and group == "living":
		out.append("stands in " + str(e["scene"]))
	for s in (e["placed"] if e.get("placed") is Array else []):
		out.append("placed as a creature in " + str(s))
	return "; ".join(PackedStringArray(out))


# Ticks, and what they mean for the rest of the window.
func _sync() -> void:
	for head in (_tree.get_root().get_children() if _tree.get_root() != null else []):
		var on := 0
		for it: TreeItem in head.get_children():
			var g: String = it.get_metadata(0)[0]
			var e: Dictionary = it.get_metadata(0)[1]
			var along := _goes_along(g, e)
			it.set_checked(0, along or ticked.has(_key(g, e)))
			it.set_editable(0, not along)
			on += int(it.is_checked(0))
		head.set_editable(0, true)
		head.set_checked(0, on == head.get_child_count())
		head.set_indeterminate(0, on > 0 and on < head.get_child_count())
	var n := _count(_ticked_ones())
	_ticked_button.text = "Remove ticked (%d)..." % n if n > 0 else "Remove ticked..."
	_ticked_button.disabled = n == 0
	_all_button.disabled = _count(_everything_dead()) == 0


func _on_edited() -> void:
	var it := _tree.get_edited()
	var meta = it.get_metadata(0)
	if meta is Array:
		_tick(meta[0], meta[1], it.is_checked(0))
	else:
		# A heading: all of its group, or none.
		var all: bool = groups[meta].all(func(e): return ticked.has(_key(meta, e)) or _goes_along(meta, e))
		for e in groups[meta]:
			_tick(meta, e, not all)
	_sync.call_deferred()  # (not while the Tree is still at it)


func _tick(group: String, e: Dictionary, on: bool) -> void:
	if on:
		ticked[_key(group, e)] = true
	else:
		ticked.erase(_key(group, e))


# {group id: [entries]} that go, with those that go along.
func _ticked_ones() -> Dictionary:
	var out := {}
	for g in GROUPS:
		out[g[0]] = groups.get(g[0], []).filter(func(e): return ticked.has(_key(g[0], e)) or _goes_along(g[0], e))
	return out


func _everything_dead() -> Dictionary:
	var out := {"living": []}
	for g in ["dead", "graves", "bodies"]:
		out[g] = groups.get(g, []).duplicate()
	return out


static func _count(want: Dictionary) -> int:
	var n := 0
	for g in want:
		n += want[g].size()
	return n


func _question(want: Dictionary) -> void:
	_want = want
	var lines: Array = []
	var chars: Array = want["dead"] + want["living"]
	if not chars.is_empty():
		lines.append("Deleted from Foundry for good. This can't be undone:")
		if not want["dead"].is_empty():
			lines.append("    " + _many(want["dead"], "dead character", "dead characters"))
		if not want["living"].is_empty():
			lines.append("    %s, STILL ALIVE: %s" % [_many(want["living"], "character", "characters"), _names(want["living"])])
		var played := chars.filter(func(e): return str(e.get("by", "")) != "")
		if not played.is_empty():
			lines.append("    Being played right now: %s. The player has to go on with another character." % _names(played))
	if not want["graves"].is_empty() or not want["bodies"].is_empty():
		lines.append("Taken out of the game for good:")
		if not want["graves"].is_empty():
			lines.append("    " + _many(want["graves"], "gravestone", "gravestones"))
		if not want["bodies"].is_empty():
			lines.append("    %s, with what %s" % [_many(want["bodies"], "body", "bodies"), "it still carries" if want["bodies"].size() == 1 else "they still carry"])
	_ask.dialog_text = "\n".join(PackedStringArray(lines))
	_ask.ok_button_text = "Remove them" if chars.is_empty() else "Delete for good"
	_ask.popup_centered(Vector2i(560, 0))
	_ask.get_cancel_button().grab_focus()  # Enter alone deletes nothing


static func _many(list: Array, one: String, many: String) -> String:
	return "%d %s" % [list.size(), one if list.size() == 1 else many]


# So many that the question still fits the screen.
static func _names(list: Array) -> String:
	var names := list.slice(0, 12).map(func(e): return str(e["name"]))
	return ", ".join(PackedStringArray(names)) + (" and %d more" % (list.size() - 12) if list.size() > 12 else "")


func _go() -> void:
	var msg := {"type": "cleanup-do"}
	for g in _want:
		msg[g] = _want[g].map(func(e): return str(e["id"]))
	_note.text = "Removing ..."
	_ticked_button.disabled = true
	_all_button.disabled = true
	send.call(msg)


func _button(parent: Node, text: String, action: Callable, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.pressed.connect(action)
	parent.add_child(b)
	return b
