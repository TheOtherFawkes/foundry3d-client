extends RefCounted
# The DM's Light and Sound tools (their settings are in the Tool settings window),
# and the scene's own lighting (World window). scene_fx.gd draws them; scene_view.gd
# keeps them in the scene data.

const Sounds := preload("res://sounds.gd")
const Models := preload("res://models.gd")
const DARK_TIP := "A cloud of darkness instead of a light: no light and no sight gets into it or through it, also in evenly lit scenes. Walls and shut doors stop it. You see through it while \"Players' light\" is off."

const SMOKE_TIP := "Smoke or fog: it fills the space around it from the floor up to the ceiling, also of a room under a roof. Walls and shut doors stop it, open doors and windows let it out. Lamps light it, the wind outside carries it along. Who can't be seen through it can't be seen for the rules either."
const KINDS := ["Light", "Darkness", "Smoke or fog"]  # the place = "neg" of a light
const SMOKE_COLOUR := "a0a0a0"
const THICK_TIP := "How thick it is. 100 = one sees about 3 m far in it, 20 = a haze."

const DIM_TIP := "From the bright radius on, the light fades evenly and is gone this many squares from it."

var dm                          # dm_mode.gd
var lighting_on: CheckBox
var amb_row: Control
var amb: HSlider                # base light, 0-100 %
var amb_label: Label
var bright: SpinBox
var dim: SpinBox
var colour: ColorPickerButton
var kind: OptionButton          # KINDS
var thick: SpinBox
var thick_row: Control
var bright_row: Control
var dim_row: Control
var colour_row: Control
var light_on: OptionButton      # who or what the next light follows
var sound: OptionButton
var _share := 0.5              # how much of the light just placed is bright
var sound_file: LineEdit
var _placed := -1              # the light or sound of this click: dragging on sets how far it reaches
var sound_upload: VBoxContainer  # how an upload goes (sound_mixer.gd upload_line)
var radius: SpinBox
var volume: SpinBox
var sound_on: OptionButton      # ... and the next sound
var _syncing := false


func build_world(owner_dm, box: VBoxContainer) -> void:
	dm = owner_dm
	box.add_child(HSeparator.new())
	lighting_on = CheckBox.new()
	lighting_on.text = "Lighting on"
	lighting_on.tooltip_text = "On: only lights, glowing objects and the base light below show the scene.\nOff: evenly lit everywhere. Darkness sources work either way."
	lighting_on.focus_mode = Control.FOCUS_NONE
	lighting_on.toggled.connect(func(_b): _changed())
	box.add_child(lighting_on)
	amb_row = _row(box, "Base light")
	amb = HSlider.new()
	amb.focus_mode = Control.FOCUS_NONE
	amb.max_value = 100
	amb.step = 1
	amb.custom_minimum_size = Vector2(110, 0)
	amb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	amb.tooltip_text = "How bright it is where no light reaches: 0 % is black, 100 % evenly lit."
	amb.value_changed.connect(func(_v): _changed())
	amb_row.add_child(amb)
	amb_label = _label(amb_row, "")


func build_light(box: VBoxContainer) -> void:
	kind = OptionButton.new()
	kind.focus_mode = Control.FOCUS_NONE
	for k in KINDS:
		kind.add_item(k)
	kind.tooltip_text = "What a click places.\nDarkness: " + DARK_TIP + "\nSmoke or fog: " + SMOKE_TIP
	kind.item_selected.connect(_pick_kind)
	_row(box, "Kind").add_child(kind)
	bright_row = _row(box, "Bright")
	bright = _spin(bright_row, 0, 60, 0.5, 2, "Full brightness up to this many squares from the light.")
	dim_row = _row(box, "Dim")
	dim = _spin(dim_row, 0, 60, 0.5, 4, DIM_TIP)
	colour_row = _row(box, "Colour")
	colour = ColorPickerButton.new()
	colour.color = Color("ffcc88")
	colour.edit_alpha = false
	colour.focus_mode = Control.FOCUS_NONE
	colour.tooltip_text = "The colour of the next one."
	colour.custom_minimum_size = Vector2(40, 24)
	colour_row.add_child(colour)
	thick_row = _row(box, "Thickness (%)")
	thick = _spin(thick_row, 0, 200, 10, 100, THICK_TIP)
	light_on = _follow_list(box, "light")
	_show_light_rows()


