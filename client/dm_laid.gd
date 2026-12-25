extends Node3D
# The items that lie in the scene (the Item tool, "Fill the scene"), as the GM picks, moves and
# removes them with Select, in Scene and Play mode (a child of dm_mode.gd).
# They are not part of the scene file: the rules bot keeps them in Foundry (messages loot-move,
# loot-remove, loot-back). So their undo steps are messages too, as those of creatures.

const InputActions := preload("res://input_actions.gd")
const CLICK_SLOP := 5.0

var dm                       # dm_mode.gd (set before add_child)
var picked: Array = []       # ids
var row: HFlowContainer      # its part of the Selection window

var _from = null             # where the mouse went down on one, or null
var _marks: MeshInstance3D
var _drawn := 0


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
	row = HFlowContainer.new()
	row.visible = false
	box.add_child(row)
	var b: Button = dm._button(row, "Take away", delete)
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
	picked = []
	_from = null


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
	var floor_at = dm._floor_point(screen)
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
			dm._show_drag(dm._floor_point(event.position) if event.position.distance_to(_from) > CLICK_SLOP else null)
		return true
	if _from != null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var moved: bool = event.position.distance_to(_from) > CLICK_SLOP
		var to = dm._floor_point(event.position)
		let_go()
		if moved:
			if to != null:
				move(dm.drag_group.map(func(o): return [o["id"], dm._drop_spot(o, to)]))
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
		if redo or event.is_action_pressed("undo", true):
			var list: Array = dm.redo_stack if redo else dm.undo_stack
			if not list.is_empty() and str(list.back().get("char", "")).begins_with("laid"):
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
	return list.map(func(e): return {"id": e[0], "x": snappedf(e[1].x, 0.01), "y": snappedf(maxf(e[1].y, 0.0), 0.01), "z": snappedf(e[1].z, 0.01)})


# list: [[id, Vector3], ...]
func move(list: Array) -> void:
	list = list.filter(func(e): return not entry(e[0]).is_empty())
	if list.is_empty():
		return
	var back := {"type": "loot-move", "items": _items(list.map(func(e): return [e[0], place(e[0])]))}
	_step("Move item", {"type": "loot-move", "items": _items(list)}, back)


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
	dm._inspect_settle_step(true)
	dm.undo_stack.append({"char": "laid", "back": back, "again": msg, "label": label})
	dm._undo_trim()
	dm.redo_stack.clear()


# The fields in the Selection window.
func fields(add: Callable, id: String) -> void:
	add.call("Position", TYPE_VECTOR3, func(): return place(id).snapped(Vector3.ONE * 0.01), func(v): move([[id, v]]), "In metres; Y is the height.")


# ---------------- Marks ----------------

func _process(_delta: float) -> void:
	prune()
	if not dm.selection.is_empty() or dm.selected_player != "" or (dm.edit_mode and not dm.builder.sel.is_empty()):
		clear()  # something else was picked
	if row != null:
		row.visible = not picked.is_empty()
	var lines := PackedVector3Array()
	if dm.active:
		for i in picked:
			lines.append_array(dm.picker.outline({"t": "laid", "i": i}))
	_marks.visible = not lines.is_empty()
	if _marks.visible and hash(lines) != _drawn:
		_drawn = hash(lines)
		_marks.mesh = dm.picker._line_mesh(lines)
