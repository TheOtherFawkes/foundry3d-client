extends Control
# The player's screen while playing (and the GM's in Play as): separate pieces
# that the player can move, resize and hide (Game menu > Edit HUD, hud_editor.gd).
# Nothing here knows a game system. Its rules module says what is in the pieces
# (rules.js "hud", with every sheet), where they are at first and what they look
# like (data/hud.json: "layout", "skin"; see rules-bot/systems/README.md).
#
# A piece's place: the screen point ax, ay (0-1), the piece's own point px, py
# (0-1) that sits there, and x, y pixels from it (see unit()); scale; hidden. Key bars also
# have slots and vertical. What the player changed is saved per game system in
# user://hud/<system id>.json and wins over the module's layout, which wins over LAYOUT.

const Settle := preload("res://settle.gd")
const HudSkin := preload("res://hud_skin.gd")
const Hotbar := preload("res://hotbar.gd")
const StatusIcons := preload("res://status_icons.gd")
const Editor := preload("res://hud_editor.gd")

const LAYOUT := {
	"health": {"ax": 0.5, "ay": 1.0, "px": 0.5, "py": 1.0, "x": 0.0, "y": -10.0},
	"resources": {"ax": 0.5, "ay": 1.0, "px": 0.5, "py": 1.0, "x": 0.0, "y": -118.0},
	"effects": {"ax": 0.5, "ay": 1.0, "px": 0.5, "py": 1.0, "x": 0.0, "y": -150.0},
	"hotbar_left": {"ax": 0.5, "ay": 1.0, "px": 1.0, "py": 1.0, "x": -62.0, "y": -14.0, "slots": 5},
	"hotbar_right": {"ax": 0.5, "ay": 1.0, "px": 0.0, "py": 1.0, "x": 62.0, "y": -14.0, "slots": 5},
	"held_left": {"ax": 0.0, "ay": 1.0, "px": 0.0, "py": 1.0, "x": 18.0, "y": -14.0},
	"held_right": {"ax": 1.0, "ay": 1.0, "px": 1.0, "py": 1.0, "x": -18.0, "y": -14.0},
	"crosshair": {"ax": 0.5, "ay": 0.5, "px": 0.5, "py": 0.5, "x": 0.0, "y": 0.0},
	"target": {"ax": 0.5, "ay": 0.5, "px": 0.5, "py": 0.0, "x": 0.0, "y": 18.0},
	"hint": {"ax": 0.5, "ay": 0.5, "px": 0.5, "py": 0.0, "x": 0.0, "y": 62.0},
	"turns": {"ax": 0.5, "ay": 0.0, "px": 0.5, "py": 0.0, "x": 0.0, "y": 8.0},
	"rolls": {"ax": 0.5, "ay": 0.0, "px": 0.5, "py": 0.0, "x": 0.0, "y": 104.0},
	"prompt": {"ax": 1.0, "ay": 1.0, "px": 1.0, "py": 1.0, "x": -18.0, "y": -84.0},
	"messages": {"ax": 0.0, "ay": 1.0, "px": 0.0, "py": 1.0, "x": 18.0, "y": -76.0},
	"you": {"ax": 1.0, "ay": 0.0, "px": 1.0, "py": 0.0, "x": -12.0, "y": 12.0},
	"party": {"ax": 0.0, "ay": 0.0, "px": 0.0, "py": 0.0, "x": 12.0, "y": 12.0},
	"downloads": {"ax": 1.0, "ay": 0.0, "px": 1.0, "py": 0.0, "x": -12.0, "y": 12.0},
	"return_gm": {"ax": 0.0, "ay": 0.0, "px": 0.0, "py": 0.0, "x": 12.0, "y": 12.0},
	"abilities": {"ax": 0.0, "ay": 0.5, "px": 0.0, "py": 0.5, "x": 12.0, "y": 0.0, "hidden": true},
	"keys": {"ax": 1.0, "ay": 0.5, "px": 1.0, "py": 0.5, "x": -12.0, "y": 0.0, "hidden": true},
}
# What the editor calls them, and the size of the frame while there is nothing in them.
const NAMES := {
	"health": ["Health", 104, 104], "resources": ["Resources", 90, 24], "effects": ["Status effects", 180, 36], "held_left": ["Left hand", 150, 24], "held_right": ["Right hand", 190, 24],
	"crosshair": ["Aim mark", 20, 30], "target": ["Target and distance", 260, 24], "hint": ["Use hint", 180, 24], "turns": ["Turn order", 460, 84],
	"rolls": ["New rolls", 320, 60], "prompt": ["Your roll", 390, 200], "messages": ["Messages", 330, 90], "you": ["Your name", 150, 24], "party": ["Your characters", 150, 90],
	"downloads": ["Downloads", 320, 60], "return_gm": ["Return to GM", 140, 30], "abilities": ["Ability tests", 150, 150], "keys": ["Keys", 320, 300]}
