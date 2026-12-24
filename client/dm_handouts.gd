extends VBoxContainer
# The GM's window "Handouts" (dm.handouts): Foundry's journal, showing an entry or one page of it
# to all or some players, and making simple ones (a picture, words). The bot's side is
# rules-bot/journal.js; the page itself is read in handouts.gd.

const Pictures := preload("res://pictures.gd")
const PicturePicker := preload("res://picture_picker.gd")
const AssetCache := preload("res://asset_cache.gd")
const Flat := preload("res://flat_figure.gd")
const GameWindow := preload("res://game_window.gd")
const PIECE := 12000           # letters of a text per message

var handouts                   # handouts.gd
var roll_log                   # its people = who is in this world
var status := Callable()       # a line for the GM
var search: LineEdit
var tree: Tree
var readers: Label
var whom: OptionButton
var ticks: HFlowContainer
var show_button: Button
var hide_button: Button
var read_button: Button
var edit_button: Button
var delete_button: Button
var dialog: ConfirmationDialog
var name_edit: LineEdit
var text_edit: TextEdit
var picture_button: Button
var picture_view: TextureRect
var dialog_note: Label
var _picker: PicturePicker
var _really: ConfirmationDialog
var _picked := ""              # id of the picked entry or page
var _editing := ""             # id of the one in the dialog; "" = a new one
var _picture := ""
var _saving := false
var _seen := false


func _init(h, log_node) -> void:
	handouts = h
	roll_log = log_node
	add_theme_constant_override("separation", 5)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	search = LineEdit.new()
	search.placeholder_text = "Search"
	search.clear_button_enabled = true
	search.tooltip_text = "Only entries and pages with this in their name or folder."
	search.text_changed.connect(func(_t): _fill())
	add_child(search)
	tree = Tree.new()
	tree.hide_root = true
	tree.columns = 2
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 70)
	tree.set_column_clip_content(0, true)
	tree.set_column_clip_content(1, true)
	tree.select_mode = Tree.SELECT_ROW
	tree.focus_mode = Control.FOCUS_NONE
	tree.custom_minimum_size = Vector2(200, 240)
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.tooltip_text = "Foundry's journal, with who can open each. Entries with several pages unfold; a page can be shown by itself. Double click reads it."
	tree.item_selected.connect(func():
		_picked = str(tree.get_selected().get_metadata(0))
		_update())
	tree.item_activated.connect(func(): handouts.read(_picked))
	add_child(tree)
	readers = Label.new()
	readers.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	readers.add_theme_font_size_override("font_size", 13)
	add_child(readers)

	var row := HBoxContainer.new()
	add_child(row)
	whom = OptionButton.new()
	whom.focus_mode = Control.FOCUS_NONE
	whom.fit_to_longest_item = false
	whom.clip_text = true
	whom.add_item("Everyone")
	whom.add_item("Some players")
	whom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	whom.tooltip_text = "Whom Show and Take back are for. Everyone counts for players who come later, too."
	whom.item_selected.connect(func(_i): _update())
	row.add_child(whom)
	show_button = _button(row, "Show", "Opens it on their screens now. They can open it again at any time.", func(): _share(true))
	hide_button = _button(row, "Take back", "They can no longer open it.", func(): _share(false))
	ticks = HFlowContainer.new()
	add_child(ticks)
	var flow := HFlowContainer.new()
	add_child(flow)
	_button(flow, "New...", "A new handout: a picture, words, or both. It is an entry in Foundry's journal; nobody sees it before you show it.", func(): _open_dialog("", {}))
	read_button = _button(flow, "Read", "Opens it on your own screen.", func(): handouts.read(_picked))
	edit_button = _button(flow, "Edit...", "", func(): handouts.send.call({"type": "handout-edit", "id": _picked.get_slice(".", 0)}))
	delete_button = _button(flow, "Delete...", "Deletes it from Foundry's journal. Asks first.", _ask_delete)
	_build_dialog()
	handouts.changed.connect(_fill)
	handouts.edited.connect(_on_answer)
	roll_log.people_changed.connect(_fill_people)
	_fill_people()
	_fill()


# Fresh from Foundry whenever the window comes up.
func _process(_delta: float) -> void:
	if is_visible_in_tree() != _seen:
		_seen = not _seen
		if _seen:
			handouts.send.call({"type": "handouts-get"})


