extends RefCounted
# The DM's "Generator" panel (Scene mode, opened from the Main panel;
# its own window): sliders and choices for dungeon_gen.gd, built-in presets, the
# DM's own presets (saved in user://generator_presets.json), Generate and Undo.

const Gen := preload("res://dungeon_gen.gd")
const AR := preload("res://asset_roles.gd")
const ClutterEditor := preload("res://clutter_editor.gd")
const Models := preload("res://models.gd")
const Textures := preload("res://textures.gd")
const SceneView := preload("res://scene_view.gd")
const PRESET_FILE := "user://generator_presets.json"

# key: [label, tooltip, shows as]
const ROWS := [
	["rooms", "Rooms", "How many rooms in all (spread over the levels). Hallways don't count.\nCave: chambers. Town: houses.", ""],
	["size", "Room size", "Average room width and depth, in squares.", ""],
	["vary", "Size variation", "0 = every room exactly the room size; high = some tiny, some huge.", "%"],
	["height", "Room height", "Wall height, in squares. Levels stack this high (plus a floor).", ""],
	["hall_len", "Hallway length", "Average hallway length in squares. 0 = no hallways: rooms join wall to wall in a sprawl.\nCave: tunnel length (0 = chambers melt together). Town: space between houses.", ""],
	["hall_w", "Hallway width", "Hallway width in squares (doors need 1.5 or more).\nCave: tunnel width. Town: path width.", ""],
	["levels", "Levels", "Floors stacked above each other, joined by stairs.", ""],
	["doors", "Doors", "Chance that a room's entrance gets a door instead of an open doorway.", "%"],
	["clutter", "Clutter", "How much furniture and debris fills the rooms.", "%"],
	["round", "Round rooms", "Share of rooms that are round (100% with roughness makes caves).", "%"],
	["rough", "Roughness", "Bumpy, cave-like walls and floors.", "%"],
]
# Clutter styles (themes) come from asset_roles.gd (shipped ones and the DM's own).
const KIND_NAMES := {"rooms": "Dungeon (rooms and hallways)", "cave": "Cave (chambers and tunnels)", "town": "Town (houses, grass, paths)", "building": "One building (place it by hand)"}