const ALWAYS := ["prompt"]     # the game waits for its answer
const DOT := 22
const DOTS := 12               # more than this many are written as a number

var skin: HudSkin = HudSkin.new()
var hotbar := Hotbar.new()
var editor: Editor
var system := ""               # the game system's id: whose layout this is
var module_layout := {}
var own := {}                  # id -> what the player changed
var pieces := {}               # id -> {node, on}
var bar_ids: Array = []
var lit := false               # our character carries a light
var content := {}              # the last "hud" of the rules
var on_skin: Callable          # set by main: puts the skin on the windows
var on_test: Callable          # set by main: does an action {kind, ...}

var health: Health
var resources: VBoxContainer
var effects: HFlowContainer    # our status effects: picture, name, what it does
var effect_list: Array = []
var _effects_wide := 0.0       # all of them in one line
var _bare := {}                # TextureRect -> path: still without its picture
var held := {}
var crosshair: Label
var target_label: Label
var hint_label: Label
var you_label: Label
var turn_box: VBoxContainer
var turn_chips: HFlowContainer
var turn_label: Label
var turn_order: Array = []
var feed: Feed
var abilities: VBoxContainer


func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	Settle.add(_lay_out)
	add_child(hotbar)
	health = Health.new()
	_piece("health", health, false)
	resources = VBoxContainer.new()
	_piece("resources", resources, false)
	effects = HFlowContainer.new()
	effects.alignment = FlowContainer.ALIGNMENT_CENTER
	effects.mouse_filter = Control.MOUSE_FILTER_IGNORE
	effects.add_theme_constant_override("h_separation", 14)
	_piece("effects", effects, false)
	for side in ["left", "right"]:
		held[side] = _text(17)
		held[side].horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if side == "left" else HORIZONTAL_ALIGNMENT_RIGHT
		_piece("held_" + side, held[side], false)
	crosshair = _text(22)
	crosshair.text = "+"
	_piece("crosshair", crosshair, false)
	target_label = _text(16)
	_piece("target", target_label, false)
	hint_label = _text(17)
	_piece("hint", hint_label, false)
	you_label = _text(17)
	you_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	you_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_piece("you", you_label, false)
	turn_box = VBoxContainer.new()
	turn_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	turn_chips = HFlowContainer.new()
	turn_chips.alignment = FlowContainer.ALIGNMENT_CENTER
	turn_chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	turn_box.add_child(turn_chips)
	turn_label = _text(16)
	turn_box.add_child(turn_label)
	_piece("turns", turn_box, false)
	feed = Feed.new()
	feed.hud = self
	_piece("messages", feed, true)
	abilities = VBoxContainer.new()
	_piece("abilities", abilities, false)
	editor = Editor.new()
	editor.hud = self
	add_child(editor)
	_read_own()
	_restyle()


func _text(_size: int) -> Label:
	var l := Label.new()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.set_meta("size", _size)
	return l


# A piece made here, or one of the game's (main.gd). outside: it stays where it is in the tree.
func _piece(id: String, node: Control, on: bool) -> void:
	add_child(node)
	pieces[id] = {"node": node, "on": on}


func add_piece(id: String, node: Control, on: bool, outside := false) -> void:
	if not outside:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		add_child(node)
	pieces[id] = {"node": node, "on": on, "outside": outside}


func show_piece(id: String, on: bool) -> void:
	pieces[id]["on"] = on


# ---------------- Layout ----------------

func place_of(id: String) -> Dictionary:
	var d: Dictionary = (LAYOUT[id] if LAYOUT.has(id) else LAYOUT["hotbar_right"].merged({"y": -80.0}, true)).duplicate()
	for more in [module_layout.get(id), own.get(id)]:
		if more is Dictionary:
			for k in more:
				if more[k] is float or more[k] is int or more[k] is bool:
					d[k] = more[k]
	return d


func ids() -> Array:
	return pieces.keys()


