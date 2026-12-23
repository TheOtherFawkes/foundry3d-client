extends CanvasLayer
# The player's "Characters" window (button in the Character panel): all your own
# characters (the same as the portraits, party_bar.gd), and making a new one. A new
# character is a Foundry actor made from the game system's own template, owned by you. If the rules bot's characters.json names the
# system's own character generator (Mörk Borg: the scvm generator), it rolls the
# character: Random (drawn from the ticked choices, all of them at first), one
# choice, or a blank sheet instead. A roll shows on the right (char-roll,
# char-rolled) and is only yours once you play it (char-keep); the next roll
# replaces it. Nothing here knows a game system: the bot sends the types and
# choices (char-options).
#
# first: the creation screen of a player who has no character yet. It takes the place of
# the world, can't be closed (only left), and characters the GM gives them meanwhile
# appear in it (char-owned).

var send: Callable             # set by main: sends a message to the rules bot
var play: Callable             # set by main: go into this one of your characters

var leave: Callable            # set by main: leaves the game (the creation screen's button)

var first := false
var panel: PanelContainer
var title: Label
var owned_box: VBoxContainer
var new_label: Label
var close_button: Button
var status: Label
var owned_list: ItemList
var name_edit: LineEdit
var type_pick: OptionButton
var gen_pick: OptionButton
var replace_check: CheckBox
var owned: Array = []          # party_bar.gd entries
var types: Array = []          # [{id, label}]
var choices: Array = []        # [{id, name, group}]
var picks: Array = []          # what each gen_pick item is: RANDOM, BLANK or a choice's id
var off := {}                  # choices Random leaves out: id -> true
var ticks: GridContainer
var tick_scroll: ScrollContainer
var draw_box: VBoxContainer
var draw_label: Label
var make_button: Button
var roll := {}                 # the last char-rolled, until it is played
var roll_box: VBoxContainer
var roll_name: Label
var roll_text: Label
var roll_scroll: ScrollContainer
var roll_play: Button
var roll_again: Button
var _busy := false

const RANDOM := "random"
const BLANK := "blank"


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
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	margin.add_child(columns)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	columns.add_child(box)
	title = _label(box, "")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.custom_minimum_size = Vector2(380, 0)

	owned_box = VBoxContainer.new()
	owned_box.add_theme_constant_override("separation", 6)
	box.add_child(owned_box)
	_label(owned_box, "Your characters")
	owned_list = ItemList.new()
	owned_list.custom_minimum_size = Vector2(380, 90)
	owned_list.focus_mode = Control.FOCUS_NONE
	owned_list.item_activated.connect(func(_i): _play())
	owned_box.add_child(owned_list)
	_button(owned_box, "Play this character", _play)

	new_label = _label(box, "NEW CHARACTER")
	name_edit = LineEdit.new()
	name_edit.placeholder_text = "Name (empty: the rolled one, or your user's)"
	name_edit.max_length = 60
	box.add_child(name_edit)
	type_pick = OptionButton.new()
	type_pick.focus_mode = Control.FOCUS_NONE
	type_pick.visible = false  # only when the system has several types of player character
	box.add_child(type_pick)
	gen_pick = OptionButton.new()
	gen_pick.focus_mode = Control.FOCUS_NONE
	gen_pick.item_selected.connect(func(_i): _refresh())
	box.add_child(gen_pick)
	draw_box = VBoxContainer.new()
	box.add_child(draw_box)
	var row := HBoxContainer.new()
	draw_box.add_child(row)
	draw_label = _label(row, "")
	draw_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(row, "All", _tick_all.bind(true)).tooltip_text = "Random can give you any of them."
	_button(row, "None", _tick_all.bind(false)).tooltip_text = "Clears the list, to tick only the ones you want."
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(380, 116)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	draw_box.add_child(scroll)
	tick_scroll = scroll
	get_viewport().size_changed.connect(func(): _fit.call_deferred())
	ticks = GridContainer.new()
	ticks.columns = 2
	ticks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(ticks)
	replace_check = CheckBox.new()
	replace_check.text = "The character I play now leaves the scene"
	replace_check.tooltip_text = "On: the new character takes its place. The old one stays yours and comes back when you play it.\nOff: both are in the scene, and you switch between them."
	replace_check.button_pressed = true
	replace_check.focus_mode = Control.FOCUS_NONE
	box.add_child(replace_check)
	make_button = _button(box, "", _create)

	status = _label(box, "")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(380, 0)
	close_button = _button(box, "", _on_close)

	roll_box = VBoxContainer.new()
	roll_box.add_theme_constant_override("separation", 6)
	columns.add_child(roll_box)
	roll_name = _label(roll_box, "")
	roll_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	roll_name.add_theme_font_size_override("font_size", 24)
	roll_scroll = ScrollContainer.new()
	roll_scroll.custom_minimum_size = Vector2(400, 0)
	roll_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	roll_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	roll_box.add_child(roll_scroll)
	roll_text = _label(roll_scroll, "")
	roll_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	roll_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	roll_play = _button(roll_box, "", _keep)
	roll_play.clip_text = true
	roll_again = _button(roll_box, "Roll again", _create)
	roll_again.tooltip_text = "Throws this one away and rolls another, with what is picked on the left."
	_show_roll({})
	_refresh()
	_show_kind()
	panel.visible = false


