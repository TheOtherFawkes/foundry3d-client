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
# "player". Most keys match the label the user sees in their keyboard layout
# (Ctrl+Z is the key labelled Z on QWERTY, QWERTZ and AZERTY alike). Actions
# marked "pos" match by the key's place instead (WASD, arrows, hotbar digits, E),
# and their names in every key list are the user's own labels for those places.
# Mouse buttons are listed in MOUSE for the help text only; they can't be rebound.
#
# user://keys.cfg (Settings > Controls writes it, job J2), section [keys], one
# entry per action id, each key as modifiers and a key name joined by "+", with
# key names as OS.get_keycode_string() gives them ("Kp Enter", "Backspace", "F1"):
#   [keys]
#   undo=["Ctrl+Z"]
#   redo=["Ctrl+Y", "Ctrl+Shift+Z"]
# "Ctrl" means Cmd on macOS. A key that can't be read is skipped with a warning;
# an action whose keys can't be read keeps its defaults, and an empty list []
# means the player cleared every key of that action. For "pos" actions the key
# name is the key's place on a US QWERTY keyboard, whatever it is labelled.
# Settings > Controls writes only the actions whose keys differ from the defaults.

const KEYS_FILE := "user://keys.cfg"
const M_SHIFT := 1
const M_CTRL := 2
const M_ALT := 4
# Headings of the key list in Settings > Controls, one per mode.
const MODE_NAMES := {"global": "Everyone", "gm": "GM, both modes", "gm_scene": "GM, Scene mode",
	"gm_play": "GM, Play mode", "player": "Player (and the GM in Play as)"}

