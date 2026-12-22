extends CanvasLayer
# UI panels in solid docks. There are two side docks (left and right); the
# player can switch on a top and a bottom dock too (F1). Each panel sits in a
# dock or floats. Drag a panel by its title grip: drop it at a screen edge to put
# it in that dock (where you drop it sets its place in the dock), anywhere else
# to let it float. "–" hides a panel. F1 lists the panels with a tick box (show)
# and a place menu (Left, Right, Top, Bottom, Floating), the dock switches, and
# a button that puts everything back. All of it is saved on this computer in
# user://ui/layout.json.
#
# Owners show and hide their panels through set_wanted() (for example the DM's
# enemy panel only in Play mode); a panel is on screen when its owner wants
# it and the player hasn't hidden it. Empty docks disappear.
#
# Big windows (the character sheet, the character editor) never dock. Every
# PanelContainer in the game gets an opaque background from the window theme.
#
# The DM gets exactly four side windows instead (two left, two right). Window 1
# always holds AUTO_PANEL: what the DM has selected. Windows 2-4 show what the
# DM picks in their title menu; context() opens a panel in one of them. Saved per
# role in the layout file ("slots").

const SAVE_PATH := "user://ui/layout.json"
const InputActions := preload("res://input_actions.gd")
const GRIP_COLOR := Color(0.8, 0.8, 0.85)
const PANEL_COLOR := Color(0.13, 0.13, 0.15)
const DOCK_COLOR := Color(0.07, 0.07, 0.08)
const EDGE := 60.0              # drop within this many pixels of an edge to dock
const SIDES := ["left", "right", "top", "bottom"]
const PLACES := ["left", "right", "top", "bottom", "float"]
const PLACE_NAMES := {"left": "Left", "right": "Right", "top": "Top", "bottom": "Bottom", "float": "Floating"}
const NO_DOCK := ["player.sheet", "player.look"]
const DEFAULTS := {             # dock -> panels in their default order
	"left": ["player.character", "player.keys", "dm.main", "dm.turns", "dm.keys"],
	"right": ["player.messages", "dm.enemies", "dm.content", "dm.generator", "dm.light_sound", "dm.scene_mix", "dm.structure", "dm.paint", "dm.objects", "dm.world", "dm.triggers", "dm.music_ambience"],
}

var panels := {}               # id -> {panel, title, hideable, wanted, hidden, start, parent, default, dock}
var saved := {}                # id -> {dock, x, y, hidden} from the file
var order := {}                # dock -> [ids], the player's order
var dock_on := {"left": true, "right": true, "top": false, "bottom": false}
var docks := {}                # side -> PanelContainer
var dock_box := {}             # side -> the VBox/HBox that holds the panels
var zones := {}                # side -> ColorRect shown while dragging
var dock_layer: CanvasLayer
var menu: PanelContainer
var menu_list: GridContainer
var help: PanelContainer        # the F1 Help overlay (keys for the current mode)
var help_label: Label
var help_mode: Callable        # set by main: returns "player", "gm_scene" or "gm_play"
var drag_id := ""
var drag_offset := Vector2.ZERO
var drag_from := Vector2.ZERO  # where the grip was pressed
var lifted := false            # the panel has left its spot (the mouse moved enough)
var role := "":                # set by main: "player" or "dm"; the F1 list shows that role's panels
	set(v):
		role = v
		_role_changed()

const SLOT_ROLES := ["dm"]     # roles that get the four windows
const AUTO_PANEL := "dm.selection"  # the only panel window 1 shows (dm_mode.gd fills it)
const SLOT_DEFAULTS := {"dm.scene": ["", "dm.main", "dm.structure", "dm.paint"],
		"dm.play": ["", "dm.main", "dm.enemies", "dm.content"]}  # [0] = automatic
var mode := ""                 # "scene" or "play", set by the DM layer
var slots := {}                # role -> [ "", id, id, id ] (window 1 is automatic)
var slot_frames: Array = []    # per window: {pick: OptionButton, auto: Label, holder: VBoxContainer, note: Label}
var slot_cols := {}            # "left"/"right" -> PanelContainer
var slot_ids: Array = ["", "", "", ""]  # what each window shows right now
var recent: Array = []         # panels most recently wanted or pointed at, newest first
var auto_off := false          # window 1 was closed; the next tool or click opens it again


func _ready() -> void:
	layer = 20                 # the F1 menu sits above the game's other UI
	_load()
	_set_theme()
	# The docks sit under the game's windows (sheet, macro editor), above the 3D view.
	dock_layer = CanvasLayer.new()
	dock_layer.layer = 0
	add_child(dock_layer)
	for side in SIDES:
		_make_dock(side)
	_make_slots()
	for side in SIDES:
		var z := ColorRect.new()
		z.color = Color(0.9, 0.75, 0.2, 0.25)
		z.mouse_filter = Control.MOUSE_FILTER_IGNORE
		z.visible = false
		add_child(z)
		zones[side] = z
	_build_menu()
	get_viewport().size_changed.connect(func():
		for id in panels:
			_clamp(panels[id]["panel"]))


