extends Node3D
# DM layer: bird's-eye camera, the GM's top bar (Scene / Play and the menus), and
# what is in the windows. dm_frame.gd draws the tool strip and the bottom line.
# Each window has one job (docs/ui-rules.md): Tool settings = the tool in use,
# Library = what it places or paints with, Selection = what is picked, then World,
# Generator, Music, Combat and Keys. Scene mode edits the world (dm_builder.gd,
# dm_stickers.gd, dm_fx.gd, dm_generator.gd); Play mode runs the game.
# Scenes are saved, loaded, deleted and shown to players through the rules bot,
# which keeps them in Foundry's data folder. The scene itself lives in
# scene_view.gd. Triggers and checkpoints (scripts: rules-bot/triggers.js) are
# saved with the scene but kept where players can't read them; only the DM sees
# them on the map. The menus follow docs/ui-rules.md.

const AssetCache := preload("res://asset_cache.gd")
const GameWindow := preload("res://game_window.gd")
const GraveRunner := preload("res://grave_runner.gd")
const PAN_SPEED := 12.0        # squares per second at the default zoom
const ZOOM_DEFAULT := 16.0
const ZOOM_LEAST := 0.02       # no limit in use, only where the numbers stop working: 2 cm from the thing ...
const ZOOM_MOST := 50000.0     # ... and 50 km above it
const FAST_PAN := 3.0          # Shift+WASD speed multiplier
const CAM_PITCH_DEFAULT := 1.28  # radians above the ground (about 73 degrees, the old fixed view)
const CAM_PITCH_MAX := 1.55    # straight down; minus that: straight up
const Pointer := preload("res://pointer.gd")
const PLACING := ["objects", "pictures"]  # tools that put down objects
const ORBIT_SPEED := 0.008     # radians per pixel dragged
const CAM_DIST_PER_ZOOM := 1.044  # camera distance from the focus per unit of zoom
const CAM_TURN_STEP := PI / 4.0  # Q / E turn the camera 45 degrees
const CAM_GLIDE_TIME := 0.2    # seconds a Q / E turn takes
const FRAME_GLIDE_TIME := 0.25 # seconds F (frame) and Home (reset view) take
const CLICK_SLOP := 5.0        # pixels a right click may move and still give orders
# The File menu: [id, label, key action ("" = none), tooltip]. Labels show the key from the registry.
const FILE_ITEMS := [
	[0, "New", "scene_new", "Start a new, empty scene (asks for its name)."],
	[10, "New from 3D model...", "", "A new scene that is a 3D model from this computer: a building, a cave, a whole landscape. Its floors, stairs and walls work as they are; size, turn and height are in the World window."],
	[1, "Open...", "scene_open", "Open a saved scene, rename one, or delete one (asks first)."],
	[6, "Add a saved scene...", "", "Lay a whole saved scene into the open one, turned as you like: rooms, ground, objects, lights, sounds, triggers and creatures. The saved scene stays as it is."],
	[3, "Save as...", "scene_save_as", "Save the whole scene under a new name (asks before replacing a saved scene). Changes save by themselves."],
	[8, "Rename...", "", "Give this scene another name. Its players, creatures, items, triggers and music stay with it, also in the middle of a game."],
	[4, "Show to players", "", "Bring the players to the scene you are viewing. A scene without a name asks for one first."],
	[5, "Log-in picture...", "", "The picture everybody sees behind the log-in screens."],
	[9, "Launch bot", "", "Start the rules bot on this computer, with the user picked when joining. Grey while one is in Foundry or on its way."],
	[7, "Leave game...", "", "Log out and go back to the start screen, where you can join again. The players stay in the game."],
]
const SceneView := preload("res://scene_view.gd")
const Effects := preload("res://effects.gd")
const Textures := preload("res://textures.gd")
const Props := preload("res://props.gd")
const Models := preload("res://models.gd")
const Reach := preload("res://reach.gd")
const DmJoin := preload("res://dm_join.gd")
const STOP_EARLY := 3.0    # squares: a creature reaching farther attacks from where it first can, others go up close
const Pathfind := preload("res://pathfind.gd")
const Behave := preload("res://dm_behave.gd")
const DmTravel := preload("res://dm_travel.gd")
const DmModel := preload("res://dm_model.gd")
const Scatter := preload("res://scatter.gd")
const DmBuilder := preload("res://dm_builder.gd")
const DmGround := preload("res://dm_ground.gd")
const DmCarve := preload("res://dm_carve.gd")
const DmSmooth := preload("res://dm_smooth.gd")
const Picker := preload("res://picker.gd")
const DmLaid := preload("res://dm_laid.gd")
const DmContent := preload("res://dm_content.gd")
const DmNpc := preload("res://dm_npc.gd")
const AssetBrowser := preload("res://asset_browser.gd")
const ObjectPicker := preload("res://object_picker.gd")
const Avatar := preload("res://avatar.gd")
const DmFrame := preload("res://dm_frame.gd")
const DmGenerator := preload("res://dm_generator.gd")
const DmFx := preload("res://dm_fx.gd")
const Footing := preload("res://footing.gd")
const Resting := preload("res://resting.gd")
const BrushMarker := preload("res://brush_marker.gd")
const BuildGrid := preload("res://build_grid.gd")
const DmStickers := preload("res://dm_stickers.gd")
const DmPictures := preload("res://dm_pictures.gd")
const SoundMixer := preload("res://sound_mixer.gd")
const TextureLook := preload("res://texture_look.gd")
const DmHardGround := preload("res://dm_hard_ground.gd")
const TriggerReset := preload("res://trigger_reset.gd")
const LooksWindow := preload("res://looks_window.gd")
const CleanUp := preload("res://clean_up.gd")
const DmFill := preload("res://dm_fill.gd")
const StatusWindow := preload("res://status_window.gd")
const GroupsWindow := preload("res://groups_window.gd")
const TurnRules := preload("res://turn_rules.gd")
const DmSplash := preload("res://dm_splash.gd")
const AssetUpload := preload("res://asset_upload.gd")
const SceneUpload := preload("res://scene_upload.gd")
const InputActions := preload("res://input_actions.gd")
const SoftMoves := preload("res://soft_moves.gd")
const ThingCard := preload("res://thing_card.gd")

var send: Callable             # set by main: sends a message to the rules bot
var main                       # set by main: the game itself
var panels                     # set by main: the UI panel manager (ui_panels.gd)
var enemies: Dictionary        # set by main: token id -> {node, name, kind, target, rot, hp, max_hp, dead}
var others: Dictionary         # set by main: the players, user id -> {node, ...}
var enemy_looks: Dictionary    # set by main: enemy id -> {lk, look} (own looks given in the character editor)
var creature_look: Callable    # set by main: a creature's look as it stands there (its id)
var edit_entry: Callable       # set by main: opens the character editor on a look of a kind's list
var edit_look: Callable        # set by main: opens the character editor on NPCs / enemies (their ids)
var open_scene: Callable       # set by main: opens a saved scene behind the loading screen
var camera: Camera3D           # set by main: the shared camera
var view: SceneView            # set by main: the shared 3D scene
var open_settings: Callable    # set by main: opens the Settings screen (settings.gd)
var setting: Callable          # set by main: reads one Settings value (settings.gd), e.g. "gm_pan_speed"
var set_setting: Callable      # set by main: changes one Settings value (saved), e.g. "show_fx_icons"

var active := false
var edit_mode := true          # true = scene edit mode, false = GM mode
var tool := "select"           # the tool in use: a Scene tool (dm_frame.gd TOOLS), or "gm" in Play mode (then gm_tool says which)
var build_tool := "select"     # the Scene mode tool, kept while in Play mode
var tool_group := ButtonGroup.new()
var build_item := "room"       # the placing tool used last (key 2)
var looks := {"wall": {"t": "stone", "s": 1.0, "r": 0, "c": "ffffff"},
	"floor": {"t": "stone", "s": 1.0, "r": 0, "c": "ffffff"}, "object": {}, "world": {}, "path": {}, "cave": {"t": "rock", "s": 1.0, "r": 0, "c": "ffffff"}, "cave_floor": {"t": "dirt", "s": 1.0, "r": 0, "c": "ffffff"},  # what new things look like ({} = plain / own look)
	"new_face": {}, "new_base": {}, "picked_face": {}, "picked_base": {}}  # wall_controls.gd: textures on Village kit walls
var look_buttons := {}         # the same keys -> the button that shows and changes it
var look_popup: PopupPanel     # picks one of them (_open_look)
var look_browser               # its list (asset_browser.gd)
var look_title: Label
var look_edit                  # its texture (texture_look.gd)
var look_of := ""              # which of them it is open for
var _browsers := {}            # what is chosen from -> its list, never seen itself (browse)
var _browse_done := Callable() # ... and who asked
var marker                     # brush_marker.gd: what a click or drag at the mouse changes
signal look_changed(slot: String)  # by hand, in the window of _open_look
var paint_look                 # Surfaces: the texture a click paints (texture_look.gd)
var pending_slot := "paint"    # what an uploaded texture is for: "paint", "sticker" or a key of looks
var frame                      # dm_frame.gd: the tool strip and the bottom line
var top_bar: PanelContainer
var tool_box: VBoxContainer    # Tool settings: a part per tool, one shows
var tool_parts := {}           # tool id ("play:<id>" in Play mode) -> its part
var tool_help: Label
var pointer                    # pings and the Measure tool (pointer.gd)
var area                       # aims what works on an area (area.gd)
var area_box: HFlowContainer   # Selection, while an ability is aimed: its area
var area_shape: OptionButton
var area_size: SpinBox
var area_part: SpinBox         # a cone's angle, a line's width
var area_part_label: Label
var area_self: CheckBox
var area_walls: CheckBox
var brush_row: HBoxContainer   # Tool settings: Brush size, for the tools that paint with a brush
var library                    # Library, Scene mode: textures and objects with their tags (asset_browser.gd)
var library_parts := {}        # true (Scene) / false (Play) -> its part
var world_light: VBoxContainer # World: where dm_fx.gd puts the scene's lighting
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
var orbit_button := 0          # mouse button turning the camera (0 = none)
var orbit_from := Vector2.ZERO # where that drag began
var orbit_at := Vector3.ZERO   # what it turns around
var orbit_moved := false       # false = still a click
var await_party := false       # an empty travel scene was opened: the view goes to the party once the rules bot says where it is
var cam_yaw := 0.0             # camera turn around the focus (0 = looking north)
var cam_pitch := CAM_PITCH_DEFAULT  # camera height angle above the ground
var cam_glide := {}            # Q / E / F / Home: the glide in progress {yaw0, yaw1, pitch0, pitch1, focus0, focus1, zoom0, zoom1, t, d}; {} = none
var rmb_from = null            # Play mode: where a right click began (orders on release if it didn't move)
var tool_buttons := {}
var file_menu: MenuButton       # the top bar's File menu
var title_label: Label          # the top bar's title: the scene being edited ("Untitled" until saved)
var scene_names: Array = []     # the saved scenes, from the rules bot's scene list
var names_known := false        # it has come: not yet while the GM is in without a rules bot
var open_dialog: ConfirmationDialog  # File > Open...: the saved scenes, search, Open and Delete
var open_search: LineEdit
var open_list: ItemList
var open_note: Label
var save_dialog: ConfirmationDialog  # File > Save as...: asks for the name
var save_edit: LineEdit
var rename_dialog: ConfirmationDialog  # File > Rename..., and Rename... in the Open dialog
var rename_edit: LineEdit
var rename_note: Label
var replace_dialog: ConfirmationDialog  # Save as onto a saved scene's name asks here first
var save_then_show := false     # Show to players on a never-saved scene: show it once named
var save_new := false           # the name asked for is a new, empty scene's
# Changes save by themselves and players see them live (_live_push).
var live_base := ""             # the last change the rules bot took over; "" = it needs the whole scene
var live_data := {}             # the scene as it was then ({scene, logic}); the next change is sent as a difference
var live_id := ""               # the change on its way to the rules bot, "" = none
var live_sent := {}             # the scene as sent with it
var live_unstored := ""         # the last change that isn't in Foundry yet
var live_after := 0             # msec: no new try before this (after an error)
var leave := Callable()         # File > Leave game... (main.gd)
var launch_bot := Callable()    # File > Launch bot (main.gd)
var bot_missing := func(): return false  # whether there is none
var live_action := Callable()   # runs once everything is stored (Open, Leave game, closing the window, ...)
var live_left := 0.0            # seconds it waits for that
const LIVE_WAIT := 20.0
var now_state := {}             # the scene at the last check for changes ({scene, logic})
var delete_dialog: ConfirmationDialog  # the Open dialog's Delete asks here first
var saved_state := {}           # the scene as last saved, opened or started; changes compare to it ({} = never)
var unsaved := false            # changes since then: the title shows "*"
var dirty_timer := 0.0          # until the next unsaved check
const DIRTY_CHECK := 1.0        # seconds between unsaved checks
var save_pending := ""          # the scene being saved, until the rules bot answers
var save_source := ""           # the scene it was when that save began (another name: Save as)
var save_pending_state := {}    # the scene as it was sent
var save_upload_id := ""        # its upload (scene_upload.gd); the bot's answers carry it
var model_waits := {}           # 3D model on its way to Foundry -> what is saved once it is there
var model_failed := {}          # one that couldn't be stored -> when to try again
var note_dialog: AcceptDialog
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
var chip_label: MenuButton      # top bar: "Players are on: crypt" (amber when that is another scene); its menu sends some of them elsewhere
var reload_button: Button       # top bar
var reload_keep := {}           # while our scene loads anew: what the GM goes on with after it
var chip_show: Button           # top bar: shows the edited scene to the players in one click
var chip_go: Button             # top bar: opens the scene the players are on
var where_list: Array = []      # the players' characters: {userId, name, player, scene, away, extra} (rules bot, "where")
var chip_ticked := {}           # user ids ticked in the menu of chip_label
var show_who: Array = []        # who "Show to players" is for (user ids, empty = everyone)
var chip_state := ""            # what these last showed (redrawn only when it changes)
const CHIP_AMBER := Color(1.0, 0.72, 0.2)
var status_label: Label

# GM mode: enemies
var gm_tool := "select"        # Play mode's tool: "select", "place" (Creature) or "item"
var gm_tool_buttons := {}
var selected_id := ""          # the first selected enemy (its sheet shows)
var picked_players: Array = [] # user ids of the selected player characters, beside the creatures in `selection`
var selected_player := ""      # the (first) one while no creature is selected with them; "" = none
var selection: Array = []      # every selected enemy id (box or Shift+click)
var rings: Array = []          # one ring per selected enemy
var box_start = null           # screen point where a selection box began
var box_rect: ColorRect
var target_mode := false       # "Attack..." pressed: the next click picks a character or creature
var sheet_label: Label         # the selected enemy's stats
var aiming := {}               # an ability waiting for its targets: {by, ability, name, targets}; {} = none
var enemy_ranges := {}         # enemy id -> how far its own attack reaches (reach.gd), from the rules bot
var reach_ring: MeshInstance3D # how far the ability that is being aimed reaches
var reach_label: Label         # at the mouse while aiming: distance and whether it reaches
var ability_box: HFlowContainer  # what the selected character can do, one button each
var ability_cache := {}        # whoever was asked about (str(_actor())) -> their abilities, as last heard
var ability_shown: Array = []  # what ability_box has buttons for
const ANSWER_WAIT := 1.5       # s the last one's things stay in Selection while the rules bot is asked about the next
var ability_use: Button        # uses the ability on the targets picked with Shift, or on nobody
var sheet_cache := {}          # enemy id -> stats from the rules bot
var keys_label: Label
var turn_enemy := ""           # in turn-based mode: the enemy whose turn it is
var mode_buttons := {}
var dragging := false
var drag_group: Array = []     # who is dragged: [{id, player, from: Vector3}]
var drag_floor := Vector3.ZERO # Play mode: the floor under the mouse where the drag began
var drag_from := Vector2.ZERO  # Play mode: where the mouse went down on the dragged creature
var place_rot := 0.0           # facing for newly placed enemies (R turns it)
var loaded_scene := ""         # the scene in the DM's view (loaded or saved here)
var shown_scene := ""          # the scene players see (from the rules bot)
var content                    # the Foundry content browser (dm_content.gd)
var npc_dialog                 # "New NPC..." (dm_npc.gd)
var npc_dress := ""            # a just-placed NPC to open in the character editor once it shows
var sel_label: Label           # Selection: whose stats show, when several are picked
var hp_spin: SpinBox
var height_spin: SpinBox
var count_spin: SpinBox
var remove_dialog: ConfirmationDialog  # Edit > Remove all enemies asks here first
const RollLog := preload("res://roll_log.gd")
var roll_log: RollLog           # set by main: the dice log
var handouts                   # set by main: handouts.gd
var handout_ui                 # the Handouts window (dm_handouts.gd)
var roll_view: RollLog.View     # ... as the Combat window shows it
var rolls_public: CheckBox
var roll_hide_button: Button
var undo_button: Button
var ring: MeshInstance3D       # marks the selected enemy

# Triggers and checkpoints (the scene's "logic"; saved with it)
var trigger_templates := [
	"WHEN player ENTERS", "WHEN enemy ENTERS", "WHEN anyone ENTERS", "WHEN player LEAVES",
	"WHEN \"Name\" ENTERS", "WHEN player USES", "WHEN scene STARTS", "WHEN time 18:00",
	"WHEN player WITHIN 3 OF \"Name\"", "WHEN player BEYOND 10 OF \"Name\"", "WHEN \"Name\" WITHIN 3 OF \"Name\"", "ONCE", "ONCE EACH",
	"IF failed", "IF passed", "IF chance 50", "IF turn-based", "IF NOT turn-based",
	"WHEN enemy IN \"Group\" ENTERS", "WHEN anyone NOT IN \"Group\" ENTERS", "WHEN anyone NOT IN \"Group\" WITHIN 3 OF GROUP \"Group\"",
	"IF IN \"Group\"", "IF NOT IN \"Group\"",
	"IF player", "IF enemy", "IF WITHIN 3 OF \"Name\"", "IF BEYOND 3 OF \"Name\"", "IF player WITHIN 5 OF \"Name\"", "ELSE", "END",
	"WANDER \"Name\" WITHIN 5", "WANDER \"Name\" WITHIN 5 OF x z SPEED 1 WAIT 3",
	"FOLLOW \"Name\"", "FLEE \"Name\" WITHIN 5", "FLEE \"Name\" FROM anyone WITHIN 5 SPEED 3.5 SEEN", "FLEE \"Name\" STOP",
	"FLEE GROUP \"Group\" FROM anyone NOT IN \"Group\" WITHIN 5", "WANDER GROUP \"Group\" WITHIN 5", "HALT GROUP \"Group\"",
	"MOVE \"Name\" TO x z", "PATROL \"Name\" x z, x z SPEED 1.5 WAIT 2", "PATROL \"Name\" x z, x z PINGPONG", "HALT \"Name\"",
	"ACT \"Name\" talk FOR 6", "ACT \"Name\" sleep KEEP", "ACT \"Name\" STOP", "ACT cheer",
	"TEST agility DR 12", "DAMAGE 1d6", "HEAL 1d4", "SAY \"Something stirs.\"",
	"SOUND bell", "SOUND bell VOLUME 50",
	"MUSIC \"Sound\"", "MUSIC \"Sound\" VOLUME 60 FADE 5", "MUSIC STOP",
	"AMBIENCE \"Sound\"", "AMBIENCE \"Sound\" VOLUME 60 FADE 5", "AMBIENCE STOP \"Sound\"", "AMBIENCE STOP",
	"MIX SCENE", "MIX STOP",
	"EFFECT fire FOR 5", "EFFECT smoke FOR 10", "EFFECT blood",
	"SHOOT arrow FROM x z", "TELEPORT \"checkpoint\"", "TURNS START", "TURNS START WITH GROUP \"Group\"", "TURNS END",
	"WAIT 1", "STOP",
	"OPEN \"Door\"", "CLOSE \"Door\"", "TOGGLE \"Door\"", "LOCK \"Door\"", "UNLOCK \"Door\"",
	"IF open \"Door\"", "IF locked \"Door\"",
	"SHOW \"Sticker\"", "HIDE \"Sticker\"",
	"WEATHER RAIN", "WEATHER SNOW STRENGTH 60 WIND 3 FADE 10", "WEATHER CLEAR FADE 10", "WEATHER CLEAR WIND 9 FADE 10", "WEATHER SCENE",
	"IF weather rain", "IF time 18:00 TO 6:00", "IF outside", "IF inside",
	"SPAWN warrior COUNT 2 AT x z", "SPAWN warrior FOR player", "SPAWN warrior COUNT 2 AT x z IN \"Group\"", "PLACE chest AT x z", "GIVE \"Torch\"",
]
var triggers: Array = []       # [{id, name, cells: {"x,z": true, or its height in a carved cave}, script}]
var checkpoints: Array = []    # [{name, x, z}]
var trig_index := -1           # the trigger being edited
var logic_root: Node3D         # markers for zones and checkpoints (DM only)
var zone_mesh: PlaneMesh
var zone_mat: StandardMaterial3D
var zone_mat_sel: StandardMaterial3D

var trig_list: OptionButton
var trig_name: LineEdit
var trig_needs: Array = []        # its buttons that need a trigger
var trig_script: TextEdit
var template_list: OptionButton
var template_line: LineEdit
var template_name: OptionButton   # who a line with a "Name" is about
var template_group: OptionButton  # the groups a line with a "Group" can name
var template_sound: OptionButton  # the sounds a MUSIC, AMBIENCE or SOUND line can name
var template_upload: VBoxContainer  # sends more of them
var trig_result: Label
var trig_ran := {}             # trigger id -> {n, spent, who}: those that went off (from the rules bot)
var trig_resets: Array = []    # trigger_reset.gd: in Tool settings, and in World in Play mode
var turn_trigger := ""         # the trigger that started the fight in this scene, "" = none did
var cp_name: LineEdit
var cp_label: Label
var checkpoint_placed := false

# Turn-based mode
var turn_on := false
var turn_order: Array = []     # who is in the fight, in order: [{userId or id, name}]
var turn_id := 0               # which turn that is
var turn_key := ""            # whose turn it is, as _fight_key gives it
var fight_out := {}            # players, and creatures that are with them, left out of the next fight: id -> true
var fight_box: VBoxContainer   # the Combat window's list: everyone here, In or Out
var fight_buttons: Control     # Add / Take out selected, while a fight runs
var fight_pick := ["", ""]     # who is picked in it: [key, which of their turns in the order]
var fight_map_pick := ""       # the one selected on the map when that was last looked at
var pick_label: Label          # who that is
var left_box: Control          # how far whoever has the turn can still go
var left_spin: SpinBox
var left_off: CheckBox
var left_speed: OptionButton
var turn_allowance := 0.0      # squares
var turn_used := 0.0
var pick_box: Control          # Act now and the order's buttons
var easy_check: CheckBox       # difficult ground is nothing to them
var act_free: CheckBox         # Act now without the limits of a turn
var order_buttons: Array = []  # Up, Down, One more turn, Remove turn
var next_button: Button        # Next turn, or Done while somebody acts in between
var fight_shown := ""          # what the list shows now (rebuilt when that changes)
var turn_paused := false       # a fight here waits until players are back in this scene
var turn_text := "Turn-based mode: off"

# Textures and objects (step 9)
var tex_list: Array = []       # its items
var tex_ids: Array = []        # every texture there is (built-in, library, the host's files)
var tex_files: Array = []      # the host's Foundry texture files, for refilling the lists
var prop_kind := "table"       # the kind the Objects tool places
var prop_block: CheckBox       # Blocks movement: the next object, and the last placed or clicked one
var prop_size: SpinBox
var prop_rot := 0.0            # facing for new objects (R turns it)
var alt_since := -1            # holds_mouse(): when Alt went down (ms), -1 = it is up
var prop_drag := -1            # the object being dragged
var prop_drag_off := Vector3.ZERO
var prop_preview: Node3D
var prop_preview_kind := ""
var free_place := false        # Objects: Free place (G) instead of Lock to surface
var on_level := false           # what is placed goes on the build level, not on what is seen under the mouse
var level_row: HBoxContainer    # Tool settings: that choice
var free_h := 0.0              # Free place: height above the floor under the mouse ([ / ])
var free_buttons: Array = []   # the Free place switches (Select and Objects tools): one value
var gizmo                      # dm_gizmo.gd: the Select tool's move / turn gizmo (null if its addon didn't load)
var laid: DmLaid              # the items lying in the scene: picking, moving, removing them (dm_laid.gd)
var picker                     # picker.gd: what the mouse is on, for selection clicks and the outline before them
var mount_pick: OptionButton   # Objects: which side touches the surface (kind's own, base, back, top)
var _bounds_cache := {}        # kind -> its unscaled mesh bounds (AABB)
var ceil_lines: MeshInstance3D # faint outline of the hidden ceiling an object hangs from
var floor_mode_list: OptionButton  # Floor tool: brush, fill a walled area, fill a box
var carver                     # dm_carve.gd: caves dug out of rock
var ground_tools               # dm_ground.gd: the ground brush, erasing, shaping the terrain
var masks: Array = []          # every paint_mask.gd there is
var smoother                   # dm_smooth.gd: soft edges, and the mask
var paint_row: HFlowContainer  # Selection: puts the Surfaces texture on what is picked
var paint_button: Button
var face_row: HFlowContainer   # Selection: ... on one side of picked walls
var scope_list: OptionButton   # Paint reach: one square, whole wall, whole room, whole scene
var box_from = null            # Floor, "Fill a box": where the drag began (Vector3)
var box_mesh: MeshInstance3D   # its outline
var name_note := ""            # said when the scene is saved: its name isn't quite what was typed
var undo_stack: Array = []     # [{scene, logic}] before each edit, newest last
var redo_stack: Array = []
var undo_pending = null        # snapshot taken when an edit began (dropped if nothing changed)
var stamp = null               # a generated building waiting to be placed (scene data)
var stamp_turns := 0           # quarter turns for it
var stamp_node: MeshInstance3D # its outline under the mouse
var turn_label: Label
var turn_button: Button
var model_ui := DmModel.new()    # World: the 3D model that is the scene
var travel_ui := DmTravel.new()  # World: the road of travel scenes, and the walk along it
var generator                  # dm_generator.gd: the Map generator panel
var trade_window               # main's: open when we answer for a character nobody plays
var mixer: SoundMixer          # sound_mixer.gd: the Music & Ambience panel, and the Scene Mix panel
var mix_player                 # set by main: plays the music and ambience everybody hears
var fx_panel                   # dm_fx.gd: the Light & sound panel
var prop_named := -1           # the last placed or clicked object: Blocks movement counts for it too
var builder                    # dm_builder.gd: Room, Line wall, Door, Roof, Select tools, sky
var level_chip: Label          # bottom line "Level n"
var level_spin: SpinBox        # bottom line: its height in metres
var hide_above_button: Button  # bottom line, and the other switches there: they only change the GM's own view
var roofs_button: Button
var weather_button: Button
var icons_button: Button
var dark_button: Button
var through_button: Button
var grid_button: Button
var names_button: Button
var picked_walls_box: VBoxContainer  # Selection: what several picked walls share (dm_builder.gd)
var thing_row: HFlowContainer  # Selection: what can be done with picked things
var thing_buttons := {}        # Edit menu id -> its button there
var door_button: Button
var edit_button: Callable      # set by main: opens what an ability of somebody does (macro_editor.gd): its id, name, and whose
var edit_sheet                 # set by main: the GM's side of the sheet window (sheet_edit.gd)
var behave: Behave              # Selection: what creatures do by themselves
var object_ride                # Selection: picked objects as vehicles (dm_object_ride.gd)
var card                       # Selection: what the picked thing looks like and is (thing_card.gd)
var play_pick := {}            # Play mode: the built thing that is picked (entry as in picker.gd), {} = none
var play_row: HFlowContainer   # ... what can be done with it
var zone_button: Button
var pick_from = null           # the mouse went down on the map there, and Selection may have to show (_watch_pick)
var pick_was := ""             # ... what was picked before
var pick_tool := false         # ... with a tool that picks
var folk_menu: MenuButton      # the top bar's list of everyone in this scene
var creature_box: VBoxContainer  # Selection: what can be done with picked creatures and characters
var creature_play: VBoxContainer # ... the part for Play mode
var creature_buttons := {}
var many_box: VBoxContainer    # ... settings of several creatures at once
var brush_spin: SpinBox        # brush size in squares
var scatter_check: CheckBox    # Object tool scatters plants and things at random
var scatter := Scatter.new()   # its settings and its brush
var join := DmJoin.new()       # a saved scene laid into this one
var joins: Array = []          # what came that way (scene_join.gd), saved with the triggers
var link                       # set by main: foundry_link (paces file uploads)
var hard_ui := DmHardGround.new()  # the Difficult ground tool
var stickers_ui                # dm_stickers.gd: the Stickers tool
var pictures_ui                # dm_pictures.gd: the Pictures tool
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
	ring.layers = ThingCard.MARKS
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
	uploader.changed.connect(func(): mixer.show_upload())
	uploader.saved.connect(_on_asset_saved)
	add_child(uploader)
	scene_uploader = SceneUpload.new()
	scene_uploader.send = func(m): send.call(m)
	scene_uploader.link = link
	scene_uploader.progress.connect(_on_scene_upload_progress)
	scene_uploader.failed.connect(_on_scene_upload_failed)
	add_child(scene_uploader)
	stickers_ui = DmStickers.new()
	add_child(stickers_ui)
	stickers_ui.setup(self)
	pictures_ui = DmPictures.new()
	add_child(pictures_ui)
	pictures_ui.setup(self)
	marker = BrushMarker.new()
	view.add_child(marker)
	marker.setup(self)
	var grid := BuildGrid.new()
	add_child(grid)
	grid.setup(self)
	_build_ui()
	_build_art_ui()
	_build_play_ui()
	hard_ui.setup(self)
	add_child(hard_ui)
	_build_trigger_ui()
	_build_inspect_ui()
	ground_tools = DmGround.new()
	ground_tools.setup(self)
	carver = DmCarve.new()
	add_child(carver)
	carver.setup(self)
	smoother = DmSmooth.new()
	smoother.setup(self)
	_build_ground_rows()
	brush_row = _build_brush_row()
	level_row = _build_level_row()
	tool_help = _label(tool_box, "")
	tool_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tool_help.modulate = Color(0.8, 0.85, 0.9)
	picker = Picker.new()
	picker.dm = self
	add_child(picker)
	builder = DmBuilder.new()
	add_child(builder)
	look_changed.connect(_on_world_look)
	builder.setup(self, view)
	scatter.build(self, tool_parts["objects"])
	tool_parts["join"] = _part(tool_box)
	add_child(join)
	join.build(self, tool_parts["join"])
	_build_smooth_ui()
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
	fx_panel = DmFx.new()
	fx_panel.build_world(self, world_light)
	fx_panel.build_light(tool_parts["light"])
	fx_panel.build_sound(tool_parts["sound"])
	fx_panel.sync()
	_fill_textures([])
	generator = DmGenerator.new()
	generator.build(self, ui)
	generator.panel.visible = false
	panels.register(generator.panel, "dm.generator", "Generator", generator.panel.get_child(0).get_child(0))
	mixer = SoundMixer.new()
	mixer.live = mix_player
	add_child(mixer)
	var music := _small_panel_box("dm.music", "Music")
	var top := _part(music)
	mixer.build(self, top, _part(music))
	mixer.upload_line(fx_panel.sound_upload)
	mixer.upload_line(template_upload)
	mix_player.failed.connect(mixer.on_played.bind(false))
	mix_player.started.connect(mixer.on_played.bind(true))
	for last in [ground_tools.shape_list.get_parent(), ground_tools.snap_check.get_parent(), level_row, brush_row, smoother.width_row, smoother.mask, tool_help]:
		tool_box.move_child(last, -1)  # under the tool's own settings
	_wire_view_switches()
	_tool_panels()
	_show_tool_parts()
	ui.visible = false
	panels.bars = func():
		if active:
			frame.fit(top_bar)
	InputActions.on_changed(_refresh_keys)
	_watch_panels()


# Key names in the GM's texts follow rebinding and the keyboard layout
# (input_actions.gd on_changed): the Keys panel, the mode tooltips, the turn button.
func _refresh_keys() -> void:
	if keys_label != null:
		keys_label.text = InputActions.help_text("gm_scene" if edit_mode else "gm_play")
	if tool_help != null and builder != null:
		_show_tool_parts()
	for on in mode_buttons:
		(mode_buttons[on] as Button).tooltip_text = _mode_tip(on)
	if turn_button != null:
		turn_button.text = ("End" if turn_on or turn_paused else "Start") + " turn-based (%s)" % InputActions.key_text("turn_toggle")
		turn_button.tooltip_text = "Everyone acts in Foundry's combat order, with limited movement per turn. %s toggles." % InputActions.key_text("turn_toggle")


# The tooltip of the Scene (scene = true) or Play mode button.
func _mode_tip(scene: bool) -> String:
	var k := InputActions.key_text("mode_switch")
	if scene:
		return "Edit the world: structure, textures, objects, light and sound, triggers, sky and time. Changes save by themselves; players on this scene see them at once. (%s switches)" % k
	return "Run the game: creatures, items, combat, music. (%s switches)" % k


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
	_update_camera()
	_status("Logged in as DM: " + dm_name)
	_sync_view_switches()
	if content != null:
		content.refresh()  # fill the content browser's item list once
	logic_root.visible = true
	view.show_roofs(roofs_button.button_pressed)  # the DM looks in from above
	view.show_marks(true)  # removed, phantom, invisible walls and so on
	scene_names = []
	names_known = false
	send.call({"type": "scene-list"})
	send.call({"type": "enemy-types"})
	send.call({"type": "texture-list"})
	send.call({"type": "music-list"})
	if base_title == "":
		base_title = get_window().title
	loaded_scene = ""  # each session starts on an empty, unnamed scene
	_mark_saved()
	_undo_forget()


func deactivate() -> void:
	active = false
	mixer.reset()
	uploader.reset()
	ui.visible = false
	painting = 0
	preview.visible = false
	ring.visible = false
	selected_id = ""
	selection = []
	picked_players = []
	selected_player = ""
	for r in rings:
		(r as Node3D).visible = false
	dragging = false
	_show_drag(null)
	box_start = null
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
	_stop_aiming()
	mixer.stop_listening()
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
	_show_drag(null)
	box_start = null
	box_rect.visible = false
	logic_root.visible = false
	view.show_roofs(true)
	view.show_marks(false)
	builder.cancel()
	undo_commit()  # a drag that was going on is a step of its own
	prop_drag = -1
	if prop_preview != null:
		prop_preview.visible = false


# Back from Play as: everything as the GM left it.
func resume() -> void:
	active = true
	_redraw_logic()
	ui.visible = true
	logic_root.visible = true
	view.show_roofs(roofs_button.button_pressed)
	view.show_marks(true)
	_update_camera()


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"scene-list":
			scene_names = []
			for n in msg.get("scenes", []):
				scene_names.append(str(n))
			if not names_known:
				names_known = true
				_save_waited()
			if open_dialog != null and open_dialog.visible:
				_fill_open_list()
			join.fill()
		"scene-deleted":
			var gone := str(msg.get("name", ""))
			_status("Deleted scene '" + gone + "'.")
			if gone == loaded_scene:
				# What is on screen stays, without a name: it must not save itself back.
				laid.forget_steps()
				loaded_scene = ""
				_mark_saved({})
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
					laid.forget_steps()  # (the copies have other numbers)
				loaded_scene = saved
				_mark_saved(save_pending_state)
				_check_unsaved()  # edits made while it was saving stay unsaved
				if show_after_save:
					# Show to players only once the save is confirmed.
					show_after_save = false
					showing = true
					show_pending = saved
					show_wait = SHOW_WAIT
					_send_show(saved)
				if after_save.is_valid():
					var next := after_save
					after_save = Callable()
					next.call()
			var errs = msg.get("errors", [])
			if errs is Array and not errs.is_empty():
				_status("Saved scene '%s', but %d trigger(s) won't run until fixed (Trigger zone tool)." % [saved, errs.size()])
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
			if loaded != loaded_scene:  # (the same one anew: it has said so already)
				trig_ran = {}  # the rules bot says what has gone off here
			_set_logic(msg.get("logic", {}))
			loaded_scene = loaded
			_mark_saved()  # the opened scene is the saved state
			_undo_forget()
			builder.clear_selection()
			var keep := reload_keep
			reload_keep = {}
			if str(keep.get("name", "")) == loaded:
				view.edit_level = keep["level"]
				focus = keep["focus"]
				if _same_state(keep["state"], undo_last):
					undo_stack = keep["undo"]
					redo_stack = keep["redo"]
			else:
				builder.level_spin.value = 0.0
				look_at_built()
			builder.sync_sky()
			fx_panel.sync()
			mixer.sync_scene()
			view.show_roofs(roofs_button.button_pressed)
			if content != null:
				content.loot = []  # the last scene's; the rules bot sends this one's
			sync_loot()
			_status("Loaded scene '%s' (%d rooms, %d objects)." % [loaded, view.rooms.size(), view.props.size()])
		"scene-piece":
			join.arrived(msg)
		"generate-request":
			_generate_requests(msg.get("list", []))
		"orders-done":
			var notes = msg.get("notes", [])
			if notes is Array and not notes.is_empty():
				_gm_status(" ".join(PackedStringArray(notes)))  # where the DM is looking
				roll_log.note(" ".join(PackedStringArray(notes)))
		"turn-rules":
			if turn_rules != null and str(msg.get("scene", "")) == loaded_scene:
				turn_rules.on_message(msg)
		"enemy-sheet":
			var sh = msg.get("sheet")
			if sh is Dictionary:
				var whose := str(sh.get("id", ""))
				sheet_cache[whose] = sh
				if enemies.has(whose):
					sheet_cache["kind " + str(enemies[whose].get("kind", ""))] = sh
				_show_sheet()
		"enemy-ranges":
			for e in msg.get("list", []):
				if e is Dictionary:
					enemy_ranges[str(e.get("id", ""))] = e.get("range")
		"char-owners":
			_show_owners(msg)
		"abilities":
			var who := {"userId": str(msg["userId"])} if str(msg.get("userId", "")) != "" else {"id": str(msg.get("id", ""))}
			ability_cache[str(who)] = msg["list"] if msg.get("list") is Array else []
			if who == _actor():
				_show_abilities(ability_cache[str(who)])
		"hp-changed":
			for c in msg.get("list", []):
				roll_log.note("%s: %+d HP" % [_side_name(c), int(c.get("amount", 0))], str(msg.get("attackId", "")))
		"music-list", "music-changed", "music-added", "music-made", "sound-files":
			mixer.on_message(msg)
		"asset-saved":
			uploader.on_saved(msg)
		"asset-failed":
			uploader.on_failed(msg)
		"texture-list":
			_fill_textures(msg.get("textures", []))
			if generator != null:
				generator.refresh_textures()
		"scene-shown":
			show_pending = ""
			show_who = []
			if not msg.get("who") is Array:
				shown_scene = str(msg.get("name", ""))
				_status("Players now see scene '" + str(msg.get("name", "")) + "'.")
			else:
				_status("%s: now in '%s'." % [", ".join(PackedStringArray(msg["who"])), str(msg.get("name", ""))])
			_update_chip()
			sync_loot()
		"where":
			shown_scene = str(msg.get("shown", ""))
			where_list = msg["list"] if msg.get("list") is Array else []
			_update_chip()
			if content != null:  # items can be given to every player, whatever scene is open
				var everyone := {}
				for e in where_list:
					everyone[str(e["userId"])] = {"name": str(e["name"])}
				content.others = everyone
		"trigger-state":
			if str(msg.get("scene", "")) == loaded_scene:
				trig_ran = msg["ran"] if msg.get("ran") is Dictionary else {}
				_show_trigger_state()
		"triggers-reset":
			_status(str(msg.get("text", "")))
		"turn-state":
			turn_on = bool(msg.get("active", false))
			var acting: bool = turn_on and msg.get("waiting") is Array and not msg["waiting"].is_empty()
			next_button.text = ("Done (%s)" if acting else "Next turn (%s)") % InputActions.key_text("turn_next")
			turn_trigger = str(msg.get("trigger", ""))
			turn_id = int(msg.get("turnId", 0))
			turn_paused = bool(msg.get("paused", false))
			var tc = msg.get("current", {})
			turn_enemy = str(tc.get("id", "")) if turn_on and tc is Dictionary and str(tc.get("kind", "")) == "enemy" else ""
			turn_button.text = ("End" if turn_on or turn_paused else "Start") + " turn-based (%s)" % InputActions.key_text("turn_toggle")
			if turn_on:
				var cur = msg.get("current", {})
				var who := str(cur.get("name", "?")) if cur is Dictionary else "?"
				var kind := str(cur.get("kind", "")) if cur is Dictionary else ""
				turn_text = "Round %d: %s" % [int(msg.get("round", 1)), "initiative is being rolled (Next turn rolls it for the players)"] if bool(msg.get("rolling", false)) else "Round %d: %s's turn%s" % [int(msg.get("round", 1)), who,
					("\n(it acts now: move it, then Done)" if acting else "\n(enemy: move it, then Next turn)") if kind == "enemy" else ("\n(player disconnected: Play as, or Next turn)" if cur is Dictionary and bool(cur.get("away", false)) else "")]
				if acting:
					var behind := str(msg["waiting"][-1].get("name", ""))
					turn_text += "\nIn between%s. After it: %s." % [", without limits" if bool(msg.get("free", false)) else "", behind + "'s turn goes on" if behind != "" else "initiative"]
			elif turn_paused:
				turn_text = "Fight paused in round %d. It goes on when players are back in this scene." % int(msg.get("round", 1))
			else:
				turn_text = "Turn-based mode: off"
			turn_label.text = turn_text
			_show_left(msg)
			turn_order = msg["order"] if msg.get("order") is Array else []
			turn_key = _fight_key(tc) + "|" + str(tc.get("entry", "")) if turn_on and tc is Dictionary else ""
			_update_fight_list()
		"turn-moved":
			turn_used = float(msg.get("used", 0.0))
			_fill_left()
		"logic-checked":
			var errs = msg.get("errors", [])
			trig_result.text = "Script OK." if not errs is Array or errs.is_empty() \
				else "\n".join(PackedStringArray(errs))
		"content-list", "content-created", "content-result":
			if content != null:
				content.on_message(msg)
		"about":
			card.on_message(msg)
		"item-look":
			content.look_box.on_message(msg)
			laid.look_box.on_message(msg)
		"item-light":
			content.light_box.on_message(msg)
			laid.light_box.on_message(msg)
		"item-weight":
			content.weight_box.on_message(msg)
			laid.weight_box.on_message(msg)
		"loot-laid":
			laid.laid(msg)
		"char-options", "npc-created":
			if npc_dialog != null:
				npc_dialog.on_message(msg)
				if str(msg.get("type", "")) == "npc-created" and not npc_dialog.armed.is_empty():
					_use_gm_tool("place")
					_gm_status("Click the map to place %s (%s cancels)." % [str(npc_dialog.armed.get("name", "")), InputActions.key_text("cancel")])
		"behaviours":
			behave.on_message(msg)
		"groups":
			if msg.get("first", false):
				groups = msg["list"] if msg.get("list") is Array else []
				groups_of = {}
			for w in msg.get("who", []):
				groups_of[str(w[0])] = w[1]
			if template_group.visible:
				_on_template(template_list.selected)
			behave.refresh()
		"looks":
			content.on_looks(msg)
			if looks_window != null:
				looks_window.on_message(msg)
		"status-list":
			if status_window != null:
				status_window.on_message(msg)
		"fill-info", "fill-list", "fill-placed", "shop-stock":
			if fill != null:
				fill.on_message(msg)
		"cleanup":
			if clean_up != null:
				clean_up.on_message(msg)
		"enemy-placed":
			var ids = msg.get("ids", [])
			if npc_dress == "?" and ids is Array and not ids.is_empty():
				npc_dress = str(ids[0])
		"object-rode":
			object_ride.made(msg)
		"enemy-types":
			var list := []
			for k in msg.get("types", []):
				if k is Dictionary:
					list.append({"id": str(k.get("id", "")), "name": str(k.get("name", ""))})
			content.set_kinds(list)
		"attack-result":
			var line := "%s > %s: %s" % [_side_name(msg.get("attacker")), _side_name(msg.get("target")),
				("hit %d" % int(msg.get("damage", 0))) if bool(msg.get("hit", false)) else "no hit"]
			roll_log.note(line, str(msg.get("attackId", "")))
		"attack-undone":
			var aid := str(msg.get("attackId", ""))
			for e in roll_log.entries:
				if aid != "" and str(e.get("attack", "")) == aid:
					e["text"] += "  (undone)"
					e["attack"] = ""
					roll_log.changed.emit(e)


# A message that must not be missed, in Scene and Play mode alike.
func show_note(text: String) -> void:
	_status(text)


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
	mixer.show_error(text)
	if npc_dialog != null:
		npc_dialog.on_error(text)
	if fill != null:
		fill.on_error(text)
	if npc_dress == "?":
		npc_dress = ""
	if turn_label.text.ends_with("..."):  # a start/end that failed
		turn_label.text = turn_text


# ---------------- UI ----------------

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)
	_build_top_bar()
	frame = DmFrame.new()
	frame.build(self)
	tool_box = _small_panel_box("dm.tool", "Tool settings")

	# Combat: turn-based mode, who is in it, and the dice log.
	var box := _small_panel_box("dm.combat", "Combat")
	turn_label = _label(box, "Turn-based mode: off")
	turn_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var trow := HFlowContainer.new()
	box.add_child(trow)
	turn_button = _button(trow, "Start turn-based (%s)" % InputActions.key_text("turn_toggle"), _on_turn_toggle)
	turn_button.tooltip_text = "Everyone acts in Foundry's combat order, with limited movement per turn. %s toggles." % InputActions.key_text("turn_toggle")
	next_button = _keys_text(_button(trow, "", _on_turn_next), "Next turn (%s)", "turn_next")
	next_button.tooltip_text = "End the current turn and pass to the next in order. While somebody acts in between: they are done, and the turn that waited goes on."
	left_box = HFlowContainer.new()
	box.add_child(left_box)
	_label(left_box, "Movement left")
	left_spin = SpinBox.new()
	left_spin.step = 0.1
	left_spin.max_value = 100
	left_spin.allow_greater = true
	left_spin.custom_arrow_step = 1.5
	left_spin.suffix = "m"
	left_spin.tooltip_text = "How far whoever has the turn can still go. Type another number at any moment; it counts at once, for this turn."
	left_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	left_spin.value_changed.connect(func(v: float): _send_here({"type": "turn-left", "turnId": turn_id, "left": v}))
	left_box.add_child(left_spin)
	left_off = CheckBox.new()
	left_off.text = "No limit"
	left_off.focus_mode = Control.FOCUS_NONE
	left_off.tooltip_text = "They walk as far as they like for the rest of this turn."
	left_off.toggled.connect(func(on: bool): _send_here({"type": "turn-left", "turnId": turn_id, "off": on}))
	left_box.add_child(left_off)
	left_speed = OptionButton.new()
	left_speed.focus_mode = Control.FOCUS_NONE
	left_speed.tooltip_text = "Which of their ways to move they use now. What they have walked already counts for all of them."
	left_speed.item_selected.connect(func(i: int): _send_here({"type": "turn-speed", "id": str(left_speed.get_item_metadata(i))}))
	left_box.add_child(left_speed)
	left_box.visible = false
	var who := _label(box, "WHO IS IN THE FIGHT")
	who.add_theme_font_size_override("font_size", 12)
	who.mouse_filter = Control.MOUSE_FILTER_STOP
	who.tooltip_text = "In or Out, any time. Starts with the players and the creatures you have selected on the map."
	fight_box = VBoxContainer.new()
	fight_box.add_theme_constant_override("separation", 0)
	box.add_child(fight_box)
	pick_label = _label(box, "")
	pick_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pick_box = HFlowContainer.new()
	box.add_child(pick_box)
	_button(pick_box, "Act now", _on_act_now).tooltip_text = "Lets them act at once, whoever's turn it is, also when they are not in the fight or dead. That turn waits, and goes on where it was once they are done."
	act_free = CheckBox.new()
	act_free.text = "No limits"
	act_free.focus_mode = Control.FOCUS_NONE
	act_free.tooltip_text = "For Act now: this one time they walk as far and attack as often as they like. Off: as in a turn of theirs."
	pick_box.add_child(act_free)
	order_buttons = [_button(pick_box, "Up", _on_order.bind("up")), _button(pick_box, "Down", _on_order.bind("down")), _button(pick_box, "One more turn", _on_order.bind("again")), _button(pick_box, "Remove turn", _on_order.bind("drop"))]
	for i in 4:
		order_buttons[i].tooltip_text = ["One place earlier in the order.", "One place later in the order.", "They get another turn in every round, at its end. Move it with Up.", "Takes away this one turn of those they have in a round."][i]
	easy_check = CheckBox.new()
	easy_check.text = "Ignores difficult ground"
	easy_check.focus_mode = Control.FOCUS_NONE
	easy_check.tooltip_text = "Flying, swimming and so on: difficult ground doesn't slow them. Who rides goes by what they ride."
	easy_check.toggled.connect(func(on: bool): _send_here({"type": "easy-ground", "who": {("userId" if fight_pick[0].begins_with("p:") else "id"): fight_pick[0].substr(2)}, "on": on}))
	pick_box.add_child(easy_check)
	pick_box.visible = false
	pick_label.visible = false
	fight_buttons = HFlowContainer.new()
	box.add_child(fight_buttons)
	_button(fight_buttons, "Add selected", _on_fight_selected.bind(true)).tooltip_text = "Put everyone selected on the map in the fight."
	_button(fight_buttons, "Take out selected", _on_fight_selected.bind(false)).tooltip_text = "Take everyone selected on the map out of the fight. They move and act freely again."
	fight_buttons.visible = false
	var rules_row := HFlowContainer.new()
	box.add_child(rules_row)
	rule_buttons["partyInitiative"] = _button(rules_row, "Initiative: sides", func():
		send.call({"type": "initiative-mode", "mode": "party" if initiative == "individual" else "individual"}))
	_button(rules_row, "Turn rules...", open_turn_rules).tooltip_text = "How far everybody walks in a turn, and how many attacks and actions they have: everywhere, in this scene, or only in this fight. For one creature or character: Selection > Stats and items..."
	gm_rolls = rules_row
	box.add_child(HSeparator.new())
	_label(box, "DICE LOG").add_theme_font_size_override("font_size", 12)
	rolls_public = CheckBox.new()
	rolls_public.text = "Players see new rolls"
	rolls_public.focus_mode = Control.FOCUS_NONE
	rolls_public.button_pressed = true
	rolls_public.tooltip_text = "Off: only you see the dice, target numbers and results of new rolls, here and in Foundry's chat. The players still see what comes of them, such as damage. A roll that is waited for can be switched by itself, on its line at the top."
	rolls_public.toggled.connect(func(on: bool): send.call({"type": "rolls-hide", "on": not on}))
	box.add_child(rolls_public)
	roll_view = RollLog.View.new(roll_log)
	roll_view.rolls_only = true
	roll_view.pick = true
	roll_view.custom_minimum_size = Vector2(200, 260)
	roll_view.tooltip_text = "Every roll and attack, newest last. Click one to pick it."
	roll_view.picked_changed.connect(sync_roll_buttons)
	box.add_child(roll_view)
	var log_row := HFlowContainer.new()
	box.add_child(log_row)
	roll_hide_button = _button(log_row, "Hide from players", func():
		send.call({"type": "roll-hide", "id": roll_view.picked, "on": not bool(roll_log.find(roll_view.picked).get("hidden", false))}))
	roll_hide_button.tooltip_text = "Pick a roll in the list. Takes it out of the players' logs and Foundry's chat, or shows it to them."
	undo_button = _button(log_row, "Undo the attack", func(): send.call({"type": "attack-undo", "attackId": str(roll_log.find(roll_view.picked).get("attack", ""))}))
	undo_button.tooltip_text = "Pick a line that says who hit whom: the hit points that attack took come back."
	sync_roll_buttons()

	box = _small_panel_box("dm.chat", "Chat and dice")
	roll_log.gm_chat = load("res://chat.gd").new(roll_log)
	box.add_child(roll_log.gm_chat)

	box = _small_panel_box("dm.handouts", "Handouts")
	handout_ui = load("res://dm_handouts.gd").new(handouts, roll_log)
	handout_ui.status = _status
	box.add_child(handout_ui)

	box = _small_panel_box("dm.keys", "Keys")
	keys_label = _label(box, "")
	keys_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	box_rect = ColorRect.new()
	box_rect.color = Color(0.3, 0.8, 1.0, 0.2)
	box_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box_rect.visible = false
	ui.add_child(box_rect)


# The bottom line's switches, once the parts they work on exist.
func _wire_view_switches() -> void:
	_add_view_switches()
	roofs_button.toggled.connect(func(on: bool): view.show_roofs(on))
	dark_button.toggled.connect(func(on: bool):
		view.fx.preview_dark = on
		view.fx.apply_env())
	through_button.toggled.connect(func(on: bool): picker.ignore_surfaces = on)
	for s in [[weather_button, "show_gm_weather"], [icons_button, "show_fx_icons"], [grid_button, "show_gm_grid"], [names_button, "show_gm_names"]]:
		var key: String = s[1]
		(s[0] as Button).toggled.connect(func(on: bool):
			if set_setting.is_valid():
				set_setting.call(key, on))


# Weather, Icons, Names and Grid are Settings too: they follow what is set there.
func _sync_view_switches() -> void:
	weather_button.set_pressed_no_signal(bool(_setting("show_gm_weather", true)))
	icons_button.set_pressed_no_signal(bool(_setting("show_fx_icons", true)))
	grid_button.set_pressed_no_signal(bool(_setting("show_gm_grid", true)))
	names_button.set_pressed_no_signal(bool(_setting("show_gm_names", true)))


# How many squares the brush covers, for the tools that paint with it.
func _build_brush_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	tool_box.add_child(row)
	_label(row, "Brush size")
	row.add_child(brush_spin)
	return row


# Where new things go: on what one points at, or on the build level.
func _build_level_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	tool_box.add_child(row)
	_label(row, "Goes on")
	var pick := OptionButton.new()
	pick.focus_mode = Control.FOCUS_NONE
	pick.add_item("What I point at")
	pick.add_item("The build level")
	pick.tooltip_text = "Where new things go: on the floor, roof or object under the mouse, or at the height you are building at (PgUp / PgDn)."
	row.add_child(pick)
	pick.item_selected.connect(func(i: int):
		on_level = i == 1
		_update_preview(get_viewport().get_mouse_position())
	)
	return row


# The Smooth edges tool, and the soft edges and mask it shares with Floor and Surfaces.
func _build_smooth_ui() -> void:
	tool_parts["smooth"] = _part(tool_box)
	smoother.build_tool(tool_parts["smooth"])
	var row := HFlowContainer.new()
	tool_box.add_child(row)
	smoother.build_width(row)
	smoother.build_mask(tool_box)


# The ground brush's shape and Snap to grid, above Brush size.
func _build_ground_rows() -> void:
	for build in [ground_tools.build_brush, ground_tools.build_snap]:
		var row := HBoxContainer.new()
		tool_box.add_child(row)
		build.call(row)


# A plain panel with a title, registered with the panel manager; returns its box.
func _small_panel_box(id: String, title: String) -> VBoxContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.visible = false
	ui.add_child(p)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	p.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	panels.register(p, id, title, box)
	return box


# ---------------- The Selection window ----------------

var inspect_none: Label           # "Nothing is picked..."
var inspect_type: Label
var inspect_pos: Label
const INSPECTOR := "res://addons/object-inspector/scripts/inspector.gd"  # MIT, changed for this game
const INSPECT_HELPER := "res://addons/object-inspector/scripts/property_helper.gd"
var inspect_ui                    # the add-on's Inspector: fields for the one selected thing (null if it didn't load)
var inspect_props                 # what it edits (a PropertyHelper: getters and setters on the scene's data)
var inspect_made := ""            # what the fields were made for; "" = no fields
var inspect_follow: Array = []    # names a light can be attached to; [0] = "" (nothing)
var inspect_prop := ""            # the field changed last: quick changes of one field are one undo step
var inspect_ms := 0               # when that was
var inspect_step = null           # its undo step
var inspect_settle := false       # it changed further since that step was recorded
var inspect_links: VBoxContainer  # an object's parent and children, under the fields
var inspect_links_key := ""       # what those rows were made for
var inspect_attach := {}          # waiting for a click on an object: {"id", "as": "parent" or "child"}
var inspect_side := 0             # a wall section's side whose texture shows: 0 = all, else SceneView.FACES
var inspect_corner := 0           # a room's corner whose place shows
var inspect_wait := {}            # creature id + field -> [value just sent, until when it shows instead of the old one]
var inspect_wall_key := ""        # the wall entry last looked up (_inspect_wall_now)
var inspect_wall_was := {}
var inspect_style := ["", ""]     # the wall style last looked up, and for what (_inspect_style_at)


func _build_inspect_ui() -> void:
	var box := _small_panel_box("dm.selection", "Selection")
	inspect_none = _label(box, "Nothing is picked. Click something on the map with the Select tool.")
	inspect_type = _label(box, "")
	inspect_pos = _label(box, "")
	for l in [inspect_none, inspect_type, inspect_pos]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	card = ThingCard.new()
	card.gm = true
	card.send = func(m: Dictionary): send.call(m)
	box.add_child(card)
	var script = load(INSPECTOR)
	if script is GDScript and script.can_instantiate():
		inspect_ui = script.new()
		load("res://texture_field.gd").declare(self)
		inspect_ui.set_search_enabled(false)
		inspect_ui.set_category_enabled(false)
		inspect_ui.set_fit_content(true)
		inspect_ui.visible = false
		box.add_child(inspect_ui)
	else:
		push_warning("The object-inspector add-on could not be loaded: the Selection window has no fields.")
	laid = DmLaid.new()
	laid.dm = self
	add_child(laid)
	laid.build(box)
	inspect_links = VBoxContainer.new()
	inspect_links.visible = false
	box.add_child(inspect_links)
	picked_walls_box = _part(box)
	door_button = _button(box, "Open / close it now", func():
		var d := _picked_door()
		if d >= 0:
			var key := view.door_key(d)
			send.call({"type": "door-use", "key": key, "open": not view.door_open.has(key)}))
	door_button.tooltip_text = "Opens or closes this door for the players, when they are on this scene."
	play_row = HFlowContainer.new()
	box.add_child(play_row)
	_button(play_row, "Change it in Scene mode", _pick_to_scene).tooltip_text = "Goes to Scene mode with this picked: all its settings are there, in this same window."
	zone_button = _button(play_row, "Reset this trigger", func(): _send_here({"type": "triggers-reset", "id": triggers[int(play_pick["i"])]["id"]}))
	zone_button.tooltip_text = "This trigger can go off again, as when the scene was first shown."
	paint_row = HFlowContainer.new()
	box.add_child(paint_row)
	paint_button = _button(paint_row, "Paint it", _paint_selection)
	paint_button.clip_text = true
	paint_button.custom_minimum_size = Vector2(170, 0)
	paint_button.tooltip_text = "Puts the texture of the Surfaces tool (pick one in the Library) on everything picked: walls on all their sides (village walls on both sides of their face), rooms on their floor, objects all over; stickers get it as their picture."
	paint_look.changed.connect(_show_paint_button)
	_show_paint_button()
	face_row = HFlowContainer.new()  # dm_builder.gd adds a button per side
	box.add_child(face_row)
	_label(face_row, "Only one side")
	thing_row = HFlowContainer.new()
	box.add_child(thing_row)
	for it in [[4, "Duplicate"], [5, "Delete"], [7, "Group"], [8, "Ungroup"], [10, "Attach"], [11, "Detach"]]:
		var b := _button(thing_row, it[1], _on_edit_menu.bind(it[0]))
		for e in EDIT_ITEMS:
			if e[0] == it[0]:
				InputActions.bind_text(b, "tooltip_text", e[3] + (" ({%s})" % e[2] if e[2] != "" else ""))
		thing_buttons[it[0]] = b
	place_button = _place_button(box, _picked_kind)
	_build_creature_box(box)
	object_ride = preload("res://dm_object_ride.gd").new()
	box.add_child(object_ride)
	object_ride.setup(self)


func _show_paint_button() -> void:
	paint_button.text = "Paint it: " + (Textures.label(paint_look.id) if paint_look.id != "" else "no texture")


# The one door that is picked, or -1.
func _picked_door() -> int:
	var r: Dictionary = play_pick if not edit_mode else builder.sel[0] if builder.sel.size() == 1 else {}
	if r.get("t", "") == "door":
		var i := int(r["i"])
		if i < view.doors.size() and str(view.door_info[i]["k"]) != "gap":
			return i
	return -1


func _show_light() -> void:
	if light_label == null or not light_label.get_parent().is_visible_in_tree():
		return
	var count := [0, 0, 0]
	for id in selection:
		if enemies.has(id):
			count[view.fx.light_at(enemies[id]["node"].position)] += 1
	for id in picked_players:
		if others.has(id):
			count[view.fx.light_at(others[id]["node"].position)] += 1
	var said := []
	for i in [2, 1, 0]:
		if count[i] > 0:
			said.append(("%d " % count[i] if count[0] + count[1] + count[2] > 1 else "") + ["darkness", "low light", "fully lit"][i])
	light_label.text = "Light: " + ", ".join(said)
	light_label.visible = not said.is_empty()


# Shows what can be done with what is picked, and nothing else (every frame).
func _show_selection_parts() -> void:
	var things: Array = builder.sel if edit_mode else []
	var ids := selection.filter(func(i): return enemies.has(i))
	var folk := picked_players.filter(func(i): return others.has(i))
	var who: bool = things.is_empty() and not (ids.is_empty() and folk.is_empty())
	inspect_none.visible = things.is_empty() and not who and laid.picked.is_empty() and play_pick.is_empty()
	play_row.visible = not play_pick.is_empty()
	zone_button.visible = play_pick.get("t", "") == "zone" and not triggers[int(play_pick["i"])].has("f")
	thing_row.visible = not things.is_empty()
	place_button.visible = Resting.can(_picked_kind()[0])
	if thing_row.visible:
		var props := 0
		var hung := false
		var grouped := false
		var paints := false
		for t in things:
			if t["t"] == "prop" and view.props.has(t["i"]):
				props += 1
				hung = hung or int(view.props[t["i"]].get("p", 0)) != 0
			grouped = grouped or builder._group_of(t) != 0
			paints = paints or t["t"] in ["seg", "room", "edge", "line", "end", "prop", "sticker"]
		thing_buttons[7].disabled = things.size() < 2
		thing_buttons[8].disabled = not grouped
		thing_buttons[10].disabled = props < 2
		thing_buttons[11].disabled = not hung
		paint_row.visible = paints
	else:
		paint_row.visible = false
		face_row.visible = false
		picked_walls_box.visible = false
	if thing_row.visible:
		picked_walls_box.visible = true  # dm_builder.gd shows its parts
		builder.show_picked_objects()
	door_button.visible = _picked_door() >= 0
	creature_box.visible = who
	if not who:
		return
	creature_play.visible = not edit_mode
	many_box.visible = ids.size() > 1
	sel_label.visible = ids.size() > 1
	sheet_label.visible = not ids.is_empty()
	if ids.size() > 1 and enemies.has(selected_id):
		var en: Dictionary = enemies[selected_id]
		sel_label.text = "Stats and abilities of %s, %d/%d HP%s:" % [en["name"], int(en["hp"]), int(en["max_hp"]), " (dead)" if en["dead"] else ""]
	effects_label.text = _status_text(ids, folk)
	effects_label.visible = effects_label.text != ""
	_show_light()
	var alive: bool = ids.any(func(i): return not enemies[i]["dead"])
	attack_button.disabled = not alive
	for b in roll_buttons:
		if b.has_meta("creature"):
			b.disabled = ids.is_empty() and not b.get_meta("creature")
	creature_buttons["play"].disabled = ids.size() + folk.size() > 1
	creature_buttons["copy"].disabled = ids.is_empty()
	creature_buttons["groups"].text = _groups_text()
	creature_buttons["look"].disabled = ids.is_empty()
	creature_buttons["model"].disabled = ids.is_empty()
	creature_buttons["draw"].disabled = ids.is_empty()
	creature_buttons["looks"].disabled = ids.is_empty()
	creature_buttons["shop"].disabled = ids.size() != 1
	name_check.visible = not ids.is_empty()
	attitude_row.visible = not ids.is_empty()
	if not ids.is_empty() and not attitude_pick.get_popup().visible:
		var same: int = enemies[ids[0]].get("attitude", -1)
		attitude_pick.select(same + 1 if ids.all(func(i): return enemies[i].get("attitude", -1) == same) else -1)
	name_check.set_pressed_no_signal(ids.all(func(i): return bool(enemies[i].get("shown", false))))
	creature_buttons["delete"].disabled = ids.is_empty() and not folk.any(_can_remove)


# Selection's fields for entry r ({} = nothing, or several things).
func _inspect_fill(r: Dictionary) -> void:
	_inspect_settle_step(false)
	if inspect_ui == null:
		return
	var made := ""
	if str(r.get("t", "")) == "light":
		var on := str(view.lights[r["i"]].get("on", ""))
		if not inspect_made.begins_with("light:%d:" % r["i"]) or Engine.get_process_frames() % 30 == 0:
			inspect_follow = _inspect_follow_names(on)
		made = "light:%d:%s:%d:%s" % [r["i"], on != "", int(view.lights[r["i"]]["neg"]), inspect_follow]
	elif str(r.get("t", "")) == "prop":
		var o: Dictionary = view.props[r["i"]]
		var tex: String = (o["spec"] as Dictionary).get("t", "")
		made = "prop:%d:%s:%s:%s:%s" % [r["i"], tex != "", o.get("far", false), int(o.get("p", 0)) != 0, not view.light_of(o["kind"]).is_empty()]
	elif not r.is_empty():
		made = _inspect_shape(r)
		if r["t"] == "zone" and triggers[r["i"]].has("f"):
			if hard_ui.index != int(r["i"]):
				hard_ui.pick(int(r["i"]))
		elif r["t"] == "zone" and trig_index != int(r["i"]):
			_select_trigger(int(r["i"]))  # the Trigger zone tool shows the same one
	_inspect_show_links(int(r["i"]) if made.begins_with("prop:") else -1, str(r["i"]) if str(r.get("t", "")) == "char" else "",
			int(r["i"]) if str(r.get("t", "")) == "sticker" else -1)
	if made == inspect_made:
		if made != "":
			inspect_ui.refresh()
		return
	inspect_made = made
	inspect_ui.visible = made != ""
	if made == "":
		return
	if r["t"] == "light":
		inspect_props = _inspect_light(int(r["i"]))
	elif r["t"] == "prop":
		inspect_props = _inspect_object(int(r["i"]))
	else:
		inspect_props = _inspect_thing(r)
	inspect_ui.set_object(inspect_props)
	for h in inspect_ui.get_handlers():
		(h as Control).add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		for c in h.get_controls():
			if c is BaseButton:
				c.focus_mode = Control.FOCUS_NONE
			if c is OptionButton:
				c.fit_to_longest_item = false  # long names don't widen the window
			if c is TextEdit:
				c.focus_mode = Control.FOCUS_CLICK
				c.custom_minimum_size.y = 200
				(c as TextEdit).gui_input.connect(func(e: InputEvent):
					if e.is_action_pressed("ui_cancel"):
						c.release_focus()
						c.accept_event())
			if c is LineEdit:
				c.focus_mode = Control.FOCUS_CLICK
				(c as LineEdit).editing_toggled.connect(func(on: bool):
					if not on:
						c.release_focus.call_deferred())
			if not c is SpinBox:
				continue
			var spin: SpinBox = c
			if spin.get_parent() is BoxContainer:
				(spin.get_parent() as BoxContainer).vertical = true  # X, Y, Z under each other
			var edit := spin.get_line_edit()
			edit.focus_mode = Control.FOCUS_CLICK
			spin.custom_arrow_step = {"Rotation": 15.0, "Size": 0.1, "Volume": 0.1, "Roughness": 0.1, "Lump size": 0.1, "Fog on it (%)": 5.0}.get(str(h.get_property()), 1.0 if spin.step >= 1.0 else 0.25)
			# Done typing (Enter, Esc) or an arrow clicked: the keys, Ctrl+Z too, are the game's again.
			var done := func():
				if is_instance_valid(edit) and edit.has_focus():
					edit.release_focus()
			edit.editing_toggled.connect(func(on: bool):
				if not on:
					done.call_deferred())
			spin.value_changed.connect(func(_v): done.call_deferred())


# The one thing Selection shows: the only one selected or, when it is locked
# together with others (Group), the one that was clicked. {} = none.
func _inspect_one() -> Dictionary:
	if builder.sel.size() == 1:
		var r := _inspect_wall_now(builder.sel[0])
		if not r.is_empty() and not builder.moving:
			builder.sel[0] = r
		return r
	if builder.sel.is_empty() or builder.picked_last.is_empty() or not builder._has(builder.picked_last):
		return {}
	var g: int = builder._group_of(builder.picked_last)
	return _inspect_wall_now(builder.picked_last) if g > 0 and builder.sel.all(func(r): return builder._group_of(r) == g) else {}


# A wall section's entry as that wall stands now: moving or joining walls changes
# its ends, and the nearest section of the same wall takes over. {} = that wall is gone.
func _inspect_wall_now(r: Dictionary) -> Dictionary:
	if r["t"] != "seg":
		return r
	var key := "%s|%s|%d" % [r["i"], r["owner"], view._build_gen]
	if key == inspect_wall_key:
		return inspect_wall_was
	inspect_wall_key = key
	inspect_wall_was = {}
	var mid: Vector2 = (r["edge"][0] + r["edge"][1]) / 2.0
	var best := INF
	for e in _inspect_sections(r["owner"]):
		var d: float = mid.distance_to((e["edge"][0] + e["edge"][1]) / 2.0) + absf(float(e["edge"][2]) - float(r["edge"][2])) * 0.01
		if e["i"] == r["i"]:
			d = -1.0
		if d < best:
			best = d
			inspect_wall_was = r if d < 0.0 else e
	return inspect_wall_was


# Selection entries for every section of a wall's owner, each once.
func _inspect_sections(owner: Array) -> Array:
	var out := {}
	for wp in view.wall_parts:
		if wp["owner"][0] == owner[0] and int(wp["owner"][1]) == int(owner[1]):
			var e: Dictionary = builder._seg_entry(wp)
			out[e["i"]] = e
	return out.values()


const SIT_TIP := "How it stands on bumps and slopes: level at the ground's average height, or tilted with it.\nAutomatic: small objects tilt, big and tall ones stay level."


# Fields for object id.
func _inspect_object(id: int):
	var p = load(INSPECT_HELPER).new()
	var kind := str(view.props[id]["kind"])
	var o := func() -> Dictionary: return view.props.get(id, {})
	var add := func(title: String, type: int, key: String, getter: Callable, tip: String, hint := PROPERTY_HINT_NONE, hint_text := "") -> void:
		p.add_property(title, type, func(v): _inspect_object_set(id, key, v), getter, tip, hint, hint_text)
	add.call("Name", TYPE_STRING, "name", func(): return str(o.call().get("name", "")), "Trigger scripts, lights and sounds find it by this name.")
	add.call("Position", TYPE_VECTOR3, "pos", func(): return _inspect_object_pos(o.call()), "In metres; Y is the height.")
	add.call("Rotation", TYPE_VECTOR3, "rot", func():
		var d: Dictionary = o.call()
		return Vector3(snappedf(rad_to_deg(float(d.get("rx", 0.0))), 0.01), snappedf(rad_to_deg(float(d.get("rot", 0.0))), 0.01),
				snappedf(rad_to_deg(float(d.get("rz", 0.0))), 0.01)), "In degrees; Y turns it on the spot, X and Z tilt it.")
	add.call("Size", TYPE_FLOAT, "size", func(): return snappedf(float(o.call().get("size", 1.0)), 0.001), "1 = its own size. No upper limit.")
	add.call("Height", TYPE_FLOAT, "v", func(): return snappedf(_own_height(kind) * float(o.call().get("size", 1.0)) * float(o.call().get("v", 1.0)) * Models.SQUARE, 0.01),
			"In metres. Makes it taller or flatter without making it wider. No upper limit.")
	if Models.Pic.is_pic(kind):
		pictures_ui.fields(add, o)
	elif not Props.is_sprite_kind(kind):  # plants made of flat pictures have no surface to texture
		var spec := func() -> Dictionary: return _inspect_object_spec(o.call())
		var now: String = (view.props[id]["spec"] as Dictionary).get("t", "")
		add.call("Texture", TYPE_STRING, "t", func(): return str((o.call().get("spec", {}) as Dictionary).get("t", "")),
				"What its surface looks like: opens the textures as pictures. Your own: Library > From my computer.", PROPERTY_HINT_NONE,
				"texture:" + ("Same as the cave wall" if Props.is_stone(kind) else "Original look"))
		if now != "" or Props.KINDS.has(kind):  # an imported model's own look has no scale, turn or tint
			add.call("Texture scale", TYPE_FLOAT, "s", func(): return float(spec.call().get("s", 1.0)), "How many metres one copy of the picture covers.")
			add.call("Texture turn", TYPE_INT, "r", func(): return int(spec.call().get("r", 0)), "Turns the picture.", PROPERTY_HINT_ENUM, "0°:0,90°:1,180°:2,270°:3")
			add.call("Tint", TYPE_COLOR, "c", func(): return Color.html(str(spec.call().get("c", "ffffff"))), "Colours the picture. White = unchanged.", PROPERTY_HINT_COLOR_NO_ALPHA)
	var glow := func() -> Array: return view.light_of(kind)
	if not glow.call().is_empty():
		const ALL := "\nThe light of an object is that of its kind: this changes every one of them, in every scene."
		add.call("Bright light", TYPE_FLOAT, "l0", func(): return float(glow.call()[0]) if not glow.call().is_empty() else 0.0, "Full brightness up to this many squares from it." + ALL)
		add.call("Dim light", TYPE_FLOAT, "l1", func(): return float(glow.call()[1]) if not glow.call().is_empty() else 0.0, "The light fades out and is gone this many squares from it." + ALL)
		add.call("Light colour", TYPE_COLOR, "l2", func(): return Color(str(glow.call()[2])) if not glow.call().is_empty() else Color.WHITE, "The light's colour." + ALL, PROPERTY_HINT_COLOR_NO_ALPHA)
		add.call("Light strength (%)", TYPE_FLOAT, "l4", func(): return float(glow.call()[4]) if not glow.call().is_empty() else 0.0, "100 = normal, with no upper limit." + ALL)
	add.call("Blocks movement", TYPE_BOOL, "b", func(): return view.blocks(id), "Whether it stops walking.")
	add.call("Casts shadows", TYPE_BOOL, "ns", func(): return not o.call().get("ns", false), builder.SHADOW_TIP)
	add.call("Always visible", TYPE_BOOL, "far", func(): return bool(o.call().get("far", false)), "Players see it however far away it is: draw distance and fog don't hide it.")
	if view.props[id].get("far", false):
		add.call("Fog on it (%)", TYPE_FLOAT, "fa", func(): return snappedf(float(o.call().get("fa", 0.0)) * 100.0, 0.1), builder.FAR_FOG_TIP, PROPERTY_HINT_RANGE, "0,100,0.1")
	if int(view.props[id].get("p", 0)) == 0 and (view.props[id].get("t", false) or absf(float(view.props[id]["y"])) < 0.01):
		add.call("Follows ground", TYPE_BOOL, "ground", func(): return bool(o.call().get("t", false)), "Rises and sinks with the terrain under it.")
	if view.footing.can_sit(id):
		add.call("Uneven ground", TYPE_INT, "sit", func(): return int(o.call().get("sit", 0)), SIT_TIP, PROPERTY_HINT_ENUM, "Automatic:0,Level:1,Tilted:2")
	var lying := str(view.props[id].get("m", "")).contains(",")
	add.call("Surface side", TYPE_INT, "m", func(): return 4 if str(o.call().get("m", "")).contains(",") else maxi(0, ["", "base", "back", "top"].find(str(o.call().get("m", "")))),
			"Which side sticks to a surface when you move it with the arrows.", PROPERTY_HINT_ENUM, "Kind's own:0,Base:1,Back:2,Top:3" + (",As it lies:4" if lying else ""))
	if not Models.Pic.is_pic(kind):
		add.call("Counts as", TYPE_INT, "as", func(): return int(o.call().get("as", 0)),
				"What it is for the things put on it: they lie on it as set for that surface with Place surface.\nAutomatic: the same as what it stands or hangs on itself.", PROPERTY_HINT_ENUM, "Automatic:0,Floor:1,Wall:2,Ceiling:3")
	if kind.ends_with("_gen"):
		add.call("Shape number", TYPE_INT, "seed", func(): return int(o.call().get("seed", 0)), "Every number makes a different shape.")
	return p


func _inspect_object_pos(o: Dictionary) -> Vector3:
	return Vector3(snappedf(float(o.get("x", 0.0)), 0.01), snappedf(float(o.get("y", 0.0)) + float(o.get("h", 0.0)), 0.01), snappedf(float(o.get("z", 0.0)), 0.01))


# How high a kind is at size 1, in squares.
func _own_height(kind: String) -> float:
	if Props.is_stone(kind):
		return SceneView.Bumpy.STONE[kind][0]
	return maxf(_kind_bounds(kind).size.y, 0.001)


# Its texture settings, or those of its own look.
func _inspect_object_spec(o: Dictionary) -> Dictionary:
	var spec: Dictionary = o.get("spec", {})
	if not spec.is_empty():
		return spec.duplicate()
	if Props.is_stone(str(o.get("kind", ""))):
		return view.stone_spec(o).duplicate()
	return Props.default_spec(str(o["kind"]), "a") if Props.KINDS.has(str(o.get("kind", ""))) else {"t": "", "s": 1.0, "r": 0, "c": "ffffff"}


# One field of object id changed in Selection.
func _inspect_object_set(id: int, key: String, v) -> void:
	if not view.props.has(id):
		return
	if key in ["l0", "l1", "l2", "l4"]:  # (of its whole kind, as in the Clutter window)
		var of := str(view.props[id]["kind"])
		var l: Array = view.light_of(of).duplicate()
		var n := int(key.substr(1))
		if l.size() > n:
			l[n] = (v as Color).to_html(false) if v is Color else maxf(0.0, snappedf(v, 0.01))
			if n == 0:
				l[1] = maxf(l[1], l[0])
			elif n == 1:
				l[0] = minf(l[0], l[1])
			load("res://clutter_editor.gd").keep_lights(self, {of: l})
		return
	var titles := {"name": "object name", "pos": "object position", "rot": "object rotation", "size": "object size", "t": "object texture",
		"s": "texture scale", "r": "texture turn", "c": "object tint", "b": "object blocking", "ground": "object on ground", "m": "surface side", "seed": "object shape", "as": "counts as", "v": "object height", "far": "always visible", "ns": "shadow of an object", "fa": "fog on it", "sit": "on uneven ground",
		"pt": "picture", "pn": "picture repeat", "pbend": "picture bend", "pface": "picture turning", "pc": "picture tint"}
	_inspect_edit(titles[key], "prop:%d:%s" % [id, key], func():
		var o: Dictionary = view.props[id]
		match key:
			"name":
				_inspect_rename(id, str(v).replace("\"", "").strip_edges())
			"pos":
				var was := _inspect_object_pos(o)
				if v.x != was.x or v.z != was.z:
					view.footing.keep(id, func(): view.move_prop(id, snappedf(v.x, 0.01), snappedf(v.z, 0.01)))
				if v.y != was.y:
					view.set_prop_h(id, snappedf(v.y - float(o["y"]), 0.01))
			"rot":
				if absf(v.x - rad_to_deg(float(o.get("rx", 0.0)))) < 0.02 and absf(v.z - rad_to_deg(float(o.get("rz", 0.0)))) < 0.02:
					view.footing.keep(id, func(): view.turn_prop(id, deg_to_rad(v.y)))
				else:
					var stood: bool = view.footing.rests(id)
					view.turn_prop(id, deg_to_rad(v.y))
					view.set_prop_tilt(id, wrapf(deg_to_rad(v.x), -PI, PI), wrapf(deg_to_rad(v.z), -PI, PI))
					if stood:
						view.footing.turned(id)
			"size":
				view.footing.keep(id, func(): view.size_prop(id, v))
			"v":
				view.footing.keep(id, func(): view.stretch_prop(id, float(v) / Models.SQUARE / (_own_height(str(o["kind"])) * float(o["size"]))))
			"sit":
				view.footing.set_sit(id, int(v))
			"t", "s", "r", "c":
				var spec := _inspect_object_spec(o)
				if key == "t":
					spec["t"] = str(v)
				elif key == "s":
					spec["s"] = maxf(0.01, snappedf(v, 0.01))
				elif key == "r":
					spec["r"] = int(v)
				else:
					spec["c"] = (v as Color).to_html(false)
				view.paint_prop(id, spec if spec["t"] != "" else {})
			"pt", "pn", "pbend", "pface", "pc":
				pictures_ui.set_field(id, key, v)
			"b":
				view.set_prop_block(id, v)
			"ns":
				view.set_prop_shadow(id, v)
			"far":
				view.set_prop_far(id, v)
			"fa":
				view.set_prop_far(id, true, float(v) / 100.0)
			"ground":
				var top: float = float(o["y"]) + float(o.get("h", 0.0))
				if v:
					o["t"] = true
					o["y"] = view.terrain_y(Vector2(o["x"], o["z"]))
				else:
					o.erase("t")
					o["y"] = 0.0
				view.set_prop_h(id, top - float(o["y"]))
			"m":
				if int(v) == 4:
					return
				if int(v) > 0:
					o["m"] = ["base", "back", "top"][int(v) - 1]
				else:
					o.erase("m")
			"as":
				if int(v) > 0:
					o["as"] = int(v)
				else:
					o.erase("as")
			"seed":
				o["seed"] = clampi(int(v), 0, 0x7fffffff)  # what a scene file can hold
				view._build_prop(o)
		if view.fx != null and key == "name":
			view.fx.dirty = true
		builder._show_marks())


# Lights and sounds attached to an object by its name keep following it.
func _inspect_rename(id: int, to: String) -> void:
	var was := str(view.props[id].get("name", "")).to_lower()
	view.props[id]["name"] = to
	if was == "" or to == "" or view.prop_by_name(was) >= 0:
		return
	for e in view.lights + view.sounds:
		if str(e.get("on", "")).to_lower() == was:
			e["on"] = to


# An object's parent and children: click one to select it. id -1 = none.
func _inspect_show_links(id: int, who := "", sticker := -1) -> void:
	var key := who if sticker < 0 else "sticker:%d" % sticker
	var parent := -1
	var children: Array = []
	if id >= 0:
		parent = view.prop_by_uid(int(view.props[id].get("p", 0)))
		children = view.children_of(id)
		key = "%d|%d|%s|%s" % [id, parent, inspect_attach, ([parent] + children).map(func(i): return _inspect_title(i))]
	elif not inspect_attach.is_empty():
		inspect_attach = {}  # something else was selected
	if key == inspect_links_key:
		return
	inspect_links_key = key
	inspect_links.visible = id >= 0 or sticker >= 0
	for c in inspect_links.get_children():
		inspect_links.remove_child(c)
		c.queue_free()
	if sticker >= 0:
		stickers_ui.order_buttons(inspect_links, sticker)
	if id < 0:
		return
	inspect_links.add_child(HSeparator.new())
	_label(inspect_links, "Parent")
	if parent >= 0:
		_inspect_link(parent, id)
	else:
		_label(inspect_links, "None")
	_inspect_attach_button(id, "parent", "Set parent..." if parent < 0 else "Change parent...")
	_label(inspect_links, "Children (%d)" % children.size())
	for c in children:
		_inspect_link(c, c)
	_inspect_attach_button(id, "child", "Add child...")


# A row for a linked object: its name selects it, the x detaches `loose` from its parent.
func _inspect_link(to: int, loose: int) -> void:
	var row := HBoxContainer.new()
	inspect_links.add_child(row)
	var b := _button(row, _inspect_title(to), func(): _inspect_select(to))
	b.tooltip_text = "Select this object."
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_button(row, "×", func():
		_inspect_edit("object parent", "", func(): view.detach_prop(loose))).tooltip_text = "Detach. The objects stay where they are."


func _inspect_attach_button(id: int, side: String, title: String) -> void:
	var on: bool = inspect_attach.get("id", -1) == id and inspect_attach.get("as", "") == side
	_button(inspect_links, "Click an object in the scene (cancel)" if on else title, func():
		inspect_attach = {} if on else {"id": id, "as": side}
		if not on and tool != "select":
			_set_tool("select")).tooltip_text = "Then click the object in the scene."


func _inspect_title(id: int) -> String:
	return str(_inspect_info({"t": "prop", "i": id})["name"]) if view.props.has(id) else ""


func _inspect_select(id: int) -> void:
	if view.props.has(id):
		builder.sel = [{"t": "prop", "i": id}]
		builder.picked_last = builder.sel[0]
		builder._show_marks()


# "Set parent..." or "Add child..." was pressed and the scene clicked at p.
func _inspect_attach_at() -> void:
	var id: int = inspect_attach["id"]
	var to: int = picker.prop_at(get_viewport().get_mouse_position())
	if to < 0 or to == id or not view.props.has(id):
		_status("Click another object, or press %s to stop." % InputActions.key_text("cancel"))
		return
	var child: int = id if inspect_attach["as"] == "parent" else to
	var parent: int = to if child == id else id
	inspect_attach = {}
	_inspect_edit("object parent", "", func():
		if not view.attach_prop(child, parent):
			_status("That object already hangs on this one, so it can't also be its parent."))


# Names a light can follow: characters and named objects. `now` stays in the list when nothing has that name.
func _inspect_follow_names(now: String) -> Array:
	var out: Array = [""]
	var seen := {"": true}
	for group in [others, enemies, view.props]:
		for id in group:
			var n := str(group[id].get("name", "")).strip_edges()
			if not seen.has(n.to_lower()):
				seen[n.to_lower()] = true
				out.append(n)
	if not seen.has(now.to_lower()):
		out.append(now)
	return out


func _inspect_light(i: int):
	var p = load(INSPECT_HELPER).new()
	var names := inspect_follow.duplicate()
	var l := func() -> Dictionary: return view.lights[i] if i < view.lights.size() else {}
	var add := func(title: String, type: int, key: String, getter: Callable, tip: String, hint := PROPERTY_HINT_NONE, hint_text := "") -> void:
		p.add_property(title, type, func(v): _inspect_light_set(i, key, v), getter, tip, hint, hint_text)
	add.call("Switched on", TYPE_BOOL, "off", func(): return int(l.call().get("off", 0)) == 0, "Off: it does nothing, for players and for the rules.")
	var what := int(l.call().get("neg", 0))
	add.call("Kind", TYPE_INT, "neg", func(): return int(l.call().get("neg", 0)), "Darkness: %s\nSmoke or fog: %s" % [DmFx.DARK_TIP, DmFx.SMOKE_TIP], PROPERTY_HINT_ENUM, ",".join(DmFx.KINDS))
	if what == 2:
		add.call("Radius", TYPE_FLOAT, "d", func(): return float(l.call().get("d", 0.0)), "It reaches this many squares, or up to the nearest wall.")
		add.call("Thickness", TYPE_FLOAT, "e", func(): return float(l.call().get("e", 100.0)) / 100.0, "How thick it is. 1 = one sees about 3 m far in it, 0.2 = a haze.")
		add.call("Colour", TYPE_COLOR, "c", func(): return Color(str(l.call().get("c", DmFx.SMOKE_COLOUR))), "The colour of the smoke or fog.", PROPERTY_HINT_COLOR_NO_ALPHA)
	elif what == 1:
		add.call("Radius", TYPE_FLOAT, "d", func(): return float(l.call().get("d", 0.0)), "The darkness reaches this many squares, or up to the nearest wall.")
	else:
		add.call("Brightness", TYPE_FLOAT, "e", func(): return float(l.call().get("e", 100.0)) / 100.0, "How strong the light is, with no upper limit. A new light has 1; 2 is twice as strong.")
		add.call("Bright radius", TYPE_FLOAT, "b", func(): return float(l.call().get("b", 0.0)), "Full brightness up to this many squares from the light.")
		add.call("Dim radius", TYPE_FLOAT, "d", func(): return float(l.call().get("d", 0.0)), "The light fades out and is gone this many squares from it.")
		add.call("Colour", TYPE_COLOR, "c", func(): return Color(str(l.call().get("c", "ffcc88"))), "The light's colour.", PROPERTY_HINT_COLOR_NO_ALPHA)
		add.call("Shadows", TYPE_BOOL, "sh", func(): return int(l.call().get("sh", 1)) == 1, "Objects and characters cast shadows in this light (how many lights do so at once depends on Graphics quality). Walls always block light.")
	var titles := PackedStringArray()
	for k in names.size():
		titles.append("%s:%d" % [str(names[k]).replace(",", " ").replace(":", " ") if k > 0 else "Nothing", k])
	add.call("Attached to", TYPE_INT, "on", func():
		var now := str(l.call().get("on", "")).to_lower()
		for k in names.size():
			if str(names[k]).to_lower() == now:
				return k
		return 0, "The character or named object it moves with.", PROPERTY_HINT_ENUM, ",".join(titles))
	if str(l.call().get("on", "")) == "":
		add.call("Position", TYPE_VECTOR3, "pos", func():
			var e: Dictionary = l.call()
			return Vector3(float(e.get("x", 0.0)), float(e.get("y", 0.0)) + float(e.get("h", 1.5)), float(e.get("z", 0.0))), "In metres; Y is the height.")
	return p


# One field of light i changed in Selection.
func _inspect_light_set(i: int, key: String, v) -> void:
	if i >= view.lights.size():
		return
	var titles := {"off": "light on / off", "e": "light brightness", "b": "light radius", "d": "light radius", "c": "light colour",
		"sh": "light shadows", "neg": "kind of light", "on": "light attachment", "pos": "light position"}
	_inspect_edit(titles[key], "light:%d:%s" % [i, key], func():
		var l: Dictionary = view.lights[i]
		match key:
			"off":
				if v:
					l.erase("off")
				else:
					l["off"] = 1
			"sh":
				if v:
					l.erase("sh")
				else:
					l["sh"] = 0
			"e":
				l["e"] = maxf(0.0, snappedf(v * 100.0, 0.01))  # stored as hundredths
				if l["e"] == 100.0:
					l.erase("e")  # a new light's brightness isn't stored
			"b":
				l["b"] = maxf(0.0, snappedf(v, 0.01))
				l["d"] = maxf(float(l["d"]), l["b"])
			"d":
				l["d"] = maxf(0.0, snappedf(v, 0.01))
				l["b"] = minf(float(l["b"]), l["d"])
			"c":
				l["c"] = (v as Color).to_html(false)
			"neg":
				l["neg"] = clampi(int(v), 0, 2)
				if l["neg"] == 2 and l["c"] == "ffcc88":
					l["c"] = DmFx.SMOKE_COLOUR  # not the colour of a lamp
			"on":
				if int(v) > 0 and int(v) < inspect_follow.size():
					l["on"] = inspect_follow[int(v)]
				else:
					l.erase("on")
			"pos":
				l["x"] = snappedf(v.x, 0.01)
				l["z"] = snappedf(v.z, 0.01)
				l["h"] = snappedf(v.y - float(l["y"]), 0.01)
				if absf(l["h"] - 1.5) < 0.001:
					l.erase("h")  # scene_fx.gd's own height isn't stored
		if view.fx != null:
			view.fx.dirty = true
		builder._show_marks())


# Fields for everything else that can be placed: r is a selection entry, or
# {"t": "char", "i": token id} for a creature.
func _inspect_thing(r: Dictionary):
	var p = load(INSPECT_HELPER).new()
	var add := func(title: String, type: int, getter: Callable, setter: Callable, tip: String, hint := PROPERTY_HINT_NONE, hint_text := "") -> void:
		var change := func(v): _inspect_edit(title.to_lower(), "%s:%s:%s" % [r["t"], r["i"], title], func():
			setter.call(v)
			builder._sync_controls()  # (the settings several walls share)
			builder._sync_piece()
			builder._show_marks())
		p.add_property(title, type, setter if r["t"] in ["char", "laid"] else change, getter, tip, hint, hint_text)
	match r["t"]:
		"char":
			_inspect_char(add, str(r["i"]))
		"laid":
			laid.fields(add, str(r["i"]))
		"room":
			_inspect_room(add, int(r["i"]))
		"seg", "edge", "line", "end":
			_inspect_wall(add, r)
		"window":
			_inspect_window(add, int(r["i"]))
		"door":
			_inspect_door(add, int(r["i"]))
		"ramp":
			_inspect_ramp(add, int(r["i"]))
		"sound":
			_inspect_sound(add, int(r["i"]))
		"effect":
			_inspect_effect(add, str(r["i"]))
		"ground":
			_inspect_ground(add, r)
		"sticker":
			stickers_ui.fields(add, int(r["i"]))
		_:
			_inspect_logic(add, r)
	return p


# What decides which fields a thing has: they are made again when this changes. "" = no fields.
func _inspect_shape(r: Dictionary) -> String:
	var out: Array = [r["t"], r["i"], r.get("e", "")]
	match r["t"]:
		"room":
			var m: Dictionary = view.rooms[r["i"]]
			out.append_array([m["st"], m["f"].get("t", ""), m["w"].get("t", ""), m["r"].get("t", ""), m["roof"], m["pts"].size(),
					m.get("kf", {}).get("t", ""), m.get("kb", {}).get("t", "")])
		"seg", "edge", "line", "end":
			var own := _inspect_owner(r)
			if own.is_empty():
				return ""
			var e := _inspect_edge(r)
			var k := view.piece_for(e)
			out.append_array([e, own["st"], own["w"].get("t", ""), inspect_side, view.pieces[k]["t"] if k >= 0 else "",
					view.pieces[k]["f"][maxi(inspect_side - 1, 0)].get("t", "") if k >= 0 else "",
					own.get("kf", {}).get("t", ""), own.get("kb", {}).get("t", "")])
			if Models.is_kit(str(own["st"])):
				out.append(str(view.kit_edge_spec(e, clampi(inspect_side - 1, 0, 2)).get("t", view.pieces.size())))
		"window":
			out.append(_inspect_style_at(view.windows[r["i"]]["p"], view.windows[r["i"]]["y"]))
		"door":
			out.append(_inspect_style_at(view.doors[r["i"]], view.door_info[r["i"]]["y"]))
		"ramp":
			out.append_array([view.ramps[r["i"]]["k"], view.ramps[r["i"]]["s"].get("t", "")])
		"sound":
			var on := str(view.sounds[r["i"]].get("on", ""))
			if not inspect_made.begins_with(str(out).trim_suffix("]")) or Engine.get_process_frames() % 30 == 0:
				inspect_follow = _inspect_follow_names(on)
			out.append_array([on != "", inspect_follow, view.sounds[r["i"]]["s"]])
		"ground":
			out.append(view.grounds[r["i"]]["f"].get("t", ""))
		"sticker":
			out.append(view.stickers[r["i"]]["t"])
		"effect", "zone", "checkpoint", "spawn", "char", "laid":
			pass
		_:
			return ""
	return str(out)


func _inspect_enum(labels: Array) -> String:
	var out := PackedStringArray()
	for k in labels.size():
		out.append("%s:%d" % [str(labels[k]).replace(",", " ").replace(":", " "), k])
	return ",".join(out)


# A texture and, when there is one, its scale, turn and tint. get_spec gives its settings ({} = none), set_spec keeps them.
func _inspect_texture(add: Callable, title: String, none: String, get_spec: Callable, set_spec: Callable) -> void:
	var now: String = get_spec.call().get("t", "")
	var change := func(k: String, v) -> void:
		var spec: Dictionary = get_spec.call().duplicate()
		if spec.is_empty():
			spec = {"t": "", "s": 1.0, "r": 0, "c": "ffffff"}
		spec[k] = v
		set_spec.call(spec if spec["t"] != "" else {})
	add.call(title, TYPE_STRING, func(): return str(get_spec.call().get("t", "")), func(v): change.call("t", str(v)),
			"Opens the textures as pictures. Your own: Library > From my computer.", PROPERTY_HINT_NONE, "texture:" + none)
	if now == "":
		return
	add.call(title + " scale", TYPE_FLOAT, func(): return float(get_spec.call().get("s", 1.0)), func(v): change.call("s", maxf(0.01, snappedf(v, 0.01))),
			"How many metres one copy of the picture covers.")
	add.call(title + " turn", TYPE_INT, func(): return int(get_spec.call().get("r", 0)), func(v): change.call("r", int(v)),
			"Turns the picture.", PROPERTY_HINT_ENUM, "0°:0,90°:1,180°:2,270°:3")
	add.call(title + " tint", TYPE_COLOR, func(): return Color.html(str(get_spec.call().get("c", "ffffff"))), func(v): change.call("c", (v as Color).to_html(false)),
			"Colours the picture. White = unchanged.", PROPERTY_HINT_COLOR_NO_ALPHA)


# Height and look of the walls of a room or a free wall (`it` gives its data, `of` says whose in the tips).
func _inspect_looks(add: Callable, it: Callable, of: String) -> void:
	var bk := "b" if it.call().has("pts") else "b2"
	add.call("Wall height", TYPE_FLOAT, func(): return float(it.call()["h"]), func(v):
		it.call()["h"] = maxf(0.01, snappedf(v, 0.01))
		view.request_rebuild(), "In metres, of %s." % of)
	var styles: Array = ["plain", "arch", "framed", "battlement", "pillars", "kit"]
	add.call("Wall style", TYPE_INT, func():
		var st := str(it.call().get("st", "plain"))
		return styles.find("kit") if Models.is_kit(st) else maxi(0, styles.find(st)), func(v):
		var kit := Models.kit_values(str(it.call().get("st", "plain")))
		it.call()["st"] = Models.kit_code(kit) if styles[int(v)] == "kit" else styles[int(v)]
		view.request_rebuild(), "How %s look." % of.replace("this wall", "this wall's sides"), PROPERTY_HINT_ENUM,
		_inspect_enum(styles.map(func(s): return SceneView.WALL_STYLES.get(s, "Wall kit"))))
	var vals := Models.kit_values(str(it.call().get("st", "plain")))
	if vals.is_empty():
		add.call("Roughness", TYPE_FLOAT, func(): return float(it.call()[bk][0]), func(v):
			it.call()[bk] = [maxf(0.0, snappedf(v, 0.01)), it.call()[bk][1]]
			view.request_rebuild(), "0 = smooth; higher = bumpy, cave-like.")
		add.call("Lump size", TYPE_FLOAT, func(): return float(it.call()[bk][1]), func(v):
			it.call()[bk] = [it.call()[bk][0], maxf(0.01, snappedf(v, 0.01))]
			view.request_rebuild(), "Size of the bumps: small = gravelly, large = big rolling lumps.")
	for opt in Models.KIT_OPTIONS:
		if vals.is_empty() or opt[2].size() < 2 or (opt[0] == "base" and vals["face"] != "plaster"):
			continue  # nothing to choose, or not shown on this wall face
		add.call("Kit " + str(opt[1]).to_lower(), TYPE_INT, func(): return maxi(0, opt[2].find(Models.kit_values(str(it.call()["st"])).get(opt[0], ""))), func(v):
			var now := Models.kit_values(str(it.call()["st"]))
			now[opt[0]] = opt[2][int(v)]
			it.call()["st"] = Models.kit_code(now)
			view.request_rebuild(), "Of %s." % of, PROPERTY_HINT_ENUM, _inspect_enum(opt[2].map(func(k): return Models.KIT_LABELS.get(k, k))))
	if not vals.is_empty():
		for part in [["Face texture", "kf"], ["Base texture", "kb"]]:
			if part[1] == "kf" or vals["face"] == "plaster":
				_inspect_texture(add, part[0], "The kit's own", func(): return it.call().get(part[1], {}), func(spec):
					it.call()[part[1]] = spec
					view.request_rebuild())
		return
	_inspect_texture(add, "Wall texture", "Plain", func(): return it.call()["w"], func(spec):
		it.call()["w"] = spec
		view.request_rebuild())


func _inspect_room(add: Callable, i: int) -> void:
	var it := func() -> Dictionary: return view.rooms[i]
	var box := func() -> Rect2:
		var r := Rect2(it.call()["pts"][0], Vector2.ZERO)
		for q in it.call()["pts"]:
			r = r.expand(q)
		return r
	var pos := func() -> Vector3:
		var c: Vector2 = box.call().get_center()
		return Vector3(snappedf(c.x, 0.01), float(it.call()["y"]), snappedf(c.y, 0.01))
	add.call("Position", TYPE_VECTOR3, pos, func(v):
		var d: Vector3 = v - pos.call()
		_inspect_reshape(it.call(), Transform2D(0.0, Vector2(d.x, d.z)) * (it.call()["pts"] as PackedVector2Array), v.y), "The middle of the room, in metres; Y is its floor's height. Its doors, windows and painted walls go with it.")
	for axis in 2:
		add.call(["Width", "Depth"][axis], TYPE_FLOAT, func(): return snappedf(box.call().size[axis], 0.01), func(v):
			var r: Rect2 = box.call()
			var k := Vector2.ONE
			k[axis] = maxf(v, 0.05) / r.size[axis]
			var to := PackedVector2Array()
			for q in it.call()["pts"]:
				to.append(r.get_center() + (q - r.get_center()) * k)
			_inspect_reshape(it.call(), to, float(it.call()["y"])), "In metres, along %s." % ["X", "Z"][axis])
	var count: int = it.call()["pts"].size()
	var at := func() -> int: return clampi(inspect_corner, 0, it.call()["pts"].size() - 1)
	add.call("Corner", TYPE_INT, at, func(v): inspect_corner = int(v), "Which corner the next two fields move.", PROPERTY_HINT_ENUM, _inspect_enum(range(1, count + 1)))
	for axis in 2:
		add.call(["Corner X", "Corner Z"][axis], TYPE_FLOAT, func(): return snappedf(it.call()["pts"][at.call()][axis], 0.01), func(v):
			var to: PackedVector2Array = it.call()["pts"].duplicate()
			var q := to[at.call()]
			q[axis] = v
			to[at.call()] = q
			_inspect_reshape(it.call(), to, float(it.call()["y"])), "In metres.")
	add.call("Cuts a hole", TYPE_BOOL, func(): return bool(it.call()["cut"]), func(v):
		it.call()["cut"] = v
		view.request_rebuild(), "Takes floor and walls away here instead of adding them.")
	add.call("Roof", TYPE_BOOL, func(): return bool(it.call()["roof"]), func(v):
		it.call()["roof"] = v
		view.request_rebuild(), "Players see it; you with Roofs on (bottom of the screen), or from inside.")
	for part in [["Floor texture", "f"], ["Roof texture", "r"]]:
		if part[1] == "f" or it.call()["roof"]:
			_inspect_texture(add, part[0], "Plain", func(): return it.call()[part[1]], func(spec):
				it.call()[part[1]] = spec
				view.request_rebuild())
	_inspect_looks(add, it, "all walls of this room")


# The outline of a room (or both ends of a free wall) becomes `to`, at height y;
# what sits on its walls (doors, windows, wall sections with their own look) goes along.
func _inspect_reshape(item: Dictionary, to: PackedVector2Array, y: float) -> void:
	var room := item.has("pts")
	var old: PackedVector2Array = item["pts"] if room else PackedVector2Array([item["a"], item["b"]])
	var was: float = item["y"]
	for k in to.size():
		to[k] = SceneView.Rooms.snap(to[k])
	if room and (SceneView.Rooms.area(to) < 0.05 or Geometry2D.triangulate_polygon(to).is_empty()) or not room and to[0].distance_to(to[1]) < 0.05:
		_status("That shape isn't possible: it has no size, or its sides cross.")
		return
	y = snappedf(y, 0.01)
	var side := func(list: Array, reach: float) -> int:  # the wall all these points are on, or -1
		for e in (old.size() if room else 1):
			if list.all(func(q): return Geometry2D.get_closest_point_to_segment(q, old[e], old[(e + 1) % old.size()]).distance_to(q) < reach):
				return e
		return -1
	var there := func(q: Vector2, e: int) -> Vector2:
		var a := old[e]
		var b := old[(e + 1) % old.size()]
		return SceneView.Rooms.snap(to[e].lerp(to[(e + 1) % to.size()], clampf((q - a).dot(b - a) / (b - a).length_squared(), 0.0, 1.0)))
	for k in view.doors.size():
		var e: int = side.call([view.doors[k]], 0.35) if absf(float(view.door_info[k]["y"]) - was) < 0.01 else -1
		if e >= 0:
			view.doors[k] = there.call(view.doors[k], e)
			view.door_info[k]["y"] = y
	for w in view.windows:
		var e: int = side.call([w["p"]], 0.35) if absf(float(w["y"]) - was) < 0.01 else -1
		if e >= 0:
			w["p"] = there.call(w["p"], e)
			w["y"] = y
	for pc in view.pieces:
		var e: int = side.call([pc["a"], pc["b"]], 0.05) if absf(float(pc["y"]) - was) < 0.01 else -1
		if e >= 0:
			pc["a"] = there.call(pc["a"], e)
			pc["b"] = there.call(pc["b"], e)
			pc["y"] = y
	var go := to[0] - old[0]
	var corners := {}
	for k in to.size():
		if not to[k].is_equal_approx(old[k]) or y != was:
			corners[k] = true
	var whole := range(to.size()).all(func(k): return to[k].distance_to(old[k] + go) < 0.002)
	var soft := SoftMoves.new(view, [{"it": item, "room": room, "y": was, "all": whole, "corners": corners, "pts": old}])
	if room:
		view.keep_bumps(item)
		item["pts"] = to
	else:
		item["a"] = to[0]
		item["b"] = to[1]
	item["y"] = y
	soft.move(func(q): return q + go, func(_y): return y, corners.is_empty())
	view.rebuild_rooms()


# The room or free wall a wall entry belongs to ({} = gone), and that wall as [end, end, height].
func _inspect_owner(r: Dictionary) -> Dictionary:
	var list: Array = view.lines if r["t"] in ["line", "end"] or (r["t"] == "seg" and r["owner"][0] == "line") else view.rooms
	var i := int(r["owner"][1] if r["t"] == "seg" else r["i"])
	return list[i] if i >= 0 and i < list.size() else {}


func _inspect_edge(r: Dictionary) -> Array:
	if r["t"] == "seg":
		return r["edge"]
	var own := _inspect_owner(r)
	if r["t"] == "edge":
		return [own["pts"][r["e"]], own["pts"][(int(r["e"]) + 1) % own["pts"].size()], own["y"]]
	return [own["a"], own["b"], own["y"]]


func _inspect_wall(add: Callable, r: Dictionary) -> void:
	var edge := _inspect_edge(r)
	var it := func() -> Dictionary: return _inspect_owner(r)
	var piece := func() -> Dictionary:
		var k := view.piece_for(edge)
		return view.pieces[k] if k >= 0 else {}
	var types := SceneView.WALL_TYPES.keys()
	add.call("Section type", TYPE_INT, func(): return maxi(0, types.find(piece.call().get("t", "wall"))), func(v): view.set_piece_type([edge], types[int(v)]),
			"What this wall section is.", PROPERTY_HINT_ENUM, _inspect_enum(SceneView.WALL_TYPES.values()))
	var kit := Models.kit_values(str(it.call().get("st", "plain")))
	if piece.call().get("t", "") == "window" and not kit.is_empty():
		_inspect_look(add, ["window", "shutters"], "Section ", func():
			var ws := str(piece.call().get("ws", ""))
			return ws if ws != "" else "%s.%s" % [kit["window"], kit["shutters"]], func(ws): view.set_piece_window([edge], ws))
	for way in [["lb", "Light", "light gets"], ["sb", "Sound", "sound gets"], ["vb", "Sight", "targeting and attacks get"]]:
		var key: String = way[0]
		add.call(way[1], TYPE_INT, func(): return int(piece.call().get(key, -1)) + 1, func(v): view.set_piece_pass([edge], key, int(v) - 1),
				"Whether %s through this wall section." % way[2], PROPERTY_HINT_ENUM, "As its type:0,Passes:1,Blocked:2")
	if not kit.is_empty():
		var parts: Array = ["Both sides"] + SceneView.KIT_PARTS.slice(0, 3 if kit["face"] == "plaster" else 2)
		var at := clampi(inspect_side, 0, parts.size() - 1)
		add.call("Side", TYPE_INT, func(): return at, func(v): inspect_side = int(v), "Which part of this wall section the texture below is on.",
				PROPERTY_HINT_ENUM, _inspect_enum(parts))
		var now: Dictionary = view.kit_edge_spec(edge, maxi(at - 1, 0))
		_inspect_texture(add, "Side texture", "The kit's own" if now == SceneView.KIT_OWN else "Same as the wall", func(): return view.kit_edge_spec(edge, maxi(at - 1, 0)),
				func(spec): view.paint_kit_edges([edge], [0, 1] if at == 0 else [at - 1], spec))
	else:
		add.call("Side", TYPE_INT, func(): return clampi(inspect_side, 0, SceneView.FACES.size()), func(v): inspect_side = int(v), "Which side of this wall section the texture below is on.",
				PROPERTY_HINT_ENUM, _inspect_enum(["All sides"] + SceneView.FACES))
		_inspect_texture(add, "Side texture", "Same as the wall", func(): return piece.call().get("f", [{}, {}, {}, {}, {}, {}])[maxi(inspect_side - 1, 0)],
				func(spec): view.set_piece_face([edge], inspect_side - 1, spec))
	var wall: Dictionary = builder._mover(r)  # the free wall, or the side of the room, this is part of
	if not wall.is_empty():
		for k in 2:
			var ends := func() -> PackedVector2Array: return it.call()["pts"] if it.call().has("pts") else PackedVector2Array([it.call()["a"], it.call()["b"]])
			var n: int = (int(wall["e"]) + k) % ends.call().size() if wall["t"] == "edge" else k
			add.call(["Start", "End"][k], TYPE_VECTOR3, func(): return Vector3(snappedf(ends.call()[n].x, 0.01), float(it.call()["y"]), snappedf(ends.call()[n].y, 0.01)), func(v):
				var to: PackedVector2Array = ends.call().duplicate()
				to[n] = Vector2(v.x, v.z)
				if builder.sel.size() == 1:
					builder.sel = [wall]  # the section's own ends change with it
				_inspect_reshape(it.call(), to, v.y), "This end of the wall, in metres; Y is the height it stands at.")
	_inspect_looks(add, it, "all walls of this room" if it.call().has("pts") else "this wall")


# Kit pieces with their own look, kept as "value.value" in the order of `keys`.
func _inspect_look(add: Callable, keys: Array, before: String, getter: Callable, setter: Callable) -> void:
	for opt in Models.KIT_OPTIONS:
		var n := keys.find(opt[0])
		if n < 0:
			continue
		add.call(before + str(opt[1]).to_lower() if before != "" else str(opt[1]), TYPE_INT, func(): return maxi(0, opt[2].find(str(getter.call()).split(".")[n])), func(v):
			var parts: PackedStringArray = str(getter.call()).split(".")
			parts[n] = opt[2][int(v)]
			setter.call(".".join(parts)), "Of this one only.", PROPERTY_HINT_ENUM, _inspect_enum(opt[2].map(func(k): return Models.KIT_LABELS.get(k, k))))


# The nearest spot on a wall that stands at height y: {"p": spot, "st": that wall's style}, or {}.
func _inspect_on_wall(q: Vector2, y: float) -> Dictionary:
	var out := {}
	var best := INF
	for list in [view.lines, view.rooms]:
		for w in list:
			if absf(float(w["y"]) - y) > 0.01:
				continue
			var pts: PackedVector2Array = w["pts"] if w.has("pts") else PackedVector2Array([w["a"], w["b"]])
			for e in (pts.size() if w.has("pts") else 1):
				var c := Geometry2D.get_closest_point_to_segment(q, pts[e], pts[(e + 1) % pts.size()])
				if c.distance_to(q) < best:
					best = c.distance_to(q)
					out = {"p": SceneView.Rooms.snap(c), "st": str(w.get("st", "plain"))}
	return out


func _inspect_style_at(q: Vector2, y: float) -> String:
	var key := "%s|%s|%d" % [q, y, view._build_gen]
	if inspect_style[0] != key:
		inspect_style = [key, str(_inspect_on_wall(q, y).get("st", "plain"))]
	return inspect_style[1]


func _inspect_window(add: Callable, i: int) -> void:
	_inspect_look(add, ["window", "shutters"], "", func(): return str(view.windows[i]["ws"]), func(ws):
		view.windows[i]["ws"] = ws
		view.request_rebuild())
	add.call("Position", TYPE_VECTOR3, func():
		var w: Dictionary = view.windows[i]
		return Vector3(snappedf(w["p"].x, 0.01), float(w["y"]), snappedf(w["p"].y, 0.01)), func(v):
		var spot := _inspect_on_wall(Vector2(v.x, v.z), v.y)
		if not Models.is_kit(str(spot.get("st", ""))):
			_status("There is no kit wall at that height to put the window in.")
			return
		view.windows[i]["p"] = spot["p"]
		view.windows[i]["y"] = snappedf(v.y, 0.01)
		view.rebuild_rooms(), "In metres. It goes to the nearest spot on a wall; Y is the height the wall stands at.")


func _inspect_door(add: Callable, i: int) -> void:
	var it := func() -> Dictionary: return view.door_info[i]
	add.call("Name", TYPE_STRING, func(): return str(it.call()["name"]), func(v):
		it.call()["name"] = str(v).replace("\"", "").strip_edges(), "Trigger scripts find it by this name.")
	var kinds_of := SceneView.DOOR_KINDS.keys()
	add.call("Type", TYPE_INT, func(): return maxi(0, kinds_of.find(it.call()["k"])), func(v):
		view.set_door(i, "k", kinds_of[int(v)])
		if it.call()["k"] != kinds_of[int(v)]:
			_status("This wall is too short for a door: it stays an open doorway."), "What is in this doorway.", PROPERTY_HINT_ENUM, _inspect_enum(SceneView.DOOR_KINDS.values()))
	add.call("Locked", TYPE_BOOL, func(): return bool(it.call()["lock"]), func(v):
		it.call()["lock"] = v
		view.request_rebuild(), "Players can't open it; you and trigger scripts can.")
	var kit := Models.kit_values(_inspect_style_at(view.doors[i], it.call()["y"]))
	if not kit.is_empty():
		_inspect_look(add, ["door", "frame", "leaf"], "", func():
			var kd := str(it.call().get("kd", ""))
			return kd if kd != "" else "%s.%s.%s" % [kit["door"], kit["frame"], kit["leaf"]], func(kd):
			it.call()["kd"] = kd
			view.request_rebuild())
	add.call("Position", TYPE_VECTOR3, func(): return Vector3(snappedf(view.doors[i].x, 0.01), float(it.call()["y"]), snappedf(view.doors[i].y, 0.01)), func(v):
		var spot := _inspect_on_wall(Vector2(v.x, v.z), v.y)
		var q = spot.get("p")
		if q != null and it.call()["k"] != "gap":
			q = view._door_spot(q, snappedf(v.y, 0.01))
		if q == null:
			_status("There is no wall at that height long enough for this door.")
			return
		view.doors[i] = q
		it.call()["y"] = snappedf(v.y, 0.01)
		view.rebuild_rooms(), "In metres. It goes to the nearest spot on a wall; Y is the height the wall stands at.")


func _inspect_ramp(add: Callable, i: int) -> void:
	var it := func() -> Dictionary: return view.ramps[i]
	var spiral: bool = it.call()["k"] == "spiral"
	add.call("Type", TYPE_INT, func(): return maxi(0, SceneView.RAMP_KINDS.find(it.call()["k"])), func(v):
		it.call()["k"] = SceneView.RAMP_KINDS[int(v)]
		view.request_rebuild(), "Spiral stairs turn once around their centre.", PROPERTY_HINT_ENUM, _inspect_enum(["Ramp", "Straight stairs", "Spiral stairs"]))
	add.call("Body", TYPE_INT, func(): return 0 if it.call()["fill"] else 1, func(v):
		it.call()["fill"] = int(v) == 0
		view.request_rebuild(), "Filled: solid down to the floor. Floating: only the steps or the slope and what carries them; characters can walk under it where there is room.", PROPERTY_HINT_ENUM, _inspect_enum(["Filled", "Floating"]))
	var put := func(k: String, q: Vector2, y: float) -> void:
		q = SceneView.Rooms.snap(q)
		if q.distance_to(it.call()["b" if k == "a" else "a"]) < 0.05:
			_status("Both ends can't be on the same spot.")
			return
		it.call()[k] = q
		it.call()["y0" if k == "a" else "y1"] = snappedf(y, 0.01)
		view.request_rebuild()
	if spiral:
		add.call("Centre", TYPE_VECTOR3, func(): return Vector3(it.call()["a"].x, it.call()["y0"], it.call()["a"].y), func(v):
			it.call()["b"] = SceneView.Rooms.snap(it.call()["b"] + Vector2(v.x, v.z) - it.call()["a"])
			it.call()["a"] = SceneView.Rooms.snap(Vector2(v.x, v.z))
			it.call()["y0"] = snappedf(v.y, 0.01)
			view.request_rebuild(), "In metres; Y is the height of the bottom.")
		add.call("Top height", TYPE_FLOAT, func(): return float(it.call()["y1"]), func(v): put.call("b", it.call()["b"], v), "In metres.")
		add.call("Radius", TYPE_FLOAT, func(): return snappedf(it.call()["a"].distance_to(it.call()["b"]), 0.01), func(v):
			put.call("b", it.call()["a"] + (it.call()["b"] - it.call()["a"]).normalized() * maxf(v, 0.05), it.call()["y1"]), "In metres.")
		add.call("Rotation", TYPE_FLOAT, func(): return snappedf(rad_to_deg((it.call()["b"] - it.call()["a"]).angle()), 0.1), func(v):
			put.call("b", it.call()["a"] + Vector2.from_angle(deg_to_rad(v)) * it.call()["a"].distance_to(it.call()["b"]), it.call()["y1"]), "In degrees: the side where the steps begin.")
	else:
		for k in ["a", "b"]:
			add.call("Start" if k == "a" else "End", TYPE_VECTOR3, func(): return Vector3(it.call()[k].x, it.call()["y0" if k == "a" else "y1"], it.call()[k].y),
					func(v): put.call(k, Vector2(v.x, v.z), v.y), "In metres; Y is the height at this end.")
		add.call("Width", TYPE_FLOAT, func(): return float(it.call()["w"]), func(v):
			it.call()["w"] = maxf(0.05, snappedf(v, 0.01))
			view.request_rebuild(), "In metres.")
	add.call("Walkable only", TYPE_BOOL, func(): return bool(it.call().get("h", false)), func(v):
		if v:
			it.call()["h"] = true
		else:
			it.call().erase("h")
		view.request_rebuild(), "Not drawn: for steps that an object already shows.")
	_inspect_texture(add, "Texture", "Plain", func(): return it.call()["s"], func(spec):
		it.call()["s"] = spec
		view.request_rebuild())


func _inspect_sound(add: Callable, i: int) -> void:
	var it := func() -> Dictionary: return view.sounds[i]
	var names := inspect_follow.duplicate()
	var loops: Array = DmFx.Sounds.LOOPS + mixer.files
	if not it.call()["s"] in loops:
		loops.append(it.call()["s"])
	var dirty := func() -> void:
		if view.fx != null:
			view.fx.dirty = true
	add.call("Sound", TYPE_INT, func(): return maxi(0, loops.find(it.call()["s"])), func(v):
		it.call()["s"] = loops[int(v)]
		dirty.call(), "What it plays, over and over.", PROPERTY_HINT_ENUM, _inspect_enum(loops.map(func(s): return str(s).get_file().get_basename().capitalize())))
	add.call("Sound file", TYPE_STRING, func(): return "" if it.call()["s"] in DmFx.Sounds.LOOPS else str(it.call()["s"]), func(v):
		var path := str(v).strip_edges()
		if path == "":
			return
		if not path.get_extension().to_lower() in ["ogg", "mp3", "wav"] or path.contains("..") or path.begins_with("/"):
			_status("Give a sound file (.ogg, .mp3 or .wav) by its path in Foundry's data folder, e.g. sounds/river.ogg.")
			return
		it.call()["s"] = path
		dirty.call(), "A sound file of your own: its path in Foundry's data folder, e.g. sounds/river.ogg.")
	add.call("Volume", TYPE_FLOAT, func(): return float(it.call()["v"]), func(v):
		it.call()["v"] = maxf(0.0, snappedf(v, 0.01))
		mixer.sound_level(i)
		dirty.call(), "1 = as loud as the recording; 2 is twice that. No upper limit.")
	add.call("Carries", TYPE_FLOAT, func(): return float(it.call()["r"]), func(v):
		it.call()["r"] = maxf(0.05, snappedf(v, 0.01))
		dirty.call(), "Heard up to this many squares away; walls muffle it.")
	add.call("Attached to", TYPE_INT, func():
		var now := str(it.call().get("on", "")).to_lower()
		return maxi(0, names.map(func(n): return str(n).to_lower()).find(now)), func(v):
		if int(v) > 0:
			it.call()["on"] = names[int(v)]
		else:
			it.call().erase("on")
		dirty.call(), "The character or named object it moves with.", PROPERTY_HINT_ENUM, _inspect_enum(["Nothing"] + names.slice(1)))
	if str(it.call().get("on", "")) == "":
		add.call("Position", TYPE_VECTOR3, func(): return Vector3(it.call()["x"], float(it.call()["y"]) + float(it.call().get("h", 1.0)), it.call()["z"]), func(v):
			it.call()["x"] = snappedf(v.x, 0.01)
			it.call()["z"] = snappedf(v.z, 0.01)
			it.call()["h"] = snappedf(v.y - float(it.call()["y"]), 0.01)
			if absf(it.call()["h"] - 1.0) < 0.001:
				it.call().erase("h")  # scene_fx.gd's own height isn't stored
			dirty.call(), "In metres; Y is the height.")


func _inspect_effect(add: Callable, key: String) -> void:
	var at := [key]  # where it is now
	var it := func() -> Dictionary: return view.effects[at[0]]
	# Effects are kept by square and kind: a change of those is a new entry, in the same place of the list.
	var put := func(x: int, z: int, kind: String, rot: float) -> void:
		var y: float = it.call()["y"]
		var to := SceneView.effect_key(x, z, kind, y)
		var from: String = at[0]
		if to != from and view.effects.has(to):
			_status("That square already has this effect.")
			return
		var order := view.effects.keys()
		var g: int = it.call()["g"]
		view.remove_effect(it.call()["x"], it.call()["z"], it.call()["kind"], y)
		view.add_effect(x, z, kind, rot, g, y)
		var all := view.effects.duplicate()
		view.effects.clear()
		for k in order:
			view.effects[to if k == from else k] = all[to if k == from else k]
		at[0] = to
		for r in builder.sel:
			if r["t"] == "effect" and r["i"] == from:
				r["i"] = to
	add.call("Effect", TYPE_INT, func(): return maxi(0, Effects.SCENE_EFFECTS.find(it.call()["kind"])), func(v): put.call(it.call()["x"], it.call()["z"], Effects.SCENE_EFFECTS[int(v)], it.call()["rot"]),
			"What it shows.", PROPERTY_HINT_ENUM, _inspect_enum(Effects.SCENE_EFFECTS.map(func(k): return str(k).capitalize())))
	add.call("Square X", TYPE_INT, func(): return int(it.call()["x"]), func(v): put.call(int(v), it.call()["z"], it.call()["kind"], it.call()["rot"]), "Effects sit on whole squares.")
	add.call("Square Z", TYPE_INT, func(): return int(it.call()["z"]), func(v): put.call(it.call()["x"], int(v), it.call()["kind"], it.call()["rot"]), "Effects sit on whole squares.")
	add.call("Rotation", TYPE_FLOAT, func(): return snappedf(rad_to_deg(float(it.call()["rot"])), 0.01), func(v): put.call(it.call()["x"], it.call()["z"], it.call()["kind"], wrapf(deg_to_rad(v), -PI, PI)), "In degrees.")


# An area of laid ground.
func _inspect_ground(add: Callable, r: Dictionary) -> void:
	var it := func() -> Dictionary: return view.grounds[r["i"]]
	var put := func(outer, holes, spec, y, under) -> void:
		var was := view.ground.box_of(it.call())
		view.grounds[r["i"]] = {"outer": outer, "holes": holes, "f": spec, "y": y, "u": under}
		view.ground_changed(was.merge(view.ground.box_of(it.call())))
	_inspect_texture(add, "Texture", "Plain", func(): return it.call()["f"], func(spec):
		var g: Dictionary = it.call()
		put.call(g["outer"], g["holes"], spec, g["y"], g["u"]))
	var pos := func() -> Vector3:
		var c := view.ground.box_of(it.call()).get_center()
		return Vector3(snappedf(c.x, 0.01), float(it.call()["y"]), snappedf(c.y, 0.01))
	add.call("Position", TYPE_VECTOR3, pos, func(v):
		var d: Vector3 = v - pos.call()
		var by := Transform2D(0.0, Vector2(d.x, d.z))
		var g: Dictionary = it.call()
		put.call(by * (g["outer"] as PackedVector2Array), g["holes"].map(func(h): return by * (h as PackedVector2Array)), g["f"], snappedf(v.y, 0.01), g["u"]), "The middle of the area, in metres; Y is its height.")
	add.call("Under rooms", TYPE_BOOL, func(): return bool(it.call()["u"]), func(v):
		var g: Dictionary = it.call()
		put.call(g["outer"], g["holes"], g["f"], g["y"], v), "On: rooms show their own floors over it (grass around houses). Off: it lies on the floors too.")


# A trigger's zone, a checkpoint or the spawn point.
func _inspect_logic(add: Callable, r: Dictionary) -> void:
	if r["t"] == "spawn":
		add.call("Position", TYPE_VECTOR3, func(): return view.spawn, func(v):
			view.spawn = Vector3(snappedf(v.x, 0.01), snappedf(v.y, 0.01), snappedf(v.z, 0.01))
			_redraw_logic(), "Where players start, in metres; Y is the height.")
		return
	var i := int(r["i"])
	if r["t"] == "checkpoint":
		add.call("Name", TYPE_STRING, func(): return str(checkpoints[i]["name"]), func(v):
			var n := str(v).replace("\"", "").strip_edges()
			for k in checkpoints.size():
				if n == "" or (k != i and str(checkpoints[k]["name"]).to_lower() == n.to_lower()):
					_status("Checkpoints need a name of their own.")
					return
			checkpoints[i]["name"] = n
			_refresh_trigger_ui(), "Trigger scripts find it by this name.")
		for k in ["x", "z"]:
			add.call("Square " + k.to_upper(), TYPE_INT, func(): return int(checkpoints[i][k]), func(v):
				checkpoints[i][k] = int(v)
				_refresh_trigger_ui(), "Checkpoints sit on whole squares.")
		add.call("Height", TYPE_FLOAT, func(): return float(checkpoints[i]["y"]), func(v):
			checkpoints[i]["y"] = snappedf(v, 0.01)
			_refresh_trigger_ui(), "The height of the floor it is on, in metres.")
		return
	add.call("Name", TYPE_STRING, func(): return str(triggers[i]["name"]), func(v):
		triggers[i]["name"] = str(v).strip_edges()
		_refresh_trigger_ui(), "Only you see it.")
	var first := func() -> Vector2i:  # the zone's lowest X and Z
		var out := Vector2i(0x7fffffff, 0x7fffffff)
		for c in triggers[i]["cells"]:
			out = out.min(Vector2i(int(str(c).get_slice(",", 0)), int(str(c).get_slice(",", 1))))
		return out
	for axis in 2:
		add.call(["Square X", "Square Z"][axis], TYPE_INT, func(): return first.call()[axis] if not triggers[i]["cells"].is_empty() else 0, func(v):
			var by := Vector2i.ZERO
			by[axis] = int(v) - first.call()[axis]
			var cells := {}
			for c in triggers[i]["cells"]:
				cells["%d,%d" % [int(str(c).get_slice(",", 0)) + by.x, int(str(c).get_slice(",", 1)) + by.y]] = triggers[i]["cells"][c]
			triggers[i]["cells"] = cells
			_refresh_trigger_ui(), "The zone's first square: the whole zone moves. The Trigger zone tool paints its squares.")
	if triggers[i].has("f"):
		add.call("A metre counts as", TYPE_FLOAT, func(): return float(triggers[i]["f"]), func(v):
			triggers[i]["f"] = maxf(0.1, snappedf(v, 0.01))
			_refresh_trigger_ui(), "In a fight, each metre walked here uses up this many metres of movement.")
		add.call("Show to players", TYPE_BOOL, func(): return bool(triggers[i]["show"]), func(v):
			triggers[i]["show"] = bool(v)
			_refresh_trigger_ui(), "Players see the area on the ground, and their ring follows it.")
		add.call("Height", TYPE_FLOAT, func(): return float(triggers[i]["y"]), func(v):
			triggers[i]["y"] = snappedf(v, 0.01)
			_refresh_trigger_ui(), "The storey it is on, in metres.")
		return
	add.call("From height", TYPE_FLOAT, func(): return float(triggers[i].get("lo", 0.0)), func(v):
		triggers[i]["lo"] = snappedf(v, 0.01)
		_refresh_trigger_ui(), "The zone counts from this height up to To height. With To height not above it, it counts at every height.")
	add.call("To height", TYPE_FLOAT, func(): return float(triggers[i].get("hi", 0.0)), func(v):
		triggers[i]["hi"] = snappedf(v, 0.01)
		_refresh_trigger_ui(), "The zone's top. Not above From height: it counts at every height.")
	add.call("Script", TYPE_STRING, func(): return str(triggers[i]["script"]), func(v):
		triggers[i]["script"] = str(v)
		_refresh_trigger_ui(), "What happens, line by line. The Trigger zone tool has examples and checks it.", PROPERTY_HINT_MULTILINE_TEXT)


# A creature. Foundry keeps it, not the scene: each change goes there at once
# (`back` is the message that undoes it), and the new value shows until the answer comes.
func _inspect_char(add: Callable, id: String) -> void:
	var it := func() -> Dictionary: return enemies.get(id, {})
	var now := func(key: String, real):
		var w: Array = inspect_wait.get(id + key, [])
		return w[0] if not w.is_empty() and Time.get_ticks_msec() < w[1] else real
	var tell := func(title: String, key: String, v, msg: Dictionary, back: Dictionary) -> void:
		if not _can_edit_enemies():
			_status("Save this scene first: its creatures belong to it.")
			return
		inspect_wait[id + key] = [v, Time.get_ticks_msec() + 2000]
		msg["id"] = id
		back["id"] = id
		send.call(msg)
		var last: Dictionary = undo_stack.back() if not undo_stack.is_empty() else {}
		if last.get("char", "") == id + key and Time.get_ticks_msec() - inspect_ms < 800:
			last["again"] = msg  # quick changes of one field are one step
		else:
			_inspect_settle_step(true)
			undo_stack.append({"char": id + key, "back": back, "again": msg, "label": "Change " + title})
			_undo_trim()
			redo_stack.clear()
		inspect_ms = Time.get_ticks_msec()
	add.call("Name", TYPE_STRING, func(): return now.call("name", str(it.call().get("name", ""))), func(v):
		var n := str(v).replace("\"", "").strip_edges()
		if n != "":
			tell.call("creature name", "name", n, {"type": "enemy-name", "name": n}, {"type": "enemy-name", "name": now.call("name", str(it.call()["name"]))}),
			"Everyone sees it; scripts, lights and sounds find it by this name.")
	add.call("Hit points", TYPE_INT, func(): return now.call("hp", int(it.call().get("hp", 0))), func(v):
		tell.call("hit points", "hp", int(v), {"type": "enemy-hp", "hp": int(v)}, {"type": "enemy-hp", "hp": now.call("hp", int(it.call()["hp"]))}), "0 = dead.")
	add.call("Most hit points", TYPE_INT, func(): return now.call("max", int(it.call().get("max_hp", 0))), func(v):
		tell.call("most hit points", "max", int(v), {"type": "enemy-hp", "max": int(v)}, {"type": "enemy-hp", "max": now.call("max", int(it.call()["max_hp"]))}), "What healing stops at.")
	var pos := func() -> Vector3:
		if it.call().is_empty():
			return Vector3.ZERO
		var t: Vector3 = it.call()["target"]
		return now.call("pos", Vector3(snappedf(t.x, 0.01), snappedf((it.call()["node"] as Node3D).position.y, 0.05), snappedf(t.z, 0.01)))
	var turn := func() -> float: return now.call("rot", snappedf(rad_to_deg(float(it.call().get("rot", 0.0))), 0.01))
	var move := func(v: Vector3, rot: float) -> Dictionary: return {"type": "enemy-move", "x": v.x, "z": v.z, "y": v.y, "rot": deg_to_rad(rot)}
	add.call("Position", TYPE_VECTOR3, pos, func(v):
		if not is_equal_approx(v.x, pos.call().x) or not is_equal_approx(v.z, pos.call().z) or not view.hollow.is_empty():
			v.y = snappedf(floor_for(Vector2(v.x, v.z), v.y), 0.01)  # (never inside the rock, or under it)
		tell.call("creature position", "pos", v, move.call(v, turn.call()), move.call(pos.call(), turn.call())), "In metres; Y is the height.")
	add.call("Rotation", TYPE_FLOAT, turn, func(v): tell.call("creature rotation", "rot", v, move.call(pos.call(), wrapf(v, -180.0, 180.0)), move.call(pos.call(), turn.call())), "In degrees.")
	add.call("Height", TYPE_INT, func(): return now.call("h", int(it.call().get("height", 50))), func(v):
		tell.call("creature height", "h", int(v), {"type": "enemy-height", "h": int(v)}, {"type": "enemy-height", "h": now.call("h", int(it.call().get("height", 50)))}),
		"50 = normal, 1 = half as tall, 100 = twice as tall.")


# Runs `change` as an undo step. Quick changes of the same field (dragging in the
# colour picker, holding an arrow) stay one step.
func _inspect_edit(title: String, prop: String, change: Callable) -> void:
	var now := Time.get_ticks_msec()
	var same: bool = prop == inspect_prop and now - inspect_ms < (5000 if prop.ends_with(":Script") else 800) and undo_pending == null \
			and not undo_stack.is_empty() and is_same(undo_stack.back(), inspect_step)
	inspect_prop = prop
	inspect_ms = now
	if same:
		change.call()
		inspect_settle = true
		return
	undo_mark("Change " + title)
	var before = undo_stack.back() if not undo_stack.is_empty() else null
	change.call()
	undo_commit()
	var after = undo_stack.back() if not undo_stack.is_empty() else null
	inspect_step = after if not is_same(before, after) else null


# The undo history's idea of "now" catches up with quick changes once they stop, or at once.
func _inspect_settle_step(at_once: bool) -> void:
	if not inspect_settle or view.scene_loading or (not at_once and Time.get_ticks_msec() - inspect_ms < 300):
		return
	inspect_settle = false
	if undo_pending == null and not undo_stack.is_empty() and is_same(undo_stack.back(), inspect_step):
		undo_last = _snapshot()


# Runs every frame, so every way the selection can change (click, box, Shift,
# select all, undo, paste, delete) and every move shows at once.
func _inspect_refresh() -> void:
	laid.prune()
	if not play_pick.is_empty() and (edit_mode or not builder.is_there(play_pick)):
		play_pick = {}
	var info := {}
	var one := {}
	var shown := {}  # the one thing the card is about
	if edit_mode:
		builder._validate()
		if not builder.sel.is_empty():
			if not selection.is_empty() or selected_player != "":
				_set_selection([])  # Scene mode: things or a character, not both
			one = _inspect_one()
			shown = one
			info = _inspect_info(one) if not one.is_empty() else {"name": ("%d things" % builder.sel.size() if builder.sel.size() > 1 else "1 thing")}
			if not one.is_empty() and builder.sel.size() > 1:
				info["type"] = "%s, locked together with %d more" % [info.get("type", ""), builder.sel.size() - 1]
	if info.is_empty():
		var ids := selection.filter(func(i): return enemies.has(i))
		var folk := picked_players.filter(func(i): return others.has(i))
		if ids.size() + folk.size() > 1:
			info = {"name": "%d characters" % (ids.size() + folk.size())}
		elif ids.size() == 1:
			var en: Dictionary = enemies[ids[0]]
			info = {"name": str(en.get("name", "?")), "type": "Creature", "pos": (en["node"] as Node3D).global_position}
			one = {"t": "char", "i": str(ids[0])}
			shown = {"t": "char", "i": str(ids[0]), "p": false}
		elif selected_player != "" and others.has(selected_player):
			var pl: Dictionary = others[selected_player]
			info = {"name": str(pl.get("name", "?")), "type": "Player character", "pos": (pl["node"] as Node3D).global_position}
			shown = {"t": "char", "i": selected_player, "p": true}
		elif not laid.picked.is_empty():
			info = {"name": laid.title()}
			if laid.picked.size() == 1:
				info.merge({"type": "Item lying in the scene", "pos": laid.place(laid.picked[0])})
				one = {"t": "laid", "i": laid.picked[0]}
				shown = one
		elif not play_pick.is_empty():
			shown = play_pick
			info = _inspect_info(play_pick)
	if info.get("type", "") in ["Creature", "Player character"]:  # what triggers, macros and rules get to know
		info["type"] += ", outside" if view.fx.weather.is_open(enemies[one["i"]]["node"] if not one.is_empty() else others[selected_player]["node"]) else ", inside (under a roof)"
	panels.set_heading("dm.selection", "Selection" + (": " + str(info["name"]) if info.has("name") else ""))
	inspect_type.text = "Type: " + str(info["type"]) if info.has("type") else ""
	inspect_type.visible = inspect_type.text != ""
	inspect_pos.text = "Position: X %.2f   Y %.2f   Z %.2f" % [info["pos"].x, info["pos"].y, info["pos"].z] if info.has("pos") else ""
	if info.has("with"):
		inspect_pos.text = "Moves with " + str(info["with"])
	_show_card(shown)
	_inspect_fill(one)
	_show_selection_parts()
	inspect_pos.visible = inspect_pos.text != "" and (inspect_made == "" or info.has("with"))


# The picture, facts and Foundry's text of the one thing that is picked ({} = nothing, or several).
func _show_card(r: Dictionary) -> void:
	if not card.get_parent().is_visible_in_tree():
		return
	var lines: PackedVector3Array = picker.outline(r)
	if r.is_empty() or lines.is_empty():
		card.forget()
		return
	var box := AABB(lines[0], Vector3.ZERO)
	for q in lines:
		box = box.expand(q)
	var key := "%s:%s:%s:%s" % [r["t"], r["i"], r.get("e", ""), loaded_scene]
	var facts: Array = []
	var about := {}
	var front = null
	match r["t"]:
		"char":
			var o: Dictionary = (others if r["p"] else enemies)[r["i"]]
			var node: Node3D = o["node"]
			front = -node.global_basis.z
			key += str(hash(node.get("last_look")), node.get("model") != null, o.get("dead", o.get("down", "")))
			var down := "dead" if not r["p"] and o["dead"] else str(o.get("down", ""))
			if down != "":
				facts = ["Dead" if down == "dead" else "Down"]
			about = {"userId" if r["p"] else "id": str(r["i"])}
		"laid":
			var l: Dictionary = laid.entry(r["i"])
			key += str(l.get("look", ""))
			about = {"laid": r["i"], "scene": loaded_scene}
		_:
			facts = ThingCard.facts_of(view, r, true)
			if r["t"] == "prop":
				key += str(hash(view.props[r["i"]]["spec"]), view.props[r["i"]]["size"])
	card.show_thing(key, view, box, camera, front, facts, about)


# Whatever is picked now, as one word that changes with it.
func _picked_key() -> String:
	return str(selection, picked_players, laid.picked, builder.sel if edit_mode else [], play_pick)


# A click on the map always ends with the Selection window in sight, if it picked something: closed, off the
# screen or under another window, it comes back (ui_panels.gd show_window). Every click goes through here,
# in both modes, whatever picked the thing.
func _watch_pick() -> void:
	if pick_from == null or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	var from: Vector2 = pick_from
	pick_from = null
	var some: bool = not (selection.is_empty() and picked_players.is_empty() and laid.picked.is_empty() and play_pick.is_empty()) or (edit_mode and not builder.sel.is_empty())
	var mouse := get_viewport().get_mouse_position()
	if some and (_picked_key() != pick_was or (pick_tool and mouse.distance_to(from) <= CLICK_SLOP)):
		panels.show_window("dm.selection", mouse)


# Play mode: on to Scene mode, with the picked thing.
func _pick_to_scene() -> void:
	var r := play_pick
	_set_edit_mode(true)
	_use_tool("select")
	_show_pick(r)


# Name, type and position of one entry of the builder's selection. Things
# without a name of their own are numbered.
func _inspect_info(r: Dictionary) -> Dictionary:
	var at := func(q: Vector2, y) -> Vector3: return Vector3(q.x, float(y), q.y)
	match r["t"]:
		"light", "sound":
			var e: Dictionary = (view.lights if r["t"] == "light" else view.sounds)[r["i"]]
			var h := 0.0
			if e.has("h"):
				h = float(e["h"])
			elif gizmo != null:
				h = gizmo.LIGHT_H if r["t"] == "light" else gizmo.SOUND_H
			var pos := Vector3(float(e["x"]), float(e["y"]) + h, float(e["z"]))
			if r["t"] == "sound":
				return {"name": str(e["s"]).get_file().get_basename().capitalize(), "type": "Sound", "pos": pos}
			var kind: String = DmFx.KINDS[int(e.get("neg", 0))]
			if str(e.get("on", "")) != "":
				return {"name": "%s %d" % [kind, int(r["i"]) + 1], "type": kind, "with": e["on"]}
			return {"name": "%s %d" % [kind, int(r["i"]) + 1], "type": kind, "pos": pos}
		"prop":
			var o: Dictionary = view.props[r["i"]]
			var k := str(o["kind"])
			var label := str(Props.KINDS[k].get("label", k)) if Props.KINDS.has(k) else (Models.Pic.label(k) if Models.Pic.is_pic(k) else k.get_file().get_basename().capitalize())
			return {"name": str(o["name"]) if str(o.get("name", "")) != "" else label, "type": ("Picture (%s)" if Models.Pic.is_pic(k) else "Object (%s)") % label,
				"pos": Vector3(float(o["x"]), float(o["y"]) + float(o.get("h", 0.0)), float(o["z"]))}
		"seg":
			var pi := view.piece_for(r["edge"])
			var type := str(SceneView.WALL_TYPES.get(view.pieces[pi]["t"] if pi >= 0 else "wall", "Wall"))
			var whose := "room" if r["owner"][0] == "room" else "free wall"
			return {"name": "%s of %s %d" % [type, whose, int(r["owner"][1]) + 1], "type": "Wall section (%s)" % type,
				"pos": at.call((r["edge"][0] + r["edge"][1]) / 2.0, r["edge"][2])}
		"room", "edge":
			var room: Dictionary = view.rooms[r["i"]]
			var pts: PackedVector2Array = room["pts"]
			var c := Vector2.ZERO
			if r["t"] == "edge":
				c = (pts[r["e"]] + pts[(int(r["e"]) + 1) % pts.size()]) / 2.0
				return {"name": "Side of room %d" % (int(r["i"]) + 1), "type": "Room side", "pos": at.call(c, room["y"])}
			for q in pts:
				c += q / pts.size()
			return {"name": "Room %d" % (int(r["i"]) + 1), "type": "Room (floor and walls)", "pos": at.call(c, room["y"])}
		"line", "end":
			var ln: Dictionary = view.lines[r["i"]]
			if r["t"] == "end":
				return {"name": "End of free wall %d" % (int(r["i"]) + 1), "type": "Wall end", "pos": at.call(ln["a" if r["e"] == 0 else "b"], ln["y"])}
			return {"name": "Free wall %d" % (int(r["i"]) + 1), "type": "Free wall", "pos": at.call((ln["a"] + ln["b"]) / 2.0, ln["y"])}
		"door":
			var di: Dictionary = view.door_info[r["i"]]
			return {"name": str(di["name"]) if str(di["name"]) != "" else "Door %d" % (int(r["i"]) + 1),
				"type": str(SceneView.DOOR_KINDS.get(di["k"], di["k"])), "pos": at.call(view.doors[r["i"]], di["y"])}
		"ramp":
			var m: Dictionary = view.ramps[r["i"]]
			var kind := str({"stairs": "Stairs", "spiral": "Spiral stairs"}.get(m["k"], "Ramp"))
			return {"name": "%s %d" % [kind, int(r["i"]) + 1], "type": kind,
				"pos": at.call(m["a"] if m["k"] == "spiral" else (m["a"] + m["b"]) / 2.0, m["y0"])}
		"effect":
			var ef: Dictionary = view.effects[r["i"]]
			return {"name": str(ef["kind"]).capitalize(), "type": "Effect", "pos": Vector3(float(ef["x"]), 0.0, float(ef["z"]))}
		"sticker":
			var st: Dictionary = view.stickers[r["i"]]
			return {"name": st["name"] if st["name"] != "" else Textures.label(st["t"]), "type": "Sticker", "pos": view.sticker_fx.world(st).origin}
		"window":
			return {"name": "Window %d" % (int(r["i"]) + 1), "type": "Window"}
		"ground":
			return {"name": "Ground area %d" % (int(r["i"]) + 1), "type": "Laid ground"}
		"zone":
			var n: int = triggers[r["i"]]["cells"].size()
			return {"name": str(triggers[r["i"]]["name"]), "type": "%s (%d square%s)" % ["Difficult ground" if triggers[r["i"]].has("f") else "Trigger", n, "" if n == 1 else "s"]}
		"checkpoint":
			return {"name": str(checkpoints[r["i"]]["name"]), "type": "Checkpoint"}
		"spawn":
			return {"name": "Spawn point", "type": "Where players start"}
	return {"name": str(r["t"]).capitalize()}


# Scene mode, Select: a plain left click on a character picks it. Anything small
# or in front of it (light, sound, door, wall) goes first. True if it used the click.
func _pick_character(event: InputEventMouseButton) -> bool:
	var r := {}
	if event.button_index == MOUSE_BUTTON_LEFT:
		r = picker.press(event.position, event.double_click, Input.is_action_pressed("select_add"), false)
	else:
		picker.forget()
	if r.get("t", "") == "laid":
		laid.press(r["i"], event.position, Input.is_action_pressed("select_add"))
		return true
	laid.clear()
	if r.get("t", "") != "char":
		if not selection.is_empty() or selected_player != "":
			_set_selection([])
		return false
	_show_pick(r)
	return true


# Selects what the picker found, instead of what was selected ({} = nothing).
func _show_pick(r: Dictionary) -> void:
	if r.get("t", "") == "laid":
		laid.pick(r["i"])
		return
	laid.clear()
	if r.get("t", "") != "char":
		if not selection.is_empty() or selected_player != "":
			_set_selection([])
		if edit_mode:
			builder.show_pick(r)
		else:
			play_pick = r
		return
	builder.clear_selection()  # (play_pick too)
	_set_selection([] if r["p"] else [r["i"]], [r["i"]] if r["p"] else [])
	if r["p"]:
		_gm_status("Player: %s   (Play as plays this character)" % str(others[r["i"]].get("name", "?")))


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


# A Scene tool was picked. In Play mode it is only remembered for later.
func _set_tool(id: String) -> void:
	if edit_mode:
		_use_tool(id)
	else:
		build_tool = id


# Ctrl+wheel (Scene mode): turns 15°. Objects and Stickers: only the one in hand,
# never what is under the mouse; Select: the picked objects, lights and sounds.
# dir 1 (wheel up) turns the same way as R. One undo step per notch.
func _wheel_turn(dir: int) -> void:
	if InputActions.is_typing(self):
		return
	undo_mark("Turn")
	if tool in PLACING:
		_turn_object(dir, PI / 12.0)
	elif tool == "stickers":
		stickers_ui.turn_next(dir * 15.0)
	elif tool == "select":
		builder.turn_picked(dir * PI / 12.0)
	undo_commit()


# One square toward the bottom right of the screen at the camera's turn, on the
# world grid: Ctrl+D puts the copy there, so it is always in view.
func _screen_down_right() -> Vector2:
	var v := Vector3(1, 0, 1).rotated(Vector3.UP, cam_yaw)
	return Vector2(roundf(v.x), roundf(v.z))


# Scene mode keys (ui-rules rule 8): 1 / 2 / 3 pick Select, the last placing tool
# or Surfaces; PgUp / PgDn build one storey up or down; Ctrl+A / Ctrl+C / Ctrl+V /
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
	for k in [["cursor_select", "select"], ["cursor_place", build_item], ["cursor_paint", "paint"]]:
		if event.is_action_pressed(k[0]):
			_set_tool(k[1])
			return true
	if tool in ["objects", "pictures", "select"] and event.is_action_pressed("free_place", false, true):
		_set_free_place(not free_place)
		return true
	if tool == "select" and gizmo != null and event.is_action_pressed("gizmo_space", false, true):
		gizmo.set_local(not gizmo.own_axes)
		return true
	if tool in PLACING and (event.is_action_pressed("place_up") or event.is_action_pressed("place_down")):
		var step := 0.05 if Input.is_action_pressed("no_snap") else 0.25
		free_h = clampf(free_h + (step if event.is_action_pressed("place_up") else -step), -SceneView.MAX_LEVEL, SceneView.MAX_LEVEL)
		_set_free_place(true)  # raising or lowering means placing freely
		return true
	for k in [["sel_level_up", 1], ["sel_level_down", -1]]:
		if event.is_action_pressed(k[0], false, true):
			if tool == "select":
				builder.move_level(k[1])
			return true
	if event.is_action_pressed("level_up"):
		builder.step_level(1)
		return true
	if event.is_action_pressed("level_down"):
		builder.step_level(-1)
		return true
	return false


# The bottom line is built before the builder: its level number follows afterwards.
func _wire_level_controls() -> void:
	var lchip_text := func():
		var storey: float = maxf(builder.height_spin.value, 0.01)
		level_chip.text = "Level %d" % roundi(builder.level_spin.value / storey)
	builder.level_spin.value_changed.connect(func(_v): lchip_text.call())
	builder.height_spin.value_changed.connect(func(_v): lchip_text.call())
	lchip_text.call()


# The GM's top bar, always on screen: Scene / Play, the menus, the scene being
# edited, and where the players are.
func _build_top_bar() -> void:
	top_bar = PanelContainer.new()
	top_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	top_bar.add_theme_stylebox_override("panel", DmFrame.box_style())
	top_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	ui.add_child(top_bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	top_bar.add_child(row)
	var mgroup := ButtonGroup.new()
	for m in [[true, "Scene"], [false, "Play"]]:
		var mb := Button.new()
		mb.text = m[1]
		mb.tooltip_text = _mode_tip(m[0])
		mb.toggle_mode = true
		mb.button_group = mgroup
		mb.focus_mode = Control.FOCUS_NONE
		mb.custom_minimum_size = Vector2(64, 0)
		var lit := DmFrame.box_style(CHIP_AMBER)
		lit.set_corner_radius_all(3)
		for state in ["pressed", "hover_pressed"]:
			mb.add_theme_stylebox_override(state, lit)
		for col in ["font_pressed_color", "font_hover_pressed_color"]:
			mb.add_theme_color_override(col, Color(0.08, 0.08, 0.08))
		var on: bool = m[0]
		mb.pressed.connect(func(): _set_edit_mode(on))
		row.add_child(mb)
		mode_buttons[on] = mb
	row.add_child(VSeparator.new())
	file_menu = MenuButton.new()
	file_menu.text = "File"
	file_menu.tooltip_text = "New, open, save, show to players."
	file_menu.flat = false
	file_menu.focus_mode = Control.FOCUS_NONE
	var pop := file_menu.get_popup()
	for it in FILE_ITEMS:
		if it[0] in [4, 9]:
			pop.add_separator()
		pop.add_item(it[1], it[0])
		pop.set_item_tooltip(pop.item_count - 1, it[3])
	pop.id_pressed.connect(_on_file_menu)
	file_menu.about_to_popup.connect(func(): pop.set_item_disabled(pop.get_item_index(9), not bot_missing.call()))
	row.add_child(file_menu)
	_file_texts()
	InputActions.on_changed(_file_texts)  # key names follow rebinding and the keyboard layout
	file_menu.switch_on_hover = true  # moving along the bar opens the next menu, as desktop menu bars do
	edit_menu = _make_menu(row, "Edit", EDIT_ITEMS, _on_edit_menu)
	edit_menu.tooltip_text = "Undo, copy, group, delete, settings."
	edit_menu.about_to_popup.connect(_edit_states)
	view_menu = _make_menu(row, "View", VIEW_ITEMS, _on_view_menu)
	view_menu.tooltip_text = "The windows and their places, and what you see on the map."
	view_menu.about_to_popup.connect(_view_states)
	folk_menu = MenuButton.new()
	folk_menu.text = "Everyone"
	folk_menu.flat = false
	folk_menu.focus_mode = Control.FOCUS_NONE
	folk_menu.switch_on_hover = true
	folk_menu.tooltip_text = "All characters and creatures in this scene, the dead too. A click picks one and goes there."
	folk_menu.about_to_popup.connect(_fill_folk)
	folk_menu.get_popup().index_pressed.connect(func(i: int): _go_to_one(folk_menu.get_popup().get_item_metadata(i)))
	row.add_child(folk_menu)
	help_menu = _make_menu(row, "Help", HELP_ITEMS, _on_help_menu)
	help_menu.tooltip_text = "The keys."
	row.add_child(VSeparator.new())
	title_label = _label(row, "Untitled")
	title_label.mouse_filter = Control.MOUSE_FILTER_STOP  # for its tooltip
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.clip_text = true
	title_label.tooltip_text = "The scene you are editing (Untitled until it has a name). * = the last change is still being saved."
	reload_button = _button(row, "Reload scene", _reload_scene)
	reload_button.tooltip_text = "Loads this scene anew for you and every player in it, as if all had left and come back. Nothing else changes: places, fights, doors and triggers stay as they are."
	chip_label = MenuButton.new()
	chip_label.flat = true
	chip_label.focus_mode = Control.FOCUS_NONE
	chip_label.about_to_popup.connect(_fill_groups)
	chip_label.get_popup().hide_on_checkable_item_selection = false
	chip_label.get_popup().id_pressed.connect(_on_groups)
	row.add_child(chip_label)
	chip_go = _button(row, "Go to players", _go_to_shown)
	chip_go.tooltip_text = "Open the scene the players are on."
	chip_show = _button(row, "Show to players", _on_show_to_players)
	chip_show.tooltip_text = "Bring all players to the scene you are viewing (the same as File > Show to players). For only some of them: the list beside this button."
	for state in ["normal", "hover", "pressed"]:
		var sb := DmFrame.box_style(Color(0.16, 0.42, 0.75) if state != "hover" else Color(0.22, 0.5, 0.85))
		sb.set_corner_radius_all(3)
		chip_show.add_theme_stylebox_override(state, sb)
	_update_chip()


# Everyone > the players' characters, then the creatures, then the dead, by name.
func _fill_folk() -> void:
	var pop := folk_menu.get_popup()
	pop.clear()
	var parts := [["Players' characters", []], ["Creatures", []], ["Dead", []]]
	for id in others:
		var dead := str(others[id].get("down", "")) == "dead"
		parts[2 if dead else 0][1].append([str(others[id].get("name", "?")), "p:" + str(id)])
	for id in enemies:
		var en: Dictionary = enemies[id]
		parts[2 if en["dead"] else 1][1].append([str(en["name"]) + ("" if en["dead"] else "   %d/%d" % [int(en["hp"]), int(en["max_hp"])]), "e:" + str(id)])
	for part in parts:
		if part[1].is_empty():
			continue
		pop.add_separator(part[0])
		part[1].sort_custom(func(a, b): return a[0].naturalnocasecmp_to(b[0]) < 0)
		for one in part[1]:
			pop.add_item(one[0])
			pop.set_item_metadata(-1, one[1])
	if pop.item_count == 0:
		pop.add_item("Nobody is in this scene.")
		pop.set_item_disabled(0, true)


# Picks this one ("p:<user id>" or "e:<token id>"), goes there and shows Selection.
func _go_to_one(key) -> void:
	if not key is String or not (others if key.begins_with("p:") else enemies).has(key.substr(2)):
		return  # (gone meanwhile)
	if edit_mode:
		_use_tool("select")
	elif gm_tool != "select":
		_use_gm_tool("select")
	_show_pick({"t": "char", "i": key.substr(2), "p": key.begins_with("p:")})
	_frame(_box_of([((others if key.begins_with("p:") else enemies)[key.substr(2)]["node"])]), 6.0)
	panels.show_window("dm.selection", get_viewport().get_mouse_position())


# The File menu in the top bar.
func _on_file_menu(id: int) -> void:
	match id:
		8:
			_on_rename()
		0:
			_on_new()
		10:
			model_ui.new_scene()
		1:
			_on_open()
		2:
			_on_save()
		3:
			_on_save_as()
		4:
			_on_show_to_players()
		5:
			open_splash()
		7:
			leave.call()
		9:
			launch_bot.call()
		6:
			join.ask()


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
		if undo_last != null and not _same_state(_snapshot(), undo_last):
			can_undo = true
			undo_name = _unrecorded_label()  # changes not yet a step of their own
		elif not undo_stack.is_empty():
			can_undo = true
			undo_name = str(undo_stack.back().get("label", ""))
	elif laid.can_undo(false):  # (items lying in the scene are the one thing Play mode undoes)
		can_undo = true
		undo_name = str(undo_stack.back().get("label", ""))
	var can_redo: bool = not redo_stack.is_empty() if edit_mode else laid.can_undo(true)
	var redo_name := str(redo_stack.back().get("label", "")) if not redo_stack.is_empty() else ""
	_menu_item(pop, 0, "Undo" + (" " + undo_name if undo_name != "" else ""), "undo")
	_menu_item(pop, 1, "Redo" + (" " + redo_name if redo_name != "" else ""), "redo")
	pop.set_item_disabled(pop.get_item_index(0), not can_undo)
	pop.set_item_disabled(pop.get_item_index(1), not can_redo)
	for id in [0, 1]:
		pop.set_item_tooltip(pop.get_item_index(id), EDIT_ITEMS[id][3] if edit_mode else "In Play mode only for items lying in the scene")
	pop.set_item_disabled(pop.get_item_index(13), enemies.is_empty())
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
			builder.paste_at(focus, camera.unproject_position(focus))  # a menu paste goes to the middle of the view (Inkscape, GIMP)
			undo_commit()
		4:
			if edit_mode:
				undo_mark("Duplicate")
				builder.duplicate_selection(_screen_down_right())
				undo_commit()
			else:
				_on_duplicate()
		5:
			if not laid.picked.is_empty():
				laid.delete()
			elif edit_mode and (not builder.sel.is_empty() or (selection.is_empty() and picked_players.is_empty())):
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
		12:
			laid.clear()
			builder.clear_selection()
			_set_selection([])
		13:
			_on_remove_all()
		9:
			open_settings.call()


# View menu, just before it opens: the dock ticks show the current state.
func _view_states() -> void:
	var pop := view_menu.get_popup()
	pop.set_item_checked(pop.get_item_index(1), bool(panels.dock_on["top"]))
	pop.set_item_checked(pop.get_item_index(2), bool(panels.dock_on["bottom"]))
	for i in DmFrame.SWITCHES.size():
		var at := pop.get_item_index(VIEW_SWITCH_ID + i)
		pop.set_item_checked(at, (get(DmFrame.SWITCHES[i]) as Button).button_pressed)
		pop.set_item_disabled(at, not (get(DmFrame.SWITCHES[i]) as Button).visible)


# The bottom line's switches as tick items: a menu item presses the switch itself.
func _add_view_switches() -> void:
	var pop := view_menu.get_popup()
	pop.add_separator()
	for i in DmFrame.SWITCHES.size():
		var b: Button = get(DmFrame.SWITCHES[i])
		pop.add_check_item(b.text, VIEW_SWITCH_ID + i)
		pop.set_item_tooltip(pop.item_count - 1, b.tooltip_text)


func _on_view_menu(id: int) -> void:
	if id >= VIEW_SWITCH_ID:
		var b: Button = get(DmFrame.SWITCHES[id - VIEW_SWITCH_ID])
		b.button_pressed = not b.button_pressed
		return
	match id:
		1:
			panels.set_dock_enabled("top", not bool(panels.dock_on["top"]))
		2:
			panels.set_dock_enabled("bottom", not bool(panels.dock_on["bottom"]))
		3:
			panels.reset_layout()
		6:
			panels.open_all(true)
		7:
			panels.open_all(false)
		8:
			_find_players()
		9:
			_show_built()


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


# Which scene the players see. Amber, with buttons, when it is another one.
func _update_chip() -> void:
	if chip_label == null:
		return
	var state := "%s|%s|%s" % [loaded_scene, shown_scene, where_list]
	if state == chip_state:
		return
	chip_state = state
	var groups := _groups()
	var same := players_on(loaded_scene)
	var called := func(n: String) -> String: return "this scene" if n == loaded_scene else n
	if groups.size() > 1:
		chip_label.text = "Players are on: " + ", ".join(PackedStringArray(groups.keys().map(func(n): return "%s (%d)" % [called.call(n), groups[n].size()])))
	else:
		chip_label.text = "Players are on: " + (called.call(shown_scene) if shown_scene != "" else "no scene yet")
	var tip := "Who is where. Click: send some of them to the scene you are viewing; the others stay where they are."
	for n in groups:
		tip += "\n%s: %s" % [n, ", ".join(PackedStringArray(groups[n].map(_player_text)))]
	chip_label.text += "  ▾"
	chip_label.tooltip_text = tip + "\nAmber: nobody is in the scene you are viewing."
	if chip_label.get_popup().visible:
		_fill_groups()
	if same:
		chip_label.remove_theme_color_override("font_color")
	else:
		chip_label.add_theme_color_override("font_color", CHIP_AMBER)
	chip_show.visible = not same or groups.size() > 1
	chip_show.text = "Show %s to players" % (loaded_scene if loaded_scene != "" else "this scene")
	chip_go.visible = not same and shown_scene != ""


# The scenes with players in them -> their entries in where_list, the scene shown to all first.
func _groups() -> Dictionary:
	var out := {}
	for e in where_list:
		if str(e["scene"]) == shown_scene and not e.get("extra", false):
			out.get_or_add(shown_scene, []).append(e)
	for e in where_list:
		if str(e["scene"]) != shown_scene and not e.get("extra", false):
			out.get_or_add(str(e["scene"]), []).append(e)
	return out


# Whether players are in that scene (or come there when they join).
func players_on(n: String) -> bool:
	return n != "" and (n == shown_scene or where_list.any(func(e): return str(e["scene"]) == n))


# "Greta (Ann)": the character and who plays it.
func _player_text(e: Dictionary) -> String:
	var who := str(e.get("player", ""))
	return str(e["name"]) + (" (%s)" % who if who != "" and who != str(e["name"]) else "") + (", disconnected" if e.get("away", false) else "")


# The menu of "Players are on": everybody under their scene, to be ticked and sent.
func _fill_groups() -> void:
	var pop := chip_label.get_popup()
	pop.clear()
	var groups := _groups()
	var n := 0
	if groups.is_empty():
		pop.add_item("No players in the game yet", 1)
		pop.set_item_disabled(0, true)
		return
	for scene in groups:
		pop.add_separator(scene + (" (this scene)" if scene == loaded_scene else ""))
		for e in groups[scene]:
			pop.add_check_item(_player_text(e), 1000 + where_list.find(e))
			pop.set_item_checked(-1, chip_ticked.has(str(e["userId"])))
			pop.set_item_tooltip(-1, "Tick whoever is to go to the scene you are viewing.")
			n += int(chip_ticked.has(str(e["userId"])) and scene != loaded_scene)
		if scene != loaded_scene and not (scene == shown_scene and chip_go.visible):  # (that is "Go to players")
			pop.add_item("Open %s" % scene, 100 + groups.keys().find(scene))
			pop.set_item_tooltip(-1, "Look at that scene yourself; nobody moves.")
	pop.add_separator()
	pop.add_item("Send the ticked to %s" % (loaded_scene if loaded_scene != "" else "this scene"), 2)
	pop.set_item_disabled(-1, n == 0)
	pop.set_item_tooltip(-1, "They go to the scene you are viewing, with their creatures and further characters. Everybody else stays, and sees and hears nothing of it.")


func _on_groups(id: int) -> void:
	if id >= 1000 and id - 1000 < where_list.size():
		var user := str(where_list[id - 1000]["userId"])
		if not chip_ticked.erase(user):
			chip_ticked[user] = true
		_fill_groups()
	elif id == 2:
		var who := chip_ticked.keys()
		chip_ticked = {}
		var all := where_list.filter(func(e): return not e.get("extra", false)).all(func(e): return str(e["userId"]) in who or str(e["scene"]) == loaded_scene)
		_on_show_to_players([] if all else who)
	elif id >= 100:
		_open_scene_of(str(_groups().keys()[id - 100]))


# The rules bot is to bring the players in show_who (none = all) to scene n.
func _send_show(n: String) -> void:
	send.call({"type": "scene-show", "name": n}.merged({} if show_who.is_empty() else {"who": show_who}))


# Opens the scene the players are on (Save / Don't save / Cancel first).
func _go_to_shown() -> void:
	_open_scene_of(shown_scene)


# The scene we view, anew, for us and for everybody in it; the rules bot tells the players.
func _reload_scene() -> void:
	if loaded_scene == "":
		_status("This scene has no name yet: File > Save as... first.")
		return
	ask_save(func():
		_status("Loading '" + loaded_scene + "' anew ...")
		send.call({"type": "scene-reload", "name": loaded_scene})
		reload_keep = {"name": loaded_scene, "undo": undo_stack.duplicate(), "redo": redo_stack.duplicate(), "state": _snapshot(), "level": view.edit_level, "focus": focus}
		open_scene.call(loaded_scene))


func _open_scene_of(n: String) -> void:
	if n == "":
		return
	ask_save(func():
		_status("Loading '" + n + "' ...")
		open_scene.call(n))


# This is the saved state: as it was sent to the rules bot, or (null) as it is now.
func _mark_saved(state = null) -> void:
	saved_state = _snapshot() if state == null else state
	unsaved = false
	live_base = ""  # another scene, or another name: the first change sends all of it
	live_id = ""
	live_unstored = ""
	_update_title()
	if turn_rules != null:
		turn_rules.refresh()


# Compares the scene with the saved state. While the GM plays a character the
# view shows the players' scene, so the last answer is kept.
func _check_unsaved() -> void:
	if not active:
		return
	now_state = _snapshot()
	if undo_pending == null and undo_last != null and _same_state(now_state, undo_last):
		changed_controls.clear()  # those controls changed nothing in the scene (brush size...): they name no step
	var now := not _same_state(now_state, saved_state)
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
	var now := now_state
	if _model_first(now["scene"], _live_push):
		return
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
				var part: Dictionary = SceneView.Terrain.difference(a[k], b[k]) if k == "terrain" \
						else SceneView.Carved.difference(a[k], b[k]) if k == "rock" else {}
				out[k] = part if not part.is_empty() else {"set": b[k]}
		else:
			var x: Array = a[k]
			var y: Array = b[k]
			var two := SceneView.middle(x, y)
			var at: int = two[0]
			var end: int = two[1]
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
	if bool(msg.get("replaced", false)):
		reopen()
		return
	if bool(msg.get("resend", false)):
		live_base = ""
		_live_push()
		return
	live_base = id
	live_data = live_sent
	saved_state = live_sent
	live_unstored = id
	if msg.get("errors") is Array:
		trig_result.text = "\n".join(PackedStringArray(msg["errors"]))  # triggers that won't run until fixed
	_check_unsaved()
	_live_push()


# The scene we have open was imported anew (rules-bot/import): the new one takes the place of our copy.
func reopen() -> void:
	if save_pending != "":
		return  # a Save as is on its way: what the GM saves wins
	scene_uploader.cancel_all()
	live_id = ""
	live_base = ""
	live_unstored = ""
	_mark_saved()  # nothing of the old one goes out any more
	open_scene.call(loaded_scene)


# A change couldn't be saved: the whole scene goes again in a few seconds.
func _live_failed(why: String) -> void:
	live_id = ""
	live_base = ""
	live_unstored = ""
	saved_state = {}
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


# The connection was lost and is back: what was on its way goes again.
func reconnected() -> void:
	scene_uploader.cancel_all()
	uploader.restart()
	if save_pending != "":
		if names_known:
			save_upload_id = scene_uploader.save(save_pending, JSON.stringify(save_pending_state))
	elif live_id != "" or live_unstored != "":
		live_id = ""
		live_base = ""  # all of it
		live_unstored = ""
		saved_state = {}
		unsaved = true
		_update_title()
	live_after = 0
	if show_pending != "":
		show_wait = SHOW_WAIT
		_send_show(show_pending)
	for what in ["scene-list", "enemy-types", "texture-list", "music-list"]:
		send.call({"type": what})


# What was saved before there was a rules bot goes to Foundry now that we know the scenes
# there: one with that name asks first, as Save as does.
func _save_waited() -> void:
	if save_pending == "":
		return
	if not scene_names.has(save_pending):
		save_upload_id = scene_uploader.save(save_pending, JSON.stringify(save_pending_state))
		return
	var n := save_pending
	save_pending = ""
	save_upload_id = ""
	save_new = false
	save_then_show = show_after_save
	show_after_save = false
	_status("'%s' isn't saved yet: Foundry already has a scene of that name." % n)
	_ask_replace(n)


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
		open_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		open_list.item_activated.connect(func(_i): open_dialog.hide(); _on_open_confirmed())  # double-click opens
		box.add_child(open_list)
		var row := HBoxContainer.new()
		box.add_child(row)
		_button(row, "Rename...", _on_open_rename).tooltip_text = "Give the picked scene another name. All that belongs to it stays with it, also while players are in it."
		_button(row, "Delete...", _on_open_delete).tooltip_text = "Delete the picked scene and its triggers (asks first). The scene shown to players can't be deleted."
		open_note = _label(box, "")
		open_dialog.confirmed.connect(_on_open_confirmed)
		ui.add_child(open_dialog)
	open_search.text = ""
	_fill_open_list()
	send.call({"type": "scene-list"})  # fresh names; the list refills when they arrive
	GameWindow.popup_kept(open_dialog, "gm.open", open_dialog.get_contents_minimum_size())


func _fill_open_list() -> void:
	var picked := _picked_scene()
	open_list.clear()
	var f := open_search.text.strip_edges().to_lower()
	for n in scene_names:
		if f != "" and not str(n).to_lower().contains(f):
			continue
		var i := open_list.add_item(str(n) + ("   (players are here)" if players_on(str(n)) else ""))
		open_list.set_item_metadata(i, n)
		if str(n) == picked:
			open_list.select(i)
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


func _on_open_rename() -> void:
	var n := _picked_scene()
	if n == "":
		open_note.text = "Pick the scene to rename first."
		return
	_ask_rename(n)


func _on_open_delete() -> void:
	var n := _picked_scene()
	if n == "":
		open_note.text = "Pick the scene to delete first."
		return
	if players_on(n):
		open_note.text = "Players are in that scene. Show them another scene before deleting it."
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
	save_dialog.title = "New scene" if save_new else "Save as"
	save_dialog.ok_button_text = "Create" if save_new else "Save"
	save_edit.text = "" if save_new else loaded_scene
	save_dialog.popup_centered()


func _ask_replace(n: String) -> void:
	if replace_dialog == null:
		replace_dialog = ConfirmationDialog.new()
		replace_dialog.title = "Save as"
		replace_dialog.ok_button_text = "Replace"
		replace_dialog.confirmed.connect(func(): _save_as_named(str(replace_dialog.get_meta("scene"))))
		replace_dialog.canceled.connect(func(): after_save = Callable())
		ui.add_child(replace_dialog)
	replace_dialog.set_meta("scene", n)
	replace_dialog.dialog_text = "'%s' already exists. Do you want to replace it?" % n
	replace_dialog.popup_centered()


# A name as the rules bot stores it (bot.js sceneFileName), so "my inn" asks before replacing "my-inn".
func _file_name(text: String) -> String:
	return RegEx.create_from_string("[^A-Za-z0-9_-]").sub("-".join(text.strip_edges().split(" ", false)), "", true).left(120)


# Asks for another name for the saved scene n; the rules bot renames it, with all that belongs to it.
func _ask_rename(n: String) -> void:
	if rename_dialog == null:
		rename_dialog = ConfirmationDialog.new()
		rename_dialog.title = "Rename scene"
		rename_dialog.ok_button_text = "Rename"
		rename_dialog.dialog_hide_on_ok = false  # it stays open while the name can't be used
		var box := VBoxContainer.new()
		rename_dialog.add_child(box)
		_label(box, "New name")
		rename_edit = LineEdit.new()
		rename_edit.placeholder_text = "e.g. tavern"
		rename_edit.tooltip_text = "Letters a to z, numbers, - and _. Spaces become -."
		rename_edit.custom_minimum_size = Vector2(320, 0)
		rename_edit.text_changed.connect(func(_t): rename_note.text = "")
		box.add_child(rename_edit)
		rename_note = _label(box, "")
		rename_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rename_dialog.register_text_enter(rename_edit)
		rename_dialog.confirmed.connect(_on_rename_confirmed)
	var over: Node = open_dialog if open_dialog != null and open_dialog.visible else ui
	if rename_dialog.get_parent() != over:
		if rename_dialog.get_parent() != null:
			rename_dialog.get_parent().remove_child(rename_dialog)
		over.add_child(rename_dialog)
	rename_dialog.set_meta("scene", n)
	rename_edit.text = n
	rename_note.text = ""
	rename_dialog.popup_centered()
	rename_edit.grab_focus()
	rename_edit.select_all()


func _on_rename_confirmed() -> void:
	var was := str(rename_dialog.get_meta("scene"))
	var n := _file_name(rename_edit.text)
	if n == "":
		rename_note.text = "Type a name made of the letters a to z, numbers, - and _."
		return
	for other in scene_names:
		if str(other) != was and str(other).to_lower() == n.to_lower():
			rename_note.text = "There is a scene '%s' already." % other
			return
	rename_dialog.hide()
	if n == was:
		return
	_status("Renaming '%s' to '%s' ..." % [was, n])
	send.call({"type": "scene-rename", "name": was, "to_name": n})


# File > Rename...: the scene that is open.
func _on_rename() -> void:
	get_viewport().gui_release_focus()
	if loaded_scene == "":
		_on_save_as()  # it has no name yet
		return
	ask_save(func(): _ask_rename(loaded_scene))


# A saved scene has another name now, for everybody. Nothing else about it has changed.
func scene_renamed(was: String, now: String) -> void:
	if loaded_scene == was:
		loaded_scene = now
	if shown_scene == was:
		shown_scene = now
	if save_source == was:
		save_source = now
	if str(reload_keep.get("name", "")) == was:
		reload_keep["name"] = now
	for e in where_list:
		if str(e.get("scene", "")) == was:
			e["scene"] = now
	scene_names = scene_names.map(func(n): return now if str(n) == was else n)
	if open_dialog != null and open_dialog.visible:
		_fill_open_list()
	scene_uploader.renamed(was, now)
	if fill != null:
		fill.renamed(was, now)
	travel_ui.renamed(was, now)
	behave.renamed(was, now)
	for j in joins:
		if str(j.get("from", "")) == was:
			j["from"] = now
	mixer.sync_scene()
	_update_title()
	_status("Scene '%s' is now called '%s'." % [was, now])


func _on_save_as_confirmed() -> void:
	var typed := "-".join(save_edit.text.strip_edges().split(" ", false))
	var n := _file_name(save_edit.text)
	name_note = "" if n == typed else "  Its name is '%s': scene names have only the letters a to z, numbers, - and _." % n
	if n == "":
		_status("Type a name for the scene (File > Save as...)." if typed == "" else "Scene names have only the letters a to z, numbers, - and _. Type another one.")
		after_save = Callable()
		return
	if (save_new or n != loaded_scene) and scene_names.has(n):
		_ask_replace(n)
		return
	_save_as_named(n)


func _save_as_named(n: String) -> void:
	if save_new:
		save_new = false
		_new_scene()
	_save_named(n, save_then_show)


func _use_tool(id: String) -> void:
	tool = id
	if edit_mode:
		build_tool = id
		if not id in ["select", "measure", "paint", "smooth", "join"]:
			build_item = id
	if builder != null:
		builder.cancel()
	if tool_buttons.has(id):
		tool_buttons[id].button_pressed = true
	painting = 0
	effect_placed = false
	stop_picking()
	match id:
		"paint":
			library.set_current(paint_look.id, "texture")
		"stickers":
			library.set_current(stickers_ui.picture, "texture")
		"objects":
			library.set_current(prop_kind, "object")
		"pictures":
			library.set_current(pictures_ui.picture, "texture")
	_show_tool_parts()
	_update_preview(get_viewport().get_mouse_position())


# Tool settings shows the settings of the tool in use, and nothing else
# (dm_builder.gd _show_parts does the same for the structure tools).
func _show_tool_parts() -> void:
	var now := tool if edit_mode else "play:" + gm_tool
	for id in tool_parts:
		(tool_parts[id] as Control).visible = id == now
	level_row.visible = (tool in ["objects", "pictures", "effect", "light", "sound", "trigger", "checkpoint", "spawn"]) if edit_mode else (gm_tool in ["place", "item"])
	if not edit_mode:
		brush_row.visible = false
	var b: Button = (tool_buttons.get(tool) if edit_mode else gm_tool_buttons.get(gm_tool))
	panels.set_heading("dm.tool", "Tool: " + (b.text if b != null else "Add a scene" if tool == "join" else tool))
	tool_help.text = builder.help_text(tool) if edit_mode else {
		"select": "Click anything: what it is and what you can do with it shows in Selection. Characters and creatures: Shift+click adds, drag on the ground: a box. Right click the ground: whoever is picked walks there. Right click a player with creatures picked: they go there and attack. Drag a creature, player or laid item: put it somewhere, through walls too. A picked item has arrows and rings to move and turn it precisely. What you can do with it is in Selection.",
		"measure": Pointer.HELP,
		"place": InputActions.fmt("Pick a creature in the Library, then click where it goes. {rotate}: turn it. {cancel}: back to Select."),
		"item": InputActions.fmt("Pick an item in the Library, then click where it lies. Players take it with {use}. {cancel}: back to Select."),
	}.get(gm_tool, "")


# The windows of the mode in use can be opened; the others can't.
func _tool_panels() -> void:
	panels.set_mode("scene" if edit_mode else "play")
	var here: Array = DmFrame.WINDOWS["scene" if edit_mode else "play"].map(func(w): return w[0])
	for m in DmFrame.WINDOWS:
		for w in DmFrame.WINDOWS[m]:
			panels.set_wanted(w[0], w[0] in here)
	for on in [true, false]:
		if library_parts.has(on):
			(library_parts[on] as Control).visible = on == edit_mode
	builder.sync_weather()


func _set_edit_mode(on: bool) -> void:
	edit_mode = on
	view.hide_hanging = not on
	view._show_hanging()
	painting = 0
	orbit_button = 0
	if mode_buttons.has(on):
		mode_buttons[on].button_pressed = true
	if keys_label != null:
		keys_label.text = InputActions.help_text("gm_scene" if on else "gm_play")  # from the action registry (F1 shows the same)
	_tool_panels()
	if on:
		_use_tool(build_tool)  # tools come back as they were
	else:
		_use_tool("gm")
		_use_gm_tool("select")
	if on and active:
		send.call({"type": "scene-list"})  # keep the lists fresh (replaces the Refresh buttons)
		send.call({"type": "texture-list"})
	if not on:
		preview.visible = false
	if npc_dialog != null:
		npc_dialog.armed = {}
	prop_drag = -1
	dragging = false
	_show_drag(null)
	box_start = null
	target_mode = false
	_stop_aiming()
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
	for r in list:
		if not r is Dictionary or not r.get("settings") is Dictionary or str(r.get("name", "")) == "":
			continue
		var opts := DmGenerator.Gen.clean(r["settings"])
		var sd = r["settings"].get("seed")
		opts["seed"] = int(sd) if sd is float or sd is int else randi() % 100000
		var data: Dictionary = DmGenerator.Gen.generate(opts)["scene"]
		SceneView.Footing.mark_new(data)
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


# The scene's 3D model goes to Foundry before the scene does, or players would look for it in vain.
# True: it isn't there yet; `then` is called once it is. If it can't be stored, the scene is saved without
# it and the GM is told; every new save tries again.
func _model_first(scene: Dictionary, then: Callable) -> bool:
	var id := SceneView.SceneModel.file_of(scene)
	var models = Avatar.Parts.CustomModels.instance
	if id == "" or models == null or models.saved_on_server.has(id) or Time.get_ticks_msec() < int(model_failed.get(id, 0)) \
			or not FileAccess.file_exists(models.CACHE_DIR.path_join(id + ".glb")):
		return false
	if not model_waits.has(id):
		model_waits[id] = []
		var go := func():
			var waiting: Array = model_waits.get(id, [])
			model_waits.erase(id)
			for f in waiting:
				f.call()
		models.upload(id, go, func(why: String):
			model_failed[id] = Time.get_ticks_msec() + 60000
			_fail_text("3D model", "The scene's 3D model couldn't be stored in Foundry, so players don't see it yet. %s\nEverything else is saved. The next change tries again." % why)
			go.call())
	if model_waits[id].is_empty() or then.get_method() != "_live_push":
		model_waits[id] = [then]  # (it sends the scene as it is then; Save as goes first)
	return true


func _fail_text(title: String, text: String) -> void:
	_status(text.replace("\n", " "))
	if note_dialog == null:
		note_dialog = AcceptDialog.new()
		note_dialog.dialog_autowrap = true
		ui.add_child(note_dialog)
	note_dialog.title = title
	note_dialog.dialog_text = text
	note_dialog.popup_centered(Vector2i(460, 160))


# Ctrl+S: changes save by themselves; a scene without a name asks for one.
func _on_save() -> void:
	if loaded_scene == "":
		_on_save_as()
		return
	ask_save(func(): _status("Everything is saved%s (changes save by themselves)." % (", and the players here have it" if players_on(loaded_scene) else "")))


# Sends the scene to the rules bot under name n, in pieces (scene_upload.gd): one
# message bigger than 64 KB never left this computer. then_show: show it to the
# players once the bot confirms the save ("scene-saved").
func _save_named(n: String, then_show := false) -> void:
	var here := opened
	await standing()  # (not half a scene)
	if opened != here:  # what is in the view now isn't what was to be saved
		name_note = ""
		after_save = Callable()
		_status("'%s' wasn't saved: another scene was opened before it was finished." % n)
		return
	var data := view.to_data()
	if _model_first(data, _save_named.bind(n, then_show)):
		return
	save_pending = n
	save_source = loaded_scene
	save_pending_state = {"scene": data, "logic": _logic_data()}  # the same form as _snapshot()
	save_retry = [n, then_show]
	show_after_save = then_show
	save_note = name_note
	name_note = ""
	save_upload_id = scene_uploader.save(n, JSON.stringify(save_pending_state))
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
func _on_show_to_players(who: Array = []) -> void:
	show_who = who
	if loaded_scene == "":
		_on_save_as(true)
		return
	var n := loaded_scene
	save_retry = [n, true]
	ask_save(func():
		show_pending = n
		show_wait = SHOW_WAIT
		_status(("Showing '%s' to the players ..." if show_who.is_empty() else "Sending them to '%s' ...") % n)
		_send_show(n))


# File > New: asks Save / Don't save / Cancel first when there are unsaved changes.
func _on_new() -> void:
	ask_save(func(): _on_save_as(false, true))


func _new_scene() -> void:
	builder.clear_selection()
	view.clear()
	builder.level_spin.value = 0.0
	look_at_built()
	view.set_sky({})
	view.door_open.clear()
	view.set_weather_over(null)
	builder.sync_sky()
	fx_panel.sync()
	mixer.sync_scene()
	trig_ran = {}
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
		if tool == "select" and event.is_action_pressed("cancel") and not inspect_attach.is_empty():
			inspect_attach = {}
			return true
		if tool == "select" and event.is_action_pressed("cancel") and builder.sel.is_empty() \
				and (not selection.is_empty() or selected_player != ""):
			_set_selection([])
			return true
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
		var sky: bool = p == null  # above the horizon: things there can be selected, not dragged
		if sky:
			if tool != "select":
				return true
			p = focus
		if event.pressed:
			if tool == "select" and not inspect_attach.is_empty():
				if event.button_index == MOUSE_BUTTON_RIGHT:
					inspect_attach = {}
				else:
					_inspect_attach_at()
				return true
			if tool == "select" and _pick_character(event):
				return true
			undo_mark(_edit_label(event.button_index == MOUSE_BUTTON_RIGHT))
			builder.press(tool, p, event.button_index == MOUSE_BUTTON_RIGHT)
			if sky:
				builder.moving = false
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
	var n := maxi(1, roundi(brush_spin.value)) if brush_spin != null else 1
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


# Where the mouse ray meets the terrain.
func _terrain_point(screen: Vector2):
	var t = view.terrain
	return _ray_down(screen, t.height_at, t.bottom, t.top)


# Objects and ground: where the mouse ray first meets what stands on the build level. On
# the ground storey that is the terrain, or a building's floor standing on it
# (terrain_y, the same rule add_prop uses); higher up, the build level's plane.
func _surface_point(screen: Vector2, seen := false):
	var eye := camera.global_position
	# Below the ground its level's plane counts too when the ground isn't in between: hidden, or one looks from under it.
	var under: bool = view.edit_level < -0.01 and (not view._shown(minf(view.terrain.bottom, 0.0)) or eye.y < view.terrain.height_at(eye.x, eye.z))
	if absf(view.edit_level) > 0.01 and not seen or under:
		return _ground_point(screen)
	var low: float = view.terrain.bottom
	var high: float = view.terrain.top
	for sh in view._terrain_shapes():
		low = minf(low, sh["y"])
		high = maxf(high, sh["y"])
	if not view.hollow.is_empty():
		high += SceneView.Carved.LOW  # (rock.low: the cave floors of the ground storey)
	return _ray_down(screen, func(x: float, z: float) -> float: return view.terrain_y(Vector2(x, z)), low, high)


# The floor or ground an object placed there is over; looking up, the spot on the ceiling or wall
# that is seen, or null over nothing.
func _object_point(screen: Vector2):
	if on_level:
		return _surface_point(screen)
	var sp = _cave_point(screen)
	if sp == null:
		sp = _surface_point(screen)
	if sp == null:
		sp = view.surface_hit(camera.project_ray_origin(screen), camera.project_ray_normal(screen)).get("position")
	return sp


# The floor of a carved cave that is seen under the mouse, or null: at any height, whatever the build level.
func _cave_point(screen: Vector2):
	if view.hollow.is_empty():
		return null
	var on = _floor_point(screen, true)
	return on if on != null and absf(view.hollow.near(Vector2(on.x, on.z), on.y, 0.3) - on.y) < 0.05 else null


# Where what is placed by a click goes that has a height of its own: the floor that is seen there.
func _place_point(screen: Vector2):
	if on_level:
		return _surface_point(screen)
	var cave = _cave_point(screen)
	return cave if cave != null else _floor_point(screen)


# The height kept with a trigger's square beside a spot on a floor: only in carved caves, where passages
# lie over each other; elsewhere a zone counts at every height (true).
# On the build level (on_level) every square keeps that height: the zone counts on that storey only.
func _square_height(c: Vector2i, on: Vector3) -> Variant:
	if on_level and tool != "hard":
		return snappedf(view.terrain_y(Vector2(c)) if absf(view.edit_level) <= 0.01 else view.edit_level, 0.01)
	if view.hollow.is_empty() or view.hollow.near(Vector2(on.x, on.z), on.y, 0.3) == -INF:
		return true
	var y := view.hollow.near(Vector2(c), on.y, 1.0)
	return snappedf(y if y > -INF else on.y, 0.01)


# Whether a zone has a bottom and a top (lo, hi) set by the GM.
static func zone_span(t: Dictionary) -> bool:
	return float(t.get("hi", 0.0)) > float(t.get("lo", 0.0))


# How high a zone's square lies: `key` of triggers[..]["cells"].
func zone_height(t: Dictionary, key: String) -> float:
	var y = t["cells"].get(key)
	if y is float:
		return y
	if zone_span(t):
		return float(t.get("lo", 0.0))
	return float(t["y"]) if t.has("y") else view.terrain_y(Vector2(int(key.get_slice(",", 0)), int(key.get_slice(",", 1))))


# How high a checkpoint's mark lies (older ones on hills were kept at 0).
func checkpoint_height(c: Dictionary) -> float:
	return float(c["y"]) if absf(float(c["y"])) > 0.01 else view.terrain_y(Vector2(c["x"], c["z"]))


# Does something as if the build level were that of the cave floor under the mouse.
func _on_cave_level(screen: Vector2, act: Callable) -> Variant:
	if on_level:
		return act.call()
	var was := view.edit_level
	var on = _cave_point(screen)
	if on != null and (on.y < was - 0.05 or on.y > was + SceneView.Carved.STOREY):
		var lv: float = view.hollow.levels().filter(func(y): return y <= on.y + 0.05).reduce(maxf, 0.0)
		view.edit_level = maxf(lv, on.y - SceneView.Carved.STOREY)
	var out = act.call()
	view.edit_level = was
	return out


# Where the mouse ray meets a surface that lies between heights low and high.
func _ray_down(screen: Vector2, height: Callable, low: float, high: float):
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	if high - low < 0.0001:
		return Plane(Vector3.UP, low).intersects_ray(from, dir)
	var far := 0.0
	if from.y > high:
		if dir.y >= 0.0:
			return null
		far = (high - from.y) / dir.y
	var prev := from + dir * far
	for i in 4000:
		far += maxf(0.25, far * 0.004)  # (what is far away shows small)
		var q := from + dir * far
		if q.y <= float(height.call(q.x, q.z)):
			for k in 12:
				var m := (prev + q) / 2.0
				if m.y <= float(height.call(m.x, m.z)):
					q = m
				else:
					prev = m
			return q
		if dir.y >= 0.0 and q.y > high:
			return null
		prev = q
	return null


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
	if p != null:
		ground_tools.shape(_flat(p), painting == 2, delta)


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
	if tool in ["terrain", "carve"]:
		return  # in _process while the button is held (_terrain_stroke, dm_carve.gd)
	if tool == "stickers":
		if not effect_placed:
			effect_placed = true  # one per click
			stickers_ui.click(screen, erase)
		return
	if tool == "paint":
		_paint(screen, _surface_point(screen), erase)  # the ground itself, also on hills; null = looking up at a ceiling
		return
	if tool in PLACING:
		_on_cave_level(screen, func():
			var sp = _object_point(screen)
			if sp != null:
				_object_click(sp, erase, screen))
		return
	var p = _effect_point(screen) if tool == "effect" else _place_point(screen) if tool in ["trigger", "spawn", "checkpoint", "light", "sound"] else _ground_point(screen)
	if p == null:
		return
	if tool == "floor":
		_floor_at(screen, erase)
		return
	if tool == "smooth":
		smoother.click(screen, erase)
		return
	var c := _cell_of(p)
	var e := _edge_of(p)
	if tool == "trigger":
		for bc in _brush_cells(c):
			_paint_zone(bc, not erase, _square_height(bc, p))
		return
	if tool == "hard":
		var on = _cave_point(screen)
		if on == null:
			on = _surface_point(screen)  # hills too
		if on != null and _brush_cells(_cell_of(on)).filter(func(bc): return hard_ui.paint(bc, not erase, _square_height(bc, on))).size() > 0:
			hard_ui.refresh()
			_redraw_logic()
		return
	if tool == "spawn":
		view.spawn = null if erase else Vector3(snappedf(p.x, 0.05), snappedf(p.y, 0.01), snappedf(p.z, 0.05))
		_redraw_logic()
		_status("Spawn point removed." if erase else "Spawn point set. Save the scene to keep it.")
		return
	if tool == "checkpoint":
		if not checkpoint_placed:
			checkpoint_placed = true
			_place_checkpoint(c, not erase, p.y)
		return
	if tool == "light" or tool == "sound":
		if not effect_placed:
			effect_placed = true  # one per click
			_status(fx_panel.place(p, tool, erase))
		elif not erase:
			var on = fx_panel.level_point(camera.project_ray_origin(screen), camera.project_ray_normal(screen), tool)
			if on != null:
				fx_panel.drag(_flat(on), tool)
		return
	if erase:
		# Right-drag erases what the tool places; otherwise it takes an effect
		# first, then an object, the wall on the nearest edge, the roof or the floor.
		if tool == "effect":
			var kind: String = Effects.SCENE_EFFECTS[maxi(effect_list.selected, 0)]
			for key in view.effects_at(c.x, c.y):
				var e2: Dictionary = view.effects[key]
				if e2["kind"] == kind and absf((e2["node"] as Node3D).position.y - p.y) < 1.0 or e2["kind"] == kind and e2["y"] == 0.0 and _effect_height(c, p) == 0.0:
					view.remove_effect(c.x, c.y, kind, e2["y"])
		elif not _erase_top_effect(c) and not view.remove_prop(view.prop_at(p)) \
				and not view.remove_wall(e["x"], e["z"], e["axis"]) and not view.remove_roof(c.x, c.y):
			for bc in _brush_cells(c):
				view.remove_roof(bc.x, bc.y)
	elif tool == "effect":
		if not effect_placed:
			effect_placed = true
			view.add_effect(c.x, c.y, Effects.SCENE_EFFECTS[maxi(effect_list.selected, 0)], effect_rot, 0, _effect_height(c, p))


# The Floor tool: the brush, or once per click a walled area or the start of a box.
func _floor_at(screen: Vector2, right: bool) -> void:
	var p = _surface_point(screen)
	if p == null or (_floor_mode() > 0 and effect_placed):
		return
	effect_placed = true
	match _floor_mode():
		0:
			ground_tools.stroke(_flat(p), _floor_spec(right), view.edit_level)
		1:
			ground_tools.fill(_flat(p), _floor_spec(right), view.edit_level)
		2:
			box_from = p


# What the Floor tool lays (null = it erases).
func _floor_spec(right: bool):
	return null if ground_tools.erases(right) else _new_spec("floor")


func _update_preview(screen: Vector2) -> void:
	if prop_preview != null:
		prop_preview.visible = false
	if ceil_lines != null:
		ceil_lines.visible = false
	if not active or not edit_mode or tool in ["paint", "smooth", "light", "sound", "select", "measure", "terrain", "carve", "stickers", "trigger", "hard", "checkpoint", "spawn", "join"] or tool in DmBuilder.TOOLS:
		preview.visible = false
		return
	var p = _effect_point(screen) if tool == "effect" else _ground_point(screen)
	if p == null and not tool in PLACING:
		preview.visible = false
		return
	if tool == "floor":
		preview.visible = false  # brush_marker.gd shows it
		if _floor_mode() == 2 and box_from != null:
			p = _surface_point(screen)
			if p != null:
				_show_box(_flat(box_from), _flat(p))
		return
	if tool in PLACING:
		preview.visible = false
		if prop_drag < 0 and _prop_kind() != "" and not (tool == "objects" and scatter_check.button_pressed):  # scattering: brush_marker.gd shows the area
			# (drawn at that level too: a place without a height of its own counts from it)
			_on_cave_level(screen, func():
				var pl := _placement(screen)
				if not pl.is_empty():
					_show_prop_preview(pl)
					_show_ceiling(pl.get("ceil")))
		return
	if tool == "effect":
		# A low bar on the square's back edge shows which way the effect faces
		# (a waterfall's water falls along that edge).
		var c := _cell_of(p)
		if effect_bar == null:
			effect_bar = BoxMesh.new()
			effect_bar.size = Vector3(0.9, 0.3, 0.15)
		preview.mesh = effect_bar
		preview.rotation.y = effect_rot
		preview.position = Vector3(c.x, p.y + 0.15, c.y) + Vector3(0, 0, -0.4).rotated(Vector3.UP, effect_rot)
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
	if active and not InputActions.is_typing(self) and _file_keys(event):
		get_viewport().set_input_as_handled()
		return
	if not active or not event.is_action_pressed("mode_switch"):
		return
	if InputActions.is_typing(self):
		return  # typing: Tab belongs to the text box
	get_viewport().gui_release_focus()
	_set_edit_mode(not edit_mode)
	get_viewport().set_input_as_handled()


# Whether the game should hold on to the mouse. Many Linux desktops (Cinnamon, XFCE)
# keep Alt + click for moving windows, so the game never got clicks with "no snapping"
# held. While a program holds the pointer (MOUSE_MODE_CONFINED), the desktop leaves
# the clicks to it. Not at once, or Alt+Tab couldn't open the desktop's window list.
const ALT_HOLD := 200  # ms

func holds_mouse() -> bool:
	var held := active and edit_mode and DisplayServer.get_name() == "X11" and Input.is_action_pressed("no_snap") \
			and (Input.is_key_pressed(KEY_ALT) or Input.is_key_pressed(KEY_META)) and not InputActions.modal_open
	if not held:
		alt_since = -1
		return false
	if alt_since < 0:
		alt_since = Time.get_ticks_msec()
	return Time.get_ticks_msec() - alt_since >= ALT_HOLD


# The typing guard (no GM hotkey while a text field has focus) is InputActions.is_typing().


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event.is_action_pressed("cancel") and view.load_stop.is_valid():
		view.load_stop.call()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT] \
			and get_viewport().gui_get_hovered_control() != null:
		get_viewport().set_input_as_handled()  # the wheel over a panel never zooms or turns the map
		return
	if event is InputEventMouseButton and event.pressed:
		get_viewport().gui_release_focus()  # clicking the map leaves the name box
		if event.button_index == MOUSE_BUTTON_LEFT:
			pick_from = event.position
			pick_was = _picked_key()
			pick_tool = (tool if edit_mode else gm_tool) == "select" and aiming.is_empty() and not target_mode and not area.active()
	if _orbit_input(event):
		get_viewport().set_input_as_handled()
		return
	if _camera_keys(event):
		get_viewport().set_input_as_handled()
		return
	if not InputActions.is_typing(self) and _file_keys(event):
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("cancel") and not InputActions.is_typing(self) and trade_window != null and trade_window.is_open():
		trade_window.close()
		get_viewport().set_input_as_handled()
		return
	if pointer.input(event) or (event.is_action_pressed("cancel") and not InputActions.is_typing(self) and pointer.cancel()):
		get_viewport().set_input_as_handled()
		return
	if edit_mode and _undo_input(event):
		get_viewport().set_input_as_handled()
		return
	if (tool if edit_mode else gm_tool) in ["select", "item"] and laid.input(event):
		get_viewport().set_input_as_handled()
		return
	if edit_mode and tool == "join" and join.input(event):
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
	elif event is InputEventMouseButton and event.pressed and edit_mode and event.shift_pressed \
			and (tool in ["objects", "pictures", "stickers"] or (tool == "select" and builder.only_stickers())) \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		# (macOS turns Shift+wheel into sideways scrolling)
		var grow := 1.1 if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT] else 1.0 / 1.1
		if tool == "stickers":
			stickers_ui.size_next(grow)
		elif tool == "select":
			undo_mark("Resize")
			builder.size_stickers(grow)
			undo_commit()
		else:
			_resize_object(grow)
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
	elif edit_mode and event.is_action_pressed("delete") and not InputActions.is_typing(self) and builder.sel.is_empty() \
			and (not selection.is_empty() or not picked_players.is_empty()):
		_on_delete()  # characters are picked, which Select picks in Scene mode too
		get_viewport().set_input_as_handled()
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
	elif edit_mode and event.is_action_pressed("cancel") and not InputActions.is_typing(self):
		# Esc, one step at a time: (a tool cancels its own action above) back to
		# Select, then Select deselects (above).
		if tool == "select":
			return
		if picking_mask() != null:
			stop_picking()
		else:
			_set_tool("select")
		get_viewport().set_input_as_handled()
	elif edit_mode and tool in ["objects", "pictures", "effect", "stickers"] and event.is_action_pressed("rotate") and not InputActions.is_typing(self):
		# R turns the next object or effect (Select turns the picked things above).
		# Shift+R (rotate_back) also matches rotate: it turns the other way.
		var step := -PI / 2.0 if event.is_action_pressed("rotate_back") else PI / 2.0
		if tool == "stickers":
			stickers_ui.turn_next(rad_to_deg(step))
			get_viewport().set_input_as_handled()
			return
		if tool in PLACING:
			_turn_object(-1 if step < 0.0 else 1)
			get_viewport().set_input_as_handled()
			return
		# Only the effect in hand turns, never one that is already in the scene.
		effect_rot = wrapf(effect_rot - step, -PI, PI)
		_update_preview(get_viewport().get_mouse_position())
		get_viewport().set_input_as_handled()
	elif not edit_mode and _gm_input(event):
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and edit_mode and event.button_index == MOUSE_BUTTON_LEFT and picking_mask() != null:
		if event.pressed:
			picking_mask().pick(_paint_target(event.position, _surface_point(event.position)).get("spec"))
	elif event is InputEventMouseButton and edit_mode:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				painting = 1 if event.button_index == MOUSE_BUTTON_LEFT else 2
				effect_placed = false
				checkpoint_placed = false
				ground_tools.press()
				carver.press()
				scatter.begin()
				undo_mark(_edit_label(painting == 2))
				smoother.rules(tool, _apply.bind(event.position, painting == 2))
			else:
				_end_drag(event.position)
	elif event is InputEventMouseMotion:
		_update_preview(event.position)
		if painting != 0 and edit_mode:
			# A button released over the panel never reaches us; check it's still held.
			var held := MOUSE_BUTTON_LEFT if painting == 1 else MOUSE_BUTTON_RIGHT
			if Input.is_mouse_button_pressed(held):
				smoother.rules(tool, _apply.bind(event.position, painting == 2))
			else:
				_end_drag(event.position)


func _process(delta: float) -> void:
	if not active:
		return
	_watch_pick()
	_inspect_refresh()
	_light_wait -= delta
	if _light_wait <= 0.0:
		_light_wait = 0.25  # lights and creatures move
		_show_light()
	if show_pending != "":
		show_wait -= delta
		if show_wait <= 0.0:
			var n := show_pending
			show_pending = ""
			_fail_dialog("Show failed", "Couldn't show scene '%s' to the players. The rules bot didn't answer; check that it is running and connected to Foundry." % n)
	dirty_timer -= delta
	if dirty_timer <= 0.0 and not (painting != 0 and tool in ["terrain", "carve", "floor", "paint", "smooth", "objects"]):  # (nothing is sent during a stroke)
		dirty_timer = DIRTY_CHECK
		_check_unsaved()
		_live_push()
		_sync_view_switches()
		_update_chip()  # shown_scene also arrives with the rules bot's positions
	if live_action.is_valid():
		live_left -= delta if model_waits.is_empty() else 0.0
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
		edit_look.call([id])
	if edit_mode and tool == "terrain" and painting != 0:
		_terrain_stroke(delta)
	if edit_mode and tool == "carve" and painting != 0:
		if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT if painting == 1 else MOUSE_BUTTON_RIGHT):
			carver.stroke(get_viewport().get_mouse_position(), painting == 2, delta)
		else:
			_end_drag(get_viewport().get_mouse_position())
	_glide_step(delta)
	# Don't pan while the DM is typing (a scene name, a script, a number), nor
	# while Ctrl is held (Ctrl+S, Ctrl+D and Ctrl+A are shortcuts, not panning).
	if InputActions.is_typing(self) or GraveRunner.keys_taken:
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
	if not edit_mode and view.road.moving() and absf(focus.z + view.road.trip["s"]) < maxf(40.0, zoom * 2.0):
		focus.z -= view.road.trip["v"] * delta  # along with the party, unless the GM looks elsewhere
		_update_camera()
	_update_gm(delta)


func _update_camera() -> void:
	# Orbits the focus point: cam_yaw turns around it, cam_pitch tilts (the
	# default is the old bird's-eye view, tilted slightly so walls read as walls).
	var dist := zoom * CAM_DIST_PER_ZOOM
	var flat := cos(cam_pitch) * dist
	camera.position = focus + Vector3(sin(cam_yaw) * flat, sin(cam_pitch) * dist, cos(cam_yaw) * flat)
	if cam_pitch > 1.5:
		camera.look_at(focus, Vector3(-sin(cam_yaw), 0, -cos(cam_yaw)))  # straight down: keep "up" forward
	elif cam_pitch < -1.5:
		camera.look_at(focus, Vector3(sin(cam_yaw), 0, cos(cam_yaw)))  # straight up
	else:
		camera.look_at(focus, Vector3.UP)
	view.look_from(camera.position.y)


# What a middle drag from there turns around: what is picked, if it is on the screen, else the
# spot under the mouse, at its own height; over the sky or far out on the horizon the camera's focus.
func _orbit_point(screen: Vector2) -> Vector3:
	var at = null
	if gizmo != null and gizmo.visible and not gizmo._items.is_empty():
		at = gizmo.global_position
	elif not edit_mode or builder.sel.is_empty():  # (creatures are picked in both modes)
		var nodes: Array = selection.filter(func(i): return enemies.has(i)).map(func(i): return enemies[i]["node"]) \
				+ picked_players.filter(func(i): return others.has(i)).map(func(i): return others[i]["node"])
		if not nodes.is_empty():
			at = _box_of(nodes).get_center() + Vector3(0, 0.5, 0)
	if at != null and not camera.is_position_behind(at) and get_viewport().get_visible_rect().has_point(camera.unproject_position(at)):
		return at
	at = _seen_point(screen)
	return at if at != null and (at - focus).length() < maxf(180.0, zoom * 6.0) else focus


# The camera at another angle, with p staying where it is on the screen.
func _turn_around(p: Vector3, yaw: float, pitch: float) -> void:
	var was := Basis.from_euler(Vector3(-cam_pitch, cam_yaw, 0))
	cam_yaw = wrapf(yaw, -PI, PI)
	cam_pitch = clampf(pitch, -CAM_PITCH_MAX, CAM_PITCH_MAX)
	focus = p + Basis.from_euler(Vector3(-cam_pitch, cam_yaw, 0)) * was.inverse() * (focus - p)
	_update_camera()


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
			orbit_at = _orbit_point(event.position)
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
		_turn_around(orbit_at, cam_yaw - event.relative.x * speed, cam_pitch)
		_turn_around(orbit_at, cam_yaw, cam_pitch + dy * speed)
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


# Wheel zoom toward the cursor: the camera moves along the mouse's line of sight, so what is seen
# there stays under the mouse. In: nearer to it, never through it. Out: away from it, by at least as
# much as the distance the camera had. Over the sky, or a point far out on the horizon, it goes along
# the middle of the screen. Then the focus slides along the camera's own line of sight, a bit with every
# turn, which nobody sees: in, to the depth of what is under the mouse; out, back to the build level.
func _zoom_at(screen: Vector2, factor: float) -> void:
	_stop_glide()
	var k := clampf(zoom * factor, ZOOM_LEAST, ZOOM_MOST) / zoom
	var p = _seen_point(screen)
	if p == null:
		p = _ground_point(screen)
	if p != null and (p - focus).length() >= maxf(180.0, zoom * 6.0):
		p = null
	var at := camera.position
	var ahead := -camera.basis.z
	var dist := zoom * CAM_DIST_PER_ZOOM
	var way := ahead
	var far := dist
	if p != null:
		way = camera.project_ray_normal(screen)
		far = at.distance_to(p)
	at += way * (far if k < 1.0 else maxf(far, dist)) * (1.0 - k)
	dist *= k
	var goal := dist
	if k > 1.0 and absf(ahead.y) > 0.05:
		goal = (view.edit_level - at.y) / ahead.y
	elif k < 1.0 and p != null:
		goal = (p - at).dot(ahead)
	if goal > 0.0:
		dist = clampf(goal, dist * minf(k, 1.0 / k), dist * maxf(k, 1.0 / k))
	zoom = clampf(dist / CAM_DIST_PER_ZOOM, ZOOM_LEAST, ZOOM_MOST)
	focus = at + ahead * zoom * CAM_DIST_PER_ZOOM
	_update_camera()


# What is seen at a point of the screen, a surface or a character, or null.
func _seen_point(screen: Vector2):
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var hit := view.surface_hit(from, dir)
	var d: float = from.distance_to(hit["position"]) if not hit.is_empty() else INF
	var folk: Array = []
	picker._find_creatures(screen, from, folk)
	for e in folk:
		if e["gap"] <= 0.0:
			d = minf(d, e["d"])
	return from + dir * d if d < INF else null


# The GM camera's nearest and farthest drawn distance. Farther out the near one grows,
# or the depth picture would get too coarse and surfaces would flicker; close up it shrinks.
func lens() -> Vector2:
	var dist := zoom * CAM_DIST_PER_ZOOM
	var near := 0.05
	if dist > 62.0:
		near = minf(0.05 * pow(dist / 62.0, 2.0), dist * 0.02)
	elif dist < 0.2:
		near = dist * 0.25
	return Vector2(near, maxf(4000.0, dist * 4.0))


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
	elif k.is_action_pressed("find_players"):
		_find_players()
	elif k.is_action_pressed("show_built"):  # (first: Shift+Home also matches Home)
		_show_built()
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
		_show_built()
		return
	_frame(box, 2.0)  # a single object still gets room around it


# Shift+Home, or F with nothing picked: to what is built in this scene, all of it in the picture.
func _show_built() -> void:
	var to := _built_view()
	_glide_to(cam_yaw, cam_pitch, to[0], to[1], FRAME_GLIDE_TIME)


# The same at once and from the usual angle: another scene has been opened. Without this the
# camera stays wherever the last scene left it, and after a journey that is thousands of squares away.
func look_at_built() -> void:
	await_party = view.road.on() and view.spawn == null and _built_box() == null
	_stop_glide()
	orbit_button = 0
	cam_yaw = 0.0
	cam_pitch = CAM_PITCH_DEFAULT
	var to := _built_view()
	focus = to[0]
	zoom = to[1]
	_update_camera()


# After another map was generated here: only when it can't be seen from where the camera is.
func look_if_lost() -> void:
	var box = _built_box()
	if box != null and (camera.is_position_behind(box.get_center()) or not get_viewport().get_visible_rect().has_point(camera.unproject_position(box.get_center()))):
		look_at_built()


# [focus, zoom] with all that is built in view; in an empty scene the spawn point, else where the
# party walks on its road, else the middle of the map.
func _built_view() -> Array:
	var box = _built_box()
	if box == null:
		var at := Vector3.ZERO
		if view.spawn != null:
			at = view.spawn
		elif view.road.on():
			at.z = -float(view.road.trip.get("s", 0.0))
		return [at, ZOOM_DEFAULT]
	return [box.get_center(), maxf(_zoom_for(maxf(box.size.x, box.size.z) * 0.6), ZOOM_DEFAULT)]


# The box around what is built, or null. A few things far away from all others (distant
# mountains, something that got lost) don't count.
func _built_box():
	var pts: Array = []
	for r in view.rooms:
		for p in r["pts"]:
			pts.append(Vector3(p.x, r.get("y", 0.0), p.y))
	for l in view.lines + view.ramps:
		for p in [l["a"], l["b"]]:
			pts.append(Vector3(p.x, l.get("y", l.get("y0", 0.0)), p.y))
	for o in view.props.values():
		if not o.get("far", false):
			pts.append((o["node"] as Node3D).position)
	for list in [view.roofs, view.walls]:
		for o in list.values():
			pts.append((o["node"] as Node3D).position)
	for b: Vector3i in view.rock.blocks:
		pts.append((Vector3(b) + Vector3(0.5, 0.0, 0.5)) * view.rock.N * view.rock.CELL)
	if not view.hull.is_empty():
		var whole: AABB = view.hull.box()
		return pts.reduce(func(all: AABB, p: Vector3) -> AABB: return all.expand(p), whole) if pts.size() < 40 else whole
	if pts.is_empty():  # only shaped or painted ground
		for g in view.grounds:
			for p in g["outer"]:
				pts.append(Vector3(p.x, 0.0, p.y))
	if pts.is_empty():
		return null
	var axes: Array = [[], [], []]
	for p: Vector3 in pts:
		for i in 3:
			axes[i].append(p[i])
	var out := pts.size() / 20 if pts.size() >= 40 else 0  # (this many at each end of each axis)
	var a := Vector3.ZERO
	var b := Vector3.ZERO
	for i in 3:
		axes[i].sort()
		a[i] = axes[i][out]
		b[i] = axes[i][-1 - out]
	return AABB(a, b - a)


# P: to the players' characters in the scene that is open, wherever the view was.
func _find_players() -> void:
	var nodes: Array = others.values().map(func(o): return o["node"])
	if nodes.is_empty():
		var msg := "No player's character is in this scene." if loaded_scene != "" else "No scene is open."
		if edit_mode:
			_status(msg)
		else:
			_gm_status(msg)
		return
	_frame(_box_of(nodes), 10.0)


# Glides to a view with all of the box in it, and at least `least` squares.
func _frame(b: AABB, least: float) -> void:
	var size := maxf(maxf(b.size.x, b.size.z), least)
	var gliding := not cam_glide.is_empty()
	var yaw: float = float(cam_glide["yaw1"]) if gliding else cam_yaw
	var pitch: float = float(cam_glide["pitch1"]) if gliding else cam_pitch
	_glide_to(yaw, pitch, b.get_center(), _zoom_for(size), FRAME_GLIDE_TIME)


# Godot's field of view is vertical by default: at this distance something of that size
# takes about half the view's height.
func _zoom_for(size: float) -> float:
	return clampf(size / tan(deg_to_rad(camera.fov) * 0.5) / CAM_DIST_PER_ZOOM, ZOOM_LEAST, ZOOM_MOST)


# The box around what F frames, or null when nothing is selected.
func _selection_box():
	if edit_mode:
		if builder.sel.is_empty():
			return null
		var r: Rect2 = builder.sel_rect()
		return AABB(Vector3(r.position.x, view.edit_level, r.position.y), Vector3(r.size.x, 0.0, r.size.y))
	var nodes: Array = []
	for id in selection:
		if enemies.has(id):
			nodes.append(enemies[id]["node"])
	for id in picked_players:
		if others.has(id):
			nodes.append(others[id]["node"])
	if nodes.is_empty():
		var lines: PackedVector3Array = picker.outline(play_pick)
		if lines.is_empty():
			return null
		var box := AABB(lines[0], Vector3.ZERO)
		for q in lines:
			box = box.expand(q)
		return box
	return _box_of(nodes)


func _box_of(nodes: Array) -> AABB:
	var box := AABB((nodes[0] as Node3D).global_position, Vector3.ZERO)
	for n in nodes:
		box = box.expand((n as Node3D).global_position)
	return box


# Home: the default angle and zoom; the focus point stays where it is.
func _reset_view() -> void:
	var yaw := cam_yaw - wrapf(cam_yaw, -PI, PI)  # the nearest full turn: the short way round to "north"
	_glide_to(yaw, CAM_PITCH_DEFAULT, Vector3(focus.x, view.edit_level, focus.z), ZOOM_DEFAULT, FRAME_GLIDE_TIME)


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
	zoom = float(g["zoom0"]) * pow(float(g["zoom1"]) / float(g["zoom0"]), k)
	if float(g["t"]) >= float(g["d"]):
		_stop_glide()
	_update_camera()
	_update_preview(get_viewport().get_mouse_position())


# Ends a glide where it is (panning, a middle drag or the wheel take over).
func _stop_glide() -> void:
	cam_glide = {}
	cam_yaw = wrapf(cam_yaw, -PI, PI)


# ---------------- GM mode: enemies ----------------

# A right click in Play mode: attack the player there if the picked creatures
# are all hostile, else move the selection.
func _gm_right_click(screen: Vector2) -> void:
	var p = _floor_point(screen)
	if p != null and gm_tool == "select":
		target_mode = false
		_stop_aiming()
		var uid: String = picker.player_at(screen)
		var go := uid != "" and not selection.is_empty()
		if go:
			for id in _orderable():
				if enemies[id].get("attitude", -1) != -1:
					go = false
		if go:
			_order_attack({"userId": uid})
		else:
			_order_move(p)


var attack_button: Button
var rule_buttons := {}         # rule name -> its button, shown when the game system has that rule
var gm_rolls: Control          # where the game system's own rolls for the GM go, and those for a creature
var creature_rolls: Control
var roll_buttons: Array = []
var initiative_words := {}     # "party", "individual": what it is called
var initiative := "party"      # or "individual": how the next fight decides who goes when
var rule_names: Array = []
var can_defend := true         # the game system has rules for enemies' attacks (bot "system")


# Which rules the bot has for the world's game system (from main); its message "system" says the rest.
func set_rules(names: Array, system: Dictionary) -> void:
	rule_names = names
	builder.grave_check.visible = names.has("graves")
	initiative_words = system["initiativeWords"] if system.get("initiativeWords") is Dictionary else {}
	if rule_buttons.has("partyInitiative"):
		rule_buttons["partyInitiative"].tooltip_text = str(initiative_words.get("hint", "Click to switch between one roll for each side and one for everybody. Counts from the next fight on."))
	_name_test(system)
	for b in roll_buttons:
		b.get_parent().remove_child(b)
		b.queue_free()
	roll_buttons.clear()
	for list in [["gmRolls", gm_rolls], ["creatureRolls", creature_rolls]]:
		if list[1] == null or not system.get(list[0]) is Array:
			continue
		var own: bool = list[0] == "creatureRolls"
		for e in system[list[0]]:
			if not e is Dictionary:
				continue
			var rule := str(e.get("rule", ""))
			var many := own and bool(e.get("many", false))  # for all picked creatures and characters
			var b := _button(list[1], str(e.get("name", rule)), func():
				if many:
					send.call({"type": "gm-roll", "rule": rule, "who": _picked_characters()})
				elif not own:
					send.call({"type": "gm-roll", "rule": rule})
				elif selected_id != "":
					send.call({"type": "gm-roll", "rule": rule, "id": selected_id}))
			b.tooltip_text = str(e.get("hint", ""))
			if own:
				b.set_meta("creature", many)
				b.disabled = selection.is_empty() and not many
				list[1].move_child(b, attack_button.get_index() + 1 + roll_buttons.filter(func(o): return o.has_meta("creature")).size())
			roll_buttons.append(b)
	can_defend = rule_names.has("attack")
	if attack_button != null:
		attack_button.visible = can_defend
	for rule in rule_buttons:
		rule_buttons[rule].visible = rule_names.has(rule)
	_show_sheet()


# The line TEST in the trigger editor, with an ability of this game system.
func _name_test(system: Dictionary) -> void:
	var list: Array = system["abilities"] if system.get("abilities") is Array else []
	if list.is_empty():
		return
	var i := trigger_templates.find_custom(func(t: String): return t.begins_with("TEST "))
	trigger_templates[i] = "TEST %s DR %d" % [str(list[mini(1, list.size() - 1)].get("id", "")), int(system.get("testDR", 12))]
	if template_list != null:
		template_list.set_item_text(i, trigger_templates[i])


func set_initiative(mode: String) -> void:
	initiative = mode
	if rule_buttons.has("partyInitiative"):
		rule_buttons["partyInitiative"].text = "Initiative: " + str(initiative_words.get(mode, "everybody" if mode == "individual" else "sides"))


# Play mode's tools, its half of the Library, and the New creature window.
func _build_play_ui() -> void:
	content = DmContent.new()
	content.send = send
	content.others = others
	content.on_status = _status
	content.on_picked = _use_gm_tool
	content.open_npc = _open_npc_dialog
	content.open_fill = open_fill
	content.open_looks = _open_looks
	content.browse = browse
	content.place_surface = func(look: String): open_place_surface(view.laid_model(look)[0], [])
	content.build(library_parts[false])
	tool_parts["play:select"] = _part(tool_box)
	var part := _part(tool_box)
	tool_parts["play:place"] = part
	content.build_creature_tool(part)
	var row := HFlowContainer.new()
	part.add_child(row)
	_label(row, "Many")
	count_spin = SpinBox.new()
	count_spin.min_value = 1
	count_spin.allow_greater = true
	count_spin.value = 4
	count_spin.tooltip_text = "How many \"Place at random\" places."
	count_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(count_spin)
	_button(row, "Place at random", _on_generate).tooltip_text = "Puts that many of them on random free squares of this level (without floors: around the middle of your view)."
	tool_parts["play:item"] = _part(tool_box)
	content.build_item_tool(tool_parts["play:item"])
	npc_dialog = DmNpc.new()
	npc_dialog.send = send
	npc_dialog.scene_state = func() -> Dictionary:
		var n := loaded_scene
		return {"name": n, "shown": players_on(n)}
	npc_dialog.show_scene = _on_show_to_players
	npc_dialog.build(ui)


# Selection: what can be done with picked creatures and characters. One creature's
# own settings (name, hit points, height...) are fields above these.
func _build_creature_box(box: VBoxContainer) -> void:
	creature_box = _part(box)
	many_box = _part(creature_box)
	var row := HFlowContainer.new()
	many_box.add_child(row)
	_label(row, "Hit points")
	hp_spin = SpinBox.new()
	hp_spin.min_value = 0
	hp_spin.allow_greater = true
	hp_spin.tooltip_text = "0 = dead."
	hp_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(hp_spin)
	_button(row, "Set for all", _on_set_hp).tooltip_text = "Gives every picked creature these hit points."
	row = HFlowContainer.new()
	many_box.add_child(row)
	_label(row, "Height")
	height_spin = SpinBox.new()
	height_spin.allow_lesser = true
	height_spin.allow_greater = true
	height_spin.value = 50
	height_spin.tooltip_text = "50 = normal, 1 = half as tall, 100 = twice as tall. For a whole kind: Looks of its kind..."
	height_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK
	row.add_child(height_spin)
	_button(row, "Set for all", _on_set_height).tooltip_text = "Gives every picked creature this height."
	creature_play = _part(creature_box)
	sel_label = _label(creature_play, "")
	sheet_label = _label(creature_play, "")
	sheet_label.add_theme_font_size_override("font_size", 13)
	for l in [sel_label, sheet_label]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row = HFlowContainer.new()
	creature_play.add_child(row)
	attack_button = _button(row, "Attack...", func():
		if _orderable().is_empty():
			return
		_use_gm_tool("select")
		target_mode = true
		_gm_status("Click a character or creature to attack (%s cancels)." % InputActions.key_text("cancel")))
	attack_button.tooltip_text = "Then click a character or creature: the picked ones go there and attack. For hostile creatures a right click on a player does the same. Neutral and friendly ones only walk there."
	creature_rolls = row
	creature_buttons["status"] = _button(row, "Status effects...", open_status)
	creature_buttons["status"].tooltip_text = "Puts Foundry's status effects, such as stunned or poisoned, on the picked creatures and characters, and takes them off."
	effects_label = _label(creature_play, "")
	effects_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	light_label = _label(creature_play, "")
	light_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	light_label.mouse_filter = Control.MOUSE_FILTER_STOP
	light_label.tooltip_text = "Fully lit = within the bright range of a light, low light = within its dim range, darkness = neither. Walls, shut doors and floors stop light.\nThe scene's Base light counts too: above 10 % it is low light everywhere, above 50 % fully lit. Without Lighting everything is fully lit."
	behave = Behave.new()
	creature_play.add_child(behave)
	behave.setup(self)
	var ride := preload("res://dm_ride.gd").new()
	creature_box.add_child(ride)  # (in both modes)
	ride.setup(self)
	ability_box = HFlowContainer.new()
	creature_play.add_child(ability_box)
	_build_area_box()
	ability_use = _button(creature_play, "Use now", func(): _use_ability(aiming.get("targets", [])))
	ability_use.tooltip_text = "Use it on the targets picked with Shift + click, or on nobody."
	ability_use.visible = false
	creature_buttons["play"] = _keys_tip(_button(creature_play, "Play as", _on_play_as), "Play the picked creature or player character in first person, in this scene. Return to GM (%s) comes back.", "return_gm")
	attitude_row = HBoxContainer.new()
	creature_box.add_child(attitude_row)
	_label(attitude_row, "Attitude")
	attitude_pick = OptionButton.new()
	attitude_pick.focus_mode = Control.FOCUS_NONE
	attitude_pick.allow_reselect = true
	for a in ["Enemy", "Neutral", "Friendly"]:
		attitude_pick.add_item(a)
	attitude_pick.tooltip_text = "How the picked creatures stand towards the players: Foundry's own disposition of their tokens. Friendly ones near the players walk along in a travel scene."
	attitude_pick.item_selected.connect(func(i: int):
		for id in selection.filter(func(e): return enemies.has(e)):
			enemies[id]["attitude"] = i - 1  # until the rules bot says so too
		_send_here({"type": "enemy-attitude", "ids": _picked_ids(), "attitude": ["enemy", "neutral", "friendly"][i]}))
	attitude_row.add_child(attitude_pick)
	name_check = CheckBox.new()
	name_check.text = "Name shown to players"
	name_check.focus_mode = Control.FOCUS_NONE
	name_check.tooltip_text = "Off: players see no name above the picked creatures, and read \"Unknown Creature\" wherever one is needed. Every new creature starts like that.\nIt is Foundry's own Display Name of the token. All at once: World."
	name_check.toggled.connect(func(on: bool):
		for id in selection.filter(func(i): return enemies.has(i)):
			enemies[id]["shown"] = on  # until the rules bot says so too
		_send_here({"type": "enemy-names", "ids": _picked_ids(), "on": on}))
	creature_box.add_child(name_check)
	row = HFlowContainer.new()
	creature_box.add_child(row)
	give_menu = MenuButton.new()
	give_menu.text = "Give to player"
	give_menu.flat = false
	give_menu.focus_mode = Control.FOCUS_NONE
	give_menu.tooltip_text = "Whose character this is. Ticked players can play it, besides their own; click again to take it back.\nIt is Foundry's own ownership: a character shared there is ticked here too."
	give_menu.get_popup().hide_on_checkable_item_selection = false
	give_menu.about_to_popup.connect(_ask_owners)
	give_menu.get_popup().index_pressed.connect(_on_give)
	row.add_child(give_menu)
	creature_buttons["groups"] = _button(row, "Groups...", open_groups)
	creature_buttons["groups"].tooltip_text = "Groups you make, such as \"Rats\": which of them the picked creatures and characters are in. By itself > Runs away can be for or against groups, and so can triggers."
	creature_buttons["stats"] = _button(row, "Stats and items...", func():
		if edit_mode and not _can_edit_enemies():
			return
		edit_sheet.open(_picked_characters()))
	creature_buttons["stats"].tooltip_text = "Everything Foundry keeps of them: hit points, abilities, armor, attack, weapons and other items. For the picked ones, or for all of their kind."
	creature_buttons["shop"] = _button(row, "Shop...", func():
		if enemies.has(selected_id):
			open_fill(selected_id))
	creature_buttons["shop"].tooltip_text = InputActions.fmt("The picked creature sells what it carries: what it has, its prices, whether it buys, and whether it is open. Players press {use} in front of it.")
	creature_buttons["look"] = _button(row, "Change look...", _on_edit_look)
	creature_buttons["look"].tooltip_text = "What the picked creatures look like, in the character editor: a 3D model with outfit, colours and items, the flat picture of their Foundry avatar, or any object or animal. Saved on them for everyone."
	var more_box := HFlowContainer.new()  # seldom needed
	creature_buttons["draw"] = _button(more_box, "Random look", func():
		if _can_edit_enemies():
			_send_here({"type": "enemy-draw", "ids": _picked_ids()}))
	creature_buttons["draw"].tooltip_text = "Each picked creature draws another look from its kind's list (Looks of its kind...)."
	creature_buttons["looks"] = _button(more_box, "Looks of its kind...", func():
		if enemies.has(selected_id):
			_open_looks({"id": selected_id}, str(enemies[selected_id]["name"])))
	creature_buttons["looks"].tooltip_text = "How tall this kind is and how it stands, and any number of looks for it, from which new ones draw at random: models, objects and pictures, how often each comes up, and 3D, 2D or both."
	creature_buttons["model"] = _button(more_box, "Back to model", _on_reset_look)
	creature_buttons["model"].tooltip_text = "Drop its own look: it shows the model it was placed with again."
	act_menu = MenuButton.new()
	act_menu.text = "Animate"
	act_menu.flat = false
	act_menu.focus_mode = Control.FOCUS_NONE
	act_menu.tooltip_text = "Everyone sees the picked ones do it. Attacks, hits and deaths in a fight show by themselves. Scripts can do it too: ACT \"Name\" talk."
	var acts := act_menu.get_popup()
	acts.hide_on_checkable_item_selection = false
	acts.add_item("Stop")
	acts.set_item_metadata(-1, "")
	acts.add_check_item("Until I say stop (talk, dance, sleep ...)")
	acts.set_item_metadata(-1, "keep")
	acts.add_separator()
	for id in Avatar.Moves.MOVES:
		acts.add_item(str(Avatar.Moves.MOVES[id]["label"]))
		acts.set_item_metadata(-1, id)
	acts.index_pressed.connect(_on_act)
	row.add_child(act_menu)
	creature_buttons["copy"] = _button(row, "Duplicate", _on_duplicate)
	creature_buttons["copy"].tooltip_text = "Puts another one on the nearest free square."
	creature_buttons["delete"] = _button(row, "Delete", _on_delete)
	creature_buttons["delete"].tooltip_text = "Remove the picked creatures, the picked character of a disconnected player (it comes back when they rejoin), or a player's further character (it comes back when they play it). Bodies only ever go this way."
	SoundMixer._fold(creature_box, "More about looks", "Several looks for its kind, drawing another one, and going back to the model.").add_child(more_box)


# Places a creature. A model imported on this computer goes to Foundry first.
func _send_creature(msg: Dictionary) -> void:
	var model := str(msg["enemies"][0].get("model", ""))
	if Models.is_import(model) and Avatar.Parts.CustomModels.instance != null:
		msg["scene"] = loaded_scene  # (another one may be open when it is there)
		Avatar.Parts.CustomModels.instance.upload(model.trim_prefix("model:"), func(): send.call(msg))
	else:
		_send_here(msg)


func _picked_ids() -> Array:
	return selection.duplicate() if not selection.is_empty() else [selected_id]


# The list of looks of a kind of creature.
func _open_looks(who: Dictionary, name: String) -> void:
	if looks_window == null:
		looks_window = LooksWindow.new()
		looks_window.send = func(m): send.call(m)
		looks_window.upload = func(id: String, then: Callable): Avatar.Parts.CustomModels.instance.upload(id, then)
		looks_window.picked_look = _picked_look
		looks_window.edit = func(l: Dictionary, art: String, title: String, stand: Dictionary, then: Callable) -> bool: return edit_entry.call(l, art, title, stand, then)
		add_child(looks_window)
	looks_window.open(who, name, str(enemies[who["id"]].get("kind", "")) if enemies.has(who.get("id")) else str(who.get("type", "")))


# Combat > Turn rules...
func open_turn_rules() -> void:
	if turn_rules == null:
		turn_rules = TurnRules.new()
		turn_rules.send = func(m):
			if not m.has("scene"):
				m["scene"] = loaded_scene
			send.call(m)
		add_child(turn_rules)
	turn_rules.open()


# Selection > Groups...
func open_groups() -> void:
	if groups_window == null:
		groups_window = GroupsWindow.new()
		groups_window.send = _send_here
		groups_window.all = func() -> Array: return groups
		groups_window.picked = func() -> Array:
			return _picked_characters().map(func(w):
				return {"who": w, "name": str((enemies[w["id"]] if w.has("id") else others[w["userId"]]).get("name", "?")), "groups": _groups_in(w)})
		add_child(groups_window)
	groups_window.open()


func _groups_in(who: Dictionary) -> Array:
	return groups_of.get("e:" + who["id"] if who.has("id") else "p:" + who["userId"], []).filter(func(g): return group_name(g) != "")


func group_name(id: String) -> String:
	for g in groups:
		if str(g[0]) == id:
			return str(g[1])
	return ""


# What Selection's button says: "Groups: Rats", of all the picked ones.
func _groups_text() -> String:
	var said := []
	var who := _picked_characters()
	for g in groups:
		var n := who.filter(func(w): return _groups_in(w).has(str(g[0]))).size()
		if n > 0:
			said.append(str(g[1]) + (" (%d of %d)" % [n, who.size()] if n < who.size() else ""))
	return "Groups..." if said.is_empty() else "Groups: " + ", ".join(PackedStringArray(said)) + "..."


# Selection > Status effects...
func open_status() -> void:
	if status_window == null:
		status_window = StatusWindow.new()
		status_window.send = func(m): send.call(m)
		status_window.picked = func() -> Array:
			return _picked_characters().map(func(w):
				var one: Dictionary = enemies[w["id"]] if w.has("id") else others[w["userId"]]
				return {"who": w, "name": str(one["name"]), "effects": one.get("effects", [])})
		add_child(status_window)
	status_window.open()


# The status effects of the picked ones, for Selection.
func _status_text(ids: Array, folk: Array) -> String:
	var names := {}
	for one in ids.map(func(i): return enemies[i]) + folk.map(func(i): return others[i]):
		for e in one.get("effects", []):
			names[str(e["name"]) + (" (%s)" % e["left"] if e.has("left") else "")] = true
	return "" if names.is_empty() else "Status: " + ", ".join(PackedStringArray(names.keys()))


# File > Log-in picture...
func open_splash() -> void:
	if splash == null:
		splash = DmSplash.new()
		splash.send = func(m): send.call(m)
		splash.handouts = handouts
		add_child(splash)
	splash.open()


# World > Clean up...
# Where the Item tool's next item goes for the mouse there: {x, y, z of the floor under it, and how it
# lies (bot.js lies)}: on the floor or ground seen there, on top of an object, or on a wall or ceiling
# if the GM has set how such things lie (Place surface).
func _item_spot(screen: Vector2, p: Vector3) -> Dictionary:
	if on_level:
		var level = _surface_point(screen)
		return {"x": level.x, "y": level.y, "z": level.z} if level != null else {"x": p.x, "y": p.y, "z": p.z}
	var spot = _floor_point(screen, true)  # not the build level's plane
	var at: Vector3 = spot if spot != null else p
	var model := view.laid_model(content.look_kind())
	var kind: String = model[0]
	var hit := view.surface_hit(camera.project_ray_origin(screen), camera.project_ray_normal(screen))
	var on: int = view.prop_of_node(hit.get("node")) if not hit.is_empty() else -1
	if on >= 0 and view.props[on].has("laid"):
		on = -1
	var n: Vector3 = hit.get("normal", Vector3.UP)
	if n.dot(camera.project_ray_normal(screen)) > 0.0:
		n = -n
	if not hit.is_empty() and Resting.can(kind) and ((on >= 0 and (n.y > 0.5 or view.resting.has(kind))) or (on < 0 and n.y <= 0.5 and view.resting.has(kind))):
		var surface := view.resting.status(on) if on >= 0 else Resting.surface_of(n)
		var how := view.resting.of(kind, surface)
		return view.resting.lie_on(kind, how if not how.is_empty() else Resting.usual(kind, surface), hit["position"], n, 0.0, model[1])
	var out := {"x": at.x, "y": at.y, "z": at.z}
	var how := view.resting.of(kind, "floor")
	if not how.is_empty():
		var put := view.resting.put(kind, "floor", at, Vector3.UP, 0.0, model[1])
		var e: Vector3 = (put["turn"] as Basis).get_euler()
		out.merge({"x": put["pos"].x, "z": put["pos"].z, "r": [e.x, e.y, e.z]}, true)
	return out


# The Place surface window for objects that look like this (place_surface.gd).
var place_surface: ConfirmationDialog
var place_button: Button       # Selection: opens it for what is picked


func open_place_surface(kind: String, ids: Array) -> void:
	if place_surface == null:
		place_surface = load("res://place_surface.gd").new()
		place_surface.dm = self
		add_child(place_surface)
	place_surface.open(kind, ids, view.resting.status(ids[0]) if not ids.is_empty() else "")


# what: () -> [kind, the picked objects of it].
func _place_button(into: Control, what: Callable) -> Button:
	var b := _button(into, "Place surface...", func():
		var w: Array = what.call()
		open_place_surface(w[0], w[1]))
	b.tooltip_text = "Sets how this kind of object lies on floors, walls and ceilings: click the side that goes on the surface, or turn it by hand. It counts for every one placed from then on, laid items too."
	return b


# The picked objects that all look alike: [kind, their numbers], or ["", []].
func _picked_kind() -> Array:
	var ids: Array = builder._picked_objects() if edit_mode else []
	if ids.is_empty() and not laid.picked.is_empty():
		ids = laid.picked.map(func(i): return view.laid.get(i, -1)).filter(func(id): return view.props.has(id))
	if ids.is_empty() or ids.any(func(id): return view.props[id]["kind"] != view.props[ids[0]]["kind"]):
		return ["", []]
	return [view.props[ids[0]]["kind"], ids]


# These objects lie where they are as it is set for their kind now.
func lay_again(ids: Array) -> void:
	var own: Array = ids.filter(func(id): return not view.props[id].has("laid"))
	if not own.is_empty():
		undo_mark("Place surface")
		own.map(_lie_again)
		undo_commit()
		builder._show_marks()
	var items: Array = ids.filter(func(id): return view.props[id].has("laid"))
	items.map(_lie_again)
	if not items.is_empty():
		laid.put_objects(items)


func _lie_again(id: int) -> void:
	var o: Dictionary = view.props[id]
	var surface: String = view.resting.status(id)
	var how: Array = view.resting.of(o["kind"], surface)
	if how.is_empty():
		return
	var g := (o["node"] as Node3D).transform.orthonormalized()
	var stood: bool = view.footing.rests(id)
	var m := str(o.get("m", ""))
	var out := (g.basis * Resting.side(m if m != "" else Props.mount(o["kind"]))).normalized()
	var p := Vector3(o["x"], o["y"], o["z"])
	if stood:
		out = Vector3.UP
	else:
		var hit := {}
		var was := {}
		for mi in (o["node"] as Node).find_children("*", "MeshInstance3D", true, false):
			if not mi.has_meta("no_pick"):
				mi.set_meta("no_pick", true)
				was[mi] = true
		hit = view.surface_hit(view.global_transform * (g.origin + out * 0.5), view.global_transform.basis * -out)
		for mi in was:
			mi.remove_meta("no_pick")
		if hit.is_empty() or (hit["position"] as Vector3).distance_to(g.origin) > 2.0:
			return  # it hangs in the air
		p = view.to_local(hit["position"])
		out = hit["normal"] if (hit["normal"] as Vector3).dot(out) > 0.0 else -hit["normal"]
	var rot := float(o["rot"]) if g.basis.y.y > 0.99 else 0.0
	if stood and Resting.upright(how):
		view.turn_prop(id, rot + (how[0] as Basis).get_euler().y)
		o.erase("seat")
		view.footing.put(id)
		return
	var at: Dictionary = view.resting.put(o["kind"], surface, p, out, rot, o["size"], float(o.get("v", 1.0)))
	var e: Vector3 = (at["turn"] as Basis).get_euler()
	view.move_prop(id, at["pos"].x, at["pos"].z)
	view.turn_prop(id, e.y)
	view.set_prop_tilt(id, e.x, e.z)
	if stood:
		if Props.mount(o["kind"]) == "base":
			o.erase("m")
		else:
			o["m"] = "base"
		view.footing.lie(id)
	else:
		o["m"] = at["m"]
		view.set_prop_h(id, at["pos"].y - float(o["y"]))


func open_clean_up() -> void:
	if clean_up == null:
		clean_up = CleanUp.new()
		clean_up.send = func(m): send.call(m)
		add_child(clean_up)
	clean_up.open()


# Library > Fill the scene...; shop = a creature's token id: only its shop (Selection > Shop...).
func open_fill(shop := "") -> void:
	if not _can_edit_enemies(true):
		return
	if fill == null:
		fill = DmFill.new()
		fill.dm = self
		add_child(fill)
	if shop == "":
		fill.open()
	else:
		fill.open_shop(shop, str(enemies[shop]["name"]))


# The picked creature's look, as a kind's list takes it.
func _picked_look() -> Dictionary:
	if not enemies.has(selected_id):
		return {}
	var en: Dictionary = enemies[selected_id]
	var out := {"model": str(en.get("model", "")), "name": str(en["name"])}
	if str(en.get("lk", "")) != "" or en.get("own_height", false):
		# (what is only its kind's, or normal, isn't part of its look: this may be another kind's list)
		var l: Dictionary = creature_look.call(selected_id)
		for k in ["turn", "tip", "lift"]:
			if en.get("st", {}).has(k) or float(l[k]) == 0.0:
				l.erase(k)
		if not en.get("own_height", false):
			l.erase("height")
		out["look"] = l
	return out


# A free square in view, for a figure the character editor shows.
func free_spot() -> Vector3:
	var c := Vector2i(roundi(focus.x), roundi(focus.z))
	var taken := _taken_cells()
	# (in a cave rather than beside it)
	var cave := {}
	for q in view.rock.cells(view.edit_level) if not view.rock.is_empty() else []:
		cave[q] = true
	for r in range(0, 6):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var n := c + Vector2i(dx, dz)
				if not taken.has(n) and view.is_free(Vector2(n), view.edit_level) and (cave.is_empty() or cave.has(n) or _in_room(Vector2(n))):
					return Vector3(n.x, floor_for(Vector2(n), view.edit_level), n.y)
	return Vector3(focus.x, floor_for(Vector2(focus.x, focus.z), view.edit_level), focus.z)


func _in_room(p: Vector2) -> bool:
	return SceneView.Rooms.inside(view.shapes_at(view.edit_level), p)


# Animate: the picked ones do that move.
func _on_act(i: int) -> void:
	var pop := act_menu.get_popup()
	var id := str(pop.get_item_metadata(i))
	if id == "keep":
		pop.toggle_item_checked(i)
		return
	var who := _picked_characters()
	if who.is_empty():
		return
	var keep: bool = pop.is_item_checked(1)
	_send_here({"type": "animate", "who": who, "act": id, "keep": keep and id != "" and Avatar.Moves.MOVES[id].has("loop")})


# ---------------- Give to player: whose a character or creature is ----------------

var act_menu: MenuButton
var looks_window: LooksWindow   # "Looks of its kind..."
var splash: DmSplash           # "Log-in picture..."
var status_window: StatusWindow # "Status effects..."
var groups_window: GroupsWindow # "Groups..."
var groups: Array = []         # [[id, name], ...]: all there are (from the rules bot, groups.js)
var groups_of := {}            # "e:<creature>" or "p:<user>" -> the ids of the groups they are in
var turn_rules: TurnRules       # "Turn rules..."
var effects_label: Label
var light_label: Label         # how well lit the picked ones are, by the rules (scene_fx.gd light_at)
var _light_wait := 0.0
var clean_up: CleanUp          # "Clean up..."
var fill: DmFill               # "Fill the scene...", and "Shop..." of a creature
var give_menu: MenuButton
var name_check: CheckBox
var attitude_row: HBoxContainer
var attitude_pick: OptionButton
var owners: Array = []         # [{id, name, active, on}] of the picked one, from the rules bot


# Whoever is picked, each as the rules bot takes it.
func _picked_characters() -> Array:
	return selection.filter(func(i): return enemies.has(i)).map(func(i): return {"id": i}) \
			+ picked_players.filter(func(i): return others.has(i)).map(func(i): return {"userId": i})


func _ask_owners() -> void:
	owners = []
	var pop := give_menu.get_popup()
	pop.clear()
	pop.add_item("Asking Foundry ...")
	pop.set_item_disabled(0, true)
	var who := _picked_characters()
	if not who.is_empty():
		_send_here({"type": "char-owners"}.merged(who[0]))


func _show_owners(msg: Dictionary) -> void:
	var who := _picked_characters()
	if who.is_empty() or str(who[0].get("userId", "")) != str(msg.get("userId", "")) or str(who[0].get("id", "")) != str(msg.get("id", "")):
		return
	owners = msg["list"] if msg.get("list") is Array else []
	var pop := give_menu.get_popup()
	pop.clear()
	for u in owners:
		pop.add_check_item(str(u.get("name", "?")) + ("" if bool(u.get("active", false)) else "  (not here)"))
		pop.set_item_checked(pop.item_count - 1, bool(u.get("on", false)))
	if owners.is_empty():
		pop.add_item("There are no player users in Foundry.")
		pop.set_item_disabled(0, true)


# Several picked: all of them go to that player, or back.
func _on_give(i: int) -> void:
	if i >= owners.size():
		return
	var on := not bool(owners[i].get("on", false))
	owners[i]["on"] = on
	give_menu.get_popup().set_item_checked(i, on)
	for who in _picked_characters():
		_send_here({"type": "char-owners", "player": str(owners[i].get("id", "")), "on": on}.merged(who))


# ---------------- Abilities: pick one, then click whoever it is for ----------------

# Whoever is selected, as the rules bot takes it: {"userId"}, {"id"} or {}.
func _actor() -> Dictionary:
	if selection.size() + picked_players.size() != 1:
		return {}
	return {"userId": selected_player} if selected_player != "" else {"id": selected_id}


# Everybody in the scene, for the sheet's "Give to".
func everybody() -> Array:
	var out: Array = []
	for id in others:
		out.append({"name": str(others[id].get("name", "?")), "who": {"userId": str(id)}})
	for id in enemies:
		out.append({"name": str(enemies[id].get("name", "?")), "who": {"id": str(id)}})
	return out


# Something was changed in the sheet window: what Selection shows of it is asked anew.
func stats_changed() -> void:
	if selected_id != "":
		send.call({"type": "enemy-sheet", "id": selected_id})
	if not selection.is_empty() and rule_names.has("range"):
		send.call({"type": "enemy-ranges", "ids": selection})
	if aiming.is_empty():
		_ask_abilities()


func _ask_abilities() -> void:
	if edit_sheet != null:
		edit_sheet.follow(_picked_characters())
	_stop_aiming()
	var who := _actor()
	if who.is_empty() and selection.is_empty() and picked_players.is_empty():
		return  # nobody is picked, so none of it shows
	if who.is_empty() or not rule_names.has("abilities"):
		_show_abilities([])
		return
	_send_here({"type": "abilities-get"}.merged(who))
	if ability_cache.has(str(who)):
		_show_abilities(ability_cache[str(who)])  # as they were last time, until the answer is here
		return
	# Until then the last one's stay, but can't be used: taking them away and
	# putting the new ones there a moment later makes the whole window jump.
	ability_box.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	get_tree().create_timer(ANSWER_WAIT).timeout.connect(func():
		if _actor() == who and not ability_cache.has(str(who)):
			_show_abilities([]))


func _show_abilities(list: Array) -> void:
	if ability_box == null:
		return
	ability_box.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED
	if list == ability_shown:
		return
	ability_shown = list.duplicate(true)
	for c in ability_box.get_children():
		ability_box.remove_child(c)
		c.queue_free()
	for a in list:
		if not a is Dictionary:
			continue
		if bool(a.get("alone", false)):  # a test: for nobody else, so it is rolled at once
			var t := _button(ability_box, _ability_name(a), func():
				_stop_aiming()
				_send_here({"type": "act", "by": _actor(), "ability": str(a.get("id", "")), "name": str(a.get("name", ""))}))
			t.tooltip_text = "Rolls it now. Everyone sees the result."
			_can_change(t, a)
			continue
		var b := _button(ability_box, _ability_name(a), func(): _aim(a))
		b.tooltip_text = "%s\n%s\nThen click whoever it is for. Shift + click picks several." % [str(a.get("group", "")), str(a.get("hint", "")).left(400)]
		_can_change(b, a)


func _ability_name(a: Dictionary) -> String:
	return str(a["label"] if str(a.get("label", "")) != "" else a.get("name", "")).left(40)


# A right click changes what an ability does; one that was changed is yellow.
func _can_change(b: Button, a: Dictionary) -> void:
	b.tooltip_text += "\nRight click: change what it does."
	if int(a.get("changed", 0)) == 1:
		b.add_theme_color_override("font_color", Color(0.95, 0.85, 0.2))
		b.tooltip_text += " (It was changed.)"
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			edit_button.call(str(a.get("id", "")), str(a.get("name", "")), _actor()))


func _aim(a: Dictionary) -> void:
	var by := _actor()
	if by.is_empty():
		return
	_use_gm_tool("select")
	aiming = {"by": by, "ability": str(a.get("id", "")), "name": str(a.get("name", "")), "range": a.get("range"), "many": bool(a.get("many", false)), "targets": []}
	_show_area(a.get("area"))
	_aim_status()


func _aim_status() -> void:
	if area.active():
		_gm_status("%s. %s." % [aiming["name"], area.hint()])
		return
	var names: Array = aiming["targets"].map(_side_name_of)
	_gm_status("%s: click whoever it is for (Shift + click for several, %s cancels).%s" % [aiming["name"], InputActions.key_text("cancel"),
		"" if names.is_empty() else "\nTargets: " + ", ".join(PackedStringArray(names))])


func _side_name_of(t: Dictionary) -> String:
	var e = others.get(t["userId"]) if t.has("userId") else enemies.get(t["id"])
	return str(e.get("name", "?")) if e is Dictionary else "?"


func _node_of(t: Dictionary) -> Node3D:
	var e = others.get(t["userId"]) if t.has("userId") else enemies.get(t["id"])
	return e["node"] if e is Dictionary else null


func _stop_aiming() -> void:
	aiming = {}
	if area != null and area_box != null and area_box.visible:
		area.stop()
	if ability_use != null:
		ability_use.visible = false
		area_box.visible = false


# ---- What an ability works on: whoever is clicked, or everybody in an area ----

const AREA_SHAPES := ["", "circle", "cone", "line"]

func _build_area_box() -> void:
	area_box = HFlowContainer.new()
	area_box.visible = false
	creature_play.add_child(area_box)
	_label(area_box, "Works on")
	area_shape = OptionButton.new()
	for n in ["Who you click", "Circle", "Cone", "Line"]:
		area_shape.add_item(n)
	area_shape.focus_mode = Control.FOCUS_NONE
	area_shape.tooltip_text = "Everybody in the shape gets hit, each with their own defence. It lies on the ground at the mouse, and marks who is in it before you click."
	area_shape.item_selected.connect(func(_i): _area_changed(true))
	area_box.add_child(area_shape)
	area_size = _area_spin("How far it goes, in metres: from the middle of a circle to its edge, or the length of a cone or line.", " m")
	area_part_label = _label(area_box, "")
	area_part = _area_spin("How wide it is: the angle of a cone in degrees, or a line's width in metres.", "")
	area_self = _area_check("Around them", "The circle is around whoever does it and leaves them out. Off: it lies where you click.")
	area_walls = _area_check("Walls stop it", "Off: it also hits whoever is behind a wall or a shut door.")
	_button(area_box, "Keep", func():
		if not aiming.is_empty():
			_send_here({"type": "area-set", "by": aiming["by"], "ability": aiming["ability"], "area": _area_now()})
			_gm_status("%s: kept for the next times." % aiming["name"])).tooltip_text = "Always use this shape for it: for this character or creature, new creatures of its kind, and in the player's own hands. Foundry keeps it on the item."


func _area_spin(tip: String, unit: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = 0.1
	s.max_value = 30.0
	s.step = 0.1
	s.allow_greater = true
	s.suffix = unit
	s.tooltip_text = tip
	s.value_changed.connect(func(_v): _area_changed(false))
	area_box.add_child(s)
	return s


func _area_check(label: String, tip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = label
	c.tooltip_text = tip
	c.focus_mode = Control.FOCUS_NONE
	c.toggled.connect(func(_on): _area_changed(false))
	area_box.add_child(c)
	return c


# The area as the fields say, in squares, or {}.
func _area_now() -> Dictionary:
	var shape: String = AREA_SHAPES[maxi(area_shape.selected, 0)]
	if shape == "":
		return {}
	var out := {"shape": shape, "size": area_size.value / Models.SQUARE, "self": shape != "circle" or area_self.button_pressed, "walls": area_walls.button_pressed}
	if shape == "cone":
		out["angle"] = area_part.value
	elif shape == "line":
		out["width"] = area_part.value / Models.SQUARE
	return out


# Puts an ability's own area (or null) in the fields, and lets it be aimed.
func _show_area(a) -> void:
	area_box.visible = rule_names.has("area")
	var own: Dictionary = a if a is Dictionary else {}
	area_shape.select(maxi(AREA_SHAPES.find(str(own.get("shape", ""))), 0))
	area_size.set_value_no_signal(snappedf(float(own.get("size", 2.0)) * Models.SQUARE, 0.1))
	area_self.set_pressed_no_signal(bool(own.get("self", false)) and area_shape.selected == 1)
	area_walls.set_pressed_no_signal(bool(own.get("walls", true)))
	_area_part_of(own)
	_area_changed(false)


func _area_part_of(own: Dictionary) -> void:
	var cone := area_shape.selected == 2
	area_part.min_value = 1.0 if cone else 0.1  # (steps count from there)
	area_part.step = 1.0 if cone else 0.1
	area_part.max_value = 360.0 if cone else 30.0
	area_part.allow_greater = not cone
	area_part.suffix = "°" if cone else " m"
	area_part.set_value_no_signal(float(own.get("angle", 53.0)) if cone else snappedf(float(own.get("width", 1.0)) * Models.SQUARE, 0.1))


func _area_changed(other_shape: bool) -> void:
	if other_shape:
		_area_part_of({})
	var on := area_shape.selected > 0
	area_size.visible = on
	area_part_label.text = "Angle" if area_shape.selected == 2 else "Width"
	area_part.visible = area_shape.selected >= 2
	area_part_label.visible = area_part.visible
	area_self.visible = area_shape.selected == 1
	area_walls.visible = on
	if aiming.is_empty():
		return
	if not on or not rule_names.has("area"):
		area.stop()
	elif area.active():
		area.change(_area_now())
	else:
		var by: Dictionary = aiming["by"]
		area.start({"area": _area_now(), "range": aiming["range"], "name": aiming["name"], "use": _use_area,
			"me": "p:" + str(by["userId"]) if by.has("userId") else "e:" + str(by["id"]),
			"from": func(): return _node_of(by).position if _node_of(by) != null else Vector3.ZERO,
			"ok": func(): return not aiming.is_empty() and _node_of(by) != null})
	ability_use.visible = not on and (aiming["many"] or not aiming["targets"].is_empty())
	_aim_status()


func _use_area(at: Dictionary, who: Array) -> void:
	aiming["area"] = at
	_use_ability(who.map(func(k): return {"userId": k.substr(2)} if k.begins_with("p:") else {"id": k.substr(2)}))


# A click on the map while aiming.
func _aim_click(screen: Vector2, add: bool) -> void:
	var t: Dictionary = picker.char_at(screen)
	if t.is_empty():
		_gm_status("Nobody there. Click a character (%s cancels)." % InputActions.key_text("cancel"))
		return
	var targets: Array = aiming["targets"]
	if add:
		if targets.has(t):
			targets.erase(t)
		else:
			targets.append(t)
		ability_use.visible = true
		_aim_status()
		return
	if not targets.has(t):
		targets.append(t)
	_use_ability(targets)


func _use_ability(targets: Array) -> void:
	if aiming.is_empty():
		return
	var me := _node_of(aiming["by"])
	targets = targets.filter(func(t): return _node_of(t) != null)
	if me != null:
		_send_here({"type": "act", "by": aiming["by"], "ability": aiming["ability"], "name": aiming["name"], "targets": targets, "area": aiming.get("area"),
			"inside": view.fx.weather.inside(me.position), "light": targets.map(func(t): return _light_pair(me.position, _node_of(t).position))})
		var names := ", ".join(PackedStringArray(targets.map(_side_name_of)))
		_gm_status("%s: %s%s ..." % [_side_name_of(aiming["by"]), aiming["name"], "" if names == "" else " on " + names])
	_stop_aiming()


# While aiming: a ring for how far it reaches around whoever does it, and at the mouse the
# distance to the character there. Every frame in Play mode.
func _update_reach() -> void:
	if reach_ring == null:
		reach_ring = Reach.make_ring()
		add_child(reach_ring)
		reach_label = Label.new()
		reach_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		reach_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
		reach_label.add_theme_constant_override("outline_size", 5)
		ui.add_child(reach_label)
	reach_label.visible = false
	reach_ring.visible = false
	var by: Dictionary = aiming["by"] if not aiming.is_empty() else ({"id": selected_id} if selected_id != "" else {})
	var me := _node_of(by) if not by.is_empty() else null
	if edit_mode or me == null or (aiming.is_empty() and not target_mode):
		return
	if not aiming.is_empty() and area_box.visible and area_shape.selected > 0 and not area.active():
		_stop_aiming()  # the scene was loaded anew, or whoever does it is gone
	if area.active():
		var at := get_viewport().get_mouse_position()
		if get_viewport().gui_get_hovered_control() == null:
			reach_label.text = area.text
			reach_label.add_theme_color_override("font_color", Reach.color({"ok": area.good}))
			reach_label.position = at + Vector2(18, 14)
			reach_label.visible = true
		if not aiming.is_empty() and not bool(area.now["area"].get("self", false)):
			Reach.size_ring(reach_ring, me.position, Reach.farthest(aiming["range"]), 0.14)
		return
	var reach = aiming["range"] if not aiming.is_empty() else enemy_ranges.get(selected_id)
	Reach.size_ring(reach_ring, me.position, Reach.farthest(reach), 0.14)
	var mouse := get_viewport().get_mouse_position()
	var t: Dictionary = picker.char_at(mouse) if get_viewport().gui_get_hovered_control() == null else {}
	var them := _node_of(t) if not t.is_empty() else null
	if them == null:
		return
	var dist := me.position.distance_to(them.position)
	var verdict := Reach.judge(reach, dist, not view.blocks_line(me.position, them.position))
	reach_label.text = Reach.line(_side_name_of(t), str(aiming.get("name", "")), dist, verdict)
	reach_label.add_theme_color_override("font_color", Reach.color(verdict))
	reach_label.position = mouse + Vector2(18, 14)
	reach_label.visible = true


func _open_npc_dialog() -> void:
	get_viewport().gui_release_focus()
	_use_gm_tool("select")
	npc_dialog.open()


# What a map click does in Play mode: "select", "place" (Creature) or "item".
func _use_gm_tool(id: String) -> void:
	gm_tool = id
	if gm_tool_buttons.has(id):
		gm_tool_buttons[id].button_pressed = true
	target_mode = false
	_stop_aiming()
	if npc_dialog != null and id != "place":
		npc_dialog.armed = {}  # a new character that waits to be placed
	if content != null and id != "select":
		content.show_for(id)
	if not edit_mode:
		_show_tool_parts()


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
	view._cut_hull()
	builder.sync_sky()
	fx_panel.sync()
	mixer.sync_scene()
	_redraw_logic()
	sync_loot()


# A message about creatures and items; it goes where every message goes.
func _gm_status(text: String) -> void:
	_status(text)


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


func _side_name(side) -> String:
	return str(side.get("name", "?")) if side is Dictionary else "?"


# The buttons under the dice log, for the picked line.
func sync_roll_buttons() -> void:
	var e: Dictionary = roll_log.find(roll_view.picked)
	var a_roll: bool = e.has("t")
	roll_hide_button.text = "Show to players" if bool(e.get("hidden", false)) else "Hide from players"
	roll_hide_button.disabled = not a_roll
	undo_button.disabled = str(e.get("attack", "")) == ""
	rolls_public.set_pressed_no_signal(not roll_log.hidden_default)


# To the rules bot, about the scene the DM views.
func _send_here(msg: Dictionary) -> void:
	msg["scene"] = loaded_scene
	send.call(msg)


# Play as: the GM plays one enemy or one joined player's character in first person
# (main.gd takes over when the rules bot answers "possessed").
func _on_play_as() -> void:
	if not _can_edit_enemies():
		return
	if picked_players.size() + selection.size() > 1:
		_gm_status("Select just one character to play as.")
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
	if behave.input(event) or (fill != null and fill.map_input(event)):
		return true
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
				_send_move(selected_id, Vector2(t.x, t.z),
					wrapf(float(en["rot"]) - step, -PI, PI), -INF, true)
			return true
		if event.is_action_pressed("delete"):
			_on_delete()
			return true
		if event.is_action_pressed("cancel"):
			# One step at a time: cancel, back to Select, deselect, close the panel menu.
			if not aiming.is_empty():
				_stop_aiming()
				_gm_status("Cancelled.")
			elif target_mode:
				target_mode = false
				_gm_status("Attack cancelled.")
			elif npc_dialog != null and npc_dialog.is_open():
				npc_dialog.close()
			elif npc_dialog != null and not npc_dialog.armed.is_empty():
				_use_gm_tool("select")
				_gm_status("Placing cancelled. The new creature stays in Foundry (Library > Creatures).")
			elif gm_tool != "select":
				_use_gm_tool("select")
			elif not selection.is_empty() or selected_player != "" or not play_pick.is_empty():
				_set_selection([])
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
			if area.active():
				_stop_aiming()
				_gm_status("Cancelled.")
			elif event.position.distance_to(rmb_from) < CLICK_SLOP:
				_gm_right_click(event.position)
			rmb_from = null
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var p = _ground_point(event.position)
		if not event.pressed:
			var next = picker.release(event.position, true)
			if next != null:
				box_start = null
				box_rect.visible = false
				dragging = false
				preview.visible = false
				_show_pick(next)
				return true
		if event.pressed:
			if p == null and gm_tool != "select":
				return true
			if npc_dialog != null and not npc_dialog.armed.is_empty():
				if not _can_edit_enemies(true):
					return true
				var a: Dictionary = npc_dialog.armed
				if a.get("dress", false):
					npc_dress = "?"  # the bot answers enemy-placed with the new id
				_gm_status("Placing %s ..." % str(a.get("name", "")))
				var on := _creature_spot(event.position, p)
				_send_creature(npc_dialog.place_message(on, place_rot, on.y))
				_use_gm_tool("select")
				return true
			if gm_tool == "item":
				if not _can_edit_enemies(true):
					return true
				var cm: Dictionary = content.item_message(_item_spot(event.position, p))
				if not cm.is_empty():
					_send_here(cm)
				return true
			if gm_tool == "place":
				if not _can_edit_enemies(true):
					return true
				var one: Dictionary = content.creature()
				if one.is_empty():
					_gm_status("Pick a creature in the Library first.")
					return true
				if content.look_missing():
					_gm_status("Choose which object it looks like first (Tool settings).")
					return true
				var on := _creature_spot(event.position, p)
				one.merge({"x": on.x, "z": on.z, "rot": place_rot, "y": on.y})
				if content.dress():
					npc_dress = "?"  # the bot answers enemy-placed with the new id
				_send_creature({"type": "enemy-place", "npc": content.dress(), "enemies": [one]})
				return true
			if area.active():
				var no: String = area.click(Input.is_action_pressed("select_add"))
				if no != "":
					_gm_status(no)
				return true
			if not aiming.is_empty():
				_aim_click(event.position, Input.is_action_pressed("select_add"))
				return true
			if target_mode:
				target_mode = false
				var it: Dictionary = picker.char_at(event.position)
				if not it.is_empty():
					_order_attack(it)
				else:
					_gm_status("Nobody there. Press Attack again and click a character or creature.")
				return true
			var on: Dictionary = picker.press(event.position, event.double_click, Input.is_action_pressed("select_add"), true)
			if on.get("t", "") == "laid":
				laid.press(on["i"], event.position, Input.is_action_pressed("select_add"))
				return true
			laid.clear()
			var folks: bool = on.get("t", "") == "char"
			var hit: String = on["i"] if folks and not on["p"] else ""
			var pid: String = on["i"] if folks and on["p"] else ""
			if hit == "" and pid == "":
				box_start = event.position  # a selection box, or a click on something that is built, or on nothing
				return true
			if Input.is_action_pressed("select_add"):
				var sel := selection.duplicate()
				var folk := picked_players.duplicate()
				var list := folk if pid != "" else sel
				var id := pid if pid != "" else hit
				if list.has(id):
					list.erase(id)
				else:
					list.append(id)
				_set_selection(sel, folk)
				return true
			if not (picked_players.has(pid) or selection.has(hit)):
				_pick_one(hit, pid)
			# (one of several stays with them, in case they are all dragged)
			var under = _floor_point(event.position)
			dragging = loaded_scene != "" and under != null
			if dragging:
				drag_from = event.position
				drag_floor = under
				drag_group = selection.map(func(i): return {"id": i, "player": false, "from": enemies[i]["target"]}) \
						+ picked_players.map(func(i): return {"id": i, "player": true, "from": (others[i]["node"] as Node3D).position})
			return true
		elif box_start != null:
			_finish_box(event.position, Input.is_action_pressed("select_add"))
			return true
		elif dragging:
			dragging = false
			_show_drag(null)
			if event.position.distance_to(drag_from) > CLICK_SLOP:
				_drop_group(_floor_point(event.position))
			elif drag_group.size() > 1:
				# Only a click on one of several: picks just that one.
				var r: Dictionary = picker.pressed
				if r.get("t", "") == "char":
					_pick_one("" if r["p"] else r["i"], r["i"] if r["p"] else "")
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
			_show_drag(null)
			return true
		_show_drag(_floor_point(event.position) if event.position.distance_to(drag_from) > CLICK_SLOP else null)
		return true
	return false


# The left button was held still for a ping: letting go of it does nothing more.
func held_still() -> void:
	picker.forget()
	pick_from = null
	box_start = null
	box_rect.visible = false
	dragging = false
	laid.let_go()
	_show_drag(null)


# Exactly this creature, or this player's character.
func _pick_one(hit: String, pid: String) -> void:
	_set_selection([hit] if hit != "" else [], [pid] if pid != "" else [])
	if pid != "":
		_gm_status("Player: %s   (drag: put them somewhere, right click the ground: they walk there, Play as plays them)" % str(others[pid].get("name", "?")))


# Where one of the dragged comes to stand with the mouse on floor point p: creatures on the
# middle of a square, players' characters exactly there. All on the floor p is on.
func _drop_spot(o: Dictionary, p: Vector3) -> Vector3:
	var q: Vector3 = o["from"] + p - drag_floor
	var at: Vector3 = view.spot_towards(p, Vector2(q.x, q.z))  # (one of several: not in a cave's wall)
	return at if o["player"] else _on_square(at, at.y)


# The dragged ones are let go on floor point p (null: nowhere).
func _drop_group(p) -> void:
	if p == null:
		return
	for o in drag_group:
		var q := _drop_spot(o, p)
		if o["player"]:
			if others.has(o["id"]):
				_new_order([o["id"]])  # a way still being worked out no longer counts
				_send_here({"type": "player-move", "userId": o["id"], "x": snappedf(q.x, 0.01), "z": snappedf(q.z, 0.01), "y": snappedf(q.y, 0.01)})
		elif enemies.has(o["id"]):
			_new_order([o["id"]])
			_send_move(o["id"], Vector2(q.x, q.z), float(enemies[o["id"]]["rot"]), snappedf(q.y, 0.05))


# Shows where the dragged ones would stand (null: nothing).
var drag_marks: Array = []
func _show_drag(p) -> void:
	var n := 0 if p == null else drag_group.size()
	while drag_marks.size() < n:
		var m := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.3
		cyl.bottom_radius = 0.3
		cyl.height = 1.0
		m.mesh = cyl
		m.material_override = preview_mat
		add_child(m)
		drag_marks.append(m)
	for i in drag_marks.size():
		drag_marks[i].visible = i < n
		if i < n:
			drag_marks[i].position = _drop_spot(drag_group[i], p) + Vector3(0, 0.5, 0)


# The selection box was let go: select the enemies inside it.
func _finish_box(end: Vector2, add: bool) -> void:
	var r := Rect2(box_start, Vector2.ZERO).expand(end)
	box_start = null
	box_rect.visible = false
	if r.size.length() <= 6.0:
		if not add:
			_show_pick(picker.pressed)  # (nothing there: nothing is picked)
		return
	var sel: Array = selection.duplicate() if add else []
	var folk: Array = picked_players.duplicate() if add else []
	for id in others:
		var at: Vector3 = (others[id]["node"] as Node3D).position + Vector3(0, 0.5, 0)
		if not camera.is_position_behind(at) and r.has_point(camera.unproject_position(at)) and not folk.has(id):
			folk.append(id)
	for id in enemies:
		var pos: Vector3 = (enemies[id]["node"] as Node3D).position + Vector3(0, 0.5, 0)
		if camera.is_position_behind(pos):
			continue
		if r.has_point(camera.unproject_position(pos)) and not sel.has(id):
			sel.append(id)
	_set_selection(sel, folk)


# Creatures, and players' characters (user ids).
func _set_selection(ids: Array, folk: Array = []) -> void:
	play_pick = {}
	selection = ids.filter(func(i): return enemies.has(i))
	if not selection.is_empty() and rule_names.has("range"):
		send.call({"type": "enemy-ranges", "ids": selection})
	_select(selection[0] if not selection.is_empty() else "")
	picked_players = folk.filter(func(i): return others.has(i))
	if not picked_players.is_empty():
		selected_player = picked_players[0] if selection.is_empty() else ""
		_ask_abilities()


# The floor seen at a screen point: the highest one that shows there, else the ground.
# seen: the ground itself, also while the build level is higher up.
func _floor_point(screen: Vector2, seen := false):
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var ground = _surface_point(screen, seen)
	if dir.y > -0.001:
		return ground
	var heights := {}
	for sh in view.shapes + view.grounds:
		if view._shown(float(sh["y"])):
			heights[float(sh["y"])] = true
	var list: Array = heights.keys()
	list.sort()
	list.reverse()
	for y in list:
		var q: Vector3 = from + dir * ((float(y) - from.y) / dir.y)
		var at := Vector2(q.x, q.z)
		if y > from.y or (ground != null and q.y < ground.y - 0.01):
			continue
		if SceneView.Rooms.inside(view.shapes_at(y), at) or view.ground_index_at(at, y) >= 0:
			ground = q
			break
	# A carved cave's floor, if nothing lies over it: right there, or at the foot of the wall one points at.
	var hit := view.hollow.ray(from, dir, 4000.0, true)
	if not hit.is_empty():  # (Hide above never hides a cave)
		var q: Vector3 = hit["position"] + hit["normal"] * (0.0 if hit["normal"].y > 0.6 else 0.35)
		var y := view.hollow.floor_at(Vector2(q.x, q.z), q.y)
		if y > -INF and (ground == null or y > ground.y - 0.01):
			return Vector3(q.x, y, q.z)
	return ground


# Who stands where (Vector2 -> level), apart from those in `ids`: players and creatures.
func _standing(pf: Pathfind, ids: Array) -> Dictionary:
	var out := {}
	for uid in others:
		if ids.has(uid):
			continue
		var q: Vector3 = (others[uid]["node"] as Node3D).position
		out[Vector2(q.x, q.z)] = pf._level_at(q)
	for id in enemies:
		if not ids.has(id) and not enemies[id]["dead"]:
			var t: Vector3 = enemies[id]["target"]
			out[Vector2(t.x, t.z)] = pf._level_at(Vector3(t.x, float(enemies[id].get("elev", 0.0)), t.z))
	return out


# Which of `list` (places) is nearest to q, taken out of the list; null if it is empty.
static func _take_nearest(list: Array, q: Vector3) -> Variant:
	var best := -1
	for i in list.size():
		if best < 0 or list[i].distance_squared_to(q) < list[best].distance_squared_to(q):
			best = i
	return list.pop_at(best) if best >= 0 else null


# Working out many ways: waits for the next picture when this one has taken a while.
var _work_from := 0
func _breathe() -> void:
	if Time.get_ticks_msec() - _work_from > 8:
		await get_tree().process_frame
		_work_from = Time.get_ticks_msec()


# A creature given a new order while the last one is still worked out follows the new one.
var _order_count := 0
var _order_of := {}            # enemy id -> number of its latest order
func _new_order(ids: Array) -> int:
	_order_count += 1
	for id in ids:
		_order_of[id] = _order_count
	return _order_count


# Right click on the ground: everybody selected walks there, keeping their places
# in the group as far as there is room (pathfind.gd). Where one can't get there, it
# goes as far as it can and a mark says why.
func _order_move(goal: Vector3) -> void:
	# Players' characters walk whoever's turn it is.
	var folk := picked_players.filter(func(i): return others.has(i) and str(others[i].get("down", "")) == "")
	var ids := folk + (_orderable() if folk.is_empty() and picked_players.is_empty() or not selection.is_empty() else [])
	if ids.is_empty():
		if not picked_players.is_empty():
			_gm_status("They are down and can't walk: drag them.")
		return
	var here := loaded_scene
	var no := _new_order(ids)
	var pf := Pathfind.new(view)
	var ok := await pf.ready(get_tree(), not ids.all(_opens_doors))
	ids = ids.filter(func(i): return (enemies.has(i) or others.has(i)) and _order_of.get(i) == no)
	if not ok or here != loaded_scene or ids.is_empty():
		return
	_clear_stops()
	_work_from = Time.get_ticks_msec()
	var from := {}
	var centre := Vector3.ZERO
	for id in ids:
		from[id] = _node_pos(id)
		centre += from[id] / ids.size()
	var standing := _standing(pf, ids)
	pf.doors = ids.any(_opens_doors)
	# A few more places than needed, so the group can keep its shape.
	var free := pf.places(goal, ids.size() * 2 if ids.size() > 1 else 1, standing)
	ids.sort_custom(func(a, b): return from[a].distance_squared_to(goal) < from[b].distance_squared_to(goal))
	var tight := minf(1.0, sqrt(ids.size()) * 1.5 / maxf(ids.map(func(i): return from[i].distance_to(centre)).max(), 0.01))
	var ends := standing.duplicate()  # and where those sent now will stand
	var orders := []
	var there := 0
	var stops := {}  # why -> how many
	for id in ids:
		var dest = _take_nearest(free, goal + (from[id] - centre) * tight)
		if dest == null:
			stops["No room there"] = int(stops.get("No room there", 0)) + 1
			continue
		pf.doors = _opens_doors(id)
		var way := pf.find(from[id], dest, standing)
		if not way["reached"]:
			var why := pf.why(way)
			stops[why] = int(stops.get(why, 0)) + 1
			_mark_stop(way["points"][-1] if not way["points"].is_empty() else from[id], why)
			way = _beside(pf, from[id], way, ends, standing)
		elif way["points"].is_empty() or from[id].distance_to(dest) < 0.1:
			there += 1
			continue
		var end: Vector3 = way["points"][-1] if not way["points"].is_empty() else from[id]
		ends[Vector2(end.x, end.z)] = pf._level_at(end)
		if not way["points"].is_empty():
			var order := _order(id, from[id], way["points"])
			if not enemies.has(id):
				order.erase("id")
				order["userId"] = id
			orders.append(order)
		await _breathe()
		if here != loaded_scene:
			return
	orders = orders.filter(func(o): return _order_of.get(o.get("id", o.get("userId"))) == no)
	var text := "Moving %d character%s." % [orders.size(), "" if orders.size() == 1 else "s"] if not orders.is_empty() \
			else "Already there." if there > 0 and stops.is_empty() else ""
	_send_orders(orders, _with_stops(text, stops))


# `way` ends where others may have stopped already: the way to a free place beside them.
func _beside(pf: Pathfind, from: Vector3, way: Dictionary, ends: Dictionary, standing: Dictionary) -> Dictionary:
	if way["points"].is_empty():
		return way
	var free := pf.places(way["points"][-1], 1, ends)
	return pf.find(from, free[0], standing) if not free.is_empty() else way


# Off in By itself: shut doors are walls to it.
func _opens_doors(id: String) -> bool:
	return not (enemies.has(id) and enemies[id].get("entry", {}).get("nd", 0))


func _order(id: String, from: Vector3, points: Array) -> Dictionary:
	return {"id": id, "from": Pathfind.to_list([from])[0], "path": Pathfind.to_list(points)}


# "Moving 3 creatures. Locked door "vault": 1 stops there."
func _with_stops(text: String, stops: Dictionary) -> String:
	for why in stops:
		text += " %s: %d can't get there." % [why, stops[why]]
	return text.strip_edges()


# Marks on the map where a creature has to stop, gone after a while.
var stop_marks: Array = []
func _mark_stop(at: Vector3, why: String) -> void:
	for m in stop_marks:
		if is_instance_valid(m) and (m as Node3D).position.distance_to(at) < 0.7:
			return  # one mark for a crowd
	var mark := Node3D.new()
	mark.position = at + Vector3(0, 0.08, 0)
	var circle := Reach.make_ring()
	Reach.size_ring(circle, Vector3.ZERO, 0.45, 0.1)
	mark.add_child(circle)
	var label := Label3D.new()
	label.text = why
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.fixed_size = true
	label.pixel_size = 0.0012
	label.modulate = Color(1.0, 0.6, 0.45)
	label.position.y = 0.6
	mark.add_child(label)
	add_child(mark)
	stop_marks.append(mark)
	get_tree().create_timer(8.0).timeout.connect(func():
		if is_instance_valid(mark):
			mark.queue_free())


func _clear_stops() -> void:
	for m in stop_marks:
		if is_instance_valid(m):
			m.queue_free()
	stop_marks = []


# Whether enemy id can attack somebody at q from a spot (how far: the rules' word).
func _reaches(id: String, from: Vector3, q: Vector3) -> bool:
	var reach = enemy_ranges.get(id)
	if not reach is Dictionary:
		reach = {"sight": true, "bands": [{"to": 1}]}  # nothing known: go up close
	return Reach.judge(reach, from.distance_to(q), not view.blocks_line(from, q))["ok"]


# Right click on a player or a creature (or Attack... then a click): the selected
# enemies attack them, from where they stand if they reach that far, else they go there first.
func _order_attack(them: Dictionary) -> void:
	if not can_defend:
		_gm_status("There are no attack rules for this game system.")
		return
	var ids := _orderable()
	if them.has("id"):
		ids.erase(them["id"])  # a creature never attacks itself
	if ids.is_empty():
		_gm_status("Pick who attacks first, then click whom.")
		return
	var att: Variant = them["userId"] if them.has("userId") else {"id": them["id"]}
	var q: Vector3 = (_node_of(them) as Node3D).position
	var orders := []
	var walk := []
	for id in ids:
		var here: Vector3 = (enemies[id]["node"] as Node3D).position
		if _reaches(id, here, q):
			orders.append({"id": id, "path": [], "attack": att, "light": _light_pair(here, q)})
		else:
			walk.append(id)
	var name := str(others[them["userId"]].get("name", "the player")) if them.has("userId") else str(enemies[them["id"]].get("name", "the creature"))
	var text := "Attacking %s ..." % name
	if walk.is_empty():
		_send_orders(orders, text)
		return
	var here := loaded_scene
	var no := _new_order(ids)
	var pf := Pathfind.new(view)
	var ok := await pf.ready(get_tree(), not walk.all(_opens_doors))
	walk = walk.filter(func(i): return enemies.has(i))
	if not ok or here != loaded_scene or _node_of(them) == null:
		return
	_clear_stops()
	_work_from = Time.get_ticks_msec()
	q = (_node_of(them) as Node3D).position
	var standing := _standing(pf, walk)
	pf.doors = walk.any(_opens_doors)
	var free := pf.places(q, walk.size() * 2 + 8, standing)
	var ends := standing.duplicate()
	var stops := {}
	walk.sort_custom(func(a, b): return _node_pos(a).distance_squared_to(q) < _node_pos(b).distance_squared_to(q))
	for id in walk:
		if not enemies.has(id):
			continue  # gone while the ways were worked out
		var from := _node_pos(id)
		# The nearest free spot it can attack from; without one it goes close.
		var good := free.filter(func(p): return _reaches(id, p, q))
		var dest = _take_nearest(good if not good.is_empty() else free, from if not good.is_empty() else q)
		if dest == null:
			stops["No room there"] = int(stops.get("No room there", 0)) + 1
			continue
		free.erase(dest)
		pf.doors = _opens_doors(id)
		var way := pf.find(from, dest, standing)
		var path: Array = way["points"]
		if good.is_empty():
			# On stairs and steep ground the places round them can be too far:
			# straight up to them then, as far as it needs to go.
			var up := pf.find(from, q, standing)
			var near := _until_in_reach(id, from, up["points"], q, 0.2)
			if not near.is_empty() and _reaches(id, near[-1], q) and not _taken(near[-1], ends, pf):
				way = up
				path = near
		# One that shoots stops as soon as it can.
		if Reach.farthest(enemy_ranges.get(id)) > STOP_EARLY:
			path = _until_in_reach(id, from, path, q)
		var end: Vector3 = path[-1] if not path.is_empty() else from
		var order := _order(id, from, path)
		if _reaches(id, end, q):
			order["attack"] = att
			order["light"] = _light_pair(end, q)
		elif not way["reached"]:
			var why := pf.why(way)
			stops[why] = int(stops.get(why, 0)) + 1
			_mark_stop(end, why)
			path = _beside(pf, from, way, ends, standing)["points"]
			order = _order(id, from, path)
		else:
			stops["No room to attack from"] = int(stops.get("No room to attack from", 0)) + 1
		end = path[-1] if not path.is_empty() else from
		ends[Vector2(end.x, end.z)] = pf._level_at(end)
		if not path.is_empty() or order.has("attack"):
			orders.append(order)
		await _breathe()
		if here != loaded_scene:
			return
	orders = orders.filter(func(o): return _order_of.get(o["id"]) == no)
	_send_orders(orders, _with_stops(text if orders.any(func(o): return o.has("attack")) else "", stops))


func _node_pos(id: String) -> Vector3:
	return ((enemies[id] if enemies.has(id) else others[id])["node"] as Node3D).position


# The way up to the first place on it from which enemy id reaches somebody at q.
func _until_in_reach(id: String, from: Vector3, path: Array, q: Vector3, step := 1.0) -> Array:
	var out: Array = []
	var at := from
	for p in path:
		var n := maxi(1, ceili(at.distance_to(p) / step))
		for k in range(1, n + 1):
			var s: Vector3 = at.lerp(p, float(k) / n)
			if _reaches(id, s, q):
				out.append(s)
				return out
		out.append(p)
		at = p
	return out


# Whether another creature stands or will stop there (ends: Vector2 -> level).
static func _taken(at: Vector3, ends: Dictionary, pf: Pathfind) -> bool:
	return Pathfind._crowded(Vector2(at.x, at.z), ends, pf._level_at(at), Pathfind.BODY * 2.0)


# The level (height) those creatures stand on.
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
	var ids := selection.filter(func(i): return enemies.has(i) and (i == turn_enemy or not enemies[i]["dead"]))
	if ids.is_empty():
		_gm_status("Select enemies first (click one, or drag a box).")
	elif turn_on:
		# Turn-based: of those in the fight, only the one whose turn it is acts.
		var free := ids.filter(func(i): return i == turn_enemy or not _in_fight("e:" + i))
		if free.is_empty():
			roll_log.note("Turn-based: it isn't their turn.")
		return free
	return ids


# Light where the enemy attacks from and where the player stands (see main.light_pair).
func _light_pair(a: Vector3, b: Vector3) -> Dictionary:
	return {"a": view.fx.light_at(a), "b": view.fx.light_at(b), "los": not view.blocks_line(a, b),
		"dark": view.fx.dark_between(a, b), "dist": snappedf(a.distance_to(b), 0.01),
		"in": [view.fx.weather.inside(a), view.fx.weather.inside(b)]}


func _send_orders(orders: Array, text: String) -> void:
	# (a hundred at a time: a message can't be endlessly long)
	for i in range(0, orders.size(), 100):
		_send_here({"type": "enemy-orders", "orders": orders.slice(i, i + 100)})
	_gm_status(text)


# y = -INF keeps the enemy on the level it stands on (turning it); dragging puts it on the edited level.
# turn: it only turns, wherever it is on its way.
func _send_move(id: String, cell: Vector2, rot: float, y := -INF, turn := false) -> void:
	if y == -INF:
		y = snappedf((enemies[id]["node"] as Node3D).position.y, 0.05) if enemies.has(id) else view.edit_level
	send.call({"type": "enemy-move", "id": id, "x": cell.x, "z": cell.y, "rot": rot, "y": y, "turn": turn})


func _select(id: String) -> void:
	picked_players = []  # an enemy pick (or none) replaces a picked player
	selected_player = ""
	selected_id = id
	if id != "" and not selection.has(id):
		selection = [id]
	if id == "":
		selection = []
		_ask_abilities()
		_show_sheet()
		return
	var en: Dictionary = enemies[id]
	hp_spin.value = int(en["hp"])
	height_spin.value = int(en.get("height", 50))
	_show_sheet()
	send.call({"type": "enemy-sheet", "id": id})
	_ask_abilities()


func _update_gm(_delta: float) -> void:
	_update_reach()
	behave.update_marks()
	if edit_mode:
		return
	if selection.any(func(i): return not enemies.has(i)) or picked_players.any(func(i): return not others.has(i)):
		_set_selection(selection, picked_players)  # some were removed, or gone with the scene
	_update_fight_list()
	ring.visible = false
	var picked := selection + picked_players
	while rings.size() < picked.size():
		var r := MeshInstance3D.new()
		r.mesh = ring.mesh
		r.material_override = preview_mat
		add_child(r)
		rings.append(r)
	for i in rings.size():
		var r: MeshInstance3D = rings[i]
		r.visible = i < picked.size()
		if r.visible:
			r.position = _node_pos(picked[i]) + Vector3(0, 0.03, 0)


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
	# The nearest free square around it.
	for r in range(1, 4):
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var n := c + Vector2i(dx, dz)
				var ey: float = snappedf((en["node"] as Node3D).position.y, 0.05)
				if taken.has(n) or not (view.has_floor(Vector2(n), ey) if view.hollow.is_empty() else view.is_free(Vector2(n), ey, (en["node"] as Node3D).position)):
					continue
				var copy := {"draw": en.get("drawn", false), "type": en["kind"], "model": en.get("model", ""), "x": n.x, "z": n.y, "rot": en["rot"], "y": snappedf(view.floor_under(Vector2(n), ey), 0.01),
					"attitude": ["enemy", "neutral", "friendly"][clampi(int(en.get("attitude", -1)), -1, 1) + 1]}
				if str(en.get("lk", "")) != "" and enemy_looks.has(selected_id):
					copy["look"] = creature_look.call(selected_id)  # a dressed NPC keeps its clothes
				elif en.get("own_height", false):
					copy["h"] = int(en["height"])
				if en.get("hand_height", false):
					copy.merge({"h": int(en["height"]), "tall": true}, true)
				copy["lively"] = en["node"].lively
				copy["groups"] = _groups_in({"id": selected_id})
				if behave.known.get(selected_id, {}).get("own") is Dictionary:
					copy["behave"] = behave.known[selected_id]["own"]
				_send_here({"type": "enemy-place", "enemies": [copy]})
				return
	_gm_status("No free square next to it.")


# A character somebody joined with stays while they are here; the others the GM can take out, and the dead.
func _can_remove(key: String) -> bool:
	return others.has(key) and (str(others[key].get("down", "")) == "dead" or bool(others[key].get("away", false)) or bool(others[key].get("extra", false)))


func _on_delete() -> void:
	var folk := picked_players.filter(func(i): return others.has(i))
	for who in folk:
		var who_name := str(others[who].get("name", "?"))
		if not _can_remove(who):
			_gm_status("%s's player joined with this character and is connected: only a disconnected player's character, a further one or a dead one can be removed." % who_name)
			continue
		_gm_status(("Removing the body of %s." if str(others[who].get("down", "")) == "dead" else "Removing %s. The character comes back when the player plays it again.") % who_name)
		send.call({"type": "player-remove", "userId": who})
	if selected_id == "" and not folk.is_empty():
		_set_selection([], folk.filter(func(i): return not _can_remove(i)))
		return
	if selected_id == "":
		_gm_status("Select an enemy first.")
		return
	send.call({"type": "enemy-delete", "ids": selection.duplicate() if not selection.is_empty() else [selected_id]})
	_set_selection([])


func _on_set_hp() -> void:
	get_viewport().gui_release_focus()
	for id in selection:
		send.call({"type": "enemy-hp", "id": id, "hp": int(hp_spin.value)})


func _on_edit_look() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies():
		return
	if selected_id == "" or not enemies.has(selected_id):
		_gm_status("Select a creature to dress.")
		return
	edit_look.call([selected_id] + selection.filter(func(i): return i != selected_id))


func _on_reset_look() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies():
		return
	if selected_id == "":
		_gm_status("Select a creature first.")
		return
	for id in (selection if not selection.is_empty() else [selected_id]):
		var model := str(enemies[id].get("model", "")) if enemies.has(id) else ""
		var object: bool = Avatar.ObjectFigure.is_object(model) and not Avatar.MODEL_CHOICES.has(model)
		send.call({"type": "enemy-look", "id": id, "look": Avatar.ObjectFigure.look_for(model) if object else null})


func _on_set_height() -> void:
	get_viewport().gui_release_focus()
	if selected_id == "":
		_gm_status("Select an enemy first.")
		return
	for id in (selection if not selection.is_empty() else [selected_id]):
		send.call({"type": "enemy-height", "id": id, "h": int(height_spin.value)})


# The height of the floor somebody put down at p stands on, for the build level lv. Houses on a hill stand
# at heights of their own: on the ground storey it is their floor, not the emptiness below it.
func floor_for(p: Vector2, lv: float) -> float:
	var y := view.floor_under(p, lv, true)
	if view.on_floor == null and not view.on_ramp and view._on_terrain(lv):
		y = view.ground_at(p, maxf(y, view.terrain_y(p)))  # (with the steps and slopes that lie on it)
	return snappedf(y, 0.01)


# The square a creature is put on with the mouse at a screen point, on the floor that is seen there.
func _creature_spot(screen: Vector2, plane: Vector3) -> Vector3:
	var seen = null if on_level else _floor_point(screen, true)
	var at: Vector3 = seen if seen != null else plane
	return _on_square(at, floor_for(Vector2(at.x, at.z), at.y))


# The middle of the square at p on the floor at y. In a carved cave only where a body fits there on
# that floor: else exactly at p, as close to the wall as one can stand.
func _on_square(p: Vector3, y: float) -> Vector3:
	var c := Vector2(_cell_of(p))
	var g := floor_for(c, y)
	if view.hollow.is_empty() or view.hollow.near(Vector2(p.x, p.z), y, 0.6) == -INF:
		return Vector3(c.x, g, c.y)
	var spot := Vector3(p.x, y, p.z)
	var to: Vector3 = view.spot_towards(spot, c)
	if Vector2(to.x, to.z).distance_to(c) < 0.02:
		return Vector3(c.x, to.y, c.y)
	return Vector3(snappedf(to.x, 0.01), snappedf(to.y, 0.01), snappedf(to.z, 0.01))


# The free squares of the level in shuffled order: inside its rooms and carved caves, or around the view centre where there are none
# (in_view: always near the view centre).
func free_cells(in_view := false) -> Array:
	var taken := _taken_cells()
	var free: Array = []
	var lv := view.edit_level
	if not view.hollow.is_empty():
		free = view.hollow.cells(lv)
	if free.is_empty() and view.shapes_at(lv).is_empty() and (absf(lv) < 0.01 or view._on_terrain(lv)):
		var c := _cell_of(focus)
		for dz in range(-6, 7):
			for dx in range(-6, 7):
				var q := c + Vector2i(dx, dz)
				var y := floor_for(Vector2(q), lv)
				if view.is_free(Vector2(q), y) and y > view.terrain_y(Vector2(q)) - 0.1:  # (not on the very edge of a house, with nothing below)
					free.append(q)
	else:
		var had := {}  # (rooms and caves can overlap)
		for q in free:
			had[q] = true
		# Squares inside rooms of this level (their centre on the floor, clear of the walls).
		for sh in view.shapes_at(lv):
			var r := Rect2(sh["outer"][0], Vector2.ZERO)
			for q in sh["outer"]:
				r = r.expand(q)
			for z in range(ceili(r.position.y), floori(r.end.y) + 1):
				for x in range(ceili(r.position.x), floori(r.end.x) + 1):
					if view.is_free(Vector2(x, z), lv) and (had.is_empty() or not had.has(Vector2i(x, z))):
						free.append(Vector2i(x, z))
	free = free.filter(func(c): return not taken.has(c))
	if in_view:
		var near := free.filter(func(q): return Vector2(q.x - focus.x, q.y - focus.z).length() < 8.0)
		if not near.is_empty():
			free = near
	free.shuffle()
	return free


# Scatter enemies over the free floor squares of the scene's rooms (or around the view
# centre if it has none).
func _on_generate() -> void:
	get_viewport().gui_release_focus()
	if not _can_edit_enemies(true):
		return
	if content.creature().is_empty():
		_gm_status("Pick a creature in the Library first.")
		return
	if content.look_missing():
		_gm_status("Choose which object they look like first (Tool settings).")
		return
	var free := free_cells()
	var lv := view.edit_level
	var n := mini(int(count_spin.value), free.size())
	if n == 0:
		_gm_status("No free squares left.")
		return
	var list := []
	for i in n:
		var c: Vector2i = free[i]
		var one: Dictionary = content.creature()  # (a random kind is drawn anew each time)
		one.merge({"x": c.x, "z": c.y, "rot": randf_range(-PI, PI), "y": floor_for(Vector2(c), lv)})
		list.append(one)
	_send_creature({"type": "enemy-place", "enemies": list})
	_gm_status("Placing %d creatures ..." % n)


# Edit > Remove all enemies.
func _on_remove_all() -> void:
	if not _can_edit_enemies():
		return
	if remove_dialog == null:
		remove_dialog = ConfirmationDialog.new()
		remove_dialog.title = "Remove all enemies"
		remove_dialog.ok_button_text = "Remove them"
		remove_dialog.confirmed.connect(func():
			_send_here({"type": "enemy-delete"})
			_set_selection([]))
		add_child(remove_dialog)
	remove_dialog.dialog_text = "Take all %d creatures out of '%s'? This can't be undone." % [enemies.size(), loaded_scene]
	remove_dialog.popup_centered()


# ---------------- Turn-based mode ----------------

func _on_turn_toggle() -> void:
	var on := turn_on or turn_paused
	turn_label.text = "Ending turn-based mode ..." if on else "Starting turn-based mode ..."
	if on:
		_send_here({"type": "turn-stop"})
		return
	var members: Array = others.keys().filter(func(u): return not fight_out.has(u)).map(func(u): return {"userId": u})
	var picked := selection.filter(func(i): return enemies.has(i) and not enemies[i]["dead"])
	members += enemies.keys().filter(func(i): return _with_player(i) and not picked.has(i)).map(func(i): return {"id": i})
	if picked.is_empty():
		_gm_status("No creature is selected, so only the players are in the fight. Put creatures in with the Combat window.")
	_send_here({"type": "turn-start", "members": members + picked.map(func(i): return {"id": i})})


# ---- Who is in the fight (Combat window) ----

# "p:<user id>" or "e:<token id>", for {userId} or {id}.
func _fight_key(o: Dictionary) -> String:
	return "p:" + str(o["userId"]) if str(o.get("userId", "")) != "" else "e:" + str(o.get("id", ""))


# A player's creature that follows them, or that they play: in the next fight, unless taken out.
func _with_player(id: String) -> bool:
	return bool(enemies[id].get("entry", {}).get("fo", 0)) and not enemies[id]["dead"] and not fight_out.has(id)


func _in_fight(key: String) -> bool:
	return turn_order.any(func(o): return _fight_key(o) == key)


# Everyone in the scene. While a fight runs: who is in it first, in turn order.
# Before one: in are the players and the creatures selected on the map.
func _update_fight_list() -> void:
	if fight_box == null or not fight_box.is_visible_in_tree():
		return
	var running := turn_on or turn_paused
	var rows := []  # [key, name, in, entry in the order, picked, selected]
	if running:
		for o in turn_order:
			var k := _fight_key(o)
			if (others if k.begins_with("p:") else enemies).has(k.substr(2)):
				var entry := str(o.get("entry", ""))
				rows.append([k, ("> " if turn_key == k + "|" + entry or turn_key == k + "|" else "") + str(o.get("name", "?")), true, entry])
	for uid in others:
		if not running or not _in_fight("p:" + uid):
			rows.append(["p:" + uid, str(others[uid].get("name", "?")), not running and not fight_out.has(uid), ""])
	for id in enemies:
		if not enemies[id]["dead"] and (not running or not _in_fight("e:" + id)):
			rows.append(["e:" + id, str(enemies[id]["name"]), not running and (selection.has(id) or _with_player(id)), ""])
	# Whoever is selected on the map by themselves is picked here too.
	var one := "e:" + str(selection[0]) if selection.size() == 1 and picked_players.is_empty() else "p:" + str(picked_players[0]) if picked_players.size() == 1 and selection.is_empty() else ""
	if one != fight_map_pick:
		fight_map_pick = one
		if one != "" and one != fight_pick[0]:
			fight_pick = [one, ""]
	if fight_pick[0] != "" and not rows.any(func(r): return r[0] == fight_pick[0] and r[3] == fight_pick[1]):  # (its first turn, or it left)
		var first := rows.filter(func(r): return r[0] == fight_pick[0])
		fight_pick = [fight_pick[0], first[0][3]] if not first.is_empty() else [one, ""]
	for r in rows:
		var id: String = r[0].substr(2)
		r.append(r[0] == fight_pick[0] and r[3] == fight_pick[1])
		r.append(selection.has(id) or picked_players.has(id))
	fight_buttons.visible = running
	pick_box.visible = turn_on
	pick_label.visible = turn_on
	if turn_on:
		var who = (others if fight_pick[0].begins_with("p:") else enemies).get(fight_pick[0].substr(2)) if fight_pick[0] != "" else null
		pick_label.text = "Picked: " + str(who.get("name", "?")) if who is Dictionary else "Pick somebody in the list or on the map to change the order or let them act now."
		for c in pick_box.get_children():
			c.disabled = not who is Dictionary
		easy_check.set_pressed_no_signal(who is Dictionary and int(who.get("entry", who).get("eg", 0)) == 1)
		for i in 4:
			order_buttons[i].visible = fight_pick[1] != "" and (i < 3 or turn_order.filter(func(o): return _fight_key(o) == fight_pick[0]).size() > 1)
	var now := str(rows)
	if now == fight_shown:
		return
	fight_shown = now
	for c in fight_box.get_children():
		fight_box.remove_child(c)
		c.queue_free()
	for r in rows:
		var key: String = r[0]
		var row := HBoxContainer.new()
		fight_box.add_child(row)
		var b := _button(row, "In" if r[2] else "Out", _set_in_fight.bind([key], not r[2]))
		b.toggle_mode = true
		b.set_pressed_no_signal(r[2])
		b.custom_minimum_size.x = 46
		b.tooltip_text = "Click to take them out of the fight." if r[2] else "Click to put them in the fight."
		var l := _button(row, r[1], func():
			fight_pick = [key, r[3]]
			_update_fight_list())
		l.alignment = HORIZONTAL_ALIGNMENT_LEFT
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.flat = not r[4]
		l.tooltip_text = "Click to pick them, for the buttons below."
		if r[5]:
			l.modulate = Color(1, 0.9, 0.5)  # selected on the map


func _set_in_fight(keys: Array, on: bool) -> void:
	fight_shown = ""  # the buttons follow what really happened
	if turn_on or turn_paused:
		_send_here({"type": "turn-members", ("add" if on else "remove"): keys.map(func(k): return {("userId" if k.begins_with("p:") else "id"): k.substr(2)})})
		return
	for k in keys:
		var id: String = k.substr(2)
		if k.begins_with("e:"):
			var its: bool = enemies.has(id) and bool(enemies[id].get("entry", {}).get("fo", 0))
			if on:
				fight_out.erase(id)
			elif its:
				fight_out[id] = true
			if on and its:
				continue
			var sel := selection.duplicate()
			sel.erase(id)
			if on:
				sel.append(id)
			_set_selection(sel, picked_players)
		elif on:
			fight_out.erase(id)
		else:
			fight_out[id] = true


func _on_fight_selected(on: bool) -> void:
	var keys := selection.map(func(i): return "e:" + i) + picked_players.map(func(i): return "p:" + i)
	if keys.is_empty():
		_gm_status("Select somebody on the map first.")
		return
	_set_in_fight(keys, on)


# The movement left of whoever has the turn (turn-state).
func _show_left(msg: Dictionary) -> void:
	var cur = msg.get("current")
	left_box.visible = turn_on and cur is Dictionary and not (cur as Dictionary).is_empty()
	turn_allowance = float(msg.get("allowance", 0.0))
	turn_used = float(msg.get("used", 0.0))
	left_off.set_pressed_no_signal(turn_allowance > 100000.0)
	left_spin.editable = not left_off.button_pressed
	left_speed.clear()
	for s in msg.get("speeds", []):
		left_speed.add_item(str(s.get("name", "")))
		left_speed.set_item_metadata(-1, str(s.get("id", "")))
		if str(s.get("id", "")) == str(msg.get("speed", "")):
			left_speed.select(left_speed.item_count - 1)
	left_speed.visible = left_speed.item_count > 1
	_fill_left()


func _fill_left() -> void:
	if not left_spin.get_line_edit().has_focus():
		left_spin.set_value_no_signal(0.0 if left_off.button_pressed else maxf(turn_allowance - turn_used, 0.0) * Models.SQUARE)


func _on_act_now() -> void:
	if fight_pick[0] == "":
		return
	_send_here({"type": "turn-act", "who": {("userId" if fight_pick[0].begins_with("p:") else "id"): fight_pick[0].substr(2)}, "free": act_free.button_pressed})
	act_free.button_pressed = false


# Up, down, again (one more turn a round) or drop, for the turn that is picked in the list.
func _on_order(how: String) -> void:
	if fight_pick[1] != "":
		_send_here({"type": "turn-order", "entry": fight_pick[1], "how": how})


func _on_turn_next() -> void:
	if turn_paused:
		_gm_status("This fight is paused until players are back in the scene.")
		return
	if not turn_on:
		_status("Turn-based mode is off (%s starts it)." % InputActions.key_text("turn_toggle"))
		return
	_send_here({"type": "turn-next", "turnId": turn_id})


# Right-drag takes the last effect placed on a square (they stack).
func _erase_top_effect(c: Vector2i) -> bool:
	var keys := view.effects_at(c.x, c.y)
	if keys.is_empty():
		return false
	return view.remove_effect(c.x, c.y, str(view.effects[keys[-1]]["kind"]), view.effects[keys[-1]]["y"])


# Where an effect goes: on whatever is seen there that faces up, a chimney or a roof too, else on the floor.
func _effect_point(screen: Vector2):
	if on_level:
		return _surface_point(screen)
	var hit := view.surface_hit(camera.project_ray_origin(screen), camera.project_ray_normal(screen))
	if not hit.is_empty() and (hit["normal"] as Vector3).y > 0.3:
		return hit["position"]
	return _place_point(screen)


# The height kept with an effect: that of what was clicked, 0 = the ground, which it follows.
func _effect_height(c: Vector2i, on: Vector3) -> float:
	var y = _square_height(c, on)
	var high: float = y if y is float else snappedf(on.y, 0.01)
	var ground: float = view.terrain_y(Vector2(c)) if y is float else view.terrain_y(Vector2(on.x, on.z))
	return high if absf(high - ground) > 0.02 else 0.0


# ---------------- Triggers and checkpoints (scene edit mode) ----------------

func _flat_mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.no_depth_test = false
	return m


func _build_trigger_ui() -> void:
	var box := _part(tool_box)
	tool_parts["trigger"] = box
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL  # the script gets what room there is
	var row := HBoxContainer.new()
	box.add_child(row)
	trig_list = OptionButton.new()
	trig_list.focus_mode = Control.FOCUS_NONE
	trig_list.fit_to_longest_item = false
	trig_list.clip_text = true
	trig_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trig_list.tooltip_text = "The trigger you paint and write. Squares: how big its zone is."
	trig_list.item_selected.connect(func(i: int): _select_trigger(i))
	row.add_child(trig_list)
	_button(row, "New", _on_new_trigger).tooltip_text = "A new trigger, with a starting script."
	var remove := _button(row, "Delete", _on_delete_trigger)
	remove.tooltip_text = "Delete this trigger."
	trig_needs = [remove]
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
	trig_name.tooltip_text = "The trigger's name. A USES trigger's name is the hint players see."
	_trigger_reset_box(box, false)
	_label(box, "Script (type here, or add lines below)")
	trig_script = TextEdit.new()
	trig_script.tooltip_text = "What happens, line by line."
	trig_script.custom_minimum_size = Vector2(200, 170)
	trig_script.size_flags_vertical = Control.SIZE_EXPAND_FILL
	trig_script.text_changed.connect(func():
		if trig_index >= 0:
			triggers[trig_index]["script"] = trig_script.text
			trig_list.set_item_text(trig_index, _trigger_title(trig_index)))
	box.add_child(trig_script)
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Add")
	template_list = OptionButton.new()
	template_list.focus_mode = Control.FOCUS_NONE
	template_list.fit_to_longest_item = false
	template_list.clip_text = true
	template_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	template_list.tooltip_text = "Every kind of line there is; it goes in the box below, where you can change it."
	for t in trigger_templates:
		template_list.add_item(t)
	template_list.item_selected.connect(_on_template)
	row.add_child(template_list)
	row = HBoxContainer.new()
	box.add_child(row)
	template_line = LineEdit.new()
	template_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	template_line.text = _template_text(0)
	template_line.tooltip_text = "The line to add; change it first if you like."
	template_line.text_submitted.connect(func(_t): _on_add_line())
	row.add_child(template_line)
	trig_needs.append(_button(row, "Add line", _on_add_line))
	trig_needs[-1].tooltip_text = "Puts it under the line the cursor is on."
	template_name = OptionButton.new()
	template_name.focus_mode = Control.FOCUS_NONE
	template_name.fit_to_longest_item = false
	template_name.clip_text = true
	template_name.tooltip_text = "Who or what the line is about: the creatures and characters in this scene, its named objects and its checkpoints. Distances are measured to where they are at that moment."
	template_name.visible = false
	template_name.item_selected.connect(func(_i): template_line.text = _template_text(template_list.selected))
	box.add_child(template_name)
	template_group = OptionButton.new()
	template_group.focus_mode = Control.FOCUS_NONE
	template_group.fit_to_longest_item = false
	template_group.clip_text = true
	template_group.tooltip_text = "Which group the line is about. IN = those in it, NOT IN = everyone but those. Several: IN \"Rats\" OR \"Bats\".\nPick creatures or characters, then Selection > Groups... to make groups."
	template_group.visible = false
	template_group.item_selected.connect(func(_i): template_line.text = _template_text(template_list.selected))
	box.add_child(template_group)
	template_sound = OptionButton.new()
	template_sound.focus_mode = Control.FOCUS_NONE
	template_sound.fit_to_longest_item = false
	template_sound.clip_text = true
	template_sound.tooltip_text = "Which sound or playlist the line is about. More of them: the button below, the Music window, or Foundry."
	template_sound.visible = false
	template_sound.item_selected.connect(func(_i): _on_template(template_list.selected))
	box.add_child(template_sound)
	template_upload = VBoxContainer.new()
	template_upload.visible = false
	box.add_child(template_upload)
	_button(template_upload, "Upload sound files...", func():
		var kind: String = trigger_templates[template_list.selected].get_slice(" ", 0)
		uploader.pick("sound", {"line": true} if kind == "SOUND" else {"layer": kind.to_lower()})).tooltip_text = \
			"Sound files from this computer (.ogg, .mp3, .wav), as many as you like. They are saved in Foundry, and from then on in the list above."
	row = HBoxContainer.new()
	box.add_child(row)
	var check := _button(row, "Check script", _on_check_script)
	trig_needs.append(check)
	check.tooltip_text = "Looks for mistakes."
	trig_script.set_meta("submit_button", check)
	trig_result = _label(box, "")
	trig_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	box = _part(tool_box)
	tool_parts["checkpoint"] = box
	row = HBoxContainer.new()
	box.add_child(row)
	_label(row, "Next name")
	cp_name = LineEdit.new()
	cp_name.placeholder_text = "e.g. Start"
	cp_name.tooltip_text = "The name scripts use: TELEPORT \"Start\". Empty: it gets a number."
	cp_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cp_name)
	cp_label = _label(box, "")
	cp_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_refresh_trigger_ui()


# A kind of line was picked, or the sound it is about.
func _on_template(i: int, pick := "") -> void:
	var t: String = trigger_templates[i]
	template_sound.visible = t.contains("\"Sound\"") or t.begins_with("SOUND")
	template_upload.visible = template_sound.visible
	if template_sound.visible:
		var was = template_sound.get_selected_metadata()
		template_sound.clear()
		for e in mixer.script_choices(t.get_slice(" ", 0)):
			template_sound.add_item(e[0])
			template_sound.set_item_metadata(template_sound.item_count - 1, e[1])
			if e[1] == (pick if pick != "" else was):
				template_sound.select(template_sound.item_count - 1)
		template_sound.disabled = template_sound.item_count == 0
		if template_sound.disabled:
			template_sound.add_item("No sounds in Foundry's playlists yet.")
	template_group.visible = t.contains("\"Group\"")
	if template_group.visible:
		var was = template_group.get_selected_metadata()
		template_group.clear()
		for g in groups:
			template_group.add_item(str(g[1]))
			template_group.set_item_metadata(-1, str(g[1]))
			if str(g[1]) == was:
				template_group.select(template_group.item_count - 1)
		template_group.disabled = groups.is_empty()
		if groups.is_empty():
			template_group.add_item("No groups yet: Selection > Groups...")
	template_name.visible = t.contains("\"Name\"")
	if template_name.visible:
		var was = template_name.get_selected_metadata()
		template_name.clear()
		for n in _names_for(t):
			template_name.add_item(n[0])
			template_name.set_item_metadata(-1, n[1])
			if n[1] == was:
				template_name.select(template_name.item_count - 1)
		template_name.disabled = template_name.item_count == 0
		if template_name.disabled:
			template_name.add_item("Nobody has a name here yet.")
	template_line.text = _template_text(i)


# Whom or what that kind of line can be about: [what the list says, the name].
func _names_for(t: String) -> Array:
	var out: Array = behave.names()
	if t.contains(" OF \"") or t.begins_with("MOVE") or t.begins_with("PATROL") or t.begins_with("HALT"):
		for id in view.props:
			var n := str(view.props[id].get("name", ""))
			if n != "":
				out.append([n + " (object)", n])
	if t.contains(" OF \""):
		for c in checkpoints:
			out.append([str(c["name"]) + " (checkpoint)", str(c["name"])])
	return out


# There are more sounds to choose from (pick = the one to take).
func refresh_template(pick := "") -> void:
	if template_sound.visible:
		_on_template(template_list.selected, pick)


# The builder's line, with real names filled in where it can.
func _template_text(i: int) -> String:
	var t: String = trigger_templates[i]
	if t.contains("\"Group\"") and template_group.get_selected_metadata() != null:
		t = t.replace("\"Group\"", "\"%s\"" % template_group.get_selected_metadata())
	if t.begins_with("TELEPORT") and not checkpoints.is_empty():
		return "TELEPORT \"%s\"" % checkpoints[0]["name"]
	if t.contains("\"Door\""):
		for info in view.door_info:
			if info["name"] != "" and info["k"] != "gap":
				return t.replace("\"Door\"", "\"%s\"" % info["name"])
	if t.contains("\"Sound\"") and template_sound.get_selected_metadata() != null:
		return t.replace("\"Sound\"", template_sound.get_selected_metadata())
	if t.begins_with("SOUND") and template_sound.get_selected_metadata() != null:
		return "SOUND " + template_sound.get_selected_metadata() + t.trim_prefix("SOUND bell")
	if t.contains("\"Name\"") and template_name.get_selected_metadata() != null:
		var at := t.rfind("\"Name\"")  # (of two, the second)
		t = t.left(at) + "\"%s\"" % template_name.get_selected_metadata() + t.substr(at + 6)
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


# with_list: for Play mode, where no other list of the triggers shows.
func _trigger_reset_box(box: Node, with_list: bool) -> void:
	var r := TriggerReset.new()
	box.add_child(r)
	r.setup(self, with_list)
	trig_resets.append(r)


# Names, zones and who set them off stay as they are in the text boxes: only the lists change.
func _show_trigger_state() -> void:
	for i in mini(trig_list.item_count, triggers.size()):
		trig_list.set_item_text(i, _trigger_title(i))
	for r in trig_resets:
		r.refresh()


func _on_check_script() -> void:
	if trig_index < 0:
		trig_result.text = "No trigger selected."
		return
	trig_result.text = "Checking ..."
	send.call({"type": "logic-check", "name": triggers[trig_index]["name"],
		"script": trig_script.text, "checkpoints": checkpoints})


# The areas of difficult ground come after the triggers in the list (dm_hard_ground.gd).
func trig_count() -> int:
	for i in triggers.size():
		if triggers[i].has("f"):
			return i
	return triggers.size()


func _on_new_trigger() -> void:
	var n := trig_count() + 1
	if triggers.size() >= n:
		builder.clear_selection()
	triggers.insert(n - 1, {
		"id": "t%d%d" % [Time.get_unix_time_from_system(), randi() % 100000],
		"name": "Trigger %d" % n, "cells": {},
		"script": "WHEN player ENTERS\nSAY \"Something stirs.\"\n",
	})
	trig_index = n - 1
	_set_tool("trigger")
	_refresh_trigger_ui()
	trig_result.text = "Drag over the map to paint its zone, then write the script."


func _on_delete_trigger() -> void:
	if trig_index < 0:
		return
	triggers.remove_at(trig_index)
	builder.clear_selection()
	trig_index = mini(trig_index, trig_count() - 1)
	_refresh_trigger_ui()


func _select_trigger(i: int) -> void:
	trig_index = i
	_refresh_trigger_ui()


# WHEN player WITHIN 3 OF "Name" WHEN scene STARTS and WHEN time 18:00 go off without painted squares.
static func _needs_no_zone(script: String) -> bool:
	for l in script.to_upper().split("\n"):
		if l.strip_edges().begins_with("WHEN"):
			return l.contains(" WITHIN ") or l.contains(" BEYOND ") or l.contains(" STARTS") or l.contains(" TIME ")
	return false


func _trigger_title(i: int) -> String:
	var t: Dictionary = triggers[i]
	var zone := "no zone needed" if t["cells"].is_empty() and _needs_no_zone(str(t["script"])) else "%d sq" % t["cells"].size()
	return "%s (%s)%s" % [t["name"] if t["name"] != "" else "?", zone, ", gone off" if trig_ran.has(t["id"]) else ""]


func _refresh_trigger_ui() -> void:
	trig_list.clear()
	for i in trig_count():
		trig_list.add_item(_trigger_title(i))
	var has := trig_index >= 0 and trig_index < trig_count()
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
	for b in trig_needs:
		b.disabled = not has
	var names := PackedStringArray()
	for c in checkpoints:
		names.append("%s (%d, %d)" % [c["name"], c["x"], c["z"]])
	cp_label.text = "Checkpoints: " + (", ".join(names) if not names.is_empty() else "none")
	for r in trig_resets:
		r.refresh()
	hard_ui.refresh()
	_redraw_logic()


func _paint_zone(c: Vector2i, add: bool, high = true) -> void:
	if trig_index < 0:
		if not add:
			return
		_on_new_trigger()
	var cells: Dictionary = triggers[trig_index]["cells"]
	var key := "%d,%d" % [c.x, c.y]
	if cells.has(key) == add and (not add or _same_height(cells[key], high)):
		return
	if add:
		cells[key] = high
	else:
		cells.erase(key)
	trig_list.set_item_text(trig_index, _trigger_title(trig_index))
	_redraw_logic()


static func _same_height(a, b) -> bool:
	return absf(a - b) < 0.5 if a is float and b is float else typeof(a) == typeof(b)


func _place_checkpoint(c: Vector2i, add: bool, high: float) -> void:
	var y = _square_height(c, Vector3(c.x, high, c.y))
	high = y if y is float else snappedf(high, 0.01)
	for i in checkpoints.size():
		if checkpoints[i]["x"] == c.x and checkpoints[i]["z"] == c.y and absf(checkpoint_height(checkpoints[i]) - high) < 1.0:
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
	checkpoints.append({"name": n, "x": c.x, "z": c.y, "y": high})
	cp_name.text = ""
	_refresh_trigger_ui()


func _redraw_logic() -> void:
	for ch in logic_root.get_children():
		ch.queue_free()
	if active:
		view.hard.set_areas(hard_ui.data())
	for t in hard_ui.areas():
		if not t["cells"].is_empty():
			var at: PackedStringArray = str(t["cells"].keys()[0]).split(",")
			var tag := _tag(DmHardGround.title(t), Vector3(int(at[0]), zone_height(t, t["cells"].keys()[0]) + 0.37, int(at[1])), DmHardGround.TEXT)
			logic_root.add_child(tag)
	for i in trig_count():
		var t: Dictionary = triggers[i]
		var first := true
		for key in t["cells"]:
			var xz: PackedStringArray = str(key).split(",")
			var m := MeshInstance3D.new()
			m.mesh = zone_mesh
			m.material_override = zone_mat_sel if i == trig_index else zone_mat
			m.position = Vector3(int(xz[0]), zone_height(t, key) + 0.07, int(xz[1]))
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
		m.position = Vector3(c["x"], checkpoint_height(c) + 0.08, c["z"])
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
	for t in triggers.slice(0, trig_count()):
		var cells := []
		for key in t["cells"]:
			var xz: PackedStringArray = str(key).split(",")
			cells.append([int(xz[0]), int(xz[1])] + ([t["cells"][key]] if t["cells"][key] is float else []))
		ts.append({"id": t["id"], "name": t["name"], "cells": cells, "script": t["script"]})
		if int(t.get("g", 0)) > 0:
			ts[-1]["g"] = int(t["g"])
		if zone_span(t):
			ts[-1]["lo"] = float(t.get("lo", 0.0))
			ts[-1]["hi"] = float(t["hi"])
	var out := {"triggers": ts, "checkpoints": checkpoints.duplicate(true)}
	if not joins.is_empty():
		out["joins"] = joins.duplicate(true)
	if triggers.size() > ts.size():
		out["ground"] = hard_ui.data()
	return out


func _set_logic(data) -> void:
	triggers = []
	checkpoints = []
	joins = []
	if data is Dictionary:
		if data.get("joins") is Array:
			joins = data["joins"].duplicate(true)
		for t in data.get("triggers", []):
			if not t is Dictionary:
				continue
			var cells := {}
			for c in t.get("cells", []):
				if c is Array and c.size() >= 2:
					cells["%d,%d" % [int(c[0]), int(c[1])]] = float(c[2]) if c.size() > 2 else true
			triggers.append({"id": str(t.get("id", "")), "name": str(t.get("name", "")),
				"cells": cells, "script": str(t.get("script", ""))})
			if int(t.get("g", 0)) > 0:
				triggers[-1]["g"] = int(t["g"])
			if zone_span(t):
				triggers[-1]["lo"] = float(t.get("lo", 0.0))
				triggers[-1]["hi"] = float(t["hi"])
		for c in data.get("checkpoints", []):
			if c is Dictionary:
				checkpoints.append({"name": str(c.get("name", "")), "x": int(c.get("x", 0)), "z": int(c.get("z", 0)),
						"y": maxf(float(c.get("y", 0.0)), 0.0) if (c.get("y") is float or c.get("y") is int) else 0.0})
				if int(c.get("g", 0)) > 0:
					checkpoints[-1]["g"] = int(c["g"])
		hard_ui.load_all(data.get("ground"))
	trig_index = 0 if trig_count() > 0 else -1
	trig_result.text = ""
	_refresh_trigger_ui()


# ---------------- Textures and objects (scene edit mode) ----------------

func _build_art_ui() -> void:
	brush_spin = SpinBox.new()  # the size the tools read; _build_brush_row puts it in the window
	brush_spin.min_value = 0.01
	brush_spin.step = 0.01
	brush_spin.custom_arrow_step = 1.0
	brush_spin.value = 1.0
	brush_spin.allow_greater = true
	brush_spin.tooltip_text = "How many squares across the brush is; for scattered objects, how wide the circle is.\nWhole squares, except on the ground with Snap to grid off."
	brush_spin.get_line_edit().focus_mode = Control.FOCUS_CLICK

	# Library, Scene mode: every texture and object.
	var box := _small_panel_box("dm.library", "Library")
	library_parts = {true: _part(box), false: _part(box)}
	for p in library_parts.values():
		p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	library = AssetBrowser.new()
	library.icon_of = _tex_icon
	library_parts[true].add_child(library)
	library.setup("all", "Search", 180.0)
	library.size_flags_vertical = Control.SIZE_EXPAND_FILL
	library.picked.connect(func(id: String):
		if library.picked_type == "object":
			_on_prop_picked(id)
		else:
			_on_texture_picked(id))
	_button(library_parts[true], "From my computer...", func(): _upload_for({"stickers": "sticker", "pictures": "picture"}.get(tool, "paint"))).tooltip_text = \
			"Copies a picture into Foundry's folder foundry3d-textures and picks it.\nFiles put in that folder by hand show in the list each time you enter Scene mode."

	# Tool settings: Surfaces
	var part := _part(tool_box)
	tool_parts["paint"] = part
	paint_look = TextureLook.new()
	part.add_child(paint_look)
	paint_look.setup(self, "No texture: a click takes the texture off", "No texture",
			"A click takes the texture off: walls and floors turn plain, objects get their own look back.", Callable())
	paint_look.use("stone")
	var row: Container = HFlowContainer.new()
	part.add_child(row)
	_label(row, "One click paints")
	scope_list = OptionButton.new()
	scope_list.focus_mode = Control.FOCUS_NONE
	for t in ["Brush", "Whole wall", "Whole room", "Whole scene"]:
		scope_list.add_item(t)
	InputActions.bind_text(scope_list, "tooltip_text", "How much one Paint click covers.\nBrush: the ground under the brush, or the metre of wall under the mouse (drag to paint more); of village walls one section's inside, outside or base.\nWhole wall: that straight stretch of wall. Whole room: the floor, or every wall, inside the walls around the spot.\nWhole scene: every floor or every wall.\nHolding {no_snap} paints the whole wall, {paint_room} the whole room.")
	row.add_child(scope_list)
	# Stickers
	tool_parts["stickers"] = _part(tool_box)
	stickers_ui.build(tool_parts["stickers"])
	# Pictures
	tool_parts["pictures"] = _part(tool_box)
	pictures_ui.build(tool_parts["pictures"])
	# Objects
	part = _part(tool_box)
	tool_parts["objects"] = part
	row = HBoxContainer.new()
	part.add_child(row)
	_look_button(row, "object", "Texture")
	row = HFlowContainer.new()
	part.add_child(row)
	_label(row, "Size")
	prop_size = SpinBox.new()
	prop_size.min_value = 0.01
	prop_size.allow_greater = true
	prop_size.step = 0.01
	prop_size.custom_arrow_step = 0.05
	prop_size.value = 1.0
	prop_size.get_line_edit().focus_mode = Control.FOCUS_CLICK
	prop_size.tooltip_text = "Size of the next object (Shift+wheel)."
	row.add_child(prop_size)
	_free_button(row, "Off: new objects lock to the surface under the mouse. On: they float at a height you set ({place_down} / {place_up}). {free_place} switches; the Select tool uses the same setting.")
	row = HFlowContainer.new()
	part.add_child(row)
	_label(row, "Mount")
	mount_pick = OptionButton.new()
	mount_pick.focus_mode = Control.FOCUS_NONE
	for t in ["Kind's own", "Base", "Back", "Top"]:
		mount_pick.add_item(t)
	mount_pick.tooltip_text = "Which side of the next object touches the surface under the mouse.\nBase: it stands (sticks out of a wall, hangs upside down from a ceiling).\nBack: it hangs on a wall facing out.\nTop: it hangs from a ceiling.\nKind's own: as set with Place surface, else what the object kind says (base unless set)."
	mount_pick.item_selected.connect(func(_i): _update_preview(get_viewport().get_mouse_position()))
	row.add_child(mount_pick)
	_place_button(row, func(): return [prop_kind, []])
	prop_block = CheckBox.new()
	prop_block.text = "Blocks movement"
	prop_block.tooltip_text = "Whether the next object, and the last placed or clicked one, stops walking."
	prop_block.focus_mode = Control.FOCUS_NONE
	prop_block.button_pressed = view.default_block(prop_kind)
	prop_block.toggled.connect(func(on: bool):
		if view.props.has(prop_named):
			view.set_prop_block(prop_named, on))
	part.add_child(prop_block)
	scatter_check = CheckBox.new()
	scatter_check.text = "Scatter"
	scatter_check.tooltip_text = "Click or drag to strew many objects at random inside the round brush."
	scatter_check.focus_mode = Control.FOCUS_NONE
	scatter_check.toggled.connect(func(on: bool):
		if on and brush_spin.value < 4.0:
			brush_spin.value = 4.0  # room for more than one
		scatter.show_mix()
		_show_tool_parts())
	part.add_child(scatter_check)
	# Effects
	part = _part(tool_box)
	tool_parts["effect"] = part
	row = HFlowContainer.new()
	part.add_child(row)
	_label(row, "Effect")
	effect_list = OptionButton.new()
	effect_list.focus_mode = Control.FOCUS_NONE
	effect_list.tooltip_text = "Which effect a click places."
	for k in Effects.SCENE_EFFECTS:
		effect_list.add_item(str(k).capitalize())
	row.add_child(effect_list)
	# Light and Sound: dm_fx.gd fills them
	tool_parts["light"] = _part(tool_box)
	tool_parts["sound"] = _part(tool_box)
	_fill_prop_list()
	_fill_textures([])
	view.tex.icon_loaded.connect(_on_tex_icon)
	view.tex.texture_loaded.connect(_on_tex_icon)


# A Free place switch (Select and Objects tools): all show and set one value.
func _free_button(parent: Node, tip: String) -> void:
	var b := Button.new()
	b.text = "Free place"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	InputActions.bind_text(b, "tooltip_text", tip)
	b.toggled.connect(_set_free_place)
	parent.add_child(b)
	free_buttons.append(b)


# Built-in textures, then the host's image files from Foundry.
func _fill_textures(files) -> void:
	if files is Array:
		tex_files = files
	var list := []
	for id in Textures.BUILT_IN:
		list.append({"id": id, "name": id, "label": Textures.label(id), "pack": "Built-in textures"})
	for id: String in Textures.library_ids():
		var stem := id.get_file().get_basename()
		list.append({"id": id, "name": stem, "label": stem, "pack": id.substr(5).get_slice("/", 0)})
	for f in tex_files:
		if f is String and Textures.is_valid_file(f):
			list.append({"id": "file:" + f, "name": f.get_basename(), "label": f.get_basename(), "pack": "Your files"})
	tex_ids = list.map(func(t): return t["id"])
	tex_list = list
	library.set_items(list, "texture")
	if look_browser != null:
		look_browser.set_items(list)
	for what in ["texture", "sky"]:
		if _browsers.has(what):
			_browse_items(what)
	view.tex.failed.clear()  # a new list retries files that failed before
	if builder != null:
		builder.sync_sky()
	if pending_texture in tex_ids:  # just uploaded
		match pending_slot:
			"sticker":
				stickers_ui.use(pending_texture)
			"picture":
				pictures_ui.use(pending_texture)
			"paint":
				paint_look.use(pending_texture)
			_:
				looks[pending_slot] = {"t": pending_texture, "s": 1.0, "r": 0, "c": "ffffff"}
				_show_look(pending_slot)
				if look_of == pending_slot:
					look_edit.set_spec(looks[pending_slot])
				else:
					look_changed.emit(pending_slot)
		pending_texture = ""


# A part of a panel that shows and hides as one.
func _part(box: Node) -> VBoxContainer:
	var part := VBoxContainer.new()
	part.add_theme_constant_override("separation", 5)
	box.add_child(part)
	return part


# A texture picked in the Library: the next sticker's picture, or the texture to paint
# with. The tool follows, except while Select has something the texture can go on.
func _on_texture_picked(id: String) -> void:
	if edit_mode and tool == "stickers":
		stickers_ui.use(id)
		return
	if edit_mode and tool == "pictures":
		pictures_ui.use(id)
		return
	paint_look.use(id)
	if edit_mode and tool != "paint":
		if tool == "select" and not builder.sel.is_empty():
			_status("%s: \"Paint it\" in Selection puts it on what is picked, Surfaces paints with clicks." % Textures.label(id))
		else:
			_set_tool("paint")


func _upload_for(slot: String) -> void:
	pending_slot = slot
	uploader.pick("texture")


# A button that shows what new walls, floors or objects look like; a click changes it.
func _look_button(parent: Node, slot: String, title: String) -> void:
	_label(parent, title)
	var b := _button(parent, "", _open_look.bind(slot))
	b.expand_icon = true
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.custom_minimum_size = Vector2(134, 32)
	b.tooltip_text = {"wall": "The texture new rooms, walls and roofs get.", "floor": "The texture new floors, ground and stairs get.",
			"object": "The texture new objects get. Original look: the one they come with.",
			"world": "What the ground is made of everywhere, as far as you can see, where nothing else has been laid.\nIn a travel scene: what lies on both sides of the path.",
			"cave": "The rock of all carved caves in this scene: walls and ceilings.", "cave_floor": "The floors of all carved caves in this scene.",
			"path": "What the path of this travel scene is made of.",
			"new_face": "The texture on both sides of new village walls, in place of the kit's own. The timber stays.\nOne side only: paint it with Surfaces.",
			"new_base": "The texture on the base of new village walls, in place of the kit's own.",
			"picked_face": "The texture on both sides of all picked village walls, in place of the kit's own. The timber stays.\nOne side only: pick wall sections and use Only one side, or paint it with Surfaces.",
			"picked_base": "The texture on the base of all picked village walls, in place of the kit's own."}[slot]
	b.set_meta("id", slot)
	look_buttons[slot] = b
	_show_look(slot)


func _show_look(slot: String) -> void:
	var b: Button = look_buttons.get(slot)
	if b == null:
		return
	var id := str(looks[slot].get("t", ""))
	b.text = Textures.label(id) if id != "" else _no_look(slot)
	b.icon = _tex_icon(id) if id != "" else null


func _no_look(slot: String) -> String:
	return {"object": "Original look", "wall": "Plain, no texture", "floor": "Plain, no texture", "world": "Plain, no texture", "path": "Plain, no texture", "cave": "Plain, no texture", "cave_floor": "Plain, no texture"}.get(slot, "The kit's own")


# The window that picks a look: the same texture list, with its tags.
func _open_look(slot: String) -> void:
	_make_look_popup()
	look_edit.visible = true
	look_title.text = {"wall": "New walls", "floor": "New floors", "object": "New objects", "world": "The world's ground", "path": "The path", "cave": "Walls of carved caves", "cave_floor": "Floors of carved caves", "new_face": "Face of new village walls",
			"new_base": "Base of new village walls", "picked_face": "Face of the picked village walls", "picked_base": "Base of the picked village walls"}[slot]
	if slot == "world":
		sync_world_look()
	look_edit.none_name = _no_look(slot)
	look_edit.set_spec(looks[slot])
	look_browser.set_current(look_edit.id)
	look_of = slot
	_popup_look(look_buttons[slot])


# Opens the picture browser (asset_viewer.gd) to choose for `title`: what = "texture", "object"
# or "sky"; now = what it has. done gets the id, "" for none (what that is called; "" = no such
# button). several: more than one can be used, done gets a list of ids.
func browse(what: String, title: String, now: String, done: Callable, none := "", several := false) -> void:
	if not _browsers.has(what):
		var b := AssetBrowser.new()
		b.visible = false
		add_child(b)
		b.setup("object" if what == "object" else "texture", "")
		b.picked.connect(func(id: String): _browse_done.call(b.picked_ids() if b.several else id))
		b.none_picked.connect(func(): _browse_done.call(""))
		b._group.select(1 if what == "sky" else 0)  # (skies have no tags)
		_browsers[what] = b
		_browse_items(what)
	var list = _browsers[what]
	list.asked = title
	list.none = none
	list.several = several
	list.set_current(now)
	_browse_done = done
	list.browse()


func _browse_items(what: String) -> void:
	match what:
		"texture":
			_browsers[what].set_items(tex_list, "", true)
		"object":
			_browsers[what].set_items(ObjectPicker.all(), "", true)
		"sky":
			var lib := Textures.library()
			var skies: Array = lib.keys().filter(func(id): return lib[id]["category"] == "sky")
			_browsers[what].set_items(skies.map(func(id): return {"id": id, "name": id.get_file().get_basename(), "label": id.get_file().get_basename(), "pack": "Skies"})
					+ tex_list.filter(func(t): return t["pack"] == "Your files"), "", true)


func _make_look_popup() -> void:
	look_of = ""
	if look_popup == null:
		look_popup = PopupPanel.new()
		add_child(look_popup)
		var back := StyleBoxFlat.new()
		back.bg_color = Color(0.09, 0.09, 0.1)
		back.border_color = Color(0.4, 0.42, 0.48)
		back.set_border_width_all(1)
		back.set_content_margin_all(10)
		look_popup.add_theme_stylebox_override("panel", back)
		var box := VBoxContainer.new()
		look_popup.add_child(box)
		look_title = _label(box, "")
		look_browser = AssetBrowser.new()
		look_browser.icon_of = _tex_icon
		box.add_child(look_browser)
		look_browser.setup("texture", "Search textures (name, tag or pack)", 260.0)
		look_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
		look_browser.set_items(tex_list)
		look_edit = TextureLook.new()
		box.add_child(look_edit)
		look_edit.setup(self, "", "No texture", "New things come without a texture; objects and village walls keep the look they come with.", func(): _upload_for(look_of))
		look_browser.picked.connect(func(id: String):
			look_edit.use(id))
		look_edit.changed.connect(func():
			if look_of != "":
				looks[look_of] = look_edit.spec()
				_show_look(look_of)
				look_changed.emit(look_of))
		GameWindow.keep_popup(look_popup, "gm.texture")


# Opens it under the button that asked.
func _popup_look(b: Control) -> void:
	var size := GameWindow.popup_size(look_popup, "gm.texture", Vector2i(40, 0))
	var at := Vector2i(b.get_screen_position() + Vector2(0, b.size.y))
	var room := Vector2i(get_viewport().get_visible_rect().size)
	look_popup.popup(Rect2i(at.clamp(Vector2i.ZERO, (room - size).max(Vector2i.ZERO)), size))
	await get_tree().process_frame  # its wrapped lines have their height now
	look_popup.position = look_popup.position.clamp(Vector2i.ZERO, (room - look_popup.size).max(Vector2i.ZERO))


# The mask (paint_mask.gd) that textures are being picked for on the map, or null.
func picking_mask():
	for m in masks:
		if m.picking():
			return m
	return null


func stop_picking() -> void:
	for m in masks:
		m.stop_picking()


# A texture's small picture, or null while it isn't ready (_on_tex_icon follows).
# The host's own files are only fetched when they are used, not for the list.
func _tex_icon(id: String) -> Texture2D:
	if id.begins_with("file:") and not id.contains("/") and not view.tex.has_image(id):
		return null
	return view.tex.icon_later(id)


func _on_tex_icon(id: String) -> void:
	library.icon_ready(id)
	stickers_ui.icon_ready(id)
	pictures_ui.icon_ready(id)
	if builder != null and id == str(view.sky.get("t", "")):
		builder.show_sky()
	if tool == "pictures" and prop_preview_kind == _prop_kind() and prop_preview_kind.ends_with("|" + id):
		prop_preview_kind = ""  # what is at the mouse was made without it
		_update_preview(get_viewport().get_mouse_position())
	for m in masks:
		m.icon_loaded(id)
	if generator != null:
		generator.show_textures(id)
	paint_look.icon_ready(id)
	if look_browser != null:
		look_browser.icon_ready(id)
		look_edit.icon_ready(id)
	for slot in look_buttons:
		if looks[slot].get("t", "") == id:
			_show_look(slot)


# The World window's Ground shows what the scene has.
func sync_world_look() -> void:
	looks["world"] = view.base.duplicate()
	_show_look("world")
	carver.sync_look()


func _on_world_look(slot: String) -> void:
	if slot == "world" and looks[slot] != view.base:
		undo_mark("Change ground")
		view.set_base(looks[slot].duplicate())
		undo_commit()


# What new walls, floors or objects look like.
func _new_spec(slot: String) -> Dictionary:
	return (looks[slot] as Dictionary).duplicate()


# Selection's "Paint it": the Surfaces texture on what Select picked.
func _paint_selection() -> void:
	builder._validate()
	var n := 0
	var spec: Dictionary = paint_look.spec()
	undo_mark("Paint picked things")
	for r in builder.sel:
		match r["t"]:
			"seg" when Models.is_kit(str(builder._wall_item(r).get("st", "plain"))):
				view.paint_kit_edges([r["edge"]], [0, 1], _kit_spec())
			"seg":
				view.set_piece_face([r["edge"]], -1, spec.duplicate())
			"room":
				view.set_room(r["i"], "f", spec.duplicate())
			"edge":
				view.set_room(r["i"], _wall_key(view.rooms[r["i"]]), spec.duplicate())
			"line", "end":
				view.lines[r["i"]][_wall_key(view.lines[r["i"]])] = spec.duplicate()
				view.request_rebuild()
			"prop":
				view.paint_prop(r["i"], spec.duplicate())
			"sticker":
				if not stickers_ui.paint_picked(int(r["i"]), spec):
					continue
			_:
				continue
		n += 1
	undo_commit()
	_status("Painted %d picked things." % n if n > 0 else "Pick walls, rooms, objects or stickers with Select first.")


# The Surfaces texture for a part of a village wall: "No texture" gives the kit's own look back.
func _kit_spec() -> Dictionary:
	var spec: Dictionary = paint_look.spec()
	return SceneView.KIT_OWN if spec.is_empty() else spec


# Where a room or free wall keeps the texture of its walls.
func _wall_key(wall: Dictionary) -> String:
	return "kf" if Models.is_kit(str(wall.get("st", "plain"))) else "w"


# Paints the object, wall or floor under the mouse; right click copies its texture.
# How far one click reaches is the Paint reach setting (Ctrl = whole room).
func _paint(screen: Vector2, ground, pick: bool) -> void:
	var target := _paint_target(screen, ground)
	if target.is_empty():
		return
	if pick:
		if painting == 2 and effect_placed:
			return
		effect_placed = true  # one pick per click
		paint_look.set_spec(target["spec"])
		library.set_current(paint_look.id, "texture")
		return
	var spec: Dictionary = paint_look.spec()
	var same := Textures.spec_key(target["spec"]) == Textures.spec_key(spec)
	var scope := _scope()
	if target["kind"] != "area-floor" and (scope == 0 or target["kind"] in ["prop", "wall"]) and smoother.kept(target["spec"]):
		ground_tools.lift()
		return
	var y := view.edit_level
	if target["kind"] != "area-floor":
		ground_tools.lift()
	match target["kind"]:
		"roof":
			var hit: Dictionary = target["hit"]
			if scope == 3:
				if not effect_placed:
					view.paint_all_roofs(spec)
					_status("Painted every roof and ceiling.")
				effect_placed = true
			elif same:
				return
			elif smoother.kept(target["spec"]):
				return
			elif hit.has("key"):
				view.paint_roof_square(hit["key"], spec)
			else:
				for r in hit["rooms"]:
					if view.may_paint(r["r"]):
						r["r"] = spec
				smoother.roof_laid([view.Regions.piece(hit["shape"]["outer"], hit["shape"]["holes"])], hit["y"])
				view.request_rebuild()
				_status("Painted the roof of that room, which is its ceiling too.")
		"prop":
			if not same:
				view.paint_prop(target["id"], spec)
			if view.paint_soft >= 0.0:
				view.set_prop_soft(target["id"], view.paint_soft)
		"wall":
			view.paint_wall(target["x"], target["z"], target["axis"], spec)
			var half := Vector2(0.5, 0.0) if target["axis"] == "x" else Vector2(0.0, 0.5)
			var mid := Vector2(target["x"], target["z"])
			for face in 2:
				view.soft_fx.wall_painted(mid - half, mid + half, 0.0, face, view.paint_soft, spec)
		"room-wall", "line-wall":
			if scope == 0:
				if not same:
					var wp: Dictionary = view.wall_parts[target["part"]]
					if target["kit"] >= 0:
						view.paint_kit_stretch(target["part"], view.kit_section(target["part"], _flat(target["point"])), [target["kit"]], _kit_spec())
						return
					var st := _wall_stretch(target)
					if st.y - st.x >= (wp["a"] as Vector2).distance_to(wp["b"]) - 0.01:
						view.paint_part_face(target["part"], target["face"], spec)
					else:
						view.paint_part_face(target["part"], target["face"], spec, st.x, st.y)
				return
			if effect_placed:
				return  # the bigger reaches paint once per click
			effect_placed = true
			if scope == 1 and view.paint_ok.is_valid():
				var n := 0
				for i in view.wall_parts.size():
					var wp: Dictionary = view.wall_parts[i]
					if SceneView._same_edge(wp["edge"], target["edge"]) and view.may_paint(view.soft_fx.look(i, target["face"], target["kit"])):
						n += 1
						if target["kit"] >= 0:
							view.paint_kit_stretch(i, [wp["a"], wp["b"]], [target["kit"]], _kit_spec())
						else:
							view.paint_part_face(i, target["face"], spec)
				if n == 0:
					_status("The mask protects all of that wall.")
			elif scope == 1 and target["kit"] >= 0:
				view.paint_kit_edges([target["edge"]], [target["kit"]], _kit_spec())
			elif scope == 1:
				view.set_piece_face([target["edge"]], target["face"], spec)
			elif scope == 3:
				view.paint_all_walls(spec, target["kit"] == 2)
				smoother.painted(true, spec)
				_status("Painted the base of every village wall." if target["kit"] == 2 else "Painted every wall.")
			else:
				# Whole room: every wall facing into the walled area on the
				# clicked side of this wall.
				var side := _wall_side(target, screen)
				var q := Vector2(target["point"].x, target["point"].z) + side * 0.4
				var res := view.fill_cells(q, y, false)
				if res["open"] or res["cells"].is_empty():
					var list: Array = view.rooms if target["kind"] == "room-wall" else view.lines
					var key: String = "kb" if target["kit"] == 2 else _wall_key(list[target["room"]])
					if smoother.kept(list[target["room"]].get(key, {})):
						return
					list[target["room"]][key] = spec
					if target["kind"] == "room-wall":
						smoother.painted(true, spec, [view.Regions.piece(list[target["room"]]["pts"])], list[target["room"]]["y"])
					view.request_rebuild()
					_status("No walled room on that side: painted the walls of that drawn room instead.")
				else:
					view.paint_walls_around(res["cells"], res["g"], y, spec, target["kit"] == 2)
					_status("Painted the walls of that room.")
		"area-floor":
			if scope == 0:
				ground_tools.stroke(_flat(ground), spec, y, true)
				return
			if effect_placed:
				return
			effect_placed = true
			if scope == 3:
				view.paint_all_floors(spec)
				smoother.painted(false, spec)
				sync_world_look()
				_status("Painted every floor and all of the ground.")
			else:
				ground_tools.paint_area(_flat(ground), spec, y)


# Paint, Brush: the metre of wall under the mouse, from x to y along it.
func _wall_stretch(target: Dictionary) -> Vector2:
	var wp: Dictionary = view.wall_parts[target["part"]]
	var a: Vector2 = wp["a"]
	var b: Vector2 = wp["b"]
	var length := a.distance_to(b)
	var pt := Vector2(target["point"].x, target["point"].z)
	var t0 := floorf(clampf((pt - a).dot((b - a) / maxf(length, 0.001)), 0.0, length))
	var t1 := t0 + 1.0
	if t0 < 0.3:
		t0 = 0.0
	if t1 > length - 0.3:
		t1 = length
	return Vector2(t0, t1)


# Paint, Whole room: which way the room lies from the wall that was hit.
func _wall_side(target: Dictionary, screen: Vector2) -> Vector2:
	var side: Vector2 = view.wall_parts[target["part"]]["front"]
	if target["face"] == 1:
		return -side
	if target["face"] != 0:
		var d := camera.project_ray_normal(screen)
		return Vector2(-d.x, -d.z).normalized()
	return side


func _scope() -> int:
	if Input.is_action_pressed("paint_room"):
		return 2
	if Input.is_action_pressed("no_snap"):
		return 1  # Alt: the whole wall (nothing snaps here)
	return maxi(scope_list.selected, 0) if scope_list != null else 0


func _floor_mode() -> int:
	return maxi(floor_mode_list.selected, 0) if floor_mode_list != null else 0


# What the Paint tool would hit: an object, else the wall, roof or ceiling the mouse ray
# meets first, else the floor or ground (null = none there). {} if nothing.
func _paint_target(screen: Vector2, ground, roofs := true) -> Dictionary:
	var id: int = picker.prop_at(screen, true)
	if id >= 0:
		return {"kind": "prop", "id": id, "spec": view.props[id]["spec"]}
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var best = null
	var best_d := INF
	var ground_d: float = from.distance_to(ground) + 0.01 if ground != null else INF
	var top := view.ceiling_hit(from, dir) if roofs else {}
	if not top.is_empty() and from.distance_to(top["point"]) < ground_d:
		ground_d = from.distance_to(top["point"]) - 0.01  # walls count only in front of it
	else:
		top = {}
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
	if best != null and best_d <= ground_d:
		return {"kind": "wall", "x": best["x"], "z": best["z"], "axis": best["axis"], "spec": best["spec"]}
	# Room walls (the ray's first hit), then floors and ground.
	var seg_hit := view.room_wall_hit(from, dir)
	if not seg_hit.is_empty() and from.distance_to(seg_hit["point"]) <= ground_d \
			and (best == null or from.distance_to(seg_hit["point"]) < best_d):
		var owner: Array = seg_hit["owner"]
		var list: Array = view.rooms if owner[0] == "room" else view.lines
		var part: Dictionary = view.wall_parts[seg_hit["part"]]
		var spec: Dictionary = list[owner[1]]["w"]
		if part.has("run"):
			# A village wall: on its top or ends the side the camera looks at counts.
			var face: int = seg_hit["face"]
			if face > 1:
				face = 0 if (part["front"] as Vector2).dot(Vector2(dir.x, dir.z)) < 0.0 else 1
			var kit := view.kit_part_at(seg_hit["part"], face, seg_hit["point"].y)
			return {"kind": owner[0] + "-wall", "room": owner[1], "spec": view.kit_look_at(seg_hit["part"], kit, _flat(seg_hit["point"])),
					"edge": part["edge"], "face": face, "part": seg_hit["part"], "point": seg_hit["point"], "kit": kit}
		var pi := view.piece_for(part["edge"])
		if pi >= 0 and not view.pieces[pi]["f"][seg_hit["face"]].is_empty():
			spec = view.pieces[pi]["f"][seg_hit["face"]]
		return {"kind": owner[0] + "-wall", "room": owner[1], "spec": spec, "edge": part["edge"], "face": seg_hit["face"],
				"part": seg_hit["part"], "point": seg_hit["point"], "kit": -1}
	if not top.is_empty():
		return {"kind": "roof", "spec": top["spec"], "hit": top, "point": top["point"]}
	var fs = view.floor_spec_at(Vector2(ground.x, ground.z), view.edit_level) if ground != null else null
	if fs != null:
		return {"kind": "area-floor", "spec": fs}
	return {}


static func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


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
	for b in free_buttons:
		(b as Button).set_pressed_no_signal(on)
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
	var sp = _object_point(screen)
	if sp == null:
		return {}
	var at := _prop_snap(sp)
	var flat := {"x": at.x, "z": at.z, "y": -INF, "h": free_h if free_place else 0.0, "rot": prop_rot, "rx": 0.0, "rz": 0.0}
	var pic: bool = tool == "pictures"
	if pic and _prop_kind() == "":
		return {}
	if free_place or on_level:
		if pic and pictures_ui.flat():
			var lying := _mount_basis(Vector3.UP, "back", pictures_ui.facing()).get_euler()
			flat.merge({"rot": lying.y, "rx": lying.x, "rz": lying.z, "m": "back"}, true)
		elif pic:
			flat["rot"] = wrapf(prop_rot + pictures_ui.facing(), -PI, PI)
		return flat
	var from := camera.project_ray_origin(screen)
	var dir := camera.project_ray_normal(screen)
	var hit := view.surface_hit(from, dir)
	var ceil = null  # the room whose hidden ceiling the object goes on
	var cave := view.hollow.ceiling(Vector2(sp.x, sp.z), sp.y) if view.hollow.through() and _hangs(_prop_kind()) and not pic else -INF
	if _hangs(_prop_kind()) and not pic and dir.y < 0.0 and not hit.is_empty():
		# Hanging things, seen from above: from the ceiling, which is under the roof pointed at or
		# hidden (Roofs off) over the floor pointed at. Never upside down on top of a roof.
		var q: Vector3 = hit["position"] if (hit["node"] as Node).has_meta("roof") else sp
		var over := view.ceiling_over(Vector2(q.x, q.z), view.edit_level)
		if not over.is_empty() and (not view.roofs_visible or (hit["node"] as Node).has_meta("roof")):
			ceil = _ceiling_shape(Vector2(q.x, q.z))
			if ceil != null:
				hit = {"position": Vector3(q.x, float(over[0]) - float(over[1]), q.z), "normal": Vector3.DOWN}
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
		elif ceil == null and _hangs(_prop_kind()) and not pic:
			# Hanging things: from the ceiling above the floor spot pointed at.
			ceil = _ceiling_shape(Vector2(sp.x, sp.z))
			if ceil != null:
				hit = {"position": Vector3(sp.x, _ceiling_y(ceil) - _bumps_down(Vector2(sp.x, sp.z)), sp.z), "normal": Vector3.DOWN}
	if ceil == null and cave > -INF:  # (one looks into carved caves from above)
		hit = {"position": Vector3(sp.x, cave, sp.z), "normal": Vector3.DOWN}
	if hit.is_empty():
		return flat
	var n: Vector3 = hit["normal"]
	if ceil == null and cave == -INF and n.dot(dir) > 0.0:
		n = -n  # the side facing the camera
	var p: Vector3 = hit["position"]
	var ground := view.footing.is_ground(hit, view.edit_level)  # (not some thing on it)
	if not Input.is_action_pressed("no_snap"):
		var s := p.snapped(Vector3(0.25, 0.25, 0.25))
		p = s - n * n.dot(s - p)  # the grid point, kept on the surface
	var mount: String = pictures_ui.mount(n) if pic else _mount()
	var turn: float = pictures_ui.facing() if pic and absf(n.y) > 0.5 else 0.0
	if _prop_kind() == "column_gen" and n.y > 0.5:
		# A cave column reaches the ceiling above it, where there is one.
		var top := _ceiling_at(Vector2(p.x, p.z), p.y)
		if top > p.y + 0.1:
			return {"x": p.x, "z": p.z, "y": view.edit_level, "h": p.y - view.edit_level, "rot": prop_rot, "rx": 0.0, "rz": 0.0,
					"v": (top - p.y) / (_own_height("column_gen") * _prop_size())}
	if not pic and mount_pick.selected <= 0 and view.resting.has(_prop_kind()):
		var on := -1 if ground else view.prop_of_node(hit.get("node"))
		return _lying(_prop_kind(), view.resting.status(on) if on >= 0 else Resting.surface_of(n), p, n, prop_rot, _prop_size(), ground).merged({"ceil": ceil, "on": on})
	if mount == "base" and n.y > 0.5 and ground:
		return _seated({"x": p.x, "z": p.z, "y": -INF, "h": 0.0, "rot": wrapf(prop_rot + turn, -PI, PI), "rx": 0.0, "rz": 0.0}, _prop_kind(), _prop_size())
	var off := mount_offset(_prop_kind(), mount, _prop_size(), 1.0, p)
	var o := p + n * off  # the mount side touches the surface
	var e := _mount_basis(n, mount, turn).get_euler()
	return {"x": o.x, "z": o.z, "y": view.edit_level, "h": o.y - view.edit_level, "rot": e.y, "rx": e.x, "rz": e.z, "ceil": ceil, "m": mount,
			"on": view.prop_of_node(hit.get("node"))}


# A place on the floor or ground of the build level: standing on it as it is there, bumps and all.
func _seated(pl: Dictionary, kind: String, size: float, mount := "") -> Dictionary:
	var low := absf(view.edit_level) < 0.01
	if Footing.stands(kind, mount if mount != "" else _mount(kind)):
		pl.merge(view.footing.seat(kind, pl["x"], pl["z"], view.terrain_y(Vector2(pl["x"], pl["z"])) if low else view.edit_level, low, pl["rot"], size, pl.get("v", 1.0)), true)
	return pl


# A place on something facing n at p, for a kind the GM has set with Place surface (resting.gd).
func _lying(kind: String, surface: String, p: Vector3, n: Vector3, rot: float, size: float, ground: bool) -> Dictionary:
	var how: Array = view.resting.of(kind, surface)
	if ground and Resting.upright(how):
		return _seated({"x": p.x, "z": p.z, "y": -INF, "h": 0.0, "rot": wrapf(rot + (how[0] as Basis).get_euler().y, -PI, PI), "rx": 0.0, "rz": 0.0, "m": "base"}, kind, size, "base")
	var at: Dictionary = view.resting.put(kind, surface, p, n, rot, size)
	var e: Vector3 = (at["turn"] as Basis).get_euler()
	var o: Vector3 = at["pos"]
	var out := {"x": o.x, "z": o.z, "y": view.edit_level, "h": o.y - view.edit_level, "rot": e.y, "rx": e.x, "rz": e.z, "m": at["m"]}
	if ground:
		out["m"] = "base"
		out["lie"] = true
		if absf(view.edit_level) < 0.01:
			out["y"] = -INF
			out["h"] = o.y - view.terrain_y(Vector2(o.x, o.z))
	return out


# How far an object's own middle lies from the surface at p its mount side touches.
func mount_offset(kind: String, mount: String, size: float, stretch: float, p: Vector3) -> float:
	if mount.contains(","):  # (resting.gd)
		return view.resting.offset(kind, mount, size, stretch)
	var bb := _kind_bounds(kind)
	if Props.is_stone(kind):
		if mount == "top":
			# Its root goes into the ceiling as deep as the bumps there leave room for.
			return maxf(0.0, SceneView.Bumpy.ROOT * size * stretch - _bumps_down(Vector2(p.x, p.z)))
		return 0.0  # its foot lies in the floor
	if mount == "back" and Models.Pic.is_pic(kind):
		return bb.end.z * size + 0.01  # flat on the surface, but not in it
	return bb.end.z * size if mount == "back" else (bb.end.y if mount == "top" else -bb.position.y) * size * stretch


# How far the bumps of the ceiling over p hang down there.
func _bumps_down(p: Vector2) -> float:
	var over := view.ceiling_over(p, view.edit_level)
	return float(over[1]) if not over.is_empty() else 0.0


# The room shape on the build level whose floor holds p, or null.
func _ceiling_shape(p: Vector2):
	for sh in view.shapes_at(view.edit_level):
		if SceneView.Rooms.inside([sh], p):
			return sh
	return null


# The ceiling over a spot on the build level whose floor is at y, a room's or a carved cave's, or -INF.
func _ceiling_at(p: Vector2, y: float) -> float:
	var cave := view.hollow.ceiling(p, y)
	if cave > -INF:
		return cave
	var sh = _ceiling_shape(p)
	return _ceiling_y(sh) if sh != null else -INF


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
func _mount(kind := _prop_kind()) -> String:
	var i := mount_pick.selected if mount_pick != null else 0
	return Props.mount(kind) if i <= 0 else ["base", "back", "top"][i - 1]


# Whether the next object of this kind goes on ceilings, also those one looks at from above.
func _hangs(kind: String) -> bool:
	return _mount(kind) == "top" if mount_pick != null and mount_pick.selected > 0 or not view.resting.has(kind) \
			else view.resting.list[kind].keys() == ["ceiling"]


# The turn of an object whose mount side lies on a surface facing n; R (prop_rot)
# spins it about n. Base stays upright on floors and slopes up to 60°, top on
# ceilings likewise.
func _mount_basis(n: Vector3, mount: String, more := 0.0) -> Basis:
	var spin := Basis(Vector3.UP, prop_rot + more)
	if mount == "back":
		if n.z > 0.9999:
			return Basis(Vector3.UP, PI) * Basis(Vector3.BACK, prop_rot + more)  # (_arc would put it there head down)
		return _arc(Vector3.FORWARD, n) * Basis(Vector3.BACK, prop_rot + (more if n.y < 0.0 else -more))  # objects face -Z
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
	if Models.Pic.is_pic(kind) and Models._load(kind).is_empty():
		return AABB(Vector3(-0.5, 0, 0), Vector3(1, 1, 0))  # (not here yet)
	if not _bounds_cache.has(kind):
		var n := Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, func(_spec, _local): return preview_mat)
		_bounds_cache[kind] = Models._bounds(n)
		n.free()
	return _bounds_cache[kind]


func _prop_kind() -> String:
	return pictures_ui.kind() if tool == "pictures" else prop_kind


func _prop_size() -> float:
	return pictures_ui.size() if tool == "pictures" else prop_size.value


# A pick in the object list: the Objects tool places that next.
func _on_prop_picked(kind: String) -> void:
	prop_kind = kind
	if prop_block != null:
		prop_block.set_pressed_no_signal(view.default_block(prop_kind))
	_set_tool("objects")


# The object list: built-in objects and the asset library's models.
func _fill_prop_list() -> void:
	library.set_items(ObjectPicker.all(), "object")


# The Blocks movement tick for a new object: -1 when it is what the kind does anyway.
func _block_choice() -> int:
	var on := prop_block.button_pressed
	return -1 if tool == "pictures" or on == view.default_block(_prop_kind()) else int(on)


# Left click: drag the object under the mouse, or place a new one. Right: remove.
func _object_click(p: Vector3, erase: bool, screen: Vector2) -> void:
	if erase:
		view.remove_prop(picker.prop_at(screen))
		return
	if prop_drag >= 0:
		if view.props.has(prop_drag):
			var to := _prop_snap(p + prop_drag_off)
			view.footing.keep(prop_drag, func(): view.move_prop(prop_drag, to.x, to.z))
		return
	if tool == "objects" and scatter.on():
		scatter.stroke(_flat(p))
		return
	if effect_placed:
		return
	effect_placed = true  # one object per click
	# The Objects tool always places (on other objects too); Select moves.
	var pl := _placement(screen)
	if pl.is_empty():
		return
	var nid := view.add_prop(_prop_kind(), pl["x"], pl["z"], pl["rot"], _prop_size(), _new_spec("object"), 0, -1, pl["y"], _block_choice())
	if nid >= 0:
		_dress_prop(nid, pl)
		if tool == "pictures":
			pictures_ui.dress(nid)
		if int(pl.get("on", -1)) >= 0:
			view.attach_prop(nid, int(pl["on"]))  # placed on an object: attached to it
	if nid < 0:
		_status("Too many objects in this scene.")
	else:
		_name_prop(nid)
	_update_preview(get_viewport().get_mouse_position())


func _name_prop(id: int) -> void:
	prop_named = id
	if prop_block != null and view.props.has(id):
		prop_block.set_pressed_no_signal(view.blocks(id))


# Where Scatter (scatter.gd) puts an object of this kind over q on the build level: as
# _placement(), {} = it hangs and there is no ceiling.
func _scatter_spot(kind: String, q: Vector2, size: float, rot: float) -> Dictionary:
	var mount := _mount(kind)
	var ground := view.terrain_y(q) if absf(view.edit_level) < 0.01 else view.edit_level
	var top := _ceiling_at(q, ground) if mount == "top" or _hangs(kind) or kind == "column_gen" else -INF
	var up := Vector3(snappedf(q.x, 0.05), 0.0, snappedf(q.y, 0.05))
	var out := {"x": up.x, "z": up.z, "y": -INF, "h": free_h if free_place else 0.0, "rot": rot, "rx": 0.0, "rz": 0.0}
	if free_place:
		return out
	if mount_pick.selected <= 0 and view.resting.has(kind):
		if not _hangs(kind):
			return _lying(kind, "floor", Vector3(up.x, ground, up.z), Vector3.UP, rot, size, true)
		if top == -INF:
			return {}
		return _lying(kind, "ceiling", Vector3(up.x, top - _bumps_down(q), up.z), Vector3.DOWN, rot, size, false)
	if mount == "top":
		if top == -INF:
			return {}
		out["y"] = view.edit_level
		out["h"] = top - _bumps_down(q) - mount_offset(kind, mount, size, 1.0, up) - view.edit_level
	elif mount == "back":
		out["h"] = mount_offset(kind, mount, size, 1.0, up)
		var e := (_arc(Vector3.FORWARD, Vector3.UP) * Basis(Vector3.BACK, rot)).get_euler()
		out.merge({"rot": e.y, "rx": e.x, "rz": e.z}, true)
	else:
		if kind == "column_gen" and top > ground + 0.1:
			out["v"] = (top - ground) / (_own_height(kind) * size)
		return _seated(out, kind, size)
	return out


# What add_prop() doesn't set of a new object's place (_placement(), _scatter_spot()).
func _dress_prop(id: int, pl: Dictionary) -> void:
	var kind: String = view.props[id]["kind"]
	var side: String = pl.get("m", "base" if tool == "pictures" else _mount(kind))  # (the choice of a side is the Objects tool's)
	if side != Props.mount(kind):
		view.props[id]["m"] = side  # the overridden mount side is kept (the gizmo re-sticks on it)
	view.set_prop_h(id, pl["h"])
	view.set_prop_tilt(id, pl["rx"], pl["rz"])
	if pl.get("lie", false):
		view.footing.lie(id)
	if pl.has("v"):
		view.stretch_prop(id, pl["v"])


# R turns the object in hand by 90°, Ctrl+wheel by 15° (angle); dir -1 (Shift+R,
# wheel down): the other way. What is in the scene is never touched (owner,
# 2026-12-23): the mouse is often over the object the new one goes on. Select
# turns placed ones.
func _turn_object(dir := 1, angle := PI / 2.0) -> void:
	prop_rot = wrapf(prop_rot - dir * angle, -PI, PI)
	_update_preview(get_viewport().get_mouse_position())


func _resize_object(k: float) -> void:
	if tool == "pictures":
		pictures_ui.resize(k)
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
	var base: float = float(pl["y"]) if float(pl["y"]) > -INF else (view.terrain_y(Vector2(pl["x"], pl["z"])) if absf(view.edit_level) < 0.01 else view.edit_level)
	prop_preview.position = Vector3(pl["x"], base + float(pl["h"]), pl["z"])
	prop_preview.rotation = Vector3(pl["rx"], pl["rot"], pl["rz"])
	prop_preview.scale = Vector3(1.0, float(pl.get("v", 1.0)), 1.0) * _prop_size()
	prop_preview.visible = true


# What there is to know of the selected creature in its game system (from the rules bot).
func _show_sheet() -> void:
	if sheet_label == null:
		return
	var id := selected_id
	var sh = sheet_cache.get(id)
	if id != "" and not sh is Dictionary:
		get_tree().create_timer(ANSWER_WAIT).timeout.connect(func():
			if selected_id == id and not sheet_cache.has(id):
				sheet_label.text = "Loading stats ..."
				sheet_label.self_modulate.a = 1.0)
		sh = sheet_cache.get("kind " + str(enemies[id].get("kind", ""))) if enemies.has(id) else null  # what the last one of its kind had
	if not sh is Dictionary:
		# The lines go on taking their room, unseen: the window doesn't jump twice.
		sheet_label.self_modulate.a = 0.0
		return
	sheet_label.self_modulate.a = 1.0
	var lines: Array = sh["lines"].duplicate() if sh.get("lines") is Array else []
	lines.append("Right click: move." + ("  Right click a player: attack." if can_defend else ""))
	sheet_label.text = "\n".join(PackedStringArray(lines))


# ---------------- Drags, undo, placing a generated building ----------------

# A mouse button let go (or found released): ends painting, an object drag, or
# a box of ground.
func _end_drag(screen: Vector2) -> void:
	smoother.rules(tool, _end_stroke.bind(screen))
	box_from = null
	if box_mesh != null:
		box_mesh.visible = false
	painting = 0
	prop_drag = -1
	undo_commit()


func _end_stroke(screen: Vector2) -> void:
	if painting == 1 and tool == "objects":
		scatter.end()
	if painting != 0 and tool == "floor" and _floor_mode() == 2 and box_from != null:
		var p = _surface_point(screen)
		if p != null:
			ground_tools.lay_box(ground_tools.box_of(_flat(box_from), _flat(p)), _floor_spec(painting == 2), view.edit_level)
	elif painting != 0 and tool == "floor" and _floor_mode() == 0:
		ground_tools.stroke_end(_floor_spec(painting == 2), view.edit_level)
	elif painting == 1 and tool == "paint":
		ground_tools.stroke_end(paint_look.spec(), view.edit_level)
	elif painting != 0 and tool == "smooth":
		ground_tools.stroke_end(null, view.edit_level)
	elif painting != 0 and tool == "terrain":
		ground_tools.shape_end()
	elif painting != 0 and tool == "carve":
		carver.stroke_end()


# Undo: the whole scene and its triggers are copied before each edit (mouse
# press, builder key, Generate) and kept only if the edit changed something.
const UNDO_MAX := 1000         # only so that memory can't run out: a step holds just what it changed (_undo_push)


func _undo_push(entry: Dictionary) -> void:
	for i in range(undo_stack.size() - 1, -1, -1):
		if undo_stack[i].has("scene"):
			_undo_share(entry, undo_stack[i])
			break
	undo_stack.append(entry)
	_undo_trim()


func _undo_trim() -> void:
	if undo_stack.size() > UNDO_MAX:
		undo_stack.pop_front()


# What is the same in the step before is kept once: whole lists, else their entries from both ends.
static func _undo_share(now: Dictionary, was: Dictionary) -> void:
	for k in now:
		if not was.has(k) or typeof(now[k]) != typeof(was[k]):
			continue
		if now[k] == was[k]:
			now[k] = was[k]
		elif now[k] is Array:
			var a: Array = now[k]
			var b: Array = was[k]
			var n := mini(a.size(), b.size())
			var i := 0
			while i < n:
				if a[i] == b[i]:
					a[i] = b[i]
				elif a[i] is Dictionary and b[i] is Dictionary:
					_undo_share(a[i], b[i])
				i += 1
			for j in range(1, n + 1 if a.size() != b.size() else 1):
				if a[-j] != b[-j]:
					break
				a[-j] = b[-j]
		elif now[k] is Dictionary:
			_undo_share(now[k], was[k])


func _snapshot() -> Dictionary:
	stickers_ui.prune()
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		builder.settle_joins()
	return {"scene": view.to_data(), "logic": _logic_data()}


# Whether two snapshots are the same scene (one on the undo stack has a label too).
static func _same_state(a: Dictionary, b: Dictionary) -> bool:
	return a.get("scene") == b.get("scene") and a.get("logic") == b.get("logic")


var opened := 0                # how often another scene came into the view (dm_generator.gd)


# Another scene is in the view: undo must not bring the last one back into it.
func _undo_forget() -> void:
	opened += 1
	undo_stack.clear()
	redo_stack.clear()
	undo_pending = null
	undo_last = _snapshot()


var undo_floors: Array = []     # the rooms' floors and the grounds when undo_mark was called
var undo_grounds: Array = []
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
	[12, "Deselect", "", "Let go of everything that is picked."],
	[-1],
	[7, "Group", "group", "Lock the picked things together: picking one picks all."],
	[8, "Ungroup", "ungroup", "Undo Group for the picked things."],
	[10, "Attach", "", "Attach the picked objects to the one picked last: they then move, turn, resize, copy and delete with it."],
	[11, "Detach", "", "Detach the picked objects from what they are attached to."],
	[-1],
	[13, "Remove all enemies...", "", "Take every creature out of this scene (asks first)."],
	[-1],
	[9, "Settings...", "", "Graphics, audio, controls and interface, saved on this computer. Gameplay: the rules for everybody in this world."],
]
const VIEW_ITEMS := [
	[8, "Go to the players", "find_players", "Moves your view to the players' characters, all of them in the picture. Only your view moves."],
	[9, "Go to what is built", "show_built", "Moves your view over everything that is built in this scene, all of it in the picture."],
	[-1],
	[6, "Open all windows", "", "Open every window of this mode; those beyond the four side windows float."],
	[7, "Close all windows", "", "Close them all. The tool strip opens each one again."],
	[3, "Reset layout", "", "Put every window back where it started."],
	[-1],
	[1, "Top dock", "", "A dock along the top of the screen for panels.", "check"],
	[2, "Bottom dock", "", "A dock along the bottom of the screen for panels.", "check"],
]
const VIEW_SWITCH_ID := 20     # View menu: the bottom line's switches (dm_frame.gd SWITCHES) from here on
const HELP_ITEMS := [
	[0, "Keys", "help", "The keys for the mode you are in."],
]
var undo_last = null           # the scene as of the last recorded step


# Changes made since the last recorded step without a snapshot of their own
# (panel sliders, the Light & sound panel, trigger edits, R turns) become a
# step of their own, so Ctrl+Z never throws them away with the next one.
func _record_unrecorded(cur: Dictionary) -> void:
	if undo_last != null and not _same_state(cur, undo_last):
		var entry: Dictionary = undo_last.duplicate()
		entry["label"] = _unrecorded_label()
		_undo_push(entry)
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
		return ("Change %s" % t) if t != "" else "Change scene"
	var titles := {}
	for c in list:
		titles[_panel_title(c)] = true
	if titles.size() == 1 and not titles.has(""):
		return "Change %s" % str(titles.keys()[0])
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
				var t := str(panels.panels[id]["title"])
				return t.to_lower() if t.ends_with("settings") else t + " settings"
		n = n.get_parent()
	return ""


# Listens to every control in the GM panels, so a change made there can name its undo step.
func _watch_panels() -> void:
	for id in panels.panels:
		if str(id).begins_with("dm.") and id != "dm.combat" and id != "dm.keys":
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
	if tool == "carve":
		return carver.label(right)
	if tool == "smooth":
		return "Sharpen Edges" if right else "Smooth Edges"
	if tool == "floor":
		return "Erase Ground" if ground_tools.erases(right) else "Lay Ground"
	var n := str(tool_buttons[tool].text) if tool_buttons.has(tool) else tool.capitalize()
	return ("Remove " if right else "Place ") + n


func undo_mark(label := "Change scene") -> void:
	if undo_pending == null and not view.scene_loading:
		_inspect_settle_step(true)
		var cur := _snapshot()
		_record_unrecorded(cur)
		undo_pending = cur
		undo_floors = view.merged_rooms() if not view.rooms.is_empty() else []
		undo_grounds = view.grounds.duplicate()
		undo_pending_label = label
		undo_last = cur


# Keeps the snapshot taken by undo_mark if the scene changed since. keep_open:
# leave it pending when nothing changed yet (the edit may finish later).
func undo_commit(keep_open := false) -> void:
	if undo_pending == null or view.scene_loading:  # (what is being built is a step once it stands)
		return
	if view._rebuild_queued and not view.props.is_empty():
		view.build_now()
	view.footing.finish()
	var before: Dictionary = undo_pending
	var cur := _snapshot()
	if _same_state(cur, before):
		if not keep_open:
			undo_pending = null
		return
	undo_pending = null
	if before["scene"].get("rooms") != cur["scene"].get("rooms") and not view.grounds.is_empty() \
			and view.ground.follow_rooms(undo_floors, view.merged_rooms(), undo_grounds):
		view.request_rebuild()  # the floor of what was built last shows
		cur = _snapshot()
	dirty_timer = 0.0  # saved, and seen by players, right away
	undo_last = cur
	before["label"] = undo_pending_label  # Edit > "Undo <label>"
	_undo_push(before)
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


# While a scene is being built only part of it is there: what records, changes or takes back a step waits until it stands.
# False: the GM stopped it meanwhile, and what waited for it is called off too.
func standing() -> bool:
	var was := stops
	while view.scene_loading:
		await get_tree().process_frame
	return stops == was


var stops := 0          # how often the GM has stopped something
var build_back := {}    # what the scene was (_snapshot) before what is being built now
var build_load := -1    # the load of view that builds it


# Builds the whole scene from data; the GM can stop it (stop_build), and then it is again what it was: back, a _snapshot().
# False: it was stopped, or another scene came.
func build(data: Dictionary, back: Dictionary) -> bool:
	var mine: int = view._load_gen + 1  # (load_data begins with it)
	build_load = mine
	build_back = back
	view.load_stop = stop_build
	var stood: bool = await view.load_data(data)
	if build_load == mine:
		build_load = -1
		build_back = {}
		view.load_stop = Callable()
	return stood


func stop_build() -> void:
	if not view.scene_loading or view._load_gen != build_load:
		return
	var back := build_back
	build_load = -1
	build_back = {}
	view.load_stop = Callable()
	stops += 1
	undo_pending = null
	_status("Stopped. The scene comes back as it was ...")
	await restore_view(back["scene"], view.edit_level)
	if view.scene_loading:
		return  # another scene came
	undo_last = _snapshot()
	_status("Stopped: the scene is as it was.")


# One step back (or forward: redo) on the scene's undo stack. Ctrl+Z / Ctrl+Y
# and every panel's Undo button come here, so there is only one stack.
func undo_step(redo: bool) -> void:
	if not await standing():
		return
	var from: Array = redo_stack if redo else undo_stack
	var to: Array = undo_stack if redo else redo_stack
	if redo and from.is_empty():
		_status("Nothing to redo.")
		return
	_inspect_settle_step(true)
	undo_pending = null
	builder.cancel()
	var cur := _snapshot()
	if not redo:
		_record_unrecorded(cur)
	elif undo_last != null and not _same_state(cur, undo_last):
		redo_stack.clear()  # changed since the undo: redoing would throw that away
		_status("Nothing to redo (the scene changed since).")
		return
	if from.is_empty():
		_status("Nothing to undo.")
		return
	var snap: Dictionary = from.pop_back()
	if snap.has("char"):
		send.call(snap["again"] if redo else snap["back"])  # a creature: Foundry keeps it, not the scene
		inspect_wait.clear()
		to.append(snap)
		_status(("Redone: " if redo else "Undone: ") + str(snap["label"]) + ".")
		return
	_undo_share(cur, snap)
	var rode: Array = snap.get("ride", []) if not redo else []
	cur["label"] = snap.get("label", "Change scene")  # the step keeps its name on the other stack
	to.append(cur)
	if not await _go_to(cur, snap):
		if not to.is_empty() and is_same(to.back(), cur):  # stopped: the step is still there to be taken
			to.pop_back()
			from.append(snap)
		return
	undo_last = _snapshot()
	dirty_timer = 0.0
	if not rode.is_empty():  # objects again that had become vehicles (dm_object_ride.gd): these go
		_send_here({"type": "enemy-delete", "ids": rode})
		redo_stack.clear()
	_status(("Redone: " if redo else "Undone: ") + str(snap.get("label", "Change scene")) + ". %d more step%s to undo." % [undo_stack.size(), "" if undo_stack.size() == 1 else "s"])


# Makes the scene, which is as in the snapshot `cur`, what the snapshot `snap` says.
func _go_to(cur: Dictionary, snap: Dictionary) -> bool:
	var sel: Array = builder.sel.duplicate()
	var last: Dictionary = builder.picked_last
	var numbers: Array = view.scene_props()
	var whole := _mostly_new(cur["scene"], snap["scene"])
	if whole:
		var level := view.edit_level
		builder.clear_selection()
		if not await build(snap["scene"], cur):
			return false
		view.edit_level = level
		view._cut_hull()
		sync_loot()  # laid items aren't part of the snapshot
	else:
		view.apply_data(cur["scene"], snap["scene"], true)
	mixer.levels_again(cur["scene"], snap["scene"])
	if cur["logic"] != snap["logic"]:
		var open: String = str(triggers[trig_index]["id"]) if trig_index >= 0 and trig_index < triggers.size() else ""
		_set_logic(snap["logic"])
		for i in triggers.size():
			if triggers[i]["id"] == open and i != trig_index:
				trig_index = i
				_refresh_trigger_ui()
		_redraw_logic()
	_pick_again(sel, last, cur, snap, numbers)
	sync_world_look()
	builder.sync_sky()
	fx_panel.sync()
	mixer.sync_scene()
	return true


# Whether most of scene b would have to be built anew after a (another map was generated):
# then it is loaded like any scene, with its files read in the background.
static func _mostly_new(a: Dictionary, b: Dictionary) -> bool:
	var changed := 0
	for part in ["rooms", "lines", "props"]:
		var two := SceneView.middle(a[part], b[part])
		changed += b[part].size() - two[0] - two[1]
	if changed <= 60:
		return false
	var fresh := 0
	var all := 0
	for part in ["rooms", "lines", "props"]:
		var what := func(v): return [v[0], v[7]] if part == "props" else [v.get("p"), v.get("a"), v.get("b")]
		var have := {}
		for v in a[part]:
			have[what.call(v)] = true
		all += b[part].size()
		for v in b[part]:
			if not have.has(what.call(v)):
				fresh += 1
	return fresh > 60 and fresh * 2 > all


const PICK_PARTS := {"room": "rooms", "edge": "rooms", "line": "lines", "end": "lines", "door": "doors", "window": "windows", "ramp": "ramps",
	"light": "lights", "sound": "sounds", "ground": "grounds", "sticker": "stickers", "zone": "triggers", "checkpoint": "checkpoints", "prop": "props"}


# After an undo from snapshot a to b: what was picked stays picked. Things are known by their
# place in the scene's lists, which the step may have changed (numbers: the objects before it).
func _pick_again(sel: Array, last: Dictionary, a: Dictionary, b: Dictionary, numbers: Array) -> void:
	var texts := {}  # part -> [its entries before, now]
	var place := func(part: String, i: int) -> int:
		if not texts.has(part):
			var two := []
			for s in [a, b]:
				var from: Dictionary = {"triggers": s["logic"]["triggers"] + s["logic"].get("ground", [])} if part == "triggers" else s["logic"] if part == "checkpoints" else s["scene"]
				two.append(view.part_texts(from, part, view._spec_reader(s["scene"])))
			texts[part] = two
		var was: Array = texts[part][0]
		var now: Array = texts[part][1]
		if i < 0 or i >= was.size():
			return -1
		if i < now.size() and now[i] == was[i]:
			return i
		var at := now.find(was[i])
		return at if at >= 0 else (i if was.size() == now.size() else -1)
	var again := func(r: Dictionary) -> Dictionary:
		r = r.duplicate()
		if r["t"] == "prop":
			if not view.props.has(r["i"]) or not r["i"] in numbers:
				var i: int = place.call("props", numbers.find(r["i"]))
				var ids: Array = view.scene_props()
				return {} if i < 0 or i >= ids.size() else r.merged({"i": ids[i]}, true)
		elif r["t"] == "seg":
			var o: Array = r["owner"].duplicate()
			if o[0] in ["room", "line"]:
				o[1] = place.call(PICK_PARTS[o[0]], int(o[1]))
				r["owner"] = o
				return _inspect_wall_now(r) if o[1] >= 0 else {}
		elif PICK_PARTS.has(r["t"]):
			r["i"] = place.call(PICK_PARTS[r["t"]], int(r["i"]))
			if r["i"] < 0:
				return {}
		return r
	var now: Array = sel.map(again).filter(func(r): return not r.is_empty())
	if now != builder.sel or now.is_empty():
		builder.clear_selection()
	builder.sel = now
	builder.picked_last = again.call(last) if not last.is_empty() else {}
	builder._validate()
	builder._show_marks()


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
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and (event.ctrl_pressed or event.meta_pressed):
			# Ctrl+wheel turns the building in hand, never what is picked in the scene.
			stamp_turns = (stamp_turns + (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 3)) % 4
			_show_stamp(event.position)
			return true
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_stop_stamp()
			return true
		if event.button_index == MOUSE_BUTTON_LEFT:
			var p = _ground_point(event.position)
			if p != null:
				_place_stamp(_stamp_spot(p))  # commits the undo step once built
			return true
	return false


func _stop_stamp() -> void:
	stamp = null
	if stamp_node != null:
		stamp_node.visible = false
	_status("Stopped placing buildings.")


# Where the building's middle goes: half squares, or the exact spot with Alt held.
func _stamp_spot(p: Vector3) -> Vector2:
	var step := 0.01 if Input.is_action_pressed("no_snap") else 0.5
	return Vector2(snappedf(p.x, step), snappedf(p.z, step))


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
	var at := _stamp_spot(p)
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
	if not await standing() or stamp == null:  # (the building clicked down before this one)
		return
	undo_mark("Place building")
	var data := view.to_data()
	var base: int = data["textures"].size()
	data["textures"].append_array(stamp["textures"])
	var group: int = builder._next_group()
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
		for k in ["kf", "kb"]:
			if r.has(k):
				nr[k] = idx.call(r[k])
		nr["g"] = group
		nr["y"] = y + float(r.get("y", 0.0))  # (its upper storeys)
		data["rooms"].append(nr)
	for l in stamp["lines"]:
		var nl: Dictionary = l.duplicate(true)
		var a := _stamp_pt(l["a"], at)
		var b := _stamp_pt(l["b"], at)
		nl["a"] = [a.x, a.y]
		nl["b"] = [b.x, b.y]
		nl["w"] = idx.call(l.get("w", -1))
		for k in ["kf", "kb"]:
			if l.has(k):
				nl[k] = idx.call(l[k])
		nl["g"] = group
		nl["y"] = y + float(l.get("y", 0.0))
		data["lines"].append(nl)
	for g in stamp.get("grounds", []):  # patches on its floors
		var ng: Dictionary = g.duplicate(true)
		for ring in [ng["p"]] + ng.get("h", []):
			for i in ring.size():
				var v := _stamp_pt(ring[i], at)
				ring[i] = [v.x, v.y]
		ng["f"] = idx.call(g["f"])
		ng["y"] = y + float(g.get("y", 0.0))
		if not data.has("grounds"):
			data["grounds"] = []
		data["grounds"].append(ng)
	for d in stamp["doors"]:
		var nd: Array = (d as Array).duplicate()
		var v := _stamp_pt(d, at)
		nd[0] = v.x
		nd[1] = v.y
		while nd.size() < 6:
			nd.append([0, 0, "", 0.0][nd.size() - 2])
		nd[5] = y + float(nd[5])
		data["doors"].append(nd)
	for d in stamp.get("windows", []):
		var v := _stamp_pt(d, at)
		data["windows"] = data.get("windows", []) + [[v.x, v.y, y + float(d[2]), d[3]]]
	for k in ["pieces", "ramps"]:
		for q in stamp.get(k, []):
			var nq: Dictionary = q.duplicate(true)
			for e in ["a", "b"]:
				var v := _stamp_pt(q[e], at)
				nq[e] = [v.x, v.y]
			for e in ["y", "y0", "y1"]:
				if nq.has(e):
					nq[e] = y + float(nq[e])
			if nq.has("s"):
				nq["s"] = idx.call(nq["s"])
			if k == "pieces":
				nq["f"] = (nq["f"] as Array).map(idx)
			else:
				nq["g"] = group
			data[k] = data.get(k, []) + [nq]
	for o in stamp["props"]:
		var no: Array = (o as Array).duplicate()
		var v := _stamp_pt([o[1], o[2]], at)
		no[1] = v.x
		no[2] = v.y
		no[3] = wrapf(float(o[3]) - turn, -PI, PI)  # the plan's turn, as a facing
		no[5] = idx.call(o[5])
		no[6] = group
		while no.size() < 9:
			no.append(-1 if no.size() == 7 else 0.0)
		no[8] = SceneView.saved_level(y + (0.0 if float(no[8]) == -1.0 else float(no[8])))
		data["props"].append(no)
	builder.clear_selection()
	if not await build(data, undo_pending):
		return
	view.edit_level = y
	view._cut_hull()
	builder.sync_sky()
	fx_panel.sync()
	mixer.sync_scene()
	_redraw_logic()
	_status("Building placed (locked together: Select moves it as one). Click again for another; right click or %s stops." % InputActions.key_text("cancel"))
	undo_commit()


# The "Fill empty ground" box while it's dragged (whole squares).
func _show_box(a: Vector2, b: Vector2) -> void:
	var r: Rect2 = ground_tools.box_of(a, b)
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
func _on_asset_saved(kind: String, file_name: String, path: String, item: Dictionary) -> void:
	if kind == "texture":
		pending_texture = "file:" + file_name
		send.call({"type": "texture-list"})  # the list comes back with it; then it's picked
		_status("Saved %s in Foundry. It's picked now." % file_name)
	else:
		mixer.on_file(item["file"], path, item["target"])
