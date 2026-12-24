extends CanvasLayer
# Import a character sheet onto your own character ("Import sheet..." on the
# character sheet). Accepts:
#   - a PDF: a fillable Mörk Borg sheet (read from its form fields) or a flat
#     one such as Scvmbirther's, in English or Swedish (read from its text);
#   - a JSON file: a Foundry actor export or an Alchemy RPG character export.
# The file goes to the rules bot in 40 KB pieces. The bot reads it and sends
# back what it found; this window shows it for checking and fixing (values
# it had to guess are marked "?"). Nothing changes until Apply, and "Undo
# import" puts the character back as it was. The character's name is never
# changed, because players are matched to their character by it.

const CHUNK := 40000           # bytes per piece; Godot clients read at most 64 KB at once
const MAX_BYTES := 4 * 1024 * 1024
const ABILITIES := ["strength", "agility", "presence", "toughness"]
const GUESS_COLOR := Color(1.0, 0.82, 0.35)

var send: Callable             # set by main: sends a message to the rules bot
var link                       # set by main: the Foundry connection (for upload pacing)
var on_status: Callable        # set by main: shows a line on the character sheet

var dialog: FileDialog
var panel: PanelContainer
var form: VBoxContainer
var status: Label
var apply_button: Button
var undo_button: Button
var fields := {}               # key -> control
var result: Dictionary = {}    # the bot's last preview
var _pieces: Array = []        # upload waiting to go out
var _upload_id := ""
var _kind := ""
var _total := 0
var _busy := false             # waiting on the bot (upload, apply or undo)


func _ready() -> void:
	layer = 16
	dialog = FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = true
	dialog.filters = PackedStringArray(["*.pdf, *.json ; Character sheets", "*.pdf ; PDF", "*.json ; JSON"])
	dialog.title = "Choose a character sheet (PDF or JSON)"
	dialog.file_selected.connect(_on_file)
	add_child(dialog)

	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.97)
	bg.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)
	var title := Label.new()
	preload("res://input_actions.gd").bind_text(title, "text", "IMPORT A SHEET   (check it, fix it, then Apply; {cancel} closes)")
	box.add_child(title)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(120, 0)
	box.add_child(status)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(780, 430)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	form = VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(form)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	box.add_child(row)
	apply_button = _button(row, "Apply to my character", _on_apply)
	_button(row, "Choose another file", open_file)
	undo_button = _button(row, "Undo import", _on_undo)
	undo_button.disabled = true
	_button(row, "Close", close)
	panel.visible = false
	preload("res://game_window.gd").keep(panel, "player.import", title, [scroll])


func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------- Called by main ----------------

func open_file() -> void:
	dialog.popup_centered_ratio(0.6)


func is_open() -> bool:
	return panel.visible


func close() -> void:
	panel.visible = false


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"import-preview":
			_busy = false
			result = msg.get("result", {}) if msg.get("result") is Dictionary else {}
			_build_form()
			panel.visible = true
		"import-done":
			_busy = false
			undo_button.disabled = not bool(msg.get("undo", false))
			apply_button.disabled = true
			_say(str(msg.get("text", "")))


# An error from the bot while this window is busy.
func on_error(text: String) -> void:
	if not _busy:
		return  # someone else's error (a roll, say)
	_busy = false
	_pieces.clear()
	apply_button.disabled = result.is_empty()
	_say(text)


# ---------------- Upload ----------------

func _on_file(path: String) -> void:
	var lower := path.to_lower()
	_kind = "json" if lower.ends_with(".json") else "pdf"
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		_say("Could not read that file.")
		return
	if bytes.size() > MAX_BYTES:
		_say("That file is too big (4 MB at most).")
		return
	_pieces.clear()
	var i := 0
	while i < bytes.size():
		_pieces.append(bytes.slice(i, mini(i + CHUNK, bytes.size())))
		i += CHUNK
	_total = _pieces.size()
	_busy = true
	_upload_id = str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	_say("Reading %s ..." % path.get_file())


func _process(_delta: float) -> void:
	if _pieces.is_empty():
		return
	# One piece at a time, so the connection's send buffer never overflows.
	if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > 0:
		return
	var index := _total - _pieces.size()
	var piece: PackedByteArray = _pieces.pop_front()
	send.call({"type": "import-chunk", "uploadId": _upload_id, "index": index, "total": _total,
		"kind": _kind, "data": Marshalls.raw_to_base64(piece)})
	if _pieces.is_empty():
		_say("Waiting for the rules bot to read it ...")
	elif _total > 4:
		_say("Sending ... %d%%" % int(100.0 * (index + 1) / _total))


func _say(text: String) -> void:
	status.text = text
	if on_status.is_valid():
		on_status.call(text)


# ---------------- Review form ----------------

func _guessed(key: String) -> bool:
	return (result.get("guessed", []) as Array).has(key)


