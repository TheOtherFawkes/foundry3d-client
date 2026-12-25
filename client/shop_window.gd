extends "res://loot_window.gd"
# Somebody who sells what they carry (E in front of them): on the left what they have, on the right what
# they would buy from us. The rules bot knows the prices and moves things and money in Foundry
# (rules-bot/fill.js); the window follows whatever others buy meanwhile. Nothing here knows a game system.

const SIDE := 330.0            # each side

var id := ""                   # whose shop it is; "" = closed
var theirs: VBoxContainer      # what we have that they would buy
var their_scroll: ScrollContainer
var our_title: Label
var their_title: Label
var _counts := {}              # item id -> the number typed beside it


func _ready() -> void:
	var box := _frame()
	title = _label(box, "")
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", 18)
	sides.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(sides)
	for i in 2:
		var side := VBoxContainer.new()
		side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sides.add_child(side)
		var l := _label(side, "For sale" if i == 0 else "They buy from you")
		var s := _list(side)
		if i == 0:
			our_title = l
			scroll = s
			rows = s.get_child(0)
		else:
			their_title = l
			their_scroll = s
			theirs = s.get_child(0)
	status = _status(box)
	_button(box, "Close", close).tooltip_text = "Leave the shop."
	win = GameWindow.keep(panel, "player.shop", title, [scroll, their_scroll])


# Asks what they have; the window opens with the answer.
func enter(shop: String) -> void:
	id = shop
	send.call({"type": "shop-look", "id": id})


func close() -> void:
	if id != "":
		send.call({"type": "shop-close"})
	forget()


func forget() -> void:
	id = ""
	visible = false
	_wait = false
	_counts.clear()


func on_message(msg: Dictionary) -> void:
	if id == "" or str(msg.get("id", "")) != id:
		return  # we left meanwhile
	if str(msg.get("type", "")) == "shop-closed":
		forget()
		return
	var money: Dictionary = msg.get("money", {})
	var coins := str(money.get("label", ""))
	var have := float(money.get("n", 0))
	title.text = "%s   You have %s %s   (%s closes)" % [str(msg.get("name", "")), _number(have), coins, InputActions.key_text("cancel")]
	var wares: Array = msg.get("wares", [])
	var mine: Array = msg.get("mine", [])
	_fill(rows, wares, coins, false, have, bool(msg.get("endless", false)))
	_fill(theirs, mine, coins, true, have, false)
	if wares.is_empty():
		_label(rows, "Everything is sold.")
	their_scroll.get_parent().visible = not mine.is_empty()
	var note := str(msg.get("note", ""))
	if note != "" or not visible:
		status.text = note
	status.visible = status.text != ""
	_wait = false
	visible = true
	var most: float = get_viewport().get_visible_rect().size.y * 0.55
	win.soft[scroll] = Vector2(SIDE, minf(rows.get_combined_minimum_size().y, most))
	win.soft[their_scroll] = Vector2(SIDE, minf(theirs.get_combined_minimum_size().y, most))


func _fill(list: VBoxContainer, things: Array, coins: String, sell: bool, have: float, endless: bool) -> void:
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	for i in things:
		var n := int(i.get("n", 1))
		var price := float(i.get("price", 0))
		var key := str(i["id"])
		var row := HBoxContainer.new()
		list.add_child(row)
		var l := _label(row, str(i.get("name", "?")) + (" (x%d)" % n if n > 1 and not endless else ""))
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.tooltip_text = "\n".join(PackedStringArray([str(i.get("name", "")), str(i.get("type", "")), str(i.get("text", "")).left(600)].filter(func(t): return t != "")))
		_label(row, "%s %s" % [_number(price), coins]).text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		var many: SpinBox = null
		if bool(i.get("stack", false)) and (n > 1 or endless):
			many = SpinBox.new()
			many.min_value = 1
			many.max_value = n
			many.allow_greater = endless
			many.value = clampf(float(_counts.get(key, 1)), 1, INF if endless else float(n))
			many.tooltip_text = "How many."
			many.get_line_edit().focus_mode = Control.FOCUS_CLICK
			many.value_changed.connect(func(v: float): _counts[key] = v)
			row.add_child(many)
		var b := _button(row, "Sell" if sell else "Buy", func():
			if many != null:
				many.apply()  # (a number still being typed)
			_deal(key, int(many.value) if many != null else 1 if float(i.get("n", 1)) == float(n) and n > 0 else i["n"], i["price"], sell))
		b.tooltip_text = "They pay you this for one." if sell else "Your character pays for one and gets it."
		if not sell and price > have:
			b.disabled = true
			b.tooltip_text = "You don't have enough %s." % coins


func _deal(item: String, n, price, sell: bool) -> void:
	if _wait or id == "":
		return
	_wait = true
	send.call({"type": "shop-deal", "id": id, "item": item, "n": n, "price": price, "sell": sell})
	get_tree().create_timer(3.0).timeout.connect(func(): _wait = false)  # no answer: it can be tried again


static func _number(n) -> String:
	return str(int(n)) if float(n) == floorf(float(n)) else str(snappedf(float(n), 0.01))
