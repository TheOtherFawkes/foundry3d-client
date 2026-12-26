extends AcceptDialog
# "Clutter": what the Generator strews about (opened beside its Clutter style).
# On the left the clutter styles and the clutter lists; in the middle the picked
# one: a style's places with the lists that go there, or a list's objects; on the
# right every object there is, to add by button or by dragging. Every change
# counts at once and is saved for all worlds (asset_roles.gd).

const AR := preload("res://asset_roles.gd")
const AssetBrowser := preload("res://asset_browser.gd")
const GameWindow := preload("res://game_window.gd")
const Models := preload("res://models.gd")
const PaintMask := preload("res://paint_mask.gd")
const Props := preload("res://props.gd")
const SceneView := preload("res://scene_view.gd")

const NAME := 0
const OFTEN := 1
const SHARE := 2
const OUT := 3
const MOST := 1000000.0        # a number box needs some end; far above any use
const PLACES := {
	"inside": "Dungeon rooms", "house": "Rooms in houses",
	"living": "Village houses: living rooms", "bedroom": "Village houses: bedrooms", "storeroom": "Village houses: storerooms", "cave": "Cave chambers",
	"outside": "Outside, on the grass", "yard": "Around each house", "plaza": "Around the town square",
	"center": "Middle of the town square", "lights": "Lights by house doors", "fence": "Fences round houses",
	"walls": "Walls of houses", "drip": "Caves: stalagmites, stalactites, columns",
	"woods": "Landscapes: trees of the woods", "undergrowth": "Landscapes: under the trees", "rocks": "Landscapes: rocks", "shore": "Landscapes: by the water"}
# AR.PARAMS on screen: [heading or "", key, label, tooltip].
const NUMBERS := [
	["Dungeon rooms", "room_density", "Objects per square", "Times the Generator's Clutter."],
	["", "room_most", "At most in one room", ""],
	["", "room_size", "Size, from - to", "Each object gets a random size between these. 1 = its own size."],
	["Rooms in houses", "inside_density", "Objects per square", "Times the Generator's Clutter."],
	["", "inside_most", "At most in one house", ""],
	["", "inside_size", "Size, from - to", ""],
	["Cave chambers", "cave_density", "Objects per square", "Times the Generator's Clutter."],
	["", "cave_most", "At most in one chamber", ""],
	["", "cave_size", "Size, from - to", ""],
	["Stalagmites, stalactites, columns", "drip_density", "Objects per square", "In caves. Times the Generator's Clutter."],
	["", "drip_size", "Size, from - to", "Each gets a random size between these, bigger ones in the middle of a group."],
	["", "drip_height", "Height, from - to", "1 = as high as its size makes it, 2 = twice as high."],
	["Outside, on the grass", "outside_density", "Objects per square", "Times the Generator's Clutter."],
	["", "outside_most", "At most on the map", ""],
	["", "outside_size", "Size, from - to", ""],
	["Landscapes", "undergrowth_density", "Under the trees, per square", "Times the Generator's Clutter."],
	["", "undergrowth_size", "Size, from - to", ""],
	["", "woods_size", "Size of the trees, from - to", ""],
	["", "rocks_density", "Groups of rocks per square", "Times the Generator's Rocks."],
	["", "rocks_size", "Size of the rocks, from - to", ""],
	["", "shore_density", "By the water, per square", "Times the Generator's Clutter."],
	["", "shore_size", "Size, from - to", ""],
	["Around each house", "yard_items", "Objects", "Times the Generator's Clutter."],
	["", "yard_size", "Size, from - to", ""],
	["", "house_lights", "Lights by the door", ""],
	["", "fence_chance", "Chance of a fence", "1 = every house at full Clutter."],
	["", "fence_gap", "Fence distance", "Squares from the house wall."],
	["Around the town square", "plaza_items", "Objects", ""],
	["", "plaza_size", "Size, from - to", ""],
	["House shapes", "room_min", "Smallest room side", "Squares."],
	["", "house_room", "Room size in town houses", "Squares: a house gets one room per this side squared of floor."],
	["", "notch_chance", "Chance of a cut corner", "Makes L, T and U shaped houses."],
	["", "notch_most", "Cut corners at most", ""],
	["", "notch_depth", "Depth of a cut, from - to", "Share of the house's side."],
]

signal changed                 # a list or style changed

var dm                         # dm_mode.gd
var now_textures: Callable     # () -> {floor, wall, ground, path} set in the Generator
var _what := "themes"          # what the middle shows: "themes" (styles) or "roles" (lists)
var _id := ""
var _style := ""               # the style shown last
var _fresh := false            # another one is shown now: from the top
var _side := {}                # "themes" / "roles" -> its ItemList on the left
var _back := {}                # ... -> its "Restore deleted" button
var _head: Label
var _name: LineEdit
var _reset: Button
var _style_box: TabContainer
var _places: Tree
var _add_list: MenuButton
var _numbers := {}             # param key -> [SpinBox] or [SpinBox, SpinBox]
var _list_box: VBoxContainer
var _tags_row: HFlowContainer
var _glow_box: VBoxContainer   # the objects that give light
var _glow: Tree
var _kind := ""                # the object in the picture
var _gives: CheckBox
var _color: ColorPickerButton
var _light_rows: Array = []    # the light's number rows
var _light := {}               # place in a light (asset_roles.gd) -> its SpinBox
var _any: LineEdit
var _none: LineEdit
var _items: Tree
var _grounds: PaintMask        # on which ground a list's objects stand
var _count: Label
var _browser
var _add_picked: Button
var _stage: Node3D             # what the preview shows stands on this
var _camera: Camera3D
var _shown_name: Label
var _ask: ConfirmationDialog
var _labels := {}              # kind -> name in the lists
var _filling := false


