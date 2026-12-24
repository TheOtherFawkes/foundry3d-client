extends AcceptDialog
# "Looks of ...": what a kind of creature can look like (3D models, objects, flat pictures,
# any number), how often each comes up, and whether new ones draw from the 3D ones, the flat
# ones or both. The rules bot keeps the list on the creature's actor in Foundry
# (rules-bot/looks.js); every change counts at once. Opened from the Creature tool and from
# Selection (dm_content.gd, dm_mode.gd).

const Content := preload("res://dm_content.gd")
const GameWindow := preload("res://game_window.gd")
const LookKind := preload("res://look_kind.gd")
const Pictures := preload("res://pictures.gd")
const Avatar := preload("res://avatar.gd")
const DRAWS := [["3d", "Only 3D (models and objects)"], ["2d", "Only 2D (flat pictures)"], ["both", "Both, mixed"]]

var send: Callable             # to the rules bot
var upload: Callable           # (3D file id, then): an imported model goes to Foundry first
var picked_look: Callable      # () -> {name, model, look} of the creature picked on the map, or {}
var who := {}                  # the kind, as the bot takes it
var draw := "3d"
var list: Array = []           # [{id, w, model, look, name}]

var _draw: OptionButton
var _rows: VBoxContainer
var _note: Label
var _kind: LookKind
var _model: OptionButton
var _shares := {}              # entry id -> Label
var _thumbs := {}              # path -> TextureRect still without its picture
var _shown: Array = []         # ids the rows are for


func _init() -> void:
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(500, 0)
	add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	_label(row, "New ones look like")
	_draw = OptionButton.new()
	_draw.focus_mode = Control.FOCUS_NONE
	_draw.tooltip_text = "Which looks of the list are drawn from. Only one kind keeps them alike; the others stay in the list."
	for d in DRAWS:
		_draw.add_item(d[1])
	_draw.item_selected.connect(func(i: int): _change({"op": "draw", "draw": DRAWS[i][0]}))
	row.add_child(_draw)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 230)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)
	_note = _label(box, "")
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(500, 0)
	box.add_child(HSeparator.new())
	_label(box, "Add a look")
	_kind = LookKind.new()
	box.add_child(_kind)
	_model = OptionButton.new()
	_model.focus_mode = Control.FOCUS_NONE
	_model.add_item("The usual one")
	_model.set_item_metadata(0, "")
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Model")
	Content.fill_models(_model, _kind, row)
	row = HBoxContainer.new()
	box.add_child(row)
	_button(row, "Add to the list", _add).tooltip_text = "Puts what is chosen above in the list."
	_button(row, "Add the picked creature's look", _add_picked).tooltip_text = "The look of the creature picked on the map, with its outfit, colours and size, as Change look... made it."


# kind: {type}, {ref} or {id} of a placed one.
func open(kind: Dictionary, name: String) -> void:
	who = kind
	list = []
	title = "Looks of " + name
	_fill()
	_note.text = "Asking Foundry ..."
	send.call({"type": "looks-get", "who": who})
	GameWindow.popup_kept(self, "gm.looks", Vector2i(540, 620))


# The rules bot's message "looks" (in parts).
func on_message(msg: Dictionary) -> void:
	if not visible or not same(msg.get("who"), who):
		return
	if msg.get("first", false):
		list = []
	list.append_array(msg.get("list", []))
	if not msg.get("last", false):
		return
	draw = str(msg.get("draw", "3d"))
	if str(msg.get("name", "")) != "":
		title = "Looks of " + str(msg["name"])
	_fill()


static func same(a, b) -> bool:
	return JSON.stringify(a) == JSON.stringify(b)


static func is_flat(e: Dictionary) -> bool:
	return (e["look"] as Dictionary).has("flat") if e.get("look") is Dictionary else str(e.get("model", "")) == "flat"


# What an entry is called: which kind of look, and which one.
static func label(e: Dictionary) -> String:
	var l: Dictionary = e["look"] if e.get("look") is Dictionary else {}
	if is_flat(e):
		return "Picture: " + (Pictures.label(str(l["pic"])) if l.has("pic") else "its Foundry avatar")
	if l.has("obj"):
		return "Object: " + Avatar.ObjectFigure.label(str(l["obj"]))
	if not l.is_empty():
		return "3D model: like " + str(e.get("name", "one dressed before"))
	var m := str(e.get("model", ""))
	return "3D model: " + ("the usual one" if m == "" else str(Avatar.MODEL_CHOICES[m][0]) if Avatar.MODEL_CHOICES.has(m) else m)


