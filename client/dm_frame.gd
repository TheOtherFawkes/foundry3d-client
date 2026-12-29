extends RefCounted
# The fixed frame around the GM's map (docs/ui-rules.md):
# - the tool strip on the left: every tool of the mode by name, one click away,
#   then the windows that can be opened;
# - the bottom line: messages on the left, everything that only changes the GM's
#   own view on the right.
# The top bar is in dm_mode.gd (_build_top_bar). The four windows between them are
# ui_panels.gd's; `fit` tells it how much room the frame takes.

const InputActions := preload("res://input_actions.gd")

const MEASURE := ["measure", "Measure", "How far it is from one point to another, straight through the air, in metres ({measure}). Click both, or drag. Only you see it."]
# Per mode: [heading, [[tool id, name, tooltip], ...]]. Play mode's ids are dm_mode.gd gm_tool.
const TOOLS := {
	"scene": [
		["", [["select", "Select", "Pick, move, turn, group and delete what is in the scene ({cursor_select}). {cancel} always comes back here."],
			MEASURE]],
		["STRUCTURE", [
			["room", "Room", "Drag to draw a room with floor and walls. Overlapping rooms merge into one."],
			["walls", "Walls", "Drag a straight free-standing wall ({no_snap}: no snapping)."],
			["doors_windows", "Doors / Windows", "Pick Door or Window and a style, then click walls to place them."],
			["stairs", "Stairs", "Drag from bottom to top for straight stairs or a ramp; for spiral stairs drag from the centre outwards."],
			["roof", "Roof", "Fill: click inside a room to put its roof on or off. Tile: drag over squares."],
			["floor", "Floor", "Lay ground (grass, dirt, tiles, paths) with a brush, in a walled area or in a box, or erase it. What is laid replaces what was there."],
			["terrain", "Terrain", "Shape the ground: raise, lower, level or smooth it, as far out as you like (level 0)."],
			["carve", "Carve", "Dig caves out of solid rock: hold left to dig, right to fill up again. Floors and ceilings can be any shape, and passages can cross over each other."]]],
		["PAINT", [
			["paint", "Surfaces", "Paint walls, floors, roofs and objects ({cursor_paint}): what you click gets the texture picked in the Library. Right click copies the texture under the mouse. {no_snap}+click paints the whole wall, {paint_room}+click the whole room."],
			["smooth", "Smooth edges", "Click or drag where two textures meet, or where walls meet floors, roofs and each other: one fades into the other. Click an object to let the ground climb up on it. The right button makes the edge sharp again."],
			["stickers", "Stickers", "Lay a picture from the Library on top of any surface: stains, signs, runes. It wraps around corners and bumps. Left click places, right click removes. {rotate} turns, Ctrl+wheel turns 15°, Shift+wheel resizes."]]],
		["OBJECTS", [
			["objects", "Objects", "Place furniture, trees and other objects from the Library on whatever is under the mouse: floors, walls, ceilings, other objects. Right click removes. {rotate} turns, Ctrl+wheel turns 15°, Shift+wheel resizes the one in hand, {free_place} places freely, hold {no_snap} for no snapping."],
			["pictures", "Pictures", "Place a picture as scenery: a standing cutout, a piece of wall, floor or ceiling, or a wide strip of trees, hills or mountains far away. Right click removes. {rotate} turns, Ctrl+wheel turns 15°, Shift+wheel resizes the one in hand."],
			["effect", "Effects", "Place fire, smoke, waterfalls and other effects. {rotate} turns."]]],
		["LIGHT & SOUND", [
			["light", "Light", "Click to place a light, a darkness, smoke or fog. Right click removes the nearest."],
			["sound", "Sound", "Click to place a looping sound that fades with distance and is muffled by walls. Right click removes."]]],
		["MARKERS", [
			["trigger", "Trigger zone", "Paint where the picked trigger works, and write what it does (right drag removes)."],
			["hard", "Difficult ground", "Paint where walking uses up more movement in a fight, twice as much or any other number (right drag removes)."],
			["checkpoint", "Checkpoint", "Click to place a named fast-travel spot; right click removes. Scripts can TELEPORT players there."],
			["spawn", "Spawn point", "Click where players start in this scene (right click removes it)."]]]],
	"play": [
		["", [["select", "Select", "Select, move and command creatures. {cancel} always comes back here."],
			MEASURE]],
		["ADD", [
			["place", "Creature", "Put creatures on the map: pick one in the Library, then click where it goes. {rotate} turns it."],
			["item", "Item", "Lay an item in the scene, or give it to a player: pick one in the Library first."]]]],
}
# The windows of each mode: [panel id, name, tooltip].
const WINDOWS := {
	"scene": [
		["dm.tool", "Tool settings", "The settings of the tool in use."],
		["dm.library", "Library", "Textures, stickers and objects, with your tags."],
		["dm.selection", "Selection", "What is picked: its settings and what you can do with it."],
		["dm.world", "World", "Sky, time of day, scene lighting, weather and fog."],
		["dm.generator", "Generator", "Makes a dungeon, cave, town or building for you."],
		["dm.music", "Music", "What this scene sounds like, the playlists, and the volumes for everyone."],
		["dm.chat", "Chat and dice", "Write to everyone or whisper, roll dice, and draw from Foundry's roll tables."],
		["dm.handouts", "Handouts", "Foundry's journal: show players a picture or a text, and make new ones."],
		["dm.keys", "Keys", "The keys for this mode."]],
	"play": [
		["dm.tool", "Tool settings", "The settings of the tool in use."],
		["dm.library", "Library", "Creatures and items."],
		["dm.selection", "Selection", "Who is picked: hit points, attacks, abilities, looks."],
		["dm.combat", "Combat", "Turn-based mode, who is in the fight, and the dice log with every roll and attack."],
		["dm.world", "World", "The weather everybody has now, the difficult ground players see, and which triggers have gone off, with their reset."],
		["dm.music", "Music", "Play and stop playlists for everyone, and set the volumes for everyone."],
		["dm.chat", "Chat and dice", "Write to everyone or whisper, roll dice, and draw from Foundry's roll tables."],
		["dm.handouts", "Handouts", "Foundry's journal: show players a picture or a text, and make new ones."],
		["dm.keys", "Keys", "The keys for this mode."]],
}
# The bottom line's switches, in its order; the View menu has the same ones.
const SWITCHES := ["hide_above_button", "roofs_button", "weather_button", "icons_button", "names_button", "dark_button", "grid_button", "through_button"]
const MESSAGE_W := 220.0       # what the messages keep on a narrow screen
const BAR := Color(0.09, 0.1, 0.12)
const LIT := Color(0.2, 0.3, 0.42)
const BLUE := Color(0.35, 0.65, 1.0)