# "group": rows with the same group show as one line (keys joined, first row's
# label). "span": that line shows only the first and last key ("1-0").
# "labels": a different label per mode. "pos": true matches the key by its
# place on the keyboard; without it, by the label in the user's layout.
# "name": the action's own name in Settings > Controls (else its label).
static var ACTIONS := [
	{"id": "help", "mode": "global", "keys": [[KEY_F1, 0]], "label": "help: the keys for this mode"},
	{"id": "submit_text", "mode": "global", "keys": [[KEY_ENTER, M_CTRL], [KEY_KP_ENTER, M_CTRL]], "label": "in a box of several lines: its panel's main button (Enter adds a line)"},
	{"id": "cancel", "mode": "global", "keys": [[KEY_ESCAPE, 0]], "label": "cancel or close, one step at a time",
		"labels": {"gm_scene": "cancel, then back to Select, then deselect, then close a menu",
			"gm_play": "cancel, then back to Select, then deselect, then close a menu",
			"player": "close the top window, then clear your target, then the Game menu"}},
	{"id": "ping", "mode": "global", "keys": [[KEY_B, 0]], "label": "ping: show everybody in the scene the spot you point at"},
	{"id": "measure", "mode": "global", "keys": [[KEY_U, 0]], "label": "measure distances (again: done)"},
	{"id": "quality", "mode": "global", "keys": [[KEY_F2, 0]], "label": "graphics quality (low, medium, high)"},
	{"id": "mode_switch", "mode": "gm", "keys": [[KEY_TAB, 0]], "label": "Scene / Play mode"},
	{"id": "pan_forward", "mode": "gm", "pos": true, "keys": [[KEY_W, 0], [KEY_UP, 0]], "group": "pan", "label": "move the camera", "name": "camera forward"},
	{"id": "pan_back", "mode": "gm", "pos": true, "keys": [[KEY_S, 0], [KEY_DOWN, 0]], "group": "pan", "name": "camera back"},
	{"id": "pan_left", "mode": "gm", "pos": true, "keys": [[KEY_A, 0], [KEY_LEFT, 0]], "group": "pan", "name": "camera left"},
	{"id": "pan_right", "mode": "gm", "pos": true, "keys": [[KEY_D, 0], [KEY_RIGHT, 0]], "group": "pan", "name": "camera right"},
	{"id": "pan_fast", "mode": "gm", "keys": [[KEY_SHIFT, 0]], "label": "(hold) move the camera faster"},
	{"id": "cam_turn_left", "mode": "gm", "pos": true, "keys": [[KEY_Q, 0]], "group": "cam_turn", "label": "turn the camera 45°", "name": "turn camera left"},
	{"id": "cam_turn_right", "mode": "gm", "pos": true, "keys": [[KEY_E, 0]], "group": "cam_turn", "name": "turn camera right"},
	{"id": "frame_selection", "mode": "gm", "keys": [[KEY_F, 0]], "label": "frame the selection, or all that is built if nothing is picked"},
	{"id": "find_players", "mode": "gm", "keys": [[KEY_P, 0]], "label": "go to the players"},
	{"id": "show_built", "mode": "gm", "keys": [[KEY_HOME, M_SHIFT]], "label": "go to what is built"},
	{"id": "view_reset", "mode": "gm", "keys": [[KEY_HOME, 0]], "label": "reset the view (angle and zoom)"},
	{"id": "select_add", "mode": "gm", "keys": [[KEY_SHIFT, 0]], "label": "(hold) a click adds to the selection"},
	{"id": "delete", "mode": "gm", "keys": [[KEY_DELETE, 0], [KEY_BACKSPACE, 0]], "label": "remove the selection"},
	{"id": "rotate", "mode": "gm", "keys": [[KEY_R, 0]], "group": "rotate", "name": "turn", "label": "turn 90° / back",
		"labels": {"gm_scene": "turn 90° / back (Select: the picked things; Objects, Effects, Stickers: the next one)",
			"gm_play": "turn 90° / back (the selected enemy and new ones)"}},
	{"id": "rotate_back", "mode": "gm", "keys": [[KEY_R, M_SHIFT]], "group": "rotate", "name": "turn back"},
	{"id": "select_all", "mode": "gm", "keys": [[KEY_A, M_CTRL]], "label": "select all on this build level",
		"labels": {"gm_play": "select every enemy on this level"}},
	{"id": "duplicate", "mode": "gm", "keys": [[KEY_D, M_CTRL]], "label": "duplicate the selection",
		"labels": {"gm_scene": "duplicate the selection (one square over)", "gm_play": "duplicate the selected enemy"}},
	{"id": "scene_new", "mode": "gm", "keys": [[KEY_N, M_CTRL]], "label": "new scene"},
	{"id": "scene_open", "mode": "gm", "keys": [[KEY_O, M_CTRL]], "label": "open a saved scene"},
	{"id": "scene_save", "mode": "gm", "keys": [[KEY_S, M_CTRL]], "label": "save the scene"},
	{"id": "scene_save_as", "mode": "gm", "keys": [[KEY_S, M_CTRL | M_SHIFT]], "label": "save the scene under a new name"},
	{"id": "copy", "mode": "gm_scene", "keys": [[KEY_C, M_CTRL]], "label": "copy the selection"},
	{"id": "paste", "mode": "gm_scene", "keys": [[KEY_V, M_CTRL]], "label": "paste at the mouse (on the build level)"},
	{"id": "undo", "mode": "gm_scene", "keys": [[KEY_Z, M_CTRL]], "label": "undo"},
	{"id": "redo", "mode": "gm_scene", "keys": [[KEY_Y, M_CTRL], [KEY_Z, M_CTRL | M_SHIFT]], "label": "redo"},
	{"id": "group", "mode": "gm_scene", "keys": [[KEY_G, M_CTRL]], "label": "lock the picked things together"},
	{"id": "ungroup", "mode": "gm_scene", "keys": [[KEY_G, M_CTRL | M_SHIFT]], "label": "unlock them"},
	{"id": "finish_shape", "mode": "gm_scene", "keys": [[KEY_ENTER, 0], [KEY_KP_ENTER, 0]], "label": "close the room outline"},
	{"id": "free_place", "mode": "gm_scene", "keys": [[KEY_G, 0]], "label": "Objects and Select: Free place on / off (else lock to the surface)"},
	{"id": "gizmo_space", "mode": "gm_scene", "keys": [[KEY_T, 0]], "label": "Select: gizmo on the object's own axes / the world's"},
	{"id": "place_down", "mode": "gm_scene", "keys": [[KEY_BRACKETLEFT, 0]], "group": "place_h", "label": "Objects: lower / raise (Free place)", "name": "lower the object"},
	{"id": "place_up", "mode": "gm_scene", "keys": [[KEY_BRACKETRIGHT, 0]], "group": "place_h", "name": "raise the object"},
	{"id": "cursor_select", "mode": "gm_scene", "pos": true, "keys": [[KEY_1, 0]], "group": "cursor", "label": "tools: Select / the last placing tool / Surfaces", "name": "Select tool"},
	{"id": "cursor_place", "mode": "gm_scene", "pos": true, "keys": [[KEY_2, 0]], "group": "cursor", "name": "the last placing tool"},
	{"id": "cursor_paint", "mode": "gm_scene", "pos": true, "keys": [[KEY_3, 0]], "group": "cursor", "name": "Surfaces tool"},
	{"id": "level_up", "mode": "gm_scene", "keys": [[KEY_PAGEUP, 0]], "group": "level", "label": "build one storey up / down", "name": "build level up"},
	{"id": "level_down", "mode": "gm_scene", "keys": [[KEY_PAGEDOWN, 0]], "group": "level", "name": "build level down"},
	{"id": "sel_level_up", "mode": "gm_scene", "keys": [[KEY_PAGEUP, M_SHIFT]], "group": "sel_level", "label": "Select: the picked things one storey up / down", "name": "picked things up a storey"},
	{"id": "sel_level_down", "mode": "gm_scene", "keys": [[KEY_PAGEDOWN, M_SHIFT]], "group": "sel_level", "name": "picked things down a storey"},
	{"id": "no_snap", "mode": "gm_scene", "keys": [[KEY_ALT, 0]], "label": "(hold) no snapping (room corners, walls, stairs, objects, moving, the gizmo)"},
	{"id": "paint_room", "mode": "gm_scene", "keys": [[KEY_CTRL, 0]], "label": "(hold) Paint the whole room"},
	{"id": "turn_toggle", "mode": "gm_play", "keys": [[KEY_T, 0]], "label": "turn-based on/off"},
	{"id": "turn_next", "mode": "gm_play", "keys": [[KEY_N, 0]], "label": "next turn"},
	{"id": "move_forward", "mode": "player", "pos": true, "keys": [[KEY_W, 0], [KEY_UP, 0]], "group": "walk", "label": "walk forward / back", "name": "walk forward"},
	{"id": "move_back", "mode": "player", "pos": true, "keys": [[KEY_S, 0], [KEY_DOWN, 0]], "group": "walk", "name": "walk back"},
	{"id": "strafe_left", "mode": "player", "pos": true, "keys": [[KEY_A, 0]], "group": "strafe", "label": "step sideways", "name": "step left"},
	{"id": "strafe_right", "mode": "player", "pos": true, "keys": [[KEY_D, 0]], "group": "strafe", "name": "step right"},
	{"id": "run", "mode": "player", "keys": [[KEY_SHIFT, 0]], "label": "(hold) run"},
	{"id": "turn_left", "mode": "player", "pos": true, "keys": [[KEY_LEFT, 0]], "group": "turn", "label": "turn", "name": "turn left"},
	{"id": "turn_right", "mode": "player", "pos": true, "keys": [[KEY_RIGHT, 0]], "group": "turn", "name": "turn right"},
	{"id": "free_mouse", "mode": "player", "keys": [[KEY_TAB, 0]], "label": "free the mouse for buttons (again: look around)"},
	{"id": "sheet", "mode": "player", "keys": [[KEY_C, 0]], "label": "character sheet"},
	{"id": "look", "mode": "player", "keys": [[KEY_V, 0]], "label": "change your look"},
	{"id": "macros", "mode": "player", "keys": [[KEY_M, 0]], "label": "macros"},
	{"id": "use", "mode": "player", "pos": true, "keys": [[KEY_E, 0]], "label": "use or open what is near"},
	{"id": "cargo", "mode": "player", "keys": [[KEY_I, 0]], "label": "what the cart or animal beside you carries, and who pulls it"},
	{"id": "roll_log", "mode": "player", "keys": [[KEY_T, 0]], "label": "chat and dice: write, roll, and read every roll so far"},
	{"id": "handouts", "mode": "player", "keys": [[KEY_N, 0]], "label": "handouts: what the GM has shown you"},
	{"id": "animate", "mode": "player", "keys": [[KEY_Q, 0]], "label": "animations: wave, bow, sit, dance ..."},
	{"id": "torch", "mode": "player", "keys": [[KEY_L, 0]], "label": "take your torch or put it away"},
	{"id": "place", "mode": "player", "keys": [[KEY_P, 0]], "label": "put your torch down somewhere, or move the item of yours that you look at"},
	{"id": "set_off", "mode": "player", "keys": [[KEY_O, 0]], "label": "on a travel scene, if the GM lets players: the party sets off"},
	{"id": "next_character", "mode": "player", "keys": [[KEY_X, 0]], "group": "party", "label": "your next / previous character (in a fight: the one whose turn it is)", "name": "next character"},
	{"id": "previous_character", "mode": "player", "keys": [[KEY_X, M_SHIFT]], "group": "party", "name": "previous character"},
	{"id": "followers", "mode": "player", "keys": [[KEY_Z, 0]], "group": "followers", "label": "your followers: stay here or follow / go to where you look", "name": "followers: stay here / follow me"},
	{"id": "followers_go", "mode": "player", "keys": [[KEY_Z, M_SHIFT]], "group": "followers", "name": "followers: go to where you look"},
	{"id": "hotbar_1", "mode": "player", "pos": true, "keys": [[KEY_1, 0]], "group": "hotbar", "span": true, "label": "hotbar", "name": "hotbar slot 1"},
	{"id": "hotbar_2", "mode": "player", "pos": true, "keys": [[KEY_2, 0]], "group": "hotbar", "name": "hotbar slot 2"},
	{"id": "hotbar_3", "mode": "player", "pos": true, "keys": [[KEY_3, 0]], "group": "hotbar", "name": "hotbar slot 3"},
	{"id": "hotbar_4", "mode": "player", "pos": true, "keys": [[KEY_4, 0]], "group": "hotbar", "name": "hotbar slot 4"},
	{"id": "hotbar_5", "mode": "player", "pos": true, "keys": [[KEY_5, 0]], "group": "hotbar", "name": "hotbar slot 5"},
	{"id": "hotbar_6", "mode": "player", "pos": true, "keys": [[KEY_6, 0]], "group": "hotbar", "name": "hotbar slot 6"},
	{"id": "hotbar_7", "mode": "player", "pos": true, "keys": [[KEY_7, 0]], "group": "hotbar", "name": "hotbar slot 7"},
	{"id": "hotbar_8", "mode": "player", "pos": true, "keys": [[KEY_8, 0]], "group": "hotbar", "name": "hotbar slot 8"},
	{"id": "hotbar_9", "mode": "player", "pos": true, "keys": [[KEY_9, 0]], "group": "hotbar", "name": "hotbar slot 9"},
	{"id": "hotbar_0", "mode": "player", "pos": true, "keys": [[KEY_0, 0]], "group": "hotbar", "name": "hotbar slot 10"},
	{"id": "prompt_1", "mode": "player", "keys": [[KEY_R, 0]], "group": "prompt", "label": "roll window: its choices (the first is the roll itself)", "name": "roll window: choice 1"},
	{"id": "prompt_2", "mode": "player", "keys": [[KEY_F, 0]], "group": "prompt", "name": "roll window: choice 2"},
	{"id": "prompt_3", "mode": "player", "keys": [[KEY_G, 0]], "group": "prompt", "name": "roll window: choice 3"},
	{"id": "prompt_4", "mode": "player", "keys": [[KEY_H, 0]], "group": "prompt", "name": "roll window: choice 4"},
	{"id": "prompt_5", "mode": "player", "keys": [[KEY_J, 0]], "group": "prompt", "name": "roll window: choice 5"},
	{"id": "prompt_6", "mode": "player", "keys": [[KEY_K, 0]], "group": "prompt", "name": "roll window: choice 6"},
	{"id": "end_turn", "mode": "player", "keys": [[KEY_ENTER, 0], [KEY_KP_ENTER, 0]], "label": "end your turn"},
	{"id": "next_speed", "mode": "player", "keys": [[KEY_Y, 0]], "label": "in a fight: move another way (walk, fly), if your game system has several"},
	{"id": "reset_turn", "mode": "player", "keys": [[KEY_BACKSPACE, M_SHIFT]], "label": "reset your turn"},
	{"id": "return_gm", "mode": "player", "keys": [[KEY_F4, 0]], "label": "back to the GM view (when the GM plays a character)"},
]