func setup(owner_dm) -> void:
	dm = owner_dm
	title = "Clutter"
	ok_button_text = "Close"
	exclusive = false
	visible = false
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 12)
	add_child(split)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(230, 0)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 0.4
	split.add_child(left)
	_build_side(left, "themes", "Clutter styles", "New style", "A style says which lists go where. The Generator uses the one you pick there.")
	left.add_child(HSeparator.new())
	_build_side(left, "roles", "Clutter lists", "New list", "A list is a set of objects; the Generator places a random one of them.\nDrag a list onto a place of a style to use it there.")
	_button(left, "Objects that give light", func(): _show("glow", "")).tooltip_text = "Every object that gives light by itself, such as torches. Change its light on the right, under the picture."

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(mid)
	var row := HBoxContainer.new()
	mid.add_child(row)
	_head = _label(row, "")
	_name = LineEdit.new()
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name.text_changed.connect(func(t: String):
		if not _filling:
			AR.rename(_what, _id, t)
			_after(false))
	row.add_child(_name)
	_button(row, "Copy", func():
		_show(_what, AR.copy(_what, _id))
		_after()).tooltip_text = "Make a second one like this, to change freely."
	_button(row, "Delete...", _ask_delete)
	_reset = _button(row, "Reset...", _ask_reset)
	_reset.tooltip_text = "Back to how it came with the game."
	_build_style(mid)
	_build_list(mid)
	_build_glow(mid)

	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(320, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 0.6
	split.add_child(right)
	_label(right, "All objects")
	_browser = AssetBrowser.new()
	_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_browser)
	_browser.setup("object", "Search objects (name, tag or pack)", 170.0)
	_browser._tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_browser.picked.connect(_preview)
	_add_picked = _button(right, "", func(): _add_kinds(_browser.picked_ids()))
	_shown_name = _label(right, "Click an object to see it")
	_shown_name.clip_text = true
	var frame := SubViewportContainer.new()
	frame.stretch = true
	frame.custom_minimum_size = Vector2(0, 120)
	right.add_child(frame)
	_build_light(right)
	var port := SubViewport.new()
	port.own_world_3d = true
	port.transparent_bg = true
	port.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	frame.add_child(port)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -30, 0)
	port.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color.WHITE
	env.environment.ambient_light_energy = 0.5
	port.add_child(env)
	_camera = Camera3D.new()
	port.add_child(_camera)
	_stage = Node3D.new()
	port.add_child(_stage)
	_ask = ConfirmationDialog.new()
	add_child(_ask)
	_browser.tags.changed.connect(func():
		AR.forget_items()
		if visible:
			_fill())


func _build_side(box: Control, what: String, head: String, new_text: String, tip: String) -> void:
	var l := _label(box, head)
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	var list := ItemList.new()
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.custom_minimum_size = Vector2(0, 120)
	list.tooltip_text = tip
	list.focus_mode = Control.FOCUS_NONE
	list.item_selected.connect(func(i: int): _show.call_deferred(what, str(list.get_item_metadata(i))))
	if what == "roles":
		list.set_drag_forwarding(func(at: Vector2):
			var i := list.get_item_at_position(at, true)
			if i < 0:
				return null
			var p := Label.new()
			p.text = list.get_item_text(i)
			list.set_drag_preview(p)
			if _what == "roles" and _style != "":
				_show.call_deferred("themes", _style)  # (back to the style it can be dropped on)
			return {"clutter_list": str(list.get_item_metadata(i))}, Callable(), Callable())
	box.add_child(list)
	_side[what] = list
	var row := HFlowContainer.new()
	box.add_child(row)
	_button(row, new_text, func():
		_show(what, AR.create(what, new_text))
		_after()
		_name.grab_focus()
		_name.select_all())
	var back := MenuButton.new()
	back.text = "Restore deleted"
	back.flat = false
	back.focus_mode = Control.FOCUS_NONE
	back.get_popup().index_pressed.connect(func(i: int):
		var id := str(back.get_popup().get_item_metadata(i))
		AR.restore(what, id)
		_show(what, id)
		_after())
	row.add_child(back)
	_back[what] = back


# The middle for a style: places and what goes there, and the numbers.
func _build_style(mid: Control) -> void:
	_style_box = TabContainer.new()
	_style_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_child(_style_box)
	var box := VBoxContainer.new()
	box.name = "What goes where"
	_style_box.add_child(box)
	_places = _tree(box, "In place")
	_places.set_drag_forwarding(Callable(), _can_drop_place, _drop_place)
	_places.multi_selected.connect(func(_i, _c, _on): _update_add())
	_places.item_activated.connect(func():
		var m: Dictionary = _places.get_selected().get_metadata(NAME)
		if AR.has_role(str(m.get("entry", ""))) and m["slot"] != "walls":
			_show.call_deferred("roles", m["entry"]))
	_add_list = MenuButton.new()
	_add_list.flat = false
	_add_list.focus_mode = Control.FOCUS_NONE
	_add_list.about_to_popup.connect(_fill_add_menu)
	_add_list.get_popup().index_pressed.connect(func(i: int): _add_entries([_add_list.get_popup().get_item_metadata(i)]))
	box.add_child(_add_list)

	var scroll := ScrollContainer.new()
	scroll.name = "Amounts and sizes"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_style_box.add_child(scroll)
	var nums := VBoxContainer.new()
	nums.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(nums)
	for n in NUMBERS:
		if n[0] != "":
			_label(nums, n[0]).add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
		var row := HBoxContainer.new()
		nums.add_child(row)
		var l := _label(row, "    " + n[2])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.tooltip_text = n[3]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		var key: String = n[1]
		_numbers[key] = []
		for i in (2 if AR.PARAMS[key] is Array else 1):
			var s := SpinBox.new()
			s.max_value = MOST
			s.step = 0.001 if key.ends_with("density") else 0.01
			if key.ends_with("_most") or key in ["plaza_items", "house_lights"]:
				s.step = 1
			s.custom_arrow_step = 0.01 if key.ends_with("density") else (1.0 if s.step == 1 else 0.1)
			s.tooltip_text = n[3]
			s.value_changed.connect(func(_v): _number_changed(key))
			row.add_child(s)
			_numbers[key].append(s)
	_label(nums, "Textures").add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
	_button(nums, "Use the Generator's textures for this style", func():
		AR.set_textures(_id, now_textures.call())
		_after(false)).tooltip_text = "Floor, walls, grass and paths as set in the Generator now. Picking this style there sets them again."


