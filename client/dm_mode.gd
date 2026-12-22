extends Node3D
# DM layer: bird's-eye camera, the GM's top bar (Scene / Play, the cursors, the
# File menu) and the panels of both modes. Scene mode edits the world (Structure,
# Paint, Objects, Light & Sound, Generator, World; see dm_builder.gd, dm_fx.gd,
# dm_generator.gd); Play mode runs the game (Enemies, Content, Triggers, Turns).
# Scenes are saved, loaded, deleted and shown to players through the rules bot,
# which keeps them in Foundry's data folder. The scene itself lives in
# scene_view.gd. Triggers and checkpoints (scripts: rules-bot/triggers.js) are
# saved with the scene but kept where players can't read them; only the DM sees
# them on the map. The menus follow docs/ui-rules.md.

const AssetCache := preload("res://asset_cache.gd")
const PAN_SPEED := 12.0        # squares per second at the default zoom
const ZOOM_DEFAULT := 16.0
const ZOOM_MIN := 4.0
const ZOOM_MAX := 60.0
const FAST_PAN := 3.0          # Shift+WASD speed multiplier
const CAM_PITCH_DEFAULT := 1.28  # radians above the ground (about 73 degrees, the old fixed view)
const CAM_PITCH_MIN := 0.15    # nearly level with the ground
const CAM_PITCH_MAX := 1.55    # straight down
const BRUSH_TOOLS := ["floor", "roof", "trigger", "objects"]
const ORBIT_SPEED := 0.008     # radians per pixel dragged
const CAM_DIST_PER_ZOOM := 1.044  # camera distance from the focus per unit of zoom
const CAM_TURN_STEP := PI / 4.0  # Q / E turn the camera 45 degrees
const CAM_GLIDE_TIME := 0.2    # seconds a Q / E turn takes
const FRAME_GLIDE_TIME := 0.25 # seconds F (frame) and Home (reset view) take
const CLICK_SLOP := 5.0        # pixels a right click may move and still give orders
const TERRAIN_REDRAW := 0.15   # seconds between terrain redraws while shaping
const TERRAIN_MARGIN_M := 15.0 # metres of new terrain around the scene
# Tools of the scene layer (Scene mode) and the play layer (Play mode).
const PLAY_TOOLS := ["gm", "trigger", "checkpoint", "spawn"]
# Which panel each tool's settings are in (window 1 follows the tool picked).
const TOOL_PANEL := {"room": "dm.structure", "walls": "dm.structure", "doors_windows": "dm.structure", "stairs": "dm.structure", "roof": "dm.structure",
	"terrain": "dm.structure", "floor": "dm.structure", "paint": "dm.paint", "objects": "dm.objects", "effect": "dm.objects",
	"light": "dm.light_sound", "sound": "dm.light_sound", "trigger": "dm.triggers", "checkpoint": "dm.triggers", "spawn": "dm.triggers"}
# The File menu: [id, label, key action ("" = none), tooltip]. Labels show the key from the registry.
const FILE_ITEMS := [
	[0, "New", "scene_new", "Start a new, empty scene (asks for its name)."],
	[1, "Open...", "scene_open", "Open a saved scene, or delete one (asks first)."],
	[3, "Save as...", "scene_save_as", "Save the whole scene under a new name (asks before replacing a saved scene). Changes save by themselves."],
	[4, "Show to players", "", "Bring the players to the scene you are viewing. A scene without a name asks for one first."],
]
const SceneView := preload("res://scene_view.gd")
const Effects := preload("res://effects.gd")
const Textures := preload("res://textures.gd")
const Props := preload("res://props.gd")
const Models := preload("res://models.gd")
const Pathfind := preload("res://pathfind.gd")
const DmBuilder := preload("res://dm_builder.gd")
const DmContent := preload("res://dm_content.gd")
const DmNpc := preload("res://dm_npc.gd")
const DmGenerator := preload("res://dm_generator.gd")
const DmFx := preload("res://dm_fx.gd")
const Areas := preload("res://areas.gd")
const AssetUpload := preload("res://asset_upload.gd")
const SceneUpload := preload("res://scene_upload.gd")
const InputActions := preload("res://input_actions.gd")

var send: Callable             # set by main: sends a message to the rules bot
var panels                     # set by main: the UI panel manager (ui_panels.gd)
var enemies: Dictionary        # set by main: token id -> {node, name, kind, target, rot, hp, max_hp, dead}
var others: Dictionary         # set by main: the players, user id -> {node, ...}
var enemy_looks: Dictionary    # set by main: enemy id -> {lk, look} (own looks given in the character editor)
var edit_look: Callable        # set by main: opens the character editor on an NPC / enemy (its id)
var open_scene: Callable       # set by main: opens a saved scene behind the loading screen
var camera: Camera3D           # set by main: the shared camera
var view: SceneView            # set by main: the shared 3D scene
var open_settings: Callable    # set by main: opens the Settings screen (settings.gd)
var setting: Callable          # set by main: reads one Settings value (settings.gd), e.g. "gm_pan_speed"
var set_setting: Callable      # set by main: changes one Settings value (saved), e.g. "show_fx_icons"

var active := false
var edit_mode := true          # true = scene edit mode, false = GM mode
var tool := "select"           # the tool in use (Scene mode tools, or PLAY_TOOLS in Play mode)
var build_tool := "select"     # the Scene mode tool, kept while in Play mode
var tool_group := ButtonGroup.new()
var cursor := "select"         # Scene mode cursor: "select", "place" or "paint"
var build_item := "room"       # what the Place cursor places
var cursor_bar: HBoxContainer   # the Scene mode cursors, in the top bar
var cursor_buttons := {}
var no_tool_button: Button      # hidden member of tool_group: pressed while the cursor is Select or Paint
const TEX_SLOTS := ["wall", "floor", "object"]
var tex_slots := {}            # slot -> {list, scale, turns, turn, tint}
var pending_slot := "wall"     # which slot an uploaded texture goes to
var build_box: VBoxContainer   # Main panel: the build layer part
var play_box: VBoxContainer    # Main panel: the play layer part
var build_tex: OptionButton    # Build panel: texture for new rooms, walls, floors
var art_box: VBoxContainer     # Textures panel box
var clutter_box: VBoxContainer # Clutter panel box
var effect_list: OptionButton  # which effect the Effect tool places
var effect_rot := 0.0          # facing for new effects (R turns it)
var effect_placed := false     # one effect per click, not a trail while dragging
var effect_bar: BoxMesh        # preview for the Effect tool
var focus := Vector3.ZERO
var zoom := ZOOM_DEFAULT
var painting := 0              # 0 = not painting, 1 = placing (left), 2 = erasing (right)

var preview: MeshInstance3D
var preview_mat: StandardMaterial3D

var ui: CanvasLayer
var panel: PanelContainer
var effect_row: HBoxContainer  # shown with the Effect tool
var brush_spins: Array = []    # every panel's Brush size control; all show one shared size
var orbit_button := 0          # mouse button turning the camera (0 = none)
var orbit_from := Vector2.ZERO # where that drag began
var orbit_moved := false       # false = still a click
var cam_yaw := 0.0             # camera turn around the focus (0 = looking north)
var cam_pitch := CAM_PITCH_DEFAULT  # camera height angle above the ground
var cam_glide := {}            # Q / E / F / Home: the glide in progress {yaw0, yaw1, pitch0, pitch1, focus0, focus1, zoom0, zoom1, t, d}; {} = none
var rmb_from = null            # Play mode: where a right click began (orders on release if it didn't move)
var tool_buttons := {}
var file_menu: MenuButton       # the top bar's File menu
var title_label: Label          # the top bar's title: the scene being edited ("Untitled" until saved)
var scene_names: Array = []     # the saved scenes, from the rules bot's scene list
var open_dialog: ConfirmationDialog  # File > Open...: the saved scenes, search, Open and Delete
var open_search: LineEdit
var open_list: ItemList
var open_note: Label
var save_dialog: ConfirmationDialog  # File > Save as...: asks for the name
var save_edit: LineEdit
var replace_dialog: ConfirmationDialog  # Save as onto a saved scene's name asks here first
var save_then_show := false     # Show to players on a never-saved scene: show it once named
var save_new := false           # the name asked for is a new, empty scene's
# Changes save by themselves and players see them live (_live_push).
var live_base := ""             # the last change the rules bot took over; "" = it needs the whole scene
var live_data := {}             # the scene as it was then ({scene, logic}); the next change is sent as a difference
var live_id := ""               # the change on its way to the rules bot, "" = none
var live_sent := {}             # the scene as sent with it
var live_sent_json := ""
var live_unstored := ""         # the last change that isn't in Foundry yet
var live_after := 0             # msec: no new try before this (after an error)
var live_action := Callable()   # runs once everything is stored (Open, Leave game, closing the window, ...)
var live_left := 0.0            # seconds it waits for that
const LIVE_WAIT := 20.0
var now_json := ""              # the scene at the last check for changes, as text
var delete_dialog: ConfirmationDialog  # the Open dialog's Delete asks here first
var saved_json := ""            # the scene as last saved, opened or started; changes compare to it
var unsaved := false            # changes since then: the title shows "*"
var dirty_timer := 0.0          # until the next unsaved check
const DIRTY_CHECK := 1.0        # seconds between unsaved checks
var save_pending := ""          # the scene being saved, until the rules bot answers
var save_source := ""           # the scene it was when that save began (another name: Save as)
var save_pending_json := ""     # the scene as it was sent
var save_upload_id := ""        # its upload (scene_upload.gd); the bot's answers carry it
var scene_uploader              # scene_upload.gd: scenes go to the rules bot in pieces
var show_after_save := false    # File > Show to players: show once the save is confirmed
var show_pending := ""          # the scene asked to be shown, until the rules bot answers
var show_wait := 0.0            # seconds left for that answer
const SHOW_WAIT := 60.0
var save_retry: Array = ["", false]  # the last save's name and whether it was also shown (the dialog's Retry)
var save_note := ""             # said along with the save's progress
var save_fail_dialog: ConfirmationDialog  # a save or show failed: the reason, Retry and Close
var after_save := Callable()    # runs once that save succeeds (the prompt's Save)
var save_prompt: ConfirmationDialog  # Save / Don't save / Cancel before changes are thrown away
var prompt_action := Callable() # what the prompt guards (New, Open, closing the window, Leave game)
var base_title := ""            # the window's own title, put back when the GM layer stops
var chip_label: Label           # top bar: "Editing: tavern • Players see: crypt" (amber when they differ)
var chip_show: Button           # top bar: shows the edited scene to the players in one click
var banner: HBoxContainer       # Play mode, on a scene the players aren't on: says so, with Show / Go to
var banner_label: Label
var banner_show: Button
var banner_go: Button
var chip_state := ""            # what the chip and banner last showed (redrawn only when it changes)
const CHIP_AMBER := Color(1.0, 0.72, 0.2)
var status_label: Label

# GM mode: enemies
var gm_tool := "select"        # "select" (click/drag enemies) or "place"
var gm_tool_buttons := {}
var selected_id := ""          # the first selected enemy (its sheet shows)
var selected_player := ""      # a player character clicked on the map (for Play as); "" = none
var selection: Array = []      # every selected enemy id (box or Shift+click)
var rings: Array = []          # one ring per selected enemy
var box_start = null           # screen point where a selection box began
var box_rect: ColorRect
var target_mode := false       # "Attack..." pressed: the next click picks a player
var sheet_label: Label         # the selected enemy's stats
var sheet_cache := {}          # enemy id -> stats from the rules bot
var keys_label: Label
var turn_enemy := ""           # in turn-based mode: the enemy whose turn it is
var mode_buttons := {}
var dragging := false
var drag_cell := Vector2i.ZERO
var place_rot := 0.0           # facing for newly placed enemies (R turns it)
var loaded_scene := ""         # the scene in the DM's view (loaded or saved here)
var shown_scene := ""          # the scene players see (from the rules bot)
var enemy_panel: PanelContainer
var kind_list: OptionButton
var content                    # the Foundry content browser (dm_content.gd)
var npc_dialog                 # "New NPC..." (dm_npc.gd)
var npc_dress := ""            # a just-placed NPC to open in the character editor once it shows
var kinds: Array = []          # [{id, name}] from the rules bot
var sel_label: Label
var gm_note := ""              # the latest message for the DM, shown under the selection info
var gm_note_until := 0         # until this time (msec)
const GM_NOTE_MS := 6000
var hp_spin: SpinBox
var height_spin: SpinBox
var count_spin: SpinBox
var remove_all_button: Button
var remove_all_armed := 0.0
var log_list: ItemList
var logs := {}                  # scene -> its attack list: [[text, attack id ("" = can't be undone)], ...]
var log_scene := ""             # the scene whose list is shown
var ring: MeshInstance3D       # marks the selected enemy

# Triggers and checkpoints (the scene's "logic"; saved with it)
const TRIGGER_TEMPLATES := [
	"WHEN player ENTERS", "WHEN enemy ENTERS", "WHEN anyone ENTERS", "WHEN player LEAVES",
	"WHEN \"Name\" ENTERS", "WHEN player USES", "ONCE", "ONCE EACH",
	"IF failed", "IF passed", "IF chance 50", "IF turn-based", "IF NOT turn-based",
	"IF player", "IF enemy", "ELSE", "END",
	"TEST agility DR 12", "DAMAGE 1d6", "HEAL 1d4", "SAY \"Something stirs.\"",
	"SOUND bell", "EFFECT fire FOR 5", "EFFECT smoke FOR 10", "EFFECT blood",
	"SHOOT arrow FROM x z", "TELEPORT \"checkpoint\"", "TURNS START", "TURNS END",
	"WAIT 1", "STOP",
	"OPEN \"Door\"", "CLOSE \"Door\"", "TOGGLE \"Door\"", "LOCK \"Door\"", "UNLOCK \"Door\"",
	"IF open \"Door\"", "IF locked \"Door\"",
	"SPAWN warrior COUNT 2 AT x z", "PLACE chest AT x z", "GIVE \"Torch\"",
]
var triggers: Array = []       # [{id, name, cells: {"x,z": true}, script}]
var checkpoints: Array = []    # [{name, x, z}]
var trig_index := -1           # the trigger being edited
var logic_root: Node3D         # markers for zones and checkpoints (DM only)
var zone_mesh: PlaneMesh
var zone_mat: StandardMaterial3D
var zone_mat_sel: StandardMaterial3D
var trigger_panel: PanelContainer

var trig_list: OptionButton
var trig_name: LineEdit
var trig_script: TextEdit
var template_list: OptionButton
var template_line: LineEdit
var trig_result: Label
var cp_name: LineEdit
var cp_label: Label
var checkpoint_placed := false

# Turn-based mode
var turn_on := false
var turn_paused := false       # a fight here waits until players are back in this scene
var turn_text := "Turn-based mode: off"

# Textures and objects (step 9)
var art_panel: PanelContainer
var tex_list: OptionButton     # item metadata = texture id, "" = plain
var tex_scale: SpinBox
var tex_turns := 0
var tex_turn_button: Button
var tex_tint: ColorPickerButton
var icon_queue: Array = []     # [item index, texture id] still to get a picture
var tex_search: LineEdit       # Textures panel: filters the three texture lists
var tex_files: Array = []      # the host's Foundry texture files, for refilling the lists
var prop_list: Tree            # Clutter list: built-in objects, then models by pack (item metadata = kind)
var prop_search: LineEdit      # filters prop_list
var prop_kind := "table"       # the kind the Objects tool places
var prop_block: CheckBox       # Blocks movement: the next object, and the last placed or clicked one
var _prop_filling := false     # prop_list is being refilled (a selection there isn't a pick)
var prop_size: SpinBox
var prop_rot := 0.0            # facing for new objects (R turns it)
var prop_drag := -1            # the object being dragged
var prop_drag_off := Vector3.ZERO
var prop_preview: Node3D
var prop_preview_kind := ""
var free_place := false        # Objects: Free place (G) instead of Lock to surface
var free_h := 0.0              # Free place: height above the floor under the mouse ([ / ])
var free_button: Button
var gizmo                      # dm_gizmo.gd: the Select tool's move / turn gizmo (null if its addon didn't load)
var mount_pick: OptionButton   # Objects: which side touches the surface (kind's own, base, back, top)
var _bounds_cache := {}        # kind -> its unscaled mesh bounds (AABB)
var ceil_lines: MeshInstance3D # faint outline of the hidden ceiling an object hangs from
var art_label: Label
var floor_mode_list: OptionButton  # Floor tool: squares, fill a walled area, fill empty ground
var scope_list: OptionButton   # Paint reach: one square, whole wall, whole room, whole scene
var box_from = null            # "Fill empty ground": where the drag began (Vector3)
var box_mesh: MeshInstance3D   # its outline
var drag_cells := {}           # Paint "one square": the 0.25 cells painted this drag
var drag_grounds := 0          # ...and how many ground areas that drag added (at the end of the list)
var drag_squares := {}         # squares already painted this drag
var undo_stack: Array = []     # [{scene, logic}] before each edit, newest last
var redo_stack: Array = []
var undo_pending = null        # snapshot taken when an edit began (dropped if nothing changed)
var stamp = null               # a generated building waiting to be placed (scene data)
var stamp_turns := 0           # quarter turns for it
var stamp_node: MeshInstance3D # its outline under the mouse
var turn_label: Label
var turn_button: Button
var generator                  # dm_generator.gd: the Map generator panel
var fx_panel                   # dm_fx.gd: the Light & sound panel
var prop_name: LineEdit        # name of the last placed or picked object (scripts and lights use it)
var prop_named := -1           # which object prop_name edits
var builder                    # dm_builder.gd: Room, Line wall, Door, Roof, Select tools, sky
var level_chip: Label          # top bar "Level n · +h m" (wired once the builder exists)
var hide_above_button: Button  # top bar "Hide above", mirrors the Structure panel's tick
var brush_spin: SpinBox        # brush size in squares
var scatter_check: CheckBox    # Object tool scatters plants and things at random
var scatter_last := Vector3(INF, 0, INF)
var terrain_dirty := false     # the terrain changed since it was last redrawn
var terrain_timer := 0.0       # until the next redraw while shaping
var link                       # set by main: foundry_link (paces file uploads)
var uploader                   # asset_upload.gd: textures and sounds from this computer
var pending_texture := ""      # a texture just uploaded: pick it once the list has it


func _ready() -> void:
	preview_mat = StandardMaterial3D.new()
	preview_mat.albedo_color = Color(0.3, 0.8, 1.0, 0.45)
	preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	preview = MeshInstance3D.new()
	preview.material_override = preview_mat
	preview.visible = false
	add_child(preview)

	var torus := TorusMesh.new()
	torus.inner_radius = 0.38
	torus.outer_radius = 0.46
	ring = MeshInstance3D.new()
	ring.mesh = torus
	ring.material_override = preview_mat
	ring.visible = false
	add_child(ring)

	logic_root = Node3D.new()
	add_child(logic_root)
	zone_mesh = PlaneMesh.new()
	zone_mesh.size = Vector2(0.92, 0.92)
	zone_mat = _flat_mat(Color(0.7, 0.3, 1.0, 0.25))
	zone_mat_sel = _flat_mat(Color(1.0, 0.55, 0.1, 0.45))

	uploader = AssetUpload.new()
	uploader.send = func(m): send.call(m)
	uploader.link = link
	uploader.status.connect(_status)
	uploader.saved.connect(_on_asset_saved)
	add_child(uploader)
	scene_uploader = SceneUpload.new()
	scene_uploader.send = func(m): send.call(m)
	scene_uploader.link = link
	scene_uploader.progress.connect(_on_scene_upload_progress)
	scene_uploader.failed.connect(_on_scene_upload_failed)
	add_child(scene_uploader)
	_build_ui()
	_build_enemy_ui()
	_build_trigger_ui()
	_build_art_ui()
	builder = DmBuilder.new()
	add_child(builder)
	builder.setup(self, view)
	# The Select tool's gizmo (addons/gizmo3d, MIT), loaded at run time so a
	# missing or broken addon leaves the rest of the GM layer working.
	var gz = load("res://dm_gizmo.gd")
	if gz is GDScript and gz.can_instantiate():
		gizmo = gz.new()
		gizmo.dm = self
		add_child(gizmo)
	else:
		push_warning("dm_gizmo.gd could not be loaded: the Select tool has no gizmo.")
	_wire_level_controls()
	_fill_textures([])  # fills the Structure panel's texture list too
	generator = DmGenerator.new()
	generator.build(self, ui)
	generator.panel.visible = false
	panels.register(generator.panel, "dm.generator", "Generator", generator.panel.get_child(0).get_child(0))
	panels.set_hint("dm.generator", "Scene mode")
	fx_panel = DmFx.new()
	fx_panel.build(self, ui)
	fx_panel.panel.visible = false
	panels.register(fx_panel.panel, "dm.light_sound", "Light & Sound", fx_panel.panel.get_child(0).get_child(0))
	panels.set_hint("dm.light_sound", "Scene mode")
	_tool_panels()
	ui.visible = false
	InputActions.on_changed(_refresh_keys)
	_watch_panels()


# Key names in the GM's texts follow rebinding and the keyboard layout
# (input_actions.gd on_changed): the Keys panel, the mode tooltips, the turn button.
func _refresh_keys() -> void:
	if keys_label != null:
		keys_label.text = InputActions.help_text("gm_scene" if edit_mode else "gm_play")
	for on in mode_buttons:
		(mode_buttons[on] as Button).tooltip_text = _mode_tip(on)
	if turn_button != null:
		turn_button.text = ("End" if turn_on or turn_paused else "Start") + " turn-based (%s)" % InputActions.key_text("turn_toggle")
		turn_button.tooltip_text = "Everyone acts in Foundry's combat order, with limited movement per turn. %s toggles." % InputActions.key_text("turn_toggle")


# The tooltip of the Scene (scene = true) or Play mode button.
func _mode_tip(scene: bool) -> String:
	var k := InputActions.key_text("mode_switch")
	if scene:
		return "Edit the world: structure, paint, objects, light and sound, generator, sky and time. Changes save by themselves; players on this scene see them at once. (%s switches)" % k
	return "Run the game: enemies, Foundry content, triggers, turns. (%s switches)" % k


# A button's text: fmt with the key of action id, now and after any key change.
func _keys_text(b: Button, fmt: String, id: String) -> Button:
	b.text = fmt % InputActions.key_text(id)
	InputActions.on_changed(func(): b.text = fmt % InputActions.key_text(id))
	return b


# A button's tooltip: fmt with the key of action id, now and after any key change.
func _keys_tip(b: Button, fmt: String, id: String) -> Button:
	b.tooltip_text = fmt % InputActions.key_text(id)
	InputActions.on_changed(func(): b.tooltip_text = fmt % InputActions.key_text(id))
	return b


# ---------------- Called by main ----------------

func activate(dm_name: String) -> void:
	active = true
	ui.visible = true
	focus = Vector3.ZERO
	zoom = ZOOM_DEFAULT
	cam_yaw = 0.0
	cam_pitch = CAM_PITCH_DEFAULT
	cam_glide = {}
	painting = 0
	_set_edit_mode(true)
	_use_tool(tool)  # shows that tool's help and panels
	_update_camera()
	_status("Logged in as DM: " + dm_name)
	if content != null:
		content.refresh()  # fill the content browser's item list once
	logic_root.visible = true
	view.show_roofs(builder.show_roofs.button_pressed)  # the DM looks in from above
	view.show_marks(true)  # removed, phantom, invisible walls and so on
	send.call({"type": "scene-list"})
	send.call({"type": "enemy-types"})
	send.call({"type": "texture-list"})
	if base_title == "":
		base_title = get_window().title
	loaded_scene = ""  # each session starts on an empty, unnamed scene
	_mark_saved()


func deactivate() -> void:
	active = false
	ui.visible = false
	painting = 0
	preview.visible = false
	ring.visible = false
	selected_id = ""
	selection = []
	for r in rings:
		(r as Node3D).visible = false
	dragging = false
	box_start = null
	log_list.clear()
	logs.clear()
	logic_root.visible = false
	view.show_roofs(true)
	view.show_marks(false)
	builder.cancel()
	builder.clear_selection()
	prop_drag = -1
	if prop_preview != null:
		prop_preview.visible = false
	save_pending = ""
	after_save = Callable()
	live_action = Callable()
	unsaved = false
	if base_title != "":
		get_window().title = base_title


