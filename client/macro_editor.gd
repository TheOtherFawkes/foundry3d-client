extends CanvasLayer
# The macro editor (M opens and closes it). A macro is a short script that rolls
# dice, tests abilities, looks things up in little tables and then says only the
# outcome, for example a spell with several rolls. The rules bot checks, keeps
# (on the character in Foundry) and runs them; the language is described in
# rules-bot/macros.js and in the help below.
#
# Drag the "Drag to hotbar" button onto a hotbar slot to put a macro on a key.

const GameWindow := preload("res://game_window.gd")
const HELP := """ROLL name dice         ROLL kind d6   ROLL dmg {count}d6+2%s
PICK name value rows       PICK who kind 1-3 "skeletons" 4-6 "zombies"
SET name value             SET ctl "You dominate them."
IF condition ... ELSE ... END   IF control passed   IF kind <= 3 AND hit >= 12
SAY "text"                 SAY "You summon ({count}) ({who})."   {name} = a value
ACT wave   or ACT talk FOR 5   your character does it: attack cast use talk nod shake wave bow look jump cheer dance tremble eat sleep
MUSIC "name" [VOLUME 60] [FADE 5]   for everyone, from Foundry's playlists; or MUSIC STOP
AMBIENCE "name" ...        the same, on top of what plays; or AMBIENCE STOP ["name"]
MIX SCENE | MIX STOP       the scene's own mix | silence
IF outside AND weather rain   where you are and the weather (rain, snow, clear); {place} {weather} in texts
# starts a note"""

var send: Callable             # set by main: sends a message to the rules bot
var panels                     # set by main: the UI panel manager, may be null
var panel: PanelContainer
var list: ItemList
var name_edit: LineEdit
var script_edit: TextEdit
var status: Label
var drag_button: Button
var help: Label
var macros: Array = []         # [{id, name, script}] from the rules bot
var example := ""
var current_id := ""           # the macro being edited ("" = a new one)


func _ready() -> void:
	layer = 15
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.95)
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
	preload("res://input_actions.gd").bind_text(title, "text", "MACROS   ({macros} or {cancel} closes)")
	box.add_child(title)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 10)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(cols)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.35
	cols.add_child(left)
	list = ItemList.new()
	list.custom_minimum_size = Vector2(190, 300)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.focus_mode = Control.FOCUS_NONE
	list.item_selected.connect(func(i: int): _edit(str(list.get_item_metadata(i))))
	left.add_child(list)
	var row := HBoxContainer.new()
	left.add_child(row)
	_button(row, "New", func(): _edit(""))
	_button(row, "Example", func():
		_edit("")
		name_edit.text = "Summon allies"
		script_edit.text = example)
	_button(row, "Delete", _on_delete)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Macro name, e.g. Summon allies"
	name_edit.max_length = 40
	right.add_child(name_edit)
	script_edit = TextEdit.new()
	script_edit.custom_minimum_size = Vector2(560, 300)
	script_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	script_edit.placeholder_text = "Write the macro here, one step per line (see below), or press Example."
	right.add_child(script_edit)
	row = HBoxContainer.new()
	right.add_child(row)
	_button(row, "Check", func(): send.call({"type": "macro-check", "script": script_edit.text}))
	script_edit.set_meta("submit_button", _button(row, "Save", _on_save))
	_button(row, "Save and run", func(): _on_save(true))
	drag_button = _button(row, "Drag to hotbar", func(): _set_status("Drag this button onto a hotbar slot (save first)."))
	drag_button.set_drag_forwarding(func(_at: Vector2):
		var m = _find(current_id)
		if m == null:
			_set_status("Save the macro first, then drag it to the hotbar.")
			return null
		var p := Label.new()
		p.text = str(m["name"])
		drag_button.set_drag_preview(p)
		return {"f3d_action": {"kind": "macro", "id": current_id}, "label": str(m["name"]), "from_slot": -1}
		, Callable(), Callable())
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(120, 0)
	right.add_child(status)
	help = Label.new()
	set_abilities(null)
	help.add_theme_font_size_override("font_size", 12)
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "DejaVu Sans Mono", "Liberation Mono", "monospace"])
	help.add_theme_font_override("font", mono)
	script_edit.add_theme_font_override("font", mono)
	help.add_theme_color_override("font_color", Color(0.75, 0.75, 0.8))
	box.add_child(help)
	panel.visible = false
	GameWindow.keep(panel, "player.macros", title, [list, script_edit])


