extends VBoxContainer
# A list of things on a tab of the Character window (sheet.gd): one line each with its name, a note and its
# buttons. A click on a line shows below what it is, as it stands in Foundry, with all its buttons.
# What is in the list is the rules module's (rules-bot/systems/README.md, "The character sheet").

const TextBlocks := preload("res://text_blocks.gd")

var sheet                      # sheet.gd: makes the buttons, asks for the texts
var items: Array = []
var picked := ""               # the id of the one that is open below
var search: LineEdit
var _filters: HFlowContainer
var _top: VBoxContainer        # what stands above the list
var _group := ""               # "" = all
var _groups: Array = []
var _scroll: ScrollContainer
var _list: VBoxContainer
var _detail: VBoxContainer
var _name: Label
var _note: Label
var _text: TextBlocks
var _buttons: HFlowContainer
var _hint: Label
var _texts := {}               # item id -> its blocks, as last read
var _parts: Array = []         # of a text that comes in several messages
var _rows := {}                # item id -> its line


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	_top = VBoxContainer.new()
	add_child(_top)
	search = LineEdit.new()
	search.placeholder_text = "Search what you carry"
	search.clear_button_enabled = true
	search.text_changed.connect(func(_t): _filter())
	search.text_submitted.connect(func(_t): search.release_focus())
	add_child(search)
	_filters = HFlowContainer.new()
	add_child(_filters)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_stretch_ratio = 1.7
	_scroll.custom_minimum_size.y = 90
	add_child(_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 0)
	_scroll.add_child(_list)
	_detail = VBoxContainer.new()
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_detail)
	_detail.add_child(HSeparator.new())
	var head := HFlowContainer.new()
	head.add_theme_constant_override("h_separation", 14)
	_detail.add_child(head)
	_name = Label.new()
	_name.add_theme_font_size_override("font_size", 18)
	head.add_child(_name)
	_note = Label.new()
	head.add_child(_note)
	var words := ScrollContainer.new()
	words.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	words.size_flags_vertical = Control.SIZE_EXPAND_FILL
	words.custom_minimum_size.y = 40
	_detail.add_child(words)
	_text = TextBlocks.new()
	words.add_child(_text)
	_buttons = HFlowContainer.new()
	_detail.add_child(_buttons)
	_hint = Label.new()
	_hint.text = "Click one to read what it is. Drag any button to a hotkey."
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_hint)
	_show_detail()


func show_items(list: Array, with_search: bool, top: Array = []) -> void:
	_empty(_top)
	_top.visible = not top.is_empty()
	for block in top:
		if block.has("row"):
			var line := HFlowContainer.new()
			_top.add_child(line)
			for part in sheet._blocks(block, "row"):
				sheet._add_part(line, part)
		else:
			sheet._add_block(_top, block)
	items = list
	search.visible = with_search
	_groups = []
	for i in items:
		for g in i["groups"] if i.get("groups") is Array else []:
			if not g in _groups:
				_groups.append(g)
	if not _group in _groups or not with_search:
		_group = ""
	_filters.visible = with_search and _groups.size() > 1
	_empty(_filters)
	for g in [""] + _groups:
		var b := Button.new()
		b.text = "All" if g == "" else str(g)
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func():
			_group = str(g)
			_mark_filters()
			_filter())
		_filters.add_child(b)
	_mark_filters()
	_empty(_list)
	_rows = {}
	for i in items:
		_add_row(i)
	# The notes stand below each other, whatever buttons follow.
	var wide := 0.0
	for line in _list.get_children():
		wide = maxf(wide, line.get_meta("does").get_combined_minimum_size().x)
	for line in _list.get_children():
		line.get_meta("does").custom_minimum_size.x = minf(wide, 260.0)
	if items.is_empty():
		_list.add_child(_dim(Label.new(), "Nothing."))
	_hint.visible = not items.is_empty()
	_filter()
	if _open().is_empty():
		picked = ""
	else:
		_ask()  # (it may have changed)
	_show_detail()


# Another character: nothing of the one before stays.
func forget() -> void:
	picked = ""
	_texts.clear()
	search.text = ""
	_group = ""
	show_items([], search.visible)


func pick(id: String) -> void:
	picked = "" if id == picked else id
	_ask()
	_show_detail()


func on_text(msg: Dictionary) -> void:
	if bool(msg.get("first", false)):
		_parts = []
	_parts.append_array(msg["list"] if msg.get("list") is Array else [])
	if not bool(msg.get("last", false)):
		return
	var id := str(msg.get("itemId", ""))
	var before = _texts.get(id)
	_texts[id] = _parts
	if id == picked and before != _parts:
		_show_text()


func _ask() -> void:
	if picked != "" and sheet.send.is_valid():
		sheet.send.call({"type": "item-read", "itemId": picked})


func _open() -> Dictionary:
	for i in items:
		if picked != "" and str(i.get("id", "")) == picked:
			return i
	return {}


