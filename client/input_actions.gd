extends RefCounted
# The one registry of named input actions (job J1: docs/standards-audit.md
# 1.24 and 2, docs/ui-rules.md rules 6 and 8). Every key the game reacts to is
# an action here: id, label, mode and default keys. setup() (called once, first
# thing in main._ready) puts them into Godot's InputMap and applies the
# player's own keys from user://keys.cfg. Code checks keys only through these
# actions (event.is_action_pressed / Input.is_action_pressed), and only while
# is_typing() says no text field has focus. help_text() builds the Keys panels
# and the F1 Help overlay from the same list, so they follow any rebinding.
#
# Modes: "global" (everyone), "gm" (GM, both modes), "gm_scene", "gm_play",
# "player". Keys are physical keys (their place on the keyboard, as before J1).
# Mouse buttons are listed in MOUSE for the help text only; they can't be rebound.
#
# user://keys.cfg (Settings > Controls writes it, job J2), section [keys], one
# entry per action id, each key as modifiers and a key name joined by "+", with
# key names as OS.get_keycode_string() gives them ("Kp Enter", "Backspace", "F1"):
#   [keys]
#   undo=["Ctrl+Z"]
#   redo=["Ctrl+Y", "Ctrl+Shift+Z"]
# "Ctrl" means Cmd on macOS. A key that can't be read is skipped with a warning;
# an action with no readable keys keeps its defaults.

const KEYS_FILE := "user://keys.cfg"
const M_SHIFT := 1
const M_CTRL := 2
const M_ALT := 4

