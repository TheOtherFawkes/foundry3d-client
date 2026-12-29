extends PopupPanel
# A small window with every object there is, by tag, pack or name: what a creature is to
# look like (the Creature tool, New creature, the character editor).

const AssetBrowser := preload("res://asset_browser.gd")
const GameWindow := preload("res://game_window.gd")
const Props := preload("res://props.gd")
const Models := preload("res://models.gd")
const ObjectFigure := preload("res://object_figure.gd")
const CustomModels := preload("res://custom_models.gd")

var _browser: AssetBrowser
var _done: Callable


# Opens under the control that asks; done gets the kind of each one clicked. The window
# stays open, so one can look at several.
func open(from: Control, now: String, done: Callable) -> void:
	_done = done
	if _browser == null:
		var back := StyleBoxFlat.new()
		back.bg_color = Color(0.09, 0.09, 0.1)
		back.border_color = Color(0.4, 0.42, 0.48)
		back.set_border_width_all(1)
		back.set_content_margin_all(10)
		add_theme_stylebox_override("panel", back)
		_browser = AssetBrowser.new()
		add_child(_browser)
		_browser.setup("object", "Search objects (name, tag or pack)", 300.0)
		_browser.picked.connect(func(id: String): _done.call(id))
		GameWindow.keep_popup(self, "objects")
	_browser.set_items(bodies())  # (the lists of a player arrive after joining)
	_browser.set_current(now)
	var size := GameWindow.popup_size(self, "objects", Vector2i(120, 0))
	var room := Vector2i(from.get_viewport().get_visible_rect().size)
	var at := Vector2i(from.get_screen_position() + Vector2(0, from.size.y))
	popup(Rect2i(at.clamp(Vector2i.ZERO, (room - size).max(Vector2i.ZERO)), size))


# The game's own objects and the asset library's models.
static func all() -> Array:
	var list := []
	for k in Props.KINDS:
		list.append({"id": k, "name": k, "label": Props.label(k), "pack": "Built-in objects"})
	for m in Models.list():
		list.append({"id": m["kind"], "name": m["name"], "label": m["name"],
				"pack": str(m["source"]) + (" (external)" if m["external"] else "")})
	return list


# Those, and the models imported on this computer: for creatures.
static func bodies() -> Array:
	var list := []
	for k in ObjectFigure.imports():
		list.append({"id": k, "name": ObjectFigure.label(k), "label": ObjectFigure.label(k), "pack": "Your imported models"})
	for m in CustomModels.shared:
		if m["whole"] and not ObjectFigure.imports().has("model:" + m["id"]):
			list.append({"id": "model:" + m["id"], "name": m["name"], "label": m["name"], "pack": "Shared models"})
	return list + all()
