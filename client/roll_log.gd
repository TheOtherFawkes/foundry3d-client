extends CanvasLayer
# The dice log and the chat: every roll in Foundry's chat that this user may see, with its
# dice (rules-bot/bot.js "The dice log"; hidden ones only reach the GMs), and everything
# people write there. This node keeps the entries and is the player's window (key roll_log),
# filled by chat.gd. The GM has that in a window of their own (dm.chat); their Combat window
# shows only the rolls (a View), and roll_prompt.gd shows new ones at the top for a moment.
# Knows no game system: names, target numbers and results come with each entry.

const InputActions := preload("res://input_actions.gd")
const GOOD := Color(0.55, 0.95, 0.55)
const BAD := Color(1, 0.6, 0.55)
const WHISPER := Color(0.85, 0.72, 1)
const PAGE := 100              # rows a list starts with; "Show earlier" adds as many again

signal added(e: Dictionary, fresh: bool)  # fresh: rolled just now (or shown to us just now)
signal changed(e: Dictionary)
signal removed(id: String)
signal refilled                # everything anew
signal people_changed
signal tables_changed
signal failed(text: String)    # the rules bot refused something

var entries: Array = []        # oldest first: what bot.js sends, or lines of our own (note)
var hidden_default := false    # new rolls are only for the GMs
var panel: PanelContainer
var chat                       # chat.gd in it
var gm_chat                    # and in the GM's window (dm_mode.gd)
var send := Callable()         # set by main: sends a message to the rules bot
var is_gm := func(): return false  # set by main
var people: Array = []         # whom one can whisper to: [{id, name, who, gm, on}]
var tables: Array = []         # Foundry's roll tables for this user: [{id, name, from}]
var _tables_new: Array = []
var _notes := 0


func _ready() -> void:
	layer = 15
	panel = PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.95)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var title := Label.new()
	InputActions.bind_text(title, "text", "CHAT AND DICE   ({cancel} closes)")
	box.add_child(title)
	chat = load("res://chat.gd").new(self)
	chat.list.custom_minimum_size = Vector2(520, 340)
	chat.on_escape = close
	box.add_child(chat)
	panel.visible = false


func is_open() -> bool:
	return panel.visible


func toggle() -> void:
	panel.visible = not panel.visible
	if panel.visible:
		chat.start_writing()


func close() -> void:
	panel.visible = false


# The chat is on the screen, so new lines need not show anywhere else.
func chat_seen() -> bool:
	return chat.is_visible_in_tree() or (gm_chat != null and gm_chat.is_visible_in_tree())


func clear() -> void:
	entries.clear()
	people = []
	tables = []
	refilled.emit()
	people_changed.emit()
	tables_changed.emit()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"roll-log":
			if bool(msg.get("start", false)):
				entries.clear()
			for e in msg["list"] if msg.get("list") is Array else []:
				if not e is Dictionary or not e.get("rolls") is Array:
					continue
				var at := _find(str(e.get("id", "")))
				if at >= 0:
					entries[at] = e
					changed.emit(e)
				else:
					entries.append(e)
					if not msg.has("start"):
						added.emit(e, bool(msg.get("fresh", false)))
			if msg.has("start"):
				refilled.emit()
		"roll-gone":
			var at := _find(str(msg.get("id", "")))
			if at >= 0:
				entries.remove_at(at)
				removed.emit(str(msg["id"]))
		"chat-people":
			people = msg["list"] if msg.get("list") is Array else []
			people_changed.emit()
		"table-list":  # in parts
			if bool(msg.get("first", false)):
				_tables_new = []
			_tables_new.append_array(msg["list"] if msg.get("list") is Array else [])
			if bool(msg.get("last", false)):
				tables = _tables_new
				tables_changed.emit()
		"rolls-hidden":
			hidden_default = bool(msg.get("on", false))


# A line of this game's own between the rolls, such as an attack the GM can undo.
func note(text: String, attack_id := "") -> void:
	_notes += 1
	var e := {"id": "note%d" % _notes, "text": text, "rolls": [], "attack": attack_id}
	entries.append(e)
	added.emit(e, false)


func find(id: String) -> Dictionary:
	var at := _find(id)
	return entries[at] if at >= 0 else {}


func _find(id: String) -> int:
	for i in range(entries.size() - 1, -1, -1):
		if str(entries[i].get("id", "")) == id:
			return i
	return -1


