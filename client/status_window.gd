extends AcceptDialog
# "Status effects": puts Foundry's status effects on whoever is picked on the map (one or several,
# creatures and players' characters) and takes them off. A click is one or the other; it
# counts at once. The list is the game system's own (rules-bot/status.js). It follows the selection.
# Opened from Selection in Play mode (dm_mode.gd).

const GameWindow := preload("res://game_window.gd")
const StatusIcons := preload("res://status_icons.gd")

var send: Callable             # to the rules bot
var picked: Callable           # () -> [{who: {id} or {userId}, name, effects}] of whoever is picked
var list: Array = []           # [{id, name, img}], what Foundry has

var _coming: Array = []
var _came := false             # Foundry has answered
var _head: Label
var _search: LineEdit
var _flow: HFlowContainer
var _buttons := {}             # what it stands for ("id <id>" or "name <name>") -> Button
var _bare := {}                # Button -> path: still without its picture
var _shown := ""               # what the buttons were made for
var _asked := ""               # for whom the list was asked


func _init() -> void:
	title = "Status effects"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	_head = Label.new()
	_head.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_head.custom_minimum_size = Vector2(300, 0)
	box.add_child(_head)
	_search = LineEdit.new()
	_search.placeholder_text = "Search"
	_search.clear_button_enabled = true
	_search.tooltip_text = "Shows only effects with this in their name."
	_search.text_changed.connect(func(_t): _filter())
	box.add_child(_search)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(300, 200)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_flow = HFlowContainer.new()
	_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_flow)


func open() -> void:
	_asked = ""
	_search.text = ""
	_update()
	GameWindow.popup_kept(self, "gm.status", Vector2i(620, 460))


# The rules bot's message "status-list" (in parts).
func on_message(msg: Dictionary) -> void:
	if msg.get("first", false):
		_coming = []
	if msg.get("list") is Array:
		_coming.append_array(msg["list"].filter(func(e): return e is Dictionary and e.has("id")))
	if msg.get("last", false):
		list = _coming
		_came = true
		_shown = ""
		_update()


func _process(_delta: float) -> void:
	if not visible:
		return
	_update()
	for b in _bare.keys():
		var t := StatusIcons.texture(_bare[b])
		if t != null:
			b.icon = t
			_bare.erase(b)


func _update() -> void:
	var folk: Array = picked.call()
	var who := folk.map(func(f): return f["who"])
	if not folk.is_empty() and str(who) != _asked:
		_asked = str(who)
		send.call({"type": "status-list", "who": who})  # (some are only for some kinds of character)
	var names := ", ".join(PackedStringArray(folk.map(func(f): return str(f["name"]))))
	_head.text = "Pick creatures or players' characters on the map (Select tool)." if folk.is_empty() else "Asking Foundry ..." if not _came else "This game system has no status effects." if list.is_empty() else "On %s:" % names
	# The system's own effects, then whatever else they have.
	var known := {}
	for e in list:
		known[str(e["id"])] = str(e["name"])
	var others := {}
	var counts := {}  # button -> how many of the picked have it
	for f in folk:
		var has := {}
		for e in f["effects"]:
			var ids := _ids(e).filter(func(s): return known.has(s))
			has["name " + str(e["name"])] = true
			for s in ids:
				has["id " + s] = true
			# (One that holds several, under another name than theirs, is taken off as a whole.)
			if ids.is_empty() or (ids.size() > 1 and not ids.any(func(s): return known[s] == str(e["name"]))):
				others[str(e["name"])] = str(e.get("img", ""))
		for key in has:
			counts[key] = int(counts.get(key, 0)) + 1
	var make := str(list.size()) + str(others)
	if make != _shown:
		_shown = make
		for c in _flow.get_children():
			_flow.remove_child(c)
			c.queue_free()
		_buttons.clear()
		_bare.clear()
		for n in others:
			_button("name " + n, n, others[n])
		for e in list:
			_button("id " + str(e["id"]), str(e["name"]), str(e.get("img", "")))
		_filter()
	for key in _buttons:
		var b: Button = _buttons[key]
		var n := int(counts.get(key, 0))
		b.disabled = folk.is_empty()
		b.set_pressed_no_signal(n > 0 and n == folk.size())
		b.text = str(b.get_meta("name")) + (" (%d of %d)" % [n, folk.size()] if n > 0 and n < folk.size() else "")


static func _ids(e: Dictionary) -> Array:
	return e["s"].map(func(s): return str(s)) if e.get("s") is Array else []


static func _has(f: Dictionary, key: String) -> bool:
	var what := key.substr(key.find(" ") + 1)
	return f["effects"].any(func(e): return _ids(e).has(what) if key.begins_with("id ") else str(e["name"]) == what)


func _button(key: String, text: String, img: String) -> void:
	var b := Button.new()
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.expand_icon = true
	b.add_theme_constant_override("icon_max_width", 28)
	b.custom_minimum_size = Vector2(170, 36)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.set_meta("name", text)
	b.text = text
	b.tooltip_text = "%s: click to put it on everybody picked; if all of them have it, to take it off." % text if key.begins_with("id ") else "%s: click to take it off. It isn't one of the list, so it can't be put on here." % text
	for state in ["pressed", "hover_pressed"]:  # (blue like the other switches of the GM's windows)
		var blue := StyleBoxFlat.new()
		blue.bg_color = Color(0.2, 0.38, 0.6) if state == "pressed" else Color(0.24, 0.43, 0.66)
		blue.set_corner_radius_all(3)
		blue.set_content_margin_all(4)
		b.add_theme_stylebox_override(state, blue)
	b.pressed.connect(_on_press.bind(key))
	_flow.add_child(b)
	_buttons[key] = b
	if img != "":
		_bare[b] = img


func _on_press(key: String) -> void:
	var folk: Array = picked.call()
	if folk.is_empty():
		return
	var what := key.substr(key.find(" ") + 1)
	var on: bool = key.begins_with("id ") and not folk.all(func(f): return _has(f, key))
	send.call({"type": "status-set", "who": folk.map(func(f): return f["who"]), "id" if key.begins_with("id ") else "name": what, "on": on})


func _filter() -> void:
	var t := _search.text.strip_edges().to_lower()
	for key in _buttons:
		_buttons[key].visible = t == "" or str(_buttons[key].get_meta("name")).to_lower().contains(t)