func title_of(id: String) -> String:
	if NAMES.has(id):
		return NAMES[id][0]
	return {"hotbar_left": "Hotkeys left", "hotbar_right": "Hotkeys right"}.get(id, "Hotkeys " + id.get_slice("_", 1))


func change(id: String, values: Dictionary, save := true) -> void:
	own[id] = (own[id] if own.get(id) is Dictionary else {}).merged(values, true)
	if save:
		save_own()
	if values.has("slots") or values.has("vertical") or values.has("hidden"):
		_make_bars()


func scale_of(id: String) -> float:
	return clampf(float(place_of(id).get("scale", 1.0)), 0.2, 10.0)  # (at 0 it could never be found again)


# Sizes and distances are for a screen up to 900 pixels high; on a higher one everything grows along.
func unit() -> float:
	return maxf(1.0, size.y / 900.0)


# Where a piece is on the screen, or would be.
func rect_of(id: String) -> Rect2:
	var node: Control = pieces[id]["node"]
	var s := node.size * node.scale
	if not node.is_visible_in_tree() or s.x < 8 or s.y < 8:
		var n: Array = NAMES.get(id, ["", 80, 54])
		s = Vector2(n[1], n[2]) * scale_of(id) * unit()
	return Rect2(_make_way(id, Rect2(_spot(place_of(id), s), s)), s)


func _spot(d: Dictionary, s: Vector2) -> Vector2:
	var at := size * Vector2(float(d["ax"]), float(d["ay"])) + Vector2(float(d["x"]), float(d["y"])) * unit() - s * Vector2(float(d["px"]), float(d["py"]))
	# Always somewhere on this screen, whatever its size.
	return at.clamp(Vector2.ZERO, (size - s).max(Vector2.ZERO)).round()


# On a narrow screen the hotkeys need the corners too: what is in the hands goes above them, and the
# messages and the roll question above that.
const UPWARDS := {"held_left": ["hotbar_left"], "held_right": ["hotbar_right"], "messages": ["hotbar_left", "held_left"], "prompt": ["hotbar_right", "held_right"]}

# "You are" goes below the turn order or the downloads if they need its place. None of this for
# what the player put there.
func _make_way(id: String, r: Rect2) -> Vector2:
	if id == "you" and not (own.get(id) is Dictionary and own[id].has("y")):
		for other in ["turns", "downloads"]:
			var node = pieces[other]["node"] if pieces.has(other) else null
			if node != null and node.is_visible_in_tree():
				var o := Rect2(node.position, node.size * node.scale)
				if o.intersects(r):
					r.position.y = o.end.y + 4.0 * unit()
	elif UPWARDS.has(id) and not (own.get(id) is Dictionary and own[id].has("y")):
		for other in UPWARDS[id]:
			var node = pieces[other]["node"] if pieces.has(other) else null
			if node != null and node.is_visible_in_tree():
				var o := Rect2(node.position, node.size * node.scale)
				if o.intersects(r):
					r.position.y = maxf(o.position.y - 4.0 * unit() - r.size.y, 0.0)
	return r.position


# Drops a piece at this top left corner. It holds on to the nearest edge or the middle, so it stays there on another screen.
func move_to(id: String, at: Vector2, save := true) -> void:
	var d := place_of(id)
	var s := rect_of(id).size
	var mid := (at + s / 2.0) / size
	var v := {}
	for axis in [["ax", "px", "x", 0], ["ay", "py", "y", 1]]:
		var i: int = axis[3]
		var a := 0.0 if mid[i] < 0.33 else 1.0 if mid[i] > 0.67 else 0.5
		var p: float = float(d[axis[1]]) if a == float(d[axis[0]]) else a
		v[axis[0]] = a
		v[axis[1]] = p
		v[axis[2]] = (at[i] + s[i] * p - size[i] * a) / unit()
	change(id, v, save)


func _process(_delta: float) -> void:
	if not is_visible_in_tree():
		return
	for r in _bare.keys():
		r.texture = StatusIcons.texture(_bare[r])
		if r.texture != null:
			_bare.erase(r)


# Sizes and places the pieces (settle.gd). Returns what it came to.
func _lay_out() -> Array:
	var out: Array = []
	if not is_visible_in_tree():
		return out
	for id in pieces:
		var p: Dictionary = pieces[id]
		var node: Control = p["node"]
		var d := place_of(id)
		if not id in ALWAYS:
			node.visible = bool(p["on"]) and not bool(d.get("hidden", false))
		if not node.visible:
			continue
		if id == "you":
			_fit_name()
		var want := node.get_combined_minimum_size()
		if node.size != want:
			node.size = want
		var k := scale_of(id) * unit()
		node.scale = Vector2(k, k)
		node.position = _make_way(id, Rect2(_spot(d, want * k), want * k))
		out.append([node.position, want])
	return out


