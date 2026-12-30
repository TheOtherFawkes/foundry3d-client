extends RefCounted
# The DM's "Generator" window (Scene mode): sliders and choices for dungeon_gen.gd, built-in presets, the
# DM's own presets (saved in user://generator_presets.json) and Generate. Only the
# settings that the picked kind of map uses show.

const Gen := preload("res://dungeon_gen.gd")
const Houses := preload("res://house_gen.gd")
const LandGen := preload("res://land_gen.gd")
const SceneWarm := preload("res://scene_warm.gd")
const SceneSky := preload("res://scene_sky.gd")
const AR := preload("res://asset_roles.gd")
const ClutterEditor := preload("res://clutter_editor.gd")
const GroupList := preload("res://group_list.gd")
const OWN_LOOK := "Own look"
const STYLE_NAMES := {"theme": "By clutter style", "plain": "Plain", "kit_plaster": "Plaster", "kit_plaster_arch": "Plaster, round doors",
		"kit_brick": "Brick", "kit_brick_arch": "Brick, round doors"}
const Models := preload("res://models.gd")
const Textures := preload("res://textures.gd")
const PRESET_FILE := "user://generator_presets.json"
const KIT_PARTS := ["Roof_", "Prop_", "Floor_", "Balcony_", "Window_Roof", "Stairs_"]  # what house_gen.gd and dungeon_gen.gd put on houses

# key: [label, tooltip, shows as]
const ROWS := [
	["rooms", "Rooms", "How many rooms in all (spread over the levels). Hallways don't count.", ""],
	["size", "Room size (m)", "Average room width and depth, in metres.", ""],
	["vary", "Size variation", "0 = every room exactly the room size; high = some tiny, some huge.", "%"],
	["height", "Room height (m)", "Wall height, in metres. Levels stack this high (plus a floor).\nCarved cave: the average height of a chamber.", ""],
	["h_vary", "Height variation", "0 = every chamber exactly the chamber height; high = some low, some with a high vault. Tunnels too.\nNothing gets too low to walk through.", "%"],
	["hall_len", "Hallway length (m)", "Average hallway length in metres. 0 = no hallways: rooms join wall to wall in a sprawl.\nCave: 0 = chambers melt together.", ""],
	["hall_w", "Hallway width (m)", "Hallway width in metres (doors need 2.25 or more).\nCarved cave: the average width.", ""],
	["w_vary", "Tunnel width variation", "0 = every tunnel exactly the tunnel width; high = some narrow, some wide.\nNothing gets too narrow to walk through.", "%"],
	["levels", "Levels", "Floors stacked above each other, joined by stairs.", ""],
	["climb", "Climb (m)", "Metres from the lowest chamber to the highest. The tunnels between them slope, there are no stairs.\n0 = the whole cave lies at one height, tunnels only dip a little.", ""],
	["loops", "Loops", "How many extra tunnels join chambers a second way, over and under the others.\n0 = one way only to every chamber.", "%"],
	["doors", "Doors", "Chance that a room's entrance gets a door instead of an open doorway.", "%"],
	["clutter", "Clutter", "How much furniture and debris fills the rooms.", "%"],
	["round", "Round rooms", "Share of rooms that are round (100% with roughness makes caves).", "%"],
	["rough", "Roughness", "Bumpy, cave-like walls and floors.", "%"],
	["soft", "Soft paths (m)", "How many metres wide the paths fade into the ground beside them, with a ragged edge. 0 = sharp edges.\nThe Smooth edges tool changes them later.", ""],
]
# Village houses (house_gen.gd): the settings in view, then those behind "More about the houses".
const HOUSE_ROWS := [
	["floors_min", "Storeys, from", "Every house has at least this many storeys.", ""],
	["floors_max", "Storeys, to", "Every house has at most this many storeys.", ""],
]
const HOUSE_MORE := [
	["towers", "Towers", "How many of the houses are stone towers, a storey higher than the rest.", ""],
	["plaza", "Square, across (m)", "Metres across the town square.", ""],
	["yard", "Front yards (m)", "How many metres houses stand back from the street at most.", ""],
	["overhang", "Overhangs", "Share of the houses whose upper storeys stick out over the one below.", "%"],
	["wings", "Side wings", "Share of the larger houses with a lower part at the side.", "%"],
	["balconies", "Balconies", "Share of the houses of two storeys or more with a balcony one can walk on.", "%"],
	["chimneys", "Chimneys", "Share of the houses with a chimney.", "%"],
	["windows", "Windows", "Share of the wall sections with a window.", "%"],
	["stone", "Stone ground floors", "Share of the timbered houses that stand on a storey of stone.", "%"],
	["vines", "Greenery", "How much ivy grows on the walls.", "%"],
]
# Landscapes (land_gen.gd), the same way.
const LAND_ROWS := [
	["land", "Area, across (m)", "How many metres the landscape is wide and deep. Around it the ground runs down to the flat land outside.", ""],
	["forest", "Forest", "Share of the land under trees.", "%"],
	["rocks", "Rocks", "How many groups of rocks lie about, most of them on slopes.", "%"],
	["lakes", "Lakes", "How many lakes there are.", ""],
	["rivers", "Rivers", "How many rivers. They run into the lakes, or into a pool. Paths cross them in shallow fords.", ""],
	["trails", "Paths, how many", "The first path crosses the whole area through the clearings, more of them branch off. Players start on the first one.", ""],
	["clearings", "Clearings", "Level open places without trees or rocks: for a camp, a fight, a house of your own.", ""],
]
const LAND_MORE := [
	["valleys", "Valleys", "Share of the land that is low and flat, between the hills.", "%"],
	["lake_size", "Lake size (m)", "About how many metres a lake is across.", ""],
	["river_w", "River width (m)", "About how many metres a river is wide.", ""],
	["deep", "Water depth (m)", "How deep lakes and rivers are in the middle. Everybody can wade through them.", ""],
	["wood_size", "Wood size (m)", "About how many metres one wood is across. Small = many small woods.", ""],
	["trees", "Tree to tree (m)", "How far the trees of a wood stand apart. Small = thick forest; it also means many more trees to draw.", ""],
	["clear_size", "Clearing size (m)", "How many metres a clearing is across.", ""],
]
const HOUSE_NAMES := {"village": "Village (storeys, tiled roofs)", "simple": "Simple (one storey, flat roof)"}
# Clutter styles (themes) come from asset_roles.gd (shipped ones and the DM's own).
# The settings each kind of map uses, and what they are called there. Floor, walls and clutter style: all.
const USES := {
	"rooms": ["rooms", "size", "vary", "height", "hall_len", "hall_w", "levels", "doors", "clutter", "round", "rough", "roofs", "style", "face", "base"],
	"cave": ["rooms", "size", "vary", "height", "h_vary", "hall_len", "hall_w", "w_vary", "levels", "climb", "loops", "clutter", "rough", "roofs"],
	"town": ["rooms", "size", "vary", "height", "hall_len", "hall_w", "doors", "clutter", "roofs", "style", "face", "base", "ground", "path", "hills", "hill_size", "soft"],
	"building": ["rooms", "size", "vary", "height", "doors", "clutter", "roofs", "style", "face", "base"],
	"land": ["clutter", "hall_w", "ground", "path", "hills", "hill_size", "soft"],
}
const TOWN_ONLY := ["towers", "plaza", "yard"]
const CALLED := {
	"cave": {"rooms": "Chambers", "size": "Chamber size (m)", "height": "Chamber height (m)", "hall_len": "Tunnel length (m)", "hall_w": "Tunnel width (m)"},
	"town": {"rooms": "Houses", "size": "House size (m)", "height": "Storey height (m)", "hall_len": "House spacing (m)", "hall_w": "Path width (m)"},
	"building": {"size": "House size (m)", "height": "Storey height (m)"},
	"land": {"hall_w": "Path width (m)"},
}
const KIND_NAMES := {"rooms": "Dungeon (rooms and hallways)", "cave": "Cave (chambers and tunnels)", "town": "Town (houses, grass, paths)", "building": "One building (place it by hand)", "land": "Landscape (hills, water, forest)"}

