extends CanvasLayer
# Game menu > Edit HUD: every piece of the player's screen gets a frame. Drag it,
# wheel or its corner = size, and the window lists all of them. Every change counts
# (and is saved) at once. The pieces themselves are hud.gd's.

const InputActions := preload("res://input_actions.gd")
const CORNER := 14.0

var hud
var area: Control
var window: PanelContainer
var list: GridContainer
var bar_row: HFlowContainer
var pick := ""
var grab := Vector2.ZERO        # where in the piece it was taken
var doing := ""                # "", "move" or "size"
var win_drag := false


func _ready() -> void:
	layer = 25                 # over the roll window and the game's other panels
	visible = false
	area = Control.new()
	area.set_anchors_preset(Control.PRESET_FULL_RECT)
	area.draw.connect(_draw_frames)
	area.gui_input.connect(_on_input)
	add_child(area)
	window = PanelContainer.new()
	window.gui_input.connect(_on_window_input)
	add_child(window)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	window.add_child(margin)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(box)
	var title := Label.new()
	InputActions.bind_text(title, "text", "EDIT HUD   ({cancel} closes)\nDrag a piece to move it. Wheel, or drag its\ncorner: size. Untick what you don't want.")
	box.add_child(title)
	list = GridContainer.new()
	list.columns = 2
	box.add_child(list)
	bar_row = HFlowContainer.new()
	box.add_child(bar_row)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "More hotkeys", "One more bar of hotkeys.", func(): _select(hud.add_bar()))
	_button(row, "Reset", "Every piece back to where the game system's rules put it.", func():
		hud.reset_layout()
		_select(""))
	_button(row, "Done", "Back to the game.", close)


func _button(parent: Node, text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func is_open() -> bool:
	return visible


func open() -> void:
	visible = true
	window.theme = hud.skin.theme()
	window.add_theme_stylebox_override("panel", hud.skin.box("window"))
	_select("")
	window.reset_size()
	window.position = (area.size - window.size) * Vector2(0.5, 0.42)


func close() -> void:
	visible = false
	doing = ""


func _process(_delta: float) -> void:
	if visible:
		area.queue_redraw()


func _select(id: String) -> void:
	pick = id
	for c in list.get_children() + bar_row.get_children():
		c.get_parent().remove_child(c)
		c.queue_free()
	for i in _all():
		if i in hud.ALWAYS:
			continue
		var c := CheckBox.new()
		c.text = hud.title_of(i)
		c.tooltip_text = "Show this piece."
		c.add_theme_icon_override("unchecked", hud.skin.empty_box())
		c.focus_mode = Control.FOCUS_NONE
		c.button_pressed = not bool(hud.place_of(i).get("hidden", false))
		c.toggled.connect(func(on: bool): hud.change(i, {"hidden": not on}))
		list.add_child(c)
	if not id.begins_with("hotbar_"):
		var l := Label.new()
		l.text = "Click a hotkey bar for its number of keys."
		bar_row.add_child(l)
	else:
		var l := Label.new()
		l.text = "%s: %d keys" % [hud.title_of(id), int(hud.place_of(id).get("slots", 3))]
		bar_row.add_child(l)
		_button(bar_row, " - ", "One key less in this bar.", func():
			hud.resize_bar(id, -1)
			_select(id))
		_button(bar_row, " + ", "One key more in this bar.", func():
			hud.resize_bar(id, 1)
			_select(id))
		_button(bar_row, "Turn", "This bar upright or lying down.", func(): hud.change(id, {"vertical": not bool(hud.place_of(id).get("vertical", false))}))
	window.reset_size()


# Every piece this screen can have: the way back to the GM's view is only for the GM's Play as, the portraits for players.
func _all() -> Array:
	var skip := "party" if hud.pieces["return_gm"]["on"] else "return_gm"
	return hud.ids().filter(func(i): return i != skip)


func _shown() -> Array:
	return _all().filter(func(i): return not bool(hud.place_of(i).get("hidden", false)) or i in hud.ALWAYS)


# The smallest piece under the mouse, so none hides behind a big one.
func _at(p: Vector2) -> String:
	var best := ""
	for i in _shown():
		var r: Rect2 = hud.rect_of(i).grow(3)
		if r.has_point(p) and (best == "" or r.get_area() < hud.rect_of(best).get_area()):
			best = i
	return best


func _on_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var id := _at(e.position)
		if id != "":
			hud.change(id, {"scale": snappedf(hud.scale_of(id) * (1.08 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1 / 1.08), 0.01)})
	elif e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if not e.pressed:
			doing = ""
			hud.save_own()
			return
		var id := _at(e.position)
		_select(id)
		if id == "":
			return
		var r: Rect2 = hud.rect_of(id)
		grab = e.position - r.position
		doing = "size" if (r.end - e.position).x < CORNER and (r.end - e.position).y < CORNER else "move"
	elif e is InputEventMouseMotion and doing != "":
		var r: Rect2 = hud.rect_of(pick)
		if doing == "size":
			var one: Vector2 = r.size / hud.scale_of(pick)
			hud.change(pick, {"scale": snappedf(maxf(0.2, (e.position - r.position).x / one.x), 0.01)}, false)
		elif pick != "crosshair":  # it marks the middle of the view, where you aim
			hud.move_to(pick, e.position - grab, false)


func _on_window_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		win_drag = e.pressed
	elif e is InputEventMouseMotion and win_drag:
		window.position += e.relative


func _draw_frames() -> void:
	area.draw_rect(Rect2(Vector2.ZERO, area.size), Color(0, 0, 0, 0.35))
	var font := ThemeDB.fallback_font
	for i in _shown():
		var r: Rect2 = hud.rect_of(i)
		var c: Color = hud.skin.color("accent") if i == pick else Color(1, 1, 1, 0.6)
		area.draw_rect(r, Color(c, 0.12))
		area.draw_rect(r, c, false, 2.0 if i == pick else 1.0)
		area.draw_rect(Rect2(r.end - Vector2(8, 8), Vector2(8, 8)), c)
		var at := r.position + Vector2(4, 13)
		area.draw_string_outline(font, at, hud.title_of(i), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, Color.BLACK)
		area.draw_string(font, at, hud.title_of(i), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, c)