# "Play as": the GM plays a token in first person. The DM layer stops and hides,
# but keeps its camera, mode, tool, selection and attack log for the way back.
func suspend() -> void:
	active = false
	ui.visible = false
	painting = 0
	orbit_button = 0
	rmb_from = null
	_stop_glide()
	preview.visible = false
	ring.visible = false
	for r in rings:
		(r as Node3D).visible = false
	dragging = false
	box_start = null
	box_rect.visible = false
	logic_root.visible = false
	view.show_roofs(true)
	view.show_marks(false)
	builder.cancel()
	prop_drag = -1
	if prop_preview != null:
		prop_preview.visible = false


# Back from Play as: everything as the GM left it.
func resume() -> void:
	active = true
	ui.visible = true
	logic_root.visible = true
	view.show_roofs(builder.show_roofs.button_pressed)
	view.show_marks(true)
	_tool_panels()
	_update_camera()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"scene-list":
			scene_names = []
			for n in msg.get("scenes", []):
				scene_names.append(str(n))
			if open_dialog != null and open_dialog.visible:
				_fill_open_list()
		"scene-deleted":
			var gone := str(msg.get("name", ""))
			_status("Deleted scene '" + gone + "'.")
			if gone == loaded_scene:
				# What is on screen stays, without a name: it must not save itself back.
				loaded_scene = ""
				_mark_saved(" ")
				_check_unsaved()
				_status("Deleted scene '" + gone + "'. The editor still shows it; File > Save as... keeps it under a name.")
			send.call({"type": "scene-list"})
		"scene-received":
			scene_uploader.on_received(str(msg.get("uploadId", "")))
		"scene-live":
			_on_live(msg)
		"scene-stored":
			if str(msg.get("uploadId", "")) == live_unstored and live_unstored != "":
				live_unstored = ""
				if str(msg.get("error", "")) != "":
					_live_failed(str(msg["error"]))
			_live_done()
		"scene-saved":
			var saved := str(msg.get("name", ""))
			var up_id := str(msg.get("uploadId", ""))
			scene_uploader.on_saved(up_id)
			var showing := false
			if save_pending != "" and (saved == save_pending or (up_id != "" and up_id == save_upload_id)):
				# Our save landed: the scene as sent is the saved state now.
				save_pending = ""
				save_upload_id = ""
				if save_source != saved:
					# Save as: its creatures and items, which Foundry keeps, go along.
					send.call({"type": "scene-copy", "source": save_source, "name": saved})
				loaded_scene = saved
				_mark_saved(save_pending_json)
				_check_unsaved()  # edits made while it was saving stay unsaved
				if show_after_save:
					# Show to players only once the save is confirmed.
					show_after_save = false
					showing = true
					show_pending = saved
					show_wait = SHOW_WAIT
					send.call({"type": "scene-show", "name": saved})
				if after_save.is_valid():
					var next := after_save
					after_save = Callable()
					next.call()
			var errs = msg.get("errors", [])
			if errs is Array and not errs.is_empty():
				_status("Saved scene '%s', but %d trigger(s) won't run until fixed (see Triggers)." % [saved, errs.size()])
				trig_result.text = "\n".join(PackedStringArray(errs))
			else:
				_status("Saved scene '" + saved + "'." + (" Showing it to the players ..." if showing else ""))
			send.call({"type": "scene-list"})
		"scene":
			var data = msg.get("scene")
			if not data is Dictionary:
				_status("That scene file is damaged.")
				return
			var loaded := str(msg.get("name", ""))
			if not await view.load_data(data):
				return
			_set_logic(msg.get("logic", {}))
			loaded_scene = loaded
			_mark_saved()  # the opened scene is the saved state
			_undo_forget()
			builder.clear_selection()
			builder.sync_sky()
			fx_panel.sync()
			view.show_roofs(builder.show_roofs.button_pressed)
			if content != null:
				content.loot = []  # the last scene's; the rules bot sends this one's
			sync_loot()
			_status("Loaded scene '%s' (%d floors, %d walls, %d rooms)." % [loaded, view.floors.size(), view.walls.size(), view.rooms.size()])
		"generate-request":
			_generate_requests(msg.get("list", []))
		"orders-done":
			var notes = msg.get("notes", [])
			if notes is Array and not notes.is_empty():
				_gm_status(" ".join(PackedStringArray(notes)))  # where the DM is looking
				_log(str(msg.get("scene", loaded_scene)), " ".join(PackedStringArray(notes)))
		"enemy-sheet":
			var sh = msg.get("sheet")
			if sh is Dictionary:
				sheet_cache[str(sh.get("id", ""))] = sh
				_show_sheet()
		"enemy-attack-result":
			var line2 := "%s > %s: %s" % [msg.get("attackerName", "?"), msg.get("targetName", "?"),
				("hit %d, HP %d" % [int(msg.get("damage", 0)), int(msg.get("hp", 0))]) if bool(msg.get("hit", false)) else "defended"]
			_log(str(msg.get("scene", loaded_scene)), line2, str(msg.get("attackId", "")))
		"asset-saved":
			uploader.on_saved(msg)
		"texture-list":
			_fill_textures(msg.get("textures", []))
			if generator != null:
				generator.refresh_textures()
		"scene-shown":
			shown_scene = str(msg.get("name", ""))
			show_pending = ""
			_update_chip()
			sync_loot()
			_status("Players now see scene '" + str(msg.get("name", "")) + "'.")
		"turn-state":
			turn_on = bool(msg.get("active", false))
			turn_paused = bool(msg.get("paused", false))
			var tc = msg.get("current", {})
			turn_enemy = str(tc.get("id", "")) if turn_on and tc is Dictionary and str(tc.get("kind", "")) == "enemy" else ""
			turn_button.text = ("End" if turn_on or turn_paused else "Start") + " turn-based (%s)" % InputActions.key_text("turn_toggle")
			if turn_on:
				var cur = msg.get("current", {})
				var who := str(cur.get("name", "?")) if cur is Dictionary else "?"
				var kind := str(cur.get("kind", "")) if cur is Dictionary else ""
				turn_text = "Round %d: %s's turn%s\nOrder: %s" % [int(msg.get("round", 1)), who,
					"\n(enemy: move it, then Next turn)" if kind == "enemy" else "",
					", ".join(PackedStringArray(msg.get("order", [])))]
			elif turn_paused:
				turn_text = "Fight paused in round %d. It goes on when players are back in this scene." % int(msg.get("round", 1))
			else:
				turn_text = "Turn-based mode: off"
			turn_label.text = turn_text
		"logic-checked":
			var errs = msg.get("errors", [])
			trig_result.text = "Script OK." if not errs is Array or errs.is_empty() \
				else "\n".join(PackedStringArray(errs))
		"content-list", "content-created", "content-result":
			if content != null:
				content.on_message(msg)
		"char-options", "npc-created":
			if npc_dialog != null:
				npc_dialog.on_message(msg)
				if str(msg.get("type", "")) == "npc-created" and not npc_dialog.armed.is_empty():
					_gm_status("Click the map to place %s (%s cancels)." % [str(npc_dialog.armed.get("name", "")), InputActions.key_text("cancel")])
					_open_panel("dm.enemies")
		"enemy-placed":
			var ids = msg.get("ids", [])
			if npc_dress == "?" and ids is Array and not ids.is_empty():
				npc_dress = str(ids[0])
		"enemy-types":
			kinds = []
			kind_list.clear()
			for k in msg.get("types", []):
				if k is Dictionary:
					kinds.append({"id": str(k.get("id", "")), "name": str(k.get("name", ""))})
					kind_list.add_item(str(k.get("name", "")))
			kind_list.add_item("(random kind, for Generate)")
		"attack-result":
			var hit := bool(msg.get("hit", false))
			var line := "%s > %s: %s" % [msg.get("attackerName", "?"), msg.get("targetName", "?"),
				("hit %d, HP %d" % [int(msg.get("damage", 0)), int(msg.get("hp", 0))]) if hit else "miss"]
			_log(str(msg.get("scene", loaded_scene)), line, str(msg.get("attackId", "")))
		"attack-undone":
			var aid := str(msg.get("attackId", ""))
			for list in logs.values():
				for e in list:
					if e[1] == aid and aid != "":
						e[0] += "  (undone)"
						e[1] = ""
			_show_log()


func show_error(text: String) -> void:
	if save_pending != "":
		# The save failed: stop, keep the changes and the "*", don't run what waited for it, and say why in a dialog.
		scene_uploader.cancel_all()
		_save_failed(save_pending, text)
	elif show_pending != "":
		var n := show_pending
		show_pending = ""
		_fail_dialog("Show failed", "Couldn't show scene '%s' to the players. %s" % [n, text])
	else:
		_status(text)
	if npc_dialog != null:
		npc_dialog.on_error(text)
	if npc_dress == "?":
		npc_dress = ""
	if content != null and content.panel.visible:
		content.show_status(text)
	if turn_label.text.ends_with("..."):  # a start/end that failed
		turn_label.text = turn_text


# ---------------- UI ----------------

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP  # clicks on the panel don't paint
	panel.position = Vector2(12, 12)
	ui.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)

	_build_top_bar()

	# ---- Scene layer ----
	build_box = VBoxContainer.new()
	build_box.add_theme_constant_override("separation", 6)
	box.add_child(build_box)
	var srow := HBoxContainer.new()
	build_box.add_child(srow)
	InputActions.bind_text(_button(srow, "Group", func(): builder.lock_selection()), "tooltip_text", "Lock the picked things together: picking one picks all ({group}).")
	InputActions.bind_text(_button(srow, "Ungroup", func(): builder.unlock_selection()), "tooltip_text", "Undo Group for the picked things ({ungroup}).")
	InputActions.bind_text(_button(srow, "Delete", func(): builder.delete_selection()), "tooltip_text", "Delete the picked things ({delete}).")
	_button(srow, "Attach", _on_edit_menu.bind(10)).tooltip_text = "Attach the picked objects to the one picked last (Shift+click adds): they then move, turn, resize, copy and delete with it."
	_button(srow, "Detach", _on_edit_menu.bind(11)).tooltip_text = "Detach the picked objects from what they are attached to."
	build_box.add_child(HSeparator.new())
	var open_row := HFlowContainer.new()
	build_box.add_child(open_row)
	for o in [["dm.structure", "Structure"], ["dm.paint", "Paint"], ["dm.objects", "Objects"], ["dm.light_sound", "Light & Sound"],
			["dm.generator", "Generator"], ["dm.world", "World"]]:
		var id: String = o[0]
		_button(open_row, o[1], func(): _open_panel(id)).tooltip_text = "Show the %s panel (in window 1, or wherever you put it)." % o[1]

	# ---- Play layer ----
	play_box = VBoxContainer.new()
	play_box.add_theme_constant_override("separation", 6)
	box.add_child(play_box)
	tool_row(play_box, [
		["gm", "Select", "Select, move and command enemies (see Enemies). " + InputActions.key_text("cancel") + " always comes back here."]])
	tool_buttons["gm"].pressed.connect(func(): _use_gm_tool("select"))
	var prow := HFlowContainer.new()
	play_box.add_child(prow)
	_button(prow, "New NPC...", _open_npc_dialog).tooltip_text = "Make a friendly or neutral NPC: name, type, attitude, model; then click the map to place it and dress it."
	for o in [["dm.enemies", "Enemies"], ["dm.content", "Content"], ["dm.triggers", "Triggers"], ["dm.turns", "Turns"]]:
		var id: String = o[0]
		_button(prow, o[1], func(): _open_panel(id)).tooltip_text = "Show the %s panel." % o[1]

	status_label = _label(box, "")
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(220, 0)
	panels.register(panel, "dm.main", "Main", box)

	# Turn-based mode (bottom left)
	box = _small_panel(Control.PRESET_BOTTOM_LEFT)
	turn_label = _label(box, "Turn-based mode: off")
	turn_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	turn_label.custom_minimum_size = Vector2(220, 0)
	var trow := HBoxContainer.new()
	box.add_child(trow)
	turn_button = _button(trow, "Start turn-based (%s)" % InputActions.key_text("turn_toggle"), _on_turn_toggle)
	turn_button.tooltip_text = "Everyone acts in Foundry's combat order, with limited movement per turn. %s toggles." % InputActions.key_text("turn_toggle")
	_keys_text(_button(trow, "", _on_turn_next), "Next turn (%s)", "turn_next").tooltip_text = "End the current turn and pass to the next in order."
	panels.register(box.get_parent().get_parent(), "dm.turns", "Turns", box)
	panels.set_hint("dm.turns", "Play mode")

	# Keys (bottom right)
	box = _small_panel(Control.PRESET_CENTER_BOTTOM)
	keys_label = _label(box, "")
	panels.register(box.get_parent().get_parent(), "dm.keys", "Keys", box)


# A row of tool buttons (all tools share one group: one tool at a time).
func tool_row(parent: Node, tools: Array) -> HFlowContainer:
	var row := HFlowContainer.new()
	parent.add_child(row)
	for t in tools:
		var b := Button.new()
		b.text = t[1]
		b.tooltip_text = t[2]
		b.toggle_mode = true
		b.button_group = tool_group
		b.focus_mode = Control.FOCUS_NONE
		var id: String = t[0]
		b.pressed.connect(func(): _set_tool(id))
		row.add_child(b)
		tool_buttons[id] = b
	return row


# A Brush size row for a panel whose tools paint with the brush (Structure,
# Objects, Triggers). Each panel has its own control; all show and set one size.
func _brush_row(parent: Node) -> void:
	var row := HBoxContainer.new()
	parent.add_child(row)
	_label(row, "Brush size")
	var s := SpinBox.new()
	s.min_value = 1
	s.allow_greater = true
	s.value = brush_spin.value if brush_spin != null else 1
	s.tooltip_text = "How many squares across the brush paints (floor and roof tiles, trigger zones); the area for scattering objects."
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(v: float):
		for o in brush_spins:
			if o != s:
				(o as SpinBox).set_value_no_signal(v))
	row.add_child(s)
	brush_spins.append(s)
	if brush_spin == null:
		brush_spin = s  # the size the tools read


# A plain panel with a title, registered with the panel manager; returns its box.
func _small_panel_box(id: String, title: String) -> VBoxContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	ui.add_child(p)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	p.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	panels.register(p, id, title, box)
	panels.set_hint(id, "Scene mode")
	return box


# A Main panel button: bring that panel up (window 1 shows it).
func _open_panel(id: String) -> void:
	panels.set_wanted(id, true)
	panels.context(id)


func _small_panel(corner: int) -> VBoxContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.set_anchors_and_offsets_preset(corner, Control.PRESET_MODE_MINSIZE, 12)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH if corner == Control.PRESET_CENTER_BOTTOM else Control.GROW_DIRECTION_END
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	ui.add_child(p)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	p.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	return box


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b


func _status(text: String) -> void:
	status_label.text = text


# Something was picked. Only Select and Paint change the cursor here;
# picking a thing to build just remembers it.
func _set_tool(id: String) -> void:
	if id in PLAY_TOOLS:
		_use_tool(id)
	elif id in ["select", "paint"]:
		_set_cursor(id)
	else:
		# Picking a tool activates it at once: Place is implied (ui-rules rule 5, job J4).
		build_item = id
		if not edit_mode:
			cursor = "place"  # Play mode: the tool is ready when Scene mode comes back
			return
		_set_cursor("place")


func _set_cursor(c: String) -> void:
	cursor = c
	if cursor_buttons.has(c):
		cursor_buttons[c].button_pressed = true
	if c != "place" and no_tool_button != null:
		no_tool_button.button_pressed = true  # no tool button looks active under Select or Paint
	_use_tool(build_item if c == "place" else c)


# Ctrl+wheel (Scene mode): turns 15°. Objects tool: the object under the mouse
# or the next one; Select: the picked objects, lights and sounds. dir 1 (wheel
# up) turns the same way as R. One undo step per notch.
func _wheel_turn(dir: int) -> void:
	if InputActions.is_typing(self):
		return
	undo_mark("Turn")
	if tool == "objects":
		_turn_object(dir, PI / 12.0)
	elif tool == "select":
		builder.turn_picked(dir * PI / 12.0)
	undo_commit()


# One square toward the bottom right of the screen at the camera's turn, on the
# world grid: Ctrl+D puts the copy there, so it is always in view.
func _screen_down_right() -> Vector2:
	var v := Vector3(1, 0, 1).rotated(Vector3.UP, cam_yaw)
	return Vector2(roundf(v.x), roundf(v.z))


# Scene mode keys (ui-rules rule 8): 1 / 2 / 3 pick the Select, Place or Paint
# cursor; PgUp / PgDn build one storey up or down; Ctrl+A / Ctrl+C / Ctrl+V /
# Ctrl+D are the selection set (job J5; they leave the tool on Select). The
# caller checks the mode and the typing guard.
func _scene_keys(event: InputEvent) -> bool:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return false
	if event.is_action_pressed("select_all"):
		builder.select_all()
		return true
	if event.is_action_pressed("copy"):
		builder.copy_selection()
		return true
	if event.is_action_pressed("paste"):
		var p = _ground_point(get_viewport().get_mouse_position())
		if p == null:
			_status("Point at the map where the copy should go.")
			return true
		undo_mark("Paste")
		builder.paste_at(p)
		undo_commit()
		return true
	if event.is_action_pressed("duplicate"):
		undo_mark("Duplicate")
		builder.duplicate_selection(_screen_down_right())
		undo_commit()
		return true
	for c in ["select", "place", "paint"]:
		if event.is_action_pressed("cursor_" + c):
			_set_cursor(c)
			return true
	if tool in ["objects", "select"] and event.is_action_pressed("free_place", false, true):
		_set_free_place(not free_place)
		return true
	if tool == "select" and gizmo != null and event.is_action_pressed("gizmo_space", false, true):
		gizmo.set_local(not gizmo.use_local_space)
		return true
	if tool == "objects" and (event.is_action_pressed("place_up") or event.is_action_pressed("place_down")):
		var step := 0.05 if Input.is_action_pressed("no_snap") else 0.25
		free_h = clampf(free_h + (step if event.is_action_pressed("place_up") else -step), -SceneView.MAX_LEVEL, SceneView.MAX_LEVEL)
		_set_free_place(true)  # raising or lowering means placing freely
		return true
	if event.is_action_pressed("level_up"):
		builder.step_level(1)
		return true
	if event.is_action_pressed("level_down"):
		builder.step_level(-1)
		return true
	return false


# The GM's top bar, always on screen: Scene / Play, the Scene mode cursors,
# the File menu and the title (the scene being edited).
# The top bar is built before the builder: connect its level controls afterwards.
func _wire_level_controls() -> void:
	var lchip_text := func():
		var storey: float = builder.height_spin.value + 0.5
		level_chip.text = "Level %d · +%s m" % [roundi(builder.level_spin.value / storey), str(snappedf(builder.level_spin.value, 0.1))]
	builder.level_spin.value_changed.connect(func(_v): lchip_text.call())
	builder.height_spin.value_changed.connect(func(_v): lchip_text.call())
	lchip_text.call()
	hide_above_button.set_pressed_no_signal(builder.hide_above.button_pressed)
	builder.hide_above.toggled.connect(func(on: bool): hide_above_button.set_pressed_no_signal(on))


func _build_top_bar() -> void:
	var bar := PanelContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 8)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	ui.add_child(bar)
	var rows := VBoxContainer.new()
	bar.add_child(rows)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	rows.add_child(row)
	var mgroup := ButtonGroup.new()
	for m in [[true, "Scene"], [false, "Play"]]:
		var mb := Button.new()
		mb.text = m[1]
		mb.tooltip_text = _mode_tip(m[0])
		mb.toggle_mode = true
		mb.button_group = mgroup
		mb.focus_mode = Control.FOCUS_NONE
		var on: bool = m[0]
		mb.pressed.connect(func(): _set_edit_mode(on))
		row.add_child(mb)
		mode_buttons[on] = mb
	cursor_bar = HBoxContainer.new()
	row.add_child(cursor_bar)
	cursor_bar.add_child(VSeparator.new())
	var group := ButtonGroup.new()
	for c in [["select", "Select", "Select ({cursor_select}): pick, move, turn, group and delete. {cancel} comes back here."],
			["place", "Place", "Place ({cursor_place}): use the last tool you picked in a side panel (picking a tool switches here). Right click removes."],
			["paint", "Paint", "Paint ({cursor_paint}): paint walls, floors and objects with their textures. Right click copies."]]:
		var b := _button(cursor_bar, c[1], _set_cursor.bind(c[0]))
		InputActions.bind_text(b, "tooltip_text", c[2])
		b.toggle_mode = true
		b.button_group = group
		cursor_buttons[c[0]] = b
	cursor_buttons[cursor].button_pressed = true
	no_tool_button = Button.new()
	no_tool_button.toggle_mode = true
	no_tool_button.button_group = tool_group
	no_tool_button.visible = false
	no_tool_button.focus_mode = Control.FOCUS_NONE
	cursor_bar.add_child(no_tool_button)
	# Levels (docs/standards-audit.md 1.8): the arrows step one storey like
	# PgDn / PgUp, the chip names the level, Hide above is the Structure panel's
	# "Hide what's above" (both stay in step).
	cursor_bar.add_child(VSeparator.new())
	InputActions.bind_text(_button(cursor_bar, "▼", func(): builder.step_level(-1)), "tooltip_text", "One storey down ({level_down}).")
	var lchip := _label(cursor_bar, "")
	lchip.mouse_filter = Control.MOUSE_FILTER_STOP  # for its tooltip
	lchip.tooltip_text = "The level you build on and look at. The exact height is in the Structure panel (Build at height)."
	InputActions.bind_text(_button(cursor_bar, "▲", func(): builder.step_level(1)), "tooltip_text", "One storey up ({level_up}).")
	level_chip = lchip
	var above := Button.new()
	above.text = "Hide above"
	above.toggle_mode = true
	above.focus_mode = Control.FOCUS_NONE
	above.tooltip_text = "Hide everything built higher than this level, so you can see in (the same as Hide what's above in the Structure panel)."
	above.toggled.connect(func(on: bool): builder.hide_above.button_pressed = on)
	hide_above_button = above
	cursor_bar.add_child(above)
	row.add_child(VSeparator.new())
	file_menu = MenuButton.new()
	file_menu.text = "File"
	file_menu.flat = false
	file_menu.focus_mode = Control.FOCUS_NONE
	var pop := file_menu.get_popup()
	for it in FILE_ITEMS:
		if it[0] == 4:
			pop.add_separator()
		pop.add_item(it[1], it[0])
		pop.set_item_tooltip(pop.item_count - 1, it[3])
	pop.id_pressed.connect(_on_file_menu)
	row.add_child(file_menu)
	_file_texts()
	InputActions.on_changed(_file_texts)  # key names follow rebinding and the keyboard layout
	file_menu.switch_on_hover = true  # moving along the bar opens the next menu, as desktop menu bars do
	edit_menu = _make_menu(row, "Edit", EDIT_ITEMS, _on_edit_menu)
	edit_menu.about_to_popup.connect(_edit_states)
	view_menu = _make_menu(row, "View", VIEW_ITEMS, _on_view_menu)
	view_menu.about_to_popup.connect(_view_states)
	help_menu = _make_menu(row, "Help", HELP_ITEMS, _on_help_menu)
	title_label = _label(row, "Untitled")
	title_label.tooltip_text = "The scene you are editing (Untitled until it has a name). * = the last change is still being saved."
	row.add_child(VSeparator.new())
	chip_label = _label(row, "")
	chip_label.mouse_filter = Control.MOUSE_FILTER_STOP  # for its tooltip
	chip_label.tooltip_text = "The scene you are editing and the scene the players see. Amber: they differ."
	chip_show = _button(row, "Show", _on_show_to_players)
	chip_show.tooltip_text = "Bring the players to the scene you are viewing (the same as File > Show to players)."
	# Play mode on a scene the players aren't on (docs/standards-audit.md 1.3).
	banner = HBoxContainer.new()
	banner.add_theme_constant_override("separation", 6)
	banner.visible = false
	rows.add_child(banner)
	banner_label = _label(banner, "")
	banner_label.add_theme_color_override("font_color", CHIP_AMBER)
	banner_show = _button(banner, "Show this scene", _on_show_to_players)
	banner_show.tooltip_text = "Bring the players to the scene you are viewing."
	banner_go = _button(row, "Go to players", _go_to_shown)  # in the top bar: both modes
	banner_go.tooltip_text = "Open the scene the players are on."
	_update_chip()


# The File menu in the top bar.
func _on_file_menu(id: int) -> void:
	match id:
		0:
			_on_new()
		1:
			_on_open()
		2:
			_on_save()
		3:
			_on_save_as()
		4:
			_on_show_to_players()


