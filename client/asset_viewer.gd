extends Window
# "Browse...": large pictures of what a small list holds (asset_browser.gd), to look
# through without touching the scene. On the left the tags and packs of that list, on the
# right the pictures. Click one = see it as big as the window allows, a texture also
# repeated as on a wall, an object from all sides; the arrow keys go to the next one.
# "Use this" does what a click in the small list does. Fields that hold one texture or object
# open it straight away, to choose (dm_mode.gd browse): then a double click uses a picture too.

const Pictures := preload("res://asset_pictures.gd")
const InputActions := preload("res://input_actions.gd")
const Textures := preload("res://textures.gd")
const GameWindow := preload("res://game_window.gd")
const WHOLE := Vector2i(100000, 100000)  # the usual size: the whole screen
const SMALLEST := 80.0         # px: the size slider's ends
const LARGEST := 512.0
const GAP := 14.0
const LINE := 24.0             # px under each picture for its name
const LARGE := 1024            # px a picture is read at when it is shown alone
const CLICK := 6.0             # px the mouse may move and it is still a click
const FILE := "user://launch.cfg"

var _from                      # the small list that asked
var _list                      # our own at the side: search, tags, ticks, tagging
var _pics: Pictures
var _keys: Array = []          # what shows, as item keys
var _at := -1                  # the one the keys and "Use this" work with
var _picked := {}              # item key -> true
var _looked: Array = []        # what was searched for when _keys was made
var _alone := false            # one large picture shows, not the grid
var _names := {}               # item key -> TextLine, its name cut to the width of the grid
var _dirty := false            # what is in view changed

var _scroll: ScrollContainer
var _grid: Control
var _size: HSlider
var _size_row: Control
var _count: Label
var _single: Control           # a texture alone
var _around: SubViewportContainer  # an object alone
var _stage: Pictures.Stage
var _body := ""                # the object on that stage
var _repeat: CheckBox
var _back: Button
var _prev: Button
var _next: Button
var _use: Button
var _none: Button              # nothing of all this ("Original look")
var _info: Label
var _zoom := 1.0               # of the picture alone; 1 = all of it shows
var _shift := Vector2.ZERO     # how far it was dragged
var _turn := Vector2(0.6, 0.42)
var _press := Vector2.INF      # where the left button went down on the grid
var _was_modal := false


func _init() -> void:
	visible = false
	exclusive = true
	close_requested.connect(close)


