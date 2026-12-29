extends CanvasLayer
# The Settings screen (job J2, docs/standards-audit.md; docs/ui-rules.md): tabs
# Graphics, Controls and Interface. The values are saved on this computer in
# user://settings.cfg, section [settings]; the keys themselves are saved in
# user://keys.cfg (input_actions.gd). A change takes effect at once; the file is
# written when the window closes (or the game quits). While the window is open
# no hotkey fires (InputActions.modal_open, checked by is_typing) and Esc closes it.
# Controls also lists every key action: click a key to change it, right-click to
# clear it (input_actions.gd saves keys.cfg and redraws every key text).
#
# The Game menu (player, and the GM in Play as; docs/ui-rules.md rule 6): Esc
# with nothing else open. Resume, Settings, Keys, Return to GM (Play as only),
# Leave game (asks first). It frees the mouse while open; Esc means Resume, and
# Esc in Settings opened from it goes back to it. main.gd sets the menu_* Callables.
#
# Owners read values with value(key) and hear about changes through changed(key):
#   quality     0 low, 1 medium, 2 high (main.gd: lights and shadows, model texture size 512 / 1024 / 2048; F2 cycles)
#   download    0 small, 1 normal, 2 large: pictures downloaded from Foundry (asset_cache.gd SIDES)
#   fullscreen  true: fullscreen, false: a window (applied here)
#   fov         first-person field of view in degrees (main.gd; the GM view keeps its own)
#   mouse_sens  mouse-look speed, times the normal speed (main.gd)
#   invert_y    true: moving the mouse up looks down (main.gd)
#   gm_pan_speed     GM camera: movement-key pan speed, times the normal speed (dm_mode.gd)
#   gm_orbit_speed   GM camera: middle-drag turn speed, times the normal speed (dm_mode.gd)
#   gm_invert_orbit  true: dragging up tilts the GM camera the other way (dm_mode.gd)
#   ui_scale    size of all text and panels, 1.0 = normal (applied here)
#   show_fx_icons  GM: markers on free lights and sounds (main.gd; also on the GM's bottom line)
#   show_gm_weather  GM: fog, rain and snow in the view from above (scene_fog.gd, scene_weather.gd; also on the
#               GM's bottom line). It was called show_gm_fog.
#   show_gm_grid  GM: the grid at the build height (build_grid.gd; only on the GM's bottom line and View menu)
#   show_gm_names  GM: names above characters and creatures (main.gd; only on the GM's bottom line and View menu)
#   reach_ring, reach_ring_width, reach_ring_color   the ring on the ground that shows how far
#               one's weapon reaches: on or off, how wide its line is (cm), its colour (main.gd)
#   vol_master, vol_music, vol_ambient, vol_effects   0-100 %: the master bus, music,
#               ambience (with the scene's placed sounds) and trigger sounds (applied here; buses: sounds.gd;
#               how they go together with the GM's: volumes.gd)
#   send_logs   the log goes to the GM when something breaks and when the game closes (log_sender.gd; also on the start screen)

# Gameplay (only for the GM in a world): the rules for everybody, such as whether players may make a new character
# while they play one. They aren't on this computer but in Foundry (rules-bot/new_characters.js); a change
# goes out at once and comes back as the message "gameplay" (set_gameplay).

signal changed(key: String)