# An opaque look for every panel (Godot's default is see-through).
func _set_theme() -> void:
	var w := get_window()
	if w == null or w.theme != null:
		return
	var t := Theme.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL_COLOR
	sb.border_color = Color(0.28, 0.28, 0.32)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(2)
	t.set_stylebox("panel", "PanelContainer", sb)
	w.theme = t


func _make_dock(side: String) -> void:
	var d := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = DOCK_COLOR
	sb.set_content_margin_all(6)
	sb.border_color = Color(0.3, 0.3, 0.34)
	match side:
		"left": sb.border_width_right = 2
		"right": sb.border_width_left = 2
		"top": sb.border_width_bottom = 2
		"bottom": sb.border_width_top = 2
	d.add_theme_stylebox_override("panel", sb)
	var scroll := ScrollContainer.new()
	var box: BoxContainer
	if side in ["left", "right"]:
		d.set_anchors_preset(Control.PRESET_LEFT_WIDE if side == "left" else Control.PRESET_RIGHT_WIDE)
		d.grow_horizontal = Control.GROW_DIRECTION_END if side == "left" else Control.GROW_DIRECTION_BEGIN
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO  # wider than 25% of the screen: scrolls (_cap)
		box = VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	else:
		d.set_anchors_preset(Control.PRESET_TOP_WIDE if side == "top" else Control.PRESET_BOTTOM_WIDE)
		d.grow_vertical = Control.GROW_DIRECTION_END if side == "top" else Control.GROW_DIRECTION_BEGIN
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO  # taller than 60% of the screen: scrolls (_cap)
		box = HBoxContainer.new()
		box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	d.add_child(scroll)
	scroll.add_child(box)
	d.visible = false
	dock_layer.add_child(d)
	docks[side] = d
	dock_box[side] = box


func _build_menu() -> void:
	menu = PanelContainer.new()
	menu.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 40)
	menu.grow_horizontal = Control.GROW_DIRECTION_BOTH
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(12)
	menu.add_theme_stylebox_override("panel", bg)
	add_child(menu)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	menu.add_child(box)
	var title := Label.new()
	title.text = "PANELS\nTick to show; pick where each one goes. You can also drag a panel by\nits title to a screen edge (dock) or anywhere else (floating)."
	box.add_child(title)
	var docks_row := HBoxContainer.new()
	box.add_child(docks_row)
	var l := Label.new()
	l.text = "Docks: left and right, plus"
	docks_row.add_child(l)
	for side in ["top", "bottom"]:
		var c := CheckBox.new()
		c.text = side.capitalize()
		c.focus_mode = Control.FOCUS_NONE
		c.button_pressed = dock_on[side]
		c.toggled.connect(func(on: bool): set_dock_enabled(side, on))
		docks_row.add_child(c)
	menu_list = GridContainer.new()
	menu_list.columns = 2
	box.add_child(menu_list)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Show all", func():
		for id in panels:
			_set_hidden(id, false)
		_rebuild_menu())
	_button(row, "Hide all", func():
		for id in panels:
			if panels[id]["hideable"]:
				_set_hidden(id, true)
		_rebuild_menu())
	_button(row, "Reset layout", reset_layout)
	_button(row, "Close", func(): menu.visible = false)
	menu.visible = false


# Adds a panel. `grip_parent` is the container the grip goes into, at the front
# (a VBox gets a title row; an HBox gets a narrow handle).
func register(panel: Control, id: String, title: String, grip_parent: Container, hideable := true) -> void:
	var grip := Label.new()
	var grip_node: Control = grip  # what hides in the four windows (the title row)
	var hide_button: Button = null
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = Control.CURSOR_MOVE
	grip.add_theme_color_override("font_color", GRIP_COLOR)
	grip.add_theme_font_size_override("font_size", 13)
	grip.gui_input.connect(_on_grip_input.bind(id))
	if grip_parent is VBoxContainer:
		var row := HBoxContainer.new()
		grip.text = ":: " + title.to_upper()
		grip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(grip)
		if hideable:
			hide_button = _button(row, "–", func(): _set_hidden(id, true))
			hide_button.flat = true
			hide_button.add_theme_font_size_override("font_size", 12)
		grip_parent.add_child(row)
		grip_parent.move_child(row, 0)
		grip_node = row
	else:
		grip.text = "::"
		grip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		grip_parent.add_child(grip)
		grip_parent.move_child(grip, 0)
	var dock := "float"
	for side in DEFAULTS:
		if id in DEFAULTS[side]:
			dock = side
	var p := {
		"panel": panel, "title": title, "hideable": hideable, "wanted": panel.visible,
		"hidden": false, "start": _layout_of(panel), "parent": panel.get_parent(),
		"default": dock, "dock": dock,
		"flat": not grip_parent is VBoxContainer,  # a row (the hotbar): top, bottom or floating
		"grip": grip_node, "grip_label": grip, "hide_button": hide_button,
	}
	panels[id] = p
	_grip_tips(id)
	var s = saved.get(id)
	if s is Dictionary:
		p["hidden"] = hideable and _flag(s.get("hidden"))
		if _allowed(id, str(s.get("dock", ""))):
			p["dock"] = str(s["dock"])
	_apply_dock(id)
	_refresh(id)
	if _slotted(id):
		grip_node.visible = false
		if p["wanted"]:
			recent.push_back(id)
		_layout_slots()


