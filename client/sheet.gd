extends CanvasLayer
# The Character window (C opens and closes it): the figure on the left, tabs on the right.
#
# What is on the tabs comes from the rules module of the game system (rules-bot/systems/README.md, "The
# character sheet"); without a module it is hit points, abilities and items. Its buttons do things
# through the rules bot, by the system's own rules in Foundry. Every character also has the tabs Story
# (story_page.gd) and Look; Look is the character editor (look_editor.gd), which takes this window's
# place on the screen and has the same tabs at its top.
#
# Any sheet button can be dragged onto a hotkey slot (hotbar.gd), and `actions`
# lists them all for a click on an empty slot. A right click on one changes what it does (button_menu).
#
# For the GM the same window is the editor of any creature or character (sheet_edit.gd, `edit`).

const WINDOW := "player.character"
const USUAL := Vector2(1200, 670)
const SheetEdit := preload("res://sheet_edit.gd")
const GameWindow := preload("res://game_window.gd")
const Tabs := preload("res://character_tabs.gd")
const Figure := preload("res://figure_view.gd")
const Items := preload("res://item_list.gd")
const Story := preload("res://story_page.gd")

var main                       # set by main
var run_action: Callable       # set by main: does an action {kind, ...}
var send: Callable             # set by main: sends a message to the rules bot
var open_look: Callable        # set by main: the Look tab
var panels                     # set by main: the UI panel manager (ui_panels.gd), may be null
var open_characters: Callable  # set by main: the Characters window
var edit_button: Callable      # set by main: opens what a button does (macro_editor.gd): its key and name
var reset_button: Callable     # set by main: puts a button (its key) back to the usual
var can_throw := false         # the game system has rules for throwing (set by main)
var no_throw: Array = []   # names (lower case) of items that can't be thrown (message no-throw)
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
var tabs := Tabs.new()         # the title row
var tab := "character"         # the one that is open
var side: VBoxContainer        # the figure and what is under it
var summary: VBoxContainer
var figure := Figure.new()
var figure_frame := PanelContainer.new()
var scroll: ScrollContainer    # around the body
var body: HBoxContainer        # the columns of the open tab, rebuilt from each sheet the bot sends
var pages: HBoxContainer       # the body, the lists of things and the story
var lists := {}                # tab id -> its item_list.gd
var story := Story.new()
var whose := ""                # the character all this is about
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
	outer.add_child(tabs)
	title = tabs.title
	tabs.skin = func(): return main.hud.skin
	tabs.picked.connect(show_tab)
	tabs.closed.connect(func():
		panel.visible = own_edit  # (from the editor of one's own character back to the sheet)
		edit.close())
	tabs.set_tabs(tab_names())
	_set_title()
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 20)
	outer.add_child(row)

	side = VBoxContainer.new()
	side.custom_minimum_size.x = 320
	row.add_child(side)
	figure_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	figure_frame.custom_minimum_size.y = 200
	side.add_child(figure_frame)
	figure.main = main
	figure_frame.add_child(figure)
	summary = VBoxContainer.new()
	summary.add_theme_constant_override("separation", 0)
	side.add_child(summary)
	var more := HFlowContainer.new()
	side.add_child(more)
	var imp := _side_button(more, "Import sheet...", "Fill this character from a PDF sheet or a Foundry / Alchemy JSON file. You check everything before it is saved.", func():
		if open_import.is_valid():
			open_import.call())
	characters = _side_button(more, "Characters...", "All your characters, and making a new one", func():
		panel.visible = false
		open_characters.call())
	var torch := _action_button(more, "Torch", {"kind": "torch"}, "Torch")
	torch.tooltip_text = "Take your torch in your hand or put it away. Held, it is lit, and everyone sees its light.\nWhich one it is and which hand: on the tab Items. Drag it onto a hotkey slot to put it on a key."
	var change := _side_button(more, "Edit...", "Everything Foundry keeps of this character: abilities, hit points, items and what they do.\nTo change what a button does, right click it.", func(): open_own_edit())
	buttons = [imp, torch, change]

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(right)
	pages = HBoxContainer.new()
	pages.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pages.add_theme_constant_override("separation", 20)
	right.add_child(pages)
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pages.add_child(scroll)
	body = HBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 24)
	scroll.add_child(body)
	story.send = func(m: Dictionary): send.call(m)
	story.status = set_status
	story.visible = false
	pages.add_child(story)
	status = Label.new()
	status.text = "Loading ..."
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(status)
	panel.visible = false
	ask_dialog = ConfirmationDialog.new()
	ask_dialog.confirmed.connect(func(): run_action.call(ask_action))
	add_child(ask_dialog)
	menu = PopupMenu.new()
	menu.id_pressed.connect(_on_menu)
	add_child(menu)

	win = GameWindow.keep(panel, WINDOW, title)
	panel.visibility_changed.connect(func():
		if is_open():
			_show_page())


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