func _file() -> String:
	return "user://hud/%s.json" % (system.validate_filename() if system != "" else "default")


func _read_own() -> void:
	own = {}
	var f := FileAccess.open(_file(), FileAccess.READ)
	var j = JSON.parse_string(f.get_as_text()) if f != null else null
	if j is Dictionary and j.get("pieces") is Dictionary:
		own = j["pieces"]
	_make_bars()


func save_own() -> void:
	DirAccess.make_dir_recursive_absolute("user://hud")
	var f := FileAccess.open(_file(), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "pieces": own}))


func reset_layout() -> void:
	own = {}
	save_own()
	_make_bars()


# One key bar for every "hotbar_..." of the layout: left, right, then the others.
func _make_bars() -> void:
	var want := ["hotbar_left", "hotbar_right"]
	for list in [module_layout, own]:
		for id in list:
			if str(id).begins_with("hotbar_") and not id in want:
				want.append(id)
	for id in bar_ids:
		if not id in want:
			pieces[id]["node"].queue_free()
			pieces.erase(id)
	bar_ids = want
	var bars := []
	for id in want:
		if not pieces.has(id):
			var g := GridContainer.new()
			g.add_theme_constant_override("h_separation", 4)
			g.add_theme_constant_override("v_separation", 4)
			_piece(id, g, true)
		var d := place_of(id)
		bars.append({"box": pieces[id]["node"], "count": maxi(int(d.get("slots", 3)), 0), "vertical": bool(d.get("vertical", false))})
	hotbar.show_bars(bars)


func add_bar() -> String:
	var n := 3
	while pieces.has("hotbar_%d" % n):
		n += 1
	var id := "hotbar_%d" % n
	change(id, {"slots": 5, "y": -80.0 - 60.0 * (n - 3)})
	return id


func resize_bar(id: String, by: int) -> void:
	var n := int(place_of(id).get("slots", 3))
	if n + by < 0:
		return
	hotbar.resize_bar(bar_ids.find(id), by)
	change(id, {"slots": n + by})


# ---------------- What the rules module says ----------------

# Message "system": which game system it is, its layout and its skin.
func set_system(id: String, info) -> void:
	var h: Dictionary = info if info is Dictionary else {}
	var name_of := str(h.get("skin", ""))
	module_layout = h["layout"] if h.get("layout") is Dictionary else {}
	if name_of != skin.skin_name:
		skin = HudSkin.new(name_of)
		_restyle()
	system = id
	_read_own()


func _restyle() -> void:
	hotbar.skin = skin
	health.skin = skin
	health.queue_redraw()
	skin.style(health.label, 30, "text", true)
	for l in [held["left"], held["right"], crosshair, target_label, hint_label, turn_label, you_label]:
		skin.style(l, int(l.get_meta("size")))
	feed.restyle()
	set_turn_order(turn_order)
	_fill_effects()
	hotbar.refresh()
	show_content(content)
	if on_skin.is_valid():
		on_skin.call()


# data: a sheet of the rules bot. Its "hud" comes from the rules module; without
# one the hit points of the sheet are shown.
func show_sheet(data: Dictionary) -> void:
	show_content(data["hud"] if data.get("hud") is Dictionary else {"health": data.get("hp")})


func show_content(h: Dictionary) -> void:
	content = h
	var hp = h.get("health")
	pieces["health"]["on"] = hp is Dictionary
	if hp is Dictionary:
		health.set_values(float(hp.get("value", 0)), float(hp.get("max", 0)))
	for c in resources.get_children():
		resources.remove_child(c)
		c.queue_free()
	for r in _list(h.get("resources")):
		var n := maxi(int(r.get("value", 0)), int(r.get("max", 0)))
		if n > 0:
			_add_resource(str(r.get("name", "")), int(r.get("value", 0)), int(r.get("max", 0)), n)
	pieces["resources"]["on"] = resources.get_child_count() > 0
	_show_held()
	for c in abilities.get_children():
		abilities.remove_child(c)
		c.queue_free()
	for t in _list(h.get("tests")):
		var b := Button.new()
		b.text = str(t.get("label", ""))
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = "Roll this test."
		skin.style_button(b)
		b.pressed.connect(func(): on_test.call(t.get("action", {})))
		abilities.add_child(b)
	pieces["abilities"]["on"] = abilities.get_child_count() > 0
	hotbar.suggest(h.get("hotkeys"))


