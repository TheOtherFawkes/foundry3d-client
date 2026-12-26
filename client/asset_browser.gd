extends VBoxContainer
# The list of textures, of objects, or of both (the Library): search, group by
# tag or by pack, tick tags to combine them, and tag what is picked right under
# the list. Items show under every tag they have (asset_tags.gd); a tag also
# counts and shows the items of the tags inside it.
#
# Click = pick (the panel uses it), Ctrl / Shift+click = pick more, drag items
# onto a tag = give them that tag, drag a tag onto a tag = put it inside.
#
# "Browse..." opens the same list with large pictures (asset_viewer.gd). There this
# list stands at the side with only its groups (`groups_only`): click one to see it.

const AssetTags := preload("res://asset_tags.gd")
const TagEditor := preload("res://tag_editor.gd")
const UNTAGGED := "?"          # the group of items without a tag
const NAME := 0
const TICK := 1

signal picked(id: String)
signal none_picked             # in the viewer: nothing of all this (`none`)
signal filtered                # the search, the ticks or the tags changed: shows() may differ

var type := "object"           # "object", "texture" or "all": both, with buttons to show one kind (set in setup)
var picked_type := "object"    # what `picked` just told of: "object" or "texture"
var only := ""                 # type "all": show only this kind ("" = both)
var icon_of: Callable          # (id) -> Texture2D or null; unset = a list without pictures
var tags                       # the shared asset_tags.gd

var _items := {}               # item key -> {"id", "name", "pack"}
var _order: Array = []         # item keys, by name
var _search: LineEdit
var _group: OptionButton
var _tree: Tree
var _filter_row: HBoxContainer
var _filter_label: Label
var _chips: HFlowContainer
var _open := {}                # group id -> true: opened by the GM
var _ticks := {}               # tag id -> true: only items with every ticked tag show
var _picked: Array = []        # item keys picked in the list
var _current := ""             # key of the item the panel works with (picked last)
var _filling := false
var _reading := false          # a selection change waits to be read
var _pick_now := false         # ... and something was picked, not only let go
var _shown := {}               # item key -> true: passes the search and the ticks
var _menu: PopupMenu
var _menu_tag := ""
var _icons_left: Array = []    # item keys whose picture still has to be made
var _icons := {}               # id -> Texture2D
var _swatches := {}            # colour -> small square of it
var _editor                    # tag_editor.gd window
var groups_only := false       # at the side of the viewer: tags and packs, not the items (set before setup)
var _group_now := ""           # ... and the group picked there, "" = everything
const RECENT := "recent:"      # the group of what was used last
const RECENT_FILE := "user://recent_assets.json"
const RECENT_MOST := 30
static var _recent = null      # item keys, the last used first; the same for every list
var _recent_shown: Array = []  # ... as this list shows them
var asked := ""                # the viewer was opened to choose for this (dm_mode.gd browse); "" = to look around
var none := ""                 # ... and what choosing nothing is called there ("" = something has to be chosen)
var several := true            # ... and whether more than one can be used
var _kinds := {}               # "" / "texture" / "object" -> its button (type "all")
var _viewer                    # asset_viewer.gd, once it was opened
var _adder: PopupPanel         # "+ Tag": type or pick a tag for what is picked
var _adder_box: LineEdit
var _adder_list: ItemList