# One entry: who rolls what, the dice, what is added, the target number and the result.
# rolling: the dice tumble first, and then the numbers show. outlined: over the game,
# only as wide as it has to be.
static func row(e: Dictionary, rolling := false, outlined := false) -> VBoxContainer:
	var out := VBoxContainer.new()
	out.mouse_filter = Control.MOUSE_FILTER_IGNORE
	out.add_theme_constant_override("separation", 1)
	var late: Array = []  # shows once the dice lie still
	var who := str(e.get("name", ""))
	if e.has("chat"):
		if str(e.get("by", "")) != "":
			who += " (%s)" % str(e["by"])
		var whisper = e.get("whisper")
		if whisper is Array:
			who += " whispers to " + (", ".join(PackedStringArray(whisper)) if not whisper.is_empty() else "nobody else")
		var l := _label(out, who + (" " if e.has("emote") and not whisper is Array else ": ") + str(e.get("text", "")), 15, outlined)
		if whisper is Array:
			l.add_theme_color_override("font_color", WHISPER)
		return out
	var head := str(e.get("what", ""))
	if who != "" and not head.begins_with(who):  # ("Mike rolls for Initiative!" says it already)
		head = who + (" · " + head if head != "" else "")
	if str(e.get("vs", "")) != "":
		head += " vs " + str(e["vs"])
	if bool(e.get("hidden", false)):
		head += "   (only you and the GM)" if e.has("own") else "   (hidden from players)"
	if head != "":
		_label(out, head, 14, outlined)
	var line := HFlowContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("h_separation", 6)
	for r in e["rolls"]:
		if not r is Dictionary:
			continue
		if str(r.get("label", "")) != "" and e["rolls"].size() > 1:
			_label(line, str(r["label"]) + ":", 13, outlined)
		var dice: Array = r["d"] if r.get("d") is Array else []
		for d in dice:
			if d is Array and d.size() >= 3:
				line.add_child(Die.new(int(d[0]), int(d[1]), int(d[2]) != 0, rolling, str(r.get("formula", ""))))
		if r.get("total") == null:
			_label(line, str(r.get("shown", "")), 15, outlined)
			continue
		var plus = r.get("plus")
		var sum := ""
		if plus == null:
			sum = "%s = %s" % [str(r.get("formula", "")), num(r["total"])]
		else:
			if float(plus) != 0.0:
				sum = "%s %s " % ["+" if float(plus) > 0 else "-", num(absf(float(plus)))]
			if float(plus) != 0.0 or dice.size() != 1:
				sum += "= " + num(r["total"])
		if sum != "":
			late.append(_label(line, sum, 17, outlined))
	if e.get("dr") != null:
		_label(line, "DR " + num(e["dr"]), 14, outlined)
	if str(e.get("result", "")) != "":
		var l := _label(line, str(e["result"]), 15, outlined)
		if e.get("good") is bool:
			l.add_theme_color_override("font_color", GOOD if e["good"] else BAD)
		late.append(l)
	if line.get_child_count() > 0:
		for c in line.get_children():
			c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		out.add_child(line)
		if outlined:
			var fit := func():
				var w := 0.0
				for c in line.get_children():
					w += c.get_combined_minimum_size().x + 6.0
				line.custom_minimum_size.x = minf(w, 360.0)
			line.ready.connect(fit)
	else:
		line.free()
	var small: Array = (e["notes"] if e.get("notes") is Array else []) + ([e["text"]] if str(e.get("text", "")) != "" else [])
	for t in small:
		var l := _label(out, str(t), 13, outlined)
		if head != "":
			l.modulate.a = 0.75
			late.append(l)
	if rolling and not e["rolls"].is_empty():
		for l in late:
			var a: float = l.modulate.a
			l.modulate.a = 0.0
			l.ready.connect(func(): l.create_tween().tween_property(l, "modulate:a", a, 0.15).set_delay(Die.TUMBLE))
	return out


static func num(v) -> String:
	return str(int(v)) if float(v) == floorf(float(v)) else str(snappedf(float(v), 0.01))


static func _label(parent: Node, text: String, size: int, outlined: bool) -> Label:
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size)
	if outlined:
		l.add_theme_color_override("font_color", Color.WHITE)
		l.add_theme_color_override("font_outline_color", Color.BLACK)
		l.add_theme_constant_override("outline_size", 6)
	if parent is VBoxContainer and (not outlined or text.length() > 48):
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		if outlined:
			l.custom_minimum_size.x = 360
	parent.add_child(l)
	return l


# One die: the shape says how many sides it has, the colour its highest and lowest side.
class Die extends Control:
	const TUMBLE := 0.6
	const CORNERS := {4: 3, 6: 4, 8: 4, 10: 4, 12: 5, 20: 6}
	var sides: int
	var value: int
	var shown: int
	var left := 0.0
	var _next := 0.0

	func _init(s: int, v: int, counts: bool, rolling: bool, formula: String) -> void:
		sides = s
		value = v
		shown = v
		left = TUMBLE if rolling else 0.0
		custom_minimum_size = Vector2(32, 32)
		tooltip_text = "d%d%s%s" % [s, "" if counts else ", not counted", ("   (%s)" % formula) if formula != "" else ""]
		mouse_filter = Control.MOUSE_FILTER_PASS
		if not counts:
			modulate.a = 0.4
		set_process(rolling)

	func _process(delta: float) -> void:
		left -= delta
		_next -= delta
		if left <= 0.0:
			shown = value
			set_process(false)
			queue_redraw()
		elif _next <= 0.0:
			_next = 0.06
			shown = randi_range(1, maxi(sides, 1))  # only for the eye: the result is Foundry's
			queue_redraw()

	func _draw() -> void:
		var mid := size / 2.0
		var fill := Color(0.93, 0.9, 0.82)
		if left <= 0.0 and sides > 1:
			fill = Color(0.6, 0.9, 0.55) if value == sides else Color(1, 0.62, 0.55) if value == 1 else fill
		var pts := PackedVector2Array()
		var n: int = CORNERS.get(sides, 24)
		var turn := PI / 4 if sides == 6 else 0.0
		for i in n:
			var a := turn - PI / 2 + TAU * i / n
			var r := 16.0 if sides != 6 else 18.5
			var p := Vector2(cos(a), sin(a)) * r
			if sides == 4:
				p = p * 1.12 + Vector2(0, 3)
			elif sides == 10:
				p.y += 3.0 if absf(p.x) > 1.0 else 0.0  # a kite
			pts.append(mid + p)
		draw_colored_polygon(pts, fill)
		pts.append(pts[0])
		draw_polyline(pts, Color(0.12, 0.1, 0.1), 2.0, true)
		var font := ThemeDB.fallback_font
		var text := str(shown)
		var fs := 16 if text.length() < 3 else 12
		if sides == 4:
			fs = 14
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, mid + Vector2(-w / 2.0, fs * 0.36 + (4.0 if sides == 4 else 0.0)), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.1, 0.08, 0.08))