# Another kind: smoke starts grey, a light in its warm colour. Each keeps the colour picked for it.
var _colours := {0: Color("ffcc88"), 2: Color(SMOKE_COLOUR)}
var _was := 0
func _pick_kind(k: int) -> void:
	_colours[_was] = colour.color
	_was = k
	colour.color = _colours.get(k, colour.color)
	_show_light_rows()


# Darkness has one radius and no colour, smoke no bright part.
func _show_light_rows() -> void:
	var k := kind.selected
	bright_row.visible = k == 0
	colour_row.visible = k != 1
	thick_row.visible = k == 2
	(dim_row.get_child(0) as Label).text = "Dim" if k == 0 else "Radius"
	dim.tooltip_text = DIM_TIP if k == 0 else "It reaches this many squares, or up to the nearest wall."


func build_sound(box: VBoxContainer) -> void:
	var row := _row(box, "Sound")
	sound = OptionButton.new()
	sound.focus_mode = Control.FOCUS_NONE
	sound.fit_to_longest_item = false
	sound.clip_text = true
	sound.custom_minimum_size = Vector2(150, 0)
	sound.tooltip_text = "What the next sound plays, over and over."
	sound.item_selected.connect(func(_i): sound_file.visible = _sound() == "")
	row.add_child(sound)
	sound_file = LineEdit.new()
	sound_file.placeholder_text = "e.g. sounds/river.ogg"
	sound_file.tooltip_text = "The file's path in Foundry's data folder."
	sound_file.visible = false
	box.add_child(sound_file)
	fill_sounds()
	dm._button(box, "Upload sound files...", func(): dm.uploader.pick("sound", {"tool": true})).tooltip_text = \
		"Sound files from this computer (.ogg, .mp3, .wav), as many as you like. They are saved in Foundry for everyone, and from then on in the list above."
	sound_upload = VBoxContainer.new()
	box.add_child(sound_upload)
	radius = _spin(_row(box, "Carries"), 0.05, 100, 0.5, 8, "Heard up to this many squares away; walls muffle it.")
	volume = _spin(_row(box, "Volume"), 0, 1, 0.05, 0.8, "1 = as loud as the recording; 2 is twice that.")
	sound_on = _follow_list(box, "sound")


