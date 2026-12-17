extends CanvasLayer
# The character editor (V opens it). Pick a ready-made character, then change
# any part: head/face, body/clothes, arms, legs, hat, cape and what each hand
# holds, the colour of each part, the size and the build. Main shows a preview
# of the character while this is open and saves the look through the rules bot,
# so every player sees it. The look format is in character_parts.gd.
#
# What the hands hold here is only how the character looks; the weapon used in
# attacks still comes from the character sheet.

const Parts := preload("res://character_parts.gd")
const Face := preload("res://face_builder.gd")
const AutoRigRef := preload("res://auto_rig.gd")

signal changed(look: Dictionary)   # live preview
signal saved(look: Dictionary)
signal cancelled

var panels                         # set by main: the UI panel manager, may be null
var panel: PanelContainer
var look: Dictionary = {}
var part_lists := {}               # slot -> OptionButton (item metadata = part id)
var color_buttons := {}            # slot -> ColorPickerButton
var size_slider: HSlider
var width_slider: HSlider
var height_slider: HSlider
var shape_sliders := {}            # body proportion -> HSlider
var face_controls := {}            # face key -> OptionButton, HSlider or ColorPickerButton
var tabs: TabContainer
var face_view := false             # the Face tab is open: main moves the camera closer
var status: Label
var _updating := false             # filling the controls: don't report changes
var models                         # set by main: custom_models.gd (imports, uploads)
var import_dialog: FileDialog
var import_info: Label
var import_up: OptionButton
var import_turn: OptionButton
var import_base: OptionButton
var import_redo: Button
var import_clear: Button
var _import_path := ""

const UP_CHOICES := ["auto", "y", "z"]
const TURN_CHOICES := ["auto", 0, 90, 180, 270]
const BASE_CHOICES := [-1.0, 0.0, 0.02, 0.04, 0.06, 0.08, 0.1, 0.12]


func _ready() -> void:
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.position = Vector2(12, 12)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.92)
	bg.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	_label(box, "YOUR LOOK   (V or Esc closes; drag the view to turn)")
	var outer := box
	tabs = TabContainer.new()
	tabs.custom_minimum_size = Vector2(420, 520)
	tabs.tab_changed.connect(func(i: int): face_view = (i == 1))
	outer.add_child(tabs)
	box = _tab_page("Parts")

	_label(box, "Start from")
	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for model in Parts.preset_order_loaded():
		_button(grid, str(model).replace("_", " "), func(): _use_preset(model))

	_build_import(box)
	box.add_child(HSeparator.new())
	for slot in Parts.SLOTS:
		var row := HBoxContainer.new()
		box.add_child(row)
		var l := _label(row, Parts.SLOT_NAMES[slot])
		l.custom_minimum_size = Vector2(110, 0)
		var list := OptionButton.new()
		list.focus_mode = Control.FOCUS_NONE
		list.custom_minimum_size = Vector2(210, 0)
		list.fit_to_longest_item = false
		list.add_item("(none)")
		list.set_item_metadata(0, "")
		for id in Parts.parts_for(slot):
			list.add_item(Parts.parts[id]["label"])
			list.set_item_metadata(list.item_count - 1, id)
		list.item_selected.connect(func(i: int): _set_part(slot, str(list.get_item_metadata(i))))
		row.add_child(list)
		part_lists[slot] = list
		var cb := ColorPickerButton.new()
		cb.custom_minimum_size = Vector2(36, 0)
		cb.focus_mode = Control.FOCUS_NONE
		cb.edit_alpha = false
		cb.tooltip_text = "Colour (white = as made)"
		cb.color_changed.connect(func(c: Color): _set_tint(slot, c))
		row.add_child(cb)
		color_buttons[slot] = cb
		var reset := _button(row, "x", func(): _set_tint(slot, Color.WHITE, true))
		reset.tooltip_text = "Original colours"

	_build_face_tab(_tab_page("Face"))

	box = _tab_page("Body")
	size_slider = _slider(box, "Size", Parts.MIN_SIZE, Parts.MAX_SIZE, func(v: float): _set_num("size", v))
	width_slider = _slider(box, "Build (slim - stocky)", Parts.MIN_WIDTH, Parts.MAX_WIDTH, func(v: float): _set_num("width", v))
	height_slider = _slider(box, "Height (50 = normal)", 1, 100, func(v: float):
		if not _updating:
			look["height"] = int(v)
			changed.emit(look.duplicate(true)))
	height_slider.step = 1
	height_slider.tooltip_text = "1 = half size, 50 = normal, 100 = double size. Everyone sees it."
	for k in Parts.SHAPES:
		var key: String = k
		shape_sliders[k] = _slider(box, Parts.SHAPES[k][0], Parts.SHAPES[k][1], Parts.SHAPES[k][2],
			func(v: float): _set_shape(key, v))
	_button(box, "Reset proportions", func():
		look["shape"] = {}
		_fill()
		changed.emit(look.duplicate(true)))

	box = outer
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Random", _randomize)
	_button(row, "Save", func():
		status.text = "Saving ..."
		saved.emit(look.duplicate(true)))
	_button(row, "Cancel", func(): cancelled.emit())
	status = _label(box, "Hands here are just looks; attacks use your sheet's weapon.")
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(360, 0)
	panel.visible = false
	if panels != null:
		panels.register(panel, "player.look", "Character editor", box, false)


