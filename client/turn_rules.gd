extends AcceptDialog
# "Turn rules": how far everybody walks in a turn of a fight, and how often they may do what is
# counted (attacks, actions). The GM sets it for everybody, for this scene or for the fight that is
# on; an empty field shows in grey what counts instead. The usual numbers are the game system's own
# (rules-bot/turns.js). One creature's or character's own numbers are in Stats and items.
# Opened from Combat (dm_mode.gd).

const GameWindow := preload("res://game_window.gd")
const PLACES := [["all", "Everywhere"], ["here", "This scene"], ["fight", "This fight"]]
const KINDS := ["character", "creature"]

var send: Callable             # to the rules bot, with the scene
var rules := {}                # the rules bot's message "turn-rules"

var _where: OptionButton
var _place := 0               # of PLACES, whose numbers the fields show
var _grid: GridContainer
var _fields := {}              # "kind/key" -> LineEdit
var _made := ""                # what the fields were made for


func _init() -> void:
	title = "Turn rules"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = "For"
	row.add_child(l)
	_where = OptionButton.new()
	_where.focus_mode = Control.FOCUS_NONE
	for p in PLACES:
		_where.add_item(p[1])
	_where.tooltip_text = "Where these numbers count. This scene goes before Everywhere, and This fight before both; it is forgotten when the fight ends."
	_where.item_selected.connect(func(i):
		for f in _fields.values():
			(f as LineEdit).release_focus()  # what is typed there counts for where it was typed
		_place = i
		_show())
	row.add_child(_where)
	_grid = GridContainer.new()
	_grid.columns = 3
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_grid)
	var help := Label.new()
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.custom_minimum_size = Vector2(300, 0)
	help.modulate.a = 0.7
	help.text = "A number, +2, -2, x2 or: no limit. Empty = what is shown in grey."
	box.add_child(help)


func open() -> void:
	send.call({"type": "turn-rules-get"})
	GameWindow.popup_kept(self, "gm.turn_rules", Vector2i(460, 260))


# Another scene was opened: its numbers.
func refresh() -> void:
	if visible:
		send.call({"type": "turn-rules-get"})


func on_message(msg: Dictionary) -> void:
	rules = msg
	_show()


func _show() -> void:
	var usual = rules.get("usual")
	if not usual is Dictionary:
		return
	_where.set_item_disabled(2, not rules.get("fight") is Dictionary)
	if _place == 2 and _where.is_item_disabled(2):
		_place = 0
		_where.select(0)
	var rows: Array = [{"id": "move", "name": "Distance (m)", "hint": "How far they can walk in a turn."}] + usual.get("counts", [])
	if str(rows) != _made:
		_make(rows)
		_made = str(rows)
	var place: String = PLACES[_place][0]
	for kind in KINDS:
		for r in rows:
			var key := str(r["id"])
			var f: LineEdit = _fields[kind + "/" + key]
			var own := ""
			var says := str((usual.get(kind, {}) as Dictionary).get(key, ""))
			if key == "move" and rules.get("config") != null:
				says = str(rules["config"]).trim_suffix(".0")
			for p in PLACES:
				var set_here = rules.get(p[0])
				var v := str((set_here.get(kind, {}) as Dictionary).get(key, "")) if set_here is Dictionary and set_here.get(kind) is Dictionary else ""
				if p[0] == place:
					own = v
					break
				if v != "":
					says = v if v[0].is_valid_int() or v == "no limit" else "%s, %s" % [says, v]
			f.placeholder_text = says
			if not f.has_focus():
				f.text = own


func _make(rows: Array) -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_fields.clear()
	for t in ["", "Characters", "Creatures"]:
		var l := Label.new()
		l.text = t
		_grid.add_child(l)
	for r in rows:
		var l := Label.new()
		l.text = str(r["name"])
		_grid.add_child(l)
		for kind in KINDS:
			var f := LineEdit.new()
			f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			f.custom_minimum_size.x = 100
			f.tooltip_text = "%s %s Empty = what is shown in grey." % ["Players' characters." if kind == "character" else "Creatures and NPCs.", str(r.get("hint", ""))]
			f.text_submitted.connect(func(_t): f.release_focus())
			f.focus_exited.connect(_on_typed.bind(f, kind, str(r["id"])))
			_grid.add_child(f)
			_fields[kind + "/" + str(r["id"])] = f


func _on_typed(f: LineEdit, kind: String, key: String) -> void:
	var where: String = PLACES[_place][0]
	var had = rules.get(where)
	var was := str((had.get(kind, {}) as Dictionary).get(key, "")) if had is Dictionary and had.get(kind) is Dictionary else ""
	if f.text.strip_edges() != was:
		send.call({"type": "turn-rules-set", "scene": str(rules.get("scene", "")), "where": {"here": "scene"}.get(where, where), "kind": kind, "key": key, "value": f.text.strip_edges()})
