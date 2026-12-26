extends AcceptDialog
# "Fill the scene": a fight, treasure and a shop, drawn from what Foundry has (its creatures and items,
# compendiums and roll tables) to suit the characters in the scene. Every suggestion is only a list: the GM
# changes it as they like, sees on the map where everything would stand and drags it elsewhere, and only then
# places it. The same window changes a shop that is there already (Selection > Shop...).
# The rules bot draws and places (rules-bot/fill.js). Nothing here knows a game system.
# Opened from the Library in Play mode (dm_mode.gd).

const GameWindow := preload("res://game_window.gd")
const Avatar := preload("res://avatar.gd")
const SAVE := "user://fill.json"   # which sources were ticked
const PAGES := [["fight", "Fight"], ["treasure", "Treasure"], ["shop", "Shop"]]
const COLORS := {"fight": Color(0.95, 0.3, 0.25), "treasure": Color(1.0, 0.8, 0.25), "shop": Color(0.35, 0.7, 1.0)}
const KINDS_SOURCE := "kinds"
const LIES := ["Lies in the scene", "A creature of the fight has it"]

var dm                         # dm_mode.gd
var party: Array = []          # [{name, strength}], the characters in the scene
var strength := 0.0
var money = null               # {path, label}: how this game system calls its money, null = it doesn't say
var levels: Array = []         # [{id, name, fight, treasure}]
var sources: Array = []        # [{id, of, kind, name}]
var ticked := {"fight": [], "treasure": [], "shop": []}
var drafts := {"fight": [], "treasure": [], "shop": []}  # [{ref or money, name, n, strength or price, spots: [Vector3] ..}]
var shop_spot = null           # where the shopkeeper stands
var shop_id := ""              # a shop that is there already
var placed := {}               # what was placed last: {scene, ids, loot, drafts, shop_spot}

var _page := "fight"
var _tabs: TabBar
var _party: Label
var _bodies := {}              # page -> VBoxContainer
var _lists := {}               # page -> Tree of sources
var _finds := {}               # page -> LineEdit
var _rows := {}                # page -> VBoxContainer
var _sums := {}                # page -> Label
var _levels := {}              # page -> OptionButton
var _budgets := {}             # page -> SpinBox
var _counts := {}              # page -> SpinBox
var _from_level := {}          # page -> the number its level gave, until another is typed
var _saving := ""              # the save that has no answer yet
var _row_count := 0
var _stocked: Array = []       # ids of what the shop had when we were told
var _attitude: OptionButton
var _name: LineEdit
var _model: OptionButton
var _keeper: Control
var _open_box: CheckBox
var _sell: SpinBox
var _buy: SpinBox
var _endless: CheckBox
var _foot: Control
var _where: OptionButton
var _place: Button
var _back: Button
var _save: Button
var _note: Label
var _coming: Array = []
var _asks := {}                # number -> what to do with the answer
var _ask := 0
var _marks: Node3D
var _drag = null               # [page, entry, number] of the mark being dragged
var _scene := ""               # the scene all this is for


func _init() -> void:
	title = "Fill the scene"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	_party = _label(box, "")
	_party.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_party.custom_minimum_size = Vector2(300, 0)
	_tabs = TabBar.new()
	_tabs.focus_mode = Control.FOCUS_NONE
	for p in PAGES:
		_tabs.add_tab(p[1])
	_tabs.tooltip_text = "Three lists, placed together."
	_tabs.tab_changed.connect(func(i: int):
		_page = PAGES[i][0]
		_show())
	box.add_child(_tabs)
	for p in PAGES:
		_build_page(box, p[0])
	_foot = HFlowContainer.new()
	box.add_child(_foot)
	_label(_foot, "Where")
	_where = _option(_foot, ["Anywhere on this level", "Near the middle of the view"], "Where the marks on the map are put. Creatures of a fight stand together, not right beside the characters.")
	_button(_foot, "Other places", _new_spots, "Puts all marks on other free places. You can also drag each mark on the map.")
	_place = _button(_foot, "Place", place, "Puts everything from the three lists where its mark is, and makes it in Foundry. Before this, nothing is there.")
	_back = _button(_foot, "Take back", take_back, "Takes away what was placed last, and shows its lists again.")
	_save = _button(box, "Save shop", _save_shop, "What is in the list is what the shop has from now on, at these prices.")
	_note = _label(box, "")
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(300, 0)
	visibility_changed.connect(_draw_marks)