func is_open() -> bool:
	return panel.visible


func open(current: Dictionary) -> void:
	look = Parts.clean(current)
	_fill()
	status.text = "Hands here are just looks; attacks use your sheet's weapon."
	panel.visible = true


func close() -> void:
	panel.visible = false


func set_status(text: String) -> void:
	status.text = text


func _use_preset(model: String) -> void:
	look = Parts.preset(model)   # (an imported model is dropped too)
	_fill()
	changed.emit(look.duplicate(true))


func _set_part(slot: String, id: String) -> void:
	if _updating:
		return
	look["parts"][slot] = id
	changed.emit(look.duplicate(true))


func _set_tint(slot: String, c: Color, refill := false) -> void:
	if _updating:
		return
	if c.is_equal_approx(Color.WHITE):
		look["tint"].erase(slot)
	else:
		look["tint"][slot] = c.to_html(false)
	if refill:
		_fill()
	changed.emit(look.duplicate(true))


func _set_shape(key: String, v: float) -> void:
	if _updating:
		return
	look["shape"][key] = snappedf(v, 0.01)
	changed.emit(look.duplicate(true))


# A face setting changes; the custom head goes on if it wasn't.
func _set_face(key: String, v) -> void:
	if _updating:
		return
	look["face"][key] = v
	if look["parts"].get("head", "") != Parts.CUSTOM_HEAD:
		_use_custom_head()
		_fill()
	changed.emit(look.duplicate(true))


func _build_face_tab(box: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Use a custom face", func():
		_use_custom_head()
		_fill()
		changed.emit(look.duplicate(true)))
	_button(row, "Random face", _random_face)
	_label(box, "Any change here puts the custom face on.")
	for k in Face.COLORS:
		var key: String = k
		var r := HBoxContainer.new()
		box.add_child(r)
		_label(r, Face.COLORS[k][0]).custom_minimum_size = Vector2(160, 0)
		var cb := ColorPickerButton.new()
		cb.custom_minimum_size = Vector2(60, 26)
		cb.focus_mode = Control.FOCUS_NONE
		cb.edit_alpha = false
		cb.color_changed.connect(func(c: Color): _set_face(key, c.to_html(false)))
		r.add_child(cb)
		face_controls[k] = cb
	# Each style, then the sliders that belong to it.
	var groups := [
		["hair_style", ["hair_len"]], ["beard_style", ["beard_len"]],
		["eye_style", ["eye_size", "eye_gap", "eye_y", "eye_tilt"]], ["brow_style", ["brow_y"]],
		["nose_style", ["nose_size", "nose_y"]], ["mouth_style", ["mouth_w", "mouth_y"]],
		["ear_style", ["ear_size"]], ["horns", ["horn_size"]], ["tusks", []],
		["", ["head_w", "head_h", "jaw", "chin", "cheeks"]],
	]
	for g in groups:
		box.add_child(HSeparator.new())
		if g[0] != "":
			var key: String = g[0]
			var r := HBoxContainer.new()
			box.add_child(r)
			_label(r, Face.STYLE_LABELS[key]).custom_minimum_size = Vector2(160, 0)
			var ob := OptionButton.new()
			ob.focus_mode = Control.FOCUS_NONE
			for st in Face.STYLES[key]:
				ob.add_item(str(st).capitalize())
			ob.item_selected.connect(func(i: int): _set_face(key, Face.STYLES[key][i]))
			r.add_child(ob)
			face_controls[key] = ob
		for n in g[1]:
			var key: String = n
			face_controls[n] = _slider(box, Face.NUMBERS[n][0], Face.NUMBERS[n][1], Face.NUMBERS[n][2],
				func(v: float): _set_face(key, snappedf(v, 0.01)))


