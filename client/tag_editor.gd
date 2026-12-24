extends AcceptDialog
# "Edit tags...": the tag tree on the left; name, colour, place and keywords of
# the picked tag on the right, with the items it has now. Every change counts at
# once (asset_tags.gd saves it).

const GameWindow := preload("res://game_window.gd")
const NAME := 0
const EDGE := 28               # px at a list's top and bottom where a drag scrolls it

var tags                       # the shared asset_tags.gd
var _id := ""                  # the tag being edited
var _tree: Tree
var _form: VBoxContainer
var _name: LineEdit
var _color: ColorPickerButton
var _parent: OptionButton
var _words: TextEdit
var _count: Label
var _list: ItemList
var _ask: ConfirmationDialog
var _ask_id := ""
var _filling := false


func setup(t) -> void:
	tags = t
	title = "Tags"
	ok_button_text = "Close"
	exclusive = false
	visible = false
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 12)
	add_child(split)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(left)
	_tree = Tree.new()
	_tree.hide_root = true
	_tree.custom_minimum_size = Vector2(260, 420)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.tooltip_text = "Drag a tag onto another one to put it inside; onto the empty space to take it out."
	_tree.item_selected.connect(func():
		if not _filling:  # (later: the tree is still handling the click, and _show refills it)
			_show.call_deferred(str(_tree.get_selected().get_metadata(NAME))))
	_tree.set_drag_forwarding(_drag, _can_drop, _drop)
	_tree.add_theme_constant_override("scroll_border", 0)  # (drag_scroll does it)
	left.add_child(_tree)
	var row := HBoxContainer.new()
	left.add_child(row)
	_button(row, "New tag", func(): open(tags.new_tag("New tag")))
	_button(row, "New tag inside", func():
		if _id != "":
			open(tags.new_tag("New tag", _id)))
	_button(row, "Delete...", func(): ask_delete(_id))
	_form = VBoxContainer.new()
	_form.custom_minimum_size = Vector2(380, 0)
	_form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(_form)
	row = _row("Name")
	_name = LineEdit.new()
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.text_changed.connect(func(t2: String): _change("name", t2))
	row.add_child(_name)
	_color = ColorPickerButton.new()
	_color.edit_alpha = false
	_color.custom_minimum_size = Vector2(44, 0)
	_color.tooltip_text = "The tag's colour in the lists."
	_color.popup_closed.connect(func(): _change("color", _color.color.to_html(false)))
	row.add_child(_color)
	row = _row("Inside")
	_parent = OptionButton.new()
	_parent.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_parent.item_selected.connect(func(i: int): tags.set_parent(_id, str(_parent.get_item_metadata(i))))
	row.add_child(_parent)
	var l := Label.new()
	l.text = "Keywords: items with one of these words in their name or pack get this tag"
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_form.add_child(l)
	_words = TextEdit.new()
	_words.custom_minimum_size = Vector2(0, 90)
	_words.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_words.placeholder_text = "tree, birch, dead tree, candle*, -stump"
	_words.tooltip_text = "Whole words, separated by commas or lines.\ndead tree: both words, next to each other.\ncandle*: words that start with candle.\n-stump: never items with this word.\ntexture and object also count as words, so -object leaves out every object."
	_words.text_changed.connect(func(): _change("words", _words.text))
	_form.add_child(_words)
	_count = Label.new()
	_form.add_child(_count)
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 220)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_form.add_child(_list)
	_ask = ConfirmationDialog.new()
	_ask.title = "Delete tag"
	_ask.ok_button_text = "Delete"
	_ask.confirmed.connect(func():
		if _id == _ask_id:
			_id = ""
		tags.delete_tag(_ask_id))
	tags.changed.connect(func():
		if visible:
			_fill())


func _process(delta: float) -> void:
	if visible:
		drag_scroll(_tree, delta)


# Scrolls a list while something is dragged at its top or bottom edge, faster
# further out. (Godot's own version stops when the mouse is right at the top.)
static func drag_scroll(tree: Tree, delta: float) -> void:
	if not tree.is_visible_in_tree() or not tree.get_viewport().gui_is_dragging():
		return
	var at := tree.get_local_mouse_position()
	if not Rect2(Vector2.ZERO, tree.size).grow(EDGE).has_point(at):
		return
	var step := minf(at.y - EDGE, 0.0) + maxf(at.y - tree.size.y + EDGE, 0.0)
	if step != 0.0:
		for c in tree.get_children(true):
			if c is VScrollBar:
				c.value += step * 14.0 * delta


