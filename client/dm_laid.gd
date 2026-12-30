extends Node3D
# The items that lie in the scene (the Item tool, "Fill the scene"), as the GM picks, moves and
# removes them with Select, in Scene and Play mode (a child of dm_mode.gd).
# They are not part of the scene file: the rules bot keeps them in Foundry (messages loot-move,
# loot-remove, loot-back). So their undo steps are messages too, as those of creatures.

const InputActions := preload("res://input_actions.gd")
const CLICK_SLOP := 5.0

var dm                       # dm_mode.gd (set before add_child)
var picked: Array = []       # ids
var row: VBoxContainer       # its part of the Selection window
var lit_tick: CheckBox       # ... does it burn here
var owner_label: Label       # ... the character who put it there
var look_box                 # ... what the picked item looks like and how it moves (item_look_box.gd)
var weight_box               # ... how far it can be thrown (item_weight_box.gd)
var light_box                # ... the light of the picked item, in anybody's hand (item_light_box.gd)

var _from = null             # where the mouse went down on one, or null
var _marks: MeshInstance3D
var _drawn := 0
var _typed_ms := -1000
const LIVE_MS := 200
var _live_ms := 0
var _look_ms := -10000
var _was := {}               # id -> [place, how it lay] before the gizmo began to move it
var _by_hand := false        # a field of Selection is changed


func _ready() -> void:
	_marks = MeshInstance3D.new()
	_marks.top_level = true
	_marks.set_meta("dm_mark", true)
	_marks.layers = dm.ThingCard.MARKS
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.85, 0.2)
	m.no_depth_test = true
	_marks.material_override = m
	add_child(_marks)


func build(box: VBoxContainer) -> void:
	row = VBoxContainer.new()
	row.visible = false
	box.add_child(row)
	light_box = preload("res://item_light_box.gd").new()
	light_box.send = func(m: Dictionary): dm.send.call(m)
	row.add_child(light_box)
	look_box = preload("res://item_look_box.gd").new()
	look_box.send = func(m: Dictionary): dm.send.call(m)
	look_box.browse = func(what, title, now, done): dm.browse(what, title, now, done)
	look_box.changed.connect(_set_look)
	row.add_child(look_box)
	weight_box = preload("res://item_weight_box.gd").new()
	weight_box.send = func(m: Dictionary): dm.send.call(m)
	row.add_child(weight_box)
	owner_label = Label.new()
	row.add_child(owner_label)
	lit_tick = CheckBox.new()
	lit_tick.text = "Lit"
	lit_tick.tooltip_text = "Whether it burns. Everybody sees its light."
	lit_tick.toggled.connect(func(on: bool): dm.send.call({"type": "loot-lit", "ids": picked.duplicate(), "lit": on, "scene": dm.loaded_scene}))
	row.add_child(lit_tick)
	var line := HFlowContainer.new()
	row.add_child(line)
	var b: Button = dm._button(line, "Take away", delete)
	InputActions.bind_text(b, "tooltip_text", "Removes the picked items from the scene ({delete}). {undo} brings them back.")


func entry(id: String) -> Dictionary:
	if dm.content != null:
		for l in dm.content.loot:
			if str(l["id"]) == id:
				return l
	return {}


# Where it lies, on the floor it is drawn on.
func place(id: String) -> Vector3:
	var l := entry(id)
	var w: Array = dm.inspect_wait.get(id + "laid", [])
	if not w.is_empty() and Time.get_ticks_msec() < w[1]:
		return w[0]  # moved a moment ago: the bot's answer is on its way
	return Vector3.ZERO if l.is_empty() else Vector3(l["x"], dm.view.laid_y(l) + float(l.get("h", 0.0)), l["z"])


# How it lies, as the rules bot keeps it: {r, h, s, m}, each only if it isn't as usual (bot.js lies).
func lie(id: String) -> Dictionary:
	var l := entry(id)
	var w: Array = dm.inspect_wait.get(id + "laid", [])
	if w.size() > 2 and Time.get_ticks_msec() < w[1]:
		l = w[2]
	var out := {}
	for k in ["r", "h", "s", "m"]:
		if l.has(k):
			out[k] = l[k]
	return out


