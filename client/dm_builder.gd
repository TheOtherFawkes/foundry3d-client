extends Node
# Scene builder tools (Structure panel), used by dm_mode.gd:
#   Room:  drag a rectangle or circle, or click the corners of a polygon
#          (click the first corner again, or Enter, to close it; Esc cancels).
#          Overlapping rooms merge into one; "Cut a hole" takes floor away.
#          Right click a room removes it; Ctrl+Z removes the last room.
#   Walls: drag a straight wall at any angle; right click removes one.
#   Doors / Windows: click a room wall to put a doorway, door or hidden door
#          there (kind, lock and name in the panel), or a window in a kit wall;
#          click a door to pick and change it; right click removes it.
#          "Open / close" works on the shown scene.
#   Stairs: drag from the low end: straight stairs, spiral stairs or a ramp
#          (kind, width and rise in the panel) from this level up (or down);
#          right click removes one.
#   Roof:  click inside a room to switch its roof on or off (Fill), or drag
#          over floor squares to roof them (Tile; right drag removes).
#   Select: click a room (inside it), one of its walls, a free wall (or its
#          end), or an object; Shift adds; drag on empty ground draws a box.
#          Drag the selection to move it (a room wall drags that side of its
#          room). R turns it, Delete removes it, Ctrl+G locks it together
#          (picking one then picks all), Ctrl+Shift+G unlocks. Picked wall
#          segments get their type in Structure (Section type) and their faces
#          painted in the Paint panel.
# Level: everything is built on the level (height) set in the panel; "Hide
# higher levels" lets the DM look inside. Players walk up ramps and stairs.
# The panel shows only what the tool in use needs (_show_parts). Wall type,
# height and roughness are for new rooms and walls (kept between games in
# LOOK_FILE); with walls picked by Select they show and change those instead. The World panel (skybox, time, fog) is built here too.

const SceneView := preload("res://scene_view.gd")
const Rooms := preload("res://rooms.gd")
const Models := preload("res://models.gd")
const TOOLS := ["room", "doors_windows", "roof", "walls", "select", "stairs"]

var dm                          # dm_mode.gd (camera, view, panels, specs)
var view: SceneView
var panel: PanelContainer
var shape_list: OptionButton    # rectangle / circle / polygon
var op_list: OptionButton       # add / cut
var roof_check: CheckBox
var show_roofs: CheckBox
var sky_list: OptionButton      # item metadata = sky id or "file:..." picture
const _KeyText := preload("res://input_actions.gd")  # key names in help texts (fmt)
var help: Label
var space_button: Button        # Select: gizmo on the object's own axes (on) or the world's (off)
var free_button: Button         # Select: Free place, the same value as the Objects panel's

var drag_from = null            # Vector2 where a rectangle/circle drag began
var poly: PackedVector2Array    # polygon corners clicked so far
var outline: MeshInstance3D     # preview of the room being drawn
var outline_mat: StandardMaterial3D
var roofing := 0                # 1 = adding roof squares, 2 = removing (while dragging)
var height_spin: SpinBox
var parts := {}                 # section id -> VBoxContainer (_show_parts shows those the tool needs)
var wall_type := PLAIN          # PLAIN, ROUGH or KIT
var type_buttons: Array = []    # a Button for each
var wall_head: Label
var kit_grid: GridContainer
var bump_row: HBoxContainer
var bump_spin: SpinBox          # Roughness (ROUGH)
var kit_bump_row: HBoxContainer
var kit_bump_spin: SpinBox      # Floor roughness (KIT)
var lump_row: HBoxContainer
var bump_size: SpinBox
var width_row: HBoxContainer
var brush_box: VBoxContainer
var level_row: HBoxContainer
var place_row: HBoxContainer
var door_looks: GridContainer
var kit_door_head: Label
var door_use: Button
var new_look := {}              # the wall settings for new walls, while the panel shows picked ones ({} = not)
var last_tool := "select"       # the Structure tool whose settings show while a tool of another panel is in use
var _shown: Array = []          # what _show_parts last showed
var kit_opts := {}              # wall kit option key (models.gd KIT_OPTIONS) -> OptionButton
var dw_opts := {}               # door and window kit option key (Models.DOOR_KEYS, WINDOW_KEYS) -> OptionButton
var dw_place: OptionButton      # Doors / Windows tool: 0 = door, 1 = window
var door_rows: VBoxContainer    # controls only doors use
var window_rows: GridContainer  # controls only windows use
var line_from = null            # Vector2 where a line wall drag began

# Selection (Select tool). Each entry: {"t": "room"|"edge"|"line"|"end"|"prop", "i": index
# or prop id, "e": edge index or line end 0/1}.
var sel: Array = []
var picked_last := {}           # the entry clicked last (of things locked together, window 1 shows this one)
var moving := false
var move_from := Vector2.ZERO
var move_snap: Dictionary = {}  # copies of what moves, taken when the drag starts
var box_from = null             # screen point where a selection box began
var marks: MeshInstance3D       # outlines of the selection
var _syncing := false           # filling the controls from the selection
var piece_type: OptionButton    # item metadata = wall type id
var pass_opts := {}             # "lb"/"sb" -> OptionButton: light / sound through this wall piece
var piece_marks: MeshInstance3D
var door_kind: OptionButton     # item metadata = kind id
var door_lock: CheckBox
var door_name: LineEdit
var door_sel := -1              # the picked door (index in view.doors)
var level_spin: SpinBox         # the level being built on (height in metres)
var hide_above: Button          # the top bar's Hide above
var ramp_kind: OptionButton
var ramp_width: SpinBox
var ramp_climb: SpinBox
var ramp_from = null            # Vector2 where a ramp drag began
var terrain_radius: SpinBox     # Terrain tool: brush radius (metres)
var terrain_strength: SpinBox   # Terrain tool: metres per second while held

var seg_spin: SpinBox           # Segment size: the snap grid for drawing
var roof_mode: OptionButton     # Roof tool: fill (whole room) or tile (squares)
var time_check: CheckBox        # Time panel: follow the time of day
var time_slider: HSlider
var time_label: Label
var fog_ui := {}                # World panel: fog setting (scene_fog.gd DEFAULTS, "all", "lo", "hi") -> its control
const LOOK_FILE := "user://new_walls.json"  # the last wall type, height and roughness for new walls
enum { PLAIN, ROUGH, KIT }
const DEFAULT_ROUGH := 0.35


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
	dm.tool_row(box, [
		["room", "Room", "Drag to draw a room with floor and walls. Overlapping rooms merge into one."],
		["walls", "Walls", _KeyText.fmt("Drag a straight free-standing wall ({no_snap}: no snapping).")],
		["doors_windows", "Doors / Windows", "Pick Door or Window and a style, then click walls to place them."],
		["stairs", "Stairs", "Drag from bottom to top for straight stairs or a ramp; for spiral stairs drag from the centre outwards."],
		["roof", "Roof", "Fill: click inside a room to put its roof on or off. Tile: drag over floor squares."],
		["floor", "Floor", "Tile: paint floor squares. Fill: click inside walls, or drag a box of ground over empty land."],
		["terrain", "Terrain", "Hold left to raise the ground, right to lower it (level 0)."]])
	help = Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.custom_minimum_size = Vector2(260, 0)
	help.modulate = Color(0.8, 0.85, 0.9)
	for id in ["room", "stairs", "roof", "floor", "terrain", "walls", "looks", "doors", "piece", "select", "grid"]:
		var part := VBoxContainer.new()
		part.add_theme_constant_override("separation", 5)
		box.add_child(part)
		parts[id] = part
	_build_tool_parts()
	_build_wall_part(parts["walls"])
	var row := _row(parts["looks"], "")
	dm._look_button(row, "wall", "New walls")
	row = _row(parts["looks"], "")
	dm._look_button(row, "floor", "New floors")
	_build_door_part(parts["doors"])
	_build_wall_style(parts["piece"])
	_build_select_part(parts["select"])
	row = _row(parts["grid"], "Segment size")
	seg_spin = _spin(row, 0.01, 2.0, 0.25, 0.5)
	_KeyText.bind_text(seg_spin, "tooltip_text", "The grid that room corners, wall ends and stairs snap to, in squares (hold {no_snap}: no snapping).")
	level_row = _row(box, "Build at height (m)")
	level_spin = _spin(level_row, 0.0, SceneView.MAX_LEVEL, 0.5, 0.0)
	_KeyText.bind_text(level_spin, "tooltip_text", "The floor height you build on. {level_up} / {level_down}: one storey (wall height + 0.5 m) up or down; connect levels with Stairs.")
	level_spin.value_changed.connect(func(_v): _set_level())
	hide_above = dm.hide_above_button  # in the top bar
	hide_above.set_pressed_no_signal(true)
	hide_above.toggled.connect(func(_on): _set_level())
	box.add_child(help)
	dm.panels.register(panel, "dm.structure", "Structure", box)
	dm.panels.set_hint("dm.structure", "Scene mode")
	_build_sky_time()
	_load_look()
	_show_parts()