func _build_page(parent: Control, p: String) -> void:
	var box := VBoxContainer.new()
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	_bodies[p] = box
	if p == "shop":
		_keeper = HFlowContainer.new()
		box.add_child(_keeper)
		_label(_keeper, "Shopkeeper")
		_name = LineEdit.new()
		_name.placeholder_text = "Name"
		_name.tooltip_text = "The shopkeeper's name. Players see it at once."
		_name.custom_minimum_size = Vector2(150, 0)
		_name.text_changed.connect(func(_t): _draw_marks())
		_keeper.add_child(_name)
		_label(_keeper, "looks like")
		_model = _option(_keeper, [], "The figure. Change look... in Selection does the rest once they stand there.")
		for id in Avatar.MODEL_CHOICES:
			if id != "flat":
				_model.add_item(str(Avatar.MODEL_CHOICES[id][0]))
				_model.set_item_metadata(-1, id)
				if id == "knight":
					_model.select(_model.item_count - 1)
		var prices := HFlowContainer.new()
		box.add_child(prices)
		_open_box = CheckBox.new()
		_open_box.text = "Open"
		_open_box.button_pressed = true
		_open_box.focus_mode = Control.FOCUS_NONE
		_open_box.tooltip_text = "Off: they sell nothing for now, and keep everything."
		prices.add_child(_open_box)
		_label(prices, "Sells at")
		_sell = _spin(prices, 100, "%", "What the shop asks, in percent of the usual price. A price typed in the list goes before it.")
		_label(prices, "buys at")
		_buy = _spin(prices, 50, "%", "What the shop pays players for their things, in percent of the usual price. 0 = it buys nothing.")
		_sell.value_changed.connect(func(_v): _show_rows("shop"))
		_endless = CheckBox.new()
		_endless.text = "Never runs out"
		_endless.focus_mode = Control.FOCUS_NONE
		_endless.tooltip_text = "Whatever is bought is still there for the next one."
		prices.add_child(_endless)
	var row := HFlowContainer.new()
	box.add_child(row)
	if p != "shop":
		_label(row, "How hard" if p == "fight" else "How much")
		_levels[p] = _option(row, [], "Sets the number beside it, from how strong the characters in this scene are. What it means is the game system's (data/encounters.json).")
		_levels[p].item_selected.connect(func(_i): _use_level(p))
		_budgets[p] = _spin(row, 0, "", "How strong all of them together may be. Type any number." if p == "fight" else "What all of it together may be worth. Type any number.")
	if p == "fight":
		_attitude = _option(row, ["Enemies", "Neutral", "Friendly"], "How they stand towards the players.")
	_label(row, "How many")
	_counts[p] = _spin(row, 8 if p == "shop" else 0, "", "How many different things the shop has." if p == "shop" else "0 = as fits.")
	_counts[p].min_value = 1 if p == "shop" else 0
	_button(row, "Suggest", suggest.bind(p), "Draws a new list from what is ticked. Again = another one.")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(split)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(left)
	var find := LineEdit.new()
	find.placeholder_text = "From: search"
	find.clear_button_enabled = true
	find.tooltip_text = "Shows only lists with this in their name."
	find.text_changed.connect(func(_t): _fill_sources(p))
	left.add_child(find)
	_finds[p] = find
	var tree := Tree.new()
	tree.hide_root = true
	tree.custom_minimum_size = Vector2(210, 130)
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.focus_mode = Control.FOCUS_NONE
	tree.tooltip_text = "Where it comes from: folders of the world, compendiums and roll tables in Foundry. Tick any number."
	tree.item_edited.connect(func(): _on_tick(p))
	left.add_child(tree)
	_lists[p] = tree
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 2.2
	split.add_child(right)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(330, 130)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(scroll)
	_rows[p] = VBoxContainer.new()
	_rows[p].size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows[p])
	var under := HFlowContainer.new()
	right.add_child(under)
	_button(under, "Add from Library", _add_picked.bind(p), "Adds the %s that is picked in the Library." % ("creature" if p == "fight" else "item"))
	_button(under, "Empty the list", func():
		drafts[p] = []
		_changed(p), "Takes everything out of this list.")
	_sums[p] = _label(right, "")
	_sums[p].autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sums[p].custom_minimum_size = Vector2(330, 0)


