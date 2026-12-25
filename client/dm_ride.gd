extends VBoxContainer
# Selection, Play mode: seats that make a creature a vehicle or a mount (rules-bot/riders.js), and who is on it.

const InputActions := preload("res://input_actions.gd")

var dm
var seats: SpinBox
var pace: SpinBox
var height: SpinBox
var more: HFlowContainer
var who: Label
var off: Button
var own: CheckBox
var filling := false
var shown := ""


func setup(d) -> void:
	dm = d
	var row := HFlowContainer.new()
	add_child(row)
	dm._label(row, "Seats")
	seats = _spin(row, 1.0, "", "More than 0: a vehicle or mount. Whoever stands beside it gets on with %s, and off again; the first one on it drives. Any creature or object look works." % InputActions.key_text("use"))
	more = HFlowContainer.new()
	add_child(more)
	dm._label(more, "Speed")
	pace = _spin(more, 0.5, "m/s", "How fast it goes when somebody drives. In a fight it goes as far as its own turn allows, on the driver's turn.")
	dm._label(more, "Seat height")
	height = _spin(more, 0.05, "m", "How high the seats are. 0 = worked out from its size.")
	own = CheckBox.new()
	own.text = "Own turn in fights"
	own.focus_mode = Control.FOCUS_NONE
	own.tooltip_text = "Its own place in the order of a fight. For a mount or vehicle: it goes on its own turn (whoever drives steers it), not on its rider's. For a follower: it always gets a turn. Off: as usual, a mount goes on its rider's turn."
	own.toggled.connect(func(on: bool): dm._send_here({"type": "own-turn", "ids": _ids(), "on": on}))
	add_child(own)
	var line := HFlowContainer.new()
	add_child(line)
	who = dm._label(line, "")
	off = dm._button(line, "Everybody off", func(): dm._send_here({"type": "ride-set", "ids": _ids(), "empty": true}))
	off.tooltip_text = "Takes everybody off the picked vehicles."


func _spin(row: Control, step: float, unit: String, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.step = step
	s.min_value = 0
	s.allow_greater = true
	s.suffix = unit
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(v: float):
		if filling:
			return
		var change := {"n": int(v)} if s == seats else {"s": v / dm.Models.SQUARE} if s == pace else {"h": v / dm.Models.SQUARE}
		dm._send_here({"type": "ride-set", "ids": _ids(), "change": change}))
	row.add_child(s)
	return s


func _ids() -> Array:
	return dm.selection.filter(func(i): return dm.enemies.has(i) and not dm.enemies[i]["dead"])


func _process(_delta: float) -> void:
	var ids := _ids()
	var v: Dictionary = {}
	if dm.enemies.has(dm.selected_id):
		var got = dm.enemies[dm.selected_id].get("entry", {}).get("rv")
		v = got if got is Dictionary else {}
	var has: bool = not ids.is_empty() and ids.all(func(i): return int(dm.enemies[i].get("entry", {}).get("ot", 0)) == 1)
	var text := str([ids, v, has])
	if text == shown:
		return
	shown = text
	visible = not ids.is_empty()
	filling = true
	seats.set_value_no_signal(int(v.get("n", 0)))
	pace.set_value_no_signal(float(v.get("s", 6.0)) * dm.Models.SQUARE)
	height.set_value_no_signal(float(v.get("h", 0.0)) * dm.Models.SQUARE)
	own.set_pressed_no_signal(has)
	filling = false
	more.visible = not v.is_empty()
	var on: Array = v.get("k", [])
	who.visible = not on.is_empty()
	off.visible = who.visible
	who.text = "On it: " + ", ".join(on.map(func(k):
		var list: Dictionary = dm.enemies if str(k).begins_with("e:") else dm.others
		var id := str(k).substr(2)
		return (str(list[id].get("name", "?")) if list.has(id) else "?") + (" (drives)" if str(k) == str(v.get("d", "")) else "")))
