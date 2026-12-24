extends RefCounted
# What tools/check_keys.js runs inside the game: keys used twice, and every hotkey pressed
# while a text field has the keyboard.

const InputActions := preload("res://input_actions.gd")
# These are for whoever types: they leave the field, or press its panel's button.
const FOR_TYPING := ["cancel", "submit_text", "finish_shape", "end_turn"]


# "a: b, c" for every action whose key does something else too in the same mode.
static func twice() -> Array:
	var out: Array = []
	for a in InputActions.ACTIONS:
		var c := InputActions.conflicts(a["id"])
		if not c.is_empty():
			out.append("%s: %s" % [a["id"], ", ".join(c)])
	return out


static func press(vp: Viewport, e: InputEventKey) -> void:
	for on in [true, false]:
		var k: InputEventKey = e.duplicate()
		k.keycode = e.keycode if e.keycode != KEY_NONE else e.physical_keycode
		k.physical_keycode = k.keycode
		if e.command_or_control_autoremap:
			k.command_or_control_autoremap = false
			k.ctrl_pressed = true
		k.pressed = on
		if on and not k.ctrl_pressed and k.keycode < KEY_SPECIAL:
			k.unicode = k.keycode
		vp.push_input(k)


# Everything a hotkey could change, as text.
static func state(m) -> String:
	var d = m.dm
	var out: Array = [m.view.fx.quality, m.pointer.on(), m.pointer._pings.size(), m.settings.is_open(), m.panels.help_open(), m.look_mode, m.view.edit_level]
	if d.active:
		out.append_array([d.edit_mode, d.tool, d.zoom, d.cam_yaw, d.focus, d.selection, d.free_place, d.builder.sel.size(), d.undo_stack.size(), d.loaded_scene, d.cam_glide])
	else:
		out.append_array([m.sheet.is_open(), m.macro_editor.is_open(), m.roll_log.is_open(), m.handouts.is_open(), m.look_editor.is_open(), m.char_creator.is_open(), m.token.transform])
	for w in m.find_children("*", "Window", true, false):
		if w.visible:
			out.append(w.name)
	return str(out)


static func fields(m) -> Array:
	var all: Array = m.find_children("*", "SpinBox", true, false).map(func(b): return b.get_line_edit())
	all.append_array(m.find_children("*", "Control", true, false).filter(func(c): return c is LineEdit or c is TextEdit))
	return all.filter(func(c): return c.is_visible_in_tree() and c.editable and c.focus_mode != Control.FOCUS_NONE)


# Presses every key of this mode in every field that shows: ["field: key", ...] that did something.
static func typing(m, mode: String) -> Dictionary:
	var out: Array = []
	var all := fields(m)
	for f in all:
		var was: String = f.text
		for a in InputActions.ACTIONS:
			if a["id"] in FOR_TYPING or not InputActions._in_mode(a, mode):
				continue
			for e in InputMap.action_get_events(a["id"]):
				if not is_instance_valid(f) or not f.is_visible_in_tree():
					break
				f.grab_focus()
				if f is LineEdit:
					f.edit()
				var before := state(m)
				press(f.get_viewport(), e)
				if state(m) != before:
					out.append("%s: %s (%s)" % [m.get_path_to(f), InputActions._key_name(e), a["id"]])
		if is_instance_valid(f):
			f.text = was
			f.release_focus()
	return {"fields": all.size(), "bad": out}
