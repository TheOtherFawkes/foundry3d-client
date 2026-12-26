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
var light_box                # ... the light of the picked item, in anybody's hand (item_light_box.gd)

var _from = null             # where the mouse went down on one, or null
var _marks: MeshInstance3D
var _drawn := 0
var _typed_ms := -1000


func _ready() -> void:
	_marks = MeshInstance3D.new()
	_marks.top_level = true
	_marks.set_meta("dm_mark", true)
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
	return Vector3.ZERO if l.is_empty() else Vector3(l["x"], dm.view.laid_y(l), l["z"])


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
				move(dm.drag_group.map(func(o): return [o["id"], _spot(o["from"] + to - dm.drag_floor, to.y)]))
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
	return list.map(func(e): return {"id": e[0], "x": snappedf(e[1].x, 0.01), "y": snappedf(e[1].y, 0.01), "z": snappedf(e[1].z, 0.01)})


# The floor there, seen from height y.
func _spot(p: Vector3, y: float) -> Vector3:
	return Vector3(p.x, dm.view.laid_y({"x": p.x, "z": p.z, "y": y}), p.z)


# Is the next undo (redo) step one of ours? Changes of the scene without a step of their own get theirs first.
func can_undo(redo: bool) -> bool:
	_note_scene()
	var list: Array = dm.redo_stack if redo else dm.undo_stack
	return not list.is_empty() and list.back().get("char", "") == "laid"


func _note_scene() -> void:
	if dm.active and dm.undo_pending == null:
		dm._inspect_settle_step(true)
		var cur: Dictionary = dm._snapshot()
		dm._record_unrecorded(cur)
		dm.undo_last = cur


# The scene has another name now, or is gone: our steps were about the old one.
func forget_steps() -> void:
	for list: Array in [dm.undo_stack, dm.redo_stack]:
		list.assign(list.filter(func(s): return s.get("char", "") != "laid"))


# list: [[id, Vector3], ...]. typed: from the Position fields, where quick changes are one step.
func move(list: Array, typed := false) -> void:
	list = list.filter(func(e): return not entry(e[0]).is_empty())
	if list.is_empty():
		return
	var back := {"type": "loot-move", "items": _items(list.map(func(e): return [e[0], place(e[0])]))}
	for e in list:
		dm.inspect_wait[e[0] + "laid"] = [e[1], Time.get_ticks_msec() + 2000]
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
	add.call("Position", TYPE_VECTOR3, func(): return place(id).snapped(Vector3.ONE * 0.01), func(v): move([[id, _spot(v, v.y)]], true), "In metres; Y is the height.")


# ---------------- Marks ----------------

func _process(_delta: float) -> void:
	prune()
	if not dm.selection.is_empty() or dm.selected_player != "" or (dm.edit_mode and not dm.builder.sel.is_empty()):
		clear()  # something else was picked
	if row != null:
		row.visible = not picked.is_empty()
		light_box.show_item({"laid": picked[0], "scene": dm.loaded_scene} if picked.size() == 1 else {})
	var lines := PackedVector3Array()
	if dm.active:
		for i in picked:
			lines.append_array(dm.picker.outline({"t": "laid", "i": i}))
	_marks.visible = not lines.is_empty()
	if _marks.visible and hash(lines) != _drawn:
		_drawn = hash(lines)
		_marks.mesh = dm.picker._line_mesh(lines)
