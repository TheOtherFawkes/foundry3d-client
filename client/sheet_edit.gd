extends RefCounted
# The GM's side of the sheet window (sheet.gd): everything Foundry keeps of a creature or
# character, to change: fields, items, equipment. For the picked ones only, or for all of their
# kind (the actor they were placed from, so later ones too). The rules bot reads and writes
# Foundry's own data (rules-bot/stats.js) and says which fields there are, so nothing here
# knows a game system. A player has it for their own character (sheet.gd open_own_edit).

const DIFFERS := "(not the same)"
const GOLD := Color(0.95, 0.85, 0.2)
const GREY := Color(0.7, 0.7, 0.7)

var send: Callable             # set by main: sends a message with the GM's scene
var people: Callable           # set by main: everybody in the scene, [{name, who}], for "Give to"
var sheet                      # sheet.gd: its window, `body` and status line
var who: Array = []            # whom it shows: [{"userId"} or {"id"}]
var all := false               # all of their kind instead
var item := ""                 # key of the item that is open
var data: Dictionary = {}

var _shape := ""               # what the window was built for: the same again only fills in new values
var _fields := {}              # "<item key>|<path>" -> {control, field}
var _adding := ""              # "foundry" or "new": the open part above the items
var _more := {}                # which "More" lists are open: "" = the character's, else the item's key
var _query := ""
var _found: Array = []
var _packs := {}               # compendium id -> its name, for what was found
const SOME := 150              # rows shown at first, and by each "Show more"
var _shown := SOME
var _found_box: VBoxContainer
var _new_name := ""
var _new_type := ""
var _late := false             # something changed while a text was being typed


func is_open() -> bool:
	return not who.is_empty()


func open(picked: Array, open_item := "") -> void:
	who = picked.duplicate(true)
	all = false
	item = open_item
	_adding = ""
	_found = []
	_more = {}
	_wait()


# The GM picked somebody else on the map: the window goes along.
func follow(picked: Array) -> void:
	if is_open() and not sheet.own_edit and not picked.is_empty() and picked != who:
		sheet.panel.get_viewport().gui_release_focus()  # what was being typed belongs to the last one
		open(picked)


func close() -> void:
	if not is_open():
		return
	sheet.panel.get_viewport().gui_release_focus()
	who = []
	data = {}
	_shape = ""
	_fields.clear()
	send.call({"type": "stats-close"})
	sheet.end_edit()


func _wait() -> void:
	data = {}
	_shape = ""
	_fields.clear()
	sheet.begin_edit()
	sheet.set_status("Asking Foundry ...")
	_ask()


func _ask() -> void:
	send.call({"type": "stats-get", "who": who, "all": all, "item": item})


func _change(change: Dictionary, for_who = null, for_all = null) -> void:
	sheet.set_status("...")
	send.call({"type": "stats-set", "who": who if for_who == null else for_who, "all": all if for_all == null else for_all, "item": item, "change": change})


func on_message(msg: Dictionary) -> void:
	if not is_open() or msg.get("who") != who or bool(msg.get("all", false)) != all:
		return  # an answer about whom it showed before
	data = msg
	var it = msg.get("item")
	item = str(it.get("key", "")) if it is Dictionary else ""
	var error := str(msg.get("error", ""))
	if error != "":
		sheet.set_status(error)
	elif bool(msg.get("changed", false)):
		sheet.set_status(str(msg.get("note", "")) if str(msg.get("note", "")) != "" else "Saved.")
	elif _shape == "":
		sheet.set_status("")
	_show()


func on_error(text: String) -> void:
	if is_open():
		sheet.set_status(text)


# The answer of the Foundry search (content-list "for" the sheet).
func on_found(msg: Dictionary) -> void:
	if msg.get("first", true):  # (a long list comes in parts)
		_found = []
		_packs = msg["packs"] if msg.get("packs") is Dictionary else {}
		_shown = SOME
	for e in msg["list"] if msg.get("list") is Array else []:
		e["where"] = str(_packs.get(str(e.get("src", "")), "World"))
		_found.append(e)
	if msg.get("last", true):
		_fill_found()


