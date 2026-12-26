extends RefCounted
# Play mode's half of the Library, and the settings of Play mode's two adding tools:
# creatures (the game's own kinds, and everything in the world and the compendiums)
# and items, without leaving Godot. The list picks what the Creature or Item tool
# (dm_mode.gd gm_tool "place" / "item") puts on the map; their settings are in the
# Tool settings window. The rules bot does the Foundry side (content-list,
# item-create, item-give, loot-place, enemy-place with a ref), so another backend
# could answer the same messages.

const Avatar := preload("res://avatar.gd")
const Props := preload("res://props.gd")
const LookKind := preload("res://look_kind.gd")
const LightBox := preload("res://item_light_box.gd")
const LookBox := preload("res://item_look_box.gd")
const ObjectFigure := preload("res://object_figure.gd")
const SOURCES := [["Everything", "all"], ["Built-in", "kinds"], ["World", "world"], ["Compendiums", "packs"]]

var send: Callable             # set by dm_mode
var others: Dictionary         # set by dm_mode: user id -> {name, ...}
var on_picked: Callable        # set by dm_mode: ("place" or "item") something was picked in the list
var on_status: Callable        # set by dm_mode: a message for the bottom line
var open_npc: Callable         # set by dm_mode: opens "New creature..."
var open_fill: Callable        # set by dm_mode: opens "Fill the scene..."
var kind := "enemies"          # "items" or "enemies"
var kinds: Array = []          # the game's own creature kinds [{id, name}], from the rules bot
var results: Array = []        # what the list shows: [{src, id, name, type}]; src "kind" = one of `kinds` (id "" = random)
var item_types: Array = []
var loot: Array = []           # set by main: items lying in the shown scene [{id, name, x, z, y, ...}]

var _found: Array = []         # the rules bot's last answer, as results
var _asked := 0                # counts questions to Foundry and answers
var _had := {}                 # kind -> that answer, for when the other tool is used again
var _packs := {}               # compendium id -> its name, for the list that is coming in
var _unread: Array = []        # compendiums that Foundry could not read
var _more := ""                # what to say when it has more than it sent
var _picks := {"items": {}, "enemies": {}}  # the picked entry of each
var _items_button: Button
var _enemies_button: Button
var _search: LineEdit
var _source: OptionButton
var _list: ItemList
var _status: Label
var _new_creature: Button
var _new_item: Button
var _form: VBoxContainer
var _creature_now: Label
var _item_now: Label
var _player: OptionButton
var _player_ids: Array = []
var _count: SpinBox
var weight_box                 # how far it can be thrown (item_weight_box.gd)
var light_box                  # the light of the picked item (item_light_box.gd)
var look_box                   # what a laid item looks like (item_look_box.gd)
var place_surface: Callable    # opens that window (dm_mode.gd): kind ->
var browse: Callable           # set by dm_mode: the picture browser
var _kind: LookKind
var _model: OptionButton
var _model_row: Control
var _random: CheckBox          # new ones draw from their kind's list of looks
var _looks_button: Button
var _looks := {}               # the picked kind's list: {who, n}
var open_looks: Callable       # set by dm_mode: opens the window with a kind's looks (looks_window.gd)
var _attitude: OptionButton
var _dress: CheckBox
var _new_name: LineEdit
var _new_type: OptionButton
var _new_desc: TextEdit


