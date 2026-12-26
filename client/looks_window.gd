extends AcceptDialog
# "Looks of ...": what a kind of creature can look like (3D models, objects, flat pictures,
# any number), how often each comes up, and whether new ones draw from the 3D ones, the flat
# ones or both. The rules bot keeps the list on the creature's actor in Foundry
# (rules-bot/looks.js); every change counts at once. Above it: how tall the whole kind is and how
# it stands, whatever each one looks like. Opened from the Creature tool and from
# Selection (dm_content.gd, dm_mode.gd).

const Content := preload("res://dm_content.gd")
const GameWindow := preload("res://game_window.gd")
const LookKind := preload("res://look_kind.gd")
const Pictures := preload("res://pictures.gd")
const Avatar := preload("res://avatar.gd")
const HEADS := ["", "", "How often", "", "Size", "Height", "", ""]
const STAND := [               # [key, label, normal, least, most, step, tip]
	["height", "Height", 50, 1, 100, 1, "How tall this kind is: 50 = normal, 1 = half, 100 = double."],
	["turn", "Turn", 0, -180, 180, 5, "Degrees, for a kind that faces the wrong way. Flat pictures always face whoever looks."],
	["tip", "Tip over", 0, -180, 180, 5, "Degrees, for a kind that lies on its face or stands on its tail. A flat picture turns like a wheel."],
	["lift", "Above the ground", 0, 0, 3, 0.05, "In squares, for a kind that flies or hovers."],
]
const DRAWS := [["3d", "Only 3D (models and objects)"], ["2d", "Only 2D (flat pictures)"], ["both", "Both, mixed"]]

var send: Callable             # to the rules bot
var upload: Callable           # (3D file id, then): an imported model goes to Foundry first
var picked_look: Callable      # () -> {name, model, look} of the creature picked on the map, or {}
var edit: Callable             # (look, avatar, title, what it has from its kind, then) -> bool: the character editor on a look of the list
var kind := ""                 # its type: what "the usual one" is
var art := ""                  # where the kind's Foundry avatar is
var who := {}                  # the kind, as the bot takes it
var draw := "3d"
var list: Array = []           # [{id, w, model, look, own, name}]
var stand := {}                # {height, turn, tip, lift} of the whole kind, only what isn't normal

var _draw: OptionButton
var _rows: GridContainer
var _note: Label
var _kind: LookKind
var _model: OptionButton
var _cells := {}               # entry id -> its controls {name, often, share, size, height, all: [every one]}
var _late := {}                # entry id ("" = the whole kind) -> seconds until its new numbers are sent
var _stand := {}               # key -> SpinBox of the whole kind
var _thumbs := {}              # path -> TextureRect still without its picture
var _shown: Array = []         # ids the rows are for


func _init() -> void:
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(700, 0)
	add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	_label(row, "The whole kind:")
	for s in STAND:
		_label(row, s[1])
		var b := _number(row, "", s[3], s[5], s[6] + "\nFor new ones and those already placed. A look below or a creature with a number of its own keeps that; set to the same as here, it follows again.")
		b.max_value = s[4]
		b.allow_lesser = s[0] == "lift"
		b.set_value_no_signal(s[2])
		_stand[s[0]] = b
	row = HBoxContainer.new()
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
	_rows = GridContainer.new()
	_rows.columns = HEADS.size()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_rows)
	_note = _label(box, "")
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(700, 0)
	box.add_child(HSeparator.new())
	_label(box, "Add a look")
	_kind = LookKind.new()
	box.add_child(_kind)
	_model = OptionButton.new()
	_model.focus_mode = Control.FOCUS_NONE
	_model.tooltip_text = "Which 3D model. The usual one: a built-in kind's own; the first skeleton for the others."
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
func open(of: Dictionary, name: String, its_kind := "") -> void:
	who = of
	kind = its_kind
	art = ""
	_late = {}
	list = []
	stand = {}
	title = "Looks of " + name
	_fill()
	_note.text = "Asking Foundry ..."
	send.call({"type": "looks-get", "who": who})
	GameWindow.popup_kept(self, "gm.looks", Vector2i(740, 620))


# After "Edit...": the character editor is closed again.
func back() -> void:
	GameWindow.popup_kept(self, "gm.looks", Vector2i(740, 620))
	send.call({"type": "looks-get", "who": who})


# The rules bot's message "looks" (in parts).
func on_message(msg: Dictionary) -> void:
	if not visible:
		return
	if not same(msg.get("who"), who):
		if msg.get("last", false) and (msg["who"] as Dictionary).has("id"):
			send.call({"type": "looks-get", "who": who})  # (changed for a placed one: perhaps this kind)
		return
	if msg.get("first", false):
		list = []
		stand = msg["stand"] if msg.get("stand") is Dictionary else {}
	list.append_array(msg.get("list", []))
	if not msg.get("last", false):
		return
	draw = str(msg.get("draw", "3d"))
	art = str(msg.get("art", ""))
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
	if e.has("name"):
		return "3D model: like " + str(e["name"])
	var m := str(e.get("model", ""))
	return ("3D model: " if l.is_empty() else "3D model, edited: ") + ("the usual one" if m == "" else str(Avatar.MODEL_CHOICES[m][0]) if Avatar.MODEL_CHOICES.has(m) else m)


