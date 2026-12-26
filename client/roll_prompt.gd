extends CanvasLayer
# Rolls somebody has to make. The rules bot asks (message "prompt"), this shows
# the question with its choices, and nothing is rolled until one is picked. It
# waits as long as it takes, covers only a corner, and the player can
# go on looking around. Above it all: who the game waits for (the GM can make
# the rolls for them, hide them, or call them off), and new rolls of the dice log with
# their dice (roll_log.gd keeps them all). Nothing here knows a game
# system: every text and choice comes from its rules (rules-bot/systems).

const InputActions := preload("res://input_actions.gd")
const KEYS := ["prompt_1", "prompt_2", "prompt_3", "prompt_4", "prompt_5", "prompt_6"]
const HERE := -2000000000      # the number of this screen's own question
const FEED_SECONDS := 9.0
const FEED_LINES := 4
const RollLog := preload("res://roll_log.gd")

var send: Callable            # set by main: sends a message to the rules bot
var is_gm: Callable           # set by main: true for a Gamemaster user
var playing: Callable         # set by main: true while this screen plays a character

var prompts: Array = []       # open questions, oldest first (usually one)
var answered := {}            # "id step" of answers on their way: a second press does nothing
var roll_log                  # set by main, before this is in the tree
var waiting: Array = []       # [{id, name, title, text, hidden, away, keep}] (keep: it can't be called off)
var waiting_scene := ""
var making: Array = []         # for the GM: players who are still making their character
var top: VBoxContainer         # who is waited for, and the latest rolls
var panel: PanelContainer      # the question
var name_label: Label
var title_label: Label
var text_label: Label
var note_label: Label
var choice_box: VBoxContainer
var wait_box: VBoxContainer
var feed_box: VBoxContainer


func _ready() -> void:
	layer = 9  # over the game's own panels, under its windows
	top = VBoxContainer.new()
	top.grow_horizontal = Control.GROW_DIRECTION_BOTH
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(top)
	wait_box = VBoxContainer.new()
	wait_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(wait_box)
	feed_box = VBoxContainer.new()
	feed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	feed_box.add_theme_constant_override("separation", 3)
	top.add_child(feed_box)
	roll_log.added.connect(func(e: Dictionary, fresh: bool):
		if fresh and not roll_log.chat_seen():
			_feed(e))
	roll_log.removed.connect(func(id: String):
		for c in feed_box.get_children():
			if c.get_meta("id") == id:
				feed_box.remove_child(c)
				c.queue_free())
	roll_log.changed.connect(func(e: Dictionary):  # (such as a creature's name that is shown now)
		for c in feed_box.get_children():
			if c.get_meta("id") == str(e["id"]):
				c.get_child(0).free()
				c.add_child(_feed_row(e, false)))

	panel = PanelContainer.new()
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.93)
	bg.border_color = Color(0.9, 0.75, 0.2)
	bg.set_border_width_all(2)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)
	name_label = _label(box, 13, Color(0.8, 0.8, 0.85))
	title_label = _label(box, 20, Color(1, 0.9, 0.5))
	text_label = _label(box, 15, Color.WHITE)
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.custom_minimum_size = Vector2(380, 0)
	choice_box = VBoxContainer.new()
	box.add_child(choice_box)
	note_label = _label(box, 13, Color(0.8, 0.8, 0.85))
	panel.visible = false
	place()
	InputActions.on_changed(_show)


# Where it all is in the GM's view. While somebody plays, the HUD (hud.gd) places both.
func place() -> void:
	for c in [top, panel]:
		c.scale = Vector2.ONE
		c.visible = c == top or not _open().is_empty()
	top.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 0)
	top.offset_top = 64  # under the GM's top bar
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 0)
	panel.offset_top = -96
	panel.offset_bottom = -96


