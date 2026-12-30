extends Node
# File > Add a saved scene... : a whole saved scene in the hand, moved and turned over the open one,
# snapped to its corners and edges, and put down as one undo step (scene_join.gd works out the
# result; rules-bot/joins.js brings its creatures and laid items). Its settings are in Tool settings.

const Join := preload("res://scene_join.gd")
const SceneWarm := preload("res://scene_warm.gd")
const GameWindow := preload("res://game_window.gd")
const InputActions := preload("res://input_actions.gd")
const NEAR := 0.8              # squares: how close corners and edges have to be to snap (more from far away)
const FREE := Color(0.3, 1.0, 0.5)
const SNAPPED := Color(1.0, 0.85, 0.2)

var dm                         # dm_mode.gd
var piece := {}                # scene_join.gd piece(); {} = nothing in hand
var taken: Array = []          # names of the open scene's creatures
var at := Vector2.ZERO         # where its pivot goes
var turn := 0.0                # radians, as Vector2.rotated
var id := ""                   # its own, kept while it is put somewhere else
var step = null                # the undo step that put it down; null = still in the hand
var busy := false              # being put down
var node: MeshInstance3D       # its outline
var _mat: StandardMaterial3D
var _there := {}               # what it snaps to: {corners: {height: {cell: points}}, edges: by_direction}
var _of: Array = []            # the state of the scene _there was made of
var _warm: SceneWarm = null    # keeps what was read for it
var _filling := false
var dialog: ConfirmationDialog
var search: LineEdit
var list: ItemList
var note: Label
var title: Label
var x_box: SpinBox
var z_box: SpinBox
var turn_box: SpinBox
var y_box: SpinBox
var place_row: Control         # X and Z: once it is down
var ground_check: CheckBox
var walls_check: CheckBox
var again: Button


func build(owner_dm, part: VBoxContainer) -> void:
	dm = owner_dm
	title = dm._label(part, "")
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	place_row = dm.builder._row(part, "Middle X, Z")
	x_box = dm.builder._spin(place_row, -1000.0, 1000.0, 1.0, 0.0)
	z_box = dm.builder._spin(place_row, -1000.0, 1000.0, 1.0, 0.0)
	for b in [x_box, z_box]:
		b.allow_lesser = true
	x_box.tooltip_text = "Where the middle of the added scene is, in squares."
	z_box.tooltip_text = "Where the middle of the added scene is, in squares (the other way)."
	turn_box = dm.builder._spin(dm.builder._row(part, "Turned by (degrees)"), -360.0, 360.0, 15.0, 0.0)
	turn_box.allow_lesser = true
	turn_box.tooltip_text = "Any angle. What lies on whole squares (effects, trigger zones, roof squares) goes to the squares it comes nearest to."
	y_box = dm.builder._spin(dm.builder._row(part, "At height"), 0.0, 100.0, 1.0, 0.0)
	y_box.tooltip_text = "The height its lowest storey gets: 0 = on the ground. Above or below it, its ground and effects stay out."
	y_box.allow_lesser = true
	ground_check = CheckBox.new()
	ground_check.text = "Its ground too"
	ground_check.button_pressed = true
	ground_check.focus_mode = Control.FOCUS_NONE
	ground_check.tooltip_text = "Its hills, paths and what the land is made of take the place of the ground here; at the rim one runs over into the other. Off: it stands on the ground that is here."
	part.add_child(ground_check)
	walls_check = CheckBox.new()
	walls_check.text = "Keep walls where rooms touch"
	walls_check.button_pressed = true
	walls_check.focus_mode = Control.FOCUS_NONE
	walls_check.tooltip_text = "On: a wall stays between its rooms and the rooms here that it touches, with its doors. Off: they become one room, as when you draw rooms side by side."
	part.add_child(walls_check)
	var row: HFlowContainer = dm.builder._row(part, "")
	again = dm._button(row, "Move with the mouse", take_up)
	again.tooltip_text = "Take it up again: it goes along with the mouse until you click."
	dm._button(row, "Done", done).tooltip_text = "Leave it there and go back to Select, with all of it picked."
	for b in [x_box, z_box, turn_box, y_box]:
		b.value_changed.connect(func(_v): _typed())
	for b in [ground_check, walls_check]:
		b.toggled.connect(func(_on): _typed())


# ---------------- Choosing the scene ----------------