# ---------------- Opening ----------------

func open() -> void:
	if shop_id != "":
		drafts["shop"] = []  # (those were another shop's)
	shop_id = ""
	title = "Fill the scene"
	_begin()


# Selection > Shop...: a creature that is, or becomes, a shop.
func open_shop(id: String, who: String) -> void:
	shop_id = id
	_saving = ""
	title = "Shop: " + who
	drafts["shop"] = []
	_tabs.current_tab = 2
	_page = "shop"
	_begin()
	dm._send_here({"type": "shop-get", "id": id})


func renamed(was: String, now: String) -> void:
	if _scene == was:
		_scene = now


func _begin() -> void:
	if _scene != dm.loaded_scene:
		_scene = dm.loaded_scene
		placed = {}
		_new_spots()
	_note.text = "Asking Foundry ..."
	dm._send_here({"type": "fill-info"})
	_show()
	GameWindow.popup_kept(self, "gm.fill", Vector2i(760, 560))


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"fill-info":
			if msg.get("first", false):
				_coming = []
				party = msg.get("party", [])
				strength = float(msg.get("strength", 0))
				money = msg.get("money")
				levels = msg.get("levels", [])
			_coming.append_array(msg.get("sources", []))
			if not msg.get("last", false):
				return
			sources = _coming
			_load_ticks()
			_party.text = "No characters are in this scene: type how strong it should be." if party.is_empty() \
				else "In this scene: %s. Together %s strong." % [", ".join(PackedStringArray(party.map(func(o): return "%s (%s)" % [o["name"], _num(o["strength"])]))), _num(strength)]
			_party.tooltip_text = "How strong somebody is comes from the game system's rules module; without one it is their hit points."
			for p in _levels:
				var o: OptionButton = _levels[p]
				var was := o.selected
				o.clear()
				for l in levels:
					o.add_item(str(l["name"]))
				if not levels.is_empty():
					o.select(clampi(was if was >= 0 else 1, 0, levels.size() - 1))
					if was < 0 or float(_budgets[p].value) in [0.0, float(_from_level.get(p, -1.0))]:  # (a number typed by hand stays)
						_use_level(p)
			for p in PAGES:
				_fill_sources(p[0])
			_note.text = ""
			_show()
		"fill-list":
			var then = _asks.get(int(msg.get("ask", 0)))
			_asks.erase(int(msg.get("ask", 0)))
			if then is Callable:
				_note.text = str(msg.get("note", ""))
				then.call(msg.get("list", []))
		"fill-placed":
			if str(msg.get("scene", "")) != _scene:
				return
			var n: int = (msg.get("ids", []) as Array).size()
			var k: int = (msg.get("loot", []) as Array).size()
			placed["ids"] = msg.get("ids", [])
			placed["loot"] = msg.get("loot", [])
			placed["scene"] = _scene
			_note.text = "Placed: %s." % " and ".join(PackedStringArray(([_many(n, "creature")] if n > 0 else []) + ([_many(k, "thing that lies there", "things that lie there")] if k > 0 else [])))
			if n + k == 0:
				_note.text = "Nothing could be placed."
			for t in msg.get("troubles", []):
				_note.text += "\nNot placed: " + str(t)
			_show()
		"shop-stock":
			if str(msg.get("id", "")) != shop_id:
				return
			var s: Dictionary = msg.get("shop", {})
			_saving = ""
			_stocked = msg.get("stock", []).map(func(l): return l["id"])
			_open_box.button_pressed = bool(s.get("open", true))
			_sell.set_value_no_signal(roundf(float(s.get("sell", 1.0)) * 100.0))
			_buy.set_value_no_signal(roundf(float(s.get("buy", 0.5)) * 100.0))
			_endless.button_pressed = bool(s.get("endless", false))
			drafts["shop"] = msg.get("stock", []).map(func(l): return {"id": l["id"], "name": l["name"], "type": l.get("type", ""), "n": int(l["n"]), "was": int(l["n"]),
				"price": l.get("usual"), "ask": l.get("price")})
			if _note.text.begins_with("Saving"):
				_note.text = "Saved."
			_show()