const InputActions := preload("res://input_actions.gd")
const Textures := preload("res://textures.gd")
const Sounds := preload("res://sounds.gd")
const Volumes := preload("res://volumes.gd")
const Models := preload("res://models.gd")
const DebugLog := preload("res://debug_log.gd")
const FILE := "user://settings.cfg"
const SEND_LOGS := "Send error logs to the GM"
const SEND_LOGS_TIP := "When something breaks, the last lines of this game's log go to the GM through Foundry, and the whole log when you close the game. It says what the game did and what went wrong; server addresses, log-in names and passwords are left out. Without the tick nothing is sent."
const QUALITY_NAMES := ["Low (weak PCs)", "Medium", "High"]
const DOWNLOAD_NAMES := ["Small (512 pixels)", "Normal (1024 pixels)", "Large (2048 pixels)"]
const UI_SCALES := [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
const FOV_RANGE := [1.0, 179.0]  # the engine needs less than 180, so 179 is the most it allows
const SENS_RANGE := [0.25, 3.0]
const GM_SPEED_RANGE := [0.25, 3.0]
const RING_WIDTHS := [1.0, 50.0]  # cm
# The settings each tab's "Reset this tab" puts back, in tab order.
const TAB_KEYS := [["quality", "download", "fullscreen", "fov"], ["vol_master", "vol_music", "vol_ambient", "vol_effects"],
	["mouse_sens", "invert_y", "gm_pan_speed", "gm_orbit_speed", "gm_invert_orbit"], ["ui_scale", "reach_ring", "reach_ring_width", "reach_ring_color", "show_fx_icons", "show_gm_weather", "show_gm_grid", "show_gm_names"], [], ["send_logs"]]
# Every window a player can open, as the Game menu lists them: [id, name, its key's action, tooltip].
# A new window needs its line here, and what opens it in main.gd _toggle_window.
const WINDOWS := [
	["sheet", "Character", "sheet", "Your character: hit points, items, abilities and story."],
	["look", "Look", "look", "How your character looks."],
	["roll_log", "Chat and dice", "roll_log", "Write, whisper, roll dice, and read every roll so far."],
	["handouts", "Handouts", "handouts", "What the GM has shown you."],
	["animate", "Animations", "animate", "Wave, bow, sit, dance ..."],
	["macros", "Macros", "macros", "Your own buttons: write and change them."],
	["cargo", "Cargo", "cargo", "What the cart or animal beside you carries, and who pulls it."],
	["characters", "Characters", "", "All your characters, and making a new one."],
	["help", "Keys", "help", "The keys for playing."],
	["hud", "Edit HUD", "", "Move, resize and hide the pieces of your screen, and how many hotkeys you have."],
]
const GAMEPLAY := 4              # that tab
const NEW_CHARACTER := [["ask", "Ask me each time"], ["allow", "Always allowed: the old one dies"], ["keep", "Always allowed: the old one is kept"], ["forbid", "Not allowed"]]

# "fov" is set by setup() from the camera's own field of view.
var defaults := {"quality": 1, "download": 1, "fullscreen": false, "fov": 0.0, "mouse_sens": 1.0, "invert_y": false, "ui_scale": 1.0,
	"vol_master": 100.0, "vol_music": 100.0, "vol_ambient": 100.0, "vol_effects": 100.0,
	"gm_pan_speed": 1.0, "gm_orbit_speed": 1.0, "gm_invert_orbit": false, "reach_ring": true, "reach_ring_width": 8.0, "reach_ring_color": Color(1.0, 0.3, 0.2, 0.9), "show_fx_icons": true, "show_gm_weather": true, "show_gm_grid": true, "show_gm_names": true, "send_logs": false}
var values := {}
var in_scene := {}             # the same for the scene that shows (scene_view.gd vol)
var everyone := {}             # vol_... -> 0 to 1: the GM's volumes for everyone (set_everyone)
var _dirty := false            # changed since the file was last written
var _root: ColorRect           # dims the game behind the window and takes its clicks
var _tabs: TabContainer
var _widgets := {}             # key -> [control, value label or null, label format]
var _key_box: GridContainer    # Controls: the key list
var _filter: LineEdit          # Controls: search box over the key list
var _rows := {}                # action id -> {cells, slots: [Button, Button], warn: Label, mode}
var _headings := {}            # mode -> the heading row's cells
var _capture := {}             # waiting for a key: {id, slot}; {} = not waiting
var _pending_mod: InputEventKey  # a modifier pressed while waiting (bound alone if released alone)
var _reset_button: Button
var _reset_armed := 0          # Controls: "Reset this tab" was clicked once; a second click before this time resets
var _settings_panel: PanelContainer
var _menu_panel: PanelContainer  # the Game menu
var _menu_main: VBoxContainer  # its buttons
var _menu_confirm: VBoxContainer  # "Leave the game?"
var _menu_scroll: ScrollContainer
var _menu_rows := []           # {button, key: Label, action}: the key beside each name follows Settings > Controls
var _from_menu := false        # Settings was opened from the Game menu: closing goes back there
var menu_return_gm: Callable   # set by main: back to the GM view (Play as)
var menu_leave: Callable       # set by main: leaves the game
var menu_open: Callable        # set by main: opens one of WINDOWS, by its id
var menu_can: Callable         # set by main: "" = it can be opened now, else why not
var send: Callable             # set by main: to the rules bot
var is_gm: Callable            # set by main: true for the GM, in a world
var _new_character: OptionButton
var _no_rerolls: CheckBox
var _reach: SpinBox            # how far players place items, in metres
var _picture_limit: SpinBox
var _picture_refused: Button
var _throw_far := {}           # light, medium, heavy -> SpinBox, in metres
var _throw_strong: CheckBox
var _again_box: VBoxContainer  # who may roll once more
var _switches: GridContainer   # the ticks of the game system's own rules
var menu_can_return: Callable  # set by main: true while the GM plays a character


# Called by main before add_child: the camera's own field of view (the default
# for fov) and the quality picked on the launch screen before this file existed.
func setup(fov_default: float, old_quality) -> void:
	defaults["fov"] = fov_default
	values = defaults.duplicate()
	if old_quality is int or old_quality is float:
		values["quality"] = clampi(int(old_quality), 0, 2)
	var cfg := ConfigFile.new()
	if FileAccess.file_exists(FILE) and cfg.load(FILE) == OK:
		for k in defaults:
			if cfg.has_section_key("settings", k):
				values[k] = _clean(k, cfg.get_value("settings", k))
		if not cfg.has_section_key("settings", "show_gm_weather") and cfg.has_section_key("settings", "show_gm_fog"):
			values["show_gm_weather"] = _clean("show_gm_weather", cfg.get_value("settings", "show_gm_fog"))


func _ready() -> void:
	layer = 30  # above the panels (20) and the game's windows (15, 16)
	_build()
	_apply("fullscreen")
	_apply("ui_scale")
	for k in ["vol_master", "vol_music", "vol_ambient", "vol_effects"]:
		_apply(k)
	InputActions.on_changed(_refresh_keys_list)


func value(key: String) -> Variant:
	return values.get(key, defaults.get(key))


# The GM's volumes for everyone (0 to 1), on top of what is set here, which stays as it is.
func set_everyone(master: float, music: float, ambience: float, effects: float) -> void:
	everyone = {"vol_master": master, "vol_music": music, "vol_ambient": ambience, "vol_effects": effects}
	for key in everyone:
		_apply(key)


# How loud the scene that shows is, on top of both ({"music", "ambience", "effects"}, missing = 1).
func set_scene(vol: Dictionary) -> void:
	var now := {"vol_music": vol.get("music", 1.0), "vol_ambient": vol.get("ambience", 1.0), "vol_effects": vol.get("effects", 1.0)}
	if now == in_scene:
		return
	in_scene = now
	for key in in_scene:
		_apply(key)


# Changes one setting: takes effect at once and tells the owners (changed).
func set_value(key: String, v) -> void:
	if not defaults.has(key):
		return
	v = _clean(key, v)
	if values.get(key) == v:
		return
	values[key] = v
	_dirty = true
	_apply(key)
	_show(key)
	changed.emit(key)


func save() -> void:
	var cfg := ConfigFile.new()
	for k in values:
		cfg.set_value("settings", k, values[k])
	if cfg.save(FILE) == OK:
		_dirty = false
	else:
		push_warning("Could not save " + FILE)


func open() -> void:
	get_viewport().gui_release_focus()
	_solid()
	for k in values:
		_show(k)
	_refresh_keys_list()
	var gm: bool = is_gm.is_valid() and bool(is_gm.call())
	_tabs.set_tab_hidden(GAMEPLAY, not gm)
	if gm:
		send.call({"type": "gameplay-get"})
	elif _tabs.current_tab == GAMEPLAY:
		_tabs.current_tab = 0
	_from_menu = false
	_menu_panel.visible = false
	_settings_panel.visible = true
	_root.visible = true
	InputActions.modal_open = true


# Without a player's skin (main.gd _dress_ui) the windows would be see-through.
func _solid() -> void:
	if _root.theme == null:
		_root.theme = get_window().theme


# Closes Settings: back to the Game menu if it was opened from there.
func close() -> void:
	_capture = {}
	_pending_mod = null
	_settings_panel.visible = false
	if _dirty:
		save()
	if _from_menu:
		_from_menu = false
		_menu_panel.visible = true
		return
	_root.visible = false
	InputActions.modal_open = false


func is_open() -> bool:
	return _root != null and _root.visible


func _input(event: InputEvent) -> void:
	if not is_open():
		return
	if not _capture.is_empty():
		# Waiting for a new key: every key goes to the binding, a click elsewhere stops it.
		if event is InputEventKey:
			_capture_key(event as InputEventKey)
			get_viewport().set_input_as_handled()
		elif event is InputEventMouseButton and event.pressed:
			_stop_capture()
		return
	if event.is_action_pressed("cancel"):
		_on_cancel()
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and _dirty:
		save()


# A value from the file or a control, made safe: right type, inside its range.
func _clean(k: String, v) -> Variant:
	var d = defaults[k]
	if d is bool:
		return v if v is bool else d
	if d is Color:
		return v if v is Color else d
	if not (v is int or v is float):
		return d
	match k:
		"quality", "download":
			return clampi(int(v), 0, 2)
		"fov":
			return clampf(float(v), _fov_min(), _fov_max())
		"mouse_sens":
			return clampf(float(v), SENS_RANGE[0], SENS_RANGE[1])
		"gm_pan_speed", "gm_orbit_speed":
			return clampf(float(v), GM_SPEED_RANGE[0], GM_SPEED_RANGE[1])
		"reach_ring_width":
			return clampf(float(v), RING_WIDTHS[0], RING_WIDTHS[1])
		"vol_master", "vol_music", "vol_ambient", "vol_effects":
			return clampf(float(v), 0.0, 100.0)
		"ui_scale":
			var best: float = UI_SCALES[0]
			for s in UI_SCALES:
				if absf(float(s) - float(v)) < absf(best - float(v)):
					best = s
			return best
	return v


func _fov_min() -> float:
	return minf(FOV_RANGE[0], float(defaults["fov"]))


func _fov_max() -> float:
	return maxf(FOV_RANGE[1], float(defaults["fov"]))


# Settings that belong to the window itself; the rest are applied by their owners.
func _apply(key: String) -> void:
	if not is_inside_tree():
		return
	match key:
		"fullscreen":
			var full: bool = values["fullscreen"]
			var is_full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			if full != is_full:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if full else DisplayServer.WINDOW_MODE_WINDOWED)
		"ui_scale":
			get_tree().root.content_scale_factor = float(values["ui_scale"])
		"vol_master", "vol_music", "vol_ambient", "vol_effects":
			var bus := 0  # the master bus is always the first
			if key == "vol_effects":
				bus = AudioServer.get_bus_index(Sounds.BUS_EFFECTS)
			elif key == "vol_ambient":
				bus = AudioServer.get_bus_index(Sounds.BUS_AMBIENT)
			elif key == "vol_music":
				bus = AudioServer.get_bus_index(Sounds.BUS_MUSIC)
			if bus >= 0:
				var lin := Volumes.bus(key, {key: float(values[key]) / 100.0}, everyone, in_scene)
				AudioServer.set_bus_mute(bus, lin <= 0.0)
				AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(lin, 0.0001)))


