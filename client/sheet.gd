extends CanvasLayer
# The in-game character sheet (C opens and closes it).
#
# What is on it comes from the rules module of the game system, as two columns of blocks (rules-bot/
# systems/README.md, "The character sheet"); without a module it is hit points, abilities and
# items. Its buttons do things through the rules bot, by the system's own rules in Foundry.
#
# Any sheet button can be dragged onto a hotkey slot (hotbar.gd), and `actions`
# lists them all for a click on an empty slot. A right click on one changes what it does (button_menu).
#
# For the GM the same window is the editor of any creature or character (sheet_edit.gd, `edit`).

const USUAL := Vector2(820, 560)
const SheetEdit := preload("res://sheet_edit.gd")
const GameWindow := preload("res://game_window.gd")

var main                       # set by main
var run_action: Callable       # set by main: does an action {kind, ...}
var panels                     # set by main: the UI panel manager (ui_panels.gd), may be null
var open_characters: Callable  # set by main: the Characters window
var edit_button: Callable      # set by main: opens what a button does (macro_editor.gd): its key and name
var reset_button: Callable     # set by main: puts a button (its key) back to the usual
var use_kinds: Array = ["use"] # set by main: the kinds of buttons that use something on somebody
var own_edit := false          # `edit` shows the player's own character
var menu: PopupMenu            # of a right click on a button
var actions: Array = []        # every button of the sheet as {label, action}
var open_import: Callable      # set by main: opens the sheet importer (PDF or JSON)

var edit := SheetEdit.new()    # the GM changes somebody's data here
var edit_look: Array = []      # how the window looked before the GM's editor: theme, background, whether that was its own
var title: Label
var buttons: Array = []        # in the title row, only for the player
var panel: PanelContainer
var win                        # its size and place (game_window.gd)
var body: HBoxContainer        # rebuilt from each sheet the bot sends
var status: Label
var characters: Button
var data: Dictionary = {}
var forms := {}                # what is picked for a button that needs more than a click: form name -> its action
var importable := true         # sheet files can be imported for this game system
var ask_dialog: ConfirmationDialog
var ask_action := {}


func _ready() -> void:
	edit.sheet = self
	panel = PanelContainer.new()
	panel.custom_minimum_size = USUAL
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	panel.add_child(margin)
	var outer := VBoxContainer.new()
	margin.add_child(outer)
	var top := HFlowContainer.new()  # (wraps in a narrow window)
	outer.add_child(top)
	title = Label.new()
	_set_title()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	var imp := Button.new()
	imp.text = "Import sheet..."
	imp.tooltip_text = "Fill this character from a PDF sheet or a Foundry / Alchemy JSON file. You check everything before it is saved."
	imp.focus_mode = Control.FOCUS_NONE
	imp.pressed.connect(func():
		if open_import.is_valid():
			open_import.call())
	top.add_child(imp)
	characters = Button.new()
	characters.text = "Characters..."
	characters.tooltip_text = "All your characters, and making a new one"
	characters.focus_mode = Control.FOCUS_NONE
	characters.pressed.connect(func():
		panel.visible = false
		open_characters.call())
	top.add_child(characters)
	var torch := _action_button(top, "Torch", {"kind": "torch"}, "Torch")
	torch.tooltip_text = "Light or douse your torch. Everyone sees its light. Drag it onto a hotkey slot to put it on a key."
	actions.clear()  # (the sheet itself fills them)
	var change := Button.new()
	change.text = "Edit..."
	change.tooltip_text = "Everything Foundry keeps of this character: abilities, hit points, items and what they do.\nTo change what a button does, right click it."
	change.focus_mode = Control.FOCUS_NONE
	change.pressed.connect(func(): open_own_edit())
	top.add_child(change)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func():
		panel.visible = own_edit  # (from the editor of one's own character back to the sheet)
		edit.close())
	top.add_child(close)
	buttons = [imp, torch, change]
	status = Label.new()
	status.text = "Loading ..."
	outer.add_child(status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	body = HBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 24)
	scroll.add_child(body)
	panel.visible = false
	ask_dialog = ConfirmationDialog.new()
	ask_dialog.confirmed.connect(func(): run_action.call(ask_action))
	add_child(ask_dialog)
	menu = PopupMenu.new()
	menu.id_pressed.connect(_on_menu)
	add_child(menu)

	win = GameWindow.keep(panel, "player.sheet", title)


# ---------------- Called by main ----------------

func is_open() -> bool:
	return panel.visible


func toggle() -> void:
	var on := not panel.visible
	if own_edit:
		edit.close()
	panel.visible = on


func close() -> void:
	if own_edit:
		edit.close()
	panel.visible = false


# The player changes their own character's data in Foundry. item: the id of the item to open there.
func open_own_edit(item := "") -> void:
	own_edit = true
	edit.open([{"me": true}], item)