# Puts the custom head on. A helmet that hides the face comes off (it can go
# back on in the Parts tab).
func _use_custom_head() -> void:
	if look["parts"].get("head", "") == Parts.CUSTOM_HEAD:
		return
	look["parts"]["head"] = Parts.CUSTOM_HEAD
	if str(look["parts"].get("hat", "")).contains("Helmet"):
		look["parts"]["hat"] = ""


func _random_face() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var f := Face.defaults()
	for k in Face.STYLES:
		var opts: Array = Face.STYLES[k]
		# Horns and tusks now and then; everything else freely.
		if (k == "horns" or k == "tusks") and rng.randf() < 0.7:
			continue
		f[k] = opts[rng.randi() % opts.size()]
	for k in Face.NUMBERS:
		f[k] = snappedf(lerpf(Face.NUMBERS[k][1], Face.NUMBERS[k][2], clampf(rng.randfn(0.5, 0.18), 0.0, 1.0)), 0.01)
	var skins := ["f2d0b0", "e8b48c", "c68e62", "8d5a3b", "5c3a24", "6a9a50", "c04040", "8a9ab0"]
	var hairs := ["1a1a1a", "3a2414", "5a3a22", "8a5a2a", "c08040", "e0d070", "dddddd", "a03020"]
	f["skin"] = skins[rng.randi() % (skins.size() if rng.randf() < 0.2 else 5)]
	f["hair_color"] = hairs[rng.randi() % hairs.size()]
	f["eye_color"] = Color.from_hsv(rng.randf(), 0.6, 0.7).to_html(false)
	look["face"] = f
	_use_custom_head()
	_fill()
	changed.emit(look.duplicate(true))


func _tab_page(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var b := VBoxContainer.new()
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_constant_override("separation", 5)
	scroll.add_child(b)
	return b


func _set_num(key: String, v: float) -> void:
	if _updating:
		return
	look[key] = snappedf(v, 0.01)
	changed.emit(look.duplicate(true))


# Any mix of parts, the odd colour, a random size.
func _randomize() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var keep_height = look.get("height", 50)
	look = Parts.clean({})
	look["height"] = keep_height
	for slot in Parts.SLOTS:
		var ids: Array = Parts.parts_for(slot)
		var optional: bool = slot in ["hat", "back", "left"]
		if ids.is_empty() or (optional and rng.randf() < 0.35):
			look["parts"][slot] = ""
		else:
			look["parts"][slot] = ids[rng.randi() % ids.size()]
		if rng.randf() < 0.25:
			look["tint"][slot] = Color.from_hsv(rng.randf(), 0.45, 1.0).to_html(false)
	for k in Parts.SHAPES:
		if rng.randf() < 0.4:
			look["shape"][k] = snappedf(rng.randf_range(0.85, 1.2), 0.01)
	look["size"] = snappedf(rng.randf_range(0.85, 1.15), 0.01)
	look["width"] = snappedf(rng.randf_range(0.9, 1.1), 0.01)
	if look["parts"]["head"] == Parts.CUSTOM_HEAD:
		_random_face()  # also fills the controls and shows it
		return
	_fill()
	changed.emit(look.duplicate(true))


# ---------------- Imported 3D model ----------------

func _build_import(box: VBoxContainer) -> void:
	box.add_child(HSeparator.new())
	_label(box, "Your own 3D model (T-pose or A-pose: .glb .gltf .vrm .fbx .obj .stl)")
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Import 3D model...", func():
		if models == null:
			return
		import_dialog.popup_centered_ratio(0.7))
	import_redo = _button(row, "Redo", func(): _start_import(_import_path))
	import_redo.tooltip_text = "Import the same file again with the settings below"
	import_clear = _button(row, "Use parts", func():
		look.erase("model")
		_fill()
		changed.emit(look.duplicate(true)))
	import_clear.tooltip_text = "Go back to the ready-made parts"
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Up")
	import_up = _choice(row, ["Auto", "Y", "Z"])
	_label(row, "Turn")
	import_turn = _choice(row, ["Auto", "0", "90", "180", "270"])
	_label(row, "Base")
	import_base = _choice(row, ["Auto", "None", "2%", "4%", "6%", "8%", "10%", "12%"])
	import_base.tooltip_text = "How much to cut off the bottom (a miniature's base)"
	import_info = _label(box, "Or drop a model file on the window.")
	import_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	import_info.custom_minimum_size = Vector2(380, 0)
	import_dialog = FileDialog.new()
	import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	import_dialog.access = FileDialog.ACCESS_FILESYSTEM
	import_dialog.use_native_dialog = true
	import_dialog.title = "Choose a 3D character model"
	import_dialog.filters = PackedStringArray(["*.glb, *.gltf, *.vrm, *.fbx, *.obj, *.stl ; 3D models"])
	import_dialog.file_selected.connect(_start_import)
	add_child(import_dialog)
	get_window().files_dropped.connect(func(files: PackedStringArray):
		if is_open() and not files.is_empty() and AutoRigRef.can_load(files[0]):
			_start_import(files[0]))


