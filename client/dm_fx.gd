extends RefCounted
# The DM's "Light & Sound" panel (Scene mode, Light and Sound tools): the scene's
# lighting switch and base light, a darkness preview, and the settings for the
# next light or sound the tools place. scene_fx.gd draws them; scene_view.gd
# keeps them in the scene data.

const Sounds := preload("res://sounds.gd")

var dm                          # dm_mode.gd
var panel: PanelContainer
var lighting_on: CheckBox
var amb: HSlider                # base light, 0-100 %
var amb_label: Label
var preview: CheckBox
var bright: SpinBox
var dim: SpinBox
var colour: ColorPickerButton
var darkness: CheckBox
var light_on: OptionButton      # who or what the next light follows
var sound: OptionButton
var sound_file: LineEdit
var radius: SpinBox
var volume: SpinBox
var sound_on: LineEdit
var _syncing := false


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

	dm.tool_row(box, [
		["light", "Light", "Click to place a light or a darkness (settings below). Right click removes the nearest."],
		["sound", "Sound", "Click to place a looping sound that fades with distance and is muffled by walls. Right click removes."]])
	_label(box, "SCENE LIGHTING")
	lighting_on = CheckBox.new()
	lighting_on.text = "Lighting on (off = evenly lit everywhere)"
	lighting_on.tooltip_text = "On: only lights, glowing objects and the base light below show the scene.\nDarkness sources work either way."
	lighting_on.focus_mode = Control.FOCUS_NONE
	lighting_on.toggled.connect(func(_b): _changed())
	box.add_child(lighting_on)
	var row := _row(box, "Base light")
	amb = HSlider.new()
	amb.focus_mode = Control.FOCUS_NONE
	amb.max_value = 100
	amb.step = 1
	amb.custom_minimum_size = Vector2(160, 0)
	amb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	amb.tooltip_text = "How bright it is where no light reaches (only while lighting is on): 0 % is black, 100 % evenly lit."
	amb.value_changed.connect(func(_v): _changed())
	row.add_child(amb)
	amb_label = _label(row, "")
	preview = CheckBox.new()
	preview.text = "Preview what players see"
	preview.tooltip_text = "Off: you see everything lit while building. On: the darkness players get."
	preview.focus_mode = Control.FOCUS_NONE
	preview.toggled.connect(func(b: bool):
		dm.view.fx.preview_dark = b
		dm.view.fx.apply_env())
	box.add_child(preview)

	box.add_child(HSeparator.new())
	_label(box, "NEXT LIGHT (Light tool)")
	row = _row(box, "Bright")
	bright = _spin(row, 0, 60, 0.5, 2, "Full brightness up to this many squares from the light.")
	_label(row, "Dim")
	dim = _spin(row, 0, 60, 0.5, 4, "From the bright radius on, the light fades evenly and is gone this many squares from it.")
	row = _row(box, "Colour")
	colour = ColorPickerButton.new()
	colour.color = Color("ffcc88")
	colour.edit_alpha = false
	colour.custom_minimum_size = Vector2(40, 0)
	row.add_child(colour)
	darkness = CheckBox.new()
	darkness.text = "Darkness"
	darkness.tooltip_text = "Takes light away instead (a darkness torch or spell). Works in evenly lit scenes too."
	darkness.focus_mode = Control.FOCUS_NONE
	darkness.toggled.connect(func(_b): dm._set_tool("light"))
	row.add_child(darkness)
	row = _row(box, "Follows")
	light_on = OptionButton.new()
	light_on.focus_mode = Control.FOCUS_NONE
	light_on.custom_minimum_size = Vector2(200, 0)
	light_on.tooltip_text = "The character or named object the next light moves with."
	light_on.button_down.connect(_fill_follow)
	row.add_child(light_on)
	_fill_follow()

	box.add_child(HSeparator.new())
	_label(box, "NEXT SOUND (Sound tool)")
	row = _row(box, "Sound")
	sound = OptionButton.new()
	sound.focus_mode = Control.FOCUS_NONE
	for s in Sounds.LOOPS:
		sound.add_item(s.capitalize())
	sound.add_item("File (path in Foundry)...")
	sound.allow_reselect = true
	sound.item_selected.connect(func(i: int):
		sound_file.visible = i == Sounds.LOOPS.size()
		dm._set_tool("sound"))
	row.add_child(sound)
	sound_file = LineEdit.new()
	sound_file.placeholder_text = "path in Foundry's data folder, e.g. sounds/river.ogg"
	sound_file.visible = false
	box.add_child(sound_file)
	dm._button(box, "Sound from my computer...", func(): dm.uploader.pick("sound")).tooltip_text = \
		"Use a sound file from this computer (.ogg, .mp3, .wav). It's saved in Foundry for everyone."
	row = _row(box, "Carries")
	radius = _spin(row, 0.05, 100, 0.5, 8, "Heard up to this many squares away; walls muffle it.")
	_label(row, "Volume")
	volume = _spin(row, 0, 1, 0.05, 0.8, "1 = as loud as the recording; 2 is twice that.")
	row = _row(box, "Follows")
	sound_on = _line(row, "object or enemy name (empty = stands free)")
	var tip := _label(box, "Left click places, right click removes the nearest one.\nName objects in Clutter to make lights and sounds follow them.")
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.custom_minimum_size = Vector2(280, 0)
	sync()