func _build_dialog() -> void:
	dialog = ConfirmationDialog.new()
	dialog.ok_button_text = "Save"
	dialog.dialog_hide_on_ok = false
	dialog.exclusive = false
	var box := VBoxContainer.new()
	dialog.add_child(box)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Name"
	name_edit.tooltip_text = "What it is called. Players see this."
	box.add_child(name_edit)
	var row := HBoxContainer.new()
	box.add_child(row)
	picture_button = _button(row, "", "Opens the pictures to choose from: uploaded ones, Foundry's files and actors, the Library.", _choose_picture)
	picture_button.clip_text = true
	picture_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(row, "From my computer...", "Sends a picture (png, jpg, webp) to Foundry and puts it here.", func():
		Pictures.instance.upload(func(p: String): _use_picture(p), "", "handout"))
	Pictures.instance.uploader.status.connect(func(t: String):
		if dialog.visible and Pictures.instance.uploader.kind() == "handout":
			dialog_note.text = t)
	picture_view = TextureRect.new()
	picture_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture_view.custom_minimum_size.y = 90
	picture_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(picture_view)
	text_edit = TextEdit.new()
	text_edit.placeholder_text = "What it says"
	text_edit.tooltip_text = "Stands under the picture, if there is one."
	text_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	text_edit.custom_minimum_size = Vector2(240, 70)
	text_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(text_edit)
	dialog_note = Label.new()
	dialog_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dialog_note.custom_minimum_size.x = 200
	box.add_child(dialog_note)
	dialog.confirmed.connect(_save)
	add_child(dialog)
	_picker = PicturePicker.new()
	_picker.none = "No picture"
	dialog.add_child(_picker)
	_really = ConfirmationDialog.new()
	_really.title = "Delete"
	_really.ok_button_text = "Delete"
	_really.dialog_autowrap = true
	_really.confirmed.connect(func(): handouts.send.call({"type": "handout-delete", "id": _picked}))
	add_child(_really)


func on_error(text: String) -> void:
	if dialog.visible:
		_saving = false
		dialog_note.text = text


# ---------------- The list ----------------

func _fill() -> void:
	tree.clear()
	var root := tree.create_item()
	var words := search.text.to_lower().split(" ", false)
	var fits := func(t: String) -> bool:
		return Array(words).all(func(w): return t.to_lower().contains(w))
	var folder := ""
	var under := root
	var found := false
	for e in handouts.entries:
		var where := str(e.get("folder", ""))
		var title := str(e.get("name", ""))
		var pages: Array = e.get("pages", [])
		var hits := pages.filter(func(p): return fits.call(where + " " + title + " " + str(p.get("name", ""))))
		if hits.is_empty() and not fits.call(where + " " + title):
			continue
		if where != folder:
			folder = where
			under = tree.create_item(root)
			under.set_text(0, folder)
			under.set_selectable(0, false)
			under.set_selectable(1, false)
			under.set_custom_color(0, Color(0.6, 0.66, 0.75))
		var it := _row(under, e, title)
		found = found or it
		if pages.size() > 1 and not bool(e.get("plain", false)):
			var item := under.get_child(-1)
			for p in hits:
				found = _row(item, p, str(p.get("name", ""))) or found
			item.collapsed = words.is_empty() and not _picked.begins_with(str(e["id"]) + ".")
	if not found:
		_picked = ""
	_update()


# True if it is the picked one.
func _row(parent: TreeItem, e: Dictionary, title: String) -> bool:
	var it := tree.create_item(parent)
	var who := _who(e)
	it.set_text(0, title)
	it.set_tooltip_text(0, title)
	it.set_metadata(0, str(e.get("id", "")))
	it.set_text(1, "all" if who == "Everyone" else "" if who == "" else who)
	it.set_tooltip_text(1, "Open to: " + who if who != "" else "Only you can open it.")
	it.set_custom_color(1, Color(0.55, 0.95, 0.55))
	if str(e.get("id", "")) != _picked:
		return false
	it.select(0)
	return true


func _who(e: Dictionary) -> String:
	var r = e.get("read")
	return ", ".join(PackedStringArray(r)) if r is Array else "Everyone" if str(r) == "all" else ""


func _find(id: String) -> Dictionary:
	for e in handouts.entries:
		if str(e.get("id", "")) == id:
			return e
		for p in e.get("pages", []):
			if str(p.get("id", "")) == id:
				return p
	return {}