static func _list(v) -> Array:
	return v.filter(func(e): return e is Dictionary) if v is Array else []


func _add_resource(title: String, value: int, most: int, n: int) -> void:
	var on := skin.picture("dots", "on")
	if n > DOTS or on == null:
		var l := _text(15)
		l.text = "%s %d/%d" % [title, value, most] if n > DOTS else " ".join(range(n).map(func(i): return "●" if i < value else "○"))
		l.tooltip_text = "%s %d/%d" % [title, value, most]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		resources.add_child(skin.style(l, 15, "accent"))
		return
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.tooltip_text = "%s %d/%d" % [title, value, most]
	for i in n:
		var t := TextureRect.new()
		t.texture = on if i < value else skin.picture("dots", "off")
		t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		t.custom_minimum_size = Vector2(DOT, DOT)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(t)
	resources.add_child(row)


# What is in our hands. "lit": true = only while the character carries a light, false = only while not.
func _show_held() -> void:
	var all: Dictionary = content["held"] if content.get("held") is Dictionary else {}
	for side in held:
		var lines := PackedStringArray()
		for e in _list(all.get(side)):
			if not e.has("lit") or bool(e["lit"]) == lit:
				lines.append(str(e.get("text", "")))
		held[side].text = "\n".join(lines)
		pieces["held_" + side]["on"] = not lines.is_empty()


func set_light(light) -> void:
	lit = light != null
	_show_held()


func set_target(text: String, good := true) -> void:
	pieces["target"]["on"] = text != ""
	target_label.text = text
	target_label.add_theme_color_override("font_color", skin.color("good" if good else "bad"))


func set_hint(text: String) -> void:
	pieces["hint"]["on"] = text != ""
	hint_label.text = text


# Who we are, always on screen. A long name goes over several lines, beside the turn order.
func set_name_text(who: String) -> void:
	pieces["you"]["on"] = who != ""
	you_label.text = "You are " + who


func _fit_name() -> void:
	var f := you_label.get_theme_font("font")
	var wide := f.get_string_size(you_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, you_label.get_theme_font_size("font_size")).x + 8.0
	var w := ceilf(minf(wide, size.x * 0.2 / unit()))
	if you_label.custom_minimum_size.x != w:
		you_label.custom_minimum_size.x = w
		you_label.size = Vector2(w, 0)


# The line under the turn order; "" = no fight.
func set_turn_text(text: String) -> void:
	pieces["turns"]["on"] = text != ""
	turn_label.text = text


# Who is in the fight, in order: [{name, now, mine}].
func set_turn_order(list: Array) -> void:
	turn_order = list
	for c in turn_chips.get_children():
		turn_chips.remove_child(c)
		c.queue_free()
	var wide := 0.0
	for e in list:
		var chip := PanelContainer.new()
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_theme_stylebox_override("panel", skin.box("chip_on" if e["now"] else "chip"))
		var l := _text(15)
		l.text = str(e["name"])
		skin.style(l, 15, "on_accent" if e["now"] else "accent" if e["mine"] else "text")
		if e["now"]:
			l.add_theme_constant_override("outline_size", 0)
		chip.add_child(l)
		turn_chips.add_child(chip)
		wide += chip.get_combined_minimum_size().x + 6.0
	turn_chips.custom_minimum_size.x = minf(wide, size.x * 0.55 / unit())


# The status effects we have: [{name, img, text, left}] (message "positions").
func set_effects(list: Array) -> void:
	if list != effect_list:
		effect_list = list
		_fill_effects()
	effects.custom_minimum_size.x = minf(_effects_wide, size.x * 0.5 / unit())  # (the window may have another size by now)


