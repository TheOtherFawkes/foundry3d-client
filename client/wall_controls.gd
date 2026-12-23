extends VBoxContainer
# What walls are made of: their type (Plain, Rough, Village kit), that type's own
# settings and the height. The GM has two of these, which never mix: one in Tool
# settings for the walls drawn next, one in Selection for several picked walls at
# once (a single picked wall has its own fields there). dm_builder.gd makes both.

const Models := preload("res://models.gd")
const SceneView := preload("res://scene_view.gd")
const Textures := preload("res://textures.gd")
enum { PLAIN, ROUGH, KIT }
const DEFAULT_ROUGH := 0.35

signal changed(what: String)   # by hand: "type", "h", "bump" or a kit option's key, or "kf" / "kb"

var wall_type := PLAIN
var type_buttons: Array = []   # a Button for each type
var kit_grid: GridContainer
var kit_opts := {}             # wall kit option key (models.gd KIT_OPTIONS) -> OptionButton
var slots := {}                # "kf" / "kb" (texture on the kit's face / base) -> its slot in dm_mode.gd looks
var dm
var bump_row: Control
var bump_spin: SpinBox         # Roughness (ROUGH)
var kit_bump_row: Control
var kit_bump_spin: SpinBox     # Floor roughness (KIT)
var lump_row: Control
var bump_size: SpinBox
var height_spin: SpinBox
var room := true               # rooms: they have a floor that can be bumpy too
var _syncing := false


# b: dm_builder.gd, for its little row makers. which: "new" or "picked" walls.
func setup(b, which: String) -> void:
	dm = b.dm
	slots = {"kf": which + "_face", "kb": which + "_base"}
	add_theme_constant_override("separation", 5)
	var row := HFlowContainer.new()
	add_child(row)
	var group := ButtonGroup.new()
	for t in [["Plain", "Smooth, straight walls."], ["Rough (cave)", "Bumpy rock: walls, floor and roof."],
			["Village kit", "Timber and plaster or brick, built from ready-made wall pieces."]]:
		var bt := Button.new()
		bt.text = t[0]
		bt.tooltip_text = t[1]
		bt.toggle_mode = true
		bt.button_group = group
		bt.focus_mode = Control.FOCUS_NONE
		var n := type_buttons.size()
		bt.pressed.connect(func():
			wall_type = n
			if n == ROUGH and bump_spin.value <= 0.0:
				bump_spin.set_value_no_signal(DEFAULT_ROUGH)
			_tell("type"))
		row.add_child(bt)
		type_buttons.append(bt)
	kit_grid = GridContainer.new()
	kit_grid.columns = 2
	add_child(kit_grid)
	for opt in Models.KIT_OPTIONS:
		if (opt[2] as Array).size() < 2:
			continue  # nothing to choose (the beams are always there)
		if opt[0] in Models.DOOR_KEYS or opt[0] in Models.WINDOW_KEYS:
			continue  # set in the Doors / Windows tool
		b._text(kit_grid, opt[1])
		var o: OptionButton = b._kit_option(kit_grid, opt)
		var key: String = opt[0]
		o.tooltip_text = "Of Village kit walls."
		o.item_selected.connect(func(_i): _tell(key))
		kit_opts[key] = o
		if key in ["face", "base"]:
			dm._look_button(kit_grid, slots["kf" if key == "face" else "kb"], "Face texture" if key == "face" else "Base texture")
	dm.look_changed.connect(func(slot: String):
		for k in slots:
			if slots[k] == slot:
				_tell(k))
	bump_row = b._row(self, "Roughness")
	bump_spin = b._spin(bump_row, 0.0, 1.0, 0.05, 0.0)
	bump_spin.value_changed.connect(func(_v): _tell("bump"))
	bump_spin.tooltip_text = "How far the bumps stick out: 0 = smooth."
	kit_bump_row = b._row(self, "Floor roughness")
	kit_bump_spin = b._spin(kit_bump_row, 0.0, 1.0, 0.05, 0.0)
	kit_bump_spin.value_changed.connect(func(_v): _tell("bump"))
	kit_bump_spin.tooltip_text = "Makes the room's floor and ceiling bumpy; kit walls stay as they are. 0 = smooth."
	lump_row = b._row(self, "Lump size")
	bump_size = b._spin(lump_row, 0.01, 4.0, 0.05, 1.0)
	bump_size.value_changed.connect(func(_v): _tell("bump"))
	bump_size.tooltip_text = "Size of the bumps: small = gravelly, large = big rolling lumps."
	height_spin = b._spin(b._row(self, "Wall height (m)"), 0.01, 8.0, 0.25, SceneView.WALL_HEIGHT)
	height_spin.tooltip_text = "In metres."
	height_spin.value_changed.connect(func(_v): _tell("h"))
	show_used()


func _tell(what: String) -> void:
	if _syncing:
		return
	show_used()
	changed.emit(what)


# Only the settings the type has.
func show_used() -> void:
	type_buttons[wall_type].button_pressed = true
	kit_grid.visible = wall_type == KIT
	var plaster := option("face") == "plaster"
	for c: Control in [kit_opts["base"], dm.look_buttons[slots["kb"]]]:  # only plaster walls have one
		c.visible = plaster
		kit_grid.get_child(c.get_index() - 1).visible = plaster
	bump_row.visible = wall_type == ROUGH
	kit_bump_row.visible = wall_type == KIT and room
	lump_row.visible = bump_row.visible or kit_bump_row.visible


func option(key: String) -> String:
	var o: OptionButton = kit_opts[key]
	return str(o.get_item_metadata(maxi(o.selected, 0)))


func bump() -> Array:
	return [[0.0, bump_spin.value, kit_bump_spin.value][wall_type], bump_size.value]


# The wall style. Door and window options aren't wall options: they stay as `old`
# (a wall's current style) has them, else the defaults.
func style(old := "") -> String:
	if wall_type != KIT:
		return old if old != "" and not Models.is_kit(old) else "plain"  # e.g. battlements stay
	var vals := {}
	var ov := Models.kit_values(old)
	for k in Models.DOOR_KEYS + Models.WINDOW_KEYS:
		if ov.has(k):
			vals[k] = ov[k]
	for k in kit_opts:
		vals[k] = option(k)
	return Models.kit_code(vals)


# The texture on the kit's face ("kf") or base ("kb"), {} = the kit's own.
func kit_texture(key: String) -> Dictionary:
	return dm._new_spec(slots[key])


func look() -> Dictionary:
	var kit := {}
	for k in kit_opts:
		kit[k] = option(k)
	return {"type": wall_type, "h": height_spin.value, "rough": bump_spin.value, "floor": kit_bump_spin.value, "lump": bump_size.value, "kit": kit,
			"kf": kit_texture("kf"), "kb": kit_texture("kb")}


# Fills the controls; keys left out keep what they show.
func use(d: Dictionary) -> void:
	_syncing = true
	wall_type = clampi(int(d.get("type", wall_type)), PLAIN, KIT)
	for pair in [["h", height_spin], ["rough", bump_spin], ["floor", kit_bump_spin], ["lump", bump_size]]:
		if d.has(pair[0]):
			pair[1].value = float(d[pair[0]])
	for k in slots:
		if d.has(k):
			dm.looks[slots[k]] = Textures.clean_spec(d[k])
			dm._show_look(slots[k])
	var kit: Dictionary = d.get("kit", {})
	for key in kit_opts:
		var o: OptionButton = kit_opts[key]
		for k in o.item_count:
			if str(o.get_item_metadata(k)) == str(kit.get(key, "")):
				o.select(k)
	_syncing = false
	show_used()