func _drawn_from(e: Dictionary) -> bool:
	return float(e.get("w", 1.0)) > 0.0 and (draw == "both" or is_flat(e) == (draw == "2d"))


func _fill() -> void:
	for i in DRAWS.size():
		if DRAWS[i][0] == draw:
			_draw.select(i)
	if not _late.has(""):
		for s in STAND:
			_stand[s[0]].set_value_no_signal(float(stand.get(s[0], s[2])))
	var ids := list.map(func(e): return e["id"])
	if ids != _shown or ids.is_empty():
		_shown = ids
		_cells.clear()
		_thumbs.clear()
		for c in _rows.get_children():
			_rows.remove_child(c)
			c.queue_free()
		for h in HEADS if not ids.is_empty() else []:
			_label(_rows, h)
		for e in list:
			_row(e)
	var sum := 0.0
	for e in list:
		if _drawn_from(e):
			sum += float(e["w"])
	for e in list:
		var on := _drawn_from(e)
		var c: Dictionary = _cells[e["id"]]
		c["name"].text = label(e)
		c["name"].tooltip_text = label(e)
		c["share"].text = "%d%%" % roundi(100.0 * float(e["w"]) / sum) if on else "not now"
		if not _late.has(e["id"]):
			var l: Dictionary = e["look"] if e.get("look") is Dictionary else {}
			c["size"].set_value_no_signal(float(l.get("size", 1.0)))
			c["height"].set_value_no_signal(_of(e, "height"))
			c["showed"] = _of(e, "height")
			c["often"].set_value_no_signal(float(e["w"]))
		for x in c["all"]:
			x.modulate = Color.WHITE if on else Color(1, 1, 1, 0.5)
	if list.is_empty():
		_note.text = "Nothing in the list: they get the look chosen in the Creature tool. Add as many looks as you like; each new creature draws one and keeps it."
	elif sum == 0.0:
		_note.text = "None of these can be drawn with the choice above: new ones keep their usual look."
	else:
		_note.text = "Each new one draws a look and keeps it. For those already placed: Random look, in Selection."


func _row(e: Dictionary) -> void:
	var id: String = e["id"]
	var row := _rows
	var before := row.get_child_count()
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
	var size_box := _number(row, id, 0.01, 0.05, "Its size, 1 = as made. New ones that draw it get it.")
	var height_box := _number(row, id, 1, 1, "How tall: 50 = normal, 1 = half, 100 = double. The whole kind's, unless you change it here. For one that is there, see Height in Selection.")
	_button(row, "Edit...", _edit.bind(id)).tooltip_text = "This look in the character editor: picture or model, outfit, colours, size and shape."
	_button(row, "Remove", func(): _change({"op": "remove", "id": id})).tooltip_text = "Takes it out of the list. Creatures that have it keep it."
	_cells[id] = {"name": l, "often": often, "share": share, "size": size_box, "height": height_box, "all": row.get_children().slice(before)}


func _number(row: Control, id: String, least: float, step: float, tip: String) -> SpinBox:
	var b := SpinBox.new()
	b.min_value = least
	b.max_value = 100
	b.allow_greater = true
	b.step = minf(step, 1.0) if step >= 1.0 else 0.01
	b.custom_arrow_step = step
	b.tooltip_text = tip
	b.value_changed.connect(func(_v): _late[id] = 0.3)
	row.add_child(b)
	return b


func _entry(id: String) -> Dictionary:
	for e in list:
		if e["id"] == id:
			return e
	return {}


# One of STAND for an entry: its own, else the whole kind's.
func _of(e: Dictionary, key: String) -> float:
	var normal := 50.0 if key == "height" else 0.0
	var own: float = float((e["look"] as Dictionary).get(key, normal)) if e.get("look") is Dictionary else normal
	return own if own != normal or (e.get("own", []) as Array).has(key) else float(stand.get(key, normal))


# An entry as a whole look (one that is only a model has none yet), with the size and height shown.
func _look(e: Dictionary) -> Dictionary:
	var l: Dictionary = Avatar.Parts.clean(e["look"]) if e.get("look") is Dictionary else Avatar.look_of_model(kind, str(e.get("model", "")))
	l["size"] = _cells[e["id"]]["size"].value
	for k in ["turn", "tip", "lift"]:
		if float(l[k]) == 0.0:
			l[k] = _of(e, k)
	var tall: float = _cells[e["id"]]["height"].value
	l["height"] = int(tall if tall != _cells[e["id"]].get("showed") else _of(e, "height"))  # (the whole kind's may have changed since)
	return l


func _edit(id: String) -> void:
	var e := _entry(id)
	if e.is_empty():
		return
	var to := who
	if edit.call(_look(e), art, label(e), stand, func(l: Dictionary):
			send.call({"type": "looks-change", "who": to, "change": {"op": "look", "id": id, "look": l}})):
		_late.erase(id)
		hide()
	else:
		_note.text = "The character editor is already open."


func _process(delta: float) -> void:
	for id in _late.keys():
		_late[id] -= delta
		if _late[id] <= 0.0 or not visible:
			_late.erase(id)
			if id == "":
				for k in _stand:
					stand[k] = _stand[k].value
				_change({"op": "stand", "stand": stand.duplicate()})
				_fill()  # (the looks that follow it)
				continue
			var e := _entry(id)
			if not e.is_empty():
				e["look"] = _look(e)
				_change({"op": "look", "id": id, "look": e["look"]})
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
