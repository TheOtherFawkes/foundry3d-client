extends Node
# What E uses: everything within reach (doors, laid items, USES places, bodies, traders, vehicles), and
# which one of it is meant. The mouse wheel goes through them; the one it is on shines, and the
# hint says what E does with it. Without the wheel it is the one that comes first: `things`.

const MARK := Color(1.0, 0.82, 0.25)

var main                       # main.gd
var own_seen := false          # we look at an item of our own (placing.gd)
var chosen := ""               # the key of the one the wheel is on, "" = the first
var _shines: Array = []        # the meshes that shine
var _node: Node3D              # ... of this one
var _glow: StandardMaterial3D
var _square: MeshInstance3D    # for a place on the floor


func _init() -> void:
	_glow = StandardMaterial3D.new()
	_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow.albedo_color = Color(MARK, 0.3)
	var edge := StandardMaterial3D.new()  # a line around it: its own inside out, a little bigger
	edge.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	edge.cull_mode = BaseMaterial3D.CULL_FRONT
	edge.grow = true
	edge.grow_amount = 0.02
	edge.albedo_color = MARK
	_glow.next_pass = edge


# Everything E can use here: [{key, text (what E does with it), node (what shines, or null), do}, ...].
# First what E takes when nothing was chosen: a door before items, items before places and so on; a body
# only when nothing else is there or we look at it.
func things() -> Array:
	var t: Node3D = main.token
	var list: Array = []
	var p := Vector2(t.position.x, t.position.z)
	var secret := -1  # a shut hidden door looks like a wall: nothing gives it away
	for i in main.view.usable_doors_near(p, 1.6, t.position.y):
		var key: String = main.view.door_key(i)
		var open: bool = main.view.door_open.has(key)
		if main.view.door_info[i]["k"] == "hidden" and not open:
			if secret < 0:
				secret = i
			continue
		list.append({"key": "door:" + key, "text": ("close" if open else "open") + " the door", "node": main.view.door_leaf(key),
				"do": func(): main._send({"type": "door-use", "key": key})})
	var shut: bool = secret >= 0 or (not list.is_empty() and list[0]["text"].begins_with("open"))
	var seen: Dictionary = main.placing.looked_at()
	own_seen = not seen.is_empty()
	for i in main._loots_near():
		var l: Dictionary = main.loot[i]
		if main.placing.others(l) or l == seen:
			continue
		list.append(_take(l))
	var place: String = main._use_spot_here()
	if place != "":
		list.append({"key": "use", "text": place, "node": null, "do": main._use_place})
	for id in main._shops_near():
		list.append({"key": "shop:" + id, "text": "see what %s sells" % str(main.enemies[id]["name"]).left(40), "node": main.enemies[id]["node"],
				"do": func(): main.shop_window.enter(id)})
	var ride: Array = []
	for does in main.riding.all_does():
		ride.append({"key": "ride:%s:%s" % does, "text": main.riding.words(does), "node": main.enemies[does[1]]["node"] if does[0] in ["pull", "ride"] else null,
				"do": func(): main.riding.use(does)})
	if main.riding.rides(main.riding.my_key()) and not shut:
		list = ride + list  # (a shut door in its way opens first)
	else:
		list.append_array(ride)
	var first: String = main._body_near(secret >= 0 or not list.is_empty())
	for key in main._bodies_near(false):
		var b := {"key": "body:" + key, "text": "search " + str(main._target_entry(key).get("name", "")).left(40), "node": main._target_entry(key)["node"],
				"do": func(): main.loot_window.look(main.target_of(key))}
		if key == first:
			list.insert(ride.size() if not ride.is_empty() and list[0] == ride[0] else 0, b)
		else:
			list.append(b)
	for key in main._trades_near():
		list.append({"key": "trade:" + key, "text": "trade with " + str(main._target_entry(key).get("name", "")).left(40), "node": main._target_entry(key)["node"],
				"do": func(): main.trade_window.ask(main.target_of(key))})
	if not seen.is_empty():  # our own, looked at: E takes it from as far as we can place it
		list.push_front(_take(seen))
	if list.is_empty() and secret >= 0:
		list.append({"key": "", "text": "", "node": null, "do": func(): main._send({"type": "door-use", "key": main.view.door_key(secret)})})
	return list


# Which of them is meant.
func at(list: Array) -> int:
	for i in list.size():
		if chosen != "" and list[i]["key"] == chosen:
			return i
	return 0


# The wheel: the next (1) or the one before (-1). False = there is nothing to go through.
func step(by: int) -> bool:
	var list := things()
	if list.size() < 2:
		return false
	chosen = list[posmod(at(list) + by, list.size())]["key"]
	return true


func use() -> void:
	var list := things()
	if not list.is_empty():
		list[at(list)]["do"].call()


# The hint's words, "" = nothing here; also lets the right one shine (every frame).
func hint(on: bool) -> String:
	var list := things() if on else []
	var i := at(list)
	if list.is_empty() or list[i]["key"] != chosen:
		chosen = ""  # out of reach, or gone: it isn't taken up again later
	_mark(list[i] if list.size() > 1 else {})
	if list.is_empty() or list[i]["text"] == "":
		return ""
	return main.InputActions.key_text("use") + ": " + list[i]["text"] + ("     Mouse wheel: next (%d of %d)" % [i + 1, list.size()] if list.size() > 1 else "")


func _take(l: Dictionary) -> Dictionary:
	var n := int(l.get("count", 1))
	var id := str(l.get("id", ""))
	return {"key": "loot:" + id, "text": "take " + str(l.get("name", "it")).left(40) + (" (x%d)" % n if n > 1 else ""), "node": _prop(id),
			"do": func(): main._send({"type": "loot-take", "id": id, "y": main.view.laid_y(l)})}


func _prop(id: String) -> Node3D:
	var n: int = main.view.laid.get(id, -1)
	return main.view.props[n]["node"] if main.view.props.has(n) else null


func _mark(thing: Dictionary) -> void:
	var node: Node3D = thing.get("node")
	if _square == null:
		_square = MeshInstance3D.new()
		var flat := PlaneMesh.new()
		flat.size = Vector2.ONE
		_square.mesh = flat
		var m := _glow.duplicate()
		m.next_pass = null
		_square.material_override = m
		add_child(_square)
	_square.visible = thing.get("key", "") == "use"
	if _square.visible:
		var t: Vector3 = main.token.position
		_square.position = Vector3(roundf(t.x), t.y + 0.03, roundf(t.z))
	_glow.albedo_color.a = 0.22 + 0.12 * sin(Time.get_ticks_msec() * 0.005)
	if node == _node and (node == null or _shines.all(func(s): return is_instance_valid(s))) and (node == null or not _shines.is_empty()):
		return
	for s in _shines:
		if is_instance_valid(s) and s.material_overlay == _glow:
			s.material_overlay = null
	_shines = []
	_node = node
	if node == null:
		return
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		if mi.material_overlay == null:
			mi.material_overlay = _glow
			_shines.append(mi)