# Mouse buttons: shown in the help, not rebindable (as in Foundry).
const MOUSE := {
	"gm_scene": ["Left click / drag: use the tool (Select: the gizmo's arrows, squares and rings)   Right click: remove",
		"Middle drag: turn and tilt the camera around what is picked, else around what you clicked   Wheel: zoom toward the mouse",
		"Shift+wheel: resize the object in hand (Objects)   Ctrl+wheel: turn 15° (the object in hand; Select: picked objects, lights, sounds)"],
	"gm_play": ["Middle drag: turn and tilt the camera around what is picked, else around what you clicked   Wheel: zoom toward the mouse",
		"Click an enemy: select   Drag on the ground: box select   Hold the left button still: ping",
		"Click a player: pick (for Play as, Give to player)   Drag an enemy: put it somewhere",
		"Right click the ground: move there   Right click a player: attack"],
	"player": ["Mouse: look around   Middle click: ping",
		"Click an enemy: make it your target (aim with the centre mark), then use the sheet or hotbar",
		"Shift+click: more targets   Click on nothing: clear the target",
		"Wheel: the next thing in reach, when there are several"],
}

static var _done := false
static var _listeners: Array = []   # Callables run by notify_changed()
static var _layout_ms := 0          # poll_layout(): when the layout was last checked
static var _layout_sig := ""        # poll_layout(): the position keys' labels then
static var modal_open := false      # a window that takes every key is open (Settings)
static var _bound: Array = []       # [object, property, template] kept up to date by notify_changed()