func on_error(text: String) -> void:
	if visible and (not _asks.is_empty() or _note.text.ends_with("...")):
		_note.text = text
		_asks.clear()
		if placed.has("wait"):  # it wasn't placed: the lists come back
			drafts = placed["drafts"]
			shop_spot = placed["shop_spot"]
			placed = {}
		_show()


# ---------------- Where it comes from ----------------

func _of(p: String) -> String:
	return "Actor" if p == "fight" else "Item"


func _fill_sources(p: String) -> void:
	var tree: Tree = _lists[p]
	tree.clear()
	var root := tree.create_item()
	var heads := {}
	var words: String = _finds[p].text.strip_edges()
	for s in sources:
		if str(s["of"]) != "" and s["of"] != _of(p):
			continue
		if words != "" and not str(s["name"]).containsn(words):
			continue
		var kind := str(s["kind"])
		if not heads.has(kind):
			heads[kind] = tree.create_item(root)
			heads[kind].set_text(0, {"world": "World", "folder": "Folders", "compendium": "Compendiums", "table": "Roll tables", "built-in": "Built-in"}.get(kind, kind))
			heads[kind].set_selectable(0, false)
			heads[kind].set_custom_bg_color(0, Color(1, 1, 1, 0.07))
		var it := tree.create_item(heads[kind])
		it.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		it.set_editable(0, true)
		it.set_text(0, str(s["name"]))
		it.set_tooltip_text(0, str(s["name"]))
		it.set_metadata(0, s["id"])
		it.set_checked(0, ticked[p].has(s["id"]))


func _on_tick(p: String) -> void:
	var it: TreeItem = _lists[p].get_edited()
	if it.is_checked(0):
		ticked[p].append(it.get_metadata(0))
	else:
		ticked[p].erase(it.get_metadata(0))
	var f := FileAccess.open(SAVE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(ticked))


func _load_ticks() -> void:
	var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE)) if FileAccess.file_exists(SAVE) else null
	for p in ticked:
		if d is Dictionary and d.get(p) is Array:
			ticked[p] = d[p]
		# Never chosen, or for another world: everything the world itself has.
		if not _here(p).is_empty():
			continue
		for s in sources:
			if s["of"] == _of(p) and s["kind"] in ["world", "built-in"]:
				ticked[p].append(s["id"])


# The ticked ones that this world has.
func _here(p: String) -> Array:
	return sources.filter(func(s): return ticked[p].has(s["id"]) and (s["of"] == "" or s["of"] == _of(p))).map(func(s): return s["id"])


func _use_level(p: String) -> void:
	var i: int = _levels[p].selected
	if i >= 0 and i < levels.size():
		_budgets[p].value = float(levels[i].get(p, 0))
		_from_level[p] = _budgets[p].value


# ---------------- The lists ----------------

func _request(msg: Dictionary, then: Callable) -> void:
	_ask += 1
	_asks[_ask] = then
	msg["ask"] = _ask
	_note.text = "Asking Foundry ..."
	dm._send_here(msg)


func _drawn(p: String, budget: float, count: int, then: Callable) -> void:
	_request({"type": "fill-suggest", "what": p, "sources": _here(p), "budget": budget, "count": count, "size": party.size(), "money": money if money is Dictionary else null}, then)


func suggest(p: String) -> void:
	_drawn(p, _budgets[p].value if _budgets.has(p) else 0.0, int(_counts[p].value), func(list: Array):
		drafts[p] = list
		if p == "shop" and shop_id == "" and _name.text.strip_edges() == "":
			_name.text = "Shopkeeper"
		_changed(p))


