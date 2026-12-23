extends CanvasLayer
# The in-game character sheet (C opens and closes it).
#
# The sheet shows every character the same way (the standard layout): name,
# class, HP, Omens, powers, silver, abilities, weapons, armor, scrolls, class
# abilities and equipment. Its buttons do things through the rules bot, which
# uses the Mörk Borg system's own rules in Foundry.
#
# Any sheet button can be dragged onto a hotkey slot (hotbar.gd), and `actions`
# lists them all for a click on an empty slot.
#
# For the GM the same window is the editor of any creature or character (sheet_edit.gd, `edit`).

const PLACE := ["anchor_left", "anchor_top", "anchor_right", "anchor_bottom", "grow_horizontal", "grow_vertical",
	"offset_left", "offset_top", "offset_right", "offset_bottom"]
const SheetEdit := preload("res://sheet_edit.gd")
const ABILITIES := ["strength", "agility", "presence", "toughness"]

var run_action: Callable       # set by main: does an action {kind, ...}
var panels                     # set by main: the UI panel manager (ui_panels.gd), may be null
var open_characters: Callable  # set by main: the Characters window
var actions: Array = []        # every button of the sheet as {label, action}
var open_import: Callable      # set by main: opens the sheet importer (PDF or JSON)

var edit := SheetEdit.new()    # the GM changes somebody's data here
var edit_look: Array = []      # how the window looked before the GM's editor: theme, background, whether that was its own, place
var title: Label
var buttons: Array = []        # in the title row, only for the player
var panel: PanelContainer
var body: HBoxContainer        # rebuilt from each sheet the bot sends
var status: Label
var characters: Button
var data: Dictionary = {}
var rules: Array = []          # set by main: which rules the bot has for the game system
var rest_action := {"kind": "rest", "length": "short", "food": "eat", "infected": false}
var better_dialog: ConfirmationDialog


func _ready() -> void:
	edit.sheet = self
	panel = PanelContainer.new()
	panel.custom_minimum_size = Vector2(820, 560)
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	panel.add_child(margin)
	var outer := VBoxContainer.new()
	margin.add_child(outer)
	var top := HBoxContainer.new()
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
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func():
		panel.visible = false
		edit.close())
	top.add_child(close)
	buttons = [imp, torch]
	status = Label.new()
	status.text = "Loading ..."
	outer.add_child(status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	body = HBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 24)
	scroll.add_child(body)
	panel.visible = false
	better_dialog = ConfirmationDialog.new()
	better_dialog.title = "Get better"
	better_dialog.dialog_text = "The GM decides when a character gets better. Roll it now?"
	better_dialog.confirmed.connect(func(): run_action.call({"kind": "getBetter"}))
	add_child(better_dialog)

	if panels != null:
		panels.register(panel, "player.sheet", "Character sheet", outer, false)


# ---------------- Called by main ----------------

func is_open() -> bool:
	return panel.visible


func toggle() -> void:
	panel.visible = not panel.visible


func close() -> void:
	panel.visible = false


func set_status(text: String) -> void:
	status.text = text


func stop() -> void:
	edit.close()
	panel.visible = false
	data = {}
	for c in body.get_children():
		c.queue_free()


# ---------------- The GM's editor in this window ----------------

func _set_title() -> void:
	preload("res://input_actions.gd").bind_text(title, "text", "EDIT IN FOUNDRY   ({cancel} closes)" if edit.is_open()
		else "CHARACTER SHEET   ({sheet} or {cancel} closes; drag any button to a hotkey)")


func begin_edit() -> void:
	for c in body.get_children():
		c.queue_free()
	for b in buttons + [characters]:
		b.visible = false
	_set_title()
	if edit_look.is_empty():
		edit_look = [panel.theme, panel.get_theme_stylebox("panel"), panel.has_theme_stylebox_override("panel"),
			PLACE.map(func(k): return panel.get(k))]
	if panels != null:  # it looks like the GM's other windows
		panel.theme = panels._window_theme()
		panel.add_theme_stylebox_override("panel", get_window().theme.get_stylebox("panel", "PanelContainer"))
	panel.custom_minimum_size = Vector2(700, 540)
	if not panel.visible:
		panel.visible = true
		panel.reset_size()
		if panels != null:  # beside the tool strip, so that Selection and Combat stay in sight
			panels._place(panel, Vector2(134, 44))