func _build() -> void:
	var back := PanelContainer.new()
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.09, 0.09, 0.1)
	box.set_content_margin_all(10)
	back.add_theme_stylebox_override("panel", box)
	add_child(back)
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 12)
	back.add_child(split)
	_list = _from.get_script().new()
	_list.groups_only = true
	_list.custom_minimum_size = Vector2(300, 0)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_stretch_ratio = 0.36
	split.add_child(_list)
	_list.setup(_from.type, "Search (name, tag or pack)")
	_list._tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.filtered.connect(_fill)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(right)
	var row := HBoxContainer.new()
	right.add_child(row)
	_back = _button(row, "< All pictures", _show_grid, "Back to all of them (Esc).")
	_count = Label.new()
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_count)
	_repeat = CheckBox.new()
	_repeat.text = "Repeated"
	_repeat.focus_mode = Control.FOCUS_NONE
	_repeat.tooltip_text = "Side by side, as on a wall or floor, to see its seams and pattern."
	_repeat.toggled.connect(func(_on): _fit())
	row.add_child(_repeat)
	_size_row = HBoxContainer.new()
	_size_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_size_row)
	var l := Label.new()
	l.text = "Size"
	_size_row.add_child(l)
	_size = HSlider.new()
	_size.min_value = SMALLEST
	_size.max_value = LARGEST
	_size.focus_mode = Control.FOCUS_NONE
	_size.custom_minimum_size = Vector2(220, 0)
	_size.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_size.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_size.tooltip_text = "Size of the pictures (Ctrl+wheel)."
	var cfg := ConfigFile.new()
	cfg.load(FILE)
	_size.value = float(cfg.get_value("browse", "size", 200.0))
	_size.value_changed.connect(func(_v): _resized())
	_size_row.add_child(_size)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.get_v_scroll_bar().value_changed.connect(func(_v): _dirty = true)
	right.add_child(_scroll)
	_grid = Control.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.tooltip_text = "Click: see it large. Ctrl or Shift+click: pick several, to tag or use them.\nDrag onto a tag on the left: give it that tag."
	_grid.draw.connect(_draw_grid)
	_grid.gui_input.connect(_on_grid_input)
	_grid.resized.connect(_resized)
	_grid.set_drag_forwarding(_drag, Callable(), Callable())
	_scroll.add_child(_grid)

	_single = Control.new()
	_single.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_single.clip_contents = true
	_single.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_single.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_single.tooltip_text = "Wheel: closer or further. Drag: move it."
	_single.draw.connect(_draw_single)
	_single.gui_input.connect(_on_alone_input.bind(_single))
	right.add_child(_single)
	_around = SubViewportContainer.new()
	_around.stretch = true
	_around.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_around.tooltip_text = "Drag: turn it. Wheel: closer or further."
	_around.gui_input.connect(_on_alone_input.bind(_around))
	right.add_child(_around)
	_stage = Pictures.Stage.new()
	_stage.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_around.add_child(_stage)

	row = HBoxContainer.new()
	right.add_child(row)
	_info = Label.new()
	_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_info.clip_text = true
	_info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_info)
	_prev = _button(row, "< Previous", _step.bind(-1), "The one before (left arrow key).")
	_next = _button(row, "Next >", _step.bind(1), "The one after (right arrow key).")
	_none = _button(row, "", func():
		close()
		_from.none_picked.emit(), "Closes this window and takes none of these.")
	_use = _button(row, "Use this", _use_it, "Closes this window and picks it, the same as a click in the small list (Enter in the large view).\nNothing in the scene changes before you use the tool.")
	_pics = Pictures.new()
	add_child(_pics)
	_pics.came.connect(func(_key):
		_grid.queue_redraw()
		_single.queue_redraw()
		_show_body())
	var keys := KeyCatcher.new()
	keys.on_key = _on_key
	add_child(keys)
	get_tree().root.size_changed.connect(_fill_screen)


# Keys nobody typing in the search box needs.
class KeyCatcher extends Node:
	var on_key: Callable

	func _unhandled_key_input(event: InputEvent) -> void:
		if event.pressed and on_key.call(event):
			get_viewport().set_input_as_handled()