# The list of who or what the next light or sound follows, filled when it opens.
func _follow_list(box: VBoxContainer, what: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size = Vector2(150, 0)
	o.tooltip_text = "The character or object the next %s moves with. Objects are listed once they have a name (Selection)." % what
	o.button_down.connect(_fill_follow.bind(o))
	_row(box, "Follows").add_child(o)
	_fill_follow(o)
	return o


# Show the loaded scene's lighting settings.
func sync() -> void:
	_syncing = true
	lighting_on.button_pressed = int(dm.view.lighting.get("on", 0)) == 1
	amb.value = roundi(dm.view.fx.base_light(dm.view.lighting.get("amb", 0)) * 100.0)
	amb_label.text = "%d %%" % int(amb.value)
	amb_row.visible = lighting_on.button_pressed
	_syncing = false


func _changed() -> void:
	if _syncing:
		return
	dm.view.lighting = {"on": 1 if lighting_on.button_pressed else 0, "amb": int(amb.value)}
	amb_label.text = "%d %%" % int(amb.value)
	amb_row.visible = lighting_on.button_pressed
	dm.view.fx.dirty = true
	dm.view.fx.apply_env()


# Who a light or sound can follow now: players, creatures, named objects. Keeps the pick.
func _fill_follow(o: OptionButton) -> void:
	var keep := _follow_name(o)
	o.clear()
	o.add_item("Nothing (stands free)")
	o.set_item_metadata(0, "")
	for group in [[dm.others, "Player"], [dm.enemies, "Creature"], [dm.view.props, "Object"]]:
		for id in group[0]:
			var n := str(group[0][id].get("name", "")).strip_edges()
			if n == "":
				continue
			o.add_item("%s: %s" % [group[1], n])
			o.set_item_metadata(o.item_count - 1, n)
			if n == keep:
				o.select(o.item_count - 1)


func _follow_name(o: OptionButton) -> String:
	return str(o.get_item_metadata(o.selected)) if o.selected >= 0 else ""


func place(p: Vector3, tool: String, erase: bool) -> String:
	var list := "lights" if tool == "light" else "sounds"
	_placed = -1
	if erase:
		return "Removed." if dm.view.remove_fx_near(p, list) else "Nothing of that kind near there."
	if tool == "light":
		_placed = dm.view.add_light(p, bright.value if kind.selected == 0 else minf(bright.value, dim.value), dim.value, colour.color.to_html(false), kind.selected, _follow_name(light_on))
		var l: Dictionary = dm.view.lights[_placed]
		_share = float(l["b"]) / float(l["d"]) if float(l["d"]) > 0.0 else 0.5
		if kind.selected == 2 and thick.value != 100.0:
			l["e"] = thick.value
		return "%s placed." % KINDS[kind.selected]
	var s: String = sound_file.text.strip_edges() if _sound() == "" else _sound()
	if s == "":
		return "Type the sound file's path first."
	_placed = dm.view.add_sound(p, s, radius.value, volume.value, _follow_name(sound_on))
	return "Sound placed." + (" It is silent since Stop all: Music > Scene sounds back on." if dm.view.fx.hushed else "")


# Where a mouse ray meets the height of the one just placed, or null.
func level_point(from: Vector3, dir: Vector3, tool: String):
	var list: Array = dm.view.lights if tool == "light" else dm.view.sounds
	return Plane(Vector3.UP, float(list[_placed]["y"])).intersects_ray(from, dir) if _placed >= 0 and _placed < list.size() else null


# Dragging on after the click that placed it says how far it reaches, as in Foundry (bright
# keeps its share of a light). Only this one: the next has the numbers of the window again.
func drag(to: Vector2, tool: String) -> void:
	var list: Array = dm.view.lights if tool == "light" else dm.view.sounds
	if _placed < 0 or _placed >= list.size():
		return
	var e: Dictionary = list[_placed]
	var r := snappedf(to.distance_to(Vector2(e["x"], e["z"])), 0.01 if Input.is_action_pressed("no_snap") else 0.25)
	var now := float(e["d"] if tool == "light" else e["r"])
	if r < 0.5 or is_equal_approx(r, now):
		return  # a hand that shakes a little while clicking
	if tool == "light":
		e["b"] = snappedf(r * _share, 0.01)
		e["d"] = r
	else:
		e["r"] = r
	dm.view.fx.moved = true
	dm._status("Reaches %.1f m." % (r * Models.SQUARE))


func _label(parent: Node, t: String) -> Label:
	var l := Label.new()
	l.text = t
	parent.add_child(l)
	return l


func _row(parent: Node, t: String) -> HBoxContainer:
	var r := HBoxContainer.new()
	parent.add_child(r)
	_label(r, t)
	return r


func _spin(parent: Node, lo: float, hi: float, step: float, v: float, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.allow_greater = true  # any number can be typed
	s.step = 0.01
	s.custom_arrow_step = step
	s.value = v
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	return s


# A sound file just saved in Foundry: the Sound tool places it next.
func use_sound_file(path: String) -> void:
	fill_sounds(path)
	dm._set_tool("sound")


# What a new sound can play: the game's own, the files sent from here, or any path ("").
func fill_sounds(pick := "") -> void:
	var keep := pick if pick != "" else _sound()
	sound.clear()
	for s in Sounds.LOOPS + (dm.mixer.files if dm.mixer != null else []):
		sound.add_item(str(s).capitalize() if s in Sounds.LOOPS else str(s).get_file())
		sound.set_item_metadata(sound.item_count - 1, s)
	sound.add_item("File in Foundry...")
	sound.set_item_metadata(sound.item_count - 1, "")
	for i in sound.item_count:
		if sound.get_item_metadata(i) == keep:
			sound.select(i)
	sound_file.visible = _sound() == ""


func _sound() -> String:
	return str(sound.get_selected_metadata()) if sound.selected >= 0 else str(Sounds.LOOPS[0])