func ask() -> void:
	dm.get_viewport().gui_release_focus()
	if dialog == null:
		dialog = ConfirmationDialog.new()
		dialog.title = "Add a saved scene"
		dialog.ok_button_text = "Add"
		var box := VBoxContainer.new()
		dialog.add_child(box)
		search = LineEdit.new()
		search.placeholder_text = "Search"
		search.text_changed.connect(func(_t): fill())
		box.add_child(search)
		list = ItemList.new()
		list.custom_minimum_size = Vector2(320, 260)
		list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		list.item_activated.connect(func(_i): dialog.hide(); _chosen())
		box.add_child(list)
		note = dm._label(box, "")
		dialog.confirmed.connect(_chosen)
		dm.ui.add_child(dialog)
	search.text = ""
	fill()
	dm.send.call({"type": "scene-list"})  # fresh names; the list refills when they arrive
	GameWindow.popup_kept(dialog, "gm.join", dialog.get_contents_minimum_size())


func fill() -> void:
	if dialog == null:
		return
	list.clear()
	var f := search.text.strip_edges().to_lower()
	for n in dm.scene_names:
		if f == "" or str(n).to_lower().contains(f):
			list.add_item(str(n))
	note.text = "No saved scenes yet." if dm.scene_names.is_empty() else ("No scene matches the search." if list.item_count == 0 else "")


func _chosen() -> void:
	var picked := list.get_selected_items()
	if picked.is_empty():
		dm._status("Pick a scene in File > Add a saved scene... first.")
		return
	var n := list.get_item_text(picked[0])
	dm._status("Getting '%s' ..." % n)
	dm.send.call({"type": "scene-piece", "name": n, "into": dm.loaded_scene})


# The rules bot sent it: it is in the hand now.
func arrived(msg: Dictionary) -> void:
	var data = msg.get("scene")
	if not data is Dictionary:
		dm._status("That scene file is damaged.")
		return
	var p := Join.piece(str(msg.get("name", "")), data, msg.get("logic", {}), msg.get("creatures", []))
	if p["empty"]:
		dm._status("The scene '%s' is empty." % p["name"])
		return
	piece = p
	taken = msg.get("taken", [])
	id = "join%d" % (Time.get_unix_time_from_system() * 1000.0)
	step = null
	busy = false
	turn = 0.0
	at = Vector2(dm.focus.x, dm.focus.z).round()
	_of = []
	var what: Array = []
	var s: Dictionary = p["scene"]
	for w in [[s["rooms"].size(), "room"], [s["props"].size(), "object"], [msg.get("creatures", []).size(), "creature"], [int(msg.get("items", 0)), "laid item"], [p["logic"].get("triggers", []).size(), "trigger"]]:
		if w[0] > 0:
			what.append("%d %s%s" % [w[0], w[1], "" if w[0] == 1 else "s"])
	title.text = "%s: %s" % [p["name"], ", ".join(what) if not what.is_empty() else "nothing built"]
	ground_check.visible = p["ground"]
	if not dm.edit_mode:
		dm._set_edit_mode(true)
	dm._set_tool("join")
	for b in dm.tool_buttons.values():
		b.set_pressed_no_signal(false)
	dm.panels.open_window("dm.tool")
	_draw()
	_show()
	_warm = SceneWarm.new(dm.view)
	_warm.run(s)
	dm._status(InputActions.fmt("Click where it goes: corners and edges snap ({no_snap}: free). {rotate} / {rotate_back} turn it, Ctrl+wheel by 15°, any angle in Tool settings. Right click or {cancel} lets go of it."))


# ---------------- In the hand ----------------

func holding() -> bool:
	return not piece.is_empty() and step == null


# Mouse and keys while the tool is on; true = used.
func input(event: InputEvent) -> bool:
	if piece.is_empty() or busy:
		return event is InputEventMouseButton and busy
	if event is InputEventKey:
		if InputActions.is_typing(dm):
			return false
		if event.is_action_pressed("cancel"):
			done()
			return true
		if event.is_action_pressed("rotate"):
			_turn_by(-PI / 2.0 if event.is_action_pressed("rotate_back") else PI / 2.0)
			return true
		return false
	if event is InputEventMouseMotion:
		if step == null:
			_follow(event.position)
		return false
	if not event is InputEventMouseButton or not event.pressed:
		return event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and (event.ctrl_pressed or event.meta_pressed):
		_turn_by(PI / 12.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -PI / 12.0)
		return true
	if event.button_index == MOUSE_BUTTON_RIGHT:
		done()
		return true
	if event.button_index == MOUSE_BUTTON_LEFT:
		if step == null:
			_follow(event.position)
			put_down()
		return true
	return false