# "group": rows with the same group show as one line (keys joined, first row's
# label). "span": that line shows only the first and last key ("1-0").
# "labels": a different label per mode.
const ACTIONS := [
	{"id": "help", "mode": "global", "keys": [[KEY_F1, 0]], "label": "help: the keys for this mode"},
	{"id": "cancel", "mode": "global", "keys": [[KEY_ESCAPE, 0]], "label": "cancel or close, one step at a time",
		"labels": {"gm_scene": "cancel, then back to Select, then deselect, then close a menu",
			"gm_play": "cancel, then back to Select, then deselect, then close a menu",
			"player": "close the top window, else free the mouse"}},
	{"id": "quality", "mode": "global", "keys": [[KEY_F2, 0]], "label": "graphics quality (low, medium, high)"},
	{"id": "mode_switch", "mode": "gm", "keys": [[KEY_TAB, 0]], "label": "Scene / Play mode"},
	{"id": "pan_forward", "mode": "gm", "keys": [[KEY_W, 0], [KEY_UP, 0]], "group": "pan", "label": "move the camera"},
	{"id": "pan_back", "mode": "gm", "keys": [[KEY_S, 0], [KEY_DOWN, 0]], "group": "pan"},
	{"id": "pan_left", "mode": "gm", "keys": [[KEY_A, 0], [KEY_LEFT, 0]], "group": "pan"},
	{"id": "pan_right", "mode": "gm", "keys": [[KEY_D, 0], [KEY_RIGHT, 0]], "group": "pan"},
	{"id": "pan_fast", "mode": "gm", "keys": [[KEY_SHIFT, 0]], "label": "(hold) move the camera faster"},
	{"id": "select_add", "mode": "gm", "keys": [[KEY_SHIFT, 0]], "label": "(hold) a click adds to the selection"},
	{"id": "delete", "mode": "gm", "keys": [[KEY_DELETE, 0], [KEY_BACKSPACE, 0]], "label": "remove the selection"},
	{"id": "rotate", "mode": "gm", "keys": [[KEY_R, 0]], "label": "turn",
		"labels": {"gm_scene": "turn (Select: the picked things; Place: the next object or effect)",
			"gm_play": "turn the selected enemy and new ones"}},
	{"id": "undo", "mode": "gm_scene", "keys": [[KEY_Z, M_CTRL]], "label": "undo"},
	{"id": "redo", "mode": "gm_scene", "keys": [[KEY_Y, M_CTRL], [KEY_Z, M_CTRL | M_SHIFT]], "label": "redo"},
	{"id": "group", "mode": "gm_scene", "keys": [[KEY_G, M_CTRL]], "label": "lock the picked things together"},
	{"id": "ungroup", "mode": "gm_scene", "keys": [[KEY_G, M_CTRL | M_SHIFT]], "label": "unlock them"},
	{"id": "finish_shape", "mode": "gm_scene", "keys": [[KEY_ENTER, 0], [KEY_KP_ENTER, 0]], "label": "close the room outline"},
	{"id": "no_snap", "mode": "gm_scene", "keys": [[KEY_SHIFT, 0]], "label": "(hold) Walls: no snapping"},
	{"id": "paint_room", "mode": "gm_scene", "keys": [[KEY_CTRL, 0]], "label": "(hold) Paint the whole room"},
	{"id": "turn_toggle", "mode": "gm_play", "keys": [[KEY_T, 0]], "label": "turn-based on/off"},
	{"id": "turn_next", "mode": "gm_play", "keys": [[KEY_N, 0]], "label": "next turn"},
	{"id": "move_forward", "mode": "player", "keys": [[KEY_W, 0], [KEY_UP, 0]], "group": "walk", "label": "walk forward / back"},
	{"id": "move_back", "mode": "player", "keys": [[KEY_S, 0], [KEY_DOWN, 0]], "group": "walk"},
	{"id": "strafe_left", "mode": "player", "keys": [[KEY_A, 0]], "group": "strafe", "label": "step sideways"},
	{"id": "strafe_right", "mode": "player", "keys": [[KEY_D, 0]], "group": "strafe"},
	{"id": "turn_left", "mode": "player", "keys": [[KEY_LEFT, 0]], "group": "turn", "label": "turn"},
	{"id": "turn_right", "mode": "player", "keys": [[KEY_RIGHT, 0]], "group": "turn"},
	{"id": "free_mouse", "mode": "player", "keys": [[KEY_TAB, 0]], "label": "free the mouse for buttons (again: look around)"},
	{"id": "sheet", "mode": "player", "keys": [[KEY_C, 0]], "label": "character sheet"},
	{"id": "look", "mode": "player", "keys": [[KEY_V, 0]], "label": "change your look"},
	{"id": "macros", "mode": "player", "keys": [[KEY_M, 0]], "label": "macros"},
	{"id": "use", "mode": "player", "keys": [[KEY_E, 0]], "label": "use or open what is near"},
	{"id": "hotbar_1", "mode": "player", "keys": [[KEY_1, 0]], "group": "hotbar", "span": true, "label": "hotbar"},
	{"id": "hotbar_2", "mode": "player", "keys": [[KEY_2, 0]], "group": "hotbar"},
	{"id": "hotbar_3", "mode": "player", "keys": [[KEY_3, 0]], "group": "hotbar"},
	{"id": "hotbar_4", "mode": "player", "keys": [[KEY_4, 0]], "group": "hotbar"},
	{"id": "hotbar_5", "mode": "player", "keys": [[KEY_5, 0]], "group": "hotbar"},
	{"id": "hotbar_6", "mode": "player", "keys": [[KEY_6, 0]], "group": "hotbar"},
	{"id": "hotbar_7", "mode": "player", "keys": [[KEY_7, 0]], "group": "hotbar"},
	{"id": "hotbar_8", "mode": "player", "keys": [[KEY_8, 0]], "group": "hotbar"},
	{"id": "hotbar_9", "mode": "player", "keys": [[KEY_9, 0]], "group": "hotbar"},
	{"id": "hotbar_0", "mode": "player", "keys": [[KEY_0, 0]], "group": "hotbar"},
	{"id": "end_turn", "mode": "player", "keys": [[KEY_ENTER, 0], [KEY_KP_ENTER, 0]], "label": "end your turn"},
	{"id": "reset_turn", "mode": "player", "keys": [[KEY_BACKSPACE, M_SHIFT]], "label": "reset your turn"},
	{"id": "return_gm", "mode": "player", "keys": [[KEY_F4, 0]], "label": "back to the GM view (when the GM plays a character)"},
]

# Mouse buttons: shown in the help, not rebindable (as in Foundry).
const MOUSE := {
	"gm_scene": ["Left click / drag: use the tool   Right click: remove",
		"Middle drag: turn and tilt the camera   Wheel: zoom",
		"Shift+wheel: resize the object (Objects)"],
	"gm_play": ["Right drag (or middle drag): turn and tilt the camera   Wheel: zoom",
		"Click an enemy: select   Drag on the ground: box select",
		"Click a player: pick (for Play as)   Drag an enemy: put it somewhere",
		"Right click the ground: move there   Right click a player: attack"],
	"player": ["Mouse: look around",
		"Click an enemy: attack (aim with the centre mark)"],
}

static var _done := false


