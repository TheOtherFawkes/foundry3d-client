extends Node
# Size and place of every window that isn't one of the GM's (those are ui_panels.gd's):
# - keep(panel, id, title): a window of our own (a PanelContainer). Drag any edge or corner
#   to size it, its title to move it, double click an edge for the usual size.
# - popup_kept(window, id, size): opens a Godot Window (they have edges and a title already).
# - keep_popup(popup, id): a list that pops up under a button.
# Both size and place are remembered on this computer (user://ui/windows.json). Until it is
# sized by hand a window is as big as its contents, but never bigger than the screen; what
# doesn't fit scrolls, under the title, which stays. What was sized by hand stays so, whatever
# its contents do.

const Settle := preload("res://settle.gd")
const Edges := preload("res://window_edges.gd")
const SAVE_PATH := "user://ui/windows.json"
const REACH := 80.0            # px of a window that stay on the screen, to grab it by

static var _all = null         # id -> {x, y, w, h}: only what was changed by hand
static var _open: Array = []   # every keeper there is (weak references)

var id := ""
var panel: PanelContainer
var least := Vector2.ZERO      # the usual size is at least this
var middle := Vector2(0.5, 0.5)  # the usual place: this part of the free room on the left and above
var usual_place := Callable()  # ... or what this says: () -> its corner
var soft := {}                 # a list or text box -> the size it has in a window of the usual size. Sized by hand, the window decides
var _scroll: ScrollContainer   # everything but the title
var _title: Control            # the title, or the row it is in with its buttons
var _head := MarginContainer.new()  # what holds that
var _edges: Control
var _grab = null               # the title is held: from the mouse to the window's corner


# title: what it is dragged by. lists: see `soft` (texts that wrap are added to them).
static func keep(p: PanelContainer, window_id: String, title: Control, lists: Array = []) -> Node:
	var w = load("res://game_window.gd").new()
	w.id = window_id
	w.panel = p
	w.least = p.custom_minimum_size
	for l in lists:
		w.soft[l] = (l as Control).custom_minimum_size
	for l in p.find_children("*", "Label", true, false):  # texts wrap before a narrow window scrolls
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF and l.custom_minimum_size.x > 120.0:
			w.soft[l] = l.custom_minimum_size
	w._set_up(title)
	p.add_child(w)
	return w


func _set_up(title: Control) -> void:
	panel.custom_minimum_size = Vector2.ZERO
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.grow_horizontal = Control.GROW_DIRECTION_END
	panel.grow_vertical = Control.GROW_DIRECTION_END
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	var inside: Control = panel.get_child(0)
	_title = title if title.get_parent() is VBoxContainer else title.get_parent()
	if title is Label and title.autowrap_mode == TextServer.AUTOWRAP_OFF:
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var all_of_it := VBoxContainer.new()
	all_of_it.add_theme_constant_override("separation", 0)
	panel.add_child(all_of_it)
	# The title keeps the window's margins, and its distance to what is under it.
	_head.add_theme_constant_override("margin_bottom", (_title.get_parent() as Control).get_theme_constant("separation"))
	if inside is MarginContainer:
		for side in ["margin_left", "margin_right", "margin_top"]:
			_head.add_theme_constant_override(side, inside.get_theme_constant(side))
		inside.add_theme_constant_override("margin_top", 0)
	all_of_it.add_child(_head)
	_title.reparent(_head, false)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	all_of_it.add_child(_scroll)
	inside.reparent(_scroll, false)
	inside.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inside.size_flags_vertical = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_STOP
	title.mouse_default_cursor_shape = Control.CURSOR_MOVE
	title.gui_input.connect(_on_title)
	_edges = Edges.add_to(panel)
	_edges.dragged.connect(func(r: Rect2, side: Vector2i):
		var s := _mine()
		if side.x != 0:
			s["w"] = r.size.x
		if side.y != 0:
			s["h"] = r.size.y
		s["x"] = r.position.x
		s["y"] = r.position.y
		fit())
	_edges.dropped.connect(save_all)
	_edges.reset.connect(func():
		all().erase(id)
		save_all()
		fit())
	panel.visibility_changed.connect(fit)
	_open.append(weakref(self))
	Settle.add(_fit_now)


