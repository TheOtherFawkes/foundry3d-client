extends VBoxContainer
# Selection, Play mode: what makes the picked creatures vehicles or mounts (vehicle_box.gd), and their own turn in fights.

const Box := preload("res://vehicle_box.gd")

var dm
var box: Box
var own: CheckBox


func setup(d) -> void:
	dm = d
	process_priority = 1  # after dm_mode.gd has decided whom Selection is about
	box = Box.new()
	add_child(box)
	box.setup(null, dm._send_here, true)
	own = CheckBox.new()
	own.text = "Own turn in fights"
	own.focus_mode = Control.FOCUS_NONE
	own.tooltip_text = "Its own place in the order of a fight. For a mount or vehicle: it goes on its own turn (whoever drives steers it), not on its rider's. For a follower: it always gets a turn. Off: as usual, a mount goes on its rider's turn."
	own.toggled.connect(func(on: bool): dm._send_here({"type": "own-turn", "ids": box.ids, "on": on}))
	add_child(own)


func _process(_delta: float) -> void:
	box.main = dm.main
	var ids: Array = dm.selection.filter(func(i): return dm.enemies.has(i) and not dm.enemies[i]["dead"])
	if ids.has(dm.selected_id):  # (the one the window is about first)
		ids.erase(dm.selected_id)
		ids.push_front(dm.selected_id)
	box.ids = ids
	visible = not ids.is_empty()
	own.set_pressed_no_signal(visible and ids.all(func(i): return int(dm.enemies[i].get("entry", {}).get("ot", 0)) == 1))
