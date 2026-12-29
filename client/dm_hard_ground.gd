extends Node
# The Difficult ground tool (Scene mode), and which areas players see (World, Play mode). The areas are entries of
# dm.triggers that have an "f" (how many metres of movement one metre uses up), "show" and "y" (their storey), so that
# Select moves, turns and deletes them like trigger zones. They come after all the triggers in that list, and are
# saved as "ground" beside them (rules-bot/ground.js): never in the scene file, as players must not find hidden ones.

const TEXT := Color(0.9, 0.75, 1.0)

var dm
var index := -1                # the area being painted, in dm.triggers
var picked := ""              # its id: its number changes when triggers come and go
var list: OptionButton
var name_edit: LineEdit
var factor: SpinBox
var show_check: CheckBox
var needs: Array = []          # controls that need an area
var play_box: VBoxContainer    # World, Play mode
var play_list: VBoxContainer
var shown := ""
var drawn := []                # the terrain and buildings they were last drawn on


func setup(d) -> void:
	dm = d
	var box: VBoxContainer = dm._part(dm.tool_box)
	dm.tool_parts["hard"] = box
	var row := HBoxContainer.new()
	box.add_child(row)
	list = OptionButton.new()
	list.focus_mode = Control.FOCUS_NONE
	list.fit_to_longest_item = false
	list.clip_text = true
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.tooltip_text = "The area you paint. Players see only those marked as shown."
	list.item_selected.connect(func(i: int): pick(dm.trig_count() + i))
	row.add_child(list)
	dm._button(row, "New", func():
		make()
		dm._set_tool("hard")).tooltip_text = "Another area, on the storey you build on."
	var remove: Button = dm._button(row, "Delete", _delete)
	remove.tooltip_text = "Delete this area."
	row = HBoxContainer.new()
	box.add_child(row)
	dm._label(row, "Name")
	name_edit = LineEdit.new()
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.tooltip_text = "Only you see it."
	name_edit.text_changed.connect(func(t: String): _set_value("name", t.strip_edges()))
	row.add_child(name_edit)
	row = HBoxContainer.new()
	box.add_child(row)
	dm._label(row, "A metre counts as")
	factor = SpinBox.new()
	factor.min_value = 0.1
	factor.step = 0.1
	factor.custom_arrow_step = 1.0
	factor.allow_greater = true
	factor.value = 2.0
	factor.suffix = "m"
	factor.tooltip_text = "In a fight, each metre walked here uses up this many metres of movement. 2 = twice as slow. Nothing outside fights."
	factor.get_line_edit().focus_mode = Control.FOCUS_CLICK
	factor.value_changed.connect(func(v: float): _set_value("f", v))
	row.add_child(factor)
	show_check = CheckBox.new()
	show_check.text = "Show to players"
	show_check.focus_mode = Control.FOCUS_NONE
	show_check.tooltip_text = "Players see the area on the ground, and their ring follows it. Off: they only notice that their movement runs out faster."
	show_check.toggled.connect(func(on: bool): _set_value("show", on))
	box.add_child(show_check)
	_all_buttons(box)
	needs = [remove, name_edit, factor, show_check]


func _all_buttons(box: Control) -> void:
	var row := HFlowContainer.new()
	box.add_child(row)
	for on in [true, false]:
		dm._button(row, "Show all" if on else "Hide all", func():
			for t in areas():
				t["show"] = on
			refresh()
			dm._redraw_logic()).tooltip_text = "Players see all areas of difficult ground in this scene." if on else "Players see none of them any more."


# World, Play mode: a tick for each area.
func build_play(box: VBoxContainer) -> void:
	play_box = box
	box.add_child(HSeparator.new())
	dm._label(box, "Difficult ground players see")
	play_list = VBoxContainer.new()
	box.add_child(play_list)
	_all_buttons(box)


func areas() -> Array:
	return dm.triggers.slice(dm.trig_count())


static func title(t: Dictionary) -> String:
	return "%s x%s" % [t["name"] if t["name"] != "" else "?", String.num(float(t["f"]), 2).trim_suffix(".0")]


func make() -> void:
	dm.triggers.append({"id": "g%d%d" % [Time.get_unix_time_from_system(), randi() % 100000], "name": "Difficult ground %d" % (areas().size() + 1),
			"cells": {}, "script": "", "f": factor.value, "show": false, "y": dm.view.edit_level})
	pick(dm.triggers.size() - 1)


func _delete() -> void:
	if has():
		dm.triggers.remove_at(index)
		dm.builder.clear_selection()
		picked = dm.triggers[mini(index, dm.triggers.size() - 1)]["id"]
		refresh()
		dm._redraw_logic()


func has() -> bool:
	return index >= dm.trig_count() and index < dm.triggers.size() and dm.triggers[index]["id"] == picked


func pick(i: int) -> void:
	index = i
	picked = dm.triggers[i]["id"]
	refresh()


func _set_value(key: String, v) -> void:
	if not has() or dm.triggers[index][key] == v:
		return
	dm.triggers[index][key] = v
	refresh()
	dm._redraw_logic()