func _label(parent: Node, size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


# Left the game, or the scene.
func reset(scene_only := false) -> void:
	waiting = []
	for c in feed_box.get_children():
		feed_box.remove_child(c)
		c.queue_free()
	if not scene_only:
		making = []
		prompts.clear()
		answered.clear()
	_show()
	_show_waiting()


# After a lost connection: questions that are still open are sent again. all: also those to trade,
# which end when we are gone.
func forget(all: bool) -> void:
	prompts = prompts.filter(func(p): return not all and int(p.get("id", 0)) < 0)
	answered.clear()
	_show()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"prompt":
			if not msg.get("choices") is Array:
				return
			prompts = prompts.filter(func(p): return int(p.get("id", 0)) != int(msg.get("id", 0)))
			prompts.append(msg)
			_show()
		"prompt-done":
			prompts = prompts.filter(func(p): return int(p.get("id", 0)) != int(msg.get("id", 0)) or int(p.get("step", 0)) > int(msg.get("step", 0)))
			_show()
		"waiting":
			waiting = msg["list"] if msg.get("list") is Array else []
			waiting_scene = str(msg.get("scene", ""))
			_show_waiting()
		"making-list":
			making = msg["names"] if msg.get("names") is Array else []
			_show_waiting()


# A question that this game asks itself: then(choice id). Before any other.
func ask_here(question: Dictionary, then: Callable) -> void:
	drop_here()
	prompts.push_front(question.merged({"id": HERE, "step": 1, "then": then}))
	_show()


func drop_here() -> void:
	prompts = prompts.filter(func(p): return not p.has("then"))
	_show()


# An answer the rules bot couldn't carry out: it may be tried again.
func on_error() -> void:
	answered.clear()
	_show()


func _open() -> Dictionary:
	for p in prompts:
		if not answered.has("%d %d" % [int(p.get("id", 0)), int(p.get("step", 0))]):
			return p
	return {}


func _show() -> void:
	var p := _open()
	panel.visible = not p.is_empty()
	for c in choice_box.get_children():
		choice_box.remove_child(c)
		c.queue_free()
	if p.is_empty():
		return
	name_label.text = str(p.get("name", ""))
	title_label.text = str(p.get("title", ""))
	text_label.text = str(p.get("text", ""))
	text_label.visible = text_label.text != ""
	note_label.text = str(p.get("note", ""))
	if bool(p.get("hidden", false)):
		note_label.text += ("\n" if note_label.text != "" else "") + "Only the GM sees this roll."
	note_label.visible = note_label.text != ""
	var i := 0
	for c in p["choices"]:
		if not c is Dictionary:
			continue
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var hint := str(c.get("hint", "")) if c.get("hint") != null else ""
		var key: String = InputActions.key_text(KEYS[i]) if i < KEYS.size() and playing.call() else ""
		b.text = ("%s   " % key if key != "" else "") + str(c.get("label", "?")) + ("   (%s)" % hint if hint != "" else "")
		b.pressed.connect(_pick.bind(int(p.get("id", 0)), int(p.get("step", 0)), str(c.get("id", ""))))
		choice_box.add_child(b)
		i += 1
	panel.reset_size()


func _pick(id: int, step: int, choice: String) -> void:
	answered["%d %d" % [id, step]] = true
	var own := prompts.filter(func(p): return int(p.get("id", 0)) == id and p.has("then"))
	if own.is_empty():
		send.call({"type": "prompt-answer", "id": id, "step": step, "choice": choice})
	else:  # a question of this screen's own (ask_here)
		prompts.erase(own[0])
		answered.clear()
		own[0]["then"].call(choice)
	_show()


# The keys of the choices. True if the event was one of them.
func handle_event(event: InputEvent) -> bool:
	var p := _open()
	if p.is_empty() or not event is InputEventKey or event.echo:
		return false
	for i in mini(KEYS.size(), choice_box.get_child_count()):
		if event.is_action_pressed(KEYS[i], false, true):
			(choice_box.get_child(i) as Button).pressed.emit()
			return true
	return false


func _show_waiting() -> void:
	for c in wait_box.get_children():
		wait_box.remove_child(c)
		c.queue_free()
	if is_gm.call() and not making.is_empty():
		var m := _label(wait_box, 15, Color(1, 0.9, 0.5))
		_outline(m)
		m.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		m.text = "Making a character: " + ", ".join(making.map(func(n): return str(n)))
	for w in waiting:
		if not w is Dictionary:
			continue
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wait_box.add_child(row)
		var l := _label(row, 15, Color(1, 0.9, 0.5))
		_outline(l)
		l.text = "Waiting for %s%s" % [str(w.get("name", "?")), " (disconnected)" if bool(w.get("away", false)) else ""]
		if is_gm.call():
			if str(w.get("title", "")) != "":
				l.text += ": " + str(w["title"])
			var id := int(w.get("id", 0))
			_gm_button(row, "Roll for them", "Makes this roll and all that follow from it (dodge, armor and so on), without spending anything.",
				{"type": "flow-roll", "id": id})
			if bool(w.get("hidden", false)):
				_gm_button(row, "Show roll", "The players don't see this roll. Press to let everyone see it, and those that follow from it.", {"type": "flow-hide", "id": id, "on": false})
			else:
				_gm_button(row, "Hide roll", "Only you see this roll and those that follow from it: dice, target number and result. The players still see what comes of it, such as damage.", {"type": "flow-hide", "id": id, "on": true})
			if not bool(w.get("keep", false)):
				_gm_button(row, "Call off", "Ends this attack or roll. Nothing more is rolled for it.", {"type": "flow-cancel", "id": id})
	if is_gm.call() and waiting.size() > 1:
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		wait_box.add_child(row)
		_gm_button(row, "Roll for everyone", "Makes all the rolls that are waited for.", {"type": "flow-roll", "scene": waiting_scene})


func _gm_button(row: Node, text: String, tip: String, msg: Dictionary) -> void:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func(): send.call(msg))
	row.add_child(b)


func _feed_row(e: Dictionary, rolling: bool) -> Control:
	var row := RollLog.row(e, rolling, true)
	if playing.call():
		for c in row.get_children():
			if c is Label:
				c.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			elif c is HFlowContainer:
				c.alignment = FlowContainer.ALIGNMENT_CENTER
	for c in row.find_children("*", "Control", true, false):
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE  # it must not take clicks from the game
	return row


# A new roll: its dice tumble for a moment, and it goes after a while.
func _feed(e: Dictionary) -> void:
	var p := PanelContainer.new()
	p.set_meta("id", str(e["id"]))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	if playing.call():
		# On the player's screen plain outlined lines, no box.
		p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	else:
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0.05, 0.05, 0.06, 0.6)
		bg.set_corner_radius_all(4)
		bg.set_content_margin_all(6)
		p.add_theme_stylebox_override("panel", bg)
	p.add_child(_feed_row(e, true))
	feed_box.add_child(p)
	while feed_box.get_child_count() > FEED_LINES:
		var old := feed_box.get_child(0)
		feed_box.remove_child(old)
		old.queue_free()
	var tw := p.create_tween()
	tw.tween_property(p, "modulate:a", 0.0, 1.0).set_delay(FEED_SECONDS)
	tw.tween_callback(p.queue_free)


func _outline(l: Label) -> void:
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