func _add_picked(p: String) -> void:
	var e: Dictionary = dm.content.picked("enemies" if p == "fight" else "items")
	if e.is_empty() or str(e["id"]) == "":
		_note.text = "Pick one in the Library first (%s)." % ("Creatures" if p == "fight" else "Items")
		return
	_request({"type": "fill-one", "of": _of(p)}.merged({"kind": e["id"]} if e["src"] == "kind" else {"ref": {"src": e["src"], "id": e["id"]}}), func(list: Array):
		drafts[p].append_array(list)
		_changed(p))


# Another one in place of this.
func _other(p: String, e: Dictionary) -> void:
	_drawn(p, maxf(1.0, _value(p, e) * int(e["n"]) * (1.0 if p == "fight" else 1.2)), int(e["n"]) if p == "fight" else 1, func(list: Array):
		var i: int = drafts[p].find_custom(func(o): return is_same(o, e))
		list = list.filter(func(o): return not o.get("money", false))
		if i < 0 or list.is_empty():
			return
		drafts[p].remove_at(i)
		if e.has("who"):
			list[0]["who"] = e["who"]
		for k in range(list.size() - 1, -1, -1):
			drafts[p].insert(i, list[k])
		if e.has("spots"):
			list[0]["spots"] = e["spots"]
		_changed(p))


# What one of it counts: strength, or its price.
func _value(p: String, e: Dictionary) -> float:
	if e.get("money", false):
		return 1.0
	var v = e.get("strength" if p == "fight" else "price")
	return 0.0 if v == null else float(v)


func _changed(p: String) -> void:
	# What somebody carried who is no longer in the fight lies in the scene again.
	var kinds: Array = drafts["fight"]
	for e in drafts["treasure"]:
		var who = e.get("who", 0)
		if kinds.is_empty() or (who is Dictionary and not kinds.any(func(c): return is_same(c, who))):
			e["who"] = 0
	_give_spots()
	_show_rows(p)
	if p == "fight":
		_show_rows("treasure")  # (who can have it)
	_show()


func _show_rows(p: String) -> void:
	var box: VBoxContainer = _rows[p]
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	for e in drafts[p]:
		_row(box, p, e)
	if drafts[p].is_empty():
		var l := _label(box, "Nothing yet. Tick on the left where it should come from, then Suggest. Or pick something in the Library and add it.")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sum(p)


func _row(box: VBoxContainer, p: String, e: Dictionary) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	var cash: bool = e.get("money", false)
	var l := _label(row, str(e["name"]))
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 90
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.tooltip_text = "%s%s" % [e["name"], "" if cash else "\nStrength %s each" % _num(_value(p, e)) if p == "fight" else "\nNo price" if e.get("price") == null else "\nUsually %s each" % _num(e["price"])]
	if p == "fight":
		_label(row, _num(_value(p, e))).tooltip_text = "How strong one of them is."
	elif p == "treasure" and not cash and e.get("price") != null:
		_label(row, _num(e["price"]))
	var n := _spin(row, int(e["n"]), "", "How many.")
	n.min_value = 1
	n.prefix = "" if cash else "x"
	n.value_changed.connect(func(v: float):
		e["n"] = int(v)
		_give_spots()
		_sum(p)
		_show())
	if p == "shop":
		var price := _spin(row, 0, "", "The price of one%s. Typed here, it stays, whatever \"Sells at\" says." % (", in " + str(money["label"]) if money is Dictionary else ""))
		price.prefix = "for"
		price.set_value_no_signal(_asking(e))
		price.value_changed.connect(func(v: float): e["ask"] = v)
	if p == "treasure":
		var kinds: Array = drafts["fight"]
		var o := _option(row, LIES + kinds.map(func(c): return str(c["name"])), "Whether it lies in the scene, or one of the creatures of the fight carries it: players find it on the body.")
		o.set_item_disabled(1, kinds.is_empty())
		o.fit_to_longest_item = false
		o.custom_minimum_size.x = 130
		o.clip_text = true
		var who = e.get("who", 0)
		var at: int = kinds.find_custom(func(c): return is_same(c, who)) if who is Dictionary else -1
		o.select(at + LIES.size() if at >= 0 else int(e.get("who", 0)))
		o.item_selected.connect(func(i: int):
			e["who"] = i if i < LIES.size() else drafts["fight"][i - LIES.size()]
			_give_spots()
			_show())
	if not cash:
		_button(row, "Other", _other.bind(p, e), "Draws something else like it from what is ticked.")
	_button(row, "x", func():
		drafts[p] = drafts[p].filter(func(o): return not is_same(o, e))
		_changed(p), "Takes it out of the list.")