# ---------------- The window ----------------

func _show() -> void:
	var shape := JSON.stringify([who, all, item, _adding, _more, data.get("names"), data.get("kinds"), _shape_of(data.get("fields", [])),
		_shape_of(data["item"]["fields"]) if data.get("item") is Dictionary else "",
		data.get("items", []).map(func(r): return [r["key"], r["name"], r["type"], r["n"], _shape_of(r["quick"])])])
	if shape == _shape:
		_fill()
		return
	var f: Control = sheet.panel.get_viewport().gui_get_focus_owner()
	if f != null and sheet.body.is_ancestor_of(f):
		_late = true  # rebuilt when the text is finished
		return
	_shape = shape
	_build()


func _shape_of(list: Array) -> Array:
	return list.map(func(f): return [f["p"], f["l"], f["k"], f.get("c"), f.get("raw", 0), f.get("cut", 0)])


# New values in the fields that are there, except in the one being typed in.
func _fill() -> void:
	var lists := {"": data.get("fields", [])}
	if data.get("item") is Dictionary:
		lists[item + "|"] = data["item"]["fields"]
	for r in data.get("items", []):
		lists["row:" + str(r["key"]) + "|"] = r["quick"]
	for at in lists:
		for f in lists[at]:
			var e: Dictionary = _fields.get(at + str(f["p"]), {})
			if not e.is_empty() and is_instance_valid(e["control"]):
				e["field"] = f
				if not (e["control"] as Control).has_focus():
					_put(e["control"], f)


func _build() -> void:
	_late = false
	_fields.clear()
	var scroll: ScrollContainer = sheet.body.get_parent()
	var at := scroll.scroll_vertical
	for c in sheet.body.get_children():
		sheet.body.remove_child(c)
		c.queue_free()
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.85
	sheet.body.add_child(left)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sheet.body.add_child(right)
	_build_whom(left)
	_build_fields(left, data.get("fields", []), "")
	_build_items(right)
	scroll.set_deferred("scroll_vertical", at)


# Whom the changes are for, in words and as two buttons.
func _build_whom(box: VBoxContainer) -> void:
	var names := _names(data.get("names", []), int(data.get("count", 1)))
	var head := _label(box, names, 22)
	head.modulate = GOLD
	_label(box, ", ".join(PackedStringArray(data.get("types", []))), 14).modulate = GREY
	var kinds: Array = data.get("kinds", [])
	if not kinds.is_empty():
		var row := HFlowContainer.new()
		box.add_child(row)
		var group := ButtonGroup.new()
		var picked := int(data.get("pickedCount", 1))
		var one := _toggle(row, "Only " + (_names(data.get("picked", []), picked) if picked == 1 else "the %d picked" % picked), group, not all, func(): _set_all(false))
		one.tooltip_text = "Changes count for %s and nobody else." % ("this one" if picked == 1 else "those")
		var placed := 0
		for k in kinds:
			placed += int(k.get("placed", 0))
		var kind := _toggle(row, "All of the kind " + _names(kinds.map(func(k): return str(k["name"])), kinds.size()), group, all, func(): _set_all(true))
		kind.tooltip_text = "Changes count for every one of this kind: the %d placed now, in every scene, and those you place later." % placed
		if all:
			var l := _label(box, "You are changing the whole kind: %d placed, and every one placed later." % placed, 14)
			l.modulate = Color(1.0, 0.6, 0.35)
	elif int(data.get("count", 1)) > 1:
		_label(box, "Changes count for all of them.", 14)
	box.add_child(HSeparator.new())


func _names(list: Array, count: int) -> String:
	return ", ".join(PackedStringArray(list.map(func(n): return str(n)))) + (" and %d more" % (count - list.size()) if count > list.size() else "")


func _set_all(on: bool) -> void:
	if on == all:
		return
	all = on
	item = ""
	_wait()


