extends VBoxContainer
# Chat and dice, in the player's window (roll_log.gd) and the GM's (dm.chat): everything said and
# rolled so far, dice buttons, a formula of one's own, roll tables, and the line to write in.
# The rules bot makes Foundry chat messages of it all (rules-bot/chat.js); what comes back shows in
# the log. Nothing here knows a game system.

const InputActions := preload("res://input_actions.gd")
const DICE := [4, 6, 8, 10, 12, 20, 100]
# Who sees a roll: [for bot.js, label].
const SHOW := [["all", "Everyone sees it"], ["gm", "Only you and the GM"], ["blind", "Only the GM"]]

var log_node                  # roll_log.gd
var list                      # its View
var formula: LineEdit
var show_pick: OptionButton
var table_box: VBoxContainer
var table_search: LineEdit
var table_list: ItemList
var table_roll: Button
var table_button: Button
var whom: OptionButton
var line: LineEdit
var error: Label
var on_escape := Callable()   # Esc in a text field: what closes, if anything
var _asked := 0               # ms: when we last sent something, whose error would be ours


func _init(l) -> void:
	log_node = l
	add_theme_constant_override("separation", 5)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	list = log_node.View.new(log_node)
	list.custom_minimum_size = Vector2(200, 240)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.tooltip_text = "Everything said and rolled so far, newest last."
	add_child(list)

	var row := HBoxContainer.new()
	add_child(row)
	whom = OptionButton.new()
	whom.fit_to_longest_item = false
	whom.focus_mode = Control.FOCUS_NONE
	whom.clip_text = true
	whom.custom_minimum_size.x = 124
	whom.tooltip_text = "Who reads what you write: everyone, or only the one you pick (a whisper)."
	whom.item_selected.connect(func(_i): _hint())
	row.add_child(whom)
	line = _field(row, "", _say)
	line.tooltip_text = "Enter sends it. Foundry's commands work too: /w Name text, /r 2d6+3, /gmr (you and the GM), /br (only the GM), /me does something."

	var dice := HFlowContainer.new()
	dice.add_theme_constant_override("h_separation", 3)
	add_child(dice)
	for n in DICE:
		var b := _button(dice, "d%d" % n, "Rolls one d%d. Right click adds one to the formula instead." % n, _roll.bind("1d%d" % n))
		b.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_RIGHT:
				_add_die(n)
				b.accept_event())
	row = HBoxContainer.new()
	add_child(row)
	formula = _field(row, "2d6+3", func(): _roll(formula.text))
	formula.tooltip_text = "Any dice Foundry knows, such as 2d6+3, 2d20kh or d20+@abilities.strength.value. After a # comes what it is for: d20 # Sneaking."
	_button(row, "Roll", "Rolls the formula.", func(): _roll(formula.text))
	row = HBoxContainer.new()
	add_child(row)
	show_pick = OptionButton.new()
	show_pick.focus_mode = Control.FOCUS_NONE
	show_pick.clip_text = true
	show_pick.fit_to_longest_item = false
	show_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	show_pick.tooltip_text = "Who sees the rolls you make here."
	row.add_child(show_pick)
	table_button = _button(row, "Roll tables", "Foundry's roll tables that you may see: pick one and draw from it.", _toggle_tables)
	table_button.toggle_mode = true

	table_box = VBoxContainer.new()
	table_box.visible = false
	add_child(table_box)
	table_search = _field(table_box, "Search tables", func(): _draw_table())
	table_search.tooltip_text = "Shows the tables with these words in their name or folder. Enter rolls on the picked one."
	table_search.text_changed.connect(func(_t): _fill_tables())
	table_list = ItemList.new()
	table_list.custom_minimum_size.y = 130
	table_list.focus_mode = Control.FOCUS_NONE
	table_list.tooltip_text = "Double click rolls on a table."
	table_list.item_activated.connect(func(_i): _draw_table())
	table_list.item_selected.connect(func(_i): table_roll.disabled = false)
	table_box.add_child(table_list)
	table_roll = _button(table_box, "Roll on this table", "Draws from the picked table.", _draw_table)

	error = Label.new()
	error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error.add_theme_font_size_override("font_size", 13)
	error.add_theme_color_override("font_color", log_node.BAD)
	error.visible = false
	add_child(error)
	log_node.people_changed.connect(_fill_people)
	log_node.tables_changed.connect(_fill_tables)
	log_node.failed.connect(func(text: String):
		if Time.get_ticks_msec() - _asked < 5000:
			error.text = text
			error.visible = true)
	_fill_people()
	_fill_tables()


func start_writing() -> void:
	line.grab_focus.call_deferred()


