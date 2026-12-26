extends "res://tests/place_check.gd"
# Esc while something is in hand: back to Select, whatever was typed or pressed before.
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/esc_check.tscn


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1600, 900)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	dm.focus = Vector3.ZERO
	dm._update_camera()
	await _typed()
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


func _esc() -> void:
	await _key(KEY_ESCAPE, true)
	await _key(KEY_ESCAPE, false)


func _middle_of(c: Control) -> Vector2:
	return c.get_global_rect().get_center()


# How often Esc has to be pressed until Select is back and nothing is in hand (9 = never).
func _presses() -> int:
	for i in range(1, 6):
		await _esc()
		if dm.tool == "select":
			await _wait(3)
			return i
	return 9


func _typed() -> void:
	var fields: Array = dm.ui.find_children("*", "LineEdit", true, false)
	await _wait(30)
	for t in ["objects", "effect", "stickers", "pictures", "light", "paint", "room", "walls", "doors_windows", "terrain", "trigger", "spawn"]:
		dm._set_tool(t)
		await _wait(6)
		await _move(HERE)
		var plain := await _presses()
		_is("%s: Esc" % t, plain == 1)
		# Every field on the screen: click it, type, go on to the map, Esc.
		dm._set_tool(t)
		await _wait(6)
		var worst := 0
		var which := ""
		var n := 0
		for f: LineEdit in fields:
			if not is_instance_valid(f) or not f.is_visible_in_tree() or not f.editable or not get_viewport().get_visible_rect().has_point(_middle_of(f)):
				continue
			dm._set_tool(t)
			await _wait(2)
			await _click(_middle_of(f))
			if get_viewport().gui_get_focus_owner() != f:
				continue
			n += 1
			await _move(HERE)
			var k := await _presses()
			if k > worst:
				worst = k
				which = str(f.placeholder_text) + " " + str(f.get_parent().get_class())
			get_viewport().gui_release_focus()
		_is("%s: Esc after typing in a field (%d fields, at most %d presses) %s" % [t, n, worst, which if worst > 2 else ""], worst <= 2)
	# The owner's way: search, pick the object from the list, Esc over the map.
	dm._set_tool("objects")
	await _wait(6)
	await _click(_middle_of(dm.library._search))
	dm.library._search.text = "table"
	dm.library._search.text_changed.emit("table")
	await _wait(20)
	var tree: Tree = dm.library._tree
	var row := tree.get_root().get_first_child()
	while row != null and row.get_first_child() != null:
		row = row.get_first_child()
	if row != null:
		await _click(tree.get_global_rect().position + tree.get_item_area_rect(row).get_center() - tree.get_scroll())
	await _wait(10)
	await _move(HERE)
	await _wait(5)
	_is("something is in hand (%s)" % dm._prop_kind(), dm.tool == "objects")
	var shown: bool = dm.preview_prop != null and dm.preview_prop.is_visible_in_tree() if "preview_prop" in dm else true
	_is("after search and a pick from the list: one Esc", await _presses() == 1 and shown)
