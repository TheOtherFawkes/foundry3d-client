extends HBoxContainer
# How heavy an item counts when it is thrown, for the GM: in the Item tool's settings and in Selection of a laid item.
# It counts for every item of that name (message item-weight, rules bot).

const SIZES := [["", ""], ["light", "Light"], ["medium", "Medium"], ["heavy", "Heavy"], ["none", "Can't be thrown"], ["ask", "Ask me"]]

var send: Callable             # to the rules bot
var item := {}                 # as in item_light_box.gd
var _name := ""
var _pick: OptionButton


func _ready() -> void:
	visible = false
	var l := Label.new()
	l.text = "Thrown as"
	add_child(l)
	_pick = OptionButton.new()
	_pick.focus_mode = Control.FOCUS_NONE
	_pick.clip_text = true
	_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pick.tooltip_text = "How heavy it counts when somebody throws it: that decides how far it goes (Settings > Gameplay). Counts for every item of this name. Ask me: you are asked when a player wants to throw it, and the answer is kept."
	for s in SIZES:
		_pick.add_item(s[1])
	_pick.item_selected.connect(func(i: int): send.call({"type": "item-weight-set", "item": item, "size": SIZES[i][0]}))
	add_child(_pick)


func show_item(which: Dictionary) -> void:
	if which == item:
		return
	item = which.duplicate()
	_name = ""
	visible = false
	if not item.is_empty() and send.is_valid():
		send.call({"type": "item-weight-get", "item": item})


func on_message(msg: Dictionary) -> void:
	if item.is_empty() or msg.get("item") != item and str(msg.get("name", "")) != _name:
		return
	_name = str(msg.get("name", ""))
	visible = true
	if msg.has("usual"):
		for i in SIZES.size():
			if SIZES[i][0] == str(msg.get("usual", "")):
				_pick.set_item_text(0, "By its weight: " + SIZES[i][1])
	for i in SIZES.size():
		if SIZES[i][0] == str(msg.get("set", "")):
			_pick.select(i)