# The words and parts of the creation screen, or of the window in the game.
func _show_kind() -> void:
	title.text = "MAKE YOUR CHARACTER\n" + ("You have no character here yet. You enter the world with the one you make." if owned.is_empty() \
			else "Pick one of your characters, or make a new one, to enter the world.") if first \
		else preload("res://input_actions.gd").fmt("CHARACTERS   ({cancel} closes)")
	owned_box.visible = not first or not owned.is_empty()
	new_label.visible = owned_box.visible
	replace_check.visible = not first
	close_button.text = "Leave game" if first else "Close"
	close_button.tooltip_text = "Back to the start screen. You come back here the next time you join." if first else ""
	_fit.call_deferred()


# In a low window the two lists get shorter, so everything stays on the screen.
func _fit() -> void:
	tick_scroll.custom_minimum_size.y = 116
	owned_list.custom_minimum_size.y = 90
	for list in [tick_scroll, owned_list]:
		if list.is_visible_in_tree():
			var over := panel.get_combined_minimum_size().y + 8.0 - panel.get_viewport_rect().size.y
			if over > 0.0:
				list.custom_minimum_size.y = maxf(32.0, list.custom_minimum_size.y - over)
	panel.reset_size()


func _on_close() -> void:
	if first:
		leave.call()
	else:
		close()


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

func start_first() -> void:
	if not first:
		first = true
		owned = []
		owned_list.clear()
		name_edit.text = ""
		_show_roll({})
	_show_kind()
	open()


# In the world now, or gone from the game.
func end_first() -> void:
	if first:
		first = false
		_show_roll({})
		_show_kind()
	close()


# Asked the bot for something and waiting for the answer.
func is_busy() -> bool:
	return _busy


func open() -> void:
	panel.visible = true
	_busy = false
	status.text = "Asking Foundry..."
	send.call({"type": "char-options"})


func toggle() -> void:
	if first:
		return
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
		"char-owned":
			if first:
				_fill_owned(msg)
				if str(msg.get("ready", "")) != "" and not owned_list.get_selected_items().is_empty():
					status.text = "The GM gave you %s: press \"Play this character\", or go on making your own." % owned[owned_list.get_selected_items()[0]].get("name", "?")
		"char-rolled":
			_busy = false
			_show_roll(msg)
			status.text = "Play this one, or roll again."
		"char-result":
			_busy = false
			_show_roll({})
			status.text = str(msg.get("text", ""))
			name_edit.text = ""
			if panel.visible:
				send.call({"type": "char-options"})  # the list now marks the new one


# An error from the bot while this window waits on it.
func on_error(text: String) -> void:
	if _busy or panel.visible:
		_busy = false
		status.text = text


# ready: the character the GM assigned to us meanwhile. It is picked in the list.
func _fill_owned(msg: Dictionary) -> int:
	var sel := owned_list.get_selected_items()
	var want := str(owned[sel[0]].get("actorId", "")) if not sel.is_empty() and sel[0] < owned.size() else ""
	if str(msg.get("ready", "")) != "":
		want = str(msg["ready"])
	owned = []
	owned_list.clear()
	var mine: Array = msg.get("owned", []).filter(func(a): return a is Dictionary)
	for dead in [false, true]:
		var some := mine.filter(func(a): return bool(a.get("dead", false)) == dead)
		if dead and not some.is_empty():
			owned.append({})  # a heading
			owned_list.set_item_selectable(owned_list.add_item("Dead"), false)
			owned_list.set_item_disabled(owned_list.item_count - 1, true)
		for a in some:
			owned.append(a)
			owned_list.add_item("%s  (%s)%s" % [a.get("name", "?"), a.get("type", ""), "  - playing" if a.get("current", false) else "  - another player is in it" if first and str(a.get("by", "")) != "" \
				else "" if first or a.get("here", false) else "  - not in the scene"])
			if want != "" and str(a.get("actorId", "")) == want:
				owned_list.select(owned_list.item_count - 1)
	_show_kind()
	return mine.size()