# Show the loaded scene's lighting settings.
func sync() -> void:
	_syncing = true
	lighting_on.button_pressed = int(dm.view.lighting.get("on", 0)) == 1
	amb.value = roundi(dm.view.fx.base_light(dm.view.lighting.get("amb", 0)) * 100.0)
	amb_label.text = "%d %%" % int(amb.value)
	_syncing = false


func _changed() -> void:
	if _syncing:
		return
	dm.view.lighting = {"on": 1 if lighting_on.button_pressed else 0, "amb": int(amb.value)}
	amb_label.text = "%d %%" % int(amb.value)
	dm.view.fx.dirty = true
	dm.view.fx.apply_env()


# Who a light can follow now: players, enemies and NPCs, named objects. Keeps the pick.
func _fill_follow() -> void:
	var keep := _follow_name()
	light_on.clear()
	light_on.add_item("Nothing (stands free)")
	light_on.set_item_metadata(0, "")
	for group in [[dm.others, "Player"], [dm.enemies, "Creature"], [dm.view.props, "Object"]]:
		for id in group[0]:
			var n := str(group[0][id].get("name", "")).strip_edges()
			if n == "":
				continue
			light_on.add_item("%s: %s" % [group[1], n])
			light_on.set_item_metadata(light_on.item_count - 1, n)
			if n == keep:
				light_on.select(light_on.item_count - 1)


func _follow_name() -> String:
	return str(light_on.get_item_metadata(light_on.selected)) if light_on.selected >= 0 else ""


func place(p: Vector3, tool: String, erase: bool) -> String:
	var list := "lights" if tool == "light" else "sounds"
	if erase:
		return "Removed." if dm.view.remove_fx_near(p, list) else "Nothing of that kind near there."
	if tool == "light":
		if dm.view.add_light(p, bright.value, dim.value, colour.color.to_html(false), 1 if darkness.button_pressed else 0, _follow_name()) < 0:
			return "Too many lights in this scene."
		return "Darkness placed." if darkness.button_pressed else "Light placed."
	var s: String = sound_file.text.strip_edges() if sound.selected == Sounds.LOOPS.size() else str(Sounds.LOOPS[maxi(sound.selected, 0)])
	if s == "":
		return "Type the sound file's path first."
	if dm.view.add_sound(p, s, radius.value, volume.value, sound_on.text) < 0:
		return "Too many sounds in this scene."
	return "Sound placed."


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


func _line(parent: Node, hint: String) -> LineEdit:
	var l := LineEdit.new()
	l.placeholder_text = hint
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(200, 0)
	parent.add_child(l)
	return l


# A sound file just saved in Foundry: the Sound tool places it next.
func use_sound_file(path: String) -> void:
	sound.select(Sounds.LOOPS.size())
	sound_file.visible = true
	sound_file.text = path
	dm._set_tool("sound")