# Where a mode- or tool-bound panel appears, for the F1 menu.
func set_hint(id: String, text: String) -> void:
	if panels.has(id):
		panels[id]["hint"] = text


func set_wanted(id: String, on: bool) -> void:
	if not panels.has(id):
		return
	var was: bool = panels[id]["wanted"]
	panels[id]["wanted"] = on
	if on and not was:
		_to_front(id)
	if _slotted(id):
		_layout_slots()
	_refresh(id)
	if menu.visible:
		_rebuild_menu()


# Opens a panel in one of windows 2-4 unless it is in one already: an empty
# window first, else window 4 (3 when the Main panel is in 4).
func context(id: String) -> void:
	if not panels.has(id):
		return
	_to_front(id)
	if not _slotted(id):
		return
	var list := _slot_list()
	var n: int = list.find(id, 1)
	if n > 0 and not panels[id]["hidden"]:
		_layout_slots()
		return
	if n < 0:
		n = list.find("", 1)
	if n < 0:
		n = 3 if list[3] != "dm.main" else 2
	_set_slot(n, id)


# Something was selected: window 1 opens again if it was closed.
func open_auto() -> void:
	if auto_off:
		auto_off = false
		_layout_slots()


func _to_front(id: String) -> void:
	recent.erase(id)
	recent.push_front(id)
	auto_off = false


func toggle_menu() -> void:
	menu.visible = not menu.visible
	if menu.visible:
		_rebuild_menu()


# F1: the keys of the current mode, from the action registry (input_actions.gd).
func toggle_help() -> void:
	if help == null:
		_build_help()
	help.visible = not help.visible
	if help.visible:
		var m: String = help_mode.call() if help_mode.is_valid() else "player"
		help_label.text = "KEYS  (%s or %s closes this)\n\n%s" % [InputActions.key_text("help"),
				InputActions.key_text("cancel"), InputActions.help_text(m)]


func help_open() -> bool:
	return help != null and help.visible


func _build_help() -> void:
	help = PanelContainer.new()
	help.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	help.grow_vertical = Control.GROW_DIRECTION_BOTH
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.95)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(16)
	help.add_theme_stylebox_override("panel", bg)
	add_child(help)
	help_label = Label.new()
	help.add_child(help_label)
	help.visible = false


func set_dock_enabled(side: String, on: bool) -> void:
	if not side in ["top", "bottom"]:
		return
	dock_on[side] = on
	for id in panels:
		_apply_dock(id)
	_save()
	if menu.visible:
		_rebuild_menu.call_deferred()


# Whether a panel may go there (big windows never dock; rows never go to a side).
func _allowed(id: String, place: String) -> bool:
	if not place in PLACES or id in NO_DOCK:
		return false
	return not (panels.has(id) and panels[id]["flat"] and place in ["left", "right"])


func set_place(id: String, place: String) -> void:
	if not panels.has(id) or not _allowed(id, place):
		return
	var p: Dictionary = panels[id]
	p["dock"] = place
	var s: Dictionary = saved.get(id, {})
	s["dock"] = place
	s.erase("x")       # a floating panel picked from the menu starts at its own spot
	s.erase("y")
	saved[id] = s
	_apply_dock(id)
	if place == "float":
		_restore_layout(p["panel"], p["start"])
	_save()


func reset_layout() -> void:
	saved = {}
	order = {}
	slots = {}
	_layout_slots()
	for id in panels:
		var p: Dictionary = panels[id]
		p["dock"] = p["default"]
		_apply_dock(id)
		if p["dock"] == "float":
			_restore_layout(p["panel"], p["start"])
		if p["hideable"]:  # others (the sheet) are opened and closed by their owner
			p["hidden"] = false
			_refresh(id)
	_save()
	_rebuild_menu.call_deferred()


# The dock a panel really goes in (a switched-off top or bottom dock sends its
# panels back to their usual side).
func place_of(id: String) -> String:
	var p: Dictionary = panels[id]
	var d: String = p["dock"]
	if d in ["top", "bottom"] and not dock_on[d]:
		d = p["default"]  # its usual side, or floating (the hotbar)
	if not _allowed(id, d) and d != "float":
		d = "float"
	return d


func _apply_dock(id: String) -> void:
	var p: Dictionary = panels[id]
	var panel: Control = p["panel"]
	if _slotted(id):
		_layout_slots()
		return
	var d := place_of(id)
	if d == "float":
		if panel.get_parent() != p["parent"] and is_instance_valid(p["parent"]):
			panel.reparent(p["parent"], false)
			panel.size_flags_horizontal = Control.SIZE_FILL
			panel.size_flags_vertical = Control.SIZE_FILL
			_restore_layout(panel, p["start"])
			panel.reset_size()
		var s = saved.get(id)
		if s is Dictionary and _num(s.get("x")) and _num(s.get("y")):
			_place(panel, Vector2(float(s["x"]), float(s["y"])))
		_refresh(id)
		return
	var box: BoxContainer = dock_box[d]
	if panel.get_parent() != box:
		panel.reparent(box, false)
	if d in ["left", "right"]:
		panel.size_flags_horizontal = Control.SIZE_FILL
		panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	else:  # top and bottom: each panel its own height, against the screen edge
		panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN if d == "top" else Control.SIZE_SHRINK_END
		panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_sort_dock(d)
	_refresh(id)


