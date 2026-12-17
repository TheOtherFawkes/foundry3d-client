extends RefCounted
# The DM's "Light & sound" panel (Build mode, Light and Sound tools): the scene's
# lighting switch and base light, a darkness preview, and the settings for the
# next light or sound the tools place. scene_fx.gd draws them; scene_view.gd
# keeps them in the scene data.

const Sounds := preload("res://sounds.gd")

var dm                          # dm_mode.gd
var panel: PanelContainer
var lighting_on: CheckBox
var amb: OptionButton
var preview: CheckBox
var bright: SpinBox
var dim: SpinBox
var colour: ColorPickerButton
var darkness: CheckBox
var light_on: LineEdit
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
	amb = OptionButton.new()
	amb.focus_mode = Control.FOCUS_NONE
	for a in ["dark", "dim", "bright"]:
		amb.add_item(a.capitalize())
	amb.tooltip_text = "Light level where no light reaches (only while lighting is on)."
	amb.item_selected.connect(func(_i): _changed())
	row.add_child(amb)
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
	bright = _spin(row, 0, 60, 0.5, 2, "Bright light reaches this many squares.")
	_label(row, "Dim")
	dim = _spin(row, 0, 60, 0.5, 4, "Dim light reaches this many squares (past bright).")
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
	light_on = _line(row, "object or enemy name (empty = stands free)")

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
	radius = _spin(row, 1, 100, 0.5, 8, "Heard up to this many squares away; walls muffle it.")
	_label(row, "Volume")
	volume = _spin(row, 0, 1, 0.05, 0.8, "0 to 1")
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
	amb.select(["dark", "dim", "bright"].find(str(dm.view.lighting.get("amb", "dark"))))
	_syncing = false


func _changed() -> void:
	if _syncing:
		return
	dm.view.lighting = {"on": 1 if lighting_on.button_pressed else 0, "amb": ["dark", "dim", "bright"][maxi(amb.selected, 0)]}
	dm.view.fx.dirty = true
	dm.view.fx.apply_env()


func place(p: Vector3, tool: String, erase: bool) -> String:
	var list := "lights" if tool == "light" else "sounds"
	if erase:
		return "Removed." if dm.view.remove_fx_near(p, list) else "Nothing of that kind near there."
	if tool == "light":
		if dm.view.add_light(p, bright.value, dim.value, colour.color.to_html(false), 1 if darkness.button_pressed else 0, light_on.text) < 0:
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
	s.step = step
	s.value = v
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	return s


func _line(parent: Node, hint: String) -> LineEdit:
	var l := LineEdit.new()
	l.placeholder_text = hint
	l.max_length = 40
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
