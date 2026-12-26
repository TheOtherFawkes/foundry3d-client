extends VBoxContainer
# What an item looks like in the world and how it moves there, for the GM: in the Item tool's settings (for the next one
# laid) and in Selection of a laid item (for that one). "Set as default" makes it count for every item of that name,
# wherever it lies and whoever puts it down (messages item-look-get, item-look-set, item-look; rules bot).

const Moves := preload("res://item_moves.gd")
const ObjectFigure := preload("res://object_figure.gd")

signal changed                 # by hand, for this item only

var send: Callable             # to the rules bot
var browse: Callable           # opens the pictures of all objects (dm_mode.gd browse)
var item := {}                 # {ref: {src, id}} or {laid: id, scene}; {} = none, or silver
var look := "chest"            # an object's kind
var act := ""
var own := false               # not as all of its name

var _button: Button
var _acts: OptionButton
var _default: Button
var _usual: Button
var _kind := "?"               # whose animations are listed


func _ready() -> void:
	var line := HBoxContainer.new()
	add_child(line)
	_label(line, "Looks like")
	_button = Button.new()
	_button.focus_mode = Control.FOCUS_NONE
	_button.clip_text = true
	_button.custom_minimum_size = Vector2(134, 0)
	_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button.tooltip_text = "What stands in the world for this item: opens all objects as pictures."
	_button.set_meta("id", "looks_like")  # (its text changes)
	_button.pressed.connect(func(): browse.call("object", "The item looks like", look, func(kind: String): _pick(kind, act)))
	line.add_child(_button)
	line = HBoxContainer.new()
	add_child(line)
	_label(line, "Animation")
	_acts = OptionButton.new()
	_acts.focus_mode = Control.FOCUS_NONE
	_acts.clip_text = true
	_acts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_acts.tooltip_text = "What it does while it lies in the world, over and over. Models with animations of their own list them at the end."
	_acts.item_selected.connect(func(i: int): _pick(look, str(_acts.get_item_metadata(i))))
	line.add_child(_acts)
	line = HBoxContainer.new()
	add_child(line)
	_default = Button.new()
	_default.focus_mode = Control.FOCUS_NONE
	_default.text = "Set as default"
	_default.tooltip_text = "Every item of this name looks and moves like this from now on, those already lying somewhere too, and those that players put down."
	_default.pressed.connect(func(): send.call({"type": "item-look-set", "item": item, "look": look, "act": act}))
	line.add_child(_default)
	_usual = Button.new()
	_usual.focus_mode = Control.FOCUS_NONE
	_usual.text = "Forget default"
	_usual.tooltip_text = "Items of this name look as usual again: the game picks a model by the name."
	_usual.pressed.connect(func(): send.call({"type": "item-look-set", "item": item, "usual": true}))
	line.add_child(_usual)
	_usual.visible = false
	_show()


func _label(line: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	line.add_child(l)


func _pick(kind: String, move: String) -> void:
	if kind != look:  # (another model has other animations)
		if move.begins_with("clip:"):
			move = ""
	look = kind
	act = move
	own = true
	_show()
	changed.emit()


func _show() -> void:
	_button.text = ObjectFigure.label(look)
	_default.visible = not item.is_empty()
	if _kind != look:
		_kind = look
		_acts.clear()
		for c in Moves.choices(look):
			_acts.add_item(c[1])
			_acts.set_item_metadata(_acts.item_count - 1, c[0])
	for i in _acts.item_count:
		if str(_acts.get_item_metadata(i)) == act:
			_acts.select(i)
			return
	_acts.select(0)


# Another item (or none). What is set for it comes from the rules bot.
func show_item(which: Dictionary) -> void:
	if which == item:
		return
	item = which.duplicate()
	own = false
	_usual.visible = false
	_show()
	if not item.is_empty() and send.is_valid():
		send.call({"type": "item-look-get", "item": item})


# As a laid item is shown now.
func set_look(kind: String, move: String) -> void:
	if kind != look or move != act:
		look = kind
		act = move
		_show()


func on_message(msg: Dictionary) -> void:
	if item.is_empty() or msg.get("item") != item:
		return
	_usual.visible = bool(msg.get("set", false))
	if own and not msg.has("saved"):
		return  # (chosen by hand while the answer was on its way)
	own = false
	set_look(str(msg.get("look", "chest")), str(msg.get("act", "")))