# Puts a dock's panels in the player's order (then the default order).
func _sort_dock(d: String) -> void:
	var box: BoxContainer = dock_box[d]
	var ids := []
	for c in box.get_children():
		var cid := _id_of(c)
		if cid != "":
			ids.append(cid)
	var mine: Array = order.get(d, [])
	var defaults: Array = DEFAULTS.get(d, [])
	ids.sort_custom(func(a, b): return _rank(a, mine, defaults) < _rank(b, mine, defaults))
	for i in ids.size():
		box.move_child(panels[ids[i]]["panel"], i)


func _rank(id: String, mine: Array, defaults: Array) -> float:
	var i := mine.find(id)
	if i >= 0:
		return i
	i = defaults.find(id)
	return 1000.0 + (i if i >= 0 else 500)


func _id_of(c: Node) -> String:
	for id in panels:
		if panels[id]["panel"] == c:
			return id
	return ""


# Sizes a dock or a window column to fit what it holds, at most 25% of the
# screen wide (left, right) or 60% high (top, bottom); the rest scrolls.
func _cap(c: Control, side: String, contents: Array, vp: Vector2) -> void:
	var edge: Vector2 = c.get_theme_stylebox("panel").get_minimum_size()
	var need := 0.0
	for b in contents:
		var s := (b as Control).get_parent() as ScrollContainer
		var m: Vector2 = (b as Control).get_combined_minimum_size()
		if side in ["left", "right"]:
			need = maxf(need, m.x + s.get_v_scroll_bar().get_combined_minimum_size().x)
		else:
			need = maxf(need, m.y + s.get_h_scroll_bar().get_combined_minimum_size().y)
	match side:
		"left":
			c.offset_left = 0.0
			c.offset_right = minf(need + edge.x, vp.x * 0.25)
		"right":
			c.offset_left = -minf(need + edge.x, vp.x * 0.25)
			c.offset_right = 0.0
		"top":
			c.offset_top = 0.0
			c.offset_bottom = minf(need + edge.y, vp.y * 0.6)
		"bottom":
			c.offset_top = -minf(need + edge.y, vp.y * 0.6)
			c.offset_bottom = 0.0


func _process(_delta: float) -> void:
	# Docked panels follow their owner's screen; docks show only with something
	# in them; side docks fit between top and bottom.
	for id in panels:
		if panels[id]["panel"].get_parent() != panels[id]["parent"]:
			_refresh(id)
	for side in SIDES:
		var any := false
		for c in dock_box[side].get_children():
			if (c as Control).visible:
				any = true
				break
		docks[side].visible = any and dock_on[side]
	var vp := get_viewport().get_visible_rect().size
	for side in SIDES:
		_cap(docks[side], side, [dock_box[side]], vp)
	var top: float = docks["top"].size.y if docks["top"].visible else 0.0
	var bottom: float = docks["bottom"].size.y if docks["bottom"].visible else 0.0
	for side in ["left", "right"]:
		docks[side].offset_top = top
		docks[side].offset_bottom = -bottom
	if _slots_on() and not slot_cols.is_empty():
		var owner_shown := false
		for id in panels:
			if _slotted(id) and _shown(panels[id]["parent"]):
				owner_shown = true
				break
		for side in slot_cols:
			slot_cols[side].visible = owner_shown
			var holders: Array = [slot_frames[0]["holder"], slot_frames[1]["holder"]] if side == "left" else [slot_frames[2]["holder"], slot_frames[3]["holder"]]
			_cap(slot_cols[side], side, holders, vp)
			slot_cols[side].offset_top = top
			slot_cols[side].offset_bottom = -bottom


# Ctrl+Enter in a box of several lines (a TextEdit) presses that panel's main
# button, named by the box's "submit_button" meta. True if it used the key.
func _submit_text(event: InputEvent) -> bool:
	if not event.is_action_pressed("submit_text"):
		return false
	var f := get_viewport().gui_get_focus_owner()
	if not (f is TextEdit and f.has_meta("submit_button")):
		return false
	var b = f.get_meta("submit_button")
	if b is Button and b.is_visible_in_tree() and not b.disabled:
		b.pressed.emit()
	return true


func _input(event: InputEvent) -> void:
	if _submit_text(event):
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("help") and not InputActions.modal_open:
		toggle_help()
		get_viewport().set_input_as_handled()
	elif help_open() and event.is_action_pressed("cancel") and not InputActions.is_typing(self):
		help.visible = false
		get_viewport().set_input_as_handled()
	elif drag_id != "" and event is InputEventMouseMotion:
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_end_drag(event.global_position)  # released outside the window
			return
		if not lifted:
			if event.global_position.distance_to(drag_from) < 5.0:
				return  # still a click
			lifted = true
			_lift(drag_id)
		var panel: Control = panels[drag_id]["panel"]
		panel.global_position = event.global_position + drag_offset
		_show_zone(_zone_at(event.global_position))
	elif drag_id != "" and event is InputEventMouseButton and not event.pressed \
			and event.button_index == MOUSE_BUTTON_LEFT:
		_end_drag(event.global_position)
		get_viewport().set_input_as_handled()