# Registers every action in the InputMap: the player's keys from keys.cfg where
# given, else the defaults above. Safe to call more than once.
static func setup() -> void:
	if _done:
		return
	_done = true
	var cfg := ConfigFile.new()
	var have := FileAccess.file_exists(KEYS_FILE) and cfg.load(KEYS_FILE) == OK
	for a in ACTIONS:
		var id: String = a["id"]
		var keys: Array = a["keys"]
		if have and cfg.has_section_key("keys", id):
			var own := []
			var v = cfg.get_value("keys", id, [])
			if v is Array:
				for s in v:
					var k := _parse(str(s))
					if k.is_empty():
						push_warning("keys.cfg: can't read key '%s' for %s" % [str(s), id])
					else:
						own.append(k)
			if not own.is_empty():
				keys = own
		if InputMap.has_action(id):
			InputMap.erase_action(id)
		InputMap.add_action(id)
		for k in keys:
			InputMap.action_add_event(id, _event(int(k[0]), int(k[1])))


# The single typing guard: true while a text field (LineEdit, TextEdit, SpinBox
# or the line edit inside a SpinBox) has keyboard focus. Then no hotkey fires.
static func is_typing(from: Node) -> bool:
	var vp := from.get_viewport()
	if vp == null:
		return false
	var f := vp.gui_get_focus_owner()
	return f is LineEdit or f is TextEdit or f is SpinBox


# The keys of one action as text, e.g. "Ctrl+Shift+G" or "Delete/Backspace".
static func key_text(id: String) -> String:
	if not InputMap.has_action(id):
		return "?"
	var parts := PackedStringArray()
	for e in InputMap.action_get_events(id):
		if e is InputEventKey:
			parts.append(_key_name(e))
	return "/".join(parts) if not parts.is_empty() else "(none)"


# Every key of a mode, one line each ("F1: help ..."), then its mouse buttons.
# mode: "player", "gm_scene" or "gm_play" (global and both-mode GM keys included).
static func help_text(mode: String) -> String:
	var out := PackedStringArray()
	var done := {}
	for a in ACTIONS:
		if not _in_mode(a, mode):
			continue
		var g: String = a.get("group", "")
		if g == "":
			out.append(key_text(a["id"]) + ": " + _label(a, mode))
			continue
		if done.has(g):
			continue
		done[g] = true
		var members: Array = ACTIONS.filter(func(b): return b.get("group", "") == g)
		var parts := PackedStringArray()
		for b in members:
			parts.append(key_text(b["id"]))
		var keys: String = (parts[0] + "-" + parts[parts.size() - 1]) if a.get("span", false) else ", ".join(parts)
		out.append(keys + ": " + _label(a, mode))
	for line in MOUSE.get(mode, []):
		out.append(line)
	out.append("Keys do nothing while you type in a box." + ("  Hover a button to see what it does." if mode.begins_with("gm") else ""))
	return "\n".join(out)


static func _in_mode(a: Dictionary, mode: String) -> bool:
	var m: String = a["mode"]
	return m == "global" or m == mode or (m == "gm" and mode.begins_with("gm_"))


static func _label(a: Dictionary, mode: String) -> String:
	var labels: Dictionary = a.get("labels", {})
	return str(labels.get(mode, a.get("label", a["id"])))


static func _event(pk: int, mods: int) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = pk as Key
	e.shift_pressed = (mods & M_SHIFT) != 0
	e.alt_pressed = (mods & M_ALT) != 0
	if (mods & M_CTRL) != 0:
		e.command_or_control_autoremap = true  # Ctrl, or Cmd on macOS
	return e


static func _key_name(e: InputEventKey) -> String:
	var parts := PackedStringArray()
	if e.meta_pressed:
		parts.append("Cmd")
	elif e.ctrl_pressed:
		parts.append("Ctrl")
	if e.shift_pressed:
		parts.append("Shift")
	if e.alt_pressed:
		parts.append("Alt")
	parts.append(OS.get_keycode_string(e.physical_keycode))
	return "+".join(parts)


# "Ctrl+Shift+G" -> [KEY_G, M_CTRL | M_SHIFT]; [] if it can't be read.
static func _parse(s: String) -> Array:
	var bits := s.split("+")
	var mods := 0
	for i in bits.size() - 1:
		match bits[i].strip_edges().to_lower():
			"ctrl", "cmd", "command":
				mods |= M_CTRL
			"shift":
				mods |= M_SHIFT
			"alt", "option":
				mods |= M_ALT
			_:
				return []
	var k := OS.find_keycode_from_string(bits[bits.size() - 1].strip_edges())
	if k == KEY_NONE:
		return []
	return [k, mods]