# Controls also puts every key back, so it asks for a second click first.
func _reset_tab() -> void:
	var t := _tabs.current_tab
	var controls: bool = TAB_KEYS[t].has("mouse_sens")
	if controls and Time.get_ticks_msec() > _reset_armed:
		_reset_armed = Time.get_ticks_msec() + 3000
		_reset_button.text = "Click again: all keys too"
		get_tree().create_timer(3.0).timeout.connect(func(): _reset_button.text = "Reset this tab")
		return
	_reset_armed = 0
	_reset_button.text = "Reset this tab"
	if t == GAMEPLAY:
		send.call({"type": "gameplay-set", "set": null})
	for k in TAB_KEYS[t]:
		set_value(k, defaults[k])
	if controls:
		InputActions.reset_all()


# ---------------- The window ----------------

func _build() -> void:
	_root = ColorRect.new()
	_root.color = Color(0, 0, 0, 0.45)
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP  # the map and panels behind get no clicks
	_root.visible = false
	add_child(_root)
	_settings_panel = PanelContainer.new()
	_root.add_child(_settings_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 14)
	_settings_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)
	var title := Label.new()
	title.text = "Settings"
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)
	_tabs = TabContainer.new()
	_tabs.custom_minimum_size = Vector2(640, 460)
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_tabs)

	var g := _tab("Graphics")
	_option(g, "quality", "Quality", QUALITY_NAMES,
		"How many lights shine and cast shadows at once, and how sharp model textures are (low 512, medium 1024, high 2048 pixels; from the next scene). %s cycles it in the game." % InputActions.key_text("quality"))
	if Textures.is_cache_root(0):  # (a GM's game has the library itself)
		_option(g, "download", "Downloads", DOWNLOAD_NAMES,
			"How big the pictures on objects, walls and characters are when they come from the GM's Foundry server. Small is quickest on a slow connection. Large shows on objects when Quality is High. Pictures already here in a smaller size are fetched again with the next scene; restart the game to see all of them.")
	_check(g, "fullscreen", "Fullscreen", "Fill the whole screen, or play in a window.")
	_slider(g, "fov", "Field of view", _fov_min(), _fov_max(), 1.0, "%d°",
		"How wide you see in first person. The GM's view from above doesn't change.")

	var a := _tab("Audio")
	var only := Label.new()
	only.text = "These are only for this computer. What everybody hears is set by the GM, in the Music window."
	only.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	only.custom_minimum_size = Vector2(300, 0)
	a.get_parent().add_child(only)
	a.get_parent().move_child(only, 0)
	_slider(a, "vol_master", "Master volume", 0.0, 100.0, 5.0, "%d%%", "Everything you hear, on this computer only.")
	_slider(a, "vol_music", "Music", 0.0, 100.0, 5.0, "%d%%", "The music the GM plays, as loud as you want it on this computer.")
	_slider(a, "vol_ambient", "Ambience", 0.0, 100.0, 5.0, "%d%%", "Background sounds (wind, rain, a crowd) and the sounds placed in the scene, on this computer.")
	_slider(a, "vol_effects", "Effects", 0.0, 100.0, 5.0, "%d%%", "Sounds that triggers play: bells, doors, alarms. On this computer.")

	var c := _tab("Controls")
	_slider(c, "mouse_sens", "Mouse sensitivity", SENS_RANGE[0], SENS_RANGE[1], 0.05, "×%.2f",
		"How fast the mouse turns your view in first person.")
	_check(c, "invert_y", "Invert mouse up/down", "Moving the mouse up looks down.")
	_slider(c, "gm_pan_speed", "GM camera pan speed", GM_SPEED_RANGE[0], GM_SPEED_RANGE[1], 0.05, "×%.2f",
		"How fast the movement keys move the GM's camera.")
	_slider(c, "gm_orbit_speed", "GM camera turn speed", GM_SPEED_RANGE[0], GM_SPEED_RANGE[1], 0.05, "×%.2f",
		"How fast a middle drag turns and tilts the GM's camera.")
	_check(c, "gm_invert_orbit", "GM camera: invert up/down", "Dragging up with the middle button tilts the GM's camera the other way.")
	_build_keys(c.get_parent())

	var i := _tab("Interface")
	var names := []
	for s in UI_SCALES:
		names.append("%d%%" % roundi(float(s) * 100.0))
	_option(i, "ui_scale", "UI scale", names, "The size of all text, buttons and panels.")
	_check(i, "reach_ring", "Reach ring", "A ring on the ground around your character: how far the weapon you hold reaches. Only on your own screen. Bows and the like have none; the distance under the crosshair says whether they reach.")
	_slider(i, "reach_ring_width", "Reach ring thickness", RING_WIDTHS[0], RING_WIDTHS[1], 1.0, "%d cm", "How wide the ring's line is.")
	_color(i, "reach_ring_color", "Reach ring colour", "The colour of the ring, and how see-through it is.")
	_check(i, "show_fx_icons", "Show light/sound icons", "GM: markers on free lights and sounds. Players never see them. Also at the bottom of the GM's screen.")
	_check(i, "show_gm_weather", "Show weather to me (GM)", "GM: fog, rain and snow in your view from above, and the sound of the rain. Players always get them. Also at the bottom of the GM's screen.")

	_build_gameplay()

	var o := _tab("Logs")
	_check(o, "send_logs", SEND_LOGS, SEND_LOGS_TIP)
	var where := Label.new()
	where.text = log_place()
	where.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	where.custom_minimum_size = Vector2(300, 0)
	o.get_parent().add_child(where)
	var folder := Button.new()
	folder.text = "Open the log folder"
	folder.tooltip_text = "The newest file is this session's. To hand one on yourself, send that file. On the GM's computer, the folder \"from players\" in there has what players' games sent."
	folder.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	folder.disabled = DebugLog.folder_path() == ""
	folder.pressed.connect(func(): OS.shell_open(DebugLog.folder_path()))
	o.get_parent().add_child(folder)

	var row := HBoxContainer.new()
	box.add_child(row)
	_reset_button = Button.new()
	_reset_button.text = "Reset this tab"
	_reset_button.tooltip_text = "Put the settings on this tab back to their defaults (on Controls: every key too)."
	_reset_button.pressed.connect(_reset_tab)
	row.add_child(_reset_button)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(gap)
	var done := Button.new()
	done.text = "Close"
	done.tooltip_text = "Close the settings (%s). They are saved on this computer." % InputActions.key_text("cancel")
	done.pressed.connect(close)
	row.add_child(done)
	preload("res://game_window.gd").keep(_settings_panel, "settings", title, [_tabs])
	_build_menu()


