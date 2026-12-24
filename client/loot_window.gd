extends CanvasLayer
# What a body carries (E next to it): Take for each thing, Take all. The rules bot says what
# is on it and moves the things in Foundry; the list follows whatever others take meanwhile.
# Nothing here knows a game system.

const InputActions := preload("res://input_actions.gd")

const WIDTH := 420.0

var send: Callable             # set by main: sends a message to the rules bot
var who := {}                  # the body we look at: {userId} or {id}; empty = closed
var panel: PanelContainer
var title: Label
var rows: VBoxContainer
var scroll: ScrollContainer
var status: Label
var all_button: Button
var _wait := false             # until the answer to our last Take


func _ready() -> void:
	var box := _frame()
	title = _label(box, "")
	scroll = _list(box)
	rows = scroll.get_child(0)
	status = _status(box)
	var foot := HBoxContainer.new()
	box.add_child(foot)
	all_button = _button(foot, "Take all", func(): _take({"all": true}))
	all_button.tooltip_text = "Everything on the body goes to your character."
	all_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var shut := _button(foot, "Close", close)
	shut.tooltip_text = "Leave the body as it is."


# The window itself, in the middle of the screen (trade_window.gd is made of the same parts).
func _frame() -> VBoxContainer:
	layer = 16
	visible = false
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.97)
	bg.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)
	return box


func _list(parent: Control) -> ScrollContainer:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(s)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.add_child(v)
	return s


func _status(parent: Control) -> Label:
	var l := _label(parent, "")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = WIDTH
	l.max_lines_visible = 4  # (Take all on a full bag)
	return l


func is_open() -> bool:
	return visible


# Asks for what is on it; the window opens with the answer.
func look(at: Dictionary) -> void:
	who = at
	send.call({"type": "body-look", "who": who})


func close() -> void:
	if not who.is_empty():
		send.call({"type": "body-close"})
	forget()


# Without telling the bot: it closed it, or we left.
func forget() -> void:
	who = {}
	visible = false
	_wait = false


func on_message(msg: Dictionary) -> void:
	if str(msg.get("type", "")) == "body-closed":
		forget()
		return
	var from = msg.get("who")
	if who.is_empty() or not from is Dictionary or from.get("userId", "") != who.get("userId", "") or from.get("id", "") != who.get("id", ""):
		return  # we went on meanwhile
	var items: Array = msg["items"] if msg.get("items") is Array else []
	var money: Array = msg["money"] if msg.get("money") is Array else []
	title.text = "%s   (%s closes)" % [str(msg.get("name", "")), InputActions.key_text("cancel")]
	for c in rows.get_children():
		rows.remove_child(c)
		c.queue_free()
	for m in money:
		_row("%s: %d" % [str(m.get("label", "")), int(m.get("n", 0))], "", "", {"money": [str(m.get("path", ""))]})
	for i in items:
		var n := int(i.get("n", 1))
		_row(str(i.get("name", "?")) + (" (x%d)" % n if n != 1 else ""), str(i.get("type", "")), str(i.get("text", "")), {"items": [str(i.get("id", ""))]})
	var empty := items.is_empty() and money.is_empty()
	if empty:
		_label(rows, "There is nothing on this body.")
	all_button.disabled = empty
	var note := str(msg.get("note", ""))
	if note != "" or not visible:
		status.text = note
	status.visible = status.text != ""
	_wait = false
	visible = true
	_fit.call_deferred()


func on_error(text: String) -> void:
	_wait = false
	if visible:
		status.text = text
		status.visible = true


# As tall as the list, but never taller than the screen allows.
func _fit() -> void:
	scroll.custom_minimum_size = Vector2(WIDTH, minf(rows.get_combined_minimum_size().y, get_viewport().get_visible_rect().size.y * 0.55))
	panel.reset_size()
	await get_tree().process_frame  # (a wrapped text knows its height only now)
	panel.reset_size()


func _take(what: Dictionary) -> void:
	if _wait or who.is_empty():
		return
	_wait = true
	send.call({"type": "body-take", "who": who}.merged(what))
	get_tree().create_timer(3.0).timeout.connect(func(): _wait = false)  # no answer: it can be tried again


func _row(text: String, kind: String, more: String, what: Dictionary) -> void:
	var row := HBoxContainer.new()
	rows.add_child(row)
	var l := _label(row, text + ("   " + kind if kind != "" else ""))
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	l.tooltip_text = text + ("\n" + more.left(600) if more != "" else "")
	_button(row, "Take", _take.bind(what)).tooltip_text = "Your character takes this."


func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	parent.add_child(l)
	return l


func _button(parent: Control, text: String, press: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(press)
	parent.add_child(b)
	return b