func _add_row(i: Dictionary) -> void:
	var id := str(i.get("id", ""))
	var line := PanelContainer.new()
	line.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	line.set_meta("item", i)
	_list.add_child(line)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(box)
	var row := HBoxContainer.new()
	row.custom_minimum_size.y = 32
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	var title := Label.new()
	title.text = str(i.get("name", ""))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.custom_minimum_size.x = 80
	if bool(i.get("on", false)):
		title.add_theme_color_override("font_color", sheet.tone("head"))
	row.add_child(title)
	if Color.html_is_valid(str(i.get("color", ""))):  # the light it gives
		var dot := Label.new()
		dot.text = "●"
		dot.tooltip_text = "The colour of its light"
		dot.mouse_filter = Control.MOUSE_FILTER_PASS
		dot.add_theme_color_override("font_color", Color.html(str(i["color"])))
		row.add_child(dot)
	if str(i.get("note", "")) != "":
		var note := _dim(Label.new(), str(i["note"]))
		note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		note.size_flags_stretch_ratio = 0.8
		note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(note)
	var does := HBoxContainer.new()
	does.alignment = BoxContainer.ALIGNMENT_END
	does.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(does)
	for part in sheet._blocks(i, "row"):
		sheet._add_part(does, part)
	line.set_meta("does", does)
	box.add_child(HSeparator.new())
	if id == "":
		return
	_rows[id] = line
	line.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	line.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			pick(id)
			line.accept_event())


func _filter() -> void:
	var want := search.text.strip_edges().to_lower() if search.visible else ""
	for line in _list.get_children():
		if line.has_meta("item"):
			var i: Dictionary = line.get_meta("item")
			line.visible = (_group == "" or (i.get("groups") is Array and _group in i["groups"])) and (want == "" or (str(i.get("name", "")) + " " + str(i.get("note", ""))).to_lower().contains(want))


func _mark_filters() -> void:
	for n in _filters.get_child_count():
		var b: Button = _filters.get_child(n)
		if ([""] + _groups)[n] == _group:
			b.add_theme_color_override("font_color", sheet.tone("head"))
		else:
			b.remove_theme_color_override("font_color")


func _show_detail() -> void:
	var i := _open()
	_detail.visible = not i.is_empty()
	for id in _rows:
		var mark := StyleBoxFlat.new()
		mark.bg_color = Color(sheet.tone("head"), 0.13)
		_rows[id].add_theme_stylebox_override("panel", mark if id == picked else StyleBoxEmpty.new())
	if i.is_empty():
		return
	_name.text = str(i.get("name", ""))
	_name.add_theme_color_override("font_color", sheet.tone("head"))
	_dim(_note, str(i.get("note", "")))
	var typing := _typing(i)
	_empty(_buttons)
	for part in sheet._blocks(i, "row") + sheet._blocks(i, "more"):
		sheet._add_part(_buttons, part)
	if search.visible:  # (not a feat)
		var place: Button = sheet._action_button(_buttons, "Place", {"kind": "place", "itemId": picked}, "Place " + str(i.get("name", "")))
		place.tooltip_text = "Put it down in the scene: on the floor, on a wall, on a table. Anybody within reach can move it or take it.\nDrag it onto a hotkey slot to put it on a key."
		if sheet.can_throw and not sheet.no_throw.has(str(i.get("name", "")).strip_edges().to_lower()):
			var throw: Button = sheet._action_button(_buttons, "Throw", {"kind": "throw", "itemId": picked}, "Throw " + str(i.get("name", "")))
			throw.tooltip_text = "Throw it somewhere, at somebody, or to somebody. The dice say how close it lands.\nDrag it onto a hotkey slot to put it on a key."
	var change := Button.new()
	change.text = "Edit..."
	change.focus_mode = Control.FOCUS_NONE
	change.tooltip_text = "Everything Foundry keeps of it: its name, its text, its numbers."
	change.pressed.connect(func(): sheet.open_own_edit(picked))
	_buttons.add_child(change)
	if not typing.is_empty():
		for e in _buttons.find_children("*", "LineEdit", true, false):
			if e.get_meta("action") == typing["action"]:
				e.grab_focus()
				e.text = typing["text"]
				e.caret_column = typing["at"]
	_show_text()


# The number of this item that is being typed right now, as its field is about to be made anew: it isn't sent half-written.
func _typing(i: Dictionary) -> Dictionary:
	var e := get_viewport().gui_get_focus_owner() as LineEdit
	if e == null or not _buttons.is_ancestor_of(e) or str(e.get_meta("action").get("itemId", "")) != str(i.get("id", "")):
		return {}
	var out := {"action": e.get_meta("action"), "text": e.text, "at": e.caret_column}
	e.set_meta("was", e.text.strip_edges())
	return out


func _show_text() -> void:
	if not _texts.has(picked):
		_text.say("...")
	elif _texts[picked].is_empty():
		_text.say("Foundry has no description of it.")
	else:
		_text.show_blocks(_texts[picked])


func _dim(l: Label, text: String) -> Label:
	l.text = text
	l.add_theme_color_override("font_color", sheet.tone("soft"))
	return l


static func _empty(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func refresh() -> void:
	if _detail != null and is_visible_in_tree() and _detail.visible:
		_show_detail()
