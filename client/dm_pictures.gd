extends Node
# The Pictures tool (Scene mode): a picture from the Library or this computer as scenery: standing
# up, or lying flat as a piece of floor or ceiling; and wide strips of trees, hills, mountains and
# clouds that look far away. A placed one is an object (picture_piece.gd); the shared placing code
# is dm_mode.gd's. Also its fields in Selection.

const Pic := preload("res://picture_piece.gd")
const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")

# [name, picture, height in metres, fog on it in %]: always visible; the further away it is
# meant to be, the taller and paler.
const FAR := [
	["Trees", "file:backdrops/Trees.png", 12.0, 15.0],
	["Hills", "file:backdrops/Hills.png", 18.0, 35.0],
	["Mountains", "file:backdrops/Mountains.png", 45.0, 55.0],
	["Clouds", "file:backdrops/Clouds.png", 25.0, 30.0]]

var dm
var picture := ""
var icon: TextureRect
var name_label: Label
var height: SpinBox
var wide: Label
var lies: OptionButton
var repeat: SpinBox
var bend: SpinBox
var face: CheckBox
var tint: ColorPickerButton
var always: CheckBox
var fog: SpinBox
var fog_row: Control


func setup(owner_dm) -> void:
	dm = owner_dm
	dm.view.tex.texture_loaded.connect(func(id: String):
		if id == picture:
			_changed())


func build(box: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	box.add_child(head)
	icon = TextureRect.new()
	icon.custom_minimum_size = Vector2(48, 48)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	head.add_child(icon)
	name_label = dm._label(head, "Pick a picture in the Library, or a far view below.")
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := HFlowContainer.new()
	box.add_child(row)
	dm._label(row, "Far view")
	for f in FAR:
		dm._button(row, f[0], _use_far.bind(f)).tooltip_text = "A wide strip of %s that players always see, paler the further away it is meant to be.\nEverything about it can be changed below before you place it." % str(f[0]).to_lower() + ("\nFree place lifts them into the sky." if f[0] == "Clouds" else "")
	row = HFlowContainer.new()
	box.add_child(row)
	height = _spin(row, "Height (m)", 3.0, 0.5, "How tall the picture is, in metres. Its width follows from the picture. Shift+wheel over the map does the same.")
	wide = dm._label(row, "")
	row = HFlowContainer.new()
	box.add_child(row)
	dm._label(row, "Place")
	lies = OptionButton.new()
	lies.focus_mode = Control.FOCUS_NONE
	lies.add_item("Upright")
	lies.add_item("Lying flat")
	lies.tooltip_text = "Upright: it stands on the ground facing you, or hangs flat on the wall you click.\nLying flat: a piece of floor, or with Free place a ceiling at the height you set."
	row.add_child(lies)
	dm._free_button(row, "Off: new pictures lock to the surface under the mouse. On: they float at a height you set ({place_down} / {place_up}). {free_place} switches.")
	row = HFlowContainer.new()
	box.add_child(row)
	repeat = _spin(row, "Repeat", 1.0, 1.0, "The picture so many times side by side.")
	bend = _spin(row, "Bend (°)", 0.0, 15.0, "Bends it like a piece of a ring, the ends towards you: 180 = half around the scene. Below 0 bends them away.")
	bend.min_value = -350
	bend.max_value = 350
	bend.allow_greater = false
	bend.value = 0
	face = CheckBox.new()
	face.text = "Turns to whoever looks"
	face.tooltip_text = "It always shows its front, to every player. Good for a single tree or statue."
	face.focus_mode = Control.FOCUS_NONE
	face.toggled.connect(func(_on): _changed())
	box.add_child(face)
	row = HFlowContainer.new()
	box.add_child(row)
	always = CheckBox.new()
	always.text = "Always visible"
	always.tooltip_text = "Players see it however far away it is: draw distance and fog don't hide it."
	always.focus_mode = Control.FOCUS_NONE
	always.toggled.connect(func(_on): _changed())
	row.add_child(always)
	fog_row = HBoxContainer.new()
	row.add_child(fog_row)
	fog = _spin(fog_row, "Fog on it (%)", 0.0, 5.0, preload("res://dm_builder.gd").FAR_FOG_TIP)
	fog.min_value = 0
	fog.max_value = 100
	fog.allow_greater = false
	fog.value = 0
	row = HFlowContainer.new()
	box.add_child(row)
	dm._label(row, "Tint")
	tint = ColorPickerButton.new()
	tint.color = Color.WHITE
	tint.edit_alpha = false
	tint.custom_minimum_size = Vector2(40, 24)
	tint.tooltip_text = "Colours the picture. White = unchanged."
	row.add_child(tint)
	_changed()


func _spin(parent: Node, title: String, v: float, arrow: float, tip: String) -> SpinBox:
	dm._label(parent, title)
	var s := SpinBox.new()
	s.min_value = 0.01
	s.step = 0.01
	s.allow_greater = true
	s.custom_arrow_step = arrow
	s.value = v
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(_v): _changed())
	parent.add_child(s)
	return s