func _on_title(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			_grab = panel.position - e.global_position
		elif _grab != null:
			_grab = null
			save_all()
	elif e is InputEventMouseMotion and _grab != null:
		var s := _mine()
		s["x"] = _grab.x + e.global_position.x
		s["y"] = _grab.y + e.global_position.y
		fit()


# Another window in the same panel from now on (the GM's editor in the character sheet).
func use(window_id: String, usual: Vector2, place := Callable()) -> void:
	id = window_id
	least = usual
	usual_place = place
	fit()


# Somebody wants to see it now: where it was left (nearly) off the screen, it comes back onto it.
func bring_back() -> void:
	fit()
	var r := panel.get_global_rect()
	var room := panel.get_viewport_rect()
	if room.intersection(r).get_area() < r.get_area() * 0.6:
		var s := _mine()
		s["x"] = clampf(r.position.x, 8.0, maxf(room.size.x - r.size.x - 8.0, 8.0))
		s["y"] = clampf(r.position.y, 8.0, maxf(room.size.y - r.size.y - 8.0, 8.0))
		fit()


func _fit_now() -> Rect2:
	fit()
	return panel.get_global_rect() if is_instance_valid(panel) else Rect2()


func fit() -> void:
	if not is_instance_valid(panel) or not panel.is_visible_in_tree():
		return
	var room := panel.get_viewport_rect().size
	var s: Dictionary = all().get(id, {})
	for l in soft:
		var full: Vector2 = soft[l]
		(l as Control).custom_minimum_size = Vector2(minf(full.x, 120.0) if s.has("w") else full.x, minf(full.y, 60.0) if s.has("h") else full.y)
	var edge := panel.get_theme_stylebox("panel").get_minimum_size()
	var need := _need(edge)
	var corner: Vector2 = usual_place.call() if usual_place.is_valid() else Vector2(8, 8)
	var free := room - corner - Vector2(8, 8)  # so that all its edges can be grabbed
	if not s.has("h"):  # too low a screen: the lists give way before the window scrolls
		for l in soft:
			var over := need.y - free.y
			if over > 0.0 and l.is_visible_in_tree():
				l.custom_minimum_size.y = maxf(minf(soft[l].y, 60.0), l.custom_minimum_size.y - over)
				need = _need(edge)
	if need.y > float(s.get("h", free.y)):
		need.x += _scroll.get_v_scroll_bar().get_combined_minimum_size().x
	need = need.max(least).min(free)
	var want := Vector2(float(s.get("w", need.x)), float(s.get("h", need.y))).min(room).max(panel.get_combined_minimum_size())
	var at := (room - want) * middle
	if s.has("x"):
		at = Vector2(float(s["x"]), float(s["y"]))
	elif usual_place.is_valid():
		at = corner
	at = Vector2(clampf(at.x, REACH - want.x, room.x - REACH), clampf(at.y, 0.0, maxf(room.y - 40.0, 0.0)))
	if panel.size != want:
		panel.size = want
	if panel.position != at:
		panel.position = at


func _need(edge: Vector2) -> Vector2:
	var head := _head.get_combined_minimum_size()
	return Vector2(maxf(_title_width(), (_scroll.get_child(0) as Control).get_combined_minimum_size().x), head.y + (_scroll.get_child(0) as Control).get_combined_minimum_size().y) + edge


# How wide the title is when nothing of it is cut off.
func _title_width() -> float:
	var out := _head.get_theme_constant("margin_left") + _head.get_theme_constant("margin_right") + 0.0
	var parts: Array = _title.get_children().filter(func(c): return c is Control and c.visible) if _title is Container else [_title]
	for c in parts:
		if c is Label and c.autowrap_mode == TextServer.AUTOWRAP_OFF:
			out += c.get_theme_font("font").get_multiline_string_size(c.text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x + 1.0
		else:
			out += c.get_combined_minimum_size().x
	if parts.size() > 1:
		out += (parts.size() - 1) * _title.get_theme_constant("h_separation" if _title is FlowContainer else "separation")
	return out


func _mine() -> Dictionary:
	return all().get_or_add(id, {})


# ---------------- Godot's own windows ----------------

static func popup_kept(w: Window, window_id: String, usual: Vector2i) -> void:
	var room := Vector2i(w.get_parent().get_viewport().get_visible_rect().size)
	var s: Dictionary = all().get(window_id, {})
	var rect: Rect2i
	if s.has("w"):
		var size := Vector2i(int(s["w"]), int(s["h"])).min(room - Vector2i(0, 36))
		var at := Vector2i(int(s["x"]), int(s["y"]))
		rect = Rect2i(at.clamp(Vector2i(int(REACH) - size.x, 36), room - Vector2i(int(REACH), 20)), size)
	else:
		var size := usual.min(room - Vector2i(20, 50))
		rect = Rect2i((room.x - size.x) / 2, maxi((room.y - size.y) / 2, 38), size.x, size.y)
	# (Wrapped texts ask for far too much height until they are laid out, and the window would grow
	# with them: it only follows its contents again once they have their places, still before it is drawn.)
	if not w.has_meta("wraps"):
		w.set_meta("wraps", w.wrap_controls)
	if not w.has_meta("grab"):
		w.set_meta("grab", true)
		w.size_changed.connect(_grab_area.bind(w))
	w.wrap_controls = false
	w.popup(rect)
	Settle.after(_opened.bind(w, window_id, rect))


# Godot's own edges: as wide as those of our windows.
static func _grab_area(w: Window) -> void:
	w.add_theme_constant_override("resize_margin", int(Edges.beside(Vector2(w.size))))


static func _opened(w, window_id: String, rect: Rect2i) -> void:
	if not is_instance_valid(w) or not w.has_meta("wraps"):
		return
	w.wrap_controls = w.get_meta("wraps")
	w.remove_meta("wraps")
	if not w.visible:
		return
	w.size = rect.size
	w.position = rect.position
	_grab_area(w)
	w.set_meta("opened", [w.position, w.size])
	if not w.has_meta("kept"):
		w.set_meta("kept", window_id)
		w.visibility_changed.connect(_on_window.bind(w))
		w.tree_exiting.connect(_on_window.bind(w, true))
		var timer := Timer.new()
		timer.one_shot = true
		timer.wait_time = 0.5
		w.add_child(timer, false, Node.INTERNAL_MODE_BACK)
		timer.timeout.connect(_store.bind(w))
		w.size_changed.connect(timer.start)


# Closed (or the game ends): what the player made of it is kept.
static func _on_window(w: Window, going := false) -> void:
	if w.visible and not going or not w.has_meta("opened"):
		return
	_store(w)
	w.remove_meta("opened")


# Sized or moved by hand since it opened: saved, so that it is kept even when the game ends by force.
static func _store(w: Window) -> void:
	if w.has_meta("opened") and w.get_meta("opened") != [w.position, w.size]:
		all()[w.get_meta("kept")] = {"x": w.position.x, "y": w.position.y, "w": w.size.x, "h": w.size.y}
		save_all()


# A popup opens where its button is: only its size is remembered. Call it once.
static func keep_popup(p: Popup, window_id: String) -> void:
	var inside: Control = p.get_child(0)
	var e := Edges.add_to(inside, ["left", "right", "top", "bottom"], 0.0)
	e.whole = p
	e.dragged.connect(func(r: Rect2, _side: Vector2i):
		p.position = Vector2i(r.position)
		p.size = Vector2i(r.size)
		all()[window_id] = {"w": p.size.x, "h": p.size.y})
	e.dropped.connect(save_all)
	e.reset.connect(func():
		all().erase(window_id)
		save_all()
		p.reset_size())


# The size a popup should open with.
static func popup_size(p: Popup, window_id: String, more := Vector2i.ZERO) -> Vector2i:
	var s: Dictionary = all().get(window_id, {})
	var usual := Vector2i(p.get_contents_minimum_size())
	return usual.max(Vector2i(int(s["w"]), int(s["h"])) if s.has("w") else usual + more).min(Vector2i(p.get_parent().get_viewport().get_visible_rect().size))


# ---------------- Saving ----------------

static func all() -> Dictionary:
	if _all == null:
		_all = {}
		var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH)) if FileAccess.file_exists(SAVE_PATH) else null
		if d is Dictionary:
			for k in d:
				if d[k] is Dictionary and d[k].values().all(func(v): return v is float) and d[k].has("x") == d[k].has("y"):
					_all[k] = d[k]
	return _all


static func save_all() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_PATH.get_base_dir())
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(all()))


# View > Reset layout: all of them back to their usual size and place.
static func reset_all() -> void:
	_all = {}
	save_all()
	for w in _open:
		if w.get_ref() != null:
			w.get_ref().fit()