func _button(parent: Control, text: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)


func _row(text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	_form.add_child(row)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(60, 0)
	row.add_child(l)
	return row


# Opens the window on a tag ("" = the last one, or the first).
func open(id: String) -> void:
	if id != "":
		_id = id
	if not tags.tags.has(_id):
		var all: Array = tags.sorted_ids()
		_id = str(all[0]) if not all.is_empty() else ""
	if not visible:
		GameWindow.popup_kept(self, "gm.tags", Vector2i(720, 540))
	_show(_id)
	if id != "":
		_name.grab_focus()
		_name.select_all()


func ask_delete(id: String) -> void:
	if not tags.tags.has(id):
		return
	_ask_id = id
	if _ask.get_parent() == null:
		add_sibling(_ask)
	var inside: int = tags.children(id).size()
	_ask.dialog_text = "Delete the tag \"%s\"? This can't be undone.\n%d items lose it; the items themselves stay.%s" % [
			tags.tags[id]["name"], tags.direct(id).size(), "\nThe %d tags inside it move up one step." % inside if inside > 0 else ""]
	_ask.popup_centered()


func _change(what: String, value: String) -> void:
	if not _filling and _id != "":
		tags.set_tag(_id, what, value)


# The tag tree and the item list (not the boxes being typed in).
func _fill() -> void:
	_filling = true
	if not tags.tags.has(_id):
		_id = ""
	_tree.clear()
	_add_rows(_tree.create_item(), "")
	_parent.clear()
	_parent.add_item("(outermost)")
	_parent.set_item_metadata(0, "")
	_parent.select(0)
	for id in tags.sorted_ids():
		if _id != "" and not tags.is_inside(id, _id):
			_parent.add_item(tags.path(id))
			_parent.set_item_metadata(_parent.item_count - 1, id)
			if id == str(tags.tags[_id]["parent"]):
				_parent.select(_parent.item_count - 1)
	_filling = false
	_form.visible = _id != ""
	if _id == "":
		return
	var has: Dictionary = tags.direct(_id)
	var known: Dictionary = tags.known()
	var rows := []
	var n := {"object": 0, "texture": 0}
	for key in known:
		var h: Dictionary = tags.by_hand(key)
		var note := ""
		if has.has(key):
			n[known[key]["type"]] += 1
			note = "   (added by hand)" if _id in h.get("add", []) else ""
		elif _id in h.get("off", []):
			note = "   (taken off by hand)"
		else:
			continue
		rows.append("%s   ·  %s%s" % [known[key]["label"], known[key]["pack"], note])
	rows.sort_custom(func(a, b): return str(a).naturalnocasecmp_to(str(b)) < 0)
	_count.text = "Has it now: %d objects, %d textures" % [n["object"], n["texture"]]
	_list.clear()
	for r in rows:
		_list.add_item(r)


func _add_rows(row: TreeItem, id: String) -> void:
	for c in tags.children(id):
		var it := _tree.create_item(row)
		it.set_text(NAME, str(tags.tags[c]["name"]))
		it.set_custom_color(NAME, (tags.color(c) as Color).lightened(0.25))
		it.set_metadata(NAME, c)
		_add_rows(it, c)
		if c == _id:
			it.select(NAME)
			_scroll_to_picked.call_deferred()


func _scroll_to_picked() -> void:
	if _tree.get_selected() != null:
		_tree.scroll_to_item(_tree.get_selected())


func _show(id: String) -> void:
	_id = id
	_fill()
	if id == "":
		return
	_filling = true
	_name.text = str(tags.tags[id]["name"])
	_color.color = tags.color(id)
	_words.text = str(tags.tags[id]["words"])
	_filling = false


func _tag_at(at: Vector2) -> String:
	var it := _tree.get_item_at_position(at)
	return str(it.get_metadata(NAME)) if it != null else ""


func _drag(at: Vector2) -> Variant:
	var id := _tag_at(at)
	if id == "":
		return null
	var l := Label.new()
	l.text = str(tags.tags[id]["name"])
	_tree.set_drag_preview(l)
	_tree.drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	return {"tag": id}


func _can_drop(at: Vector2, data: Variant) -> bool:
	if not data is Dictionary or not data.has("tag"):
		return false
	var to := _tag_at(at)
	return to == "" or not tags.is_inside(to, data["tag"])


func _drop(at: Vector2, data: Variant) -> void:
	tags.set_parent(data["tag"], _tag_at(at))