# These objects of the scene (view.props), all laid items, were moved: the rules bot is told, as one step.
func put_objects(ids: Array) -> void:
	var list := []
	for id in ids:
		var o: Dictionary = dm.view.props[id]
		o["moved"] = true  # (what is known of it from the rules bot no longer holds)
		var how: Dictionary = dm.view.lie_of(id)
		var p := Vector3(how["x"], how["y"], how["z"])
		for k in ["x", "y", "z"]:
			how.erase(k)
		list.append([o["laid"], p, how])
	move(list, _by_hand)


# While the gizmo moves them: everybody sees it.
func moving_objects(ids: Array) -> void:
	if _was.is_empty():
		for n in ids:
			var id: String = dm.view.props[n]["laid"]
			_was[id] = [place(id), lie(id)]
	if Time.get_ticks_msec() - _live_ms >= LIVE_MS:
		_live_ms = Time.get_ticks_msec()
		dm.send.call({"type": "loot-move", "live": true, "scene": dm.loaded_scene, "items": ids.map(func(n):
			return {"id": dm.view.props[n]["laid"], "lies": true}.merged(dm.view.lie_of(n)))})


func title() -> String:
	prune()
	if picked.is_empty():
		return "Nothing"
	if picked.size() > 1:
		return "%d items" % picked.size()
	var l := entry(picked[0])
	return str(l["name"]) + (" (x%d)" % int(l["count"]) if int(l["count"]) > 1 else "")


# ---------------- Picking and dragging ----------------

func clear() -> void:
	let_go()
	picked = []


# Those a player has taken meanwhile are no longer picked.
func prune() -> void:
	picked = picked.filter(func(i): return not entry(i).is_empty())


func pick(id: String) -> void:
	dm.builder.clear_selection()
	dm._set_selection([])
	picked = [id]
	dm._status("%s lies here. Drag moves it, %s takes it away." % [title(), InputActions.key_text("delete")])


# The mouse went down on this one.
func press(id: String, screen: Vector2, add: bool) -> void:
	if add and not picked.is_empty():
		if picked.has(id):
			picked.erase(id)
		else:
			picked.append(id)
		return
	if not picked.has(id):
		pick(id)
	var floor_at = dm._floor_point(screen, true)
	if floor_at == null:
		return
	_from = screen
	dm.drag_floor = floor_at
	dm.drag_group = picked.map(func(i): return {"id": i, "player": true, "from": place(i)})  # (player: exactly there, on no square)


func let_go() -> void:
	if _from != null:
		_from = null
		dm._show_drag(null)


# Mouse and keys while items are picked. True if used.
func input(event: InputEvent) -> bool:
	if _from != null and event is InputEventMouseMotion:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			let_go()  # released over a window, where we never saw it
		else:
			dm._show_drag(dm._floor_point(event.position, true) if event.position.distance_to(_from) > CLICK_SLOP else null)
		return true
	if _from != null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var moved: bool = event.position.distance_to(_from) > CLICK_SLOP
		var to = dm._floor_point(event.position, true)
		let_go()
		if moved:
			dm.picker.forget()  # (or the next click on that spot would be the second one there)
			if to != null:
				move(dm.drag_group.map(func(o): return [o["id"], _spot(o["from"] + to - dm.drag_floor, to.y), _dropped(o["id"])]))
			return true
		var next = dm.picker.release(event.position, not dm.edit_mode)  # a second click on the spot: what is behind
		if next != null:
			dm._show_pick(next)
		return true
	if not event is InputEventKey or not event.pressed or InputActions.is_typing(dm):
		return false
	# Play mode has no undo of the scene; the items' own steps are undone there too.
	if not dm.edit_mode:
		var redo: bool = event.is_action_pressed("redo", true)
		if (redo or event.is_action_pressed("undo", true)) and can_undo(redo):
			dm.undo_step(redo)
			return true
	if picked.is_empty() or event.echo:
		return false
	if event.is_action_pressed("delete"):
		delete()
		return true
	if event.is_action_pressed("cancel"):
		clear()
		return true
	return false


# ---------------- Changes ----------------

func _items(list: Array) -> Array:
	return list.map(func(e): return {"id": e[0], "x": snappedf(e[1].x, 0.01), "y": snappedf(e[1].y, 0.01), "z": snappedf(e[1].z, 0.01), "lies": true}.merged(e[2]))