func _update() -> void:
	var e := _find(_picked)
	var none := e.is_empty()
	var who := _who(e)
	readers.text = "Pick one to show it." if none else "Open to: " + (who if who != "" else "nobody yet")
	ticks.visible = whom.selected == 1
	for b in [show_button, hide_button, read_button, delete_button, edit_button]:
		b.disabled = none
	hide_button.disabled = none or who == ""
	var entry := _find(_picked.get_slice(".", 0))
	edit_button.disabled = none or not bool(entry.get("plain", false))
	edit_button.tooltip_text = "Changes its name, picture and words." if none or not edit_button.disabled else "This one has formatting or several pages: change it in Foundry."


func _fill_people() -> void:
	var was := _ticked()
	for c in ticks.get_children():
		ticks.remove_child(c)
		c.queue_free()
	for p in roll_log.people:
		if bool(p.get("gm", false)):
			continue
		var c := CheckBox.new()
		var who := str(p.get("who", ""))
		c.text = str(p.get("name", "?")) + (" (%s)" % who if who != "" and who.to_lower() != str(p.get("name", "")).to_lower() else "")
		c.focus_mode = Control.FOCUS_NONE
		c.set_meta("user", str(p.get("id", "")))
		c.button_pressed = str(p.get("id", "")) in was
		c.tooltip_text = "Show and Take back count for this player." + ("" if bool(p.get("on", false)) else " Not here now: they can open it when they are back.")
		ticks.add_child(c)


func _ticked() -> Array:
	return ticks.get_children().filter(func(c): return c.button_pressed).map(func(c): return c.get_meta("user"))


func _share(on: bool) -> void:
	handouts.send.call({"type": "handout-show", "id": _picked, "who": "all" if whom.selected == 0 else _ticked(), "on": on})


func _ask_delete() -> void:
	_really.dialog_text = "Delete \"%s\" from Foundry's journal? This can't be undone." % str(_find(_picked).get("name", ""))
	_really.popup_centered(Vector2i(400, 0))


# ---------------- Making one ----------------

func _open_dialog(id: String, h: Dictionary) -> void:
	_editing = id
	_saving = false
	dialog.title = "New handout" if id == "" else "Edit handout"
	name_edit.text = str(h.get("name", ""))
	text_edit.text = str(h.get("text", ""))
	dialog_note.text = ""
	_use_picture(str(h.get("img", "")))
	GameWindow.popup_kept(dialog, "gm.handout", Vector2i(560, 520))
	name_edit.grab_focus()


func _choose_picture() -> void:
	_picker.open(picture_button, _picture, "", _use_picture)


func _use_picture(path: String) -> void:
	_picture = path
	dialog_note.text = ""
	picture_button.text = "Picture: " + (Pictures.label(path) if path != "" else "none")
	picture_view.texture = null
	picture_view.visible = path != ""
	if path != "":
		handouts.fetch(path, func(t: Texture2D):
			if _picture == path:
				picture_view.texture = t)


func _save() -> void:
	if _saving:
		return
	if name_edit.text.strip_edges() == "":
		dialog_note.text = "Give it a name first."
		return
	if _picture == "" and text_edit.text.strip_edges() == "":
		dialog_note.text = "Pick a picture or write something first."
		return
	_saving = true
	dialog_note.text = "Saving ..."
	if _picture.begins_with(AssetCache.FOLDER + "/"):
		AssetCache.instance.push([Flat.key(_picture)])  # a picture of the Library: Foundry needs it too
	var text := text_edit.text
	for at in range(0, maxi(text.length(), 1), PIECE):
		handouts.send.call({"type": "handout-save", "id": _editing, "name": name_edit.text, "img": _picture,
			"text": text.substr(at, PIECE), "first": at == 0, "last": at + PIECE >= text.length()})


func _on_answer(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"handout-done":
			status.call(str(msg.get("text", "")))
		"handout-saved":
			dialog.hide()
			_saving = false
			search.clear()
			_picked = str(msg.get("id", ""))
			_fill()
			status.call("Saved: " + str(msg.get("name", "")))
		"handout-edit":  # in parts
			if bool(msg.get("first", false)):
				_open_dialog(str(msg.get("id", "")), msg)
			elif _editing == str(msg.get("id", "")):
				text_edit.text += str(msg.get("text", ""))


func _button(parent: Node, text: String, tip: String, press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(press)
	parent.add_child(b)
	return b