func end_edit() -> void:
	for c in body.get_children():
		c.queue_free()
	for b in buttons + [characters]:
		b.visible = true
	_set_title()
	if not edit_look.is_empty():
		panel.theme = edit_look[0]
		if edit_look[2]:
			panel.add_theme_stylebox_override("panel", edit_look[1])
		else:
			panel.remove_theme_stylebox_override("panel")
		panel.custom_minimum_size = Vector2(820, 560)
		for i in PLACE.size():
			panel.set(PLACE[i], edit_look[3][i])
		edit_look = []
	panel.visible = false


# ---------------- Sheet ----------------

func show_data(sheet: Dictionary) -> void:
	data = sheet
	actions.clear()
	for c in body.get_children():
		c.queue_free()
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(330, 0)
	body.add_child(left)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(right)

	var head := _label(left, str(sheet.get("name", "?")), 26)
	head.modulate = Color(0.95, 0.85, 0.2)
	if str(sheet.get("className", "")) != "":
		_label(left, str(sheet["className"]), 16)
	left.add_child(HSeparator.new())

	var hp: Dictionary = sheet.get("hp", {})
	var row := _row(left)
	_label(row, "HP  %d / %d" % [int(hp.get("value", 0)), int(hp.get("max", 0))], 18).custom_minimum_size.x = 150
	_action_button(row, "-1", {"kind": "hp", "delta": -1}, "HP -1")
	_action_button(row, "+1", {"kind": "hp", "delta": 1}, "HP +1")
	if rules.has("broken"):
		_action_button(row, "Broken", {"kind": "broken"}, "Broken")
	var om: Dictionary = sheet.get("omens", {})
	row = _row(left)
	_label(row, "Omens  %d / %d" % [int(om.get("value", 0)), int(om.get("max", 0))], 16).custom_minimum_size.x = 150
	_action_button(row, "Spend", {"kind": "omen"}, "Spend Omen")
	if rules.has("omens"):
		_action_button(row, "Roll", {"kind": "omens"}, "Roll Omens")
	var pw: Dictionary = sheet.get("powers", {})
	row = _row(left)
	_label(row, "Powers  %d / %d" % [int(pw.get("value", 0)), int(pw.get("max", 0))], 16).custom_minimum_size.x = 150
	_action_button(row, "Wield", {"kind": "power"}, "Wield power")
	row = _row(left)
	_label(row, "Silver  %d" % int(sheet.get("silver", 0)), 16).custom_minimum_size.x = 150
	if rules.has("getBetter"):
		var better := Button.new()
		better.text = "Get better..."
		better.focus_mode = Control.FOCUS_NONE
		better.pressed.connect(func(): better_dialog.popup_centered())
		row.add_child(better)
	if rules.has("rest"):
		row = _row(left)
		_choice(row, [["short", "Short rest"], ["long", "Long rest"]], str(rest_action["length"]),
			func(v: String): rest_action["length"] = v)
		_choice(row, [["eat", "Eat and drink"], ["donteat", "No food or drink"], ["starve", "Starving"]], str(rest_action["food"]),
			func(v: String): rest_action["food"] = v)
		row = _row(left)
		var ill := CheckBox.new()
		ill.text = "Infected"
		ill.focus_mode = Control.FOCUS_NONE
		ill.button_pressed = bool(rest_action["infected"])
		ill.toggled.connect(func(on: bool): rest_action["infected"] = on)
		row.add_child(ill)
		_action_button(row, "Rest", rest_action, "Rest")
	if bool(sheet.get("encumbered", false)):
		_label(left, "Encumbered (Strength and Agility tests DR +2)", 14).modulate = Color(1, 0.5, 0.4)

	left.add_child(HSeparator.new())
	_label(left, "ABILITIES", 16)
	var ab: Dictionary = sheet.get("abilities", {})
	for a in ABILITIES:
		row = _row(left)
		_label(row, "%s  %+d" % [a.capitalize(), int(ab.get(a, 0))], 16).custom_minimum_size.x = 150
		_action_button(row, "Test", {"kind": "test", "ability": a}, "Test " + a.substr(0, 3).to_upper())
	for more in sheet.get("moreAbilities", []):
		row = _row(left)
		_label(row, "%s  %+d" % [more.get("name", "?"), int(more.get("value", 0))], 16).custom_minimum_size.x = 150
		_action_button(row, "Test", {"kind": "test", "ability": str(more.get("key", ""))}, "Test " + str(more.get("name", "")))

	if str(sheet.get("classText", "")) != "":
		left.add_child(HSeparator.new())
		var ct := _label(left, str(sheet["classText"]), 13)
		ct.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ct.custom_minimum_size.x = 320

	_section(right, "WEAPONS (click an enemy to target it, then Attack; * = equipped)")
	for w in sheet.get("weapons", []):
		row = _row(right)
		_label(row, "%s%s   %s %s" % ["* " if w.get("equipped") else "", w.get("name", "?"),
			w.get("damage", ""), "(ranged)" if w.get("ranged") else ""], 15).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if bool(w.get("usesAmmo", false)):
			var ammo := [["", "No ammo"]]
			for g in sheet.get("gear", []):
				if str(g.get("kind", "")) == "ammo":
					ammo.append([str(g.get("id", "")), "%s x%d" % [g.get("name", "?"), int(g.get("qty", 1))]])
			var weapon_id := str(w.get("id", ""))
			_choice(row, ammo, str(w.get("ammoId", "")),
				func(v: String): run_action.call({"kind": "ammo", "itemId": weapon_id, "ammoId": v}))
		_action_button(row, "Attack", {"kind": "attack", "itemId": str(w.get("id", ""))}, str(w.get("name", "")))
		_action_button(row, "Put away" if w.get("equipped") else "Equip",
			{"kind": "equip", "itemId": str(w.get("id", ""))}, "Equip " + str(w.get("name", "")))
	row = _row(right)
	_label(row, "Fists", 15).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_action_button(row, "Attack", {"kind": "attack", "itemId": ""}, "Fists")

	_section(right, "ARMOR AND SHIELDS")
	for a in sheet.get("armor", []):
		row = _row(right)
		var tier := ""
		if a.get("tier") != null:
			tier = "   tier %d/%d" % [int(a.get("tier", 0)), int(a.get("maxTier", 0))]
		_label(row, "%s%s%s" % ["* " if a.get("equipped") else "", a.get("name", "?"), tier], 15).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if tier != "":
			_action_button(row, "Tier -", {"kind": "tier", "itemId": str(a.get("id", "")), "delta": -1}, "Tier - " + str(a.get("name", "")))
			_action_button(row, "Tier +", {"kind": "tier", "itemId": str(a.get("id", "")), "delta": 1}, "Tier + " + str(a.get("name", "")))
		_action_button(row, "Take off" if a.get("equipped") else "Wear",
			{"kind": "equip", "itemId": str(a.get("id", ""))}, "Wear " + str(a.get("name", "")))
	_empty_note(right, sheet.get("armor", []), "None.")

	_section(right, "SCROLLS")
	for sc in sheet.get("scrolls", []):
		row = _row(right)
		var l := _label(row, "%s   (%s)" % [sc.get("name", "?"), sc.get("scrollType", "")], 15)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.tooltip_text = str(sc.get("text", ""))
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		_action_button(row, "Read", {"kind": "power", "itemId": str(sc.get("id", ""))}, str(sc.get("name", "")))
	_empty_note(right, sheet.get("scrolls", []), "None.")

	if not (sheet.get("feats", []) as Array).is_empty():
		_section(right, "CLASS ABILITIES")
		for f in sheet.get("feats", []):
			row = _row(right)
			var l2 := _label(row, str(f.get("name", "?")), 15)
			l2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l2.tooltip_text = str(f.get("text", ""))
			l2.mouse_filter = Control.MOUSE_FILTER_PASS
			if str(f.get("rollLabel", "")) != "":
				_action_button(row, str(f["rollLabel"]), {"kind": "feat", "itemId": str(f.get("id", ""))}, str(f.get("name", "")))

	_section(right, "EQUIPMENT")
	for g in sheet.get("gear", []):
		row = _row(right)
		_label(row, "%s  x%d" % [g.get("name", "?"), int(g.get("qty", 1))], 15).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if str(g.get("kind", "")) != "container":
			_action_button(row, "Use", {"kind": "use", "itemId": str(g.get("id", ""))}, "Use " + str(g.get("name", "")))
	_empty_note(right, sheet.get("gear", []), "Nothing.")
	status.text = ""


func _section(parent: Node, text: String) -> void:
	parent.add_child(HSeparator.new())
	_label(parent, text, 14).modulate = Color(0.95, 0.85, 0.2)


func _empty_note(parent: Node, list, text: String) -> void:
	if not list is Array or (list as Array).is_empty():
		_label(parent, text, 14).modulate = Color(0.7, 0.7, 0.7)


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
		o.add_item(options[i][1])
		if options[i][0] == current:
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
	parent.add_child(b)
	return b

