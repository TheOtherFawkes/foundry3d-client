extends VBoxContainer
# Selection: what makes the picked creatures vehicles or mounts (vehicle_box.gd), their own turn in fights, and
# whether those without animations of their own breathe and walk as a whole (whole_moves.gd).

const Box := preload("res://vehicle_box.gd")

var dm
var box: Box
var own: CheckBox
var lively_row: HFlowContainer
var lively: CheckBox
var plain: Array = []          # the picked ones without animations of their own
var shown := []
var asked := 0                 # when the tick was clicked, until it is sure what came of it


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
	lively_row = HFlowContainer.new()
	add_child(lively_row)
	lively = CheckBox.new()
	lively.text = "Breathes and walks"
	lively.focus_mode = Control.FOCUS_NONE
	lively.tooltip_text = "Its model has no animations of its own, so it moves as a whole: it breathes, and steps or hops along. Off: it stands still and glides when it moves. Off from the start for carts and other vehicles."
	lively.toggled.connect(func(on: bool):
		asked = Time.get_ticks_msec()
		dm._send_here({"type": "lively-set", "ids": plain, "on": on}))
	lively_row.add_child(lively)
	var all := Button.new()
	all.text = "Set for its kind"
	all.focus_mode = Control.FOCUS_NONE
	all.tooltip_text = "All creatures of the same kind breathe and walk, or don't, like this one: those placed already and new ones."
	all.pressed.connect(func():
		dm._send_here({"type": "lively-set", "ids": plain, "on": lively.button_pressed, "kind": true})
		dm._status("All of its kind now " + ("breathe and walk." if lively.button_pressed else "stand still, and glide when they move.")))
	lively_row.add_child(all)


func _process(_delta: float) -> void:
	box.main = dm.main
	var ids: Array = dm.selection.filter(func(i): return dm.enemies.has(i) and not dm.enemies[i]["dead"])
	if ids.has(dm.selected_id):  # (the one the window is about first)
		ids.erase(dm.selected_id)
		ids.push_front(dm.selected_id)
	box.ids = ids
	visible = not ids.is_empty()
	own.set_pressed_no_signal(visible and ids.all(func(i): return int(dm.enemies[i].get("entry", {}).get("ot", 0)) == 1))
	plain = ids.filter(func(i): return dm.enemies[i]["node"].by_moves())
	lively_row.visible = not plain.is_empty()
	# (only when something changed: a click shows at once, before the rules bot has answered)
	var now := [plain, plain.map(func(i): return dm.enemies[i]["node"].lively)]
	if asked > 0 and Time.get_ticks_msec() - asked > 3000:  # (it may have been refused or lost)
		asked = 0
		shown = []
	if now != shown:
		shown = now
		lively.set_pressed_no_signal(now[1].all(func(on): return on))
