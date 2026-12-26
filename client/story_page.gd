extends VBoxContainer
# The Story tab of the Character window: who the character is, and the player's notes. Both are kept with the
# character in Foundry (rules-bot/story.js) and saved by themselves: a moment after the last key, and when the
# player leaves the field, the tab or the character. What comes from Foundry never replaces what is being typed.

const TextBlocks := preload("res://text_blocks.gd")
const AFTER := 1.0             # seconds without a key until it is saved
const AGAIN := 6.0             # no answer for so long: once more

var send := Callable()         # set by sheet.gd
var status := Callable()
var of := ""                   # whose texts these are, as the rules bot named them
var fields := {}               # "who" / "notes" -> {edit, saved, sent, n, wait}
var _rich: ScrollContainer     # who they are, with formatting: only shown
var _blocks: TextBlocks
var _plain: Button
var _parts: Array = []
var _formatted := false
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
			flush())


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
	fields[key] = {"edit": e, "saved": "", "sent": null, "n": 0, "wait": 0.0, "asked": 0.0}
	e.text_changed.connect(func(): fields[key]["wait"] = AFTER)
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
		var f = fields.get(str(msg.get("field", "")))
		if f == null or str(msg.get("of", "")) != of or int(msg.get("n", 0)) != int(f["n"]):
			return
		if str(msg.get("error", "")) != "":
			status.call("Not saved: " + str(msg["error"]))
			f["asked"] = INF  # (not again before the next key)
			return
		f["saved"] = f["sent"]
		f["sent"] = null
		if f["edit"].text == f["saved"]:
			status.call("Saved.")
		return
	if bool(msg.get("first", false)):
		_parts = []
	_parts.append_array(msg["list"] if msg.get("list") is Array else [])
	if not bool(msg.get("last", false)):
		return
	if str(msg.get("of", "")) != of:
		leave()
		of = str(msg.get("of", ""))
	for key in fields:
		var f: Dictionary = fields[key]
		f["edit"].editable = true
		if _changed(f) or f["sent"] != null:
			continue  # what is typed here goes first
		var text := str(msg.get(key, ""))
		f["saved"] = text
		if f["edit"].text.strip_edges() != text.strip_edges():
			f["edit"].text = text
	if not _changed(fields["who"]) and not fields["who"]["edit"].has_focus():
		_formatted = bool(msg.get("rich", false))
	_plain.disabled = bool(msg.get("fixed", false))
	_plain.text = "Only in Foundry can this be changed" if _plain.disabled else "Edit as plain text"
	_blocks.show_blocks(_parts)
	_show_rich()


func _show_rich() -> void:
	_rich.visible = _formatted
	_plain.visible = _formatted
	fields["who"]["edit"].visible = not _formatted


# This character isn't ours to write about any more: what was typed still goes to it.
func leave() -> void:
	flush()
	of = ""
	_formatted = false
	_show_rich()
	for key in fields:
		var f: Dictionary = fields[key]
		f["edit"].text = ""
		f["edit"].editable = false
		f["saved"] = ""
		f["sent"] = null
		f["wait"] = 0.0


func flush() -> void:
	for key in fields:
		_save(key)


static func _changed(f: Dictionary) -> bool:
	return f["edit"].text != f["saved"]


func _save(key: String) -> void:
	var f: Dictionary = fields[key]
	var text: String = f["edit"].text
	f["wait"] = 0.0
	if of == "" or text == (f["saved"] if f["sent"] == null else f["sent"]):
		return
	_send(key, text)


func _send(key: String, text: String) -> void:
	var f: Dictionary = fields[key]
	_count += 1
	f["n"] = _count
	f["sent"] = text
	f["asked"] = AGAIN
	send.call({"type": "story-set", "of": of, "field": key, "n": _count, "text": text})


func _process(delta: float) -> void:
	for key in fields:
		var f: Dictionary = fields[key]
		if f["wait"] > 0.0:
			f["wait"] -= delta
			if f["wait"] <= 0.0:
				_save(key)
		elif f["sent"] != null:
			f["asked"] -= delta
			if f["asked"] <= 0.0:
				_send(key, f["edit"].text)