func _fill_effects() -> void:
	for c in effects.get_children():
		effects.remove_child(c)
		c.queue_free()
	_bare.clear()
	pieces["effects"]["on"] = not effect_list.is_empty()
	var wide := 0.0
	for e in effect_list:
		var one := HBoxContainer.new()
		one.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var pic := TextureRect.new()
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.custom_minimum_size = Vector2(32, 32)
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		one.add_child(pic)
		if str(e.get("img", "")) != "":
			_bare[pic] = str(e["img"])
		var words := VBoxContainer.new()
		words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		words.alignment = BoxContainer.ALIGNMENT_CENTER
		words.add_theme_constant_override("separation", -4)
		one.add_child(words)
		for line in [[str(e.get("name", "")) + (" (%s)" % e["left"] if e.has("left") else ""), 15], [str(e.get("text", "")), 12]]:
			if line[0] != "":
				var l := _text(line[1])
				l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
				l.text = line[0]
				skin.style(l, line[1])
				words.add_child(l)
		effects.add_child(one)
		wide += one.get_combined_minimum_size().x + 14.0
	_effects_wide = wide


# ---------------- Health: a round piece that fills from below ----------------

class Health extends Control:
	const SIDE := 104.0
	var skin
	var label := Label.new()
	var part := 1.0            # 0-1
	var shown := 1.0

	func _init() -> void:
		custom_minimum_size = Vector2(SIDE, SIDE)
		mouse_filter = Control.MOUSE_FILTER_PASS
		label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)

	func set_values(value: float, most: float) -> void:
		part = clampf(value / most, 0.0, 1.0) if most > 0.0 else 0.0
		label.text = "%d/%d" % [int(value), int(most)]
		tooltip_text = "Your health: %d of %d" % [int(value), int(most)]

	func _process(delta: float) -> void:
		if shown != part:
			shown = move_toward(shown, part, delta * 0.8)
			queue_redraw()

	func _draw() -> void:
		var all := Rect2(0, 0, SIDE, SIDE)
		var full: Texture2D = skin.picture("health", "full")
		if full == null:
			var c := Vector2(SIDE, SIDE) / 2.0
			draw_circle(c, SIDE / 2.0, Color(0, 0, 0, 0.7))
			var a := acos(clampf(shown * 2.0 - 1.0, -1.0, 1.0))  # from straight up to where the surface meets the rim
			if shown > 0.01:
				var points := PackedVector2Array()
				for i in 49:
					points.append(c + Vector2.UP.rotated(lerpf(a, TAU - a, i / 48.0)) * (SIDE / 2.0 - 5.0))
				if shown > 0.99:
					draw_circle(c, SIDE / 2.0 - 5.0, Color(0.6, 0.12, 0.1))
				else:
					draw_colored_polygon(points, Color(0.6, 0.12, 0.1))
			draw_arc(c, SIDE / 2.0 - 3.0, 0, TAU, 64, skin.color("accent"), 3.0, true)
			return
		draw_texture_rect(skin.picture("health", "empty"), all, false)
		if shown > 0.0:
			var s := full.get_size()
			draw_texture_rect_region(full, Rect2(0, SIDE * (1.0 - shown), SIDE, SIDE * shown), Rect2(0, s.y * (1.0 - shown), s.x, s.y * shown))
		draw_texture_rect(skin.picture("health", "ring"), all, false)


# ---------------- Messages ----------------

# What just happened, newest at the bottom. Lines fade after a while; with the mouse free the last ones show again.
class Feed extends VBoxContainer:
	const KEEP := 12
	const SECONDS := 10.0
	var hud

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_constant_override("separation", 2)

	func source() -> Line:
		var s := Line.new()
		s.feed = self
		return s

	func add(text: String) -> Label:
		var l := Label.new()
		l.text = text
		l.custom_minimum_size.x = 330
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.set_meta("left", SECONDS)
		add_child(hud.skin.style(l, 15))
		while get_child_count() > KEEP:
			var old := get_child(0)
			remove_child(old)
			old.queue_free()
		return l

	func restyle() -> void:
		for l in get_children():
			hud.skin.style(l, 15)

	func _process(delta: float) -> void:
		var free := Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
		for l in get_children():
			var left := float(l.get_meta("left")) - delta
			l.set_meta("left", left)
			l.modulate.a = 1.0 if free else clampf(left, 0.0, 1.0)
			l.visible = l.modulate.a > 0.0


# Somebody who writes there. `text` works like a label's, but every new text is a line of its own;
# "... ..." (something under way) and a text that is only continued are replaced.
class Line extends RefCounted:
	var feed
	var last: Label
	var text := "":
		set(v):
			if is_instance_valid(last) and text != "" and (text.ends_with("...") or v.begins_with(text)) and v != "":
				last.text = v
				last.set_meta("left", feed.SECONDS)
			elif v.strip_edges() != "":
				last = feed.add(v)
			text = v
