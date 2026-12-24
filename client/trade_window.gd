extends "res://loot_window.gd"
# Two characters trade (E at another player's character): on the left what we have, with how much of
# it we give, on the right what the other one gives. Both agree, then the rules bot moves it all at
# once (rules-bot/trade.js). Any change takes both agreements back. Nothing here knows a game system.

const SIDE := 330.0            # each side

var id := 0                    # the trade that is open, 0 = none
var trade := {}                # what the rules bot said last
var theirs: VBoxContainer
var their_scroll: ScrollContainer
var our_title: Label
var their_title: Label
var agree_button: Button
var state: Label               # who has agreed
var _items := {}               # item id -> how many we give
var _money := {}               # path -> how much we give
var _rows_as := ""             # what the rows on the left were made of
var _seq := 0                  # our last change; the rules bot repeats the number it knows
var _send_in := -1.0           # seconds until a change goes out (typing and holding an arrow make many)


func _ready() -> void:
	var box := _frame()
	title = _label(box, "")
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", 18)
	sides.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(sides)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sides.add_child(left)
	our_title = _label(left, "")
	scroll = _list(left)
	rows = scroll.get_child(0)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sides.add_child(right)
	their_title = _label(right, "")
	their_scroll = _list(right)
	theirs = their_scroll.get_child(0)
	state = _label(box, "")
	status = _status(box)
	var foot := HBoxContainer.new()
	box.add_child(foot)
	agree_button = _button(foot, "Agree", _agree)
	agree_button.toggle_mode = true
	agree_button.tooltip_text = "Once both of you agree, everything changes hands. Any change takes both agreements back."
	agree_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(foot, "Cancel", close).tooltip_text = "Ends the trade: everybody keeps what they have."
	win = GameWindow.keep(panel, "player.trade", title, [scroll, their_scroll])


func _process(delta: float) -> void:
	if _send_in >= 0.0:
		_send_in -= delta
		if _send_in < 0.0:
			send.call({"type": "trade-offer", "id": id, "seq": _seq, "items": _items, "money": _money})


# Asks somebody to trade; the window opens on both screens when they say yes.
func ask(at: Dictionary) -> void:
	send.call({"type": "trade-ask", "who": at})


func close() -> void:
	if id != 0:
		send.call({"type": "trade-close"})
	forget()


func forget() -> void:
	id = 0
	trade = {}
	_items.clear()
	_money.clear()
	_rows_as = ""
	_send_in = -1.0
	visible = false


func on_message(msg: Dictionary) -> void:
	if str(msg.get("type", "")) == "trade-closed":
		if int(msg.get("id", id)) == id:
			forget()
		return
	if int(msg.get("id", 0)) != id:
		forget()
		id = int(msg.get("id", 0))
		_seq = 0
	trade = msg
	var mine: Dictionary = msg.get("mine", {})
	var with: Dictionary = msg.get("with", {})
	# A GM trades for a character nobody plays.
	var for_whom := str(msg.get("as", ""))
	our_title.text = "%s gives" % for_whom if for_whom != "" else "You give"
	title.text = "%s   (%s ends it)" % ["Trade: %s with %s" % [for_whom, str(with.get("name", ""))] if for_whom != "" else "Trade with " + str(with.get("name", "")), InputActions.key_text("cancel")]
	their_title.text = "%s gives" % str(with.get("name", ""))
	# Our own changes that are still on their way count more than what it says.
	var known := int(msg.get("seq", 0)) == _seq
	if known:
		_items.clear()
		_money.clear()
		for i in mine.get("items", []):
			if float(i.get("give", 0)) > 0:
				_items[str(i["id"])] = i["give"]
		for m in mine.get("money", []):
			if float(m.get("give", 0)) > 0:
				_money[str(m["path"])] = m["give"]
	_show_mine(mine)
	for c in theirs.get_children():
		theirs.remove_child(c)
		c.queue_free()
	var they: Dictionary = msg.get("theirs", {})
	for m in they.get("money", []):
		_line(theirs, "%s: %s" % [str(m.get("label", "")), _number(m.get("n", 0))], "", "")
	for i in they.get("items", []):
		_line(theirs, _named(i, i.get("n", 1)), str(i.get("type", "")), str(i.get("text", "")))
	if theirs.get_child_count() == 0:
		_label(theirs, "Nothing.")
	if bool(with.get("own", false)):
		state.text = "%s is yours too, and agrees to everything." % str(with.get("name", ""))
	else:
		state.text = "%s %s." % [str(with.get("name", "")), "agrees" if bool(with.get("ok", false)) else "hasn't agreed yet"]
	status.text = str(msg.get("note", ""))
	status.visible = status.text != ""
	_sync_agree()
	visible = true
	# As tall as the longer list, but not much over half the screen.
	var tall := minf(maxf(rows.get_combined_minimum_size().y, theirs.get_combined_minimum_size().y), get_viewport().get_visible_rect().size.y * 0.5)
	win.soft[scroll] = Vector2(SIDE, tall)
	win.soft[their_scroll] = Vector2(SIDE, tall)