# Registers every action in the InputMap: the player's keys from keys.cfg where
# given, else the defaults above. Safe to call more than once.
static func setup() -> void:
	if _done:
		return
	_done = true
	var cfg := ConfigFile.new()
	var have := FileAccess.file_exists(KEYS_FILE) and cfg.load(KEYS_FILE) == OK
	if have and cfg.has_section("keys"):
		for id in cfg.get_section_keys("keys"):
			if id.begins_with("hotbar_"):
				_add_hotbar(id.trim_prefix("hotbar_").to_int())  # keys given to slots beyond the first ten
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
			if not own.is_empty() or (v is Array and (v as Array).is_empty()):
				keys = own  # [] in the file: the player cleared every key of this action
		if InputMap.has_action(id):
			InputMap.erase_action(id)
		InputMap.add_action(id)
		for k in keys:
			InputMap.action_add_event(id, _event(int(k[0]), int(k[1]), bool(a.get("pos", false))))


# The action of a hotkey slot (0 = the first). Slots beyond the first ten are
# added when the player has that many (hotbar.gd); they start without a key.
static func hotbar_id(i: int) -> String:
	return "hotbar_%d" % ((i + 1) % 10 if i < 10 else i + 1)


static func ensure_hotbar(count: int) -> void:
	for n in range(11, count + 1):
		if _add_hotbar(n) and _done:
			_apply_keys("hotbar_%d" % n, [])