var dm                         # dm_mode.gd
var strip: PanelContainer
var line: PanelContainer
var view_row: HFlowContainer   # its right side: wraps where the screen is too narrow for one row
var groups := {}               # mode -> VFlowContainer
var windows := {}              # mode -> {panel id: Button}


func build(owner_dm) -> void:
	dm = owner_dm
	_build_strip()
	_build_line()
	dm.panels.windows_changed.connect(_light_windows)


static func box_style(col := BAR) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


func _build_strip() -> void:
	strip = PanelContainer.new()
	strip.mouse_filter = Control.MOUSE_FILTER_STOP
	strip.add_theme_stylebox_override("panel", box_style())
	strip.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	dm.ui.add_child(strip)
	for mode in TOOLS:
		# Wraps into a second column on a low screen: every tool stays in sight.
		var flow := VFlowContainer.new()
		flow.add_theme_constant_override("v_separation", 5)
		flow.add_theme_constant_override("h_separation", 6)
		strip.add_child(flow)
		groups[mode] = flow
		var group: ButtonGroup = dm.tool_group if mode == "scene" else ButtonGroup.new()
		var buttons: Dictionary = dm.tool_buttons if mode == "scene" else dm.gm_tool_buttons
		for g in TOOLS[mode]:
			var box := _group(flow, g[0])
			for t in g[1]:
				var b := _tool(box, t[1], t[2])
				b.button_group = group
				b.pressed.connect((dm._set_tool if mode == "scene" else dm._use_gm_tool).bind(t[0]))
				buttons[t[0]] = b
		var win := _group(flow, "WINDOWS")
		windows[mode] = {}
		for w in WINDOWS[mode]:
			var b := _tool(win, w[1], w[2] + " Click to open or close it.")
			var id: String = w[0]
			b.pressed.connect(func():
				if dm.panels.is_open(id):
					dm.panels.close_window(id)
				else:
					dm.panels.open_window(id)
				_light_windows())
			windows[mode][id] = b