func setup(item_type: String, search_hint: String, height := 260.0) -> void:
	type = item_type
	tags = AssetTags.shared()
	tags.changed.connect(_on_tags_changed)
	add_theme_constant_override("separation", 4)
	if type == "all":
		var kinds := HFlowContainer.new()
		add_child(kinds)
		var group := ButtonGroup.new()
		for k in [["All", "", "Textures and objects together."], ["Textures", "texture", "Only textures and stickers' pictures."], ["Objects", "object", "Only objects."]]:
			var b := _button(kinds, k[0], func():
				only = k[1]
				_refilter())
			b.toggle_mode = true
			b.button_group = group
			b.button_pressed = k[1] == ""
			b.tooltip_text = k[2]
			_kinds[k[1]] = b
		if not groups_only:
			_browse_button(kinds)
	var row := HBoxContainer.new()
	add_child(row)
	_search = LineEdit.new()
	_search.tooltip_text = "Looks in names, packs and tags."
	_search.placeholder_text = search_hint
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t): _refilter())
	row.add_child(_search)
	_group = OptionButton.new()
	_group.focus_mode = Control.FOCUS_NONE
	_group.add_item("By tag")
	_group.add_item("By pack")
	_group.tooltip_text = "How the list is grouped: by your tags, or by the pack the files came in."
	_group.item_selected.connect(func(_i):
		_group_now = ""
		_refilter())
	row.add_child(_group)
	if type != "all" and not groups_only:
		_browse_button(row)
	_filter_row = HBoxContainer.new()
	add_child(_filter_row)
	_filter_label = Label.new()
	_filter_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_row.add_child(_filter_label)
	_button(_filter_row, "Clear", func():
		_ticks.clear()
		_refilter())
	_tree = Tree.new()
	_tree.columns = 2
	_tree.hide_root = true
	_tree.focus_mode = Control.FOCUS_NONE
	_tree.select_mode = Tree.SELECT_MULTI
	_tree.allow_rmb_select = false
	_tree.tooltip_text = "Click a tag or pack to see what is in it." if groups_only else "Click one to use it."
	_tree.custom_minimum_size = Vector2(200, height)
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.set_column_expand(NAME, true)
	_tree.set_column_clip_content(NAME, true)
	_tree.set_column_expand(TICK, false)
	_tree.set_column_custom_minimum_width(TICK, 28)
	_tree.add_theme_icon_override("unchecked", _empty_box())
	_tree.multi_selected.connect(_on_multi_selected)
	_tree.item_edited.connect(_on_ticked)
	_tree.item_collapsed.connect(_on_collapsed)
	_tree.gui_input.connect(_on_tree_input)
	_tree.mouse_exited.connect(_show_recent)
	visibility_changed.connect(_show_recent)
	_tree.set_drag_forwarding(_drag, _can_drop, _drop)
	_tree.add_theme_constant_override("scroll_border", 0)  # (TagEditor.drag_scroll does it)
	add_child(_tree)
	_chips = HFlowContainer.new()
	add_child(_chips)
	_menu = PopupMenu.new()
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	_editor = TagEditor.new()
	_editor.setup(tags)
	add_child(_editor)
	_build_adder()
	_refilter()


func _key(id: String, of := "") -> String:
	return ("o:" if (of if of != "" else type) == "object" else "t:") + id


# list: [{"id", "name", "label", "pack"}]. label: what the list shows.
# of: "object" or "texture", for a list of both.
# known: the tags have them from another list already.
func set_items(list: Array, of := "", known := false) -> void:
	var reg := []
	var pre := _key("", of)
	for key in _items.keys():
		if str(key).begins_with(pre):
			_items.erase(key)
	_order = _order.filter(func(key): return _items.has(key))
	for it in list:
		var key: String = pre + it["id"]
		_items[key] = {"id": it["id"], "name": it["label"], "pack": it["pack"]}
		_order.append(key)
		reg.append({"key": key, "name": it["name"], "label": it["label"], "pack": it["pack"]})
	_order.sort_custom(func(a, b): return str(_items[a]["name"]).naturalnocasecmp_to(str(_items[b]["name"])) < 0)
	_picked = _picked.filter(func(k): return _items.has(k))
	if not known:
		tags.register(of if of != "" else type, reg)
	_refilter()
	if _viewer != null and _viewer.visible:
		_viewer.renew()


# Marks the item the panel works with (picked somewhere else, or at the start).
func set_current(id: String, of := "") -> void:
	var key := _key(id, of)
	if key == _current:
		return
	_current = key
	_picked = [key] if _items.has(key) else []
	_fill()


# The ids of everything picked in the list.
func picked_ids() -> Array:
	return _picked.map(func(k): return _items[k]["id"])


# True when an item passes the search and the ticked tags.
func shows(id: String, of := "") -> bool:
	return _shown.has(_key(id, of))


# ---------------- Large pictures (asset_viewer.gd) ----------------

func _browse_button(parent: Control) -> void:
	_button(parent, "Browse...", browse).tooltip_text = "Large pictures of everything in this list, to look through.\nNothing in the scene changes."


func browse() -> void:
	if _viewer == null:
		_viewer = load("res://asset_viewer.gd").new()  # (it needs this script: a preload would be a loop)
		add_child(_viewer)
	_viewer.open(self)