# Where this game writes its log.
static func log_place() -> String:
	if DebugLog.folder_path() == "":
		return "No log can be written on this computer."
	if DebugLog.instance.beside_game or OS.has_feature("editor"):
		return "The full log of every session is in: " + DebugLog.folder_path()
	return "The game may not write in its own folder, so its logs are in: " + DebugLog.folder_path()


func _build_gameplay() -> void:
	var g := _tab("Gameplay")
	g.columns = 2
	var box := g.get_parent()
	var note := Label.new()
	note.text = "These count for everybody in this world, and are kept in Foundry."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(300, 0)
	box.add_child(note)
	box.move_child(note, 0)
	var tip := "When a player wants to make a new character while the one they play is alive.\nThe old one dies once the new one is finished, and its equipment is deleted for good, unless you let it live.\nFirst characters, and new ones after a death, are always allowed."
	_row_label(g, "New character while playing one", tip)
	_new_character = OptionButton.new()
	_new_character.tooltip_text = tip
	for m in NEW_CHARACTER:
		_new_character.add_item(m[1])
	_new_character.item_selected.connect(func(i: int): send.call({"type": "gameplay-set", "set": {"newCharacter": NEW_CHARACTER[i][0]}}))
	g.add_child(_new_character)
	tip = "On: a player's first random character stands. It is kept for them until they play it, also when they leave.\nOff: they can roll as often as they like."
	_row_label(g, "No re-rolls", tip)
	_no_rerolls = CheckBox.new()
	_no_rerolls.tooltip_text = tip
	_no_rerolls.toggled.connect(func(on: bool): send.call({"type": "gameplay-set", "set": {"rerolls": not on}}))
	g.add_child(_no_rerolls)
	tip = "How far players can put down and move their items, in a straight line from their character.\nThe GM can place items anywhere."
	_row_label(g, "Reach for placing items", tip)
	_reach = SpinBox.new()
	_reach.step = 0.05
	_reach.custom_arrow_step = 0.5
	_reach.allow_greater = true
	_reach.suffix = "m"
	_reach.tooltip_text = tip
	_reach.value_changed.connect(func(v: float): send.call({"type": "gameplay-set", "set": {"reach": v / Models.SQUARE}}))
	g.add_child(_reach)
	_row_label(g, "Character pictures up to (MB)", "Pictures above this size need the GM's permission.")
	_picture_limit = SpinBox.new()
	_picture_limit.min_value = 0.1
	_picture_limit.step = 0.1
	_picture_limit.custom_arrow_step = 1.0
	_picture_limit.allow_greater = true
	_picture_limit.value_changed.connect(func(v: float): send.call({"type": "gameplay-set", "set": {"pictureLimit": v}}))
	g.add_child(_picture_limit)
	_picture_refused = Button.new()
	_picture_refused.text = "Ask again about refused pictures"
	_picture_refused.tooltip_text = "Forget refusals so those pictures can be asked about again."
	_picture_refused.pressed.connect(func(): send.call({"type": "pictures-forget"}))
	g.add_child(_picture_refused)
	tip = "How far things can be thrown, by how heavy they are, in a straight line. Without a weight in Foundry an item counts as medium.\nYou can say how heavy an item counts in Play mode: the Item tool's settings, or Selection of one that lies in the scene."
	for k in ["light", "medium", "heavy"]:
		_row_label(g, "Throwing distance, %s things" % k, tip)
		var s := SpinBox.new()
		s.step = 0.05
		s.custom_arrow_step = 1.5
		s.allow_greater = true
		s.suffix = "m"
		s.tooltip_text = tip
		s.value_changed.connect(func(v: float): send.call({"type": "gameplay-set", "set": {"throwFar": {k: v / Models.SQUARE}}}))
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		g.add_child(s)
		_throw_far[k] = s
	tip = "On: the thrower's Strength and the item's own weight decide how far it goes, based on the medium distance.\nOff: only the distances above count, for everybody."
	_row_label(g, "Strength and weight decide throws", tip)
	_throw_strong = CheckBox.new()
	_throw_strong.tooltip_text = tip
	_throw_strong.toggled.connect(func(on: bool): send.call({"type": "gameplay-set", "set": {"throwStrong": on}}))
	g.add_child(_throw_strong)
	_switches = GridContainer.new()  # those of the game system
	_switches.columns = 2
	_switches.add_theme_constant_override("h_separation", 12)
	box.add_child(_switches)
	_again_box = VBoxContainer.new()
	box.add_child(_again_box)