# What the shop asks for one: the GM's own price, else its share of the usual one.
func _asking(e: Dictionary) -> float:
	return float(e["ask"]) if e.get("ask") != null else ceilf(_value("shop", e) * _sell.value / 100.0)


func _sum(p: String) -> void:
	var all := 0.0
	var free := 0
	for e in drafts[p]:
		all += _value(p, e) * int(e["n"])
		free += int(p != "fight" and not e.get("money", false) and e.get("price") == null)
	var coins := " " + str(money["label"]) if money is Dictionary else ""
	match p:
		"fight":
			_sums[p].text = "Strength %s of %s" % [_num(all), _num(_budgets[p].value)]
		"treasure":
			_sums[p].text = "Worth %s of %s%s" % [_num(all), _num(_budgets[p].value), coins] + ("; %d without a price" % free if free > 0 else "")
		"shop":
			_sums[p].text = _many(drafts[p].size(), "different thing", "different things") + ("; %d without a usual price: type one, or they cost nothing" % free if free > 0 else "") \
				+ ("" if money is Dictionary else ". This game system doesn't say where characters keep their money, so nobody can buy.")


# What goes with the state of the lists.
func _show() -> void:
	var one := shop_id != ""
	for p in _bodies:
		_bodies[p].visible = p == _page
	_tabs.visible = not one
	_party.visible = not one
	_keeper.visible = not one
	_foot.visible = not one
	_save.visible = one
	_show_rows(_page)
	var parts: Array = []
	var n := 0
	for e in drafts["fight"]:
		n += int(e["n"])
	if n > 0:
		parts.append(_many(n, "creature"))
	if not drafts["treasure"].is_empty():
		parts.append(_many(drafts["treasure"].size(), "treasure"))
	if not one and not drafts["shop"].is_empty():
		parts.append("a shop")
	_place.text = "Place " + ", ".join(PackedStringArray(parts)) if not parts.is_empty() else "Place"
	_place.disabled = parts.is_empty()
	_back.disabled = placed.is_empty() or placed.has("wait")
	_draw_marks()


# ---------------- Where it goes ----------------

func _lies(e: Dictionary) -> bool:
	var who = e.get("who", 0)
	return who is int and who == 0


func _new_spots() -> void:
	for p in drafts:
		for e in drafts[p]:
			e.erase("spots")
	shop_spot = null
	_give_spots()
	_draw_marks()


# Everything that has no place yet gets a free one; the rest stays where it is.
func _give_spots() -> void:
	if dm == null or shop_id != "":
		return
	var free: Array = dm.free_cells(_where.selected == 1)
	var lv: float = dm.view.edit_level
	var all := func() -> Array:
		var out: Array = []
		for e in drafts["fight"] + drafts["treasure"]:
			out.append_array(e.get("spots", []))
		return out + ([shop_spot] if shop_spot != null else [])
	for v in all.call():
		free.erase(Vector2i(roundi(v.x), roundi(v.z)))
	# A fight doesn't begin right beside the characters, if there is room.
	var folk: Array = dm.others.values().map(func(o): return (o["node"] as Node3D).position)
	var away := free.filter(func(c): return folk.all(func(q): return Vector2(c.x - q.x, c.y - q.z).length() >= 5.0))
	if away.is_empty():
		away = free.duplicate()
	var next := func(from: Array, near) -> Variant:
		if free.is_empty():
			return null
		var best = null
		if near == null:
			best = from[randi() % from.size()] if not from.is_empty() else free[randi() % free.size()]
		else:
			var d := INF
			for c in from:
				var k := Vector2(c.x - near.x, c.y - near.z).length() + randf() * 1.5
				if k < d:
					d = k
					best = c
		if best == null:
			best = free[0]
		free.erase(best)
		away.erase(best)
		return Vector3(best.x, dm.floor_for(Vector2(best), lv), best.y)
	var heart = null
	for e in drafts["fight"]:
		if heart == null and not e.get("spots", []).is_empty():
			heart = e["spots"][0]
	for e in drafts["fight"]:
		var spots: Array = e.get_or_add("spots", [])
		spots.resize(mini(spots.size(), int(e["n"])))
		while spots.size() < int(e["n"]):
			var v = next.call(away, heart)
			if v == null:
				break
			spots.append(v)
			if heart == null:
				heart = v
	for e in drafts["treasure"]:
		if not _lies(e):
			e.erase("spots")
		elif e.get("spots", []).is_empty():
			var v = next.call(free, null)
			e["spots"] = [v] if v != null else []
	if drafts["shop"].is_empty():
		shop_spot = null
	elif shop_spot == null:
		shop_spot = next.call(free, null)