func _fill_people() -> void:
	var was: String = str(whom.get_selected_metadata()) if whom.selected >= 0 else ""
	whom.clear()
	_person("Everyone", "")
	var gms: Array = log_node.people.filter(func(p): return bool(p.get("gm", false)))
	if not log_node.is_gm.call() and not gms.is_empty():
		_person("The GM", "gm")
	for p in log_node.people:
		var gm := bool(p.get("gm", false))
		if gm and not log_node.is_gm.call() and gms.size() == 1:
			continue  # "The GM" already
		var who := str(p.get("who", ""))
		var text := str(p.get("name", "?")) + (" (%s)" % who if who != "" and who.to_lower() != str(p.get("name", "")).to_lower() else "")
		_person(text + ("" if bool(p.get("on", false)) else ", not here now"), str(p.get("id", "")))
	for i in whom.item_count:
		if whom.get_item_metadata(i) == was:
			whom.select(i)
	_hint()
	var now := show_pick.selected
	show_pick.clear()
	for s in SHOW:
		if s[0] != "gm" or not log_node.is_gm.call():
			show_pick.add_item(s[1])
			show_pick.set_item_metadata(-1, s[0])
	show_pick.select(clampi(now, 0, show_pick.item_count - 1))


func _person(text: String, id: String) -> void:
	whom.add_item(text)
	whom.set_item_metadata(-1, id)


func _hint() -> void:
	line.placeholder_text = "Say something" if str(whom.get_selected_metadata()) == "" else "Whisper something"


func _fill_tables() -> void:
	var was := str(table_list.get_item_metadata(table_list.get_selected_items()[0])) if table_list.is_anything_selected() else ""
	table_list.clear()
	var words := table_search.text.to_lower().split(" ", false)
	for t in log_node.tables:
		var from := str(t.get("from", ""))
		var text := str(t.get("name", "?")) + ("   (%s)" % from if from != "" else "")
		var low := text.to_lower()
		if Array(words).any(func(w): return not low.contains(w)):
			continue
		var i := table_list.add_item(text)
		table_list.set_item_metadata(i, str(t.get("id", "")))
		table_list.set_item_tooltip(i, text)
		if str(t.get("id", "")) == was:
			table_list.select(i)
	if not table_list.is_anything_selected() and table_list.item_count > 0 and not words.is_empty():
		table_list.select(0)
	if log_node.tables.is_empty():
		table_list.add_item("Foundry has no roll table that you may see.", null, false)
	table_roll.disabled = not table_list.is_anything_selected()


func _toggle_tables() -> void:
	table_box.visible = table_button.button_pressed
	if table_box.visible:
		_send({"type": "table-list"})
		table_search.grab_focus()


func _draw_table() -> void:
	if table_list.is_anything_selected():
		_send({"type": "table-roll", "id": table_list.get_item_metadata(table_list.get_selected_items()[0]), "show": show_pick.get_selected_metadata()})


func _say() -> void:
	if line.text.strip_edges() == "":
		return
	_send({"type": "chat-say", "text": line.text, "whom": whom.get_selected_metadata()})
	line.clear()


func _roll(text: String) -> void:
	if text.strip_edges() != "":
		_send({"type": "dice-roll", "formula": text, "show": show_pick.get_selected_metadata()})


# One more die of this kind: "2d6 + 1d8" -> "3d6 + 1d8". Before a # that says what it is for.
func _add_die(n: int) -> void:
	var dice := formula.text.get_slice("#", 0).strip_edges()
	var what := formula.text.substr(formula.text.find("#")) if formula.text.contains("#") else ""
	var re := RegEx.create_from_string("(?<![\\w.])(\\d*)d%d(?!\\w)" % n)
	var hit := re.search(dice)
	if hit != null:
		dice = dice.left(hit.get_start()) + "%dd%d" % [maxi(hit.get_string(1).to_int(), 1) + 1, n] + dice.substr(hit.get_end())
	else:
		dice += (" + " if dice != "" else "") + "1d%d" % n
	formula.text = dice + (" " + what if what != "" else "")


func _send(msg: Dictionary) -> void:
	error.visible = false
	_asked = Time.get_ticks_msec()
	log_node.send.call(msg)


# A text field that keeps the keyboard after Enter, and lets go of it at Esc.
func _field(parent: Node, hint: String, enter: Callable) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	e.focus_mode = Control.FOCUS_CLICK
	e.keep_editing_on_text_submit = true
	e.text_submitted.connect(func(_t): enter.call())
	e.gui_input.connect(func(ev: InputEvent):
		if ev.is_action_pressed("cancel"):
			e.release_focus()
			e.accept_event()
			if on_escape.is_valid():
				on_escape.call())
	parent.add_child(e)
	return e


func _button(parent: Node, text: String, tip: String, press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(press)
	parent.add_child(b)
	return b
