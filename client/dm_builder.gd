extends Node
# Scene builder tools, used by dm_mode.gd:
#   Room:  drag a rectangle or circle, or click the corners of a polygon
#          (click the first corner again, or Enter, to close it; Esc cancels).
#          Overlapping rooms merge into one; "Cut a hole" takes floor away.
#          Right click a room removes it; Ctrl+Z removes the last room.
#   Walls: drag a straight wall at any angle; right click removes one.
#   Doors / Windows: click a room wall to put a doorway, door or hidden door
#          there (kind, lock and name in Tool settings), or a window in a kit wall;
#          click a door to pick it (Selection changes it); right click removes it.
#   Stairs: drag from the low end: straight stairs, spiral stairs or a ramp
#          (kind, width and rise in Tool settings) from this level up (or down);
#          right click removes one.
#   Roof:  click inside a room to switch its roof on or off (Fill), or drag
#          over squares to roof them (Tile; right drag removes).
#   Select: click a room (inside it), one of its walls, a free wall (or its
#          end), or an object; Shift adds; drag on empty ground draws a box.
#          Drag the selection to move it (a room wall drags that side of its
#          room). R turns it, Delete removes it, Ctrl+G locks it together
#          (picking one then picks all), Ctrl+Shift+G unlocks. What is
#          picked is changed in the Selection window.
# Level: everything is built on the level (height) set on the bottom line; "Hide
# above" lets the DM look inside. Players walk up ramps and stairs.
# Tool settings shows only what the tool in use needs (_show_parts). The wall
# settings for new rooms and walls are kept between games in LOOK_FILE; picked
# walls have their own in Selection. The World window (sky, time, fog) is built here too.

