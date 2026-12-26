extends RefCounted
# The World window's part for travel scenes (road.gd): in Scene mode what the road and its sides
# look like, in Play mode the walk itself (the rules bot leads it: rules-bot/travel.js).

const AR := preload("res://asset_roles.gd")
const Road := preload("res://road.gd")
const GroupList := preload("res://group_list.gd")
const Textures := preload("res://textures.gd")
const ObjectFigure := preload("res://object_figure.gd")

# What a new travel scene starts with.
const PATH := {"t": "dirt", "s": 2.0, "r": 0, "c": "ffffff"}
const CLUTTER := [["tree", 1.0], ["bush", 1.0], ["grass", 2.0], ["flowers", 1.0], ["rock", 0.5]]

var dm                         # the GM layer
var scene_box: VBoxContainer   # Scene mode
var play_box: VBoxContainer    # Play mode
var _more: VBoxContainer       # everything below the tick
var _ground: Label             # what the Ground button is called
var _on: CheckBox
var _clutter: Button
var _numbers := {}
var _list: GroupList
var _menu: PopupMenu
var _go: Button
var _speed: SpinBox
var _players: CheckBox         # they may set off too
var _status: Label
var _syncing := false
var _spoken := ""              # the scene the speed below was set for by hand


func build(owner_dm, scene_part: VBoxContainer, play_part: VBoxContainer, ground: Label) -> void:
	dm = owner_dm
	scene_box = scene_part
	play_box = play_part
	_ground = ground
	_on = CheckBox.new()
	_on.text = "Travel scene"
	_on.tooltip_text = "On: an endless road runs through this scene, with scenery on both sides, and in Play mode the party can set off along it.\nThe road starts at the middle of the map and goes up."
	_on.focus_mode = Control.FOCUS_NONE
	_on.toggled.connect(_turn)
	scene_box.add_child(_on)
	_more = dm._part(scene_box)
	dm._look_button(dm.builder._row(_more, ""), "path", "Path")
	_number(_more, "w", "Path width (m)", 0.5, "How wide the path is.")
	var row: HFlowContainer = dm.builder._row(_more, "Clutter")
	_clutter = dm._button(row, "", _open_list)
	_clutter.set_meta("id", "")
	_clutter.clip_text = true
	_clutter.custom_minimum_size = Vector2(120, 28)
	var more: Button = dm._button(row, "+", func(): pass)
	more.tooltip_text = "Travel clutter: one more clutter list, or the object that is picked in the Library."
	more.set_meta("id", "")  # (told from the Generator's by its tooltip: menu_check.gd)
	more.pressed.connect(func(): _pick(more))
	_number(_more, "dens", "Clutter per 10 x 10 m", 1.0, "How much stands beside the path. 0 = nothing.")
	_number(_more, "reach", "Clutter reaches (m)", 5.0, "How far from the path clutter still stands.")
	dm._button(_more, "Another layout", func(): _change("seed", func(t): t["seed"] = randi() % 1000000)).tooltip_text = "Places the same clutter differently."
	_number(_more, "v", "Walking speed (m/s)", 0.1, "How fast the party walks along by itself. 1.2 = an easy walk. Players walk at 4 when they move themselves.")
	_number(_more, "spread", "Group spread (m)", 1.0, "How far ahead of or behind the middle of the group a player can get.")

	play_box.add_child(HSeparator.new())
	_text(play_box, "On the road")
	row = dm.builder._row(play_box, "")
	_go = dm._button(row, "Set off", _toggle)
	_status = _text(row, "")
	_players = CheckBox.new()
	_players.text = "Players can set off too"
	_players.tooltip_text = "On: while the party stands, any player in the scene can set off with a key; their screen says which. Only you can stop.\nCounts for all travel scenes in this world."
	_players.focus_mode = Control.FOCUS_NONE
	_players.toggled.connect(func(yes: bool): dm.send.call({"type": "travel-players", "on": yes}))
	play_box.add_child(_players)
	_speed = dm.builder._spin(dm.builder._row(play_box, "Speed (m/s)"), 0.0, 100.0, 0.1, 1.2)
	_speed.tooltip_text = "How fast the party walks, for this trip. The scene's own speed is set in Scene mode."
	_speed.value_changed.connect(func(v):
		if not _syncing:
			_spoken = dm.loaded_scene
			if dm.view.road.trip.get("on", false):
				_send(true))
	dm.look_changed.connect(func(slot):
		if slot == "path" and dm.looks["path"] != dm.view.travel.get("path"):
			_change("path", func(t): t["path"] = dm.looks["path"].duplicate()))
	var timer := Timer.new()
	timer.wait_time = 0.5
	timer.autostart = true
	timer.timeout.connect(_show_status)
	play_box.add_child(timer)


