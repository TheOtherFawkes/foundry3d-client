extends HFlowContainer
# The top of the Character window: its title, its tabs and Close. The window is two panels that show in
# turn, the character sheet (sheet.gd) and the Look tab (look_editor.gd): both have one of these.

const InputActions := preload("res://input_actions.gd")
const TITLE := "CHARACTER   ({sheet} or {cancel} closes)"
const LOOK := "look"           # the game's own tabs; the others come from the rules module
const STORY := "story"

signal picked(id: String)
signal closed

var title := Label.new()       # the window is dragged by it
var skin := Callable()         # -> hud_skin.gd: what the open tab looks like. Without it: Godot's own pressed button
var buttons := {}              # id -> Button
var current := ""
var _names := {}
var _marked := {}


func _init() -> void:
	InputActions.bind_text(title, "text", TITLE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(title)
	var close := Button.new()
	close.text = "Close"
	close.focus_mode = Control.FOCUS_NONE
	close.pressed.connect(func(): closed.emit())
	add_child(close)


# list: [[id, name], ...], in order.
func set_tabs(list: Array) -> void:
	if list == _names.keys().map(func(k): return [k, _names[k]]):
		return
	for id in buttons:
		remove_child(buttons[id])
		buttons[id].queue_free()
	buttons = {}
	_names = {}
	for t in list:
		var id := str(t[0])
		if buttons.has(id):
			continue
		var b := Button.new()
		b.text = str(t[1])
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): picked.emit(id))
		if id == LOOK:
			InputActions.bind_text(b, "tooltip_text", "How your character looks ({look})")
		elif id == STORY:
			b.tooltip_text = "Who your character is, and your notes"
		add_child(b)
		move_child(b, buttons.size() + 1)  # (after the title, before Close)
		buttons[id] = b
		_names[id] = str(t[1])
	for id in _marked:
		mark(id, _marked[id])
	show_current(current)


func show_current(id: String) -> void:
	current = id
	for k in buttons:
		var b: Button = buttons[k]
		for s in ["normal", "hover", "pressed"]:
			b.remove_theme_stylebox_override(s)
		for s in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.remove_theme_color_override(s)
		if k != id or not skin.is_valid():
			continue
		for s in ["normal", "hover", "pressed"]:
			b.add_theme_stylebox_override(s, skin.call().box("chip_on"))
		for s in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(s, skin.call().color("on_accent"))


# Something on this tab isn't saved yet.
func mark(id: String, on: bool) -> void:
	_marked[id] = on
	if buttons.has(id):
		buttons[id].text = _names[id] + (" *" if on else "")
