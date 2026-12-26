extends RefCounted
# How the opening screens look (main.gd _build_ui: GM or player, server, log-in): dark plates with a
# gold rim and gold letters, after our own picture behind them (splash/default.jpg). They stand low
# on the screen, so that the title and the die of that picture stay in sight.

const FONT := preload("res://splash/LiberationSerif-Bold.ttf")
const GOLD := Color("c9984f")
const BRIGHT := Color("f6d9a0")
const TEXT := Color("ecdcc0")
const DIM := Color("a8977c")
const BOTTOM := 0.97  # of the screen's height

static var _theme: Theme


static func _plate(fill: Color, rim: Color, width := 1, pad := 8.0, radius := 3) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = rim
	s.set_border_width_all(width)
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(pad)
	s.content_margin_left = pad + 4
	s.content_margin_right = pad + 4
	return s


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	_theme = t
	var window := _plate(Color("100e10f0"), GOLD, 2, 4)
	window.shadow_color = Color(0, 0, 0, 0.6)
	window.shadow_size = 14
	for type in ["PanelContainer", "PopupPanel", "AcceptDialog"]:
		t.set_stylebox("panel", type, window)
	t.set_stylebox("panel", "PopupMenu", _plate(Color("171317"), GOLD, 1, 6))
	t.set_stylebox("panel", "TooltipPanel", _plate(Color("171317"), GOLD, 1, 5))
	t.set_color("font_color", "TooltipLabel", TEXT)
	var hover := _plate(Color("5a3a1c"), BRIGHT)
	hover.shadow_color = Color(1.0, 0.62, 0.2, 0.35)  # candle light
	hover.shadow_size = 7
	for type in ["Button", "OptionButton", "MenuButton"]:
		t.set_font("font", type, FONT)
		t.set_stylebox("normal", type, _plate(Color("33241a"), GOLD))
		t.set_stylebox("hover", type, hover)
		t.set_stylebox("pressed", type, _plate(Color("1d130c"), BRIGHT))
		t.set_stylebox("hover_pressed", type, hover)
		t.set_stylebox("disabled", type, _plate(Color("1f1b1a"), Color("5b4a34")))
		var ring := _plate(Color.TRANSPARENT, BRIGHT)
		ring.draw_center = false
		t.set_stylebox("focus", type, ring)
		t.set_color("font_color", type, TEXT)
		for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			t.set_color(c, type, BRIGHT)
		t.set_color("font_disabled_color", type, DIM)
	for type in ["Label", "CheckBox", "CheckButton"]:
		t.set_color("font_color", type, TEXT)
	for type in ["CheckBox", "CheckButton"]:
		t.set_color("font_hover_color", type, BRIGHT)
		t.set_color("font_pressed_color", type, BRIGHT)
		t.set_color("font_hover_pressed_color", type, BRIGHT)
		for b in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:  # (else the plates of the buttons)
			t.set_stylebox(b, type, StyleBoxEmpty.new())
	t.set_icon("unchecked", "CheckBox", _box(false))  # (Godot's own empty box is black on black here)
	t.set_icon("checked", "CheckBox", _box(true))
	t.set_stylebox("panel", "TabContainer", _plate(Color("0b090bcc"), Color("5b4a34"), 1, 4))
	t.set_color("font_selected_color", "TabContainer", BRIGHT)
	t.set_color("font_unselected_color", "TabContainer", DIM)
	t.set_color("font_hovered_color", "TabContainer", TEXT)
	t.set_font("font", "TabContainer", FONT)
	t.set_stylebox("tab_selected", "TabContainer", _plate(Color("33241a"), GOLD, 1, 5))
	t.set_stylebox("tab_unselected", "TabContainer", _plate(Color("171317"), Color("5b4a34"), 1, 5))
	t.set_stylebox("tab_hovered", "TabContainer", _plate(Color("2a1e16"), GOLD, 1, 5))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", BRIGHT)
	t.set_stylebox("hover", "PopupMenu", _plate(Color("5a3a1c"), Color.TRANSPARENT, 0, 2))
	var field := _plate(Color("070608"), Color("7d6138"), 1, 6)
	for type in ["LineEdit", "ItemList"]:
		t.set_color("font_color", type, TEXT)
		t.set_stylebox("normal" if type == "LineEdit" else "panel", type, field)
		var on := _plate(Color.TRANSPARENT, BRIGHT)
		on.draw_center = false
		t.set_stylebox("focus", type, on)
	t.set_color("font_placeholder_color", "LineEdit", DIM)
	t.set_color("caret_color", "LineEdit", BRIGHT)
	t.set_color("font_hovered_color", "ItemList", BRIGHT)
	for c in ["font_selected_color", "font_hovered_selected_color"]:
		t.set_color(c, "ItemList", BRIGHT)
	for s in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
		t.set_stylebox(s, "ItemList", _plate(Color("5a3a1c"), GOLD, 1, 2))
	t.set_stylebox("hovered", "ItemList", _plate(Color("2a1e16"), Color.TRANSPARENT, 0, 2))
	return t


# A box to tick: a gold frame, filled when it is ticked.
static func _box(on: bool) -> ImageTexture:
	var img := Image.create_empty(18, 18, false, Image.FORMAT_RGBA8)
	img.fill(GOLD)
	img.fill_rect(Rect2i(2, 2, 14, 14), Color("070608"))
	if on:
		img.fill_rect(Rect2i(5, 5, 8, 8), BRIGHT)
	return ImageTexture.create_from_image(img)


# One of the screens: dressed, in the middle low on the screen, growing upwards.
static func place(panel: Control) -> void:
	panel.theme = theme()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = BOTTOM
	panel.anchor_bottom = BOTTOM
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN


# What happens, under the buttons: takes no room while it says nothing.
class Status extends Label:
	func _init() -> void:
		horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		custom_minimum_size.x = 320

	func _process(_delta: float) -> void:
		if visible != (text != ""):
			visible = text != ""


# The words above a field.
static func heading(l: Label, size := 17) -> Label:
	l.add_theme_font_override("font", FONT)
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", GOLD.lightened(0.2))
	return l


# The picked one of a few buttons beside each other.
static func chosen() -> StyleBoxFlat:
	return _plate(Color("7a5524"), BRIGHT)


# The button that goes on.
static func main_button(b: Button, width := 200.0, size := 22) -> Button:
	b.custom_minimum_size.x = width
	b.add_theme_font_size_override("font_size", size)
	return b


# Which version this is (project.godot, application/config/version), top right on the picture.
static func version(picture: Control) -> void:
	var l := heading(Label.new(), 16)
	l.name = "Version"
	l.text = str(ProjectSettings.get_setting("application/config/version", ""))
	l.add_theme_stylebox_override("normal", _plate(Color("100e10c0"), Color("5b4a34"), 1, 4))
	picture.add_child(l)
	l.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	l.grow_horizontal = Control.GROW_DIRECTION_BEGIN