# The Library part.
func build(box: VBoxContainer) -> void:
	var row := HFlowContainer.new()
	box.add_child(row)
	var group := ButtonGroup.new()
	_enemies_button = _toggle(row, "Creatures", group, func(): _set_kind("enemies"))
	_enemies_button.tooltip_text = "Creatures and characters to put on the map."
	_items_button = _toggle(row, "Items", group, func(): _set_kind("items"))
	_items_button.tooltip_text = "Items to lay in the scene or give to a player."
	_enemies_button.button_pressed = true
	_source = OptionButton.new()
	_source.focus_mode = Control.FOCUS_NONE
	_source.tooltip_text = "Where to look. Built-in: the creature kinds that come with the game."
	for s in SOURCES:
		_source.add_item(s[0])
	_source.item_selected.connect(func(_i): refresh())
	row.add_child(_source)

	row = HFlowContainer.new()
	box.add_child(row)
	_search = LineEdit.new()
	_search.placeholder_text = "Search by name, Enter"
	_search.tooltip_text = "Part of the name; Enter searches."
	_search.clear_button_enabled = true
	_search.custom_minimum_size = Vector2(170, 0)
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_submitted.connect(func(_t): refresh())
	row.add_child(_search)
	_button(row, "Search", refresh).tooltip_text = "Asks Foundry again."

	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(200, 160)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.focus_mode = Control.FOCUS_NONE
	_list.allow_reselect = true
	_list.tooltip_text = "Click one to use it with the Creature or Item tool."
	_list.item_selected.connect(func(i: int):
		_picks[kind] = results[i]
		_show_picks()
		on_picked.call("item" if kind == "items" else "place"))
	box.add_child(_list)
	_status = _label(box, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_button(box, "Fill the scene...", func(): open_fill.call()).tooltip_text = "Suggests a fight, treasure or a shop that suits the characters here, drawn from Foundry's creatures, items, compendiums and roll tables. You change it as you like before anything is placed."
	_new_creature = _button(box, "New creature...", func(): open_npc.call())
	_new_creature.tooltip_text = "Make a character of your own: name, type, attitude, model; then click the map to place it and dress it."
	_new_item = _button(box, "New item...", func(): _form.visible = _new_item.button_pressed)
	_new_item.toggle_mode = true
	_new_item.tooltip_text = "Make an item of your own in Foundry (folder 3D Items)."
	_form = VBoxContainer.new()
	box.add_child(_form)
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "Name"
	_new_name.tooltip_text = "The new item's name."
	_form.add_child(_new_name)
	_new_type = OptionButton.new()
	_new_type.focus_mode = Control.FOCUS_NONE
	_new_type.tooltip_text = "The new item's type, as the game system has them."
	_form.add_child(_new_type)
	_new_desc = TextEdit.new()
	_new_desc.placeholder_text = "Description (optional)"
	_new_desc.tooltip_text = "The new item's description."
	_new_desc.custom_minimum_size = Vector2(0, 60)
	_form.add_child(_new_desc)
	var make := _button(_form, "Create in Foundry", _create)
	make.tooltip_text = "Makes it, and shows it in the list."
	_new_desc.set_meta("submit_button", make)
	_show_kind()


# The Creature tool's settings.
func build_creature_tool(box: VBoxContainer) -> void:
	_creature_now = _label(box, "")
	_creature_now.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var looks_row := HFlowContainer.new()
	box.add_child(looks_row)
	_random = CheckBox.new()
	_random.focus_mode = Control.FOCUS_NONE
	_random.tooltip_text = "Each one you place draws its look from this creature's list and keeps it. Off: they get the look chosen below."
	_random.toggled.connect(func(_on): _show_look())
	looks_row.add_child(_random)
	_looks_button = _button(looks_row, "Its looks...", func(): open_looks.call(_looks_who(), str(_picks["enemies"]["name"])))
	_looks_button.tooltip_text = "How tall this kind is and how it stands, and any number of looks for it: models, objects and pictures, and how often each comes up. Scripts (SPAWN) draw from it too."
	_kind = LookKind.new()
	box.add_child(_kind)
	_model = OptionButton.new()
	_model.focus_mode = Control.FOCUS_NONE
	_model.fit_to_longest_item = false
	_model.clip_text = true
	_model.custom_minimum_size = Vector2(160, 0)
	_model.tooltip_text = "Which 3D model. The usual one: a built-in kind's own; the first skeleton for the others."
	_model.add_item("The usual one")
	_model.set_item_metadata(0, "")
	_model_row = _row(box, "Model")
	fill_models(_model, _kind, _model_row)
	_attitude = OptionButton.new()
	_attitude.focus_mode = Control.FOCUS_NONE
	for a in ["Enemy", "Neutral", "Friendly"]:
		_attitude.add_item(a)
	_attitude.tooltip_text = "How the placed creature stands towards the players (its token's disposition in Foundry)."
	_row(box, "Attitude").add_child(_attitude)
	_dress = CheckBox.new()
	_dress.text = "Change its look after placing"
	_dress.tooltip_text = "Opens the character editor on each creature you place with a click: what it looks like, outfit, colours, size."
	_dress.focus_mode = Control.FOCUS_NONE
	box.add_child(_dress)
	_show_picks()


# The figures that come with the game, in a list that shows for 3D models (dm_npc.gd too).
static func fill_models(list: OptionButton, kinds: LookKind, row: Control) -> void:
	for id in Avatar.MODEL_CHOICES:
		if id != LookKind.FLAT:
			list.add_item(str(Avatar.MODEL_CHOICES[id][0]))
			list.set_item_metadata(list.item_count - 1, id)
	row.add_child(list)
	kinds.changed.connect(func(): row.visible = kinds.kind == LookKind.MODEL)


# What is chosen there, as enemy-place takes it.
static func chosen(list: OptionButton, kinds: LookKind) -> String:
	match kinds.kind:
		LookKind.FLAT:
			return "flat" if kinds.picture == "" else "flat:" + kinds.picture
		LookKind.OBJECT:
			return kinds.object
	return str(list.get_item_metadata(maxi(list.selected, 0)))


# The model as enemy-place takes it: an object comes with the look it was made to fit with.
static func with_model(entry: Dictionary, model: String) -> Dictionary:
	if model.begins_with("flat:"):  # a picture of its own instead of the avatar
		entry["model"] = "flat"
		entry["look"] = {"v": 1, "flat": 1, "pic": model.substr(5)}
		return entry
	if model != "":
		entry["model"] = model
	if Avatar.ObjectFigure.is_object(model) and not Avatar.MODEL_CHOICES.has(model):
		entry["look"] = Avatar.ObjectFigure.look_for(model)
	return entry


# The Item tool's settings.
func build_item_tool(box: VBoxContainer) -> void:
	_item_now = _label(box, "")
	_item_now.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	look_box = LookBox.new()
	look_box.send = func(m: Dictionary): send.call(m)
	look_box.browse = func(what, title, now, done): browse.call(what, title, now, done)
	box.add_child(look_box)
	_button(box, "Place surface...", func(): place_surface.call(look_box.look)).tooltip_text = "Sets how things that look like this lie on floors, walls and ceilings: click the side that goes on the surface, or turn it by hand. It counts for every one placed from then on."
	light_box = LightBox.new()
	light_box.send = func(m: Dictionary): send.call(m)
	box.add_child(light_box)
	weight_box = preload("res://item_weight_box.gd").new()
	weight_box.send = func(m: Dictionary): send.call(m)
	box.add_child(weight_box)
	_count = SpinBox.new()
	_count.min_value = 1
	_count.allow_greater = true
	_count.prefix = "x"
	_count.tooltip_text = "How many: laid in one spot, or given."
	_count.get_line_edit().focus_mode = Control.FOCUS_CLICK
	_row(box, "Count").add_child(_count)
	_player = OptionButton.new()
	_player.focus_mode = Control.FOCUS_NONE
	_player.custom_minimum_size = Vector2(110, 0)
	_player.tooltip_text = "Who gets it."
	_player.button_down.connect(refresh_players)
	var row := _row(box, "Give to")
	row.add_child(_player)
	_button(row, "Give", _give).tooltip_text = "Puts the item straight into that character's equipment."
	_show_picks()


func _set_kind(k: String) -> void:
	kind = k
	_found = _had.get(kind, [])  # what it was last time, until Foundry has answered
	_show_kind()
	_fill()
	refresh()


func _show_kind() -> void:
	_new_creature.visible = kind == "enemies"
	_new_item.visible = kind == "items"
	_form.visible = kind == "items" and _new_item.button_pressed


# The Creature or Item tool was picked: the list shows what it places.
func show_for(tool: String) -> void:
	var k := "items" if tool == "item" else "enemies"
	if k != kind:
		(_items_button if k == "items" else _enemies_button).button_pressed = true
		_set_kind(k)


func refresh() -> void:
	refresh_players()
	var where: String = SOURCES[maxi(_source.selected, 0)][1]
	if where == "kinds":
		_found = []
		_more = ""
		_fill()
	elif send.is_valid():
		send.call({"type": "content-list", "kind": kind, "query": _search.text.strip_edges(), "source": where})
		_asked += 1
		var nth := _asked
		_status.get_tree().create_timer(0.7).timeout.connect(func():  # (it usually answers at once: no text that only flashes)
			if nth == _asked:
				_status.text = "Asking Foundry...")


# Fills the player list from who is in the game now.
func refresh_players() -> void:
	var keep: String = _player_ids[_player.selected] if _player.selected >= 0 and _player.selected < _player_ids.size() else ""
	_player.clear()
	_player_ids = []
	for id in others:
		_player_ids.append(id)
		_player.add_item(str(others[id].get("name", "?")))
	var i := _player_ids.find(keep)
	if i >= 0:
		_player.select(i)


func set_kinds(list: Array) -> void:
	kinds = list
	if _picks["enemies"].is_empty() and not kinds.is_empty():
		_picks["enemies"] = {"src": "kind", "id": kinds[0]["id"], "name": kinds[0]["name"], "type": ""}
		_show_picks()
	_fill()


# The list: the game's own creature kinds, then what Foundry has.
func _fill() -> void:
	results = []
	_list.clear()
	if kind == "enemies" and SOURCES[maxi(_source.selected, 0)][1] in ["all", "kinds"]:
		var words := _search.text.strip_edges()
		for k in kinds:
			if words == "" or str(k["name"]).containsn(words):
				_add({"src": "kind", "id": k["id"], "name": k["name"], "type": ""}, "built-in")
		if not results.is_empty() and words == "":
			_add({"src": "kind", "id": "", "name": "Any of these", "type": ""}, "a random built-in one each time")
	for e in _found:
		_add(e["entry"], e["where"])
	_status.text = ("Nothing found. " if results.is_empty() and _had.has(kind) else "") + _more


func _add(entry: Dictionary, where: String) -> void:
	results.append(entry)
	var i := _list.add_item("%s  (%s)" % [entry["name"], where])
	var now: Dictionary = _picks[kind]
	if not now.is_empty() and now["src"] == entry["src"] and now["id"] == entry["id"]:
		_list.select(i)


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"content-list":
			if str(msg.get("kind", "")) != kind:
				return
			if msg.get("first", true):  # (a long list comes in parts)
				_found = []
				_packs = msg["packs"] if msg.get("packs") is Dictionary else {}
				_unread = msg["unread"] if msg.get("unread") is Array else []
			for e in msg.get("list", []):
				if not (e is Dictionary):
					continue
				var src := str(e.get("src", ""))
				var where := "world" if src == "world" else str(_packs.get(src, src))
				_found.append({"entry": {"src": src, "id": str(e.get("id", "")), "name": str(e.get("name", "?")), "type": str(e.get("type", ""))},
						"where": "%s, %s" % [e.get("type", ""), where]})
			if msg.get("last", true):
				_asked += 1
				_had[kind] = _found
				_more = "" if _unread.is_empty() else "Foundry couldn't read: " + ", ".join(PackedStringArray(_unread))
				_fill()
			if kind == "items" and msg.get("itemTypes") is Array and not msg["itemTypes"].is_empty():
				item_types = msg["itemTypes"]
				var keep := _new_type.selected
				_new_type.clear()
				for t in item_types:
					_new_type.add_item(str(t).capitalize())
				_new_type.select(clampi(keep, 0, item_types.size() - 1))
		"content-created":
			var it = msg.get("item", {})
			if it is Dictionary:
				_say("Made '%s' in Foundry (folder 3D Items)." % it.get("name", ""))
				_new_name.text = ""
				_new_desc.text = ""
				_search.text = str(it.get("name", ""))
				refresh()
		"content-result":
			_say(str(msg.get("text", "")))


# The picked entry of the tool in use, or {}.
func picked(of := "") -> Dictionary:
	return _picks[of if of != "" else kind]


func _show_picks() -> void:
	if _creature_now != null:
		var c: Dictionary = _picks["enemies"]
		if _looks.is_empty() or JSON.stringify(_looks["who"]) != JSON.stringify(_looks_who()):
			_looks = {"who": _looks_who(), "n": 0}
			_random.set_pressed_no_signal(true)
			ask_looks()
		_show_look()
		_creature_now.text = "Pick a creature in the Library." if c.is_empty() else "Places: " + str(c["name"])
	if _item_now != null:
		var it: Dictionary = _picks["items"]
		_item_now.text = "Pick an item in the Library." if it.is_empty() else "Item: " + str(it["name"])
		look_box.show_item({} if it.is_empty() else {"ref": {"src": it["src"], "id": it["id"]}})
		light_box.show_item({} if it.is_empty() else {"ref": {"src": it["src"], "id": it["id"]}})
		weight_box.show_item({} if it.is_empty() else {"ref": {"src": it["src"], "id": it["id"]}})


# What enemy-place needs for the picked creature (dm_mode adds where), or {}.
func creature() -> Dictionary:
	var e := picked("enemies")
	if e.is_empty():
		return {}
	var out := {"attitude": ["enemy", "neutral", "friendly"][clampi(_attitude.selected, 0, 2)]}
	var any: bool = e["src"] == "kind" and e["id"] == ""
	if _draws() or any:
		out["draw"] = true  # (any of the built-in ones: those that have a list draw from it)
	var model := chosen(_model, _kind) if not _draws() else ""
	if e["src"] == "kind":
		if kinds.is_empty():
			return {}
		out["type"] = e["id"] if e["id"] != "" else str(kinds[randi() % kinds.size()]["id"])
	else:
		out["ref"] = {"src": e["src"], "id": e["id"]}
		if model == "":
			model = str(Avatar.MODEL_CHOICES.keys()[0])
	return with_model(out, model)


# Object is chosen for the look, but not which.
func look_missing() -> bool:
	return _kind.missing() and not _draws()


# ---------------- The kind's own list of looks (looks_window.gd) ----------------

# The picked creature as the rules bot takes it there; {} = none, or any of the built-in ones.
func _looks_who() -> Dictionary:
	var e: Dictionary = _picks["enemies"]
	if e.is_empty() or e["id"] == "":
		return {}
	return {"type": e["id"]} if e["src"] == "kind" else {"ref": {"src": e["src"], "id": e["id"]}}


func ask_looks() -> void:
	if send.is_valid() and not _looks_who().is_empty():
		send.call({"type": "looks-get", "who": _looks_who()})


# The rules bot's message "looks": how many there are.
func on_looks(msg: Dictionary) -> void:
	if (msg.get("who") as Dictionary).has("id"):
		ask_looks()  # (changed for a placed one: perhaps the same kind)
		return
	if _looks.is_empty() or JSON.stringify(msg.get("who")) != JSON.stringify(_looks["who"]):
		return
	if msg.get("first", false):
		_looks["n"] = 0
	_looks["n"] += (msg.get("list", []) as Array).size()
	_show_look()


func _draws() -> bool:
	return int(_looks.get("n", 0)) > 0 and _random.button_pressed


func _show_look() -> void:
	var n := int(_looks.get("n", 0))
	_random.visible = n > 0
	_random.text = "Random look (%d in its list)" % n if n != 1 else "The look saved for its kind"
	_looks_button.disabled = _looks_who().is_empty()
	_kind.visible = not _draws()
	_model_row.visible = not _draws() and _kind.kind == LookKind.MODEL


func dress() -> bool:
	return _dress.button_pressed


# The Item tool's map click: the message to send, or {} (dm_mode sends it).
func item_message(at: Dictionary) -> Dictionary:
	var e := picked("items")
	if e.is_empty():
		_say("Pick an item in the Library first.")
		return {}
	_say("Laid '%s' in the scene." % e["name"])
	return {"type": "loot-place", "ref": {"src": e["src"], "id": e["id"]}, "name": e["name"], "count": int(_count.value),
			"look": look_box.look, "act": look_box.act, "own": look_box.own}.merged(at)


func look_kind() -> String:
	return look_box.look


func _say(text: String) -> void:
	on_status.call(text)


func _give() -> void:
	refresh_players()
	var e := picked("items")
	if e.is_empty():
		_say("Pick an item in the Library first.")
		return
	if _player.selected < 0 or _player.selected >= _player_ids.size():
		_say("No player is in the game.")
		return
	send.call({"type": "item-give", "userId": _player_ids[_player.selected], "ref": {"src": e["src"], "id": e["id"]},
			"count": int(_count.value)})


func _create() -> void:
	var n := _new_name.text.strip_edges()
	if n == "":
		_say("Give the new item a name.")
		return
	if _new_type.selected < 0 or _new_type.selected >= item_types.size():
		_say("Foundry hasn't listed its item types yet. Press Search, then try again.")
		return
	send.call({"type": "item-create", "name": n, "itemType": str(item_types[_new_type.selected]), "description": _new_desc.text})


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _row(parent: Control, text: String) -> HFlowContainer:
	var r := HFlowContainer.new()
	parent.add_child(r)
	_label(r, text)
	return r


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _toggle(parent: Control, text: String, group: ButtonGroup, cb: Callable) -> Button:
	var b := _button(parent, text, cb)
	b.toggle_mode = true
	b.button_group = group
	return b