# One square more or less for the area, on the storey being built on: painted on another storey, a new area begins.
# high: the height of a carved cave's floor there (an area may go up and down with it), else true.
func paint(c: Vector2i, add: bool, high = true) -> bool:
	if not has() and high is float:
		if not add:
			return false
		make()
	if not high is float and (not has() or absf(float(dm.triggers[index]["y"]) - dm.view.edit_level) > 0.01):
		if not add:
			return false
		var same: Array = range(dm.trig_count(), dm.triggers.size()).filter(func(i): return absf(float(dm.triggers[i]["y"]) - dm.view.edit_level) < 0.01 and float(dm.triggers[i]["f"]) == factor.value)
		if same.is_empty() or not has():
			make()
		else:
			pick(same[0])
	var cells: Dictionary = dm.triggers[index]["cells"]
	var key := "%d,%d" % [c.x, c.y]
	if cells.has(key) == add and (not add or dm._same_height(cells[key], high)):
		return false
	if add:
		cells[key] = high
		dm.triggers[index].erase("_rev")
	else:
		cells.erase(key)
	return true


func refresh() -> void:
	index = -1
	for i in range(dm.trig_count(), dm.triggers.size()):
		if index < 0 or dm.triggers[i]["id"] == picked:
			index = i
	picked = dm.triggers[index]["id"] if index >= 0 else ""
	list.clear()
	for t in areas():
		list.add_item("%s (%d sq)%s" % [title(t), t["cells"].size(), ", shown" if t["show"] else ""])
	for c in needs:
		if c is LineEdit or c is SpinBox:
			c.editable = has() or c is SpinBox  # (the number is also for the next area)
		else:
			c.disabled = not has()
	if has():
		var t: Dictionary = dm.triggers[index]
		list.select(index - dm.trig_count())
		if name_edit.text.strip_edges() != t["name"]:
			name_edit.text = t["name"]
		factor.set_value_no_signal(float(t["f"]))
		show_check.set_pressed_no_signal(bool(t["show"]))
	else:
		name_edit.text = ""
		show_check.set_pressed_no_signal(false)
	_refresh_play()


# The ground under them was changed: they are drawn at its new height once the mouse is let go.
func _process(_delta: float) -> void:
	var now := [dm.view.terrain_rev, dm.view._build_gen, dm.view.hollow.rev]
	if now == drawn or not dm.active or Input.get_mouse_button_mask() != 0:
		return
	drawn = now
	if not areas().is_empty():
		dm.view.hard.set_areas(data())


func _refresh_play() -> void:
	if play_box == null:
		return
	play_box.visible = not dm.edit_mode and not areas().is_empty()
	var now := str(areas().map(func(t): return [t["id"], title(t), t["show"]]))
	if now == shown:
		return
	shown = now
	for c in play_list.get_children():
		play_list.remove_child(c)
		c.queue_free()
	for t in areas():
		var b := CheckBox.new()
		b.text = title(t)
		b.button_pressed = bool(t["show"])
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = "Players see this area on the ground, and their ring follows it."
		var id: String = t["id"]
		b.toggled.connect(func(on: bool):
			for a in areas():  # (undo makes them anew)
				if a["id"] == id:
					a["show"] = on
			refresh()
			dm._redraw_logic())
		play_list.add_child(b)


# As the rules bot keeps them. The ground may go up and down under an area: each square has its own height.
func data() -> Array:
	return areas().map(func(t: Dictionary) -> Dictionary:
		var y := float(t["y"])
		var rev := [dm.view.terrain_rev, dm.view._build_gen, dm.view.hollow.rev, y]
		if t.get("_rev") != rev:
			t["_rev"] = rev
			t["_h"] = {}
		var cells := []
		for key in t["cells"]:
			if not t["_h"].has(key):
				var p := Vector2(int(str(key).get_slice(",", 0)), int(str(key).get_slice(",", 1)))
				var h: float = dm.view.terrain_y(p) if absf(y) < 0.01 else dm.view.hollow.floor_at(p, y)
				if t["cells"][key] is float:
					h = dm.view.hollow.near(p, t["cells"][key], 1.0)
					h = h if h > -INF else t["cells"][key]
				var c := [int(p.x), int(p.y)]
				h = snappedf(h, 0.01) if h > -INF else y
				if absf(h - y) > 0.005:
					c.append(h)
				t["_h"][key] = c
			cells.append((t["_h"][key] as Array).duplicate())
		var out := {"id": t["id"], "name": t["name"], "y": y, "f": float(t["f"]), "show": bool(t["show"]), "cells": cells}
		if int(t.get("g", 0)) > 0:
			out["g"] = int(t["g"])
		return out)


func load_all(from) -> void:
	for a in from if from is Array else []:
		if not a is Dictionary or not a.get("cells") is Array:
			continue
		var cells := {}
		for c in a["cells"]:
			if c is Array and c.size() >= 2:
				var on: bool = c.size() > 2 and dm.view.hollow.near(Vector2(int(c[0]), int(c[1])), float(c[2]), 0.5) > -INF
				cells["%d,%d" % [int(c[0]), int(c[1])]] = float(c[2]) if on else true
		var t := {"id": str(a.get("id", "")), "name": str(a.get("name", "")), "cells": cells, "script": "", "f": float(a.get("f", 2.0)), "show": bool(a.get("show", false)), "y": float(a.get("y", 0.0))}
		if int(a.get("g", 0)) > 0:
			t["g"] = int(a["g"])
		dm.triggers.append(t)