func _end_drag(pos: Vector2) -> void:
	var id := drag_id
	drag_id = ""
	_show_zone("")
	if lifted:  # a plain click on the grip changes nothing
		lifted = false
		_drop(id, pos)


func _on_grip_input(event: InputEvent, id: String) -> void:
	if _slotted(id):
		return  # lives in one of the four windows
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var panel: Control = panels[id]["panel"]
		drag_offset = panel.global_position - event.global_position
		drag_from = event.global_position
		drag_id = id
		lifted = false  # it leaves its spot once the mouse moves (in _input)
		panel.get_viewport().set_input_as_handled()


# Takes a panel out of its dock (or off its owner's anchors) to follow the mouse.
func _lift(id: String) -> void:
	var p: Dictionary = panels[id]
	var panel: Control = p["panel"]
	var at := panel.global_position
	if not is_instance_valid(p["parent"]):
		return
	if panel.get_parent() == p["parent"]:
		_place(panel, at)
		return
	panel.reparent(p["parent"], false)
	panel.size_flags_horizontal = Control.SIZE_FILL
	panel.size_flags_vertical = Control.SIZE_FILL
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.grow_horizontal = Control.GROW_DIRECTION_END
	panel.grow_vertical = Control.GROW_DIRECTION_END
	panel.reset_size()
	panel.global_position = at
	_refresh(id)


# Which dock the mouse is over while dragging ("" = none: the panel floats).
func _zone_at(pos: Vector2, id := drag_id) -> String:
	var vp := get_viewport().get_visible_rect().size
	var found := ""
	for side in SIDES:
		if docks[side].visible and docks[side].get_global_rect().has_point(pos):
			found = side
			break
	if found == "":
		if pos.x < EDGE:
			found = "left"
		elif pos.x > vp.x - EDGE:
			found = "right"
		elif pos.y < EDGE and dock_on["top"]:
			found = "top"
		elif pos.y > vp.y - EDGE and dock_on["bottom"]:
			found = "bottom"
	return found if found != "" and _allowed(id, found) else ""


func _show_zone(side: String) -> void:
	var vp := get_viewport().get_visible_rect().size
	for s in SIDES:
		var z: ColorRect = zones[s]
		z.visible = s == side
		if not z.visible:
			continue
		var r: Rect2 = docks[s].get_global_rect() if docks[s].visible else Rect2()
		var w := maxf(r.size.x, EDGE)
		var h := maxf(r.size.y, EDGE)
		match s:
			"left": r = Rect2(0, 0, w, vp.y)
			"right": r = Rect2(vp.x - w, 0, w, vp.y)
			"top": r = Rect2(0, 0, vp.x, h)
			"bottom": r = Rect2(0, vp.y - h, vp.x, h)
		z.position = r.position
		z.size = r.size


func _drop(id: String, pos: Vector2) -> void:
	var p: Dictionary = panels[id]
	var panel: Control = p["panel"]
	var side := _zone_at(pos, id)
	var s: Dictionary = saved.get(id, {})
	s["hidden"] = p["hidden"]
	if side == "":
		_clamp(panel)
		p["dock"] = "float"
		s["dock"] = "float"
		s["x"] = panel.position.x
		s["y"] = panel.position.y
	else:
		# Its place in the dock: before the first panel whose middle is past the mouse.
		var vertical: bool = side in ["left", "right"]
		var ids := []
		var at := -1
		for c in dock_box[side].get_children():
			var cid := _id_of(c)
			if cid == "" or cid == id:
				continue
			var r := (c as Control).get_global_rect()
			if at < 0 and (c as Control).visible and \
					((vertical and pos.y < r.get_center().y) or (not vertical and pos.x < r.get_center().x)):
				at = ids.size()
			ids.append(cid)
		ids.insert(at if at >= 0 else ids.size(), id)
		order[side] = ids
		p["dock"] = side
		s["dock"] = side
		s.erase("x")
		s.erase("y")
	saved[id] = s
	_apply_dock(id)
	_save()
	if menu.visible:
		_rebuild_menu()


func _refresh(id: String) -> void:
	var p: Dictionary = panels[id]
	var panel: Control = p["panel"]
	var on: bool = p["wanted"] and not p["hidden"]
	if _slotted(id):
		on = on and id in slot_ids and _shown(p["parent"])
	elif on and panel.get_parent() != p["parent"]:
		on = _shown(p["parent"])  # docked: still follows its owner's screen (HUD, DM layer)
	if panel.visible != on:
		panel.visible = on


# Whether a node and everything above it is shown (Controls and CanvasLayers).
func _shown(n: Node) -> bool:
	while n != null:
		if (n is CanvasItem or n is CanvasLayer) and not n.visible:
			return false
		n = n.get_parent()
	return true