# The viewer's list starts as the small one stands: its items, search and ticks.
func take(from) -> void:
	_items = from._items
	_order = from._order
	_search.text = from._search.text
	_group.select(from._group.selected)
	_ticks = from._ticks.duplicate()
	only = from.only
	for k in _kinds:
		_kinds[k].set_pressed_no_signal(k == only)
	_group_now = ""
	_refilter()


# What the viewer shows: the picked group with the groups inside it, by name.
func keys_here() -> Array:
	return _order.filter(func(key): return _shown.has(key) and _in_group(key, _group_now))


func _in_group(key: String, gid: String) -> bool:
	if gid == "":
		return true
	if gid == RECENT:
		return _recents().has(key)
	if gid.begins_with("pack:"):
		return "pack:" + str(_items[key]["pack"]) == gid
	if gid == UNTAGGED:
		return tags.tags.keys().all(func(id): return not tags.direct(id).has(key))
	return tags.members(gid).has(key)


# Changes when somebody searched, ticked or picked a group, not when a tag was edited.
func looked_for() -> Array:
	return [_search.text, _ticks.keys(), only, _group.selected, _group_now]


# These are picked now (the tags under the list are theirs); nobody is told.
func mark(keys: Array, current: String) -> void:
	_picked = keys.duplicate()
	_current = current
	_fill_chips()


# As if they had been clicked in the list.
func use(keys: Array, current: String) -> void:
	mark(keys.filter(func(k): return _items.has(k)), current)
	_fill()
	picked_type = "object" if current.begins_with("o:") else "texture"
	picked.emit(str(_items[current]["id"]))
	_used(current)
	_show_recent()


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------- Recently used ----------------

static func _recents() -> Array:
	if _recent == null:
		var got = JSON.parse_string(FileAccess.get_file_as_string(RECENT_FILE)) if FileAccess.file_exists(RECENT_FILE) else null
		_recent = got if got is Array else []
	return _recent


static func _used(key: String) -> void:
	var list := _recents()
	if not list.is_empty() and list[0] == key:
		return
	list.erase(key)
	list.push_front(key)
	if list.size() > RECENT_MOST:
		list.resize(RECENT_MOST)
	var f := FileAccess.open(RECENT_FILE, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(list))


# Once the mouse has left the list, so that no row moves away under it.
func _show_recent() -> void:
	if is_visible_in_tree() and _recent_shown != _keys_in(RECENT):
		_fill()


# ---------------- The list ----------------

func _on_tags_changed() -> void:
	for id in _ticks.keys():
		if not tags.tags.has(id):
			_ticks.erase(id)
	_refilter()


# Works out which items show: the search looks in names, packs and tag names.
func _refilter() -> void:
	var q := _search.text.strip_edges().to_lower()
	var by_tag := {}
	if q != "":
		for id in tags.tags:
			if str(tags.tags[id]["name"]).to_lower().contains(q):
				by_tag.merge(tags.members(id))
	_shown.clear()
	for key in _order:
		if only != "" and str(key).begins_with("o:") != (only == "object"):
			continue
		if q != "" and not by_tag.has(key) and not str(_items[key]["name"]).to_lower().contains(q) \
				and not str(_items[key]["id"]).to_lower().contains(q) and not str(_items[key]["pack"]).to_lower().contains(q):
			continue
		var ok := true
		for id in _ticks:
			if not tags.members(id).has(key):
				ok = false
				break
		if ok:
			_shown[key] = true
	if _group_now != "" and keys_here().is_empty():
		_group_now = ""
	_filter_row.visible = not _ticks.is_empty()
	_filter_label.text = "%d with %s" % [_shown.size(), " + ".join(PackedStringArray(_ticks.keys().map(func(id): return str(tags.tags[id]["name"]))))]
	_fill()
	filtered.emit()


func _fill() -> void:
	_filling = true
	var bar := _scrollbar()
	var at := bar.value if bar != null else 0.0
	_tree.clear()
	_icons_left.clear()
	var root := _tree.create_item()
	if groups_only:
		_group_row(root, "", "Everything", _shown.size(), null)
	_recent_shown = _keys_in(RECENT)
	if not _recent_shown.is_empty() and _search.text.strip_edges() == "":
		_fill_row(_group_row(root, RECENT, "Recently used", _recent_shown.size(), null))
	if _group.selected == 1:
		var packs := {}
		for key in _order:
			if _shown.has(key):
				var p: String = _items[key]["pack"]
				if not packs.has(p):
					packs[p] = []
				packs[p].append(key)
		var names := packs.keys()
		names.sort_custom(func(a, b): return str(a).naturalnocasecmp_to(str(b)) < 0)
		for p in names:
			_fill_row(_group_row(root, "pack:" + p, p, packs[p].size(), null))
	else:
		for id in tags.children(""):
			_tag_row(root, id)
		var loose := _keys_in(UNTAGGED)
		if not loose.is_empty():
			_fill_row(_group_row(root, UNTAGGED, "Untagged", loose.size(), null))
	_filling = false
	_fill_chips()
	if bar != null:
		_restore_scroll.call_deferred(at)