static func _add_hotbar(n: int) -> bool:
	var id := "hotbar_%d" % n
	if n < 11 or not _find(id).is_empty():
		return false
	var at := ACTIONS.find(_find("prompt_1"))
	while str(ACTIONS[at - 1]["id"]).trim_prefix("hotbar_").to_int() > n:
		at -= 1
	ACTIONS.insert(at, {"id": id, "mode": "player", "pos": true, "keys": [], "label": "hotbar slot %d" % n})
	return true


# The single typing guard: true while a text field (LineEdit, TextEdit, SpinBox
# or the line edit inside a SpinBox) has keyboard focus, or while a window that
# takes every key is open (modal_open: Settings). Then no hotkey fires.
static func is_typing(from: Node) -> bool:
	if modal_open:
		return true
	var vp := from.get_viewport()
	if vp == null:
		return false
	if _text_focused(vp):
		return true
	# A dialog (Save as, Open, ...) is a Window with its own focus: check every
	# open window embedded in the main one as well.
	return from.is_inside_tree() and _text_focused(from.get_tree().root)


# A field one is done typing in (Enter, Esc) gives the keyboard back. Godot leaves it with the
# focus, and then no hotkey worked any more, Esc neither, until the map was clicked.
static func let_go_when_done(c: Control) -> void:
	if not c is LineEdit or c.has_meta("lets_go"):
		return
	c.set_meta("lets_go", true)
	(c as LineEdit).editing_toggled.connect(func(on: bool):
		if not on:
			(func():
				if is_instance_valid(c) and c.has_focus() and not (c as LineEdit).is_editing():
					c.release_focus()).call_deferred())


# True if a text field has focus in vp or in a visible window embedded in it.
static func _text_focused(vp: Viewport) -> bool:
	var f := vp.gui_get_focus_owner()
	if f is LineEdit or f is TextEdit or f is SpinBox:
		return true
	for w in vp.get_embedded_subwindows():
		if w.visible and _text_focused(w):
			return true
	return false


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
			if str(a["id"]).begins_with("hotbar_") and InputMap.action_get_events(a["id"]).is_empty():
				continue  # one of many slots, without a key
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
	out.append("No key does anything but write while you type in a box." + ("  Hover a button to see what it does." if mode.begins_with("gm") else ""))
	return "\n".join(out)