func _set_hidden(id: String, on: bool) -> void:
	var p: Dictionary = panels[id]
	if not p["hideable"]:
		return
	p["hidden"] = on
	var s: Dictionary = saved.get(id, {})
	s["hidden"] = on
	saved[id] = s
	_refresh(id)
	if _slotted(id):
		_layout_slots()
	_save()
	if menu.visible:
		_rebuild_menu.call_deferred()


# Lists the panels that belong on screen right now (the DM's or the player's).
func _rebuild_menu() -> void:
	for c in menu_list.get_children():
		menu_list.remove_child(c)
		c.queue_free()
	for id in panels:
		var p: Dictionary = panels[id]
		if not p["hideable"] or (role != "" and not str(id).begins_with(role + ".")) or _slotted(id):
			continue
		var c := CheckBox.new()
		# Some panels belong to a mode or tool (the DM's Enemies panel shows only
		# in Run game mode): say so, or ticking them seems to do nothing.
		c.text = p["title"] + ("" if p["wanted"] else "  (shows in %s)" % p.get("hint", "another mode or tool"))
		c.button_pressed = not p["hidden"]
		c.focus_mode = Control.FOCUS_NONE
		c.toggled.connect(func(on: bool): _set_hidden(id, not on))
		menu_list.add_child(c)
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		var places := []
		for place in PLACES:
			if (place in ["top", "bottom"] and not dock_on[place]) or not _allowed(id, place):
				continue
			places.append(place)
			o.add_item(PLACE_NAMES[place])
		o.selected = places.find(place_of(id))
		o.item_selected.connect(func(i: int): set_place(id, places[i]))
		menu_list.add_child(o)
	if _slots_on():
		var l := Label.new()
		l.text = "YOUR FOUR SIDE WINDOWS (%s mode)\nWindow 1 (top left) shows what you have selected;\npick what windows 2-4 show here or in their title bar.\nThe x in a window's title closes it." % mode.capitalize()
		menu_list.add_child(l)
		menu_list.add_child(Control.new())
		var w1 := Label.new()
		w1.text = "Window 1"
		menu_list.add_child(w1)
		var a := Label.new()
		a.text = "Automatic: " + (panels[slot_ids[0]]["title"] if panels.has(slot_ids[0]) else ("closed" if auto_off else "nothing yet"))
		menu_list.add_child(a)
		var list := _slot_list()
		var choices: Array = panels.keys().filter(func(cid): return _slotted(cid) and cid != AUTO_PANEL)
		for n in range(1, 4):
			var wl := Label.new()
			wl.text = "Window %d" % (n + 1)
			menu_list.add_child(wl)
			var o := OptionButton.new()
			o.focus_mode = Control.FOCUS_NONE
			o.add_item("(empty)")
			o.set_item_metadata(0, "")
			for cid in choices:
				var p: Dictionary = panels[cid]
				o.add_item(p["title"] + ("" if p["wanted"] else "  (shows in %s)" % p.get("hint", "another mode")))
				o.set_item_metadata(o.item_count - 1, cid)
				if cid == list[n]:
					o.select(o.item_count - 1)
			if list[n] == "":
				o.select(0)
			o.item_selected.connect(func(i: int):
				_set_slot(n, str(o.get_item_metadata(i)))
				_rebuild_menu.call_deferred())
			menu_list.add_child(o)
	elif menu_list.get_child_count() == 0:
		var l := Label.new()
		l.text = "(nothing to hide here)"
		menu_list.add_child(l)


# Pins a panel to the top-left corner at a given spot (it may have been anchored
# to another corner or the centre).
func _place(panel: Control, pos: Vector2) -> void:
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.grow_horizontal = Control.GROW_DIRECTION_END
	panel.grow_vertical = Control.GROW_DIRECTION_END
	panel.position = pos
	_clamp.call_deferred(panel)


# Keeps part of a floating panel on screen, so it can always be grabbed again.
func _clamp(panel: Control) -> void:
	if not is_instance_valid(panel) or panel.anchor_left != 0.0 or panel.anchor_right != 0.0:
		return  # still where its owner put it
	if panel.get_parent() is BoxContainer:
		return  # in a dock
	var vp := panel.get_viewport_rect().size
	var p := panel.position
	p.x = clampf(p.x, 60.0 - panel.size.x, vp.x - 60.0)
	p.y = clampf(p.y, 0.0, vp.y - 30.0)
	panel.position = p


func _layout_of(c: Control) -> Dictionary:
	return {
		"anchors": [c.anchor_left, c.anchor_top, c.anchor_right, c.anchor_bottom],
		"offsets": [c.offset_left, c.offset_top, c.offset_right, c.offset_bottom],
		"grow": [c.grow_horizontal, c.grow_vertical],
	}


func _restore_layout(c: Control, l: Dictionary) -> void:
	c.grow_horizontal = l["grow"][0]
	c.grow_vertical = l["grow"][1]
	c.anchor_left = l["anchors"][0]
	c.anchor_top = l["anchors"][1]
	c.anchor_right = l["anchors"][2]
	c.anchor_bottom = l["anchors"][3]
	c.offset_left = l["offsets"][0]
	c.offset_top = l["offsets"][1]
	c.offset_right = l["offsets"][2]
	c.offset_bottom = l["offsets"][3]


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _save() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_PATH.get_base_dir())
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"v": 2, "panels": saved, "order": order, "top": dock_on["top"], "bottom": dock_on["bottom"], "slots": slots,
		}))