# The File menu's labels with their keys, from the action registry.
func _file_texts() -> void:
	if file_menu == null:
		return
	var pop := file_menu.get_popup()
	for it in FILE_ITEMS:
		var i := pop.get_item_index(it[0])
		pop.set_item_text(i, it[1] if it[2] == "" else "%s (%s)" % [it[1], InputActions.key_text(it[2])])


# A top bar menu built from items (see EDIT_ITEMS); labels show their keys.
func _make_menu(row: Node, title: String, items: Array, handler: Callable) -> MenuButton:
	var m := MenuButton.new()
	m.text = title
	m.flat = false
	m.focus_mode = Control.FOCUS_NONE
	m.switch_on_hover = true
	var pop := m.get_popup()
	for it in items:
		if int(it[0]) < 0:
			pop.add_separator()
			continue
		if it.size() > 4 and it[4] == "check":
			pop.add_check_item(it[1], it[0])
		else:
			pop.add_item(it[1], it[0])
		pop.set_item_tooltip(pop.item_count - 1, it[3])
	pop.id_pressed.connect(handler)
	row.add_child(m)
	_menu_texts(m, items)
	InputActions.on_changed(func(): _menu_texts(m, items))  # key names follow rebinding and the layout
	return m


func _menu_texts(m: MenuButton, items: Array) -> void:
	for it in items:
		if int(it[0]) >= 0:
			_menu_item(m.get_popup(), it[0], it[1], it[2])


# One item's text: its label and, if it has one, its key from the registry.
func _menu_item(pop: PopupMenu, id: int, text: String, action: String) -> void:
	pop.set_item_text(pop.get_item_index(id), text if action == "" else "%s (%s)" % [text, InputActions.key_text(action)])


# Edit menu, just before it opens: Undo / Redo name their step; what the mode
# can't do is greyed out (Play mode has no undo, D6; copy, paste and groups are Scene only).
func _edit_states() -> void:
	var pop := edit_menu.get_popup()
	var undo_name := ""
	var can_undo := false
	if edit_mode:
		if undo_last != null and JSON.stringify(_snapshot()) != undo_last_json:
			can_undo = true
			undo_name = _unrecorded_label()  # changes not yet a step of their own
		elif not undo_stack.is_empty():
			can_undo = true
			undo_name = str(undo_stack.back().get("label", ""))
	var redo_name := str(redo_stack.back().get("label", "")) if not redo_stack.is_empty() else ""
	_menu_item(pop, 0, "Undo" + (" " + undo_name if undo_name != "" else ""), "undo")
	_menu_item(pop, 1, "Redo" + (" " + redo_name if redo_name != "" else ""), "redo")
	pop.set_item_disabled(pop.get_item_index(0), not can_undo)
	pop.set_item_disabled(pop.get_item_index(1), not edit_mode or redo_stack.is_empty())
	for id in [0, 1]:
		pop.set_item_tooltip(pop.get_item_index(id), EDIT_ITEMS[id][3] if edit_mode else "No undo in Play mode")
	for id in [2, 3, 7, 8, 10, 11]:
		pop.set_item_disabled(pop.get_item_index(id), not edit_mode)


func _on_edit_menu(id: int) -> void:
	match id:
		0:
			undo_step(false)
		1:
			undo_step(true)
		2:
			builder.copy_selection()
		3:
			undo_mark("Paste")
			builder.paste_at(focus)  # a menu paste goes to the middle of the view (Inkscape, GIMP)
			undo_commit()
		4:
			if edit_mode:
				undo_mark("Duplicate")
				builder.duplicate_selection(_screen_down_right())
				undo_commit()
			else:
				_on_duplicate()
		5:
			if edit_mode:
				undo_mark("Delete")
				builder.delete_selection()
				undo_commit()
			else:
				_on_delete()
		6:
			if edit_mode:
				builder.select_all()
			else:
				# The same as the select_all key in Play mode (the enemies on this level).
				var evs := InputMap.action_get_events("select_all")
				if not evs.is_empty() and evs[0] is InputEventKey:
					var ev := (evs[0] as InputEventKey).duplicate() as InputEventKey
					ev.pressed = true
					_gm_input(ev)
		7:
			undo_mark("Group")
			builder.lock_selection()
			undo_commit()
		8:
			undo_mark("Ungroup")
			builder.unlock_selection()
			undo_commit()
		10:
			undo_mark("Attach")
			builder.attach_selection()
			undo_commit()
		11:
			undo_mark("Detach")
			builder.detach_selection()
			undo_commit()
		9:
			open_settings.call()


# View menu, just before it opens: the tick items show the current state.
func _view_states() -> void:
	var pop := view_menu.get_popup()
	pop.set_item_checked(pop.get_item_index(1), bool(panels.dock_on["top"]))
	pop.set_item_checked(pop.get_item_index(2), bool(panels.dock_on["bottom"]))
	pop.set_item_checked(pop.get_item_index(4), bool(_setting("show_fx_icons", true)))


func _on_view_menu(id: int) -> void:
	match id:
		0:
			panels.toggle_menu()
		1:
			panels.set_dock_enabled("top", not bool(panels.dock_on["top"]))
		2:
			panels.set_dock_enabled("bottom", not bool(panels.dock_on["bottom"]))
		3:
			panels.reset_layout()
		4:
			if set_setting.is_valid():
				set_setting.call("show_fx_icons", not bool(_setting("show_fx_icons", true)))


func _on_help_menu(_id: int) -> void:
	panels.toggle_help()


# Ctrl+N / Ctrl+O / Ctrl+S / Ctrl+Shift+S, in both modes. Save as is checked
# first: Ctrl+Shift+S also matches Ctrl+S. True if the event was one of them.
func _file_keys(event: InputEvent) -> bool:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return false
	if event.is_action_pressed("scene_save_as"):
		_on_save_as()
	elif event.is_action_pressed("scene_save"):
		_on_save()
	elif event.is_action_pressed("scene_open"):
		_on_open()
	elif event.is_action_pressed("scene_new"):
		_on_new()
	else:
		return false
	return true


# The scene being edited, in the top bar.
func _update_title() -> void:
	var t := ("*" if unsaved else "") + (loaded_scene if loaded_scene != "" else "Untitled")
	if title_label != null:
		title_label.text = t
	if active and base_title != "":
		get_window().title = t + " - " + base_title
	_update_chip()


# The status chip and the Play-mode banner: which scene is edited, which one the
# players see. Amber with a Show button when they differ.
func _update_chip() -> void:
	if chip_label == null:
		return
	var edited := loaded_scene if loaded_scene != "" else "Untitled"
	var state := "%s|%s|%s|%s" % [loaded_scene, shown_scene, unsaved, edit_mode]
	if state == chip_state:
		return
	chip_state = state
	if log_scene != loaded_scene:
		log_scene = loaded_scene
		_show_log()
	var same := loaded_scene != "" and loaded_scene == shown_scene
	chip_label.text = "Viewing: %s%s  •  Players on: %s" % ["*" if unsaved else "", edited,
			shown_scene if shown_scene != "" else "no scene"]
	if same:
		chip_label.remove_theme_color_override("font_color")
	else:
		chip_label.add_theme_color_override("font_color", CHIP_AMBER)
	chip_show.visible = not same
	banner.visible = not edit_mode and not same
	if shown_scene == "":
		banner_label.text = "The players aren't on any scene yet."
		banner_go.visible = false
	else:
		banner_label.text = "Players are on %s. Turn-based mode runs only there." % shown_scene
		banner_go.visible = not same


# The banner's Go to: open the scene the players are on (Save / Don't save / Cancel first).
func _go_to_shown() -> void:
	var n := shown_scene
	if n == "":
		return
	ask_save(func():
		_status("Loading '" + n + "' ...")
		open_scene.call(n))


# The scene now is the saved state (json: as sent to the rules bot; "" = as it is now).
func _mark_saved(json := "") -> void:
	saved_json = json if json != "" else JSON.stringify(_snapshot())
	unsaved = false
	live_base = ""  # another scene, or another name: the first change sends all of it
	live_id = ""
	live_unstored = ""
	_update_title()


# Compares the scene with the saved state. While the GM plays a character the
# view shows the players' scene, so the last answer is kept.
func _check_unsaved() -> void:
	if not active:
		return
	now_json = JSON.stringify(_snapshot())
	var j := now_json
	if undo_pending == null and j == undo_last_json:
		changed_controls.clear()  # those controls changed nothing in the scene (brush size...): they name no step
	var now := j != saved_json
	if now != unsaved:
		unsaved = now
		_update_title()


func has_unsaved() -> bool:
	_check_unsaved()
	return unsaved


func prompt_open() -> bool:
	return save_prompt != null and save_prompt.visible


# Whether every change is stored in Foundry.
func _all_stored() -> bool:
	return not unsaved and live_id == "" and live_unstored == "" and save_pending == ""


# Sends what changed since the last time to the rules bot, which stores it and shows
# it to the players on this scene. Not during a drag or a paint stroke, and one at a
# time: what changes meanwhile goes with the next.
func _live_push() -> void:
	if not active or loaded_scene == "" or not unsaved or live_id != "" or save_pending != "" or view.scene_loading \
			or painting != 0 or Time.get_ticks_msec() < live_after \
			or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		return
	var now: Dictionary = JSON.parse_string(now_json)  # a copy: the view goes on changing its own
	var body := {"live": true, "base": live_base}
	if live_base == "":
		body["scene"] = now["scene"]
		body["logic"] = now["logic"]
	else:
		body["patch"] = {"scene": _scene_diff(live_data["scene"], now["scene"])}
		if now["logic"] != live_data["logic"]:
			body["patch"]["logic"] = now["logic"]
	_push_assets(body)
	live_sent = now
	live_sent_json = now_json
	live_id = scene_uploader.save(loaded_scene, JSON.stringify(body))
	if live_id == "":
		_live_failed("It is too big to save (%d MB at most)." % (SceneUpload.MAX_BYTES / 1048576))