# The rules bot says how it is now.
func set_gameplay(msg: Dictionary) -> void:
	for i in NEW_CHARACTER.size():
		if NEW_CHARACTER[i][0] == str(msg.get("newCharacter", "")):
			_new_character.select(i)
	var none := not bool(msg.get("rerolls", true))
	_no_rerolls.set_pressed_no_signal(none)
	if not _reach.get_line_edit().has_focus():
		_reach.set_value_no_signal(float(msg.get("reach", 5.0)) * Models.SQUARE)
	var far: Dictionary = msg["throwFar"] if msg.get("throwFar") is Dictionary else {}
	for k in _throw_far:
		if far.has(k) and not _throw_far[k].get_line_edit().has_focus():
			_throw_far[k].set_value_no_signal(float(far[k]) * Models.SQUARE)
	_throw_strong.set_pressed_no_signal(bool(far.get("strong", false)))
	for old in [_switches, _again_box]:
		for c in old.get_children():
			old.remove_child(c)
			c.queue_free()
	for s in msg["switches"] if msg.get("switches") is Array else []:
		if not s is Dictionary:
			continue
		var tip := str(s.get("hint", ""))
		_row_label(_switches, str(s.get("label", "")), tip)
		if s.has("number"):
			var n := SpinBox.new()
			n.allow_greater = true
			n.set_value_no_signal(float(s["number"]))
			n.tooltip_text = tip
			n.value_changed.connect(func(v: float): send.call({"type": "gameplay-set", "switches": {str(s.get("id", "")): int(v)}}))
			_switches.add_child(n)
			continue
		var t := CheckBox.new()
		t.tooltip_text = tip
		t.set_pressed_no_signal(bool(s.get("on", false)))
		t.toggled.connect(func(on: bool): send.call({"type": "gameplay-set", "switches": {str(s.get("id", "")): on}}))
		_switches.add_child(t)
	_switches.visible = _switches.get_child_count() > 0
	var players: Array = msg["players"] if msg.get("players") is Array else []
	_again_box.visible = none and not players.is_empty()
	var head := Label.new()
	head.text = "May roll once more:"
	_again_box.add_child(head)
	for p in players:
		if not p is Dictionary:
			continue
		var b := CheckBox.new()
		b.text = str(p.get("name", "?"))
		b.tooltip_text = "Lets this player throw away their random character and roll another, one time."
		b.set_pressed_no_signal(bool(p.get("on", false)))
		b.toggled.connect(func(on: bool): send.call({"type": "gameplay-set", "player": str(p.get("id", "")), "on": on}))
		_again_box.add_child(b)