# The middle for a list: what fills it, and its objects.
func _build_list(mid: Control) -> void:
	_list_box = VBoxContainer.new()
	_list_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_child(_list_box)
	_tags_row = HFlowContainer.new()
	_list_box.add_child(_tags_row)
	var row := HBoxContainer.new()
	_list_box.add_child(row)
	var tip := "Objects whose file name has one of these in it are in the list too. Separate with commas; empty = none."
	_label(row, "Names with").tooltip_text = tip
	_any = _parts_box(row, "any", tip)
	_label(row, "but not")
	_none = _parts_box(row, "none", "Leaves out names with one of these in them.")
	_grounds = PaintMask.new()
	_list_box.add_child(_grounds)
	_grounds.setup(dm, ["Ground", ["Any", "Only chosen textures", "Never chosen textures"],
			"On which ground the Generator and Scatter put the objects of this list.\nOnly chosen textures: just there, such as trees only on grass.\nNever chosen textures: everywhere but there."])
	_grounds.edited.connect(func():
		AR.set_grounds(_id, _grounds.mask())
		_after(false))
	_items = _tree(_list_box, "Object")
	_items.set_drag_forwarding(Callable(), func(_at, d): return d is Dictionary and (d.has("tag_items") or d.has("tag")), func(_at, d):
		if d.has("tag"):
			_add_tag(d["tag"])
		else:
			_add_kinds(d["tag_items"].map(func(k): return str(k).substr(2))))
	_count = _label(_list_box, "")
	_count.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_count.custom_minimum_size = Vector2(380, 0)  # (else its height is worked out for no width at all)


# The middle for the objects that give light.
func _build_glow(mid: Control) -> void:
	_glow_box = VBoxContainer.new()
	_glow_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid.add_child(_glow_box)
	var l := _label(_glow_box, "Placed anywhere, these light up what is around them. Click one and change its light on the right; with several rows picked, all of them get it.")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(380, 0)
	_glow = _tree(_glow_box, "Object")
	_glow.set_column_title(OFTEN, "Bright")
	_glow.set_column_title(SHARE, "Dim")
	_glow.set_drag_forwarding(Callable(), func(_at, d): return d is Dictionary and d.has("tag_items"),
			func(_at, d): _add_kinds(d["tag_items"].map(func(k): return str(k).substr(2))))


# Under the picture: the light of the object in it.
func _build_light(right: Control) -> void:
	var row := HBoxContainer.new()
	right.add_child(row)
	_gives = CheckBox.new()
	_gives.text = "Gives light"
	_gives.focus_mode = Control.FOCUS_NONE
	_gives.disabled = true
	_gives.tooltip_text = "Every object of this kind, in every scene."
	_gives.toggled.connect(func(on: bool): _change_light(func(k: String, l: Array): return ([] if not on else (l if not l.is_empty() else _new_light(k)))))
	row.add_child(_gives)
	_color = ColorPickerButton.new()
	_color.edit_alpha = false
	_color.custom_minimum_size = Vector2(44, 0)
	_color.tooltip_text = "The light's colour."
	_color.popup_closed.connect(func(): _set_light(2, _color.color.to_html(false)))
	row.add_child(_color)
	_light_rows.append(_color)
	_light_rows.append(_button(row, "Reset", func(): _change_light(func(k: String, _l): return AR.shipped_light(k))))
	_light_rows[-1].tooltip_text = "The light it came with."
	var grid := GridContainer.new()
	grid.columns = 4
	right.add_child(grid)
	_light_rows.append(grid)
	for f in [[0, "Bright", 0.5, "Full brightness up to this many squares from the light."],
			[1, "Dim", 0.5, "From there the light fades, and is gone this many squares from it."],
			[4, "Strength %", 10.0, "How strong the light is; 100 = normal."],
			[3, "Height", 0.1, "Squares above the object's foot, at size 1."]]:
		var i: int = f[0]
		var l := _label(grid, f[1])
		l.tooltip_text = f[3]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		var s := SpinBox.new()
		s.max_value = MOST
		s.allow_lesser = i == 3
		s.step = 0.01
		s.custom_arrow_step = f[2]
		s.tooltip_text = f[3]
		s.value_changed.connect(func(v: float): _set_light(i, v))
		grid.add_child(s)
		_light[i] = s
	_show_light()