func _text(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _number(box: VBoxContainer, key: String, text: String, arrow: float, tip: String) -> void:
	var s: SpinBox = dm.builder._spin(dm.builder._row(box, text), 0.0, 100.0, arrow, Road.NUMBERS[key])
	s.tooltip_text = tip
	s.value_changed.connect(func(v): _change(key, func(t): t[key] = snappedf(v, 0.01)))
	_numbers[key] = s


# ---------------- Scene mode ----------------

# One undo step: how(travel) changes a copy of the settings.
func _change(what: String, how: Callable) -> void:
	if _syncing or dm.view.travel.is_empty():
		return
	var t: Dictionary = dm.view.travel.duplicate(true)
	how.call(t)
	if t != dm.view.travel:
		dm._inspect_edit("the road", "world:travel:" + what, func(): dm.view.set_travel(t))
	sync()


func _turn(on: bool) -> void:
	if _syncing:
		return
	var t: Dictionary = dm.view.travel.duplicate(true)
	if t.is_empty():
		t = Road.clean({"path": PATH, "seed": randi() % 1000000,
				"clutter": CLUTTER.filter(func(e): return not Road.kinds_of(e[0]).is_empty()).map(func(e): return [e[0], e[1], Road.kinds_of(e[0])])})
	t["on"] = 1 if on else 0
	dm._inspect_edit("the road", "world:travel:on", func():
		dm.view.set_travel(t)
		if on and dm.view.distance["on"] == 0:
			# Without it scenery would pop up in plain sight.
			dm.view.set_distance(dm.view.distance.merged({"on": 1}, true)))
	dm.builder.sync_sky()


func _name(id: String) -> String:
	if AR.has_role(id):
		return AR.label("roles", id)
	return ObjectFigure.label(id.trim_prefix("kind:"))


# The clutter with its objects as the lists have them now. Those this computer lacks stay as they were.
func _fresh(list: Array) -> Array:
	return list.map(func(e):
		var kinds: Array = Road.kinds_of(e[0])
		return [e[0], e[1], kinds if not kinds.is_empty() else (e[2] if e.size() > 2 else [])])


# The clutter lists were edited.
func lists_changed() -> void:
	_change("lists", func(t): t["clutter"] = _fresh(t["clutter"]))


func _open_list() -> void:
	if _list == null:
		_list = GroupList.new()
		scene_box.add_child(_list)
		_list.setup(dm)
		_list.key = "travel"
		_list.often.connect(_take_list)
		_list.changed.connect(func():  # something was taken out: the rows still show it
			_take_list()
			_fill_list())
		_list.add.connect(_pick)
	_list.show_group("Travel clutter: which, and how often", "Clutter list or object")
	_fill_list()


func _fill_list() -> void:
	_list.fill(dm.view.travel["clutter"].duplicate(true), _name, func(_id): return null)


# The window's list, as it is now, is what stands there.
func _take_list() -> void:
	var list: Array = _list._group
	_change("clutter", func(t): t["clutter"] = _fresh(list))


# A menu of what else there is, under a button.
func _pick(from: Control) -> void:
	if _menu == null:
		_menu = PopupMenu.new()
		scene_box.add_child(_menu)
		_menu.index_pressed.connect(func(i: int):
			var id := str(_menu.get_item_metadata(i))
			_change("clutter", func(t):
				if not t["clutter"].any(func(e): return e[0] == id):
					t["clutter"] = _fresh(t["clutter"] + [[id, 1.0]])))
	_menu.clear()
	_menu.add_item("Picked in the Library: " + ObjectFigure.label(dm.prop_kind))
	_menu.set_item_metadata(0, "kind:" + dm.prop_kind)
	_menu.add_separator("Clutter lists")
	_menu.set_item_metadata(1, "")
	var ids: Array = AR.role_names()
	ids.sort_custom(func(a, b): return AR.label("roles", a).naturalnocasecmp_to(AR.label("roles", b)) < 0)
	for id in ids:
		_menu.add_item("%s  (%d)" % [AR.label("roles", id), AR.role_items(id).size()])
		_menu.set_item_metadata(_menu.item_count - 1, id)
	_menu.reset_size()
	_menu.popup(Rect2i(Vector2i(from.get_screen_position() + Vector2(0, from.size.y)), Vector2i.ZERO))


# ---------------- Play mode ----------------

func _toggle() -> void:
	_send(not dm.view.road.trip.get("on", false))


func _send(go: bool) -> void:
	dm._send_here({"type": "travel-set", "on": go, "v": snappedf(_speed.value, 0.01)})


func _show_status() -> void:
	if not play_box.is_visible_in_tree():
		return
	var trip: Dictionary = dm.view.road.trip
	var s := float(trip.get("s", 0.0))
	_status.text = "" if trip.is_empty() or (s == 0.0 and not trip["on"]) else ("%d m along the road" % roundi(s) if absf(s) < 1000.0 else "%.1f km along the road" % (s / 1000.0))


# ---------------- Both ----------------

func renamed(was: String, now: String) -> void:
	if _spoken == was:
		_spoken = now


# Shows the settings and the walk of the scene that is open, in the mode in use.
func sync() -> void:
	if _on == null:
		return
	var t: Dictionary = dm.view.travel
	var on: bool = dm.view.road.on()
	_syncing = true
	_on.button_pressed = on
	_more.visible = on
	_ground.text = "Shoulder" if on else "Ground"
	play_box.visible = on and not dm.edit_mode
	if on:
		for k in _numbers:
			if _numbers[k].value != t[k]:
				_numbers[k].value = t[k]
		dm.looks["path"] = t["path"].duplicate()
		dm._show_look("path")
		var list: Array = t["clutter"]
		_clutter.text = "None" if list.is_empty() else (_name(list[0][0]) if list.size() == 1 else "%d lists" % list.size())
		_clutter.tooltip_text = "What stands beside the path%s\nClick to change it and how often each comes up. The lists themselves: Edit... beside Clutter style in the Generator." % [
				"." if list.is_empty() else ": %s." % ", ".join(PackedStringArray(list.map(func(e): return _name(e[0]))))]
		if _list != null and _list.visible and JSON.stringify(_list._group) != JSON.stringify(list):
			_fill_list()
		var trip: Dictionary = dm.view.road.trip
		var going := bool(trip.get("on", false))
		_players.set_pressed_no_signal(bool(trip.get("p", false)))
		_go.text = "Stop" if going else "Set off"
		_go.tooltip_text = "The party stops where it is: for a camp or an encounter. Set off goes on from there." if going else \
				"Brings everybody onto the road, wherever they ran, and the party walks along it by itself. Players can drift within the group. Friendly creatures beside them come along; a fight stops the walk."
		if _spoken != dm.loaded_scene:
			_speed.value = float(t["v"]) if not trip.has("v") or not going else float(trip["v"])
	elif _list != null:
		_list.hide()
	_syncing = false
	_show_status()