# What differs, key by key: a new value, a removed key, or the part of a list that
# changed (rules-bot/bot.js applyPatch).
func _scene_diff(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := {}
	for k in b:
		if not a.has(k):
			out[k] = {"set": b[k]}
		elif not (a[k] is Array and b[k] is Array):
			if JSON.stringify(a[k]) != JSON.stringify(b[k]):
				out[k] = {"set": b[k]}
		else:
			var x: Array = a[k]
			var y: Array = b[k]
			var least := mini(x.size(), y.size())
			var at := 0
			while at < least and x[at] == y[at]:
				at += 1
			var end := 0
			while end < least - at and x[x.size() - 1 - end] == y[y.size() - 1 - end]:
				end += 1
			if at + end < maxi(x.size(), y.size()):
				out[k] = {"at": at, "cut": x.size() - at - end, "add": y.slice(at, y.size() - end)}
	for k in a:
		if not b.has(k):
			out[k] = {"del": 1}
	return out


# The rules bot took a change over (or needs the whole scene, or failed).
func _on_live(msg: Dictionary) -> void:
	var id := str(msg.get("uploadId", ""))
	scene_uploader.on_saved(id)
	if id != live_id or live_id == "":
		return
	live_id = ""
	if str(msg.get("error", "")) != "":
		_live_failed(str(msg["error"]))
		return
	if bool(msg.get("resend", false)):
		live_base = ""
		_live_push()
		return
	live_base = id
	live_data = live_sent
	saved_json = live_sent_json
	live_unstored = id
	if msg.get("errors") is Array:
		trig_result.text = "\n".join(PackedStringArray(msg["errors"]))  # triggers that won't run until fixed
	_check_unsaved()
	_live_push()


# A change couldn't be saved: the whole scene goes again in a few seconds.
func _live_failed(why: String) -> void:
	live_id = ""
	live_base = ""
	live_unstored = ""
	saved_json = " "
	unsaved = true
	live_after = Time.get_ticks_msec() + 5000
	_update_title()
	_status("Couldn't save the last change: %s Trying again ..." % why)


# Everything is stored: what waited for it goes on.
func _live_done() -> void:
	if live_action.is_valid() and _all_stored() and not has_unsaved():
		var next := live_action
		live_action = Callable()
		next.call()


# Runs action once every change is stored: at once, or in a moment. If that takes
# too long, or the scene has no name yet, Save / Don't save / Cancel asks first.
func ask_save(action: Callable) -> void:
	if loaded_scene == "":
		if has_unsaved():
			_prompt_save(action)
		else:
			action.call()
		return
	_check_unsaved()
	live_action = action
	live_left = LIVE_WAIT
	_live_push()
	_live_done()


# Save that fails stops the action (show_error). While the GM plays a character
# the view holds the players' scene, so Save is unavailable there.
func _prompt_save(action: Callable) -> void:
	prompt_action = action
	if save_prompt == null:
		save_prompt = ConfirmationDialog.new()
		save_prompt.title = "Unsaved changes"
		save_prompt.ok_button_text = "Save"
		save_prompt.add_button("Don't save", false, "dont_save")
		save_prompt.confirmed.connect(_on_prompt_save)
		save_prompt.custom_action.connect(func(a: StringName):
			if str(a) == "dont_save":
				var next := prompt_action
				prompt_action = Callable()
				save_prompt.visible = false
				next.call())
		save_prompt.canceled.connect(func(): prompt_action = Callable())
		add_child(save_prompt)  # not under the GM panels: it also shows while playing a character
	var n := loaded_scene if loaded_scene != "" else "Untitled"
	save_prompt.dialog_text = "Do you want to save the changes to '%s'?" % n
	if not active:
		save_prompt.dialog_text += "\nYou are playing a character: go back to the GM view (%s) to save them." % InputActions.key_text("return_gm")
	save_prompt.get_ok_button().disabled = not active
	save_prompt.popup_centered()


func _on_prompt_save() -> void:
	after_save = prompt_action
	prompt_action = Callable()
	if loaded_scene == "":
		_on_save_as()
	else:
		_save_named(loaded_scene)


# File > Open...: the saved scenes with a search box and a badge on the one shown
# to players; Open loads the picked one, Delete... deletes it (asks first).
func _on_open() -> void:
	get_viewport().gui_release_focus()
	if open_dialog == null:
		open_dialog = ConfirmationDialog.new()
		open_dialog.title = "Open scene"
		open_dialog.ok_button_text = "Open"
		var box := VBoxContainer.new()
		open_dialog.add_child(box)
		open_search = LineEdit.new()
		open_search.placeholder_text = "Search"
		open_search.text_changed.connect(func(_t): _fill_open_list())
		box.add_child(open_search)
		open_list = ItemList.new()
		open_list.custom_minimum_size = Vector2(320, 260)
		open_list.item_activated.connect(func(_i): open_dialog.hide(); _on_open_confirmed())  # double-click opens
		box.add_child(open_list)
		_button(box, "Delete...", _on_open_delete).tooltip_text = "Delete the picked scene and its triggers (asks first). The scene shown to players can't be deleted."
		open_note = _label(box, "")
		open_dialog.confirmed.connect(_on_open_confirmed)
		ui.add_child(open_dialog)
	open_search.text = ""
	_fill_open_list()
	send.call({"type": "scene-list"})  # fresh names; the list refills when they arrive
	open_dialog.popup_centered()


func _fill_open_list() -> void:
	open_list.clear()
	var f := open_search.text.strip_edges().to_lower()
	for n in scene_names:
		if f != "" and not str(n).to_lower().contains(f):
			continue
		var i := open_list.add_item(str(n) + ("   (shown to players)" if n == shown_scene else ""))
		open_list.set_item_metadata(i, n)
	if scene_names.is_empty():
		open_note.text = "No saved scenes yet."
	elif open_list.item_count == 0:
		open_note.text = "No scene matches the search."
	else:
		open_note.text = ""


# The scene picked in the Open dialog, or "".
func _picked_scene() -> String:
	var sel := open_list.get_selected_items()
	return "" if sel.is_empty() else str(open_list.get_item_metadata(sel[0]))


func _on_open_confirmed() -> void:
	var n := _picked_scene()
	if n == "":
		_status("Pick a scene in File > Open... first.")
		return
	ask_save(func():
		_status("Loading '" + n + "' ...")
		open_scene.call(n))


func _on_open_delete() -> void:
	var n := _picked_scene()
	if n == "":
		open_note.text = "Pick the scene to delete first."
		return
	if n == shown_scene:
		open_note.text = "That scene is shown to the players. Show another scene before deleting it."
		return
	if delete_dialog == null:
		delete_dialog = ConfirmationDialog.new()
		delete_dialog.title = "Delete scene"
		delete_dialog.ok_button_text = "Delete"
		delete_dialog.confirmed.connect(func():
			send.call({"type": "scene-delete", "name": str(delete_dialog.get_meta("scene"))})
			_status("Deleting ..."))
		open_dialog.add_child(delete_dialog)  # opens over the Open dialog
	delete_dialog.set_meta("scene", n)
	delete_dialog.dialog_text = "Delete the saved scene '%s' with its triggers, creatures and items? This can't be undone from here." % n
	delete_dialog.popup_centered()


# File > Save as...: asks for the name; a saved scene's name asks before
# replacing it. then_show: Show to players once it is saved.
func _on_save_as(then_show := false, new_scene := false) -> void:
	get_viewport().gui_release_focus()
	save_then_show = then_show
	save_new = new_scene
	if save_dialog == null:
		save_dialog = ConfirmationDialog.new()
		save_dialog.title = "Save as"
		save_dialog.ok_button_text = "Save"
		var box := VBoxContainer.new()
		save_dialog.add_child(box)
		_label(box, "Scene name")
		save_edit = LineEdit.new()
		save_edit.placeholder_text = "e.g. tavern"
		save_edit.custom_minimum_size = Vector2(260, 0)
		box.add_child(save_edit)
		save_dialog.register_text_enter(save_edit)  # Enter saves
		save_dialog.confirmed.connect(_on_save_as_confirmed)
		save_dialog.canceled.connect(func(): after_save = Callable())  # cancelled: nothing waits for a save
		ui.add_child(save_dialog)
		replace_dialog = ConfirmationDialog.new()
		replace_dialog.title = "Save as"
		replace_dialog.ok_button_text = "Replace"
		replace_dialog.confirmed.connect(func(): _save_as_named(str(replace_dialog.get_meta("scene"))))
		replace_dialog.canceled.connect(func(): after_save = Callable())
		ui.add_child(replace_dialog)
	save_dialog.title = "New scene" if save_new else "Save as"
	save_dialog.ok_button_text = "Create" if save_new else "Save"
	save_edit.text = "" if save_new else loaded_scene
	save_dialog.popup_centered()


func _on_save_as_confirmed() -> void:
	# The name as the rules bot stores it (bot.js sceneFileName), so "my inn" asks before replacing "my-inn".
	var n := "-".join(save_edit.text.strip_edges().split(" ", false))
	n = RegEx.create_from_string("[^A-Za-z0-9_-]").sub(n, "", true).left(60)
	if n == "":
		_status("Type a name for the scene (File > Save as...).")
		after_save = Callable()
		return
	if (save_new or n != loaded_scene) and scene_names.has(n):
		replace_dialog.set_meta("scene", n)
		replace_dialog.dialog_text = "'%s' already exists. Do you want to replace it?" % n
		replace_dialog.popup_centered()
		return
	_save_as_named(n)


func _save_as_named(n: String) -> void:
	if save_new:
		save_new = false
		_new_scene()
	_save_named(n, save_then_show)


func _use_tool(id: String) -> void:
	tool = id
	if builder != null:
		builder.cancel()
		builder.set_help(id)
	if tool_buttons.has(id):
		tool_buttons[id].button_pressed = true
	painting = 0
	effect_placed = false
	_tool_panels()
	if TOOL_PANEL.has(id):
		panels.context(TOOL_PANEL[id])  # window 1 shows that tool's settings
	_update_preview(get_viewport().get_mouse_position())


# Every panel of the layer in use is available (nothing hides behind a tool);
# the Main panel shows in both layers.
func _tool_panels() -> void:
	panels.set_mode("scene" if edit_mode else "play")
	for id in ["dm.structure", "dm.paint", "dm.objects", "dm.light_sound", "dm.generator", "dm.world"]:
		panels.set_wanted(id, edit_mode)
	for id in ["dm.enemies", "dm.content", "dm.triggers", "dm.turns"]:
		panels.set_wanted(id, not edit_mode)


# A play tool that marks the map (trigger zones, checkpoints, spawn) is in use.
func _play_marking() -> bool:
	return not edit_mode and tool in ["trigger", "checkpoint", "spawn"]


func _set_edit_mode(on: bool) -> void:
	edit_mode = on
	_update_chip()  # the banner shows in Play mode only
	painting = 0
	orbit_button = 0
	if mode_buttons.has(on):
		mode_buttons[on].button_pressed = true
	if keys_label != null:
		keys_label.text = InputActions.help_text("gm_scene" if on else "gm_play")  # from the action registry (F1 shows the same)
	# The Main panel shows the layer in use; tools come back as they were.
	if build_box != null:
		build_box.visible = on
		play_box.visible = not on
	if cursor_bar != null:
		cursor_bar.visible = on
	if tool_buttons.has("gm"):
		if on:
			_set_cursor(cursor)
		else:
			_use_tool("gm")
	if on and active:
		send.call({"type": "scene-list"})  # keep the lists fresh (replaces the Refresh buttons)
		send.call({"type": "texture-list"})
	if not on:
		preview.visible = false
	if content != null:
		content.armed = ""
	_tool_panels()
	prop_drag = -1
	dragging = false
	box_start = null
	target_mode = false
	if box_rect != null:
		box_rect.visible = false
	if on:
		ring.visible = false
		for r in rings:
			(r as Node3D).visible = false


# The rules bot found {name, generate} files in its import folder (an AI or a
# person wrote them; see LLM.md): generate each and save it, without touching
# the scene being edited.
func _generate_requests(list) -> void:
	if not list is Array:
		return
	var made := []
	for r in list.slice(0, 20):
		if not r is Dictionary or not r.get("settings") is Dictionary or str(r.get("name", "")) == "":
			continue
		var opts := DmGenerator.Gen.clean(r["settings"])
		var sd = r["settings"].get("seed")
		opts["seed"] = int(sd) if sd is float or sd is int else randi() % 100000
		var data: Dictionary = DmGenerator.Gen.generate(opts)["scene"]
		# In pieces, like File > Save (scene_upload.gd).
		if scene_uploader.save(str(r["name"]), JSON.stringify({"scene": data, "logic": {}})) == "":
			_status("Generated scene '%s' is too big to save (%d MB at most)." % [str(r["name"]), SceneUpload.MAX_BYTES / 1048576])
			continue
		_push_assets(data)
		made.append(str(r["name"]))
	if not made.is_empty():
		_status("Generated from the import folder: " + ", ".join(PackedStringArray(made)))


# The rules bot puts the asset library files this scene uses into Foundry now
# (asset_cache.gd), so players without the library can download them.
func _push_assets(data: Dictionary) -> void:
	var ac = AssetCache.instance
	if ac != null:
		ac.push(ac.scene_files(data))


# Ctrl+S: changes save by themselves; a scene without a name asks for one.
func _on_save() -> void:
	if loaded_scene == "":
		_on_save_as()
		return
	ask_save(func(): _status("Everything is saved (changes save by themselves)."))


# Sends the scene to the rules bot under name n, in pieces (scene_upload.gd): one
# message bigger than 64 KB never left this computer. then_show: show it to the
# players once the bot confirms the save ("scene-saved").
func _save_named(n: String, then_show := false) -> void:
	var data := view.to_data()
	save_pending = n
	save_source = loaded_scene
	save_pending_json = JSON.stringify({"scene": data, "logic": _logic_data()})  # the same form as _snapshot()
	save_retry = [n, then_show]
	show_after_save = then_show
	save_note = "" if data["textures"].size() < SceneView.MAX_PALETTE else \
		"  Note: a scene keeps at most %d texture looks (texture + size + turn + tint); the rest are saved plain." % SceneView.MAX_PALETTE
	save_upload_id = scene_uploader.save(n, save_pending_json)
	if save_upload_id == "":
		_save_failed(n, "It is too big to save (%d MB at most)." % (SceneUpload.MAX_BYTES / 1048576))
		return
	_status(("Saving '%s', then showing it to the players ..." if then_show else "Saving '%s' ...") % n + save_note)
	_push_assets(data)


# The save's pieces are going out (scene_upload.gd).
func _on_scene_upload_progress(n: String, pct: int) -> void:
	if live_id != "" and n == loaded_scene:
		return  # changes save quietly
	var text := ("Saving '%s' in Foundry ..." % n) if pct >= 100 else ("Saving '%s' ... %d%%" % [n, pct])
	_status(text + (save_note if n == save_pending else ""))


# The pieces couldn't go out, or the rules bot didn't answer in time.
func _on_scene_upload_failed(n: String, why: String) -> void:
	if n == save_pending:
		_save_failed(n, why)
	elif live_id != "" and n == loaded_scene:
		_live_failed(why)
	else:
		_status("Couldn't save scene '%s'. %s" % [n, why])


# A save failed: nothing waits for it any more, the changes and the "*" stay.
func _save_failed(n: String, reason: String) -> void:
	save_pending = ""
	save_upload_id = ""
	show_after_save = false
	after_save = Callable()
	live_id = ""  # the uploads were stopped
	live_base = ""
	_fail_dialog("Save failed", "Couldn't save scene '%s'. %s\nYour changes are kept (the title still shows *)." % [n, reason])


# Says why a save or show failed. Retry runs the same File > Save (and Show to
# players, if that was asked) again; Close just closes.
func _fail_dialog(title: String, text: String) -> void:
	_status(text.replace("\n", " "))
	if save_fail_dialog == null:
		save_fail_dialog = ConfirmationDialog.new()
		save_fail_dialog.ok_button_text = "Retry"
		save_fail_dialog.cancel_button_text = "Close"
		save_fail_dialog.confirmed.connect(func(): _save_named(str(save_retry[0]), bool(save_retry[1])))
		ui.add_child(save_fail_dialog)
	save_fail_dialog.title = title
	save_fail_dialog.dialog_text = text
	save_fail_dialog.popup_centered()


# File > Show to players: save the scene being edited, then show it (a scene
# that was never saved asks for its name first).
func _on_show_to_players() -> void:
	if loaded_scene == "":
		_on_save_as(true)
		return
	var n := loaded_scene
	save_retry = [n, true]
	ask_save(func():
		show_pending = n
		show_wait = SHOW_WAIT
		_status("Showing '%s' to the players ..." % n)
		send.call({"type": "scene-show", "name": n}))


# File > New: asks Save / Don't save / Cancel first when there are unsaved changes.
func _on_new() -> void:
	ask_save(func(): _on_save_as(false, true))


func _new_scene() -> void:
	builder.clear_selection()
	view.clear()
	view.door_open.clear()
	builder.sync_sky()
	fx_panel.sync()
	_set_logic({})
	_redraw_logic()
	loaded_scene = ""
	_mark_saved()
	_undo_forget()
	_status("Started a new, empty scene.")


# ---------------- Picking ----------------

# Where the mouse points on the ground (y = 0), or null.
# Room, Door and Roof tools (dm_builder.gd). True if the event was theirs.
func _builder_input(event: InputEvent) -> bool:
	if event is InputEventKey and event.pressed and not event.echo:
		# Only keys that can change the scene get an undo copy (not WASD panning).
		var edits := ""
		for a in ["delete", "finish_shape", "rotate", "group", "ungroup"]:
			if edits == "" and event.is_action_pressed(a):
				edits = {"delete": "Delete", "finish_shape": "Close room outline", "rotate": "Turn", "group": "Group", "ungroup": "Ungroup"}[a]
		if edits != "":
			undo_mark(edits)
		var used: bool = builder.key(tool, event)
		if edits != "":
			undo_commit()
		return used
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		var p = _ground_point(event.position)
		if p == null:
			return true
		if event.pressed:
			undo_mark(_edit_label(event.button_index == MOUSE_BUTTON_RIGHT))
			builder.press(tool, p, event.button_index == MOUSE_BUTTON_RIGHT)
			undo_commit(true)  # a room drawn by clicks finishes later, on another click
		else:
			builder.release(tool, p)
			undo_commit()
		return true
	if event is InputEventMouseMotion:
		var p = _ground_point(event.position)
		if p != null:
			builder.motion(tool, p)
		return false  # the camera and others still see the motion
	return false


# The squares a brush of the chosen size covers around c.
func _brush_cells(c: Vector2i) -> Array:
	var n := int(brush_spin.value) if brush_spin != null else 1
	var lo := -(n - 1) / 2
	var out: Array = []
	for dz in range(lo, lo + n):
		for dx in range(lo, lo + n):
			out.append(c + Vector2i(dx, dz))
	return out


func _ground_point(screen: Vector2):
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	# The DM works on one level at a time (Build panel): clicks land on it.
	return Plane(Vector3.UP, view.edit_level).intersects_ray(from, dir)


# Where the mouse ray meets the terrain (the build level's plane without one).
func _terrain_point(screen: Vector2):
	var t = view.terrain
	if t == null:
		return _ground_point(screen)
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var prev := from
	for i in 2000:
		var q := from + dir * 0.25 * (i + 1)
		if q.y <= t.height_at(q.x, q.z):
			var a := prev
			var b := q
			for k in 10:
				var m := (a + b) / 2.0
				if m.y <= t.height_at(m.x, m.z):
					b = m
				else:
					a = m
			return b
		prev = q
	return _ground_point(screen)


# Objects: where the mouse ray first meets what stands on the build level. On
# the ground storey that is the terrain, or a building's floor standing on it
# (terrain_y, the same rule add_prop uses); higher up, the build level's plane.
func _surface_point(screen: Vector2):
	if view.terrain == null or view.edit_level > 0.01:
		return _ground_point(screen)
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var prev := from
	for i in 2000:
		var q := from + dir * 0.25 * (i + 1)
		if q.y <= view.terrain_y(Vector2(q.x, q.z)):
			var a := prev
			var b := q
			for k in 10:
				var m := (a + b) / 2.0
				if m.y <= view.terrain_y(Vector2(m.x, m.z)):
					b = m
				else:
					a = m
			return b
		prev = q
	return _ground_point(screen)


# Terrain tool: shapes the ground every frame while a button is held.
func _terrain_stroke(delta: float) -> void:
	var held := MOUSE_BUTTON_LEFT if painting == 1 else MOUSE_BUTTON_RIGHT
	if not Input.is_mouse_button_pressed(held):
		_end_drag(get_viewport().get_mouse_position())
		return
	if view.edit_level > 0.01:
		_status("The terrain lies on level 0: set the build level to 0 to shape it.")
		return
	var p = _terrain_point(get_viewport().get_mouse_position())
	if p == null:
		return
	if view.terrain == null:
		view.ensure_terrain(Vector2(p.x, p.z), TERRAIN_MARGIN_M / Models.SQUARE)
		_status("Made terrain under the scene. Hold left to raise, right to lower.")
	var amount: float = builder.terrain_strength.value / Models.SQUARE * delta * (1.0 if painting == 1 else -1.0)
	if view.terrain.brush(Vector2(p.x, p.z), builder.terrain_radius.value / Models.SQUARE, amount):
		terrain_dirty = true
	terrain_timer -= delta
	if terrain_dirty and terrain_timer <= 0.0:
		view.rebuild_terrain()
		terrain_dirty = false
		terrain_timer = TERRAIN_REDRAW


func _cell_of(p: Vector3) -> Vector2i:
	return Vector2i(roundi(p.x), roundi(p.z))


# The grid edge nearest to a point: {x, z, axis}. axis "x" = wall runs along X.
func _edge_of(p: Vector3) -> Dictionary:
	var c := _cell_of(p)
	var fx := p.x - c.x
	var fz := p.z - c.y
	if absf(fx) > absf(fz):
		return {"x": c.x + (0.5 if fx >= 0.0 else -0.5), "z": float(c.y), "axis": "z"}
	return {"x": float(c.x), "z": c.y + (0.5 if fz >= 0.0 else -0.5), "axis": "x"}


func _apply(screen: Vector2, erase: bool) -> void:
	if tool == "terrain":
		return  # shaped in _process while the button is held (_terrain_stroke)
	var p = _ground_point(screen)
	if p == null:
		return
	var c := _cell_of(p)
	var e := _edge_of(p)
	if tool == "trigger":
		for bc in _brush_cells(c):
			_paint_zone(bc, not erase)
		return
	if tool == "spawn":
		view.spawn = null if erase else Vector3(snappedf(p.x, 0.05), view.edit_level, snappedf(p.z, 0.05))
		_redraw_logic()
		_status("Spawn point removed." if erase else "Spawn point set. Save the scene to keep it.")
		return
	if tool == "checkpoint":
		if not checkpoint_placed:
			checkpoint_placed = true
			_place_checkpoint(c, not erase)
		return
	if tool == "paint":
		_paint(screen, p, erase)
		return
	if tool == "floor" and _floor_mode() > 0:
		if effect_placed:
			return  # once per click
		effect_placed = true
		var g2 := Vector2(p.x, p.z)
		if erase:
			if view.remove_ground(view.ground_index_at(g2, view.edit_level)):
				_status("Removed the filled area under the mouse.")
		elif _floor_mode() == 1:
			var res := view.fill_area(g2, view.edit_level, false)
			if res["open"] or res["shapes"].is_empty():
				_status("That spot isn't closed in by walls (or the area is too big to fill). Nothing filled.")
			else:
				view.add_grounds(res["shapes"], _new_spec("floor"), view.edit_level, false)
				_status("Filled the walled area.")
		else:
			box_from = p
		return
	if tool == "objects":
		var sp = _surface_point(screen)
		if sp != null:
			_object_click(sp, erase, screen)
		return
	if tool == "light" or tool == "sound":
		if not effect_placed:
			effect_placed = true  # one per click
			_status(fx_panel.place(Vector3(p.x, view.edit_level, p.z), tool, erase))
		return
	if erase:
		# Right-drag erases what the tool places; otherwise it takes an effect
		# first, then an object, the wall on the nearest edge, the roof or the floor.
		if tool == "floor":
			for bc in _brush_cells(c):
				view.remove_floor(bc.x, bc.y)
		elif tool == "effect":
			view.remove_effect(c.x, c.y, Effects.SCENE_EFFECTS[maxi(effect_list.selected, 0)])
		elif not _erase_top_effect(c) and not view.remove_prop(view.prop_at(p)) \
				and not view.remove_wall(e["x"], e["z"], e["axis"]) and not view.remove_roof(c.x, c.y):
			for bc in _brush_cells(c):
				view.remove_roof(bc.x, bc.y)
				view.remove_floor(bc.x, bc.y)
	elif tool == "effect":
		if not effect_placed:
			effect_placed = true
			view.add_effect(c.x, c.y, Effects.SCENE_EFFECTS[maxi(effect_list.selected, 0)], effect_rot)
	elif tool == "floor":
		var spec := _new_spec("floor")
		for bc in _brush_cells(c):
			view.add_floor(bc.x, bc.y, spec)


func _update_preview(screen: Vector2) -> void:
	if prop_preview != null:
		prop_preview.visible = false
	if ceil_lines != null:
		ceil_lines.visible = false
	if not active or not (edit_mode or _play_marking()) or tool in ["paint", "light", "sound", "select", "terrain"] or tool in DmBuilder.TOOLS:
		preview.visible = false
		return
	var p = _ground_point(screen)
	if p == null:
		preview.visible = false
		return
	if tool == "floor" and _floor_mode() > 0:
		preview.visible = false
		if _floor_mode() == 2 and box_from != null:
			_show_box(Vector2(box_from.x, box_from.z), Vector2(p.x, p.z))
		return
	if tool == "objects":
		preview.visible = false
		if prop_drag < 0:
			var pl := _placement(screen)
			if not pl.is_empty():
				_show_prop_preview(pl)
				_show_ceiling(pl.get("ceil"))
		return
	if tool == "floor" or tool == "trigger" or tool == "checkpoint":
		var c := _cell_of(p)
		preview.mesh = view.floor_mesh
		preview.position = Vector3(c.x, SceneView.FLOOR_THICK, c.y)
		preview.rotation.y = 0.0
	elif tool == "effect":
		# A low bar on the square's back edge shows which way the effect faces
		# (a waterfall's water falls along that edge).
		var c := _cell_of(p)
		if effect_bar == null:
			effect_bar = BoxMesh.new()
			effect_bar.size = Vector3(0.9, 0.3, 0.15)
		preview.mesh = effect_bar
		preview.rotation.y = effect_rot
		preview.position = Vector3(c.x, 0.15, c.y) + Vector3(0, 0, -0.4).rotated(Vector3.UP, effect_rot)
	else:
		preview.rotation.y = 0.0
		var e := _edge_of(p)
		preview.mesh = view.wall_mesh_x if e["axis"] == "x" else view.wall_mesh_z
		preview.position = Vector3(e["x"], SceneView.WALL_HEIGHT / 2.0, e["z"])
	preview.visible = true


# ---------------- Input ----------------

# Tab switches modes even when a box or button has keyboard focus: Godot would
# otherwise use Tab to move focus between controls, so the switch silently did
# nothing (the owner saw the enemy panel "not appear" until a restart).
func _input(event: InputEvent) -> void:
	if active and not InputActions.modal_open and _file_keys(event):
		get_viewport().set_input_as_handled()  # Ctrl+N/O/S work while typing too
		return
	if not active or not event.is_action_pressed("mode_switch"):
		return
	if InputActions.is_typing(self):
		return  # typing: Tab belongs to the text box
	get_viewport().gui_release_focus()
	_set_edit_mode(not edit_mode)
	get_viewport().set_input_as_handled()


# The typing guard (no GM hotkey while a text field has focus) is InputActions.is_typing().


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT] \
			and get_viewport().gui_get_hovered_control() != null:
		get_viewport().set_input_as_handled()  # the wheel over a panel never zooms or turns the map
		return
	if event is InputEventMouseButton and event.pressed:
		get_viewport().gui_release_focus()  # clicking the map leaves the name box
	if _orbit_input(event):
		get_viewport().set_input_as_handled()
		return
	if _camera_keys(event):
		get_viewport().set_input_as_handled()
		return
	if _file_keys(event):
		get_viewport().set_input_as_handled()
		return
	if (edit_mode or _play_marking()) and _undo_input(event):
		get_viewport().set_input_as_handled()
		return
	if edit_mode and stamp != null and _stamp_input(event):
		get_viewport().set_input_as_handled()
		return
	if not edit_mode and (event.is_action_pressed("turn_toggle") or event.is_action_pressed("turn_next")) \
			and not InputActions.is_typing(self):
		if event.is_action_pressed("turn_toggle"):
			_on_turn_toggle()
		else:
			_on_turn_next()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and edit_mode and tool == "objects" and event.shift_pressed \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		# (macOS turns Shift+wheel into sideways scrolling)
		_resize_object(1.1 if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT] else 1.0 / 1.1)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and edit_mode and (event.ctrl_pressed or event.meta_pressed) \
			and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		# Ctrl+wheel turns 15° in Scene mode (wheel up: the same way as R).
		_wheel_turn(1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed \
			and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		_zoom_at(event.position, 0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1)
		_update_preview(event.position)
	elif edit_mode and stamp == null and not InputActions.is_typing(self) and _scene_keys(event):
		get_viewport().set_input_as_handled()
	elif edit_mode and tool in DmBuilder.TOOLS and not InputActions.is_typing(self) \
			and _builder_input(event):
		get_viewport().set_input_as_handled()
	elif edit_mode and event.is_action_pressed("delete") and not InputActions.is_typing(self):
		undo_mark("Delete")
		builder.delete_selection()  # Select handles its own keys above; this covers every other Scene tool
		undo_commit()
		get_viewport().set_input_as_handled()
	elif (edit_mode or _play_marking()) and event.is_action_pressed("cancel") and not InputActions.is_typing(self):
		# Esc, one step at a time: (a tool cancels its own action above) back to
		# Select, then (Select deselects above) close the panel menu.
		if edit_mode and tool != "select":
			_set_tool("select")
		elif not edit_mode:
			_use_gm_tool("select")  # leaves the trigger, checkpoint or spawn tool
		elif panels.menu.visible:
			panels.menu.visible = false
		else:
			return
		get_viewport().set_input_as_handled()
	elif edit_mode and tool in ["objects", "effect"] and event.is_action_pressed("rotate") and not InputActions.is_typing(self):
		# Place cursor: R turns the next object or effect (Select turns the picked things above).
		# Shift+R (rotate_back) also matches rotate: it turns the other way.
		var step := -PI / 2.0 if event.is_action_pressed("rotate_back") else PI / 2.0
		if tool == "objects":
			_turn_object(-1 if step < 0.0 else 1)
			get_viewport().set_input_as_handled()
			return
		# Turn new effects, and the effect under the mouse if there is one.
		effect_rot = wrapf(effect_rot - step, -PI, PI)
		var p = _ground_point(get_viewport().get_mouse_position())
		if p != null:
			var c := _cell_of(p)
			# The selected kind if it's on that square, else the first one there.
			var key := SceneView.effect_key(c.x, c.y, Effects.SCENE_EFFECTS[maxi(effect_list.selected, 0)])
			if not view.effects.has(key) and not view.effects_at(c.x, c.y).is_empty():
				key = view.effects_at(c.x, c.y)[0]
			if view.effects.has(key):
				# Turn that effect from its own facing; new ones follow it.
				effect_rot = wrapf(float(view.effects[key]["rot"]) - step, -PI, PI)
				view.add_effect(c.x, c.y, view.effects[key]["kind"], effect_rot)
		_update_preview(get_viewport().get_mouse_position())
		get_viewport().set_input_as_handled()
	elif not edit_mode and not _play_marking() and _gm_input(event):
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and (edit_mode or _play_marking()):
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				painting = 1 if event.button_index == MOUSE_BUTTON_LEFT else 2
				effect_placed = false
				checkpoint_placed = false
				drag_cells = {}
				drag_grounds = 0
				drag_squares = {}
				undo_mark(_edit_label(painting == 2))
				_apply(event.position, painting == 2)
			else:
				_end_drag(event.position)
	elif event is InputEventMouseMotion:
		_update_preview(event.position)
		if painting != 0 and (edit_mode or _play_marking()):
			# A button released over the panel never reaches us; check it's still held.
			var held := MOUSE_BUTTON_LEFT if painting == 1 else MOUSE_BUTTON_RIGHT
			if Input.is_mouse_button_pressed(held):
				_apply(event.position, painting == 2)
			else:
				_end_drag(event.position)


func _process(delta: float) -> void:
	if not active:
		return
	if show_pending != "":
		show_wait -= delta
		if show_wait <= 0.0:
			var n := show_pending
			show_pending = ""
			_fail_dialog("Show failed", "Couldn't show scene '%s' to the players. The rules bot didn't answer; check that it is running and connected to Foundry." % n)
	dirty_timer -= delta
	if dirty_timer <= 0.0:
		dirty_timer = DIRTY_CHECK
		_check_unsaved()
		_live_push()
		_update_chip()  # shown_scene also arrives with the rules bot's positions
	if live_action.is_valid():
		live_left -= delta
		if live_left <= 0.0:
			var waiting := live_action
			live_action = Callable()
			_prompt_save(waiting)
		else:
			_live_done()
	if npc_dress != "" and npc_dress != "?" and enemies.has(npc_dress):
		# The NPC just placed has arrived: select it and open the character editor.
		var id := npc_dress
		npc_dress = ""
		_select(id)
		edit_look.call(id)
	if not icon_queue.is_empty():
		# Texture pictures for the list, one per frame so opening doesn't stall.
		var item: Array = icon_queue.pop_front()
		_set_tex_icon(item[0], item[1])
	if edit_mode and tool == "terrain" and painting != 0:
		_terrain_stroke(delta)
	_glide_step(delta)
	# Don't pan while the DM is typing (a scene name, a script, a number), nor
	# while Ctrl is held (Ctrl+S, Ctrl+D and Ctrl+A are shortcuts, not panning).
	if InputActions.is_typing(self):
		return
	var dir := Vector3.ZERO
	if Input.is_action_pressed("pan_forward"):
		dir.z -= 1
	if Input.is_action_pressed("pan_back"):
		dir.z += 1
	if Input.is_action_pressed("pan_left"):
		dir.x -= 1
	if Input.is_action_pressed("pan_right"):
		dir.x += 1
	if dir != Vector3.ZERO and not _ctrl_held():
		# Forward is where the camera faces; the fast-pan key (Shift) moves faster.
		_stop_glide()  # panning takes over from a Q / E / F / Home glide
		var speed := PAN_SPEED * (FAST_PAN if Input.is_action_pressed("pan_fast") else 1.0) * float(_setting("gm_pan_speed", 1.0))
		focus += dir.normalized().rotated(Vector3.UP, cam_yaw) * speed * (zoom / ZOOM_DEFAULT) * delta
		_update_camera()
		_update_preview(get_viewport().get_mouse_position())
	_update_gm(delta)


func _update_camera() -> void:
	# Orbits the focus point: cam_yaw turns around it, cam_pitch tilts (the
	# default is the old bird's-eye view, tilted slightly so walls read as walls).
	var dist := zoom * CAM_DIST_PER_ZOOM
	var flat := cos(cam_pitch) * dist
	camera.position = focus + Vector3(sin(cam_yaw) * flat, sin(cam_pitch) * dist, cos(cam_yaw) * flat)
	if cam_pitch > 1.5:
		camera.look_at(focus, Vector3(-sin(cam_yaw), 0, -cos(cam_yaw)))  # straight down: keep "up" forward
	else:
		camera.look_at(focus, Vector3.UP)


# Middle drag turns and tilts the camera, in both modes. The right button never
# moves the camera (docs/ui-rules.md rule 6, decision D3).
# Returns true when it used the event.
func _orbit_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		if event.pressed:
			if orbit_button != 0:
				return true
			orbit_button = event.button_index
			orbit_from = event.position
			orbit_moved = false
			return true
		if event.button_index != orbit_button:
			return false
		orbit_button = 0
		return true
	if event is InputEventMouseMotion and orbit_button != 0:
		if not Input.is_mouse_button_pressed(orbit_button):
			orbit_button = 0  # released over a panel, where we never saw it
			return false
		if not orbit_moved and event.position.distance_to(orbit_from) < 5.0:
			return true
		orbit_moved = true
		_stop_glide()
		var speed := ORBIT_SPEED * float(_setting("gm_orbit_speed", 1.0))
		var dy: float = -event.relative.y if bool(_setting("gm_invert_orbit", false)) else event.relative.y
		cam_yaw = wrapf(cam_yaw - event.relative.x * speed, -PI, PI)
		cam_pitch = clampf(cam_pitch + dy * speed, CAM_PITCH_MIN, CAM_PITCH_MAX)
		_update_camera()
		_update_preview(event.position)
		return true
	return false


# ---------------- GM camera: keys, zoom, glides (job J3) ----------------

# A Settings value (settings.gd), or the fallback before main has set `setting`.
func _setting(key: String, fallback):
	if setting.is_valid():
		return setting.call(key)
	return fallback


# Ctrl (Cmd on macOS) held: camera keys stay quiet so Ctrl+S, Ctrl+D, Ctrl+A work.
func _ctrl_held() -> bool:
	return Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META)


# Wheel zoom toward the cursor: the ground point under the mouse stays under it
# (focus and camera scale about that point). Over the sky, or a point far out
# on the horizon, it zooms toward the screen centre as before.
func _zoom_at(screen: Vector2, factor: float) -> void:
	_stop_glide()
	var to := clampf(zoom * factor, ZOOM_MIN, ZOOM_MAX)
	var k := to / zoom
	var p = _ground_point(screen)
	if p != null and (p - focus).length() < ZOOM_MAX * 3.0:
		var keep_y := focus.y
		focus = p + (focus - p) * k
		focus.y = keep_y
	zoom = to
	_update_camera()


# Q / E turn, F frames the selection, Home resets the view. Both modes; not
# while typing or while Ctrl is held. Returns true when it used the event.
func _camera_keys(event: InputEvent) -> bool:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return false
	if InputActions.is_typing(self) or _ctrl_held():
		return false
	if k.is_action_pressed("cam_turn_left"):
		_turn_camera(1)
	elif k.is_action_pressed("cam_turn_right"):
		_turn_camera(-1)
	elif k.is_action_pressed("frame_selection"):
		_frame_selection()
	elif k.is_action_pressed("view_reset"):
		_reset_view()
	else:
		return false
	return true