func _button(parent: Control, text: String, cb: Callable, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func open(from) -> void:
	_from = from
	if _list == null:
		_build()
	title = {"texture": "Browse textures", "object": "Browse objects", "all": "Browse textures and objects"}[from.type] if from.asked == "" else "Choose: " + from.asked
	_none.text = from.none
	_none.visible = from.none != ""
	_use.tooltip_text = "Closes this window and picks it, the same as a click in the small list (Enter in the large view).\nNothing in the scene changes before you use the tool." if from.asked == "" \
			else "Closes this window and takes it (a double click on the picture does the same, or Enter in the large view)."
	_was_modal = InputActions.modal_open
	InputActions.modal_open = true  # (the arrow keys would move the map behind it)
	GameWindow.popup_kept(self, "gm.browse", WHOLE)
	_looked = []
	_list.take(from)  # fills the grid (_fill)
	min_size = Vector2i(get_contents_minimum_size())  # smaller would cut off the pictures
	var now := _keys.find(from._current)
	if now < 0 and from.asked != "":
		_picked.clear()  # (what was chosen for something else)
		_at = -1
		_list.mark([], "")
		_show_info()
	if now >= 0:
		_pick([_keys[now]], now)
		await get_tree().process_frame  # the grid has its height now
		_bring_into_view()


func close() -> void:
	if not visible:
		return
	hide()
	InputActions.modal_open = _was_modal
	_alone = false
	_show_body()
	_pics.rest()
	var cfg := ConfigFile.new()
	cfg.load(FILE)
	cfg.set_value("browse", "size", _size.value)
	cfg.save(FILE)


func _exit_tree() -> void:
	if visible:
		InputActions.modal_open = _was_modal


# The small list got other items (a picture was sent).
func renew() -> void:
	_list.take(_from)


func _fill_screen() -> void:
	if visible and get_meta("opened", []) == [position, size]:  # not sized by hand meanwhile
		GameWindow.popup_kept(self, "gm.browse", WHOLE)


# ---------------- What shows ----------------

func _fill() -> void:
	var was: String = _keys[_at] if _at >= 0 and _at < _keys.size() else ""
	var looked: Array = _list.looked_for()
	var anew := looked != _looked
	_looked = looked
	_keys = _list.keys_here()
	for key in _picked.keys():
		if not _keys.has(key):
			_picked.erase(key)
	_at = _keys.find(was)
	if _at < 0 and not _list._picked.is_empty():
		_list.mark([], "")
	_count.text = "%d shown" % _keys.size() if not _keys.is_empty() else "Nothing found"
	if anew or _at < 0:
		_show_grid()
		_scroll.scroll_vertical = 0
	else:
		_show_info()
	_resized()


func _show_grid() -> void:
	_alone = false
	_show_parts()
	_bring_into_view.call_deferred()


func _show_alone(i: int) -> void:
	if i < 0 or i >= _keys.size():
		return
	gui_release_focus()  # (the arrow keys no longer belong to the search box)
	_alone = true
	_pick([_keys[i]], i)
	_fit()
	_show_parts()


func _step(by: int) -> void:
	_show_alone(clampi(_at + by, 0, _keys.size() - 1))


func _show_parts() -> void:
	var object: bool = _alone and _keys[_at].begins_with("o:")
	_scroll.visible = not _alone
	_size_row.visible = not _alone
	_back.visible = _alone
	_single.visible = _alone and not object
	_repeat.visible = _single.visible
	_around.visible = object
	_prev.visible = _alone
	_next.visible = _alone
	_show_info()
	_show_body()
	_dirty = true


func _show_info() -> void:
	var n := _picked.size()
	_use.disabled = _at < 0
	_use.text = "Use this" if n < 2 or not _from.several else "Use these %d" % n
	_prev.disabled = _at <= 0
	_next.disabled = _at >= _keys.size() - 1
	if _at < 0:
		_info.text = "Click a picture to see it large."
		return
	var key: String = _keys[_at]
	var it: Dictionary = _list._items[key]
	var px: Vector2i = Textures.library().get(it["id"], {}).get("size", Vector2i.ZERO) if key.begins_with("t:") else Vector2i.ZERO
	_info.text = "%s%s   Pack: %s%s   Tags: %s" % ["%d of %d:  " % [_at + 1, _keys.size()] if _alone else "", it["name"], it["pack"],
			"   %d x %d" % [px.x, px.y] if px.x > 0 else "", _list._tag_text(key)]


func _pick(keys: Array, now: int) -> void:
	_picked.clear()
	for key in keys:
		_picked[key] = true
	_at = now
	_list.mark(_picked.keys(), _keys[now])
	_show_info()
	_grid.queue_redraw()


func _use_it() -> void:
	if _at < 0:
		return
	var keys := _picked.keys()
	var now: String = _keys[_at]
	close()
	_from.use(keys, now)


func _on_key(e: InputEventKey) -> bool:
	match e.keycode:
		KEY_ESCAPE:
			if _alone:
				_show_grid()
			else:
				close()
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if _alone and e.keycode != KEY_SPACE:
				_use_it()
			elif _alone:
				_show_grid()
			else:
				_show_alone(_at)
			return true
	var by: int = {KEY_LEFT: -1, KEY_RIGHT: 1, KEY_UP: -1 if _alone else -_columns(), KEY_DOWN: 1 if _alone else _columns(),
			KEY_HOME: -_keys.size(), KEY_END: _keys.size()}.get(e.keycode, 0)
	if by == 0 or _keys.is_empty():
		return false
	if _alone:
		_step(by)
	else:
		var to := clampi(_at + by, 0, _keys.size() - 1) if _at >= 0 else 0
		_pick([_keys[to]], to)
		_bring_into_view()
	return true


# ---------------- The grid ----------------
# One control that draws the pictures in view: however many there are, only those cost.

func _cell() -> Vector2:
	return Vector2(_grid.size.x / _columns(), _size.value + LINE + GAP)


func _columns() -> int:
	return maxi(1, int(_grid.size.x / (_size.value + GAP)))


func _rows() -> int:
	return ceili(float(_keys.size()) / _columns())


# The slider or the window changed: what was at the top stays there.
var _last := Vector2(1, 1)     # columns and row height before

func _resized() -> void:
	var top := int(_scroll.scroll_vertical / _last.y) * int(_last.x)
	_names.clear()
	_grid.custom_minimum_size.y = _rows() * _cell().y
	var now := Vector2(_columns(), _cell().y)
	if now != _last:
		_last = now
		_scroll_to.call_deferred(top / int(now.x) * now.y)
	_dirty = true


func _scroll_to(y: float) -> void:
	await get_tree().process_frame  # the scroll bar knows the new height
	_scroll.scroll_vertical = int(y)


func _bring_into_view() -> void:
	if _at < 0:
		return
	var y := _at / _columns() * _cell().y
	if y < _scroll.scroll_vertical:
		_scroll.scroll_vertical = int(y)
	elif y + _cell().y > _scroll.scroll_vertical + _scroll.size.y:
		_scroll.scroll_vertical = int(y + _cell().y - _scroll.size.y)


# The items in view, with `more` screens above and below: [first, behind the last].
func _in_view(more := 0.0) -> Vector2i:
	var h := _cell().y
	var top := _scroll.scroll_vertical - _scroll.size.y * more
	return Vector2i(maxi(0, int(top / h)) * _columns(),
			mini(_keys.size(), ceili((top + _scroll.size.y * (1.0 + 2.0 * more)) / h) * _columns()))


func _process(_delta: float) -> void:
	if not visible or not _dirty:
		return
	_dirty = false
	_grid.queue_redraw()
	var list := []
	if _alone:
		# This one, the neighbours, and what the grid shows again after Esc.
		for i in [_at, _at + 1, _at - 1]:
			if i >= 0 and i < _keys.size():
				list.append([_keys[i], Pictures.BODY if _keys[i].begins_with("o:") else LARGE])
	var side := 128
	while side < _size.value and side < int(LARGEST):
		side *= 2
	var see := _in_view()
	var near := _in_view(1.0)
	for i in range(see.x, see.y):
		list.append([_keys[i], side])
	for i in range(see.y, near.y):
		list.append([_keys[i], side])
	for i in range(see.x - 1, near.x - 1, -1):
		list.append([_keys[i], side])
	_pics.want(list)


func _draw_grid() -> void:
	var cell := _cell()
	var px: float = _size.value
	var see := _in_view()
	var font := _grid.get_theme_default_font()
	for i in range(see.x, see.y):
		var key: String = _keys[i]
		var at := Vector2(i % _columns() * cell.x + (cell.x - px) / 2.0, i / _columns() * cell.y + GAP / 2.0)
		if _picked.has(key):
			_grid.draw_rect(Rect2(at - Vector2(5, 5), Vector2(px + 10, px + LINE + 6)), Color(0.2, 0.38, 0.6))
		_grid.draw_rect(Rect2(at, Vector2(px, px)), Color(0.2, 0.2, 0.22))
		var t := _pics.picture(key)
		if t != null:
			var s := t.get_size() * px / maxf(t.get_width(), t.get_height())
			_grid.draw_texture_rect(t, Rect2(at + (Vector2(px, px) - s) / 2.0, s), false)
		elif _pics.is_missing(key):
			_grid.draw_string(font, at + Vector2(6, 20), "Can't be read", HORIZONTAL_ALIGNMENT_LEFT, px - 12, 12)
		if not _names.has(key):
			var line := TextLine.new()
			line.add_string(str(_list._items[key]["name"]), font, 13)
			line.width = px
			line.alignment = HORIZONTAL_ALIGNMENT_CENTER
			line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			_names[key] = line
		(_names[key] as TextLine).draw(_grid.get_canvas_item(), at + Vector2(0, px + 2))


func _at_mouse(pos: Vector2) -> int:
	var i := int(pos.y / _cell().y) * _columns() + mini(int(pos.x / _cell().x), _columns() - 1)
	return i if pos.y >= 0.0 and i < _keys.size() else -1


func _on_grid_input(e: InputEvent) -> void:
	if not e is InputEventMouseButton:
		return
	if e.pressed and e.ctrl_pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_size.value *= 1.1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.1
		_grid.accept_event()
		return
	if e.button_index != MOUSE_BUTTON_LEFT:
		return
	if e.pressed:
		_press = e.position
		return
	var i := _at_mouse(e.position)
	if e.position.distance_to(_press) > CLICK or i < 0:
		return
	if e.shift_pressed and _at >= 0:
		var keys := _picked.keys()
		for k in range(mini(i, _at), maxi(i, _at) + 1):
			keys.append(_keys[k])
		_pick(keys, i)
	elif e.ctrl_pressed or e.meta_pressed:
		var keys := _picked.keys()
		if _picked.has(_keys[i]) and keys.size() > 1:
			keys.erase(_keys[i])
			i = _keys.find(keys[-1])
		else:
			keys.append(_keys[i])
		_pick(keys, i)
	elif not e.shift_pressed:
		_show_alone(i)
	else:
		_pick([_keys[i]], i)


func _drag(_pos: Vector2) -> Variant:
	var i := _at_mouse(_press)
	_press = Vector2.INF
	if i < 0:
		return null
	var keys: Array = _picked.keys() if _picked.has(_keys[i]) else [_keys[i]]
	var l := Label.new()
	l.text = str(_list._items[keys[0]]["name"]) if keys.size() == 1 else "%d items" % keys.size()
	_grid.set_drag_preview(l)
	return {"tag_items": keys}


# ---------------- One alone ----------------

func _fit() -> void:
	_zoom = 1.0
	_shift = Vector2.ZERO
	_turn = Vector2(0.6, 0.42)
	_single.queue_redraw()
	if _body != "":
		_stage.aim(_turn.x, _turn.y, _zoom)


# How big the picture is drawn: whole, or repeated three times over the shorter side.
func _drawn(t: Texture2D) -> Vector2:
	var room := _single.size
	var s := t.get_size()
	if _repeat.button_pressed:
		return s / maxf(s.x, s.y) * minf(room.x, room.y) / 3.0 * _zoom
	return s * minf(room.x / s.x, room.y / s.y) * _zoom


func _draw_single() -> void:
	if _at < 0:
		return
	var t := _pics.picture(_keys[_at])
	if t == null:
		_single.draw_string(_single.get_theme_default_font(), Vector2(12, 28),
				"It can't be read." if _pics.is_missing(_keys[_at]) else "Reading it ...")
		return
	var s := _drawn(t)
	var from := _single.size / 2.0 - s / 2.0 + _shift
	if _repeat.button_pressed:
		var k := t.get_size() / s
		_single.draw_texture_rect_region(t, Rect2(Vector2.ZERO, _single.size), Rect2(-from * k, _single.size * k))
	else:
		_single.draw_texture_rect(t, Rect2(from, s), false)


func _show_body() -> void:
	var key: String = _keys[_at] if _alone and _at >= 0 and _around.visible else ""
	if key == _body and key != "":
		return
	if _body != "":
		var old := _stage._node
		_stage.put(null)
		old.free()
		_body = ""
	if key != "" and _pics.bodies.has(key):
		_stage.put(_pics.bodies[key].duplicate())  # (its own one may be in front of the other camera)
		_stage.aim(_turn.x, _turn.y, _zoom)
		_body = key


func _on_alone_input(e: InputEvent, c: Control) -> void:
	var by := 0.0
	if e is InputEventMouseButton and e.double_click and e.button_index == MOUSE_BUTTON_LEFT and _from.asked != "":
		c.accept_event()
		_use_it()
		return
	if e is InputEventMouseButton and e.pressed:
		by = {MOUSE_BUTTON_WHEEL_UP: 1.15, MOUSE_BUTTON_WHEEL_DOWN: 1.0 / 1.15}.get(e.button_index, 0.0)
	if by > 0.0:
		_zoom = maxf(_zoom * by, 0.01)
		_shift = (_shift - (e.position - c.size / 2.0)) * by + (e.position - c.size / 2.0)  # towards the mouse
	elif e is InputEventMouseMotion and e.button_mask & MOUSE_BUTTON_MASK_LEFT:
		_shift += e.relative
		_turn = Vector2(_turn.x + e.relative.x * 0.01, clampf(_turn.y + e.relative.y * 0.01, -1.5, 1.5))
	else:
		return
	c.accept_event()
	_single.queue_redraw()
	if _body != "":
		_stage.aim(_turn.x, _turn.y, _zoom)
