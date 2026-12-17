extends Node
# Scene builder tools for shape rooms (roadmap step 7), used by dm_mode.gd:
#   Room:  drag a rectangle or circle, or click the corners of a polygon
#          (click the first corner again, or Enter, to close it; Esc cancels).
#          Overlapping rooms merge into one; "Cut" rooms take floor away.
#          Right click a room removes it; Ctrl+Z removes the last room.
#   Door:  click a room wall to put a doorway, door or hidden door there (the
#          kind, lock and name in the panel); click one to pick and change it;
#          right click removes it. "Open / close" works on the shown scene.
#   Roof:  drag over grid floor squares to roof them (right drag removes);
#          click inside a room to switch its roof on or off.
#   Line:  drag a straight wall at any angle; right click removes one.
#   Select: click a room (inside it), one of its walls, a line wall (or its
#          end), or an object; Shift adds; drag on empty ground draws a box.
#          Drag the selection to move it (a room wall drags that side of its
#          room). R turns it, Delete removes it, Ctrl+G locks it together
#          (picking one then picks all), Ctrl+Shift+G unlocks.
#   Wall piece: click a wall (Shift adds) to pick that whole edge of its room
#          or line wall; then set its type (removed, window, glass, force field,
#          phantom, invisible) or texture each of its six faces. Delete
#          removes the piece's wall; right click or Esc clears the pick.
#   Ramp:  drag from the low end: a ramp or stairs (kind, width and climb in the
#          panel) from this level up (or down) by "Climb"; right click removes one.
# Level: everything is built on the level (height) set at the top of the panel;
# "Hide higher levels" lets the DM look inside. Players walk up ramps and stairs.
# Wall height and bumpiness in the panel apply to new rooms and lines, and to
# whatever is selected.
# The Rooms panel also holds the scene's sky and the DM's "show roofs" switch.

const SceneView := preload("res://scene_view.gd")
const Rooms := preload("res://rooms.gd")
const TOOLS := ["room", "door", "roof", "line", "select", "piece", "ramp"]

var dm                          # dm_mode.gd (camera, view, panels, specs)
var view: SceneView
var panel: PanelContainer
var shape_list: OptionButton    # rectangle / circle / polygon
var op_list: OptionButton       # add / cut
var roof_check: CheckBox
var show_roofs: CheckBox
var sky_list: OptionButton      # item metadata = sky id or "file:..." picture
var help: Label

var drag_from = null            # Vector2 where a rectangle/circle drag began
var poly: PackedVector2Array    # polygon corners clicked so far
var outline: MeshInstance3D     # preview of the room being drawn
var outline_mat: StandardMaterial3D
var roofing := 0                # 1 = adding roof squares, 2 = removing (while dragging)
var height_spin: SpinBox
var bump_slider: HSlider
var bump_size: HSlider
var style_list: OptionButton    # wall style (item metadata = style id)
var line_from = null            # Vector2 where a line wall drag began

# Selection (Select tool). Each entry: {"t": "room"|"edge"|"line"|"end"|"prop", "i": index
# or prop id, "e": edge index or line end 0/1}.
var sel: Array = []
var moving := false
var move_from := Vector2.ZERO
var move_snap: Dictionary = {}  # copies of what moves, taken when the drag starts
var box_from = null             # screen point where a selection box began
var marks: MeshInstance3D       # outlines of the selection
var _syncing := false           # filling the controls from the selection
var piece_sel: Array = []       # Wall piece tool: picked edges [[a, b], ...]
var piece_box: VBoxContainer    # its controls (shown with the tool)
var piece_type: OptionButton    # item metadata = wall type id
var pass_opts := {}             # "lb"/"sb" -> OptionButton: light / sound through this wall piece
var piece_marks: MeshInstance3D
var door_box: VBoxContainer     # Door tool controls
var door_kind: OptionButton     # item metadata = kind id
var door_lock: CheckBox
var door_name: LineEdit
var door_sel := -1              # the picked door (index in view.doors)
var level_spin: SpinBox         # the level being built on (height in metres)
var hide_above: CheckBox
var ramp_box: VBoxContainer     # Ramp tool controls
var ramp_kind: OptionButton
var ramp_width: SpinBox
var ramp_climb: SpinBox
var room_box: VBoxContainer     # New room options (Room tool)
var wall_box: VBoxContainer     # wall height and roughness (Room, Wall, Select)
var sel_box: HBoxContainer      # Group / Ungroup / Delete (Select)
var ramp_from = null            # Vector2 where a ramp drag began


func setup(owner_dm, v: SceneView) -> void:
	dm = owner_dm
	view = v
	outline_mat = StandardMaterial3D.new()
	outline_mat.albedo_color = Color(0.3, 0.8, 1.0, 0.6)
	outline_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	outline_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	outline = MeshInstance3D.new()
	outline.material_override = outline_mat
	outline.visible = false
	add_child(outline)
	var mark_mat := StandardMaterial3D.new()
	mark_mat.albedo_color = Color(1.0, 0.6, 0.1)
	mark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mark_mat.no_depth_test = true
	marks = MeshInstance3D.new()
	marks.material_override = mark_mat
	add_child(marks)
	piece_marks = MeshInstance3D.new()
	piece_marks.material_override = mark_mat
	add_child(piece_marks)
	_build_panel()