var dm                          # dm_mode.gd
var panel: PanelContainer
var _sliders := {}              # key -> HSlider (shares) or SpinBox (numbers)
var _values := {}               # key -> Label showing the value
var _preset: OptionButton
var _gone := {}                 # shipped presets the DM deleted: name -> true
var _preset_name: LineEdit
var _floor: OptionButton
var _wall: OptionButton
var _theme: OptionButton
var _kind: OptionButton
var _style: OptionButton
var _ground: OptionButton
var _path: OptionButton
var _hills: SpinBox
var _hill_size: SpinBox
var _town_rows: Array = []      # controls shown only for towns
var _roofs: CheckBox
var _seed: SpinBox
var _status: Label
var _undo_button: Button
var _before = null              # the scene before the last Generate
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
	_preset.tooltip_text = "Built-in starting points, then your own saved presets."
	_preset.item_selected.connect(func(i: int):
		if str(_preset.get_item_metadata(i)) == "restore:":
			_gone.clear()
			_store_presets()
			_fill_presets("")
		else:
			_apply(_preset_settings(i)))
	prow.add_child(_preset)
	var srow := HBoxContainer.new()
	box.add_child(srow)
	_preset_name = LineEdit.new()
	_preset_name.placeholder_text = "my preset name"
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
	_kind = _options(krow, "What to make: a dungeon of rooms and hallways, an organic cave, or a town of houses on grass.")
	for k in Gen.KINDS:
		_kind.add_item(KIND_NAMES[k])
		_kind.set_item_metadata(_kind.item_count - 1, k)
	_kind.item_selected.connect(func(_i): _show_kind())

	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for row in ROWS:
		var key: String = row[0]
		var p: Array = Gen.PARAMS[key]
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
		s.min_value = p[1]
		s.max_value = p[2]
		s.allow_greater = key in Gen.OPEN_MAX
		s.step = p[3]
		s.value = p[0]
		s.custom_minimum_size = Vector2(150, 0)
		s.tooltip_text = row[2]
		grid.add_child(s)
		var v := _label(grid, "")
		v.custom_minimum_size = Vector2(44, 0)
		_sliders[key] = s
		_values[key] = v
		s.value_changed.connect(func(val: float): v.text = ("%d%%" % roundi(val * 100.0)) if pct else (str(int(val)) if p[0] is int else "%.1f" % val))
		s.value_changed.emit(s.value)

	var trow := GridContainer.new()
	trow.columns = 2
	box.add_child(trow)
	_label(trow, "Floor")
	_floor = _options(trow, "Floor texture of every room and hallway.")
	_label(trow, "Walls")
	_wall = _options(trow, "Wall texture (also stairs and roofs).")
	_label(trow, "Clutter style")
	var crow := HBoxContainer.new()
	trow.add_child(crow)
	_theme = _options(crow, "What fills the rooms and the town around them. Picking one sets the textures to its own (change them after if you like).")
	_theme.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dm._button(crow, "Edit...", _edit_clutter).tooltip_text = "Choose what is in every clutter list, how often it comes up, and where each style puts it."
	_fill_themes()
	_theme.item_selected.connect(func(_i): _theme_textures())
	_label(trow, "Wall style")
	_style = _options(trow, "Theme's walls: each house picks a kit wall style from the theme.\nOr one style for everything: plain shapes or a village kit.")
	_style.add_item("Theme's walls (kit models)")
	_style.set_item_metadata(0, "theme")
	for k in Gen.STYLES:
		_style.add_item(SceneView.WALL_STYLES[k])
		_style.set_item_metadata(_style.item_count - 1, k)
	for k in Models.OLD_KITS:
		_style.add_item(SceneView.WALL_STYLES.get(k, k))
		_style.set_item_metadata(_style.item_count - 1, k)
	_town_rows.append(_label(trow, "Grass"))
	_ground = _options(trow, "The ground between the houses.")
	_town_rows.append(_ground)
	_town_rows.append(_label(trow, "Paths"))
	_path = _options(trow, "The paths and the village square.")
	_town_rows.append(_path)
	_hills = _metres(trow, "Hills (m)", "hills", "Height of the hills: metres from the lowest ground to the highest (0 = flat).")
	_hill_size = _metres(trow, "Hill size (m)", "hill_size", "About how wide one hill is, in metres.")
	_roofs = CheckBox.new()
	_roofs.text = "Roofs on rooms"
	_roofs.button_pressed = true
	_roofs.focus_mode = Control.FOCUS_NONE
	_roofs.tooltip_text = "Players see roofs; you see them only with \"Show roofs to me\"."
	box.add_child(_roofs)
	var seed_row := HBoxContainer.new()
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
	var grow := HBoxContainer.new()
	box.add_child(grow)
	var g := dm._button(grow, "Generate", _generate) as Button
	g.tooltip_text = "Replace the scene you are editing with a new dungeon (Undo brings it back)."
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_undo_button = dm._button(grow, "Undo", _undo)
	preload("res://input_actions.gd").bind_text(_undo_button, "tooltip_text", "Undo the last change to the scene, the same as {undo} (right after Generate: back to the scene before it).")
	_status = _label(box, "Generate replaces the scene you are editing. Save it afterwards to keep it.")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(300, 0)

	refresh_textures()
	_load_presets()
	_fill_presets(Gen.PRESETS.keys()[0])
	_apply(Gen.PRESETS[Gen.PRESETS.keys()[0]])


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
	_town_rows.append(l)
	_town_rows.append(s)
	return s