func _choice(parent: Node, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	for it in items:
		o.add_item(str(it))
	parent.add_child(o)
	return o


func _start_import(path: String) -> void:
	if models == null or path == "":
		return
	if models.busy():
		import_info.text = "Still working on the last one ..."
		return
	_import_path = path
	var opts := {"up": UP_CHOICES[import_up.selected], "turn": TURN_CHOICES[import_turn.selected],
		"base": BASE_CHOICES[import_base.selected]}
	if models.import_file(path, opts):
		import_info.text = "Rigging %s ... (big files take a while)" % path.get_file()


func on_import_done(r: Dictionary) -> void:
	if not r.get("ok", false):
		import_info.text = "Couldn't use that model: " + str(r.get("error", "unknown error"))
		return
	look["model"] = r["id"]
	var info: Dictionary = r.get("info", {})
	var lines := ["%s: %d triangles, %.1f MB to share." % [info.get("file", "Model"), info.get("triangles", 0), info.get("bytes", 0) / 1048576.0]]
	lines.append("Stood up on %s, turned %s, base cut %d%%." % [str(info.get("up", "y")).to_upper(), str(info.get("turn", 0)), int(round(float(info.get("base", 0.0)) * 100.0))])
	for w in info.get("warnings", []):
		lines.append(str(w))
	lines.append("Wrong way round or lying down? Change Up/Turn and press Redo. Save shares it with everyone.")
	import_info.text = "\n".join(lines)
	_fill()
	changed.emit(look.duplicate(true))


# Shows the look in the controls.
func _fill() -> void:
	_updating = true
	var has_model := str(look.get("model", "")) != ""
	if import_clear != null:
		import_clear.disabled = not has_model
		import_redo.disabled = _import_path == ""
	for slot in Parts.SLOTS:
		var list: OptionButton = part_lists[slot]
		list.disabled = has_model and Parts.BODY_SLOTS.has(slot)
		var want := Parts.canonical(str(look["parts"].get(slot, "")))
		list.select(0)
		for i in list.item_count:
			if str(list.get_item_metadata(i)) == want:
				list.select(i)
		var t = look["tint"].get(slot, "")
		(color_buttons[slot] as ColorPickerButton).color = Color.html(t) if str(t) != "" else Color.WHITE
	size_slider.value = float(look["size"])
	width_slider.value = float(look["width"])
	height_slider.value = float(look.get("height", 50))
	for k in shape_sliders:
		(shape_sliders[k] as HSlider).value = float(look["shape"].get(k, 1.0))
	var f: Dictionary = look["face"]
	for k in face_controls:
		var c = face_controls[k]
		if c is OptionButton:
			c.select(maxi(Face.STYLES[k].find(f[k]), 0))
		elif c is HSlider:
			c.value = float(f[k])
		elif c is ColorPickerButton:
			c.color = Color.html(f[k])
	_updating = false


func _slider(parent: Node, text: String, lo: float, hi: float, on_change: Callable) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := _label(row, text)
	l.custom_minimum_size = Vector2(160, 0)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.01
	s.focus_mode = Control.FOCUS_NONE
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(on_change)
	row.add_child(s)
	return s


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b