var dm                          # dm_mode.gd
var panel: PanelContainer
var _sliders := {}              # key -> HSlider (shares) or SpinBox (numbers)
var _values := {}               # key -> Label showing the value
var _preset: OptionButton
var _gone := {}                 # shipped presets the DM deleted: name -> true
var _preset_name: LineEdit
var _groups := {}               # setting (Gen.GROUPS) -> what is picked: [[id, how often], ...]
var _group_rows := {}           # setting -> [its button, name, tooltip]; the first id is the button's meta "id"
var _group_list                 # group_list.gd, made when first opened
var _made: OptionButton         # modular (kit walls) or procedural (the plain styles)
var _other_styles: Array = []   # the styles picked for the other of the two
var _style_menu: PopupMenu
var _style_done: Callable       # gets the style picked there
var _theme: OptionButton
var _kind: OptionButton
var _mixes := {}                # setting (Gen.MIXES) -> [way, metres across a patch]
var _way: OptionButton          # in the group's window: the way its textures lie
var _patch: SpinBox
var _patch_row: Array = []      # what goes with _patch
var _hills: SpinBox
var _hill_size: SpinBox
var _houses: OptionButton       # Gen.HOUSES
var _caves: OptionButton        # Gen.CAVES
var _more: CheckBox             # shows HOUSE_MORE
var _more_land: CheckBox        # shows LAND_MORE
var _parts := {}                # setting -> its controls (shown when the kind uses it)
var _roofs: CheckBox
var _seed: SpinBox
var _status: Label
var _reading := false           # a map is being made (its objects read first)
var _asked := 0                 # how often Generate was pressed: the last one counts
var _clutter                    # clutter_editor.gd, made when first opened
var _own := {}                  # name -> settings, the DM's saved presets