func _parts_box(row: Control, key: String, tip: String) -> LineEdit:
	var e := LineEdit.new()
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	e.tooltip_text = tip
	var done := func():
		var parts := Array(e.text.split(",", false)).map(func(p): return p.strip_edges()).filter(func(p): return p != "")
		if not _filling and _what == "roles" and AR.has_role(_id) and parts != AR.role(_id).get(key, []):
			AR.set_role(_id, key, parts)
			_after()
	e.text_submitted.connect(func(_t): done.call())
	e.focus_exited.connect(done)
	row.add_child(e)
	return e


# A list with how often, share and take-out columns.
func _tree(box: Control, head: String) -> Tree:
	var t := Tree.new()
	t.columns = 4
	t.hide_root = true
	t.column_titles_visible = true
	t.select_mode = Tree.SELECT_MULTI
	t.size_flags_vertical = Control.SIZE_EXPAND_FILL
	t.custom_minimum_size = Vector2(380, 150)
	for c in [[NAME, head, 0], [OFTEN, "How often", 90], [SHARE, "Share", 60], [OUT, "", 34]]:
		t.set_column_title(c[0], c[1])
		t.set_column_expand(c[0], c[0] == NAME)
		t.set_column_custom_minimum_width(c[0], c[2])
	t.set_column_clip_content(NAME, true)
	t.gui_input.connect(_on_tree_input.bind(t))
	t.button_clicked.connect(_on_out.bind(t))
	t.multi_selected.connect(func(it: TreeItem, _c, on: bool):
		var kind := str((it.get_metadata(NAME) as Dictionary).get("kind", ""))
		if on and kind != "":
			_preview(kind))
	box.add_child(t)
	return t


# ---------------- Showing ----------------

# Opens the window on a style.
func open(theme: String) -> void:
	_labels.clear()
	var all := []
	for k in Props.KINDS:
		_labels[k] = Props.label(k)
		all.append({"id": k, "name": k, "label": Props.label(k), "pack": "Built-in objects"})
	for m in Models.list():
		_labels[m["kind"]] = m["name"]
		all.append({"id": m["kind"], "name": m["name"], "label": m["name"],
				"pack": str(m["source"]) + (" (external)" if m["external"] else "")})
	_browser.set_items(all)
	if not visible:
		GameWindow.popup_kept(self, "gm.clutter", Vector2i(1140, 680))
	_show("themes", theme)


func _show(what: String, id: String) -> void:
	_finish_typing()  # (a box still being typed in is for the one shown until now)
	_fresh = _what != what or _id != id
	_what = what
	_id = id
	if what == "themes":
		_style = id
	_fill()
	_fresh = false


func _finish_typing() -> void:
	for box in _numbers.values().reduce(func(a, b): return a + b, []) + _light.values():
		if box.get_line_edit().has_focus():
			box.apply()
	gui_release_focus()


# After a change: the lists here and the Generator's.
func _after(refill := true) -> void:
	if refill:
		_fill()
	else:
		_fill_sides()
	changed.emit()
	if AR.save_failed:
		dm._status("The clutter lists could not be saved on this computer.")


func _fill_sides() -> void:
	for what in _side:
		var list: ItemList = _side[what]
		var at := list.get_v_scroll_bar().value
		list.clear()
		for id in _sorted(what):
			list.add_item(AR.label(what, id) + ("" if what == "themes" else "  (%d)" % AR.role_items(id).size()))
			list.set_item_metadata(list.item_count - 1, id)
			if what == _what and id == _id:
				list.select(list.item_count - 1)
		list.get_v_scroll_bar().set_deferred("value", at)
		var menu: PopupMenu = _back[what].get_popup()
		menu.clear()
		for id in AR.gone(what):
			menu.add_item(str(AR._shipped(what)[id].get("label", str(id).capitalize())))
			menu.set_item_metadata(menu.item_count - 1, id)
		_back[what].visible = menu.item_count > 0
	_reset.visible = _what != "glow" and AR.is_changed(_what, _id)


func _sorted(what: String) -> Array:
	var ids: Array = AR.role_names() if what == "roles" else AR.theme_names()
	ids.sort_custom(func(a, b): return AR.label(what, a).naturalnocasecmp_to(AR.label(what, b)) < 0)
	return ids


func _fill() -> void:
	_filling = true
	for c in _head.get_parent().get_children():
		c.visible = c == _head or _what != "glow"
	_glow_box.visible = _what == "glow"
	if _what == "glow":
		_id = ""
		_style_box.visible = false
		_list_box.visible = false
		_head.get_parent().visible = true
		_fill_sides()
		_head.text = "Objects that give light"
		_fill_glow()
		_filling = false
		_update_add()
		return
	if not (AR.role_names() if _what == "roles" else AR.theme_names()).has(_id):
		var all := _sorted(_what)
		_id = str(all[0]) if not all.is_empty() else ""
	_fill_sides()
	_head.text = "Clutter list" if _what == "roles" else "Clutter style"
	_name.get_parent().visible = _id != ""
	_style_box.visible = _what == "themes" and _id != ""
	_list_box.visible = _what == "roles" and _id != ""
	if _id != "" and _name.text != AR.label(_what, _id):
		_name.text = AR.label(_what, _id)
	if _id != "":
		if _what == "themes":
			_fill_style()
		else:
			_fill_list()
	_filling = false
	_update_add()


