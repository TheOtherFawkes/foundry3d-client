extends VBoxContainer
# The light an item gives while somebody holds it, for the GM: in the Item tool's settings and in
# Selection of a laid item. It counts for every item of that name (message item-light, rules bot).

var send: Callable             # to the rules bot
var item := {}                 # whose light this is, for the rules bot: {ref: {src, id}} or {laid: id, scene}; {} = none
var _name := ""                # ... its name there

var _on: CheckBox
var _rows: Control
var _bright: SpinBox
var _dim: SpinBox
var _color: ColorPickerButton
var _light := {}               # as the rules bot told it
var _filling := false


func _ready() -> void:
	visible = false
	_on = CheckBox.new()
	_on.text = "Gives light when held"
	_on.focus_mode = Control.FOCUS_NONE
	_on.tooltip_text = "Whoever holds it lights up the place. Counts for every item of this name."
	_on.toggled.connect(func(_v): _change())
	add_child(_on)
	_rows = HFlowContainer.new()
	add_child(_rows)
	_bright = _metres("Bright", "Bright light up to this far from whoever holds it.")
	_dim = _metres("Dim", "From there the light is dim, and gone this far from whoever holds it.")
	_color = ColorPickerButton.new()
	_color.edit_alpha = false
	_color.custom_minimum_size = Vector2(44, 30)
	_color.tooltip_text = "The light's colour."
	_color.popup_closed.connect(_change)
	_rows.add_child(_color)


func _metres(text: String, tip: String) -> SpinBox:
	var pair := HBoxContainer.new()
	_rows.add_child(pair)
	var l := Label.new()
	l.text = text
	pair.add_child(l)
	var s := SpinBox.new()
	s.step = 0.05
	s.custom_arrow_step = 0.5
	s.allow_greater = true
	s.suffix = "m"
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(_v): _change())
	pair.add_child(s)
	return s


# Another item (or none). Its light comes from the rules bot.
func show_item(which: Dictionary) -> void:
	if which == item:
		return
	item = which.duplicate()
	_light = {}
	_name = ""
	visible = false
	if not item.is_empty() and send.is_valid():
		send.call({"type": "item-light-get", "item": item})


func on_message(msg: Dictionary) -> void:
	if item.is_empty() or msg.get("item") != item and str(msg.get("name", "")) != _name:
		return
	_name = str(msg.get("name", ""))
	_light = msg["light"] if msg.get("light") is Dictionary else {}
	visible = not _light.is_empty()
	if not visible:
		return
	_filling = true
	_on.button_pressed = bool(_light.get("on", false))
	_rows.visible = _on.button_pressed
	for s in [[_bright, "bright"], [_dim, "dim"]]:
		if not s[0].get_line_edit().has_focus():
			s[0].value = float(_light.get(s[1], 0.0))
	if not _color.get_popup().visible:
		_color.color = Color.html(str(_light.get("color", "ffa04a")))
	_filling = false


func _change() -> void:
	if _filling or item.is_empty():
		return
	_rows.visible = _on.button_pressed
	# (what was changed: a bright light that reaches further than the dim one takes that along, and the other way round)
	var bright := _bright.value
	var dim := _dim.value
	if dim < bright:
		if dim != float(_light.get("dim", 0.0)):
			bright = dim
		else:
			dim = bright
	var now := {"on": _on.button_pressed, "bright": bright, "dim": dim, "color": _color.color.to_html(false)}
	if now["on"] == _light.get("on") and is_equal_approx(bright, float(_light.get("bright", -1.0))) and is_equal_approx(dim, float(_light.get("dim", -1.0))) and now["color"] == _light.get("color"):
		return
	_light = now
	send.call({"type": "item-light-set", "item": item, "light": now})
