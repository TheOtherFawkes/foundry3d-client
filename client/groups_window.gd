extends AcceptDialog
# "Groups": the groups the GM made ("Rats", "Town guard") and which of them the picked creatures and
# characters are in. A tick puts all the picked ones in, or takes them out; it counts at once.
# Groups say whom creatures run away from (dm_behave.gd) and whom a trigger is about (IN "Rats").
# The rules bot keeps them in Foundry (rules-bot/groups.js). It follows the selection.
# Opened from Selection (dm_mode.gd).

const GameWindow := preload("res://game_window.gd")

var send: Callable             # to the rules bot
var picked: Callable           # () -> [{who: {id} or {userId}, name, groups: [ids]}] of whoever is picked
var all: Callable              # () -> [[id, name], ...]

var _head: Label
var _note: Label
var _list: VBoxContainer
var _new: LineEdit
var _rows := {}                # group id -> {tick, name}
var _shown := ""               # the groups the rows were made for
var _ask: ConfirmationDialog
var _going := ""               # the group Delete was pressed for


func _init() -> void:
	title = "Groups"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	_head = _label(box)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(300, 140)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	_note = _label(box)
	_note.text = "No groups yet. Make one below: \"Rats\", \"Town guard\" ..."
	var row := HBoxContainer.new()
	box.add_child(row)
	_new = LineEdit.new()
	_new.placeholder_text = "New group"
	_new.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new.tooltip_text = "Its name, as scripts use it: IN \"Rats\". The picked creatures and characters are put in it at once."
	_new.text_submitted.connect(func(_t): _add())
	row.add_child(_new)
	var add := Button.new()
	add.text = "Add"
	add.focus_mode = Control.FOCUS_NONE
	add.tooltip_text = "Makes the group and puts the picked ones in it."
	add.pressed.connect(_add)
	row.add_child(add)
	register_text_enter(_new)
	_ask = ConfirmationDialog.new()
	_ask.ok_button_text = "Delete"
	_ask.confirmed.connect(func(): send.call({"type": "group-delete", "id": _going}))
	add_child(_ask)


func _label(box: Node) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(300, 0)
	box.add_child(l)
	return l


func open() -> void:
	_new.text = ""
	_update()
	GameWindow.popup_kept(self, "gm.groups", Vector2i(440, 380))


func _process(_delta: float) -> void:
	if visible:
		_update()


func _update() -> void:
	var folk: Array = picked.call()
	var groups: Array = all.call()
	var names := ", ".join(PackedStringArray(folk.map(func(f): return str(f["name"]))))
	if names.length() > 200:
		names = "%d creatures and characters" % folk.size()
	_head.text = "Pick creatures or players' characters on the map (Select tool)." if folk.is_empty() else "%s: in" % names
	_note.visible = groups.is_empty()
	if str(groups) != _shown:
		_shown = str(groups)
		# (rows stay while they are the same group: one may be typed in)
		var keep := {}
		for g in groups:
			keep[str(g[0])] = str(g[1])
		for id in _rows.keys():
			if not keep.has(id):
				_list.remove_child(_rows[id]["row"])
				_rows[id]["row"].queue_free()
				_rows.erase(id)
		for i in groups.size():
			var id := str(groups[i][0])
			if not _rows.has(id):
				_rows[id] = _row(id)
			_list.move_child(_rows[id]["row"], i)
			_rows[id]["is"] = keep[id]
			if not _rows[id]["name"].has_focus():
				_rows[id]["name"].text = keep[id]
	for id in _rows:
		var n := folk.filter(func(f): return f["groups"].has(id)).size()
		var tick: CheckBox = _rows[id]["tick"]
		tick.disabled = folk.is_empty()
		tick.set_pressed_no_signal(n > 0 and n == folk.size())
		_rows[id]["some"].text = "%d of %d" % [n, folk.size()] if n > 0 and n < folk.size() else ""


func _row(id: String) -> Dictionary:
	var row := HBoxContainer.new()
	_list.add_child(row)
	var tick := CheckBox.new()
	tick.focus_mode = Control.FOCUS_NONE
	tick.tooltip_text = "On: all the picked creatures and characters are in this group. A click puts them in, or takes them out."
	tick.toggled.connect(func(on: bool):
		send.call({"type": "group-put", "id": id, "on": on, "who": picked.call().map(func(f): return f["who"])}))
	row.add_child(tick)
	var some := Label.new()
	row.add_child(some)
	var name_edit := LineEdit.new()
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.tooltip_text = "The group's name. Type another one to rename it; scripts that use the old name have to be changed too."
	name_edit.text_submitted.connect(func(_t): name_edit.release_focus())
	name_edit.focus_exited.connect(func(): _rename(id))
	row.add_child(name_edit)
	var gone := Button.new()
	gone.text = "Delete"
	gone.focus_mode = Control.FOCUS_NONE
	gone.tooltip_text = "Deletes the group. The creatures in it stay as they are."
	gone.pressed.connect(func():
		_going = id
		_ask.dialog_text = "Delete the group \"%s\"?\nWhoever is in it stays, only the group is gone. Scripts that name it stop working." % _rows[id]["is"]
		_ask.popup_centered())
	row.add_child(gone)
	return {"row": row, "tick": tick, "some": some, "name": name_edit, "is": ""}


func _rename(id: String) -> void:
	if not _rows.has(id):
		return
	var t: String = _rows[id]["name"].text.strip_edges()
	if t == "" or t == _rows[id]["is"]:
		_rows[id]["name"].text = _rows[id]["is"]
	elif _named(t) not in ["", id]:
		_rows[id]["name"].text = _rows[id]["is"]
		send.call({"type": "group-set", "id": id, "name": t})  # (the rules bot says why not)
	else:
		_rows[id]["is"] = t  # (shows until the rules bot says so too)
		send.call({"type": "group-set", "id": id, "name": t})


# The group of that name, "" if there is none.
func _named(t: String) -> String:
	for g in all.call():
		if str(g[1]).to_lower() == t.to_lower():
			return str(g[0])
	return ""


func _add() -> void:
	var t := _new.text.strip_edges()
	if t == "":
		_new.grab_focus()
		return
	var who: Array = picked.call().map(func(f): return f["who"])
	var there := _named(t)
	if there == "":
		send.call({"type": "group-set", "name": t, "who": who})
	elif not who.is_empty():
		send.call({"type": "group-put", "id": there, "on": true, "who": who})  # (what was meant)
	_new.text = ""
