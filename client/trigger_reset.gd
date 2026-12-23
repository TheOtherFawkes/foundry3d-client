extends VBoxContainer
# Which triggers have gone off, and the buttons that reset them (rules-bot/bot.js
# resetTriggers). It shows in the Trigger zone tool's settings for the trigger being
# edited, and in Play mode in the World window with a list of its own (with_list).

var dm
var list: OptionButton        # Play mode: which trigger (the same one as in Scene mode)
var state: Label
var one: Button
var all: Button
var ask: ConfirmationDialog   # only when resetting would end a fight


func setup(dm_mode, with_list: bool) -> void:
	dm = dm_mode
	add_theme_constant_override("separation", 5)
	if with_list:
		add_child(HSeparator.new())
		var row := HBoxContainer.new()
		add_child(row)
		dm._label(row, "Triggers")
		list = OptionButton.new()
		list.focus_mode = Control.FOCUS_NONE
		list.fit_to_longest_item = false
		list.clip_text = true
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.tooltip_text = "The triggers of this scene, and which have gone off. Scene mode, Trigger zone changes them."
		list.item_selected.connect(func(i: int): dm._select_trigger(i))
		row.add_child(list)
	state = dm._label(self, "")
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var buttons := HFlowContainer.new()
	add_child(buttons)
	one = dm._button(buttons, "Reset this trigger", func():
		dm._send_here({"type": "triggers-reset", "id": dm.triggers[dm.trig_index]["id"]}))
	one.tooltip_text = "It can go off again, as if nobody had set it off yet. What it did stays."
	all = dm._button(buttons, "Reset all triggers", _on_all)
	all.tooltip_text = "Puts the scene back to how it was when you first showed it: every trigger can go off again, and what scripts did is undone (doors, stickers, objects, weather, music, spawned and moved creatures).\nPlayers keep their place, hit points and items. Creatures and items you placed stay."
	refresh()


func refresh() -> void:
	if list != null:
		visible = not dm.edit_mode and not dm.triggers.is_empty()
		list.clear()
		for i in dm.triggers.size():
			list.add_item(dm._trigger_title(i))
		if dm.trig_index >= 0 and dm.trig_index < list.item_count:
			list.select(dm.trig_index)
	var has: bool = dm.trig_index >= 0 and dm.trig_index < dm.triggers.size()
	var ran = dm.trig_ran.get(dm.triggers[dm.trig_index]["id"]) if has else null
	state.visible = has
	if ran is Dictionary:
		var n := int(ran.get("n", 1))
		state.text = "Has gone off" + (" %d times" % n if n > 1 else "") + "."
		var who = ran.get("who")
		if bool(ran.get("spent", false)):
			state.text += " It won't again until you reset it (ONCE)."
		elif who is Array and not who.is_empty():
			state.text += " It won't again for %s until you reset it (ONCE EACH)." % ", ".join(PackedStringArray(who))
	else:
		state.text = "Has not gone off yet."
	one.disabled = not ran is Dictionary
	all.disabled = dm.triggers.is_empty() or dm.loaded_scene == ""


func _on_all() -> void:
	if dm.turn_trigger == "":
		_reset_all()
		return
	if ask == null:
		ask = ConfirmationDialog.new()
		ask.title = "Reset all triggers"
		ask.ok_button_text = "Reset"
		ask.confirmed.connect(_reset_all)
		add_child(ask)
	ask.dialog_text = "The trigger '%s' started the fight that is on. Resetting ends it, and the turn order is lost." % dm.turn_trigger
	ask.popup_centered()


func _reset_all() -> void:
	dm._status("Resetting all triggers ...")
	dm._send_here({"type": "triggers-reset"})