const SceneJoin := preload("res://scene_join.gd")
const SceneView := preload("res://scene_view.gd")
const SceneSky := preload("res://scene_sky.gd")
const Textures := preload("res://textures.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const SoftMoves := preload("res://soft_moves.gd")
const Models := preload("res://models.gd")
const WallControls := preload("res://wall_controls.gd")
const DmClock := preload("res://dm_clock.gd")
const TOOLS := ["room", "doors_windows", "roof", "walls", "select", "stairs"]

var dm                          # dm_mode.gd (camera, view, panels, specs)
var view: SceneView
var shape_list: OptionButton    # rectangle / circle / polygon
var op_list: OptionButton       # add / cut
var roof_check: CheckBox
const DARK := "Dark (no sky, indoors)"
const USUAL_SKY := "The usual one (%s)"
var sky_button: Button         # shows the sky; a click opens them as pictures
var sky_times := {}            # "dusk" / "night" -> the same for the sky at that time
const _KeyText := preload("res://input_actions.gd")  # key names in help texts (fmt)
var space_button: Button        # Select: gizmo on the object's own axes (on) or the world's (off)

var drag_from = null            # Vector2 where a rectangle/circle drag began
var poly: PackedVector2Array    # polygon corners clicked so far
var outline: MeshInstance3D     # preview of the room being drawn
var outline_mat: StandardMaterial3D
var roofing := 0                # 1 = adding roof squares, 2 = removing (while dragging)
var parts := {}                 # section id -> VBoxContainer (_show_parts shows those the tool needs)
var new_walls: WallControls     # Tool settings: what new rooms and walls are made of
var face_buttons: Array = []     # Selection, "Only one side": a Button per SceneView.FACES
var kit_buttons: Array = []      # the same for village walls, per SceneView.KIT_PARTS
var picked_walls: WallControls  # Selection: the same settings of several picked walls
var far_check: CheckBox        # Selection: "Always visible" of several picked objects ...
var shadow_check: CheckBox
var sit_row: Control           # ... how those that stand on the ground do so on bumps
var sit_pick: OptionButton
var far_fog: SpinBox           # ... and how much fog lies on them
const FAR_FOG_TIP := "How much of it the fog hides, the same from near and far. 0 = none, 100 = only its outline, in the colour of the fog or the horizon."
const SHADOW_TIP := "Untick it and light from lamps, torches and the sun passes through it."
var picked_box: VBoxContainer   # Selection: what several picked walls and wall sections have in common
var height_spin: SpinBox        # wall height for new walls (new_walls')
var width_row: Control
var place_row: Control
var door_looks: GridContainer
var kit_door_head: Label
var _shown: Array = []          # what _show_parts last showed
var dw_opts := {}               # door and window kit option key (Models.DOOR_KEYS, WINDOW_KEYS) -> OptionButton
var dw_place: OptionButton      # Doors / Windows tool: 0 = door, 1 = window
var door_rows: VBoxContainer    # controls only doors use
var window_rows: GridContainer  # controls only windows use
var line_from = null            # Vector2 where a line wall drag began

# Selection (Select tool). Each entry: {"t": "room"|"edge"|"line"|"end"|"prop", "i": index
# or prop id, "e": edge index or line end 0/1}.
var sel: Array = []
var picked_last := {}           # the entry clicked last (of things locked together, Selection shows this one)
var moving := false
var move_from := Vector2.ZERO
var move_snap: Dictionary = {}  # copies of what moves, taken when the drag starts
var join_snap: Array = []      # the added scenes that move: [entry, as it was]
var moved_joins: Array = []    # the same, as the scripts in them know it (settle_joins)
var box_from = null             # screen point where a selection box began
var marks: MeshInstance3D       # outlines of the selection
var box_marks: MultiMeshInstance3D  # ... of the objects in it: one cube of lines, fitted to each
var _syncing := false           # filling the controls from the selection
var piece_type: OptionButton    # item metadata = wall type id
var pass_opts := {}             # "lb"/"sb"/"vb" -> OptionButton: light / sound / sight through this wall piece
var door_kind: OptionButton     # item metadata = kind id
var door_lock: CheckBox
var door_name: LineEdit
var level_spin: SpinBox         # the level being built on (height in metres; on the bottom line)
var hide_above: Button          # the bottom line's Hide above
var ramp_kind: OptionButton
var ramp_body: OptionButton
var ramp_floats := [false, true, false]  # the body last chosen for each kind: floating or not
var ramp_width: SpinBox
var ramp_climb: SpinBox
var ramp_from = null            # Vector2 where a ramp drag began

var seg_spin: SpinBox           # Segment size: the snap grid for drawing
var roof_mode: OptionButton     # Roof tool: fill (whole room) or tile (squares)
var time_from: OptionButton     # World: what the time of day comes from (none, a fixed hour, the world clock)
var clock_ui: DmClock
var time_slider: HSlider
var time_label: Label
const WEATHERS := ["clear", "rain", "snow"]
const WEATHER_FADE := 3.0        # seconds the weather takes to change when the GM changes it in Play mode
var distance_ui := {}           # World panel: scene_sky.gd DEFAULTS key -> its control
var weather_ui := {}             # World panel: "k", "a", "w", "dir" (scene_weather.gd DEFAULTS) -> its control
var grave_check: CheckBox        # Play mode: gravestones on or off
var weather_back: Button         # Play mode: the scene's own weather again
var _weather_timer: Timer
var weather_loud := 1.0          # how loud it is: set in the Music window
var _weather_set := {}           # Play mode: what goes to everybody when the timer ends
var fog_ui := {}                # World panel: fog setting (scene_fog.gd DEFAULTS, "all", "lo", "hi") -> its control
const LOOK_FILE := "user://new_walls.json"  # the last wall type, height and roughness for new walls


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
	marks.layers = dm.ThingCard.MARKS
	add_child(marks)
	box_marks = MultiMeshInstance3D.new()
	box_marks.material_override = mark_mat
	box_marks.multimesh = MultiMesh.new()
	box_marks.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	box_marks.multimesh.mesh = _cube_lines()
	box_marks.layers = dm.ThingCard.MARKS
	box_marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(box_marks)
	_build_panel()


# The settings of the structure tools and of Select, in the Tool settings window.
func _build_panel() -> void:
	var box: VBoxContainer = dm._part(dm.tool_box)
	for id in ["room", "stairs", "roof", "floor", "terrain", "carve", "walls", "looks", "doors", "select", "grid"]:
		parts[id] = dm._part(box)
	_build_tool_parts()
	_head(parts["walls"], "NEW ROOMS AND WALLS")
	new_walls = WallControls.new()
	parts["walls"].add_child(new_walls)
	new_walls.setup(self, "new")
	new_walls.changed.connect(_look_changed)
	height_spin = new_walls.height_spin
	var row := _row(parts["looks"], "")
	dm._look_button(row, "wall", "New walls")
	row = _row(parts["looks"], "")
	dm._look_button(row, "floor", "New floors")
	_build_door_part(parts["doors"])
	_build_select_part(parts["select"])
	row = _row(parts["grid"], "Segment size")
	seg_spin = _spin(row, 0.01, 2.0, 0.25, 0.5)
	_KeyText.bind_text(seg_spin, "tooltip_text", "The grid that room corners, wall ends, stairs and moved things snap to, in squares (hold {no_snap}: no snapping).")
	level_spin = dm.level_spin  # on the bottom line
	level_spin.value_changed.connect(func(_v): _set_level())
	hide_above = dm.hide_above_button
	hide_above.set_pressed_no_signal(true)
	hide_above.toggled.connect(func(_on): _set_level())
	_build_picked(dm.picked_walls_box)
	_build_sky_time()
	_load_look()
	_show_parts()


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
	roof_check.tooltip_text = "Every room you draw gets a roof at once."
	roof_check.focus_mode = Control.FOCUS_NONE
	parts["room"].add_child(roof_check)
	row = _row(parts["stairs"], "Kind")
	ramp_kind = _options(row, ["Straight", "Spiral", "Ramp"])
	ramp_kind.tooltip_text = "Straight or spiral stairs, or a smooth ramp."
	ramp_kind.item_selected.connect(func(i):
		ramp_body.select(int(ramp_floats[i]))
		dm._set_tool("stairs"))
	width_row = _row(row, "Width")
	ramp_width = _spin(width_row, 0.01, 8.0, 0.5, 1.5)
	ramp_width.tooltip_text = "In metres. Spiral stairs are as wide as you drag."
	row = _row(parts["stairs"], "Body")
	ramp_body = _options(row, ["Filled", "Floating"])
	ramp_body.tooltip_text = "Filled: solid down to the floor.\nFloating: only the steps or the slope and what carries them; characters can walk under it where there is room."
	ramp_body.item_selected.connect(func(i):
		ramp_floats[ramp_kind.selected] = i == 1
		dm._set_tool("stairs"))
	row = _row(parts["stairs"], "Stairs rise by (m)")
	ramp_climb = _spin(row, -SceneView.MAX_LEVEL, SceneView.MAX_LEVEL, 0.25, 3.0)
	ramp_climb.tooltip_text = "How far up the stairs go from the build height (minus goes down)."
	row = _row(parts["roof"], "A click")
	roof_mode = _options(row, ["Fill (whole room)", "Tile (squares)"])
	roof_mode.tooltip_text = "Fill: click inside a room to switch its roof on or off.\nTile: drag over squares to roof them."
	roof_mode.item_selected.connect(func(_i): dm._set_tool("roof"))
	dm.ground_tools.build_floor(parts["floor"])
	dm.ground_tools.build_terrain(parts["terrain"])
	dm.carver.build(parts["carve"])
	var roofs := CheckBox.new()
	roofs.text = "Show roofs"
	roofs.tooltip_text = dm.roofs_button.tooltip_text + " The same switch as Roofs at the bottom of the screen and in the View menu."
	roofs.focus_mode = Control.FOCUS_NONE
	roofs.button_pressed = dm.roofs_button.button_pressed
	roofs.toggled.connect(func(on: bool): dm.roofs_button.button_pressed = on)
	dm.roofs_button.toggled.connect(func(on: bool): roofs.set_pressed_no_signal(on))
	parts["roof"].add_child(roofs)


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
		var o := _kit_option(grid, opt)
		o.tooltip_text = "Of what you place next. For a placed one: pick it and use Selection."
		dw_opts[key] = o
	var drow := HFlowContainer.new()
	door_rows.add_child(drow)
	_text(drow, "Door type")
	door_kind = OptionButton.new()
	door_kind.focus_mode = Control.FOCUS_NONE
	for k in SceneView.DOOR_KINDS:
		door_kind.add_item(SceneView.DOOR_KINDS[k])
		door_kind.set_item_metadata(door_kind.item_count - 1, k)
	door_kind.select(1)
	door_kind.tooltip_text = "What the next door is."
	drow.add_child(door_kind)
	door_lock = CheckBox.new()
	door_lock.text = "Locked"
	door_lock.tooltip_text = "Players can't open it; you and trigger scripts can."
	door_lock.focus_mode = Control.FOCUS_NONE
	drow.add_child(door_lock)
	var nrow := HBoxContainer.new()
	door_rows.add_child(nrow)
	_text(nrow, "Name")
	door_name = LineEdit.new()
	door_name.placeholder_text = "e.g. Gate"
	door_name.custom_minimum_size = Vector2(90, 0)
	door_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	door_name.tooltip_text = "Trigger scripts find the next door by this name."
	door_name.text_submitted.connect(func(_t): door_name.release_focus())
	nrow.add_child(door_name)


# A choice among a wall kit's pieces.
func _kit_option(grid: Node, opt: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.fit_to_longest_item = false  # long names don't widen the window
	o.clip_text = true
	o.custom_minimum_size = Vector2(130, 0)
	for v in opt[2]:
		o.add_item(Models.KIT_LABELS.get(v, v))
		o.set_item_metadata(o.item_count - 1, v)
	grid.add_child(o)
	return o


func _build_select_part(box: VBoxContainer) -> void:
	var select_row := HBoxContainer.new()
	box.add_child(select_row)
	space_button = Button.new()
	space_button.text = "Object axes"
	space_button.toggle_mode = true
	space_button.button_pressed = true
	space_button.focus_mode = Control.FOCUS_NONE
	_KeyText.bind_text(space_button, "tooltip_text", "On: the gizmo's arrows and rings lie along the picked thing: an object's length, width and height, however it is turned (a wall: along it). Off: the world's axes. With several things picked the gizmo always uses the world's. {gizmo_space} switches.")
	space_button.toggled.connect(func(on: bool):
		if dm.gizmo != null:
			dm.gizmo.set_local(on))
	select_row.add_child(space_button)
	dm._free_button(select_row, "Off: objects moved with the gizmo re-stick to the surface toward them (a drag along an object's outward arrow lifts it free). On: they move freely. {free_place} switches; the Objects tool uses the same setting.")


func _row(parent: Node, t: String) -> HFlowContainer:
	var r := HFlowContainer.new()  # wraps when the window is narrow
	parent.add_child(r)
	if t != "":
		_text(r, t)
	return r


# Selection: what several picked objects share.
func _build_picked_objects(box: VBoxContainer) -> void:
	parts["picked_objects"] = box
	_head(box, "ALL PICKED OBJECTS")
	far_check = CheckBox.new()
	far_check.text = "Always visible"
	far_check.tooltip_text = "Players see them however far away they are: draw distance and fog don't hide them."
	far_check.focus_mode = Control.FOCUS_NONE
	far_check.toggled.connect(func(on: bool): _set_far("always visible", func(id): view.set_prop_far(id, on, view.props[id].get("fa", 0.0))))
	box.add_child(far_check)
	shadow_check = CheckBox.new()
	shadow_check.text = "Casts shadows"
	shadow_check.tooltip_text = SHADOW_TIP
	shadow_check.focus_mode = Control.FOCUS_NONE
	shadow_check.toggled.connect(func(on: bool): _set_far("shadows of objects", func(id): view.set_prop_shadow(id, on)))
	box.add_child(shadow_check)
	sit_row = _row(box, "Uneven ground")
	sit_pick = OptionButton.new()
	sit_pick.focus_mode = Control.FOCUS_NONE
	sit_pick.tooltip_text = dm.SIT_TIP
	for t in ["Automatic", "Level", "Tilted"]:
		sit_pick.add_item(t)
	sit_pick.item_selected.connect(func(i: int): _set_far("on uneven ground", func(id):
		if view.footing.can_sit(id):
			view.footing.set_sit(id, i)))
	sit_row.add_child(sit_pick)
	var row := _row(box, "Fog on them (%)")
	far_fog = _spin(row, 0.0, 100.0, 5.0, 0.0)
	far_fog.allow_greater = false
	far_fog.step = 0.1
	far_fog.custom_arrow_step = 5.0
	far_fog.tooltip_text = FAR_FOG_TIP
	far_fog.value_changed.connect(func(v: float): _set_far("fog on objects", func(id): view.set_prop_far(id, true, v / 100.0)))


func _picked_objects() -> Array:
	return sel.filter(func(r): return r["t"] == "prop" and view.props.has(r["i"])).map(func(r): return r["i"])


func _set_far(title: String, change: Callable) -> void:
	if not _syncing:
		dm._inspect_edit(title, "props:" + title, func(): _picked_objects().map(change))


# Every frame while things are picked: shows what they are now, after undo too.
func show_picked_objects() -> void:
	var box: Control = parts["picked_objects"]
	var ids: Array = _picked_objects() if sel.size() > 1 and dm._inspect_one().is_empty() else []
	box.visible = not ids.is_empty()
	if ids.is_empty():
		return
	var all: bool = ids.all(func(id): return view.props[id].get("far", false))
	far_check.set_pressed_no_signal(all)
	shadow_check.set_pressed_no_signal(ids.all(func(id): return not view.props[id].get("ns", false)))
	var sit: Array = ids.filter(view.footing.can_sit)
	sit_row.visible = not sit.is_empty()
	if not sit.is_empty():
		sit_pick.select(int(view.props[sit[0]].get("sit", 0)))  # the first one's
	(far_fog.get_parent() as Control).visible = all
	if not far_fog.get_line_edit().has_focus():
		_syncing = true
		far_fog.value = view.props[ids[0]].get("fa", 0.0) * 100.0  # the first one's
		_syncing = false


# Selection: the settings several picked walls and wall sections share (one alone
# has its own fields there), and the buttons that paint one side of picked walls.
func _build_picked(box: VBoxContainer) -> void:
	picked_box = box
	parts["picked_walls"] = dm._part(box)
	_head(parts["picked_walls"], "ALL PICKED WALLS")
	picked_walls = WallControls.new()
	parts["picked_walls"].add_child(picked_walls)
	picked_walls.setup(self, "picked")
	picked_walls.changed.connect(_apply_look)
	_build_picked_objects(dm._part(box))
	var type_box: VBoxContainer = dm._part(box)
	parts["piece"] = type_box
	_head(type_box, "ALL PICKED WALL SECTIONS")
	var prow := _row(type_box, "Section type")
	piece_type = OptionButton.new()
	piece_type.focus_mode = Control.FOCUS_NONE
	piece_type.fit_to_longest_item = false
	piece_type.custom_minimum_size = Vector2(150, 0)
	piece_type.tooltip_text = "What the picked wall sections are: wall, opening, window, glass..."
	for t in SceneView.WALL_TYPES:
		piece_type.add_item(SceneView.WALL_TYPES[t])
		piece_type.set_item_metadata(piece_type.item_count - 1, t)
	piece_type.item_selected.connect(func(i: int):
		var edges := _style_edges()
		if not _syncing and not edges.is_empty():
			view.set_piece_type(edges, str(piece_type.get_item_metadata(i))))
	prow.add_child(piece_type)
	for k in [["lb", "Light", "Whether light gets through. As its type: through windows, glass, force fields, openings and invisible walls."],
			["sb", "Sound", "Whether sound gets through. As its type: through windows, force fields, phantom walls, openings and invisible walls."],
			["vb", "Sight", "Whether targeting and attacks get through. As its type: through windows, phantom walls, openings and invisible walls.\nWalking stays as the type says."]]:
		var passrow := _row(type_box, k[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		for t in ["As its type", "Passes", "Blocked"]:
			o.add_item(t)
		o.tooltip_text = k[2]
		var key: String = k[0]
		o.item_selected.connect(func(i: int):
			var edges := _style_edges()
			if not _syncing and not edges.is_empty():
				view.set_piece_pass(edges, key, [-1, 0, 1][i]))
		passrow.add_child(o)
		pass_opts[key] = o
	for i in SceneView.FACES.size():
		face_buttons.append(dm._button(dm.face_row, SceneView.FACES[i], func(): _paint_piece(i)))
		face_buttons[-1].tooltip_text = "Puts the Surfaces texture on only the %s of the picked walls." % str(SceneView.FACES[i]).to_lower()
	for i in SceneView.KIT_PARTS.size():
		kit_buttons.append(dm._button(dm.face_row, SceneView.KIT_PARTS[i], func(): _paint_kit(i)))
		kit_buttons[-1].tooltip_text = ["Puts the Surfaces texture on only the side of the picked village walls that faces the room.",
				"Puts the Surfaces texture on only the outside of the picked village walls, above their base.",
				"Puts the Surfaces texture on only the base of the picked village walls: the strip at the foot of the outside."][i]
	dm._button(dm.face_row, "Back to plain wall", func():
		dm.undo_mark("Back to plain wall")
		view.reset_pieces(_style_edges())
		_sync_piece()
		dm.undo_commit()).tooltip_text = "Takes the section type, light, sound, sight and painted sides off the picked wall sections."


# The World panel: sky, time of day, lighting, weather and fog. In Play mode only the weather, as it is now.
func _build_sky_time() -> void:
	var all: VBoxContainer = dm._small_panel_box("dm.world", "World")
	var box: VBoxContainer = dm._part(all)
	parts["world"] = box
	var srow := _row(box, "Sky")
	sky_button = _sky_button(srow, "sky", func():
		var now := str(view.sky.get("t", ""))
		dm.browse("sky", "Sky", now, _on_sky, DARK))
	sky_button.tooltip_text = "The sky and light of the whole scene: opens the skies as pictures. With a time of day it is the sky by day. Your own pictures (Library > From my computer) can be skies too, best as panoramas twice as wide as high."
	var ground := _row(box, "")
	dm._look_button(ground, "world", "Ground")
	dm.model_ui.build(dm, dm._part(box))
	var road_part: VBoxContainer = dm._part(box)
	time_from = _options(_row(box, "Time of day"), ["None", "Fixed hour", "World clock"])
	time_from.tooltip_text = "None: the sky keeps its own light.\nFixed hour: sun, sky and light as at the hour below.\nWorld clock: they change with Foundry's world time.\nThe dark indoor sky has no time of day."
	time_from.item_selected.connect(func(_i): _on_time())
	var trow := _row(box, "Hour")
	parts["hour"] = trow
	time_slider = HSlider.new()
	time_slider.min_value = 0.0
	time_slider.max_value = 24.0
	time_slider.step = 0.25
	time_slider.value = 12.0
	time_slider.custom_minimum_size = Vector2(140, 0)
	time_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	time_slider.tooltip_text = "The time of day in this scene."
	time_slider.focus_mode = Control.FOCUS_NONE
	time_slider.value_changed.connect(func(_v): _on_time())
	trow.add_child(time_slider)
	time_label = Label.new()
	trow.add_child(time_label)
	var more: VBoxContainer = dm._part(box)
	parts["sky_times"] = more
	for time in ["dusk", "night"]:
		sky_times[time] = _sky_button(_row(more, "Sky at " + time), "sky_" + time, func():
			dm.browse("sky", "Sky at " + time, str(view.sky.get(time, "")), _on_sky_time.bind(time), USUAL_SKY % _sky_name(SceneSky.NAMED[time])))
		sky_times[time].tooltip_text = "The sky that shows at %s: opens the skies as pictures. The usual one is %s.\nWhen it comes: by the hour of the sun, with the world clock by its curves." % [time, _sky_name(SceneSky.NAMED[time])]
	clock_ui = DmClock.new()
	clock_ui.clock = view.clock
	clock_ui.send = func(m): dm.send.call(m)
	all.add_child(clock_ui)
	_on_time_label()
	box = dm._part(all)
	parts["world_far"] = box
	_distance_controls(box)
	dm.world_light = dm._part(box)  # dm_fx.gd fills it
	dm.travel_ui.build(dm, road_part, dm._part(all), ground.get_child(0))
	_weather_controls(all)
	_name_controls(all)
	_grave_controls(all)
	dm.hard_ui.build_play(dm._part(all))
	dm._trigger_reset_box(all, true)
	box = dm._part(all)
	parts["world_fog"] = box
	_fog_controls(box)
	sync_sky()


# How far players see, and what stands on the horizon (scene_sky.gd draws it).
func _distance_controls(box: VBoxContainer) -> void:
	var row := _row(box, "Draw distance")
	var on := CheckBox.new()
	on.text = "On"
	on.focus_mode = Control.FOCUS_NONE
	on.tooltip_text = "On: what is far away fades out for the players. Your own view never fades."
	on.toggled.connect(func(_b): _on_distance())
	row.add_child(on)
	distance_ui["on"] = on
	var d := _spin(row, 1.0, 1000.0, 10.0, 150.0)
	d.tooltip_text = "How far the players see, in metres. Things begin to fade a little before the middle and are gone at this distance."
	d.value_changed.connect(func(_v): _on_distance())
	distance_ui["d"] = d
	var more: VBoxContainer = dm._part(box)
	parts["horizon"] = more
	var l := Label.new()
	l.text = "On the horizon"
	more.add_child(l)
	var ticks := HFlowContainer.new()
	more.add_child(ticks)
	for k in [["trees", "Trees"], ["hills", "Hills"], ["mountains", "Mountains"], ["clouds", "Clouds"]]:
		var c := CheckBox.new()
		c.text = k[1]
		c.focus_mode = Control.FOCUS_NONE
		c.tooltip_text = "Pictures of %s in the far distance, all around the scene. They shift a little as one walks and can't be reached." % str(k[1]).to_lower()
		c.toggled.connect(func(_b): _on_distance())
		ticks.add_child(c)
		distance_ui[k[0]] = c
	var s := _spin(_row(more, "Their height (%)"), 1.0, 300.0, 10.0, 100.0)
	s.tooltip_text = "How tall what stands on the horizon is. 100 = as usual, 200 = twice as tall."
	s.value_changed.connect(func(_v): _on_distance())
	distance_ui["size"] = s


func _on_distance() -> void:
	if _syncing:
		return
	var d := {}
	for k in distance_ui:
		d[k] = distance_ui[k].value if distance_ui[k] is SpinBox else int(distance_ui[k].button_pressed)
	var changed: String = d.keys().filter(func(k): return d[k] != view.distance[k]).reduce(func(a, k): return a + k, "")
	dm._inspect_edit("draw distance or horizon", "world:" + changed, func(): view.set_distance(d))


# Rain, snow and wind (scene_weather.gd draws them). Scene mode: the scene's own, saved with
# it. Play mode: what everybody has now, until it is changed or the scene is shown again.
func _weather_controls(box: VBoxContainer) -> void:
	parts["weather_line"] = HSeparator.new()
	box.add_child(parts["weather_line"])
	var o := _options(_row(box, "Weather"), ["Clear", "Rain", "Snow"])
	o.tooltip_text = "Rain or snow, for everyone in this scene. It stays dry under roofs, upper floors and objects, and is heard duller inside.\nHow loud it is: Music window, under AMBIENCE."
	o.item_selected.connect(func(i: int):
		if WEATHERS[i] == "clear":  # a storm ends with its wind; then the wind can be set
			weather_ui["w"].set_value_no_signal(view.SceneWeather.DEFAULTS["w"])
		_on_weather())
	weather_ui["k"] = o
	var more: VBoxContainer = dm._part(box)
	for n in [["a", "Strength (%)", 10.0, "How much falls. 100 = steady, 20 = a drizzle, 200 = a downpour."],
			["w", "Wind (m/s)", 1.0, "How hard it blows outside, with rain or snow or without. 10 = a storm.\nIt drives rain and snow, smoke, flames and mist along, and is heard from about 2 on."],
			["dir", "Wind direction (°)", 15.0, "Where the wind blows to: 0 = up on the map, 90 = right, 180 = down, 270 = left."]]:
		parts["weather_" + n[0]] = _row(more, n[1])
		var s := _spin(parts["weather_" + n[0]], 0.0, 100.0, n[2], 0.0)
		s.tooltip_text = n[3]
		s.allow_lesser = n[0] == "dir"
		s.value_changed.connect(func(_v): _on_weather())
		weather_ui[n[0]] = s
	weather_back = dm._button(box, "Back to the scene's own", func(): _send_weather(null))
	weather_back.tooltip_text = "Ends the weather that you or a script made: the scene has the weather that is saved with it again."
	_weather_timer = Timer.new()
	_weather_timer.one_shot = true
	_weather_timer.timeout.connect(func(): _send_weather(_weather_set))
	add_child(_weather_timer)


# Play mode: the names of all creatures in the scene, for the players. One by one: Selection.
func _name_controls(all: VBoxContainer) -> void:
	var box: VBoxContainer = dm._part(all)
	parts["names"] = box
	box.add_child(HSeparator.new())
	var l := Label.new()
	l.text = "Creatures' names, for players"
	box.add_child(l)
	var row := HFlowContainer.new()
	box.add_child(row)
	for b in [["Show all names", true, "Players see the names of all creatures that are in this scene now. New ones start hidden."],
			["Hide all names", false, "Players see no creature's name in this scene, only \"Unknown Creature\" where one is needed."]]:
		dm._button(row, b[0], func(): dm._send_here({"type": "enemy-names", "on": b[1]})).tooltip_text = b[2]


# Play mode: the gravestones of the players' dead characters (graves.gd), in every scene of this world. Only
# where the game system's rules module has them (dm_mode.gd set_rules).
func _grave_controls(all: VBoxContainer) -> void:
	var box: VBoxContainer = dm._part(all)
	parts["graves"] = box
	box.add_child(HSeparator.new())
	grave_check = CheckBox.new()
	grave_check.text = "Gravestones"
	grave_check.tooltip_text = "Every dead character of a player gets a gravestone near the spawn point, in all scenes.\nOff: nobody sees them. Nobody bumps into them either way."
	grave_check.button_pressed = true
	grave_check.focus_mode = Control.FOCUS_NONE
	grave_check.toggled.connect(func(on): dm.send.call({"type": "graves-set", "on": on}))
	box.add_child(grave_check)
	dm._button(box, "Clean up...", dm.open_clean_up).tooltip_text = "Opens a list of all old characters and bodies, to remove old ones: some, or everything dead at once. It asks before anything goes."


func sync_graves(on: bool) -> void:
	grave_check.set_pressed_no_signal(on)


# Shows the weather of the mode in use.
func sync_weather() -> void:
	if weather_back == null:
		return
	for k in ["world", "world_far", "world_fog", "weather_line"]:
		(parts[k] as Control).visible = dm.edit_mode
	(parts["graves"] as Control).visible = not dm.edit_mode
	(parts["names"] as Control).visible = not dm.edit_mode
	_on_time_label()
	weather_back.visible = not dm.edit_mode and view.weather_over != null
	dm.travel_ui.sync()
	dm.model_ui.sync()
	dm._show_trigger_state()
	dm.hard_ui._refresh_play()
	if not dm.edit_mode and not _weather_timer.is_stopped():
		return  # what the GM is setting right now goes first
	var w: Dictionary = view.weather if dm.edit_mode or view.weather_over == null else view.weather_over
	if w.is_empty():
		w = view.SceneWeather.DEFAULTS
	_syncing = true
	weather_ui["k"].select(WEATHERS.find(w["k"]))
	for k in ["a", "w", "dir"]:
		weather_ui[k].value = w[k]
	weather_loud = w.get("v", 1.0)
	_syncing = false
	_show_weather_rows(w)


# Only the settings that do something in this weather.
func _show_weather_rows(w: Dictionary) -> void:
	(parts["weather_a"] as Control).visible = w["k"] != "clear"
	(parts["weather_dir"] as Control).visible = float(w["w"]) > 0.0


func _weather_shown() -> Dictionary:
	return {"k": WEATHERS[maxi(weather_ui["k"].selected, 0)], "a": weather_ui["a"].value, "w": weather_ui["w"].value, "dir": weather_ui["dir"].value,
		"v": weather_loud}


# How loud rain and wind are (the Music window), of the weather there is now: heard at once. The
# scene's own is saved with the scene.
func set_weather_loud(v: float) -> void:
	v = snappedf(v, 0.0001)  # as SceneWeather.clean keeps it
	weather_loud = v
	var over: bool = not dm.edit_mode and view.weather_over != null
	var w: Dictionary = view.weather_over if over else view.weather
	if w.is_empty():
		return
	w["v"] = v
	dm.mixer.scene_level("weather-now" if over else "weather", v)
	if over:
		_weather_set = w.duplicate()
		_weather_timer.start(0.3)  # for who comes later


func _on_weather() -> void:
	if _syncing:
		return
	var w := _weather_shown()
	_show_weather_rows(w)
	if dm.edit_mode:
		view.set_weather(w, 1.0)
		return
	view.set_weather_over(w, WEATHER_FADE)
	weather_back.visible = true
	_weather_set = w
	_weather_timer.start(0.3)  # not one message for every step of a number


# Play mode: everybody in this scene gets it (null = the scene's own again).
func _send_weather(w) -> void:
	_weather_timer.stop()
	view.set_weather_over(w, WEATHER_FADE)
	if dm.loaded_scene != "":
		dm._send_here({"type": "weather-set", "weather": w, "fade": WEATHER_FADE})
	sync_weather()


# The World panel's fog settings (scene_fog.gd draws them).
func _fog_controls(box: VBoxContainer) -> void:
	box.add_child(HSeparator.new())
	_fog_check(box, "on", "Fog in this scene", "Distance fog and drifting mist, for everyone in this scene.")
	box = dm._part(box)
	parts["fog"] = box
	var c := ColorPickerButton.new()
	c.edit_alpha = false
	c.focus_mode = Control.FOCUS_NONE
	c.custom_minimum_size = Vector2(40, 24)
	c.tooltip_text = "The colour of the fog in full light. In the dark it is dark too, except where a lamp lights the mist."
	c.color_changed.connect(func(_c): _on_fog())
	_row(box, "Fog colour").add_child(c)
	fog_ui["c"] = c
	_fog_number(box, "dd", "Distance fog density", 0.005, "Hides what is far away. 0 = none, 0.03 = haze, 0.2 = thick. Lamps don't light this part.")
	_fog_number(box, "st", "Distance fog starts at (m)", 5.0, "Up to this distance the air is clear. 0 = the fog begins right at the player. The nearer and thicker the fog, the more it hides the sky and the horizon.")
	_fog_number(box, "md", "Mist density", 0.1, "The drifting mist above the floors. 0 = none, 0.6 = light, 3 = thick. Lamps light it.")
	_fog_number(box, "h", "Mist height (m)", 0.1, "How far the mist reaches above the floor. It always stays below ceilings.")
	_fog_number(box, "sp", "Drift speed (m/s)", 0.1, "How fast the mist moves. 0 = it stands still; below 0 = the other way.").allow_lesser = true
	_fog_number(box, "dir", "Drift direction (°)", 15.0, "Where the mist drifts to: 0 = up on the map, 90 = right, 180 = down, 270 = left.").allow_lesser = true
	_fog_check(box, "in", "Mist indoors", "Mist inside rooms and under roof squares.")
	_fog_check(box, "out", "Mist outdoors", "Mist everywhere outside rooms.")
	_fog_check(box, "all", "Mist on every storey", "Off: only on floors between the two heights below.")
	_fog_number(box, "lo", "Lowest floor (m)", 0.5, "Mist only on floors at this height or higher (the height beside the level at the bottom of the screen).")
	_fog_number(box, "hi", "Highest floor (m)", 0.5, "Mist only on floors at this height or lower (the height beside the level at the bottom of the screen).")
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
	for k in ["dd", "st", "md", "h", "sp", "dir"]:
		fog_ui[k].value = f[k]
	fog_ui["all"].button_pressed = not f.has("lo") and not f.has("hi")
	fog_ui["lo"].value = f.get("lo", 0.0)
	fog_ui["hi"].value = f.get("hi", f.get("lo", 0.0))
	_syncing = false
	_fog_storeys()


# The settings show while the fog is on; the two storey heights while "Mist on every storey" is off.
func _fog_storeys() -> void:
	(parts["fog"] as Control).visible = fog_ui["on"].button_pressed
	for k in ["lo", "hi"]:
		(fog_ui[k].get_parent() as Control).visible = not fog_ui["all"].button_pressed


func _on_fog() -> void:
	if _syncing:
		return
	var f := {"c": (fog_ui["c"].color as Color).to_html(false)}
	for k in ["on", "in", "out"]:
		f[k] = 1 if fog_ui[k].button_pressed else 0
	for k in ["dd", "st", "md", "h", "sp", "dir"]:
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
	view.edit_level = level_spin.value
	view._cut_hull()
	view.show_levels(level_spin.value if hide_above.button_pressed else INF)
	outline.position.y = level_spin.value  # the selection's marks know their own heights
	dm.focus.y = level_spin.value
	dm._update_camera()
	dm._status("Building on level %.1f m." % level_spin.value)


# PgUp / PgDn (dm_mode._scene_keys): one storey up (dir 1) or down (-1). A storey is
# as high as the walls, so the next floor lies on top of them. Where the scene has a
# floor up to 0.55 m from there (the generator and older scenes leave 0.5 m between
# storeys), it goes to that floor.
func step_level(dir: int) -> void:
	var to := _next_level(level_spin.value, dir)
	if is_equal_approx(to, level_spin.value):
		dm._status("Already on the %s level." % ("highest" if dir > 0 else "lowest"))
		return
	level_spin.value = to


func _next_level(now: float, dir: int) -> float:
	# From one storey of a carved cave to the next, unless something else is built in between.
	var cave := INF
	if not view.hollow.is_empty():
		var here := false
		for y: float in view.hollow.levels():
			here = here or absf(y - now) < 0.551
			if (y - now) * dir > 0.551:
				cave = minf(cave, (y - now) * dir)
		if not here:
			cave = INF if cave > _storey(now, dir) + 0.551 else cave
	var to := _next_built(now, dir)
	if cave < INF and not [view.rooms, view.lines, view.grounds].any(func(l): return l.any(func(it): return is_equal_approx(float(it["y"]), to) and not is_equal_approx(to, now))):
		return now + dir * cave
	return to


func _next_built(now: float, dir: int) -> float:
	var to := clampf(now + dir * _storey(now, dir), 0.0, SceneView.MAX_LEVEL)
	var near := 0.551
	var aim := to
	for list in [view.rooms, view.lines, view.grounds]:
		for it in list:
			var y := float(it["y"])
			if (y - now) * dir > 0.01 and absf(y - aim) < near:
				near = absf(y - aim)
				to = y
	return to


# Shift+PgUp / Shift+PgDn: everything picked goes one storey up or down, and the build
# level with it. The lowest of it says from which storey.
func move_level(dir: int) -> void:
	_validate()
	var low := INF
	var stay := 0
	for r in sel:
		match r["t"]:
			"room":
				low = minf(low, view.rooms[r["i"]]["y"])
			"line":
				low = minf(low, view.lines[r["i"]]["y"])
			"ramp":
				low = minf(low, minf(view.ramps[r["i"]]["y0"], view.ramps[r["i"]]["y1"]))
			"ground":
				low = minf(low, view.grounds[r["i"]]["y"])
			"prop":
				low = minf(low, 0.0 if view.props[r["i"]].get("t", false) else float(view.props[r["i"]]["y"]))
			"light", "sound":
				low = minf(low, (view.lights if r["t"] == "light" else view.sounds)[r["i"]]["y"])
			"seg":  # a stretch of a line wall is that wall
				if _mover(r).get("t", "") == "line":
					low = minf(low, view.lines[_mover(r)["i"]]["y"])
				else:
					stay += 1
			"sticker", "door", "window", "checkpoint":
				pass  # with what they are on; a checkpoint alone has its height in Selection
			_:
				stay += 1
	if low == INF:
		dm._status("Pick rooms, walls, stairs, objects, lights or sounds first: those can go to another level.")
		return
	var to := _next_level(low, dir)
	if is_equal_approx(to, low):
		dm._status("Already on the %s level." % ("highest" if dir > 0 else "lowest"))
		return
	dm.gizmo.shift(to - low)
	level_spin.value = to
	dm._status("Moved to level %.1f m." % to + (" %d stay%s: effects, zones and single sides of rooms don't change level." % [stay, "s" if stay == 1 else ""] if stay > 0 else ""))


# How high the storey above height y (dir 1) or the one below it (-1) is: the walls of its
# room nearest to the middle of the view, else (no room there) the wall height for new rooms.
func _storey(y: float, dir: int) -> float:
	var at := Vector2(dm.focus.x, dm.focus.z)
	var best := INF
	var out: float = height_spin.value
	for rm in view.rooms:
		var top := float(rm["y"]) + float(rm["h"])
		if rm["cut"] or (absf(float(rm["y"]) - y) > 0.01 if dir > 0 else absf(top - y) > 0.551):
			continue
		var pts: PackedVector2Array = rm["pts"]
		var d := 0.0
		if not Geometry2D.is_point_in_polygon(at, pts):
			d = INF
			for e in pts.size():
				d = minf(d, Geometry2D.get_closest_point_to_segment(at, pts[e], pts[(e + 1) % pts.size()]).distance_to(at))
		if d < best:
			best = d
			out = rm["h"] if dir > 0 else y - float(rm["y"])
	return out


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


# The wall style new walls get.
func _style() -> String:
	return new_walls.style()


func _process(_delta: float) -> void:
	if new_walls != null:
		_show_parts()


# Shows the settings the tool in use needs, and nothing else.
func _show_parts() -> void:
	var now := [dm.tool, dm.edit_mode, sel, op_list.selected, ramp_kind.selected, roof_mode.selected, dm._floor_mode(), dw_place.selected,
			door_kind.selected, dm.scatter_check.button_pressed, view._build_gen, new_walls.wall_type,
			dm.scope_list.selected, dm.ground_tools.state(), dm.smoother.state(), dm.carver.state()]
	if now == _shown:
		return
	now[2] = sel.duplicate(true)
	_shown = now
	var t: String = dm.tool if dm.edit_mode else ""
	var adds: bool = t != "room" or op_list.selected == 0  # a hole has no walls or floor of its own
	parts["room"].visible = t == "room"
	roof_check.visible = adds
	parts["stairs"].visible = t == "stairs"
	width_row.visible = ramp_kind.selected != 1
	parts["roof"].visible = t == "roof"
	parts["floor"].visible = t == "floor"
	dm.ground_tools.show_parts(t, dm.scope_list.selected)
	dm.smoother.show_parts(t)
	dm.brush_row.visible = (t == "floor" and dm._floor_mode() == 0) or (t == "paint" and dm.scope_list.selected == 0) or (t == "smooth" and dm.smoother.brushes()) or (t == "roof" and roof_mode.selected == 1) \
			or (t == "objects" and dm.scatter_check.button_pressed) or t in ["trigger", "hard"]
	parts["terrain"].visible = t == "terrain"
	parts["carve"].visible = t == "carve"
	dm.carver.show_parts()
	parts["walls"].visible = t in ["room", "walls"] and adds
	new_walls.room = t == "room"
	new_walls.show_used()
	for slot in ["wall", "floor"]:
		var used: Array = ["room", "walls", "roof"] if slot == "wall" else ["room", "floor", "stairs"]
		(dm.look_buttons[slot].get_parent() as Control).visible = t in used and adds \
				and not (t == "walls" and new_walls.wall_type == WallControls.KIT)  # kit walls have their own two
	parts["looks"].visible = t in ["room", "walls", "roof", "floor", "stairs"] and adds
	parts["doors"].visible = t == "doors_windows"
	var win: bool = dw_place.selected == 1
	door_rows.visible = not win
	door_lock.visible = str(door_kind.get_item_metadata(maxi(door_kind.selected, 0))) != "gap"
	door_looks.visible = not win
	(dw_opts["leaf"] as OptionButton).visible = door_lock.visible
	door_looks.get_child((dw_opts["leaf"] as OptionButton).get_index() - 1).visible = door_lock.visible
	window_rows.visible = win
	parts["select"].visible = t == "select"
	parts["grid"].visible = t in ["room", "walls", "stairs", "select"]
	# Selection: one thing has its own fields; several walls share these.
	var many: bool = dm.edit_mode and dm._inspect_one().is_empty()
	parts["picked_walls"].visible = many and not _picked_wall().is_empty()
	parts["piece"].visible = many and not _style_edges().is_empty()
	dm.face_row.visible = dm.edit_mode and not _style_edges().is_empty()
	for b in face_buttons:
		b.visible = _style_edges(-1).size() > 0
	for i in kit_buttons.size():
		kit_buttons[i].visible = _style_edges(i).size() > 0


# ---------------- The wall settings ----------------

# The room or free wall of the first wall Select has picked ({} = none).
func _picked_wall() -> Dictionary:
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


func _load_look() -> void:
	if FileAccess.file_exists(LOOK_FILE):
		var d = JSON.parse_string(FileAccess.get_file_as_string(LOOK_FILE))
		if d is Dictionary and (d.get("kit", {}) is Dictionary):
			new_walls.use(d)


# A setting for new walls was changed by hand: it is kept for next time.
func _look_changed(_what: String) -> void:
	var f := FileAccess.open(LOOK_FILE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(new_walls.look()))


func _options(parent: Node, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.allow_reselect = true
	for t in items:
		o.add_item(t)
	parent.add_child(o)
	return o


func _sky_button(row: Node, id: String, what: Callable) -> Button:
	var b: Button = dm._button(row, "", what)
	b.expand_icon = true
	b.clip_text = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(134, 32)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.set_meta("id", id)  # (its text changes)
	return b


# Shows the loaded scene's sky on its button.
func sync_sky() -> void:
	dm.sync_world_look()
	sync_fog()
	sync_weather()
	_syncing = true
	time_from.select(2 if view.sky.has("c") else (1 if view.sky.has("h") else 0))
	time_slider.value = float(view.sky.get("h", 12.0))
	for k in distance_ui:
		if distance_ui[k] is SpinBox:
			distance_ui[k].set_value_no_signal(view.distance[k])
		else:
			distance_ui[k].set_pressed_no_signal(view.distance[k] == 1)
	_syncing = false
	_on_time_label()
	(parts["horizon"] as Control).visible = view.sky["k"] != "dark"
	show_sky()


func show_sky() -> void:
	var id := str(view.sky.get("t", ""))
	sky_button.icon = dm._tex_icon(id) if id != "" else null
	sky_button.text = _sky_name(id) if id != "" else DARK
	(parts["sky_times"] as Control).visible = id != "" and (view.sky.has("h") or view.sky.has("c"))
	for time in sky_times:
		var pic: String = SceneSky.at_time(view.sky, time)
		sky_times[time].icon = dm._tex_icon(pic)
		sky_times[time].text = _sky_name(pic)


func _sky_name(id: String) -> String:
	var known := Textures.library().has(id)
	return ("" if known or not id in dm.tex_ids else "My picture: ") + id.substr(5).get_file().get_basename() \
			+ ("" if known or id in dm.tex_ids else " (not on this computer)")


# The sky at dusk or at night; id "" = the usual one.
func _on_sky_time(id: String, time: String) -> void:
	var d: Dictionary = view.sky.duplicate()
	d.erase(time)
	if id != "":
		d[time] = id
	dm._inspect_edit("sky at " + time, "world:sky:" + time, func(): view.set_sky(d))
	show_sky()


# id "" = the dark indoor one.
func _on_sky(id: String) -> void:
	var d := {"k": "image", "t": id} if id != "" else {"k": "dark"}
	if view.sky.has("h"):
		d["h"] = view.sky["h"]
	if view.sky.has("c"):
		d["c"] = 1
	for time in sky_times:
		if view.sky.has(time):
			d[time] = view.sky[time]
	dm._inspect_edit("sky", "world:sky", func(): view.set_sky(d))
	(parts["horizon"] as Control).visible = id != ""
	show_sky()


# What a Scene tool does with the mouse and keys.
func help_text(tool: String) -> String:
	match tool:
		"stairs":
			return _KeyText.fmt("Straight stairs or ramp: drag from the bottom end to the top end. Spiral: drag from the centre outwards. They rise by \"Stairs rise by\" from the build height (open the wall at the top with a door, or pick it and set Section type to Opening). Hold {no_snap}: no snapping. Right click: remove one.")
		"room":
			return _KeyText.fmt("Left drag: draw a room (Polygon: click corners, click the first again or {finish_shape} to close). Overlapping rooms merge. Hold {no_snap}: no snapping. Right click: remove a room.")
		"doors_windows":
			return "Door: left click a wall to place a doorway, door or hidden door in the style below. Click a door that is there to pick it: Selection has its type, lock, name and look. Window: left click a kit wall section to put a window in it (one per section). Right click: remove the door or window."
		"roof":
			return "Fill: click inside a room to switch its roof. Tile: drag over squares (right drag removes)."
		"walls":
			return _KeyText.fmt("Left drag: a straight wall ({no_snap}: no snapping). Right click: remove a wall.")
		"floor":
			return "Lays ground: what you lay replaces the ground that was there, on open land, hills and floors alike. Does: Erase ground, or dragging with the right button, takes it away. What the world is made of everywhere else is Ground in World."
		"terrain":
			return _KeyText.fmt("Shapes the ground anywhere on level 0. Raise / lower: hold left to raise, right to lower. Level: press where the height is right and drag over what should get it. Boxes change when you let go. {undo} undoes a stroke.")
		"carve":
			return dm.carver.help()
		"select":
			return _KeyText.fmt("Click anything you built: a wall segment, room floor, wall end, object, light, sound, door, stairs, sticker or effect ({select_add} adds). A sticker slides over whatever surface you drag it to; Shift+wheel resizes it. Drag on empty ground: box. Drag: move (hold {no_snap}: no snapping). What is picked gets a gizmo: its arrows and squares move it, its rings turn it, snapped (hold {no_snap}: free). Doors and windows slide along their wall. {gizmo_space}: the thing's own axes or the world's; {free_place}: Free place (off: moved objects re-stick to the surface toward them). {rotate} / {rotate_back}: turn 90° either way; Ctrl+wheel: turn picked objects, lights and sounds 15°. {delete}: delete. {group}: group. {sel_level_up} / {sel_level_down}: one storey up or down. {select_all}: everything on this level. {copy} / {paste}: copy, paste at the mouse. {duplicate}: duplicate.")
		"paint":
			return _KeyText.fmt("Pick a texture in the Library, then click or drag over walls, floors, roofs and objects. Right click copies the texture under the mouse. {no_snap}+click paints the whole wall, {paint_room}+click the whole room.")
		"smooth":
			return "Click or drag where two textures meet: one fades into the other with a ragged edge. Right button: sharp again. Works on ground, hills, floors and walls."
		"stickers":
			return _KeyText.fmt("Pick a picture in the Library, then click any surface; it wraps around corners and bumps. {rotate}: turn 90°, Ctrl+wheel: 15°, Shift+wheel: size. Right click: remove.")
		"objects":
			if dm.scatter.on():
				return "Drag over the ground: objects are strewn inside the circle, up to the density set. Shift+wheel: size. Right click: remove one. One Undo takes a whole stroke back."
			return _KeyText.fmt("Pick an object in the Library, then click a floor, wall, ceiling or other object. {rotate}: turn 90°, Ctrl+wheel: 15°, Shift+wheel: size, hold {no_snap}: no snapping. Right click: remove. Select moves them.")
		"pictures":
			return _KeyText.fmt("Pick a picture in the Library or a far view, then click where it goes; it faces you. {rotate}: turn 90°, Ctrl+wheel: 15°, Shift+wheel: size. Right click: remove. Select changes placed ones, also whether they block walking.")
		"effect":
			return _KeyText.fmt("Left click: place it. {rotate}: turn. Right click: remove this kind.")
		"light", "sound":
			return "Left click: place one. Right click: remove the nearest one. Pick one with Select to change it in Selection."
		"trigger":
			return "Drag: paint the squares where the picked trigger works. Right drag: take squares away. Players never see them; a USES trigger's name is their hint (\"%s: Pull the lever\")." % _KeyText.key_text("use")
		"hard":
			return "Drag: paint squares of the picked area. Right drag: take squares away. In a fight, walking there uses up more movement; outside fights it changes nothing. Players don't see it unless you show it, also in the middle of a fight (Play mode: World). For whoever it doesn't slow down: Combat, Ignores difficult ground."
		"checkpoint":
			return "Left click: a named spot scripts can TELEPORT players to, and where they come back. The same name again moves it. Right click: remove."
		"measure":
			return dm.Pointer.HELP
		"spawn":
			return "Left click: where players start in this scene. Right click: remove it."
	return ""


func _on_time() -> void:
	_on_time_label()
	if _syncing:
		return
	var d: Dictionary = view.sky.duplicate()
	d.erase("h")
	d.erase("c")
	if time_from.selected == 1:
		d["h"] = time_slider.value
	elif time_from.selected == 2:
		d["c"] = 1
	dm._inspect_edit("time of day", "world:hour", func(): view.set_sky(d))
	show_sky()


func _on_time_label() -> void:
	(parts["hour"] as Control).visible = time_from.selected == 1
	clock_ui.visible = not dm.edit_mode or time_from.selected == 2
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
				clear_selection()  # doors are numbered: the pick may be another one now
				return
			var near := view.door_at(g, 0.6)
			if near >= 0:
				show_pick({"t": "door", "i": near})  # its settings are in Selection
				return
			if view.add_door(g, str(door_kind.get_item_metadata(door_kind.selected)), door_lock.button_pressed, door_name.text, _door_kit()):
				door_name.text = ""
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
				if view.rooms[ri]["roof"]:
					dm.smoother.roof_laid([view.Regions.piece(view.rooms[ri]["pts"])], view.rooms[ri]["y"])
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
		if view.add_line(line_from, to, height_spin.value, dm._new_spec("wall"), new_walls.bump(), _style(), new_walls.kit_texture("kf"), new_walls.kit_texture("kb")):
			dm.smoother.wall_drawn(view.lines[-1])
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
				["stairs", "spiral", "ramp"][clampi(ramp_kind.selected, 0, 2)], dm._new_spec("floor"), true, ramp_body.selected == 0):
			dm.smoother.stairs_drawn()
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
	if not view.add_room(pts, cut, roof_check.button_pressed and not cut, floor_spec, spec, spec, height_spin.value, new_walls.bump(), _style(),
			new_walls.kit_texture("kf"), new_walls.kit_texture("kb")):
		dm._status("That room is too small (or there are too many rooms).")
	else:
		dm.smoother.room_drawn(view.rooms[-1])
		dm._status("Room cut out." if cut else "Room added (%d rooms)." % view.rooms.size())
	cancel()


func _roof_cell(centre: Vector2i) -> void:
	for c in dm._brush_cells(centre):
		if roofing == 2:
			view.remove_roof(c.x, c.y)
		else:
			view.add_roof(c.x, c.y, dm._new_spec("wall"))
			dm.smoother.roof_laid([view.Regions.piece(Rooms.rect(Vector2(c) - Vector2(0.5, 0.5), Vector2(c) + Vector2(0.5, 0.5)))], 0.0)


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
	var fine := true  # only objects, all there: the usual case when there are many
	for r in sel:
		if r["t"] != "prop" or not view.props.has(r["i"]):
			fine = false
			break
	if fine:
		return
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
		or (r["t"] == "zone" and r["i"] < dm.triggers.size()) \
		or (r["t"] == "checkpoint" and r["i"] < dm.checkpoints.size()) \
		or (r["t"] == "spawn" and view.spawn != null))
	var whole := {}
	for r in sel:
		if r["t"] in ["room", "line"]:
			whole[r["t"] + str(r["i"])] = true
	sel = sel.filter(func(r): return not ((r["t"] == "edge" and whole.has("room" + str(r["i"]))) \
		or (r["t"] == "end" and whole.has("line" + str(r["i"])))))


# Whether this entry still stands for something.
func is_there(r: Dictionary) -> bool:
	var was := sel
	sel = [r]
	_validate()
	var there := not sel.is_empty()
	sel = was
	return there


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
	return {"t": "seg", "i": _seg_id(edge), "edge": edge, "owner": wp["owner"]}


static func _seg_id(edge: Array) -> String:
	return "%.2f,%.2f,%.2f,%.2f,%.2f" % [edge[0].x, edge[0].y, edge[1].x, edge[1].y, float(edge[2])]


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
# under: skip trigger zones, to reach what they cover.
# Selects one entry the picker found, instead of what was selected ({} = nothing).
func show_pick(r: Dictionary) -> void:
	clear_selection()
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
		if absf(float(view.rooms[ri]["y"]) - float(r["edge"][2])) > 0.01:
			continue  # a room above or below with the same outline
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
		"light", "sound", "ramp", "effect", "zone", "checkpoint":
			return int(_grouped()[r["t"]][r["i"]].get("g", 0))
	return 0


# Everything that can be in a group: Select type -> its things. The second row only is when it
# came with an added scene (scene_join.gd).
func _grouped() -> Dictionary:
	return {"room": view.rooms, "line": view.lines, "prop": view.props, "sticker": view.stickers,
			"light": view.lights, "sound": view.sounds, "ramp": view.ramps, "effect": view.effects, "zone": dm.triggers, "checkpoint": dm.checkpoints}


# The added scene that group g belongs to, or {}: all of it is picked together.
func _join_of(g: int) -> Dictionary:
	for j in dm.joins:
		for x in j["g"]:
			if int(x) == g:
				return j
	return {}


# Adds an item, and everything locked to it.
func _add_sel(r: Dictionary) -> void:
	var g := _group_of(r)
	if g <= 0:
		if not _has(r):
			sel.append(r)
		return
	add_groups(_join_of(g).get("g", [g]))


func add_groups(groups: Array) -> void:
	var want := {}
	for g in groups:
		want[int(g)] = true
	var have := {}
	for x in sel:
		have[_key_of(x)] = true
	var all := _grouped()
	for t in all:
		for i in (all[t].keys() if all[t] is Dictionary else range(all[t].size())):
			var r := {"t": t, "i": i}
			if want.has(int(all[t][i].get("g", 0))) and not have.has(_key_of(r)):
				sel.append(r)


# The added scenes that are picked as a whole.
func _picked_joins() -> Array:
	if dm.joins.is_empty():
		return []
	var groups := {}
	for r in sel:
		if not r["t"] in ["edge", "end"]:
			groups[_group_of(r)] = true
	return dm.joins.filter(func(j): return j["g"].any(func(g): return groups.has(int(g))))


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


func _select_press(p: Vector3, right: bool, at = null) -> void:  # at: the mouse, if it isn't where the window has it
	if right:
		clear_selection()
		return
	var found: Dictionary = dm.picker.pressed
	var shift := Input.is_action_pressed("select_add")
	if found.is_empty() or found["t"] in ["ground"]:  # a drag from here draws a selection box
		if not shift:
			clear_selection()
		box_from = dm.get_viewport().get_mouse_position()
		return
	var hit := found
	picked_last = hit
	if shift and _has(hit):
		var whole: Array = _join_of(_group_of(hit)).get("g", [])  # an added scene is let go of as it is picked: all of it
		sel = sel.filter(func(x): return _key_of(x) != _key_of(hit) and (whole.is_empty() or not whole.any(func(g): return int(g) == _group_of(x))))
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
	cave_from = null
	cave_up = 0.0
	if sel.all(func(x): return x["t"] in ON_FLOORS):  # what stands about in a cave goes along its floor, as one sees it
		cave_from = _cave_foot(hit)
		if cave_from != null:
			move_from = Vector2(cave_from.x, cave_from.z)
			cave_grab = (dm.get_viewport().get_mouse_position() if at == null else at) - dm.camera.unproject_position(cave_from)
	_take_snapshot()
	if only_stickers():
		press_at = dm.get_viewport().get_mouse_position()
		dm.stickers_ui.drag_begin(sel.map(func(r): return view.stickers[r["i"]]))
	_show_marks()
	_sync_controls()
	_sync_piece()


# A wall of a room (or end of a line) that is already selected as a whole.
func _covered(r: Dictionary) -> bool:
	return _has({"t": "room" if r["t"] == "edge" else "line", "i": r["i"]})


func _select_motion(p: Vector3, at = null) -> void:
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
	if cave_from != null:
		var on = dm._cave_point((dm.get_viewport().get_mouse_position() if at == null else at) - cave_grab)
		if on == null:
			return  # nothing to stand on there: it stays at the last place
		p = on
		cave_up = on.y - cave_from.y
	var only_props := sel.all(func(x): return x["t"] == "prop")
	var step := 0.25 if only_props else 0.5
	var d := Vector2(p.x, p.z) - move_from
	if not Input.is_action_pressed("no_snap"):
		d = Vector2(snappedf(d.x, step), snappedf(d.y, step))  # no_snap (Alt) held: exact
	_move_by(d, 0.0, Vector2.ZERO)


func _select_release(_p: Vector3) -> void:
	moving = false
	cave_from = null
	cave_up = 0.0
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


# Copies of everything that moves, so a drag always starts from the original.
# `only`: the entries that move (the gizmo moves objects, lights and sounds itself).
func _take_snapshot(only = null) -> void:
	_validate()
	var list: Array = sel if only == null else only
	last_move = []
	join_snap = snap_joins() if only == null else []
	move_snap = {"walls": {}, "props": {}, "fx": {}, "ramps": {}, "stickers": [], "movers": list.map(_mover),
			"segs": [], "doors": [], "windows": [], "effects": [], "grounds": [], "marks": []}
	# Stickers on them go along too; one on an object goes with that object.
	for r in move_snap["movers"]:
		if r.is_empty():
			continue
		var going: Array = [view.stickers[r["i"]]] if r["t"] == "sticker" else dm.stickers_ui.on_built(r)
		for s in going:
			if not move_snap["stickers"].any(func(x): return is_same(x[0], s)):
				move_snap["stickers"].append([s, {"p": s["p"], "n": s["n"], "r": s["r"]}, r["t"] == "edge"])
	for r in move_snap["movers"]:  # (worked out once: a moved wall no longer matches its old edge)
		if r.is_empty():
			continue
		match r["t"]:
			"light", "sound":
				var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
				move_snap["fx"][r["t"] + str(r["i"])] = [Vector2(e["x"], e["z"]), float(e["y"])]
			"ramp":
				var m: Dictionary = view.ramps[r["i"]]
				move_snap["ramps"][r["i"]] = [m["a"], m["b"], float(m["y0"]), float(m["y1"])]
			"room", "edge", "line", "end":
				var w := _wall_snap(r)
				if r["t"] in ["room", "line"]:
					w["all"] = true
				else:  # the corners this wall or end moves
					w["corners"][int(r["e"])] = true
					if r["t"] == "edge":
						w["corners"][(int(r["e"]) + 1) % (w["pts"] as PackedVector2Array).size()] = true
			"prop":
				var o: Dictionary = view.props[r["i"]]
				move_snap["props"][r["i"]] = [Vector2(o["x"], o["z"]), float(o["rot"]), view.footing.rests(r["i"]), float(o["y"])]
	# What sits on those walls goes with them.
	var taken := {}  # doors and windows that go with a wall
	for w in move_snap["walls"].values():
		for i in view.doors.size():
			_hang(w, "door", i, [view.doors[i]], float(view.door_info[i]["y"]), 0.35, taken)
		for i in view.windows.size():
			_hang(w, "window", i, [view.windows[i]["p"]], float(view.windows[i]["y"]), 0.35, taken)
		for i in view.pieces.size():
			_hang(w, "piece", i, [view.pieces[i]["a"], view.pieces[i]["b"]], float(view.pieces[i]["y"]), 0.05, taken)
	for r in list:
		match r["t"]:
			"seg":  # a picked wall section stays picked where it goes
				for w in move_snap["walls"].values():
					var on := _spots(w, [r["edge"][0], r["edge"][1]], float(r["edge"][2]), 0.05)
					if not on.is_empty():
						move_snap["segs"].append([r, w, on])
						break
			"door", "window":
				if taken.has(r["t"] + str(r["i"])):
					continue
				var q: Vector2 = view.doors[r["i"]] if r["t"] == "door" else view.windows[r["i"]]["p"]
				var y := float(view.door_info[r["i"]]["y"] if r["t"] == "door" else view.windows[r["i"]]["y"])
				var wall := wall_under(q, y)
				if not wall.is_empty():
					move_snap[r["t"] + "s"].append([r["i"], q, y, wall])
			"effect":
				var e: Dictionary = view.effects[r["i"]]
				move_snap["effects"].append([r, str(r["i"]), Vector2(e["x"], e["z"]), float(e["rot"]), float(e["y"])])
			"ground":
				var g: Dictionary = view.grounds[r["i"]]
				move_snap["grounds"].append([g, r])
			"room":  # what is painted on its floor
				var it: Dictionary = view.rooms[r["i"]]
				for g in view.grounds:
					if not g["u"] and absf(float(g["y"]) - float(it["y"])) < 0.01 and Regions.less([g], Regions.grown([Regions.piece(it["pts"])], 0.05)).is_empty():
						move_snap["grounds"].append([g, {}])
			"checkpoint":
				var c: Dictionary = dm.checkpoints[r["i"]]
				move_snap["marks"].append(["checkpoint", c, Vector2(c["x"], c["z"]), float(c["y"])])
			"spawn":
				move_snap["marks"].append(["spawn", null, Vector2(view.spawn.x, view.spawn.z), view.spawn.y])
			"zone":
				move_snap["marks"].append(["zone", dm.triggers[r["i"]], (dm.triggers[r["i"]]["cells"] as Dictionary).duplicate(), float(dm.triggers[r["i"]].get("y", 0.0))])


# The snapshot of the room or line wall r is (a part of).
func _wall_snap(r: Dictionary) -> Dictionary:
	var room: bool = r["t"] in ["room", "edge"]
	var key := ("room" if room else "line") + str(r["i"])
	if not move_snap["walls"].has(key):
		var it: Dictionary = (view.rooms if room else view.lines)[r["i"]]
		move_snap["walls"][key] = {"it": it, "room": room, "y": float(it["y"]), "all": false, "corners": {}, "on": [],
				"pts": PackedVector2Array(it["pts"]) if room else PackedVector2Array([it["a"], it["b"]])}
	return move_snap["walls"][key]


# Where points on a snapshot's wall are: [side, part of the way along it, how far off it] each, all
# on one side; [] = they aren't on it.
func _spots(w: Dictionary, points: Array, y: float, reach: float) -> Array:
	if absf(y - float(w["y"])) > 0.01:
		return []
	var pts: PackedVector2Array = w["pts"]
	for e in (pts.size() if w["room"] else 1):
		var a := pts[e]
		var b := pts[(e + 1) % pts.size()]
		if a.distance_to(b) < 0.001 or not points.all(func(q): return Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < reach):
			continue
		return points.map(func(q):
			var at := Geometry2D.get_closest_point_to_segment(q, a, b)
			return [e, a.distance_to(at) / a.distance_to(b), q - at])
	return []


func _hang(w: Dictionary, what: String, i: int, points: Array, y: float, reach: float, taken: Dictionary) -> void:
	var key := what + str(i)
	if taken.has(key):
		return  # on a wall two moving rooms share
	var on := _spots(w, points, y, reach)
	if not on.is_empty():
		taken[key] = true
		w["on"].append([what, i, on])


# The merged wall (or line wall) nearest to q that stands at height y: [end, end], or [].
func wall_under(q: Vector2, y: float) -> Array:
	var edges: Array = []
	for sh in view.shapes_at(y):
		for ring in [sh["outer"]] + sh["holes"]:
			for i in ring.size():
				edges.append([ring[i], ring[(i + 1) % ring.size()]])
	for l in view.lines:
		if absf(float(l["y"]) - y) < 0.01:
			edges.append([l["a"], l["b"]])
	var out: Array = []
	var best := 0.4
	for e in edges:
		var d := Geometry2D.get_closest_point_to_segment(q, e[0], e[1]).distance_to(q)
		if d < best:
			best = d
			out = e
	return out


# The added scenes that are about to move with the selection: [entry, as it is now] each.
func snap_joins() -> Array:
	settle_joins()
	moved_joins = _picked_joins().map(func(j): return [j, j.duplicate()])
	return moved_joins.map(func(x): return [x[0], x[1]])


# The places in the scripts of added scenes that were moved come along (once they are let go: dm_mode.gd _snapshot).
func settle_joins() -> void:
	for x in moved_joins:
		var now: Dictionary = x[0]
		var was: Dictionary = x[1]
		if not dm.joins.any(func(j): return is_same(j, now)) or ["x", "z", "t", "y"].all(func(k): return float(now[k]) == float(was[k])):
			continue
		x[1] = now.duplicate()
		var spin := Transform2D(float(now["t"]) - float(was["t"]), Vector2(now["x"], now["z"])) * Transform2D(0.0, -Vector2(was["x"], was["z"]))
		for i in dm.triggers.size():
			var t: Dictionary = dm.triggers[i]
			if now["g"].any(func(g): return int(g) == int(t.get("g", 0)) and int(g) > 0):
				t["script"] = SceneJoin.rewritten(str(t["script"]), {"doors": {}, "stickers": {}, "checkpoints": {}, "beings": {}}, spin, float(now["y"]) - float(was["y"]))
				if i == dm.trig_index:
					dm.trig_script.text = t["script"]


var last_move: Array = []      # [d, turn, lift] of the last _move_by


# Moves the selection from the snapshot: by d, turned by `turn` around `pivot`, raised by `lift`.
func _move_by(d: Vector2, turn: float, pivot: Vector2, lift := 0.0) -> void:
	if last_move == [d, turn, lift]:
		return  # same snapped spot as the last mouse move
	last_move = [d, turn, lift]
	var began := Time.get_ticks_usec()
	var tf := func(q: Vector2) -> Vector2:
		return Rooms.snap((q - pivot).rotated(turn) + pivot + d if turn != 0.0 else q + d)
	# Nothing goes below 0; what is lowest decides for all, so they keep their distances.
	for w in move_snap.get("walls", {}).values():
		if w["all"]:
			lift = maxf(lift, -float(w["y"]))
	for m in move_snap.get("ramps", {}).values():
		lift = maxf(lift, -minf(m[2], m[3]))
	for g in move_snap.get("grounds", []):
		lift = maxf(lift, -float(g[0]["y"]))
	for m in move_snap.get("marks", []):
		if m[0] != "zone":
			lift = maxf(lift, -float(m[3]))
	var up := func(y: float) -> float: return maxf(0.0, snappedf(y + lift, 0.01)) if lift != 0.0 else y
	for x in join_snap:  # its creatures and laid items follow (rules-bot/joins.js)
		var to: Vector2 = tf.call(Vector2(x[1]["x"], x[1]["z"]))
		x[0]["x"] = snappedf(to.x, 0.01)
		x[0]["z"] = snappedf(to.y, 0.01)
		x[0]["t"] = snappedf(wrapf(float(x[1]["t"]) + turn, -PI, PI), 0.00001)
		x[0]["y"] = snappedf(float(x[1]["y"]) + lift, 0.01)
	var changed := false
	var loose: bool = not view.hollow.is_empty() and move_snap["walls"].is_empty() and lift == 0.0
	if not move_snap.has("soft"):  # (only when something really moves)
		move_snap["soft"] = SoftMoves.new(view, move_snap.get("walls", {}).values())
	for w in move_snap.get("walls", {}).values():
		_move_wall(w, tf, d if turn == 0.0 else Vector2.ZERO, up)
		changed = true
	for x in move_snap.get("segs", []):
		var q := _spots_now(x[1], x[2])
		x[0]["edge"] = [q[0], q[1], float(x[1]["it"]["y"])]
		x[0]["i"] = _seg_id(x[0]["edge"])
	for r in move_snap.get("movers", []):
		if r.is_empty():
			continue
		match r["t"]:
			"light", "sound":
				var src: Array = move_snap["fx"].get(r["t"] + str(r["i"]), [Vector2.ZERO, 0.0])
				var to: Vector2 = tf.call(src[0])
				var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
				e["x"] = snappedf(to.x, 0.01)
				e["z"] = snappedf(to.y, 0.01)
				if loose:
					e["y"] = snappedf(src[1] + _cave_rise(src[0], src[1], to), 0.01)
				if view.fx != null:
					view.fx.moved = true
			"ramp":
				var src: Array = move_snap["ramps"][r["i"]]
				var m: Dictionary = view.ramps[r["i"]]
				m["a"] = tf.call(src[0])
				m["b"] = tf.call(src[1])
				m["y0"] = up.call(src[2])
				m["y1"] = up.call(src[3])
				changed = true
			"prop":
				var src: Array = move_snap["props"][r["i"]]
				var to: Vector2 = tf.call(src[0])
				var rise := _cave_rise(src[0], src[3], to) if loose else 0.0
				if absf(rise) > 0.01 or absf(float(view.props[r["i"]]["y"]) - src[3]) > 0.01:
					if absf(view.terrain_y(to) - src[3] - rise) > 0.3 or not view.props[r["i"]].get("t", false):
						view.footing.relevel(r["i"], src[3] + rise)
				view.move_prop(r["i"], to.x, to.y)
				if turn != 0.0:
					view.turn_prop(r["i"], float(src[1]) - turn)
				if src[2] and move_snap["walls"].is_empty():  # (with its room it stays as it is on that floor)
					view.footing.put_in_time(r["i"], began)
	if turn == 0.0 and _slide_openings(d):
		changed = true
	_move_grounds(tf, up)
	move_snap["soft"].move(tf, up, d == Vector2.ZERO and turn == 0.0 and lift == 0.0)
	_move_squares(tf, turn)
	_move_marks(tf, turn, pivot, d, up)
	var on_own := only_stickers()
	for x in move_snap.get("stickers", []):
		if on_own:
			x[0]["r"] = wrapf(float(x[1]["r"]) - turn, -PI, PI)  # on its surface, clockwise as objects
			view.sticker_fx.redo(x[0])
		elif int(x[0]["u"]) == 0 and not (x[2] and turn != 0.0):  # (one side of a room doesn't turn or rise)
			var spin := Basis(Vector3.UP, -turn)
			var mid := Vector3(pivot.x, 0, pivot.y)
			view.sticker_fx.carry(x[0], x[1], Transform3D(spin, mid + Vector3(d.x, 0.0 if x[2] else lift, d.y) - spin * mid))
	if changed:
		view.moving_rooms = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		view.request_rebuild()
	_show_marks()


# Where on a carved cave's floor the picked thing r stands, or null.
func _cave_foot(r: Dictionary):
	var p: Vector3
	match r["t"]:
		"prop":
			var o: Dictionary = view.props[r["i"]]
			p = Vector3(o["x"], o["y"], o["z"])
		"light", "sound":
			var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
			p = Vector3(e["x"], e["y"], e["z"])
		"effect":
			var e: Dictionary = view.effects[r["i"]]
			p = Vector3(e["x"], e["y"], e["z"])
		"checkpoint":
			var c: Dictionary = dm.checkpoints[r["i"]]
			p = Vector3(c["x"], dm.checkpoint_height(c), c["z"])
		"spawn":
			p = view.spawn
		_:
			return null
	p.y = view.hollow.near(Vector2(p.x, p.z), p.y, 1.6)
	return p if p.y > -INF else null


# How much higher the cave's floor is at `to` than at `from`, for what is there on level y (0: not in a cave).
func _cave_rise(from: Vector2, y: float, to: Vector2) -> float:
	var was: float = view.hollow.near(from, y, 1.6)
	return _on_cave(to, was) - was if was > -INF else 0.0


# Ground areas are laid anew where they are now, over what lies there. An entry is
# [the ground as it was, the Select entry, the ground as it is now].
func _move_grounds(tf: Callable, up: Callable) -> void:
	var list: Array = move_snap.get("grounds", [])
	if list.is_empty():
		return
	var box := Rect2()
	for x in list:
		var was: Dictionary = x[2] if x.size() > 2 else x[0]
		var g := {"outer": PackedVector2Array(Array(x[0]["outer"]).map(tf)), "holes": (x[0]["holes"] as Array).map(func(h): return PackedVector2Array(Array(h).map(tf))),
				"f": x[0]["f"], "y": up.call(float(x[0]["y"])), "u": x[0]["u"]}
		for i in view.grounds.size():
			if is_same(view.grounds[i], was):
				view.grounds.remove_at(i)
				break
		view.grounds.append(g)
		if x.size() > 2:
			x[2] = g
		else:
			x.append(g)
		var both: Rect2 = view.ground.box_of(was).merge(view.ground.box_of(g))
		box = both if not box.has_area() else box.merge(both)
	for x in list:
		if not x[1].is_empty():
			x[1]["i"] = range(view.grounds.size()).filter(func(i): return is_same(view.grounds[i], x[2]))[0]
	view.ground_changed(box)


# A room or line wall: all of it, or only some corners (by d); then what sits on it.
func _move_wall(w: Dictionary, tf: Callable, d: Vector2, up: Callable) -> void:
	var it: Dictionary = w["it"]
	var to: PackedVector2Array = (w["pts"] as PackedVector2Array).duplicate()
	for k in to.size():
		if w["all"]:
			to[k] = tf.call(to[k])
		elif w["corners"].has(k):
			to[k] = Rooms.snap(to[k] + d)
	if w["all"]:
		it["y"] = up.call(w["y"])
	if w["room"]:
		view.keep_bumps(it)
		if w["all"] or (Rooms.area(to) >= 0.05 and not Geometry2D.triangulate_polygon(to).is_empty()):
			it["pts"] = to
	elif w["all"] or to[0].distance_to(to[1]) >= 0.25:
		it["a"] = to[0]
		it["b"] = to[1]
	for x in w["on"]:
		var q := _spots_now(w, x[2])
		var i: int = x[1]
		match x[0]:
			"door":
				if i < view.doors.size():
					view.doors[i] = q[0]
					view.door_info[i]["y"] = it["y"]
			"window":
				if i < view.windows.size():
					view.windows[i]["p"] = q[0]
					view.windows[i]["y"] = it["y"]
			"piece":
				if i < view.pieces.size():
					view.pieces[i]["a"] = q[0]
					view.pieces[i]["b"] = q[1]
					view.pieces[i]["y"] = it["y"]


# Where _spots' points are now that the wall has moved.
func _spots_now(w: Dictionary, on: Array) -> Array:
	var now: PackedVector2Array = w["it"]["pts"] if w["room"] else PackedVector2Array([w["it"]["a"], w["it"]["b"]])
	var was: PackedVector2Array = w["pts"]
	return on.map(func(s):
		var e: int = s[0]
		var n := (e + 1) % now.size()
		var turned := (was[n] - was[e]).angle_to(now[n] - now[e])
		return Rooms.snap(now[e].lerp(now[n], s[1]) + (s[2] as Vector2).rotated(turned)))


# Doors and windows picked by themselves slide along their wall. True if one did.
func _slide_openings(d: Vector2) -> bool:
	var any := false
	for x in move_snap.get("doors", []):
		if x[0] >= view.doors.size():
			continue
		var y: float = x[2]
		var q = Rooms.snap(Geometry2D.get_closest_point_to_segment(x[1] + d, x[3][0], x[3][1])) if d != Vector2.ZERO else x[1]
		if str(view.door_info[x[0]]["k"]) != "gap":
			q = view._door_spot(q, y)  # clear of the corners
		if q == null or range(view.doors.size()).any(func(i): return i != x[0] and absf(float(view.door_info[i]["y"]) - y) < 0.01 and view.doors[i].distance_to(q) < 0.5):
			continue  # another door is there: it stays at the last free place
		view.doors[x[0]] = q
		any = true
	for x in move_snap.get("windows", []):
		if x[0] >= view.windows.size():
			continue
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(x[1] + d, x[3][0], x[3][1])
		q = view._kit_section_mid(x[3][0], x[3][1], q, x[2]) if d != Vector2.ZERO else x[1]
		if range(view.windows.size()).any(func(i): return i != x[0] and absf(float(view.windows[i]["y"]) - float(x[2])) < 0.01 \
				and view.windows[i]["p"].distance_to(q) < Models.KIT_W_M * 0.45):
			continue  # one window per section
		view.windows[x[0]]["p"] = q
		any = true
	return any


# The square at q (the same way round for halves on both sides of 0).
static func _square(q: Vector2) -> Vector2i:
	return Vector2i(floori(q.x + 0.501), floori(q.y + 0.501))


# Effects sit on whole squares. A place that is taken by one that doesn't move is
# skipped: they stay at the last free one, so nothing is lost on the way.
func _move_squares(tf: Callable, turn: float) -> void:
	var list: Array = move_snap.get("effects", [])
	if list.is_empty():
		return
	var all: Dictionary = view.effects
	var to := {}    # key now -> [square, key then, the snapshot entry]
	var goes := {}  # the keys then
	for x in list:
		var c := _square(tf.call(x[2]))
		var y := _on_cave(Vector2(c), x[4]) if x[4] > 0.0 else 0.0
		var key := SceneView.effect_key(c.x, c.y, all[x[1]]["kind"], y)
		to[x[1]] = [c, key, x, y]
		goes[key] = true
	if goes.size() < to.size() or goes.keys().any(func(k): return all.has(k) and not to.has(k)):
		return
	var was: Dictionary = all.duplicate()
	all.clear()
	for k in was:  # the order stays
		var e: Dictionary = was[k]
		if to.has(k):
			var c: Vector2i = to[k][0]
			e["x"] = c.x
			e["z"] = c.y
			e["rot"] = wrapf(float(to[k][2][3]) - turn, -PI, PI)
			e["y"] = to[k][3]
			(e["node"] as Node3D).position.x = c.x
			(e["node"] as Node3D).position.z = c.y
			if e["y"] > 0.0:
				(e["node"] as Node3D).position.y = view._effect_y(e)
				if cave_from == null:
					to[k][2][4] = e["y"]
			(e["node"] as Node3D).rotation.y = e["rot"]
		all[to[k][1] if to.has(k) else k] = e
	for k in to:
		var x: Array = to[k][2]
		x[1] = to[k][1]
		x[0]["i"] = x[1]


const ON_FLOORS := ["prop", "light", "sound", "effect", "checkpoint", "spawn"]
var cave_from = null           # dragging on a carved cave's floor: where on it the thing at the mouse stood (Vector3)
var cave_grab := Vector2.ZERO  # and how far beside that the mouse took hold, on the screen
var cave_up := 0.0             # and how much higher the floor under the mouse is now


# The height of the carved cave's floor at p for what stood on one at y and is moved along it; else y.
func _on_cave(p: Vector2, y: float) -> float:
	var on: float = view.hollow.near(p, y + cave_up, 1.5)
	if on == -INF and cave_up != 0.0:
		on = view.hollow.near(p, y, 1.5)
	return snappedf(on, 0.01) if on > -INF else y


# Checkpoints, the spawn point and trigger zones (whole squares; zones turn by 90° only).
func _move_marks(tf: Callable, turn: float, pivot: Vector2, d: Vector2, up: Callable) -> void:
	var list: Array = move_snap.get("marks", [])
	if list.is_empty():
		return
	for m in list:
		match m[0]:
			"checkpoint":
				var c := _square(tf.call(m[2]))
				var y: float = up.call(m[3])
				if is_equal_approx(y, m[3]):
					y = _on_cave(Vector2(c), y)
					if cave_from == null:
						m[3] = y
				if not dm.checkpoints.any(func(o): return not is_same(o, m[1]) and int(o["x"]) == c.x and int(o["z"]) == c.y and absf(float(o["y"]) - y) < 0.01):
					m[1]["x"] = c.x
					m[1]["z"] = c.y
					m[1]["y"] = y
			"spawn":
				var q: Vector2 = tf.call(m[2])
				var y: float = up.call(m[3])
				if is_equal_approx(y, m[3]):
					y = _on_cave(q, y)
					if cave_from == null:
						m[3] = y
				view.spawn = Vector3(q.x, y, q.y)
			"zone":
				var quarter := roundf(turn / (PI / 2.0)) * PI / 2.0
				var cells := {}
				for key in m[2]:
					var c := _square((Vector2(int(str(key).get_slice(",", 0)), int(str(key).get_slice(",", 1))) - pivot).rotated(quarter) + pivot + d)
					if m[2][key] is float:
						m[2][key] = _on_cave(Vector2(c), m[2][key])
					cells["%d,%d" % [c.x, c.y]] = m[2][key]
				m[1]["cells"] = cells
				if m[1].has("f"):
					m[1]["y"] = up.call(m[3])
	dm._refresh_trigger_ui()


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
			"window", "checkpoint", "spawn", "zone", "ground":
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
	for j in _picked_joins():
		add_groups(j["g"])  # an added scene only ever as a whole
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
func paste_at(p: Vector3, screen = null) -> void:
	if clipboard.is_empty():
		dm._status("Nothing copied yet (%s copies the selection)." % _KeyText.key_text("copy"))
		return
	if dm.tool != "select":
		dm._set_tool("select")
	var c: Vector2 = clipboard["centre"]
	var d := _grid_step(Vector2(p.x, p.z) - c, clipboard)
	loose_at = dm.get_viewport().get_mouse_position()
	var to: float = view.edit_level
	if not view.hollow.is_empty():  # in a cave: on the floor that is seen there
		var on = dm._cave_point(loose_at if screen == null else screen)
		if on != null and clipboard["rooms"].is_empty() and clipboard["lines"].is_empty():
			d = _grid_step(Vector2(on.x, on.z) - c, clipboard)
			to = on.y
	var skipped := _paste_data(clipboard, d, to - float(clipboard["base"]))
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
				o["stood"] = view.footing.rests(r["i"])
				data["props"].append(o)
				pts.append(Vector2(o["x"], o["z"]))
				_note_cave(o, 0.0 if o.get("t", false) else float(o["y"]), levels)
			"light":
				var lt: Dictionary = view.lights[r["i"]]
				data["lights"].append(lt.duplicate(true))
				pts.append(Vector2(lt["x"], lt["z"]))
				_note_cave(data["lights"][-1], float(lt["y"]), levels)
			"sound":
				var sd: Dictionary = view.sounds[r["i"]]
				data["sounds"].append(sd.duplicate(true))
				pts.append(Vector2(sd["x"], sd["z"]))
				_note_cave(data["sounds"][-1], float(sd["y"]), levels)
			"ramp":
				var rmp: Dictionary = view.ramps[r["i"]]
				data["ramps"].append(rmp.duplicate(true))
				pts.append(rmp["a"])
				pts.append(rmp["b"])
				levels.append(float(rmp["y0"]))
			"effect":
				var fx: Dictionary = view.effects[r["i"]]
				data["effects"].append({"x": fx["x"], "z": fx["z"], "kind": fx["kind"], "rot": fx["rot"], "y": fx["y"]})
				pts.append(Vector2(fx["x"], fx["z"]))
				levels.append(fx["y"])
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


# A copied thing: on which height of a cave's floor it was ("cave"), if it was in one.
func _note_cave(o: Dictionary, y: float, levels: Array) -> void:
	var on: float = view.hollow.near(Vector2(o["x"], o["z"]), y + maxf(float(o.get("h", 0.0)), 0.0) if o.has("kind") else y, 1.6)
	if on > -INF:
		o["cave"] = on
	levels.append(on if on > -INF else y)


# The level of a copy at p whose level would be y: as far above or below the cave's floor there as the
# original was from its own.
func _paste_level(o: Dictionary, y: float, shift: float, p: Vector2) -> float:
	var was: float = o.get("cave", y - shift) + shift
	var on: float = view.hollow.near(p, was)
	return snappedf(maxf(0.0, y + on - was), 0.01) if on > -INF else y


# Adds a copy of `data` moved by d and raised by `shift`, with new group numbers
# and numbered names, and selects it. Returns how many things didn't fit.
func _paste_data(data: Dictionary, d: Vector2, shift: float) -> int:
	var gmap := {}
	var names := {}  # old object name (lower case) -> the copy's name
	var skipped := 0
	var loose: bool = not view.hollow.is_empty() and data["rooms"].is_empty() and data["lines"].is_empty()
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
		nr.erase("sd")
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
		if not view.add_ramp(move.call(v["a"]), move.call(v["b"]), float(v["w"]), lv.call(v["y0"]), lv.call(v["y1"]), str(v["k"]), spec, false, v["fill"]):
			skipped += 1
			continue
		if v.get("h", false):
			view.ramps[-1]["h"] = true
		if v.has("se"):
			view.ramps[-1]["se"] = v["se"]
		new_sel.append({"t": "ramp", "i": view.ramps.size() - 1})
	var umap := {}  # copied object's persistent id -> its copy
	for o in data["props"]:
		var oy: float = (0.0 if o.get("t", false) else float(o["y"])) + shift
		var at: Vector2 = move.call(Vector2(o["x"], o["z"]))
		var in_cave := false
		if loose:
			var top: Dictionary = o  # what hangs on another goes as high as that one
			for n in data["props"].size():
				var up: Array = data["props"].filter(func(q): return int(q.get("u", 0)) == int(top.get("p", 0)) and int(q.get("u", 0)) != 0)
				if up.is_empty():
					break
				top = up[0]
			var was: float = (0.0 if top.get("t", false) else float(top["y"])) + shift
			var on: Vector2 = move.call(Vector2(top["x"], top["z"]))
			in_cave = view.hollow.near(on, float(top.get("cave", was - shift)) + shift) > -INF
			oy += _paste_level(top, was, shift, on) - was
		var pid := view.add_prop(str(o["kind"]), at.x, at.y, float(o["rot"]), float(o["size"]), (o["spec"] as Dictionary).duplicate(true),
				_new_group(int(o["g"]), gmap), int(o["seed"]), clampf(oy, 0.0, SceneView.MAX_LEVEL), int(o.get("b", -1)))
		if pid < 0:
			skipped += 1
			continue
		if o.get("t", false) and oy < 0.01 and not in_cave:
			view.props[pid]["t"] = true  # sits on the ground, as the original does
			view.move_prop(pid, at.x, at.y)
		view.set_prop_h(pid, float(o.get("h", 0.0)))
		view.set_prop_tilt(pid, float(o.get("rx", 0.0)), float(o.get("rz", 0.0)))
		if o.has("v"):
			view.stretch_prop(pid, float(o["v"]))
		if Models.is_kind(str(o["kind"])) and not o["spec"].is_empty():
			view.paint_prop(pid, (o["spec"] as Dictionary).duplicate(true))  # add_prop() leaves models their own look
		if o.has("m"):
			view.props[pid]["m"] = o["m"]  # an overridden mount side goes with the copy
		if o.has("as"):
			view.props[pid]["as"] = o["as"]
		view.set_prop_far(pid, o.get("far", false), o.get("fa", 0.0))
		view.set_prop_soft(pid, o.get("se", 0.0))
		view.set_prop_shadow(pid, not o.get("ns", false))
		if o.has("sit"):
			view.props[pid]["sit"] = o["sit"]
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
	for o in data["props"]:  # (only now: what hangs on them comes along)
		if o.get("stood", false) and umap.has(int(o.get("u", 0))) and data["rooms"].is_empty():  # with its room it stays as it is on that floor
			view.footing.put(umap[int(o["u"])])
	for l in data["lights"]:
		var on := str(l.get("on", ""))
		if names.has(on.to_lower()):
			on = names[on.to_lower()]  # a light that follows a copied object follows the copy
		var at: Vector2 = move.call(Vector2(l["x"], l["z"]))
		var li := view.add_light(Vector3(at.x, _paste_level(l, lv.call(l["y"]), shift, at) if loose else lv.call(l["y"]), at.y), float(l.get("b", 2.0)), float(l.get("d", 4.0)),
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
		var si := view.add_sound(Vector3(at.x, _paste_level(s, lv.call(s["y"]), shift, at) if loose else lv.call(s["y"]), at.y), str(s["s"]), float(s.get("r", 8.0)), float(s.get("v", 0.8)), on)
		if si < 0:
			skipped += 1
			continue
		if s.has("h"):
			view.sounds[si]["h"] = s["h"]
		new_sel.append({"t": "sound", "i": si})
	for fx in data["effects"]:
		var ey := float(fx.get("y", 0.0))
		var ex := roundi(float(fx["x"]) + d.x)
		var ez := roundi(float(fx["z"]) + d.y)
		var cave: float = view.hollow.near(Vector2(ex, ez), ey + shift)
		if absf(shift) > 0.01 and ey <= 0.0 and cave == -INF:
			skipped += 1  # effects live on level 0 only, except in carved caves
			continue
		ey = snappedf(cave, 0.01) if cave > -INF and (ey > 0.0 or absf(shift) > 0.01) else maxf(0.01, ey + shift) if ey > 0.0 else 0.0
		view.add_effect(ex, ez, str(fx["kind"]), float(fx["rot"]), 0, ey)
		new_sel.append({"t": "effect", "i": SceneView.effect_key(ex, ez, str(fx["kind"]), ey)})
	if view.fx != null:
		view.fx.moved = true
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
		dm._status("This puts windows in Village kit walls. For another wall: pick it with Select, then set Section type to Window in Selection.")


# ---------------- Wall pieces ----------------

static func _same_edge(x: Array, y: Array) -> bool:
	return ((x[0] as Vector2).distance_to(y[0]) < 0.03 and (x[1] as Vector2).distance_to(y[1]) < 0.03) \
			or ((x[0] as Vector2).distance_to(y[1]) < 0.03 and (x[1] as Vector2).distance_to(y[0]) < 0.03)


func _paint_piece(face: int) -> void:
	if _style_edges().is_empty():
		dm._status("Pick a wall with Select first.")
		return
	dm.undo_mark("Paint a wall side")
	view.set_piece_face(_style_edges(-1), face, dm.paint_look.spec())
	dm.undo_commit()


# One part (SceneView.KIT_PARTS) of the picked village walls gets the Surfaces texture.
func _paint_kit(part: int) -> void:
	dm.undo_mark("Paint a wall side")
	view.paint_kit_edges(_style_edges(part), [part], dm._kit_spec())
	dm.undo_commit()


# The wall segments the Section type and wall face controls change: those picked with
# Select. part: only those with that kit part, -1 = only those that are no kit walls.
func _style_edges(part = null) -> Array:
	var out: Array = []
	for r in sel:
		if r["t"] == "seg":
			var kit := Models.kit_values(str(_wall_item(r).get("st", "plain")))
			if part == null or (kit.is_empty() if part == -1 else not kit.is_empty() and (part != 2 or kit["face"] == "plaster")):
				out.append(r["edge"])
	return out


# Shows the picked edges and their type in the controls.
func _sync_piece() -> void:
	var edges := _style_edges()
	if edges.is_empty():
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


func clear_selection() -> void:
	sel.clear()
	dm.play_pick = {}
	moving = false
	_show_marks()
	if piece_type != null:
		_sync_piece()


func delete_selection() -> void:
	_validate()
	if sel.is_empty():
		dm._status("Pick something first, then delete it.")
		return
	for j in _picked_joins():
		dm.joins.erase(j)  # the rules bot takes its creatures away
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
			"spawn":
				view.spawn = null
			"effect":
				var fx: Dictionary = view.effects[r["i"]]
				view.remove_effect(int(fx["x"]), int(fx["z"]), str(fx["kind"]), float(fx["y"]))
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
		view.fx.moved = true
	if not segs.is_empty():
		view.set_piece_type(segs, "none")
	view.rebuild_rooms()
	view.prune_doors()
	dm._status("Deleted %d." % sel.size())
	clear_selection()


func _next_group() -> int:
	var g := 0
	for list in _grouped().values():
		for o in (list.values() if list is Dictionary else list):
			g = maxi(g, int(o.get("g", 0)))
	for j in dm.joins:
		for x in j["g"]:
			g = maxi(g, int(x))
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
	_validate()
	if sel.is_empty():
		dm._status("Pick a locked group first, then unlock it.")
		return
	var whole := _picked_joins()
	if whole.is_empty():
		_set_group(0)
		dm._status("Unlocked.")
		return
	# An added scene comes apart into what it was made of; its own groups stay.
	for j in whole:
		for list in _grouped().values():
			for o in (list.values() if list is Dictionary else list):
				if int(o.get("g", 0)) == int(j["l"]):
					o["g"] = 0
		j["g"] = []
	dm._status("Unlocked: its parts can be picked one by one now.")


func _set_group(g: int) -> void:
	_validate()
	for j in _picked_joins():  # (its creatures and laid items stay with the new group)
		j["g"] = [g]
		j["l"] = g
	for r in sel:
		var t: String = {"edge": "room", "end": "line"}.get(r["t"], r["t"])
		if t in ["room", "line", "prop", "sticker"] or (t in ["light", "sound", "ramp", "effect", "zone", "checkpoint"] and _group_of(r) > 0):
			_grouped()[t][r["i"]]["g"] = g


# Several walls picked: Selection's shared settings show the first one's values.
func _sync_controls() -> void:
	var item := _picked_wall()
	if item.is_empty():
		return
	var b: Array = item["b"] if item.has("pts") else item["b2"]
	var kv := Models.kit_values(str(item.get("st", "plain")))
	var look := {"type": WallControls.KIT if not kv.is_empty() else (WallControls.ROUGH if float(b[0]) > 0.0 else WallControls.PLAIN), "h": item["h"], "lump": b[1], "kit": kv,
			"kf": item.get("kf", {}), "kb": item.get("kb", {})}
	look["floor" if not kv.is_empty() else "rough"] = b[0]
	picked_walls.room = item.has("pts")
	picked_walls.use(look)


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
				it["h"] = picked_walls.height_spin.value
			"bump":
				if Models.is_kit(st) == (picked_walls.wall_type == WallControls.KIT):
					it[bk] = picked_walls.bump()
			"type":
				it["st"] = picked_walls.style(st)
				it[bk] = picked_walls.bump()
			"kf", "kb":
				if Models.is_kit(st):
					it[what] = picked_walls.kit_texture(what)
			_:
				var kit := Models.kit_values(st)
				if not kit.is_empty():
					kit[what] = picked_walls.option(what)
					it["st"] = Models.kit_code(kit)
	view.request_rebuild()


# Orange outlines around everything selected.
static func _cube_lines() -> ArrayMesh:
	var pts := PackedVector3Array()
	var cube := AABB(Vector3.ZERO, Vector3.ONE)
	for k in 8:
		for bit in [1, 2, 4]:
			if k & bit == 0:
				pts.append(cube.get_endpoint(k))
				pts.append(cube.get_endpoint(k | bit))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return out


func _show_marks() -> void:
	_validate()
	var lines := PackedVector3Array()
	var boxes: Array[Transform3D] = []  # objects: their box, as far as it is from a cube of 1
	for r in sel:
		if r["t"] == "prop":
			var n: Node3D = view.props[r["i"]]["node"]
			if n != null:
				var b: AABB = dm.picker._bounds(n)
				boxes.append(n.global_transform * Transform3D(Basis.from_scale(b.size), b.position))
		else:
			lines.append_array(dm.picker.outline(r))
	var mm := box_marks.multimesh
	if mm.instance_count < boxes.size():
		mm.instance_count = maxi(boxes.size(), mm.instance_count * 2)
	mm.visible_instance_count = boxes.size()
	for i in boxes.size():
		mm.set_instance_transform(i, boxes[i])
	box_marks.visible = not boxes.is_empty()
	marks.visible = not lines.is_empty()
	if marks.visible:
		marks.mesh = dm.picker._line_mesh(lines)