func _restore_scroll(at: float) -> void:
	await get_tree().process_frame  # the tree knows its new length after it is drawn
	var bar := _scrollbar()
	if bar != null:
		bar.value = at


func _scrollbar() -> VScrollBar:
	for c in _tree.get_children(true):
		if c is VScrollBar:
			return c
	return null


func _is_open(gid: String) -> bool:
	return _open.has(gid) or _search.text.strip_edges() != ""


# A tag with what is in it. Left out when nothing in it shows here, unless it is
# a tag without any item at all (a new one, to drag things onto).
func _tag_row(parent: TreeItem, id: String) -> void:
	var all: Dictionary = tags.members(id)
	var n := 0
	for key in all:
		if _shown.has(key):
			n += 1
	var filtering: bool = _search.text.strip_edges() != "" or not _ticks.is_empty() or only != ""
	if n == 0 and not _ticks.has(id) and (filtering or not all.is_empty()):
		return
	var row := _group_row(parent, id, str(tags.tags[id]["name"]), n, tags.color(id))
	row.set_cell_mode(TICK, TreeItem.CELL_MODE_CHECK)
	row.set_editable(TICK, true)
	row.set_checked(TICK, _ticks.has(id))
	row.set_tooltip_text(TICK, "Tick tags to see only the items that have all of them.")
	row.set_tooltip_text(NAME, "%s\nDrag items here to give them this tag; drag the tag onto another one to put it inside.\nRight click: edit, new tag inside, delete." % tags.path(id))
	_fill_row(row)


# A group's row. Closed groups get one empty row (so the arrow shows) and are
# filled when opened.
func _group_row(parent: TreeItem, gid: String, name: String, n: int, col) -> TreeItem:
	var row := _tree.create_item(parent)
	row.set_text(NAME, "%s  (%d)" % [name, n])
	row.set_metadata(NAME, {"group": gid})
	row.set_selectable(NAME, false)
	row.set_selectable(TICK, false)
	if col != null:
		row.set_icon(NAME, _swatch(col))
	row.collapsed = not _is_open(gid)
	if groups_only and gid == _group_now:
		row.set_custom_bg_color(NAME, Color(0.2, 0.38, 0.6))
	if n > 0 and (not groups_only or not tags.children(gid if tags.tags.has(gid) else "?").is_empty()):
		_tree.create_item(row).set_metadata(NAME, {"filler": true})
	return row


# The items straight in a group (not those of the tags inside it).
func _keys_in(gid: String) -> Array:
	if gid == RECENT:
		return _recents().filter(func(key): return _shown.has(key))
	if gid.begins_with("pack:"):
		return _order.filter(func(key): return _shown.has(key) and "pack:" + str(_items[key]["pack"]) == gid)
	if gid == UNTAGGED:
		var tagged := {}
		for id in tags.tags:
			tagged.merge(tags.direct(id))
		return _order.filter(func(key): return _shown.has(key) and not tagged.has(key))
	var own: Dictionary = tags.direct(gid)
	return _order.filter(func(key): return own.has(key) and _shown.has(key))


# Puts the rows into an open group.
func _fill_row(row: TreeItem) -> void:
	if row.collapsed:
		return
	for c in row.get_children():
		c.free()  # the empty row
	var gid: String = row.get_metadata(NAME)["group"]
	if tags.tags.has(gid):
		for c in tags.children(gid):
			_tag_row(row, c)
	for key in [] if groups_only else _keys_in(gid):
		var it := _tree.create_item(row)
		it.set_text(NAME, str(_items[key]["name"]))
		it.set_metadata(NAME, {"key": key})
		it.set_selectable(TICK, false)
		it.set_tooltip_text(NAME, "%s\nPack: %s\nTags: %s" % [_items[key]["name"], _items[key]["pack"], _tag_text(key)])
		if icon_of.is_valid() and (type != "all" or str(key).begins_with("t:")):
			if _icons.has(_items[key]["id"]):
				it.set_icon(NAME, _icons[_items[key]["id"]])
			elif not _icons_left.has(key):
				_icons_left.append(key)
		if _picked.has(key):
			it.select(NAME)