func set_importable(on: bool) -> void:
	importable = on
	buttons[0].visible = on and not edit.is_open()


func set_status(text: String) -> void:
	status.text = text


func stop() -> void:
	edit.close()
	menu.hide()
	panel.visible = false
	data = {}
	for c in body.get_children():
		c.queue_free()


# ---------------- The GM's editor in this window ----------------

func _set_title() -> void:
	preload("res://input_actions.gd").bind_text(title, "text", "EDIT IN FOUNDRY   ({cancel} %s)" % ("goes back to the sheet" if own_edit else "closes") if edit.is_open()
		else "CHARACTER SHEET   ({sheet} or {cancel} closes; drag any button to a hotkey)")


func begin_edit() -> void:
	for c in body.get_children():
		c.queue_free()
	for b in buttons + [characters]:
		b.visible = false
	_set_title()
	if edit_look.is_empty():
		edit_look = [panel.theme, panel.get_theme_stylebox("panel"), panel.has_theme_stylebox_override("panel")]
	if panels != null and not own_edit:  # it looks like the GM's other windows
		panel.theme = panels._window_theme()
		panel.add_theme_stylebox_override("panel", get_window().theme.get_stylebox("panel", "PanelContainer"))
	if own_edit:
		panel.visible = true
		return
	win.use("gm.stats", Vector2(700, 540), func(): return Vector2(134, 44) if panels == null else Vector2(panels.margins["left"], panels.margins["top"]) + Vector2(6, 6))  # beside the tool strip, so that Selection and Combat stay in sight
	panel.visible = true


func end_edit() -> void:
	for c in body.get_children():
		c.queue_free()
	for b in buttons + [characters]:
		b.visible = true
	buttons[0].visible = importable
	_set_title()
	if not edit_look.is_empty():
		panel.theme = edit_look[0]
		if edit_look[2]:
			panel.add_theme_stylebox_override("panel", edit_look[1])
		else:
			panel.remove_theme_stylebox_override("panel")
		edit_look = []
	if own_edit:
		own_edit = false
		show_data(data)
		return
	panel.visible = false
	win.use("player.sheet", USUAL)


# ---------------- Sheet ----------------