# dir +1 (Q): the view turns left; -1 (E): right. It turns to the next 45 degree
# mark, so after a free middle-drag turn the view lines up with the grid again.
# A second press during a turn adds to where that turn is heading.
func _turn_camera(dir: int) -> void:
	var gliding := not cam_glide.is_empty()
	var base: float = float(cam_glide["yaw1"]) if gliding else cam_yaw
	var steps := base / CAM_TURN_STEP
	var target: float
	if dir > 0:
		target = (floorf(steps + 0.001) + 1.0) * CAM_TURN_STEP
	else:
		target = (ceilf(steps - 0.001) - 1.0) * CAM_TURN_STEP
	var to_pitch: float = float(cam_glide["pitch1"]) if gliding else cam_pitch
	var to_focus: Vector3 = cam_glide["focus1"] if gliding else focus
	var to_zoom: float = float(cam_glide["zoom1"]) if gliding else zoom
	_glide_to(target, to_pitch, to_focus, to_zoom, CAM_GLIDE_TIME)


# F: centre on the selection and zoom so it fills about half the view.
# Scene mode: the things picked with Select. Play mode: the selected enemies,
# else the player character clicked on the map. Nothing selected: a status line.
func _frame_selection() -> void:
	var box = _selection_box()
	if box == null:
		var msg := "Nothing is selected, so %s has nothing to frame." % InputActions.key_text("frame_selection")
		if edit_mode:
			_status(msg)
		else:
			_gm_status(msg)
		return
	var b: AABB = box
	var size := maxf(maxf(b.size.x, b.size.z), 2.0)  # a single object still gets room around it
	# Godot's field of view is vertical by default: at this distance the
	# selection takes about half the view's height.
	var dist := size / tan(deg_to_rad(camera.fov) * 0.5)
	var gliding := not cam_glide.is_empty()
	var yaw: float = float(cam_glide["yaw1"]) if gliding else cam_yaw
	var pitch: float = float(cam_glide["pitch1"]) if gliding else cam_pitch
	_glide_to(yaw, pitch, b.get_center(), clampf(dist / CAM_DIST_PER_ZOOM, ZOOM_MIN, ZOOM_MAX), FRAME_GLIDE_TIME)


# The box around what F frames, or null when nothing is selected.
func _selection_box():
	if edit_mode:
		if builder.sel.is_empty():
			return null
		var r: Rect2 = builder.sel_rect()
		return AABB(Vector3(r.position.x, focus.y, r.position.y), Vector3(r.size.x, 0.0, r.size.y))
	var nodes: Array = []
	for id in selection:
		if enemies.has(id):
			nodes.append(enemies[id]["node"])
	if nodes.is_empty() and selected_player != "" and others.has(selected_player):
		nodes.append(others[selected_player]["node"])
	if nodes.is_empty():
		return null
	var box := AABB((nodes[0] as Node3D).global_position, Vector3.ZERO)
	for n in nodes:
		box = box.expand((n as Node3D).global_position)
	return box


# Home: the default angle and zoom; the focus point stays where it is.
func _reset_view() -> void:
	var yaw := cam_yaw - wrapf(cam_yaw, -PI, PI)  # the nearest full turn: the short way round to "north"
	_glide_to(yaw, CAM_PITCH_DEFAULT, focus, ZOOM_DEFAULT, FRAME_GLIDE_TIME)


func _glide_to(yaw: float, pitch: float, to_focus: Vector3, to_zoom: float, time: float) -> void:
	cam_glide = {"yaw0": cam_yaw, "yaw1": yaw, "pitch0": cam_pitch, "pitch1": pitch,
		"focus0": focus, "focus1": to_focus, "zoom0": zoom, "zoom1": to_zoom, "t": 0.0, "d": time}


# One frame of the glide in progress (called from _process).
func _glide_step(delta: float) -> void:
	if cam_glide.is_empty():
		return
	var g := cam_glide
	g["t"] = minf(float(g["t"]) + delta, float(g["d"]))
	var k := float(g["t"]) / float(g["d"])
	k = k * k * (3.0 - 2.0 * k)  # eases in and out
	var f0: Vector3 = g["focus0"]
	var f1: Vector3 = g["focus1"]
	cam_yaw = lerpf(float(g["yaw0"]), float(g["yaw1"]), k)
	cam_pitch = lerpf(float(g["pitch0"]), float(g["pitch1"]), k)
	focus = f0.lerp(f1, k)
	zoom = lerpf(float(g["zoom0"]), float(g["zoom1"]), k)
	if float(g["t"]) >= float(g["d"]):
		_stop_glide()
	_update_camera()
	_update_preview(get_viewport().get_mouse_position())


# Ends a glide where it is (panning, a middle drag or the wheel take over).
func _stop_glide() -> void:
	cam_glide = {}
	cam_yaw = wrapf(cam_yaw, -PI, PI)


# ---------------- GM mode: enemies ----------------

# A right click in Play mode: attack the player there, else move the selection.
func _gm_right_click(screen: Vector2) -> void:
	var p = _ground_point(screen)
	if p != null and gm_tool == "select":
		target_mode = false
		var uid := _player_near(p)
		if uid != "":
			_order_attack(uid)
		else:
			_order_move(_cell_of(p))


func _build_enemy_ui() -> void:
	enemy_panel = PanelContainer.new()
	enemy_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	enemy_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	enemy_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ui.add_child(enemy_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	enemy_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)

	_label(box, "ENEMIES")
	_button(box, "New NPC...", _open_npc_dialog).tooltip_text = "Make a friendly or neutral NPC: name, type, attitude, model; then click the map to place it and dress it."
	var tools := HBoxContainer.new()
	box.add_child(tools)
	var group := ButtonGroup.new()
	for t in [["select", "Select / drag"], ["place", "Place"]]:
		var b := Button.new()
		b.text = t[1]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		var id: String = t[0]
		b.pressed.connect(func(): _use_gm_tool(id))
		tools.add_child(b)
		gm_tool_buttons[id] = b
	gm_tool_buttons["select"].button_pressed = true
	kind_list = OptionButton.new()
	kind_list.focus_mode = Control.FOCUS_NONE
	kind_list.allow_reselect = true
	kind_list.item_selected.connect(func(_i): _use_gm_tool("place"))
	box.add_child(kind_list)

	box.add_child(HSeparator.new())
	sel_label = _label(box, "Nothing selected")
	sel_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sel_label.custom_minimum_size = Vector2(300, 0)
	sheet_label = _label(box, "")
	sheet_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sheet_label.custom_minimum_size = Vector2(300, 0)
	sheet_label.add_theme_font_size_override("font_size", 13)
	var crow := HBoxContainer.new()
	box.add_child(crow)
	_button(crow, "Attack...", func():
		if _orderable().is_empty():
			return
		_use_gm_tool("select")
		target_mode = true)
	_button(crow, "Morale check", func():
		if selected_id != "":
			send.call({"type": "enemy-morale", "id": selected_id}))
	_button(crow, "Deselect", func(): _set_selection([]))
	var prow := HBoxContainer.new()
	box.add_child(prow)
	_keys_tip(_button(prow, "Play as", _on_play_as), "Play the selected enemy, or the player character you clicked, in first person, in this scene. Return to GM (%s) comes back.", "return_gm")
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Duplicate", _on_duplicate)
	_button(row, "Delete", _on_delete)
	row = HBoxContainer.new()
	box.add_child(row)
	hp_spin = SpinBox.new()
	hp_spin.min_value = 0
	hp_spin.allow_greater = true
	hp_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(hp_spin)
	_button(row, "Set HP", _on_set_hp)
	row = HBoxContainer.new()
	box.add_child(row)
	height_spin = SpinBox.new()
	height_spin.allow_lesser = true
	height_spin.allow_greater = true
	height_spin.value = 50
	height_spin.tooltip_text = "Height 1-100: 50 = normal, 1 = half, 100 = double."
	height_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(height_spin)
	_button(row, "Set height", _on_set_height)
	row = HBoxContainer.new()
	box.add_child(row)
	_button(row, "Body / outfit...", _on_edit_look).tooltip_text = "Dress the selected creature (a friendly NPC, say) in the character editor: body, outfit, colours, items. Saved on it for everyone."
	_button(row, "Back to model", _on_reset_look).tooltip_text = "Drop its own look: it shows the model it was placed with again."

	box.add_child(HSeparator.new())
	row = HBoxContainer.new()
	box.add_child(row)
	count_spin = SpinBox.new()
	count_spin.min_value = 1
	count_spin.allow_greater = true
	count_spin.value = 4
	count_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(count_spin)
	_button(row, "Generate", _on_generate)
	remove_all_button = _button(box, "Remove all enemies", _on_remove_all)

	box.add_child(HSeparator.new())
	_label(box, "Attacks (pick one to undo)")
	log_list = ItemList.new()
	log_list.custom_minimum_size = Vector2(300, 150)
	log_list.focus_mode = Control.FOCUS_NONE
	box.add_child(log_list)
	_button(box, "Undo selected attack", _on_undo_attack)
	enemy_panel.visible = false
	box_rect = ColorRect.new()
	box_rect.color = Color(0.3, 0.8, 1.0, 0.2)
	box_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box_rect.visible = false
	ui.add_child(box_rect)
	panels.register(enemy_panel, "dm.enemies", "Enemies", box)
	panels.set_hint("dm.enemies", "Play mode")
	# The content browser: items and creatures from Foundry.
	content = DmContent.new()
	content.send = send
	content.others = others
	content.on_armed = func(): _use_gm_tool("select")
	content.build(ui)
	content.panel.visible = false
	content._player.button_down.connect(content.refresh_players)
	panels.register(content.panel, "dm.content", "Content", content.panel.get_child(0).get_child(0))
	panels.set_hint("dm.content", "Play mode")
	npc_dialog = DmNpc.new()
	npc_dialog.send = send
	npc_dialog.scene_state = func() -> Dictionary:
		var n := loaded_scene
		return {"name": n, "shown": n != "" and shown_scene == n}
	npc_dialog.show_scene = _on_show_to_players
	npc_dialog.build(ui)


func _open_npc_dialog() -> void:
	get_viewport().gui_release_focus()
	_use_gm_tool("select")
	npc_dialog.open()


# What the next map click does in Play mode. Also brings clicks back to the
# enemy code when a map-marking tool (trigger, checkpoint, spawn) was in use.
func _use_gm_tool(id: String) -> void:
	gm_tool = id
	if gm_tool_buttons.has(id):
		gm_tool_buttons[id].button_pressed = true
	target_mode = false
	if content != null:
		content.armed = ""
	if tool != "gm":
		_set_tool("gm")


func _kind_id() -> String:
	var i := kind_list.selected
	if kinds.is_empty():
		return ""
	if i < 0 or i >= kinds.size():
		return kinds[randi() % kinds.size()]["id"]  # the "random" entry
	return kinds[i]["id"]


# The items lying in the scene the DM views (one that was never saved has none).
func sync_loot() -> void:
	if content != null:
		view.set_loot(content.loot if loaded_scene != "" else [])


# Back from Play as: the GM's own copy of the scene, exactly as it was left
# (the same steps as an undo restoring a snapshot).
func restore_view(data: Dictionary, level: float) -> void:
	builder.clear_selection()
	if not await view.load_data(data):
		return
	view.edit_level = level
	builder.sync_sky()
	fx_panel.sync()
	_redraw_logic()
	sync_loot()


# A message for the DM (Enemies panel). It stays under the selection info
# for a few seconds, so the per-frame selection line doesn't wipe it.
func _gm_status(text: String) -> void:
	gm_note = text
	gm_note_until = Time.get_ticks_msec() + GM_NOTE_MS
	sel_label.text = text


# Creatures and items belong to the scene the DM views, wherever the players are.
# Foundry keeps them under its name, so a scene that was never saved needs one first
# (ask_name: ask for it now).
func _can_edit_enemies(ask_name := false) -> bool:
	if loaded_scene == "":
		_gm_status("Give the scene a name first (File > Save as...): its creatures and items are kept with it.")
		if ask_name:
			_on_save_as()
		return false
	return true


# A line for a scene's attack list (the last 12 are kept).
func _log(scene: String, text: String, attack_id := "") -> void:
	var list: Array = logs.get_or_add(scene, [])
	list.append([text, attack_id])
	if list.size() > 12:
		list.pop_front()
	if scene == loaded_scene:
		_show_log()


# The attack list of the scene the DM views.
func _show_log() -> void:
	var picked := log_list.get_selected_items()
	var id := "" if picked.is_empty() else str(log_list.get_item_metadata(picked[0]))
	log_list.clear()
	for e in logs.get(loaded_scene, []):
		var idx := log_list.add_item(e[0])
		log_list.set_item_metadata(idx, e[1])
		if id != "" and e[1] == id:
			log_list.select(idx)


# To the rules bot, about the scene the DM views.
func _send_here(msg: Dictionary) -> void:
	msg["scene"] = loaded_scene
	send.call(msg)


# Play as: the GM plays one enemy or one joined player's character in first person
# (main.gd takes over when the rules bot answers "possessed").
func _on_play_as() -> void:
	if not _can_edit_enemies():
		return
	if selected_player != "":
		if not others.has(selected_player):
			_gm_status("That player has left.")
			return
		var who := selected_player
		ask_save(func(): send.call({"type": "possess", "userId": who}))
		return
	if selection.size() != 1 or selected_id == "":
		_gm_status("Select one enemy, or click one player character, to play as.")
		return
	var token_id := selected_id
	ask_save(func(): _send_here({"type": "possess", "tokenId": token_id}))


# Mouse and keys on the map in GM mode, like a strategy game. Returns true if used.
func _gm_input(event: InputEvent) -> bool:
	if event is InputEventKey and event.pressed and not event.echo:
		if InputActions.is_typing(self):
			return false
		if event.is_action_pressed("select_all"):
			# Ctrl+A in Play mode: every living enemy on this level.
			var ids: Array = []
			for id in enemies:
				if not enemies[id]["dead"] and absf(_ids_level([id]) - view.edit_level) < 0.01:
					ids.append(id)
			_set_selection(ids)
			_gm_status("%d enemies selected on this level." % ids.size())
			return true
		if event.is_action_pressed("duplicate"):
			_on_duplicate()  # the Duplicate button: the selected enemy, next to it
			return true
		if event.is_action_pressed("rotate"):
			if not _can_edit_enemies():
				return true
			# Shift+R (rotate_back) also matches rotate: it turns the other way.
			var step := -PI / 2.0 if event.is_action_pressed("rotate_back") else PI / 2.0
			place_rot = wrapf(place_rot - step, -PI, PI)
			if selected_id != "" and enemies.has(selected_id):
				var en: Dictionary = enemies[selected_id]
				var t: Vector3 = en["target"]
				_send_move(selected_id, Vector2i(roundi(t.x), roundi(t.z)),
					wrapf(float(en["rot"]) - step, -PI, PI))
			return true
		if event.is_action_pressed("delete"):
			_on_delete()
			return true
		if event.is_action_pressed("cancel"):
			# One step at a time: cancel, back to Select, deselect, close the panel menu.
			if target_mode:
				target_mode = false
				_gm_status("Attack cancelled.")
			elif npc_dialog != null and npc_dialog.is_open():
				npc_dialog.close()
			elif npc_dialog != null and not npc_dialog.armed.is_empty():
				npc_dialog.armed = {}
				_gm_status("Placing cancelled. The NPC stays in Foundry (Content > Creatures).")
			elif content != null and content.armed != "":
				content.armed = ""
			elif gm_tool != "select":
				_use_gm_tool("select")
			elif not selection.is_empty() or selected_player != "":
				_set_selection([])
			elif panels.menu.visible:
				panels.menu.visible = false
			else:
				return false
			return true
		return false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		# A right click gives orders on release; a right drag does nothing (the
		# right button never moves the camera, decision D3).
		if event.pressed:
			rmb_from = event.position
		elif rmb_from != null:
			if event.position.distance_to(rmb_from) < CLICK_SLOP:
				_gm_right_click(event.position)
			rmb_from = null
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var p = _ground_point(event.position)
		if event.pressed:
			if p == null:
				return true
			if npc_dialog != null and not npc_dialog.armed.is_empty():
				if not _can_edit_enemies(true):
					return true
				var a: Dictionary = npc_dialog.armed
				if a.get("dress", false):
					npc_dress = "?"  # the bot answers enemy-placed with the new id
				_gm_status("Placing %s ..." % str(a.get("name", "")))
				_send_here(npc_dialog.place_message(p, place_rot, view.edit_level))
				return true
			if content != null and content.armed != "":
				if not _can_edit_enemies(true):
					return true
				content.level = view.edit_level
				var cm: Dictionary = content.place_message(p, place_rot)
				if not cm.is_empty():
					_send_here(cm)
				return true
			if gm_tool == "place":
				if not _can_edit_enemies(true):
					return true
				var kind := _kind_id()
				if kind == "":
					_gm_status("No enemy kinds yet (is the rules bot up to date?).")
					return true
				var c := _cell_of(p)
				_send_here({"type": "enemy-place", "enemies": [
					{"type": kind, "x": c.x, "z": c.y, "rot": place_rot, "y": view.edit_level}]})
				return true
			if target_mode:
				target_mode = false
				var uid := _player_near(p)
				if uid != "":
					_order_attack(uid)
				else:
					_gm_status("No player there. Press Attack again and click a player.")
				return true
			var hit := _enemy_near(p)
			if hit == "":
				var pid := _player_near(p)
				if pid != "" and not Input.is_action_pressed("select_add"):
					# A player character: picked alone (for Play as).
					_set_selection([])
					selected_player = pid
					_gm_status("Player: %s   (Play as plays this character)" % str(others[pid].get("name", "?")))
					return true
				box_start = event.position  # a selection box (or a click on nothing)
				return true
			if Input.is_action_pressed("select_add"):
				var sel := selection.duplicate()
				if sel.has(hit):
					sel.erase(hit)
				else:
					sel.append(hit)
				_set_selection(sel)
				return true
			if selected_id != hit or selection.size() > 1:
				_set_selection([hit])  # a plain click picks just that one
			dragging = loaded_scene != ""
			if dragging:
				drag_cell = _cell_of(p)
			return true
		elif box_start != null:
			_finish_box(event.position, Input.is_action_pressed("select_add"))
			return true
		elif dragging:
			dragging = false
			preview.visible = false
			if p != null and enemies.has(selected_id):
				var c := _cell_of(p)
				var t: Vector3 = enemies[selected_id]["target"]
				if c != Vector2i(roundi(t.x), roundi(t.z)):
					_send_move(selected_id, c, float(enemies[selected_id]["rot"]), view.edit_level)
			return true
	if event is InputEventMouseMotion and box_start != null:
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			_finish_box(event.position, Input.is_action_pressed("select_add"))
			return true
		var r := Rect2(box_start, Vector2.ZERO).expand(event.position)
		box_rect.position = r.position
		box_rect.size = r.size
		box_rect.visible = r.size.length() > 6.0
		return true
	if event is InputEventMouseMotion and dragging:
		if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
			dragging = false  # released over the panel, where we never saw it
			preview.visible = false
			return true
		var p = _ground_point(event.position)
		if p != null:
			drag_cell = _cell_of(p)
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.3
			cyl.bottom_radius = 0.3
			cyl.height = 1.0
			if not preview.mesh is CylinderMesh:
				preview.mesh = cyl
			preview.position = Vector3(drag_cell.x, 0.5, drag_cell.y)
			preview.visible = true
		return true
	return false


# The selection box was let go: select the enemies inside it.
func _finish_box(end: Vector2, add: bool) -> void:
	var r := Rect2(box_start, Vector2.ZERO).expand(end)
	box_start = null
	box_rect.visible = false
	if r.size.length() <= 6.0:
		if not add:
			_set_selection([])  # a click on empty ground
		return
	var sel: Array = selection.duplicate() if add else []
	for id in enemies:
		var pos: Vector3 = (enemies[id]["node"] as Node3D).position + Vector3(0, 0.5, 0)
		if camera.is_position_behind(pos):
			continue
		if r.has_point(camera.unproject_position(pos)) and not sel.has(id) and not enemies[id]["dead"]:
			sel.append(id)
	_set_selection(sel)


func _set_selection(ids: Array) -> void:
	selection = ids.filter(func(i): return enemies.has(i))
	_select(selection[0] if not selection.is_empty() else "")


func _player_near(p: Vector3) -> String:
	var best := ""
	var best_d := 0.7
	for id in others:
		var q: Vector3 = (others[id]["node"] as Node3D).position
		var d := Vector2(p.x - q.x, p.z - q.z).length()
		if d < best_d:
			best_d = d
			best = id
	return best


func _enemy_cell(id: String) -> Vector2i:
	var t: Vector3 = enemies[id]["target"]
	return Vector2i(roundi(t.x), roundi(t.z))


# Squares players stand on (enemies don't walk into them or stop there).
func _player_cells() -> Dictionary:
	var out := {}
	for id in others:
		var q: Vector3 = (others[id]["node"] as Node3D).position
		out[Vector2i(roundi(q.x), roundi(q.z))] = true
	return out


# Right click on the ground: every selected enemy walks there, keeping their
# places in the group, around walls and solid objects.
func _order_move(goal: Vector2i) -> void:
	var ids := _orderable()
	if ids.is_empty():
		return
	var pf := Pathfind.new(view, _ids_level(ids))
	for c in _player_cells():
		pf.blocked[c] = true
	var centre := Vector2.ZERO
	for id in ids:
		centre += Vector2(_enemy_cell(id))
	centre /= ids.size()
	# Who isn't moving keeps their square.
	var taken := {}
	for id in enemies:
		if not ids.has(id):
			taken[_enemy_cell(id)] = true
	ids.sort_custom(func(a, b): return Vector2(_enemy_cell(a)).distance_to(Vector2(goal)) \
		< Vector2(_enemy_cell(b)).distance_to(Vector2(goal)))
	var orders := []
	var stuck := 0
	var there := 0
	for id in ids:
		var from := _enemy_cell(id)
		var want := goal
		if ids.size() > 1:
			var off := Vector2(from) - centre
			want = goal + Vector2i(roundi(clampf(off.x, -3, 3)), roundi(clampf(off.y, -3, 3)))
		var dest = pf.free_near(want, taken)
		if dest == null:
			taken[from] = true  # stays put
			continue
		if dest == from:
			taken[from] = true  # already there
			there += 1
			continue
		var path := pf.find_path(from, dest)
		if path.is_empty():
			taken[from] = true  # no step gets it closer: it stays put
			stuck += 1
			continue
		taken[dest] = true
		orders.append({"id": id, "path": _cells_to_list(path)})
	if orders.is_empty() and stuck > 0:
		_gm_status("Can't find a way there (walls or objects in the way).")
		return
	if orders.is_empty() and there > 0:
		_gm_status("Already there.")
		return
	_send_orders(orders, "Moving %d enem%s ...%s" % [orders.size(), "y" if orders.size() == 1 else "ies",
		(" %d can't find a way there." % stuck) if stuck > 0 else ""])


# Right click on a player (or Attack... then a click): the selected enemies go
# next to them and attack.
func _order_attack(uid: String) -> void:
	var ids := _orderable()
	if ids.is_empty():
		return
	var q: Vector3 = (others[uid]["node"] as Node3D).position
	var target := Vector2i(roundi(q.x), roundi(q.z))
	var pf := Pathfind.new(view, _ids_level(ids))
	for c in _player_cells():
		pf.blocked[c] = true
	var taken := {}
	for id in enemies:
		if not ids.has(id):
			taken[_enemy_cell(id)] = true
	var orders := []
	for id in ids:
		var from := _enemy_cell(id)
		if Vector2(from).distance_to(Vector2(q.x, q.z)) <= 1.5:
			taken[from] = true
			orders.append({"id": id, "path": [], "attack": uid, "light": _light_pair(enemies[id]["node"].position, q)})
			continue
		# The free square next to the player that is closest to this enemy.
		var best = null
		var best_d := INF
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				var c := target + Vector2i(dx, dz)
				if (dx == 0 and dz == 0) or taken.has(c) or not pf.can_step(target, c):
					continue
				var d := Vector2(c).distance_to(Vector2(from))
				if d < best_d:
					best_d = d
					best = c
		if best == null:
			taken[from] = true  # stays put
			continue
		taken[best] = true
		var at_c: Vector2i = best
		var at := Vector3(at_c.x, (enemies[id]["node"] as Node3D).position.y, at_c.y)
		orders.append({"id": id, "path": _cells_to_list(pf.find_path(from, best)), "attack": uid, "light": _light_pair(at, q)})
	_send_orders(orders, "Attacking %s ..." % str(others[uid].get("name", "the player")))