func _drawn_from(e: Dictionary) -> bool:
	return float(e.get("w", 1.0)) > 0.0 and (draw == "both" or is_flat(e) == (draw == "2d"))


func _fill() -> void:
	for i in DRAWS.size():
		if DRAWS[i][0] == draw:
			_draw.select(i)
	var ids := list.map(func(e): return e["id"])
	if ids != _shown or ids.is_empty():
		_shown = ids
		_shares.clear()
		_thumbs.clear()
		for c in _rows.get_children():
			c.queue_free()
		for e in list:
			_row(e)
	var sum := 0.0
	for e in list:
		if _drawn_from(e):
			sum += float(e["w"])
	for e in list:
		var on := _drawn_from(e)
		var l: Label = _shares[e["id"]]
		l.text = "%d%%" % roundi(100.0 * float(e["w"]) / sum) if on else "not now"
		(l.get_parent() as Control).modulate = Color.WHITE if on else Color(1, 1, 1, 0.5)
	if list.is_empty():
		_note.text = "Nothing in the list: they get the look chosen in the Creature tool. Add as many looks as you like; each new creature draws one and keeps it."
	elif sum == 0.0:
		_note.text = "None of these can be drawn with the choice above: new ones keep their usual look."
	else:
		_note.text = "Each new one draws a look and keeps it. For those already placed: Random look, in Selection."


func _row(e: Dictionary) -> void:
	var id: String = e["id"]
	var row := HBoxContainer.new()
	_rows.add_child(row)
	var pic := TextureRect.new()
	pic.custom_minimum_size = Vector2(36, 36)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(pic)
	if is_flat(e) and e.get("look") is Dictionary and e["look"].has("pic"):
		_thumbs[pic] = str(e["look"]["pic"])
	var l := _label(row, label(e))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.clip_text = true
	l.tooltip_text = l.text
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	var often := SpinBox.new()
	often.min_value = 0
	often.max_value = 100
	often.allow_greater = true
	often.step = 0.1
	often.custom_arrow_step = 1
	often.value = float(e.get("w", 1.0))
	often.tooltip_text = "How often it comes up, against the others: 2 = twice as often as 1, 0 = never."
	often.value_changed.connect(func(v: float): _change({"op": "often", "id": id, "w": v}))
	row.add_child(often)
	var share := _label(row, "")
	share.custom_minimum_size = Vector2(64, 0)
	share.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_shares[id] = share
	_button(row, "Remove", func(): _change({"op": "remove", "id": id})).tooltip_text = "Takes it out of the list. Creatures that have it keep it."


func _process(_delta: float) -> void:
	if not visible or Pictures.instance == null:
		return
	for pic in _thumbs.keys():
		var t: Texture2D = Pictures.instance.thumb(_thumbs[pic]) if is_instance_valid(pic) else null
		if t != null:
			(pic as TextureRect).texture = t
			_thumbs.erase(pic)


func _change(c: Dictionary) -> void:
	send.call({"type": "looks-change", "who": who, "change": c})


func _add() -> void:
	if _kind.missing():
		_note.text = "Choose which object first."
		return
	var e := Content.with_model({}, Content.chosen(_model, _kind))
	_send_look(e)


func _add_picked() -> void:
	var e: Dictionary = picked_look.call()
	if e.is_empty():
		_note.text = "Pick a creature on the map first (Select tool)."
		return
	_send_look(e)


func _send_look(e: Dictionary) -> void:
	var c := {"op": "add", "model": e.get("model", ""), "look": e.get("look"), "name": e.get("name", "")}
	var file := str(c["look"].get("obj", "")) if c["look"] is Dictionary else ""
	if file.begins_with("model:"):
		_note.text = "Sending the model ..."
		var to := who
		upload.call(file.trim_prefix("model:"), func(): send.call({"type": "looks-change", "who": to, "change": c}))
	else:
		_change(c)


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