func _fill_style() -> void:
	var picked := "" if _fresh else _place()
	var at := Vector2.ZERO if _fresh else _places.get_scroll()
	_places.clear()
	var root := _places.create_item()
	var th := AR.theme(_id)
	var raw := AR.entry("themes", _id)
	for slot in AR.SLOTS:
		var g := _places.create_item(root)
		var follows: bool = AR.FOLLOWS.has(slot) and not raw.has(slot)
		g.set_text(NAME, PLACES[slot] + ("  (same as %s)" % PLACES[AR.FOLLOWS[slot]] if follows else ""))
		g.set_metadata(NAME, {"slot": slot})
		g.set_custom_color(NAME, Color(0.75, 0.85, 1.0))
		for c in [OFTEN, SHARE, OUT]:
			g.set_selectable(c, false)
		if AR.FOLLOWS.has(slot) and not follows:
			g.add_button(OUT, get_theme_icon("close", "TabBar"), 0, false, "Use the same as %s again" % PLACES[AR.FOLLOWS[slot]])
		if slot == picked:
			g.select(NAME)
		for e in th[slot]:
			var it := _row(_places, g, _entry_name(slot, str(e[0])), float(e[1]), "Take this out of this place")
			it.set_metadata(NAME, {"slot": slot, "entry": str(e[0]), "kind": str(e[0]).substr(5) if str(e[0]).begins_with("kind:") else ""})
			if AR.has_role(str(e[0])) and slot != "walls":
				it.set_tooltip_text(NAME, "Double-click opens this list.")
		if (th[slot] as Array).is_empty():
			var it := _places.create_item(g)
			it.set_text(NAME, "(nothing)")
			it.set_metadata(NAME, {"slot": slot})
			it.set_custom_color(NAME, Color(0.6, 0.6, 0.6))
			for c in 4:
				it.set_selectable(c, false)
		_shares(g)
	_keep_scroll(_places, at)
	for key in _numbers:
		var v = th["params"].get(key, AR.PARAMS[key])
		for i in _numbers[key].size():
			_numbers[key][i].set_value_no_signal(float(v[i]) if v is Array else float(v))


static func style_name(e: String) -> String:
	if not e.begins_with("kit:"):
		return SceneView.WALL_STYLES.get(e, e)
	var v := Models.kit_values(e)
	return "%s walls, %s, corners: %s" % [Models.KIT_LABELS[v["face"]], str(Models.KIT_LABELS[v["lumber"]]).to_lower(), str(Models.KIT_LABELS[v["corner"]]).to_lower()]


func _entry_name(slot: String, e: String) -> String:
	if slot == "walls":
		return style_name(e)
	if e.begins_with("kind:"):
		return _kind_name(e.substr(5)) + "  (one object)"
	if AR.has_role(e):
		return "%s  (%d)" % [AR.label("roles", e), AR.role_items(e).size()]
	return AR.label("roles", e) + "  (deleted list)" if AR.gone("roles").has(e) else _kind_name(e)


func _kind_name(kind: String) -> String:
	return str(_labels.get(kind, kind.get_file().get_basename() + "  (not on this computer)"))


func _fill_list() -> void:
	var r := AR.role(_id)
	if _grounds.mask() != r.get("on", {}):
		_grounds.use(r.get("on", {}))
	for c in _tags_row.get_children():
		_tags_row.remove_child(c)
		c.queue_free()
	_label(_tags_row, "Filled by tags:")
	for id in r.get("tags", []):
		if _browser.tags.tags.has(id):
			_button(_tags_row, str(_browser.tags.tags[id]["name"]) + "  x", func():
				AR.set_role(_id, "tags", AR.role(_id).get("tags", []).filter(func(t): return t != id))
				_after()).tooltip_text = "%s: click to stop filling the list with this tag." % _browser.tags.path(id)
	var add := MenuButton.new()
	add.text = "+ Tag"
	add.flat = false
	add.focus_mode = Control.FOCUS_NONE
	add.tooltip_text = "Everything with the tag is in the list, also what gets the tag later.\nA tag can be dragged here from the right, too."
	add.about_to_popup.connect(func():
		add.get_popup().clear()
		for id in _browser.tags.sorted_ids():
			add.get_popup().add_item(_browser.tags.path(id))
			add.get_popup().set_item_metadata(add.get_popup().item_count - 1, id))
	add.get_popup().index_pressed.connect(func(i: int): _add_tag(str(add.get_popup().get_item_metadata(i))))
	_tags_row.add_child(add)
	for e in [[_any, "any"], [_none, "none"]]:
		if not e[0].has_focus():
			e[0].text = ", ".join(PackedStringArray(r.get(e[1], [])))
	var at := Vector2.ZERO if _fresh else _items.get_scroll()
	_items.clear()
	var root := _items.create_item()
	var all := AR.role_items(_id)
	for k in _by_name(all):
		var it := _row(_items, root, _kind_name(k), float(r.get("w", {}).get(k, 1.0)), "Take this out; it stays out")
		it.set_metadata(NAME, {"kind": k})
		it.set_tooltip_text(NAME, str(k))
	_shares(root)
	var off: Array = r.get("off", [])
	if not off.is_empty():
		var g := _items.create_item(root)
		g.set_text(NAME, "Taken out by you")
		g.set_metadata(NAME, {})
		g.set_custom_color(NAME, Color(0.6, 0.6, 0.6))
		for c in 4:
			g.set_selectable(c, false)
		for k in _by_name(off):
			var it := _items.create_item(g)
			it.set_text(NAME, _kind_name(k))
			it.set_custom_color(NAME, Color(0.6, 0.6, 0.6))
			it.set_metadata(NAME, {"kind": k, "off": true})
			it.set_text(SHARE, "out")
			it.add_button(OUT, get_theme_icon("increment", "TabBar"), 1, false, "Put it back in")
			for c in [OFTEN, SHARE, OUT]:
				it.set_selectable(c, false)
	_keep_scroll(_items, at)
	var used := []
	for t in _sorted("themes"):
		var th := AR.theme(t)
		for s in AR.SLOTS:
			if s != "walls" and th[s].any(func(e): return e[0] == _id):
				used.append(AR.label("themes", t))
				break
	_count.text = "%d objects. Used by: %s" % [all.size(), ", ".join(PackedStringArray(used)) if not used.is_empty() else "no style yet (drag it onto a place of a style)"]