# The marks on the map: a disc and a name for each thing that would stand there.
func _draw_marks() -> void:
	if _marks != null:
		_marks.queue_free()
		_marks = null
	if dm == null or not visible or shop_id != "" or not is_inside_tree():
		return
	_marks = Node3D.new()
	dm.add_child(_marks)
	for m in _all_marks():
		var at: Vector3 = _at(m)
		var disc := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.35
		mesh.bottom_radius = 0.35
		mesh.height = 0.08
		disc.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(COLORS[m[0]], 0.8)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		disc.material_override = mat
		disc.position = _ground(at) + Vector3(0, 0.06, 0)
		_marks.add_child(disc)
		var l := Label3D.new()
		l.text = _name.text if m[0] == "shop" else str(m[1]["name"])
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.fixed_size = true
		l.pixel_size = 0.0011
		l.font_size = 26
		l.outline_size = 8
		l.modulate = COLORS[m[0]].lightened(0.4)
		l.position = disc.position + Vector3(0, 0.45, 0)
		_marks.add_child(l)


func _ground(at: Vector3) -> Vector3:
	return Vector3(at.x, dm.view.ground_at(Vector2(at.x, at.z), at.y), at.z)


# [[page, entry, number]]
func _all_marks() -> Array:
	var out: Array = []
	for p in ["fight", "treasure"]:
		for e in drafts[p]:
			for i in e.get("spots", []).size():
				out.append([p, e, i])
	if shop_spot != null:
		out.append(["shop", {}, 0])
	return out


func _at(m: Array) -> Vector3:
	return shop_spot if m[0] == "shop" else m[1]["spots"][m[2]]


# Marks are dragged on the map. True = the mouse was for one of them (dm_mode.gd _gm_input).
func map_input(event: InputEvent) -> bool:
	if not visible or shop_id != "" or not (event is InputEventMouse):
		_drag = null
		return false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not event.pressed:
			var was: bool = _drag != null
			_drag = null
			return was
		var best := 22.0
		for m in _all_marks():
			var at := _ground(_at(m)) + Vector3(0, 0.06, 0)
			if dm.camera.is_position_behind(at):
				continue
			var d: float = dm.camera.unproject_position(at).distance_to(event.position)
			if d < best:
				best = d
				_drag = m
		return _drag != null
	if event is InputEventMouseMotion and _drag != null:
		var q = dm._ground_point(event.position)
		if q != null:
			var to: Vector3 = dm._creature_spot(event.position, q)
			if _drag[0] == "shop":
				shop_spot = to
			else:
				_drag[1]["spots"][_drag[2]] = to
			_draw_marks()
		return true
	return false


# ---------------- Placing ----------------

