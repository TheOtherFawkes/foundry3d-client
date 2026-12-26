extends VBoxContainer
# What makes a creature a vehicle or a mount (rules-bot/riders.js), and who pulls it or is on it.
# The same controls for the GM (Selection, dm_ride.gd) and on the sheet of the player it belongs to (pets.gd).

const InputActions := preload("res://input_actions.gd")
const SQUARE := preload("res://models.gd").SQUARE

var main
var send: Callable             # sends a message to the rules bot
var gm := false
var ids: Array = []            # whom it is about; the first one's values show
var is_one: CheckBox
var more: VBoxContainer
var hauled: Button
var itself: Button
var ride: CheckBox
var hands: CheckBox
var weight: Label              # what it carries, all in all
var most: SpinBox
var pace: SpinBox
var seats: SpinBox
var height: SpinBox
var for_seats: Array = []      # what shows only for a rideable one
var pull: HFlowContainer
var by: OptionButton
var line: HFlowContainer
var who: Label
var filling := false
var shown := ""


func setup(m, sender: Callable, for_gm: bool) -> void:
	main = m
	send = sender
	process_priority = 1  # after whoever says whom it is about
	gm = for_gm
	filling = true  # (the fields get their first values)
	is_one = _tick(self, "Vehicle or mount", "It can be pulled or ridden, and %s opens what it carries. Works for any creature, whatever it looks like." % InputActions.key_text("cargo"),
		func(on: bool): _change({"m": "self", "r": 1} if on else {"off": true}))
	more = VBoxContainer.new()
	add_child(more)
	var row := _row(more)
	var group := ButtonGroup.new()
	hauled = _way(row, "Hauled", group, "haul", "Somebody has to pull it: %s next to it, and again to let go. Any character or creature can, however heavy it is." % InputActions.key_text("use"))
	itself = _way(row, "Self-propelled", group, "self", "It goes by itself, or where its driver steers it.")
	ride = _tick(row, "Rideable", "Whoever stands beside it can get on with %s, and off again. The first one on a self-propelled one drives." % InputActions.key_text("use"), func(on: bool): _change({"r": 1 if on else 0}))
	row = _row(more)
	_label(row, "Speed")
	pace = _spin(row, 0.5, "m/s", "How fast it goes when somebody drives it. For a hauled one: no faster than this while it is pulled, 0 = as fast as whoever pulls it. In a fight, distances per turn count as always.", "s", SQUARE)
	for_seats.append(_label(row, "Seats"))
	seats = _spin(row, 1.0, "", "How many can be on it.", "n", 1.0)
	seats.min_value = 1
	for_seats.append(_label(row, "Seat height"))
	height = _spin(row, 0.05, "m", "How high the seats are. 0 = worked out from its size.", "h", SQUARE)
	for_seats += [seats, height]
	pull = _row(more)
	hands = _tick(pull, "Takes both hands", "A character who pulls it has nothing in their hands: what they hold is put away, and they let go as soon as they draw something or attack.", func(on: bool): _change({"f": 1 if on else 0}))
	_label(pull, "Pulled by")
	by = OptionButton.new()
	by.focus_mode = Control.FOCUS_NONE
	by.fit_to_longest_item = false
	by.custom_minimum_size.x = 130
	by.tooltip_text = "Who pulls it. Characters and creatures near it, the nearest first."
	by.item_selected.connect(func(i: int): send.call(main.riding.haul(ids[0], str(by.get_item_metadata(i)))))
	by.get_popup().about_to_popup.connect(_fill_by)
	pull.add_child(by)
	row = _row(more)
	_label(row, "Carries up to")
	most = _spin(row, 1.0, "", "More than this, with everybody on it and all they have with them, shows a warning. It never keeps anybody from anything.\n0 = by the game system's rules, if it has any for this one.", "c", 1.0)
	weight = _label(self, "")
	line = _row(more)
	who = _label(line, "")
	var off := Button.new()
	off.text = "Everybody off"
	off.focus_mode = Control.FOCUS_NONE
	off.tooltip_text = "Takes everybody off it."
	off.pressed.connect(func(): send.call({"type": "ride-set", "ids": ids, "empty": true}))
	line.add_child(off)
	filling = false


func _change(change: Dictionary) -> void:
	if not filling:
		send.call({"type": "ride-set", "ids": ids, "change": change})


func _row(parent: Control) -> HFlowContainer:
	var row := HFlowContainer.new()
	parent.add_child(row)
	return row


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _tick(parent: Control, text: String, tip: String, does: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.tooltip_text = tip
	c.toggled.connect(does)
	parent.add_child(c)
	return c


func _way(parent: Control, text: String, group: ButtonGroup, value: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_group = group
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.pressed.connect(func(): _change({"m": value}))
	parent.add_child(b)
	return b


func _spin(parent: Control, step: float, unit: String, tip: String, key: String, per: float) -> SpinBox:
	var s := SpinBox.new()
	s.step = step
	s.min_value = 0
	s.allow_greater = true
	s.suffix = unit
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(v: float): _change({key: v / per}))
	parent.add_child(s)
	return s


func _name(key: String) -> String:
	return main.riding.name_of(key)


# Who could pull it, when the list is opened.
func _fill_by() -> void:
	var now := str(_value().get("by", ""))
	by.clear()
	for key in [""] + ([now] if now != "" else []) + main.riding.pullers(ids[0], gm).filter(func(k): return k != now):
		by.add_item("Nobody" if key == "" else _name(key))
		by.set_item_metadata(-1, key)
	by.select(0 if now == "" else 1)


func _value() -> Dictionary:
	return main.riding.info(main.enemies[ids[0]]) if not ids.is_empty() and main.enemies.has(ids[0]) else {}


func _process(_delta: float) -> void:
	if ids.is_empty() or not is_visible_in_tree():
		return
	var v := _value()
	main.riding.show_load(weight, ids[0] if ids.size() == 1 else "")
	var text := str([ids, v, _name(str(v.get("by", "")))])
	if text == shown:
		return
	shown = text
	filling = true
	var haul: bool = v.get("m", "") == "haul"
	var seat: bool = int(v.get("r", 0)) == 1
	is_one.set_pressed_no_signal(not v.is_empty())
	more.visible = not v.is_empty()
	(hauled if haul else itself).set_pressed_no_signal(true)
	ride.set_pressed_no_signal(seat)
	hands.set_pressed_no_signal(int(v.get("f", 1)) == 1)
	pace.set_value_no_signal(float(v.get("s", 0.0)) * SQUARE)
	seats.set_value_no_signal(int(v.get("n", 1)))
	most.set_value_no_signal(float(v.get("c", 0.0)))
	height.set_value_no_signal(float(v.get("h", 0.0)) * SQUARE)
	for c in for_seats:
		c.visible = seat
	pull.visible = haul
	by.get_parent().get_child(by.get_index() - 1).visible = ids.size() == 1
	by.visible = ids.size() == 1
	if haul and by.visible:
		_fill_by()
	filling = false
	var on: Array = v.get("k", [])
	line.visible = not on.is_empty()
	who.text = "On it: " + ", ".join(on.map(func(k): return _name(str(k)) + (" (drives)" if str(k) == str(v.get("d", "")) else "")))