# Fields under each other, with a heading per group. "More" opens with a click.
func _build_fields(box: VBoxContainer, list: Array, at: String) -> void:
	var group := ""
	var grid := _grid(box)
	for f in list:
		var g := str(f.get("g", ""))
		if g != group:
			group = g
			if g == "More":
				var b := _toggle(box, "More fields", null, _more.has(at), func():
					if _more.has(at):
						_more.erase(at)
					else:
						_more[at] = true
					_show())
				b.tooltip_text = "Everything else Foundry keeps here."
			elif g != "":
				_label(box, g.to_upper(), 14).modulate = GOLD
			grid = _grid(box)
		if g == "More" and not _more.has(at):
			continue
		var l := _label(grid, str(f["l"]), 14)
		l.custom_minimum_size.x = 110
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.tooltip_text = _tip(f)
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		_control(grid, f, at)


func _tip(f: Dictionary) -> String:
	return str(f["h"]) if str(f.get("h", "")) != "" else "Saved in Foundry when you leave the field or press Enter."


# ---------------- One field ----------------

func _control(parent: Node, f: Dictionary, at: String) -> Control:
	var c: Control
	var key := at.trim_suffix("|").trim_prefix("row:")
	match str(f["k"]):
		"bool":
			c = CheckBox.new()
			c.focus_mode = Control.FOCUS_NONE
		"color":
			c = ColorPickerButton.new()
			c.focus_mode = Control.FOCUS_NONE
			c.edit_alpha = false
			c.custom_minimum_size.y = 26
		"choice":
			c = OptionButton.new()
			c.focus_mode = Control.FOCUS_NONE
			c.fit_to_longest_item = false
			c.clip_text = true
			for o in f.get("c", []):
				c.add_item(str(o[1]) if str(o[1]) != "" else "-")
		"html", "json":
			c = TextEdit.new()
			c.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
			c.custom_minimum_size.y = 84
			c.size_flags_vertical = Control.SIZE_EXPAND_FILL
			if parent is GridContainer:
				parent.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_:
			c = LineEdit.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.tooltip_text = _tip(f)
	parent.add_child(c)
	var e := {"control": c, "field": f, "key": key}
	_fields[at + str(f["p"])] = e
	_put(c, f)
	if int(f.get("cut", 0)) == 1:
		c.set("editable", false)
		c.tooltip_text = "This text is too long for the game: edit it in Foundry."
		return c
	if c is ColorPickerButton:
		c.popup_closed.connect(func():
			if c.color.to_html(false) != str(c.get_meta("was")):
				_set_value(e, c.color.to_html(false)))
	elif c is CheckBox:
		c.toggled.connect(func(on: bool): _set_value(e, on))
	elif c is OptionButton:
		c.item_selected.connect(func(i: int): _set_value(e, e["field"]["c"][i][0]))
	else:
		# (whom it was typed for: the window may show somebody else by the time it is sent)
		var mine := [who, all]
		if c is LineEdit:
			c.text_submitted.connect(func(_t): c.release_focus())
		c.focus_exited.connect(func():
			if c.text != str(c.get_meta("was")):
				c.set_meta("was", c.text)
				_set_value(e, c.text, mine)
			if _late:
				_rebuild.call_deferred())
	return c


func _rebuild() -> void:
	if _late and is_open() and not data.is_empty():
		_shape = ""
		_show()


func _put(c: Control, f: Dictionary) -> void:
	var differs := int(f.get("m", 0)) == 1
	var v = f.get("v")
	if c is ColorPickerButton:
		if not c.get_popup().visible:
			c.color = Color.from_string(_text(v), Color.WHITE)
			c.set_meta("was", "" if differs else c.color.to_html(false))
	elif c is CheckBox:
		c.set_pressed_no_signal(not differs and _text(v) in ["true", "1"])
		c.text = DIFFERS if differs else ""
	elif c is OptionButton:
		c.select(-1)
		var list: Array = f.get("c", [])
		for i in list.size():
			if not differs and _text(list[i][0]) == _text(v):
				c.select(i)
				break
		if differs:
			c.text = DIFFERS
	else:
		var t := "" if differs else _text(v)
		if c.text != t:
			c.text = t
		c.placeholder_text = DIFFERS if differs else ""
		c.set_meta("was", t)