func _fill_glow() -> void:
	var picked := {}
	var at := Vector2.ZERO if _fresh else _glow.get_scroll()
	if not _fresh:
		for it in _picked_rows(_glow):
			picked[it.get_metadata(NAME)["kind"]] = true
	_glow.clear()
	var root := _glow.create_item()
	for k in _by_name(AR.lit_kinds()):
		var l := AR.light_of(k)
		var it := _glow.create_item(root)
		it.set_text(NAME, _kind_name(k))
		it.set_metadata(NAME, {"kind": k})
		it.set_custom_color(NAME, Color.from_string(l[2], Color.WHITE).lerp(Color.WHITE, 0.3))
		it.set_tooltip_text(NAME, str(k))
		it.set_text(OFTEN, str(snappedf(l[0], 0.01)).trim_suffix(".0"))
		it.set_text(SHARE, str(snappedf(l[1], 0.01)).trim_suffix(".0"))
		it.add_button(OUT, get_theme_icon("close", "TabBar"), 0, false, "It gives no light any more")
		for c in [OFTEN, SHARE, OUT]:
			it.set_selectable(c, false)
		if picked.has(k):
			it.select(NAME)
	_keep_scroll(_glow, at)


func _by_name(kinds: Array) -> Array:
	var out := kinds.duplicate()
	out.sort_custom(func(a, b): return _kind_name(a).naturalnocasecmp_to(_kind_name(b)) < 0)
	return out


func _row(tree: Tree, parent: TreeItem, text: String, often: float, tip: String) -> TreeItem:
	var it := tree.create_item(parent)
	it.set_text(NAME, text)
	_set_often(it, often)
	it.set_custom_bg_color(OFTEN, Color(0, 0, 0, 0.35))
	it.set_tooltip_text(OFTEN, "2 comes up twice as often as 1; 0 never. Click to change.\nWith several rows picked, all of them get it.")
	it.add_button(OUT, get_theme_icon("close", "TabBar"), 0, false, tip)
	for c in [OFTEN, SHARE, OUT]:
		it.set_selectable(c, false)
	return it


func _set_often(it: TreeItem, often: float) -> void:
	it.set_metadata(OFTEN, often)
	it.set_text(OFTEN, str(snappedf(often, 0.0001)).trim_suffix(".0"))


# The percentages of the rows in a group.
func _shares(group: TreeItem) -> void:
	var total := 0.0
	var rows := group.get_children().filter(func(it): return it.get_metadata(OFTEN) != null)
	var counts := func(it: TreeItem) -> bool:
		var m: Dictionary = it.get_metadata(NAME)
		if m.has("slot"):
			return m["slot"] == "walls" or not AR.resolve(m["entry"]).is_empty()
		return AR.is_here(m["kind"])
	for it in rows:
		if counts.call(it):
			total += it.get_metadata(OFTEN)
	for it in rows:
		var p: float = 100.0 * it.get_metadata(OFTEN) / total if total > 0.0 and counts.call(it) else 0.0
		it.set_text(SHARE, ("%.1f%%" if p > 0.0 and p < 10.0 else "%.0f%%") % p)


func _keep_scroll(tree: Tree, at: Vector2) -> void:
	await get_tree().process_frame  # (it knows its length after it is drawn)
	for c in tree.get_children(true):
		if c is VScrollBar:
			c.value = at.y


# ---------------- Changes ----------------

# The place picked in a style ("" = none).
func _place() -> String:
	var it := _places.get_next_selected(null)
	return str((it.get_metadata(NAME) as Dictionary).get("slot", "")) if it != null else ""


# The add buttons say what they do now.
func _update_add() -> void:
	var slot := _place()
	if _what == "glow":
		_add_picked.text = "Picked ones give light"
		_add_picked.disabled = false
	elif _what == "roles":
		_add_picked.text = "Add picked to \"%s\"" % AR.label("roles", _id) if _id != "" else "Add picked"
		_add_picked.disabled = _id == ""
	else:
		_add_picked.text = "Add picked to: " + PLACES[slot] if slot != "" and slot != "walls" else "Add picked (pick a place first)"
		_add_picked.disabled = slot == "" or slot == "walls"
	_add_picked.clip_text = true
	_add_list.disabled = slot == ""
	_add_list.text = "Pick a place to add a clutter list" if slot == "" else ("Add a wall style" if slot == "walls" else "Add a clutter list to: " + PLACES[slot])


func _fill_add_menu() -> void:
	var menu := _add_list.get_popup()
	menu.clear()
	if _place() == "walls":
		menu.add_item("The wall style of the Room and Walls tools")
		menu.set_item_metadata(0, dm.builder._style())
		for k in SceneView.WALL_STYLES:
			menu.add_item(SceneView.WALL_STYLES[k])
			menu.set_item_metadata(menu.item_count - 1, k)
		return
	for id in _sorted("roles"):
		menu.add_item("%s  (%d)" % [AR.label("roles", id), AR.role_items(id).size()])
		menu.set_item_metadata(menu.item_count - 1, id)