# Dragged over the floor: what hung on a wall or stood on something lies on the floor there now.
func _dropped(id: String) -> Dictionary:
	var how := lie(id)
	if how.has("h"):
		var kind: String = dm.view.laid_model(str(entry(id).get("look", "chest")))[0]
		var on: Array = dm.view.resting.of(kind, "floor")
		for k in ["h", "m", "r"]:
			how.erase(k)
		if not on.is_empty():
			var e := (on[0] as Basis).get_euler()
			how["r"] = [e.x, e.y, e.z]
	return how


# The floor there, seen from height y.
func _spot(p: Vector3, y: float) -> Vector3:
	return Vector3(p.x, dm.view.laid_y({"x": p.x, "z": p.z, "y": y}), p.z)


# Is the next undo (redo) step one of ours? Changes of the scene without a step of their own get theirs first.
func can_undo(redo: bool) -> bool:
	_note_scene()
	var list: Array = dm.redo_stack if redo else dm.undo_stack
	return not list.is_empty() and list.back().get("char", "") == "laid"


func _note_scene() -> void:
	if dm.active and dm.undo_pending == null and not dm.view.scene_loading:
		dm._inspect_settle_step(true)
		var cur: Dictionary = dm._snapshot()
		dm._record_unrecorded(cur)
		dm.undo_last = cur


# The scene has another name now, or is gone: our steps were about the old one.
func forget_steps() -> void:
	for list: Array in [dm.undo_stack, dm.redo_stack]:
		list.assign(list.filter(func(s): return s.get("char", "") != "laid"))


# list: [[id, its place on the floor, how it lies (missing: as before)], ...]. typed: from the Position fields, where quick changes are one step.
func move(list: Array, typed := false) -> void:
	list = list.filter(func(e): return not entry(e[0]).is_empty()).map(func(e): return e if e.size() > 2 else [e[0], e[1], lie(e[0])])
	if list.is_empty():
		return
	var back := {"type": "loot-move", "items": _items(list.map(func(e):
		var was: Array = _was.get(e[0], [place(e[0]), lie(e[0])])
		return [e[0], was[0] - Vector3(0, float(was[1].get("h", 0.0)), 0), was[1]]))}
	_was = {}
	for e in list:
		dm.inspect_wait[e[0] + "laid"] = [e[1] + Vector3(0, float(e[2].get("h", 0.0)), 0), Time.get_ticks_msec() + 2000, e[2]]
	var msg := {"type": "loot-move", "items": _items(list)}
	var last: Dictionary = dm.undo_stack.back() if not dm.undo_stack.is_empty() else {}
	var now := Time.get_ticks_msec()
	if typed and now - _typed_ms < 800 and last.get("typed", "") == list[0][0]:
		msg["scene"] = dm.loaded_scene
		dm.send.call(msg)
		last["again"] = msg
	else:
		_step("Move item", msg, back)
		if typed:
			dm.undo_stack.back()["typed"] = list[0][0]
	if typed:
		_typed_ms = now


# The look and animation of the picked ones, chosen in Selection.
func _set_look() -> void:
	var was := picked.map(func(i): return {"id": i, "look": str(entry(i).get("look", "chest")), "act": str(entry(i).get("act", "")), "own": 1 if entry(i).has("own") else 0})
	look_box.own = false
	_look_ms = Time.get_ticks_msec()
	_step("Change item's look", {"type": "loot-look", "items": was.map(func(e): return {"id": e["id"], "look": look_box.look, "act": look_box.act, "own": 1})}, {"type": "loot-look", "items": was})


func delete() -> void:
	prune()
	if picked.is_empty():
		return
	var ids := picked.duplicate()
	dm._status("%s taken away." % title())
	clear()
	_step("Take item away", {"type": "loot-remove", "ids": ids}, {"type": "loot-back", "ids": ids})


# The rules bot has laid what the Item tool sent: that is a step too.
func laid(msg: Dictionary) -> void:
	if str(msg.get("scene", "")) == dm.loaded_scene:
		var ids := [str(msg.get("id", ""))]
		_step("Lay item", {"type": "loot-back", "ids": ids}, {"type": "loot-remove", "ids": ids}, false)


