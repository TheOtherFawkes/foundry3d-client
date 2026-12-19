extends RefCounted
# The DM's content browser ("Content" panel, Play mode): the game system's items
# and creatures, from the world and every compendium, without leaving Godot.
#
# Items: give one to a player, lay it in the shown scene (players take it with
# E), or make a new one. Creatures: pick a 3D model, press "Place", then click
# the map. The rules bot does the Foundry side (content-list, item-create,
# item-give, loot-place, enemy-place with a ref), so another backend could
# answer the same messages.

const Avatar := preload("res://avatar.gd")
const Props := preload("res://props.gd")
const LOOKS := ["chest", "crate", "barrel", "coffin", "altar", "table", "rock"]

var send: Callable             # set by dm_mode
var others: Dictionary         # set by dm_mode: user id -> {name, ...}
var panel: PanelContainer
var kind := "items"            # "items" or "enemies"
var results: Array = []        # [{src, id, name, type}]
var item_types: Array = []
var armed := ""                # "enemy", "loot" or "remove": what the next map click does
var loot: Array = []           # set by main: items lying in the shown scene [{id, name, x, z, y, ...}]
var level := 0.0               # set by dm_mode: the level being edited
var on_armed: Callable         # set by dm_mode: the next map click is about to place

var _items_button: Button
var _enemies_button: Button
var _search: LineEdit
var _source: OptionButton
var _list: ItemList
var _status: Label
var _item_box: VBoxContainer
var _enemy_box: VBoxContainer
var _player: OptionButton
var _player_ids: Array = []
var _count: SpinBox
var _look: OptionButton
var _model: OptionButton
var _new_name: LineEdit
var _new_type: OptionButton
var _new_desc: TextEdit
var _npc_name: LineEdit
var _npc_type: OptionButton
var _npc_attitude: OptionButton
var npc_types: Array = []      # [{id, label}] from the bot's char-options
var _note := ""                # shown after the next search result