func build(owner_dm, parent: Node) -> void:
	dm = owner_dm
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)

	var prow := HBoxContainer.new()
	box.add_child(prow)
	_label(prow, "Preset")
	_preset = OptionButton.new()
	_preset.focus_mode = Control.FOCUS_NONE
	_preset.allow_reselect = true
	_preset.fit_to_longest_item = false
	_preset.clip_text = true
	_preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset.tooltip_text = "Built-in starting points, then your own saved presets."
	_preset.item_selected.connect(func(i: int):
		if str(_preset.get_item_metadata(i)) == "restore:":
			_gone.clear()
			_store_presets()
			_fill_presets("")
		else:
			_apply(_preset_settings(i)))
	prow.add_child(_preset)
	var srow := HFlowContainer.new()
	box.add_child(srow)
	_preset_name = LineEdit.new()
	_preset_name.placeholder_text = "my preset name"
	_preset_name.tooltip_text = "The name Save preset saves the settings under."
	_preset_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_name.text_submitted.connect(func(_t):
		_save_preset()
		_preset_name.release_focus())
	srow.add_child(_preset_name)
	dm._button(srow, "Save preset", _save_preset).tooltip_text = "Save the settings below under this name (same name replaces it)."
	dm._button(srow, "Delete", _delete_preset).tooltip_text = "Delete the picked preset. The ones that came with the game can be restored from the list."
	box.add_child(HSeparator.new())
	var krow := HBoxContainer.new()
	box.add_child(krow)
	_label(krow, "Kind")
	_kind = _options(krow, "What to make: a dungeon of rooms and hallways, an organic cave, a town of houses on grass, one building, or open country.")
	for k in Gen.KINDS:
		_kind.add_item(KIND_NAMES[k])
		_kind.set_item_metadata(_kind.item_count - 1, k)
	_kind.item_selected.connect(func(_i): _show_kind())

	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for row in ROWS:
		_row(grid, row)
	var hrow := HBoxContainer.new()
	box.add_child(hrow)
	var hl := _label(hrow, "Houses")
	_houses = _options(hrow, "Village: houses of several storeys with tiled roofs, stairs and furnished rooms, along winding streets.\nSimple: one storey with a flat roof.")
	for k in ["village", "simple"]:
		_houses.add_item(HOUSE_NAMES[k])
		_houses.set_item_metadata(_houses.item_count - 1, k)
	_houses.item_selected.connect(func(_i): _show_kind())
	_parts["houses"] = [hl, _houses]
	var cl := _label(hrow, "Caves")
	_caves = _options(hrow, "Built: rooms with bumpy walls and level floors, which the Structure tools change.\nCarved: hollowed out of solid rock, with sloping floors, winding tunnels over and under each other and domed ceilings, which the Carve tool changes.")
	for k in Gen.CAVES:
		_caves.add_item({"built": "Built (level floors)", "carved": "Carved (sloping rock)"}[k])
		_caves.set_item_metadata(_caves.item_count - 1, k)
	_caves.item_selected.connect(func(_i): _show_kind())
	_parts["caves"] = [cl, _caves]
	var hgrid := GridContainer.new()
	hgrid.columns = 3
	box.add_child(hgrid)
	for row in HOUSE_ROWS:
		_row(hgrid, row)
	_more = CheckBox.new()
	_more.text = "More about the houses"
	_more.focus_mode = Control.FOCUS_NONE
	_more.tooltip_text = "Towers, the square, yards, overhangs, wings, balconies, chimneys, windows, stone and greenery."
	_more.toggled.connect(func(_on): _show_kind())
	box.add_child(_more)
	_parts["more"] = [_more]
	hgrid = GridContainer.new()
	hgrid.columns = 3
	box.add_child(hgrid)
	for row in HOUSE_MORE:
		_row(hgrid, row)
	hgrid = GridContainer.new()
	hgrid.columns = 3
	box.add_child(hgrid)
	for row in LAND_ROWS:
		_row(hgrid, row)
	_more_land = CheckBox.new()
	_more_land.text = "More about the land"
	_more_land.focus_mode = Control.FOCUS_NONE
	_more_land.tooltip_text = "Valleys, sizes of lakes, rivers, woods and clearings, and what slopes, shores and the forest floor are made of."
	_more_land.toggled.connect(func(_on): _show_kind())
	box.add_child(_more_land)
	_parts["more_land"] = [_more_land]
	hgrid = GridContainer.new()
	hgrid.columns = 3
	box.add_child(hgrid)
	for row in LAND_MORE:
		_row(hgrid, row)

	var trow := GridContainer.new()
	trow.columns = 2
	box.add_child(trow)
	_group(trow, "floor", "Floor", "Floor texture of the rooms and hallways.")
	var made_label := _label(trow, "Construction")
	_made = _options(trow, "Modular: put together from ready-made pieces, with timber, windows and corners.\nProcedural: shapes the game makes itself.")
	for k in [["modular", "Modular"], ["procedural", "Procedural"]]:
		_made.add_item(k[1])
		_made.set_item_metadata(_made.item_count - 1, k[0])
	_made.item_selected.connect(func(_i): _change_made())
	_group(trow, "style", "Wall style", "What the walls look like.")
	_parts["style"].append_array([made_label, _made])
	_group(trow, "face", "Walls", "Texture on both sides of the walls. The timber stays as it is.")
	_group(trow, "base", "Wall base", "Texture of the strip at the foot of the walls. Only the outside of plaster walls has one.")
	_group(trow, "wall", "Walls", "")
	_label(trow, "Clutter style")
	var crow := HBoxContainer.new()
	trow.add_child(crow)
	_theme = _options(crow, "What fills the rooms and the town around them. Picking one sets the textures to its own (change them after if you like).")
	_theme.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dm._button(crow, "Edit...", _edit_clutter).tooltip_text = "Choose what is in every clutter list, how often it comes up, and where each style puts it."
	_fill_themes()
	_theme.item_selected.connect(func(_i): _theme_textures())
	_group(trow, "ground", "Ground", "The ground between the houses.")
	_group(trow, "path", "Paths", "The paths and the village square.")
	_group(trow, "woods", "Forest floor", "The ground under the trees.")
	_group(trow, "steep", "Slopes", "The ground where the hills are steep.")
	_group(trow, "shore", "Shores", "The ground at the edge of lakes and rivers and under the water.")
	_hills = _metres(trow, "Hills (m)", "hills", "Height of the hills: metres from the lowest ground to the highest (0 = flat).")
	_hill_size = _metres(trow, "Hill size (m)", "hill_size", "About how wide one hill is, in metres.")
	_roofs = CheckBox.new()
	_roofs.text = "Roofs on rooms"
	_roofs.button_pressed = true
	_roofs.focus_mode = Control.FOCUS_NONE
	_roofs.tooltip_text = "Players see roofs; you see them with Roofs on (bottom of the screen)."
	box.add_child(_roofs)
	_parts["roofs"] = [_roofs]
	var seed_row := HFlowContainer.new()
	box.add_child(seed_row)
	_label(seed_row, "Layout number")
	_seed = SpinBox.new()
	_seed.min_value = 1
	_seed.max_value = 2147483647
	_seed.value = 1
	_seed.tooltip_text = "The same number and settings always make the same dungeon."
	_seed.get_line_edit().focus_mode = Control.FOCUS_CLICK
	seed_row.add_child(_seed)
	dm._button(seed_row, "New layout", func():
		_seed.value = randi_range(1, 999999)
		_generate()).tooltip_text = "Pick a random layout number and generate."
	box.add_child(HSeparator.new())
	var g := dm._button(box, "Generate", _generate) as Button
	preload("res://input_actions.gd").bind_text(g, "tooltip_text", "Makes the map with these settings. {undo} brings the old one back.")
	_status = _label(box, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	refresh_textures()
	_load_presets()
	_fill_presets(Gen.PRESETS.keys()[0])
	_apply(Gen.PRESETS[Gen.PRESETS.keys()[0]])


# A setting's name, control and value.
func _row(grid: Control, row: Array) -> void:
	var key: String = row[0]
	var p: Array = (Gen.PARAMS.get(key, Houses.PARAMS.get(key, LandGen.PARAMS.get(key))))
	var l := _label(grid, row[1])
	l.tooltip_text = row[2]
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	var pct: bool = row[3] == "%"
	# Shares (%) are sliders 0-100 %; every other number is typed, with no
	# upper limit (Gen.OPEN_MAX; p[2] only sets how far the arrows go).
	var s: Range
	if pct:
		s = HSlider.new()
		s.focus_mode = Control.FOCUS_NONE
	else:
		s = SpinBox.new()
		(s as SpinBox).get_line_edit().focus_mode = Control.FOCUS_CLICK
	var m := _unit(key)
	s.min_value = p[1] * m
	s.max_value = p[2] * m
	s.allow_greater = key in Gen.OPEN_MAX or not pct
	s.step = p[3]
	if key in Gen.IN_METRES:
		s.step = 0.01
		(s as SpinBox).custom_arrow_step = 0.05 if key == "height" else 0.5
	s.value = p[0] * m
	s.custom_minimum_size = Vector2(80, 0)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.tooltip_text = row[2]
	grid.add_child(s)
	var v := _label(grid, "")
	v.custom_minimum_size = Vector2(44, 0)
	_sliders[key] = s
	_values[key] = v
	_parts[key] = [l, s, v]
	s.value_changed.connect(func(val: float): v.text = ("%d%%" % roundi(val * 100.0)) if pct else "")
	s.value_changed.emit(s.value)


# What one of a setting's own units is on screen: lengths are kept in squares and shown in metres.
func _unit(key: String) -> float:
	return Models.SQUARE if key in Gen.IN_METRES else 1.0


func _label(parent: Node, t: String) -> Label:
	var l := Label.new()
	l.text = t
	parent.add_child(l)
	return l


# A typed number in metres for a town setting (Gen.PARAMS: default, min, max, step).
func _metres(parent: Node, text: String, key: String, tip: String) -> SpinBox:
	var l := _label(parent, text)
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	var p: Array = Gen.PARAMS[key]
	var s := SpinBox.new()
	s.min_value = p[1]
	s.max_value = p[2]
	s.allow_greater = key in Gen.OPEN_MAX
	s.step = p[3]
	s.value = p[0]
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	_parts[key] = [l, s]
	return s


func _options(parent: Node, tip: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.tooltip_text = tip
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size = Vector2(110, 0)
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(o)
	return o


# ---------------- Groups ----------------

# A setting that holds one thing or several: a button that shows it, and + for one more.
func _group(parent: Node, key: String, title: String, tip: String) -> void:
	var l := _label(parent, title)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	var b: Button = dm._button(row, "", func(): pass)
	b.pressed.connect(func():
		if _groups[key].size() > 1:
			_open_group(key)
		else:
			_choose(key, b, false))
	b.clip_text = true
	b.expand_icon = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(80, 28)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var more: Button = dm._button(row, "+", func(): pass)
	more.pressed.connect(func(): _choose(key, more, true))
	more.custom_minimum_size = Vector2(26, 28)
	more.set_meta("id", "")  # (several of these show at once: menu_check.gd goes by the tooltip)
	_group_rows[key] = [b, title, tip, l, more]
	_parts[key] = [l, row]
	_groups[key] = [[Gen.GROUPS[key], 1.0]]
	if Gen.MIXES.has(key):
		_mixes[key] = Gen.MIXES[key].duplicate()


# Opens the list to pick from under `from`. more: beside what there is, else in its place.
func _choose(key: String, from: Control, more: bool) -> void:
	var done := func(ids):
		if not more:
			_groups[key] = [[ids, 1.0]]
		for id in [ids] if ids is String else ids:
			if not _groups[key].any(func(e): return e[0] == id):
				_groups[key].append([id, 1.0])
		_show_group(key)
	if key == "style":
		_pick_style(from, done)
	else:
		dm.browse("texture", str(_group_rows[key][1]), str(_groups[key][0][0]) if not more else "", done, _none(key) if key in Gen.CAN_BE_NONE else "", more)


func _pick_style(from: Control, done: Callable) -> void:
	if _style_menu == null:
		_style_menu = PopupMenu.new()
		panel.add_child(_style_menu)
		_style_menu.index_pressed.connect(func(i: int): _style_done.call(str(_style_menu.get_item_metadata(i))))
	_style_done = done
	_style_menu.clear()
	var add := func(text: String, id: String):
		_style_menu.add_item(text)
		_style_menu.set_item_metadata(_style_menu.item_count - 1, id)
	if _modular(_groups["style"]):
		var walls: Array = _theme_kits()
		if not walls.is_empty():
			add.call(_group_name("style", "theme"), "theme")
		for k in Models.OLD_KITS:
			add.call(_group_name("style", k), k)
		var now: String = dm.builder._style()
		if Models.is_kit(now):
			_style_menu.add_separator("Set in the Room and Walls tools now")
			add.call(_group_name("style", now), now)
		if not walls.is_empty():
			_style_menu.add_separator("Of the clutter style, one by one")
			for id in walls:
				add.call(_group_name("style", id), id)
	else:
		for k in Gen.STYLES:
			add.call(_group_name("style", k), k)
	_style_menu.reset_size()
	_style_menu.popup(Rect2i(Vector2i(from.get_screen_position() + Vector2(0, from.size.y)), Vector2i.ZERO))


# The modular walls of the picked clutter style.
func _theme_kits() -> Array:
	return AR.theme(_pick(_theme))["walls"].map(func(e): return str(e[0])).filter(Models.is_kit)


# True when these styles are modular ones ("theme": when the clutter style has any).
func _modular(styles: Array) -> bool:
	return styles.any(func(e): return Models.is_kit(e[0]) or (e[0] == "theme" and not _theme_kits().is_empty()))


# Modular or procedural was picked: the styles of that one, as they were before.
func _change_made() -> void:
	var to := _pick(_made) == "modular"
	var was: Array = _groups["style"]
	if to == _modular(was):
		return
	if _other_styles.is_empty() or _modular(_other_styles) != to:
		_other_styles = [["plain" if not to else ("theme" if not _theme_kits().is_empty() else Models.OLD_KITS.keys()[0]), 1.0]]
	_groups["style"] = _other_styles
	_other_styles = was
	_show_group("style")


# Only the textures of what will stand there. "wall" is all of a procedural house; of a
# modular one it is the rest: roofs, stairs, foundations.
func _show_made() -> void:
	var on: bool = "style" in USES[_pick(_kind)] and _modular(_groups["style"])
	_select(_made, "modular" if on else "procedural")
	for key in ["face", "base"]:
		for c in _parts[key]:
			(c as Control).visible = on
	var row: Array = _group_rows["wall"]
	row[1] = "Roofs" if on else "Walls"
	row[2] = "Texture of the roofs, and of stairs and foundations." if on else "Texture of the walls, roofs and stairs."
	(row[3] as Label).text = row[1]
	_show_group("wall")


func _open_group(key: String) -> void:
	if _group_list == null:
		_group_list = GroupList.new()
		panel.add_child(_group_list)
		_group_list.setup(dm)
		_build_mix(_group_list.extra)
		_group_list.changed.connect(func():
			var k: String = _group_list.key
			if _groups[k].is_empty():
				_groups[k].append([Gen.GROUPS[k], 1.0])  # nothing left: as it starts out
			_show_group(k))
		_group_list.add.connect(func(from: Control): _choose(_group_list.key, from, true))
	_group_list.key = key
	_show_mix()
	_group_list.show_group("%s: which, and how often" % _group_rows[key][1], "Wall style" if key == "style" else "Texture")
	_show_group(key)


# How the textures of a group lie on the floor or ground, in the group's window.
func _build_mix(row: Control) -> void:
	_label(row, "Spread")
	_way = _options(row, "How these textures lie.\nOne per room: each room is all of one.\nEven: small patches, the same mix everywhere.\nClumped: large patches, each mostly by itself.\nSoft edges makes them fade into each other.")
	_way.custom_minimum_size.x = 130
	_way.size_flags_horizontal = Control.SIZE_FILL
	_way.item_selected.connect(func(_i):
		_mixes[_group_list.key] = Gen.mix_of(_group_list.key, [_pick(_way)])
		_show_mix())
	_patch_row = [_label(row, "Patches (m)")]
	_patch = SpinBox.new()
	_patch.min_value = Gen.PATCH_MIN
	_patch.max_value = 100.0
	_patch.allow_greater = true
	_patch.step = 0.5
	_patch.tooltip_text = "About how wide one patch is, in metres."
	_patch.get_line_edit().focus_mode = Control.FOCUS_CLICK
	_patch.value_changed.connect(func(v: float): _mixes[_group_list.key][1] = v)
	row.add_child(_patch)
	_patch_row.append(_patch)


func _show_mix() -> void:
	var key: String = _group_list.key
	_group_list.extra.visible = Gen.MIXES.has(key)
	if not Gen.MIXES.has(key):
		return
	_way.clear()
	for w in [["rooms", "One per room"], ["even", "Even"], ["clumped", "Clumped"]]:
		if w[0] != "rooms" or key == "floor":
			_way.add_item(w[1])
			_way.set_item_metadata(_way.item_count - 1, w[0])
	_select(_way, _mixes[key][0])
	_patch.set_value_no_signal(_mixes[key][1])
	for c in _patch_row:
		c.visible = _mixes[key][0] != "rooms"


# Sets a group from a setting: one id or [[id, how often], ...].
func _set_group(key: String, v) -> void:
	if v is String and key != "style" and not _known(v) and not (v == "" and key in Gen.CAN_BE_NONE):
		return  # a texture that isn't there: what is picked stays
	_groups[key] = v.duplicate(true) if v is Array else [[str(v), 1.0]]
	_show_group(key)


func _show_group(key: String) -> void:
	var g: Array = _groups[key]
	var b: Button = _group_rows[key][0]
	var id := str(g[0][0])
	b.set_meta("id", id)
	b.text = _group_name(key, id) if g.size() == 1 else "%d %s" % [g.size(), "styles" if key == "style" else "textures"]
	b.icon = _group_icon(key, id)
	b.tooltip_text = _group_rows[key][2] + ("\nClick to pick." if g.size() == 1 else
			"\nMixed: %s.\nClick to change them." % ", ".join(PackedStringArray(g.map(func(e): return _group_name(key, e[0])))))
	(_group_rows[key][4] as Button).tooltip_text = "%s: one more. They come up mixed; click the button beside it to say how often each does." % _group_rows[key][1]
	if key == "style":
		_show_made()
	if _group_list != null and _group_list.visible and _group_list.key == key:
		_group_list.fill(g, func(i): return _group_name(key, i), func(i): return _group_icon(key, i))


func _group_name(key: String, id: String) -> String:
	if key == "style":
		return STYLE_NAMES.get(id, ClutterEditor.style_name(id))
	if id == "":
		return _none(key)
	return Textures.label(id) + ("" if _known(id) else "  (not in the Library)")


# What "no texture" means for a setting.
func _none(key: String) -> String:
	return OWN_LOOK if Gen.GROUPS[key] == "" else "As the ground"


func _group_icon(key: String, id: String) -> Texture2D:
	return dm._tex_icon(id) if key != "style" and id != "" and _known(id) else null


func _known(id: String) -> bool:
	return Textures.BUILT_IN.has(id) or dm.tex_ids.has(id)


# Takes textures that aren't in the Library out of the groups; returns their names.
func _leave_out(s: Dictionary) -> Array:
	var out: Array = []
	for k in Gen.GROUPS:
		if k == "style" or not s[k] is Array:
			continue
		out.append_array(s[k].filter(func(e): return e[0] != "" and not _known(e[0])).map(func(e): return Textures.label(e[0])))
		s[k] = Gen.group(k, s[k].filter(func(e): return e[0] == "" or _known(e[0])))
	return out


# The theme list: built-in themes, then the DM's own (keeps the pick).
func _fill_themes() -> void:
	var keep := _pick(_theme)
	_theme.clear()
	for k in AR.theme_names():
		var label := str(AR.theme(k)["label"])
		_theme.add_item(label if label != "" else str(k))
		_theme.set_item_metadata(_theme.item_count - 1, k)
	if keep != "":
		_select(_theme, keep)


# The window with every clutter list and style, opened on the picked style.
func _edit_clutter() -> void:
	if _clutter == null:
		_clutter = ClutterEditor.new()
		_clutter.now_textures = func():
			var s := settings()
			var out := {}
			for k in AR.TEXTURE_KEYS:
				out[k] = s[k]
			return out
		_clutter.changed.connect(_fill_themes)
		_clutter.changed.connect(dm.travel_ui.lists_changed)
		panel.add_child(_clutter)
		_clutter.setup(dm)
	_clutter.open(_pick(_theme))


# The picked theme's textures into the texture choices (ones not in the list are left).
func _theme_textures() -> void:
	var th := AR.theme(_pick(_theme))
	if not (th["walls"] as Array).is_empty():
		_set_group("style", "theme")
	var tex: Dictionary = th["textures"]
	for k in ["floor", "wall", "face", "base", "ground", "path", "steep", "shore", "woods"]:
		if Gen.MIXES.has(k) and tex.has(k):
			_mixes[k] = Gen.mix_of(k, tex.get(k + "_mix"))
		if tex.has(k):  # (a style that says nothing of village walls leaves theirs)
			_set_group(k, Gen.group(k, tex[k]))
	_show_made()


# The textures there are changed: what is picked stays, or starts at the usual ones.
func refresh_textures() -> void:
	for k in _group_rows:
		_show_group(k)


# The small picture of texture `id` is ready.
func show_textures(id: String) -> void:
	for k in _group_rows:
		if k != "style" and _groups[k].any(func(e): return e[0] == id):
			_show_group(k)


func _pick(o: Button) -> String:
	if o == null:
		return ""
	if o is OptionButton:
		return str(o.get_item_metadata(o.selected)) if o.selected >= 0 else ""
	return str(o.get_meta("id", ""))


func _select(o: Button, id: String) -> void:
	if o is OptionButton:
		for i in o.item_count:
			if str(o.get_item_metadata(i)) == id:
				o.select(i)
				return


func settings() -> Dictionary:
	var out := {}
	for k in _sliders:
		out[k] = (_sliders[k] as Range).value / _unit(k)
	for k in _groups:
		out[k] = _groups[k]
	out["theme"] = _pick(_theme)
	out["roofs"] = _roofs.button_pressed
	out["kind"] = _pick(_kind)
	out["houses"] = _pick(_houses)
	out["caves"] = _pick(_caves)
	for k in _mixes:
		out[k + "_mix"] = _mixes[k]
	out["hills"] = _hills.value
	out["hill_size"] = _hill_size.value
	return Gen.clean(out)


func _apply(s: Dictionary) -> void:
	var c := Gen.clean(s)
	for k in _sliders:
		(_sliders[k] as Range).value = c[k] * _unit(k)
	_select(_theme, c["theme"])
	for k in Gen.GROUPS:
		_set_group(k, c[k])
	_roofs.button_pressed = c["roofs"]
	_select(_kind, c["kind"])
	_select(_houses, c["houses"])
	_select(_caves, c["caves"])
	for k in Gen.MIXES:
		_mixes[k] = c[k + "_mix"]
	if _group_list != null and _group_list.visible:
		_show_mix()
	_hills.value = c["hills"]
	_hill_size.value = c["hill_size"]
	_show_kind()


func _uses(key: String, kind: String) -> bool:
	if key == "houses":
		return kind in ["town", "building"]
	if key == "caves":
		return kind == "cave"
	if key == "roofs" and kind == "cave" and _pick(_caves) == "carved":
		return false  # (solid rock always has a ceiling)
	if kind == "cave" and key in ["levels", "climb", "loops", "h_vary", "w_vary"]:
		return (key == "levels") != (_pick(_caves) == "carved")
	if key == "more" or Houses.PARAMS.has(key):
		return kind in ["town", "building"] and _pick(_houses) == "village" and (kind == "town" or not key in TOWN_ONLY) \
				and (key in ["more", "floors_min", "floors_max"] or _more.button_pressed)
	if key == "more_land" or LandGen.PARAMS.has(key) or key in ["steep", "shore", "woods"]:
		return kind == "land" and (key == "more_land" or LAND_ROWS.any(func(r): return r[0] == key) or _more_land.button_pressed)
	if key in ["floor", "wall"]:
		return kind != "land"
	if key == "rooms" and kind == "building" and _pick(_houses) == "village":
		return false
	return key in USES[kind]


func _show_kind() -> void:
	var k := _pick(_kind)
	for key in _parts:
		for c in _parts[key]:
			(c as Control).visible = _uses(key, k)
	_show_made()
	for row in ROWS:
		(_parts[row[0]][0] as Label).text = CALLED.get(k, {}).get(row[0], row[1])
	_status.text = "Generate makes the building; then click the map to place it." if k == "building" else "Generate replaces the scene you are editing (Edit > Undo brings it back)."


# The scene's sky stays, except the two that new scenes start with: a town gets the open
# sky, dungeons and caves none.
func _sky_for(kind: String) -> Dictionary:
	var now: Dictionary = dm.view.sky.duplicate()
	if kind in ["town", "land"]:
		return {"k": "day"} if now["k"] == "dark" else now
	return {"k": "dark"} if now.get("t") == SceneSky.NAMED["day"] and not now.has("h") else now


func _generate() -> void:
	_asked += 1
	var mine := _asked
	var opened: int = dm.opened
	if _reading:
		stop_making()  # another map instead of the one that is being made
		while _reading:
			await dm.get_tree().process_frame
		if mine != _asked:
			return
	var s := settings()
	s["seed"] = int(_seed.value)
	var gone := _leave_out(s)
	var left := "" if gone.is_empty() else " Not in the Library, so left out: %s." % ", ".join(PackedStringArray(gone))
	_reading = true
	if s["kind"] != "building" and dm.view.scene_loading:
		_status.text = "Waits until the scene stands that is being built (%s stops both)." % preload("res://input_actions.gd").key_text("cancel")
		if not await dm.standing():
			_reading = false
			_status.text = "Stopped: the scene is as it was."
			return
	dm.view.load_stop = stop_making
	dm.view.show_work("Making the map ...")
	# The generator measures the objects it places: those not used yet are read first, for it must not do that itself in the background.
	var used := AR.kinds_in(s["theme"])
	if s["kind"] in ["town", "building"]:  # and the parts of houses
		for m in Models.list():
			var part: String = str(m["kind"])
			if part.begins_with(Models.KIT_DIR) and KIT_PARTS.any(func(n): return part.get_file().begins_with(n)):
				used.append(part)
	var kinds := used.filter(func(k): return not Models._cache.has(k))
	if not kinds.is_empty():
		_status.text = "Reading the objects of this clutter style..."
		await SceneWarm.new(dm.view).run({"props": kinds.map(func(k): return [k, 0.0, 0.0])})
	_status.text = "Making the map..."
	var made: Array = []
	await SceneWarm.new(dm.view)._all([s], func(o): return Gen.generate(o), func(_o, r): made.append(r), false)
	if dm.view.load_stop == stop_making:
		dm.view.load_stop = Callable()
		dm.view.hide_work()
	var over := Gen.stopped or made.is_empty()
	Gen.stopped = false
	_reading = false
	if over:
		_status.text = "Stopped: the scene is as it was."
		return
	var r: Dictionary = made[0]
	var data: Dictionary = r["scene"]
	dm.Footing.mark_new(data)
	if s["kind"] == "building":
		# Not a whole map: the DM clicks where it goes in the scene being built.
		dm.start_stamp(data)
		_status.text = "Made a building with %d room%s. Click the map to place it (%s / %s turn it, right click or %s stops). Generate again or change the layout number for another." % [r["rooms"], "" if r["rooms"] == 1 else "s", preload("res://input_actions.gd").key_text("rotate"), preload("res://input_actions.gd").key_text("rotate_back"), preload("res://input_actions.gd").key_text("cancel")] + left
		return
	while not dm.active:
		await dm.get_tree().process_frame  # (the GM plays a character)
	if not await dm.standing():
		_status.text = "Stopped: the scene is as it was."
		return
	if dm.opened != opened:
		_status.text = "Another scene was opened, so the map was left out. Generate makes it here."
		return
	data["sky"] = _sky_for(s["kind"])
	data["distance"] = dm.view.distance.duplicate()
	data["fog"] = dm.view.fog.duplicate()
	data["weather"] = dm.view.weather.duplicate()
	if not dm.view.vol.is_empty():
		data["vol"] = dm.view.vol.duplicate()
	if dm.view.mix != null:
		data["mix"] = dm.view.mix.duplicate(true)
	if dm.view.combat != null:
		data["combat"] = dm.view.combat.duplicate(true)
	if not dm.view.gm_mask.is_empty():
		data["mask"] = dm.view.gm_mask.duplicate(true)
	dm.undo_mark("Generate map")
	dm.builder.clear_selection()
	if not await dm.build(data, dm.undo_pending):
		_status.text = "Stopped: the scene is as it was."
		return
	dm.builder.sync_sky()
	dm.fx_panel.sync()
	dm.mixer.sync_scene()
	dm._redraw_logic()
	dm.undo_commit()
	dm.look_if_lost()
	var msg := "Made %d %s" % [r["rooms"], {"cave": "chambers", "town": "houses", "land": "trees"}.get(s["kind"], "rooms")]
	if r["rooms"] < r["wanted"]:
		msg += " (%d asked; no room for more with these sizes)" % r["wanted"]
	_status.text = msg + ". Players start at the blue Spawn mark." + left
	dm._status("Map generated (layout %d)." % int(_seed.value))


# The GM's way out while a map is being made (Stop, or another Generate).
func stop_making() -> void:
	Gen.stopped = true
	dm.view.show_work("Stopping ...")


# ---------------- Presets ----------------

func _preset_settings(i: int) -> Dictionary:
	var n := str(_preset.get_item_metadata(i))
	if n.begins_with("own:"):
		return _own.get(n.trim_prefix("own:"), {})
	return Gen.PRESETS.get(n, {})


func _fill_presets(pick: String) -> void:
	_preset.clear()
	for n in Gen.PRESETS:
		if _gone.has(n):
			continue
		_preset.add_item(n)
		_preset.set_item_metadata(_preset.item_count - 1, n)
	var names := _own.keys()
	names.sort()
	for n in names:
		_preset.add_item("Mine: " + str(n))
		_preset.set_item_metadata(_preset.item_count - 1, "own:" + str(n))
	if not _gone.is_empty():
		_preset.add_item("(Restore deleted presets)")
		_preset.set_item_metadata(_preset.item_count - 1, "restore:")
	_preset.select(-1)
	for i in _preset.item_count:
		if str(_preset.get_item_metadata(i)) == pick:
			_preset.select(i)


func _load_presets() -> void:
	_own = {}
	_gone = {}
	var f := FileAccess.open(PRESET_FILE, FileAccess.READ)
	if f == null:
		return
	var d = JSON.parse_string(f.get_as_text())
	if d is Dictionary:
		for n in d:
			if d[n] is Dictionary and not d[n].is_empty():
				_own[str(n)] = Gen.clean(d[n])
			elif d[n] is Dictionary:
				_gone[str(n)] = true


func _store_presets() -> void:
	var f := FileAccess.open(PRESET_FILE, FileAccess.WRITE)
	if f != null:
		var d := {}
		for n in _gone:
			d[n] = {}  # a shipped preset the DM deleted
		d.merge(_own, true)
		f.store_string(JSON.stringify(d, "\t"))


func _save_preset() -> void:
	var n := _preset_name.text.strip_edges()
	if n == "":
		_status.text = "Type a name for the preset first."
		return
	var s := settings()
	s.erase("seed")
	_own[n] = s
	_store_presets()
	_fill_presets("own:" + n)
	_status.text = "Saved preset \"%s\"." % n


func _delete_preset() -> void:
	var meta := str(_preset.get_item_metadata(_preset.selected)) if _preset.selected >= 0 else ""
	if meta == "" or meta == "restore:":
		_status.text = "Pick a preset first."
		return
	if meta.begins_with("own:"):
		_own.erase(meta.trim_prefix("own:"))
	else:
		_gone[meta] = true
	_store_presets()
	_fill_presets("")
	_status.text = "Preset deleted."