func _build_panel() -> void:
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	# Below the Textures panel (both show with the Room and Line tools).
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	dm.ui.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	_head(box, "LEVEL")
	var lrow := HBoxContainer.new()
	box.add_child(lrow)
	_text(lrow, "Build at height (m)")
	level_spin = _spin(lrow, 0.0, SceneView.MAX_LEVEL, 0.5, 0.0)
	level_spin.tooltip_text = "The floor height you build on. Use 3 or more for an upper storey; connect levels with the Stairs tool."
	level_spin.value_changed.connect(func(_v): _set_level())
	hide_above = CheckBox.new()
	hide_above.text = "Hide what's above"
	hide_above.tooltip_text = "Hide everything built higher than this level, so you can see in."
	hide_above.button_pressed = true
	hide_above.focus_mode = Control.FOCUS_NONE
	hide_above.toggled.connect(func(_on): _set_level())
	lrow.add_child(hide_above)
	room_box = VBoxContainer.new()
	box.add_child(room_box)
	_head(room_box, "NEW ROOM")
	var row := HBoxContainer.new()
	room_box.add_child(row)
	_text(row, "Shape")
	shape_list = _options(row, ["Rectangle", "Circle", "Polygon"])
	shape_list.tooltip_text = "Polygon: click each corner, then click the first corner again or press Enter."
	shape_list.item_selected.connect(func(_i): cancel())
	op_list = _options(row, ["Add room", "Cut a hole"])
	op_list.tooltip_text = "Cut a hole removes floor and walls where you draw (for pillars, pits, odd shapes)."
	roof_check = CheckBox.new()
	roof_check.text = "Give it a roof"
	roof_check.tooltip_text = "Players see roofs; you only see them with \"Show roofs\" ticked."
	roof_check.focus_mode = Control.FOCUS_NONE
	room_box.add_child(roof_check)
	wall_box = VBoxContainer.new()
	box.add_child(wall_box)
	_head(wall_box, "WALLS (new ones, or the selection)")
	var hrow := HBoxContainer.new()
	wall_box.add_child(hrow)
	_text(hrow, "Height (m)")
	height_spin = SpinBox.new()
	height_spin.min_value = 0.5
	height_spin.max_value = 8.0
	height_spin.step = 0.25
	height_spin.value = SceneView.WALL_HEIGHT
	height_spin.tooltip_text = "Wall height for new rooms and walls; with Select & move, changes the picked ones."
	height_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	height_spin.value_changed.connect(func(_v): _apply_look())
	hrow.add_child(height_spin)
	var brow := HBoxContainer.new()
	wall_box.add_child(brow)
	_text(brow, "Roughness")
	bump_slider = _slider(brow, 0.0, 1.0, 0.0)
	bump_slider.tooltip_text = "0 = smooth walls and floor; higher = bumpy, cave-like."
	_text(brow, "Lumps")
	bump_size = _slider(brow, 0.2, 4.0, 1.0)
	bump_size.tooltip_text = "Size of the bumps: small = gravelly, large = big rolling lumps."
	var strow := HBoxContainer.new()
	wall_box.add_child(strow)
	_text(strow, "Style")
	style_list = OptionButton.new()
	style_list.focus_mode = Control.FOCUS_NONE
	style_list.tooltip_text = "Plain walls, or simple designs: arched doorways, timber frame, battlements on top, pillars.\nApplies to new rooms and walls, and to the picked ones (Select & move). Bumpy walls stay plain."
	for k in SceneView.WALL_STYLES:
		style_list.add_item(SceneView.WALL_STYLES[k])
		style_list.set_item_metadata(style_list.item_count - 1, k)
	style_list.item_selected.connect(func(_i): _apply_look())
	strow.add_child(style_list)
	sel_box = HBoxContainer.new()
	box.add_child(sel_box)
	dm._button(sel_box, "Group", lock_selection).tooltip_text = "Lock the picked things together: picking one picks all (Ctrl+G)."
	dm._button(sel_box, "Ungroup", unlock_selection).tooltip_text = "Undo Group for the picked things (Ctrl+Shift+G)."
	dm._button(sel_box, "Delete", delete_selection).tooltip_text = "Delete the picked things (Delete key)."
	_head(box, "VIEW")
	show_roofs = CheckBox.new()
	show_roofs.text = "Show roofs to me"
	show_roofs.tooltip_text = "Only changes your view. Players always see roofs."
	show_roofs.focus_mode = Control.FOCUS_NONE
	show_roofs.toggled.connect(func(on: bool): view.show_roofs(on))
	box.add_child(show_roofs)
	var srow := HBoxContainer.new()
	box.add_child(srow)
	var l := Label.new()
	l.text = "Sky"
	srow.add_child(l)
	sky_list = OptionButton.new()
	sky_list.focus_mode = Control.FOCUS_NONE
	sky_list.tooltip_text = "The sky and light of the whole scene. Pictures from Foundry can be skies too."
	for k in [["dark", "Dark (no sky)"], ["day", "Day"], ["dusk", "Dusk"], ["night", "Night"], ["overcast", "Overcast"]]:
		sky_list.add_item(k[1])
		sky_list.set_item_metadata(sky_list.item_count - 1, k[0])
	sky_list.item_selected.connect(_on_sky)
	srow.add_child(sky_list)
	piece_box = VBoxContainer.new()
	piece_box.visible = false
	box.add_child(piece_box)
	piece_box.add_child(HSeparator.new())
	var prow := HBoxContainer.new()
	piece_box.add_child(prow)
	_text(prow, "Make this wall")
	piece_type = OptionButton.new()
	piece_type.focus_mode = Control.FOCUS_NONE
	for t in SceneView.WALL_TYPES:
		piece_type.add_item(SceneView.WALL_TYPES[t])
		piece_type.set_item_metadata(piece_type.item_count - 1, t)
	piece_type.item_selected.connect(func(i: int):
		if not _syncing and not piece_sel.is_empty():
			view.set_piece_type(piece_sel, str(piece_type.get_item_metadata(i))))
	prow.add_child(piece_type)
	for k in [["lb", "Light"], ["sb", "Sound"]]:
		var passrow := HBoxContainer.new()
		piece_box.add_child(passrow)
		_text(passrow, k[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		for t in ["as the wall type says", "passes through", "is blocked"]:
			o.add_item(t)
		o.tooltip_text = "Default: windows, glass, openings and invisible walls let light through; phantom walls, openings,\nwindows, force fields and invisible walls let sound through."
		var key: String = k[0]
		o.item_selected.connect(func(i: int):
			if not _syncing and not piece_sel.is_empty():
				view.set_piece_pass(piece_sel, key, [-1, 0, 1][i]))
		passrow.add_child(o)
		pass_opts[key] = o
	_text(piece_box, "Paint one face with the texture picked in Textures & objects:")
	var frow := HFlowContainer.new()
	piece_box.add_child(frow)
	for f in SceneView.FACES.size():
		dm._button(frow, SceneView.FACES[f], func(): _paint_piece(f))
	dm._button(frow, "All faces", func(): _paint_piece(-1))
	dm._button(frow, "Back to plain wall", func():
		view.reset_pieces(piece_sel)
		_sync_piece())
	door_box = VBoxContainer.new()
	door_box.visible = false
	box.add_child(door_box)
	door_box.add_child(HSeparator.new())
	var drow := HBoxContainer.new()
	door_box.add_child(drow)
	_text(drow, "Door type")
	door_kind = OptionButton.new()
	door_kind.focus_mode = Control.FOCUS_NONE
	for k in SceneView.DOOR_KINDS:
		door_kind.add_item(SceneView.DOOR_KINDS[k])
		door_kind.set_item_metadata(door_kind.item_count - 1, k)
	door_kind.select(1)
	door_kind.item_selected.connect(func(_i): _door_changed())
	drow.add_child(door_kind)
	door_lock = CheckBox.new()
	door_lock.text = "Locked"
	door_lock.tooltip_text = "Players can't open it; you and trigger scripts can."
	door_lock.focus_mode = Control.FOCUS_NONE
	door_lock.toggled.connect(func(_on): _door_changed())
	drow.add_child(door_lock)
	var nrow := HBoxContainer.new()
	door_box.add_child(nrow)
	_text(nrow, "Name (used by scripts)")
	door_name = LineEdit.new()
	door_name.placeholder_text = "e.g. Gate"
	door_name.custom_minimum_size = Vector2(120, 0)
	door_name.max_length = 40
	door_name.text_submitted.connect(func(_t):
		_door_changed()
		door_name.release_focus())
	door_name.focus_exited.connect(_door_changed)
	nrow.add_child(door_name)
	dm._button(door_box, "Open / close it now (for players)", func():
		if door_sel >= 0 and door_sel < view.doors.size():
			var key := view.door_key(door_sel)
			dm.send.call({"type": "door-use", "key": key, "open": not view.door_open.has(key)}))
	ramp_box = VBoxContainer.new()
	ramp_box.visible = false
	box.add_child(ramp_box)
	ramp_box.add_child(HSeparator.new())
	var rrow := HBoxContainer.new()
	ramp_box.add_child(rrow)
	ramp_kind = _options(rrow, ["Ramp", "Stairs"])
	ramp_kind.select(1)
	_text(rrow, "Width (m)")
	ramp_width = _spin(rrow, 0.5, 8.0, 0.5, 1.5)
	var rrow2 := HBoxContainer.new()
	ramp_box.add_child(rrow2)
	_text(rrow2, "Rises by (m; minus goes down)")
	ramp_climb = _spin(rrow2, -SceneView.MAX_LEVEL, SceneView.MAX_LEVEL, 0.25, 3.0)
	help = Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.custom_minimum_size = Vector2(260, 0)
	box.add_child(help)
	dm.panels.register(panel, "dm.rooms", "Tool options", box)
	dm.panels.set_hint("dm.rooms", "Build mode: Room, Wall, Door, Stairs, Roof, Select & move or Wall style tool")


func _spin(parent: Node, lo: float, hi: float, step: float, v: float) -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = lo
	sp.max_value = hi
	sp.step = step
	sp.value = v
	sp.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(sp)
	return sp


# Build on another level: clicks land at that height; higher levels can hide.
func _set_level() -> void:
	cancel()
	clear_pieces()
	door_sel = -1
	view.edit_level = level_spin.value
	view.show_levels(level_spin.value if hide_above.button_pressed else INF)
	for n in [outline, marks, piece_marks]:
		(n as Node3D).position.y = level_spin.value
	dm.focus.y = level_spin.value
	dm._update_camera()
	dm._status("Building on level %.1f m." % level_spin.value)


func _head(parent: Node, t: String) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 12)
	l.modulate = Color(0.75, 0.8, 0.9)
	parent.add_child(l)


func _text(parent: Node, t: String) -> void:
	var l := Label.new()
	l.text = t
	parent.add_child(l)


func _slider(parent: Node, lo: float, hi: float, v: float) -> HSlider:
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.05
	s.value = v
	s.custom_minimum_size = Vector2(70, 0)
	s.focus_mode = Control.FOCUS_NONE
	s.value_changed.connect(func(_v): _apply_look())
	parent.add_child(s)
	return s


func _bump() -> Array:
	return [bump_slider.value, bump_size.value]


func _style() -> String:
	return str(style_list.get_item_metadata(maxi(style_list.selected, 0)))


func _options(parent: Node, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	for t in items:
		o.add_item(t)
	parent.add_child(o)
	return o


# Pictures from the textures list can be skies too ("Sky: name").
func set_sky_pictures(files: Array) -> void:
	for i in range(sky_list.item_count - 1, 4, -1):
		sky_list.remove_item(i)
	for f in files:
		sky_list.add_item("Picture: " + str(f).trim_prefix("file:"))
		sky_list.set_item_metadata(sky_list.item_count - 1, str(f))
	sync_sky()


# Shows the loaded scene's sky in the list.
func sync_sky() -> void:
	var want: String = view.sky.get("t", view.sky["k"]) if view.sky["k"] == "image" else view.sky["k"]
	for i in sky_list.item_count:
		if str(sky_list.get_item_metadata(i)) == want:
			sky_list.select(i)
			return
	sky_list.select(0)


func _on_sky(i: int) -> void:
	var id := str(sky_list.get_item_metadata(i))
	view.set_sky({"k": "image", "t": id} if id.begins_with("file:") else {"k": id})


func set_help(tool: String) -> void:
	piece_box.visible = tool == "piece"
	door_box.visible = tool == "door"
	ramp_box.visible = tool == "ramp"
	room_box.visible = tool == "room"
	wall_box.visible = tool in ["room", "line", "select"]
	sel_box.visible = tool == "select"
	if tool != "door":
		door_sel = -1
	if tool != "piece":
		clear_pieces()
	match tool:
		"ramp":
			help.text = "Drag from the bottom end to the top end: a ramp or stairs climbing by \"Climb\" from this level (set the next level to build the floor up there; open the wall at the top with a doorway or Wall style > Opening). Right click: remove one."
		"piece":
			help.text = "Click a wall: pick that whole side of its room or line wall (Shift adds more). Then pick a wall type or texture its faces. Front faces the floor. Delete: remove the wall there. Esc or right click: drop the pick. Players never see the coloured marks."
		"room":
			help.text = "Left drag: draw a room (Polygon: click corners, click the first again or Enter to close). Overlapping rooms merge. Right click: remove a room. Ctrl+Z: remove the last one. Floor and wall textures come from Textures & objects."
		"door":
			help.text = "Left click a wall: a doorway, door or hidden door (pick the kind first). Click an existing one to pick it and change its kind, lock or name. Right click: remove it. Locked doors open only for you and for scripts."
		"roof":
			help.text = "Drag over grid floors: roof squares (right drag removes; Brush size counts). Click inside a room: roof on/off."
		"line":
			help.text = "Left drag: a straight wall (Shift: no snapping). Right click: remove a wall."
		"select":
			help.text = "Click: pick a room, a wall, a wall's end or an object (Shift adds). Drag empty ground: box. Drag: move. R: turn. Delete. Ctrl+G: lock together, Ctrl+Shift+G: unlock. The height and bump controls change the selection."


# ---------------- Input from dm_mode ----------------

func _snap(p: Vector3) -> Vector2:
	# Rooms snap to the grid's edges and centres, so they meet grid walls.
	return Vector2(snappedf(p.x, 0.5), snappedf(p.z, 0.5))


func press(tool: String, p: Vector3, right: bool) -> void:
	var q := _snap(p)
	match tool:
		"room":
			if right:
				if poly.size() > 0 or drag_from != null:
					cancel()
				elif view.remove_room(view.room_at(Vector2(p.x, p.z))):
					view.prune_doors()
					dm._status("Room removed.")
				return
			if shape_list.selected == 2:
				if poly.size() >= 3 and q.distance_to(poly[0]) < 0.3:
					_finish(poly)
					return
				if poly.is_empty() or q.distance_to(poly[poly.size() - 1]) > 0.1:
					poly.append(q)
				if poly.size() >= Rooms.MAX_POINTS:
					_finish(poly)
					return
				_show_outline(poly, q, false)
			else:
				drag_from = q
		"line":
			if right:
				if view.remove_line(view.line_at(Vector2(p.x, p.z), 0.5)):
					view.prune_doors()
			else:
				line_from = q if not Input.is_key_pressed(KEY_SHIFT) else Vector2(p.x, p.z)
		"select":
			_select_press(p, right)
		"piece":
			if right:
				clear_pieces()
			else:
				_pick_piece(p)
		"ramp":
			if right:
				if view.remove_ramp(view.ramp_at(Vector2(p.x, p.z))):
					dm._status("Ramp removed.")
			else:
				ramp_from = q
		"door":
			var g := Vector2(p.x, p.z)
			if right:
				view.remove_door(g)
				door_sel = -1
				return
			var near := view.door_at(g, 0.6)
			if near >= 0:
				door_sel = near
				_sync_door()
				return
			if view.add_door(g, str(door_kind.get_item_metadata(door_kind.selected)), door_lock.button_pressed, door_name.text):
				door_sel = view.doors.size() - 1
				door_name.text = ""
				_sync_door()
			else:
				dm._status("Click on a wall to put a door there.")
		"roof":
			var c: Vector2i = dm._cell_of(p)
			var g := Vector2(p.x, p.z)
			var ri := view.room_at(g)
			if not right and ri >= 0 and not view.floors.has(SceneView.floor_key(c.x, c.y)):
				view.rooms[ri]["roof"] = not view.rooms[ri]["roof"]
				if view.rooms[ri]["r"].is_empty() and view.rooms[ri]["roof"]:
					view.rooms[ri]["r"] = dm._new_spec()
				view.rebuild_rooms()
				dm._status("Roof " + ("on." if view.rooms[ri]["roof"] else "off."))
				return
			roofing = 2 if right else 1
			_roof_cell(c)


func motion(tool: String, p: Vector3) -> void:
	var q := _snap(p)
	if tool == "room":
		if drag_from != null:
			_show_outline(_drag_shape(drag_from, q), q, true)
		elif poly.size() > 0:
			_show_outline(poly, q, false)
	elif tool == "roof" and roofing != 0:
		var held := MOUSE_BUTTON_LEFT if roofing == 1 else MOUSE_BUTTON_RIGHT
		if Input.is_mouse_button_pressed(held):
			_roof_cell(dm._cell_of(p))
		else:
			roofing = 0
	elif tool == "line" and line_from != null:
		var to: Vector2 = q if not Input.is_key_pressed(KEY_SHIFT) else Vector2(p.x, p.z)
		_show_outline(PackedVector2Array([line_from]), to, false)
	elif tool == "select":
		_select_motion(p)
	elif tool == "ramp" and ramp_from != null:
		_show_outline(PackedVector2Array([ramp_from]), q, false)


func release(tool: String, p: Vector3) -> void:
	roofing = 0
	if tool == "line" and line_from != null:
		var to: Vector2 = _snap(p) if not Input.is_key_pressed(KEY_SHIFT) else Vector2(p.x, p.z)
		if view.add_line(line_from, to, height_spin.value, dm._new_spec(), _bump(), _style()):
			dm._status("Wall added.")
		line_from = null
		outline.visible = false
		return
	if tool == "select":
		_select_release(p)
		return
	if tool == "ramp" and ramp_from != null:
		var to := _snap(p)
		var lv := view.edit_level
		if view.add_ramp(ramp_from, to, ramp_width.value, lv, clampf(lv + ramp_climb.value, 0.0, SceneView.MAX_LEVEL),
				"stairs" if ramp_kind.selected == 1 else "ramp", dm._new_spec()):
			dm._status("%s added." % ("Stairs" if ramp_kind.selected == 1 else "Ramp"))
		ramp_from = null
		outline.visible = false
		return
	if tool == "room" and drag_from != null:
		var shape := _drag_shape(drag_from, _snap(p))
		drag_from = null
		outline.visible = false
		if Rooms.area(shape) >= 0.24:
			_finish(shape)


# Enter closes a polygon, Esc cancels.
func key(tool: String, keycode: int, ctrl: bool) -> bool:
	if tool == "select":
		return _select_key(keycode, ctrl)
	if tool == "piece":
		if keycode in [KEY_DELETE, KEY_BACKSPACE] and not piece_sel.is_empty():
			view.set_piece_type(piece_sel, "none")
			_sync_piece()
			return true
		if keycode == KEY_ESCAPE:
			clear_pieces()
			return true
		return false
	if tool != "room":
		return false
	if keycode == KEY_ENTER or keycode == KEY_KP_ENTER:
		if poly.size() >= 3:
			_finish(poly)
		return true
	if keycode == KEY_ESCAPE and (poly.size() > 0 or drag_from != null):
		cancel()
		return true
	return false  # Ctrl+Z is the general undo (dm_mode.gd)


func cancel() -> void:
	poly = PackedVector2Array()
	drag_from = null
	line_from = null
	ramp_from = null
	moving = false
	box_from = null
	if dm != null and dm.box_rect != null:
		dm.box_rect.visible = false
	outline.visible = false
	if marks != null:
		clear_selection()


func _drag_shape(a: Vector2, b: Vector2) -> PackedVector2Array:
	if shape_list.selected == 1:
		return Rooms.circle(a, b)
	return Rooms.rect(a, b)


func _finish(pts: PackedVector2Array) -> void:
	var cut := op_list.selected == 1
	var spec: Dictionary = dm._new_spec()
	if not view.add_room(pts, cut, roof_check.button_pressed and not cut, spec, spec, spec, height_spin.value, _bump(), _style()):
		dm._status("That room is too small (or there are too many rooms).")
	else:
		dm._status("Room cut out." if cut else "Room added (%d rooms)." % view.rooms.size())
	cancel()


func _roof_cell(centre: Vector2i) -> void:
	for c in dm._brush_cells(centre):
		if roofing == 2:
			view.remove_roof(c.x, c.y)
		elif view.floors.has(SceneView.floor_key(c.x, c.y)):
			view.add_roof(c.x, c.y, dm._new_spec())


# Thin bars along the outline being drawn (plus a line to the mouse).
func _show_outline(pts: PackedVector2Array, mouse: Vector2, closed: bool) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var all := PackedVector2Array(pts)
	if not closed:
		all.append(mouse)
	var n := all.size()
	for i in n:
		if i == n - 1 and not closed:
			break
		var a := all[i]
		var b := all[(i + 1) % n]
		for h in [0.05, 1.0, 2.0]:
			im.surface_add_vertex(Vector3(a.x, h, a.y))
			im.surface_add_vertex(Vector3(b.x, h, b.y))
	im.surface_end()
	outline.mesh = im
	outline.visible = true


# ---------------- Selection ----------------

# Drops entries that no longer exist (deleted, or another scene loaded), and
# walls/ends of rooms/lines that are selected whole.
func _validate() -> void:
	sel = sel.filter(func(r): return (r["t"] == "prop" and view.props.has(r["i"])) \
		or (r["t"] in ["room", "edge"] and r["i"] < view.rooms.size() \
			and (r["t"] == "room" or int(r["e"]) < view.rooms[r["i"]]["pts"].size())) \
		or (r["t"] in ["line", "end"] and r["i"] < view.lines.size()))
	var whole := {}
	for r in sel:
		if r["t"] in ["room", "line"]:
			whole[r["t"] + str(r["i"])] = true
	sel = sel.filter(func(r): return not ((r["t"] == "edge" and whole.has("room" + str(r["i"]))) \
		or (r["t"] == "end" and whole.has("line" + str(r["i"])))))


func _key_of(r: Dictionary) -> String:
	return "%s:%s:%s" % [r["t"], r["i"], r.get("e", "")]


func _has(r: Dictionary) -> bool:
	for x in sel:
		if _key_of(x) == _key_of(r):
			return true
	return false


# What is under a ground point, most specific first: a line wall's end, a line
# wall, a room's wall, an object, a room's inside.
func _pick(p: Vector3) -> Variant:
	var g := Vector2(p.x, p.z)
	for i in view.lines.size():
		for k in 2:
			if (view.lines[i]["a" if k == 0 else "b"] as Vector2).distance_to(g) < 0.25:
				return {"t": "end", "i": i, "e": k}
	var li := view.line_at(g, 0.25)
	if li >= 0:
		return {"t": "line", "i": li}
	for ri in range(view.rooms.size() - 1, -1, -1):
		var pts: PackedVector2Array = view.rooms[ri]["pts"]
		for e in pts.size():
			var q := Geometry2D.get_closest_point_to_segment(g, pts[e], pts[(e + 1) % pts.size()])
			if q.distance_to(g) < 0.25:
				return {"t": "edge", "i": ri, "e": e}
	var id := view.prop_at(p)
	if id >= 0:
		return {"t": "prop", "i": id}
	var ri := view.room_at(g)
	if ri >= 0:
		return {"t": "room", "i": ri}
	return null


func _group_of(r: Dictionary) -> int:
	match r["t"]:
		"room", "edge":
			return int(view.rooms[r["i"]]["g"])
		"line", "end":
			return int(view.lines[r["i"]]["g"])
		"prop":
			return int(view.props[r["i"]]["g"])
	return 0


# Adds an item, and everything locked to it.
func _add_sel(r: Dictionary) -> void:
	var g := _group_of(r)
	if g <= 0:
		if not _has(r):
			sel.append(r)
		return
	for i in view.rooms.size():
		if int(view.rooms[i]["g"]) == g and not _has({"t": "room", "i": i}):
			sel.append({"t": "room", "i": i})
	for i in view.lines.size():
		if int(view.lines[i]["g"]) == g and not _has({"t": "line", "i": i}):
			sel.append({"t": "line", "i": i})
	for id in view.props:
		if int(view.props[id]["g"]) == g and not _has({"t": "prop", "i": id}):
			sel.append({"t": "prop", "i": id})


func _select_press(p: Vector3, right: bool) -> void:
	if right:
		clear_selection()
		return
	var found: Variant = _pick(p)
	var shift := Input.is_key_pressed(KEY_SHIFT)
	if found == null:
		if not shift:
			clear_selection()
		box_from = dm.get_viewport().get_mouse_position()
		return
	var hit: Dictionary = found
	if shift and _has(hit):
		sel = sel.filter(func(x): return _key_of(x) != _key_of(hit))
		_show_marks()
		return
	if not _has(hit) and not (hit["t"] in ["edge", "end"] and _covered(hit)):
		if not shift:
			sel.clear()
		_add_sel(hit)
	elif hit["t"] in ["edge", "end"] and not shift and sel.size() == 1:
		sel = [hit]  # a click on a selected room's wall picks just that wall
	moving = true
	move_from = _snap(p)
	_take_snapshot()
	_show_marks()
	_sync_controls()


# A wall of a room (or end of a line) that is already selected as a whole.
func _covered(r: Dictionary) -> bool:
	return _has({"t": "room" if r["t"] == "edge" else "line", "i": r["i"]})


func _select_motion(p: Vector3) -> void:
	if box_from != null:
		var a: Vector2 = box_from
		var b: Vector2 = dm.get_viewport().get_mouse_position()
		dm.box_rect.position = Vector2(minf(a.x, b.x), minf(a.y, b.y))
		dm.box_rect.size = (a - b).abs()
		dm.box_rect.visible = true
		return
	if not moving or not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		moving = false
		return
	var only_props := sel.all(func(x): return x["t"] == "prop")
	var step := 0.25 if only_props else 0.5
	var d := Vector2(p.x, p.z) - move_from
	d = Vector2(snappedf(d.x, step), snappedf(d.y, step))
	_move_by(d, 0.0, Vector2.ZERO)


func _select_release(_p: Vector3) -> void:
	moving = false
	if box_from == null:
		return
	var a: Vector2 = box_from
	var b: Vector2 = dm.get_viewport().get_mouse_position()
	box_from = null
	dm.box_rect.visible = false
	var r := Rect2(Vector2(minf(a.x, b.x), minf(a.y, b.y)), (a - b).abs())
	if r.size.length() < 6.0:
		_show_marks()
		return
	var on_screen := func(q: Vector2) -> bool:
		return r.has_point(dm.camera.unproject_position(Vector3(q.x, 0, q.y)))
	for i in view.rooms.size():
		if Array(view.rooms[i]["pts"]).all(on_screen):
			_add_sel({"t": "room", "i": i})
	for i in view.lines.size():
		if on_screen.call(view.lines[i]["a"]) and on_screen.call(view.lines[i]["b"]):
			_add_sel({"t": "line", "i": i})
	for id in view.props:
		if not view.props[id].has("world") and on_screen.call(Vector2(view.props[id]["x"], view.props[id]["z"])):
			_add_sel({"t": "prop", "i": id})
	_show_marks()
	_sync_controls()
	dm._status("%d selected." % sel.size())


# Copies of every point that moves, so a drag always starts from the original.
func _take_snapshot() -> void:
	_validate()
	last_d = Vector2(INF, INF)
	move_snap = {"rooms": {}, "lines": {}, "props": {}, "doors": {}}
	# Doors on the walls that move go with them.
	for di in view.doors.size():
		var d: Vector2 = view.doors[di]
		for r in sel:
			if _door_on(r, d):
				move_snap["doors"][di] = [d, r]
				break
	for r in sel:
		match r["t"]:
			"room", "edge":
				move_snap["rooms"][r["i"]] = PackedVector2Array(view.rooms[r["i"]]["pts"])
			"line", "end":
				move_snap["lines"][r["i"]] = [view.lines[r["i"]]["a"], view.lines[r["i"]]["b"]]
			"prop":
				var o: Dictionary = view.props[r["i"]]
				move_snap["props"][r["i"]] = [Vector2(o["x"], o["z"]), float(o["rot"])]


# Moves (and turns by `turn` around `pivot`) the selection from the snapshot.
var last_d := Vector2(INF, INF)


# True when door point d sits on an edge of what r selects.
func _door_on(r: Dictionary, d: Vector2) -> bool:
	match r["t"]:
		"room", "edge":
			var pts: PackedVector2Array = view.rooms[r["i"]]["pts"]
			for e in pts.size():
				if r["t"] == "edge" and e != int(r["e"]):
					continue
				if Geometry2D.get_closest_point_to_segment(d, pts[e], pts[(e + 1) % pts.size()]).distance_to(d) < 0.35:
					return true
		"line":
			return Geometry2D.get_closest_point_to_segment(d, view.lines[r["i"]]["a"], view.lines[r["i"]]["b"]).distance_to(d) < 0.35
	return false


func _move_by(d: Vector2, turn: float, pivot: Vector2) -> void:
	if turn == 0.0 and d == last_d:
		return  # same snapped spot as the last mouse move
	last_d = d
	var tf := func(q: Vector2) -> Vector2:
		return Rooms.snap((q - pivot).rotated(turn) + pivot + d if turn != 0.0 else q + d)
	var changed := false
	for r in sel:
		match r["t"]:
			"room":
				var src: PackedVector2Array = move_snap["rooms"][r["i"]]
				var pts := PackedVector2Array()
				for q in src:
					pts.append(tf.call(q))
				view.rooms[r["i"]]["pts"] = pts
				changed = true
			"edge":
				var src: PackedVector2Array = move_snap["rooms"][r["i"]]
				var pts := PackedVector2Array(src)
				var e: int = r["e"]
				pts[e] = Rooms.snap(src[e] + d)
				pts[(e + 1) % pts.size()] = Rooms.snap(src[(e + 1) % src.size()] + d)
				if Rooms.area(pts) >= 0.05 and not Geometry2D.triangulate_polygon(pts).is_empty():
					view.rooms[r["i"]]["pts"] = pts
				changed = true
			"line":
				var src: Array = move_snap["lines"][r["i"]]
				view.lines[r["i"]]["a"] = tf.call(src[0])
				view.lines[r["i"]]["b"] = tf.call(src[1])
				changed = true
			"end":
				var src: Array = move_snap["lines"][r["i"]]
				var k: int = r["e"]
				var moved: Vector2 = Rooms.snap(src[k] + d)
				if moved.distance_to(src[1 - k]) >= 0.25:
					view.lines[r["i"]]["a" if k == 0 else "b"] = moved
				changed = true
			"prop":
				var src: Array = move_snap["props"][r["i"]]
				var to: Vector2 = tf.call(src[0])
				view.move_prop(r["i"], to.x, to.y)
				if turn != 0.0:
					view.turn_prop(r["i"], float(src[1]) - turn)
	for di in move_snap.get("doors", {}):
		if di < view.doors.size():
			var entry: Array = move_snap["doors"][di]
			view.doors[di] = tf.call(entry[0]) if entry[1]["t"] != "edge" else Rooms.snap(entry[0] + d)
	if changed:
		view.request_rebuild()
	_show_marks()


func _select_key(keycode: int, ctrl: bool) -> bool:
	match keycode:
		KEY_DELETE, KEY_BACKSPACE:
			delete_selection()
			return true
		KEY_ESCAPE:
			clear_selection()
			return true
		KEY_R:
			if sel.is_empty():
				return false
			_take_snapshot()
			_move_by(Vector2.ZERO, PI / 2.0, _snap(_centre()))
			_take_snapshot()
			return true
		KEY_G:
			if ctrl:
				if Input.is_key_pressed(KEY_SHIFT):
					unlock_selection()
				else:
					lock_selection()
				return true
	return false


func _centre() -> Vector3:
	_validate()
	var r := Rect2()
	var first := true
	var grow := func(q: Vector2) -> void:
		if first:
			r = Rect2(q, Vector2.ZERO)
			first = false
		else:
			r = r.expand(q)
	for x in sel:
		match x["t"]:
			"room", "edge":
				for q in view.rooms[x["i"]]["pts"]:
					grow.call(q)
			"line", "end":
				grow.call(view.lines[x["i"]]["a"])
				grow.call(view.lines[x["i"]]["b"])
			"prop":
				grow.call(Vector2(view.props[x["i"]]["x"], view.props[x["i"]]["z"]))
	var c := r.get_center()
	return Vector3(c.x, 0, c.y)


# ---------------- Doors ----------------

# The picked door takes the panel's kind, lock and name.
func _door_changed() -> void:
	if _syncing or door_sel < 0 or door_sel >= view.doors.size():
		return
	var info: Dictionary = view.door_info[door_sel]
	var k := str(door_kind.get_item_metadata(door_kind.selected))
	var nm := door_name.text.strip_edges().left(40)
	if info["k"] == k and info["lock"] == door_lock.button_pressed and info["name"] == nm:
		return
	info["k"] = k
	info["lock"] = door_lock.button_pressed
	info["name"] = nm
	view.request_rebuild()
	dm._status("Door changed.")


func _sync_door() -> void:
	if door_sel < 0 or door_sel >= view.doors.size():
		return
	var info: Dictionary = view.door_info[door_sel]
	_syncing = true
	for k in door_kind.item_count:
		if str(door_kind.get_item_metadata(k)) == info["k"]:
			door_kind.select(k)
	door_lock.button_pressed = info["lock"]
	door_name.text = info["name"]
	_syncing = false
	var q: Vector2 = view.doors[door_sel]
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(Vector3(q.x, 0.05, q.y))
	im.surface_add_vertex(Vector3(q.x, 2.4, q.y))
	im.surface_end()
	piece_marks.mesh = im
	piece_marks.visible = true
	dm._status("Door picked%s." % ((": " + info["name"]) if info["name"] != "" else ""))


# ---------------- Wall pieces ----------------

func _pick_piece(p: Vector3) -> void:
	var screen: Vector2 = dm.get_viewport().get_mouse_position()
	var hit := view.room_wall_hit(dm.camera.project_ray_origin(screen), dm.camera.project_ray_normal(screen))
	var i: int = hit["part"] if not hit.is_empty() else view.part_at(Vector2(p.x, p.z))
	if i < 0:
		if not Input.is_key_pressed(KEY_SHIFT):
			clear_pieces()
		return
	var edge: Array = view.wall_parts[i]["edge"]
	var found := -1
	for k in piece_sel.size():
		if _same_edge(piece_sel[k], edge):
			found = k
	if Input.is_key_pressed(KEY_SHIFT):
		if found >= 0:
			piece_sel.remove_at(found)
		else:
			piece_sel.append(edge)
	else:
		piece_sel = [edge]
	_sync_piece()


static func _same_edge(x: Array, y: Array) -> bool:
	return ((x[0] as Vector2).distance_to(y[0]) < 0.03 and (x[1] as Vector2).distance_to(y[1]) < 0.03) \
			or ((x[0] as Vector2).distance_to(y[1]) < 0.03 and (x[1] as Vector2).distance_to(y[0]) < 0.03)


func _paint_piece(face: int) -> void:
	if piece_sel.is_empty():
		dm._status("Pick a wall first (Wall style tool).")
		return
	view.set_piece_face(piece_sel, face, dm._spec())


func clear_pieces() -> void:
	piece_sel.clear()
	_sync_piece()


# Shows the picked edges and their type in the controls.
func _sync_piece() -> void:
	if piece_sel.is_empty():
		piece_marks.visible = false
		return
	var t := "wall"
	var pi := view.piece_for(piece_sel[0])
	if pi >= 0:
		t = view.pieces[pi]["t"]
	_syncing = true
	for k in piece_type.item_count:
		if str(piece_type.get_item_metadata(k)) == t:
			piece_type.select(k)
	for key in pass_opts:
		var v := -1
		if pi >= 0 and view.pieces[pi].has(key):
			v = int(view.pieces[pi][key])
		(pass_opts[key] as OptionButton).select(v + 1)
	_syncing = false
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for e in piece_sel:
		for y in [0.1, 1.0, 2.0]:
			im.surface_add_vertex(Vector3(e[0].x, y, e[0].y))
			im.surface_add_vertex(Vector3(e[1].x, y, e[1].y))
	im.surface_end()
	piece_marks.mesh = im
	piece_marks.visible = true


func clear_selection() -> void:
	sel.clear()
	moving = false
	_show_marks()


func delete_selection() -> void:
	_validate()
	if sel.is_empty():
		return
	var room_ids: Array = []
	var line_ids: Array = []
	for r in sel:
		match r["t"]:
			"room", "edge":
				if not room_ids.has(r["i"]):
					room_ids.append(r["i"])
			"line", "end":
				if not line_ids.has(r["i"]):
					line_ids.append(r["i"])
			"prop":
				view.remove_prop(r["i"])
	room_ids.sort()
	room_ids.reverse()
	for i in room_ids:
		view.rooms.remove_at(i)
	line_ids.sort()
	line_ids.reverse()
	for i in line_ids:
		view.lines.remove_at(i)
	view.rebuild_rooms()
	view.prune_doors()
	dm._status("Deleted %d." % sel.size())
	clear_selection()


func _next_group() -> int:
	var g := 0
	for r in view.rooms:
		g = maxi(g, int(r["g"]))
	for l in view.lines:
		g = maxi(g, int(l["g"]))
	for o in view.props.values():
		g = maxi(g, int(o["g"]))
	return g + 1


func lock_selection() -> void:
	if sel.size() < 2:
		dm._status("Select two or more things to lock together.")
		return
	_set_group(_next_group())
	dm._status("Locked %d together: picking one picks them all." % sel.size())


func unlock_selection() -> void:
	_set_group(0)
	dm._status("Unlocked.")


func _set_group(g: int) -> void:
	_validate()
	for r in sel:
		match r["t"]:
			"room", "edge":
				view.rooms[r["i"]]["g"] = g
			"line", "end":
				view.lines[r["i"]]["g"] = g
			"prop":
				view.props[r["i"]]["g"] = g


# The panel's height and bump controls show the first selected wall's values.
func _sync_controls() -> void:
	for r in sel:
		var item = null
		if r["t"] in ["room", "edge"]:
			item = view.rooms[r["i"]]
		elif r["t"] in ["line", "end"]:
			item = view.lines[r["i"]]
		if item != null:
			_syncing = true
			height_spin.value = item["h"]
			var b: Array = item["b"] if item.has("pts") else item["b2"]
			bump_slider.value = b[0]
			bump_size.value = b[1]
			for k in style_list.item_count:
				if str(style_list.get_item_metadata(k)) == str(item.get("st", "plain")):
					style_list.select(k)
			_syncing = false
			return


# Height or bump changed: apply to the selected rooms and walls.
func _apply_look() -> void:
	_validate()
	if _syncing or sel.is_empty():
		return
	for r in sel:
		if r["t"] in ["room", "edge"]:
			view.rooms[r["i"]]["h"] = height_spin.value
			view.rooms[r["i"]]["b"] = _bump()
			view.rooms[r["i"]]["st"] = _style()
		elif r["t"] in ["line", "end"]:
			view.lines[r["i"]]["h"] = height_spin.value
			view.lines[r["i"]]["b2"] = _bump()
			view.lines[r["i"]]["st"] = _style()
	view.request_rebuild()


# Orange outlines around everything selected.
func _show_marks() -> void:
	_validate()
	if sel.is_empty():
		marks.visible = false
		return
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var seg := func(a: Vector2, b: Vector2, h: float) -> void:
		for y in [0.08, h]:
			im.surface_add_vertex(Vector3(a.x, y, a.y))
			im.surface_add_vertex(Vector3(b.x, y, b.y))
	for r in sel:
		match r["t"]:
			"room":
				var pts: PackedVector2Array = view.rooms[r["i"]]["pts"]
				for e in pts.size():
					seg.call(pts[e], pts[(e + 1) % pts.size()], 0.1)
			"edge":
				var pts: PackedVector2Array = view.rooms[r["i"]]["pts"]
				seg.call(pts[r["e"]], pts[(r["e"] + 1) % pts.size()], float(view.rooms[r["i"]]["h"]) + 0.05)
			"line":
				seg.call(view.lines[r["i"]]["a"], view.lines[r["i"]]["b"], float(view.lines[r["i"]]["h"]) + 0.05)
			"end":
				var q: Vector2 = view.lines[r["i"]]["a" if r["e"] == 0 else "b"]
				for k in 4:
					seg.call(q + Vector2(0.2, 0).rotated(k * PI / 2.0), q + Vector2(0.2, 0).rotated((k + 1) * PI / 2.0), 0.1)
			"prop":
				var o: Dictionary = view.props[r["i"]]
				var c := Vector2(o["x"], o["z"])
				for k in 4:
					seg.call(c + Vector2(0.4, 0.4).rotated(k * PI / 2.0), c + Vector2(0.4, 0.4).rotated((k + 1) * PI / 2.0), 0.1)
	im.surface_end()
	marks.mesh = im
	marks.visible = true