func _step(label: String, msg: Dictionary, back: Dictionary, now := true) -> void:
	msg["scene"] = dm.loaded_scene
	back["scene"] = dm.loaded_scene
	if now:
		dm.send.call(msg)
	_note_scene()
	dm.undo_stack.append({"char": "laid", "back": back, "again": msg, "label": label})
	dm._undo_trim()
	dm.redo_stack.clear()


# The fields in the Selection window.
func fields(add: Callable, id: String) -> void:
	add.call("Position", TYPE_VECTOR3, func(): return place(id).snapped(Vector3.ONE * 0.01), func(v): _place_at(id, v), "In metres; Y is the height.")
	add.call("Rotation", TYPE_VECTOR3, func():
		var o := _object(id)
		return Vector3(rad_to_deg(float(o.get("rx", 0.0))), rad_to_deg(float(o.get("rot", 0.0))), rad_to_deg(float(o.get("rz", 0.0)))).snapped(Vector3.ONE * 0.01),
			func(v):
				var o := _object(id)
				if not o.is_empty():
					var n: int = dm.view.laid[id]
					var stood: bool = dm.view.footing.rests(n)
					dm.view.turn_prop(n, deg_to_rad(v.y))
					dm.view.set_prop_tilt(n, deg_to_rad(v.x), deg_to_rad(v.z))
					if stood:
						dm.view.footing.lie(n)
					_typed(n), "In degrees; Y turns it on the spot, X and Z tilt it.")
	add.call("Size", TYPE_FLOAT, func(): return float(lie(id).get("s", 1.0)), func(v):
		var o := _object(id)
		if not o.is_empty():
			var n: int = dm.view.laid[id]
			var usual: float = dm.view.laid_model(str(entry(id).get("look", "chest")))[1]
			dm.view.footing.keep(n, func(): dm.view.size_prop(n, maxf(snappedf(v, 0.001), 0.001) * usual))
			_typed(n), "1 = its usual size. No upper limit.")


func _object(id: String) -> Dictionary:
	return dm.view.props.get(dm.view.laid.get(id, -1), {})


func _typed(n: int) -> void:
	_by_hand = true
	put_objects([n])
	_by_hand = false


# Typed: at that height, on the floor there if it is as good as on it.
func _place_at(id: String, v: Vector3) -> void:
	var how := lie(id)
	var y := _spot(v, v.y).y
	if how.has("h") or v.y - y > 0.02:
		how["h"] = snappedf(v.y - y, 0.001)
	move([[id, Vector3(v.x, y, v.z), how]], true)


# ---------------- Marks ----------------

func _process(_delta: float) -> void:
	prune()
	if not dm.selection.is_empty() or dm.selected_player != "" or (dm.edit_mode and not dm.builder.sel.is_empty()):
		clear()  # something else was picked
	if row != null:
		row.visible = not picked.is_empty()
		var l := entry(picked[0]) if not picked.is_empty() else {}
		owner_label.visible = picked.size() == 1 and str(l.get("who", "")) != ""
		owner_label.text = "Put there by " + str(l.get("who", ""))
		lit_tick.visible = picked.any(func(i): return entry(i).has("lt"))
		lit_tick.set_pressed_no_signal(int(l["lit"]) == 1 if l.has("lit") else not _object(str(l.get("id", ""))).is_empty() and dm.view.gives_light(dm.view.laid[l["id"]]))
		look_box.visible = not picked.is_empty()
		look_box.show_item({"laid": picked[0], "scene": dm.loaded_scene} if picked.size() == 1 and not l.has("money") else {})
		if str(l.get("look", "")) == look_box.look and str(l.get("act", "")) == look_box.act:
			_look_ms = -10000
		if not l.is_empty() and Time.get_ticks_msec() - _look_ms > 2000:  # (the answer to a change is on its way)
			look_box.set_look(str(l.get("look", "chest")), str(l.get("act", "")))
		light_box.show_item({"laid": picked[0], "scene": dm.loaded_scene} if picked.size() == 1 else {})
		weight_box.show_item({"laid": picked[0], "scene": dm.loaded_scene} if picked.size() == 1 else {})
	var lines := PackedVector3Array()
	if dm.active:
		for i in picked:
			lines.append_array(dm.picker.outline({"t": "laid", "i": i}))
	_marks.visible = not lines.is_empty()
	if _marks.visible and hash(lines) != _drawn:
		_drawn = hash(lines)
		_marks.mesh = dm.picker._line_mesh(lines)