# id: of a tab. One the character has no more: the first one.
func show_tab(id: String) -> void:
	if id == Tabs.LOOK:
		open_look.call()
		return
	tab = id
	_show_page()


# The tabs this character has, [[id, name], ...]: the module's, then the game's own.
func tab_names() -> Array:
	return _tabs_of(data).map(func(t): return [str(t["id"]), str(t.get("name", t["id"]))]) + [[Tabs.STORY, "Story"], [Tabs.LOOK, "Look"]]


# The skin of the game system came or went.
func dress(skin) -> void:
	figure_frame.add_theme_stylebox_override("panel", skin.box("slot"))
	tabs.show_current(tabs.current)
	for l in story.find_children("*", "Label", true, false):
		if l.has_meta("tone"):
			l.add_theme_color_override("font_color", tone(l.get_meta("tone")))
	for f in story.fields.values():
		for state in ["normal", "focus", "read_only"]:
			f["edit"].add_theme_stylebox_override(state, skin.box("slot"))
	if not data.is_empty():
		show_data(data)


# Whose window it is from now on. What was typed for the one before is still saved for that one.
func set_character(key: String) -> void:
	if key == whose:
		return
	whose = key
	data = {}
	forms = {}
	story.leave()
	figure.forget()
	for l in lists.values():
		l.forget()
	tabs.set_tabs(tab_names())


# What the rules bot answers: item-text, story, story-saved.
func on_message(msg: Dictionary) -> void:
	if msg["type"] == "item-text":
		for l in lists.values():
			l.on_text(msg)
	else:
		story.on_message(msg)


func set_importable(on: bool) -> void:
	importable = on
	buttons[0].visible = on and not edit.is_open()


func set_status(text: String) -> void:
	status.text = text


func stop() -> void:
	edit.close()
	menu.hide()
	panel.visible = false
	set_character("")
	_clear()


# ---------------- The GM's editor in this window ----------------

func _set_title() -> void:
	preload("res://input_actions.gd").bind_text(title, "text", "EDIT IN FOUNDRY   ({cancel} %s)" % ("goes back to the sheet" if own_edit else "closes") if edit.is_open()
		else Tabs.TITLE)
	for b in tabs.buttons.values():
		b.visible = not edit.is_open()


func begin_edit() -> void:
	_clear()
	story.flush()
	side.visible = false
	story.visible = false
	for l in lists.values():
		l.visible = false
	scroll.visible = true
	scroll.size_flags_stretch_ratio = 1.0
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
	_clear()
	side.visible = true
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
	win.use(WINDOW, USUAL)


# ---------------- Sheet ----------------

func show_data(sheet: Dictionary) -> void:
	data = sheet
	if edit.is_open():
		return  # (shown when the editor is closed)
	tabs.set_tabs(tab_names())
	_collect()
	_empty(summary)
	for t in _blocks(sheet, "summary"):
		_text(summary, t)
	for l in summary.get_children():
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_show_page()
	status.text = ""


# A sheet in the simple form, two columns and no tabs, is one tab.
static func _tabs_of(sheet: Dictionary) -> Array:
	var out := _blocks(sheet, "tabs").filter(func(t): return str(t.get("id", "")) != "")
	return out if not out.is_empty() else [{"id": "character", "name": "Character", "left": sheet.get("left"), "right": sheet.get("right")}]


# Every button of every tab, for the hotkey slots; and what the forms do.
func _collect() -> void:
	actions.clear()
	var parts := []
	for t in _tabs_of(data):
		for row in _blocks(t, "left") + _blocks(t, "right"):
			parts.append_array(_blocks(row, "row"))
		for i in _blocks(t, "items"):
			parts.append_array(_blocks(i, "row") + _blocks(i, "more"))
	# (the forms' actions first: a choice can stand before its button)
	for p in parts:
		if p.has("button") and p.has("form") and not forms.has(p["form"]) and p.get("action") is Dictionary:
			forms[p["form"]] = p["action"]
	var had := {}
	for p in parts:
		if not p.has("button") or p.get("ask") is Dictionary:
			continue
		var a: Dictionary = forms[p["form"]] if forms.has(p.get("form")) else p["action"] if p.get("action") is Dictionary else {}
		var label := str(p.get("key", p["button"]))
		if not had.has([label, a]):  # (a scroll stands on two tabs)
			had[[label, a]] = true
			actions.append({"label": label, "action": a})