# Whole numbers come as 4.0 from JSON.
func _text(v) -> String:
	if v == null:
		return ""
	if v is float and v == floorf(v) and absf(v) < 1e15:
		return str(int(v))
	return str(v)


func _set_value(e: Dictionary, v, mine := []) -> void:
	var f: Dictionary = e["field"]
	var change := {"op": "set", "item": e["key"], "p": str(f["p"]), "v": v, "raw": int(f.get("raw", 0)) == 1}
	if mine.is_empty():
		_change(change)
	else:
		_change(change, mine[0], mine[1])


# Esc while typing: the text is as it was, and the window stays.
func cancel_typing() -> bool:
	var f: Control = sheet.panel.get_viewport().gui_get_focus_owner()
	if f == null or not sheet.body.is_ancestor_of(f):
		return false
	if f.has_meta("was"):
		f.set("text", str(f.get_meta("was")))
	f.release_focus()
	return true


# ---------------- Items ----------------

func _build_items(box: VBoxContainer) -> void:
	_label(box, "ITEMS AND ABILITIES", 14).modulate = GOLD
	var row := HFlowContainer.new()
	box.add_child(row)
	if not sheet.own_edit:
		_toggle(row, "Add from Foundry", null, _adding == "foundry", func(): _set_adding("foundry")).tooltip_text = \
		"Any item of your world or its compendiums: weapons, armor, abilities, scrolls ..."
	_toggle(row, "Make a new one", null, _adding == "new", func(): _set_adding("new")).tooltip_text = "An item of your own, only for whoever is shown here."
	if _adding == "foundry":
		_build_search(box)
	elif _adding == "new":
		_build_new(box)
	var kind := ""
	for r in data.get("items", []):
		if str(r["type"]) != kind:
			kind = str(r["type"])
			_label(box, kind, 13).modulate = GREY
		_build_row(box, r)
	if (data.get("items", []) as Array).is_empty():
		_label(box, "None.", 14).modulate = GREY


func _set_adding(what: String) -> void:
	_adding = "" if _adding == what else what
	_show()
	if _adding == "foundry":
		_search()


func _build_row(box: VBoxContainer, r: Dictionary) -> void:
	var key := str(r["key"])
	var row := HBoxContainer.new()
	box.add_child(row)
	var some := int(r["n"]) < int(data.get("count", 1))
	var b := _button(row, str(r["name"]) + ("  (%d of %d have it)" % [int(r["n"]), int(data["count"])] if some else ""), func():
		item = "" if item == key else key
		_ask())
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.toggle_mode = true
	b.set_pressed_no_signal(item == key)
	b.tooltip_text = "%s\nOpens it, to change, give away or remove." % str(r["name"])
	for f in r["quick"]:
		var c := _control(row, f, "row:" + key + "|")
		c.size_flags_horizontal = Control.SIZE_SHRINK_END
		if c is CheckBox and int(f.get("m", 0)) == 0:
			var l := _label(row, str(f["l"]), 13)
			l.modulate = GREY
		elif c is LineEdit:
			c.custom_minimum_size.x = 48
	if item != key or not data.get("item") is Dictionary:
		return
	var inside := MarginContainer.new()
	inside.add_theme_constant_override("margin_left", 16)
	box.add_child(inside)
	var part := VBoxContainer.new()
	inside.add_child(part)
	# What the row above already has isn't repeated.
	var in_row: Array = r["quick"].map(func(f): return f["p"])
	_build_fields(part, data["item"]["fields"].filter(func(f): return not f["p"] in in_row), key + "|")
	var do := HFlowContainer.new()
	part.add_child(do)
	var give := MenuButton.new()
	give.text = "Give to"
	give.flat = false
	give.focus_mode = Control.FOCUS_NONE
	give.visible = not sheet.own_edit  # (players trade)
	give.tooltip_text = "Hands it over: it leaves here and goes to them."
	var list: Array = []
	give.about_to_popup.connect(func():
		var pop := give.get_popup()
		pop.clear()
		list.assign(people.call().filter(func(p): return all or not p["who"] in who))
		for p in list:
			pop.add_item(str(p["name"]))
		if list.is_empty():
			pop.add_item("Nobody else is in this scene.")
			pop.set_item_disabled(0, true))
	give.get_popup().index_pressed.connect(func(i: int): _change({"op": "give", "item": key, "to": list[i]["who"]}))
	do.add_child(give)
	var gone := _button(do, "Remove", func(): pass)
	gone.tooltip_text = "Deletes it from whoever is shown here. It asks once more."
	gone.pressed.connect(func():
		if gone.text == "Remove":
			gone.text = "Really remove it?"
		else:
			_change({"op": "delete", "item": key}))


