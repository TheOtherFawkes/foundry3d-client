extends RefCounted
# How the player's screen looks: colours, fonts, frames and pictures. A skin is a
# folder skins/<name>/ with a skin.json; the game system's rules module names it
# (rules-bot/systems/<id>/data/hud.json, "skin"). Without one, or without this
# folder, the plain look below is used. Whatever a skin leaves out stays plain.
#
# skin.json:
#   colors  text, dim, accent, on_accent (text on an accent plate), good, bad, outline
#   fonts   title, text (files), bold (0 = as it is), text_size, title_size (factors)
#   boxes   window, button, button_hover, button_pressed, button_off, slot,
#           slot_empty, slot_hover, chip, chip_on: [picture, edge, padding]; the edge
#           (pixels) keeps its size, the middle repeats
#   health  empty, full, ring (pictures of one size)      dots  on, off

const DIR := "res://skins/"
const PLAIN := {"text": "f0f0f0", "dim": "b4b4bc", "accent": "f0c832", "on_accent": "101010",
	"good": "a8f0a0", "bad": "ff9478", "outline": "000000"}
const PLAIN_BOXES := {  # fill, edge
	"window": ["212126f5", "474752"], "button": ["2c2c33", "4a4a55"], "button_hover": ["3c3c46", "f0c832"],
	"button_pressed": ["1c1c20", "f0c832"], "button_off": ["25252a99", "3a3a42"], "slot": ["18181cd9", "60606c"],
	"slot_empty": ["18181c66", "50505a"], "slot_hover": ["3c3c46", "f0c832"], "chip": ["18181cd9", "474752"], "chip_on": ["f0c832", "f0c832"]}

var skin_name := ""
var data := {}
var _boxes := {}
var _pictures := {}
var _font: Font
var _title: Font
var _theme: Theme


func _init(id := "") -> void:
	var file := DIR + id + "/skin.json"
	if id != "" and id.is_valid_filename() and ResourceLoader.exists(file):
		var j = load(file)
		if j is JSON and j.data is Dictionary:
			data = j.data
			skin_name = id
	_font = _load_font("text", float(_part("fonts").get("bold", 0.0)))
	_title = _load_font("title", 0.0)


func _part(key: String) -> Dictionary:
	return data[key] if data.get(key) is Dictionary else {}


func _res(file) -> Resource:
	var p := DIR + skin_name + "/" + str(file)
	if skin_name == "" or not file is String or not ResourceLoader.exists(p):
		return null
	return load(p)


func _load_font(which: String, bold: float) -> Font:
	var f = _res(_part("fonts").get(which))
	if not f is Font:
		return null
	var v := FontVariation.new()
	v.base_font = f
	v.variation_embolden = bold
	v.fallbacks = [ThemeDB.fallback_font]  # letters and signs the font doesn't have
	return v


func color(key: String) -> Color:
	return Color.from_string(str(_part("colors").get(key, "")), Color(str(PLAIN.get(key, "ffffff"))))


# (Kept, or a picture that is only drawn would be gone before it is on the screen.)
func picture(part: String, key: String) -> Texture2D:
	var id := part + "/" + key
	if not _pictures.has(id):
		_pictures[id] = _res(_part(part).get(key)) as Texture2D
	return _pictures[id]


# A frame to put behind something.
func box(key: String) -> StyleBox:
	if _boxes.has(key):
		return _boxes[key]
	var out: StyleBox
	var b = _part("boxes").get(key)
	var tex = _res(b[0]) if b is Array and b.size() >= 3 else null
	if tex is Texture2D:
		var s := StyleBoxTexture.new()
		s.texture = tex
		s.set_texture_margin_all(float(b[1]))
		s.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
		s.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE
		s.content_margin_left = float(b[2]) + 3
		s.content_margin_right = float(b[2]) + 3
		s.content_margin_top = float(b[2])
		s.content_margin_bottom = float(b[2])
		out = s
	else:
		var p: Array = PLAIN_BOXES.get(key, PLAIN_BOXES["window"])
		var f := StyleBoxFlat.new()
		f.bg_color = Color(str(p[0]))
		f.border_color = Color(str(p[1]))
		f.set_border_width_all(1)
		f.set_corner_radius_all(4)
		f.set_content_margin_all(2 if key == "window" else 6)
		out = f
	_boxes[key] = out
	return out


