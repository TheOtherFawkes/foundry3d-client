extends "res://loot_window.gd"
# What somebody who plays clicked: its picture, what it is, what Foundry says about it, and everything their
# character can do with it. For characters, bodies, items, doors, objects, pictures, effects: whatever is there.
# What only the GM knows is never told: hidden doors, names that scripts use, creatures' names while they are hidden.
# This node also stands in for dm_mode.gd towards picker.gd, so that players' clicks are found by the same code
# as the GM's.

const Picker := preload("res://picker.gd")
const Card := preload("res://thing_card.gd")
const Sheet := preload("res://sheet.gd")
const WIDE := 300.0
const EVERY := 0.2             # seconds between looks at what can be done now

var main                       # main.gd
var picker                     # picker.gd
var card                       # thing_card.gd
var thing := {}                # what it shows: an entry as picker.gd gives them, {} = nothing
var door_key := ""             # ... a door by its place, as numbers change
var _type: Label
var _acts: HFlowContainer
var _shown := []               # the buttons there are now
var _more: MenuButton
var _left := 0.0

# What picker.gd asks dm_mode.gd for.
var view:
	get: return main.view
var camera:
	get: return main.camera
var enemies:
	get: return main.enemies
var others:
	get: return main.others
var active := false
var edit_mode := false


func setup(m) -> void:
	main = m
	send = m._send
	picker = Picker.new()
	picker.dm = self
	picker.for_player = true
	picker.skip = func(id, player: bool) -> bool: return main.possessing and id == (main.possess_owner if player else main.possess_id)
	add_child(picker)
	picker.set_process(false)  # (it shows nothing by itself)


func _ready() -> void:
	var box := _frame()
	title = _label(box, "")
	title.add_theme_font_size_override("font_size", 20)
	_type = _label(box, "")
	_type.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_type.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_type.custom_minimum_size.x = WIDE
	card = Card.new()
	card.send = func(msg: Dictionary): send.call(msg)
	box.add_child(card)
	_acts = HFlowContainer.new()
	box.add_child(_acts)
	status = _status(box)
	status.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	win = GameWindow.keep(panel, "player.thing", title, [])
	win.least = Vector2(WIDE + 24.0, 0)
	win.usual_place = _place


# At the right side, clear of a question for a roll.
func _place() -> Vector2:
	var wide := maxf(panel.size.x, win.least.x)  # (the keeper gives it no more room than there is beside its place)
	var x: float = panel.get_viewport_rect().size.x - wide - 16.0
	var ask: Control = main.roll_prompt.panel
	if ask.is_visible_in_tree() and ask.global_position.x > panel.get_viewport_rect().size.x / 2.0:
		x = minf(x, ask.global_position.x - wide - 12.0)
	return Vector2(maxf(x, 8.0), 64.0)


# ---------------- What is under the mouse ----------------

# The first thing there that can be seen, or {}.
func at(screen: Vector2) -> Dictionary:
	for r in picker.player_stack(screen):
		return r  # ({} = only things behind something)
	return {}


# The character there, walls or not, as a target key ("p:<user id>" or "e:<token id>"), or "".
func char_at(screen: Vector2) -> String:
	var who: Dictionary = picker.char_at(screen)
	return "" if who.is_empty() else "p:" + who["userId"] if who.has("userId") else "e:" + who["id"]


func show_thing(r: Dictionary) -> void:
	thing = r
	door_key = view.door_key(r["i"]) if r["t"] == "door" else ""
	status.text = ""
	visible = true
	_left = 0.0
	refresh()
	if visible:
		win.bring_back()


func show_char(key: String) -> void:
	show_thing({"t": "char", "i": key.substr(2), "p": key.begins_with("p:")})


func close() -> void:
	forget()


func forget() -> void:
	thing = {}
	visible = false
	if card != null:
		card.forget()


func on_message(msg: Dictionary) -> void:
	if visible:
		card.on_message(msg)


func _process(delta: float) -> void:
	if not visible:
		return
	_left -= delta
	if _left <= 0.0:
		refresh()


# ---------------- What it says ----------------