func _build_search(box: VBoxContainer) -> void:
	var line := LineEdit.new()
	line.placeholder_text = "Search by name, Enter"
	line.tooltip_text = "Part of the name. Empty = everything."
	line.text = _query
	line.clear_button_enabled = true
	line.text_submitted.connect(func(t: String):
		_query = t.strip_edges()
		line.release_focus()
		_search())
	box.add_child(line)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 170
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_found_box = VBoxContainer.new()
	_found_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_found_box)
	_fill_found()


func _search() -> void:
	send.call({"type": "content-list", "kind": "items", "query": _query, "source": "all", "for": "sheet"})


func _fill_found() -> void:
	if not is_instance_valid(_found_box):
		return
	for c in _found_box.get_children():
		_found_box.remove_child(c)
		c.queue_free()
	for e in _found.slice(0, _shown):
		var b := _button(_found_box, "%s   (%s, %s)" % [str(e["name"]), str(e["type"]), str(e.get("where", ""))], func():
			_change({"op": "add", "src": str(e["src"]), "id": str(e["id"])}))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text = true
		b.tooltip_text = "Adds it to %s." % ("each of them" if int(data.get("count", 1)) > 1 else "them")
	if _found.size() > _shown:
		_button(_found_box, "Show more (%d are left)" % (_found.size() - _shown), func():
			_shown += SOME
			_fill_found()).tooltip_text = "Or type part of the name above."
	elif _found.is_empty():
		_label(_found_box, "Nothing found.", 13)


func _build_new(box: VBoxContainer) -> void:
	var row := HFlowContainer.new()
	box.add_child(row)
	var line := LineEdit.new()
	line.placeholder_text = "Name"
	line.tooltip_text = "The new item's name."
	line.text = _new_name
	line.custom_minimum_size.x = 130
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.text_changed.connect(func(t: String): _new_name = t)
	row.add_child(line)
	var kind := OptionButton.new()
	kind.focus_mode = Control.FOCUS_NONE
	kind.tooltip_text = "What it is, as the game system has it."
	var types: Array = data.get("itemTypes", [])
	for t in types:
		kind.add_item(str(t["label"]))
		if str(t["id"]) == _new_type:
			kind.select(kind.item_count - 1)
	kind.item_selected.connect(func(i: int): _new_type = str(types[i]["id"]))
	row.add_child(kind)
	var make := func():
		if _new_name.strip_edges() == "" or kind.selected < 0:
			sheet.set_status("Give the item a name.")
			return
		line.release_focus()
		_change({"op": "new", "name": _new_name.strip_edges(), "type": str(types[kind.selected]["id"])})
		_new_name = ""
		_adding = ""
	line.text_submitted.connect(func(_t): make.call())
	_button(row, "Make it", make).tooltip_text = "Makes it and opens it, to fill in the rest."


# ---------------- Small parts ----------------

func _grid(box: Node) -> GridContainer:
	var g := GridContainer.new()
	g.columns = 2
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(g)
	return g


func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	if parent is VBoxContainer:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _toggle(parent: Node, text: String, group: ButtonGroup, on: bool, action: Callable) -> Button:
	var b := _button(parent, text, action)
	b.toggle_mode = true
	b.button_group = group
	b.set_pressed_no_signal(on)
	b.clip_text = text.length() > 60
	return b