func _build_form() -> void:
	for c in form.get_children():
		c.queue_free()
	fields.clear()
	apply_button.disabled = false
	var source := str(result.get("source", ""))
	var from_text := {"form": "the PDF's form fields", "text": "the PDF's text (check it closely)",
		"foundry": "a Foundry actor file", "alchemy": "an Alchemy RPG file"}
	var note := "Read from %s. Fields marked ? were guessed." % from_text.get(source, "the file")
	if str(result.get("system", "")) == "other":
		note += "\nThis looks like a sheet for another game; only Mörk Borg sheets can be imported for now, so most fields may be empty or wrong."
	var sheet_name := str(result.get("name", ""))
	var own := str(result.get("character", ""))
	if sheet_name != "" and sheet_name != own:
		note += "\nThe sheet's name is \"%s\"; your character keeps the name \"%s\"." % [sheet_name, own]
	status.text = note

	var top := GridContainer.new()
	top.columns = 4
	top.add_theme_constant_override("h_separation", 10)
	form.add_child(top)
	_text_field(top, "class", "Class", 200)
	_num_field(top, "hp", "HP now", -99, 999)
	_num_field(top, "hpMax", "HP max", 1, 999)
	_num_field(top, "omens", "Omens", 0, 99)
	_num_field(top, "powers", "Powers per day", 0, 99)
	_num_field(top, "silver", "Silver", 0, 999999)
	_num_field(top, "miseries", "Miseries", 0, 7)
	for a in ABILITIES:
		_num_field(top, a, a.capitalize(), -3, 6)
	_text_field(top, "armor", "Armor", 200)
	var tier_label := _label(top, "Armor tier", "armor")
	tier_label.text = "Armor tier"
	var tier := OptionButton.new()
	for t in ["none", "1 (-d2)", "2 (-d4)", "3 (-d6)"]:
		tier.add_item(t)
	tier.select(clampi(int(result.get("armorTier", 0)), 0, 3))
	tier.focus_mode = Control.FOCUS_NONE
	top.add_child(tier)
	fields["armorTier"] = tier

	_list_field("weapons", "Weapons, one per line (name and damage, e.g. Mace d6)", 3)
	_list_field("scrolls", "Scrolls, one per line", 2)
	_list_field("equipment", "Equipment, one per line (\"x4\" at the end = 4 of them)", 5)
	var exact := int(result.get("exactItems", 0))
	var replace := CheckBox.new()
	replace.text = "Replace all my items with these"
	replace.button_pressed = true
	replace.focus_mode = Control.FOCUS_NONE
	form.add_child(replace)
	fields["replaceItems"] = replace
	if exact > 0:
		var ex := CheckBox.new()
		ex.text = "Copy the file's %d items exactly (ignores the three lists above)" % exact
		ex.button_pressed = true
		ex.focus_mode = Control.FOCUS_NONE
		form.add_child(ex)
		fields["exactItems"] = ex
	_list_field("description", "Description", 6)


func _label(parent: Node, text: String, key: String) -> Label:
	var l := Label.new()
	l.text = text + (" ?" if _guessed(key) else "")
	if _guessed(key):
		l.add_theme_color_override("font_color", GUESS_COLOR)
		l.tooltip_text = "Guessed from the text: check it."
		l.mouse_filter = Control.MOUSE_FILTER_PASS
	parent.add_child(l)
	return l


func _num_field(parent: Node, key: String, text: String, lo: int, hi: int) -> void:
	_label(parent, text, key)
	var box := HBoxContainer.new()
	parent.add_child(box)
	var keep := CheckBox.new()
	keep.focus_mode = Control.FOCUS_NONE
	keep.tooltip_text = "Off = leave this as it is on my character."
	var spin := SpinBox.new()
	spin.min_value = lo
	spin.max_value = hi
	spin.custom_minimum_size = Vector2(110, 0)
	var src = result.get("abilities", {}).get(key) if ABILITIES.has(key) else result.get(key)
	keep.button_pressed = src != null
	spin.value = float(src) if src != null else 0.0
	spin.editable = keep.button_pressed
	keep.toggled.connect(func(on: bool): spin.editable = on)
	spin.value_changed.connect(func(_v: float): keep.button_pressed = true)
	box.add_child(keep)
	box.add_child(spin)
	fields[key] = [keep, spin]


func _text_field(parent: Node, key: String, text: String, width: int) -> void:
	_label(parent, text, key)
	var e := LineEdit.new()
	e.text = str(result.get(key, ""))
	e.custom_minimum_size = Vector2(width, 0)
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	e.max_length = 60
	parent.add_child(e)
	fields[key] = e


func _list_field(key: String, text: String, rows: int) -> void:
	_label(form, text, key)
	var e := TextEdit.new()
	var v = result.get(key, "")
	e.text = "\n".join(PackedStringArray(v)) if v is Array else str(v)
	e.custom_minimum_size = Vector2(200, 24 * rows)  # (as wide as the window)
	e.size_flags_vertical = Control.SIZE_EXPAND_FILL
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.set_meta("submit_button", apply_button)
	form.add_child(e)
	fields[key] = e


func _lines(key: String) -> Array:
	var out: Array = []
	for l in (fields[key] as TextEdit).text.split("\n"):
		if l.strip_edges() != "":
			out.append(l.strip_edges())
	return out


func _num(key: String):
	var pair: Array = fields[key]
	return int(pair[1].value) if pair[0].button_pressed else null


func collect() -> Dictionary:
	var d := {
		"class": (fields["class"] as LineEdit).text,
		"armor": (fields["armor"] as LineEdit).text,
		"armorTier": (fields["armorTier"] as OptionButton).selected,
		"weapons": _lines("weapons"),
		"scrolls": _lines("scrolls"),
		"equipment": _lines("equipment"),
		"description": (fields["description"] as TextEdit).text,
		"replaceItems": (fields["replaceItems"] as CheckBox).button_pressed,
		"exactItems": fields.has("exactItems") and (fields["exactItems"] as CheckBox).button_pressed,
		"abilities": {},
	}
	for k in ["hp", "hpMax", "omens", "powers", "silver", "miseries"]:
		d[k] = _num(k)
	if d["miseries"] == null:
		d["miseries"] = 0
	for a in ABILITIES:
		d["abilities"][a] = _num(a)
	return d


func _on_apply() -> void:
	if result.is_empty():
		return
	apply_button.disabled = true
	_busy = true
	_say("Applying ...")
	send.call({"type": "import-apply", "data": collect()})


func _on_undo() -> void:
	undo_button.disabled = true
	_busy = true
	_say("Undoing ...")
	send.call({"type": "import-undo"})