static func _in_mode(a: Dictionary, mode: String) -> bool:
	var m: String = a["mode"]
	return m == "global" or m == mode or (m == "gm" and mode.begins_with("gm_"))


static func _label(a: Dictionary, mode: String) -> String:
	var labels: Dictionary = a.get("labels", {})
	return str(labels.get(mode, a.get("label", a["id"])))


static func _event(k: int, mods: int, pos: bool) -> InputEventKey:
	var e := InputEventKey.new()
	if pos:
		e.physical_keycode = k as Key  # its place on the keyboard (WASD, digits)
	else:
		e.keycode = k as Key  # the key labelled so in the user's layout (Ctrl+Z on QWERTZ too)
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
	parts.append(_key_label(e))
	return "+".join(parts)


# A label key by its own name; a position key by the label it has in the user's
# keyboard layout (AZERTY: "Z" for the place of W).
static func _key_label(e: InputEventKey) -> String:
	if e.physical_keycode == KEY_NONE:
		return OS.get_keycode_string(e.keycode)
	var s := ""
	var lab := DisplayServer.keyboard_get_label_from_physical(e.physical_keycode)
	if lab != KEY_NONE:
		s = OS.get_keycode_string(lab)
	if s == "":
		s = OS.get_keycode_string(e.physical_keycode)
	return s.to_upper() if s.length() == 1 else s


# Owners of texts that name keys (Keys panels, buttons, tooltips) register here;
# notify_changed() runs them after a rebinding or a keyboard layout change.
static func on_changed(cb: Callable) -> void:
	_listeners.append(cb)


static func notify_changed() -> void:
	for b in _bound:
		if is_instance_valid(b[0]):
			(b[0] as Object).set(b[1], fmt(b[2]))
	for cb in _listeners:
		if (cb as Callable).is_valid():
			(cb as Callable).call()


# A text with "{action id}" placeholders, each replaced by that action's keys as
# the user sees them: fmt("Undo ({undo})") -> "Undo (Ctrl+Z)". Texts that name a
# key are built this way, never typed in (docs/ui-rules.md rule 6).
static func fmt(template: String) -> String:
	var s := template
	for a in ACTIONS:
		var tag := "{" + str(a["id"]) + "}"
		if s.contains(tag):
			s = s.replace(tag, key_text(a["id"]))
	return s


# Sets object.property to fmt(template) now and again after every rebinding or
# keyboard layout change (for labels, titles and tooltips built once).
static func bind_text(obj: Object, prop: String, template: String) -> void:
	obj.set(prop, fmt(template))
	_bound.append([obj, prop, template])


# Called every frame by main. Once a second it reads the labels of the position
# keys; if the keyboard layout changed them, every key text is redrawn.
static func poll_layout() -> void:
	var now := Time.get_ticks_msec()
	if now - _layout_ms < 1000:
		return
	_layout_ms = now
	var sig := PackedStringArray()
	for a in ACTIONS:
		if a.get("pos", false):
			for k in a["keys"]:
				sig.append(str(DisplayServer.keyboard_get_label_from_physical(int(k[0]) as Key)))
	var s := ",".join(sig)
	if _layout_sig != "" and s != _layout_sig:
		notify_changed()
	_layout_sig = s


# ---------------- Rebinding (Settings > Controls) ----------------

# Every action id, in the order of ACTIONS (grouped by mode).
static func action_ids() -> Array:
	var out := []
	for a in ACTIONS:
		out.append(a["id"])
	return out


static func _find(id: String) -> Dictionary:
	for a in ACTIONS:
		if a["id"] == id:
			return a
	return {}


static func mode_of(id: String) -> String:
	return str(_find(id).get("mode", ""))


static func is_pos(id: String) -> bool:
	return bool(_find(id).get("pos", false))


# The action's name in the key list: its "name", else its label, capitalised.
static func display_name(id: String) -> String:
	var a := _find(id)
	var s := str(a.get("name", a.get("label", id)))
	return s.left(1).to_upper() + s.substr(1)


static func default_keys(id: String) -> Array:
	return (_find(id).get("keys", []) as Array).duplicate(true)