func _changed() -> void:
	if tint == null:
		return  # (still being built)
	fog_row.visible = always.button_pressed
	bend.editable = not face.button_pressed
	wide.text = "%s m wide" % String.num(height.value * Pic.aspect(picture) * repeat.value, 1) if picture != "" else ""


# A picture was clicked in the Library or came from this computer: the next one placed.
func use(id: String) -> void:
	picture = id
	name_label.text = Textures.label(id)
	icon.texture = dm._tex_icon(id)
	_changed()
	if dm.edit_mode and dm.tool != "pictures":
		dm._set_tool("pictures")


func _use_far(f: Array) -> void:
	use(f[1])
	height.value = f[2]
	fog.value = f[3]
	bend.value = 0.0
	repeat.value = 1.0
	lies.select(0)
	face.button_pressed = false
	always.button_pressed = true
	dm.library.set_current(picture, "texture")
	_changed()


func icon_ready(id: String) -> void:
	if id == picture and icon != null:
		icon.texture = dm._tex_icon(id)


# The object kind of the next one, "" = none picked yet.
func kind() -> String:
	return "" if picture == "" else Pic.code({"t": picture, "n": repeat.value, "bend": bend.value, "face": face.button_pressed, "c": tint.color.to_html(false)})


# Its size as an object (squares high).
func size() -> float:
	return height.value / Models.SQUARE


func resize(k: float) -> void:
	height.value = maxf(height.value * k, 0.01)


func flat() -> bool:
	return lies.selected == 1 and not face.button_pressed


# Which side of it touches a surface that faces n.
func mount(n: Vector3) -> String:
	return "back" if flat() or absf(n.y) <= 0.5 else ("base" if n.y > 0.0 else "top")


# The turn that makes it face the GM's camera, to a quarter turn.
func facing() -> float:
	return PI + snappedf(dm.cam_yaw, PI / 2.0)


func dress(id: int) -> void:
	if always.button_pressed:
		dm.view.set_prop_far(id, true, fog.value / 100.0)


# ---------------- Selection ----------------

# Fields of a placed one, in place of an object's texture fields.
func fields(p, add: Callable, o: Callable) -> void:
	var now := func() -> Dictionary: return Pic.parse(str(o.call().get("kind", "pic:1,0,-,ffffff|")))
	var ids: Array = Textures.BUILT_IN.keys() + Textures.library_ids()
	for f in dm.tex_files:
		if f is String and Textures.is_valid_file(f):
			ids.append("file:" + f)
	if not now.call()["t"] in ids:
		ids.append(now.call()["t"])
	var titles := PackedStringArray()
	for k in ids.size():
		titles.append("%s:%d" % [Textures.label(ids[k]).replace(",", " ").replace(":", " "), k])
	p.set_meta("textures", ids)
	add.call("Picture", TYPE_INT, "pt", func(): return maxi(0, ids.find(now.call()["t"])), "The picture it shows. Your own: Library > From my computer.", PROPERTY_HINT_ENUM, ",".join(titles))
	add.call("Repeat", TYPE_FLOAT, "pn", func(): return now.call()["n"], "The picture so many times side by side.")
	add.call("Bend (°)", TYPE_FLOAT, "pbend", func(): return now.call()["bend"], "Bends it like a piece of a ring.", PROPERTY_HINT_RANGE, "-350,350,0.1")
	add.call("Turns to viewer", TYPE_BOOL, "pface", func(): return now.call()["face"], "It always shows its front, to every player.")
	add.call("Tint", TYPE_COLOR, "pc", func(): return Color.html(now.call()["c"]), "Colours the picture. White = unchanged.", PROPERTY_HINT_COLOR_NO_ALPHA)


# One of those fields was changed.
func set_field(id: int, key: String, v, ids: Array) -> void:
	var d := Pic.parse(str(dm.view.props[id]["kind"]))
	match key:
		"pt": d["t"] = ids[int(v)] if int(v) < ids.size() else d["t"]
		"pn": d["n"] = maxf(float(v), 0.01)
		"pbend": d["bend"] = float(v)
		"pface": d["face"] = bool(v)
		"pc": d["c"] = (v as Color).to_html(false)
	dm.view.set_picture(id, d)