func _add_kinds(kinds: Array) -> void:
	if _what == "glow" and not kinds.is_empty():
		var lights := {}
		for k in kinds:
			lights[k] = AR.light_of(k) if not AR.light_of(k).is_empty() else _new_light(k)
		_save_lights(lights)
		_preview(kinds[-1])
		return
	if kinds.is_empty() or _id == "":
		return
	if _what == "roles":
		AR.add_items(_id, kinds)
		_after()
	else:
		_add_entries(kinds.map(func(k): return "kind:" + str(k)))


func _add_entries(entries: Array, slot := "") -> void:
	if slot == "":
		slot = _place()
	if slot == "" or _id == "":
		return
	var list: Array = AR.theme(_id)[slot]
	for e in entries:
		if not list.any(func(x): return x[0] == e):
			list.append([e, 1.0])
	AR.set_slot(_id, slot, list)
	_after()


func _add_tag(id: String) -> void:
	var tags: Array = AR.role(_id).get("tags", []).duplicate()
	if not tags.has(id):
		tags.append(id)
		AR.set_role(_id, "tags", tags)
		_after()


# The rows a click on one of them is for: all picked ones when it is picked too.
func _rows_for(tree: Tree, it: TreeItem) -> Array:
	if not it.is_selected(NAME):
		return [it]
	return _picked_rows(tree)


func _picked_rows(tree: Tree) -> Array:
	var out := []
	var at := tree.get_next_selected(null)
	while at != null:
		out.append(at)
		at = tree.get_next_selected(at)
	return out


# A click on a "how often" cell: a box to type in, right there. (The Tree's own
# number cells can only be typed in when their column takes part in picking rows.)
func _on_tree_input(e: InputEvent, tree: Tree) -> void:
	if not e is InputEventMouseButton or not e.pressed or e.button_index != MOUSE_BUTTON_LEFT:
		return
	var it := tree.get_item_at_position(e.position)
	if it == null or it.get_metadata(OFTEN) == null or tree.get_column_at_position(e.position) != OFTEN:
		return
	tree.accept_event()
	var cell := tree.get_item_area_rect(it, OFTEN)
	cell.position.y = e.position.y - cell.size.y / 2.0
	var box := LineEdit.new()
	box.text = it.get_text(OFTEN)
	box.position = cell.position
	box.size = cell.size
	tree.add_child(box)
	box.grab_focus()
	box.select_all()
	var done := func(keep: bool):
		if box.is_queued_for_deletion():
			return
		box.queue_free()
		var t := box.text.strip_edges().replace(",", ".")
		if keep and t.is_valid_float() and is_instance_valid(it) and float(t) != it.get_metadata(OFTEN):
			_on_often(tree, it, maxf(float(t), 0.0))
	box.text_submitted.connect(func(_t): done.call(true))
	box.focus_exited.connect(func(): done.call(true))
	box.gui_input.connect(func(k: InputEvent):
		if k.is_action_pressed("ui_cancel"):
			box.accept_event()
			done.call(false))


func _on_often(tree: Tree, it: TreeItem, w: float) -> void:
	var rows := _rows_for(tree, it).filter(func(x): return x.get_metadata(OFTEN) != null)
	for x in rows:
		_set_often(x, w)
	if tree == _items:
		AR.set_often(_id, rows.map(func(x): return x.get_metadata(NAME)["kind"]), w)
		_shares(tree.get_root())
	else:
		var th := AR.theme(_id)
		var slots := {}
		for x in rows:
			var m: Dictionary = x.get_metadata(NAME)
			slots[m["slot"]] = x.get_parent()
			for e in th[m["slot"]]:
				if e[0] == m["entry"]:
					e[1] = w
		var own_now := false
		for s in slots:
			own_now = own_now or not AR.entry("themes", _id).has(s)
			AR.set_slot(_id, s, th[s])
			_shares(slots[s])
		if own_now:
			_fill.call_deferred()  # ("same as Dungeon rooms" is over)
	_after(false)


func _on_out(it: TreeItem, _col: int, button: int, _mouse: int, tree: Tree) -> void:
	var m: Dictionary = it.get_metadata(NAME)
	if tree == _glow:
		var lights := {}
		for x in _rows_for(tree, it):
			lights[x.get_metadata(NAME)["kind"]] = []
		_save_lights.call_deferred(lights)
		return
	if tree == _items:
		var kinds := _rows_for(tree, it).filter(func(x): return x.get_metadata(NAME).has("off") == m.has("off")).map(func(x): return x.get_metadata(NAME)["kind"])
		if button == 1:
			AR.add_items(_id, kinds)
		else:
			AR.remove_items(_id, kinds)
	elif not m.has("entry"):
		AR.set_slot(_id, m["slot"], null)
	else:
		var th := AR.theme(_id)
		var slots := {}
		for x in _rows_for(tree, it):
			var n: Dictionary = x.get_metadata(NAME)
			if n.has("entry"):
				th[n["slot"]] = th[n["slot"]].filter(func(e): return e[0] != n["entry"])
				slots[n["slot"]] = true
		for s in slots:
			AR.set_slot(_id, s, th[s])
	_after.call_deferred()  # (not while the tree is still handling the click)


func _number_changed(key: String) -> void:
	if _filling:
		return
	var v: Array = _numbers[key].map(func(s): return s.value)
	AR.set_param(_id, key, v if v.size() == 2 else v[0])
	_after(false)


func _can_drop_place(at: Vector2, data: Variant) -> bool:
	_places.drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	var it := _places.get_item_at_position(at)
	return it != null and data is Dictionary and (data.has("clutter_list") or data.has("tag_items")) \
			and it.get_metadata(NAME)["slot"] != "walls"