# The level (height) the ordered enemies stand on; paths stay on it.
func _ids_level(ids: Array) -> float:
	for id in ids:
		if enemies.has(id):
			# The highest floor at or below the creature that is really under it
			# (on a ramp: the level below), else the ground. A building floor
			# elsewhere at that height doesn't count (terrain neither: it is level 0).
			var pos := (enemies[id]["node"] as Node3D).position
			var at := Vector2(pos.x, pos.z)
			var best := 0.0
			for list in [view.shapes, view.grounds]:
				for sh in list:
					var ly: float = sh["y"]
					if ly <= pos.y + 0.05 and ly > best and (SceneView.Rooms.inside(view.shapes_at(ly), at) or view.ground_index_at(at, ly) >= 0):
						best = ly
			return best
	return 0.0


func _orderable() -> Array:
	if not _can_edit_enemies():
		return []
	var ids := selection.filter(func(i): return enemies.has(i) and not enemies[i]["dead"])
	if ids.is_empty():
		_gm_status("Select enemies first (click one, or drag a box).")
	elif turn_on:
		# Turn-based: only the enemy whose turn it is acts.
		if not ids.has(turn_enemy):
			_log(loaded_scene, "Turn-based: only the enemy whose turn it is can act.")
			return []
		ids = [turn_enemy]
	return ids


# Light where the enemy attacks from and where the player stands (see main.light_pair).
func _light_pair(a: Vector3, b: Vector3) -> Dictionary:
	return {"a": view.fx.light_at(a), "b": view.fx.light_at(b), "los": not view.blocks_line(a, b),
		"dist": snappedf(Vector2(a.x, a.z).distance_to(Vector2(b.x, b.z)), 0.01)}


func _cells_to_list(cells: Array) -> Array:
	var out := []
	for c in cells:
		out.append([c.x, c.y])
	return out


func _send_orders(orders: Array, text: String) -> void:
	if orders.is_empty():
		_gm_status("No free squares there.")
		return
	_send_here({"type": "enemy-orders", "orders": orders})
	_gm_status(text)


# y < 0 keeps the enemy on the level it stands on (turning it); dragging puts it on the edited level.
func _send_move(id: String, cell: Vector2i, rot: float, y := -1.0) -> void:
	if y < 0.0:
		y = snappedf((enemies[id]["node"] as Node3D).position.y, 0.05) if enemies.has(id) else view.edit_level
	send.call({"type": "enemy-move", "id": id, "x": cell.x, "z": cell.y, "rot": rot, "y": y})


func _enemy_near(p: Vector3) -> String:
	var best := ""
	var best_d := 0.6
	for id in enemies:
		var d := Vector2(p.x, p.z).distance_to(Vector2(
			(enemies[id]["node"] as Node3D).position.x, (enemies[id]["node"] as Node3D).position.z))
		if d < best_d:
			best_d = d
			best = id
	return best


func _select(id: String) -> void:
	selected_player = ""  # an enemy pick (or none) replaces a picked player
	selected_id = id
	if id != "" and not selection.has(id):
		selection = [id]
	if id == "":
		selection = []
		_gm_status("Nothing selected")
		_show_sheet()
		return
	var en: Dictionary = enemies[id]
	hp_spin.value = int(en["hp"])
	height_spin.value = int(en.get("height", 50))
	_show_sheet()
	send.call({"type": "enemy-sheet", "id": id})


func _update_gm(delta: float) -> void:
	if remove_all_armed > 0.0:
		remove_all_armed -= delta
		if remove_all_armed <= 0.0:
			remove_all_button.text = "Remove all enemies"
	if edit_mode:
		return
	if selection.any(func(i): return not enemies.has(i)):
		_set_selection(selection)  # some were removed, or gone with the scene
	ring.visible = false
	while rings.size() < selection.size():
		var r := MeshInstance3D.new()
		r.mesh = ring.mesh
		r.material_override = preview_mat
		add_child(r)
		rings.append(r)
	for i in rings.size():
		var r: MeshInstance3D = rings[i]
		r.visible = i < selection.size()
		if r.visible:
			r.position = (enemies[selection[i]]["node"] as Node3D).position + Vector3(0, 0.03, 0)
	if selected_id == "":
		return
	var en: Dictionary = enemies[selected_id]
	var info: String = ("%d selected   " % selection.size() if selection.size() > 1 else "") + "%s   %d/%d HP%s%s" % [
		en["name"], int(en["hp"]), int(en["max_hp"]), "   (dead)" if en["dead"] else "",
		("\nClick a player to attack (%s cancels)" % InputActions.key_text("cancel")) if target_mode else ""]
	if gm_note != "" and Time.get_ticks_msec() < gm_note_until:
		info += "\n" + gm_note  # the latest message stays visible for a while
	sel_label.text = info


# Cells nobody stands on: enemies and players both count.
func _taken_cells() -> Dictionary:
	var taken := {}
	for id in enemies:
		var t: Vector3 = enemies[id]["target"]
		taken[Vector2i(roundi(t.x), roundi(t.z))] = true
	for id in others:
		var q: Vector3 = (others[id]["node"] as Node3D).position
		taken[Vector2i(roundi(q.x), roundi(q.z))] = true
	return taken


func _on_duplicate() -> void:
	if not _can_edit_enemies():
		return
	if selected_id == "" or not enemies.has(selected_id):
		_gm_status("Select an enemy first.")
		return
	var en: Dictionary = enemies[selected_id]
	var t: Vector3 = en["target"]
	var c := Vector2i(roundi(t.x), roundi(t.z))
	var taken := _taken_cells()
	# The nearest free square around it (a floor square, if the scene has floors).
	for r in range(1, 4):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var n := c + Vector2i(dx, dz)
				var ey: float = snappedf((en["node"] as Node3D).position.y, 0.05)
				if taken.has(n) or not view.has_floor(Vector2(n.x, n.y), ey):
					continue
				var copy := {"type": en["kind"], "model": en.get("model", ""), "x": n.x, "z": n.y, "rot": en["rot"], "y": ey}
				if str(en.get("lk", "")) != "" and enemy_looks.has(selected_id):
					copy["look"] = enemy_looks[selected_id]["look"]  # a dressed NPC keeps its clothes
				_send_here({"type": "enemy-place", "enemies": [copy]})
				return
	_gm_status("No free square next to it.")


func _on_delete() -> void:
	if selected_id == "":
		_gm_status("Select an enemy first.")
		return
	send.call({"type": "enemy-delete", "ids": selection.duplicate() if not selection.is_empty() else [selected_id]})
	_set_selection([])


func _on_set_hp() -> void:
	get_viewport().gui_release_focus()
	if selected_id == "":
		_gm_status("Select an enemy first.")
		return
	send.call({"type": "enemy-hp", "id": selected_id, "hp": int(hp_spin.value)})


func _on_edit_look() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies():
		return
	if selection.size() > 1 or selected_id == "" or not enemies.has(selected_id):
		_gm_status("Select one creature to dress.")
		return
	edit_look.call(selected_id)


func _on_reset_look() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies():
		return
	if selected_id == "":
		_gm_status("Select a creature first.")
		return
	for id in (selection if not selection.is_empty() else [selected_id]):
		send.call({"type": "enemy-look", "id": id, "look": null})


func _on_set_height() -> void:
	get_viewport().gui_release_focus()
	if selected_id == "":
		_gm_status("Select an enemy first.")
		return
	for id in (selection if not selection.is_empty() else [selected_id]):
		send.call({"type": "enemy-height", "id": id, "h": int(height_spin.value)})


# Scatter enemies over free floor squares of the scene (or around the view
# centre if the scene has no floors yet).
func _on_generate() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies(true):
		return
	if kinds.is_empty():
		_gm_status("No enemy kinds yet (is the rules bot up to date?).")
		return
	var taken := _taken_cells()
	var free: Array = []
	var lv := view.edit_level
	if view.floors.is_empty() and view.shapes.is_empty() and lv < 0.01:
		var c := _cell_of(focus)
		for dz in range(-6, 7):
			for dx in range(-6, 7):
				free.append(c + Vector2i(dx, dz))
	else:
		if lv < 0.01:
			for f in view.floors.values():
				free.append(Vector2i(int(f["x"]), int(f["z"])))
		# Squares inside rooms of this level (their centre on the floor, clear of the walls).
		for sh in view.shapes_at(lv):
			var r := Rect2(sh["outer"][0], Vector2.ZERO)
			for q in sh["outer"]:
				r = r.expand(q)
			for z in range(ceili(r.position.y), floori(r.end.y) + 1):
				for x in range(ceili(r.position.x), floori(r.end.x) + 1):
					if view.has_floor(Vector2(x, z), lv) and view.wall_clearance(Vector2(x, z), lv) > 0.3:
						free.append(Vector2i(x, z))
	free = free.filter(func(c): return not taken.has(c))
	free.shuffle()
	var n := mini(int(count_spin.value), free.size())
	if n == 0:
		_gm_status("No free squares left.")
		return
	var list := []
	for i in n:
		var c: Vector2i = free[i]
		list.append({"type": _kind_id(), "x": c.x, "z": c.y, "rot": randf_range(-PI, PI), "y": lv})
	_send_here({"type": "enemy-place", "enemies": list})
	_gm_status("Placing %d enemies ..." % n)


func _on_remove_all() -> void:
	if remove_all_armed <= 0.0:
		remove_all_armed = 3.0
		remove_all_button.text = "Click again to remove all"
		return
	remove_all_armed = 0.0
	remove_all_button.text = "Remove all enemies"
	if not _can_edit_enemies():
		return
	_send_here({"type": "enemy-delete"})
	_set_selection([])


func _on_undo_attack() -> void:
	var sel := log_list.get_selected_items()
	if sel.is_empty() or str(log_list.get_item_metadata(sel[0])) == "":
		_gm_status("Pick an attack in the list first.")
		return
	send.call({"type": "attack-undo", "attackId": str(log_list.get_item_metadata(sel[0]))})


# ---------------- Turn-based mode ----------------

func _on_turn_toggle() -> void:
	var on := turn_on or turn_paused
	turn_label.text = "Ending turn-based mode ..." if on else "Starting turn-based mode ..."
	_send_here({"type": "turn-stop" if on else "turn-start"})


func _on_turn_next() -> void:
	if turn_paused:
		_gm_status("This fight is paused until players are back in the scene.")
		return
	if not turn_on:
		_status("Turn-based mode is off (T starts it).")
		return
	_send_here({"type": "turn-next"})


# Right-drag takes the last effect placed on a square (they stack).
func _erase_top_effect(c: Vector2i) -> bool:
	var keys := view.effects_at(c.x, c.y)
	if keys.is_empty():
		return false
	return view.remove_effect(c.x, c.y, str(view.effects[keys[-1]]["kind"]))


# ---------------- Triggers and checkpoints (scene edit mode) ----------------

func _flat_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.no_depth_test = false
	return m


func _build_trigger_ui() -> void:
	trigger_panel = PanelContainer.new()
	trigger_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	trigger_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	trigger_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ui.add_child(trigger_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	trigger_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)

	tool_row(box, [
		["trigger", "Trigger zone", "Paint where the picked trigger works (right drag removes; Brush size counts)."],
		["checkpoint", "Checkpoint", "Click to place a named fast-travel spot; right click removes. Scripts can TELEPORT players there."],
		["spawn", "Spawn point", "Click where players start in this scene (right click removes it)."]])
	_brush_row(box)
	_label(box, "TRIGGERS")
	var row := HBoxContainer.new()
	box.add_child(row)
	trig_list = OptionButton.new()
	trig_list.focus_mode = Control.FOCUS_NONE
	trig_list.custom_minimum_size = Vector2(170, 0)
	trig_list.item_selected.connect(func(i: int): _select_trigger(i))
	row.add_child(trig_list)
	_button(row, "New", _on_new_trigger)
	_button(row, "Delete", _on_delete_trigger)
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Name")
	trig_name = LineEdit.new()
	trig_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trig_name.text_changed.connect(func(t: String):
		if trig_index >= 0:
			triggers[trig_index]["name"] = t.strip_edges()
			trig_list.set_item_text(trig_index, _trigger_title(trig_index))
			_redraw_logic())
	row.add_child(trig_name)
	_label(box, "Script (type here, or add lines below)")
	trig_script = TextEdit.new()
	trig_script.custom_minimum_size = Vector2(360, 170)
	trig_script.text_changed.connect(func():
		if trig_index >= 0:
			triggers[trig_index]["script"] = trig_script.text)
	box.add_child(trig_script)
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Add")
	template_list = OptionButton.new()
	template_list.focus_mode = Control.FOCUS_NONE
	for t in TRIGGER_TEMPLATES:
		template_list.add_item(t)
	template_list.item_selected.connect(func(i: int): template_line.text = _template_text(i))
	row.add_child(template_list)
	row = HBoxContainer.new()
	box.add_child(row)
	template_line = LineEdit.new()
	template_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	template_line.text = _template_text(0)
	template_line.text_submitted.connect(func(_t): _on_add_line())
	row.add_child(template_line)
	_button(row, "Add line", _on_add_line)
	row = HBoxContainer.new()
	box.add_child(row)
	trig_script.set_meta("submit_button", _button(row, "Check script", _on_check_script))
	trig_result = _label(box, "")
	trig_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	trig_result.custom_minimum_size = Vector2(360, 0)

	box.add_child(HSeparator.new())
	_label(box, "CHECKPOINTS (Checkpoint tool: click to place,\nright-click to remove; TELEPORT goes there)")
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Next name")
	cp_name = LineEdit.new()
	cp_name.placeholder_text = "e.g. Start"
	cp_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cp_name)
	cp_label = _label(box, "")
	cp_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cp_label.custom_minimum_size = Vector2(360, 0)
	_label(box, "Hidden from players' screens; a USES trigger's name is their hint (\"" + InputActions.key_text("use") + ": Pull the lever\").")
	trigger_panel.visible = false
	panels.register(trigger_panel, "dm.triggers", "Triggers", box)
	panels.set_hint("dm.triggers", "Play mode")
	_refresh_trigger_ui()


# The builder's line, with real names filled in where it can.
func _template_text(i: int) -> String:
	var t: String = TRIGGER_TEMPLATES[i]
	if t.begins_with("TELEPORT") and not checkpoints.is_empty():
		return "TELEPORT \"%s\"" % checkpoints[0]["name"]
	if t.contains("\"Door\""):
		for info in view.door_info:
			if info["name"] != "" and info["k"] != "gap":
				return t.replace("\"Door\"", "\"%s\"" % info["name"])
	if t.contains("AT x z") and trig_index >= 0 and not triggers[trig_index]["cells"].is_empty():
		var c2: String = triggers[trig_index]["cells"].keys()[0]
		var xz2 := c2.split(",")
		return t.replace("AT x z", "AT %s %s" % [xz2[0], xz2[1]])
	if t.begins_with("SHOOT") and trig_index >= 0 and not triggers[trig_index]["cells"].is_empty():
		var c: String = triggers[trig_index]["cells"].keys()[0]
		var xz := c.split(",")
		return "SHOOT arrow FROM %d %s" % [int(xz[0]) + 4, xz[1]]
	return t


# Puts the builder's line after the line the cursor is on, indented to fit.
# An IF also gets its END, with the cursor in between.
func _on_add_line() -> void:
	if trig_index < 0:
		_on_new_trigger()
	var text := template_line.text.strip_edges()
	if text == "":
		return
	var lines := trig_script.text.split("\n")
	var at := clampi(trig_script.get_caret_line(), 0, lines.size() - 1)
	if trig_script.text.strip_edges() == "":
		lines = PackedStringArray()
		at = -1
	var indent := ""
	if at >= 0:
		var cur: String = lines[at]
		indent = cur.substr(0, cur.length() - cur.strip_edges(true, false).length())
		var head := cur.strip_edges().to_upper()
		if head.begins_with("IF ") or head == "ELSE":
			indent += "  "
	var up := text.to_upper()
	if (up == "ELSE" or up == "END") and indent.length() >= 2:
		indent = indent.substr(2)
	var new_lines := PackedStringArray([indent + text])
	if up.begins_with("IF "):
		new_lines.append(indent + "END")
	for k in new_lines.size():
		lines.insert(at + 1 + k, new_lines[k])
	trig_script.text = "\n".join(lines)
	triggers[trig_index]["script"] = trig_script.text
	trig_script.set_caret_line(at + 1)
	trig_script.set_caret_column(trig_script.get_line(at + 1).length())


func _on_check_script() -> void:
	if trig_index < 0:
		trig_result.text = "No trigger selected."
		return
	trig_result.text = "Checking ..."
	send.call({"type": "logic-check", "name": triggers[trig_index]["name"],
		"script": trig_script.text, "checkpoints": checkpoints})


func _on_new_trigger() -> void:
	var n := triggers.size() + 1
	triggers.append({
		"id": "t%d%d" % [Time.get_unix_time_from_system(), randi() % 100000],
		"name": "Trigger %d" % n, "cells": {},
		"script": "WHEN player ENTERS\nSAY \"Something stirs.\"\n",
	})
	trig_index = triggers.size() - 1
	_set_tool("trigger")
	_refresh_trigger_ui()
	trig_result.text = "Paint the zone with the Trigger tool, then write the script."


func _on_delete_trigger() -> void:
	if trig_index < 0:
		return
	triggers.remove_at(trig_index)
	trig_index = mini(trig_index, triggers.size() - 1)
	_refresh_trigger_ui()


func _select_trigger(i: int) -> void:
	trig_index = i
	_refresh_trigger_ui()


func _trigger_title(i: int) -> String:
	var t: Dictionary = triggers[i]
	return "%s (%d sq)" % [t["name"] if t["name"] != "" else "?", t["cells"].size()]


func _refresh_trigger_ui() -> void:
	trig_list.clear()
	for i in triggers.size():
		trig_list.add_item(_trigger_title(i))
	var has := trig_index >= 0 and trig_index < triggers.size()
	if has:
		trig_list.select(trig_index)
		trig_name.text = triggers[trig_index]["name"]
		trig_script.text = triggers[trig_index]["script"]
	else:
		trig_index = -1
		trig_name.text = ""
		trig_script.text = ""
	trig_name.editable = has
	trig_script.editable = has
	var names := PackedStringArray()
	for c in checkpoints:
		names.append("%s (%d, %d)" % [c["name"], c["x"], c["z"]])
	cp_label.text = "Checkpoints: " + (", ".join(names) if not names.is_empty() else "none")
	_redraw_logic()


func _paint_zone(c: Vector2i, add: bool) -> void:
	if trig_index < 0:
		if not add:
			return
		_on_new_trigger()
	var cells: Dictionary = triggers[trig_index]["cells"]
	var key := "%d,%d" % [c.x, c.y]
	if add == cells.has(key):
		return
	if add:
		cells[key] = true
	else:
		cells.erase(key)
	trig_list.set_item_text(trig_index, _trigger_title(trig_index))
	_redraw_logic()


func _place_checkpoint(c: Vector2i, add: bool) -> void:
	for i in checkpoints.size():
		if checkpoints[i]["x"] == c.x and checkpoints[i]["z"] == c.y:
			if not add:
				checkpoints.remove_at(i)
				_refresh_trigger_ui()
			return
	if not add:
		return
	var n := cp_name.text.strip_edges()
	if n == "":
		n = "Checkpoint %d" % (checkpoints.size() + 1)
	# Same name again: the checkpoint moves here.
	for i in checkpoints.size():
		if str(checkpoints[i]["name"]).to_lower() == n.to_lower():
			checkpoints.remove_at(i)
			break
	checkpoints.append({"name": n, "x": c.x, "z": c.y, "y": view.edit_level})
	cp_name.text = ""
	_refresh_trigger_ui()


func _redraw_logic() -> void:
	for ch in logic_root.get_children():
		ch.queue_free()
	for i in triggers.size():
		var t: Dictionary = triggers[i]
		var first := true
		for key in t["cells"]:
			var xz: PackedStringArray = str(key).split(",")
			var m := MeshInstance3D.new()
			m.mesh = zone_mesh
			m.material_override = zone_mat_sel if i == trig_index else zone_mat
			m.position = Vector3(int(xz[0]), 0.07, int(xz[1]))
			logic_root.add_child(m)
			if first:
				first = false
				logic_root.add_child(_tag(t["name"], m.position + Vector3(0, 0.3, 0), Color(1, 0.8, 0.5)))
	for c in checkpoints:
		var m := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.18
		cyl.bottom_radius = 0.3
		cyl.height = 0.12
		m.mesh = cyl
		m.material_override = _flat_mat(Color(0.2, 0.9, 0.4, 0.8))
		m.position = Vector3(c["x"], 0.08, c["z"])
		logic_root.add_child(m)
		logic_root.add_child(_tag("@ " + str(c["name"]), m.position + Vector3(0, 0.4, 0), Color(0.6, 1, 0.7)))
	if view.spawn != null:
		var m := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.25
		cyl.bottom_radius = 0.4
		cyl.height = 0.15
		m.mesh = cyl
		m.material_override = _flat_mat(Color(0.3, 0.6, 1.0, 0.85))
		m.position = view.spawn + Vector3(0, 0.09, 0)
		logic_root.add_child(m)
		logic_root.add_child(_tag("Spawn", m.position + Vector3(0, 0.45, 0), Color(0.6, 0.8, 1)))


func _tag(text: String, pos: Vector3, color: Color) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.modulate = color
	l.pixel_size = 0.012
	l.outline_size = 6
	l.position = pos
	return l


func _logic_data() -> Dictionary:
	var ts := []
	for t in triggers:
		var cells := []
		for key in t["cells"]:
			var xz: PackedStringArray = str(key).split(",")
			cells.append([int(xz[0]), int(xz[1])])
		ts.append({"id": t["id"], "name": t["name"], "cells": cells, "script": t["script"]})
	return {"triggers": ts, "checkpoints": checkpoints.duplicate(true)}


func _set_logic(data) -> void:
	triggers = []
	checkpoints = []
	if data is Dictionary:
		for t in data.get("triggers", []):
			if not t is Dictionary:
				continue
			var cells := {}
			for c in t.get("cells", []):
				if c is Array and c.size() >= 2:
					cells["%d,%d" % [int(c[0]), int(c[1])]] = true
			triggers.append({"id": str(t.get("id", "")), "name": str(t.get("name", "")),
				"cells": cells, "script": str(t.get("script", ""))})
		for c in data.get("checkpoints", []):
			if c is Dictionary:
				checkpoints.append({"name": str(c.get("name", "")), "x": int(c.get("x", 0)), "z": int(c.get("z", 0)),
						"y": maxf(float(c.get("y", 0.0)), 0.0) if (c.get("y") is float or c.get("y") is int) else 0.0})
	trig_index = 0 if not triggers.is_empty() else -1
	trig_result.text = ""
	_refresh_trigger_ui()


# ---------------- Textures and objects (scene edit mode) ----------------

