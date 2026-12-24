extends VBoxContainer
# The first choice about how somebody looks: a 3D model, a flat picture or any object. The
# same buttons with the same names in the character editor (look_editor.gd), the Creature
# tool (dm_content.gd) and New creature (dm_npc.gd). Below them which object, or which picture.

const ObjectFigure := preload("res://object_figure.gd")
const ObjectPicker := preload("res://object_picker.gd")
const PicturePicker := preload("res://picture_picker.gd")
const Pictures := preload("res://pictures.gd")
const MODEL := "model"
const FLAT := "flat"
const OBJECT := "object"
const KINDS := [
	[MODEL, "3D model", "A figure with arms and legs."],
	[FLAT, "Flat picture", "One picture, always facing whoever looks: the avatar from Foundry, or any picture from your computer."],
	[OBJECT, "Object", "Any object or animal of the Library, or a 3D file of your own. It walks, attacks, gets hit and dies like the others."],
]

signal changed                 # another kind, object or picture was clicked

var kind := MODEL
var object := ""               # which object, once there is one ("" = none chosen yet)
var picture := ""              # which picture, as a path in Foundry's data folder ("" = the Foundry avatar)
var avatar := ""               # where that avatar is, if known
var _buttons := {}
var _row: HBoxContainer
var _choose: Button
var _picker: ObjectPicker
var _pictures: PicturePicker
var _upload: Button
var _status: Label


func _init() -> void:
	add_theme_constant_override("separation", 5)
	var row := HBoxContainer.new()
	add_child(row)
	var group := ButtonGroup.new()
	for k in KINDS:
		var b := Button.new()
		b.text = k[1]
		b.tooltip_text = k[2]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for state in ["pressed", "hover_pressed"]:
			var on := StyleBoxFlat.new()
			on.bg_color = Color(0.2, 0.4, 0.68)
			on.set_corner_radius_all(3)
			on.set_content_margin_all(5)
			b.add_theme_stylebox_override(state, on)
		b.pressed.connect(_on_kind.bind(k[0]))
		row.add_child(b)
		_buttons[k[0]] = b
	_row = HBoxContainer.new()
	add_child(_row)
	var l := Label.new()
	l.text = "Which one"
	_row.add_child(l)
	_choose = Button.new()
	_choose.focus_mode = Control.FOCUS_NONE
	_choose.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_choose.clip_text = true
	_choose.pressed.connect(ask)
	_row.add_child(_choose)
	_upload = Button.new()
	_upload.text = "Upload..."
	_upload.focus_mode = Control.FOCUS_NONE
	_upload.tooltip_text = "Sends a picture from this computer (png, jpg, webp, bmp, svg). Everyone sees it, and it stays in your list. One with a see-through background looks best."
	_upload.pressed.connect(func(): upload())
	_row.add_child(_upload)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.visible = false
	add_child(_status)
	_picker = ObjectPicker.new()
	add_child(_picker)
	_pictures = PicturePicker.new()
	add_child(_pictures)
	show_choice(MODEL, "")


# Shows this choice, without telling anybody.
func show_choice(k: String, obj: String, pic := "") -> void:
	kind = k
	object = obj
	picture = pic
	for b in _buttons:
		(_buttons[b] as Button).set_pressed_no_signal(b == k)  # (this way the group doesn't let go of the other)
	_row.visible = k != MODEL
	_upload.visible = k == FLAT
	if k == FLAT:
		_choose.text = PicturePicker.NO_PICTURE if pic == "" else Pictures.label(pic)
		_choose.tooltip_text = "Opens the pictures to choose from: the avatar from Foundry, and those sent from a computer."
	else:
		_status.visible = false
		_choose.text = ObjectFigure.label(obj) if obj != "" else "Choose..."
		_choose.tooltip_text = "Opens the list of all objects. Wrong size, or facing the wrong way? The character editor has that under Size & shape; the next ones start out the same."


# Object is chosen, but not yet which.
func missing() -> bool:
	return kind == OBJECT and object == ""


# The window with all objects, or with the pictures.
func ask() -> void:
	if kind == FLAT:
		_pictures.open(_choose, picture, avatar, _use_picture)
		return
	_picker.open(_choose, object, func(id: String):
		show_choice(OBJECT, id, picture)
		changed.emit())


func _on_kind(k: String) -> void:
	show_choice(k, object, picture)
	changed.emit()
	if missing():
		ask.call_deferred()  # (its button has a place only now)


func _use_picture(path: String) -> void:
	show_choice(FLAT, object, path)
	changed.emit()


# Sends a picture from this computer (file "" = asks which) and uses it.
func upload(file := "") -> void:
	var all = Pictures.instance
	if all == null:
		return
	if not all.status.is_connected(_show_status):
		all.status.connect(_show_status)
	all.upload(_use_picture, file)


func _show_status(text: String) -> void:
	_status.text = text
	_status.visible = text != "" and kind == FLAT