func on_error(text: String) -> void:
	if visible:
		status.text = text
		status.visible = true


# The rows on the left are only made anew when what we have changed: somebody may be typing in one.
func _show_mine(mine: Dictionary) -> void:
	var list := []
	for m in mine.get("money", []):
		list.append([str(m["path"]), true, str(m.get("label", "")), m["n"], true, "", ""])
	for i in mine.get("items", []):
		list.append([str(i["id"]), false, _named(i, i.get("n", 1)), i["n"], bool(i.get("part", false)), str(i.get("type", "")), str(i.get("text", ""))])
	if JSON.stringify(list) != _rows_as:
		_rows_as = JSON.stringify(list)
		for c in rows.get_children():
			rows.remove_child(c)
			c.queue_free()
		for e in list:
			_mine_row.callv(e)
		if list.is_empty():
			_label(rows, "Nothing to give.")
	for row in rows.get_children():
		if not row.has_meta("key"):
			continue
		var n: float = (_money if row.get_meta("money") else _items).get(row.get_meta("key"), 0)
		var c: Control = row.get_meta("control")
		if c is SpinBox:
			if not (c as SpinBox).get_line_edit().has_focus() or n > (c as SpinBox).max_value:
				(c as SpinBox).set_value_no_signal(n)
		else:
			(c as CheckBox).set_pressed_no_signal(n > 0)


func _mine_row(key: String, money: bool, text: String, n: float, part: bool, kind: String, more: String) -> void:
	var row := _line(rows, text + (": " + _number(n) if money else ""), kind, more)
	row.set_meta("key", key)
	row.set_meta("money", money)
	if part:
		var s := SpinBox.new()
		s.max_value = n
		s.step = 1.0
		s.update_on_text_changed = true
		s.tooltip_text = "How much of it you give."
		s.value_changed.connect(func(v: float): _give(key, money, v))
		row.add_child(s)
		row.set_meta("control", s)
	else:
		var c := CheckBox.new()
		c.focus_mode = Control.FOCUS_NONE
		c.tooltip_text = "Give this."
		c.toggled.connect(func(on: bool): _give(key, money, n if on else 0.0))
		row.add_child(c)
		row.set_meta("control", c)


func _give(key: String, money: bool, n: float) -> void:
	var to := _money if money else _items
	if n > 0.0:
		to[key] = n
	else:
		to.erase(key)
	_seq += 1
	_send_in = 0.25
	_sync_agree()


# Agreeing is for what both have seen: not while a change of ours is on its way.
func _sync_agree() -> void:
	var they: Dictionary = trade.get("theirs", {})
	var empty: bool = _items.is_empty() and _money.is_empty() and (they.get("items", []) as Array).is_empty() and (they.get("money", []) as Array).is_empty()
	var known := int(trade.get("seq", 0)) == _seq
	agree_button.disabled = empty or not known
	agree_button.set_pressed_no_signal(known and bool(trade.get("ok", false)))
	agree_button.text = "You agree" if agree_button.button_pressed else "Agree"


func _agree() -> void:
	var on := agree_button.button_pressed
	agree_button.text = "You agree" if on else "Agree"
	send.call({"type": "trade-agree", "id": id, "v": int(trade.get("v", 0)), "on": on})


func _line(parent: Control, text: String, kind: String, more: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := _label(row, text + ("   " + kind if kind != "" else ""))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.tooltip_text = text + ("\n" + more.left(600) if more != "" else "")
	return row


func _named(i: Dictionary, n) -> String:
	return str(i.get("name", "?")) + (" (x%s)" % _number(n) if float(n) != 1.0 else "")


func _number(n) -> String:
	return str(int(n)) if float(n) == floorf(float(n)) else str(n)