func _group(flow: Node, title: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	flow.add_child(box)
	if title != "":
		var l := Label.new()
		l.text = title
		l.add_theme_font_size_override("font_size", 10)
		l.modulate = Color(0.65, 0.7, 0.8)
		box.add_child(l)
	return box


func _tool(box: Node, text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(118, 0)
	b.add_theme_font_size_override("font_size", 14)
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		var on: bool = state.ends_with("pressed")
		var sb := box_style(LIT if on else (Color(0.17, 0.19, 0.23) if state == "hover" else BAR))
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		sb.border_width_left = 3
		sb.border_color = BLUE if on else sb.bg_color
		b.add_theme_stylebox_override(state, sb)
	InputActions.bind_text(b, "tooltip_text", tip)
	box.add_child(b)
	return b


func _build_line() -> void:
	line = PanelContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	line.add_theme_stylebox_override("panel", box_style())
	line.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	line.grow_vertical = Control.GROW_DIRECTION_BEGIN
	dm.ui.add_child(line)
	var all := HBoxContainer.new()
	all.add_theme_constant_override("separation", 5)
	line.add_child(all)
	var msg := Label.new()
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	msg.add_theme_font_size_override("font_size", 14)
	all.add_child(msg)
	dm.status_label = msg
	var row := HFlowContainer.new()
	row.alignment = FlowContainer.ALIGNMENT_END
	row.add_theme_constant_override("h_separation", 5)
	row.add_theme_constant_override("v_separation", 2)
	all.add_child(row)
	view_row = row
	var head := Label.new()
	head.text = "VIEW"
	head.add_theme_font_size_override("font_size", 10)
	head.modulate = Color(0.65, 0.7, 0.8)
	row.add_child(head)
	_small(InputActions, row, "▼", "One storey down ({level_down}).").pressed.connect(func(): dm.builder.step_level(-1))
	dm.level_chip = Label.new()
	dm.level_chip.add_theme_font_size_override("font_size", 14)
	dm.level_chip.mouse_filter = Control.MOUSE_FILTER_STOP  # for its tooltip
	dm.level_chip.tooltip_text = "The level you build on and look at. The number beside it is its exact height."
	row.add_child(dm.level_chip)
	_small(InputActions, row, "▲", "One storey up ({level_up}).").pressed.connect(func(): dm.builder.step_level(1))
	var h := SpinBox.new()
	h.suffix = "m"
	h.max_value = dm.SceneView.MAX_LEVEL
	h.allow_lesser = true  # below the ground too
	h.step = 0.01
	h.custom_arrow_step = 0.5
	h.get_line_edit().focus_mode = Control.FOCUS_CLICK
	InputActions.bind_text(h, "tooltip_text", "The floor height you build on, in metres. {level_up} / {level_down}: one storey up or down, to the top of the walls or the floor that is there.")
	row.add_child(h)
	dm.level_spin = h
	dm.hide_above_button = _switch(row, "Hide above", "Hides everything built higher than this level, so you can see in.")
	dm.roofs_button = _switch(row, "Roofs", "Shows roofs to you. Off: they are only hidden from above; from inside a room you see its ceiling. Players always see them.")
	dm.weather_button = _switch(row, "Weather", "Shows fog, rain and snow to you, and lets you hear the rain. Players always get them.")
	dm.icons_button = _switch(row, "Icons", "Shows markers on free lights and sounds. Players never see them.")
	dm.names_button = _switch(row, "Names", "Shows names above characters and creatures to you. What players see: \"Name shown to players\" in Selection.")
	dm.dark_button = _switch(row, "Players' light", "On: the light and darkness players get. Off: you see everything lit.")
	dm.grid_button = _switch(row, "Grid", "Shows a see-through grid at the height you build on: strong lines around the squares, faint ones at the Segment size. Players never see it.")
	dm.through_button = _switch(row, "Click through walls", "On: selection clicks go straight through floors, walls, roofs and terrain, and pick the thing behind them. Placing and painting still use surfaces.")


func _small(keys, row: Node, text: String, tip: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 13)
	keys.bind_text(b, "tooltip_text", tip)
	row.add_child(b)
	return b


func _switch(row: Node, text: String, tip: String) -> Button:
	var b := _small(InputActions, row, text, tip)
	b.toggle_mode = true
	b.add_theme_color_override("font_pressed_color", BLUE)
	b.add_theme_color_override("font_hover_pressed_color", BLUE)
	return b


# Which window buttons are lit: those whose window is open.
func _light_windows() -> void:
	for mode in windows:
		for id in windows[mode]:
			(windows[mode][id] as Button).set_pressed_no_signal(dm.panels.is_open(id))


# Every frame: the strip fills the height between the bars; the windows stay clear of all three.
func fit(top: Control) -> void:
	for mode in groups:
		groups[mode].visible = (mode == "scene") == dm.edit_mode
	dm.grid_button.visible = dm.edit_mode  # nothing is built in Play mode
	var need := 0.0
	for c: Control in view_row.get_children():
		if c.visible:
			need += c.get_combined_minimum_size().x + 5.0
	var wide: float = dm.get_viewport().get_visible_rect().size.x
	view_row.custom_minimum_size.x = ceilf(clampf(need, 0.0, maxf(wide - MESSAGE_W, 100.0)))
	# As wide in both modes, or all windows on the left would jump when the mode changes.
	var edge := strip.get_theme_stylebox("panel").get_minimum_size()
	var room: float = dm.get_viewport().get_visible_rect().size.y - top.size.y - line.size.y - edge.y
	strip.custom_minimum_size.x = groups.values().map(func(f): return _columns(f, room)).max() + edge.x
	strip.offset_top = top.size.y
	strip.offset_bottom = -line.size.y
	dm.panels.margins = {"left": strip.size.x, "top": top.size.y, "bottom": line.size.y}


# How wide a VFlowContainer is when it has this much height.
func _columns(flow: VFlowContainer, height: float) -> float:
	var all := 0.0
	var wide := 0.0
	var y := 0.0
	for c: Control in flow.get_children():
		var s := c.get_combined_minimum_size()
		if y > 0.0 and y + s.y > height:
			all += wide + flow.get_theme_constant("h_separation")
			wide = 0.0
			y = 0.0
		wide = maxf(wide, s.x)
		y += s.y + flow.get_theme_constant("v_separation")
	return all + wide