func _build_art_ui() -> void:
	art_panel = PanelContainer.new()
	art_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	art_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 12)
	art_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ui.add_child(art_panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	art_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	art_box = box

	tex_search = LineEdit.new()
	tex_search.placeholder_text = "Search textures (name, category or pack)"
	tex_search.text_changed.connect(func(_t): _fill_textures(tex_files))
	box.add_child(tex_search)
	for slot in TEX_SLOTS:
		_add_tex_slot(box, slot)
	var row := HBoxContainer.new()
	box.add_child(row)
	_label(row, "Paint reach")
	scope_list = OptionButton.new()
	scope_list.focus_mode = Control.FOCUS_NONE
	scope_list.allow_reselect = true
	for t in ["One square", "Whole wall", "Whole room", "Whole scene"]:
		scope_list.add_item(t)
	InputActions.bind_text(scope_list, "tooltip_text", "How much one Paint click covers.\nOne square: the square of floor or metre of wall under the mouse (drag to paint more).\nWhole wall: that straight stretch of wall. Whole room: the floor, or every wall, inside the walls around the spot.\nWhole scene: every floor or every wall.\nHolding {paint_room} paints the whole room.")

	row.add_child(scope_list)
	_button(box, "Apply to what's picked with Select", _paint_selection).tooltip_text = \
		"Wall segments get the texture on both sides, rooms on their floor, objects all over."
	art_label = _label(box, "")
	art_label.custom_minimum_size = Vector2(260, 0)
	art_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	# Objects panel: objects and effects.
	box = _small_panel_box("dm.objects", "Objects")
	clutter_box = box
	tool_row(box, [
		["objects", "Objects", InputActions.fmt("Place furniture, trees and other objects on whatever is under the mouse: floors, walls, ceilings, other objects. Select moves them; right click removes. {rotate} turns, Shift+wheel resizes, {free_place} places freely, hold {no_snap} for no snapping.")],
		["effect", "Effects", "Place fire, smoke, waterfalls and other effects. R turns."]])
	effect_row = HBoxContainer.new()
	box.add_child(effect_row)
	_label(effect_row, "Effect")
	effect_list = OptionButton.new()
	effect_list.focus_mode = Control.FOCUS_NONE
	effect_list.allow_reselect = true
	effect_list.tooltip_text = "Which effect the Effects tool places (R turns it)."
	for k in Effects.SCENE_EFFECTS:
		effect_list.add_item(str(k).capitalize())
	effect_list.item_selected.connect(func(_i): _set_tool("effect"))
	effect_row.add_child(effect_list)
	prop_search = LineEdit.new()
	prop_search.placeholder_text = "Search objects (name or pack)"
	prop_search.text_changed.connect(func(_t): _fill_prop_tree())
	box.add_child(prop_search)
	prop_list = Tree.new()
	prop_list.hide_root = true
	prop_list.focus_mode = Control.FOCUS_NONE
	prop_list.custom_minimum_size = Vector2(260, 240)
	prop_list.tooltip_text = "The object the Objects tool places."
	prop_list.item_selected.connect(_on_prop_picked)
	box.add_child(prop_list)
	_fill_prop_tree()
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Size")
	prop_size = SpinBox.new()
	prop_size.min_value = 0.01
	prop_size.allow_greater = true
	prop_size.step = 0.01
	prop_size.custom_arrow_step = 0.05
	prop_size.value = 1.0
	prop_size.get_line_edit().focus_mode = Control.FOCUS_CLICK
	prop_size.tooltip_text = "Size of the next object (Shift+wheel resizes one under the mouse)."
	row.add_child(prop_size)
	free_button = Button.new()
	free_button.text = "Free place"
	free_button.toggle_mode = true
	free_button.focus_mode = Control.FOCUS_NONE
	InputActions.bind_text(free_button, "tooltip_text", "Off: new objects lock to the surface under the mouse. On: they float at a height you set ({place_down} / {place_up}). {free_place} switches.")
	free_button.toggled.connect(_set_free_place)
	row.add_child(free_button)
	mount_pick = OptionButton.new()
	mount_pick.focus_mode = Control.FOCUS_NONE
	for t in ["Mount: kind's own", "Mount: base", "Mount: back", "Mount: top"]:
		mount_pick.add_item(t)
	mount_pick.tooltip_text = "Which side of the next object touches the surface under the mouse.\nBase: it stands (sticks out of a wall, hangs upside down from a ceiling).\nBack: it hangs on a wall facing out.\nTop: it hangs from a ceiling.\nKind's own: what the object kind says (base unless set)."
	mount_pick.item_selected.connect(func(_i): _update_preview(get_viewport().get_mouse_position()))
	row.add_child(mount_pick)
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Name")
	prop_name = LineEdit.new()
	prop_name.placeholder_text = "name the last placed object"
	prop_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prop_name.tooltip_text = "The last placed or clicked object. Scripts move it by this name (MOVE, PATROL),\nand lights and sounds can follow it."
	prop_name.text_changed.connect(func(t: String):
		if view.props.has(prop_named):
			view.props[prop_named]["name"] = t.strip_edges())
	row.add_child(prop_name)
	scatter_check = CheckBox.new()
	scatter_check.text = "Scatter randomly while dragging"
	scatter_check.tooltip_text = "Drag to strew many objects at random; Brush size sets the area."
	scatter_check.focus_mode = Control.FOCUS_NONE
	box.add_child(scatter_check)
	_brush_row(box)
	prop_block = CheckBox.new()
	prop_block.text = "Blocks movement"
	prop_block.tooltip_text = "Whether the next object, and the last placed or clicked one, stops walking."
	prop_block.focus_mode = Control.FOCUS_NONE
	prop_block.button_pressed = view.default_block(prop_kind)
	prop_block.toggled.connect(func(on: bool):
		if view.props.has(prop_named):
			view.set_prop_block(prop_named, on))
	box.add_child(prop_block)
	_fill_textures([])
	view.tex.texture_loaded.connect(func(id: String):
		for i in tex_list.item_count:
			if tex_list.get_item_metadata(i) == id:
				_set_tex_icon(i, id))
	panels.register(art_panel, "dm.paint", "Paint", art_box)
	panels.set_hint("dm.paint", "Scene mode")
	_tool_panels()


# Built-in textures, then the host's image files from Foundry.
func _fill_textures(files) -> void:
	if files is Array:
		tex_files = files
	var ids: Array = Textures.BUILT_IN.keys()
	ids.append_array(Textures.library_ids())
	var custom := 0
	if files is Array:
		for f in files:
			if f is String and Textures.is_valid_file(f):
				ids.append("file:" + f)
				custom += 1
	icon_queue.clear()
	for slot in TEX_SLOTS:
		var list: OptionButton = tex_slots[slot]["list"]
		var keep = list.get_item_metadata(list.selected) if list.selected >= 0 \
				else ("" if slot == "object" else "stone")
		if pending_texture in ids and slot == pending_slot:
			keep = pending_texture
		list.clear()
		list.add_item("(original look)" if slot == "object" else "(plain, no texture)")
		list.set_item_metadata(0, "")
		for id in ids.filter(func(i): return i == keep or _tex_match(i)):
			list.add_item(Textures.label(id) + ("  (your file)" if id.begins_with("file:") and not id.contains("/") else ""))
			var i := list.item_count - 1
			list.set_item_metadata(i, id)
			if slot == "wall" and (not id.begins_with("file:") or id.contains("/")):
				icon_queue.append([i, id])
			if id == keep:
				list.select(i)
		if list.selected < 0:
			list.select(0)
	if pending_texture in ids:
		pending_texture = ""
	view.tex.failed.clear()  # a new list retries files that failed before
	if builder != null:
		builder.set_sky_pictures(ids.filter(func(i): return str(i).begins_with("file:") and not str(i).contains("/")))
	art_label.text = ("%d of your own textures found." % custom) if custom > 0 else \
		"Your own textures: put .png/.jpg/.webp files in Foundry's data folder under foundry3d-textures; they appear each time you enter Scene mode."


# True if a texture matches the Textures panel's search (name, category or pack).
func _tex_match(id: String) -> bool:
	var q := tex_search.text.strip_edges().to_lower() if tex_search != null else ""
	return q == "" or Textures.label(id).to_lower().contains(q) or id.to_lower().contains(q)


func _spec(slot: String) -> Dictionary:
	var s: Dictionary = tex_slots[slot]
	var list: OptionButton = s["list"]
	var id = list.get_item_metadata(list.selected) if list.selected >= 0 else ""
	if not id is String or id == "":
		return {}
	return {"t": id, "s": snappedf(s["scale"].value, 0.01), "r": s["turns"], "c": s["tint"].color.to_html(false)}


func _add_tex_slot(box: VBoxContainer, slot: String) -> void:
	_label(box, slot.to_upper() + " TEXTURE")
	var row := HBoxContainer.new()
	box.add_child(row)
	var list := OptionButton.new()
	list.focus_mode = Control.FOCUS_NONE
	list.allow_reselect = true
	list.custom_minimum_size = Vector2(190, 0)
	row.add_child(list)
	_button(row, "From my computer...", func():
		pending_slot = slot
		uploader.pick("texture"))
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Scale")
	var sc := SpinBox.new()
	sc.min_value = 0.01
	sc.allow_greater = true
	sc.step = 0.01
	sc.custom_arrow_step = 0.25
	sc.value = 1.0
	sc.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(sc)
	var s := {"list": list, "scale": sc, "turns": 0}
	s["turn"] = _button(row, "Rotate 0°", func():
		s["turns"] = (s["turns"] + 1) % 4
		s["turn"].text = "Rotate %d°" % (s["turns"] * 90))
	var tint := ColorPickerButton.new()
	tint.color = Color.WHITE
	tint.edit_alpha = false
	tint.custom_minimum_size = Vector2(40, 0)
	row.add_child(tint)
	s["tint"] = tint
	tex_slots[slot] = s
	if slot == "wall":
		tex_list = list  # the map generator reads this one


func _set_tex_icon(i: int, id: String) -> void:
	var ic := view.tex.icon(id)
	if ic == null:
		return
	for slot in TEX_SLOTS:
		var list: OptionButton = tex_slots[slot]["list"]
		if i < list.item_count and list.get_item_metadata(i) == id:
			list.set_item_icon(i, ic)


func _slot_of(kind: String) -> String:
	if kind == "prop":
		return "object"
	return "floor" if kind in ["floor", "area-floor"] else "wall"


# The look of new rooms, walls, floors, roofs and stairs: the Build panel's texture.
func _new_spec(slot: String) -> Dictionary:
	return _spec(slot)


# Textures panel: paint what Select picked.
func _paint_selection() -> void:
	builder._validate()
	var n := 0
	undo_mark("Paint picked things")
	for r in builder.sel:
		match r["t"]:
			"seg":
				view.set_piece_face([r["edge"]], -1, _spec("wall"))
			"room":
				view.set_room(r["i"], "f", _spec("floor"))
			"edge":
				view.set_room(r["i"], "w", _spec("wall"))
			"line", "end":
				view.lines[r["i"]]["w"] = _spec("wall")
				view.request_rebuild()
			"prop":
				view.paint_prop(r["i"], _spec("object"))
			_:
				continue
		n += 1
	undo_commit()
	_status("Painted %d picked things." % n if n > 0 else "Pick walls, rooms or objects with Select first.")


# Paints the object, wall or floor under the mouse; right click copies its texture.
# How far one click reaches is the Paint reach setting (Ctrl = whole room).
func _paint(screen: Vector2, ground: Vector3, pick: bool) -> void:
	var target := _paint_target(screen, ground)
	if target.is_empty():
		return
	if pick:
		if painting == 2 and effect_placed:
			return
		effect_placed = true  # one pick per click
		_use_spec(target["spec"], _slot_of(target["kind"]))
		return
	var spec := _spec(_slot_of(target["kind"]))
	var same := Textures.spec_key(target["spec"]) == Textures.spec_key(spec)
	var scope := _scope()
	var y := view.edit_level
	match target["kind"]:
		"prop":
			if not same:
				view.paint_prop(target["id"], spec)
		"wall":
			view.paint_wall(target["x"], target["z"], target["axis"], spec)
		"floor":
			if scope == 3:
				if not effect_placed:
					effect_placed = true
					view.paint_all_floors(spec)
			else:
				view.paint_floor(target["x"], target["z"], spec)
		"room-wall", "line-wall":
			if scope == 0:
				if not same:
					var wp: Dictionary = view.wall_parts[target["part"]]
					var a: Vector2 = wp["a"]
					var b: Vector2 = wp["b"]
					var length := a.distance_to(b)
					var pt := Vector2(target["point"].x, target["point"].z)
					var t := clampf((pt - a).dot((b - a) / maxf(length, 0.001)), 0.0, length)
					var t0 := floorf(t)
					var t1 := t0 + 1.0
					if t0 < 0.3:
						t0 = 0.0
					if t1 > length - 0.3:
						t1 = length
					if t1 - t0 >= length - 0.01:
						view.paint_part_face(target["part"], target["face"], spec)
					else:
						view.paint_part_face(target["part"], target["face"], spec, t0, t1)
				return
			if effect_placed:
				return  # the bigger reaches paint once per click
			effect_placed = true
			if scope == 1:
				view.set_piece_face([target["edge"]], target["face"], spec)
			elif scope == 3:
				view.paint_all_walls(spec)
				_status("Painted every wall.")
			else:
				# Whole room: every wall facing into the walled area on the
				# clicked side of this wall.
				var wp: Dictionary = view.wall_parts[target["part"]]
				var side: Vector2 = wp["front"]
				if target["face"] == 1:
					side = -side
				elif target["face"] != 0:
					var d := camera.project_ray_normal(screen)
					side = Vector2(-d.x, -d.z).normalized()
				var q := Vector2(target["point"].x, target["point"].z) + side * 0.4
				var res := view.fill_cells(q, y, false)
				if res["open"] or res["cells"].is_empty():
					var list: Array = view.rooms if target["kind"] == "room-wall" else view.lines
					list[target["room"]]["w"] = spec
					view.request_rebuild()
					_status("No walled room on that side: painted the walls of that drawn room instead.")
				else:
					view.paint_walls_around(res["cells"], res["g"], y, spec)
					_status("Painted the walls of that room.")
		"area-floor":
			var g := Vector2(ground.x, ground.z)
			if scope == 0:
				var c := _cell_of(ground)
				if drag_squares.has(c):
					return
				drag_squares[c] = true
				var box := Rect2i(roundi((c.x - 0.5) / 0.25), roundi((c.y - 0.5) / 0.25), 4, 4)
				var cells := Areas.shape_mask(view.floor_shapes_at(y), 0.25, box)
				if cells.is_empty():
					return
				drag_cells.merge(cells)
				# One area for the whole drag: take back what this drag added, then lay it again.
				if drag_grounds > 0:
					view.grounds = view.grounds.slice(0, view.grounds.size() - drag_grounds)
				drag_grounds = view.add_grounds(Areas.trace(drag_cells, 0.25), spec, y, false)
				return
			if effect_placed:
				return
			effect_placed = true
			if scope == 3:
				view.paint_all_floors(spec)
				_status("Painted every floor.")
				return
			var res := view.fill_area(g, y, true)
			if not res["open"] and not res["shapes"].is_empty():
				view.add_grounds(res["shapes"], spec, y, false)
				_status("Painted the floor of that room.")
				return
			# Not walled in (a town's grass, an open cave): the area or room drawn there.
			var gi := view.ground_index_at(g, y)
			if gi >= 0:
				view.grounds[gi]["f"] = spec
				view.request_rebuild()
				_status("Not walled in: painted that whole ground area.")
			else:
				var ri := view.room_at(g)
				if ri >= 0:
					view.set_room(ri, "f", spec)
					_status("Not walled in: painted that whole drawn room.")


func _scope() -> int:
	if Input.is_action_pressed("paint_room"):
		return 2
	return maxi(scope_list.selected, 0) if scope_list != null else 0


func _floor_mode() -> int:
	return maxi(floor_mode_list.selected, 0) if floor_mode_list != null else 0


# What the Paint tool would hit: an object, else the wall the mouse ray meets
# first, else the floor square. {} if nothing.
func _paint_target(screen: Vector2, ground: Vector3) -> Dictionary:
	var id := view.prop_at(ground)
	if id >= 0:
		return {"kind": "prop", "id": id, "spec": view.props[id]["spec"]}
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var best = null
	var best_d := INF
	var half_long := (1.0 + SceneView.WALL_THICK) / 2.0
	var half_thin := SceneView.WALL_THICK / 2.0
	for w in view.walls.values():
		var h := Vector3(half_long if w["axis"] == "x" else half_thin, SceneView.WALL_HEIGHT / 2.0,
				half_thin if w["axis"] == "x" else half_long)
		var centre := Vector3(w["x"], SceneView.WALL_HEIGHT / 2.0, w["z"])
		var hit = AABB(centre - h, h * 2.0).intersects_ray(from, dir)
		if hit != null and from.distance_to(hit) < best_d:
			best_d = from.distance_to(hit)
			best = w
	if best != null and best_d <= from.distance_to(ground) + 0.01:
		return {"kind": "wall", "x": best["x"], "z": best["z"], "axis": best["axis"], "spec": best["spec"]}
	# Room walls (the ray's first hit), then grid floors, then room floors.
	var g := Vector2(ground.x, ground.z)
	var seg_hit := view.room_wall_hit(from, dir)
	if not seg_hit.is_empty() and from.distance_to(seg_hit["point"]) <= from.distance_to(ground) + 0.01 \
			and (best == null or from.distance_to(seg_hit["point"]) < best_d):
		var owner: Array = seg_hit["owner"]
		var list: Array = view.rooms if owner[0] == "room" else view.lines
		var part: Dictionary = view.wall_parts[seg_hit["part"]]
		var spec: Dictionary = list[owner[1]]["w"]
		var pi := view.piece_for(part["edge"])
		if pi >= 0 and not view.pieces[pi]["f"][seg_hit["face"]].is_empty():
			spec = view.pieces[pi]["f"][seg_hit["face"]]
		return {"kind": owner[0] + "-wall", "room": owner[1], "spec": spec, "edge": part["edge"], "face": seg_hit["face"],
				"part": seg_hit["part"], "point": seg_hit["point"]}
	var c := _cell_of(ground)
	var f = view.floors.get(SceneView.floor_key(c.x, c.y))
	if f != null:
		return {"kind": "floor", "x": c.x, "z": c.y, "spec": f["spec"]}
	var fs = view.floor_spec_at(g, view.edit_level)
	if fs != null:
		return {"kind": "area-floor", "spec": fs}
	return {}


# Sets the texture controls to a spec (the Paint tool's right click).
func _use_spec(spec: Dictionary, slot: String) -> void:
	var s: Dictionary = tex_slots[slot]
	var list: OptionButton = s["list"]
	var id: String = spec.get("t", "")
	for i in list.item_count:
		if list.get_item_metadata(i) == id:
			list.select(i)
	if id == "":
		return
	s["scale"].value = float(spec.get("s", 1.0))
	s["turns"] = int(spec.get("r", 0))
	s["turn"].text = "Rotate %d°" % (s["turns"] * 90)
	s["tint"].color = Color.html(spec.get("c", "ffffff"))


func _snap(p: Vector3) -> Vector3:
	return Vector3(snappedf(p.x, 0.25), 0, snappedf(p.z, 0.25))


# Objects: the 0.25 grid, or where the mouse is while no_snap (Alt) is held.
func _prop_snap(p: Vector3) -> Vector3:
	if Input.is_action_pressed("no_snap"):
		return Vector3(snappedf(p.x, 0.01), 0, snappedf(p.z, 0.01))
	return _snap(p)


# Objects: Free place on (the height set with [ / ]) or off (Lock to surface).
func _set_free_place(on: bool) -> void:
	free_place = on
	if free_button != null:
		free_button.set_pressed_no_signal(on)
	if builder != null and builder.free_button != null:
		builder.free_button.set_pressed_no_signal(on)
	if on:
		_status("Free place: %s m above the floor. %s / %s lower and raise it, %s locks to the surface again." % [str(snappedf(free_h, 0.05)),
				InputActions.key_text("place_down"), InputActions.key_text("place_up"), InputActions.key_text("free_place")])
	else:
		_status("Lock to surface: new objects sit on what is under the mouse.")
	_update_preview(get_viewport().get_mouse_position())


# Where and how a new object goes for the mouse at `screen`, or {} over nothing:
# {x, z, y (its level; -1 = as add_prop decides: on the ground storey it sits on
# and follows the ground), h (height above that), rot, rx, rz}. Free place: upright
# at the floor under the mouse plus free_h. Lock to surface: on whatever visible
# surface is under the mouse, its mount side against it (base, back or top).
func _placement(screen: Vector2) -> Dictionary:
	var sp = _surface_point(screen)
	if sp == null:
		return {}
	var at := _prop_snap(sp)
	var flat := {"x": at.x, "z": at.z, "y": -1.0, "h": free_h if free_place else 0.0, "rot": prop_rot, "rx": 0.0, "rz": 0.0}
	if free_place:
		return flat
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var hit := view.surface_hit(from, dir)
	var ceil = null  # the room whose hidden ceiling the object goes on
	if view.levels_shown < INF:  # Hide above: the build level's own ceilings still take objects
		if dir.y > 0.0:
			# Seen from below (the camera inside the room): its ceiling, if nearer.
			for sh in view.shapes_at(view.edit_level):
				var cy := _ceiling_y(sh)
				if from.y < cy:
					var q := from + dir * ((cy - from.y) / dir.y)
					if SceneView.Rooms.inside([sh], Vector2(q.x, q.z)) and (hit.is_empty() or from.distance_to(q) < from.distance_to(hit["position"])):
						hit = {"position": q, "normal": Vector3.DOWN}
						ceil = sh
		elif _mount() == "top":
			# Hanging things: from the ceiling above the floor spot pointed at.
			ceil = _ceiling_shape(Vector2(sp.x, sp.z))
			if ceil != null:
				hit = {"position": Vector3(sp.x, _ceiling_y(ceil), sp.z), "normal": Vector3.DOWN}
	if hit.is_empty():
		return flat
	var n: Vector3 = hit["normal"]
	if ceil == null and n.dot(dir) > 0.0:
		n = -n  # the side facing the camera
	var p: Vector3 = hit["position"]
	if not Input.is_action_pressed("no_snap"):
		var s := p.snapped(Vector3(0.25, 0.25, 0.25))
		p = s - n * n.dot(s - p)  # the grid point, kept on the surface
	var mount := _mount()
	if mount == "base" and n.y > 0.5 and view.edit_level < 0.01 and absf(p.y - view.terrain_y(Vector2(p.x, p.z))) < 0.06:
		return {"x": p.x, "z": p.z, "y": -1.0, "h": 0.0, "rot": prop_rot, "rx": 0.0, "rz": 0.0}  # the ground: follows it, as before
	var bb := _kind_bounds(_prop_kind())
	var off: float = (bb.end.z if mount == "back" else (bb.end.y if mount == "top" else -bb.position.y)) * prop_size.value
	var o := p + n * off  # the mount side touches the surface
	var e := _mount_basis(n, mount).get_euler()
	return {"x": o.x, "z": o.z, "y": view.edit_level, "h": o.y - view.edit_level, "rot": e.y, "rx": e.x, "rz": e.z, "ceil": ceil,
			"on": view.prop_of_node(hit.get("node"))}


# The room shape on the build level whose floor holds p, or null.
func _ceiling_shape(p: Vector2):
	for sh in view.shapes_at(view.edit_level):
		if SceneView.Rooms.inside([sh], p):
			return sh
	return null


# A room shape's own ceiling: its level plus its room's wall height.
func _ceiling_y(sh: Dictionary) -> float:
	return float(sh["y"]) + float(view.rooms[sh["room"]].get("h", SceneView.WALL_HEIGHT))


# The faint outline of the hidden ceiling an object goes on (null hides it).
func _show_ceiling(sh) -> void:
	if ceil_lines == null:
		ceil_lines = MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(0.8, 0.9, 1.0, 0.35)
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ceil_lines.material_override = m
		add_child(ceil_lines)
	if sh == null:
		ceil_lines.visible = false
		return
	var y := _ceiling_y(sh)
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var rings: Array = [sh["outer"]]
	rings.append_array(sh["holes"])
	for ring in rings:
		for i in ring.size():
			var a: Vector2 = ring[i]
			var b: Vector2 = ring[(i + 1) % ring.size()]
			im.surface_add_vertex(Vector3(a.x, y, a.y))
			im.surface_add_vertex(Vector3(b.x, y, b.y))
	im.surface_end()
	ceil_lines.mesh = im
	ceil_lines.visible = true


# The mount side for the next object: the Mount choice, else the kind's own.
func _mount() -> String:
	var i := mount_pick.selected if mount_pick != null else 0
	return Props.mount(_prop_kind()) if i <= 0 else ["base", "back", "top"][i - 1]


# The turn of an object whose mount side lies on a surface facing n; R (prop_rot)
# spins it about n. Base stays upright on floors and slopes up to 60°, top on
# ceilings likewise.
func _mount_basis(n: Vector3, mount: String) -> Basis:
	var spin := Basis(Vector3.UP, prop_rot)
	if mount == "back":
		return _arc(Vector3.FORWARD, n) * Basis(Vector3.BACK, prop_rot)  # objects face -Z
	if mount == "top":
		return spin if n.y < -0.5 else _arc(Vector3.UP, -n) * spin
	return spin if n.y > 0.5 else _arc(Vector3.UP, n) * spin


# The shortest turn taking direction a to b (both of length 1).
func _arc(a: Vector3, b: Vector3) -> Basis:
	var d := a.dot(b)
	if d > 0.9999:
		return Basis()
	if d < -0.9999:
		return Basis(Vector3.RIGHT if absf(a.x) < 0.9 else Vector3.FORWARD, PI)
	return Basis(Quaternion(a, b))


# A kind's mesh bounds at size 1, so a placed object touches its surface.
func _kind_bounds(kind: String) -> AABB:
	if not _bounds_cache.has(kind):
		var n := Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, func(_spec, _local): return preview_mat)
		_bounds_cache[kind] = Models._bounds(n)
		n.free()
	return _bounds_cache[kind]


func _prop_kind() -> String:
	return prop_kind