func _fill(msg: Dictionary) -> void:
	var count := _fill_owned(msg)
	types = []
	type_pick.clear()
	var want := str(msg.get("defaultType", ""))
	for t in msg.get("types", []):
		if t is Dictionary:
			types.append(t)
			type_pick.add_item("Type: " + str(t.get("label", t.get("id", ""))))
			if str(t.get("id", "")) == want:
				type_pick.select(types.size() - 1)
	var picked: String = picks[gen_pick.selected] if gen_pick.selected >= 0 and gen_pick.selected < picks.size() else RANDOM
	type_pick.visible = types.size() > 1
	choices = []
	picks = []
	gen_pick.clear()
	for c in ticks.get_children():
		ticks.remove_child(c)
		c.queue_free()
	var b = msg.get("builder")
	if b is Dictionary:
		for c in b.get("choices", []):
			if c is Dictionary:
				choices.append(c)
		if not choices.is_empty():
			gen_pick.tooltip_text = str(b.get("label", ""))
			_pick_item(RANDOM, "Random")
		for c in choices:
			var g := str(c.get("group", ""))
			_pick_item(str(c.get("id", "")), "%s%s" % [(g + " / ") if g != "" and g != "Uncategorized" else "", c.get("name", "?")])
			var tick := CheckBox.new()
			tick.text = str(c.get("name", "?"))
			tick.tooltip_text = g
			tick.focus_mode = Control.FOCUS_NONE
			tick.clip_text = true
			tick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tick.button_pressed = not off.has(str(c.get("id", "")))
			tick.toggled.connect(_tick.bind(str(c.get("id", ""))))
			ticks.add_child(tick)
	_pick_item(BLANK, "Start blank (fill in the sheet)")
	gen_pick.select(maxi(0, picks.find(picked)))
	if str(roll.get("id", "")) != str(msg.get("rolled", "")):
		_show_roll({})  # it is gone in Foundry (we left the game since)
	_refresh()
	status.text = "" if first else "Game system: %s. %d character(s) of yours." % [msg.get("systemTitle", msg.get("system", "?")), count]


func _pick_item(id: String, text: String) -> void:
	picks.append(id)
	gen_pick.add_item(text)


func _picked() -> String:
	return picks[gen_pick.selected] if gen_pick.selected >= 0 and gen_pick.selected < picks.size() else BLANK


func _tick(on: bool, id: String) -> void:
	if on:
		off.erase(id)
	else:
		off[id] = true
	_refresh()


func _tick_all(on: bool) -> void:
	for t in ticks.get_children():
		t.button_pressed = on


func _ticked() -> Array:
	return choices.map(func(c): return str(c.get("id", ""))).filter(func(id): return not off.has(id))


func _refresh() -> void:
	var p := _picked()
	draw_box.visible = p == RANDOM
	roll_again.disabled = p == BLANK
	draw_label.text = "Drawn from %d of %d:" % [_ticked().size(), choices.size()]
	_fit.call_deferred()
	make_button.text = "Create and play" if p == BLANK else "Roll a random character" if p == RANDOM else "Roll this character"


# What the generator made, on the right ({} = nothing).
func _show_roll(r: Dictionary) -> void:
	roll = r
	roll_box.visible = not r.is_empty()
	_fit.call_deferred()
	if r.is_empty():
		return
	roll_name.text = str(r.get("name", "?"))
	roll_play.text = "Play " + roll_name.text
	var head: Array = []
	if r.get("health") is Dictionary:
		head.append("%d hit points" % int(r["health"].get("max", 0)))
	head.append_array(r.get("resources", []))
	var things: Array = []
	for i in r.get("items", []):
		if str(i.get("name", "")) != str(r.get("choice", "")):
			var n := int(i.get("n", 1))
			things.append(str(i["name"]) + (" x%d" % n if n > 1 else ""))
	var parts: Array = [str(r.get("choice", "")), ", ".join(head), ", ".join(r.get("tests", []))]
	if not things.is_empty():
		parts.append("Has: " + ", ".join(things))
	if not r.get("companions", []).is_empty():
		parts.append("Comes with: " + ", ".join(r["companions"]))
	parts.append(str(r.get("text", "")))
	roll_text.text = "\n\n".join(parts.filter(func(s): return s != ""))
	roll_scroll.scroll_vertical = 0


func _keep() -> void:
	if _busy or roll.is_empty():
		return
	_busy = true
	status.text = "Putting %s in the scene..." % roll_name.text
	send.call({"type": "char-keep", "id": str(roll.get("id", "")), "name": name_edit.text.strip_edges(), "replace": replace_check.button_pressed})


func _play() -> void:
	var sel := owned_list.get_selected_items()
	if sel.is_empty() or sel[0] >= owned.size() or owned[sel[0]].is_empty():
		status.text = "Pick one of your characters first."
		return
	if bool(owned[sel[0]].get("current", false)):
		status.text = "You already play that character."
		return
	_busy = true
	status.text = "Switching..."
	play.call(owned[sel[0]])


func _create() -> void:
	if _busy:
		return
	if type_pick.selected < 0 or type_pick.selected >= types.size():
		status.text = "Wait for Foundry's list of character types."
		return
	var p := _picked()
	if p != BLANK:
		var pool: Array = [p]
		if p == RANDOM:
			pool = _ticked()
			if pool.is_empty():
				status.text = "Tick at least one to draw from."
				return
			if off.is_empty():
				pool = []  # all there are
		_busy = true
		status.text = "Rolling..."
		send.call({"type": "char-roll", "actorType": str(types[type_pick.selected].get("id", "")), "pool": pool})
		return
	var msg := {"type": "char-new", "name": name_edit.text.strip_edges(), "actorType": str(types[type_pick.selected].get("id", "")),
		"replace": replace_check.button_pressed}
	_busy = true
	status.text = "Making the character in Foundry..."
	send.call(msg)