# What new rooms and walls are made of; with Select, what the picked ones are made of.
func _build_wall_part(box: VBoxContainer) -> void:
	wall_head = _head(box, "")
	var row := HFlowContainer.new()
	box.add_child(row)
	var group := ButtonGroup.new()
	for t in [["Plain", "Smooth, straight walls."], ["Rough (cave)", "Bumpy rock: walls, floor and roof."],
			["Village kit", "Timber and plaster or brick, built from ready-made wall pieces."]]:
		var b := Button.new()
		b.text = t[0]
		b.tooltip_text = t[1]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		var n := type_buttons.size()
		b.pressed.connect(func():
			wall_type = n
			if n == ROUGH and bump_spin.value <= 0.0:
				bump_spin.set_value_no_signal(DEFAULT_ROUGH)
			_look_changed("type"))
		row.add_child(b)
		type_buttons.append(b)
	kit_grid = GridContainer.new()
	kit_grid.columns = 2
	box.add_child(kit_grid)
	for opt in Models.KIT_OPTIONS:
		if (opt[2] as Array).size() < 2:
			continue  # nothing to choose (the beams are always there)
		if opt[0] in Models.DOOR_KEYS or opt[0] in Models.WINDOW_KEYS:
			continue  # set in the Doors / Windows tool
		_text(kit_grid, opt[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.fit_to_longest_item = false  # long names don't widen the panel
		o.clip_text = true
		o.custom_minimum_size = Vector2(150, 0)
		for v in opt[2]:
			o.add_item(Models.KIT_LABELS.get(v, v))
			o.set_item_metadata(o.item_count - 1, v)
		var key: String = opt[0]
		o.item_selected.connect(func(_i): _look_changed(key))
		kit_grid.add_child(o)
		kit_opts[key] = o
	bump_row = _row(box, "Roughness")
	bump_spin = _spin(bump_row, 0.0, 1.0, 0.05, 0.0)
	bump_spin.value_changed.connect(func(_v): _look_changed("bump"))
	bump_spin.tooltip_text = "How far the bumps stick out: 0 = smooth."
	kit_bump_row = _row(box, "Floor roughness")
	kit_bump_spin = _spin(kit_bump_row, 0.0, 1.0, 0.05, 0.0)
	kit_bump_spin.value_changed.connect(func(_v): _look_changed("bump"))
	kit_bump_spin.tooltip_text = "Makes the room's floor and ceiling bumpy; kit walls stay as they are. 0 = smooth."
	lump_row = _row(box, "Lump size")
	bump_size = _spin(lump_row, 0.01, 4.0, 0.05, 1.0)
	bump_size.value_changed.connect(func(_v): _look_changed("bump"))
	bump_size.tooltip_text = "Size of the bumps: small = gravelly, large = big rolling lumps."
	height_spin = _spin(_row(box, "Wall height (m)"), 0.01, 8.0, 0.25, SceneView.WALL_HEIGHT)
	height_spin.value_changed.connect(func(_v): _look_changed("h"))


# The settings that only one tool uses.
func _build_tool_parts() -> void:
	var row := _row(parts["room"], "")
	shape_list = _options(row, ["Rectangle", "Circle", "Polygon"])
	_KeyText.bind_text(shape_list, "tooltip_text", "Polygon: click each corner, then click the first corner again or press {finish_shape}.")
	shape_list.item_selected.connect(func(_i):
		dm._set_tool("room")
		cancel())
	op_list = _options(row, ["Add room", "Cut a hole"])
	op_list.tooltip_text = "Cut a hole removes floor and walls where you draw (for pillars, pits, odd shapes)."
	op_list.item_selected.connect(func(_i): dm._set_tool("room"))
	roof_check = CheckBox.new()
	roof_check.text = "Autoroof (new rooms get a roof)"
	roof_check.focus_mode = Control.FOCUS_NONE
	parts["room"].add_child(roof_check)
	row = _row(parts["stairs"], "")
	ramp_kind = _options(row, ["Straight", "Spiral", "Ramp"])
	ramp_kind.item_selected.connect(func(_i): dm._set_tool("stairs"))
	width_row = _row(row, "Width")
	ramp_width = _spin(width_row, 0.01, 8.0, 0.5, 1.5)
	ramp_width.tooltip_text = "In metres. Spiral stairs are as wide as you drag."
	row = _row(parts["stairs"], "Stairs rise by (m)")
	ramp_climb = _spin(row, -SceneView.MAX_LEVEL, SceneView.MAX_LEVEL, 0.25, 3.0)
	ramp_climb.tooltip_text = "How far up the stairs go from the build height (minus goes down)."
	row = _row(parts["roof"], "")
	roof_mode = _options(row, ["Fill (whole room)", "Tile (squares)"])
	roof_mode.tooltip_text = "Fill: click inside a room to switch its roof on or off.\nTile: drag over floor squares to roof them."
	roof_mode.item_selected.connect(func(_i): dm._set_tool("roof"))
	dm.floor_mode_list = _options(_row(parts["floor"], ""), ["Tile (squares)", "Fill a walled area", "Fill empty ground (drag a box)"])
	dm.floor_mode_list.tooltip_text = "Squares: lay floor squares with the brush.\nFill a walled area: click inside walls to floor all of it.\nFill empty ground: drag a box; ground (e.g. grass) goes only where there is no floor yet.\nRight click removes the top filled area under the mouse."
	dm.floor_mode_list.item_selected.connect(func(_i): dm._set_tool("floor"))
	brush_box = VBoxContainer.new()
	parts["floor"].add_sibling(brush_box)
	dm._brush_row(brush_box)
	row = _row(parts["terrain"], "Radius (m)")
	terrain_radius = _spin(row, 0.01, 30.0, 0.5, 3.0)
	terrain_radius.tooltip_text = "How far the Terrain brush reaches from the mouse, in metres."
	row = _row(parts["terrain"], "Strength (m/s)")
	terrain_strength = _spin(row, 0.01, 5.0, 0.05, 0.5)
	terrain_strength.tooltip_text = "How fast the ground rises or sinks in the brush's middle while held, in metres per second."
	show_roofs = CheckBox.new()
	show_roofs.text = "Show roofs to me"
	show_roofs.tooltip_text = "Only changes your view. Players always see roofs."
	show_roofs.focus_mode = Control.FOCUS_NONE
	show_roofs.toggled.connect(func(on: bool): view.show_roofs(on))
	brush_box.add_sibling(show_roofs)


func _build_door_part(door_box: VBoxContainer) -> void:
	place_row = _row(door_box, "Place")
	dw_place = _options(place_row, ["Door", "Window"])
	dw_place.tooltip_text = "Door: click a wall to put a doorway, door or hidden door in it.\nWindow: click a wall to make that section of a Village kit wall a window."
	dw_place.item_selected.connect(func(_i):
		dm._set_tool("doors_windows"))
	door_rows = VBoxContainer.new()
	door_box.add_child(door_rows)
	kit_door_head = _head(door_box, "LOOK (in Village kit walls)")
	window_rows = GridContainer.new()
	window_rows.columns = 2
	door_box.add_child(window_rows)
	var dgrid := GridContainer.new()
	dgrid.columns = 2
	door_box.add_child(dgrid)
	door_looks = dgrid
	for opt in Models.KIT_OPTIONS:
		var key: String = opt[0]
		if not (key in Models.DOOR_KEYS or key in Models.WINDOW_KEYS):
			continue
		var grid: GridContainer = dgrid if key in Models.DOOR_KEYS else window_rows
		_text(grid, opt[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.fit_to_longest_item = false  # long names don't widen the panel
		o.clip_text = true
		o.custom_minimum_size = Vector2(150, 0)
		for v in opt[2]:
			o.add_item(Models.KIT_LABELS.get(v, v))
			o.set_item_metadata(o.item_count - 1, v)
		o.tooltip_text = "Changes what you place next; with Select, the picked door."
		o.item_selected.connect(func(_i):
			if dm.tool == "select" and door_sel >= 0:
				_door_changed())  # Select: restyle the picked door; the place tool never restyles
		grid.add_child(o)
		dw_opts[key] = o
	var drow := HBoxContainer.new()
	door_rows.add_child(drow)
	_text(drow, "Door type")
	door_kind = OptionButton.new()
	door_kind.focus_mode = Control.FOCUS_NONE
	for k in SceneView.DOOR_KINDS:
		door_kind.add_item(SceneView.DOOR_KINDS[k])
		door_kind.set_item_metadata(door_kind.item_count - 1, k)
	door_kind.select(1)
	door_kind.item_selected.connect(func(_i): _door_changed())
	door_kind.tooltip_text = "With a door picked (click it), changes that door."
	drow.add_child(door_kind)
	door_lock = CheckBox.new()
	door_lock.text = "Locked"
	door_lock.tooltip_text = "Players can't open it; you and trigger scripts can."
	door_lock.focus_mode = Control.FOCUS_NONE
	door_lock.toggled.connect(func(_on): _door_changed())
	drow.add_child(door_lock)
	var nrow := HBoxContainer.new()
	door_rows.add_child(nrow)
	_text(nrow, "Name (used by scripts)")
	door_name = LineEdit.new()
	door_name.placeholder_text = "e.g. Gate"
	door_name.custom_minimum_size = Vector2(120, 0)
	door_name.text_submitted.connect(func(_t):
		_door_changed()
		door_name.release_focus())
	door_name.focus_exited.connect(_door_changed)
	nrow.add_child(door_name)
	door_use = dm._button(door_rows, "Open / close the picked door now (for players)", func():
		if door_sel >= 0 and door_sel < view.doors.size():
			var key := view.door_key(door_sel)
			dm.send.call({"type": "door-use", "key": key, "open": not view.door_open.has(key)}))


func _build_select_part(box: VBoxContainer) -> void:
	var select_row := HBoxContainer.new()
	box.add_child(select_row)
	space_button = Button.new()
	space_button.text = "Object axes"
	space_button.toggle_mode = true
	space_button.focus_mode = Control.FOCUS_NONE
	_KeyText.bind_text(space_button, "tooltip_text", "On: the gizmo's arrows and rings follow the picked object's own turn. Off: the world's axes. With several things picked the gizmo always uses the world's. {gizmo_space} switches.")
	space_button.toggled.connect(func(on: bool):
		if dm.gizmo != null:
			dm.gizmo.set_local(on))
	select_row.add_child(space_button)
	free_button = Button.new()
	free_button.text = "Free place"
	free_button.toggle_mode = true
	free_button.focus_mode = Control.FOCUS_NONE
	_KeyText.bind_text(free_button, "tooltip_text", "Off: objects moved with the gizmo re-stick to the surface toward them (a drag along an object's outward arrow lifts it free). On: they move freely. {free_place} switches; the same setting as in the Objects panel.")
	free_button.toggled.connect(func(on: bool): dm._set_free_place(on))
	select_row.add_child(free_button)


func _row(parent: Node, t: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	parent.add_child(r)
	if t != "":
		_text(r, t)
	return r


# What picked wall sections are, light and sound (Structure panel), and the buttons that paint one face (Paint panel).
func _build_wall_style(build_box: VBoxContainer) -> void:
	var type_box := build_box
	_head(type_box, "THE PICKED WALL SECTIONS")
	var prow := _row(type_box, "Section type")
	piece_type = OptionButton.new()
	piece_type.focus_mode = Control.FOCUS_NONE
	piece_type.fit_to_longest_item = false
	piece_type.custom_minimum_size = Vector2(170, 0)
	for t in SceneView.WALL_TYPES:
		piece_type.add_item(SceneView.WALL_TYPES[t])
		piece_type.set_item_metadata(piece_type.item_count - 1, t)
	piece_type.item_selected.connect(func(i: int):
		var edges := _style_edges()
		if not _syncing and not edges.is_empty():
			view.set_piece_type(edges, str(piece_type.get_item_metadata(i))))
	prow.add_child(piece_type)
	for k in [["lb", "Light"], ["sb", "Sound"]]:
		var passrow := _row(type_box, k[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		for t in ["as its type", "passes through", "is blocked"]:
			o.add_item(t)
		o.tooltip_text = "Default: windows, glass, openings and invisible walls let light through; phantom walls, openings,\nwindows, force fields and invisible walls let sound through."
		var key: String = k[0]
		o.item_selected.connect(func(i: int):
			var edges := _style_edges()
			if not _syncing and not edges.is_empty():
				view.set_piece_pass(edges, key, [-1, 0, 1][i]))
		passrow.add_child(o)
		pass_opts[key] = o
	for f in SceneView.FACES.size():
		dm._button(dm.face_row, SceneView.FACES[f], func(): _paint_piece(f)).tooltip_text = "Paints only the %s of the picked walls." % str(SceneView.FACES[f]).to_lower()
	dm._button(dm.picked_row, "Back to plain wall", func():
		view.reset_pieces(_style_edges())
		_sync_piece())


# The World panel: skybox and time of day.
func _build_sky_time() -> void:
	var box: VBoxContainer = dm._small_panel_box("dm.world", "World")
	var srow := _row(box, "Sky")
	sky_list = OptionButton.new()
	sky_list.focus_mode = Control.FOCUS_NONE
	sky_list.tooltip_text = "The sky and light of the whole scene. Pictures from Foundry (Textures) can be skies too."
	for k in [["dark", "Dark (no sky, indoors)"], ["day", "Open sky"], ["dusk", "Dusk"], ["night", "Night"], ["overcast", "Overcast"]]:
		sky_list.add_item(k[1])
		sky_list.set_item_metadata(sky_list.item_count - 1, k[0])
	sky_list.item_selected.connect(_on_sky)
	srow.add_child(sky_list)
	time_check = CheckBox.new()
	time_check.text = "Follow the time of day"
	time_check.tooltip_text = "On: the sun, sky colours and light follow the hour below (not for the dark indoor sky).\nOff: the sky keeps its own fixed light."
	time_check.focus_mode = Control.FOCUS_NONE
	time_check.toggled.connect(func(_b): _on_time())
	box.add_child(time_check)
	var trow := _row(box, "Hour")
	time_slider = HSlider.new()
	time_slider.min_value = 0.0
	time_slider.max_value = 24.0
	time_slider.step = 0.25
	time_slider.value = 12.0
	time_slider.custom_minimum_size = Vector2(160, 0)
	time_slider.focus_mode = Control.FOCUS_NONE
	time_slider.value_changed.connect(func(_v): _on_time())
	trow.add_child(time_slider)
	time_label = Label.new()
	trow.add_child(time_label)
	_on_time_label()
	_fog_controls(box)


# The World panel's fog settings (scene_fog.gd draws them).
func _fog_controls(box: VBoxContainer) -> void:
	box.add_child(HSeparator.new())
	_fog_check(box, "on", "Fog in this scene", "Distance fog and drifting mist, for everyone in this scene.")
	var c := ColorPickerButton.new()
	c.edit_alpha = false
	c.focus_mode = Control.FOCUS_NONE
	c.custom_minimum_size = Vector2(40, 0)
	c.tooltip_text = "The colour of the fog in full light. In the dark it is dark too, except where a lamp lights the mist."
	c.color_changed.connect(func(_c): _on_fog())
	_row(box, "Fog colour").add_child(c)
	fog_ui["c"] = c
	_fog_number(box, "dd", "Distance fog density", 0.005, "Hides what is far away. 0 = none, 0.03 = haze, 0.2 = thick. Lamps don't light this part.")
	_fog_number(box, "md", "Mist density", 0.1, "The drifting mist above the floors. 0 = none, 0.6 = light, 3 = thick. Lamps light it.")
	_fog_number(box, "h", "Mist height (m)", 0.1, "How far the mist reaches above the floor. It always stays below ceilings.")
	_fog_number(box, "sp", "Drift speed (m/s)", 0.1, "How fast the mist moves. 0 = it stands still; below 0 = the other way.").allow_lesser = true
	_fog_number(box, "dir", "Drift direction (°)", 15.0, "Where the mist drifts to: 0 = up on the map, 90 = right, 180 = down, 270 = left.").allow_lesser = true
	_fog_check(box, "in", "Mist indoors", "Mist inside rooms and under roof squares.")
	_fog_check(box, "out", "Mist outdoors", "Mist everywhere outside rooms.")
	_fog_check(box, "all", "Mist on every storey", "Off: only on floors between the two heights below.")
	_fog_number(box, "lo", "Lowest floor (m)", 0.5, "Mist only on floors at this height or higher (see Build at height).")
	_fog_number(box, "hi", "Highest floor (m)", 0.5, "Mist only on floors at this height or lower (see Build at height).")
	sync_fog()


func _fog_check(box: VBoxContainer, key: String, text: String, tip: String) -> void:
	var b := CheckBox.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.toggled.connect(func(_on): _on_fog())
	box.add_child(b)
	fog_ui[key] = b


func _fog_number(box: VBoxContainer, key: String, text: String, arrow: float, tip: String) -> SpinBox:
	var s := _spin(_row(box, text), 0.0, 100.0, arrow, 0.0)
	s.step = 0.0001
	s.custom_arrow_step = arrow
	s.tooltip_text = tip
	s.value_changed.connect(func(_v): _on_fog())
	fog_ui[key] = s
	return s


# Shows the loaded scene's fog settings.
func sync_fog() -> void:
	var f: Dictionary = SceneView.SceneFog.DEFAULTS.duplicate()
	f.merge(view.fog, true)
	_syncing = true
	for k in ["on", "in", "out"]:
		fog_ui[k].button_pressed = f[k] == 1
	fog_ui["c"].color = Color(f["c"])
	for k in ["dd", "md", "h", "sp", "dir"]:
		fog_ui[k].value = f[k]
	fog_ui["all"].button_pressed = not f.has("lo") and not f.has("hi")
	fog_ui["lo"].value = f.get("lo", 0.0)
	fog_ui["hi"].value = f.get("hi", f.get("lo", 0.0))
	_syncing = false
	_fog_storeys()


# The two storey heights only count while "Mist on every storey" is off.
func _fog_storeys() -> void:
	for k in ["lo", "hi"]:
		(fog_ui[k].get_parent() as Control).visible = not fog_ui["all"].button_pressed


func _on_fog() -> void:
	if _syncing:
		return
	var f := {"c": (fog_ui["c"].color as Color).to_html(false)}
	for k in ["on", "in", "out"]:
		f[k] = 1 if fog_ui[k].button_pressed else 0
	for k in ["dd", "md", "h", "sp", "dir"]:
		f[k] = fog_ui[k].value
	if not fog_ui["all"].button_pressed:
		f["lo"] = fog_ui["lo"].value
		f["hi"] = fog_ui["hi"].value
	_fog_storeys()
	view.set_fog(f)


func _spin(parent: Node, lo: float, hi: float, step: float, v: float) -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = lo
	sp.max_value = hi
	sp.allow_greater = true  # any number can be typed
	sp.step = 0.01
	sp.custom_arrow_step = step
	sp.value = v
	sp.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(sp)
	return sp


# Build on another level: clicks land at that height; higher levels can hide.
func _set_level() -> void:
	cancel()
	door_sel = -1
	view.edit_level = level_spin.value
	view.show_levels(level_spin.value if hide_above.button_pressed else INF)
	for n in [outline, piece_marks]:  # the selection's marks know their own heights
		(n as Node3D).position.y = level_spin.value
	dm.focus.y = level_spin.value
	dm._update_camera()
	dm._status("Building on level %.1f m." % level_spin.value)


# PgUp / PgDn (dm_mode._scene_keys): one storey up (dir 1) or down (-1). A
# storey is the wall height plus 0.5 m, the gap the generator leaves between
# levels; the level box rounds it to its 0.5 m marks.
func step_level(dir: int) -> void:
	var to := clampf(level_spin.value + dir * (height_spin.value + 0.5), 0.0, SceneView.MAX_LEVEL)
	if is_equal_approx(to, level_spin.value):
		dm._status("Already on the %s level." % ("highest" if dir > 0 else "lowest"))
		return
	level_spin.value = to


func _head(parent: Node, t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", 12)
	l.modulate = Color(0.75, 0.8, 0.9)
	parent.add_child(l)
	return l


func _text(parent: Node, t: String) -> void:
	var l := Label.new()
	l.text = t
	parent.add_child(l)


func _bump() -> Array:
	return [[0.0, bump_spin.value, kit_bump_spin.value][wall_type], bump_size.value]


# The wall style from the panel. Door and window options aren't wall options:
# they stay as `old` (a wall's current style) has them, else the defaults.
func _style(old := "") -> String:
	if wall_type != KIT:
		return old if old != "" and not Models.is_kit(old) else "plain"  # e.g. battlements stay
	var vals := {}
	var ov := Models.kit_values(old)
	for k in Models.DOOR_KEYS + Models.WINDOW_KEYS:
		if ov.has(k):
			vals[k] = ov[k]
	for k in kit_opts:
		var o: OptionButton = kit_opts[k]
		vals[k] = str(o.get_item_metadata(maxi(o.selected, 0)))
	return Models.kit_code(vals)


func _process(_delta: float) -> void:
	if panel != null:
		_show_parts()


# Shows the settings the tool in use needs, and nothing else.
func _show_parts() -> void:
	var now := [last_tool, dm.tool, sel, door_sel, wall_type, op_list.selected, ramp_kind.selected, roof_mode.selected,
			dm._floor_mode(), dw_place.selected, door_kind.selected, (kit_opts["face"] as OptionButton).selected, view._build_gen]
	if now == _shown:
		return
	now[2] = sel.duplicate(true)
	_shown = now
	var t := last_tool
	var wall := _picked_wall()
	if wall.is_empty() and not new_look.is_empty():
		_use_look(new_look)  # nothing picked any more: back to what new walls get
		new_look = {}
	var adds: bool = t != "room" or op_list.selected == 0  # a hole has no walls or floor of its own
	var picks: bool = t == "select" and not sel.is_empty()
	parts["room"].visible = t == "room"
	roof_check.visible = adds
	parts["stairs"].visible = t == "stairs"
	width_row.visible = ramp_kind.selected != 1
	parts["roof"].visible = t == "roof"
	parts["floor"].visible = t == "floor"
	brush_box.visible = (t == "floor" and dm._floor_mode() == 0) or (t == "roof" and roof_mode.selected == 1)
	show_roofs.visible = t in ["room", "roof", "select"]
	parts["terrain"].visible = t == "terrain"
	parts["walls"].visible = (t in ["room", "walls"] and adds) or (t == "select" and (not picks or not wall.is_empty()))
	wall_head.text = "NEW ROOMS AND WALLS" if wall.is_empty() else "THE PICKED WALLS"
	type_buttons[wall_type].button_pressed = true
	kit_grid.visible = wall_type == KIT
	var plaster := _picked_option("face") == "plaster"
	(kit_opts["base"] as OptionButton).visible = plaster  # only plaster walls have one
	kit_grid.get_child((kit_opts["base"] as OptionButton).get_index() - 1).visible = plaster
	bump_row.visible = wall_type == ROUGH
	kit_bump_row.visible = wall_type == KIT and t != "walls" and (wall.is_empty() or wall.has("pts"))
	lump_row.visible = bump_row.visible or kit_bump_row.visible
	for slot in dm.look_buttons:
		if slot in ["wall", "floor"]:
			var used: Array = ["room", "walls", "roof"] if slot == "wall" else ["room", "floor", "stairs"]
			(dm.look_buttons[slot].get_parent() as Control).visible = (t in used and adds) or (t == "select" and not picks)
	var picked_door: bool = door_sel >= 0 and door_sel < view.doors.size()
	parts["doors"].visible = t == "doors_windows" or (t == "select" and picked_door)
	place_row.visible = t == "doors_windows"
	var win: bool = dw_place.selected == 1 and t == "doors_windows"
	door_rows.visible = not win
	door_lock.visible = str(door_kind.get_item_metadata(maxi(door_kind.selected, 0))) != "gap"
	door_use.visible = picked_door and door_lock.visible
	var kit_here := true  # a picked door: only when it stands in a kit wall
	if t == "select" and picked_door:
		kit_here = Models.is_kit(dm._inspect_style_at(view.doors[door_sel], float(view.door_info[door_sel]["y"])))
	kit_door_head.visible = kit_here
	door_looks.visible = kit_here and not win
	(dw_opts["leaf"] as OptionButton).visible = door_lock.visible
	door_looks.get_child((dw_opts["leaf"] as OptionButton).get_index() - 1).visible = door_lock.visible
	window_rows.visible = win
	parts["piece"].visible = t == "select" and not _style_edges().is_empty()
	parts["select"].visible = t == "select"
	parts["grid"].visible = t in ["room", "walls", "stairs", "select"]
	level_row.visible = t != "terrain"  # terrain is always on level 0


func _picked_option(key: String) -> String:
	var o: OptionButton = kit_opts[key]
	return str(o.get_item_metadata(maxi(o.selected, 0)))


# ---------------- The wall settings: for new walls, or of the picked ones ----------------

# The room or free wall of the first wall Select has picked ({} = none).
func _picked_wall() -> Dictionary:
	if dm.tool != "select":
		return {}
	for r in sel:
		var it := _wall_item(r)
		if not it.is_empty():
			return it
	return {}


func _wall_item(r: Dictionary) -> Dictionary:
	var t: String = r["owner"][0] if r["t"] == "seg" else r["t"]
	var i := int(r["owner"][1]) if r["t"] == "seg" else (int(r["i"]) if r["i"] is int else -1)
	if t in ["room", "edge"] and i >= 0 and i < view.rooms.size():
		return view.rooms[i]
	if t in ["line", "end"] and i >= 0 and i < view.lines.size():
		return view.lines[i]
	return {}


func _panel_look() -> Dictionary:
	var kit := {}
	for k in kit_opts:
		kit[k] = _picked_option(k)
	return {"type": wall_type, "h": height_spin.value, "rough": bump_spin.value, "floor": kit_bump_spin.value, "lump": bump_size.value, "kit": kit}


# Fills the controls; keys left out keep what they show.
func _use_look(look: Dictionary) -> void:
	_syncing = true
	wall_type = clampi(int(look.get("type", wall_type)), PLAIN, KIT)
	for pair in [["h", height_spin], ["rough", bump_spin], ["floor", kit_bump_spin], ["lump", bump_size]]:
		if look.has(pair[0]):
			pair[1].value = float(look[pair[0]])
	var kit: Dictionary = look.get("kit", {})
	for key in kit_opts:
		var o: OptionButton = kit_opts[key]
		for k in o.item_count:
			if str(o.get_item_metadata(k)) == str(kit.get(key, "")):
				o.select(k)
	_syncing = false


func _load_look() -> void:
	if FileAccess.file_exists(LOOK_FILE):
		var d = JSON.parse_string(FileAccess.get_file_as_string(LOOK_FILE))
		if d is Dictionary and (d.get("kit", {}) is Dictionary):
			_use_look(d)


# A wall setting was changed by hand: "type", "h", "bump" or a kit option's key.
func _look_changed(what: String) -> void:
	if _syncing:
		return
	if not _picked_wall().is_empty():
		_apply_look(what)
	else:
		var f := FileAccess.open(LOOK_FILE, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(_panel_look()))


func _options(parent: Node, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.allow_reselect = true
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
	sync_fog()
	_syncing = true
	time_check.button_pressed = view.sky.has("h")
	time_slider.value = float(view.sky.get("h", 12.0))
	_syncing = false
	_on_time_label()
	var want: String = view.sky.get("t", view.sky["k"]) if view.sky["k"] == "image" else view.sky["k"]
	for i in sky_list.item_count:
		if str(sky_list.get_item_metadata(i)) == want:
			sky_list.select(i)
			return
	sky_list.select(0)


func _on_sky(i: int) -> void:
	var id := str(sky_list.get_item_metadata(i))
	var d := {"k": "image", "t": id} if id.begins_with("file:") else {"k": id}
	if view.sky.has("h"):
		d["h"] = view.sky["h"]
	view.set_sky(d)


func set_help(tool: String) -> void:
	if tool != "doors_windows" and tool != "select":
		door_sel = -1
	if tool in TOOLS or tool in ["floor", "terrain"]:
		last_tool = tool
	else:
		tool = last_tool  # its settings stay in view
	match tool:
		"stairs":
			help.text = _KeyText.fmt("Straight stairs or ramp: drag from the bottom end to the top end. Spiral: drag from the centre outwards. They rise by \"Stairs rise by\" from the build height (open the wall at the top with a door or Section type > Opening). Hold {no_snap}: no snapping. Right click: remove one.")
		"room":
			help.text = _KeyText.fmt("Left drag: draw a room (Polygon: click corners, click the first again or {finish_shape} to close). Overlapping rooms merge. Hold {no_snap}: no snapping. Right click: remove a room.")
		"doors_windows":
			help.text = "Door: left click a wall to place a doorway, door or hidden door in the style below. Click an existing door to change its type, lock or name. Window: left click a kit wall section to put a window in it (one per section). Right click: remove the door or window. Style changes only affect what you place next (restyle a placed door with Select)."
		"roof":
			help.text = "Fill: click inside a room to switch its roof. Tile: drag over floor squares (right drag removes)."
		"walls":
			help.text = _KeyText.fmt("Left drag: a straight wall ({no_snap}: no snapping). Right click: remove a wall.")
		"floor":
			help.text = "Tile: paint floor squares (right drag removes). Fill a walled area: click inside walls. Fill empty ground: drag a box."
		"terrain":
			help.text = _KeyText.fmt("Hold left: raise the ground under the brush. Hold right: lower it. Works on level 0; the first stroke makes terrain under the whole scene. {undo} undoes a stroke.")
		"select":
			help.text = _KeyText.fmt("Click anything you built: a wall segment, room floor, wall end, object, light, sound, door, stairs, sticker or effect ({select_add} adds). A sticker slides over whatever surface you drag it to; Shift+wheel resizes it. Drag on empty ground: box. Drag: move (hold {no_snap}: no snapping). Picked objects, lights and sounds get a gizmo: its arrows and squares move them, its rings turn them, snapped (hold {no_snap}: free); {gizmo_space}: the object's own axes or the world's; {free_place}: Free place (off: moved objects re-stick to the surface toward them). {rotate} / {rotate_back}: turn 90° either way; Ctrl+wheel: turn picked objects, lights and sounds 15°. {delete}: delete. {group}: group. {select_all}: everything on this level. {copy} / {paste}: copy, paste at the mouse. {duplicate}: duplicate.")
		_:
			help.text = ""


func _on_time() -> void:
	_on_time_label()
	if _syncing:
		return
	var d: Dictionary = view.sky.duplicate()
	d.erase("h")
	if time_check.button_pressed:
		d["h"] = time_slider.value
	view.set_sky(d)


func _on_time_label() -> void:
	var h := int(time_slider.value) % 24
	var m := int(round(fmod(time_slider.value, 1.0) * 60.0))
	time_label.text = "%02d:%02d" % [h, m]


# ---------------- Input from dm_mode ----------------

func _snap(p: Vector3) -> Vector2:
	# Rooms snap to the Segment size grid (0.5 = the grid's edges and centres);
	# holding no_snap (Alt) keeps the exact point.
	if Input.is_action_pressed("no_snap"):
		return Rooms.snap(Vector2(p.x, p.z))
	var st: float = seg_spin.value
	return Vector2(snappedf(p.x, st), snappedf(p.z, st))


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
				_show_outline(poly, q, false)
			else:
				drag_from = q
		"walls":
			if right:
				if view.remove_line(view.line_at(Vector2(p.x, p.z), 0.5)):
					view.prune_doors()
			else:
				line_from = q
		"select":
			_select_press(p, right)
		"stairs":
			if right:
				if view.remove_ramp(view.ramp_at(Vector2(p.x, p.z))):
					dm._status("Ramp removed.")
			else:
				ramp_from = q
		"doors_windows":
			if dw_place.selected == 1:
				_place_window(p, right)
				return
			var g := _wall_point(p)
			if right:
				view.remove_door(g)
				door_sel = -1
				piece_marks.visible = false
				return
			var near := view.door_at(g, 0.6)
			if near >= 0:
				door_sel = near
				_sync_door()
				return
			if view.add_door(g, str(door_kind.get_item_metadata(door_kind.selected)), door_lock.button_pressed, door_name.text, _door_kit()):
				door_sel = -1  # placed, not picked: changing the options must not change it
				door_name.text = ""
				piece_marks.visible = false
				dm._status("Door placed.")
			else:
				dm._status("Click on a wall to put a door there.")
		"roof":
			var c: Vector2i = dm._cell_of(p)
			var g := Vector2(p.x, p.z)
			var ri := view.room_at(g)
			if roof_mode.selected == 0:
				if ri < 0:
					dm._status("Click inside a room (Roof: Fill), or switch Roof to Tile for floor squares.")
					return
				if right:
					view.rooms[ri]["roof"] = true  # right click takes it off below
			if roof_mode.selected == 0 and ri >= 0:
				view.rooms[ri]["roof"] = not view.rooms[ri]["roof"]
				if view.rooms[ri]["r"].is_empty() and view.rooms[ri]["roof"]:
					view.rooms[ri]["r"] = dm._new_spec("wall")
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
	elif tool == "walls" and line_from != null:
		var to: Vector2 = q
		_show_outline(PackedVector2Array([line_from]), to, false)
	elif tool == "select":
		_select_motion(p)
	elif tool == "stairs" and ramp_from != null:
		_show_outline(PackedVector2Array([ramp_from]), q, false)


func release(tool: String, p: Vector3) -> void:
	roofing = 0
	if tool == "walls" and line_from != null:
		var to: Vector2 = _snap(p)
		if view.add_line(line_from, to, height_spin.value, dm._new_spec("wall"), _bump(), _style()):
			dm._status("Wall added.")
		line_from = null
		outline.visible = false
		return
	if tool == "select":
		_select_release(p)
		return
	if tool == "stairs" and ramp_from != null:
		var to := _snap(p)
		var lv := view.edit_level
		if view.add_ramp(ramp_from, to, ramp_width.value, lv, clampf(lv + ramp_climb.value, 0.0, SceneView.MAX_LEVEL),
				["stairs", "spiral", "ramp"][clampi(ramp_kind.selected, 0, 2)], dm._new_spec("floor")):
			dm._status("%s added." % ramp_kind.get_item_text(ramp_kind.selected))
		ramp_from = null
		outline.visible = false
		return
	if tool == "room" and drag_from != null:
		var shape := _drag_shape(drag_from, _snap(p))
		drag_from = null
		outline.visible = false
		if Rooms.area(shape) >= 0.24:
			_finish(shape)


# Enter (finish_shape) closes a polygon, Esc (cancel) cancels.
func key(tool: String, event: InputEvent) -> bool:
	if tool == "select":
		return _select_key(event)
	if tool != "room":
		return false
	if event.is_action_pressed("finish_shape"):
		if poly.size() >= 3:
			_finish(poly)
		return true
	if event.is_action_pressed("cancel") and (poly.size() > 0 or drag_from != null):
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
	outline.visible = false  # the Select pick stays (Textures can paint it)


func _drag_shape(a: Vector2, b: Vector2) -> PackedVector2Array:
	if shape_list.selected == 1:
		return Rooms.circle(a, b)
	return Rooms.rect(a, b)


func _finish(pts: PackedVector2Array) -> void:
	var cut := op_list.selected == 1
	var spec: Dictionary = dm._new_spec("wall")
	var floor_spec: Dictionary = dm._new_spec("floor")
	if not view.add_room(pts, cut, roof_check.button_pressed and not cut, floor_spec, spec, spec, height_spin.value, _bump(), _style()):
		dm._status("That room is too small (or there are too many rooms).")
	else:
		dm._status("Room cut out." if cut else "Room added (%d rooms)." % view.rooms.size())
	cancel()


func _roof_cell(centre: Vector2i) -> void:
	for c in dm._brush_cells(centre):
		if roofing == 2:
			view.remove_roof(c.x, c.y)
		elif view.floors.has(SceneView.floor_key(c.x, c.y)):
			view.add_roof(c.x, c.y, dm._new_spec("wall"))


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
		or (r["t"] in ["line", "end"] and r["i"] < view.lines.size()) \
		or r["t"] == "seg" \
		or (r["t"] == "light" and r["i"] < view.lights.size()) \
		or (r["t"] == "sound" and r["i"] < view.sounds.size()) \
		or (r["t"] == "door" and r["i"] < view.doors.size()) \
		or (r["t"] == "ramp" and r["i"] < view.ramps.size()) \
		or (r["t"] == "effect" and view.effects.has(r["i"])) \
		or (r["t"] == "window" and r["i"] < view.windows.size()) \
		or (r["t"] == "sticker" and r["i"] < view.stickers.size()) \
		or (r["t"] == "ground" and r["i"] < view.grounds.size()) \
		or (r["t"] == "floor" and view.floors.has(r["i"])) \
		or (r["t"] == "zone" and r["i"] < dm.triggers.size()) \
		or (r["t"] == "checkpoint" and r["i"] < dm.checkpoints.size()) \
		or (r["t"] == "spawn" and view.spawn != null))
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
# The selection entry for a part of view.wall_parts: its whole wall section.
func _seg_entry(wp: Dictionary) -> Dictionary:
	var edge: Array = wp["edge"] if wp.has("edge") else [wp["a"], wp["b"], wp["y"]]
	return {"t": "seg", "i": "%.2f,%.2f,%.2f,%.2f,%.2f" % [edge[0].x, edge[0].y, edge[1].x, edge[1].y, float(edge[2])],
			"edge": edge, "owner": wp["owner"]}


# Ground lines [[from, to], ...] around a window, checkpoint, spawn point, trigger zone or floor.
func _outline_of(r: Dictionary) -> Array:
	var out: Array = []
	var ring := func(pts: Array) -> void:
		for k in pts.size():
			out.append([pts[k], pts[(k + 1) % pts.size()]])
	var cells := {}
	match r["t"]:
		"window", "checkpoint", "spawn":
			var c: Vector2 = view.windows[r["i"]]["p"] if r["t"] == "window" else (Vector2(view.spawn.x, view.spawn.z) if r["t"] == "spawn" \
					else Vector2(dm.checkpoints[r["i"]]["x"], dm.checkpoints[r["i"]]["z"]))
			ring.call(range(4).map(func(k): return c + Vector2(0.45, 0).rotated(k * PI / 2.0)))
		"ground":
			for part in [view.grounds[r["i"]]["outer"]] + view.grounds[r["i"]]["holes"]:
				ring.call(Array(part))
		"floor":
			cells[r["i"]] = true
		"zone":
			cells = dm.triggers[r["i"]]["cells"]
	for key in cells:  # squares: only the sides without a neighbour
		var c := Vector2i(int(str(key).get_slice(",", 0)), int(str(key).get_slice(",", 1)))
		for side in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
			if not cells.has("%d,%d" % [c.x + side.x, c.y + side.y]):
				var m: Vector2 = Vector2(c) + Vector2(side) * 0.5
				var along := Vector2(side.y, side.x) * 0.5
				out.append([m - along, m + along])
	return out


# The ground area or floor square under p ({} = none), chosen by a click, not a drag.
# The picked door and its controls (-1 = none).
func _pick_door(i: int) -> void:
	door_sel = i
	if i >= 0:
		_sync_door()


# under: skip trigger zones, to reach what they cover.
# Selects one entry the picker found, instead of what was selected ({} = nothing).
func show_pick(r: Dictionary) -> void:
	clear_selection()
	_pick_door(int(r["i"]) if r.get("t", "") == "door" else -1)
	if r.is_empty():
		return
	picked_last = r
	_add_sel(r)
	_show_marks()
	_sync_controls()
	_sync_piece()


# Where the mouse points on the map: the wall the mouse ray meets first, else the
# ground (a click high up on a wall picks that wall, not the floor behind it).
func _wall_point(p: Vector3) -> Vector2:
	var screen: Vector2 = dm.get_viewport().get_mouse_position()
	var from: Vector3 = dm.camera.project_ray_origin(screen)
	var hit := view.room_wall_hit(from, dm.camera.project_ray_normal(screen))
	if not hit.is_empty() and from.distance_to(hit["point"]) <= from.distance_to(p) + 0.01:
		return Vector2(hit["point"].x, hit["point"].z)
	return Vector2(p.x, p.z)


# The room edge a wall segment lies on (so dragging it reshapes that room), or {}.
func _seg_edge(r: Dictionary) -> Dictionary:
	var e0: Vector2 = r["edge"][0]
	var e1: Vector2 = r["edge"][1]
	for ri in view.rooms.size():
		var pts: PackedVector2Array = view.rooms[ri]["pts"]
		for e in pts.size():
			var a := pts[e]
			var b := pts[(e + 1) % pts.size()]
			if Geometry2D.get_closest_point_to_segment(e0, a, b).distance_to(e0) < 0.05 \
					and Geometry2D.get_closest_point_to_segment(e1, a, b).distance_to(e1) < 0.05:
				return {"t": "edge", "i": ri, "e": e}
	return {}


# What actually moves for a selected item (a wall segment moves its line wall or room edge).
func _mover(r: Dictionary) -> Dictionary:
	if r["t"] != "seg":
		return r
	if r["owner"][0] == "line" and int(r["owner"][1]) < view.lines.size():
		return {"t": "line", "i": int(r["owner"][1])}
	return _seg_edge(r)


func _group_of(r: Dictionary) -> int:
	match r["t"]:
		"room", "edge":
			return int(view.rooms[r["i"]]["g"])
		"line", "end":
			return int(view.lines[r["i"]]["g"])
		"prop":
			return int(view.props[r["i"]]["g"])
		"sticker":
			return int(view.stickers[r["i"]]["g"])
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
	for i in view.stickers.size():
		if int(view.stickers[i]["g"]) == g and not _has({"t": "sticker", "i": i}):
			sel.append({"t": "sticker", "i": i})


# Only stickers are picked: they slide over the surfaces, turn on them and resize.
func only_stickers() -> bool:
	_validate()
	return not sel.is_empty() and sel.all(func(r): return r["t"] == "sticker")


func size_stickers(k: float) -> void:
	for r in sel:
		var s: Dictionary = view.stickers[r["i"]]
		s["w"] = maxf(float(s["w"]) * k, 0.001)
		s["h"] = maxf(float(s["h"]) * k, 0.001)
		view.sticker_fx.redo(s)
	_show_marks()


func _select_press(p: Vector3, right: bool) -> void:
	if right:
		clear_selection()
		return
	var found: Dictionary = dm.picker.pressed
	var shift := Input.is_action_pressed("select_add")
	if found.is_empty() or found["t"] in ["ground", "floor"]:  # a drag from here draws a selection box
		if not shift:
			clear_selection()
		box_from = dm.get_viewport().get_mouse_position()
		return
	var hit := found
	picked_last = hit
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
	if only_stickers():
		press_at = dm.get_viewport().get_mouse_position()
		dm.stickers_ui.drag_begin(sel.map(func(r): return view.stickers[r["i"]]))
	_show_marks()
	_sync_controls()
	_sync_piece()
	door_sel = hit["i"] if hit["t"] == "door" else -1
	if door_sel >= 0:
		_sync_door()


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
	if only_stickers():
		var mouse: Vector2 = dm.get_viewport().get_mouse_position()
		if press_at != null and mouse.distance_to(press_at) < 4.0:
			return
		press_at = null
		dm.stickers_ui.drag_to(mouse)
		_show_marks()
		return
	var only_props := sel.all(func(x): return x["t"] == "prop")
	var step := 0.25 if only_props else 0.5
	var d := Vector2(p.x, p.z) - move_from
	if not Input.is_action_pressed("no_snap"):
		d = Vector2(snappedf(d.x, step), snappedf(d.y, step))  # no_snap (Alt) held: exact
	_move_by(d, 0.0, Vector2.ZERO)


func _select_release(_p: Vector3) -> void:
	moving = false
	var next: Variant = dm.picker.release(dm.get_viewport().get_mouse_position(), false)
	if next != null:  # a second click on the same spot: the next thing behind
		box_from = null
		dm.box_rect.visible = false
		dm._show_pick(next)
		return
	if box_from == null:
		return
	var a: Vector2 = box_from
	var b: Vector2 = dm.get_viewport().get_mouse_position()
	box_from = null
	dm.box_rect.visible = false
	var r := Rect2(Vector2(minf(a.x, b.x), minf(a.y, b.y)), (a - b).abs())
	if r.size.length() < 6.0:
		var ground: Dictionary = dm.picker.pressed
		if not ground.is_empty():
			picked_last = ground
			_add_sel(ground)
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
	for i in view.lights.size():
		if on_screen.call(Vector2(view.lights[i]["x"], view.lights[i]["z"])):
			_add_sel({"t": "light", "i": i})
	for i in view.sounds.size():
		if on_screen.call(Vector2(view.sounds[i]["x"], view.sounds[i]["z"])):
			_add_sel({"t": "sound", "i": i})
	for i in view.ramps.size():
		if on_screen.call(view.ramps[i]["a"]) and on_screen.call(view.ramps[i]["b"]):
			_add_sel({"t": "ramp", "i": i})
	for i in view.stickers.size():
		var at: Vector3 = view.sticker_fx.world(view.stickers[i]).origin
		if view.stickers[i].get("pieces", []).any(func(q): return is_instance_valid(q) and q.is_visible_in_tree()) \
				and not dm.camera.is_position_behind(at) and r.has_point(dm.camera.unproject_position(at)):
			_add_sel({"t": "sticker", "i": i})
	_show_marks()
	_sync_controls()
	dm._status("%d selected." % sel.size())


# Copies of every point that moves, so a drag always starts from the original.
func _take_snapshot() -> void:
	_validate()
	last_d = Vector2(INF, INF)
	move_snap = {"rooms": {}, "lines": {}, "props": {}, "doors": {}, "fx": {}, "ramps": {}}
	# Doors on the walls that move go with them.
	for di in view.doors.size():
		var d: Vector2 = view.doors[di]
		for r in sel.map(_mover):
			if not r.is_empty() and _door_on(r, d):
				move_snap["doors"][di] = [d, r]
				break
	# Stickers on them go along too; one on an object goes with that object.
	move_snap["stickers"] = []
	for r in sel.map(_mover):
		if r.is_empty():
			continue
		var going: Array = [view.stickers[r["i"]]] if r["t"] == "sticker" else dm.stickers_ui.on_built(r)
		for s in going:
			if not move_snap["stickers"].any(func(x): return is_same(x[0], s)):
				move_snap["stickers"].append([s, {"p": s["p"], "n": s["n"], "r": s["r"]}])
	move_snap["movers"] = sel.map(_mover)  # worked out once: a moved wall no longer matches its old edge
	for r in move_snap["movers"]:
		if r.is_empty():
			continue
		match r["t"]:
			"light", "sound":
				var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
				move_snap["fx"][r["t"] + str(r["i"])] = Vector2(e["x"], e["z"])
			"ramp":
				move_snap["ramps"][r["i"]] = [view.ramps[r["i"]]["a"], view.ramps[r["i"]]["b"]]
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
	for r in move_snap.get("movers", []):
		if r.is_empty():
			continue
		match r["t"]:
			"light", "sound":
				var src: Vector2 = move_snap["fx"].get(r["t"] + str(r["i"]), Vector2.ZERO)
				var to: Vector2 = tf.call(src)
				var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
				e["x"] = snappedf(to.x, 0.01)
				e["z"] = snappedf(to.y, 0.01)
				if view.fx != null:
					view.fx.dirty = true
			"ramp":
				var src: Array = move_snap["ramps"][r["i"]]
				view.ramps[r["i"]]["a"] = tf.call(src[0])
				view.ramps[r["i"]]["b"] = tf.call(src[1])
				changed = true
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
	var on_own := only_stickers()
	for x in move_snap.get("stickers", []):
		if on_own:
			x[0]["r"] = wrapf(float(x[1]["r"]) - turn, -PI, PI)  # on its surface, clockwise as objects
			view.sticker_fx.redo(x[0])
		elif int(x[0]["u"]) == 0:
			var spin := Basis(Vector3.UP, -turn)
			var mid := Vector3(pivot.x, 0, pivot.y)
			view.sticker_fx.carry(x[0], x[1], Transform3D(spin, mid + Vector3(d.x, 0, d.y) - spin * mid))
	if changed:
		view.request_rebuild()
	_show_marks()


func _select_key(event: InputEvent) -> bool:
	if event.is_action_pressed("delete"):
		delete_selection()
		return true
	if event.is_action_pressed("cancel"):
		if sel.is_empty():
			return false  # nothing picked: Esc goes on to its next step
		clear_selection()
		return true
	if event.is_action_pressed("rotate"):
		# Shift+R (rotate_back) also matches rotate: it turns the other way.
		if sel.is_empty():
			return false
		_take_snapshot()
		_move_by(Vector2.ZERO, -PI / 2.0 if event.is_action_pressed("rotate_back") else PI / 2.0, _snap(_centre()))
		_take_snapshot()
		return true
	# Ungroup first: Ctrl+Shift+G also matches Ctrl+G.
	if event.is_action_pressed("ungroup"):
		unlock_selection()
		return true
	if event.is_action_pressed("group"):
		lock_selection()
		return true
	return false


# The ground rectangle around everything picked (dm_mode.gd frames it with F).
# Rect2() when nothing is picked.
func sel_rect() -> Rect2:
	_validate()
	var pts: Array = []
	for x in sel:
		match x["t"]:
			"room", "edge":
				for q in view.rooms[x["i"]]["pts"]:
					pts.append(q)
			"line", "end":
				pts.append(view.lines[x["i"]]["a"])
				pts.append(view.lines[x["i"]]["b"])
			"prop":
				pts.append(Vector2(view.props[x["i"]]["x"], view.props[x["i"]]["z"]))
			"light":
				pts.append(Vector2(view.lights[x["i"]]["x"], view.lights[x["i"]]["z"]))
			"sound":
				pts.append(Vector2(view.sounds[x["i"]]["x"], view.sounds[x["i"]]["z"]))
			"ramp":
				pts.append(view.ramps[x["i"]]["a"])
				pts.append(view.ramps[x["i"]]["b"])
			"seg":
				pts.append(x["edge"][0])
				pts.append(x["edge"][1])
			"door":
				pts.append(view.doors[x["i"]])
			"effect":
				pts.append(Vector2(view.effects[x["i"]]["x"], view.effects[x["i"]]["z"]))
			"sticker":
				var at: Vector3 = view.sticker_fx.world(view.stickers[x["i"]]).origin
				pts.append(Vector2(at.x, at.z))
			"window", "checkpoint", "spawn", "zone", "ground", "floor":
				for s in _outline_of(x):
					pts.append_array(s)
	if pts.is_empty():
		return Rect2()
	var r := Rect2(pts[0], Vector2.ZERO)
	for q in pts:
		r = r.expand(q)
	return r


func _centre() -> Vector3:
	# The middle of the selection's ground rectangle (sel_rect, which F also uses).
	# The old version grew a Rect2 inside a lambda, but GDScript lambdas copy
	# local variables, so it always returned (0, 0) and R swung things away.
	var c := sel_rect().get_center()
	return Vector3(c.x, 0, c.y)


# ---------------- Selection set (job J5) ----------------

# Ctrl+C / Ctrl+V: what was copied, kept for the whole session (New and Open
# don't clear it), inside the game only. {} = nothing copied yet.
static var clipboard := {}
var loose_at := Vector2.ZERO   # where on the screen copied stickers that are on nothing copied go
var press_at = null            # a sticker drag starts once the mouse has moved a little from here


# Ctrl+A: everything on the build level, as box select picks it (not script
# objects or laid items; doors go with their walls). Leaves the tool on Select.
func select_all() -> void:
	if dm.tool != "select":
		dm._set_tool("select")
	var lv := view.edit_level
	var on := func(y) -> bool: return absf(float(y) - lv) < 0.01
	sel.clear()
	for i in view.rooms.size():
		if on.call(view.rooms[i]["y"]):
			sel.append({"t": "room", "i": i})
	for i in view.lines.size():
		if on.call(view.lines[i]["y"]):
			sel.append({"t": "line", "i": i})
	for id in view.props:
		var o: Dictionary = view.props[id]
		if not o.has("world") and on.call(0.0 if o.get("t", false) else o["y"]):
			sel.append({"t": "prop", "i": id})
	for i in view.lights.size():
		if on.call(view.lights[i]["y"]):
			sel.append({"t": "light", "i": i})
	for i in view.sounds.size():
		if on.call(view.sounds[i]["y"]):
			sel.append({"t": "sound", "i": i})
	for i in view.ramps.size():
		if on.call(view.ramps[i]["y0"]):
			sel.append({"t": "ramp", "i": i})
	for i in view.stickers.size():
		if on.call(view.sticker_fx.level(view.stickers[i])):
			sel.append({"t": "sticker", "i": i})
	if lv < 0.01:
		for key in view.effects:
			sel.append({"t": "effect", "i": key})
	_show_marks()
	_sync_controls()
	dm._status("%d selected on this level." % sel.size())


# Ctrl+C: the selection goes to the clipboard.
func copy_selection() -> void:
	var data := _gather()
	if data.is_empty():
		dm._status("Select whole rooms, walls, objects, lights, sounds, stairs or effects to copy.")
		return
	clipboard = data
	dm._status(("Copied %d." % (sel.size() - int(data["skipped"]))) + _skip_note(int(data["skipped"])))


# Ctrl+V: the copy's middle lands on p (snapped like a move; Alt: exact), on the
# build level, keeping its own height differences. The copy becomes the selection.
func paste_at(p: Vector3) -> void:
	if clipboard.is_empty():
		dm._status("Nothing copied yet (%s copies the selection)." % _KeyText.key_text("copy"))
		return
	if dm.tool != "select":
		dm._set_tool("select")
	var c: Vector2 = clipboard["centre"]
	var d := _grid_step(Vector2(p.x, p.z) - c, clipboard)
	loose_at = dm.get_viewport().get_mouse_position()
	var skipped := _paste_data(clipboard, d, view.edit_level - float(clipboard["base"]))
	dm._status(("Pasted %d." % sel.size()) + _skip_note(skipped))


# Ctrl+D: a copy d away (one square toward the screen's bottom right), on the
# same levels. The clipboard is left alone. The copy becomes the selection.
func duplicate_selection(d: Vector2) -> void:
	var data := _gather()
	if data.is_empty():
		dm._status("Select whole rooms, walls, objects, lights, sounds, stairs or effects to duplicate.")
		return
	if dm.tool != "select":
		dm._set_tool("select")
	loose_at = Vector2(40, 40)  # stickers on their own: a bit to the bottom right on the screen
	for x in data["loose"]:
		loose_at += dm.camera.unproject_position(x[1]) / data["loose"].size()
	var skipped := int(data["skipped"]) + _paste_data(data, d, 0.0)
	dm._status(("Duplicated %d." % sel.size()) + _skip_note(skipped))


# Ctrl+wheel in Select: turns the picked objects, lights and sounds by `turn`
# around the selection's middle. Rooms, walls and stairs turn only by 90° (R).
func turn_picked(turn: float) -> void:
	_validate()
	if sel.is_empty():
		return
	if not sel.all(func(x): return x["t"] in ["prop", "light", "sound", "sticker"]):
		dm._status("Ctrl+wheel turns objects, lights, sounds and stickers; %s / %s turn everything 90°." % [_KeyText.key_text("rotate"), _KeyText.key_text("rotate_back")])
		return
	var c := _centre()
	_take_snapshot()
	_move_by(Vector2.ZERO, turn, Vector2(c.x, c.z))
	_take_snapshot()


func _skip_note(k: int) -> String:
	if k <= 0:
		return ""
	return " %d left out: lone doors and parts of walls only go with their whole room or wall, effects only on level 0, or the scene is full." % k


# A paste offset on the move grid (0.25 for objects only, else 0.5); Alt: exact.
func _grid_step(d: Vector2, data: Dictionary) -> Vector2:
	if Input.is_action_pressed("no_snap"):
		return d
	var only_props: bool = data["rooms"].is_empty() and data["lines"].is_empty() and data["ramps"].is_empty()
	var step := 0.25 if only_props else 0.5
	return Vector2(snappedf(d.x, step), snappedf(d.y, step))


# The selection as data to paste: whole rooms and walls with the doors, windows
# and wall pieces on them, stairs, objects, lights, sounds, effects. A lone door,
# one wall of a room, a wall end or a wall stretch is counted in "skipped".
# "centre": the middle of it all; "base": its lowest level. {} if nothing to copy.
func _gather() -> Dictionary:
	_validate()
	var data := {"rooms": [], "lines": [], "props": [], "lights": [], "sounds": [], "ramps": [],
			"effects": [], "doors": [], "windows": [], "pieces": [], "stickers": [], "loose": [], "skipped": 0}
	var walls: Array = []  # [a, b, y] of every copied wall, for what sits on them
	var pts: Array = []
	var levels: Array = []
	for r in sel:
		match r["t"]:
			"room":
				var rm: Dictionary = view.rooms[r["i"]]
				data["rooms"].append(rm.duplicate(true))
				var rp: PackedVector2Array = rm["pts"]
				for e in rp.size():
					walls.append([rp[e], rp[(e + 1) % rp.size()], float(rm["y"])])
					pts.append(rp[e])
				levels.append(float(rm["y"]))
			"line":
				var l: Dictionary = view.lines[r["i"]]
				data["lines"].append(l.duplicate(true))
				walls.append([l["a"], l["b"], float(l["y"])])
				pts.append(l["a"])
				pts.append(l["b"])
				levels.append(float(l["y"]))
			"prop":
				var o: Dictionary = view.props[r["i"]].duplicate(true)
				o.erase("node")
				data["props"].append(o)
				pts.append(Vector2(o["x"], o["z"]))
				levels.append(0.0 if o.get("t", false) else float(o["y"]))
			"light":
				var lt: Dictionary = view.lights[r["i"]]
				data["lights"].append(lt.duplicate(true))
				pts.append(Vector2(lt["x"], lt["z"]))
				levels.append(float(lt["y"]))
			"sound":
				var sd: Dictionary = view.sounds[r["i"]]
				data["sounds"].append(sd.duplicate(true))
				pts.append(Vector2(sd["x"], sd["z"]))
				levels.append(float(sd["y"]))
			"ramp":
				var rmp: Dictionary = view.ramps[r["i"]]
				data["ramps"].append(rmp.duplicate(true))
				pts.append(rmp["a"])
				pts.append(rmp["b"])
				levels.append(float(rmp["y0"]))
			"effect":
				var fx: Dictionary = view.effects[r["i"]]
				data["effects"].append({"x": fx["x"], "z": fx["z"], "kind": fx["kind"], "rot": fx["rot"]})
				pts.append(Vector2(fx["x"], fx["z"]))
				levels.append(0.0)
			"sticker":
				pass  # below
			_:
				data["skipped"] += 1
	# Attached objects are copied with what they hang on (and their own, and so on).
	var have := {}
	for o in data["props"]:
		have[int(o.get("u", 0))] = true
	var k := 0
	while k < data["props"].size():
		for cid in view.children_of(view.prop_by_uid(int(data["props"][k].get("u", 0)))):
			var cu := int(view.props[cid].get("u", 0))
			if not have.has(cu):
				have[cu] = true
				var c: Dictionary = view.props[cid].duplicate(true)
				c.erase("node")
				data["props"].append(c)
		k += 1
	# Stickers: those on a copied room, wall, stairs or object go with it; the others on their own.
	var with_it: Array = []
	for r in sel:
		if r["t"] in ["room", "line", "ramp"]:
			with_it.append_array(dm.stickers_ui.on_built(r))
	for i in view.stickers.size():
		var s: Dictionary = view.stickers[i]
		if have.has(int(s["u"])) if int(s["u"]) > 0 else with_it.any(func(x): return is_same(x, s)):
			data["stickers"].append(SceneView.Stickers.make(s))
		elif _has({"t": "sticker", "i": i}):
			data["loose"].append([SceneView.Stickers.make(s), view.sticker_fx.world(s).origin, view.sticker_fx.grown(s)])
	if pts.is_empty() and not data["loose"].is_empty():
		var at: Vector3 = data["loose"][0][1]
		data["centre"] = Vector2(at.x, at.z)
		data["base"] = view.edit_level
		return data
	if pts.is_empty():
		return {}
	var on_wall := func(q: Vector2, y: float) -> bool:
		for w in walls:
			if absf(float(w[2]) - y) < 0.01 and Geometry2D.get_closest_point_to_segment(q, w[0], w[1]).distance_to(q) < 0.35:
				return true
		return false
	for i in view.doors.size():
		if on_wall.call(view.doors[i], float(view.door_info[i]["y"])):
			data["doors"].append([view.doors[i], view.door_info[i].duplicate(true)])
	for v in view.windows:
		if on_wall.call(v["p"], float(v["y"])):
			data["windows"].append(v.duplicate(true))
	for v in view.pieces:
		for w in walls:
			if absf(float(w[2]) - float(v["y"])) < 0.01 \
					and Geometry2D.get_closest_point_to_segment(v["a"], w[0], w[1]).distance_to(v["a"]) < 0.05 \
					and Geometry2D.get_closest_point_to_segment(v["b"], w[0], w[1]).distance_to(v["b"]) < 0.05:
				data["pieces"].append(v.duplicate(true))
				break
	var box := Rect2(pts[0], Vector2.ZERO)
	for q in pts:
		box = box.expand(q)
	data["centre"] = box.get_center()
	data["base"] = float(levels.min())
	return data


# Adds a copy of `data` moved by d and raised by `shift`, with new group numbers
# and numbered names, and selects it. Returns how many things didn't fit.
func _paste_data(data: Dictionary, d: Vector2, shift: float) -> int:
	var gmap := {}
	var names := {}  # old object name (lower case) -> the copy's name
	var skipped := 0
	var new_sel: Array = []
	var lv := func(y) -> float: return clampf(float(y) + shift, 0.0, SceneView.MAX_LEVEL)
	var move := func(q: Vector2) -> Vector2: return Rooms.snap(q + d)
	for rm in data["rooms"]:
		if view.rooms.size() >= SceneView.MAX_ROOMS:
			skipped += 1
			continue
		var nr: Dictionary = rm.duplicate(true)
		var pts := PackedVector2Array()
		for q in rm["pts"]:
			pts.append(move.call(q))
		nr["pts"] = pts
		nr["y"] = lv.call(rm["y"])
		nr["g"] = _new_group(int(rm["g"]), gmap)
		view.rooms.append(nr)
		new_sel.append({"t": "room", "i": view.rooms.size() - 1})
	for l in data["lines"]:
		if view.lines.size() >= SceneView.MAX_LINES:
			skipped += 1
			continue
		var nl: Dictionary = l.duplicate(true)
		nl["a"] = move.call(l["a"])
		nl["b"] = move.call(l["b"])
		nl["y"] = lv.call(l["y"])
		nl["g"] = _new_group(int(l["g"]), gmap)
		view.lines.append(nl)
		new_sel.append({"t": "line", "i": view.lines.size() - 1})
	for dr in data["doors"]:
		if view.doors.size() >= SceneView.MAX_DOORS:
			break
		var info: Dictionary = (dr[1] as Dictionary).duplicate(true)
		info["y"] = lv.call(info["y"])
		if str(info["name"]) != "":
			info["name"] = _numbered(str(info["name"]), func(s): return view.door_named(s) >= 0)
		view.doors.append(move.call(dr[0]))
		view.door_info.append(info)
	for v in data["windows"]:
		if view.windows.size() >= SceneView.MAX_WINDOWS:
			break
		var nw: Dictionary = v.duplicate(true)
		nw["p"] = move.call(v["p"])
		nw["y"] = lv.call(v["y"])
		view.windows.append(nw)
	for v in data["pieces"]:
		if view.pieces.size() >= SceneView.MAX_PIECES:
			break
		var np: Dictionary = v.duplicate(true)
		np["a"] = move.call(v["a"])
		np["b"] = move.call(v["b"])
		np["y"] = lv.call(v["y"])
		view.pieces.append(np)
	for v in data["ramps"]:
		var spec: Dictionary = (v["s"] as Dictionary).duplicate(true)
		if not view.add_ramp(move.call(v["a"]), move.call(v["b"]), float(v["w"]), lv.call(v["y0"]), lv.call(v["y1"]), str(v["k"]), spec, false):
			skipped += 1
			continue
		if v.get("h", false):
			view.ramps[-1]["h"] = true
		new_sel.append({"t": "ramp", "i": view.ramps.size() - 1})
	var umap := {}  # copied object's persistent id -> its copy
	for o in data["props"]:
		var oy: float = (0.0 if o.get("t", false) else float(o["y"])) + shift
		var at: Vector2 = move.call(Vector2(o["x"], o["z"]))
		var pid := view.add_prop(str(o["kind"]), at.x, at.y, float(o["rot"]), float(o["size"]), (o["spec"] as Dictionary).duplicate(true),
				_new_group(int(o["g"]), gmap), int(o["seed"]), clampf(oy, 0.0, SceneView.MAX_LEVEL), int(o.get("b", -1)))
		if pid < 0:
			skipped += 1
			continue
		if o.get("t", false) and oy < 0.01:
			view.props[pid]["t"] = true  # sits on the ground, as the original does
			view.move_prop(pid, at.x, at.y)
		view.set_prop_h(pid, float(o.get("h", 0.0)))
		view.set_prop_tilt(pid, float(o.get("rx", 0.0)), float(o.get("rz", 0.0)))
		if Models.is_kind(str(o["kind"])) and not o["spec"].is_empty():
			view.paint_prop(pid, (o["spec"] as Dictionary).duplicate(true))  # add_prop() leaves models their own look
		if o.has("m"):
			view.props[pid]["m"] = o["m"]  # an overridden mount side goes with the copy
		umap[int(o.get("u", 0))] = pid
		var n := str(o.get("name", ""))
		if n != "":
			var nn := _numbered(n, func(s): return view.prop_by_name(s) >= 0)
			view.props[pid]["name"] = nn
			names[n.to_lower()] = nn
		new_sel.append({"t": "prop", "i": pid})
	# Copies hang on the copy of their parent, or on the original when it wasn't copied.
	for o in data["props"]:
		var np = umap.get(int(o.get("u", 0)))
		var pu := int(o.get("p", 0))
		if np == null or pu == 0:
			continue
		var to: int = umap[pu] if umap.has(pu) else view.prop_by_uid(pu)
		if to >= 0:
			view.attach_prop(np, to)
	for l in data["lights"]:
		var on := str(l.get("on", ""))
		if names.has(on.to_lower()):
			on = names[on.to_lower()]  # a light that follows a copied object follows the copy
		var at: Vector2 = move.call(Vector2(l["x"], l["z"]))
		var li := view.add_light(Vector3(at.x, lv.call(l["y"]), at.y), float(l.get("b", 2.0)), float(l.get("d", 4.0)),
				str(l.get("c", "ffcc88")), int(l.get("neg", 0)), on)
		if li < 0:
			skipped += 1
			continue
		if l.has("h"):
			view.lights[li]["h"] = l["h"]  # its own height goes with the copy
		for key in ["e", "sh", "off"]:
			if l.has(key):
				view.lights[li][key] = l[key]  # and its brightness, shadows and switch
		new_sel.append({"t": "light", "i": li})
	for s in data["sounds"]:
		var on := str(s.get("on", ""))
		if names.has(on.to_lower()):
			on = names[on.to_lower()]
		var at: Vector2 = move.call(Vector2(s["x"], s["z"]))
		var si := view.add_sound(Vector3(at.x, lv.call(s["y"]), at.y), str(s["s"]), float(s.get("r", 8.0)), float(s.get("v", 0.8)), on)
		if si < 0:
			skipped += 1
			continue
		if s.has("h"):
			view.sounds[si]["h"] = s["h"]
		new_sel.append({"t": "sound", "i": si})
	for fx in data["effects"]:
		if absf(shift) > 0.01:
			skipped += 1  # effects live on level 0 only
			continue
		var ex := roundi(float(fx["x"]) + d.x)
		var ez := roundi(float(fx["z"]) + d.y)
		view.add_effect(ex, ez, str(fx["kind"]), float(fx["rot"]))
		new_sel.append({"t": "effect", "i": SceneView.effect_key(ex, ez, str(fx["kind"]))})
	if view.fx != null:
		view.fx.dirty = true
	view.rebuild_rooms()
	view.prune_doors()
	for s0 in data["stickers"]:
		var s := SceneView.Stickers.make(s0)
		if int(s["u"]) == 0:
			s["p"] += Vector3(d.x, shift, d.y)
		elif umap.has(int(s["u"])):
			s["u"] = int(view.props[umap[int(s["u"])]]["u"])  # in the object's own space: only its owner changes
		else:
			continue
		s["g"] = _new_group(int(s["g"]), gmap)
		new_sel.append({"t": "sticker", "i": view.sticker_fx.add(s)})
	var laid: Array = dm.stickers_ui.paste(data["loose"], loose_at)
	for r in laid:
		view.stickers[r["i"]]["g"] = _new_group(int(view.stickers[r["i"]]["g"]), gmap)
	new_sel.append_array(laid)
	skipped += data["loose"].size() - laid.size()
	sel = new_sel
	moving = false
	door_sel = -1
	_show_marks()
	_sync_controls()
	return skipped


# The copy's group for an original group g (0 = none): each original group gets
# one new number, so picking a copy never picks the originals.
func _new_group(g: int, gmap: Dictionary) -> int:
	if g <= 0:
		return 0
	if not gmap.has(g):
		gmap[g] = int(gmap.get(-1, _next_group()))
		gmap[-1] = int(gmap[g]) + 1
	return int(gmap[g])


# "Chest" -> "Chest 2", "Chest 2" -> "Chest 3" (the next number not taken);
# taken(name) says whether a name is in use. Scripts never see two of a name.
func _numbered(n: String, taken: Callable) -> String:
	var base := n
	var k := 2
	var parts := n.rsplit(" ", true, 1)
	if parts.size() == 2 and parts[1].is_valid_int():
		base = parts[0]
		k = int(parts[1]) + 1
	var out := "%s %d" % [base, k]
	while taken.call(out):
		k += 1
		out = "%s %d" % [base, k]
	return out


# ---------------- Doors ----------------

# The picked door takes the panel's kind, lock and name.
# The kit door options as a door keeps them: "shape.frame.leaf".
func _door_kit() -> String:
	return _dw_code(Models.DOOR_KEYS)


# The kit window options as a window piece keeps them: "window.shutters".
func _window_kit() -> String:
	return _dw_code(Models.WINDOW_KEYS)


func _dw_code(keys: Array) -> String:
	var parts := PackedStringArray()
	for key in keys:
		var o: OptionButton = dw_opts[key]
		parts.append(str(o.get_item_metadata(maxi(o.selected, 0))))
	return ".".join(parts)


# Window mode of the Doors / Windows tool: a window in the clicked kit wall
# section, in the panel's window style (right click removes it).
func _place_window(p: Vector3, right: bool) -> void:
	var g := _wall_point(p)
	if right:
		if view.remove_window(g, 1.2):
			dm._status("Window removed.")
		return
	if view.add_window(g, _window_kit()):
		dm._status("Window placed.")
	else:
		dm._status("This puts windows in Village kit walls. For another wall: pick it with Select, then Section type > Window.")


func _door_changed() -> void:
	if _syncing or door_sel < 0 or door_sel >= view.doors.size():
		return
	var info: Dictionary = view.door_info[door_sel]
	var k := str(door_kind.get_item_metadata(door_kind.selected))
	var nm := door_name.text.strip_edges()
	# Only Select restyles a placed door; the Doors / Windows tool changes type, lock and name.
	var kd: String = _door_kit() if dm.tool == "select" else str(info.get("kd", ""))
	if info["k"] == k and info["lock"] == door_lock.button_pressed and info["name"] == nm and str(info.get("kd", "")) == kd:
		return
	info["k"] = k
	info["lock"] = door_lock.button_pressed
	info["name"] = nm
	info["kd"] = kd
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
	var kd := str(info.get("kd", "")).split(".")
	if kd.size() == 3 and dm.tool == "select":  # the place tool keeps the style chosen for new doors
		for pair in [["door", kd[0]], ["frame", kd[1]], ["leaf", kd[2]]]:
			var o: OptionButton = dw_opts[pair[0]]
			for i in o.item_count:
				if str(o.get_item_metadata(i)) == pair[1]:
					o.select(i)
	_syncing = false
	var q: Vector2 = view.doors[door_sel]
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(Vector3(q.x, float(info["y"]) + 0.05 - piece_marks.position.y, q.y))
	im.surface_add_vertex(Vector3(q.x, float(info["y"]) + 2.4 - piece_marks.position.y, q.y))
	im.surface_end()
	piece_marks.mesh = im
	piece_marks.visible = true
	dm._status("Door picked%s." % ((": " + info["name"]) if info["name"] != "" else ""))


# ---------------- Wall pieces ----------------

static func _same_edge(x: Array, y: Array) -> bool:
	return ((x[0] as Vector2).distance_to(y[0]) < 0.03 and (x[1] as Vector2).distance_to(y[1]) < 0.03) \
			or ((x[0] as Vector2).distance_to(y[1]) < 0.03 and (x[1] as Vector2).distance_to(y[0]) < 0.03)


func _paint_piece(face: int) -> void:
	if _style_edges().is_empty():
		dm._status("Pick a wall with Select first.")
		return
	view.set_piece_face(_style_edges(), face, dm.paint_look.spec())


# The wall segments the Section type and wall face controls change: those picked with Select.
func _style_edges() -> Array:
	var out: Array = []
	for r in sel:
		if r["t"] == "seg":
			out.append(r["edge"])
	return out


# Shows the picked edges and their type in the controls.
func _sync_piece() -> void:
	var edges := _style_edges()
	if edges.is_empty():
		piece_marks.visible = false
		return
	var t := "wall"
	var pi := view.piece_for(edges[0])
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
	piece_marks.visible = false  # Select's own marks show the picked walls


func clear_selection() -> void:
	sel.clear()
	moving = false
	_show_marks()
	if piece_type != null:
		_sync_piece()


func delete_selection() -> void:
	_validate()
	if sel.is_empty():
		return
	var room_ids: Array = []
	var line_ids: Array = []
	var gone := {"light": [], "sound": [], "door": [], "ramp": [], "window": [], "ground": [], "zone": [], "checkpoint": []}
	var segs: Array = []
	# First, as whole things: an object takes its own stickers with it, which moves the numbers.
	for s in sel.filter(func(r): return r["t"] == "sticker").map(func(r): return view.stickers[r["i"]]):
		view.sticker_fx.remove(dm.stickers_ui.index_of(s))
	for r in sel:
		match r["t"]:
			"light", "sound", "door", "ramp", "window", "ground", "zone", "checkpoint":
				gone[r["t"]].append(r["i"])
			"floor":
				view.remove_floor(int(view.floors[r["i"]]["x"]), int(view.floors[r["i"]]["z"]))
			"spawn":
				view.spawn = null
			"effect":
				var fx: Dictionary = view.effects[r["i"]]
				view.remove_effect(int(fx["x"]), int(fx["z"]), str(fx["kind"]))
			"seg":
				# A whole line wall goes; a stretch of a room's outline becomes an opening.
				var li := int(r["owner"][1])
				if r["owner"][0] == "line" and li < view.lines.size() and _same_edge(r["edge"], [view.lines[li]["a"], view.lines[li]["b"]]):
					if not line_ids.has(li):
						line_ids.append(li)
				else:
					segs.append(r["edge"])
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
	for k in gone:
		var ids: Array = gone[k]
		ids.sort()
		ids.reverse()
		for i in ids:
			match k:
				"light":
					view.lights.remove_at(i)
				"sound":
					view.sounds.remove_at(i)
				"door":
					view.doors.remove_at(i)
					view.door_info.remove_at(i)
				"ramp":
					view.ramps.remove_at(i)
				"window":
					view.windows.remove_at(i)
				"ground":
					view.grounds.remove_at(i)
				"zone":
					dm.triggers.remove_at(i)
				"checkpoint":
					dm.checkpoints.remove_at(i)
	if sel.any(func(r): return r["t"] in ["zone", "checkpoint", "spawn"]):
		dm._refresh_trigger_ui()
	if view.fx != null:
		view.fx.dirty = true
	if not segs.is_empty():
		view.set_piece_type(segs, "none")
	door_sel = -1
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
	for s in view.stickers:
		g = maxi(g, int(s["g"]))
	return g + 1


# Attaches the picked objects to the one picked last: they then move, turn,
# resize, copy and delete with it.
func attach_selection() -> void:
	_validate()
	var ids: Array = []
	for r in sel:
		if r["t"] == "prop":
			ids.append(r["i"])
	if ids.size() < 2:
		dm._status("Pick the objects to attach, then Shift+click the object to attach them to, last.")
		return
	var to: int = ids.back()
	var n := 0
	for id in ids.slice(0, ids.size() - 1):
		if view.attach_prop(id, to):
			n += 1
	dm._status("Attached %d to the last picked object." % n + ("" if n == ids.size() - 1 else " Some would have hung on themselves and were left."))


func detach_selection() -> void:
	_validate()
	var n := 0
	for r in sel:
		if r["t"] == "prop" and view.props.has(r["i"]) and int(view.props[r["i"]].get("p", 0)) != 0:
			view.detach_prop(r["i"])
			n += 1
	dm._status("Detached %d." % n if n > 0 else "None of the picked objects is attached to anything.")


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
			"sticker":
				view.stickers[r["i"]]["g"] = g


# The wall settings show the first picked wall's values.
func _sync_controls() -> void:
	var item := _picked_wall()
	if item.is_empty():
		return
	if new_look.is_empty():
		new_look = _panel_look()
	var b: Array = item["b"] if item.has("pts") else item["b2"]
	var kv := Models.kit_values(str(item.get("st", "plain")))
	var look := {"type": KIT if not kv.is_empty() else (ROUGH if float(b[0]) > 0.0 else PLAIN), "h": item["h"], "lump": b[1], "kit": kv}
	look["floor" if not kv.is_empty() else "rough"] = b[0]
	_use_look(look)


# Changes that one setting of every picked wall; what else they have stays.
func _apply_look(what: String) -> void:
	_validate()
	for r in sel:
		var it := _wall_item(r)
		if it.is_empty():
			continue
		var st := str(it.get("st", "plain"))
		var bk := "b" if it.has("pts") else "b2"
		match what:
			"h":
				it["h"] = height_spin.value
			"bump":
				if Models.is_kit(st) == (wall_type == KIT):
					it[bk] = _bump()
			"type":
				it["st"] = _style(st)
				it[bk] = _bump()
			_:
				var kit := Models.kit_values(st)
				if not kit.is_empty():
					kit[what] = _picked_option(what)
					it["st"] = Models.kit_code(kit)
	view.request_rebuild()


# Orange outlines around everything selected.
func _show_marks() -> void:
	_validate()
	var lines := PackedVector3Array()
	for r in sel:
		lines.append_array(dm.picker.outline(r))
	marks.visible = not lines.is_empty()
	if marks.visible:
		marks.mesh = dm.picker._line_mesh(lines)