func refresh() -> void:
	_left = EVERY
	if thing.is_empty() or not main.joined or not main._playing() or main.load_state != "" or not _still():
		forget()
		return
	var me: Vector3 = main.token.position
	var name_text := ""
	var type := ""
	var facts: Array = []
	var about := {}
	var front = null
	var key := "%s:%s" % [thing["t"], door_key if door_key != "" else str(thing["i"])]
	var acts: Array = []  # [label, tooltip, what it does, possible now]
	var spot := _spot()
	match thing["t"]:
		"char":
			var target: String = ("p:" if thing["p"] else "e:") + str(thing["i"])
			var o: Dictionary = main._target_entry(target)
			var node: Node3D = o["node"]
			var dark: bool = main._in_the_dark(target)
			front = -node.global_basis.z
			name_text = "Somebody in the dark" if dark else str(o.get("name", "?"))
			var dead: bool = o["dead"] if not thing["p"] else str(o.get("down", "")) == "dead"
			type = "Player's character" if thing["p"] else "Creature"
			if dead:
				type += ", dead"
			elif thing["p"] and str(o.get("down", "")) != "":
				type += ", down"
			key += str(hash(node.get("last_look")), node.get("model") != null, dead, name_text)
			if not dark:
				about = {"userId" if thing["p"] else "id": str(thing["i"])}
			acts = _char_acts(target, o, dead)
		"laid":
			var l := _laid()
			var n := int(l.get("count", 1))
			name_text = str(l.get("name", "?")) + (" (x%d)" % n if n > 1 else "")
			type = "Item"
			if l.has("lt"):
				facts.append("Gives light." if int(l.get("lit", 0)) == 1 else "Could give light, but is out.")
			about = {"laid": str(thing["i"])}
			key += str(l.get("look", ""))
			var near: bool = main.placing.far(me, spot) <= main.place_reach
			acts = [["Take", "Your character takes it.", func(): send.call({"type": "loot-take", "id": str(thing["i"]), "y": view.laid_y(_laid())}), near],
				["Move it", "Moves, turns or tips it with the arrows.", func(): main.placing.move(str(thing["i"])), near]]
			if l.has("lt"):
				var lit := int(l.get("lit", 0)) == 1
				acts.append(["Put out" if lit else "Light it", "For everyone.", func(): send.call({"type": "loot-lit", "id": str(thing["i"]), "lit": not lit}), near])
		_:
			var what: Dictionary = Card.for_players(view, thing)
			name_text = what["name"]
			type = what["type"]
			facts = Card.facts_of(view, thing, false)
			if thing["t"] == "door" and view.door_info[thing["i"]]["k"] != "gap":
				var open: bool = view.door_open.has(door_key)
				key += str(open)
				var there: bool = view.usable_doors_near(Vector2(me.x, me.z), 1.6, me.y).has(thing["i"])
				acts = [["Close" if open else "Open", "", func(): send.call({"type": "door-use", "key": door_key}), there]]
	facts.append("%.1f m from you" % (me.distance_to(spot) * Card.SQUARE))
	if title.text != name_text:
		title.text = name_text
	if _type.text != type:
		_type.text = type
	_type.visible = type != ""
	var lines: PackedVector3Array = picker.outline(thing)
	if lines.is_empty() or about.is_empty() and thing["t"] == "char":
		card.show_words(facts)
	else:
		var box := AABB(lines[0], Vector3.ZERO)
		for q in lines:
			box = box.expand(q)
		card.show_thing(key, view, box, camera, front, facts, about)
	_show_acts(acts)
	var words := ""
	if acts.any(func(a): return not a[3]):
		words = "Come closer for what is grey."
	if not acts.is_empty() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		words += ("\n" if words != "" else "") + main.InputActions.key_text("free_mouse") + " frees the mouse for the buttons."
	if status.text != words:
		status.text = words
	status.visible = words != ""


func _char_acts(key: String, o: Dictionary, dead: bool) -> Array:
	var acts: Array = []
	var me: Vector3 = main.token.position
	var to: Vector3 = (o["node"] as Node3D).position
	var flat := Vector2(to.x - me.x, to.z - me.z).length()
	var level := absf(to.y - me.y) <= 1.0
	var id := key.substr(2)
	var entry: Dictionary = o.get("entry", {})
	var clear: bool = level and not view.blocks_line(me, to)
	if dead:
		acts.append(["Search", "What the body carries, to take.", func(): main.loot_window.look(main.target_of(key)), level and flat <= main.BODY_REACH])
	else:
		if key.begins_with("e:") and int(entry.get("sh", 0)) == 1:
			acts.append(["See what they sell", "Buy and sell.", func(): main.shop_window.enter(id), clear and flat <= main.SHOP_REACH])
		if key.begins_with("p:") and str(o.get("down", "")) == "" or key.begins_with("e:") and int(entry.get("tr", 0)) == 1:
			acts.append(["Trade", "Asks them to trade or to take a gift.", func(): main.trade_window.ask(main.target_of(key)), clear and flat <= main.BODY_REACH])
	for does in main.riding.all_does():
		if does[1] == id:
			acts.append([str(main.riding.words(does)).capitalize(), "", func(): main.riding.use(does), true])
	var mine: bool = main.my_targets.has(key)
	acts.append(["Let go as target" if mine else "Make it the target", "What you do next is done to the target.", func():
		main._pick_target(key, mine)
		refresh(), true])
	if main.can_attack:
		for a in main.sheet.actions:
			if str(a["action"].get("kind", "")) == "attack":
				var w := _weapon(str(a["action"].get("itemId", "")))
				acts.append(["Attack" + (": " + w if w != "" else ""), "", func(): _do(key, a["action"]), true])
	return acts