func _turn_by(by: float) -> void:
	turn = wrapf(turn + by, -PI, PI)
	if absf(turn / (PI / 12.0) - roundf(turn / (PI / 12.0))) < 0.001:
		turn = roundf(turn / (PI / 12.0)) * PI / 12.0  # (no sum of small errors)
	if step != null:
		_put_again()
	else:
		_follow(dm.get_viewport().get_mouse_position())
		_show()


func _follow(screen: Vector2) -> void:
	var from: Vector3 = dm.camera.project_ray_origin(screen)
	var p = Plane(Vector3.UP, y_box.value).intersects_ray(from, dm.camera.project_ray_normal(screen))
	if p == null:
		return
	var free := Input.is_action_pressed("no_snap")
	var raw := Vector2(p.x, p.z)
	at = raw.snapped(Vector2(0.01, 0.01)) if free else raw.round()
	var hit := {} if free else _snap(raw)
	if not hit.is_empty():
		at = hit["at"]
	_mat.albedo_color = FREE if hit.is_empty() else SNAPPED
	_put_node()


# What the piece's corners and edges are near of, with its pivot at `raw`: {at: its pivot then}, or {}.
func _snap(raw: Vector2) -> Dictionary:
	_look_around()
	var reach := maxf(NEAR, dm.zoom * 0.02)
	var spin := Join.spin_of(piece, raw, turn)
	var best := INF
	var by := Vector2.ZERO
	for y in piece["outline"]["corners"]:
		var there: Dictionary = _there["corners"].get(snappedf(float(y) + y_box.value, 0.01), {})
		if there.is_empty():
			continue
		for c in piece["outline"]["corners"][y]:
			var q: Vector2 = spin * c
			var cell := Vector2i((q / 2.0).floor())
			for dx in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					for t in there.get(cell + Vector2i(dx, dz), []):
						var far: float = q.distance_to(t)
						if far < best:
							best = far
							by = t - q
	if best <= minf(reach, 2.0):
		return {"at": raw + by}
	# No corner: along the nearest edge, and along a second one across it.
	var on := _nearest_edge(spin, reach, Vector2.ZERO)
	if on.is_empty():
		return {}
	var n: Vector2 = on["d"].orthogonal()
	var d: Vector2 = on["d"]
	var to: Vector2 = raw + on["by"]
	var second := _nearest_edge(Join.spin_of(piece, to, turn), reach, d)
	if not second.is_empty():
		return {"at": to + second["by"]}
	return {"at": n * to.dot(n) + d * roundf(to.dot(d))}  # along it by whole squares


# across: only edges at right angles to this direction (zero = any).
func _nearest_edge(spin: Transform2D, reach: float, across: Vector2) -> Dictionary:
	var best := {}
	var far := INF
	for e in piece["outline"]["edges"]:
		var a: Vector2 = spin * (e[0] as Vector2)
		var b: Vector2 = spin * (e[1] as Vector2)
		var d := (b - a).normalized()
		if across != Vector2.ZERO and absf(d.dot(across)) > 0.01:
			continue
		for x in Join.alongside(_there["edges"], a, b, float(e[2]) + y_box.value, reach):
			var l: float = (x[0] as Vector2).length()
			if l < far:
				far = l
				best = {"by": x[0], "d": d}
	return best


# The open scene's corners and edges, worked out again when it changed.
func _look_around() -> void:
	var now := [dm.loaded_scene, dm.undo_stack.size(), dm.redo_stack.size(), dm.view._load_gen]
	if now == _of:
		return
	_of = now
	var o := Join.outline(dm.view.to_data())
	var cells := {}
	for y in o["corners"]:
		cells[y] = {}
		for c in o["corners"][y]:
			cells[y].get_or_add(Vector2i((c / 2.0).floor()), []).append(c)
	_there = {"corners": cells, "edges": Join.by_direction(o["edges"])}


# ---------------- Its outline ----------------

func _draw() -> void:
	if node == null:
		node = MeshInstance3D.new()
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.no_depth_test = true
		node.material_override = _mat
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dm.view.add_child(node)
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var line := func(a: Vector2, b: Vector2, y: float) -> void:
		im.surface_add_vertex(Vector3(a.x, y + 0.05, a.y))
		im.surface_add_vertex(Vector3(b.x, y + 0.05, b.y))
	for e in piece["outline"]["edges"]:
		line.call(e[0], e[1], e[2])
	for o in piece["scene"]["props"]:
		var q := Vector2(o[1], o[2])
		var y := float(o[8]) if o.size() > 8 and float(o[8]) != -1.0 else 0.0
		line.call(q - Vector2(0.2, 0.0), q + Vector2(0.2, 0.0), y)
		line.call(q - Vector2(0.0, 0.2), q + Vector2(0.0, 0.2), y)
	var r: Rect2 = piece["land"] if piece["ground"] and ground_check.button_pressed else piece["box"].grow(0.25)
	var ring := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		line.call(ring[i], ring[(i + 1) % 4], 0.0)
	im.surface_end()
	node.mesh = im
	_mat.albedo_color = FREE
	_put_node()


