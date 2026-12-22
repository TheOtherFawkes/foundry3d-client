extends CanvasLayer
# The player's "Characters" window (button in the Character panel): all your own
# characters (the same as the portraits, party_bar.gd), and making a new one. A new
# character is a Foundry actor made from the game system's own template, owned by you. If the rules bot's characters.json names the
# system's own character generator (Mörk Borg: the scvm generator), you can
# roll the character with it instead of starting blank. Nothing here knows a
# game system: the bot sends the types and choices (char-options).

var send: Callable             # set by main: sends a message to the rules bot
var play: Callable             # set by main: go into this one of your characters

var panel: PanelContainer
var status: Label
var owned_list: ItemList
var name_edit: LineEdit
var type_pick: OptionButton
var gen_pick: OptionButton
var replace_check: CheckBox
var owned: Array = []          # party_bar.gd entries
var types: Array = []          # [{id, label}]
var choices: Array = []        # [{id, name, group}]; gen_pick item 0 = blank
var _busy := false


func _ready() -> void:
	layer = 16
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.97)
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
	_label(box, preload("res://input_actions.gd").fmt("CHARACTERS   ({cancel} closes)"))

	_label(box, "Your characters")
	owned_list = ItemList.new()
	owned_list.custom_minimum_size = Vector2(380, 130)
	owned_list.focus_mode = Control.FOCUS_NONE
	owned_list.item_activated.connect(func(_i): _play())
	box.add_child(owned_list)
	_button(box, "Play this character", _play)

	_label(box, "NEW CHARACTER")
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Name (empty: the generator's or your user's)"
	name_edit.max_length = 60
	box.add_child(name_edit)
	type_pick = OptionButton.new()
	type_pick.focus_mode = Control.FOCUS_NONE
	box.add_child(type_pick)
	gen_pick = OptionButton.new()
	gen_pick.focus_mode = Control.FOCUS_NONE
	box.add_child(gen_pick)
	replace_check = CheckBox.new()
	replace_check.text = "The character I play now leaves the scene"
	replace_check.tooltip_text = "On: the new character takes its place. The old one stays yours and comes back when you play it.\nOff: both are in the scene, and you switch between them."
	replace_check.button_pressed = true
	replace_check.focus_mode = Control.FOCUS_NONE
	box.add_child(replace_check)
	_button(box, "Create and play", _create)

	status = _label(box, "")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(380, 0)
	_button(box, "Close", close)
	panel.visible = false


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------- Called by main ----------------

func open() -> void:
	panel.visible = true
	status.text = "Asking Foundry..."
	send.call({"type": "char-options"})


func toggle() -> void:
	if panel.visible:
		close()
	else:
		open()


func is_open() -> bool:
	return panel.visible


func close() -> void:
	panel.visible = false
	if name_edit.has_focus():
		name_edit.release_focus()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"char-options":
			if bool(msg.get("npc", false)):
				return
			_fill(msg)
		"char-result":
			_busy = false
			status.text = str(msg.get("text", ""))
			name_edit.text = ""
			if panel.visible:
				send.call({"type": "char-options"})  # the list now marks the new one


# An error from the bot while this window waits on it.
func on_error(text: String) -> void:
	if _busy or panel.visible:
		_busy = false
		status.text = text


func _fill(msg: Dictionary) -> void:
	owned = []
	owned_list.clear()
	for a in msg.get("owned", []):
		if a is Dictionary:
			owned.append(a)
			owned_list.add_item("%s  (%s)%s" % [a.get("name", "?"), a.get("type", ""), "  - playing" if a.get("current", false) else "" if a.get("here", false) else "  - not in the scene"])
	types = []
	type_pick.clear()
	var want := str(msg.get("defaultType", ""))
	for t in msg.get("types", []):
		if t is Dictionary:
			types.append(t)
			type_pick.add_item("Type: " + str(t.get("label", t.get("id", ""))))
			if str(t.get("id", "")) == want:
				type_pick.select(types.size() - 1)
	choices = []
	gen_pick.clear()
	gen_pick.add_item("Start blank (fill in the sheet)")
	var b = msg.get("builder")
	if b is Dictionary:
		for c in b.get("choices", []):
			if c is Dictionary:
				choices.append(c)
				var g := str(c.get("group", ""))
				gen_pick.add_item("%s: %s%s" % [str(b.get("label", "Generator")), (g + " / ") if g != "" and g != "Uncategorized" else "", c.get("name", "?")])
		if not choices.is_empty():
			gen_pick.select(1)
	status.text = "Game system: %s. %d character(s) of yours." % [msg.get("systemTitle", msg.get("system", "?")), owned.size()]


func _play() -> void:
	var sel := owned_list.get_selected_items()
	if sel.is_empty() or sel[0] >= owned.size():
		status.text = "Pick one of your characters first."
		return
	if bool(owned[sel[0]].get("current", false)):
		status.text = "You already play that character."
		return
	_busy = true
	status.text = "Switching..."
	play.call(owned[sel[0]])


func _create() -> void:
	if type_pick.selected < 0 or type_pick.selected >= types.size():
		status.text = "Wait for Foundry's list of character types."
		return
	var msg := {"type": "char-new", "name": name_edit.text.strip_edges(), "actorType": str(types[type_pick.selected].get("id", "")),
		"replace": replace_check.button_pressed}
	if gen_pick.selected >= 1 and gen_pick.selected - 1 < choices.size():
		msg["choice"] = str(choices[gen_pick.selected - 1].get("id", ""))
	_busy = true
	status.text = "Making the character in Foundry..."
	send.call(msg)
