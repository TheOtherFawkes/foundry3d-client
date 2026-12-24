extends PopupPanel
# The window with pictures for a flat character (pictures.gd): small copies to click, first
# the avatar from Foundry. look_kind.gd opens it.

const GameWindow := preload("res://game_window.gd")
const Pictures := preload("res://pictures.gd")

var none := "Its Foundry avatar"  # what choosing no picture is called
var _done: Callable
var _source: OptionButton
var _search: LineEdit
var _where: Label
var _list: ItemList
var _items: Array = []         # what the bot sent: {p, n, d}
var _dir := ""
var _now := ""
var _avatar := ""
var _left := {}                # row -> path: rows still without their small copy
var _folder: Texture2D


func _build() -> void:
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.09, 0.09, 0.1)
	back.border_color = Color(0.4, 0.42, 0.48)
	back.set_border_width_all(1)
	back.set_content_margin_all(10)
	add_theme_stylebox_override("panel", back)
	var box := VBoxContainer.new()
	add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	_source = OptionButton.new()
	_source.focus_mode = Control.FOCUS_NONE
	_source.tooltip_text = "Where the pictures below come from."
	_source.item_selected.connect(func(_i): _ask(""))
	row.add_child(_source)
	_search = LineEdit.new()
	_search.placeholder_text = "Search"
	_search.tooltip_text = "Only pictures with this in their name."
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t): _fill())
	row.add_child(_search)
	_where = Label.new()
	_where.clip_text = true
	box.add_child(_where)
	_list = ItemList.new()
	_list.icon_mode = ItemList.ICON_MODE_TOP
	_list.max_columns = 0
	_list.same_column_width = true
	_list.fixed_column_width = 100
	_list.fixed_icon_size = Vector2i(Pictures.THUMB, Pictures.THUMB)
	_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_list.custom_minimum_size = Vector2(460, 340)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.focus_mode = Control.FOCUS_NONE
	_list.item_clicked.connect(_on_click)
	box.add_child(_list)
	_folder = _list.get_theme_icon("folder", "FileDialog")
	Pictures.instance.listed.connect(_on_listed)
	GameWindow.keep_popup(self, "pictures")


# Opens under the control that asks. now = the chosen path ("" = the avatar), avatar = where
# the avatar is, if known. done gets the path of each picture clicked; the window stays open.
func open(from: Control, now: String, avatar: String, done: Callable) -> void:
	if Pictures.instance == null:
		return
	_done = done
	_now = now
	_avatar = avatar
	if _list == null:
		_build()
	var names: Dictionary = Pictures.instance.sources()
	if _source.item_count != names.size():
		_source.clear()
		for k in names:
			_source.add_item(names[k])
			_source.set_item_metadata(_source.item_count - 1, k)
	_ask(_dir)
	var size := GameWindow.popup_size(self, "pictures")
	var room := Vector2i(from.get_viewport().get_visible_rect().size)
	var at := Vector2i(from.get_screen_position() + Vector2(0, from.size.y))
	popup(Rect2i(at.clamp(Vector2i.ZERO, (room - size).max(Vector2i.ZERO)), size))


func _ask(dir: String) -> void:
	_dir = dir
	_items = []
	_fill()
	_where.text = "Looking ..."
	Pictures.instance.ask(str(_source.get_selected_metadata()), dir)


func _on_listed(msg: Dictionary) -> void:
	if str(msg.get("source", "")) != str(_source.get_selected_metadata()) or str(msg.get("dir", "")) != _dir:
		return  # the answer to an earlier question
	if msg.get("first", false):
		_items = []
	_items.append_array(msg.get("list", []))
	if msg.get("last", false):
		_fill()


func _fill() -> void:
	_list.clear()
	_left.clear()
	var want := _search.text.strip_edges().to_lower()
	var n := 0
	if want == "" and _dir == "":
		_add(none, "")
	if _dir != "":
		_add_dir("..", _dir.get_base_dir())
	for e in _items:
		var name := str(e.get("n", ""))
		if want != "" and not name.to_lower().contains(want):
			continue
		if e.get("d"):
			_add_dir(name, str(e["p"]))
		else:
			_add(name, str(e.get("p", "")))
			n += 1
	var source := str(_source.get_selected_metadata())
	_where.text = _dir if _dir != "" else "%d picture%s" % [n, "" if n == 1 else "s"]
	if n == 0 and source == "uploads" and want == "":
		_where.text = "No pictures sent yet: Upload... sends one from this computer."


func _add(name: String, path: String) -> void:
	var i := _list.add_item(name)
	_list.set_item_metadata(i, {"p": path})
	_list.set_item_tooltip(i, name)
	if path == _now:
		_list.select(i)
	if path != "" or _avatar != "":
		_left[i] = path if path != "" else _avatar


func _add_dir(name: String, path: String) -> void:
	var i := _list.add_item(name, _folder)
	_list.set_item_metadata(i, {"p": path, "d": true})


func _on_click(i: int, _at: Vector2, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT:
		return
	var m: Dictionary = _list.get_item_metadata(i)
	if m.has("d"):
		_search.clear()
		_ask(m["p"])
		return
	_now = m["p"]
	_done.call(_now)


# Only what is in view is fetched and read.
func _process(_delta: float) -> void:
	if not visible or _list == null or _left.is_empty():
		return
	var top := _list.get_v_scroll_bar().value
	for i in _left.keys():
		var r := _list.get_item_rect(i)
		if r.end.y < top or r.position.y > top + _list.size.y:
			continue
		var t: Texture2D = Pictures.instance.thumb(_left[i])
		if t != null:
			_list.set_item_icon(i, t)
			_left.erase(i)
