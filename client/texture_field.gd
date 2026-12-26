extends PropertyHandler
# A texture, picture or sky in the Selection window: a button with its picture and name.
# A click opens the picture browser (dm_mode.gd browse). A field is one of these when its
# type is String and its hint text "texture:<what "" is called>"; no name = there is always one.

const Textures := preload("res://textures.gd")
const KIND := "texture:"

static var dm                  # the GM layer: it has the small pictures and the browser

var _button := Button.new()
var _id := ""


static func declare(gm) -> void:
	if dm == null:
		PropertyHandler.declare_property(func(_o, p): return p.type == TYPE_STRING and str(p.hint_string).begins_with(KIND),
				func(o, p, setter, getter): return load("res://texture_field.gd").new(o, p, setter, getter))
	dm = gm


func _init(object: Object, property: Dictionary, setter: Callable, getter: Callable) -> void:
	super(object, property, setter, getter)
	_button.clip_text = true
	_button.expand_icon = true
	_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_button.tooltip_text = get_property_description(object, property.name)
	create_flow_container(property.name, _button)
	_button.custom_minimum_size.y = 28
	_button.pressed.connect(func(): dm.browse("texture", str(property.name), str(get_value()), setter, _none()))
	_show(str(get_value()))


func _none() -> String:
	return get_hint_string().substr(KIND.length())


func _show(id: String) -> void:
	_id = id
	_button.text = Textures.label(id) if id != "" else _none()
	_button.icon = dm._tex_icon(id) if id != "" else null


func refresh() -> void:
	var id := str(get_value())
	# (a picture that isn't read yet comes a little later)
	if id != _id or (id != "" and _button.icon == null and Engine.get_process_frames() % 20 == 0):
		_show(id)