func _options(parent: Node, tip: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.tooltip_text = tip
	o.custom_minimum_size = Vector2(170, 0)
	parent.add_child(o)
	return o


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
		_clutter.now_textures = func(): return {"floor": _pick(_floor), "wall": _pick(_wall), "ground": _pick(_ground), "path": _pick(_path)}
		_clutter.changed.connect(_fill_themes)
		panel.add_child(_clutter)
		_clutter.setup(dm)
	_clutter.open(_pick(_theme))


# The picked theme's textures into the texture choices (ones not in the list are left).
func _theme_textures() -> void:
	var th := AR.theme(_pick(_theme))
	if not (th["walls"] as Array).is_empty():
		_select(_style, "theme")
	var tex: Dictionary = th["textures"]
	_select(_floor, str(tex.get("floor", "")))
	_select(_wall, str(tex.get("wall", "")))
	_select(_ground, str(tex.get("ground", "")))
	_select(_path, str(tex.get("path", "")))


# Built-in textures plus the host's own (from the Textures & objects list).
func refresh_textures() -> void:
	var keep_f := _pick(_floor)
	var keep_w := _pick(_wall)
	var keep_g := _pick(_ground)
	var keep_p := _pick(_path)
	var ids: Array = Textures.BUILT_IN.keys()
	for id in dm.tex_ids:
		if not ids.has(id):
			ids.append(id)
	for o in [_floor, _wall, _ground, _path]:
		(o as OptionButton).clear()
		for id in ids:
			o.add_item(Textures.BUILT_IN.get(id, str(id).trim_prefix("file:")))
			o.set_item_metadata(o.item_count - 1, id)
	_select(_floor, keep_f if keep_f != "" else "stone")
	_select(_wall, keep_w if keep_w != "" else "stone")
	_select(_ground, keep_g if keep_g != "" else "grass")
	_select(_path, keep_p if keep_p != "" else "dirt")


func _pick(o: OptionButton) -> String:
	return str(o.get_item_metadata(o.selected)) if o != null and o.selected >= 0 else ""


func _select(o: OptionButton, id: String) -> void:
	for i in o.item_count:
		if str(o.get_item_metadata(i)) == id:
			o.select(i)
			return


func settings() -> Dictionary:
	var out := {}
	for k in _sliders:
		out[k] = (_sliders[k] as Range).value
	out["floor"] = _pick(_floor)
	out["wall"] = _pick(_wall)
	out["theme"] = _pick(_theme)
	out["roofs"] = _roofs.button_pressed
	out["kind"] = _pick(_kind)
	out["style"] = _pick(_style)
	out["ground"] = _pick(_ground)
	out["path"] = _pick(_path)
	out["hills"] = _hills.value
	out["hill_size"] = _hill_size.value
	return Gen.clean(out)


func _apply(s: Dictionary) -> void:
	var c := Gen.clean(s)
	for k in _sliders:
		(_sliders[k] as Range).value = c[k]
	_select(_floor, c["floor"])
	_select(_wall, c["wall"])
	_select(_theme, c["theme"])
	_roofs.button_pressed = c["roofs"]
	_select(_kind, c["kind"])
	_select(_style, c["style"])
	_select(_ground, c["ground"])
	_select(_path, c["path"])
	_hills.value = c["hills"]
	_hill_size.value = c["hill_size"]
	_show_kind()


func _show_kind() -> void:
	var town := _pick(_kind) == "town"
	for c in _town_rows:
		(c as Control).visible = town


func _generate() -> void:
	var s := settings()
	s["seed"] = int(_seed.value)
	var r: Dictionary = Gen.generate(s)
	var data: Dictionary = r["scene"]
	if s["kind"] == "building":
		# Not a whole map: the DM clicks where it goes in the scene being built.
		dm.start_stamp(data)
		_status.text = "Made a building with %d room%s. Click the map to place it (%s / %s turn it, right click or %s stops). Generate again or change the layout number for another." % [r["rooms"], "" if r["rooms"] == 1 else "s", preload("res://input_actions.gd").key_text("rotate"), preload("res://input_actions.gd").key_text("rotate_back"), preload("res://input_actions.gd").key_text("cancel")]
		return
	data["sky"] = dm.view.sky.duplicate()
	data["fog"] = dm.view.fog.duplicate()
	if dm.view.mix != null:
		data["mix"] = dm.view.mix.duplicate(true)
	dm.undo_mark("Generate map")
	dm.builder.clear_selection()
	if not await dm.view.load_data(data):
		return
	dm.builder.sync_sky()
	dm.fx_panel.sync()
	dm.mixer.sync_scene()
	dm._redraw_logic()
	dm.undo_commit()
	var msg := "Made %d %s" % [r["rooms"], {"cave": "chambers", "town": "houses"}.get(s["kind"], "rooms")]
	if r["rooms"] < r["wanted"]:
		msg += " (%d asked; no room for more with these sizes)" % r["wanted"]
	_status.text = msg + ". Players start at the blue Spawn mark."
	dm._status("Map generated (layout %d)." % int(_seed.value))


func _undo() -> void:
	dm.undo_step(false)  # the scene's one undo stack, the same as Ctrl+Z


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
