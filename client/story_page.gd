extends VBoxContainer
# The Story tab of the Character window: who the character is, and the player's notes. Both are kept with the
# character in Foundry (rules-bot/story.js) and saved by themselves: a moment after the last key, and when the
# player leaves the field, the tab or the character. What comes from Foundry never replaces what is being typed: if
# somebody else changed the same text meanwhile, the player says which one stays.

const TextBlocks := preload("res://text_blocks.gd")
const AFTER := 1.0             # seconds without a key until it is saved
const LATEST := 5.0            # ... also while somebody types on
const AGAIN := 6.0             # no answer for so long: once more

var send := Callable()         # set by sheet.gd
var status := Callable()
var of := ""                   # whose texts these are, as the rules bot named them
var fields := {}               # "who" / "notes" -> {edit, saved, sent, n, wait, asked, since, clash, theirs, row, base}
var _rich: ScrollContainer     # who they are, with formatting: only shown
var _blocks: TextBlocks
var _plain: Button
var _parts: Array = []
var _formatted := false
var _flat := false             # "Edit as plain text" was pressed
var _fixed := false
var _later := []               # texts of characters we left, until they are saved: story-set messages with "wait"
var _kept := {}                # what couldn't be saved for them, as somebody else had changed it: "of field" -> text
var _count := 0


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	_heading("WHO I AM")
	_rich = ScrollContainer.new()
	_rich.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_rich.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rich.visible = false
	add_child(_rich)
	_blocks = TextBlocks.new()
	_rich.add_child(_blocks)
	_plain = Button.new()
	_plain.text = "Edit as plain text"
	_plain.tooltip_text = "This text has formatting in Foundry, such as headings or pictures.\nOnce you change it here, only its words are left."
	_plain.focus_mode = Control.FOCUS_NONE
	_plain.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_plain.visible = false
	_plain.pressed.connect(func():
		_formatted = false
		_flat = true
		_show_rich()
		fields["who"]["edit"].grab_focus())
	add_child(_plain)
	_field("who", "Where your character comes from, what they want, what they look like ...")
	_heading("MY NOTES")
	_field("notes", "Names, places, debts, plans ...")
	var hint := Label.new()
	hint.text = "Both are kept with your character in Foundry. The GM can read them there."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hint)
	visibility_changed.connect(func():
		if not is_visible_in_tree():
			flush()
			_flat = _flat and _changed(fields["who"]))