func _tag_text(key: String) -> String:
	var names := PackedStringArray()
	for id in tags.tags:
		if tags.direct(id).has(key):
			names.append(tags.path(id))
	return "none" if names.is_empty() else ", ".join(names)


# A small square in the tag's colour.
func _swatch(col: Color) -> Texture2D:
	if not _swatches.has(col):
		var img := Image.create_empty(12, 12, false, Image.FORMAT_RGBA8)
		img.fill(col)
		_swatches[col] = ImageTexture.create_from_image(img)
	return _swatches[col]


# The empty tick box: the theme's own one can't be seen on the dark list.
func _empty_box() -> Texture2D:
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	img.fill_rect(Rect2i(1, 1, 14, 14), Color(0.55, 0.55, 0.55))
	img.fill_rect(Rect2i(2, 2, 12, 12), Color(0.55, 0.55, 0.55, 0.0))
	return ImageTexture.create_from_image(img)


# Pictures come one per frame, so opening a long group doesn't stall.
func _process(delta: float) -> void:
	TagEditor.drag_scroll(_tree, delta)
	if _icons_left.is_empty() or not is_visible_in_tree():
		return
	var key: String = _icons_left.pop_front()
	if _items.has(key):
		var t: Texture2D = icon_of.call(_items[key]["id"])
		if t != null:
			_icons[_items[key]["id"]] = t
			_set_icon(_tree.get_root(), key, t)


# A picture that arrived later (a file from Foundry).
func icon_ready(id: String) -> void:
	var key := _key(id, "texture" if type == "all" else "")
	if _items.has(key) and not _icons.has(id) and not _icons_left.has(key):
		_icons_left.append(key)


func _set_icon(from: TreeItem, key: String, t: Texture2D) -> void:
	if from == null:
		return
	for c in from.get_children():
		var m = c.get_metadata(NAME)
		if m is Dictionary and m.get("key", "") == key:
			c.set_icon(NAME, t)
		_set_icon(c, key, t)


# ---------------- Mouse ----------------

func _on_multi_selected(item: TreeItem, column: int, on: bool) -> void:
	if _filling or column != NAME:
		return
	var m = item.get_metadata(NAME)
	if not m is Dictionary or not m.has("key"):
		return
	if on:
		_current = str(m["key"])
		_pick_now = true
	if not _reading:  # (Shift+click changes many rows at once: read them together)
		_reading = true
		_read_selection.call_deferred()


func _read_selection() -> void:
	_reading = false
	var pick := _pick_now
	_pick_now = false
	_picked = []
	var it := _tree.get_next_selected(null)
	while it != null:
		var m = it.get_metadata(NAME)
		if m is Dictionary and m.has("key") and not _picked.has(m["key"]):
			_picked.append(m["key"])
		it = _tree.get_next_selected(it)
	_fill_chips()
	if pick and not _picked.is_empty():
		picked_type = "object" if _current.begins_with("o:") else "texture"
		picked.emit(str(_items[_current]["id"]))
		_used(_current)


func _on_ticked() -> void:
	var it := _tree.get_edited()
	var m = it.get_metadata(NAME) if it != null else null
	if not m is Dictionary or not tags.tags.has(m.get("group", "")):
		return
	if it.is_checked(TICK):
		_ticks[m["group"]] = true
	else:
		_ticks.erase(m["group"])
	_refilter.call_deferred()  # (not while the tree is still handling the click)


func _on_collapsed(item: TreeItem) -> void:
	if _filling:
		return
	var m = item.get_metadata(NAME)
	if not m is Dictionary or not m.has("group"):
		return
	if item.collapsed:
		_open.erase(m["group"])
	else:
		_open[m["group"]] = true
		# Only this group, so the list stays put while something is dragged over it.
		_fill_opened.call_deferred(str(m["group"]), item.get_instance_id())


func _fill_opened(gid: String, row_id: int) -> void:
	var row = instance_from_id(row_id)
	if row == null or not _open.has(gid):  # (the list was filled again meanwhile)
		return
	_filling = true
	_fill_row(row)
	_filling = false