func set_picture_rule(msg: Dictionary) -> void:
	if is_gm.call() and not _picture_limit.get_line_edit().has_focus():
		_picture_limit.set_value_no_signal(maxf(float(msg.get("limit", 10.0)), 0.1))
	_picture_refused.visible = int(msg.get("refusedCount", 0)) > 0


func _tab(title: String) -> GridContainer:
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10)
	_tabs.add_child(m)
	_tabs.set_tab_title(_tabs.get_tab_count() - 1, title)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	m.add_child(vb)
	var g := GridContainer.new()
	g.columns = 3
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 10)
	vb.add_child(g)
	return g


func _row_label(g: GridContainer, text: String, tip: String) -> void:
	var l := Label.new()
	l.text = text
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	g.add_child(l)


func _option(g: GridContainer, key: String, text: String, items: Array, tip: String) -> void:
	_row_label(g, text, tip)
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.tooltip_text = tip
	o.item_selected.connect(func(idx: int): set_value(key, UI_SCALES[idx] if key == "ui_scale" else idx))
	g.add_child(o)
	g.add_child(Control.new())  # nothing in the value column
	_widgets[key] = [o, null, ""]


func _check(g: GridContainer, key: String, text: String, tip: String) -> void:
	_row_label(g, text, tip)
	var b := CheckBox.new()
	b.tooltip_text = tip
	b.toggled.connect(func(on: bool): set_value(key, on))
	g.add_child(b)
	g.add_child(Control.new())
	_widgets[key] = [b, null, ""]


func _color(g: GridContainer, key: String, text: String, tip: String) -> void:
	_row_label(g, text, tip)
	var b := ColorPickerButton.new()
	b.custom_minimum_size = Vector2(60, 28)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.tooltip_text = tip
	b.color_changed.connect(func(c: Color): set_value(key, c))
	g.add_child(b)
	g.add_child(Control.new())
	_widgets[key] = [b, null, ""]


func _slider(g: GridContainer, key: String, text: String, lo: float, hi: float, step: float, fmt: String, tip: String) -> void:
	_row_label(g, text, tip)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.custom_minimum_size = Vector2(220, 0)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.tooltip_text = tip
	s.scrollable = false  # scrolling past one must not change it
	s.value_changed.connect(func(v: float): set_value(key, v))
	g.add_child(s)
	var l := Label.new()
	l.custom_minimum_size = Vector2(56, 0)
	g.add_child(l)
	_widgets[key] = [s, l, fmt]


# Shows a setting's value in its control without firing the control's signal.
func _show(key: String) -> void:
	if not _widgets.has(key):
		return
	var wdg = _widgets[key][0]
	var v = values[key]
	if wdg is OptionButton:
		(wdg as OptionButton).select(UI_SCALES.find(v) if key == "ui_scale" else int(v))
	elif wdg is CheckBox:
		(wdg as CheckBox).set_pressed_no_signal(bool(v))
	elif wdg is ColorPickerButton:
		(wdg as ColorPickerButton).color = v
	elif wdg is HSlider:
		(wdg as HSlider).set_value_no_signal(float(v))
		(_widgets[key][1] as Label).text = str(_widgets[key][2]) % v


# ---------------- Game menu ----------------

# Esc in Settings or the Game menu: one step back.
func _on_cancel() -> void:
	if _settings_panel.visible:
		close()
	elif _menu_confirm.visible:
		_menu_confirm.visible = false
		_menu_scroll.visible = true
	else:
		close_menu()