func _heading(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.set_meta("tone", "head")
	add_child(l)


func _field(key: String, hint: String) -> void:
	var e := TextEdit.new()
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.placeholder_text = hint
	e.size_flags_vertical = Control.SIZE_EXPAND_FILL
	e.custom_minimum_size.y = 90
	e.editable = false
	add_child(e)
	var row := HFlowContainer.new()  # both changed it
	row.visible = false
	add_child(row)
	var l := Label.new()
	l.text = "Somebody else changed this text meanwhile."
	l.set_meta("tone", "warn")
	row.add_child(l)
	for b in [["Keep mine", "Yours replaces the text in Foundry.", _keep_mine], ["Take the other", "Drops what you wrote here.", _take_theirs]]:
		var button := Button.new()
		button.text = b[0]
		button.tooltip_text = b[1]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(b[2].bind(key))
		row.add_child(button)
	fields[key] = {"edit": e, "saved": "", "sent": null, "n": 0, "wait": 0.0, "asked": 0.0, "since": 0.0, "clash": false, "theirs": "", "row": row}
	e.text_changed.connect(func():
		var f: Dictionary = fields[key]
		if f["since"] <= 0.0:
			f["since"] = LATEST
		f["wait"] = AFTER)
	e.focus_exited.connect(func(): _save(key))
	e.gui_input.connect(func(ev: InputEvent):
		if ev.is_action_pressed("cancel"):  # done typing: the next one closes the window
			e.release_focus()
			e.accept_event())


# Asked for anew whenever the tab opens, or something about the character changed.
func ask() -> void:
	send.call({"type": "story-get"})


func on_message(msg: Dictionary) -> void:
	if msg["type"] == "story-saved":
		_on_saved(msg)
		return
	if bool(msg.get("first", false)):
		_parts = []
	_parts.append_array(msg["list"] if msg.get("list") is Array else [])
	if not bool(msg.get("last", false)):
		return
	if str(msg.get("of", "")) != of:
		leave()
		of = str(msg.get("of", ""))
	var rich := bool(msg.get("rich", false))
	_fixed = bool(msg.get("fixed", false))
	for key in fields:
		var f: Dictionary = fields[key]
		var e: TextEdit = f["edit"]
		var text := str(msg.get(key, ""))
		e.editable = true
		var kept: String = of + " " + str(key)
		if _kept.has(kept):  # written before we left them, and not saved
			f["saved"] = text
			f["clash"] = not _same(_kept[kept], text)
			e.text = _kept[kept] if f["clash"] else text
			_kept.erase(kept)
		if f["clash"]:
			f["theirs"] = text
			_show_clash(key, key == "who" and _fixed)
			continue
		if _changed(f) or f["sent"] != null:
			continue  # what is typed here goes first
		if not _same(e.text, text):
			var line := e.get_caret_line()
			var column := e.get_caret_column()
			e.text = text
			e.set_caret_line(mini(line, e.get_line_count() - 1))
			e.set_caret_column(column)
		f["saved"] = e.text  # (Foundry may keep a space or an empty line less)
	var who: Dictionary = fields["who"]
	if _fixed or not (_changed(who) or who["sent"] != null or who["clash"] or (_flat and rich)):
		if rich and not _formatted:
			who["edit"].release_focus()
		_formatted = rich and not who["clash"]
		_flat = false
	_plain.disabled = _fixed
	_plain.text = "Only in Foundry can this be changed" if _fixed else "Edit as plain text"
	_blocks.show_blocks(_parts)
	_show_rich()


func _on_saved(msg: Dictionary) -> void:
	var error := str(msg.get("error", ""))
	var clash := bool(msg.get("clash", false))
	for m in _later:
		if int(m["n"]) == int(msg.get("n", 0)):
			_later.erase(m)
			if clash:
				_kept[str(m["of"]) + " " + str(m["field"])] = str(m["text"])
			elif error != "":
				status.call("Not saved: " + error)
			return
	var f = fields.get(str(msg.get("field", "")))
	if f == null or str(msg.get("of", "")) != of or int(msg.get("n", 0)) != int(f["n"]) or f["sent"] == null:
		return
	if clash:
		f["clash"] = true
		f["sent"] = null
		ask()  # what stands there now
		return
	if error != "":
		status.call("Not saved: " + error)
		f["asked"] = INF  # (not again before the next key)
		return
	f["saved"] = f["sent"]
	f["sent"] = null
	if not _changed(f):
		status.call("Saved.")


func _show_clash(key: String, fixed := false) -> void:
	var f: Dictionary = fields[key]
	f["row"].visible = f["clash"]
	(f["row"].get_child(1) as Button).disabled = fixed  # (it has parts only the GM may change)
	(f["row"].get_child(2) as Button).tooltip_text = "Drops what you wrote here. In Foundry it says now:\n\n" + str(f["theirs"]).left(600)


func _keep_mine(key: String) -> void:
	var f: Dictionary = fields[key]
	f["clash"] = false
	f["saved"] = f["theirs"]
	_flat = _flat or key == "who"
	_show_clash(key)
	_send(key, f["edit"].text)


func _take_theirs(key: String) -> void:
	var f: Dictionary = fields[key]
	f["clash"] = false
	f["edit"].text = f["theirs"]
	f["saved"] = f["theirs"]
	f["wait"] = 0.0
	if key == "who":
		_flat = false
	_show_clash(key)
	ask()


static func _same(a: String, b: String) -> bool:
	return " ".join(a.replace("\n", " ").replace("\t", " ").split(" ", false)) == " ".join(b.replace("\n", " ").replace("\t", " ").split(" ", false))


func _show_rich() -> void:
	_rich.visible = _formatted
	_plain.visible = _formatted
	fields["who"]["edit"].visible = not _formatted


# This character isn't ours to write about any more: what was typed still goes to it.
func leave() -> void:
	flush()
	for key in fields:
		var f: Dictionary = fields[key]
		if of != "" and f["clash"]:
			_kept[of + " " + key] = f["edit"].text
		elif of != "" and f["sent"] != null:
			_later.append(_message(key, f["sent"]).merged({"wait": AGAIN}))
		f["edit"].text = ""
		f["edit"].editable = false
		f["saved"] = ""
		f["sent"] = null
		f["wait"] = 0.0
		f["since"] = 0.0
		f["clash"] = false
		_show_clash(key)
	of = ""
	_formatted = false
	_flat = false
	_show_rich()


# Is anything still on its way?
func flush() -> bool:
	for key in fields:
		_save(key)
	return not _later.is_empty() or fields.values().any(func(f): return f["sent"] != null)


static func _changed(f: Dictionary) -> bool:
	return f["edit"].text != f["saved"]


func _save(key: String) -> void:
	var f: Dictionary = fields[key]
	var text: String = f["edit"].text
	f["wait"] = 0.0
	f["since"] = 0.0
	if of == "" or f["clash"] or text == (f["saved"] if f["sent"] == null else f["sent"]):
		return
	_send(key, text)


func _send(key: String, text: String) -> void:
	var f: Dictionary = fields[key]
	_count += 1
	f["n"] = _count
	# What may stand in Foundry: the last text it had, and what we sent since, if only the answer got lost.
	f["base"] = [f["saved"]] + ([] if f["sent"] == null else f["base"].slice(1) + [f["sent"]])
	f["sent"] = text
	f["asked"] = AGAIN
	send.call(_message(key, text))


func _message(key: String, text: String) -> Dictionary:
	return {"type": "story-set", "of": of, "field": key, "n": fields[key]["n"], "text": text, "base": fields[key]["base"], "flat": key == "who" and _flat}


func _process(delta: float) -> void:
	for key in fields:
		var f: Dictionary = fields[key]
		if f["wait"] > 0.0:
			f["wait"] -= delta
			f["since"] -= delta
			if f["wait"] <= 0.0 or f["since"] <= 0.0:
				_save(key)
		elif f["sent"] != null:
			f["asked"] -= delta
			if f["asked"] <= 0.0:
				_send(key, f["edit"].text)
	for m in _later:
		m["wait"] -= delta
		if m["wait"] <= 0.0:
			m["wait"] = AGAIN
			var again: Dictionary = m.duplicate()
			again.erase("wait")
			send.call(again)