# The name of one of our weapons, "" = not known.
func _weapon(item_id: String) -> String:
	for w in main.sheet.data.get("weapons", []):
		if str(w.get("id", "")) == item_id:
			return str(w.get("name", ""))
	return str(main.sheet.data["unarmed"].get("name", "")) if item_id == "" and main.sheet.data.get("unarmed") is Dictionary else ""


# One of our sheet's buttons, on this one.
func _do(key: String, action: Dictionary) -> void:
	if main.my_targets != [key]:
		main.my_targets = [key]
		main._label_targets()
		main.followers.on_picked()
	main._run_action(action)


func _show_acts(acts: Array) -> void:
	var who := ""
	if thing["t"] == "char":
		who = ("p:" if thing["p"] else "e:") + str(thing["i"])
	var use: Array = main.sheet.actions.filter(func(a): return str(a["action"].get("kind", "")) in main.use_kinds) if who != "" else []
	var now := [thing, acts.map(func(a): return [a[0], a[3]]), use.map(func(a): return a["label"])]
	if now == _shown:
		return
	_shown = now.duplicate(true)
	for c in _acts.get_children():
		_acts.remove_child(c)
		c.queue_free()
	for a in acts:
		var b := _button(_acts, a[0], a[2])
		b.tooltip_text = a[1] if a[3] else "Come closer."
		b.disabled = not a[3]
	if use.is_empty():
		return
	var m := MenuButton.new()
	m.text = "Use on it..."
	m.flat = false
	m.focus_mode = Control.FOCUS_NONE
	m.tooltip_text = "Everything of your character that works on somebody."
	for a in use:
		m.get_popup().add_item(str(a["label"]))
	m.get_popup().index_pressed.connect(func(i: int): _do(who, use[i]["action"]))
	_acts.add_child(m)


# ---------------- Where it is ----------------

func _laid() -> Dictionary:
	for l in main.loot:
		if l is Dictionary and str(l.get("id", "")) == str(thing["i"]):
			return l
	return {}


# Whether it is still there. (A door's number may be another one by now.)
func _still() -> bool:
	match thing["t"]:
		"char":
			return main._target_entry(("p:" if thing["p"] else "e:") + str(thing["i"])) != null
		"laid":
			return not _laid().is_empty() and view.props.has(view.laid.get(thing["i"], -1))
		"door":
			for i in view.doors.size():
				if view.door_key(i) == door_key:
					thing["i"] = i
					return not secret(thing)
			return false
		"prop":
			return view.props.has(thing["i"])
		"effect":
			return view.effects.has(thing["i"])
		"window":
			return thing["i"] < view.windows.size()
		"sticker":
			return thing["i"] < view.stickers.size()
	return false


# A hidden door that is shut: to players it is a wall.
func secret(r: Dictionary) -> bool:
	return r["t"] == "door" and view.door_info[r["i"]]["k"] == "hidden" and not view.door_open.has(view.door_key(r["i"]))


func _spot() -> Vector3:
	match thing["t"]:
		"char":
			return (main._target_entry(("p:" if thing["p"] else "e:") + str(thing["i"]))["node"] as Node3D).position
		"laid":
			var o: Dictionary = view.props[view.laid[thing["i"]]]
			return (o["node"] as Node3D).position if o.get("node") != null else Vector3(float(_laid()["x"]), float(view.laid_y(_laid())), float(_laid()["z"]))
	var lines: PackedVector3Array = picker.outline(thing)
	if lines.is_empty():
		return main.token.position
	var box := AABB(lines[0], Vector3.ZERO)
	for q in lines:
		box = box.expand(q)
	var mid := box.get_center()
	return Vector3(mid.x, box.position.y, mid.z)