func show_data(sheet: Dictionary) -> void:
	data = sheet
	if edit.is_open():
		return  # (shown when the editor is closed)
	actions.clear()
	for c in body.get_children():
		c.queue_free()
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(330, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.45  # (in a window of the usual size: 330)
	body.add_child(left)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(right)

	# (the forms' actions first: a choice can stand before its button)
	for block in _blocks(sheet, "left") + _blocks(sheet, "right"):
		for part in _blocks(block, "row"):
			if part.has("button") and part.has("form") and not forms.has(part["form"]) and part.get("action") is Dictionary:
				forms[part["form"]] = part["action"]
	for block in _blocks(sheet, "left"):
		_add_block(left, block)
	for block in _blocks(sheet, "right"):
		_add_block(right, block)
	if main != null:
		var pets := preload("res://pets.gd").new()
		pets.main = main
		right.add_child(pets)
	status.text = ""


func _section(parent: Node, text: String) -> void:
	parent.add_child(HSeparator.new())
	_label(parent, text, 14).modulate = Color(0.95, 0.85, 0.2)


static func _blocks(from: Dictionary, key: String) -> Array:
	var v = from.get(key)
	return v.filter(func(e): return e is Dictionary) if v is Array else []


const TONES := {"head": Color(0.95, 0.85, 0.2), "warn": Color(1, 0.5, 0.4), "soft": Color(0.7, 0.7, 0.7)}


# One block: a line, a section's title, a text, or a row of texts, buttons and choices.
func _add_block(parent: Node, block: Dictionary) -> void:
	if block.has("line"):
		parent.add_child(HSeparator.new())
	elif block.has("section"):
		_section(parent, str(block["section"]))
	elif block.has("text"):
		_text(parent, block)
	elif block.has("row"):
		var row := _row(parent)
		for part in _blocks(block, "row"):
			_add_part(row, part)


func _text(parent: Node, t: Dictionary) -> void:
	var l := _label(parent, str(t["text"]), int(t.get("size", 15)))
	if TONES.has(str(t.get("tone", ""))):
		l.modulate = TONES[t["tone"]]
	l.custom_minimum_size.x = float(t.get("width", 0.0))
	if bool(t.get("wrap", false)):
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 320
	if bool(t.get("grow", false)):
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if str(t.get("tip", "")) != "":
		l.tooltip_text = str(t["tip"])
		l.mouse_filter = Control.MOUSE_FILTER_PASS


func _add_part(row: Node, p: Dictionary) -> void:
	var form = forms.get(p.get("form"))
	var field := str(p.get("field", ""))
	var action: Dictionary = p["action"] if p.get("action") is Dictionary else {}
	if p.has("button"):
		if p.get("ask") is Dictionary:
			var b := Button.new()
			b.text = str(p["button"])
			b.focus_mode = Control.FOCUS_NONE
			b.pressed.connect(func():
				ask_action = action
				ask_dialog.title = str(p["ask"].get("title", ""))
				ask_dialog.dialog_text = str(p["ask"].get("text", ""))
				ask_dialog.popup_centered())
			_can_change(b, action, str(p.get("key", p["button"])))
			row.add_child(b)
		else:
			_action_button(row, str(p["button"]), form if form is Dictionary else action, str(p.get("key", p["button"])))
	elif p.has("choice"):
		var options: Array = p["choice"].filter(func(o): return o is Array and o.size() > 1) if p["choice"] is Array else []
		if form is Dictionary:
			_choice(row, options, str(form.get(field, "")), func(v): form[field] = v)
		else:
			_choice(row, options, str(p.get("value", "")), func(v): run_action.call(action.merged({field: v}, true)))
	elif p.has("tick"):
		var c := CheckBox.new()
		c.text = str(p["tick"])
		c.focus_mode = Control.FOCUS_NONE
		c.button_pressed = form is Dictionary and bool(form.get(field, false))
		c.toggled.connect(func(on: bool):
			if form is Dictionary:
				form[field] = on)
		row.add_child(c)
	elif p.has("text"):
		_text(row, p)


func _row(parent: Node) -> HBoxContainer:
	var r := HBoxContainer.new()
	parent.add_child(r)
	return r


func _label(parent: Node, text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l


# A drop-down of [value, text] pairs; picked is called with the chosen value.
func _choice(parent: Node, options: Array, current: String, picked: Callable) -> void:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	for i in options.size():
		o.add_item(str(options[i][1]))
		if str(options[i][0]) == current:
			o.select(i)
	o.item_selected.connect(func(i: int): picked.call(options[i][0]))
	parent.add_child(o)


# A sheet button: click to do it, or drag it onto the hotbar.
func _action_button(parent: Node, text: String, action: Dictionary, hotbar_label: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = "Drag onto a hotkey slot to put it on a key"
	actions.append({"label": hotbar_label, "action": action})
	b.pressed.connect(func(): run_action.call(action))
	b.set_drag_forwarding(func(_at: Vector2):
		var p := Label.new()
		p.text = hotbar_label
		b.set_drag_preview(p)
		return {"f3d_action": action.duplicate(), "label": hotbar_label, "from_slot": -1}
		, Callable(), Callable())
	_can_change(b, action, hotbar_label)
	parent.add_child(b)
	return b


# ---------------- What a button does ----------------

# Which button an action is of: rules-bot/buttons.js keyOf makes the same.
static func key_of(action: Dictionary, kinds: Array) -> String:
	var kind := "use" if str(action.get("kind", "")) in kinds else str(action.get("kind", ""))
	var which = action.get("itemId")
	if which == null or str(which) == "":
		which = action.get("ability", "")
	var delta := int(float(action.get("delta", 0)))
	return "%s:%s%s" % [kind, which, ":%d" % delta if delta != 0 else ""]


# Has it a script of its own?
func is_changed(action: Dictionary) -> bool:
	var all = data.get("buttons")
	var e = all.get(key_of(action, use_kinds)) if all is Dictionary else null
	return e is Dictionary and int(e.get("c", 0)) == 1


# A right click changes what the button does. One that was changed is yellow, and has its new name.
func _can_change(b: Button, action: Dictionary, label: String) -> void:
	if str(action.get("kind", "")) == "torch":
		return
	var all = data.get("buttons")
	var e = all.get(key_of(action, use_kinds)) if all is Dictionary else null
	b.tooltip_text = (b.tooltip_text + "\nRight click: change what it does").strip_edges()
	if e is Dictionary:
		if str(e.get("n", "")) != "":
			b.text = str(e["n"])
		if int(e.get("c", 0)) == 1:
			b.add_theme_color_override("font_color", TONES["head"])
			b.tooltip_text += " (it was changed)"
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			button_menu(action, label, e is Dictionary))


func button_menu(action: Dictionary, label: String, changed: bool) -> void:
	menu.set_meta("for", {"key": key_of(action, use_kinds), "label": label, "item": str(action["itemId"]) if action.get("itemId") != null else ""})
	menu.clear()
	menu.add_item("Change what it does...", 0)
	if changed:
		menu.add_item("Back to the usual", 1)
	if str(menu.get_meta("for")["item"]) != "":
		menu.add_item("Edit the item...", 2)
	menu.reset_size()
	menu.popup(Rect2i(Vector2i(panel.get_viewport().get_mouse_position()), Vector2i.ZERO))


func _on_menu(id: int) -> void:
	var of: Dictionary = menu.get_meta("for")
	match id:
		0:
			edit_button.call(of["key"], of["label"])
		1:
			reset_button.call(of["key"])
		2:
			open_own_edit(of["item"])