# Opens the Game menu (main.gd: Esc with nothing else open).
func open_menu() -> void:
	get_viewport().gui_release_focus()
	_solid()
	_from_menu = false
	_settings_panel.visible = false
	_menu_scroll.visible = true
	_menu_confirm.visible = false
	var as_gm: bool = menu_can_return.is_valid() and bool(menu_can_return.call())
	for row in _menu_rows:
		var b: Button = row["button"]
		var keys := InputActions.key_text(row["action"]) if row["action"] != "" else ""
		(row["key"] as Label).text = "" if keys == "(none)" else keys
		if row["id"] == "characters":
			b.visible = not as_gm  # the GM switches with Play as
		elif row["id"] == "return_gm":
			b.visible = as_gm
		elif row["tip"] != "":
			var why := str(menu_can.call(row["id"])) if menu_can.is_valid() else ""
			b.disabled = why != ""
			b.tooltip_text = row["tip"] + ("\n" + why if why != "" else "")
	_menu_panel.visible = true
	_fit_menu()
	_root.visible = true
	InputActions.modal_open = true


func close_menu() -> void:
	_menu_panel.visible = false
	_root.visible = false
	InputActions.modal_open = false
	if _dirty:
		save()


func _open_settings_from_menu() -> void:
	open()
	_from_menu = true


func _build_menu() -> void:
	_menu_panel = PanelContainer.new()
	_menu_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	_menu_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_menu_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_menu_panel.visible = false
	_root.add_child(_menu_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	_menu_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)
	var title := Label.new()
	title.text = "Game menu"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)
	_menu_scroll = ScrollContainer.new()  # (a low screen, or a large interface)
	_menu_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(_menu_scroll)
	_menu_main = VBoxContainer.new()
	_menu_main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_menu_main.add_theme_constant_override("separation", 6)
	_menu_scroll.add_child(_menu_main)
	get_viewport().size_changed.connect(_fit_menu)
	_menu_row("resume", "Resume", "cancel", close_menu).tooltip_text = "Back to the game."
	for w in WINDOWS:
		_menu_row(w[0], w[1], w[2], func():
			close_menu()
			menu_open.call(w[0]), w[3])
	_menu_row("settings", "Settings", "", _open_settings_from_menu).tooltip_text = "Graphics, controls and interface, saved on this computer."
	_menu_row("return_gm", "Return to GM", "return_gm", func():
		close_menu()
		if menu_return_gm.is_valid():
			menu_return_gm.call()).tooltip_text = "Stop playing this character and go back to the GM view."
	_menu_row("leave", "Leave game", "", func():
		_menu_scroll.visible = false
		_menu_confirm.visible = true).tooltip_text = "Log out and go back to the start screen (asks first)."
	_menu_confirm = VBoxContainer.new()
	_menu_confirm.add_theme_constant_override("separation", 8)
	_menu_confirm.visible = false
	box.add_child(_menu_confirm)
	var q := Label.new()
	q.text = "Leave the game?\nYou can join again from the start screen."
	q.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_menu_confirm.add_child(q)
	_menu_button(_menu_confirm, "Leave", func():
		close_menu()
		if menu_leave.is_valid():
			menu_leave.call())
	_menu_button(_menu_confirm, "Stay", func():
		_menu_confirm.visible = false
		_menu_scroll.visible = true)


# As high as its rows, or as the screen lets it be.
func _fit_menu() -> void:
	if _menu_panel == null or not _menu_panel.visible:
		return
	var rows := _menu_main.get_combined_minimum_size()
	_menu_scroll.custom_minimum_size = Vector2.ZERO
	var frame := _menu_panel.get_combined_minimum_size().y - _menu_scroll.get_combined_minimum_size().y
	_menu_scroll.custom_minimum_size = Vector2(rows.x + 12.0, minf(rows.y, _root.get_viewport_rect().size.y - frame - 16.0))
	_menu_panel.reset_size()


# A row of the Game menu: the name on the left, its key on the right. tip: only for WINDOWS.
func _menu_row(id: String, text: String, action: String, cb: Callable, tip := "") -> Button:
	var b := _menu_button(_menu_main, text, cb)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.x = 300.0
	var key := Label.new()
	key.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	key.offset_right = -10.0
	key.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	key.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	key.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key.modulate.a = 0.6
	b.add_child(key)
	_menu_rows.append({"id": id, "button": b, "key": key, "action": action, "tip": tip})
	return b


func _menu_button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(240, 0)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


# ---------------- Keys (Controls tab) ----------------

# The key list: a heading per mode, then one row per action: name, two key
# slots, back to the defaults, and a warning when the key is also used elsewhere.
func _build_keys(parent: VBoxContainer) -> void:
	parent.add_child(HSeparator.new())
	var top := HBoxContainer.new()
	parent.add_child(top)
	var t := Label.new()
	t.text = "Keys"
	top.add_child(t)
	_filter = LineEdit.new()
	_filter.placeholder_text = "Search actions or keys"
	_filter.clear_button_enabled = true
	_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter.text_changed.connect(func(_s: String): _refresh_keys_list())
	top.add_child(_filter)
	var note := Label.new()
	note.text = "Click a key to change it (Esc cancels), right-click it to clear it. ⚠: another action uses the same key at the same time (hover to see which). Mouse buttons can't be changed."
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(580, 0)
	note.add_theme_color_override("font_color", Color(0.7, 0.7, 0.75))
	parent.add_child(note)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 220)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	_key_box = GridContainer.new()
	_key_box.columns = 5
	_key_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_key_box.add_theme_constant_override("h_separation", 8)
	scroll.add_child(_key_box)
	_fill_keys()