func _load() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return
	var j := JSON.new()
	if j.parse(f.get_as_text()) != OK:
		return  # a broken file: start from the defaults
	var d = j.data
	if not d is Dictionary:
		return
	if _num(d.get("v")) and int(d["v"]) == 2:
		if d.get("panels") is Dictionary:
			for id in d["panels"]:
				if d["panels"][id] is Dictionary:
					saved[str(id)] = d["panels"][id]
		if d.get("order") is Dictionary:
			for side in d["order"]:
				if side in SIDES and d["order"][side] is Array:
					order[side] = (d["order"][side] as Array).map(func(x): return str(x))
		dock_on["top"] = _flag(d.get("top"))
		dock_on["bottom"] = _flag(d.get("bottom"))
		if d.get("slots") is Dictionary:
			for r in d["slots"]:
				var list = d["slots"][r]
				if str(r).get_slice(".", 0) in SLOT_ROLES and list is Array and list.size() == 4:
					slots[str(r)] = list.map(func(x): return str(x) if x is String else "")
	else:
		# The old layout (free positions only): keep what was hidden, dock the rest.
		for id in d:
			if d[id] is Dictionary:
				saved[str(id)] = {"hidden": _flag(d[id].get("hidden"))}


# Values from the layout file, which may hold anything.
func _flag(v) -> bool:
	return v is bool and v


func _num(v) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT]



# ---------------- The four windows ----------------

func _slots_on() -> bool:
	return role in SLOT_ROLES


# Panels that live in the four windows: the role's side panels.
func _slotted(id: String) -> bool:
	if not _slots_on() or not panels.has(id) or id in NO_DOCK or panels[id]["flat"]:
		return false
	return id.begins_with(role + ".")


func _make_slots() -> void:
	for side in ["left", "right"]:
		var col := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = DOCK_COLOR
		sb.set_content_margin_all(4)
		sb.border_color = Color(0.3, 0.3, 0.34)
		if side == "left":
			sb.border_width_right = 2
		else:
			sb.border_width_left = 2
		col.add_theme_stylebox_override("panel", sb)
		col.set_anchors_preset(Control.PRESET_LEFT_WIDE if side == "left" else Control.PRESET_RIGHT_WIDE)
		col.grow_horizontal = Control.GROW_DIRECTION_END if side == "left" else Control.GROW_DIRECTION_BEGIN
		col.visible = false
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 6)
		col.add_child(v)
		dock_layer.add_child(col)
		slot_cols[side] = col
		for k in 2:
			var frame := VBoxContainer.new()
			frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
			v.add_child(frame)
			var head := HBoxContainer.new()
			frame.add_child(head)
			var n := slot_frames.size()
			var num := Label.new()
			num.text = "%d" % (n + 1)
			num.add_theme_color_override("font_color", GRIP_COLOR)
			head.add_child(num)
			var f := {"pick": null, "auto": null}
			if n == 0:
				var l := Label.new()
				l.add_theme_color_override("font_color", GRIP_COLOR)
				l.tooltip_text = "This window shows what you have selected."
				l.mouse_filter = Control.MOUSE_FILTER_STOP
				l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				head.add_child(l)
				f["auto"] = l
			else:
				var o := OptionButton.new()
				o.focus_mode = Control.FOCUS_NONE
				o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				o.tooltip_text = "Pick what this window shows."
				o.item_selected.connect(_on_slot_pick.bind(n))
				head.add_child(o)
				f["pick"] = o
			var x := _button(head, "×", _on_slot_close.bind(n))
			x.flat = true
			x.tooltip_text = "Close this window" + (" (it opens again for your next tool or click)." if n == 0 else " (pick a panel in its menu to fill it again).")
			var scroll := ScrollContainer.new()
			scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO  # wider than 25% of the screen: scrolls (_cap)
			scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
			frame.add_child(scroll)
			var holder := VBoxContainer.new()
			holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			scroll.add_child(holder)
			var note := Label.new()
			note.custom_minimum_size = Vector2(220, 0)
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.add_theme_color_override("font_color", Color(0.6, 0.6, 0.65))
			holder.add_child(note)
			f["holder"] = holder
			f["note"] = note
			slot_frames.append(f)


func _role_changed() -> void:
	for id in panels:
		_grip_tips(id)
	if slot_frames.is_empty():
		return  # not ready yet; _ready's docks come first
	for id in panels:
		var g = panels[id].get("grip")
		if g is Control and is_instance_valid(g):
			g.visible = not _slotted(id)
		_apply_dock(id)
	_layout_slots()


# Where a hidden panel comes back from, for the tooltips: the GM has View > Panels...
# in the top bar, the player the Panels button.
func _panels_place() -> String:
	return "View > Panels..." if role == "dm" else "the Panels button"


