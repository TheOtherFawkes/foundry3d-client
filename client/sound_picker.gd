extends AcceptDialog
# "Add sounds": every sound file that lies in Foundry, in a playlist or not, to tick, listen to
# and put in a playlist. Files from this computer go into that playlist too (asset_upload.gd).
# Opened from the Music window (sound_mixer.gd). The rules bot looks through Foundry's data
# folder and sends what it finds bit by bit (message "sound-files").

const GameWindow := preload("res://game_window.gd")

var mixer                       # sound_mixer.gd
var list_id := ""               # the playlist that gets them
var found := {}                 # path -> true: the sound files in Foundry's data folder
var _looking := false
var _ticked := {}               # path -> name
var _search: LineEdit
var _tree: Tree
var _note: Label
var _playing := ""              # the path being listened to
var _dirty := false


func build(owner_mixer) -> void:
	mixer = owner_mixer
	exclusive = false
	dialog_hide_on_ok = false
	ok_button_text = "Add"
	add_cancel_button("Close")
	confirmed.connect(_add)
	visibility_changed.connect(func():
		if not visible:
			_listen(""))
	var box := VBoxContainer.new()
	add_child(box)
	_search = LineEdit.new()
	_search.placeholder_text = "Search"
	_search.tooltip_text = "Part of a name, a folder or a playlist."
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t): _dirty = true)
	box.add_child(_search)
	_tree = Tree.new()
	_tree.columns = 3
	_tree.hide_root = true
	_tree.hide_folding = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.set_column_expand(0, false)
	_tree.set_column_custom_minimum_width(0, 30)
	_tree.set_column_expand_ratio(1, 3)
	_tree.set_column_expand_ratio(2, 2)
	_tree.set_column_clip_content(1, true)
	_tree.set_column_clip_content(2, true)
	_tree.add_theme_constant_override("item_margin", 0)
	_tree.custom_minimum_size = Vector2(240, 120)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.item_edited.connect(func():
		var it := _tree.get_edited()
		_tick(it, it.is_checked(1)))
	_tree.gui_input.connect(_on_click)
	box.add_child(_tree)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(200, 0)
	box.add_child(_note)
	mixer.upload_line(box)
	var up := Button.new()
	up.text = "Upload from this computer..."
	up.tooltip_text = "Sound files (.ogg, .mp3, .wav), as many as you like. They go straight into the playlist.\nDropping files or folders on the game while the Music window is open does the same."
	up.focus_mode = Control.FOCUS_NONE
	up.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	up.pressed.connect(func(): mixer.dm.uploader.pick("sound", {"list": list_id}))
	box.add_child(up)


func open(id: String) -> void:
	list_id = id
	_ticked.clear()
	_search.clear()
	title = "Add sounds to \"%s\"" % mixer._list_of(id).get("name", "")
	_looking = true
	mixer.dm.send.call({"type": "sound-files"})
	_fill()
	GameWindow.popup_kept(self, "gm.sounds", Vector2i(700, 560))
	_search.grab_focus()


func on_message(msg: Dictionary) -> void:
	if msg.get("first", false):
		found.clear()
	for f in msg.get("list", []):
		found[str(f)] = true
	_looking = not msg.get("last", false)
	_dirty = true


# The playlists or tracks changed.
func refresh() -> void:
	_dirty = visible


# As in Foundry's data folder: not encoded, no slash in front.
static func plain(path: String) -> String:
	return path.uri_decode().trim_prefix("/")


func _process(_delta: float) -> void:
	if _dirty and visible:
		_dirty = false
		_fill()


func _fill() -> void:
	var all := {}  # path -> {name, lists: names, here}
	for f in found.keys() + mixer.files:
		all[f] = {"name": str(f).get_file().get_basename(), "lists": [], "here": false}
	for e in mixer.entries.values():
		if not mixer.Sounds.playable(e["path"]):
			continue
		var p := plain(e["path"])
		if not all.has(p) or all[p]["lists"].is_empty():
			all[p] = {"name": e["name"], "lists": [], "here": false}
		if not e["c"] and not e["list"] in all[p]["lists"]:
			all[p]["lists"].append(e["list"])
		all[p]["here"] = all[p]["here"] or e["p"] == list_id
	var words := _search.text.strip_edges()
	var paths := all.keys().filter(func(p): return words == "" or (all[p]["name"] + "\n" + p + "\n" + "\n".join(all[p]["lists"])).containsn(words))
	paths.sort_custom(func(a, b): return (all[a]["name"] + a).naturalnocasecmp_to(all[b]["name"] + b) < 0)
	var bar = mixer._bar(_tree)
	var scroll: float = bar.value
	_tree.clear()
	var root := _tree.create_item()
	for p in paths:
		var o: Dictionary = all[p]
		var it := _tree.create_item(root)
		it.set_metadata(1, p)
		it.set_text(0, "■" if p == _playing else "▶")
		it.set_tooltip_text(0, "Listen: only you hear it.")
		it.set_selectable(0, false)
		it.set_cell_mode(1, TreeItem.CELL_MODE_CHECK)
		it.set_text(1, o["name"])
		it.set_tooltip_text(1, p)
		it.set_editable(1, not o["here"])
		it.set_checked(1, o["here"] or _ticked.has(p))
		it.set_text(2, "in this playlist already" if o["here"] else "in no playlist yet" if o["lists"].is_empty() else "in " + ", ".join(o["lists"]))
		it.set_tooltip_text(2, it.get_text(2))
		it.set_custom_color(2, Color(1, 1, 1, 0.55))
		if o["here"]:
			it.set_custom_color(1, Color(1, 1, 1, 0.45))
	bar.set_deferred("value", scroll)
	_show_note(paths.size())


func _show_note(n: int) -> void:
	_note.text = "Looking through Foundry's folders ..." if _looking else "Nothing found." if n == 0 else "Tick what you want, then press Add."
	get_ok_button().text = "Add" if _ticked.is_empty() else "Add %d sound%s" % [_ticked.size(), "" if _ticked.size() == 1 else "s"]
	get_ok_button().disabled = _ticked.is_empty()


func _tick(it: TreeItem, on: bool) -> void:
	if on:
		_ticked[it.get_metadata(1)] = it.get_text(1)
	else:
		_ticked.erase(it.get_metadata(1))
	_show_note(1)


# ▶ listens; a click on the name ticks it as well as one on its box.
func _on_click(e: InputEvent) -> void:
	if not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT):
		return
	var it := _tree.get_item_at_position(e.position)
	if it == null:
		return
	if _tree.get_column_at_position(e.position) == 0:
		var p: String = it.get_metadata(1)
		_listen("" if p == _playing else p)
	elif it.is_editable(1) and e.position.x > 30 + 28:
		it.set_checked(1, not it.is_checked(1))
		_tick(it, it.is_checked(1))
		_tree.accept_event()


func _listen(path: String) -> void:
	if path == "" and _playing == "":
		return
	_playing = path
	mixer.listen_file(path)
	_dirty = true


func _add() -> void:
	mixer._do("list-add", {"id": list_id, "files": _ticked.keys().map(func(p): return {"path": p, "name": _ticked[p]})})
	_ticked.clear()
	hide()
