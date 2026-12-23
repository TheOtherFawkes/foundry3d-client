extends VBoxContainer
# The first choice about how somebody looks: a 3D model, a flat picture or any object. The
# same buttons with the same names in the character editor (look_editor.gd), the Creature
# tool (dm_content.gd) and New creature (dm_npc.gd). Below them, for an object, which one.

const ObjectFigure := preload("res://object_figure.gd")
const ObjectPicker := preload("res://object_picker.gd")
const MODEL := "model"
const FLAT := "flat"
const OBJECT := "object"
const KINDS := [
	[MODEL, "3D model", "A figure with arms and legs."],
	[FLAT, "Flat picture", "Its avatar picture from Foundry, always facing whoever looks. Change the avatar there and it changes here."],
	[OBJECT, "Object", "Any object or animal of the Library, or a 3D file of your own. It walks, attacks, gets hit and dies like the others."],
]

signal changed                 # another kind or another object was clicked

var kind := MODEL
var object := ""               # which object, once there is one ("" = none chosen yet)
var _buttons := {}
var _row: HBoxContainer
var _choose: Button
var _picker: ObjectPicker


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
	_choose.tooltip_text = "Opens the list of all objects. Wrong size, or facing the wrong way? The character editor has that under Size & shape; the next ones start out the same."
	_choose.pressed.connect(ask)
	_row.add_child(_choose)
	_picker = ObjectPicker.new()
	add_child(_picker)
	show_choice(MODEL, "")


# Shows this choice, without telling anybody.
func show_choice(k: String, obj: String) -> void:
	kind = k
	object = obj
	(_buttons[k] as Button).set_pressed_no_signal(true)
	_row.visible = k == OBJECT
	_choose.text = ObjectFigure.label(obj) if obj != "" else "Choose..."


# Object is chosen, but not yet which.
func missing() -> bool:
	return kind == OBJECT and object == ""


# The window with all objects.
func ask() -> void:
	_picker.open(_choose, object, func(id: String):
		show_choice(OBJECT, id)
		changed.emit())


func _on_kind(k: String) -> void:
	show_choice(k, object)
	changed.emit()
	if missing():
		ask.call_deferred()  # (its button has a place only now)