# A label that can be read on any background.
func style(l: Label, size: int, col := "text", title := false) -> Label:
	var f := _title if title else _font
	if f != null:
		l.add_theme_font_override("font", f)
	else:
		l.remove_theme_font_override("font")
	l.add_theme_font_size_override("font_size", roundi(size * float(_part("fonts").get("title_size" if title else "text_size", 1.0))))
	l.add_theme_color_override("font_color", color(col))
	l.add_theme_color_override("font_outline_color", color("outline"))
	l.add_theme_constant_override("outline_size", 6)
	return l


func style_button(b: Button, base := "button") -> void:
	var empty := base == "slot_empty"
	var kind := base.get_slice("_", 0)
	b.add_theme_stylebox_override("normal", box(base))
	b.add_theme_stylebox_override("hover", box(kind + "_hover"))
	b.add_theme_stylebox_override("pressed", box(kind + "_hover"))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.add_theme_color_override("font_color", color("dim" if empty else "text"))


# An empty tick box that can be seen on a dark window (Godot's own is nearly black).
func empty_box() -> Texture2D:
	var i := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	i.fill_rect(Rect2i(1, 1, 14, 14), color("dim"))
	i.fill_rect(Rect2i(2, 2, 12, 12), Color(0, 0, 0, 0.6))
	return ImageTexture.create_from_image(i)


# For the player's windows (sheet, macros, characters ...). null = the plain look, which is the game's own.
func theme() -> Theme:
	if skin_name == "":
		return null
	if _theme != null:
		return _theme
	var t := Theme.new()
	_theme = t
	if _font != null:
		t.default_font = _font
		t.default_font_size = roundi(16 * float(_part("fonts").get("text_size", 1.0)))
	for type in ["PanelContainer", "PopupPanel", "PopupMenu"]:
		t.set_stylebox("panel", type, box("window"))
	t.set_stylebox("panel", "AcceptDialog", box("window"))
	for type in ["Button", "OptionButton"]:
		for s in [["normal", "button"], ["hover", "button_hover"], ["pressed", "button_pressed"], ["disabled", "button_off"]]:
			t.set_stylebox(s[0], type, box(s[1]))
		t.set_stylebox("focus", type, StyleBoxEmpty.new())
	for type in ["Button", "OptionButton", "CheckBox", "Label", "ItemList", "PopupMenu", "LineEdit", "TextEdit", "TabBar"]:
		t.set_color("font_color", type, color("text"))
	for type in ["Button", "OptionButton"]:
		for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			t.set_color(c, type, color("on_accent") if c != "font_focus_color" else color("text"))
		t.set_color("font_disabled_color", type, color("dim"))
	for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		t.set_color(c, "CheckBox", color("accent"))
		t.set_color(c, "CheckButton", color("accent"))
	t.set_icon("unchecked", "CheckBox", empty_box())
	for type in ["CheckBox", "CheckButton"]:  # (else they get the plates of the buttons)
		for s in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
			t.set_stylebox(s, type, StyleBoxEmpty.new())
	var pick := StyleBoxFlat.new()
	pick.bg_color = color("accent")
	for s in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
		t.set_stylebox(s, "ItemList", pick)
	t.set_color("font_selected_color", "ItemList", color("on_accent"))
	t.set_color("font_hovered_selected_color", "ItemList", color("on_accent"))
	t.set_stylebox("hover", "PopupMenu", pick)
	t.set_color("font_hover_color", "PopupMenu", color("on_accent"))
	return t
