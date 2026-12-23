extends VBoxContainer
# A mask: which textures the ground, paint and smoothing tools may change. "Only the chosen"
# = just those, "Never the chosen" = everything but those. Any number of textures, picked
# on the map (eyedropper) or from the list. A texture counts whatever its size, turn and tint.
# The tools read ok() through scene_view.gd paint_ok (dm_smooth.gd rules). It belongs to the
# scene (scene_view.gd gm_mask): saved with it, and every change of it can be undone.

const Textures := preload("res://textures.gd")
const ALL := 0
const ONLY := 1
const NEVER := 2

var dm                         # dm_mode.gd
var mode: OptionButton
var chosen: Array = []         # texture ids; "" = no texture (plain, or a thing's own look)
var rows: VBoxContainer        # everything a mask needs once it is on
var chips: HFlowContainer
var pick_button: Button
var changed := 0               # goes up with every change


func setup(owner_dm) -> void:
	dm = owner_dm
	var row := HFlowContainer.new()
	add_child(row)
	dm._label(row, "Mask")
	mode = OptionButton.new()
	mode.focus_mode = Control.FOCUS_NONE
	for t in ["Off", "Only chosen textures", "Never chosen textures"]:
		mode.add_item(t)
	mode.tooltip_text = "Which textures this tool may change; Floor, Surfaces and Smooth edges share it.\nOff: all.\nOnly chosen textures: just those you choose, everything else is protected.\nNever chosen textures: those you choose are protected, everything else changes."
	mode.item_selected.connect(func(_i): _change(_refresh))
	row.add_child(mode)
	rows = VBoxContainer.new()
	add_child(rows)
	chips = HFlowContainer.new()
	rows.add_child(chips)
	row = HFlowContainer.new()
	rows.add_child(row)
	pick_button = dm._button(row, "Pick on the map", func(): dm._status(
			"Click textures on the map to choose them; click one again to take it out. Esc or this button: done." if picking() else "Done picking."))
	pick_button.toggle_mode = true
	pick_button.tooltip_text = "Eyedropper: every click on the map adds the texture under the mouse to the chosen ones, or takes it out again. Esc ends it."
	var from_list: Button = dm._button(row, "Add from the list...", Callable())
	from_list.pressed.connect(func(): dm.pick_texture(from_list, "Choose for the mask", "", func(id: String): _add(id)))
	from_list.tooltip_text = "Opens the list of all textures; the one you click is added to the chosen ones."
	dm.view.gm_mask_loaded.connect(_take)
	_take()


# The scene's own mask: a scene was opened, or a step undone.
func _take() -> void:
	mode.select(int(dm.view.gm_mask.get("m", ALL)))
	chosen = dm.view.gm_mask.get("t", []).duplicate()
	_refresh()


# A change by hand: one step to undo.
func _change(action: Callable) -> void:
	dm.undo_mark("Change Mask")
	action.call()
	dm.undo_commit()


func on() -> bool:
	return mode.selected != ALL and not chosen.is_empty()


# May this look be changed? null = there is nothing there.
func ok(spec) -> bool:
	return (spec != null and str(spec.get("t", "")) in chosen) == (mode.selected == ONLY)


func rule() -> Callable:
	return ok if on() else Callable()


func state() -> Array:
	return [mode.selected, changed, picking()]


# ---------------- Choosing ----------------

func picking() -> bool:
	return pick_button.button_pressed


func stop_picking() -> void:
	if picking():
		pick_button.button_pressed = false
		dm._status("Done picking.")


# A click on the map while picking.
func pick(spec) -> void:
	if spec == null:
		dm._status("There is no texture there.")
		return
	var id := str(spec.get("t", ""))
	if id in chosen:
		_drop(id)
		dm._status("Taken out of the mask: %s." % name_of(id))
	else:
		_add(id)
		dm._status("Added to the mask: %s." % name_of(id))


func _add(id: String) -> void:
	if not id in chosen:
		chosen.append(id)
		_change(_refresh)


func _drop(id: String) -> void:
	chosen.erase(id)
	_change(_refresh)


static func name_of(id: String) -> String:
	return Textures.label(id) if id != "" else "No texture"


# A picture for a chip has arrived.
func icon_loaded(id: String) -> void:
	for b in chips.get_children():
		if b is Button and str(b.get_meta("id")) == id:
			b.icon = dm._tex_icon(id)


func _refresh() -> void:
	changed += 1
	dm.view.gm_mask = {} if mode.selected == ALL and chosen.is_empty() else {"m": mode.selected, "t": chosen.duplicate()}
	rows.visible = mode.selected != ALL
	if not rows.visible:
		pick_button.button_pressed = false
	for c in chips.get_children():
		chips.remove_child(c)
		c.queue_free()
	for id: String in chosen:
		var b: Button = dm._button(chips, name_of(id) + "  x", _drop.bind(id))
		b.set_meta("id", id)
		b.icon = dm._tex_icon(id) if id != "" else null
		b.expand_icon = true
		b.custom_minimum_size = Vector2(minf(b.get_theme_font("font").get_string_size(b.text).x + 44.0, 230.0), 28)
		b.clip_text = true
		b.tooltip_text = "%s: click to take it out of the mask." % name_of(id)
	if chosen.is_empty():
		var l: Label = dm._label(chips, "None chosen yet: the mask does nothing.")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 200