func _fill_keys() -> void:
	for c in _key_box.get_children():
		_key_box.remove_child(c)
		c.queue_free()
	_rows.clear()
	_headings.clear()
	var last := ""
	for id in InputActions.action_ids():
		var mode := InputActions.mode_of(id)
		if mode != last:
			last = mode
			var h := Label.new()
			h.text = str(InputActions.MODE_NAMES.get(mode, mode))
			h.add_theme_color_override("font_color", Color(0.95, 0.8, 0.4))
			_key_box.add_child(h)
			var cells: Array = [h]
			for j in 4:
				var empty := Control.new()
				_key_box.add_child(empty)
				cells.append(empty)
			_headings[mode] = cells
		var nl := Label.new()
		nl.text = InputActions.display_name(id)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_key_box.add_child(nl)
		var slots := []
		for i in 2:
			var b := Button.new()
			b.custom_minimum_size = Vector2(120, 0)
			b.focus_mode = Control.FOCUS_NONE
			b.tooltip_text = "Click, then press the new key (Esc cancels). Right-click: no key here."
			b.pressed.connect(_start_capture.bind(id, i))
			b.gui_input.connect(_on_slot_input.bind(id, i))
			_key_box.add_child(b)
			slots.append(b)
		var rb := Button.new()
		rb.text = "↺"
		rb.focus_mode = Control.FOCUS_NONE
		rb.tooltip_text = "Put this action's default keys back."
		rb.pressed.connect(func(): InputActions.set_keys(id, InputActions.default_keys(id)))
		_key_box.add_child(rb)
		var wl := Label.new()
		wl.custom_minimum_size = Vector2(20, 0)
		wl.mouse_filter = Control.MOUSE_FILTER_PASS
		_key_box.add_child(wl)
		_rows[id] = {"cells": [nl, slots[0], slots[1], rb, wl], "slots": slots, "warn": wl, "mode": mode}


# Shows every action's keys now, the clash warnings, and only the rows that
# match the search box.
func _refresh_keys_list() -> void:
	if _widgets.has("quality"):
		(_widgets["quality"][0] as Control).tooltip_text = "How many lights shine and cast shadows at once, and how sharp model textures are (low 512, medium 1024, high 2048 pixels; from the next scene). %s cycles it in the game." % InputActions.key_text("quality")
	if _key_box == null:
		return
	if _rows.size() != InputActions.action_ids().size():
		_fill_keys()  # more hotkey slots than before
	var f := _filter.text.strip_edges().to_lower()
	var shown := {}
	for id in _rows:
		var r: Dictionary = _rows[id]
		var keys := InputActions.keys_of(id)
		var texts := PackedStringArray()
		for i in 2:
			var t := "—"
			if i < keys.size():
				t = InputActions.key_name(int(keys[i][0]), int(keys[i][1]), InputActions.is_pos(id))
			if str(_capture.get("id", "")) == id and int(_capture.get("slot", -1)) == i:
				t = "Press a key…"
			(r["slots"][i] as Button).text = t
			texts.append(t)
		var c := InputActions.conflicts(id)
		var wl: Label = r["warn"]
		wl.text = "⚠" if not c.is_empty() else ""
		wl.tooltip_text = ("Also used by: " + ", ".join(c)) if not c.is_empty() else ""
		var nm := InputActions.display_name(id).to_lower()
		var vis := f == "" or nm.contains(f) or " ".join(texts).to_lower().contains(f)
		for cell in r["cells"]:
			(cell as Control).visible = vis
		if vis:
			shown[r["mode"]] = true
	for m in _headings:
		for cell in _headings[m]:
			(cell as Control).visible = shown.has(m)


func _start_capture(id: String, slot: int) -> void:
	_capture = {"id": id, "slot": slot}
	_pending_mod = null
	_refresh_keys_list()


func _stop_capture() -> void:
	_capture = {}
	_pending_mod = null
	_refresh_keys_list()


# Right-click on a key slot: that slot has no key any more.
func _on_slot_input(ev: InputEvent, id: String, slot: int) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
		var keys := InputActions.keys_of(id)
		if slot < keys.size():
			keys.remove_at(slot)
			InputActions.set_keys(id, keys)


# While waiting: Esc cancels; a key (with any Ctrl, Shift, Alt held) is bound;
# a modifier pressed and released on its own is bound alone (hold keys).
func _capture_key(e: InputEventKey) -> void:
	if e.echo:
		return
	var k := e.keycode
	if e.pressed:
		if k == KEY_ESCAPE:
			_stop_capture()
			return
		if [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META].has(k):
			_pending_mod = e
			return
		var m := 0
		if e.shift_pressed:
			m |= InputActions.M_SHIFT
		if e.alt_pressed:
			m |= InputActions.M_ALT
		if e.ctrl_pressed or e.meta_pressed:
			m |= InputActions.M_CTRL
		_bind(e, m)
	elif _pending_mod != null and k == _pending_mod.keycode:
		_bind(_pending_mod, 0)


# Puts the pressed key into the waiting slot: the key's place for "pos"
# actions, its label otherwise. The same key in the other slot is dropped.
func _bind(e: InputEventKey, mods: int) -> void:
	var id: String = _capture["id"]
	var slot: int = _capture["slot"]
	var pos := InputActions.is_pos(id)
	var k: int = e.physical_keycode if pos else e.keycode
	_capture = {}
	_pending_mod = null
	if k == KEY_NONE:
		_refresh_keys_list()
		return
	var keys := InputActions.keys_of(id)
	var new_key := [k, mods]
	var i := keys.size() - 1
	while i >= 0:
		if i != slot and keys[i] == new_key:
			keys.remove_at(i)
			if i < slot:
				slot -= 1
		i -= 1
	if slot < keys.size():
		keys[slot] = new_key
	else:
		keys.append(new_key)
	InputActions.set_keys(id, keys)