# The log as a list to scroll through, newest last. pick: a click picks an entry.
class View extends ScrollContainer:
	const Log := preload("res://roll_log.gd")
	signal picked_changed
	var log_node
	var pick := false
	var rolls_only := false       # without what people write
	var picked := ""
	var many := PAGE
	var rows: VBoxContainer
	var more: Button
	var by_id := {}
	var _stick := 0  # frames left to stay at the end

	func _init(l) -> void:
		log_node = l
		horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		var box := VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		add_child(box)
		more = Button.new()
		more.text = "Show earlier"
		more.tooltip_text = "Shows older rolls as well."
		more.focus_mode = Control.FOCUS_NONE
		more.pressed.connect(func():
			many += PAGE
			fill(false))
		box.add_child(more)
		rows = VBoxContainer.new()
		rows.add_theme_constant_override("separation", 2)
		box.add_child(rows)
		log_node.added.connect(func(e, _fresh): _add(e))
		log_node.changed.connect(_change)
		log_node.removed.connect(_remove)
		log_node.refilled.connect(fill)
		visibility_changed.connect(func(): _stick = 3)
		fill()

	func fill(to_end := true) -> void:
		for c in rows.get_children():
			rows.remove_child(c)
			c.queue_free()
		by_id.clear()
		var shown: Array = log_node.entries.filter(func(e): return not e.has("chat")) if rolls_only else log_node.entries
		for e in shown.slice(-many):
			_put(e)
		more.visible = shown.size() > many
		if to_end:
			_stick = 3
		if picked != "" and not by_id.has(picked):
			_pick("")

	func _put(e: Dictionary) -> PanelContainer:
		var id := str(e["id"])
		var p := PanelContainer.new()
		p.set_meta("id", id)
		p.add_theme_stylebox_override("panel", _look(id == picked))
		p.add_child(Log.row(e))
		if pick:
			p.gui_input.connect(func(ev: InputEvent):
				if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
					_pick("" if picked == id else id))
		p.mouse_filter = Control.MOUSE_FILTER_PASS
		rows.add_child(p)
		by_id[id] = p
		return p

	func _look(on: bool) -> StyleBoxFlat:
		var s := StyleBoxFlat.new()
		s.bg_color = Color(0.3, 0.55, 0.85, 0.45) if on else Color(0.5, 0.5, 0.5, 0.12)
		s.set_content_margin_all(5)
		return s

	func _add(e: Dictionary) -> void:
		if rolls_only and e.has("chat"):
			return
		var bar := get_v_scroll_bar()
		if bar.value >= bar.max_value - bar.page - 8:
			_stick = 3  # at the end: go on to the new one. Whoever reads further up stays there.
		_put(e)
		if rows.get_child_count() > many and _stick > 0:
			var old := rows.get_child(0)
			by_id.erase(old.get_meta("id"))
			if picked == old.get_meta("id"):
				_pick("")
			rows.remove_child(old)
			old.queue_free()
			more.visible = true

	func _change(e: Dictionary) -> void:
		var old = by_id.get(str(e["id"]))
		if old == null:
			return
		var at: int = old.get_index()
		rows.remove_child(old)
		old.queue_free()
		rows.move_child(_put(e), at)
		if picked == str(e["id"]):
			picked_changed.emit()

	func _remove(id: String) -> void:
		var old = by_id.get(id)
		if old != null:
			by_id.erase(id)
			old.queue_free()
			if picked == id:
				_pick("")

	func _pick(id: String) -> void:
		for i in [picked, id]:
			if by_id.has(i):
				by_id[i].add_theme_stylebox_override("panel", _look(i == id and id != ""))
		picked = id
		picked_changed.emit()

	func _process(_delta: float) -> void:
		if _stick > 0 and is_visible_in_tree():
			_stick -= 1
			scroll_vertical = int(get_v_scroll_bar().max_value)