# The grip's and hide button's tooltips, which name _panels_place (redone when the role changes).
func _grip_tips(id: String) -> void:
	var p: Dictionary = panels[id]
	var grip = p.get("grip_label")
	if not (grip is Label and is_instance_valid(grip)):
		return
	var hideable: bool = p["hideable"]
	if p["flat"]:
		(grip as Label).tooltip_text = str(p["title"]) + ": drag to move" + ((" (%s hides it)" % _panels_place()) if hideable else "")
	else:
		(grip as Label).tooltip_text = ("Drag to move" if id in NO_DOCK else
				"Drag to move: to a screen edge to dock it, anywhere else to float") \
				+ (("; – hides it (%s brings it back)" % _panels_place()) if hideable else "")
	var x = p.get("hide_button")
	if x is Button and is_instance_valid(x):
		(x as Button).tooltip_text = "Hide (%s brings it back)" % _panels_place()


func _slot_list() -> Array:
	var key := role + ("." + mode if mode != "" else "")
	if not slots.has(key):
		slots[key] = (SLOT_DEFAULTS.get(key, ["", "", "", ""]) as Array).duplicate()
	return slots[key]


func set_mode(m: String) -> void:
	if mode == m:
		return
	mode = m
	_layout_slots()


func _on_slot_pick(i: int, n: int) -> void:
	var o: OptionButton = slot_frames[n]["pick"]
	_set_slot(n, str(o.get_item_metadata(i)))


# Puts a panel ("" = none) in window n (1-3); a panel already in another window swaps.
func _set_slot(n: int, id: String) -> void:
	var list := _slot_list()
	var old: String = list[n]
	for k in range(1, 4):
		if k != n and list[k] == id and id != "":
			list[k] = old  # it was in another window: swap
	list[n] = id
	if panels.has(id) and panels[id]["hidden"]:
		_set_hidden(id, false)
	_save()
	_layout_slots()


# The x in a window's title: window 1 stays empty until the next tool or click;
# windows 2-4 stay empty until a panel is picked for them.
func _on_slot_close(n: int) -> void:
	if n == 0:
		auto_off = true
		_layout_slots()
	else:
		_set_slot(n, "")
	if menu.visible:
		_rebuild_menu.call_deferred()


# Puts each window's panel in it and every other side panel away.
func _layout_slots() -> void:
	if slot_frames.is_empty():
		return
	var on := _slots_on()
	for side in slot_cols:
		slot_cols[side].visible = false  # _process shows them with their owner's screen
	if not on:
		for id in panels:
			if panels[id]["panel"].get_parent() is VBoxContainer and _in_slot_holder(panels[id]["panel"]):
				_unslot(id)
		slot_ids = ["", "", "", ""]
		return
	var list := _slot_list()
	var ids: Array = ["", list[1], list[2], list[3]]
	for k in range(1, 4):
		if panels.has(ids[k]) and not panels[ids[k]]["wanted"]:
			ids[k] = ""  # belongs to the other mode
	if not auto_off and panels.has(AUTO_PANEL):
		ids[0] = AUTO_PANEL
	slot_ids = ids
	var options: Array = []
	for id in panels:
		if _slotted(id) and panels[id]["wanted"] and id != AUTO_PANEL:
			options.append(id)
	for n in 4:
		var f: Dictionary = slot_frames[n]
		var id: String = ids[n]
		if n == 0:
			(f["auto"] as Label).text = "closed" if auto_off else ""
		else:
			var o: OptionButton = f["pick"]
			o.clear()
			o.add_item("(empty)")
			o.set_item_metadata(0, "")
			for oid in options:
				o.add_item(panels[oid]["title"])
				o.set_item_metadata(o.item_count - 1, oid)
				if oid == id:
					o.select(o.item_count - 1)
			if id == "":
				o.select(0)
		var note: Label = f["note"]
		note.text = ""
		if id == "":
			note.text = "Select something to open this window again." if n == 0 else "Pick a panel above."
		elif not panels.has(id):
			note.text = "Not available."
		elif panels[id]["hidden"]:
			note.text = "%s is hidden: pick it again above to show it." % panels[id]["title"]
		elif not panels[id]["wanted"]:
			note.text = "%s shows in %s." % [panels[id]["title"], panels[id].get("hint", "another mode or tool")]
		note.visible = note.text != ""
	for id in panels.keys().filter(_slotted):
		var panel: Control = panels[id]["panel"]
		var n: int = ids.find(id)
		if n >= 0:
			var holder: VBoxContainer = slot_frames[n]["holder"]
			if panel.get_parent() != holder:
				panel.reparent(holder, false)
			panel.size_flags_horizontal = Control.SIZE_FILL
			panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		elif _in_slot_holder(panel):
			_unslot(id)
		_refresh(id)


func _in_slot_holder(c: Node) -> bool:
	for f in slot_frames:
		if c.get_parent() == f["holder"]:
			return true
	return false


# Back to its owner, out of sight (or into its dock when windows are off).
func _unslot(id: String) -> void:
	var p: Dictionary = panels[id]
	if is_instance_valid(p["parent"]):
		p["panel"].reparent(p["parent"], false)
		_restore_layout(p["panel"], p["start"])
	if not _slotted(id):
		_apply_dock(id)
	_refresh(id)