func _drop_place(at: Vector2, data: Variant) -> void:
	var slot: String = _places.get_item_at_position(at).get_metadata(NAME)["slot"]
	if data.has("clutter_list"):
		_add_entries([data["clutter_list"]], slot)
	else:
		_add_entries(data["tag_items"].map(func(k): return "kind:" + str(k).substr(2)), slot)


func _ask_delete() -> void:
	var what := _what
	var id := _id
	var note := "You can bring it back with Restore deleted, without your changes to it." if AR.is_shipped(what, id) else "This can't be undone."
	_confirm("Delete", "Delete \"%s\"?\n%s%s" % [AR.label(what, id), "Styles that use it stop placing it. " if what == "roles" else "", note],
			func(): AR.delete(what, id))


func _ask_reset() -> void:
	var what := _what
	var id := _id
	_confirm("Reset", "Put \"%s\" back to how it came with the game?\nYour changes to it are lost." % AR.label(what, id), func(): AR.restore(what, id))


func _confirm(verb: String, text: String, cb: Callable) -> void:
	for c in _ask.confirmed.get_connections():
		_ask.confirmed.disconnect(c["callable"])
	_ask.title = verb
	_ask.ok_button_text = verb
	_ask.dialog_text = text
	_ask.confirmed.connect(func():
		cb.call()
		_after())
	_ask.popup_centered()


# ---------------- Lights ----------------

# A light for an object that had none: like a standing torch, at its top.
func _new_light(kind: String) -> Array:
	var l := AR.shipped_light(kind)
	if not l.is_empty():
		return l
	var h := Models.height(kind) if Models.is_kind(kind) else 1.0
	return [2.0, 4.0, "ffc070", snappedf(h, 0.01), 100.0]


# i: the place in a light (asset_roles.gd).
func _set_light(i: int, v) -> void:
	_change_light(func(_k, l: Array):
		if l.is_empty() or l[i] == v:
			return l
		l = l.duplicate()
		l[i] = v
		if i == 0:
			l[1] = maxf(l[1], v)
		elif i == 1:
			l[0] = minf(l[0], v)
		return l)


# to: (kind, light now) -> its new light. For the object in the picture, or for
# all picked rows when it is one of them.
func _change_light(to: Callable) -> void:
	if _filling or _kind == "":
		return
	var kinds := _picked_rows(_glow).map(func(it): return it.get_metadata(NAME)["kind"]) if _what == "glow" else []
	if not kinds.has(_kind):
		kinds = [_kind]
	var lights := {}
	for k in kinds:
		var l: Array = to.call(k, AR.light_of(k))
		if l != AR.light_of(k):
			lights[k] = l
	if not lights.is_empty():
		_save_lights(lights)


func _save_lights(lights: Dictionary) -> void:
	keep_lights(dm, lights)
	if _what == "glow":
		_fill()
	_show_light()


# lights: object kind -> its light (asset_roles.gd), from now on in every scene. Selection uses it too.
static func keep_lights(dm, lights: Dictionary) -> void:
	AR.set_lights(lights)
	if dm.view.fx != null:
		dm.view.fx.dirty = true  # the scene being edited shows it at once
	if dm.get("undo_last") is Dictionary and dm.undo_last.has("scene"):
		# Not a step to undo: like the lists, it is not the scene's own.
		var was: Dictionary = dm.undo_last.duplicate()
		was["scene"] = was["scene"].duplicate()
		var now: Dictionary = dm.view.to_data()
		if now.has("propLights"):
			was["scene"]["propLights"] = now["propLights"]
		else:
			was["scene"].erase("propLights")
		dm.undo_last = was
	if AR.save_failed:
		dm._status("The lights could not be saved on this computer.")


# The boxes under the picture.
func _show_light() -> void:
	var l := AR.light_of(_kind) if _kind != "" else []
	var was := _filling
	_filling = true
	_gives.disabled = _kind == ""
	_gives.set_pressed_no_signal(not l.is_empty())
	for c in _light_rows:
		c.modulate.a = 0.0 if l.is_empty() else 1.0  # (kept in place, so nothing jumps)
	_color.disabled = l.is_empty()
	for i in _light:
		_light[i].editable = not l.is_empty()
		if not l.is_empty():
			_light[i].set_value_no_signal(l[i])
	if not l.is_empty():
		_color.color = Color.from_string(l[2], Color.WHITE)
	_filling = was


# ---------------- The picture ----------------

func _preview(kind: String) -> void:
	if kind != _kind:
		_finish_typing()  # (a number still being typed is for the one shown until now)
	_kind = kind
	_show_light()
	for c in _stage.get_children():
		c.queue_free()
	_shown_name.text = _kind_name(kind)
	var n: Node3D = Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, dm.view.material_for, 0)
	_stage.add_child(n)
	var box := AABB()
	var first := true
	for m in n.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = _stage.global_transform.affine_inverse() * (m as MeshInstance3D).global_transform * (m as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	n.position -= box.get_center()
	var r := maxf(box.size.length() / 2.0, 0.05)
	_camera.near = r * 0.05
	_camera.far = r * 20.0
	_camera.position = Vector3(0, 0.45, 1.0).normalized() * r / sin(deg_to_rad(_camera.fov / 2.0))
	_camera.look_at_from_position(_camera.position, Vector3.ZERO)


func _process(delta: float) -> void:
	if visible:
		_stage.rotate_y(delta * 0.6)


# ---------------- Helpers ----------------

func _label(parent: Control, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