func _put_node() -> void:
	var p: Vector2 = piece["pivot"]
	node.transform = Transform3D(Basis(Vector3.UP, -turn), Vector3(at.x, y_box.value, at.y)) * Transform3D(Basis(), Vector3(-p.x, 0.0, -p.y))
	node.visible = step == null


func _show() -> void:
	_filling = true
	x_box.value = at.x
	z_box.value = at.y
	turn_box.value = rad_to_deg(turn)
	_filling = false
	place_row.visible = step != null
	again.visible = step != null
	ground_check.disabled = absf(y_box.value) > 0.009


func _typed() -> void:
	if _filling or piece.is_empty() or busy:
		return
	turn = deg_to_rad(turn_box.value)
	if step != null:
		at = Vector2(x_box.value, z_box.value)
		_put_again()
	else:
		_draw()
		_show()


# ---------------- Putting it down ----------------

func put_down() -> void:
	busy = true
	dm._status("Adding '%s' ..." % piece["name"])
	await dm.get_tree().process_frame
	await dm.standing()
	dm.undo_mark("Add scene")
	var before: Dictionary = dm.undo_pending
	var r := Join.joined(before, piece, at, turn, y_box.value, ground_check.button_pressed and piece["ground"], walls_check.button_pressed, id, taken)
	if not await dm._go_to(before, {"scene": r["scene"], "logic": r["logic"]}):
		step = null  # stopped by the GM: it isn't there, it can be put down again
		busy = false
		return
	dm.undo_pending = before  # (a load forgets it)
	dm.undo_commit()
	step = dm.undo_stack.back()
	busy = false
	_put_node()
	_show()
	dm._status("Added '%s'. %s takes it away again.%s%s" % [piece["name"], InputActions.key_text("undo"),
			" Its carved caves stay out: they can't be moved into another scene yet." if piece["scene"].has("rock") else "",
			"" if r["left_out"] == 0 else " %d things that lie on squares had no place at that height or on that square." % r["left_out"]])


# Somewhere else: as if it had never been where it is, in the same undo step.
func _put_again() -> void:
	await dm.standing()
	if not _still_last():
		return
	busy = true
	await dm.undo_step(false)
	if _is_last():  # stopped by the GM: it stays where it was
		busy = false
		return
	await put_down()


func _is_last() -> bool:
	return step != null and not dm.undo_stack.is_empty() and is_same(dm.undo_stack.back(), step)


# Whether undo would take just this away. Something may have been changed without a step so far (the
# scene's music): it gets its step now, and what was put down is Select's from then on.
func _still_last() -> bool:
	var cur: Dictionary = dm._snapshot()
	dm._record_unrecorded(cur)
	dm.undo_last = cur
	if _is_last():
		return true
	done()
	dm._status("Something else in the scene was changed since, so it stays where it is. It is picked: move and turn it with Select.")
	return false


func take_up() -> void:
	if busy:
		return
	await dm.standing()
	if busy or not _still_last():
		return
	busy = true
	await dm.undo_step(false)
	if _is_last():  # stopped by the GM: it stays where it was
		busy = false
		return
	busy = false
	step = null
	_draw()
	_show()
	dm._status(InputActions.fmt("Click where it goes. {no_snap}: no snapping."))


# Back to Select; what was put down is picked.
func done() -> void:
	var there := step != null
	let_go()
	dm._set_tool("select")
	if there:
		for j in dm.joins:
			if j["id"] == id:
				dm.builder.clear_selection()
				dm.builder.add_groups(j["g"])
				dm.builder._show_marks()


func let_go() -> void:
	piece = {}
	step = null
	_there = {}
	_of = []
	_warm = null
	if node != null:
		node.visible = false


func _process(_delta: float) -> void:
	if piece.is_empty() or busy:
		return
	if dm.tool != "join" or not dm.active:
		if dm.edit_mode:
			let_go()  # another tool was taken: what is down stays
		elif node != null:
			node.visible = false
	elif step != null and not _is_last():
		done()  # undone, or something else was changed since