# [{id, name}] of the game system (bot "system"): the help names them.
func set_abilities(list) -> void:
	var ids: Array = list.filter(func(a): return a is Dictionary).map(func(a): return str(a.get("id", ""))) if list is Array else []
	if ids.is_empty():
		help.text = HELP % ""
		return
	var one: String = ids[mini(2, ids.size() - 1)]
	help.text = HELP % ("   ROLL hit d20+%s\nTEST name ability [DR n]   TEST control %s DR 12  (gives passed or failed; abilities: %s)" % [one, one, ", ".join(PackedStringArray(ids))])
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if ids.size() > 6 else TextServer.AUTOWRAP_OFF


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func is_open() -> bool:
	return panel.visible


func toggle() -> void:
	panel.visible = not panel.visible
	if panel.visible:
		_set_status("Loading your macros ...")
		send.call({"type": "macro-list"})
	else:
		get_viewport().gui_release_focus()


func close() -> void:
	panel.visible = false
	get_viewport().gui_release_focus()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"macro-list":
			macros = []
			for m in msg.get("macros", []):
				if m is Dictionary:
					macros.append({"id": str(m.get("id", "")), "name": str(m.get("name", "")), "script": str(m.get("script", ""))})
			example = str(msg.get("example", example))
			_fill_list()
			var saved := str(msg.get("saved", ""))
			var errs = msg.get("errors", [])
			if saved != "":
				current_id = saved
				_fill_list()
				if errs is Array and not errs.is_empty():
					_set_status("Saved, but it won't run until fixed:\n" + "\n".join(PackedStringArray(errs)))
				else:
					_set_status("Saved. Drag it to the hotbar, or press Save and run.")
					if _run_after_save:
						send.call({"type": "macro-run", "id": saved})
			elif msg.get("deleted", false):
				_set_status("Deleted.")
			elif status.text.begins_with("Loading"):
				_set_status("%d macro(s). Press Example to see how one works." % macros.size())
			_run_after_save = false
		"macro-checked":
			var errs = msg.get("errors", [])
			_set_status("Looks good." if not errs is Array or errs.is_empty() else "\n".join(PackedStringArray(errs)))


func set_status(text: String) -> void:
	_set_status(text)


func _set_status(text: String) -> void:
	status.text = text


func _fill_list() -> void:
	list.clear()
	for m in macros:
		var i := list.add_item(str(m["name"]))
		list.set_item_metadata(i, m["id"])
		if m["id"] == current_id:
			list.select(i)


func _find(id: String) -> Variant:
	for m in macros:
		if m["id"] == id:
			return m
	return null


func _edit(id: String) -> void:
	current_id = id
	var m = _find(id)
	name_edit.text = str(m["name"]) if m != null else ""
	script_edit.text = str(m["script"]) if m != null else ""
	if m == null:
		list.deselect_all()
	_set_status("" if m != null else "A new macro: give it a name and write it, or press Example.")


var _run_after_save := false


# The bot refused something (a save, say): don't run on the next list.
func on_error() -> void:
	_run_after_save = false

func _on_save(run := false) -> void:
	var n := name_edit.text.strip_edges()
	if n == "":
		_set_status("Give the macro a name first.")
		return
	if current_id == "":
		current_id = "m%d%03d" % [int(Time.get_unix_time_from_system()) % 100000000, randi() % 1000]
	_run_after_save = run
	_set_status("Saving ...")
	send.call({"type": "macro-save", "macro": {"id": current_id, "name": n, "script": script_edit.text}})


func _on_delete() -> void:
	var m = _find(current_id)
	if m == null:
		_set_status("Pick a saved macro first.")
		return
	send.call({"type": "macro-save", "delete": true, "macro": m})
	_edit("")