func build(parent: Node) -> void:
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	_label(box, "FOUNDRY CONTENT")

	var row := HBoxContainer.new()
	box.add_child(row)
	var group := ButtonGroup.new()
	_items_button = _toggle(row, "Items", group, func(): _set_kind("items"))
	_enemies_button = _toggle(row, "Creatures", group, func(): _set_kind("enemies"))
	_items_button.button_pressed = true

	row = HBoxContainer.new()
	box.add_child(row)
	_search = LineEdit.new()
	_search.placeholder_text = "Search by name"
	_search.custom_minimum_size = Vector2(170, 0)
	_search.text_submitted.connect(func(_t): refresh())
	row.add_child(_search)
	_source = OptionButton.new()
	_source.focus_mode = Control.FOCUS_NONE
	for t in ["All", "World", "Compendiums"]:
		_source.add_item(t)
	_source.item_selected.connect(func(_i): refresh())
	row.add_child(_source)
	_button(row, "Search", refresh)

	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(320, 180)
	_list.focus_mode = Control.FOCUS_NONE
	_list.allow_reselect = true
	_list.item_selected.connect(func(_i): _arm("loot" if kind == "items" else "enemy"))
	box.add_child(_list)

	# Items
	_item_box = VBoxContainer.new()
	box.add_child(_item_box)
	row = HBoxContainer.new()
	_item_box.add_child(row)
	_count = SpinBox.new()
	_count.min_value = 1
	_count.max_value = 99
	_count.prefix = "x"
	_count.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(_count)
	_player = OptionButton.new()
	_player.focus_mode = Control.FOCUS_NONE
	_player.custom_minimum_size = Vector2(130, 0)
	row.add_child(_player)
	_button(row, "Give", _give)
	row = HBoxContainer.new()
	_item_box.add_child(row)
	_look = OptionButton.new()
	_look.focus_mode = Control.FOCUS_NONE
	for l in LOOKS:
		_look.add_item("Looks like: " + str(Props.KINDS[l]["label"]) if Props.KINDS.has(l) else l)
	_look.allow_reselect = true
	_look.item_selected.connect(func(_i): _arm("loot"))
	row.add_child(_look)
	_button(row, "Lay in the scene", func(): _arm("loot"))
	_button(_item_box, "Pick up a laid item (click it)", func():
		if on_armed.is_valid():
			on_armed.call()
		armed = "remove"
		_status.text = "Click an item lying in the scene to take it away.")
	_label(_item_box, "NEW ITEM")
	_new_name = LineEdit.new()
	_new_name.placeholder_text = "Name"
	_item_box.add_child(_new_name)
	_new_type = OptionButton.new()
	_new_type.focus_mode = Control.FOCUS_NONE
	_item_box.add_child(_new_type)
	_new_desc = TextEdit.new()
	_new_desc.placeholder_text = "Description (optional)"
	_new_desc.custom_minimum_size = Vector2(0, 60)
	_item_box.add_child(_new_desc)
	_button(_item_box, "Create in Foundry", _create)

	# Creatures
	_enemy_box = VBoxContainer.new()
	box.add_child(_enemy_box)
	_model = OptionButton.new()
	_model.focus_mode = Control.FOCUS_NONE
	for id in Avatar.MODEL_CHOICES:
		_model.add_item("Model: " + str(Avatar.MODEL_CHOICES[id][0]))
	_model.allow_reselect = true
	_model.item_selected.connect(func(_i): _arm("enemy"))
	_enemy_box.add_child(_model)
	_button(_enemy_box, "Place (then click the map)", func(): _arm("enemy"))
	# A friendly or neutral NPC (shopkeeper, guard...): a new actor of the game
	# system's own type, in Foundry folder "3D NPCs". Place it like any creature,
	# then dress it with Body / outfit... in the Enemies panel.
	_label(_enemy_box, "NEW NPC")
	_npc_name = LineEdit.new()
	_npc_name.placeholder_text = "Name"
	_npc_name.max_length = 60
	_enemy_box.add_child(_npc_name)
	_npc_type = OptionButton.new()
	_npc_type.focus_mode = Control.FOCUS_NONE
	_enemy_box.add_child(_npc_type)
	_npc_attitude = OptionButton.new()
	_npc_attitude.focus_mode = Control.FOCUS_NONE
	_npc_attitude.add_item("Attitude: Friendly")
	_npc_attitude.add_item("Attitude: Neutral")
	_enemy_box.add_child(_npc_attitude)
	_button(_enemy_box, "Create in Foundry", _create_npc)
	_enemy_box.visible = false

	_status = _label(box, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(320, 0)


func _set_kind(k: String) -> void:
	kind = k
	armed = ""
	_item_box.visible = k == "items"
	_enemy_box.visible = k == "enemies"
	if k == "enemies" and npc_types.is_empty() and send.is_valid():
		send.call({"type": "char-options", "npc": true})
	refresh()


func refresh() -> void:
	refresh_players()
	if send.is_valid():
		send.call({"type": "content-list", "kind": kind, "query": _search.text.strip_edges(),
				"source": ["all", "world", "packs"][maxi(_source.selected, 0)]})
		_status.text = "Asking Foundry..."


# Fills the player list from who is in the game now.
func refresh_players() -> void:
	var keep: String = _player_ids[_player.selected] if _player.selected >= 0 and _player.selected < _player_ids.size() else ""
	_player.clear()
	_player_ids = []
	for id in others:
		_player_ids.append(id)
		_player.add_item("to " + str(others[id].get("name", "?")))
	var i := _player_ids.find(keep)
	if i >= 0:
		_player.select(i)


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"content-list":
			if str(msg.get("kind", "")) != kind:
				return
			results = []
			_list.clear()
			var packs = msg.get("packs", {})
			for e in msg.get("list", []):
				if not (e is Dictionary):
					continue
				results.append({"src": str(e.get("src", "")), "id": str(e.get("id", "")), "name": str(e.get("name", "")),
						"type": str(e.get("type", ""))})
				var src := str(e.get("src", ""))
				var where := "world" if src == "world" else str(packs.get(src, src)) if packs is Dictionary else src
				_list.add_item("%s  (%s, %s)" % [e.get("name", "?"), e.get("type", ""), where])
			var tot = msg.get("total")
			var total: int = int(tot) if (tot is int or tot is float) else results.size()
			_status.text = "%d found%s." % [total, (", showing %d: search to narrow" % results.size()) if total > results.size() else ""]
			if _note != "":
				_status.text = _note + "\n" + _status.text
				_note = ""
			if kind == "items" and msg.get("itemTypes") is Array and not msg["itemTypes"].is_empty():
				item_types = msg["itemTypes"]
				_new_type.clear()
				for t in item_types:
					_new_type.add_item("Type: " + str(t))
		"content-created":
			var it = msg.get("item", {})
			if it is Dictionary:
				_status.text = "Made '%s' in Foundry (folder 3D Items)." % it.get("name", "")
				_new_name.text = ""
				_new_desc.text = ""
				_search.text = str(it.get("name", ""))
				refresh()
		"content-result":
			_status.text = str(msg.get("text", ""))
		"char-options":
			if not bool(msg.get("npc", false)):
				return
			npc_types = []
			_npc_type.clear()
			var want := str(msg.get("defaultType", ""))
			for t in msg.get("types", []):
				if t is Dictionary:
					npc_types.append(t)
					_npc_type.add_item("Type: " + str(t.get("label", t.get("id", ""))))
					if str(t.get("id", "")) == want:
						_npc_type.select(npc_types.size() - 1)
		"npc-created":
			var it = msg.get("item", {})
			if it is Dictionary:
				_npc_name.text = ""
				_search.text = str(it.get("name", ""))
				_source.select(1)  # World
				refresh()
				_note = "Made '%s' in Foundry (folder 3D NPCs). Pick it, pick a model, Place; then Body / outfit... in Enemies dresses it." % it.get("name", "")


# The picked entry, or {}.
func picked() -> Dictionary:
	var sel := _list.get_selected_items()
	if sel.is_empty() or sel[0] >= results.size():
		return {}
	return results[sel[0]]


func _arm(what: String) -> void:
	armed = ""
	if picked().is_empty():
		_status.text = "Pick one in the list first."
		return
	if on_armed.is_valid():
		on_armed.call()
	armed = what
	_status.text = "Click the map to place '%s' (Esc stops)." % picked()["name"]


# The map click while armed: the message to send, or {} (dm_mode sends it).
func place_message(p: Vector3, rot: float) -> Dictionary:
	if armed == "remove":
		armed = ""
		var best := ""
		var best_d := 1.5
		for l in loot:
			var d := Vector2(float(l.get("x", 0.0)), float(l.get("z", 0.0))).distance_to(Vector2(p.x, p.z))
			if d < best_d and absf(float(l.get("y", 0.0)) - level) < 1.0:
				best_d = d
				best = str(l.get("id", ""))
		_status.text = "Taken away." if best != "" else "No laid item there."
		return {"type": "loot-remove", "id": best} if best != "" else {}
	var e := picked()
	if e.is_empty():
		armed = ""
		return {}
	var ref := {"src": e["src"], "id": e["id"]}
	if armed == "enemy":
		var model: String = Avatar.MODEL_CHOICES.keys()[maxi(_model.selected, 0)]
		return {"type": "enemy-place", "enemies": [{"ref": ref, "model": model, "x": roundi(p.x), "z": roundi(p.z), "rot": rot, "y": level}]}
	armed = ""  # an item is laid once; press again for another
	_status.text = "Laid '%s' in the scene." % e["name"]
	return {"type": "loot-place", "ref": ref, "name": e["name"], "count": int(_count.value),
			"look": LOOKS[maxi(_look.selected, 0)], "x": snappedf(p.x, 0.01), "z": snappedf(p.z, 0.01), "y": level}


func show_status(text: String) -> void:
	_status.text = text


func _give() -> void:
	armed = ""  # giving it to a player, not laying it in the scene
	refresh_players()
	var e := picked()
	if e.is_empty():
		_status.text = "Pick an item first."
		return
	if _player.selected < 0 or _player.selected >= _player_ids.size():
		_status.text = "No player is in the game."
		return
	send.call({"type": "item-give", "userId": _player_ids[_player.selected], "ref": {"src": e["src"], "id": e["id"]},
			"count": int(_count.value)})


func _create() -> void:
	var n := _new_name.text.strip_edges()
	if n == "":
		_status.text = "Give the new item a name."
		return
	if _new_type.selected < 0 or _new_type.selected >= item_types.size():
		_status.text = "Search items once, so Foundry can list the item types."
		return
	send.call({"type": "item-create", "name": n, "itemType": str(item_types[_new_type.selected]), "description": _new_desc.text})


func _create_npc() -> void:
	var n := _npc_name.text.strip_edges()
	if n == "":
		_status.text = "Give the NPC a name."
		return
	if _npc_type.selected < 0 or _npc_type.selected >= npc_types.size():
		send.call({"type": "char-options", "npc": true})
		_status.text = "Asking Foundry for its character types; press Create again."
		return
	send.call({"type": "npc-new", "name": n, "actorType": str(npc_types[_npc_type.selected].get("id", "")),
			"attitude": "neutral" if _npc_attitude.selected == 1 else "friendly"})
	_status.text = "Making the NPC in Foundry..."


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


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