# A pick in the Clutter list: the Objects tool places that next.
func _on_prop_picked() -> void:
	var it := prop_list.get_selected()
	if _prop_filling or it == null:
		return
	prop_kind = str(it.get_metadata(0))
	if prop_block != null:
		prop_block.set_pressed_no_signal(view.default_block(prop_kind))
	_set_tool("objects")


# The Clutter list: built-in objects, then the asset library's models by pack
# (the search box filters by name or pack).
func _fill_prop_tree() -> void:
	_prop_filling = true
	prop_list.clear()
	var root := prop_list.create_item()
	var q := prop_search.text.strip_edges().to_lower()
	var groups := {}
	var add := func(group: String, label: String, kind: String) -> void:
		if q != "" and not label.to_lower().contains(q) and not group.to_lower().contains(q):
			return
		if not groups.has(group):
			var g := prop_list.create_item(root)
			g.set_text(0, group)
			g.set_selectable(0, false)
			g.collapsed = q == "" and group != "Built-in objects"
			groups[group] = g
		var it := prop_list.create_item(groups[group])
		it.set_text(0, label)
		it.set_metadata(0, kind)
		if kind == prop_kind:
			it.select(0)
	for k in Props.KINDS:
		add.call("Built-in objects", Props.label(k), k)
	for m in Models.list():
		add.call(str(m["source"]) + (" (external)" if m["external"] else ""), str(m["name"]), str(m["kind"]))
	_prop_filling = false


# The Blocks movement tick for a new object: -1 when it is what the kind does anyway.
func _block_choice() -> int:
	var on := prop_block.button_pressed
	return -1 if on == view.default_block(_prop_kind()) else int(on)


# Left click: drag the object under the mouse, or place a new one. Right: remove.
func _object_click(p: Vector3, erase: bool, screen: Vector2) -> void:
	if erase:
		view.remove_prop(view.prop_at(p))
		return
	if prop_drag >= 0:
		if view.props.has(prop_drag):
			var to := _prop_snap(p + prop_drag_off)
			view.move_prop(prop_drag, to.x, to.z)
		return
	if scatter_check != null and scatter_check.button_pressed:
		_scatter(p)
		return
	if effect_placed:
		return
	effect_placed = true  # one object per click
	# The Objects tool always places (on other objects too); Select moves.
	var pl := _placement(screen)
	if pl.is_empty():
		return
	var nid := view.add_prop(_prop_kind(), pl["x"], pl["z"], pl["rot"], prop_size.value, _spec("object"), 0, -1, pl["y"], _block_choice())
	if nid >= 0:
		if _mount() != Props.mount(_prop_kind()):
			view.props[nid]["m"] = _mount()  # the overridden mount side is kept (the gizmo re-sticks on it)
		view.set_prop_h(nid, pl["h"])
		view.set_prop_tilt(nid, pl["rx"], pl["rz"])
		if int(pl.get("on", -1)) >= 0:
			view.attach_prop(nid, int(pl["on"]))  # placed on an object: attached to it
	if nid < 0:
		_status("Too many objects in this scene.")
	else:
		_name_prop(nid)
	_update_preview(get_viewport().get_mouse_position())


func _name_prop(id: int) -> void:
	prop_named = id
	if prop_name != null:
		prop_name.text = str(view.props[id].get("name", "")) if view.props.has(id) else ""
	if prop_block != null and view.props.has(id):
		prop_block.set_pressed_no_signal(view.blocks(id))


# Scatter: drops objects of the chosen kind at random around the mouse (the
# brush size sets the area), keeping a little room between them. Generated
# trees and bushes each get their own shape.
func _scatter(p: Vector3) -> void:
	if p.distance_to(scatter_last) < 0.8 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and painting == 1 and effect_placed:
		return
	effect_placed = true
	scatter_last = p
	var r := maxf(1.0, brush_spin.value / 2.0)
	var tries := int(brush_spin.value) + 1
	var gap := 0.9 * prop_size.value
	for t in tries:
		var q := p + Vector3(randf_range(-r, r), 0, randf_range(-r, r))
		var crowded := false
		for o in view.props.values():
			if Vector2(o["x"] - q.x, o["z"] - q.z).length() < gap:
				crowded = true
				break
		if crowded or view.wall_clearance(Vector2(q.x, q.z)) < 0.4:
			continue
		var size := prop_size.value * randf_range(0.8, 1.25)
		if view.add_prop(_prop_kind(), snappedf(q.x, 0.05), snappedf(q.z, 0.05), randf_range(-PI, PI), size, _spec("object"), 0, randi() & 0x7fffffff, -1.0, _block_choice()) < 0:
			_status("Too many objects in this scene.")
			return


func _hovered_prop() -> int:
	var p = _surface_point(get_viewport().get_mouse_position())
	return view.prop_at(p) if p != null else -1


# R: turns the object under the mouse by 90°, or the next one placed; Ctrl+wheel
# by 15° (angle). dir -1 (Shift+R, wheel down): the other way.
func _turn_object(dir := 1, angle := PI / 2.0) -> void:
	var step := dir * angle
	var id := _hovered_prop()
	if id >= 0:
		view.turn_prop(id, float(view.props[id]["rot"]) - step)
		prop_rot = view.props[id]["rot"]
	else:
		prop_rot = wrapf(prop_rot - step, -PI, PI)
	_update_preview(get_viewport().get_mouse_position())


func _resize_object(k: float) -> void:
	var id := _hovered_prop()
	if id >= 0:
		view.size_prop(id, float(view.props[id]["size"]) * k)
	else:
		prop_size.value = prop_size.value * k
	_update_preview(get_viewport().get_mouse_position())


# A see-through copy of the next object, where it would go.
func _show_prop_preview(pl: Dictionary) -> void:
	var kind := _prop_kind()
	if prop_preview == null or prop_preview_kind != kind:
		if prop_preview != null:
			prop_preview.queue_free()
		if Models.is_kind(kind):
			prop_preview = Models.instance(kind)
			for mi in prop_preview.find_children("*", "MeshInstance3D", true, false):
				(mi as MeshInstance3D).material_override = preview_mat
		else:
			prop_preview = Props.build(kind, {}, func(_spec, _local): return preview_mat)
		prop_preview_kind = kind
		add_child(prop_preview)
	# The same height add_prop() gives a new object placed without one: the
	# terrain on the ground storey, else the build level.
	var base: float = float(pl["y"]) if float(pl["y"]) >= 0.0 else (view.terrain_y(Vector2(pl["x"], pl["z"])) if view.edit_level < 0.01 else view.edit_level)
	prop_preview.position = Vector3(pl["x"], base + float(pl["h"]), pl["z"])
	prop_preview.rotation = Vector3(pl["rx"], pl["rot"], pl["rz"])
	prop_preview.scale = Vector3.ONE * prop_size.value
	prop_preview.visible = true


# The selected enemy's Mörk Borg stats (from the rules bot).
func _show_sheet() -> void:
	if sheet_label == null:
		return
	var sh = sheet_cache.get(selected_id)
	if selected_id == "" or not sh is Dictionary:
		sheet_label.text = "" if selected_id == "" else "Loading stats ..."
		return
	var lines := []
	if str(sh.get("armor", "")) != "":
		lines.append("Armour: " + str(sh["armor"]))
	if str(sh.get("attack", "")) != "":
		lines.append("Attack: " + str(sh["attack"]))
	lines.append("Morale: " + str(sh.get("morale", "?")))
	if str(sh.get("special", "")) != "":
		lines.append("Special: " + str(sh["special"]))
	lines.append("Right click: move.  Right click a player: attack.")
	sheet_label.text = "\n".join(PackedStringArray(lines))


# ---------------- Drags, undo, placing a generated building ----------------

# A mouse button let go (or found released): ends painting, an object drag, or
# a "Fill empty ground" box.
func _end_drag(screen: Vector2) -> void:
	if terrain_dirty:
		view.rebuild_terrain()
		terrain_dirty = false
	if painting != 0 and tool == "floor" and _floor_mode() == 2 and box_from != null:
		var p = _ground_point(screen)
		if p != null:
			var r := Rect2(Vector2(box_from.x, box_from.z), Vector2.ZERO).expand(Vector2(p.x, p.z))
			r.position = r.position.floor()
			r.end = r.end.ceil()
			if r.size.x >= 1.0 and r.size.y >= 1.0:
				var shapes := view.empty_area(r, view.edit_level)
				if shapes.is_empty():
					_status("No empty ground in that box (or it's too big).")
				else:
					view.add_grounds(shapes, _new_spec("floor"), view.edit_level, true)
					_status("Laid ground where there was no floor.")
	box_from = null
	if box_mesh != null:
		box_mesh.visible = false
	painting = 0
	prop_drag = -1
	undo_commit()


# Undo: the whole scene and its triggers are copied before each edit (mouse
# press, builder key, Generate) and kept only if the edit changed something.
const UNDO_MAX := 40


func _snapshot() -> Dictionary:
	return {"scene": view.to_data(), "logic": _logic_data()}


# Another scene is in the view: undo must not bring the last one back into it.
func _undo_forget() -> void:
	undo_stack.clear()
	redo_stack.clear()
	undo_pending = null
	undo_last = _snapshot()
	undo_last_json = JSON.stringify(undo_last)


var undo_pending_json := ""
var undo_pending_label := ""    # the name of the step undo_mark began ("Undo Move")
var changed_controls := {}      # panel controls changed since the last recorded step (they name it)
var edit_menu: MenuButton
var view_menu: MenuButton
var help_menu: MenuButton
# Menus: [id, label, key action ("" = none), tooltip, "check" for a tick item]; [-1] = separator.
const EDIT_ITEMS := [
	[0, "Undo", "undo", "Undo the last change to the scene."],
	[1, "Redo", "redo", "Redo the change you undid."],
	[-1],
	[2, "Copy", "copy", "Copy the selection (kept while the game runs)."],
	[3, "Paste", "paste", "Paste the copy in the middle of the view, on the build level."],
	[4, "Duplicate", "duplicate", "Copy the selection one square toward the screen's bottom right (Play mode: the selected enemy)."],
	[5, "Delete", "delete", "Delete the selection."],
	[6, "Select all", "select_all", "Select everything on the build level (Play mode: the enemies on it)."],
	[-1],
	[7, "Group", "group", "Lock the picked things together: picking one picks all."],
	[8, "Ungroup", "ungroup", "Undo Group for the picked things."],
	[10, "Attach", "", "Attach the picked objects to the one picked last: they then move, turn, resize, copy and delete with it."],
	[11, "Detach", "", "Detach the picked objects from what they are attached to."],
	[-1],
	[9, "Settings...", "", "Graphics, audio, controls and interface, saved on this computer."],
]
const VIEW_ITEMS := [
	[0, "Panels...", "", "Show, hide or move the panels, and pick what the side windows show."],
	[1, "Top dock", "", "A dock along the top of the screen for panels.", "check"],
	[2, "Bottom dock", "", "A dock along the bottom of the screen for panels.", "check"],
	[3, "Reset layout", "", "Put every panel back where it started."],
	[-1],
	[4, "Show light/sound icons", "", "Markers on free lights and sounds, for you only (players never see them). Saved in Settings.", "check"],
]
const HELP_ITEMS := [
	[0, "Keys", "help", "The keys for the mode you are in."],
]
var undo_last = null           # the scene as of the last recorded step
var undo_last_json := ""


# Changes made since the last recorded step without a snapshot of their own
# (panel sliders, the Light & sound panel, trigger edits, R turns) become a
# step of their own, so Ctrl+Z never throws them away with the next one.
func _record_unrecorded(cur_json: String) -> void:
	if undo_last != null and cur_json != undo_last_json:
		var entry: Dictionary = undo_last.duplicate()
		entry["label"] = _unrecorded_label()
		undo_stack.append(entry)
		if undo_stack.size() > UNDO_MAX:
			undo_stack.pop_front()
		redo_stack.clear()
	changed_controls.clear()


# The name of a step made from changes without a step of their own (decision D):
# one control: "Change <its label>"; several in one panel: "Change <panel> settings";
# several panels: "Change N settings"; no control: "Change scene".
func _unrecorded_label() -> String:
	var list: Array = changed_controls.keys().filter(func(c): return is_instance_valid(c))
	if list.is_empty():
		return "Change scene"
	if list.size() == 1:
		var l := _control_label(list[0])
		if l != "":
			return "Change " + l
		var t := _panel_title(list[0])
		return ("Change %s setting" % t) if t != "" else "Change scene"
	var titles := {}
	for c in list:
		titles[_panel_title(c)] = true
	if titles.size() == 1 and not titles.has(""):
		return "Change %s settings" % str(titles.keys()[0])
	return "Change %d settings" % list.size()


# A control's own name: a tick box's text, else the label in front of it, else its tooltip.
func _control_label(c: Control) -> String:
	if c is CheckBox and (c as CheckBox).text.strip_edges() != "":
		return _short_label((c as CheckBox).text)
	var p := c.get_parent()
	if p != null:
		var best := ""
		for s in p.get_children():
			if s == c:
				break
			if s is Label and (s as Label).text.strip_edges() != "":
				best = (s as Label).text
		if best != "":
			return _short_label(best)
	if c.tooltip_text.strip_edges() != "":
		return _short_label(c.tooltip_text)
	return ""


# The first phrase of a label or tooltip ("Wall height for new rooms; ..." -> "Wall height").
func _short_label(t: String) -> String:
	var s := t
	for cut in ["\n", ";", ":", "(", ". "]:
		var i := s.find(cut)
		if i > 0:
			s = s.substr(0, i)
	return s.strip_edges().trim_suffix(".")


# The title of the GM panel a control is in, or "".
func _panel_title(c: Node) -> String:
	var n: Node = c
	while n != null:
		for id in panels.panels:
			if panels.panels[id]["panel"] == n:
				return str(panels.panels[id]["title"])
		n = n.get_parent()
	return ""


# Listens to every control in the GM panels, so a change made there can name its undo step.
func _watch_panels() -> void:
	for id in panels.panels:
		if str(id).begins_with("dm."):
			_watch(panels.panels[id]["panel"])


func _watch(n: Node) -> void:
	for c in n.get_children():
		if c is SpinBox or c is HSlider:
			c.value_changed.connect(func(_v): changed_controls[c] = true)
		elif c is CheckBox:
			c.toggled.connect(func(_on): changed_controls[c] = true)
		elif c is OptionButton:
			c.item_selected.connect(func(_i): changed_controls[c] = true)
		elif c is ColorPickerButton:
			c.color_changed.connect(func(_col): changed_controls[c] = true)
		elif c is LineEdit:
			c.text_changed.connect(func(_t): changed_controls[c] = true)
		elif c is TextEdit:
			c.text_changed.connect(func(): changed_controls[c] = true)
		else:
			_watch(c)


# The name of a mouse edit with the current tool (right: the right button).
func _edit_label(right: bool) -> String:
	if tool == "select":
		return "Move"
	if tool == "paint":
		return "Paint"
	if tool == "terrain":
		return "Shape Terrain"
	var n := str(tool_buttons[tool].text) if tool_buttons.has(tool) else tool.capitalize()
	return ("Remove " if right else "Place ") + n


func undo_mark(label := "Change scene") -> void:
	if undo_pending == null:
		var cur := _snapshot()
		var j := JSON.stringify(cur)
		_record_unrecorded(j)
		undo_pending = cur
		undo_pending_json = j
		undo_pending_label = label
		undo_last = cur
		undo_last_json = j


# Keeps the snapshot taken by undo_mark if the scene changed since. keep_open:
# leave it pending when nothing changed yet (the edit may finish later).
func undo_commit(keep_open := false) -> void:
	if undo_pending == null:
		return
	var before: Dictionary = undo_pending
	var cur := _snapshot()
	var j := JSON.stringify(cur)
	if j == undo_pending_json:
		if not keep_open:
			undo_pending = null
		return
	undo_pending = null
	dirty_timer = 0.0  # saved, and seen by players, right away
	undo_last = cur
	undo_last_json = j
	before["label"] = undo_pending_label  # Edit > "Undo <label>"
	undo_stack.append(before)
	if undo_stack.size() > UNDO_MAX:
		undo_stack.pop_front()
	redo_stack.clear()


func _undo_input(event: InputEvent) -> bool:
	# Redo is checked first: Ctrl+Shift+Z also matches Ctrl+Z. Held keys repeat, as before.
	var redo := event.is_action_pressed("redo", true)
	if not redo and not event.is_action_pressed("undo", true):
		return false
	if InputActions.is_typing(self):
		return false  # the text box's own undo
	undo_step(redo)
	return true


# One step back (or forward: redo) on the scene's undo stack. Ctrl+Z / Ctrl+Y
# and every panel's Undo button come here, so there is only one stack.
func undo_step(redo: bool) -> void:
	var from: Array = redo_stack if redo else undo_stack
	var to: Array = undo_stack if redo else redo_stack
	if redo and from.is_empty():
		_status("Nothing to redo.")
		return
	undo_pending = null
	builder.cancel()
	var cur := _snapshot()
	var cur_json := JSON.stringify(cur)
	if not redo:
		_record_unrecorded(cur_json)
	elif undo_last != null and cur_json != undo_last_json:
		redo_stack.clear()  # changed since the undo: redoing would throw that away
		_status("Nothing to redo (the scene changed since).")
		return
	if from.is_empty():
		_status("Nothing to undo.")
		return
	var snap: Dictionary = from.pop_back()
	cur["label"] = snap.get("label", "Change scene")  # the step keeps its name on the other stack
	to.append(cur)
	var level := view.edit_level
	builder.clear_selection()
	if not await view.load_data(snap["scene"]):
		return
	view.edit_level = level
	_set_logic(snap["logic"])
	builder.sync_sky()
	fx_panel.sync()
	_redraw_logic()
	undo_last = _snapshot()
	undo_last_json = JSON.stringify(undo_last)
	_status(("Redone: " if redo else "Undone: ") + str(snap.get("label", "Change scene")) + ". %d more step%s to undo." % [undo_stack.size(), "" if undo_stack.size() == 1 else "s"])


# The generator made one building: it follows the mouse until clicked down.
func start_stamp(data: Dictionary) -> void:
	stamp = data
	if not edit_mode:
		_set_edit_mode(true)
	_show_stamp(get_viewport().get_mouse_position())
	_status("Click where the building goes. %s / %s turn it; right click or %s stops placing." % [InputActions.key_text("rotate"), InputActions.key_text("rotate_back"), InputActions.key_text("cancel")])


func _stamp_input(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		_show_stamp(event.position)
		return false
	if event is InputEventKey and not InputActions.is_typing(self):
		if event.is_action_pressed("rotate"):
			# Shift+R (rotate_back) also matches rotate: a quarter turn the other way.
			stamp_turns = (stamp_turns + (3 if event.is_action_pressed("rotate_back") else 1)) % 4
			_show_stamp(get_viewport().get_mouse_position())
			return true
		if event.is_action_pressed("cancel"):
			_stop_stamp()
			return true
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_stop_stamp()
			return true
		if event.button_index == MOUSE_BUTTON_LEFT:
			var p = _ground_point(event.position)
			if p != null:
				undo_mark("Place building")
				_place_stamp(Vector2(snappedf(p.x, 0.5), snappedf(p.z, 0.5)))  # commits the undo step once built
			return true
	return false


func _stop_stamp() -> void:
	stamp = null
	if stamp_node != null:
		stamp_node.visible = false
	_status("Stopped placing buildings.")


func _stamp_pt(q, at: Vector2) -> Vector2:
	return Vector2(float(q[0]), float(q[1])).rotated(stamp_turns * PI / 2.0) + at


# Outline of the building's rooms and inner walls where it would go.
func _show_stamp(screen: Vector2) -> void:
	var p = _ground_point(screen)
	if stamp == null or p == null:
		return
	if stamp_node == null:
		stamp_node = MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(0.3, 1.0, 0.5)
		m.no_depth_test = true
		stamp_node.material_override = m
		view.add_child(stamp_node)
	var at := Vector2(snappedf(p.x, 0.5), snappedf(p.z, 0.5))
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var y := view.edit_level + 0.05
	for r in stamp["rooms"]:
		var pts: Array = r["p"]
		for i in pts.size():
			var a := _stamp_pt(pts[i], at)
			var b := _stamp_pt(pts[(i + 1) % pts.size()], at)
			im.surface_add_vertex(Vector3(a.x, y, a.y))
			im.surface_add_vertex(Vector3(b.x, y, b.y))
	for l in stamp["lines"]:
		var a := _stamp_pt(l["a"], at)
		var b := _stamp_pt(l["b"], at)
		im.surface_add_vertex(Vector3(a.x, y, a.y))
		im.surface_add_vertex(Vector3(b.x, y, b.y))
	im.surface_end()
	stamp_node.mesh = im
	stamp_node.visible = true


# Adds the building to the scene: its own lock group, on the level being edited.
func _place_stamp(at: Vector2) -> void:
	var data := view.to_data()
	var base: int = data["textures"].size()
	data["textures"].append_array(stamp["textures"])
	var group := 0
	for r in data["rooms"]:
		group = maxi(group, int(r["g"]))
	for l in data["lines"]:
		group = maxi(group, int(l["g"]))
	for o in data["props"]:
		group = maxi(group, int(o[6]))
	group += 1
	var y := view.edit_level
	var idx := func(v) -> int: return int(v) + base if (v is int or v is float) and int(v) >= 0 else -1
	var turn := stamp_turns * PI / 2.0
	for r in stamp["rooms"]:
		var nr: Dictionary = r.duplicate(true)
		var pts := []
		for q in r["p"]:
			var v := _stamp_pt(q, at)
			pts.append([v.x, v.y])
		nr["p"] = pts
		for k in ["f", "w", "r"]:
			nr[k] = idx.call(r.get(k, -1))
		nr["g"] = group
		nr["y"] = y
		data["rooms"].append(nr)
	for l in stamp["lines"]:
		var nl: Dictionary = l.duplicate(true)
		var a := _stamp_pt(l["a"], at)
		var b := _stamp_pt(l["b"], at)
		nl["a"] = [a.x, a.y]
		nl["b"] = [b.x, b.y]
		nl["w"] = idx.call(l.get("w", -1))
		nl["g"] = group
		nl["y"] = y
		data["lines"].append(nl)
	for d in stamp["doors"]:
		var nd: Array = (d as Array).duplicate()
		var v := _stamp_pt(d, at)
		nd[0] = v.x
		nd[1] = v.y
		while nd.size() < 6:
			nd.append([0, 0, "", 0.0][nd.size() - 2])
		nd[5] = y
		data["doors"].append(nd)
	for o in stamp["props"]:
		var no: Array = (o as Array).duplicate()
		var v := _stamp_pt([o[1], o[2]], at)
		no[1] = v.x
		no[2] = v.y
		no[3] = wrapf(float(o[3]) - turn, -PI, PI)  # the plan's turn, as a facing
		no[5] = idx.call(o[5])
		no[6] = group
		while no.size() < 9:
			no.append(-1 if no.size() == 7 else y)
		no[8] = y
		data["props"].append(no)
	builder.clear_selection()
	if not await view.load_data(data):
		return
	view.edit_level = y
	builder.sync_sky()
	fx_panel.sync()
	_redraw_logic()
	_status("Building placed (locked together: Select moves it as one). Click again for another; right click or %s stops." % InputActions.key_text("cancel"))
	undo_commit()


# The "Fill empty ground" box while it's dragged (whole squares).
func _show_box(a: Vector2, b: Vector2) -> void:
	var r := Rect2(a, Vector2.ZERO).expand(b)
	r.position = r.position.floor()
	r.end = r.end.ceil()
	if box_mesh == null:
		box_mesh = MeshInstance3D.new()
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(1.0, 0.85, 0.3)
		m.no_depth_test = true
		box_mesh.material_override = m
		view.add_child(box_mesh)
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var y := view.edit_level + 0.05
	var c := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		im.surface_add_vertex(Vector3(c[i].x, y, c[i].y))
		im.surface_add_vertex(Vector3(c[(i + 1) % 4].x, y, c[(i + 1) % 4].y))
	im.surface_end()
	box_mesh.mesh = im
	box_mesh.visible = true


# A file from this computer is now in Foundry.
func _on_asset_saved(kind: String, file_name: String, path: String) -> void:
	if kind == "texture":
		pending_texture = "file:" + file_name
		send.call({"type": "texture-list"})  # the list comes back with it; then it's picked
		_status("Saved %s in Foundry. It's picked in Textures." % file_name)
	else:
		fx_panel.use_sound_file(path)
		_status("Saved %s in Foundry. The Sound tool places it now." % file_name)