# The open tab.
func _show_page() -> void:
	if edit.is_open():
		return
	var all := _tabs_of(data)
	var now: Dictionary = {}
	for t in all:
		if str(t["id"]) == tab:
			now = t
	if now.is_empty() and tab != Tabs.STORY:
		now = all[0]
	var id := Tabs.STORY if now.is_empty() else str(now["id"])
	tabs.show_current(id)
	story.visible = now.is_empty()
	if story.visible and is_open():
		story.ask()
	_clear()
	for k in lists:
		lists[k].visible = k == id and now.has("items")
	if now.has("items"):
		if not lists.has(id):
			var l := Items.new()
			l.sheet = self
			lists[id] = l
			pages.add_child(l)
		lists[id].show_items(_blocks(now, "items"), bool(now.get("search", false)), _blocks(now, "top"))
	var columns := not _blocks(now, "left").is_empty() or not _blocks(now, "right").is_empty()
	scroll.visible = columns
	if not columns:
		return
	scroll.size_flags_stretch_ratio = 0.75 if now.has("items") else 1.0
	var pets = null
	if main != null and str(now["id"]) == str(all[0]["id"]):
		pets = preload("res://pets.gd").new()
		pets.main = main
	for key in ["left", "right"]:
		var blocks := _blocks(now, key)
		if blocks.is_empty():
			continue
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body.add_child(column)
		for block in blocks:
			_add_block(column, block)
	if pets != null:
		body.get_child(-1).add_child(pets)


func _clear() -> void:
	_empty(body)


static func _empty(box: Node) -> void:
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()


func _side_button(parent: Node, text: String, tip: String, does: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(does)
	parent.add_child(b)
	return b


func _section(parent: Node, text: String) -> void:
	parent.add_child(HSeparator.new())
	_label(parent, text, 14).add_theme_color_override("font_color", tone("head"))


static func _blocks(from: Dictionary, key: String) -> Array:
	var v = from.get(key)
	return v.filter(func(e): return e is Dictionary) if v is Array else []


const TONES := {"head": "accent", "warn": "bad", "soft": "dim"}


# In the colours of the game system's skin.
func tone(what: String) -> Color:
	return main.hud.skin.color(TONES[what])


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
		l.add_theme_color_override("font_color", tone(t["tone"]))
	l.custom_minimum_size.x = float(t.get("width", 0.0))
	if bool(t.get("wrap", false)):
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 200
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
	elif p.has("number"):
		_number(row, p, action, field)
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


# A number to type. It counts when the field is left or with Enter; Esc puts back what it was.
func _number(parent: Node, p: Dictionary, action: Dictionary, field: String) -> void:
	var box := HBoxContainer.new()
	parent.add_child(box)
	_label(box, str(p.get("label", "")), 15)
	var e := LineEdit.new()
	e.text = str(p["number"])
	e.custom_minimum_size.x = 64
	e.select_all_on_focus = true
	e.set_meta("was", e.text)
	e.set_meta("action", action)
	e.text_submitted.connect(func(_t): e.release_focus())
	e.gui_input.connect(func(ev: InputEvent):
		if ev.is_action_pressed("ui_cancel"):
			e.text = str(e.get_meta("was")))
	e.focus_exited.connect(func():
		if e.text.strip_edges() != str(e.get_meta("was")):
			e.set_meta("was", e.text)
			run_action.call(action.merged({field: e.text}, true)))
	box.add_child(e)
	for c in box.get_children():
		c.tooltip_text = str(p.get("tip", ""))
	box.get_child(0).mouse_filter = Control.MOUSE_FILTER_PASS


# A sheet button: click to do it, or drag it onto the hotbar.
func _action_button(parent: Node, text: String, action: Dictionary, hotbar_label: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = "Drag onto a hotkey slot to put it on a key"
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
	if str(action.get("kind", "")) in ["torch", "place", "throw"]:
		return
	var all = data.get("buttons")
	var e = all.get(key_of(action, use_kinds)) if all is Dictionary else null
	b.tooltip_text = (b.tooltip_text + "\nRight click: change what it does").strip_edges()
	if e is Dictionary:
		if str(e.get("n", "")) != "":
			b.text = str(e["n"])
		if int(e.get("c", 0)) == 1:
			b.add_theme_color_override("font_color", tone("head"))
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