# The action's keys now, as [[key, modifiers], ...] (key: place for "pos" actions).
static func keys_of(id: String) -> Array:
	var out := []
	if not InputMap.has_action(id):
		return out
	var pos := is_pos(id)
	for e in InputMap.action_get_events(id):
		if e is InputEventKey:
			var k: int = e.physical_keycode if pos else e.keycode
			var m := 0
			if e.shift_pressed:
				m |= M_SHIFT
			if e.alt_pressed:
				m |= M_ALT
			if e.ctrl_pressed or e.meta_pressed or e.command_or_control_autoremap:
				m |= M_CTRL
			out.append([k, m])
	return out


# One key as the user sees it, e.g. "Ctrl+Z" or, for a "pos" key, its own label.
static func key_name(k: int, mods: int, pos: bool) -> String:
	return _key_name(_event(k, mods, pos))


# Gives an action new keys: into the InputMap, saved to keys.cfg, every key text redrawn.
static func set_keys(id: String, keys: Array) -> void:
	if _find(id).is_empty():
		return
	_apply_keys(id, keys)
	_save()
	notify_changed()


# Every action back to its default keys.
# The event without the Shift, Ctrl or Alt that is held for this action, so that other keys still do their own thing.
static func without(event: InputEvent, id: String) -> InputEvent:
	var held := keys_of(id).map(func(k): return k[0])
	var out := event
	for m in [[KEY_SHIFT, "shift_pressed"], [KEY_CTRL, "ctrl_pressed"], [KEY_ALT, "alt_pressed"]]:
		if m[0] in held and event is InputEventWithModifiers and event.get(m[1]):
			if out == event:
				out = event.duplicate()
			out.set(m[1], false)
	return out


static func reset_all() -> void:
	for a in ACTIONS:
		_apply_keys(a["id"], a["keys"])
	_save()
	notify_changed()


static func _apply_keys(id: String, keys: Array) -> void:
	if InputMap.has_action(id):
		InputMap.erase_action(id)
	InputMap.add_action(id)
	var pos := is_pos(id)
	for k in keys:
		InputMap.action_add_event(id, _event(int(k[0]), int(k[1]), pos))


# Names of the other actions that share one of this action's keys while both
# can fire (overlapping modes). Hold keys on their own (Shift, Ctrl, Alt) are
# meant to be shared, so they don't count. Warn only, as in Foundry.
static func conflicts(id: String) -> PackedStringArray:
	var out := PackedStringArray()
	var mine := _logical(id)
	if mine.is_empty():
		return out
	var m := mode_of(id)
	for a in ACTIONS:
		var other: String = a["id"]
		if other == id or not _modes_overlap(m, str(a["mode"])):
			continue
		var theirs := _logical(other)
		for key in mine:
			if theirs.has(key) and not [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META].has(int(mine[key])):
				out.append(display_name(other))
				break
	return out


# The action's keys as "key:modifiers" -> key, with "pos" keys turned into the
# key they are in the user's layout, so both kinds compare.
static func _logical(id: String) -> Dictionary:
	var out := {}
	var pos := is_pos(id)
	for k in keys_of(id):
		var c := int(k[0])
		if pos:
			c = int(DisplayServer.keyboard_get_keycode_from_physical(c as Key))
		out["%d:%d" % [c, int(k[1])]] = c
	return out


static func _modes_overlap(a: String, b: String) -> bool:
	if a == b or a == "global" or b == "global":
		return true
	return (a == "gm" and b.begins_with("gm")) or (b == "gm" and a.begins_with("gm"))


# Writes keys.cfg: only the actions whose keys differ from the defaults.
static func _save() -> void:
	var cfg := ConfigFile.new()
	for a in ACTIONS:
		var id: String = a["id"]
		var now := keys_of(id)
		if now == a["keys"]:
			continue
		var list := []
		for k in now:
			list.append(_key_string(int(k[0]), int(k[1])))
		cfg.set_value("keys", id, list)
	if cfg.save(KEYS_FILE) != OK:
		push_warning("Could not save " + KEYS_FILE)


# [KEY_G, M_CTRL | M_SHIFT] -> "Ctrl+Shift+G" (the format _parse reads).
static func _key_string(k: int, mods: int) -> String:
	var parts := PackedStringArray()
	if mods & M_CTRL:
		parts.append("Ctrl")
	if mods & M_SHIFT:
		parts.append("Shift")
	if mods & M_ALT:
		parts.append("Alt")
	parts.append(OS.get_keycode_string(k as Key))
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