func place() -> void:
	if not dm._can_edit_enemies(true):
		return
	if _scene != dm.loaded_scene:
		_scene = dm.loaded_scene
		_new_spots()
	var msg := {"type": "fill-place", "money": money if money is Dictionary else null, "creatures": [], "loot": [], "shops": []}
	var bodies := {}  # entry -> places in msg.creatures
	for e in drafts["fight"]:
		if e["spots"].size() < int(e["n"]):
			_note.text = "There aren't enough free places on this level for all of them."
			return
		bodies[e] = []
		for v in e["spots"]:
			bodies[e].append(msg["creatures"].size())
			var one := {"label": e["name"], "attitude": ["enemy", "neutral", "friendly"][maxi(_attitude.selected, 0)], "draw": true, "items": [], "money": 0}
			if e.has("kind"):
				one["type"] = e["kind"]
			else:
				one["ref"] = e["ref"]
				one["model"] = str(Avatar.MODEL_CHOICES.keys()[0])
			msg["creatures"].append(one.merged(_spot(v)))
	for e in drafts["treasure"]:
		var who = e.get("who", 0)
		if _lies(e):
			if e.get("spots", []).is_empty():
				_note.text = "There aren't enough free places on this level for all of it."
				return
			msg["loot"].append({"ref": e.get("ref"), "name": e["name"], "n": e["n"], "money": e.get("money", false), "look": "chest"}.merged(_spot(e["spots"][0])))
			continue
		var at: Array = bodies[who] if who is Dictionary else range(msg["creatures"].size())
		var c: Dictionary = msg["creatures"][at[randi() % at.size()]]
		if e.get("money", false):
			c["money"] += int(e["n"])
		else:
			c["items"].append({"ref": e.get("ref"), "name": e["name"], "n": e["n"]})
	if not drafts["shop"].is_empty():
		if shop_spot == null:
			_note.text = "There is no free place on this level for the shop."
			return
		msg["shops"].append({"name": _name.text.strip_edges(), "model": str(_model.get_selected_metadata()), "shop": _shop(), "stock": _stock()}.merged(_spot(shop_spot)))
	placed = {"wait": true, "drafts": drafts.duplicate(), "shop_spot": shop_spot}
	drafts = {"fight": [], "treasure": [], "shop": []}
	shop_spot = null
	_note.text = "Placing ..."
	dm._send_here(msg)
	_show()


func _spot(v: Vector3) -> Dictionary:
	return {"x": v.x, "z": v.z, "y": v.y, "rot": snappedf(randf_range(-PI, PI), 0.01)}


func take_back() -> void:
	if not placed.get("ids", []).is_empty():
		dm.send.call({"type": "enemy-delete", "ids": placed["ids"], "scene": placed["scene"]})
	for id in placed.get("loot", []):
		dm.send.call({"type": "loot-remove", "id": id, "scene": placed["scene"]})
	drafts = placed["drafts"]
	shop_spot = placed["shop_spot"]
	placed = {}
	_note.text = "Taken back. The lists are here again."
	_show()


func _shop() -> Dictionary:
	return {"open": _open_box.button_pressed, "sell": _sell.value / 100.0, "buy": _buy.value / 100.0, "endless": _endless.button_pressed}


func _stock() -> Array:
	return drafts["shop"].map(func(e):
		var out := {"name": e["name"], "n": e["n"], "price": e.get("ask")}
		if out["price"] == null and e.get("price") == null:
			out["price"] = 0  # it has no usual price
		for k in ["id", "ref", "was", "k"]:
			if e.has(k):
				out[k] = e[k]
		return out)


func _save_shop() -> void:
	# Pressed again before the answer came, it is the same save (fill.js stock): nothing is added twice.
	if _saving == "":
		_saving = "%d-%d" % [Time.get_ticks_usec(), randi()]
	for e in drafts["shop"]:
		if not e.has("k"):
			_row_count += 1
			e["k"] = _row_count
	_note.text = "Saving ..."
	dm._send_here({"type": "shop-set", "id": shop_id, "save": _saving, "shop": _shop(), "stock": _stock(),
		"gone": _stocked.filter(func(i): return not drafts["shop"].any(func(e): return e.get("id") == i))})


# ---------------- Small parts ----------------

static func _num(n) -> String:
	return str(int(n)) if float(n) == floorf(float(n)) else str(snappedf(float(n), 0.1))


static func _many(n: int, one: String, more := "") -> String:
	return "%d %s" % [n, one if n == 1 else more if more != "" else one + "s"]


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _option(parent: Node, texts: Array, tip: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.tooltip_text = tip
	for t in texts:
		o.add_item(t)
	parent.add_child(o)
	return o


# Any number from 0 up.
func _spin(parent: Node, value: float, suffix: String, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.max_value = 1000
	s.allow_greater = true
	s.value = value
	s.suffix = suffix
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	return s