func _row_at(pos: Vector2) -> Dictionary:
	var it := _tree.get_item_at_position(pos)
	var m = it.get_metadata(NAME) if it != null else null
	return m if m is Dictionary else {}


func _on_tree_input(e: InputEvent) -> void:
	if not e is InputEventMouseButton or not e.pressed:
		return
	if not groups_only and _search.has_focus():
		_search.release_focus()  # done searching: Esc and the other keys are the map's again
	var m := _row_at(e.position)
	if groups_only and e.button_index == MOUSE_BUTTON_LEFT and m.has("group") and not e.double_click \
			and _tree.get_column_at_position(e.position) == NAME:
		if _group_now != m["group"]:
			_group_now = m["group"]
			_refilter.call_deferred()  # (not while the tree is still handling the click)
	elif e.button_index == MOUSE_BUTTON_LEFT and m.has("group") and e.double_click \
			and _tree.get_column_at_position(e.position) == NAME:
		var it := _tree.get_item_at_position(e.position)
		it.collapsed = not it.collapsed
	elif e.button_index == MOUSE_BUTTON_RIGHT:
		if m.has("key") and not _picked.has(m["key"]):
			_picked = [m["key"]]
			_fill()
		_open_menu(str(m.get("group", "")), m.has("key"))
		_tree.accept_event()


func _open_menu(gid: String, on_item: bool) -> void:
	_menu.clear()
	_menu_tag = gid if tags.tags.has(gid) else ""
	if on_item:
		_menu.add_item("Add a tag...", 4)
	if _menu_tag != "":
		_menu.add_item("Edit \"%s\"..." % tags.tags[gid]["name"], 0)
		_menu.add_item("New tag inside it...", 1)
		_menu.add_item("Delete it...", 2)
		_menu.add_separator()
	_menu.add_item("New tag...", 3)
	_menu.position = Vector2i(get_screen_transform() * get_local_mouse_position())
	_menu.reset_size()
	_menu.popup()


func _on_menu(id: int) -> void:
	match id:
		0: _editor.open(_menu_tag)
		1:
			_open[_menu_tag] = true
			_editor.open(tags.new_tag("New tag", _menu_tag))
		2: _editor.ask_delete(_menu_tag)
		3: _editor.open(tags.new_tag("New tag"))
		4: _open_adder()


func _drag(at: Vector2) -> Variant:
	var m := _row_at(at)
	var what := {}
	var text := ""
	if m.has("key"):
		var keys: Array = _picked.duplicate() if _picked.has(m["key"]) else [m["key"]]
		what = {"tag_items": keys}
		text = str(_items[m["key"]]["name"]) if keys.size() == 1 else "%d items" % keys.size()
	elif tags.tags.has(m.get("group", "")):
		what = {"tag": m["group"]}
		text = str(tags.tags[m["group"]]["name"])
	else:
		return null
	var l := Label.new()
	l.text = text
	set_drag_preview(l)
	_tree.drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	return what


func _can_drop(at: Vector2, data: Variant) -> bool:
	# Closed groups open under a waiting drag, but not while it scrolls the list.
	_tree.enable_drag_unfolding = at.y > TagEditor.EDGE and at.y < _tree.size.y - TagEditor.EDGE
	if not data is Dictionary:
		return false
	var gid := str(_row_at(at).get("group", ""))
	if data.has("tag"):
		return gid == "" or (tags.tags.has(gid) and not tags.is_inside(gid, data["tag"]))
	return data.has("tag_items") and tags.tags.has(gid)


func _drop(at: Vector2, data: Variant) -> void:
	var gid := str(_row_at(at).get("group", ""))
	if data.has("tag"):
		if gid != "":
			_open[gid] = true
		tags.set_parent(data["tag"], gid)
	else:
		tags.give(data["tag_items"], gid, true)


# ---------------- Tags of what is picked ----------------

