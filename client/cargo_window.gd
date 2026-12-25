extends "res://loot_window.gd"
# What a vehicle or an animal carries (I beside it): on the left its things, on the right ours, each
# with a button to hand it over. On top who pulls it, and getting on. The rules bot moves things in Foundry
# (rules-bot/trade.js); the window follows whatever others do meanwhile. Nothing here knows a game system.

const SIDE := 320.0            # each side

var main
var id := ""                   # whose things; "" = closed
var pulled: HBoxContainer
var by: OptionButton
var seat: Button
var space: Label
var ours: VBoxContainer
var our_scroll: ScrollContainer
var _counts := {}              # item id or path of money -> the number typed beside it


func _ready() -> void:
	var box := _frame()
	title = _label(box, "")
	pulled = HBoxContainer.new()
	box.add_child(pulled)
	_label(pulled, "Pulled by").text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING  # (it would shrink to nothing)
	by = OptionButton.new()
	by.focus_mode = Control.FOCUS_NONE
	by.tooltip_text = "Who pulls it: you, or an animal of yours that is near."
	by.item_selected.connect(func(i: int): main._send(main.riding.haul(id, str(by.get_item_metadata(i)))))
	by.get_popup().about_to_popup.connect(_fill_by)
	pulled.add_child(by)
	seat = _button(box, "Get on", func():
		main._send_path(true)
		main._send({"type": "ride-on", "id": id})
		close())
	seat.tooltip_text = "Sit on it. %s gets you off again." % InputActions.key_text("use")
	seat.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	space = _label(box, "")
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", 18)
	sides.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(sides)
	for i in 2:
		var side := VBoxContainer.new()
		side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sides.add_child(side)
		_label(side, "On it" if i == 0 else "You")
		var s := _list(side)
		if i == 0:
			scroll = s
			rows = s.get_child(0)
		else:
			our_scroll = s
			ours = s.get_child(0)
	status = _status(box)
	_button(box, "Close", close).tooltip_text = "Leave everything as it is."
	win = GameWindow.keep(panel, "player.cargo", title, [scroll, our_scroll])


# Asks what it carries; the window opens with the answer.
func look(whose) -> void:
	id = str(whose)
	send.call({"type": "cargo-look", "id": id})


func close() -> void:
	if id != "":
		send.call({"type": "cargo-close"})
	forget()


func forget() -> void:
	id = ""
	visible = false
	_wait = false
	_counts.clear()


# Still beside it, on it or pulling it.
func in_reach() -> bool:
	var en = main.enemies.get(id)
	if en == null or en["dead"]:
		return false
	var box: Vector3 = en["node"].body_box().size * en["node"].scale
	return (en["node"] as Node3D).position.distance_to(main.token.position) < 2.5 + maxf(box.x, box.z) / 2.0


func _process(_delta: float) -> void:
	if not visible or not main.enemies.has(id):
		return
	var v: Dictionary = main.riding.info(main.enemies[id])
	pulled.visible = v.get("m", "") == "haul"
	seat.visible = int(v.get("r", 0)) == 1 and v["k"].size() < int(v["n"]) and main.riding.mine().is_empty()
	var now := str(v.get("by", ""))
	if by.item_count == 0 or by.get_item_metadata(by.selected) != now:
		_fill_by()


func _fill_by() -> void:
	var now := str(main.riding.info(main.enemies[id]).get("by", ""))
	by.clear()
	for key in [""] + ([now] if now != "" else []) + main.riding.pullers(id, false).filter(func(k): return k != now):
		by.add_item("Nobody" if key == "" else main.riding.name_of(key))
		by.set_item_metadata(-1, key)
	by.select(0 if now == "" else 1)


func on_message(msg: Dictionary) -> void:
	if id == "" or str(msg.get("id", "")) != id:
		return  # we left meanwhile
	if str(msg.get("type", "")) == "cargo-closed":
		forget()
		return
	title.text = "%s   (%s closes)" % [str(msg.get("name", "")), InputActions.key_text("cancel")]
	space.text = str(msg.get("space", ""))
	space.visible = space.text != ""
	_fill(rows, msg.get("theirs", {}), "Take", "out", "Nothing.")
	_fill(ours, msg.get("mine", {}), "Put on", "in", "You have nothing to put on it.")
	var note := str(msg.get("note", ""))
	if note != "" or not visible:
		status.text = note
	status.visible = status.text != ""
	_wait = false
	visible = true
	_process(0.0)
	var most: float = get_viewport().get_visible_rect().size.y * 0.55
	win.soft[scroll] = Vector2(SIDE, minf(rows.get_combined_minimum_size().y, most))
	win.soft[our_scroll] = Vector2(SIDE, minf(ours.get_combined_minimum_size().y, most))


func _fill(list: VBoxContainer, things: Dictionary, verb: String, way: String, none: String) -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	for m in things.get("money", []):
		_thing(list, str(m.get("label", "")), "", int(m.get("n", 0)), true, str(m["path"]), verb, way, true)
	for i in things.get("items", []):
		_thing(list, str(i.get("name", "?")), "\n".join(PackedStringArray([str(i.get("type", "")), str(i.get("text", "")).left(600)].filter(func(t): return t != ""))),
			int(i.get("n", 1)), bool(i.get("part", false)), str(i["id"]), verb, way, false)
	if list.get_child_count() == 0:
		_label(list, none)


func _thing(list: VBoxContainer, called: String, more: String, n: int, part: bool, key: String, verb: String, way: String, coins: bool) -> void:
	var row := HBoxContainer.new()
	list.add_child(row)
	var l := _label(row, called + (" (x%d)" % n if n != 1 and not coins else ": %d" % n if coins else ""))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.tooltip_text = called + ("\n" + more if more != "" else "")
	var many: SpinBox = null
	if part and n > 1:
		many = SpinBox.new()
		many.min_value = 1
		many.max_value = n
		many.value = clampf(float(_counts.get(way + key, n)), 1, n)
		many.tooltip_text = "How many."
		many.get_line_edit().focus_mode = Control.FOCUS_CLICK
		many.value_changed.connect(func(v: float): _counts[way + key] = v)
		row.add_child(many)
	_button(row, verb, func():
		if _wait or id == "":
			return
		if many != null:
			many.apply()  # (a number still being typed)
		_wait = true
		send.call({"type": "cargo-move", "id": id, "way": way, "money" if coins else "item": key, "n": int(many.value) if many != null else n})
		get_tree().create_timer(3.0).timeout.connect(func(): _wait = false)  # no answer: it can be tried again
	).tooltip_text = "Your character takes this." if way == "out" else "This goes on it."
