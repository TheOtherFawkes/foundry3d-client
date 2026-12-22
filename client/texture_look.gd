extends VBoxContainer
# One texture and how it lies: its picture and name, scale, quarter turns and tint.
# The Surfaces tool's brush is one; the looks of new walls, floors and objects are
# picked in LookPicker below (dm_mode.gd _look_button).

const Textures := preload("res://textures.gd")

signal changed

var dm                         # dm_mode.gd
var id := ""                   # texture id, "" = none
var none_name := ""            # what "" is called here
var _icon: TextureRect
var _name: Label
var _scale: SpinBox
var _turn: Button
var _tint: ColorPickerButton
var _turns := 0
var _syncing := false


# upload: what is told that a picture was asked for from this computer (none: no button for it, the Library has one).
func setup(owner_dm, none: String, none_button: String, none_tip: String, upload: Callable) -> void:
	dm = owner_dm
	none_name = none
	add_theme_constant_override("separation", 5)
	var row: Container = HBoxContainer.new()
	add_child(row)
	_icon = TextureRect.new()
	_icon.custom_minimum_size = Vector2(48, 48)
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(_icon)
	_name = dm._label(row, "")
	_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row = HFlowContainer.new()
	add_child(row)
	if upload.is_valid():
		dm._button(row, "From my computer...", upload).tooltip_text = \
			"Copies a picture into Foundry's folder foundry3d-textures and picks it.\nFiles put in that folder by hand show in the list each time you enter Scene mode."
	dm._button(row, none_button, func(): use("")).tooltip_text = none_tip
	row = HFlowContainer.new()
	add_child(row)
	dm._label(row, "Scale")
	_scale = SpinBox.new()
	_scale.min_value = 0.01
	_scale.allow_greater = true
	_scale.step = 0.01
	_scale.custom_arrow_step = 0.25
	_scale.value = 1.0
	_scale.tooltip_text = "How many squares one copy of the picture covers."
	_scale.get_line_edit().focus_mode = Control.FOCUS_CLICK
	_scale.value_changed.connect(func(_v): _tell())
	row.add_child(_scale)
	_turn = dm._button(row, "Rotate 0°", func():
		_turns = (_turns + 1) % 4
		_show()
		_tell())
	_turn.tooltip_text = "Turns the picture a quarter."
	_tint = ColorPickerButton.new()
	_tint.color = Color.WHITE
	_tint.edit_alpha = false
	_tint.custom_minimum_size = Vector2(40, 24)
	_tint.tooltip_text = "Tint: colours the picture. White = unchanged."
	_tint.color_changed.connect(func(_c): _tell())
	row.add_child(_tint)
	_show()


func use(new_id: String) -> void:
	id = new_id
	if id != "":
		dm.view.tex.get_texture(id)  # the host's own files are fetched when used
	_show()
	_tell()


func spec() -> Dictionary:
	if id == "":
		return {}
	return {"t": id, "s": snappedf(_scale.value, 0.01), "r": _turns, "c": _tint.color.to_html(false)}


func set_spec(s: Dictionary) -> void:
	_syncing = true
	use(str(s.get("t", "")))
	if id != "":
		_scale.value = float(s.get("s", 1.0))
		_turns = int(s.get("r", 0))
		_tint.color = Color.html(str(s.get("c", "ffffff")))
		_show()
	_syncing = false
	_tell()


func icon_ready(of: String) -> void:
	if of == id:
		_show()


func _show() -> void:
	_name.text = Textures.label(id) if id != "" else none_name
	_icon.texture = dm._tex_icon(id) if id != "" else null
	_turn.text = "Rotate %d°" % (_turns * 90)


func _tell() -> void:
	if not _syncing:
		changed.emit()
