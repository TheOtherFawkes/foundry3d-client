extends "res://clutter_editor.gd"
# The window of one of the Generator's groups (dungeon_gen.gd GROUPS): what is in it and
# how often each comes up. The list itself, with its "How often" and "Share" columns, is
# the Clutter window's.

signal often                   # a "How often" was changed
signal add(from: Control)      # Add... was clicked: something is to be picked under it

var extra: HFlowContainer       # room for more about the group, under the list
var key := ""                  # the setting shown
var _group: Array = []         # [[id, how often], ...], the Generator's own: changed in place


func setup(owner_dm) -> void:
	dm = owner_dm
	ok_button_text = "Close"
	exclusive = false
	visible = false
	var box := VBoxContainer.new()
	add_child(box)
	_items = _tree(box, "")
	_items.custom_minimum_size = Vector2(420, 220)
	var b := _button(box, "Add...", func(): pass)
	b.pressed.connect(func(): add.emit(b))
	b.tooltip_text = "One more to mix in."
	extra = HFlowContainer.new()
	box.add_child(extra)


func show_group(text: String, head: String) -> void:
	title = text
	_items.set_column_title(NAME, head)
	if not visible:
		GameWindow.popup_kept(self, "gm.group", get_contents_minimum_size())


# name_of, icon_of: id -> what the list shows for it.
func fill(group: Array, name_of: Callable, icon_of: Callable) -> void:
	_group = group
	var at := _items.get_scroll()
	_items.clear()
	var root := _items.create_item()
	for e in group:
		var it := _row(_items, root, name_of.call(e[0]), e[1], "Take this out")
		it.set_metadata(NAME, {"slot": "walls", "entry": e[0]})  # (counted as it is, like wall styles)
		it.set_tooltip_text(NAME, name_of.call(e[0]))
		it.set_icon(NAME, icon_of.call(e[0]))
		it.set_icon_max_width(NAME, 26)
	_shares(root)
	_keep_scroll(_items, at)


func _on_often(tree: Tree, it: TreeItem, w: float) -> void:
	for x in _rows_for(tree, it):
		_set_often(x, w)
		for e in _group:
			if e[0] == x.get_metadata(NAME)["entry"]:
				e[1] = w
	_shares(tree.get_root())
	often.emit()


func _on_out(it: TreeItem, _col: int, _button_id: int, _mouse: int, tree: Tree) -> void:
	var ids := _rows_for(tree, it).map(func(x): return x.get_metadata(NAME)["entry"])
	_group.assign(_group.filter(func(e): return not ids.has(e[0])))
	changed.emit.call_deferred()  # (not while the tree is still handling the click)


func _process(_delta: float) -> void:
	pass  # no picture to turn here