func _fill_chips() -> void:
	for c in _chips.get_children():
		_chips.remove_child(c)
		c.queue_free()
	var l := Label.new()
	l.text = "Pick items to tag them" if _picked.is_empty() else ("%s:" % _items[_picked[0]]["name"] if _picked.size() == 1 else "%d picked:" % _picked.size())
	_chips.add_child(l)
	if not _picked.is_empty():
		for id in tags.sorted_ids():
			var have := 0
			var off := 0
			var by_word := false
			for key in _picked:
				if tags.direct(id).has(key):
					have += 1
					by_word = by_word or not id in tags.by_hand(key).get("add", [])
				elif id in tags.by_hand(key).get("off", []):
					off += 1
			if have > 0:
				var some := "" if have == _picked.size() else "  (%d of %d)" % [have, _picked.size()]
				var b := _chip(str(tags.tags[id]["name"]) + some + "  ×", tags.color(id), func(): tags.give(_picked, id, false))
				b.tooltip_text = "%s\n%s\nClick to take it off%s" % [tags.path(id), "From its keywords." if by_word else "Given by hand.",
						"; it stays off, whatever the keywords say." if by_word else "."]
			elif off > 0:
				var b := _chip("+ " + str(tags.tags[id]["name"]), Color(0.3, 0.3, 0.3), func(): tags.give(_picked, id, true))
				b.tooltip_text = "%s\nTaken off by hand. Click to give it back." % tags.path(id)
		_button(_chips, "+ Tag", _open_adder).tooltip_text = "Give what is picked a tag. Ctrl or Shift+click in the list picks several."
	_button(_chips, "Edit tags...", func(): _editor.open("")).tooltip_text = "Names, colours, keywords and the tag tree."


func _chip(text: String, col: Color, cb: Callable) -> Button:
	var b := _button(_chips, text, cb)
	for state in ["normal", "hover", "pressed"]:
		var s := StyleBoxFlat.new()
		s.bg_color = col.lightened(0.15) if state == "hover" else col
		s.set_corner_radius_all(8)
		s.content_margin_left = 7
		s.content_margin_right = 7
		s.content_margin_top = 1
		s.content_margin_bottom = 1
		b.add_theme_stylebox_override(state, s)
	var ink := Color.BLACK if col.get_luminance() > 0.45 else Color.WHITE
	for c in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(c, ink)
	return b


func _build_adder() -> void:
	_adder = PopupPanel.new()
	var back := StyleBoxFlat.new()  # (the theme's own popup background is see-through)
	back.bg_color = Color(0.13, 0.13, 0.15)
	back.border_color = Color(0.4, 0.4, 0.45)
	back.set_border_width_all(1)
	back.set_content_margin_all(8)
	_adder.add_theme_stylebox_override("panel", back)
	add_child(_adder)
	var box := VBoxContainer.new()
	_adder.add_child(box)
	_adder_box = LineEdit.new()
	_adder_box.placeholder_text = "Tag name, Enter adds it"
	_adder_box.custom_minimum_size = Vector2(280, 0)
	_adder_box.text_changed.connect(func(_t): _fill_adder())
	_adder_box.text_submitted.connect(func(_t): _add_from(0))
	box.add_child(_adder_box)
	_adder_list = ItemList.new()
	_adder_list.focus_mode = Control.FOCUS_NONE
	_adder_list.custom_minimum_size = Vector2(280, 260)
	_adder_list.item_clicked.connect(func(i: int, _p, button: int):
		if button == MOUSE_BUTTON_LEFT:
			_add_from(i))
	box.add_child(_adder_list)


func _open_adder() -> void:
	_adder_box.text = ""
	_fill_adder()
	_adder.position = Vector2i(get_screen_transform() * get_local_mouse_position())
	_adder.reset_size()
	_adder.popup()
	_adder_box.grab_focus()


func _fill_adder() -> void:
	_adder_list.clear()
	var q := _adder_box.text.strip_edges()
	var exact := false
	var first := []   # names that start with what was typed come first
	var rest := []
	for id in tags.sorted_ids():
		var name := str(tags.tags[id]["name"])
		exact = exact or name.to_lower() == q.to_lower()
		if q == "" or tags.path(id).to_lower().contains(q.to_lower()):
			(first if name.to_lower().begins_with(q.to_lower()) else rest).append(id)
	for id in first + rest:
		var i := _adder_list.add_item(tags.path(id), _swatch(tags.color(id)))
		_adder_list.set_item_metadata(i, id)
	if q != "" and not exact:
		var i := _adder_list.add_item("New tag: " + q)
		_adder_list.set_item_metadata(i, "")


func _add_from(i: int) -> void:
	if i >= _adder_list.item_count:
		return
	var id := str(_adder_list.get_item_metadata(i))
	if id == "":
		id = tags.new_tag(_adder_box.text.strip_edges())
	tags.give(_picked, id, true)
	_adder.hide()
