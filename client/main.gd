extends Node3D
# Player client: log into Foundry as your pre-made user, see your token and the
# other players on a grid, move, and roll through the rules bot.
#
# The login only says who you are. The rules bot (a GM in Foundry) does the rest:
# it places and moves tokens and makes the rolls. All messages go through
# Foundry's own connection, so no extra ports are needed.
#
# 1 Godot unit = 1 Foundry grid square. Godot X/Z map to Foundry x/y.

const FoundryLink := preload("res://foundry_link.gd")
const DmMode := preload("res://dm_mode.gd")
const SceneView := preload("res://scene_view.gd")
const StatusIcons := preload("res://status_icons.gd")
const Avatar := preload("res://avatar.gd")
const Pathfind := preload("res://pathfind.gd")
const Roam := preload("res://roam.gd")
const Effects := preload("res://effects.gd")
const Hud := preload("res://hud.gd")
const Sheet := preload("res://sheet.gd")
const UiPanels := preload("res://ui_panels.gd")
const Sounds := preload("res://sounds.gd")
const MixPlayer := preload("res://mix_player.gd")
const LookEditor := preload("res://look_editor.gd")
const Pictures := preload("res://pictures.gd")
const LookCamera := preload("res://look_camera.gd")
const MacroEditor := preload("res://macro_editor.gd")
const SheetImport := preload("res://sheet_import.gd")
const CharCreator := preload("res://char_creator.gd")
const Splash := preload("res://splash.gd")
const Opening := preload("res://opening_look.gd")
const LootWindow := preload("res://loot_window.gd")
const TradeWindow := preload("res://trade_window.gd")
const ShopWindow := preload("res://shop_window.gd")
const ThingWindow := preload("res://thing_window.gd")
const Reach := preload("res://reach.gd")
const Pointer := preload("res://pointer.gd")
const AreaAim := preload("res://area.gd")
const RollPrompt := preload("res://roll_prompt.gd")
const RollLog := preload("res://roll_log.gd")
const Handouts := preload("res://handouts.gd")
const DeathScene := preload("res://death_scene.gd")
const CustomModels := preload("res://custom_models.gd")
const AssetCache := preload("res://asset_cache.gd")
const STALL_SHOWN := 5.0              # Downloads panel: seconds without data before it says Stalled
const STALL_AMBER := Color(1.0, 0.72, 0.2)  # the GM status chip's amber (dm_mode.gd CHIP_AMBER)
const ModelLoader := preload("res://models.gd")
const Parts := preload("res://character_parts.gd")
const Eyes := preload("res://eyes.gd")
const BotRunner := preload("res://bot_runner.gd")
const SceneWarm := preload("res://scene_warm.gd")
const GraveRunner := preload("res://grave_runner.gd")
const InputActions := preload("res://input_actions.gd")
const Settings := preload("res://settings.gd")
const DebugLog := preload("res://debug_log.gd")
const LAUNCH_FILE := "user://launch.cfg"  # last URL, GM/bot user names and passwords per server

const MOVE_SPEED := 4.0        # grid squares per second, running (Shift)
const WALK := 0.5              # ... and how much of that walking is
const TURN_SPEED := 2.2        # radians per second (left/right arrows)
const MOUSE_SENS := 0.0025     # radians per pixel of mouse movement (mouse-look)
const PITCH_LIMIT := 1.4       # how far up or down the player can look
const EYE_HEIGHT := 0.85       # first-person camera height, in grid squares, while there is no character model at all
const BODY_RADIUS := 0.25      # how close to a wall a character can get, in grid squares
const FALL_SPEED := 7.0        # metres per second, off a ledge
const SEND_INTERVAL := 0.2     # send our recorded path to the bot 5 times a second
const SAMPLE_INTERVAL := 0.1   # record our position 10 times a second
const PLAYBACK_DELAY := 0.25   # extra buffer before replaying another player's path
const JUMP_DEAF := 0.7         # the rules bot ignores our steps this long after a jump (its 600 ms and a bit)
const CATCH_UP_SAMPLES := 6    # replay faster when more than this many samples are queued
const MAX_QUEUED_SAMPLES := 40 # drop the oldest samples beyond this (about 4 s)
const BOT_TIMEOUT := 60.0      # seconds to wait for the rules bot to answer a join
const BOT_ANSWER := 10.0       # the GM joins without starting one: this long if its user is in Foundry
const BOT_ALONE := 2.0         # ... and if it isn't
const JOIN_RESEND := 6.0       # ask again this often while waiting (a busy bot can miss the first ask)
const ENEMY_SPEED := 4.0       # how fast enemies glide to where the DM put them
const ATTACK_COOLDOWN := 1.0   # seconds between a player's attacks

var link: Node
var sheet: Sheet               # character sheet (C)
var panels: UiPanels           # movable, hideable UI panels (F1 lists them)
var sounds: Sounds             # sounds that triggers play
var mix_player: MixPlayer      # music and ambience, the same for everyone
var say_label: Label           # big text from triggers (SAY)
var use_spots := {}            # "x,z" square -> [[hint text, its height in a carved cave or null], ...], from WHEN player USES triggers
var world_props := []          # objects scripts placed in the shown scene (PLACE)
var loot := []                 # items the DM laid in the shown scene: [{id, name, count, x, z, y, look}]
var _last_use_ms := 0
var _last_torch_ms := 0
var macro_editor               # M: the player's macros (macro_editor.gd)
var sheet_import               # "Import sheet..." on the sheet (sheet_import.gd)
var splash                     # the picture behind the log-in screens (splash.gd)
var loot_window                # what a body carries (loot_window.gd)
var cargo_window               # what a vehicle or an animal carries (cargo_window.gd)
var thing_window               # what was clicked, and what can be done with it (thing_window.gd)
var shop_window                # somebody who sells what they carry (shop_window.gd)
var trade_window               # two characters trade (trade_window.gd)
var bodies := {}               # scene -> {id: entry}: the dead there, told apart from "positions"
var last_looks := {}           # name -> look of a character that left: its body looks the same
var char_creator               # "Characters..." in the Character panel (char_creator.gd)
var roll_prompt                # rolls the rules ask somebody for, and everyone's latest rolls (roll_prompt.gd)
var handouts := Handouts.new()  # N: what the GM has shown (handouts.gd)
var roll_log: RollLog          # T: chat and dice, with every roll so far (roll_log.gd)
var death                      # our character is down: the view from above, the reaper, YOU DIED (death_scene.gd)
var here_ms := 0               # when we came into the character we are in
var models                     # imported, auto-rigged character models (custom_models.gd)
var assets                     # asset library files from Foundry (asset_cache.gd)
var scene_wait := ""           # the scene waiting for its library files, if any
var world_environment: Environment  # the sky lives here (scene_view.set_sky)
var sun_light: DirectionalLight3D
var say_timer := 0.0
const SAY_TOGETHER := 0.6  # s; less than WAIT 1, so that a countdown shows one number at a time
const SAY_TOP := 90.0

# Character looks (character_parts.gd): saved on the actor in Foundry, sent to all.
var looks := {}                # user id -> look (or {} for "not chosen yet")
var my_look := {}              # our own saved look ({} = the default from our name)
var pictures: Pictures             # own pictures for flat characters
var look_editor: LookEditor    # V opens it
var preview: Avatar            # our character, shown while the editor is open
var look_camera: LookCamera    # circles whoever is being dressed
var preview_pending = null     # the newest look to show (applied a few times a second)
var preview_timer := 0.0
var look_saving := false
var look_next := Callable()       # what comes once the look is saved (another tab)
var look_drafts := {}              # changes on the Look tab that wait to be saved: _whose() -> {look, touched, seat}
var my_char := ""                  # the Foundry actor (or placed creature) we are in
var my_body: Avatar            # our own body in first person: no head, no shadow (avatar.gd view_mode 1)
var my_shadow: Avatar          # the same body, shadow only; the camera sits at its eyes
var my_body_key := ""          # what the two show now (rebuilt when it changes)
var my_body_last := Vector3.ZERO
var my_acts := 0               # Play as: one-off animations of the played character shown so far
var cam_up := 0.0              # how much higher than our level the ground around us is seen (footing.gd glide)
var cam_on := ""
var cam_lag := 0.0             # a step up or a fall to the ground still to show: fades out, so the view glides
var enemy_looks := {}          # NPC / enemy id -> {lk, look}: own looks the GM gave them (bot "enemy-looks")
var arts := {}                 # user id or creature id -> its avatar picture in Foundry (for flat characters)
var look_requests := {}        # enemy ids whose look key we saw but don't have yet
var look_request_timer := 0.0
var fx_table = null            # the status effects of the last message "positions", which its entries point into
var my_easy := false           # difficult ground is nothing to us
var my_pace := 1.0             # what our own do to walking (0 = we can't)
var look_then := Callable()     # the GM edits a look of a kind's list (looks_window.gd): gets it when saved
var npc_edit: Array = []       # the GM is dressing these NPCs / enemies in the character editor
var dm: Node3D                 # DM layer, active when a Gamemaster user logs in
var view: SceneView            # the 3D scene (floors and walls), shared by players and DM
var scene_request: HTTPRequest # the scene download in progress, if any
var scene_label                # what happens with the scene, a line in the messages (hud.gd Line)
var asset_retry                  # "Retry N failed files" button (asset_cache.gd); hidden while none failed
var last_scene: Array = ["", {}]  # the scene last shown [name, data]: Retry shows it again
var view_data := {}               # the data the players' view was built from (live changes: _apply_live)
var live_gen := 0                 # goes up with every load: changes waiting for files of an older one are dropped
var load_model := ""             # file of the scene's 3D model that is downloading (_model_here)
var live_wait := 0                # changes whose files are still downloading
var again_ms := -100000           # when we last asked for the whole scene ("scene-again")
var dl_bar: ProgressBar          # Downloads panel (_update_downloads): files done of total
var dl_label: Label              # "37 / 120 files  ·  84.2 MB  ·  3.9 MB/s"
var dl_state: Label              # Downloading / Stalled – no data for N s (amber) / waiting / failed
var told_muted := false         # this player knows that their own volume is at 0
var dl_busy_since := -1          # msec downloads began (0.5 s grace: no flash for one quick check)
var dl_shown := false            # the Downloads panel is wanted
var is_dm := false
var joined := false
var making := false            # we have no character yet: on the creation screen (char_creator.gd "first")
var in_scene := false          # (players) a scene has been on the screen since we joined
var making_wait := 0.0         # how long it has waited for an answer
var me_led := {}               # the GM walks our character: its way, as in `others`; {} = we walk ourselves
var resend_left := 0.0         # after a jump: when to say once more where we are
var possessing := false        # "Play as": the GM plays a token in first person (is_dm stays true), or a
							   # player another of their characters than the one they joined with
var possess_id := ""           # the token played
var possess_enemy := false     # true: an enemy token; false: a joined player's character
var possess_owner := ""        # that character's key in `others`, "" for an enemy
var graves                     # the gravestones of dead characters (graves.gd)
var graves_in: Array = []      # ... as far as the message has come
var riding                     # vehicles and who is on them (riding.gd)
var throwing                   # throwing them (throwing.gd)
var placing                    # our own items: putting them down, moving them (placing.gd)
var place_reach := 5.0         # squares, as the rules bot last said
var in_reach                   # what E uses, and the wheel that goes through it (in_reach.gd)
var followers                  # telling one's followers where to go and whom to attack (follower_orders.gd)
var party                      # the player's own characters as portraits (party_bar.gd)
var gm_scene_copy = null       # Play as: the GM's working copy of the scene, restored on return
var gm_scene_level := 0.0      # and the level the GM was building on
var gm_return_button: Button   # player HUD: back to the GM view (also F4)
var warn_dialog: AcceptDialog  # "the player controls this character too" (dismissible)
var scene_version := ""        # of the scene last fetched, with the changes since
var same_scene := false        # just back in: our scene needn't load again if it hasn't changed
var start_check := false       # check our start spot once the scene has loaded
var start_fallbacks: Array = [] # from "joined": last checkpoint, spawn point
# The connection to Foundry was lost and we go back in by ourselves; the game stays on the screen.
# {tries, next: msec of the next one, 0 = one is under way, began: msec, in: logged in, asking the rules bot}
var rejoin := {}
var quiet := 0.0               # seconds since the rules bot was last heard
var lost_panel: PanelContainer # says so
var lost_label: Label
var waiting_for_bot := -1.0    # counts down while waiting for "joined"; -1 = not waiting
var boot := ""                 # which start of the rules bot spoke to us last, and which we joined
var joined_boot := ""
var join_resend := 0.0         # counts down to asking the rules bot again
var send_timer := 0.0
var last_sent := Vector2(INF, INF)
var last_sent_yaw := INF
var last_sent_y := 0.0
var sample_timer := 0.0
var path_buffer: Array = []    # our positions recorded since the last send, [[x, z, facing], ...]
var users: Array = []          # from Foundry's user list

# The loading screen: black, over everything but the Game menu, from the moment a
# scene starts loading until it is complete. Steps: "wait" (the bot sends the GM's
# scene), "scene" (its file downloads), "files" (its models and textures), "build",
# "finish" (textures only found while building), "last" (creatures and items).
const LOAD_RETRIES := 3            # automatic new tries before the player is asked
const LOAD_PAUSE := [1.0, 2.0, 4.0]  # seconds before each of them
const LOAD_STALL := 15.0           # seconds without progress: that try failed
const LOAD_GIVE_UP := 60.0         # the same for steps whose files get their own tries (asset_cache.gd)
const ACTORS_WAIT := 3.0           # seconds to wait for the new scene's creatures
# These need the finished scene: they wait and are handled when it is shown.
const LOAD_HOLD := ["handout-shown", "loot", "world-props", "world-prop", "prop-move", "prop-moves", "teleport", "turn-reset", "trigger-say", "away-notice", "door-state", "door-states", "sticker-state", "sticker-states", "scene-patch", "route-get", "place-get", "weather", "travel", "loot-at"]
# These happen in one scene: left out while this screen shows another one (_other_scene).
# Sent for the character we are in: they don't count for the next one after a switch.
const FOR_BODY := ["move", "use", "door-use", "loot-take", "place-ask", "item-place", "item-move", "throw-ask", "item-throw", "loot-lit", "body-look", "body-take", "my-act", "trade-ask", "trade-offer", "trade-agree", "shop-look", "shop-deal", "haul-set", "ride-set", "seat-set", "cargo-look", "cargo-move", "attack", "roll", "sheet-get", "item-read", "story-get", "sheet-action", "torch", "look-set",
	"macro-list", "macro-save", "macro-check", "macro-run", "macro-aimed", "button-get", "button-save", "stats-get", "stats-set", "turn-end", "turn-reset", "turn-speed", "import-apply", "import-undo"]
const BODY_REACH := 1.6            # how near to a body to search it
const SHOP_REACH := 2.0            # and to somebody who sells
const BODY_AIM := 0.45             # and how straight at it, beside something else to use
# What counts on the creation screen; the rest comes when we enter the world.
const MAKING_ONLY := ["system", "making", "joined", "char-options", "char-owned", "char-rolled", "char-rules", "error", "load-scene", "asset-ready", "started"]
const SCENE_ONLY := ["turn-state", "turn-moved", "ground", "attack-result", "thrown", "hp-changed", "waiting", "scene-patch", "path", "enemy-path", "teleport", "door-state", "door-states", "sticker-state", "sticker-states", "route-get", "place-get", "weather", "travel", "ping", "area",
	"use-spots", "world-props", "world-prop", "prop-move", "prop-moves",
	"act", "trigger-sound", "trigger-effect", "trigger-shoot", "trigger-hp", "trigger-say", "sound-level", "scene-level"]
var load_state := ""               # "" = nothing loads, "run", "pause" (before a new try), "failed" (asks)
var load_step := ""
var load_id := 0                   # every load, and every new try, gets a new number: older ones stop
var load_name := ""
var viewed_sent := ""              # the scene the bot knows the GM views ("scene-view")
var load_attempt := Callable()     # does the current step again
var load_tries := 0                # automatic new tries of this step so far
var load_until := 0                # msec when the next try starts
var load_moved := 0                # msec of the last progress
var load_mark := 0                 # what progress is measured by (bytes, things built)
var load_pct := 0.0
var load_saved = null              # this scene's copy on this computer, if any
var load_accept := {}              # files the player chose to go on without
var load_quit := false             # the window was closed while the scene was being built
var frame_at := 0                 # msec: when this picture began, and how long the one before took
var frame_took := 0
var time_asked := false           # _ask_time is on its way
var held: Array = []               # LOAD_HOLD messages that came meanwhile
var load_looks: Array = []          # looks of creatures that came while the characters are placed
var held_positions = null          # the newest "positions" message
var dl_stats := {}                 # the last assets.stats()
var load_layer: CanvasLayer
var load_picture: TextureRect  # the log-in picture, dark, behind a player's first scene
var runner: GraveRunner            # the little game on it
var load_title: Label
var load_text: Label
var load_bar: ProgressBar
var load_buttons: HBoxContainer
var load_skip: Button

var token: Node3D              # our own character
var token_label: Label3D
var camera: Camera3D
var others := {}               # user id -> {node, from, to, yaw_from, yaw_to, t, queue, hold, last_path}
var enemies := {}              # token id -> {node, name, kind, target, rot, hp, max_hp, dead}
var my_targets: Array = []     # whom we clicked, "p:<user id>" or "e:<enemy id>": what the sheet's buttons aim at
var attack_wait := 0.0         # > 0 while an attack is on its way or cooling down
var use_kinds: Array = ["use"] # the sheet's buttons that use something on somebody (bot "system")
var anytime_kinds: Array = []  # ... and those that also work when it is somebody else's turn
var can_attack := true         # the game system has attack rules (bot "system")

# Turn-based mode (the rules bot runs it through Foundry's combat tracker)
var turn_msg := {}             # the latest turn-state
var turn_active := false       # a fight is on and we are in it: we act only on our turn
var my_turn := false
var turn_id := -1
var turn_allowance := 0.0      # squares we may move this turn
var turn_used := 0.0           # squares used up so far this turn
var turn_walked := 0.0         # the same as far as this screen can tell; only grows, so the rules bot's word can be set against it
var turn_walker := false       # it is our turn, or that of the mount we steer
var ground_factor := 0.0       # the rules bot says that a metre here uses up this many (0 = nothing special)
var turn_counts: Array = []    # what we can do how often this turn: [{id, name, n, left}] (rules-bot/turns.js)
var turn_waiting := false      # sent "end turn" or "reset turn": hold still until the bot answers
var move_ring: MeshInstance3D  # shows how far we can still move
var ring_left := -1.0          # what it shows
var ring_laid := []             # [where, how far, over anything, which areas] the ring shows now

var start_panel: PanelContainer   # first screen: Join as GM / Join as Player
var join_role := "player"         # "gm" or "player", picked on the first screen
var bot: BotRunner                # starts the rules bot for "Join as GM"
var gm_panel: PanelContainer      # GM login: bot user + your GM user
var gm_bot_pick: OptionButton
var gm_bot_password: LineEdit
var gm_user_pick: OptionButton
var gm_password: LineEdit
var gm_remember: CheckBox
var gm_http_warn: Label
var gm_status: Label
var gm_users: Array = []          # the Gamemaster users from Foundry
var gm_target := {}               # the GM user we log in once the bot is up
var gm_who := "both"              # who joins: "both", "bot" or "gm"
var gm_who_buttons := {}          # those -> Button
var gm_go: Button                 # starts it: nothing joins before it is clicked
var gm_pressed := false           # it was clicked, and Foundry is asked who is logged in right now
var gm_wait := BOT_TIMEOUT        # how long we wait for the bot's answer after logging in
var gm_name := ""
var gm_alone := false             # in the GM view without a rules bot so far
var _bot_passwords := {}          # launch section -> bot password kept in memory for this session
var launch := ConfigFile.new()
var settings: Settings         # the Settings screen and its saved values (settings.gd)
var gm_fov := 0.0              # the camera's own field of view: the GM view keeps it
var send_logs: CheckBox         # launch screen: the same as in Settings > Logs
var log_sender                  # sends the log to the GM, if the player wants that (log_sender.gd)
var quality_pick: OptionButton   # launch screen: graphics quality (F2 cycles in game)
var connect_panel: PanelContainer
var url_edit: LineEdit
var url_recent: MenuButton     # other servers that answered before; hidden while there is none
var connect_status: Label
var user_panel: PanelContainer
var user_side: Control            # its left half, the list
var user_list: ItemList
var name_label: Label
var name_edit: LineEdit
var password_edit: LineEdit
var user_http_warn: Label
var user_status: Label
var hud: Hud                   # the player's screen: health, hotkeys, messages ... (hud.gd)
var look_mode := true          # mouse-look: the mouse turns the view (Tab frees it for the UI)
var look_pitch := 0.0          # looking up (+) or down (-); the camera's own, not synced
var pointer                        # pings and measuring (pointer.gd)
var area                           # attacks and abilities on an area (area.gd)
var reach_ring: MeshInstance3D  # on the ground: how far our weapon reaches (Settings > Interface)
var reach_left := 0.0          # seconds until both are worked out again
var roll_label                 # rolls and answers, a line in the messages (hud.gd Line)


func _ready() -> void:
	add_child(DebugLog.new())  # first: the debug log catches everything after it
	InputActions.setup()  # named key actions first: every panel and hotkey uses them
	get_viewport().gui_focus_changed.connect(InputActions.let_go_when_done)
	get_tree().set_auto_accept_quit(false)  # closing the window asks first when the GM has unsaved changes (_notification)
	link = FoundryLink.new()
	add_child(link)
	link.users_received.connect(_on_users_received)
	link.logged_in.connect(_on_logged_in)
	link.module_message.connect(_on_module_message)
	link.failed.connect(_on_failed)
	link.disconnected.connect(_on_disconnected)
	link.not_sent.connect(func(): _on_module_message({"to": link.user_id, "type": "error", "message": "That was too much for one message to Foundry (0.9 MB at most), so nothing was changed. Do it in smaller parts."}))
	panels = UiPanels.new()
	add_child(panels)
	sounds = Sounds.new()
	add_child(sounds)
	mix_player = MixPlayer.new()
	mix_player.sounds = sounds
	add_child(mix_player)
	_build_world()
	_build_ui()
	view = SceneView.new()
	Avatar.ObjectFigure.material_for = view.material_for
	view.env = world_environment
	view.sun = sun_light
	add_child(view)
	graves = preload("res://graves.gd").new()
	graves.view = view
	view.add_child(graves)
	view.fx.sounds = sounds
	view.vol_changed.connect(func():
		if settings != null:
			settings.set_scene(view.vol))
	view.fx.find_character = _find_character
	view.fx.own = token
	view.fx.own_bodies = [my_body, my_shadow]
	view.fx.fog.from_above = func(): return dm != null and dm.active
	view.fx.fog.gm_shows = func(): return settings == null or bool(settings.value("show_gm_weather"))
	view.fx.weather.from_above = view.fx.fog.from_above
	view.fx.weather.gm_shows = view.fx.fog.gm_shows
	view.fx.weather.own_only = func(): return dm != null and dm.active and dm.edit_mode
	roll_log = RollLog.new()
	roll_log.send = _send
	roll_log.is_gm = func(): return is_dm
	add_child(roll_log)
	dm = DmMode.new()
	dm.main = self
	dm.roll_log = roll_log
	handouts.send = _send
	handouts.is_gm = func(): return is_dm and not _playing()
	add_child(handouts)
	dm.handouts = handouts
	dm.view = view
	dm.camera = camera
	dm.send = _send
	dm.panels = panels
	dm.link = link
	dm.mix_player = mix_player
	dm.open_settings = func(): settings.open()
	dm.leave = _ask_leave
	dm.launch_bot = _launch_bot_later
	dm.bot_missing = _bot_missing
	dm.setting = func(k: String): return settings.value(k)  # the GM camera reads its Settings values
	dm.set_setting = func(k: String, v): settings.set_value(k, v)  # the bottom line's Fog and Icons
	pointer = Pointer.new()
	pointer.main = self
	add_child(pointer)
	dm.pointer = pointer
	area = AreaAim.new()
	area.main = self
	add_child(area)
	dm.area = area
	panels.help_mode = _help_mode
	sheet = Sheet.new()
	sheet.run_action = _run_action
	sheet.main = self
	sheet.panels = panels
	sheet.send = _send
	sheet.open_look = _open_look_editor
	add_child(sheet)
	sheet.edit.send = func(m: Dictionary):
		if sheet.own_edit:
			_send(m)
		else:
			dm._send_here(m)
	sheet.edit_button = func(key: String, label: String): macro_editor.open_button(key, label)
	sheet.reset_button = func(key: String): _send({"type": "button-save", "key": key, "label": "", "script": ""})
	sheet.edit.people = func() -> Array: return dm.everybody()
	dm.edit_sheet = sheet.edit
	macro_editor = MacroEditor.new()
	macro_editor.send = func(m: Dictionary):
		if m.has("by"):
			dm._send_here(m)  # (of whoever the GM picked)
		else:
			_send(m.merged(_seen_now()) if m["type"] == "macro-run" else m)
	macro_editor.try_button = func(key: String):
		for a in sheet.actions:
			if Sheet.key_of(a["action"], use_kinds) == key:
				_run_action(a["action"])
				return
	dm.edit_button = func(key: String, label: String, by: Dictionary):
		macro_editor.panel.theme = panels._window_theme()  # like the GM's other windows
		macro_editor.panel.add_theme_stylebox_override("panel", get_window().theme.get_stylebox("panel", "PanelContainer"))
		macro_editor.open_button(key, label, by)
	add_child(macro_editor)
	sheet_import = SheetImport.new()
	sheet_import.send = _send
	sheet_import.link = link
	sheet_import.on_status = sheet.set_status
	add_child(sheet_import)
	sheet.open_import = sheet_import.open_file
	sheet.open_characters = func(): char_creator.toggle()
	char_creator = CharCreator.new()
	char_creator.send = _send
	char_creator.play = _go_into
	char_creator.leave = func(): _leave_game("You left the game.")
	add_child(char_creator)
	loot_window = LootWindow.new()
	loot_window.send = _send
	add_child(loot_window)
	trade_window = TradeWindow.new()
	trade_window.send = _send
	add_child(trade_window)
	dm.trade_window = trade_window
	cargo_window = preload("res://cargo_window.gd").new()
	cargo_window.main = self
	cargo_window.send = _send
	add_child(cargo_window)
	thing_window = ThingWindow.new()
	thing_window.setup(self)
	add_child(thing_window)
	shop_window = ShopWindow.new()
	shop_window.send = _send
	add_child(shop_window)
	death = DeathScene.new()
	death.main = self
	add_child(death)
	roll_prompt = RollPrompt.new()
	roll_prompt.send = _send
	roll_prompt.is_gm = func(): return is_dm
	roll_prompt.playing = _playing
	roll_prompt.roll_log = roll_log
	add_child(roll_prompt)
	hud.add_piece("prompt", roll_prompt.panel, true, true)
	hud.add_piece("rolls", roll_prompt.top, true, true)
	assets = AssetCache.new()
	assets.send = _send
	add_child(assets)
	assets.progress.connect(func(n: int):
		if scene_wait != "" and n > 0:
			scene_label.text = "Downloading the scene's files from Foundry (%d left) ..." % n)
	assets.failed_changed.connect(func(n: int):
		asset_retry.text = "Retry %d failed file%s" % [n, "" if n == 1 else "s"]
		asset_retry.visible = n > 0)
	var dl_timer := Timer.new()
	dl_timer.wait_time = 0.25
	dl_timer.timeout.connect(_update_downloads)
	add_child(dl_timer)
	dl_timer.start()
	models = CustomModels.new()
	models.send = _send
	models.link = link
	add_child(models)
	pictures = Pictures.new()
	pictures.send = _send
	add_child(pictures)
	pictures.uploader.link = link
	look_editor = LookEditor.new()
	look_editor.panels = panels
	look_editor.models = models
	look_editor.is_gm = func() -> bool: return is_dm
	look_editor.send = _send
	look_editor.right_edge = func() -> Vector2:
		var screen := get_viewport().get_visible_rect().size
		var at := Rect2(sheet.panel.position, sheet.panel.size)
		if at.size.x < 1.0:  # (not opened yet)
			at = Rect2((screen - Sheet.USUAL) / 2.0, Sheet.USUAL)
		return Vector2(clampf(at.end.x, LookEditor.OWN_WIDTH + 8.0, screen.x - 8.0), clampf(at.position.y, 8.0, screen.y / 3.0))
	add_child(look_editor)
	look_editor.character_tabs.skin = func(): return hud.skin
	look_editor.character_tabs.picked.connect(func(id: String):
		if id != LookEditor.CharacterTabs.LOOK:
			_look_to_sheet(id))
	look_editor.character_tabs.closed.connect(func():
		_ask_leave_look())
	look_editor.leave = _ask_leave_look
	look_camera = LookCamera.new()
	look_camera.main = self
	look_editor.add_child(look_camera)
	look_editor.move_child(look_camera, 0)  # under the editor's window
	look_editor.reset_view.connect(look_camera.reset)
	models.import_done.connect(look_editor.on_import_done)
	assets.arrived.connect(func():
		if look_editor.is_open():
			look_editor.refill_figures()
	)
	models.upload_status.connect(func(text: String):
		look_editor.set_status(text)
		if is_dm:
			dm._gm_status(text))
	look_editor.changed.connect(func(l: Dictionary): preview_pending = l)
	look_editor.seat_changed.connect(func(at: Array): riding.trial = at)
	look_editor.saved.connect(func(l: Dictionary):
		if not npc_edit.is_empty():
			_save_npc_look(l)
			return
		if look_then.is_valid():
			_save_entry_look(l)
			return
		look_saving = true
		look_drafts.erase(_whose())
		riding.keep_seat()
		Avatar.ObjectFigure.remember(look_editor.without_kind(l))
		if possessing:
			look_saving = false
			roll_label.text = "Look saved: everyone sees it now."
			call_deferred("_close_look_editor")  # Play as: no answer comes to us; the character changes for everyone
		var model := _model_file(l)
		if model == "":
			_send({"type": "look-set", "look": l})
		else:
			# Everyone downloads the model from Foundry, so it goes there first.
			models.upload(model, func(): _send({"type": "look-set", "look": l})))
	look_editor.saved_default.connect(_save_npc_look.bind(true))
	look_editor.eye_picked.connect(func(key: String, y): _send({"type": "eye-set", "key": key, "y": y}))
	look_editor.cancelled.connect(func():
		if not npc_edit.is_empty():
			_close_npc_edit()
		else:
			look_drafts.erase(_whose())
			_close_look_editor())
	dm.enemies = enemies
	dm.enemy_looks = enemy_looks
	dm.open_scene = _open_scene
	dm.edit_look = _edit_npc_look
	dm.creature_look = _npc_look
	dm.edit_entry = _edit_entry_look
	dm.others = others
	add_child(dm)
	bot = BotRunner.new()
	add_child(bot)
	bot.status.connect(func(t: String):
		gm_status.text = t
		if joined and not rejoin.is_empty():
			_say_lost(t))
	bot.ready_to_join.connect(_on_bot_ready)
	bot.failed.connect(_on_bot_failed)
	bot.starting_again.connect(func():
		gm_status.text = "The rules bot stopped. Starting it again ..."
		if joined:
			_say_lost("The rules bot stopped. Starting it again ..."))
	launch.load(LAUNCH_FILE)
	url_edit.text = str(launch.get_value("last", "url", ""))
	gm_fov = camera.fov
	settings = Settings.new()
	settings.setup(camera.fov, launch.get_value("graphics", "quality", 1))  # quality: as picked before Settings existed
	settings.changed.connect(_on_setting_changed)
	_on_setting_changed("download")
	settings.menu_return_gm = _return_to_gm
	settings.menu_open = _open_window
	settings.menu_can = _why_not_open
	settings.menu_leave = _ask_leave
	settings.send = _send
	settings.is_gm = func(): return joined and is_dm
	settings.menu_can_return = func(): return possessing and is_dm
	add_child(settings)
	send_logs.set_pressed_no_signal(bool(settings.value("send_logs")))
	log_sender = preload("res://log_sender.gd").new()
	log_sender.main = self
	add_child(log_sender)
	_set_quality(int(settings.value("quality")), false)
	_build_load_screen()
	_show_only(start_panel)
	_dress_ui()


# The Game menu, and the GM's File menu.
func _ask_leave() -> void:
	if is_dm:
		dm.ask_save(func(): _leave_game("You left the game."))  # unsaved scene changes ask first
		if lost_panel.visible:
			dm.live_left = 1.0  # nobody stores them now: ask at once
	else:
		_leave_game("You left the game.")


# Closing the window waits until the GM's last changes are stored (dm_mode.gd ask_save).
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if log_sender != null and log_sender.closing:
			get_tree().quit()  # clicked once more: at once
			return
		if load_state == "run" and load_step == "build" and is_dm:
			load_quit = true  # a half-built scene must not be saved: ask once it is complete
			return
		if is_dm and joined:
			dm.ask_save(_quit)
		else:
			_quit()


# What is still being typed on the Story tab goes out first.
func _quit() -> void:
	if joined and sheet.story.flush():
		await get_tree().create_timer(0.4).timeout
	if log_sender.closing:
		return
	await log_sender.close()
	get_tree().quit()


# ---------------- 3D world ----------------

func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.07, 0.07, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.6)
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	world_environment = env

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	sun_light = sun

	token = _make_avatar(Color(0.85, 0.75, 0.1))
	token_label = token.get_node("Label")
	token.visible = false
	add_child(token)

	my_body = Avatar.new()
	my_body.view_mode = 1
	my_body.visible = false
	add_child(my_body)
	my_shadow = Avatar.new()
	my_shadow.view_mode = 2
	my_shadow.visible = false
	add_child(my_shadow)

	camera = Camera3D.new()
	add_child(camera)
	_update_camera()


func _make_avatar(color: Color) -> Node3D:
	var avatar := Node3D.new()
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.35
	cyl.bottom_radius = 0.35
	cyl.height = 1.0
	body.mesh = cyl
	body.position.y = 0.5
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	body.material_override = mat
	avatar.add_child(body)
	var label := Label3D.new()
	label.name = "Label"
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position.y = 1.4
	label.font_size = 48
	avatar.add_child(label)
	return avatar


# Players see the world in first person from their character's eyes.
# token.rotation.y is the way the character faces (0 = towards -Z, "north").
func _nums(d: Dictionary, keys: Array) -> bool:
	for k in keys:
		if not (d.get(k) is float or d.get(k) is int):
			return false
	return true


func _set_quality(q: int, save: bool) -> void:
	q = clampi(q, 0, 2)
	view.fx.quality = q
	ModelLoader.texture_side = [512, 1024, 2048][clampi(q, 0, 2)]  # model textures, from the next scene loaded
	view.fx.dirty = true
	view.fx.apply_env()
	if quality_pick != null:
		quality_pick.select(q)
	if save and settings != null:
		settings.set_value("quality", q)
		settings.save()


# A setting changed in the Settings screen (settings.gd). FOV, mouse speed and
# invert are read where they are used.
func _on_setting_changed(key: String) -> void:
	if key == "quality":
		_set_quality(int(settings.value("quality")), false)
	elif key == "download":
		AssetCache.side = AssetCache.SIDES[int(settings.value("download"))]  # from the next scene loaded
	elif key == "show_fx_icons" and is_dm:
		view.fx.show_marks = bool(settings.value("show_fx_icons"))
		view.fx.dirty = true  # scene_fx redraws its markers next frame
	elif key == "show_gm_names":
		_label_targets()
	elif key == "send_logs":
		send_logs.set_pressed_no_signal(bool(settings.value("send_logs")))


# The camera's height over the ground around us. up: how much higher our level is than a
# frame ago. What is a step and not a slope, the view glides over.
func _glide(up: float, delta: float) -> void:
	var was := cam_up
	cam_up = view.footing.glide(Vector2(token.position.x, token.position.z), token.position.y)
	if view.footing.glide_on != cam_on:
		cam_on = view.footing.glide_on  # onto another floor: no slope, so all of the difference
		cam_lag -= cam_up - was
	else:
		up += cam_up - was
	if absf(up) > MOVE_SPEED * delta * 1.5 + 0.01 and absf(up) < 1.0:
		cam_lag -= up


func _update_camera() -> void:
	if death != null and death.active():
		death.place_camera(camera)
		view.fx.set_eyes(camera.position)
		return
	var stands: Vector3 = token.position + (riding.my_seat if riding != null else Vector3.ZERO)
	var eye := stands + Vector3(0, EYE_HEIGHT, 0)
	if my_shadow != null and my_shadow.model != null:
		# The shadow stands on the ground; the body we see hangs from the camera.
		my_shadow.position = stands
		my_shadow.rotation.y = token.rotation.y + riding.my_turn
		eye = stands + Vector3(0, my_shadow.eye_height() + cam_up + cam_lag, 0)
		my_body.rotation.y = token.rotation.y + riding.my_turn
		# Its feet on the bumps the camera glides over (its neck never up into the picture).
		my_body.hang(eye + Vector3(0, clampf(my_shadow.ground.position.y * my_shadow.scale.y - cam_up, -0.3, 0.04), 0))
	camera.position = eye
	camera.rotation = Vector3(look_pitch, token.rotation.y, 0)
	if view != null:
		view.fx.set_eyes(camera.position)


# ---------------- UI ----------------

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	splash = Splash.new()
	layer.add_child(splash)
	link.world_known.connect(func(w): splash.find(link.base_url, w))

	# The opening screens (opening_look.gd). First: GM or player
	var box := _opening_panel(layer)
	start_panel = _panel_of(box)
	var row := _add_row(box)
	Opening.main_button(_add_button(row, "Join as GM", func(): _pick_role("gm")), 250, 26)
	Opening.main_button(_add_button(row, "Join as Player", func(): _pick_role("player")), 250, 26)
	row = _add_row(box)
	Opening.heading(_add_label(row, "Graphics"))
	quality_pick = OptionButton.new()
	for q in ["Low (weak PCs)", "Medium", "High"]:
		quality_pick.add_item(q)
	InputActions.bind_text(quality_pick, "tooltip_text", "How many lights shine and cast shadows at once, and how sharp model textures are (low 512, medium 1024, high 2048 pixels; from the next scene). {quality} changes it in the game.")
	quality_pick.item_selected.connect(func(i): _set_quality(i, true))
	row.add_child(quality_pick)
	_add_button(row, "Settings", func(): settings.open()).tooltip_text = "Graphics, controls and interface, saved on this computer."
	row = _add_row(box)
	send_logs = CheckBox.new()
	send_logs.text = Settings.SEND_LOGS
	send_logs.tooltip_text = Settings.SEND_LOGS_TIP
	send_logs.toggled.connect(func(on: bool):
		settings.set_value("send_logs", on)
		settings.save())
	row.add_child(send_logs)
	if not DebugLog.instance.beside_game and not OS.has_feature("editor"):
		var where: Label = Opening.Status.new()
		where.text = Settings.log_place()
		where.add_theme_font_size_override("font_size", 12)
		box.add_child(where)

	# Connect screen
	box = _opening_panel(layer)
	connect_panel = _panel_of(box)
	Opening.heading(_add_label(box, "Foundry server URL"))
	url_edit = LineEdit.new()
	url_edit.placeholder_text = "http://localhost:30000"
	url_edit.custom_minimum_size = Vector2(420, 0)
	url_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_edit.text_submitted.connect(func(_t): _on_connect_pressed())
	var url_row := HBoxContainer.new()
	box.add_child(url_row)
	url_row.add_child(url_edit)
	url_recent = MenuButton.new()
	url_recent.text = "Recent"
	url_recent.flat = false
	url_recent.tooltip_text = "The servers you were on before, the last one first."
	url_recent.get_popup().index_pressed.connect(func(i: int): url_edit.text = url_recent.get_popup().get_item_text(i))
	url_row.add_child(url_recent)
	row = _add_row(box)
	_add_button(row, "Back", func(): _show_only(start_panel))
	Opening.main_button(_add_button(row, "Connect", _on_connect_pressed))
	connect_status = Opening.Status.new()
	box.add_child(connect_status)

	# GM screen: who joins, the rules bot's user and your own GM user. Filled in from Foundry's
	# Gamemaster users and what is remembered; nothing joins before its button is clicked.
	box = _opening_panel(layer)
	gm_panel = _panel_of(box)
	row = _add_row(box)
	row.add_theme_constant_override("separation", 4)
	var whos := ButtonGroup.new()
	for w in [["both", "Bot and GM", "The rules bot is started, then you join."],
			["bot", "Bot only", "Only the rules bot is started, so that players can play. You can join later."],
			["gm", "GM only", "Only you join, with the rules bot that is in Foundry already, or without one: it can join later."]]:
		var b := _add_button(row, w[1], _set_gm_who.bind(w[0]))
		b.toggle_mode = true
		b.button_group = whos
		b.tooltip_text = w[2]
		for style in ["pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(style, Opening.chosen())
		gm_who_buttons[w[0]] = b
	var sides := _add_row(box)
	sides.add_theme_constant_override("separation", 28)
	var side := _add_side(sides, "Your GM user")
	gm_user_pick = OptionButton.new()
	side.add_child(gm_user_pick)
	gm_password = LineEdit.new()
	gm_password.secret = true
	gm_password.placeholder_text = "Your password (empty if none)"
	gm_password.text_submitted.connect(func(_t): _on_gm_join_pressed())
	side.add_child(gm_password)
	side = _add_side(sides, "Rules bot user (a second Gamemaster)")
	gm_bot_pick = OptionButton.new()
	side.add_child(gm_bot_pick)
	gm_bot_password = LineEdit.new()
	gm_bot_password.secret = true
	gm_bot_password.placeholder_text = "Bot password (empty if none)"
	side.add_child(gm_bot_password)
	row = _add_row(box)
	gm_remember = CheckBox.new()
	gm_remember.text = "Remember passwords on this computer"
	gm_remember.button_pressed = true
	gm_remember.tooltip_text = "Saves the passwords in a plain text file on this computer: " + ProjectSettings.globalize_path(LAUNCH_FILE)
	row.add_child(gm_remember)
	gm_http_warn = _http_warn_label(box)
	row = _add_row(box)
	_add_button(row, "Back", _on_back_pressed)
	gm_go = Opening.main_button(_add_button(row, "Launch bot and join", _on_gm_join_pressed))
	box.add_theme_constant_override("separation", 6)  # (the picture's title has to stay in sight on a low screen)
	gm_status = Opening.Status.new()
	box.add_child(gm_status)

	# User screen: pick your pre-made Foundry user
	box = _opening_panel(layer)
	user_panel = _panel_of(box)
	sides = _add_row(box)
	sides.add_theme_constant_override("separation", 28)
	side = _add_side(sides, "Pick your Foundry user")
	user_list = ItemList.new()
	user_list.custom_minimum_size = Vector2(320, 170)
	user_list.item_activated.connect(func(_i): _on_join_pressed())
	side.add_child(user_list)
	user_side = side
	side = _add_side(sides, "")
	# Shown only if Foundry doesn't send its user list: type the name instead.
	name_label = Opening.heading(_add_label(side, "Your Foundry user name"))
	name_edit = LineEdit.new()
	name_edit.text_submitted.connect(func(_t): _on_join_pressed())
	side.add_child(name_edit)
	Opening.heading(_add_label(side, "Password"))
	password_edit = LineEdit.new()
	password_edit.secret = true
	password_edit.placeholder_text = "Empty if it has none"
	password_edit.text_submitted.connect(func(_t): _on_join_pressed())
	side.add_child(password_edit)
	row = _add_row(side)
	_add_button(row, "Back", _on_back_pressed)
	Opening.main_button(_add_button(row, "Join", _on_join_pressed))
	user_status = Opening.Status.new()
	side.add_child(user_status)
	user_http_warn = _http_warn_label(box)
	splash.screens = [start_panel, connect_panel, gm_panel, user_panel]
	Opening.version(splash)
	splash.hold = _not_there_yet

	# What the player sees while playing: pieces to move, resize and hide (hud.gd).
	hud = Hud.new()
	hud.hotbar.run_action = _run_action
	acts_menu.index_pressed.connect(func(i: int): _act_mine(str(acts_menu.get_item_metadata(i))))
	acts_menu.max_size = Vector2i(420, 560)
	add_child(acts_menu)
	hud.hotbar.choices = _slot_choices
	hud.on_test = _run_action
	hud.on_skin = _dress_ui
	layer.add_child(hud)
	roll_label = hud.feed.source()
	scene_label = hud.feed.source()
	gm_return_button = _add_button(hud, "", _return_to_gm)
	gm_return_button.focus_mode = Control.FOCUS_NONE
	InputActions.bind_text(gm_return_button, "text", "Return to GM ({return_gm})")
	gm_return_button.tooltip_text = "Back to the GM view, as you left it."
	hud.add_piece("return_gm", gm_return_button, false)  # only while the GM plays a character
	riding = preload("res://riding.gd").new()
	riding.main = self
	add_child(riding)
	placing = preload("res://placing.gd").new()
	placing.main = self
	add_child(placing)
	placing.build_bar(hud)
	throwing = preload("res://throwing.gd").new()
	throwing.main = self
	add_child(throwing)
	in_reach = preload("res://in_reach.gd").new()
	in_reach.main = self
	add_child(in_reach)
	followers = preload("res://follower_orders.gd").new()
	followers.main = self
	add_child(followers)
	party = preload("res://party_bar.gd").new()
	party.pick = _go_into
	party.order = func(what: String, e: Dictionary, to: String): _order(what, e, to)
	party.players = func() -> Array:
		return others.keys().filter(func(u): return not others[u].get("away", false) and not others[u].get("extra", false)) \
				.map(func(u): return {"id": u, "name": others[u].get("name", "?")})
	party.body_of = func(e: Dictionary): return _body_of({"userId": e.get("userId", ""), "id": e.get("tokenId", "")})
	party.look_of = func(e: Dictionary) -> Dictionary: return looks.get(str(e.get("userId", "")), {})
	hud.add_piece("party", party, false)  # from two characters on (message "party")
	box = _make_panel(hud)
	box.custom_minimum_size = Vector2(320, 0)
	dl_state = _add_label(box, "")
	dl_bar = ProgressBar.new()
	dl_bar.show_percentage = false
	dl_bar.custom_minimum_size = Vector2(320, 10)
	box.add_child(dl_bar)
	dl_label = _add_label(box, "")
	asset_retry = _add_button(box, "Retry", _retry_assets)
	asset_retry.focus_mode = Control.FOCUS_NONE
	asset_retry.visible = false
	hud.add_piece("downloads", _panel_of(box), false)  # while files download or failed (_update_downloads)
	box = _make_panel(hud)
	var player_keys := _add_label(box, InputActions.help_text("player"))  # from the action registry (F1 shows the same)
	player_keys.add_theme_font_size_override("font_size", 12)
	InputActions.on_changed(func(): player_keys.text = InputActions.help_text("player"))
	hud.add_piece("keys", _panel_of(box), true)
	reach_ring = Reach.make_ground_ring()
	add_child(reach_ring)

	# Big messages from triggers (SAY), top centre.
	say_label = Label.new()
	say_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, int(SAY_TOP))
	say_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	say_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	say_label.add_theme_font_size_override("font_size", 28)
	say_label.add_theme_color_override("font_outline_color", Color.BLACK)
	say_label.add_theme_constant_override("outline_size", 8)
	say_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	say_label.visible = false
	layer.add_child(say_label)

	# A lost connection: over everything but Settings and the Game menu (30).
	var top := CanvasLayer.new()
	top.layer = 26
	add_child(top)
	lost_panel = PanelContainer.new()
	lost_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 130)  # (under the turn order)
	lost_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	lost_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lost_panel.visible = false
	var solid := StyleBoxFlat.new()  # (it may lie over the GM's windows)
	solid.bg_color = Color("1b1b20")
	solid.border_color = Color("e0a030")
	solid.set_border_width_all(1)
	solid.set_corner_radius_all(4)
	solid.set_content_margin_all(10)
	lost_panel.add_theme_stylebox_override("panel", solid)
	top.add_child(lost_panel)
	lost_label = _add_label(lost_panel, "")
	lost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func _make_panel(parent: Node) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.position = Vector2(12, 12)
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)
	return box


func _opening_panel(parent: Node) -> VBoxContainer:
	var box := _make_panel(parent)
	Opening.place(_panel_of(box))
	return box


func _add_row(parent: Node) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	return row


# One half of an opening screen.
func _add_side(parent: Node, title: String) -> VBoxContainer:
	var side := VBoxContainer.new()
	side.custom_minimum_size.x = 320
	side.add_theme_constant_override("separation", 8)
	parent.add_child(side)
	if title != "":
		Opening.heading(_add_label(side, title))
	return side


func _add_label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _http_warn_label(parent: Node) -> Label:
	var l := Label.new()
	l.text = "This connection isn't encrypted (http): others on the way could read your password."
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", STALL_AMBER)
	l.visible = false
	parent.add_child(l)
	return l


func _add_button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(action)
	parent.add_child(b)
	return b


# A player who doesn't stand in a scene yet: the log-in picture stays, never the empty world.
func _not_there_yet() -> bool:
	return making or joined and not is_dm and not in_scene


func _show_only(panel: Control) -> void:
	for p in [start_panel, connect_panel, gm_panel, user_panel, hud]:
		p.visible = (p == panel)


# Panels sit inside a MarginContainer; this returns the PanelContainer.
func _panel_of(box: VBoxContainer) -> PanelContainer:
	return box.get_parent().get_parent()


# ---------------- Buttons ----------------

func _pick_role(role: String) -> void:
	splash.reset()
	join_role = role
	connect_status.text = ""
	_fill_recent()
	_show_only(connect_panel)
	url_edit.grab_focus()


func _fill_recent() -> void:
	var pop := url_recent.get_popup()
	pop.clear()
	for u in launch.get_value("last", "urls", []):
		pop.add_item(str(u))
	url_recent.visible = pop.item_count > 1


# This server answered: it goes to the top of the recent ones.
func _note_server() -> void:
	var now := url_edit.text.strip_edges().trim_suffix("/")
	var list: Array = launch.get_value("last", "urls", []).filter(func(u): return u != now)
	launch.set_value("last", "urls", [now] + list)
	_save_launch()


func _on_connect_pressed() -> void:
	launch.set_value("last", "url", url_edit.text.strip_edges())
	_save_launch()
	connect_status.text = "Connecting ..."
	link.fetch_users(url_edit.text)


func _on_back_pressed() -> void:
	gm_target = {}  # (a rules bot that is starting goes on)
	gm_pressed = false
	waiting_for_bot = -1.0
	link.close()
	splash.reset()
	connect_status.text = ""
	_fill_recent()
	_show_only(connect_panel)


func _on_join_pressed() -> void:
	if users.is_empty():
		var typed := name_edit.text.strip_edges()
		if typed == "":
			user_status.text = "Type your Foundry user name first."
			return
		user_status.text = "Logging in as " + typed + " ..."
		link.login("", typed, password_edit.text)
		return
	var sel := user_list.get_selected_items()
	if sel.is_empty():
		user_status.text = "Select your user first."
		return
	var u: Dictionary = users[int(user_list.get_item_metadata(sel[0]))]
	if u["active"]:
		user_status.text = str(u["name"]) + " is already logged in somewhere else."
		return
	user_status.text = "Logging in as " + str(u["name"]) + " ..."
	launch.set_value(_launch_section(), "player", str(u["name"]))
	_save_launch()
	link.login(str(u["id"]), str(u["name"]), password_edit.text)


# ---------------- Join as GM ----------------

func _save_launch() -> void:
	if launch.save(LAUNCH_FILE) == OK and OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(LAUNCH_FILE, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)


# Normalized server address without scheme, /join, /game or trailing slashes; host in lower case.
static func _server_key(text: String) -> String:
	var t := text.strip_edges()
	var low := t.to_lower()
	if low.begins_with("https://"):
		t = t.substr(8)
	elif low.begins_with("http://"):
		t = t.substr(7)
	while t.ends_with("/"):
		t = t.substr(0, t.length() - 1)
	for suffix in ["/join", "/game"]:
		if t.to_lower().ends_with(suffix):
			t = t.substr(0, t.length() - suffix.length())
	while t.ends_with("/"):
		t = t.substr(0, t.length() - 1)
	var slash := t.find("/")
	if slash >= 0:
		return t.substr(0, slash).to_lower() + t.substr(slash)
	return t.to_lower()


func _launch_section() -> String:
	var addr: String = str(link.base_url) if str(link.base_url) != "" else url_edit.text.strip_edges()
	var key := _server_key(addr)
	var sec := "server " + key
	if key == "":
		return sec
	# Move any older spelling of this server (scheme, casing, /join, /game, trailing slash) into one section.
	var moved := false
	for old in launch.get_sections():
		if old.begins_with("server ") and old != sec and _server_key(old.substr(7)) == key:
			for k in launch.get_section_keys(old):
				if not launch.has_section_key(sec, k):
					launch.set_value(sec, k, launch.get_value(old, k))
			launch.erase_section(old)
			moved = true
	if moved:
		_save_launch()
	return sec


func _show_gm_login(list: Array) -> void:
	gm_users = list.filter(func(u): return u.get("gm", false))
	connect_status.text = ""
	if gm_users.is_empty():
		connect_status.text = "Foundry has no Gamemaster user to join as."
		_show_only(connect_panel)
		return
	var sec := _launch_section()
	var saved_bot := str(launch.get_value(sec, "bot_user", ""))
	var saved_gm := str(launch.get_value(sec, "gm_user", ""))
	# The bot: the remembered one, else a GM user with "bot" in its name, else the first.
	var bot_i := -1
	for i in gm_users.size():
		var n := str(gm_users[i]["name"])
		if n == saved_bot or (bot_i < 0 and saved_bot == "" and n.to_lower().contains("bot")):
			bot_i = i
	bot_i = maxi(bot_i, 0)
	# You: the remembered one, else the first other GM user.
	var gm_i := -1
	for i in gm_users.size():
		if i != bot_i and (gm_i < 0 or str(gm_users[i]["name"]) == saved_gm):
			gm_i = i
	_fill_gm_picks(bot_i, maxi(gm_i, 0))
	gm_remember.button_pressed = bool(launch.get_value(sec, "remember_passwords", true))
	gm_bot_password.text = str(launch.get_value(sec, "bot_password", ""))
	gm_password.text = str(launch.get_value(sec, "gm_password", ""))
	gm_http_warn.visible = FoundryLink.is_remote_http(link.base_url)
	gm_status.text = " "  # keeps its line: a status appearing later would move "Join" from under the mouse
	gm_who_buttons["both"].button_pressed = true
	_set_gm_who("both")
	_show_only(gm_panel)


func _fill_gm_picks(bot_i: int, gm_i: int) -> void:
	gm_bot_pick.clear()
	gm_user_pick.clear()
	for u in gm_users:
		var label := str(u["name"]) + ("   (already logged in)" if u["active"] else "")
		gm_bot_pick.add_item(label)
		gm_user_pick.add_item(label)
	gm_bot_pick.select(bot_i)
	gm_user_pick.select(gm_i)


# Who joins: the other one's user and password aren't needed.
func _set_gm_who(who: String) -> void:
	gm_who = who
	gm_go.text = {"both": "Launch bot and join", "bot": "Launch bot", "gm": "Join"}[who]
	gm_bot_pick.disabled = who == "gm"
	gm_bot_password.editable = who != "gm"
	gm_user_pick.disabled = who == "bot"
	gm_password.editable = who != "bot"


func _on_gm_join_pressed() -> void:
	if gm_pressed or waiting_for_bot >= 0.0:
		return  # it is under way
	# The window may have been open for long: who is logged in now?
	gm_pressed = true
	gm_status.text = "Connecting ..."
	link.fetch_users(link.base_url)


# The button was clicked, and this is who is in Foundry.
func _gm_join(list: Array) -> void:
	gm_pressed = false
	var names := [str(gm_users[gm_bot_pick.selected]["name"]), str(gm_users[gm_user_pick.selected]["name"])]
	var now := list.filter(func(u): return u.get("gm", false))
	var at := names.map(func(n): return now.find_custom(func(u): return str(u["name"]) == n))
	if -1 in at:
		gm_status.text = "Foundry's users have changed. Go back and connect again."
		return
	gm_users = now
	_fill_gm_picks(at[0], at[1])
	var b: Dictionary = gm_users[at[0]]
	var me: Dictionary = gm_users[at[1]]
	if gm_who == "both" and b == me:
		gm_status.text = "The bot and you need different users: the rules bot has a Gamemaster user of its own in Foundry (e.g. RulesBot)."
		return
	if gm_who != "bot" and me["active"]:
		gm_status.text = str(me["name"]) + " is already logged in somewhere else."
		return
	var sec := _launch_section()
	var remember := gm_remember.button_pressed
	launch.set_value(sec, "remember_passwords", remember)
	if gm_who != "gm" or b != me:
		launch.set_value(sec, "bot_user", b["name"])
		if remember:
			launch.set_value(sec, "bot_password", gm_bot_password.text)
	if gm_who != "gm":
		_bot_passwords[sec] = gm_bot_password.text
	elif not _bot_passwords.has(sec) and gm_bot_password.text != "":
		_bot_passwords[sec] = gm_bot_password.text
	if gm_who != "bot" or b != me:
		launch.set_value(sec, "gm_user", me["name"])
		if remember:
			launch.set_value(sec, "gm_password", gm_password.text)
	if not remember:
		for k in ["bot_password", "gm_password"]:
			if launch.has_section_key(sec, k):
				launch.erase_section_key(sec, k)
	_save_launch()
	gm_target = me if gm_who != "bot" else {}
	if gm_who == "gm":
		_gm_log_in(BOT_ANSWER if b["active"] else BOT_ALONE)
	elif b["active"]:
		_on_bot_ready()  # it is in Foundry already (started earlier, or by hand)
	else:
		gm_status.text = "Starting the rules bot ..."
		_launch_bot(str(b["name"]), gm_bot_password.text)


# Unless that very one is on its way already.
func _launch_bot(bot_user: String, password: String) -> void:
	if not bot.busy_with(link.base_url, bot_user, password):
		bot.start(link.base_url, bot_user, password)
	elif bot.is_in():
		_on_bot_ready()


# File > Launch bot: the GM is in, and the rules bot isn't.
func _launch_bot_later() -> void:
	var sec := _launch_section()
	var bot_user := str(launch.get_value(sec, "bot_user", ""))
	if bot_user in ["", gm_name]:
		_say_lost("The rules bot needs a Gamemaster user of its own in Foundry. Pick it when you join.")
		return
	var bot_pass: String = _bot_passwords[sec] if _bot_passwords.has(sec) else str(launch.get_value(sec, "bot_password", ""))
	_launch_bot(bot_user, bot_pass)


func _bot_missing() -> bool:
	return (not rejoin.is_empty() or quiet > QUIET) and not bot.busy()


func _on_bot_ready() -> void:
	if gm_target.is_empty():
		gm_status.text = "The rules bot is in Foundry: players can join. A bot started here runs until you close this game."
		return
	_gm_log_in(BOT_TIMEOUT)


# wait = seconds until we go in without an answer from a rules bot.
func _gm_log_in(wait: float) -> void:
	gm_status.text = "Logging in as " + str(gm_target["name"]) + " ..."
	gm_wait = wait
	gm_name = str(gm_target["name"])
	link.login(str(gm_target["id"]), gm_name, gm_password.text)
	gm_target = {}


# No rules bot answers: the GM goes in all the same, as after one that was lost. It is asked
# again and again, and once there is one we join it (_back_in).
func _enter_alone() -> void:
	waiting_for_bot = -1.0
	joined_boot = ""
	gm_alone = true
	_enter_gm(gm_name)
	link.lost = true
	rejoin = {"tries": 0, "in": true}
	join_resend = JOIN_RESEND
	_say_lost("There is no rules bot in Foundry yet. What needs it waits.\nFile > Launch bot starts it.")


# The GM view: no character or token.
func _enter_gm(gm: String) -> void:
	is_dm = true
	pictures.gm = true
	joined = true
	viewed_sent = ""
	token.visible = false
	_show_only(null)
	panels.role = "dm"
	view.fx.dm = true
	view.fx.show_marks = bool(settings.value("show_fx_icons"))  # View > Show light/sound icons
	if dm.loaded_scene == "":
		view.set_sky({})  # nothing is open yet: the empty world has the open sky
	view.fx.apply_env()
	_dress_ui()
	dm.activate(gm)


func _on_bot_failed(message: String) -> void:
	gm_target = {}
	gm_status.text = message
	if joined:
		_say_lost(message)
	elif hud.visible:
		roll_label.text = message
	elif connect_panel.visible:
		connect_status.text = message


# ---------------- Foundry link ----------------

func _on_users_received(list: Array) -> void:
	_note_server()
	if gm_pressed:
		_gm_join(list)
		return
	if join_role == "gm":
		_show_gm_login(list)
		return
	# Players only see player users (the DM and the rules bot are Gamemasters).
	list = list.filter(func(u): return not u.get("gm", false))
	users = list
	user_list.clear()
	for i in users.size():
		var u: Dictionary = users[i]
		var label := str(u["name"])
		if u["active"]:
			label += "   (already logged in)"
		var idx := user_list.add_item(label)
		user_list.set_item_metadata(idx, i)
		if not u["active"] and str(u["name"]) == str(launch.get_value(_launch_section(), "player", "")):
			user_list.select(idx)  # who you were last time
	var has_list := users.size() > 0
	user_side.visible = has_list
	name_label.visible = not has_list
	name_edit.visible = not has_list
	name_edit.text = ""
	user_status.text = ""
	password_edit.text = ""
	user_http_warn.visible = FoundryLink.is_remote_http(link.base_url)
	connect_status.text = ""
	_show_only(user_panel)


# "mix" and "clock" say how far the music and the time are. If the game stood still just now
# (reading files while joining), what they say is old, and we would stay behind the others: ask again.
func _ask_time() -> void:
	if maxi(frame_took, Time.get_ticks_msec() - frame_at) > 300 and not time_asked:
		time_asked = true
		get_tree().create_timer(0.5).timeout.connect(func():
			time_asked = false
			if joined:
				_send({"type": "time-get"}))


func _on_logged_in(_user_id: String) -> void:
	DebugLog.event("connection", "logged in as %s" % join_role)
	if not rejoin.is_empty():
		rejoin["in"] = true
		join_resend = JOIN_RESEND
		for o in [view.tex, sounds, models, assets]:
			o.session = link.session
		_say_lost("Back in Foundry. Waiting for the rules bot ...")
		_send({"type": "join"})
		return
	view.tex.base_url = link.base_url  # custom textures come from this Foundry server
	view.tex.session = link.session
	sounds.base_url = link.base_url  # sound files too
	sounds.session = link.session
	models.base_url = link.base_url  # imported character models too
	models.session = link.session
	assets.setup(link.base_url, link.session)  # library lists; files come when a scene or look needs them
	user_status.text = "Logged in. Waiting for the rules bot ..."
	gm_status.text = user_status.text
	waiting_for_bot = gm_wait if gm_panel.visible else BOT_TIMEOUT
	join_resend = JOIN_RESEND
	_send({"type": "join"})


func _on_failed(message: String) -> void:
	if not rejoin.is_empty():
		_rejoin_later()
		return
	waiting_for_bot = -1.0
	gm_pressed = false
	if gm_panel.visible:
		gm_status.text = message
	elif user_panel.visible:
		user_status.text = message
	elif hud.visible:
		roll_label.text = message
	else:
		connect_status.text = message
		_show_only(connect_panel)


func _on_disconnected() -> void:
	DebugLog.event("connection", "lost")
	if not rejoin.is_empty():
		_rejoin_later()
	elif link.can_log_in_again() and (joined or making):
		link.lost = true
		rejoin = {"tries": 0}
		_rejoin_later()
	else:
		_leave_game("Lost connection to Foundry.")


# ---------------- A lost connection ----------------

const REJOIN_GIVE := 40.0  # seconds one try may take
const QUIET := 8.0         # seconds without a word from the rules bot (it says something every second)


const BOT_GIVE := 90.0     # and then the GM's game starts it anew


# The rules bot was started anew and doesn't know us: we join again, and stay where we are meanwhile.
func _join_anew() -> void:
	link.lost = true
	rejoin = {"tries": 0, "in": true}
	join_resend = JOIN_RESEND
	_say_lost("The rules bot is back. Joining again ...")
	_send({"type": "join"})


func _rejoin_later() -> void:
	link.close()
	rejoin.erase("in")
	rejoin["next"] = Time.get_ticks_msec() + mini(10, 1 + int(rejoin["tries"])) * 1000
	rejoin["tries"] = int(rejoin["tries"]) + 1
	_say_lost("The connection to Foundry was lost. Trying to get back in ...")


func _rejoin_tick(delta: float) -> void:
	if rejoin.is_empty():
		var was := quiet
		quiet = quiet + minf(delta, 0.5) if joined else 0.0
		if int(quiet / 3.0) > int(was / 3.0):
			_send({"type": "here"})  # it may think we have left
		if quiet > QUIET and not lost_panel.visible:
			_say_lost("The rules bot isn't answering. It comes back by itself: just wait ...")
		link.doubt = quiet > QUIET
		if quiet > BOT_GIVE and is_dm and bot.running() and link.server_heard():
			quiet = 0.0  # (the next look at it in as long again)
			bot.restart()
		return
	var now := Time.get_ticks_msec()
	if rejoin.get("in", false):
		join_resend -= delta
		if join_resend <= 0.0:
			join_resend = JOIN_RESEND
			_send({"type": "join"})
	elif int(rejoin["next"]) == 0:
		if now - int(rejoin["began"]) > REJOIN_GIVE * 1000.0:
			_rejoin_later()
	elif now >= int(rejoin["next"]):
		rejoin["next"] = 0
		rejoin["began"] = now
		link.log_in_again(int(rejoin["tries"]) % 2 == 0)  # with our old session, then anew


func _end_rejoin() -> void:
	rejoin = {}
	link.lost = false
	quiet = 0.0
	lost_panel.visible = false


func _say_lost(text: String) -> void:
	lost_label.text = text + ("\nFile > Leave game... takes you to the start screen." if is_dm and not possessing else "\nThe Game menu (%s) has Leave game." % InputActions.key_text("cancel"))
	lost_panel.visible = true


# We are in again: the same world, from how things stand now.
func _back_in(msg: Dictionary) -> void:
	DebugLog.event("connection", "back in the game")
	var dm_now := str(msg.get("role", "")) == "dm"
	if dm_now != is_dm:
		_leave_game("Your user has another role in Foundry now. Join again.")
		return
	_start_over()
	roll_prompt.forget(true)
	if is_dm:
		trade_window.close()
		if possessing:
			_end_possession("")
			dm.show_note("The connection was lost: you are back in the GM view.")
		viewed_sent = ""  # so the bot says how things stand there
		if gm_alone:
			gm_alone = false
			dm.content.refresh()  # nobody could answer it before
		return
	same_scene = load_state == ""
	_on_playing(msg.merged({"again": true, "main": true, "tokenId": "", "enemy": false, "ownerId": "", "hotbar": str((msg.get("character", {}) as Dictionary).get("name", ""))}, true))
	var fb = msg.get("fallbacks", [])
	start_fallbacks = fb if fb is Array else []
	start_check = true


# What we had asked the rules bot for will not be answered any more.
func _start_over() -> void:
	turn_waiting = false
	party.waiting = false
	look_saving = false
	models.restart()
	pictures.uploader.restart()
	sheet_import.on_error("The connection was lost. Please try again.")
	macro_editor.on_error()
	if not assets._errors.is_empty():
		assets.retry_failed()
	if is_dm:
		dm.reconnected()


func _leave_game(message: String) -> void:
	DebugLog.event("game", "left", {"why": message})
	if is_dm and quiet > QUIET and bot.running():
		bot.stop()  # it doesn't answer: joining again starts it anew
	_load_cancel()
	load_name = ""
	load_accept.clear()
	_end_rejoin()
	gm_alone = false
	same_scene = false
	joined = false
	making = false
	in_scene = false
	char_creator.end_first()
	is_dm = false
	pictures.gm = false
	pictures.reset()
	models.forget_uploads()
	possessing = false
	possess_id = ""
	possess_enemy = false
	possess_owner = ""
	hud.show_piece("return_gm", false)
	hud.editor.close()
	dm.deactivate()
	mix_player.set_list([])
	roll_prompt.reset()
	roll_log.clear()
	handouts.reset()
	roll_log.close()
	death.reset()
	party.waiting = false
	party.show_list([])
	graves.show_list([])
	hud.show_piece("party", false)
	view.clear()
	scene_label.text = ""
	if scene_request != null:
		scene_request.cancel_request()
		scene_request.queue_free()
		scene_request = null
	waiting_for_bot = -1.0
	token.visible = false
	for id in others.keys():
		others[id]["node"].queue_free()
	others.clear()
	bodies.clear()
	loot_window.forget()
	shop_window.forget()
	thing_window.forget()
	cargo_window.forget()
	trade_window.forget()
	for id in enemies.keys():
		enemies[id]["node"].queue_free()
	enemies.clear()
	enemy_looks.clear()
	look_requests.clear()
	npc_edit = []
	arts.clear()
	attack_wait = 0.0
	my_targets.clear()
	hud.set_target("")
	_on_turn_state({"active": false})
	sheet.stop()
	_close_look_editor()
	look_drafts.clear()
	my_char = ""
	looks.clear()
	my_look = {}
	look_saving = false
	say_label.visible = false
	say_timer = 0.0
	link.close()
	connect_status.text = message
	_show_only(connect_panel)
	_dress_ui()


# The player's own screen: character panel, sheet and hotbar, first-person camera.
# Used when a player joins, and when the GM plays a token ("Play as").
func _setup_player(c: Dictionary, pos: Dictionary, hotbar: String, light) -> void:
	if death.active():
		char_creator.close()
	loot_window.close()
	shop_window.close()
	thing_window.close()
	cargo_window.close()
	trade_window.close()
	death.reset()  # the rules bot says it again if this one is down
	here_ms = Time.get_ticks_msec()
	# Until the sheet comes, which says the rest.
	hud.show_content({"health": {"value": c.get("hp", 0), "max": c.get("maxHp", 0)}})
	_my_effects({}, null)  # (the next "positions" says them)
	hud.set_light(light)
	token_label.text = str(c.get("name", ""))
	hud.set_name_text(token_label.text)
	my_char = str(c.get("id", ""))
	sheet.set_character(_whose())
	sheet.tabs.mark("look", look_drafts.has(_whose()))
	my_targets.clear()
	me_led = {}
	token.position = Vector3(float(pos.get("x", 0.0)), float(pos.get("y", 0.0)), float(pos.get("z", 0.0)))
	token.rotation.y = 0.0
	view.fx.set_carried("me", token, light)
	# First person: our own body would block the camera, so it stays hidden.
	token.visible = false
	last_sent = Vector2(token.position.x, token.position.z)
	last_sent_yaw = 0.0
	panels.role = "player"
	hud.hotbar.start(hotbar)
	my_act = ""
	_send({"type": "sheet-get"})
	_send({"type": "macro-list"})  # for the hotkey slots
	send_timer = 0.0
	sample_timer = 0.0
	path_buffer.clear()
	roll_label.text = ""
	joined = true
	_update_camera()
	_show_only(hud)
	_dress_ui()


# True while this screen plays a character: a player, or the GM during Play as.
func _playing() -> bool:
	return not is_dm or possessing


# Which keys the F1 Help overlay lists: the player's, or the GM's for the mode in use.
func _help_mode() -> String:
	if _playing():
		return "player"
	return "gm_scene" if dm.edit_mode else "gm_play"


# "Play as": the GM plays a token in first person. The DM layer waits, untouched,
# until the GM comes back (Return to GM or F4). is_dm stays true.
func _start_possession(msg: Dictionary) -> void:
	await dm.standing()  # (or half a scene would be kept for the way back)
	if possessing:
		return
	area.stop()
	sheet.edit.close()
	possessing = true
	possess_id = str(msg.get("tokenId", ""))
	possess_enemy = bool(msg.get("enemy", false))
	possess_owner = str(msg.get("ownerId", ""))
	dm.suspend()
	# Play as plays in the scene the GM viewed, as players get it from the rules bot (doors,
	# walls, loot), not the GM's working copy; Return to GM restores that copy.
	gm_scene_copy = view.to_data()
	gm_scene_level = view.edit_level
	if str(msg.get("scene", "")) != "":
		_fetch_scene({"name": msg.get("scene", ""), "path": msg.get("scenePath", ""), "version": msg.get("sceneVersion", "")})
	look_mode = true
	look_pitch = 0.0
	turn_used = 0.0
	turn_walker = false  # (what is used up comes with the next turn-state)
	turn_counts = []
	turn_waiting = false
	attack_wait = 0.0
	var c: Dictionary = msg["character"] if msg.get("character") is Dictionary else {}
	var pos: Dictionary = msg["position"] if msg.get("position") is Dictionary else {}
	_setup_player(c, pos, _hotbar_path(str(msg.get("hotbar", ""))), msg.get("light"))
	view.fx.dm = false  # through its eyes: its darkness and its darkvision
	view.fx.set_vision(msg.get("vision"))
	token.rotation.y = float(msg.get("rot", 0.0))
	last_sent_yaw = token.rotation.y
	last_sent_y = token.position.y
	_update_camera()
	hud.show_piece("return_gm", true)
	sheet.characters.visible = false  # the GM switches with Play as, not here
	char_creator.close()
	roll_label.text = "Playing as %s. Return to GM (%s) goes back." % [str(c.get("name", "?")), InputActions.key_text("return_gm")]
	if warn_dialog != null and is_instance_valid(warn_dialog):
		warn_dialog.queue_free()
	warn_dialog = null
	var warn := str(msg.get("warning", ""))
	if warn != "":
		warn_dialog = AcceptDialog.new()
		warn_dialog.title = "Play as"
		warn_dialog.dialog_text = warn
		hud.add_child(warn_dialog)
		warn_dialog.popup_centered()


func _warning_open() -> bool:
	return warn_dialog != null and is_instance_valid(warn_dialog) and warn_dialog.visible


# A click on one of our portraits, or its key: the rules bot puts us in that
# character (it answers "playing"). The one we leave stays where it is.
func _go_into(e: Dictionary) -> void:
	if making:
		_send({"type": "char-play", "actorId": str(e.get("actorId", ""))})
		return
	if e.is_empty() or bool(e.get("current", false)) or party.waiting or is_dm or load_state != "":
		return
	_send_path(true)
	party.waiting = true
	roll_label.text = "Switching to %s ..." % str(e.get("name", "?"))
	var msg := {"type": "char-play", "actorId": str(e.get("actorId", "")), "tokenId": str(e.get("tokenId", ""))}
	if not bool(e.get("here", true)):
		var p := _spot_beside()
		msg["near"] = {"x": p.x, "z": p.z, "y": p.y}
	_send(msg)


# What we tell our characters nobody is in: "follow", "stay", "go" (to where we look) or
# "give" (to a player: to). One of them, or (e empty) all.
# picked, at: a right click with these followers picked (follower_orders.gd).
func _order(what: String, e: Dictionary, to := "", picked := [], at = null) -> void:
	if is_dm or load_state != "" or making:
		return
	var who: Array = picked if not picked.is_empty() else [e] if not e.is_empty() else party.entries.filter(func(x): return bool(x.get("here", false)) and not bool(x.get("current", false)) \
			and not bool(x.get("dead", false)) and str(x.get("by", "")) == "")
	if who.is_empty():
		roll_label.text = "You have no followers here."
		return
	var list: Array = who.map(func(x): return {"tokenId": str(x["tokenId"])} if str(x.get("tokenId", "")) != "" else {"actorId": str(x.get("actorId", ""))})
	if what == "go":
		# (through whoever stands in the way: often the follower itself)
		var aim: Vector2 = at if at != null else pointer._aim() if e.is_empty() else get_viewport().get_visible_rect().size / 2.0
		var hit: Dictionary = view.surface_hit(camera.project_ray_origin(aim), camera.project_ray_normal(aim))
		var spot = hit.get("position")
		var pf := Pathfind.new(view)
		if spot == null or not await pf.ready(get_tree()):
			roll_label.text = "Look at the ground where they should go."
			return
		var places := pf.places(spot, who.size(), {})
		for i in who.size():
			var node = _body_of({"userId": who[i].get("userId", ""), "id": who[i].get("tokenId", "")})
			var way := pf.find((node as Node3D).position, places[i] if i < places.size() else spot) if node != null else {"points": []}
			list[i]["path"] = Pathfind.to_list(way["points"])
	var msg := {"type": "party-order", "do": what, "who": list}
	if to != "":
		msg["player"] = to
	_send(msg)


# A free spot next to us, for a character that comes into the scene.
func _spot_beside() -> Vector3:
	for i in 8:
		var p := token.position + Vector3(0, 0, -1).rotated(Vector3.UP, token.rotation.y + PI / 2.0 + i * PI / 4.0)
		p.y = view.ground_at(Vector2(p.x, p.z), token.position.y)
		if absf(p.y - token.position.y) < 0.5 and view.can_stand(p, BODY_RADIUS) \
				and view.slide_move(token.position, p - token.position, BODY_RADIUS).distance_to(p) < 0.3:
			return p
	return token.position


# We are in this one of our characters now: asked for, or because the one we
# played went away (reason). main: the one we joined with.
func _on_playing(msg: Dictionary) -> void:
	area.stop()
	party.waiting = false
	if look_editor.is_open():
		_leave_look()
	if sheet.own_edit:
		sheet.close()
	if not msg.has("again"):
		macro_editor.close()
		roll_log.close()
	for side in [{"id": possess_id}, {"userId": possess_owner}]:
		var body := _body_of(side)
		if body != null:
			body.visible = true  # the one we leave is seen again
	possessing = not bool(msg.get("main", true))
	possess_id = str(msg.get("tokenId", ""))
	possess_enemy = bool(msg.get("enemy", false))
	possess_owner = str(msg.get("ownerId", ""))
	if not possessing and others.has(link.user_id):
		view.fx.set_carried("p:" + link.user_id, null, null)
		others[link.user_id]["node"].queue_free()
		others.erase(link.user_id)
	attack_wait = 0.0
	turn_used = 0.0
	turn_walker = false  # (what is used up comes with the next turn-state)
	turn_counts = []
	turn_waiting = false
	my_turn = false
	turn_active = false
	look_pitch = 0.0
	start_check = false
	start_fallbacks = []
	var c: Dictionary = msg["character"] if msg.get("character") is Dictionary else {}
	_setup_player(c, msg["position"] if msg.get("position") is Dictionary else {}, _hotbar_path(str(msg.get("hotbar", ""))), msg.get("light"))
	view.fx.set_vision(msg.get("vision"))
	token.rotation.y = float(msg.get("rot", 0.0))
	last_sent_yaw = token.rotation.y
	last_sent_y = token.position.y
	_label_targets()
	_update_camera()
	var why := str(msg.get("reason", ""))
	roll_label.text = "Back in the game." if msg.has("again") else (why + "\n" if why != "" else "") + "You are %s now." % str(c.get("name", "?"))


# Return to GM button or F4: our last steps go first, then the bot lets go.
func _return_to_gm() -> void:
	if not possessing or not is_dm:
		return
	_send_path(true)
	_send({"type": "unpossess"})
	_end_possession("")


# Back to the GM view: camera, mode, tool and selection as the GM left them.
func _end_possession(reason: String) -> void:
	area.stop()
	if look_editor.is_open():
		_leave_look()
	possessing = false
	me_led = {}
	if enemies.has(possess_id):
		(enemies[possess_id]["node"] as Node3D).visible = true
	if others.has(possess_owner):
		(others[possess_owner]["node"] as Node3D).visible = true
	possess_id = ""
	possess_enemy = false
	possess_owner = ""
	if warn_dialog != null and is_instance_valid(warn_dialog):
		warn_dialog.queue_free()
	warn_dialog = null
	sheet.stop()
	macro_editor.close()
	roll_log.close()
	view.fx.set_carried("me", null, null)
	view.fx.dm = true
	view.fx.set_vision(null)
	token.visible = false
	my_turn = false
	turn_active = false
	turn_waiting = false
	if move_ring != null:
		move_ring.visible = false
	_update_turn_label()
	path_buffer.clear()
	hud.show_piece("return_gm", false)
	hud.editor.close()
	sheet.characters.visible = true
	look_pitch = 0.0
	panels.role = "dm"
	_show_only(null)
	_dress_ui()
	# The GM's own copy of the scene comes back exactly as it was left.
	if scene_request != null:
		scene_request.cancel_request()
		scene_request.queue_free()
		scene_request = null
	scene_wait = ""  # the players' scene may still be waiting for its files
	if gm_scene_copy is Dictionary:
		_load_begin("")
		_restore_gm_scene(gm_scene_copy, gm_scene_level)
	gm_scene_copy = null
	dm.resume()
	if reason != "":
		dm.show_error(reason)


# The GM gave a scene another name. All of it goes on as it was; only what we say and hear it by changes.
func _scene_renamed(was: String, now: String) -> void:
	if was == "" or now == "" or not joined:
		return
	if is_dm:
		dm.scene_renamed(was, now)
		if viewed_sent == was:
			viewed_sent = now
	if load_name != was:
		return
	load_name = now
	if str(last_scene[0]) == was:
		last_scene = [now, last_scene[1]]
	if not _playing():
		return
	if load_state != "":
		_send({"type": "scene-again"})  # we are just loading it
	else:
		scene_label.text = "Scene: " + now


# The scene on this screen: the one the GM views, or the one we play in.
func _scene_here() -> String:
	return load_name if _playing() else str(dm.loaded_scene)


# Whether a message belongs to another scene than the one on this screen. A GM's
# scene that was never saved has no name: nothing from the bot belongs to it.
func _other_scene(msg: Dictionary) -> bool:
	if not msg.has("scene"):
		return false
	var here := _scene_here()
	return str(msg["scene"]) != here or (here == "" and not _playing())


# Messages to the bot carry our Foundry user id so it knows who is asking.
func _send(data: Dictionary) -> void:
	if not rejoin.is_empty() and str(data.get("type", "")) != "join":
		return  # nobody hears us
	if str(data.get("type", "")) in ["door-use", "move", "use", "loot-take", "item-place", "item-move", "item-throw"]:
		data["scene"] = _scene_here()
	if joined and _playing() and str(data.get("type", "")) in FOR_BODY and not (str(data["type"]) in ["trade-offer", "trade-agree"] and trade_window.trade.has("as")):
		data["as"] = possess_id if possessing else ""
	data["to"] = "bot"
	data["from"] = link.user_id
	link.send_module(data)


# Something plays, but this player's own volume for it is at 0: said once.
func _tell_muted(list: Array) -> void:
	if told_muted or is_dm:
		return
	for e in list:
		var key := "vol_music" if e is Dictionary and str(e.get("layer", "")) == "music" else "vol_ambient"
		if float(settings.value(key)) <= 0.0 or float(settings.value("vol_master")) <= 0.0:
			told_muted = true
			roll_label.text = "%s is playing, but its volume is at 0 on your computer (Settings > Audio)." % ("Music" if key == "vol_music" else "Ambience")
			return


func _on_module_message(msg: Dictionary) -> void:
	var to := str(msg.get("to", ""))
	if to != link.user_id and to != "all":
		return
	quiet = 0.0
	if rejoin.is_empty() and lost_panel.visible:
		lost_panel.visible = false
	if to == "all" and msg.get("not") is Array and link.user_id in msg["not"]:
		return  # we get our own version (rules-bot/names.js)
	if msg.get("only") is Array and not link.user_id in msg["only"]:
		return  # for those in another scene
	if making and not str(msg.get("type", "")) in MAKING_ONLY:
		return
	if load_state != "" and str(msg.get("type", "")) in LOAD_HOLD:
		held.append(msg)
		if held.size() > 1000:
			held.pop_front()
		return
	if str(msg.get("type", "")) in SCENE_ONLY and _other_scene(msg):
		return
	match str(msg.get("type", "")):
		"started":
			if str(msg.get("boot", "")) == joined_boot:
				return
			if rejoin.get("in", false):
				join_resend = 0.0  # we were waiting for one
			elif joined and rejoin.is_empty():
				_join_anew()
			elif making:
				_send({"type": "join"})
		"making":
			# We have no character: the creation screen, in place of the world.
			if joined:
				_leave_game("Your character is no longer in Foundry. Join again to make a new one.")
				return
			_end_rejoin()
			joined_boot = boot
			waiting_for_bot = -1.0
			making = true
			making_wait = 0.0
			_show_only(null)
			char_creator.start_first()
			_dress_ui()
		"joined":
			if joined and rejoin.is_empty():
				return  # an answer to a repeated ask: we are in already
			joined_boot = boot
			_end_rejoin()
			assets.report_big_again()
			if joined:
				_back_in(msg)
				return
			waiting_for_bot = -1.0
			making = false
			DebugLog.event("game", "joined", {"role": str(msg.get("role", "player"))})
			char_creator.end_first()
			if str(msg.get("role", "")) == "dm":
				_enter_gm(str(msg.get("name", "")))
				return
			var fb = msg.get("fallbacks", [])
			start_fallbacks = fb if fb is Array else []
			view.fx.dm = false
			view.fx.show_marks = false
			view.fx.set_vision(msg.get("vision"))
			start_check = true
			var c: Dictionary = msg.get("character", {})
			_setup_player(c, msg.get("position", {}), _hotbar_path(str(c.get("name", ""))), msg.get("light"))
			token.rotation.y = float(msg.get("rot", 0.0))  # as they stood when they left
			last_sent_yaw = token.rotation.y
			_update_camera()
			scene_label.text = "Waiting for the GM to show a scene ..."
		"character-changed":
			# The player made or picked another character: play that one now.
			if joined and not is_dm:
				_on_playing(msg.merged({"main": true, "tokenId": "", "enemy": false, "ownerId": "", "hotbar": str((msg.get("character", {}) as Dictionary).get("name", ""))}, true))
				var fb2 = msg.get("fallbacks", [])
				start_fallbacks = fb2 if fb2 is Array else []
				start_check = true
		"char-options", "char-rolled":
			if is_dm:
				dm.on_message(msg)
			elif joined or making:
				char_creator.on_message(msg)
		"char-owned":
			char_creator.on_message(msg)
		"char-rules":
			char_creator.on_message(msg)
			if joined and not is_dm and str(msg.get("text", "")) != "":
				roll_label.text = str(msg["text"])
		"gameplay":
			if is_dm:
				settings.set_gameplay(msg)
		"pictures-rule":
			assets.pictures_rule(msg.get("allowed", []), float(msg.get("limit", 10.0)), msg.get("retry", []))
			if is_dm:
				settings.set_picture_rule(msg)
		"picture-refused":
			if joined and not is_dm and str(msg.get("userId", "")) == link.user_id:
				roll_label.text = "The GM didn't allow this picture."
		"making-list":
			if is_dm:
				roll_prompt.on_message(msg)
		"char-result":
			if joined and not is_dm:
				char_creator.on_message(msg)
				roll_label.text = str(msg.get("text", ""))
		"graves":
			if bool(msg.get("first", true)):
				graves_in = []
			if msg.get("list") is Array:
				graves_in.append_array(msg["list"].filter(func(g): return g is Dictionary and g.has("id") and g.has("name") and (g.get("n") is float or g.get("n") is int)))
			if bool(msg.get("last", true)):
				graves.show_list(graves_in if bool(msg.get("on", true)) else [])
				if is_dm:
					dm.builder.sync_graves(bool(msg.get("on", true)))
		"party":
			if joined and not is_dm and msg.get("list") is Array:
				# The dead have gravestones; the one we are in stays until we go on.
				for e in msg["list"]:
					if e is Dictionary and bool(e.get("current", false)):
						hud.set_name_text(str(e.get("name", "")))
				party.show_list(msg["list"].filter(func(e): return e is Dictionary and (not bool(e.get("dead", false)) or bool(e.get("current", false)))))
				party.set_turn(turn_msg["current"] if bool(turn_msg.get("active", false)) and turn_msg.get("current") is Dictionary else {})
				hud.show_piece("party", party.entries.size() > 1)
				_on_turn_state(turn_msg)  # who is ours may have changed
		"playing":
			if joined and not is_dm:
				_on_playing(msg)
		"fallen":
			# How it stands with the character we are in: down, or (null) up.
			if joined and not is_dm and str(msg.get("as", "")) == (possess_id if possessing else ""):
				var fresh := load_state == "" and Time.get_ticks_msec() - here_ms > 3000
				if fresh and not death.active():
					_send_path(true)
				death.set_down(msg.get("down"), fresh)
				_update_camera()
		"npc-created", "enemy-placed", "object-rode", "char-owners", "behaviours", "groups", "cleanup", "status-list":
			if is_dm:
				dm.on_message(msg)
		"away-notice":
			# About a disconnected player's character: its turn has come, or its player is back.
			if joined and _playing():
				roll_label.text = str(msg.get("text", ""))
			elif joined:
				dm.show_note(str(msg.get("text", "")))
		"possessed":
			if is_dm and joined and not possessing:
				_start_possession(msg)
		"unpossessed":
			if possessing and is_dm:
				_end_possession(str(msg.get("reason", "")))
		"bodies":
			_on_bodies(msg)
		"body", "body-closed":
			if joined and _playing():
				loot_window.on_message(msg)
				if str(msg.get("type", "")) == "body-closed":
					roll_label.text = str(msg.get("text", ""))
		"shop", "shop-closed":
			if joined and _playing():
				if msg["type"] == "shop-closed" and str(msg.get("text", "")) != "":
					roll_label.text = str(msg.get("text", ""))
				shop_window.on_message(msg)
		"cargo", "cargo-closed":
			if joined and _playing():
				if str(msg.get("text", "")) != "":
					roll_label.text = str(msg["text"])
				cargo_window.on_message(msg)
		"trade", "trade-asked", "trade-closed":
			# (a GM also answers for characters nobody plays)
			if joined:
				if msg["type"] != "trade-asked":
					trade_window.on_message(msg)
				if str(msg.get("text", "")) != "":
					if _playing():
						roll_label.text = str(msg["text"])
					else:
						dm._gm_status(str(msg["text"]))
		"positions":
			if joined:
				if load_state != "":
					# Creatures come last, once the scene is complete: only those of the scene that loads.
					if str(msg.get("scene", "")) == (load_name if load_name != "" else str(dm.loaded_scene)):
						held_positions = msg
				else:
					_place_characters(msg)
		"where":
			# Who is in which scene.
			if is_dm:
				dm.on_message(msg)
		"system":
			# Which rules the bot has for the world's game system.
			boot = str(msg.get("boot", boot))
			var rule_names: Array = msg["can"] if msg.get("can") is Array else []
			can_attack = rule_names.has("attack")
			dm.set_rules(rule_names, msg)
			dm.set_initiative(str(msg.get("initiative", "party")))
			roll_log.hidden_default = bool(msg.get("hideRolls", false))
			dm.sync_roll_buttons()
			sheet.can_throw = rule_names.has("throwing")
			sheet.set_importable(rule_names.has("import"))
			use_kinds = msg["useKinds"] if msg.get("useKinds") is Array else ["use"]
			sheet.use_kinds = use_kinds
			anytime_kinds = msg["anytimeKinds"] if msg.get("anytimeKinds") is Array else []
			macro_editor.set_abilities(msg.get("abilities"))
			hud.set_system(str(msg.get("id", "")), msg.get("hud"))
		"no-throw":
			sheet.no_throw = msg["names"] if msg.get("names") is Array else []
			for l in sheet.lists.values():
				if l.has_method("refresh"):
					l.refresh()
		"attack-result":
			if joined:
				_on_attack_result(msg)
		"act":
			if joined:
				_on_act(msg)
		"hp-changed":
			if joined:
				_on_hp_changed(msg)
		"abilities":
			if is_dm:
				dm.on_message(msg)
		"prompt", "prompt-done", "waiting":
			if joined:
				roll_prompt.on_message(msg)
		"handouts", "handout", "handout-shown", "handout-done", "handout-saved", "handout-edit":
			handouts.on_message(msg)
		"splash":
			if dm.splash != null:
				dm.splash.on_message(msg)
		"roll-log", "roll-gone", "rolls-hidden", "chat-people", "table-list":
			roll_log.on_message(msg)
			if is_dm:
				dm.sync_roll_buttons()
		"attack-undone":
			if is_dm:
				dm.on_message(msg)
		"path":
			if joined:
				if int(msg.get("led", 0)) > 0 and _is_me(msg):
					_on_led(msg)
				_queue_path(str(msg.get("userId", "")), msg.get("points", []), int(msg.get("led", 0)) > 0)
		"scene-renamed":
			_scene_renamed(str(msg.get("was", "")), str(msg.get("name", "")))
		"scene-patch":
			if joined and _playing():
				_on_scene_patch(msg)
		"scene-list", "scene-piece", "scene-saved", "scene-received", "scene-deleted", "scene-shown", "logic-checked", "scene-live", "scene-stored", "trigger-state", "triggers-reset":
			if is_dm:
				dm.on_message(msg)
		"scene":
			# Only the scene we asked for: a late second answer would undo the GM's work.
			if is_dm and load_state != "" and load_step == "wait" and str(msg.get("name", "")) == load_name:
				_show_gm_scene(msg)
		"scene-replaced":
			# The scene we have open was imported anew (rules-bot/import): our copy is out of date.
			if is_dm and not possessing and load_state == "" and str(msg.get("name", "")) == dm.loaded_scene:
				dm.reopen()
		"prop-move":
			# A script moves a named object (players only: the DM edits their own copy).
			if joined and (not is_dm or possessing) and _nums(msg, ["x", "z", "rot", "dur"]):
				view.glide_prop(str(msg.get("name", "")), float(msg["x"]), float(msg["z"]), float(msg["rot"]), float(msg["dur"]))
		"prop-moves":
			if joined and (not is_dm or possessing) and msg.get("list") is Array:
				for m in msg["list"]:
					if m is Array and m.size() >= 4 and (m[1] is float or m[1] is int) and (m[2] is float or m[2] is int) and (m[3] is float or m[3] is int):
						view.glide_prop(str(m[0]), float(m[1]), float(m[2]), float(m[3]), 0.05)
		"generate-request":
			if is_dm:
				dm.on_message(msg)
		"back":
			# The rules bot had lost Foundry and is in again; how things stand comes after this.
			if joined and rejoin.is_empty():
				_start_over()
				roll_prompt.forget(false)
				last_sent = Vector2.INF  # where we are now
				if is_dm and not possessing:
					_send({"type": "unpossess"})
		"load-scene":
			if msg.get("reload", false):
				if joined and _playing() and not is_dm:
					_reload_scene(msg)
				return
			if same_scene or (joined and not making and boot != joined_boot):  # (a new rules bot, before we joined it)
				same_scene = false
				if load_state == "" and str(msg.get("name", "")) == str(last_scene[0]) and str(last_scene[0]) == load_name \
						and str(msg.get("version", "")) == scene_version:
					start_check = false
					return  # back after a lost connection, and nothing has changed here
			# The DM keeps editing their own copy; players load what the DM shows.
			if making:
				_fetch_ahead(msg)
			elif joined and _playing() and (not is_dm or str(msg.get("name", "")) == load_name):
				_fetch_scene(msg)
		"roll":
			if not _playing():
				return
			roll_label.text = "Only the GM sees this roll."  # any other one is in the dice log
		"sheet":
			if joined and _playing() and msg.get("sheet") is Dictionary:
				_on_sheet(msg["sheet"])
		"about":
			if joined and _playing():
				thing_window.on_message(msg)
			elif is_dm:
				dm.on_message(msg)
		"item-text", "story", "story-saved":
			if joined and _playing():
				sheet.on_message(msg)
		"sheet-result":
			if joined and _playing():
				roll_label.text = str(msg.get("text", ""))
				sheet.set_status(str(msg.get("text", "")))
		"turn-state":
			_on_turn_state(msg)
		"turn-moved":
			_on_turn_moved(msg)
		"ground":
			if not (is_dm and dm.active) and msg.get("areas") is Array:  # (the GM's tools have their own copy, dm_hard_ground.gd)
				view.hard.set_areas(msg["areas"])
		"turn-reset":
			if joined and _playing():
				area.stop()
				_on_turn_reset(msg)
		"teleport":
			if joined:
				_on_teleport(msg)
		"stats":
			if sheet.own_edit:
				if joined and _playing():
					sheet.edit.on_message(msg)
			elif is_dm and joined and not possessing:
				sheet.edit.on_message(msg)
				if bool(msg.get("changed", false)):
					dm.stats_changed()
		"turn-rules", "enemy-types", "enemy-sheet", "enemy-ranges", "orders-done", "content-list", "content-created", "content-result", "item-light", "item-look", "item-weight", "loot-laid", "fill-info", "fill-list", "fill-placed", "shop-stock",\
				"texture-list", "asset-saved", "asset-failed", "music-list", "music-changed", "music-added", "music-made", "sound-files":
			if str(msg.get("kind", "")) in ["picture", "handout", "splash"]:
				if msg["type"] == "asset-failed":
					pictures.uploader.on_failed(msg)
				else:
					pictures.uploader.on_saved(msg)
			elif is_dm and str(msg.get("for", "")) == "sheet":
				sheet.edit.on_found(msg)
			elif is_dm:
				dm.on_message(msg)
		"pictures":
			pictures.listed.emit(msg)
		"macro-list", "macro-checked", "button":
			if joined and (_playing() or macro_editor.is_open()):
				macro_editor.on_message(msg)
		"macro-aim":
			# A script does something that works on an area: we say where.
			var run := str(msg.get("run", ""))
			var nowhere := func(): _send({"type": "macro-aimed", "run": run, "area": null})
			if joined and _playing() and msg.get("area") is Dictionary:
				macro_editor.close()
				_aim_area(msg["area"], func(at: Dictionary, who: Array): _send({"type": "macro-aimed", "run": run}.merged(_on_everyone(at, who))))
				area.now["off"] = nowhere
			else:
				nowhere.call()
		"import-preview", "import-done":
			if joined and not is_dm:
				sheet_import.on_message(msg)
		"party-ranges":
			for r in msg.get("list", []):
				followers.ranges[str(r.get("id", ""))] = r.get("range")
		"enemy-path":
			# An enemy was sent somewhere: it walks this way (its final place comes
			# with the next "positions"). Points are [x, z, height].
			var en = enemies.get(str(msg.get("id", "")))
			var pts = msg.get("points", [])
			if en is Dictionary and pts is Array:
				var was = msg.get("from")  # it was too far away to be seen until now: this is where it is
				if was is Array and was.size() >= 3:
					en["node"].position = Vector3(float(was[0]), float(was[2]), float(was[1]))
				var path: Array = []
				var heights: Array = []
				for q in pts:
					if q is Array and q.size() >= 2 and (q[0] is float or q[0] is int) and (q[1] is float or q[1] is int):
						path.append(Vector3(float(q[0]), 0, float(q[1])))
						heights.append(float(q[2]) if q.size() > 2 and (q[2] is float or q[2] is int) else 0.0)
				en["path"] = path
				en["path_y"] = heights
				if not path.is_empty():
					en["way_end"] = path[-1]
					en["target"] = path[-1]  # (a short way ends before the next "positions")
					en["elev"] = heights[-1]
				en["path_ms"] = Time.get_ticks_msec()
				en["leg"] = (en["node"] as Node3D).position
				en["speed"] = maxf(float(msg.get("speed", ENEMY_SPEED)), 0.01)
		"travel":
			view.road.trip = {"p": bool(msg.get("p", false)), "on": bool(msg.get("on", false)), "s": float(msg.get("s", 0.0)), "v": maxf(0.0, float(msg.get("v", 0.0)))}
			if is_dm:
				dm.travel_ui.sync()
				if dm.await_party:
					dm.look_at_built()
					dm.await_party = false
		"route-get":
			_answer_route(msg)
		"place-get":
			_answer_place(msg)
		"clock":
			view.clock.take(msg)
			_ask_time()
			if is_dm:
				dm.builder.clock_ui.sync()
		"weather":
			view.set_weather_over(msg.get("weather"), maxf(0.0, float(msg.get("fade", 0.0))))
			if is_dm:
				dm.builder.sync_weather()
		"look":
			if joined:
				_set_look(msg)
		"eyes":
			# Eye heights clicked on models (eyes.gd): all of them, or the changed ones.
			if msg.get("all") == true:
				Eyes.saved.clear()
			if msg.get("list") is Dictionary:
				for k in msg["list"]:
					if msg["list"][k] is float or msg["list"][k] is int:
						Eyes.saved[k] = float(msg["list"][k])
					else:
						Eyes.saved.erase(k)
			my_body_key = ""  # our own body hangs from the new height
		"shared-models":
			CustomModels.shared = msg["list"]
			if look_editor.is_open():
				look_editor.refill_figures()
		"model-saved":
			models.on_saved(str(msg.get("id", "")))
		"model-want":
			models.on_wanted(str(msg.get("id", "")))
		"model-waiting":
			models.on_waiting(str(msg.get("id", "")))
		"model-progress":
			models.on_progress(str(msg.get("id", "")), float(msg.get("part", 0.0)))
		"model-failed":
			models.on_failed(str(msg.get("id", "")), str(msg.get("message", "")))
			look_saving = false
		"asset-ready":
			assets.on_ready(msg)
		"enemy-looks":
			if joined and load_step == "last" and msg.get("list") is Array:
				load_looks.append_array(msg["list"])  # read in the background first (_load_finish)
			elif joined:
				_on_enemy_looks(msg.get("list", []))
		"looks":
			if msg.has("who"):
				if is_dm:
					dm.on_message(msg)  # the looks of a kind of creature
			elif joined:
				for e in msg.get("list", []):
					if e is Dictionary:
						_set_look(e)
		"mix":
			# Music and ambience: all that plays now (rules-bot/music.js).
			if joined and msg.get("list") is Array:
				_tell_muted(msg["list"])
				mix_player.set_list(msg["list"], msg["out"] if msg.get("out") is Dictionary else {})
				for next in msg["soon"] if msg.get("soon") is Array else []:
					sounds.fetch(str(next))
				_ask_time()
		"levels":
			# The GM's volumes for everyone; this computer's own ones (Settings) count on top.
			var v := ["master", "music", "ambience", "effects"].map(func(k): return clampf(float(msg.get(k, 1.0)), 0.0, 1.0))
			settings.set_everyone(v[0], v[1], v[2], v[3])
			dm.mixer.on_message(msg)
		"resting":
			view.resting.on_message(msg)
		"hush":
			# Stop all: the sounds placed in scenes, the rain and triggers are silent too, until it is taken back.
			if joined:
				view.fx.hushed = bool(msg.get("on", false))
				sounds.hushed = view.fx.hushed
				if bool(msg.get("cut", false)):
					sounds.stop_all()
				if is_dm:
					dm.mixer.on_message(msg)
		"area":
			if joined:
				_on_area(msg)
		"ping":
			if joined:
				pointer._add(msg)
		"sound-level":
			var i := int(msg.get("i", -1))
			if joined and not (is_dm and not possessing) and i >= 0 and i < view.sounds.size() and view.sounds[i]["s"] == str(msg.get("s", "")):
				view.sounds[i]["v"] = maxf(0.0, float(msg.get("v", 0.0)))
				view.fx.dirty = true
		"scene-level":
			# The GM drags how loud this scene is, or its rain; the scene itself is saved a moment later.
			if joined and not (is_dm and not possessing) and (msg.get("v") is float or msg.get("v") is int):
				var kind := str(msg.get("kind", ""))
				if not kind.begins_with("weather"):
					view.set_vol(kind, float(msg["v"]))
				else:
					var w = view.weather if kind == "weather" else view.weather_over
					if w is Dictionary and not w.is_empty():
						w["v"] = maxf(0.0, float(msg["v"]))
		"trigger-sound":
			if joined:
				sounds.play(str(msg.get("sound", "")), maxf(0.0, float(msg.get("v", 1.0))))
		"trigger-effect":
			if joined:
				_trigger_effect(msg)
		"trigger-shoot":
			if joined:
				var src := Vector3(float(msg.get("fromX", 0.0)), 0.9, float(msg.get("fromZ", 0.0)))
				var dst := Vector3(float(msg.get("x", 0.0)), 0.9, float(msg.get("z", 0.0)))
				var kind := str(msg.get("kind", "arrow"))
				Effects.shoot(self, src, dst, kind if kind in ["arrow", "bullet", "stone"] else "arrow", true,
					func(): Effects.burst(self, dst, "dust"))
		"trigger-hp":
			if joined:
				var amount := int(msg.get("amount", 0))
				var at := Vector3(float(msg.get("x", 0.0)), 1.6, float(msg.get("z", 0.0)))
				_float_text(at, ("%+d" % amount), Color(0.4, 1, 0.4) if amount > 0 else Color(1, 0.3, 0.3))
				if _is_me(msg):
					roll_label.text = "%s %d HP (now %d/%d)" % ["Healed" if amount > 0 else "Lost",
						absi(amount), int(msg.get("hp", 0)), int(msg.get("maxHp", 0))]
		"door-state":
			view.set_door_open(str(msg.get("key", "")), bool(msg.get("open", false)))
		"door-states":
			var open_keys = msg.get("open", [])
			for k in view.door_open.keys():
				if not (open_keys is Array and k in open_keys):
					view.set_door_open(k, false, false)
			if open_keys is Array:
				for k in open_keys:
					view.set_door_open(str(k), true, false)
			view.door_locks = msg["locks"] if msg.get("locks") is Dictionary else {}
		"sticker-state":
			view.sticker_fx.states[str(msg.get("name", ""))] = bool(msg.get("shown", true))
			view.sticker_fx.set_states(view.sticker_fx.states)
		"sticker-states":
			view.sticker_fx.set_states(msg["list"] if msg.get("list") is Dictionary else {})
		"use-spots":
			use_spots.clear()
			var spots = msg.get("spots", [])
			var names = msg.get("names", [])
			if spots is Array and names is Array:
				for v in spots:
					if v is Array and v.size() >= 3 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int) \
							and (v[2] is float or v[2] is int) and int(v[2]) >= 0 and int(v[2]) < names.size():
						use_spots.get_or_add("%d,%d" % [int(v[0]), int(v[1])], []).append([str(names[int(v[2])]), float(v[3]) if v.size() > 3 else null])
		"loot":
			place_reach = float(msg.get("reach", place_reach))
			var laid := []
			for l in msg.get("items", []) if msg.get("items") is Array else []:
				var e := _laid_entry(l)
				if not e.is_empty():
					laid.append(e)
			var loot_here := not _other_scene(msg)
			if loot_here:
				loot = laid
			if is_dm and dm.content != null and str(msg.get("scene", "")) == str(dm.loaded_scene):
				dm.content.loot = laid  # the scene the GM views
				if not possessing:
					dm.sync_loot()
			if _playing() and loot_here:
				view.set_loot(loot)
			var models := {}  # what they look like, if it isn't here yet
			for k in SceneView.laid_models(laid):
				assets._with_deps(SceneView.Models.kind_key(k), models)
			assets.ensure(models.keys(), func():
				if _playing():
					view.set_loot(loot)
				elif is_dm:
					dm.sync_loot())
		"loot-at":  # somebody is moving some of them
			var mine: bool = _playing() and not _other_scene(msg)
			var gms: bool = is_dm and dm.content != null and str(msg.get("scene", "")) == str(dm.loaded_scene)
			var at := []
			for l in msg.get("items", []) if msg.get("items") is Array else []:
				var e := _laid_entry(l)
				if not e.is_empty() and not view.held.has(e["id"]):
					at.append(e)
			for list: Array in ([loot] if mine else []) + ([dm.content.loot] if gms else []):
				for e in at:
					for l: Dictionary in list:
						if l["id"] == e["id"]:
							for k in ["r", "h", "s", "m"]:
								l.erase(k)
							for k in ["x", "y", "z", "r", "h", "s", "m"]:
								if e.has(k):
									l[k] = e[k]
			if mine or (gms and not _playing()):
				view.shift_loot(at)
		"throw-ready":
			throwing.on_ready(msg)
		"thrown":
			throwing.on_thrown(msg)
		"place-ready":
			placing.on_ready(msg)
		"world-props":
			# The DM edits their own copy of a scene, so only players show these.
			world_props = msg.get("props", []) if msg.get("props") is Array else []
			if not is_dm or possessing:
				view.set_world_props(world_props)
		"world-prop":
			if msg.get("prop") is Array:
				world_props.append(msg["prop"])
				if not is_dm or possessing:
					view.add_world_prop(msg["prop"])
		"torch":
			if joined and _playing():
				var lt = msg.get("light")
				view.fx.set_carried("me", token, lt)
				hud.set_light(lt)
				roll_label.text = "Your light is out." if lt == null else "You light your torch." if str(msg.get("name", "")) == "" else "Lit: %s." % msg["name"]
				if lt != null and not view.fx.lighting_on():
					roll_label.text += " (This scene is evenly lit, so it doesn't show.)"
		"door-locked":
			if joined and _playing():
				roll_label.text = "It's locked."
				sounds.play("click")
		"trigger-say":
			if joined:
				# Right after another one ("Gret got the lamp."): below it, or nobody could read that.
				say_label.text = (say_label.text + "\n" if say_label.visible and say_timer > 5.0 - SAY_TOGETHER else "") + str(msg.get("text", ""))
				say_label.visible = true
				say_timer = 5.0
		"error":
			DebugLog.event("rules bot", "error", {"message": str(msg.get("message", ""))})
			waiting_for_bot = -1.0
			attack_wait = minf(attack_wait, ATTACK_COOLDOWN)
			turn_waiting = false
			party.waiting = false
			roll_prompt.on_error()
			dm.handout_ui.on_error(str(msg.get("message", "unknown")))
			if dm.splash != null:
				dm.splash.on_error(str(msg.get("message", "unknown")))
			roll_log.failed.emit(str(msg.get("message", "unknown")))
			if load_state == "run" and load_step == "wait":
				_load_fail(str(msg.get("message", "unknown")))
			var text := "Error: " + str(msg.get("message", "unknown"))
			if is_dm:
				sheet.edit.on_error(text)
				dm.show_error(text)
			if joined:
				if is_dm and look_editor.is_open():
					look_editor.set_status(text)
			macro_editor.on_error(text)
			if sheet.own_edit:
				sheet.edit.on_error(text)
			if joined and not _playing():
				trade_window.on_error(text)
			if joined and _playing():
				roll_label.text = text
				sheet.set_status(text)
				sheet_import.on_error(text)
				loot_window.on_error(text)
				trade_window.on_error(text)
				shop_window.on_error(text)
				cargo_window.on_error(text)
				if not is_dm:
					char_creator.on_error(text)
				if look_saving:
					look_saving = false
					look_next = Callable()
					look_editor.set_status(text)
			elif making:
				char_creator.on_error(text)
			elif not joined:
				user_status.text = text


# Other players replay the path their client recorded (10 samples a second),
# relayed by the rules bot about once a second. Each sample takes 0.1 s to play,
# with a short buffer so they glide instead of stopping and starting. Our own
# character is never moved from Foundry: it moves instantly on our screen.
#
# The once-a-second "positions" message only adds and removes players, and
# corrects anyone who moved without a path (for example a token moved in Foundry).
# all: whoever isn't in the list has gone.
func _update_others(players: Array, all := true) -> void:
	var seen := {}
	var now := Time.get_ticks_msec() / 1000.0
	for p in players:
		if not p is Dictionary:
			continue
		var id := str(p.get("userId", ""))
		if id != "" and _playing() and id == (possess_owner if possessing else link.user_id):
			view.fx.set_carried("me", token, p.get("lt"))  # our own light, also when it was set in Foundry
			_my_effects(p, fx_table)
		if id != "" and id == link.user_id and not possessing:
			for b in [my_body, my_shadow]:
				b.keep_action(str(p.get("ac", "")))
		if id == "" or (id == link.user_id and not possessing):
			continue  # (in another of our characters we see the one we joined with)
		seen[id] = true
		var target := Vector3(float(p.get("x", 0.0)), float(p.get("y", 0.0)), float(p.get("z", 0.0)))
		var plt = p.get("lt")
		var new_here := not others.has(id)
		if not others.has(id):
			var node := Avatar.new()
			var char_name := str(p.get("name", ""))
			node.setup_look(looks.get(id, {}), char_name)
			node.position = target
			if p.get("rot") is float or p.get("rot") is int:
				node.rotation.y = float(p["rot"])
			add_child(node)
			others[id] = {"node": node, "name": char_name, "from": target, "to": target,
				"yaw_from": NAN, "yaw_to": NAN, "t": 1.0,
				"queue": [], "hold": 0.0, "last_path": -INF}
		else:
			var o: Dictionary = others[id]
			# Only correct an idle character that hasn't sent a path for a while,
			# so Foundry's slightly older position can't pull a walker backwards.
			var idle: bool = (o["queue"] as Array).is_empty() and float(o["t"]) >= 1.0
			if idle and now - float(o["last_path"]) > 2.5 \
					and (o["node"] as Node3D).position.distance_to(target) > 0.05:
				o["from"] = (o["node"] as Node3D).position
				o["to"] = target
				o["t"] = 0.0
				o["yaw_from"] = NAN  # face the way the correction slides them
				o["yaw_to"] = NAN
		others[id]["away"] = bool(p.get("away", false))
		others[id]["down"] = str(p.get("down", ""))
		others[id]["eg"] = int(p.get("eg", 0))
		(others[id]["node"] as Avatar).set_dead(others[id]["down"] != "", new_here)
		(others[id]["node"] as Avatar).keep_action(str(p.get("ac", "")))
		others[id]["extra"] = bool(p.get("extra", false))
		others[id]["name"] = str(p.get("name", ""))
		others[id]["effects"] = StatusIcons.of(p, fx_table)
		_label_player(id)
		view.fx.set_carried("p:" + id, others[id]["node"], plt)
	for id in others.keys() if all else []:
		if not seen.has(id):
			view.fx.set_carried("p:" + id, null, null)
			last_looks[others[id]["name"]] = looks.get(id, {})
			(others[id]["node"] as Node3D).queue_free()
			others.erase(id)
			_drop_gone_targets()


# A recorded path from another player: add its samples to their replay queue.
# led: the GM walks them (the heights are only those of the way's corners).
func _queue_path(id: String, points, led := false) -> void:
	if not others.has(id) or not points is Array:
		return
	_queue_points(others[id], points, led)


func _queue_points(o: Dictionary, points: Array, led: bool) -> void:
	var queue: Array = o["queue"]
	if queue.is_empty() and float(o["t"]) >= 1.0:
		o["hold"] = PLAYBACK_DELAY  # was standing still: buffer a little first
	for p in points:
		if p is Array and p.size() >= 2:
			# Third number = which way they face (older rules bots don't pass it on).
			var yaw: float = float(p[2]) if p.size() >= 3 and (p[2] is float or p[2] is int) else NAN
			# Fourth = height (levels, ramps).
			var py: float = float(p[3]) if p.size() >= 4 and (p[3] is float or p[3] is int) else 0.0
			if led:
				var before: Vector3 = queue[-1][0] if not queue.is_empty() else o["to"]
				py = view.floor_under(Vector2(float(p[0]), float(p[1])), maxf(before.y, py))
			queue.append([Vector3(float(p[0]), py, float(p[1])), yaw])
	while queue.size() > MAX_QUEUED_SAMPLES:
		queue.pop_front()
	o["last_path"] = Time.get_ticks_msec() / 1000.0


# Move one other player along their queue: 0.1 s per sample, faster if behind.
# Their walk animation follows how fast the replay actually moves them.
func _play_other(o: Dictionary, delta: float) -> void:
	var node: Node3D = o["node"]
	var before := node.position
	_replay(o, delta)
	var moved := node.position - before
	var ground_speed := moved.length() / maxf(delta, 0.0001)
	var backwards := false
	if ground_speed > 0.05:
		var dir := moved.normalized()
		if is_nan(float(o["yaw_to"])):
			# No facing in the path: face the way they walk.
			node.rotation.y = lerp_angle(node.rotation.y, atan2(-dir.x, -dir.z), clampf(delta * 10.0, 0.0, 1.0))
		else:
			var forward := Vector3(0, 0, -1).rotated(Vector3.UP, node.rotation.y)
			backwards = forward.dot(dir) < -0.3
	node.stand_on(view.footing)
	node.set_motion(ground_speed, backwards, delta)


# One frame along the queue of `o` (another player, or ourselves while the GM walks us).
func _replay(o: Dictionary, delta: float) -> void:
	var node: Node3D = o["node"]
	var queue: Array = o["queue"]
	if float(o["hold"]) > 0.0:
		o["hold"] = float(o["hold"]) - delta
		return
	var speed := 1.5 if queue.size() > CATCH_UP_SAMPLES else 1.0
	var t := float(o["t"])
	if t < 1.0 or not queue.is_empty():
		t += delta * speed / SAMPLE_INTERVAL
		while t >= 1.0 and not queue.is_empty():
			t -= 1.0
			var sample: Array = queue.pop_front()
			o["from"] = o["to"]
			o["to"] = sample[0]
			o["yaw_from"] = o["yaw_to"]
			o["yaw_to"] = sample[1]
		if t >= 1.0:
			t = 1.0
		o["t"] = t
		var from_pos: Vector3 = o["from"]
		var to_pos: Vector3 = o["to"]
		node.position = from_pos.lerp(to_pos, t)
		var yaw_from := float(o["yaw_from"])
		var yaw_to := float(o["yaw_to"])
		if not is_nan(yaw_to):
			node.rotation.y = yaw_to if is_nan(yaw_from) else lerp_angle(yaw_from, yaw_to, t)


# The GM walks our character: we go along the same steps the others see. We can look
# around meanwhile, so the view doesn't turn with the way.
func _on_led(msg: Dictionary) -> void:
	var points: Array = msg["points"] if msg.get("points") is Array else []
	points = points.filter(func(p): return p is Array and p.size() >= 4)
	if points.is_empty():
		return
	if load_state != "" or view.scene_loading:
		# No ground to walk on yet: we are there when the scene shows.
		token.position = Vector3(float(points[-1][0]), float(points[-1][3]), float(points[-1][1]))
		last_sent = Vector2(token.position.x, token.position.z)
		return
	if me_led.is_empty():
		me_led = {"node": token, "from": token.position, "to": token.position, "yaw_from": NAN, "yaw_to": NAN,
			"t": 1.0, "queue": [], "hold": 0.0}
		path_buffer.clear()
	_queue_points(me_led, points.map(func(p): return [p[0], p[1], null, p[3]]), true)
	me_led["face"] = float(points[-1][2])
	me_led["end"] = int(msg["led"]) == 2
	me_led["last_path"] = Time.get_ticks_msec() / 1000.0


func _follow_lead(delta: float) -> void:
	_replay(me_led, delta)
	path_buffer.clear()
	sample_timer = 0.0
	send_timer = 0.0
	_update_camera()
	var there: bool = (me_led["queue"] as Array).is_empty() and float(me_led["t"]) >= 1.0
	if there and (me_led["end"] or Time.get_ticks_msec() / 1000.0 - float(me_led["last_path"]) > 1.5):
		last_sent = Vector2(token.position.x, token.position.z)
		last_sent_y = token.position.y
		last_sent_yaw = me_led["face"]  # so the others see us turn to where we look
		me_led = {}


# Our own body in first person, for players and the GM's Play as alike: shown
# while we play (the character editor shows its preview instead), built from our
# look or the possessed character's, walking as we walk.
func _update_my_body(delta: float) -> void:
	var on: bool = joined and _playing() and not look_editor.is_open() and not death.active()
	var src := my_source()
	var key := ""
	if on:
		if possessing:
			if src == null or src.model == null:
				on = false
			else:
				key = "o%d|%s" % [src.model.get_instance_id(), src.scale]
		else:
			key = "m%d|%s" % [hash(my_look), token_label.text]
	if on and key != my_body_key:
		my_body_key = key
		for b in [my_body, my_shadow]:
			_dress(b, src)
			for mi in b.find_children("*", "GeometryInstance3D", true, false):
				mi.layers |= ThingWindow.Card.SELF
				mi.layers &= ~1
		my_acts = src.acts if src != null else 0
		cam_lag = 0.0
		var ek := Eyes.key_of(my_shadow.model)
		if ek != "" and Eyes.of(my_shadow.model)["how"] == "none" and not Eyes.saved.has(ek):
			roll_label.text = InputActions.fmt("This model's eyes could not be found: press {look} and click them once.")
	my_body.visible = on
	my_shadow.visible = on
	if not on:
		return
	if src != null:
		# Play as: the hidden character's attacks, hits and death show on our own body too.
		if src.acts != my_acts:
			my_acts = src.acts
			_play_mine(src.last_act)
		for b in [my_body, my_shadow]:
			b.keep_action(src.kept)
		if src.dead != my_shadow.dead:
			var stood: float = my_shadow.eye_height()
			my_body.set_dead(src.dead, false)
			my_shadow.set_dead(src.dead, false)
			cam_lag += stood - my_shadow.eye_height()
	elif my_shadow.dead:
		my_body.set_dead(false, true)
		my_shadow.set_dead(false, true)
	cam_lag *= exp(-10.0 * delta)
	_glide(0.0, delta)  # (we may stand still while the ground is made or changed)
	my_shadow.stand_on(view.footing)
	var moved := token.position - my_body_last
	moved.y = 0.0
	my_body_last = token.position
	var speed := moved.length() / maxf(delta, 0.0001)
	var backwards := speed > 0.05 and Vector3(0, 0, -1).rotated(Vector3.UP, token.rotation.y).dot(moved.normalized()) < -0.3
	if not riding.mine().is_empty():
		speed = 0.0  # we sit, however fast it goes
	for b in [my_body, my_shadow]:
		b.lively = src == null or src.lively
		b.set_motion(speed, backwards, delta)
	_update_camera()


# The body in the scene of whom we play in place of our own character. null: ourselves, or it isn't here yet.
func my_source() -> Avatar:
	return _body_of({"id": possess_id} if possess_enemy else {"userId": possess_owner}) if possessing else null


# b looks like src, whom we play (null: like ourselves).
func _dress(b: Avatar, src: Avatar) -> void:
	b.scale = Vector3.ONE if src == null else src.scale
	b.stand = {} if src == null else src.stand
	if src == null:
		b.apply_look(my_look if not my_look.is_empty() else Avatar.default_look(token_label.text))
	elif src.last_look is Dictionary:
		b.apply_look(src.last_look)
	else:
		b.use_fixed_model(Avatar.model_for_enemy(str(enemies[possess_id]["kind"]), str(enemies[possess_id]["model"])))


# The same for the body on the ground (death_scene.gd). False: whom we play isn't in the scene yet.
func dress_like_me(b: Avatar) -> bool:
	var src := my_source()
	if possessing and (src == null or src.model == null):
		return false
	_dress(b, src)
	return true


# A one-off animation (attack, hit) on our own body and its shadow.
func _play_mine(anim_name: String, hand := "") -> void:
	for b in [my_body, my_shadow]:
		b.play_action(anim_name, 0.0, hand)


# ---------------- Every frame ----------------

func _process(delta: float) -> void:
	frame_took = Time.get_ticks_msec() - frame_at
	frame_at += frame_took
	InputActions.poll_layout()  # keyboard layout changed: key lists show the new labels
	_load_tick()
	if is_dm and joined and str(dm.loaded_scene) != viewed_sent:
		# The bot sends the creatures and items of the scene the GM views.
		viewed_sent = str(dm.loaded_scene)
		_send({"type": "scene-view", "scene": viewed_sent})
	_update_npc_looks(delta)
	_rejoin_tick(delta)
	if my_act != "" and joined and _playing() and token.position.distance_to(my_act_at) > 0.3 and not riding.rides(riding.my_key()):
		_act_mine("")  # we walk away from it
	if waiting_for_bot >= 0.0:
		waiting_for_bot -= delta
		if waiting_for_bot < 0.0 and gm_panel.visible:
			_enter_alone()
		elif waiting_for_bot < 0.0:
			_leave_game("The rules bot didn't answer within a minute. Is it running, and is the foundry3d module enabled? (Try joining again.)")
			return
		join_resend -= delta
		if join_resend <= 0.0 and waiting_for_bot >= 0.0:
			# The bot may still be starting up, or missed the first ask: ask again
			# (it ignores repeats while one is on its way).
			join_resend = JOIN_RESEND
			user_status.text = "Logged in. Still waiting for the rules bot ..."
			gm_status.text = user_status.text
			_send({"type": "join"})

	if making:
		# No answer for long (the rules bot was started anew): join again, which brings us back here.
		making_wait = making_wait + delta if char_creator.is_busy() else 0.0
		if making_wait > 30.0:
			making_wait = 0.0
			_send({"type": "join"})
	_update_use_hint()
	if loot_window.is_open():
		# Walking away closes it.
		var lies = _target_entry("p:" + str(loot_window.who["userId"]) if loot_window.who.has("userId") else "e:" + str(loot_window.who["id"]))
		if not joined or not _playing() or load_state != "" or death.active() or lies == null \
				or (lies["node"] as Node3D).position.distance_to(token.position) > BODY_REACH + 0.6:
			loot_window.close()
	if shop_window.is_open():
		var keeper = enemies.get(shop_window.id)
		if not joined or not _playing() or load_state != "" or death.active() or keeper == null or keeper["dead"] \
				or (keeper["node"] as Node3D).position.distance_to(token.position) > SHOP_REACH + 0.6:
			shop_window.close()
	if cargo_window.is_open() and (not joined or not _playing() or load_state != "" or death.active() or not cargo_window.in_reach()):
		cargo_window.close()
	# Both open: side by side (unless they were moved by hand).
	var both: bool = loot_window.is_open() and trade_window.is_open()
	loot_window.win.middle.x = 0.01 if both else 0.5
	trade_window.win.middle.x = 0.99 if both else 0.5
	if trade_window.is_open() and (not joined or not (_playing() or trade_window.trade.has("as")) or load_state != "" or death.active()):
		trade_window.close()
	if say_timer > 0.0:
		say_timer -= delta
		if say_timer <= 0.0:
			say_label.visible = false
		# Below the new rolls and "Waiting for ...", where they stand in its place.
		say_label.position.y = SAY_TOP
		var fresh: Rect2 = roll_prompt.top.get_global_rect()
		fresh.size.y = roll_prompt.top.get_combined_minimum_size().y * roll_prompt.top.scale.y
		if fresh.size.y > 0.0 and fresh.intersects(Rect2(say_label.global_position, say_label.get_combined_minimum_size())):
			say_label.position.y = fresh.end.y + 8.0
	riding.restore()
	for id in others:
		if riding.rides("p:" + id):
			_replay(others[id], delta)
		else:
			_play_other(others[id], delta)
	if load_state == "" and not view.scene_loading:  # no floors to stand on yet: they would fall
		var nth := Engine.get_process_frames()
		for id in enemies:
			nth += 1
			var en: Dictionary = enemies[id]
			if riding.moves(id):
				continue
			if int(en.get("still", 0)) > 3:
				# A body at rest: now and then is enough, in case the ground under it changed.
				if nth % 30 != 0:
					continue
				var was: float = en["node"].position.y
				_move_enemy(en, delta)
				if absf(en["node"].position.y - was) > 0.001:
					en["still"] = 0
			else:
				_move_enemy(en, delta)
	if attack_wait > 0.0:
		attack_wait -= delta

	if possessing:
		# The body we play would block our own view: hidden on this screen only.
		if enemies.has(possess_id):
			(enemies[possess_id]["node"] as Node3D).visible = false
		if others.has(possess_owner):
			(others[possess_owner]["node"] as Node3D).visible = false
	_update_mouse_capture()
	# First person uses the Settings field of view; the GM view keeps the camera's own.
	var want_fov: float = float(settings.value("fov")) if joined and _playing() else gm_fov
	if camera.fov != want_fov:
		camera.fov = want_fov
	var lens: Vector2 = dm.lens() if joined and is_dm and not _playing() and not look_editor.is_open() else Vector2(0.05, view.fx.sky.far_plane())
	if camera.near != lens.x or camera.far != lens.y:
		camera.near = lens.x
		camera.far = lens.y
	_update_my_body(delta)
	reach_ring.visible = false  # until we know that it shows
	if joined and is_dm and not _playing():
		_update_gm_ring()
	if not joined or not _playing():
		return  # the DM layer moves its own camera

	if not me_led.is_empty():
		_follow_lead(delta)
	var dressing: bool = look_editor.is_open()
	if dressing and (not _travels() or death.active() or not me_led.is_empty() or riding.carried()):
		_update_preview(delta)
		return  # no walking while dressing up, but for the party's own walk along a road
	if death.active():
		# Our character is down: no walking, the view floats above the body.
		sample_timer = 0.0
		send_timer = 0.0
		hud.set_target("")
		if move_ring != null:
			move_ring.visible = false
		death.update(delta)
		return
	if not me_led.is_empty():
		_update_move_ring()
		_update_reach(delta)
		return  # the GM walks us: no steps of our own until we are there
	if riding.carried():
		# Somebody else drives, or it goes by itself: we only look around.
		path_buffer.clear()
		sample_timer = 0.0
		send_timer = 0.0
		_update_move_ring()
		_update_reach(delta)
		return
	var typing := dressing or InputActions.is_typing(self)
	var along := _travels()
	if typing and not along:
		# Writing a macro: W, A, S, D are letters. Nothing to record meanwhile.
		sample_timer = 0.0
		send_timer = 0.0
		_lay_reach_ring(_held_weapon())
		return

	# Own character moves instantly on screen: the mouse (or the left/right
	# arrows) turns, W/S walk forward/back, A/D step sideways.
	var turn := 0.0
	if Input.is_action_pressed("turn_left"):
		turn += 1.0
	if Input.is_action_pressed("turn_right"):
		turn -= 1.0
	var strafe := 0.0
	if Input.is_action_pressed("strafe_left"):
		strafe -= 1.0
	if Input.is_action_pressed("strafe_right"):
		strafe += 1.0
	var walk := 0.0
	if Input.is_action_pressed("move_forward"):
		walk += 1.0
	if Input.is_action_pressed("move_back"):
		walk -= 1.0
	if view.scene_loading or load_state != "" or party.waiting or GraveRunner.keys_taken or typing or lost_panel.visible:
		# The scene is still being built: no walking through walls not built yet.
		# (Or we are on our way into another of our characters, or nobody hears where we go.)
		turn = 0.0
		strafe = 0.0
		walk = 0.0
	# Turn-based: no walking on others' turns (looking around is fine), and on
	# ours only as far as the allowance reaches.
	var remaining := INF
	var bound := turn_active or _own_mount() != ""
	if bound:
		remaining = maxf(turn_allowance - turn_used, 0.0) / maxf(_ground_here(), 0.01) if _may_walk() and not turn_waiting else 0.0
	if along:
		token.rotation.y = wrapf(token.rotation.y + turn * TURN_SPEED * delta, -PI, PI)
		token.position = view.road.walk(token.position, Vector2(strafe, -walk).limit_length(1.0).rotated(-token.rotation.y) * my_pace, delta, BODY_RADIUS)
	elif turn != 0.0 or walk != 0.0 or strafe != 0.0:
		token.rotation.y = wrapf(token.rotation.y + turn * TURN_SPEED * delta, -PI, PI)
		var forward := Vector3(0, 0, -1).rotated(Vector3.UP, token.rotation.y)
		var right := Vector3(1, 0, 0).rotated(Vector3.UP, token.rotation.y)
		var motion: Vector3 = (forward * walk + right * strafe).limit_length(1.0) * riding.slowed(riding.speed() if riding.driving() else MOVE_SPEED * my_pace * (1.0 if Input.is_action_pressed("run") else WALK)) * delta
		if motion.length() > remaining:
			motion = motion.normalized() * remaining
		if motion != Vector3.ZERO:
			# Walls in the scene stop us; we slide along them.
			var before := token.position
			token.position = view.slide_move(token.position, motion, BODY_RADIUS)
			if bound:
				var used: float = Vector2(before.x, before.z).distance_to(Vector2(token.position.x, token.position.z)) * _ground_here()
				turn_used += used
				turn_walked += used
	# Feet on the ground: floors of levels, ramps and stairs (or falling).
	var gy := token.position.y if view.scene_loading or load_state != "" else _follow_ground(Vector2(token.position.x, token.position.z), token.position.y, delta)
	if along or gy != token.position.y or turn != 0.0 or walk != 0.0 or strafe != 0.0:
		var up := gy - token.position.y
		token.position.y = gy
		_glide(up if up > 0.0 else maxf(up, -MOVE_SPEED * delta), delta)
		if not dressing:
			_update_camera()
	if dressing:
		_update_preview(delta)  # (look_camera.gd has the camera)
	else:
		_update_move_ring()
		_update_reach(delta)

	# Record where we are 10 times a second; send the recording once a second,
	# only if we moved. Other players replay it, so they see our exact path.
	sample_timer += delta
	while sample_timer >= SAMPLE_INTERVAL:
		sample_timer -= SAMPLE_INTERVAL
		path_buffer.append(_path_point())
	send_timer += delta
	if resend_left > 0.0:
		resend_left -= delta
		if resend_left <= 0.0:
			last_sent = Vector2.INF
	if send_timer >= SEND_INTERVAL:
		_send_path(false)


# Where we are and which way we face, for the others. Walking along a road we may look
# anywhere, but the body they see goes on walking forwards.
func _path_point() -> Array:
	var face := token.rotation.y
	if _travels():
		face = clampf(wrapf(face, -PI, PI), -PI / 3.0, PI / 3.0)
	return [snappedf(token.position.x, 0.01), snappedf(token.position.z, 0.01), snappedf(face, 0.01), snappedf(token.position.y, 0.01)]


# True while the party's walk along the road takes us along (road.gd). A creature the GM
# plays only watches them pass.
func _travels() -> bool:
	return view.road.moving() and load_state == "" and not view.scene_loading and not party.waiting and not (is_dm and possess_enemy)


# Whether we can start that walk: the GM lets players do it, and nothing is in the way.
func _may_set_off() -> bool:
	return view.road.on() and not view.road.moving() and (is_dm or bool(view.road.trip.get("p", false))) and load_state == "" \
			and not bool(turn_msg.get("active", false)) and not death.active()


# Send what we recorded since the last send, if we moved or turned.
# now = true also sends right away (before ending or resetting a turn).
func _send_path(now: bool) -> void:
	send_timer = 0.0
	if not me_led.is_empty():
		return  # the rules bot knows where the GM walks us
	if path_buffer.size() > 30:
		path_buffer = path_buffer.slice(path_buffer.size() - 30)
	if now or path_buffer.is_empty():
		path_buffer.append(_path_point())
	var pos := Vector2(token.position.x, token.position.z)
	# Turning on the spot counts too, so others see which way we face.
	var moved := pos.distance_to(last_sent) > 0.01 \
			or absf(angle_difference(token.rotation.y, last_sent_yaw)) > 0.02 \
			or absf(token.position.y - last_sent_y) > 0.05  # falling or landing on the spot
	for p in path_buffer:
		if Vector2(p[0], p[1]).distance_to(last_sent) > 0.01:
			moved = true
			break
	if moved:
		last_sent = pos
		last_sent_yaw = token.rotation.y
		last_sent_y = token.position.y
		# x/z is the final position (what Foundry stores); path is the replay.
		var step := {"type": "move", "x": pos.x, "z": pos.y, "y": snappedf(token.position.y, 0.01), "path": path_buffer.duplicate()}
		if turn_walker:
			step.merge({"u": snappedf(turn_used, 0.001), "r": snappedf(turn_walked, 0.001), "f": ground_factor})
		_send(step)
	path_buffer.clear()


# ---------------- Scene delivery ----------------

# On the creation screen: the scene and its files download meanwhile, so entering the world is
# quick. What fails here is fetched again then (_fetch_scene).
func _fetch_ahead(msg: Dictionary) -> void:
	var scene_name := str(msg.get("name", ""))
	var rel := str(msg.get("path", ""))
	var version := str(msg.get("version", ""))
	if scene_name == "" or not scene_name.is_valid_filename() \
			or rel == "" or rel.begins_with("/") or rel.contains("..") or rel.contains("://"):
		return
	var files := func(data: Dictionary):
		assets.when_ready(func():
			if making:
				assets.ensure(assets.scene_files(data), func(): pass))
	var cached = _read_cached_scene(scene_name)
	if cached is Dictionary and str(cached.get("version", "")) == version and cached.get("scene") is Dictionary:
		files.call(cached["scene"])
		return
	var http := HTTPRequest.new()
	add_child(http)
	http.request_completed.connect(func(result, code, _headers, body):
		http.queue_free()
		var data = JSON.parse_string(body.get_string_from_utf8()) if making and result == HTTPRequest.RESULT_SUCCESS and code == 200 else null
		if data is Dictionary:
			_write_cached_scene(scene_name, version, data)
			files.call(data))
	if http.request(link.base_url + "/" + rel + "?v=" + version.uri_encode(), PackedStringArray(["Cookie: session=" + link.session])) != OK:
		http.queue_free()


# The GM's "Reload scene": the scene and everybody in it are made anew, as after joining. Where we
# stand, the fight and open windows stay; how things are in the scene comes right after this.
func _reload_scene(msg: Dictionary) -> void:
	assets.retry_failed()
	load_accept.clear()
	_update_others([])
	_update_enemies([])
	view.door_open.clear()
	view.door_locks = {}
	view.sticker_fx.states = {}
	_fetch_scene(msg)


# The rules bot names a scene file in Foundry's data folder; Foundry serves it at
# its own address, so we download it with plain HTTP and keep a local copy.
# If the download fails, the last local copy of that scene is used.
func _fetch_scene(msg: Dictionary, again := false) -> void:
	var scene_name := str(msg.get("name", ""))
	var rel := str(msg.get("path", ""))
	var version := str(msg.get("version", ""))
	if scene_name == "" or not scene_name.is_valid_filename() \
			or rel == "" or rel.begins_with("/") or rel.contains("..") or rel.contains("://"):
		scene_label.text = "The rules bot sent a bad scene name."
		return
	if not again:
		_load_begin(scene_name)
	scene_version = version
	load_attempt = _fetch_scene.bind(msg, true)
	# A newer scene replaces any download still running.
	if scene_request != null:
		scene_request.cancel_request()
		scene_request.queue_free()
		scene_request = null
	var cached = _read_cached_scene(scene_name)
	load_saved = cached["scene"] if cached is Dictionary and cached.get("scene") is Dictionary else null
	if cached is Dictionary and str(cached.get("version", "")) == version \
			and cached.get("scene") is Dictionary and not msg.get("reload", false):
		_show_scene(scene_name, cached["scene"])
		return
	scene_label.text = "Downloading scene '" + scene_name + "' ..."
	_load_at("scene", "Downloading the scene ...")
	var http := HTTPRequest.new()
	scene_request = http
	add_child(http)
	http.request_completed.connect(func(result, code, _headers, body):
		http.queue_free()
		if scene_request != http:
			return  # a newer scene was asked for, or we left the game
		scene_request = null
		var data = null
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			data = JSON.parse_string(body.get_string_from_utf8())
		if data is Dictionary:
			_write_cached_scene(scene_name, version, data)
			load_tries = 0
			_show_scene(scene_name, data)
		else:
			scene_label.text = "Couldn't download scene '%s' (error %d)." % [scene_name, code]
			_load_fail(scene_label.text))
	var url: String = link.base_url + "/" + rel + "?v=" + version.uri_encode()
	if http.request(url, PackedStringArray(["Cookie: session=" + link.session])) != OK:
		http.queue_free()
		scene_request = null
		scene_label.text = "Couldn't start downloading the scene."
		_load_fail(scene_label.text)


# Without the asset library here, the scene's library files (objects, wall kits,
# textures) download first; anything the server can't give shows as a placeholder.
func _show_scene(scene_name: String, data: Dictionary) -> void:
	last_scene = [scene_name, data]
	var token := "%s|%d" % [scene_name, Time.get_ticks_msec()]
	scene_wait = token
	scene_label.text = "Getting the scene's files ..."
	load_attempt = _show_scene_again.bind(scene_name, data)
	_load_at("files", "Getting the scene's files ...")
	assets.when_ready(func():
		if scene_wait != token:
			return
		var files: Array = assets.scene_files(data).filter(func(k): return not load_accept.has(k))
		var go := func():
			if scene_wait != token:
				return
			var bad := _files_missing(files)
			if not bad.is_empty():
				# Files that had all their tries, or that the bot never answered for: ask at once.
				_load_fail("%d of the scene's files couldn't be downloaded." % bad.size(), not bad.any(_gave_up))
				return
			scene_wait = ""
			_show_scene_now(scene_name, data)
		if assets.ensure(files, go):
			start_check = true  # we walked on in the old scene meanwhile: land properly in this one
		else:
			go.call())


# Downloads panel Retry: failed files get new tries, and the last scene is shown again
# so its missing pieces fill in.
func _retry_assets() -> void:
	assets.retry_failed()
	load_accept.clear()
	if last_scene[0] != "":
		_load_begin(last_scene[0])
		_show_scene(last_scene[0], last_scene[1])


# The GM changed the scene we are in: the change goes into our data, and the view
# follows without a loading screen, once any new files are here.
func _on_scene_patch(msg: Dictionary) -> void:
	var data: Dictionary = last_scene[1]
	var have := int(data.get("version", 0))
	if int(msg.get("version", 0)) <= have:
		return  # our copy of the scene has it already
	if str(last_scene[0]) != load_name or int(msg.get("from", 0)) != have or not msg.get("patch") is Dictionary:
		if Time.get_ticks_msec() - again_ms > 5000:
			again_ms = Time.get_ticks_msec()
			_send({"type": "scene-again"})  # we missed one: the whole scene, please
		return
	var next := data.duplicate()
	for k in msg["patch"]:
		var p = msg["patch"][k]
		if not p is Dictionary:
			continue
		if p.has("set"):
			next[k] = p["set"]
		elif p.has("del"):
			next.erase(k)
		elif p.has("blocks"):
			next[k] = SceneView.Terrain.patched(next[k], p)
		else:
			var list: Array = next[k] if next.get(k) is Array else []
			var at := int(p.get("at", 0))
			next[k] = list.slice(0, at) + (p["add"] if p.get("add") is Array else []) + list.slice(at + int(p.get("cut", 0)))
	next["version"] = int(msg["version"])
	scene_version = str(next["version"])
	last_scene = [last_scene[0], next]
	var gen := live_gen
	live_wait += 1
	var done := func():
		if gen == live_gen:
			live_wait -= 1
			if live_wait == 0:
				_apply_live()
	if not assets.ensure(assets.scene_files(msg["patch"]), done):
		done.call()


func _apply_live() -> void:
	view.apply_data(view_data, last_scene[1])
	view_data = last_scene[1]


# The scene's 3D model (scene_model.gd) comes first; it can be big.
func _model_here(data: Dictionary) -> bool:
	var file := SceneView.SceneModel.file_of(data)
	if file == "" or load_accept.has(file) or CustomModels.has_file(file):
		return true
	var id := load_id
	load_model = file
	CustomModels.retry(file)
	_load_at("model", "Downloading the scene's 3D model ...")
	while not CustomModels.has_file(file):
		if CustomModels.has_failed(file):
			_load_fail("The scene's 3D model couldn't be downloaded.")
			return false
		await get_tree().process_frame
		if id != load_id:
			return false
	return true


func _show_scene_now(scene_name: String, data: Dictionary) -> void:
	load_attempt = _show_scene_now.bind(scene_name, data)
	if not await _model_here(data):
		return
	load_tries = 0
	_load_at("build", "Building the scene ...")
	var id := load_id
	if not await view.load_data(data):
		return
	view_data = data
	view.set_world_props(world_props)
	if not is_dm or possessing:
		view.set_loot(loot)
	if possessing and is_dm:
		# Doors already open in the shown scene (the rules bot's door states) stay open.
		for k in view.door_open.keys():
			view.set_door_open(k, true, false)
	scene_label.text = "Scene: " + scene_name
	_load_finish(id)


# ---------------- Loading screen ----------------

func _build_load_screen() -> void:
	load_layer = LoadLayer.new()
	load_layer.layer = 25  # over the panels (20), under Settings and the Game menu (30)
	load_layer.on_input = _load_input
	load_layer.visible = false
	add_child(load_layer)  # after every other part: it gets the keys first
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.mouse_filter = Control.MOUSE_FILTER_STOP
	load_layer.add_child(back)
	load_picture = TextureRect.new()
	load_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	load_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	load_picture.modulate = Color(0.3, 0.3, 0.3)
	load_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	load_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	back.add_child(load_picture)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.add_theme_constant_override("separation", 12)
	back.add_child(box)
	load_title = _add_label(box, "")
	load_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	load_title.add_theme_font_size_override("font_size", 28)
	load_bar = ProgressBar.new()
	load_bar.custom_minimum_size = Vector2(420, 14)
	load_bar.show_percentage = false
	box.add_child(load_bar)
	load_text = _add_label(box, "")
	load_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	load_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	load_text.custom_minimum_size = Vector2(420, 72)
	load_buttons = HBoxContainer.new()
	load_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(load_buttons)
	_add_button(load_buttons, "Retry", func():
		load_tries = 0
		_load_try()).focus_mode = Control.FOCUS_NONE
	load_skip = _add_button(load_buttons, "", _load_go_on)
	load_skip.focus_mode = Control.FOCUS_NONE
	runner = GraveRunner.new()
	runner.play_sound = sounds.play
	runner.paused = settings.is_open
	back.add_child(runner)


# Keys do nothing behind the loading screen; Esc still opens the Game menu.
class LoadLayer extends CanvasLayer:
	var on_input: Callable
	func _input(event: InputEvent) -> void:
		on_input.call(event)


func _load_input(event: InputEvent) -> void:
	if event is InputEventKey and not settings.is_open() and runner.key(event):
		get_viewport().set_input_as_handled()
		return
	if load_state == "" or settings.is_open() or not event is InputEventKey:
		return
	get_viewport().set_input_as_handled()
	if event.is_action_pressed("cancel") and (_playing() or load_state == "failed"):
		settings.open_menu()


func _load_begin(scene_name: String) -> void:
	live_gen += 1
	live_wait = 0
	load_id += 1
	DebugLog.event("scene", "loading", {"scene": scene_name})
	load_name = scene_name
	load_tries = 0
	load_saved = null
	load_attempt = Callable()
	held_positions = null
	view.quiet_load = true
	load_title.text = "Loading" if scene_name == "" else "Loading: " + scene_name
	load_picture.visible = _not_there_yet()
	load_picture.texture = splash.texture
	load_layer.visible = true
	get_viewport().disable_3d = true  # nobody sees the half-built scene: not drawing it keeps the picture smooth
	runner.begin()
	_load_at("", "")


# The load goes on with this step.
func _load_at(step: String, text: String) -> void:
	load_state = "run"
	load_step = step
	load_moved = Time.get_ticks_msec()
	load_mark = 0
	load_pct = 0.0
	load_bar.value = 0.0
	load_bar.visible = true
	load_buttons.visible = false
	_load_say(text)


func _load_say(text: String) -> void:
	load_text.text = text + ("\nRetry %d of %d" % [load_tries, LOAD_RETRIES] if load_tries > 0 else "")


# This try failed: a new one by itself (LOAD_RETRIES times), then the player is asked.
func _load_fail(why: String, auto := true) -> void:
	if load_state == "":
		return
	if auto and load_tries < LOAD_RETRIES:
		load_until = Time.get_ticks_msec() + int(LOAD_PAUSE[mini(load_tries, LOAD_PAUSE.size() - 1)] * 1000.0)
		load_tries += 1
		load_state = "pause"
		_load_say(why)
		return
	load_state = "failed"
	DebugLog.critical("The scene could not be loaded: " + why)
	load_text.text = why
	load_bar.visible = false
	load_buttons.visible = true
	if load_step in ["files", "finish"]:
		load_skip.text = "Continue with placeholders"
	elif load_step == "model":
		load_skip.text = "Continue without it"
	elif load_step == "scene" and load_saved is Dictionary:
		load_skip.text = "Use your saved copy"
	else:
		load_skip.text = "Close"


func _load_try() -> void:
	load_id += 1
	if load_attempt.is_valid():
		load_attempt.call()
	else:
		_load_end()


# The second button: go on without what failed.
func _load_go_on() -> void:
	load_tries = 0
	if load_step == "files":
		for k in _files_missing(assets.scene_files(last_scene[1])):
			load_accept[k] = true
		scene_wait = ""
		_show_scene_now(last_scene[0], last_scene[1])
	elif load_step == "model":
		load_accept[load_model] = true
		_load_try()
	elif load_step == "finish":
		for t in _textures_in(view.tex.loading) + _textures_in(view.tex.failed):
			load_accept[t] = true
		load_id += 1
		_load_finish(load_id)
	elif load_step == "scene" and load_saved is Dictionary:
		_show_scene(load_name, load_saved)
	else:
		_load_end()


# Every frame while something loads: progress on the screen, and stalls.
func _load_tick() -> void:
	var now := Time.get_ticks_msec()
	if load_state == "pause" and now >= load_until:
		_load_try()
	if load_state != "run":
		return
	var mark := load_mark
	var limit := LOAD_GIVE_UP
	match load_step:
		"wait":
			limit = LOAD_STALL
		"scene":
			limit = LOAD_STALL
			if scene_request != null:
				mark = scene_request.get_downloaded_bytes()
				var size := scene_request.get_body_size()
				if size > 0:
					load_pct = 100.0 * mark / size
		"model":
			load_moved = now  # custom_models.gd ends this wait itself
			var got: Array = CustomModels.progress(load_model)
			if int(got[1]) > 0:
				load_pct = 100.0 * int(got[0]) / int(got[1])
				_load_say("Downloading the scene's 3D model: %s of %s" % [_dl_size(float(got[0])), _dl_size(float(got[1]))])
		"build":
			mark = view._load_done
			load_pct = maxf(load_pct, 100.0 * view._load_done / maxi(view._load_total, 1))
		_:
			mark = int(dl_stats.get("bytes", 0))
			if load_step != "last" and int(dl_stats.get("active", 0)) == 0 and int(dl_stats.get("bot", 0)) > 0:
				load_moved = now  # asset_cache.gd ends this wait itself (ASK_WAIT)
				_load_say("Waiting for the rules bot to upload %d file%s ..." % [dl_stats["bot"], "" if int(dl_stats["bot"]) == 1 else "s"])
			elif bool(dl_stats.get("busy", false)):
				load_pct = 100.0 * int(dl_stats["done"]) / maxi(int(dl_stats["total"]), 1)
				_load_say("Downloading: %d / %d files  ·  %s" % [dl_stats["done"], dl_stats["total"], _dl_size(float(dl_stats["bytes"]))])
	load_bar.value = clampf(load_pct, 0.0, 100.0)
	if mark > load_mark:
		load_moved = now
	load_mark = mark
	if load_step == "last" or now - load_moved < limit * 1000.0:
		return
	if load_step == "scene" and scene_request != null:
		scene_request.cancel_request()
		scene_request.queue_free()
		scene_request = null
	_load_fail("The rules bot didn't answer." if load_step == "wait" else "Loading stalled: nothing arrived for %d seconds." % int(limit),
		limit == LOAD_STALL)


# The GM opens a saved scene (File > Open, Go to).
func _open_scene(scene_name: String) -> void:
	_load_begin(scene_name)
	_ask_gm_scene()


func _ask_gm_scene() -> void:
	load_attempt = _ask_gm_scene
	_load_at("wait", "Getting the scene from the rules bot ...")
	_send({"type": "scene-load", "name": load_name})


func _show_gm_scene(msg: Dictionary) -> void:
	if not msg.get("scene") is Dictionary:
		_load_fail("That scene file is damaged.")
		return
	load_attempt = _show_gm_scene.bind(msg)
	if not await _model_here(msg["scene"]):
		return
	load_tries = 0
	_load_at("build", "Building the scene ...")
	var id := load_id
	# The last scene's characters and open doors stay behind; the bot sends this one's.
	_place_characters({})
	view.door_open.clear()
	view.door_locks = {}
	view.sticker_fx.states = {}
	view.set_weather_over(null)
	viewed_sent = "?"  # tell the bot again, also when the same scene is opened: its items come back
	await dm.on_message(msg)
	_load_finish(id)


# Back from Play as: the GM's own copy again.
func _restore_gm_scene(data: Dictionary, level: float) -> void:
	load_tries = 0
	load_attempt = _restore_gm_scene.bind(data, level)
	_load_at("build", "Building the scene ...")
	var id := load_id
	await dm.restore_view(data, level)
	_load_finish(id)


func _show_scene_again(scene_name: String, data: Dictionary) -> void:
	assets.retry_failed()
	_show_scene(scene_name, data)


# The files of these keys that aren't here, without those the player goes on without.
func _files_missing(keys: Array) -> Array:
	return keys.filter(func(k): return not str(k).ends_with(".bin") and not load_accept.has(k) \
		and assets.local_path(str(k)) != "" and not FileAccess.file_exists(assets.local_path(str(k))))


func _gave_up(key: String) -> bool:
	return not assets._failed.has(key) or int(assets._tries.get(key, 0)) >= AssetCache.TRIES


# The shown scene's textures that are in this list (textures.gd loading / failed).
func _textures_in(list: Dictionary) -> Array:
	var ids: Array = view._waiting.keys()
	var sky_id := str(view.sky.get("t", ""))
	if sky_id != "" and sky_id == str(view._sky_waiting):
		ids.append(sky_id)
	return ids.filter(func(t): return list.has(t) and not load_accept.has(t))


func _load_textures_again() -> void:
	var id := load_id
	var bad := _textures_in(view.tex.failed)
	assets.retry_failed()
	for t in bad:
		view.tex.failed.erase(t)
		if t == view.sky.get("t"):
			view.fx.sky.forget_failures()
			view.apply_sky()
		else:
			view.tex.get_texture(t)
	_load_finish(id)


# The scene is built: its last textures, then the creatures and items, then it is shown.
func _load_finish(id: int) -> void:
	if id != load_id or load_state == "":
		return
	load_attempt = _load_textures_again
	_load_at("finish", "Getting the textures ...")
	while not _textures_in(view.tex.loading).is_empty():
		await get_tree().process_frame
		if id != load_id:
			return
	var bad := _textures_in(view.tex.failed)
	if not bad.is_empty():
		_load_fail("%d of the scene's textures couldn't be downloaded." % bad.size(),
			not bad.any(func(t): return _gave_up("files/" + view.tex.FOLDER + "/" + str(t).substr(5))))
		return
	load_tries = 0
	_load_at("last", "Placing the characters ...")
	# The players' scene: wait for a list made after the bot switched to it.
	var fresh: bool = _playing() or dm.loaded_scene != ""
	while fresh and not _held_fits() and Time.get_ticks_msec() - load_moved < ACTORS_WAIT * 1000.0:
		await get_tree().process_frame
		if id != load_id:
			return
	await _place_by_and_by(id)
	if id != load_id:
		return
	load_moved = Time.get_ticks_msec()
	await get_tree().process_frame
	while id == load_id and (_looks_waiting() or not load_looks.is_empty()) and Time.get_ticks_msec() - load_moved < LOAD_STALL * 1000.0:
		await get_tree().process_frame
		if not load_looks.is_empty():
			var list := load_looks
			load_looks = []
			await _read_looks(id, list.map(func(e): return _with_art(e["look"], str(e.get("art", ""))) if e is Dictionary and e.get("look") is Dictionary else {}), [])
			for e in list:
				_on_enemy_looks([e])
				await get_tree().process_frame
	if id == load_id:
		get_viewport().disable_3d = false  # its first picture takes longest: still behind the loading screen
		await get_tree().create_timer(0.15).timeout  # the lights settle (scene_fx.gd)
	if id != load_id:
		return
	in_scene = not is_dm
	DebugLog.event("scene", "loaded", {"scene": load_name})
	DebugLog.perf("scene loaded")
	_load_end()
	if start_check and joined and not is_dm:
		_check_start()


func _held_fits() -> bool:
	return held_positions is Dictionary and not _other_scene(held_positions)


func _place_held() -> void:
	if _held_fits():
		_place_characters(held_positions)
	held_positions = null


# The first time, one after the other: what they are made of is read in the background and
# nobody holds up the picture. Then the newest list counts (_place_held).
func _place_by_and_by(id: int) -> void:
	if _held_fits():
		var players: Array = held_positions["players"] if held_positions.get("players") is Array else []
		var creatures: Array = (held_positions["enemies"] if held_positions.get("enemies") is Array else []) + (bodies.get(_scene_here(), {}) as Dictionary).values()
		var list := []
		var paths := []
		for p in players:
			if p is Dictionary:
				var look: Dictionary = looks.get(str(p.get("userId", "")), {})
				list.append(look if not look.is_empty() else Avatar.default_look(str(p.get("name", ""))))
		for e in creatures:
			if e is Dictionary:
				var who := str(e.get("id", ""))
				var path := Avatar.model_for_enemy(str(e.get("type", "")), str(e.get("model", "")))
				if enemy_looks.has(who):
					list.append(enemy_looks[who]["look"])
				if e.get("body"):
					var look: Dictionary = last_looks.get(str(e.get("name", "")), {})
					list.append(look if not look.is_empty() else Avatar.default_look(str(e.get("name", ""))))
				elif path.begins_with("res://"):
					paths.append(path)
				elif path != "flat":
					list.append({"obj": path})
		await _read_looks(id, list, paths)
		var t := Time.get_ticks_usec()
		for one in players.map(func(p): return [_update_others, p]) + creatures.map(func(e): return [_update_enemies, e]):
			if id != load_id:
				return
			one[0].call([one[1]], false)
			if Time.get_ticks_usec() - t > 4000:
				await get_tree().process_frame
				t = Time.get_ticks_usec()
	if id == load_id:
		_place_held()


var _warm_looks: SceneWarm = null   # keeps what it read until the characters stand there


# Downloads what these looks lack and reads it in the background.
func _read_looks(id: int, list: Array, paths: Array) -> void:
	for look in list:
		var need: Array = assets.missing(assets.look_files(look))
		if not need.is_empty():
			assets.want_look(need)
	var since := Time.get_ticks_msec()
	while id == load_id and not assets._look_wait.is_empty() and Time.get_ticks_msec() - since < LOAD_STALL * 1000.0:
		await get_tree().process_frame
	if id == load_id:
		_warm_looks = SceneWarm.new(view)
		await _warm_looks.characters(list, paths)


# Only those of the scene on this screen. The bot sends each scene's own list; a
# scene that was never saved has nobody.
func _place_characters(msg: Dictionary) -> void:
	if _other_scene(msg):
		if _scene_here() == "":
			_update_others([])
			_update_enemies([])
		return
	fx_table = msg.get("fxs")
	_update_others(msg.get("players", []))
	var e_list = msg.get("enemies", [])
	_update_enemies((e_list if e_list is Array else []) + (bodies.get(_scene_here(), {}) as Dictionary).values())


# The dead of a scene: all of them when we come to it, then only what changes.
func _on_bodies(msg: Dictionary) -> void:
	var scene := str(msg.get("scene", ""))
	if msg.get("all", false) and msg.get("first", false):
		bodies[scene] = {}
	if not bodies.has(scene):
		return  # we never saw that scene
	for id in (msg["gone"] if msg.get("gone") is Array else []):
		bodies[scene].erase(str(id))
	for e in (msg["list"] if msg.get("list") is Array else []):
		if e is Dictionary:
			bodies[scene][str(e.get("id", ""))] = e


# Characters still waiting for their look or its files.
func _looks_waiting() -> bool:
	if not look_requests.is_empty() or not assets._look_wait.is_empty() or not models._loading.is_empty():
		return true
	return enemies.values().any(func(e): return e.has("want_lk") and (not e.has("lk") or (e["lk"] != "" and e["lk"] != e["want_lk"])))


# Takes the loading screen away; what waited for the scene is handled now.
func _load_end() -> void:
	_place_held()
	var list := held
	_load_cancel()
	for m in list:
		_on_module_message(m)
	if load_quit:
		load_quit = false
		_notification(NOTIFICATION_WM_CLOSE_REQUEST)


func _load_cancel() -> void:
	load_id += 1
	load_state = ""
	load_step = ""
	load_attempt = Callable()
	scene_wait = ""
	held = []
	held_positions = null
	view.quiet_load = false
	load_layer.visible = false
	get_viewport().disable_3d = false
	runner.end()
	_warm_looks = null
	var late := load_looks
	load_looks = []
	_on_enemy_looks(late)


# Just joined: make sure we stand inside the level. The bot sends the exact spot
# we last stood on (checked against walls every step); if the scene changed
# since and it's now in a wall or off the floor, use the last checkpoint we
# reached, else the scene's spawn point.
func _check_start() -> void:
	start_check = false
	var cands: Array = [_landing({"x": token.position.x, "z": token.position.z, "y": token.position.y})]
	for f in start_fallbacks:
		if f is Dictionary:
			cands.append(_landing(f))
	for c in cands:
		if view.can_stand(c, BODY_RADIUS):
			if not c.is_equal_approx(token.position):
				token.position = c
				last_sent = Vector2(c.x, c.z)
				path_buffer.clear()
				_send({"type": "move", "x": c.x, "z": c.z, "y": snappedf(c.y, 0.01), "path": []})
				_update_camera()
			return


# The Downloads panel (asset_cache.gd stats): files done / total, MB and speed;
# amber "Stalled" after STALL_SHOWN s without data. Shown while downloading (after
# 0.5 s) or while files failed (Retry); hidden otherwise. Only this player's files.
func _update_downloads() -> void:
	var s: Dictionary = assets.stats()
	dl_stats = s
	var now := Time.get_ticks_msec()
	if not s["busy"]:
		dl_busy_since = -1
	elif dl_busy_since < 0:
		dl_busy_since = now
	var show: bool = (dl_busy_since >= 0 and now - dl_busy_since >= 500) or int(s["failed"]) > 0
	if show != dl_shown:
		dl_shown = show
		hud.show_piece("downloads", show)
	if not show:
		return
	var busy: bool = s["busy"]
	var stalled: bool = busy and int(s["active"]) > 0 and float(s["idle"]) >= STALL_SHOWN
	dl_bar.visible = busy
	dl_label.visible = busy
	dl_bar.max_value = maxi(int(s["total"]), 1)
	dl_bar.value = int(s["done"])
	dl_label.text = "%d / %d files  ·  %s  ·  %s/s" % [s["done"], s["total"], _dl_size(float(s["bytes"])), _dl_size(float(s["speed"]))]
	if stalled:
		dl_state.text = "Stalled – no data for %d s" % int(s["idle"])
	elif busy and int(s["active"]) == 0 and int(s["bot"]) > 0:
		dl_state.text = "Waiting for the rules bot to upload %d file%s ..." % [s["bot"], "" if int(s["bot"]) == 1 else "s"]
	elif busy:
		dl_state.text = "Downloading"
	else:
		dl_state.text = "%d file%s couldn't be downloaded." % [s["failed"], "" if int(s["failed"]) == 1 else "s"]
	if stalled:
		dl_state.add_theme_color_override("font_color", STALL_AMBER)
	else:
		dl_state.remove_theme_color_override("font_color")
	dl_bar.modulate = STALL_AMBER if stalled else Color.WHITE


static func _dl_size(b: float) -> String:
	return "%.1f MB" % (b / 1048576.0) if b >= 1048576.0 else "%d KB" % int(b / 1024.0)


# Local copies live in Godot's user folder, one folder per Foundry server.
func _cache_path(scene_name: String) -> String:
	var server: String = str(link.base_url).get_slice("://", 1)
	var safe := ""
	for ch in server:
		safe += ch if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") else "_"
	return "user://scenes/%s/%s.json" % [safe, scene_name]


func _read_cached_scene(scene_name: String):
	var f := FileAccess.open(_cache_path(scene_name), FileAccess.READ)
	if f == null:
		return null
	return JSON.parse_string(f.get_as_text())


func _write_cached_scene(scene_name: String, version: String, data: Dictionary) -> void:
	var p := _cache_path(scene_name)
	DirAccess.make_dir_recursive_absolute(p.get_base_dir())
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"version": version, "scene": data}))


# ---------------- Enemies ----------------

# The DM places enemies; the rules bot keeps them as tokens in Foundry and sends
# them with "positions" once a second (and right after the DM changes them).
func _update_enemies(list: Array, all := true) -> void:
	var seen := {}
	for e in list:
		if not e is Dictionary:
			continue
		var id := str(e.get("id", ""))
		if id == "":
			continue
		seen[id] = true
		var known: Dictionary = enemies.get(id, {})
		if is_same(known.get("entry"), e) and int(known.get("pending", 0)) == 0 and str(known.get("lk", "")) == str(e.get("lk", "")) and known["node"].dead:
			known["still"] = int(known.get("still", 0)) + 1  # a body nothing happened to
			continue
		var target := Vector3(float(e.get("x", 0.0)), 0, float(e.get("z", 0.0)))
		var elev := float(e.get("y", 0.0))
		# On its way, and we weren't told the way (it was too far off to be seen): it is there, not at the end yet.
		var there = e.get("w")
		if there is Array and there.size() >= 3:
			if not (known.get("way_end") is Vector3 and (known["way_end"] as Vector3).distance_to(target) < 0.06):
				target = Vector3(float(there[0]), 0, float(there[1]))
				elev = float(there[2])
				known.erase("way_end")
		else:
			known.erase("way_end")
		var dead := bool(e.get("dead", false))
		var en: Dictionary
		if not enemies.has(id):
			var node := Avatar.new()
			if e.get("body"):  # a player's character
				node.setup_look(last_looks.get(str(e.get("name", "")), {}), str(e.get("name", "")))
			else:
				node.setup(Avatar.model_for_enemy(str(e.get("type", "")), str(e.get("model", ""))), "")
			node.position = target + Vector3(0, elev, 0)
			node.rotation.y = float(e.get("rot", 0.0))
			add_child(node)
			node.set_dead(dead, true)
			en = {"node": node, "kind": str(e.get("type", "")), "model": str(e.get("model", "")), "body": bool(e.get("body", false))}
			enemies[id] = en
		else:
			en = enemies[id]
			# A killing blow still on its way plays the death itself when it lands.
			if not dead or int(en.get("pending", 0)) == 0:
				(en["node"] as Node3D).set_dead(dead, false)
		# It is somewhere else than here, and nobody told us a way (the DM, a script): it is put
		# there. Walking there straight would lead through walls and rock.
		var walking: Array = en.get("path", [])
		var en_node: Node3D = en["node"]
		if (walking.is_empty() or (walking[-1] as Vector3).distance_to(target) > 0.05) and not riding.moves(id) \
				and Time.get_ticks_msec() - int(en.get("path_ms", -10000)) > 2500:
			var off := Vector2(en_node.position.x, en_node.position.z).distance_to(Vector2(target.x, target.z))
			if (off > 1.5 and there == null) or absf(en_node.position.y - view.floor_under(Vector2(target.x, target.z), elev)) > 0.6 + off:
				en["path"] = []
				en_node.position = Vector3(target.x, view.floor_under(Vector2(target.x, target.z), elev), target.z)
		en["elev"] = elev
		en["name"] = str(e.get("name", ""))
		en["unknown"] = bool(e.get("u", false))  # its name is hidden from us: this is "Unknown Creature"
		en["shown"] = bool(e.get("ns", false))   # GM: players see its name
		en["attitude"] = int(e.get("dp", -1))    # GM: 1 friendly, 0 neutral, -1 enemy
		var path: Array = en.get("path", [])
		if not path.is_empty() and (path[-1] as Vector3).distance_to(target) > 0.05:
			en["path"] = []  # moved some other way since (dragged, teleported)
		en["target"] = target
		en["entry"] = e
		en["still"] = 0
		en["rot"] = float(e.get("rot", 0.0))
		en["hp"] = int(e.get("hp", 0))
		en["max_hp"] = int(e.get("maxHp", 0))
		en["drawn"] = bool(e.get("dr", false))
		var st: Dictionary = e["st"] if e.get("st") is Dictionary else {}
		if st != en.get("st", {}) and not npc_edit.has(id):
			en["st"] = st
			(en["node"] as Avatar).set_stand(st)
		var lk := str(e.get("lk", ""))
		if str(e.get("model", "")) != en["model"]:  # it drew another look
			en["model"] = str(e.get("model", ""))
			if lk == "" and str(en.get("lk", "")) == "" and not npc_edit.has(id):
				_own_model(en)
		if lk != str(en.get("lk", "")) and not npc_edit.has(id):
			if lk == "":
				_own_model(en)
				en["lk"] = ""
			elif enemy_looks.has(id) and enemy_looks[id]["lk"] == lk:
				(en["node"] as Avatar).apply_look(enemy_looks[id]["look"])
				en["lk"] = lk
			else:
				look_requests[id] = true
				en["want_lk"] = lk
		en["height"] = int(e.get("h", 50))
		en["own_height"] = int(e.get("ho", 0)) > 0  # not its kind's
		en["hand_height"] = int(e.get("ho", 0)) == 2  # ... nor its look's: set in Selection
		(en["node"] as Avatar).keep_action(str(e.get("ac", "")))
		(en["node"] as Avatar).lively = int(e.get("nb", 0)) == 0
		(en["node"] as Node3D).scale = Vector3.ONE * Avatar.height_scale(en["height"])
		en["dead"] = dead
		en["effects"] = StatusIcons.of(e, fx_table)
		_label_enemy(en)
		view.fx.set_carried("e:" + id, en["node"], e.get("lt"))
		if possessing and id == possess_id:
			view.fx.set_carried("me", token, e.get("lt"))
			_my_effects(e, fx_table)
	for id in enemies.keys() if all else []:
		if not seen.has(id):
			if npc_edit.has(id):
				npc_edit.erase(id)
				if npc_edit.is_empty():
					_close_npc_edit()
			enemy_looks.erase(id)
			arts.erase(id)
			view.fx.set_carried("e:" + id, null, null)
			(enemies[id]["node"] as Node3D).queue_free()
			enemies.erase(id)
			_drop_gone_targets()


# How it looks without a look of its own: the model it was placed with, or a player's character.
func _own_model(en: Dictionary) -> void:
	if en.get("body", false):
		(en["node"] as Avatar).apply_look(Avatar.default_look(str(en["name"])))
	else:
		(en["node"] as Avatar).use_fixed_model(Avatar.model_for_enemy(en["kind"], en["model"]))


# ---------------- NPC / enemy looks ----------------

# Asks the bot for looks we saw a new key for (positions "lk"), twice a second at
# most; while the GM edits an NPC, shows their changes on it a few times a second.
func _update_npc_looks(delta: float) -> void:
	look_request_timer -= delta
	if not look_requests.is_empty() and look_request_timer <= 0.0 and joined:
		look_request_timer = 0.5
		var ids: Array = look_requests.keys().slice(0, 10)
		for id in ids:
			look_requests.erase(id)
		_send({"type": "enemy-looks-get", "ids": ids})
	if look_then.is_valid():
		_update_preview(delta)
	if not npc_edit.is_empty():
		preview_timer -= delta
		if preview_pending != null and preview_timer <= 0.0:
			for id in npc_edit:
				(enemies[id]["node"] as Avatar).stand = {}  # (the look from the editor has it all)
				(enemies[id]["node"] as Avatar).apply_look(_with_height(_npc_version(id, preview_pending), 100 - int(enemies[id].get("height", 50))))
			look_editor.show_eyes((enemies[npc_edit[0]]["node"] as Avatar).model)
			preview_pending = null
			preview_timer = 0.12


func _on_enemy_looks(list) -> void:
	if not list is Array:
		return
	for e in list:
		if not e is Dictionary:
			continue
		var id := str(e.get("id", ""))
		var look = e.get("look")
		var lk := str(e.get("lk", ""))
		arts[id] = str(e.get("art", ""))
		if possessing and id == possess_id and look_editor.is_open():
			look_editor.set_art(arts[id])
		if npc_edit.has(id):
			if id == npc_edit[0]:
				look_editor.set_art(arts[id])
			preview_pending = look_editor.look.duplicate(true)
		if look is Dictionary and lk != "":
			look = _with_art(look, arts[id])
			enemy_looks[id] = {"lk": lk, "look": look}
			if is_dm:
				assets.push(assets.look_files(look))
		else:
			enemy_looks.erase(id)
			lk = ""
		if enemies.has(id) and not npc_edit.has(id):
			var en: Dictionary = enemies[id]
			if look is Dictionary and lk != "":
				(en["node"] as Avatar).apply_look(look)
				en["lk"] = lk
			else:
				# No usable look (a damaged flag): show its model, and don't ask again for that key.
				_own_model(en)
				en["lk"] = str(en.get("want_lk", ""))
				enemy_looks.erase(id)


# A look as avatar.gd takes it: a flat character's picture is its Foundry avatar, unless it names another.
func _with_art(look: Dictionary, art: String) -> Dictionary:
	if look.get("flat"):
		look["art"] = look.get("pic", art)
	return look


# The GM dresses NPCs / enemies (Selection, "Change look..."): the same character
# editor; the changes show on all of them. It starts from the first one's own look,
# or one picked from its name when it has none.
func _edit_npc_look(ids: Array) -> void:
	ids = ids.filter(func(i): return enemies.has(i))
	if not is_dm or possessing or ids.is_empty() or look_editor.is_open():
		return
	npc_edit = ids
	var en: Dictionary = enemies[ids[0]]
	var l := _npc_look(ids[0])
	preview_pending = l
	preview_timer = 0.0
	look_editor.open(l, str(arts.get(ids[0], "")), not ids.any(func(i): return enemies[i].get("body", false)), _of_kind(en))
	look_editor.set_lively(ids.any(func(i): return (enemies[i]["node"] as Avatar).lively))
	look_editor.set_status("Dressing %d creatures. Each gets only what you change here and keeps the rest." % ids.size() if ids.size() > 1
			else "Dressing %s. Save keeps it on this one for everyone." % str(en.get("name", "")))
	for i in range(0, ids.size(), 10):
		_send({"type": "enemy-looks-get", "ids": ids.slice(i, i + 10)})  # brings their avatars too


# A creature's look as it stands there: with its whole height, and what it has from its kind.
func _npc_look(id: String) -> Dictionary:
	var en: Dictionary = enemies[id]
	var l: Dictionary
	if str(en.get("lk", "")) != "" and enemy_looks.has(id):
		l = enemy_looks[id]["look"]
	elif en.get("body", false):
		l = Avatar.default_look(str(en.get("name", "")))
	else:
		l = Avatar.look_of_model(str(en.get("kind", "")), str(en.get("model", "")))
	l = Avatar.Parts.clean(l)
	l.merge(en.get("st", {}), true)
	return _with_height(l, int(en.get("height", 50)))


# What it has from its kind: turn, tip and lift, and its height.
func _of_kind(en: Dictionary) -> Dictionary:
	var out: Dictionary = en.get("st", {}).duplicate()
	if not en.get("own_height", false) and not en.get("body", false):
		out["height"] = int(en.get("height", 50))
	return out


# The bot keeps a creature's height beside its look (Selection > Height), and the node is scaled
# by it: 50 more here = 50 less there.
static func _with_height(l: Dictionary, h: int) -> Dictionary:
	var out := l.duplicate(true)
	out["height"] = int(l.get("height", 50)) + h - 50
	return out


# What a look from the editor means for one of those being dressed: the others only get what was
# changed (look_editor.gd over). As a flat picture without one chosen each has its own avatar.
func _npc_version(id: String, l: Dictionary) -> Dictionary:
	return _with_art(l.duplicate(true) if id == npc_edit[0] else look_editor.over(_npc_look(id)), str(arts.get(id, "")))


# as_default: also for new creatures of their kinds; placed: and for those already there.
func _save_npc_look(l: Dictionary, placed := false, as_default := false) -> void:
	var list := {}
	for id in npc_edit:
		list[id] = _npc_version(id, l)
	var tell := func():
		var save := str(Time.get_ticks_usec())
		for id in list:
			_send({"type": "looks-default", "id": id, "look": list[id], "save": save, "last": id == list.keys()[-1], "placed": placed} if as_default
					else {"type": "enemy-look", "id": id, "look": list[id]})
	if as_default:
		dm._gm_status("Saved. New creatures of this kind look like that%s." % (", and so do those already placed" if placed else ""))
	Avatar.ObjectFigure.remember(look_editor.without_kind(l))  # the next creature that looks like this starts out so
	var model := _model_file(l)
	if model == "":
		tell.call()
	else:
		models.upload(model, tell)
	look_editor.close()
	npc_edit = []
	preview_pending = null
	for id in list:
		if enemies.has(id):
			var shown: Dictionary = list[id]
			if not enemies[id].get("body", false):
				enemies[id]["height"] = shown["height"]
				(enemies[id]["node"] as Node3D).scale = Vector3.ONE * Avatar.height_scale(shown["height"])
				shown = _with_height(shown, 100 - int(shown["height"]))
			enemies[id]["st"] = {}
			(enemies[id]["node"] as Avatar).stand = {}
			(enemies[id]["node"] as Avatar).apply_look(shown)
			enemies[id]["lk"] = "(saving)"  # the next positions bring the new key; then it is fetched
			enemy_looks[id] = {"lk": "(saving)", "look": shown}  # meanwhile reopening or Duplicate use the new look


# "Edit..." in Looks of its kind: that look on a figure of its own, on a free spot in view. then
# gets it when it is saved.
func _edit_entry_look(l: Dictionary, art: String, title: String, stand: Dictionary, then: Callable) -> bool:
	if not is_dm or possessing or look_editor.is_open():
		return false
	look_then = then
	l = _with_art(Avatar.Parts.clean(l), art)
	look_editor.open(l, art, false, stand)
	look_editor.set_lively(true)
	look_editor.set_status("%s. Save keeps it in the list: new ones that draw it look like this." % title)
	preview = Avatar.new()
	add_child(preview)
	preview.setup_look(l, "")
	preview.position = dm.free_spot()
	look_editor.show_eyes(preview.model)
	preview_pending = null
	return true


func _save_entry_look(l: Dictionary) -> void:
	var then := look_then
	Avatar.ObjectFigure.remember(look_editor.without_kind(l))
	assets.push(assets.look_files(l))
	var model := _model_file(l)
	if model == "":
		then.call(l)
	else:
		models.upload(model, then.bind(l))
	_close_look_editor()


# The imported model a look uses, or "".
func _model_file(l: Dictionary) -> String:
	if l.has("obj"):
		return str(l["obj"]).trim_prefix("model:") if Avatar.ObjectFigure.Models.is_import(l["obj"]) else ""
	return "" if l.has("flat") else str(l.get("model", ""))


# Closes the editor without saving: they look as before.
func _close_npc_edit() -> void:
	var ids := npc_edit
	npc_edit = []
	preview_pending = null
	look_editor.close()
	for id in ids:
		if not enemies.has(id):
			continue
		var en: Dictionary = enemies[id]
		(en["node"] as Avatar).stand = en.get("st", {})
		if str(en.get("lk", "")) != "" and enemy_looks.has(id):
			(en["node"] as Avatar).apply_look(enemy_looks[id]["look"])
		else:
			(en["node"] as Avatar).use_fixed_model(Avatar.model_for_enemy(en["kind"], en["model"]))
			en["lk"] = ""


# The GM's bottom line, "Names": off = no names on the map. Playing a character, they see what its player sees.
func _names_off() -> bool:
	return is_dm and not possessing and settings != null and not bool(settings.value("show_gm_names"))


# The status effects of whoever we play, and how fast they still walk with them.
func _my_effects(entry: Dictionary, table) -> void:
	hud.set_effects(StatusIcons.of(entry, table))
	my_pace = float(entry.get("mv", 1.0))
	my_easy = int(entry.get("eg", 0)) == 1


# Its name, for players only once the GM has shown it (Selection, World). Hit points stand
# above nobody: the GM finds them in Selection.
func _label_enemy(en: Dictionary) -> void:
	var label: Label3D = en["node"].label
	# Our target stands out by its label.
	var key = enemies.find_key(en)
	var mine: bool = _playing() and key != null and my_targets.has("e:" + str(key))
	# The dead have none, but for the one we aim at.
	var said := "" if bool(en.get("unknown", false)) or _names_off() or (en["dead"] and not mine) else str(en["name"])
	label.text = "> %s <" % said if mine else said
	label.modulate = Color(0.6, 0.6, 0.6) if en["dead"] else Color(1, 0.9, 0.2) if mine else Color(1, 0.75, 0.7)
	(en["node"] as Avatar).show_effects([] if en["dead"] else en.get("effects", []))


# Another player's character. As our target it has its own colour, so nobody hits a friend by mistake.
func _label_player(id: String) -> void:
	var label: Label3D = others[id]["node"].label
	var mine := _playing() and my_targets.has("p:" + id)
	label.text = "" if _names_off() or (str(others[id].get("down", "")) == "dead" and not mine) else ("> %s <" if mine else "%s") % str(others[id]["name"]) + ("\n(disconnected)" if bool(others[id].get("away", false)) else "") \
			+ ("\n(dead)" if str(others[id].get("down", "")) == "dead" else "\n(down)" if str(others[id].get("down", "")) != "" else "")
	label.modulate = Color(0.3, 0.9, 1.0) if mine else Color.WHITE
	(others[id]["node"] as Avatar).show_effects(others[id].get("effects", []))


# Enemies glide to where the rules bot says they are, then face their facing.
func _move_enemy(en: Dictionary, delta: float) -> void:
	var node: Node3D = en["node"]
	# Paths and targets are on the map (x, z); the height follows the ground.
	var keep_y := node.position.y
	node.position.y = 0.0
	var to: Vector3 = en["target"]
	var path: Array = en.get("path", [])
	if not path.is_empty() and not en["dead"]:
		# Walk the ordered path corner by corner, then on to the target.
		while not path.is_empty() and node.position.distance_to(path[0]) < 0.05:
			en["leg"] = Vector3(path[0].x, en["path_y"][0], path[0].z)
			path.pop_front()
			(en["path_y"] as Array).pop_front()
		if not path.is_empty():
			to = path[0]
	var offset := to - node.position
	var dist := offset.length()
	var speed := 0.0
	if dist > 0.01 and not en["dead"]:
		var step := minf(dist, (float(en.get("speed", ENEMY_SPEED)) if not path.is_empty() else ENEMY_SPEED) * delta)
		node.position += offset / dist * step
		speed = step / maxf(delta, 0.0001)
		# (A last little bit is no walk: it doesn't turn that way first.)
		var face := atan2(-offset.x, -offset.z) if dist > 0.15 or not path.is_empty() else float(en["rot"])
		node.rotation.y = lerp_angle(node.rotation.y, face, clampf(delta * 10.0, 0.0, 1.0))
	else:
		node.position = to if dist <= 0.01 or en["dead"] else node.position
		node.rotation.y = lerp_angle(node.rotation.y, float(en["rot"]), clampf(delta * 8.0, 0.0, 1.0))
	var at := Vector2(node.position.x, node.position.z)
	if not path.is_empty() and not en["dead"]:
		# On stairs and into raised houses: about as high as the way is here.
		var leg: Vector3 = en["leg"]
		var full := Vector2(leg.x - path[0].x, leg.z - path[0].z).length()
		var left := Vector2(at.x - path[0].x, at.y - path[0].z).length()
		var way_y := lerpf(float(en["path_y"][0]), leg.y, clampf(left / maxf(full, 0.01), 0.0, 1.0))
		var g := view.floor_under(at, maxf(keep_y, way_y))
		node.position.y = g if g >= keep_y else maxf(g, keep_y - FALL_SPEED * delta)
	else:
		node.position.y = _follow_ground(at, keep_y, delta)
	node.stand_on(view.footing)
	node.set_motion(speed, false, delta)


# Creatures that move by themselves: the rules bot asks a screen that shows the scene for
# their ways, from where they are now. Worked out a few milliseconds per picture.
func _answer_route(msg: Dictionary) -> void:
	var out: Array = []
	var pf := Pathfind.new(view)
	var here = view
	var list: Array = msg["list"] if msg.get("list") is Array else []
	if await pf.ready(get_tree(), list.any(func(a): return a.get("nd"))) and here == view:
		var began := Time.get_ticks_usec()
		for ask in list:
			var id := str(ask.get("id", ""))
			var from: Vector3
			if ask.has("userId"):
				from = Vector3(float(ask["from"][0]), float(ask["from"][2]), float(ask["from"][1]))  # a player's character
			elif not enemies.has(id) or enemies[id]["dead"]:
				out.append({"id": id, "dead": true})
				continue
			else:
				from = (enemies[id]["node"] as Node3D).position
			var way := Roam.answer(pf, view, from, ask, _creatures_near(pf, id, ask.has("follow"), str(ask.get("lead", ""))))
			way["id"] = id
			way["start"] = Pathfind.to_list([from])[0]
			way["points"] = Pathfind.to_list(way["points"])
			out.append(way)
			if Time.get_ticks_usec() - began > 4000:
				await get_tree().process_frame
				began = Time.get_ticks_usec()
	_send({"type": "route", "req": msg.get("req"), "list": out})


# Where the other living creatures stand or are going (Vector2 -> level). people: the players' characters too.
# lead: not the one who is followed: on this screen they are a little behind, often just where the follower will stop.
func _creatures_near(pf: Pathfind, but: String, people := false, lead := "") -> Dictionary:
	var out := {}
	for uid in others if people else {}:
		if "p:" + str(uid) != but and "p:" + str(uid) != lead:
			var q: Vector3 = others[uid]["node"].position
			out[Vector2(q.x, q.z)] = pf._level_at(q)
	for id in enemies:
		if id != but and "e:" + str(id) != lead and not enemies[id]["dead"]:
			var t: Vector3 = enemies[id]["target"]
			out[Vector2(t.x, t.z)] = pf._level_at(Vector3(t.x, float(enemies[id].get("elev", 0.0)), t.z))
	return out


# The bot asks whether characters are inside: only the clients know the roofs. One, or a whole list.
func _answer_place(msg: Dictionary) -> void:
	if msg.get("them") is Array:
		# How a script's character sees those it was started for, now.
		var me = _place_of(msg)
		if me == null:
			_send({"type": "place", "req": msg.get("req")})
			return
		var inside: bool = view.fx.weather.inside(me)
		_send({"type": "place", "req": msg.get("req"), "inside": inside, "self": {"a": view.fx.light_at(me), "in": [inside]},
			"light": msg["them"].map(func(w):
				var them = _place_of(w) if w is Dictionary else null
				return light_pair(me, them) if them != null else null)})
	elif msg.get("land") is Dictionary:
		_send({"type": "place", "req": msg.get("req"), "land": throwing.land(msg["land"])})
	elif msg.get("spots") is Array:
		# Where the rules bot wants to put somebody: `from` = beside whom (their walls count), else the
		# floor there, y = about how high.
		_send({"type": "place", "req": msg.get("req"), "spots": msg["spots"].map(func(w):
			var to := Vector2(float(w["x"]), float(w["z"]))
			var f = w.get("from")
			var at: Vector3 = view.spot_towards(Vector3(float(f[0]), float(f[2]), float(f[1])), to) if f is Array \
					else Vector3(to.x, view.floor_under(to, float(w["y"]), true), to.y)
			return [snappedf(at.x, 0.01), snappedf(at.z, 0.01), snappedf(at.y, 0.01)])})
	elif msg.get("list") is Array:
		_send({"type": "place", "req": msg.get("req"), "list": msg["list"].map(func(w): return _is_inside(w) if w is Dictionary else null)})
	else:
		_send({"type": "place", "req": msg.get("req"), "inside": _is_inside(msg)})


# who = {userId} or {id}; null = not known here.
func _is_inside(who: Dictionary):
	var where = _place_of(who)
	return view.fx.weather.inside(where) if where != null else null


# Where it stands on this screen, or null.
func _place_of(who: Dictionary):
	var uid := str(who.get("userId", ""))
	var node = _body_of({"userId": uid, "id": str(who.get("id", ""))})
	if (possessing and _is_me({"userId": uid, "id": str(who.get("id", ""))})) or (not is_dm and not possessing and uid == link.user_id):
		return token.position
	return (node as Node3D).position if node != null else null


# The height a body at y stands at next: up steps and ramps at once, down
# (off an edge) falling.
func _follow_ground(p: Vector2, y: float, delta: float) -> float:
	var g := view.floor_under(p, y)
	if g >= y:
		return g
	return maxf(g, y - FALL_SPEED * delta)


# ---------------- Attacks ----------------

# What a window's key does, and the Game menu for one that isn't open (settings.gd WINDOWS).
func _toggle_window(id: String) -> void:
	match id:
		"sheet":
			sheet.toggle()
			if sheet.is_open():
				_send({"type": "sheet-get"})  # always show it fresh
		"look": _open_look_editor()
		"macros": macro_editor.toggle()
		"roll_log": roll_log.toggle()
		"handouts": handouts.toggle()
		"animate": _open_acts()
		"cargo":
			if cargo_window.is_open():
				cargo_window.close()
			else:
				cargo_window.look(riding.cargo())
		"characters": char_creator.toggle()
		"help": panels.toggle_help()
		"hud": hud.editor.open()


# Clicked in the Game menu: one that is open already stays open.
func _open_window(id: String) -> void:
	var windows := {"sheet": sheet, "macros": macro_editor, "roll_log": roll_log, "handouts": handouts, "cargo": cargo_window, "characters": char_creator}
	if _why_not_open(id) == "" and not (windows.has(id) and windows[id].is_open()) and not (id == "help" and panels.help_open()):
		_toggle_window(id)


func _why_not_open(id: String) -> String:
	if id == "help":
		return ""
	if not joined or not _playing() or load_state != "":
		return "Once you are in the scene."
	if id == "animate" and death.active():
		return "Not while your character is down."
	if id == "cargo" and riding.cargo() == "":
		return "No cart or animal is beside you."
	return ""


# F2 (graphics quality) and F4 (back to the GM view). True if the event was one of them.
func _global_keys(event: InputEvent) -> bool:
	if event.is_action_pressed("quality"):
		_set_quality((view.fx.quality + 1) % 3, true)
		roll_label.text = "Graphics: " + ["low", "medium", "high"][view.fx.quality]
		return true
	if possessing and is_dm and event.is_action_pressed("return_gm"):
		_return_to_gm()
		return true
	return false


# Shift is held to run, not for another key or a click.
func running() -> bool:
	return joined and _playing() and Input.is_action_pressed("run") \
			and ["move_forward", "move_back", "strafe_left", "strafe_right"].any(func(a): return Input.is_action_pressed(a))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and InputActions.is_typing(self):
		return  # typing: no hotkeys
	var resets := event.is_action_pressed("reset_turn")  # (also while running: it has no other key)
	if running():
		event = InputActions.without(event, "run")
	if _global_keys(event):
		get_viewport().set_input_as_handled()
		return
	if not joined or not _playing():
		return
	if not look_editor.is_open() and _look_input(event):
		get_viewport().set_input_as_handled()
		return
	if look_editor.is_open():
		if event.is_action_pressed("look") or event.is_action_pressed("cancel"):
			_ask_leave_look()
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("sheet"):
			_look_to_sheet(sheet.tab)
			get_viewport().set_input_as_handled()
		return
	if throwing.input(event) or placing.input(event) or area.input(event) or pointer.input(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] \
			and in_reach.step(1 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if roll_prompt.handle_event(event):
			get_viewport().set_input_as_handled()
			return
		for id in ["look", "macros", "roll_log", "handouts"]:
			if event.is_action_pressed(id):
				_toggle_window(id)
				get_viewport().set_input_as_handled()
				return
		if event.is_action_pressed("cancel") and handouts.is_open():
			handouts.toggle()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and roll_log.is_open():
			roll_log.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and trade_window.is_open():
			trade_window.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and cargo_window.is_open():
			cargo_window.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and shop_window.is_open():
			shop_window.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and loot_window.is_open():
			loot_window.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and thing_window.is_open():
			thing_window.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and char_creator.is_open():
			char_creator.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and sheet_import.is_open():
			sheet_import.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and macro_editor.is_open():
			macro_editor.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("sheet"):
			_toggle_window("sheet")
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and sheet.is_open():
			sheet.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and hud.editor.is_open():
			hud.editor.close()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and pointer.cancel():
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel") and not my_targets.is_empty() and not death.active():
			_clear_targets()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("cancel"):
			settings.open_menu()  # nothing else to close: the Game menu (frees the mouse)
			get_viewport().set_input_as_handled()
			return
		if hud.hotbar.handle_event(event):
			get_viewport().set_input_as_handled()
			return
		for a in [["followers", ""], ["followers_go", "go"]]:
			if not is_dm and event.is_action_pressed(a[0], false, true):
				_order(a[1] if a[1] != "" else ("stay" if party.anyone_follows() else "follow"), {})
				get_viewport().set_input_as_handled()
				return
		for a in [["next_character", 1], ["previous_character", -1]]:
			if not is_dm and event.is_action_pressed(a[0], false, true):
				_go_into(party.next(a[1]))
				get_viewport().set_input_as_handled()
				return
		if event.is_action_pressed("cargo") and (cargo_window.is_open() or riding.cargo() != ""):
			_toggle_window("cargo")
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("animate"):
			_toggle_window("animate")
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("set_off") and _may_set_off():
			_send({"type": "travel-set", "on": true, "scene": load_name})
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("place", false, true):
			area.stop()
			placing.key()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("torch"):
			_toggle_torch()
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("use"):
			_use_nearby()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventKey and event.pressed and not event.echo and ((turn_active and my_turn) or _steering()):
		if turn_waiting:
			return
		if event.is_action_pressed("next_speed") and _speeds().size() > 1:
			var ids := _speeds().map(func(s): return str(s.get("id", "")))
			_send_path(true)
			_send({"type": "turn-speed", "id": ids[(ids.find(str(turn_msg.get("speed", ""))) + 1) % ids.size()]})
			get_viewport().set_input_as_handled()
			return
		if event.is_action_pressed("end_turn"):
			# Our last steps go first, so they count before the turn moves on.
			_send_path(true)
			turn_waiting = true
			_send({"type": "turn-end", "turnId": turn_id})
			get_viewport().set_input_as_handled()
			return
		if resets and my_turn:
			roll_label.text = "Resetting your turn ..."
			_send_path(true)
			turn_waiting = true
			_send({"type": "turn-reset"})
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT and not is_dm:
		if followers.command(_mouse_aim()):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		# With mouse-look on, aim with the centre of the screen.
		var at: Vector2 = get_viewport().get_visible_rect().size / 2.0 \
				if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else event.position
		var thing: Dictionary = thing_window.at(at)
		if thing.is_empty() or thing["t"] == "char":
			thing = {}
		var key := _char_at(at) if thing.is_empty() else ""
		if key != "":
			if possessing and possess_enemy and key.begins_with("p:"):
				# An enemy the GM plays attacks the player it clicks at once.
				my_targets = [key]
				_label_targets()
				_try_attack("")
			else:
				_pick_target(key, event.shift_pressed)
			thing_window.show_char(key)
			get_viewport().set_input_as_handled()
		elif not thing.is_empty():
			thing_window.show_thing(thing)
			get_viewport().set_input_as_handled()
		elif not my_targets.is_empty() and not event.shift_pressed and not roll_prompt.panel.visible and not death.active():
			# A click on nothing lets the target go. (Not while a roll is asked for: that was
			# a miss of its buttons; nor with Shift: that was a miss while adding one.)
			_clear_targets()
			thing_window.close()
			get_viewport().set_input_as_handled()
		elif not event.shift_pressed and not roll_prompt.panel.visible:
			thing_window.close()


# Where clicks go: the middle of the screen while looking around, else the mouse.
func _mouse_aim() -> Vector2:
	return get_viewport().get_visible_rect().size / 2.0 if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else get_viewport().get_mouse_position()


# ---------------- Animations of our own character ----------------

var acts_menu := PopupMenu.new()
var my_act := ""               # what it goes on with (talking, sitting ...) until we walk away or stop it
var my_act_at := Vector3.ZERO


# Q: everything a character can do for show (whole_moves.gd MOVES).
func _open_acts() -> void:
	acts_menu.clear()
	acts_menu.add_item("Stop")
	acts_menu.set_item_metadata(0, "")
	acts_menu.set_item_disabled(0, my_act == "")
	for part in [["Once", false], ["Until you walk, or stop it", true]]:
		acts_menu.add_separator(part[0])
		for id in Avatar.Moves.MOVES:
			if Avatar.Moves.MOVES[id].has("loop") == part[1]:
				acts_menu.add_item(str(Avatar.Moves.MOVES[id]["label"]))
				acts_menu.set_item_metadata(-1, id)
	acts_menu.reset_size()
	acts_menu.popup(Rect2i(Vector2i((get_viewport().get_visible_rect().size - Vector2(acts_menu.size)) / 2.0), Vector2i.ZERO))


# Everybody sees it. One that goes on ends when it is chosen again ("" = stop).
func _act_mine(id: String) -> void:
	if not joined or not _playing() or death.active():
		return
	var goes_on: bool = Avatar.Moves.MOVES.has(id) and Avatar.Moves.MOVES[id].has("loop")
	if goes_on and id == my_act:
		id = ""
	my_act = id if goes_on else "" if id == "" else my_act
	my_act_at = token.position
	_send({"type": "my-act", "act": id})


# L or the Torch button: the rules bot takes our torch in the hand, or puts it away; what is held gives light.
func _toggle_torch() -> void:
	if not joined or not _playing() or Time.get_ticks_msec() - _last_torch_ms < 500:
		return
	_last_torch_ms = Time.get_ticks_msec()
	_send({"type": "torch"})


# The character with this name (lower case), for lights and sounds that follow it, or null.
func _find_character(n: String) -> Node3D:
	if _playing() and token_label.text.to_lower() == n:
		return token
	for list in [others, enemies]:
		for id in list:
			if str(list[id].get("name", "")).to_lower() == n:
				return list[id]["node"]
	return null


# E: closes the window E opened, else uses what is in reach (in_reach.gd).
func _use_nearby() -> void:
	if loot_window.is_open():
		loot_window.close()
		return
	if shop_window.is_open():
		shop_window.close()
		return
	if cargo_window.is_open():
		cargo_window.close()
		return
	if trade_window.is_open():
		return
	in_reach.use()


func _use_place() -> void:
	if Time.get_ticks_msec() - _last_use_ms > 700:
		_last_use_ms = Time.get_ticks_msec()
		_send({"type": "use"})


# The creature within reach that we look at and that sells what it carries, by its id, or "".
func _shop_near() -> String:
	var all := _shops_near()
	return all[0] if not all.is_empty() else ""


# ... all of them, the one we look at straightest first.
func _shops_near() -> Array:
	if death.active():
		return []
	var list: Array = []
	for id in enemies:
		var en: Dictionary = enemies[id]
		if en["dead"] or int(en["entry"].get("sh", 0)) != 1 or (possessing and id == possess_id):
			continue
		var to: Vector3 = (en["node"] as Node3D).position - token.position
		var off := absf(angle_difference(token.rotation.y, atan2(-to.x, -to.z)))
		if Vector2(to.x, to.z).length() <= SHOP_REACH and absf(to.y) <= 1.0 and off <= BODY_AIM * 1.5 and not view.blocks_line(token.position, token.position + to):
			list.append([off, str(id)])
	list.sort()
	return list.map(func(e): return e[1])


# Who within reach that we look at trades with us, as a target key, or "": a player's character, played or not,
# or a creature that is neutral or friendly (somebody has to answer for it: whoever plays it, or the GM).
func _trade_near() -> String:
	var all := _trades_near()
	return all[0] if not all.is_empty() else ""


# ... all of them, the one we look at straightest first.
func _trades_near() -> Array:
	if death.active():
		return []
	var folk := {}
	for id in others:
		if str(others[id].get("down", "")) == "" and not (possessing and id == possess_owner):
			folk["p:" + str(id)] = others[id]["node"]
	for id in enemies:
		if not enemies[id]["dead"] and int(enemies[id]["entry"].get("tr", 0)) == 1 and not (possessing and id == possess_id):
			folk["e:" + str(id)] = enemies[id]["node"]
	var list: Array = []
	for key in folk:
		var to: Vector3 = (folk[key] as Node3D).position - token.position
		var off := absf(angle_difference(token.rotation.y, atan2(-to.x, -to.z)))
		if Vector2(to.x, to.z).length() > BODY_REACH or absf(to.y) > 1.0 or off > BODY_AIM or view.blocks_line(token.position, token.position + to):
			continue
		list.append([off, key])
	list.sort()
	return list.map(func(e): return e[1])


# The dead or down one within reach that E searches, as a target key, or "". Bodies stay for good, so they
# don't stand in the way: with something else to use here, it is only one we look at (aimed).
func _body_near(aimed: bool) -> String:
	var all := _bodies_near(aimed)
	return all[0] if not all.is_empty() else ""


# ... all of them, the nearest first.
func _bodies_near(aimed: bool) -> Array:
	if death.active():
		return []
	var found: Array = []
	for list in [enemies, others]:
		for id in list:
			var o: Dictionary = list[id]
			if list == enemies:
				if not o["dead"] or (possessing and id == possess_id):
					continue
			elif str(o.get("down", "")) == "" or (possessing and id == possess_owner):
				continue
			var to: Vector3 = (o["node"] as Node3D).position - token.position
			var d := Vector2(to.x, to.z).length()
			if d >= BODY_REACH or absf(to.y) > 1.0:
				continue
			if aimed and d > 0.3 and absf(angle_difference(token.rotation.y, atan2(-to.x, -to.z))) > BODY_AIM:
				continue
			if view.blocks_line(token.position, token.position + to):
				continue
			found.append([d, ("e:" if list == enemies else "p:") + str(id)])
	found.sort()
	return found.map(func(e): return e[1])


# An entry of the message "loot", {} = not one.
static func _laid_entry(l) -> Dictionary:
	if not l is Dictionary:
		return {}
	var num := func(k): return l.get(k) is float or l.get(k) is int
	if not num.call("x") or not num.call("z") or (l.has("y") and not num.call("y")):
		return {}
	var c = l.get("count", 1)
	var out := {"id": str(l.get("id", "")), "name": str(l.get("name", "Item")), "count": maxi(int(c), 1) if (c is int or c is float) else 1,
			"x": float(l["x"]), "z": float(l["z"]), "y": float(l.get("y", 0.0)), "look": str(l.get("look", "chest"))}
	for k in ["h", "s", "lit"]:
		if num.call(k):
			out[k] = float(l[k])
	for k in ["own", "money"]:
		if l.has(k):
			out[k] = 1
	if l.get("act") is String:
		out["act"] = l["act"]
	if l.get("r") is Array and l["r"].size() == 3 and l["r"].all(func(n): return n is float or n is int):
		out["r"] = l["r"]
	var lt = l.get("lt")
	if lt is Array and lt.size() == 3 and (lt[0] is float or lt[0] is int) and (lt[1] is float or lt[1] is int):
		out["lt"] = lt
	for k in ["m", "by", "who"]:
		if l.get(k) is String:
			out[k] = l[k]
	return out


# Not while somebody else has the turn.
func _may_act_now() -> bool:
	return not (turn_active and not my_turn)


# ... all of them, the nearest first.
func _loots_near() -> Array:
	var list: Array = []
	var p := Vector2(token.position.x, token.position.z)
	for i in loot.size():
		var l = loot[i]
		if not (l is Dictionary):
			continue
		var d := Vector2(float(l.get("x", 0.0)), float(l.get("z", 0.0))).distance_to(p)
		if d < 1.6 and absf(view.laid_y(l) - token.position.y) <= 1.0:  # (the height last: it takes work)
			list.append([d, i])
	list.sort()
	return list.map(func(e): return e[1])


# The hint of the USES trigger on the square the player stands on, or "".
func _use_spot_here() -> String:
	for s in use_spots.get("%d,%d" % [roundi(token.position.x), roundi(token.position.z)], []):
		if s[1] == null or absf(s[1] - token.position.y) < 1.2:  # (bot.js ZONE_NEAR)
			return s[0]
	return ""


func _update_use_hint() -> void:
	var text := ""
	if not (joined and _playing() and hud.visible):
		in_reach.hint(false)
	else:
		text = in_reach.hint(not (loot_window.is_open() or shop_window.is_open() or cargo_window.is_open() or trade_window.is_open()))
		if riding.cargo() != "" and not cargo_window.is_open() and text.length() < 90:
			text += ("     " if text != "" else "") + InputActions.key_text("cargo") + ": what it carries"
		var order: String = followers.hint(_mouse_aim())
		if order != "" and text.length() < 90:
			text += ("     " if text != "" else "") + order
		if in_reach.own_seen and text.length() < 90:
			text += ("     " if text != "" else "") + InputActions.key_text("place") + ": move it"
		if _may_set_off() and text.length() < 90:
			text += ("     " if text != "" else "") + InputActions.key_text("set_off") + ": set off along the road"
		if text == "":
			text = graves.text_near(token.position)
	hud.set_hint(throwing.hint() if throwing.busy() else placing.hint() if placing.busy() else area.hint() if area.active() else pointer.hint() if pointer.measuring else text)


# The character under the mouse as a target key ("p:<user id>" or "e:<enemy id>"), or "".
# First whoever is right there, standing or lying; else each is an upright box on screen, from its feet to the
# top of its head, so that a click just beside a thin one counts too.
func _char_at(screen: Vector2) -> String:
	var hit: String = thing_window.char_at(screen)
	if hit != "":
		return hit
	var best := ""
	var best_depth := INF
	var all := {}
	for id in enemies:
		if not (possessing and id == possess_id):  # the enemy we play
			all["e:" + id] = enemies[id]["node"]
	for id in others:
		if not (possessing and id == possess_owner):
			all["p:" + id] = others[id]["node"]
	for key in all:
		var feet: Vector3 = (all[key] as Node3D).position
		if (all[key] as Avatar).is_object():
			var depth_o := camera.global_position.distance_to(feet)
			if depth_o < best_depth and _on_box(all[key], screen):
				best_depth = depth_o
				best = key
			continue
		var pic = (all[key] as Avatar).model
		pic = pic if pic is Avatar.Flat else null
		var head := feet + Vector3(0, 1.0 if pic == null else Avatar.Flat.TOP * pic.global_basis.get_scale().y, 0)
		if camera.is_position_behind(feet) or camera.is_position_behind(head):
			continue
		var a := camera.unproject_position(feet)
		var b := camera.unproject_position(head)
		var half_w := absf(a.y - b.y) * (0.35 if pic == null else maxf(0.35, pic.aspect / 2.0))
		if screen.y > a.y or screen.y < b.y or absf(screen.x - a.x) > half_w:
			continue
		var depth := camera.global_position.distance_to(feet)
		if depth < best_depth:
			best_depth = depth
			best = key
	return best


# Whether this point of the screen is on a character that looks like an object.
func _on_box(a: Avatar, screen: Vector2) -> bool:
	var into := a.pivot.global_transform.affine_inverse()
	var from := into * camera.project_ray_origin(screen)
	var way := (into.basis * camera.project_ray_normal(screen)).normalized()
	var box := a.body_box()
	# A little around it counts too: 6 pixels.
	box = box.grow(6.0 * from.distance_to(box.get_center()) * 2.0 * tan(deg_to_rad(camera.fov) / 2.0) / get_viewport().get_visible_rect().size.y)
	return box.has_point(from) or box.intersects_ray(from, way) != null


# A target key as the rules bot takes it.
static func target_of(key: String) -> Dictionary:
	return {"userId": key.substr(2)} if key.begins_with("p:") else {"id": key.substr(2)}


# The record of a target key in `others` or `enemies`, or null when it is gone.
func _target_entry(key: String):
	return (others if key.begins_with("p:") else enemies).get(key.substr(2))


# A click on a character makes it our only target; a second click lets it go.
# With Shift it is added to (or taken from) the others, for what works on several.
func _pick_target(key: String, add: bool) -> void:
	var had := my_targets.has(key)
	if add:
		if had:
			my_targets.erase(key)
		else:
			my_targets.append(key)
	else:
		my_targets = [] if had and my_targets.size() == 1 else [key]
	_label_targets()
	var names := _target_names()
	roll_label.text = "No target." if names == "" else "Target: " + names
	followers.on_picked()


# Esc or a click on nothing: no target any more. What is already under way (an attack, a roll) goes on.
func _clear_targets() -> void:
	my_targets.clear()
	_label_targets()
	reach_left = 0.0  # the distance under the crosshair goes at once
	roll_label.text = "No target."


# A target that left the scene is no target any more.
func _drop_gone_targets() -> void:
	my_targets = my_targets.filter(func(k): return _target_entry(k) != null)


func _label_targets() -> void:
	for en in enemies.values():
		_label_enemy(en)
	for id in others:
		_label_player(id)


func _target_names() -> String:
	var names := []
	for key in my_targets:
		var e = _target_entry(key)
		if e != null:
			names.append(str(e["name"]))
	return ", ".join(PackedStringArray(names))


# A weapon's Attack button on the sheet or the hotbar, on our (first) target.
# item_id "" = fists, or the attack of the enemy the GM plays.
func _try_attack(item_id: String) -> void:
	if not can_attack:
		roll_label.text = "There are no attack rules for this game system."
		return
	var all := _area_of("attack:" + item_id)
	my_targets = my_targets.filter(func(k): return _target_entry(k) != null)
	if my_targets.is_empty() and all.is_empty():
		roll_label.text = "Click a character first: that is your target."
		return
	var key: String = my_targets[0] if all.is_empty() else ""
	if turn_active and not my_turn:
		roll_label.text = "Wait for your turn."
		return
	if turn_active and turn_counts.any(func(c): return str(c.get("id", "")) == "attacks" and int(c.get("left", 0)) < 1):
		roll_label.text = "No attacks left this turn. %s ends your turn." % InputActions.key_text("end_turn")
		return
	if attack_wait > 0.0:
		return
	if not all.is_empty():
		_aim_area(all, func(at: Dictionary, who: Array):
			attack_wait = 5.0
			_send({"type": "attack", "itemId": item_id}.merged(_on_everyone(at, who))))
		return
	var entry: Dictionary = _target_entry(key)
	var me := token.position
	var them: Vector3 = (entry["node"] as Node3D).position
	attack_wait = 5.0  # until the result arrives (or an error)
	roll_label.text = "Attacking %s ..." % entry["name"]
	var msg := {"type": "attack", "itemId": item_id, "light": light_pair(me, them)}
	msg["targetUserId" if key.begins_with("p:") else "targetId"] = key.substr(2)
	_send(msg)


# The area something of ours works on, by its ability id ("attack:<item>", "use:<item>"), or {}.
func _area_of(ability: String) -> Dictionary:
	if ability == "attack:" and possessing and possess_enemy:
		# A creature's attack: the weapon it holds, else its own.
		var held: Array = sheet.data.get("weapons", []).filter(func(i): return bool(i.get("equipped", false)))
		ability += "#0" if held.is_empty() else str(held[0].get("id", ""))
	var all = sheet.data.get("areas")
	var a = all.get(ability) if all is Dictionary else null
	return a if a is Dictionary else {}


# Lets us aim it; use(area, keys of everybody in it) once we have clicked.
func _aim_area(a: Dictionary, use: Callable) -> void:
	sheet.close()
	var shape := a.duplicate()
	shape.erase("name")
	shape.erase("range")
	area.start({"area": shape, "range": a.get("range"), "name": str(a.get("name", "")), "use": use, "me": _my_key(), "from": func(): return token.position,
		"ok": func(): return _playing() and not death.active() and not look_editor.is_open() and not (turn_active and not my_turn)})


func _my_key() -> String:
	return "p:" + link.user_id if not possessing else "e:" + possess_id if possess_enemy else "p:" + possess_owner


# The character itself, whoever plays it: drafts and texts belong to it.
func _whose() -> String:
	return my_char if my_char != "" else _my_key()


# What the rules bot gets of an area: the shape, who is in it, and the light on each.
func _on_everyone(at: Dictionary, who: Array) -> Dictionary:
	who = who.filter(func(k): return k == _my_key() or _target_entry(k) != null)
	return {"area": at, "targets": who.map(target_of), "inside": view.fx.weather.inside(token.position),
		"light": who.map(func(k): return light_pair(token.position, token.position if k == _my_key() else (_target_entry(k)["node"] as Node3D).position))}


# Somebody used something on an area. What it does to each comes after that, on its own.
func _on_area(msg: Dictionary) -> void:
	area.show_used(msg)
	var by: Dictionary = msg["by"] if msg.get("by") is Dictionary else {}
	if _is_me(by):
		attack_wait = minf(attack_wait, ATTACK_COOLDOWN)
	_act(_body_of(by), _is_me(by), "1H_Ranged_Shoot")


# Light where the attacker and target stand (0 dark, 1 dim, 2 bright) and whether
# a wall (los) or darkness (dark) is between them; the rules bot adds Foundry vision and its light rules.
func light_pair(a: Vector3, b: Vector3) -> Dictionary:
	return {"a": view.fx.light_at(a), "b": view.fx.light_at(b),
		"los": not view.blocks_line(a, b), "dark": view.fx.dark_between(a, b), "dist": snappedf(a.distance_to(b), 0.01),
		"in": [view.fx.weather.inside(a), view.fx.weather.inside(b)]}


# A side of an attack ({userId, id, name}): is it the character this screen plays?
func _is_me(side: Dictionary) -> bool:
	if possessing:
		return str(side.get("id", "")) == possess_id if possess_enemy else str(side.get("userId", "")) == possess_owner
	return not is_dm and str(side.get("userId", "")) == link.user_id and link.user_id != ""


# Its body in the scene, or null (our own one in first person has none there).
func _body_of(side: Dictionary) -> Avatar:
	if str(side.get("userId", "")) != "":
		return others[side["userId"]]["node"] if others.has(side["userId"]) else null
	var en = enemies.get(str(side.get("id", "")))
	return en["node"] if en is Dictionary else null


# An attack is decided, whoever attacked whom: swing or shoot, then the target reacts.
func _on_attack_result(msg: Dictionary) -> void:
	if is_dm:
		dm.on_message(msg)
	var a: Dictionary = msg["attacker"] if msg.get("attacker") is Dictionary else {}
	var t: Dictionary = msg["target"] if msg.get("target") is Dictionary else {}
	var i_attack := _is_me(a)
	var i_am_hit := _is_me(t)
	var a_node := _body_of(a)
	var t_node := _body_of(t)
	var hit := bool(msg.get("hit", false))
	var dead := bool(msg.get("dead", false))
	var damage := int(msg.get("damage", 0))
	var ranged := bool(msg.get("ranged", false))
	var swing := "1H_Ranged_Shoot" if ranged else "1H_Melee_Attack_Chop"
	if str(msg.get("act", "")) != "":
		swing = str(msg["act"])  # it bites, say (whole_moves.gd MOVES)
	var outcome := str(msg.get("outcome", "Hit" if hit else "Miss"))  # the game system's own words
	var numbers := ""  # a hidden roll comes without them
	if msg.get("total") != null and msg.get("dr") != null:
		numbers = ": %d vs DR %d" % [int(msg["total"]), int(msg["dr"])]
	if hit:
		outcome += "\n%d damage" % damage
	if i_attack:
		attack_wait = ATTACK_COOLDOWN
		roll_label.text = "Attack %s%s%s\n%s%s" % [t.get("name", "?"),
			" with " + str(msg["weapon"]) if str(msg.get("weapon", "")) != "" else "", numbers, outcome, ("\n%s is dead!" % t.get("name", "")) if dead else ""]
	elif i_am_hit:
		roll_label.text = "%s attacks you%s\n%s%s" % [a.get("name", "?"), numbers, outcome, " (HP %d)" % int(msg.get("hp", 0)) if hit else ""]
	var from = token.position if i_attack else a_node.position if a_node != null else null
	var to = token.position if i_am_hit else t_node.position if t_node != null else null
	var windup := 0.3            # time for the attack animation to swing or shoot
	var launch = null            # where a projectile starts
	# Whoever stands in the scene faces the other one.
	if from is Vector3 and to is Vector3 and from.distance_to(to) > 0.01:
		var d: Vector3 = to - from
		for pair in [[a, d], [t, -d]]:
			var en = enemies.get(str(pair[0].get("id", "")))
			if en is Dictionary:
				en["rot"] = atan2(-pair[1].x, -pair[1].z)
		if not i_attack and str(a.get("userId", "")) != "":
			a_node.rotation.y = atan2(-d.x, -d.z)
		launch = from + Vector3(0, 0.6, 0) + Vector3(d.x, 0, d.z).normalized() * 0.25
	if i_attack:
		# First person: from just below and right of our eyes.
		launch = camera.global_position + camera.global_transform.basis * Vector3(-0.15 if my_body.strikes_left(str(msg.get("hand", ""))) else 0.15, -0.2, -0.3)
		windup = 0.05
	if bool(msg.get("area", false)):
		windup = 0.05  # (they have thrown it already, once for all: _on_area)
		ranged = false
	else:
		_act(a_node, i_attack, swing, str(msg.get("hand", "")))
	# The new HP counts at once; the target reacts when the blow lands.
	var hurt_en = enemies.get(str(t.get("id", "")))
	if hurt_en is Dictionary:
		hurt_en["hp"] = int(msg.get("hp", hurt_en["hp"]))
		hurt_en["dead"] = dead
		_label_enemy(hurt_en)
		hurt_en["pending"] = int(hurt_en.get("pending", 0)) + 1
	var react := func():
		if hurt_en is Dictionary:
			hurt_en["pending"] = maxi(int(hurt_en.get("pending", 0)) - 1, 0)
		var at = token.position if i_am_hit else to
		if is_instance_valid(t_node):
			at = t_node.position
		if not at is Vector3:
			return
		if hurt_en is Dictionary and dead:
			if is_instance_valid(t_node):
				t_node.set_dead(true, false)
		else:
			_act(t_node, i_am_hit, "Hit_A" if hit and damage > 0 else "Block")
		Effects.burst(self, at + Vector3(0, 0.55, 0), "blood" if hit and damage > 0 else "dust")
		if i_am_hit:
			return
		var text := "Miss" if str(t.get("userId", "")) == "" else "Defended"
		if hit:
			text = ("CRIT -%d" if bool(msg.get("crit", false)) else "-%d") % damage
		_float_text(at + Vector3(0, 1.4, 0), text,
			Color(1, 0.3, 0.25) if hit and damage > 0 else Color(0.85, 0.85, 0.85))
	await get_tree().create_timer(windup).timeout
	if ranged and launch is Vector3 and to is Vector3:
		Effects.shoot(self, launch, to + Vector3(0, 0.55, 0),
			Effects.projectile_for(str(msg.get("weapon", ""))), hit, react)
	else:
		react.call()


# An ability hurt or healed somebody, one or many.
func _on_hp_changed(msg: Dictionary) -> void:
	if is_dm:
		dm.on_message(msg)
	for c in msg.get("list", []):
		if not c is Dictionary:
			continue
		var me := _is_me(c)
		var node := _body_of(c)
		var amount := int(c.get("amount", 0))
		var en = enemies.get(str(c.get("id", "")))
		if en is Dictionary:
			en["hp"] = int(c.get("hp", 0))
			en["dead"] = bool(c.get("dead", false))
			_label_enemy(en)
		if amount < 0 and en is Dictionary and en["dead"]:
			node.set_dead(true, false)
		elif amount < 0:
			_act(node, me, "Hit_A")
		if node != null or me:
			var at: Vector3 = token.position if me else node.position
			Effects.burst(self, at + Vector3(0, 0.55, 0), "blood" if amount < 0 else "sparkles")
			if not me:
				_float_text(at + Vector3(0, 1.4, 0), "%+d" % amount, Color(1, 0.3, 0.25) if amount < 0 else Color(0.4, 1, 0.4))


# A one-off animation of somebody. A GM who plays them sees it through their body in
# the scene (_update_body copies it); a player's own body has no other.
func _act(node, mine: bool, anim: String, hand := "") -> void:
	if is_instance_valid(node):
		node.play_action(anim, 0.0, hand)
	elif mine:
		_play_mine(anim, hand)


# Somebody talks, waves, dances ... (whole_moves.gd MOVES), told by the GM or a script; "" = stops.
func _on_act(msg: Dictionary) -> void:
	for w in msg.get("who", []):
		if not w is Dictionary:
			continue
		var node := _body_of(w)
		var bodies: Array = [] if node == null else [node]
		if _is_me(w):
			bodies += [my_body, my_shadow]
		for a in bodies:
			if str(msg.get("act", "")) == "":
				a.stop_action()
			else:
				a.play_action(str(msg["act"]), float(msg.get("s", 0.0)))
		if node != null and _is_me(w):
			my_acts = node.acts  # ours has done it already (_update_body)


# A number that rises and fades above a character.
# ---------------- Character looks ----------------

# A look arrived from the rules bot (null = that player hasn't made one): {userId, look, art}.
func _set_look(msg: Dictionary) -> void:
	var id := str(msg.get("userId", ""))
	if id == "":
		return
	arts[id] = str(msg.get("art", ""))
	var l: Dictionary = _with_art(msg["look"], arts[id]) if msg.get("look") is Dictionary else {}
	looks[id] = l
	if is_dm:
		assets.push(assets.look_files(l))  # players without the library download its files
	if others.has(id):
		var node: Avatar = others[id]["node"]
		node.apply_look(l if not l.is_empty() else Avatar.default_look(str(others[id]["name"])))
	if id == link.user_id:
		my_look = l
		if look_saving:
			look_saving = false
			_close_look_editor()
			roll_label.text = "Look saved: everyone sees it now."


func _open_look_editor() -> void:
	if look_editor.is_open():
		return
	sheet.close()
	var l: Dictionary = my_look if not my_look.is_empty() else Avatar.default_look(token_label.text)
	var who: String = link.user_id
	if possessing:
		who = possess_id if possess_enemy else possess_owner
		# Play as: the character we play, as everyone sees it.
		var src: Avatar = null
		if possess_enemy and enemies.has(possess_id):
			src = enemies[possess_id]["node"]
		elif not possess_enemy and others.has(possess_owner):
			src = others[possess_owner]["node"]
		l = _npc_look(possess_id) if possess_enemy and enemies.has(possess_id) \
				else src.last_look if src != null and src.last_look is Dictionary else Avatar.default_look(token_label.text)
	look_editor.open(l, str(arts.get(who, "")), false, _of_kind(enemies[who]) if possessing and possess_enemy and enemies.has(who) else {}, sheet.tab_names())
	look_editor.set_lively(not possessing or my_source() == null or my_source().lively)
	if possessing and possess_enemy:
		_send({"type": "enemy-looks-get", "ids": [who]})  # brings its avatar
	if not riding.mine().is_empty():
		look_editor.show_seat(riding.own_seat(riding.mine()["en"], riding.my_key()))
	hud.visible = false  # (it comes back after)
	if preview != null:
		preview.queue_free()  # never two previews: an old one would stay in the world
	preview = Avatar.new()
	add_child(preview)
	preview.setup_look(l, "")
	preview.lively = not possessing or my_source() == null or my_source().lively
	look_editor.show_eyes(preview.model)
	preview.position = token.position
	preview_pending = null
	var look_draft: Dictionary = look_drafts.get(_whose(), {})
	if not look_draft.is_empty():
		look_editor.go_on(look_draft)
		if look_draft.get("seat") != null and not riding.mine().is_empty():
			riding.trial = look_draft["seat"]
			look_editor.show_seat(riding.trial)
	_update_preview(0.0)


# Something else closes the Look tab (another character is played): what was changed waits there.
func _leave_look() -> void:
	if not look_saving:
		var look_draft: Dictionary = look_editor.draft()
		if riding.trial != null:
			look_draft = {"look": look_editor.look.duplicate(true), "touched": look_editor.touched.duplicate()}
			look_draft["seat"] = riding.trial
		if look_draft.is_empty():
			look_drafts.erase(_whose())
		else:
			look_drafts[_whose()] = look_draft
	_close_look_editor()


# The player or GM closes the editor: what isn't saved is saved or lost, as they say. then: what comes after.
func _ask_leave_look(then := Callable()) -> void:
	if look_saving:
		return  # (it closes when it is saved)
	var go := func(yes: bool):
		if not look_editor.is_open():
			return
		if yes:
			look_next = then
			if not look_editor.save():
				look_next = Callable()
		else:
			look_editor.cancelled.emit()
			if then.is_valid():
				then.call()
	if look_editor.draft().is_empty() and riding.trial == null:
		go.call(false)
	else:
		look_editor.ask(go)


func _look_to_sheet(id: String) -> void:
	_ask_leave_look(_show_sheet.bind(id))


func _show_sheet(id: String) -> void:
	sheet.show_tab(id)
	if not sheet.is_open():
		sheet.toggle()
	_send({"type": "sheet-get"})


func _close_look_editor() -> void:
	look_editor.close()
	riding.trial = null
	look_saving = false
	if look_next.is_valid():
		look_next.call_deferred()
		look_next = Callable()
	if look_then.is_valid():
		look_then = Callable()
		dm.looks_window.back()
	sheet.tabs.mark("look", look_drafts.has(_whose()))
	if joined and _playing():
		hud.visible = true
	if preview != null:
		preview.queue_free()
		preview = null
	look_camera.stop()
	if not is_dm or possessing:
		_update_camera()


# The character being dressed stands where we stand (look_camera.gd looks at it).
func _update_preview(delta: float) -> void:
	if preview == null:
		return
	preview_timer -= delta
	if preview_pending != null and preview_timer <= 0.0:
		preview.apply_look(preview_pending)
		look_editor.show_eyes(preview.model)
		preview_pending = null
		preview_timer = 0.12
	if not look_then.is_valid():
		preview.position = token.position
		if _travels() and riding.mine().is_empty():
			# It walks along with the party, facing the way the others see it walk.
			preview.rotation.y = lerp_angle(preview.rotation.y, _path_point()[2], minf(8.0 * delta, 1.0))
			preview.set_motion(view.road.trip["v"], false, delta)
			return
	preview.set_motion(0.0, false, delta)


# A trigger's EFFECT: a scene effect (fire, smoke, ...) for some seconds, or a
# one-off burst (blood, dust).
func _trigger_effect(msg: Dictionary) -> void:
	var kind := str(msg.get("kind", ""))
	var pos := Vector3(float(msg.get("x", 0.0)), 0, float(msg.get("z", 0.0)))
	if kind == "blood" or kind == "dust":
		Effects.burst(self, pos + Vector3(0, 0.9, 0), kind)
	elif Effects.SCENE_EFFECTS.has(kind):
		var n := Effects.make_scene_effect(kind)
		n.position = pos
		add_child(n)
		get_tree().create_timer(maxf(float(msg.get("seconds", 5.0)), 0.05)).timeout.connect(n.queue_free)


func _float_text(pos: Vector3, text: String, color: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.modulate = color
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.font_size = 64
	l.outline_size = 12
	l.position = pos
	add_child(l)
	var tw := l.create_tween()
	tw.set_parallel(true)
	tw.tween_property(l, "position:y", pos.y + 0.8, 1.2)
	tw.tween_property(l, "modulate:a", 0.0, 1.2).set_delay(0.4)
	tw.chain().tween_callback(l.queue_free)


# ---------------- Turn-based mode ----------------

func _roll(ability: String) -> void:
	if turn_active and not my_turn:
		roll_label.text = "Wait for your turn."
		return
	_send({"type": "roll", "ability": ability, "light": {"a": view.fx.light_at(token.position), "in": [view.fx.weather.inside(token.position)]}})


func _on_turn_state(msg: Dictionary) -> void:
	turn_msg = msg
	var cur = msg.get("current", {})
	if not cur is Dictionary:
		cur = {}
	# Those whose turns wait while somebody acts in between; they and that one may stand outside the order.
	var held: Array = (msg["waiting"] if msg.get("waiting") is Array else []).filter(func(o): return o is Dictionary)
	turn_active = bool(msg.get("active", false)) and msg.get("order") is Array and (msg["order"] + held + [cur]).any(func(o): return o is Dictionary and _is_us(o))
	var was_ours := turn_walker
	my_turn = turn_active and _is_us(cur)
	turn_walker = my_turn or _steering()
	var new_id := int(msg.get("turnId", -1))
	if turn_walker and (new_id != turn_id or not was_ours):
		turn_used = float(msg.get("used", 0.0))  # a fresh turn, or one that another played so far
		turn_walked = turn_used
		ground_factor = 0.0
	if new_id != turn_id or not turn_active:
		turn_waiting = false
	turn_id = new_id
	turn_allowance = float(msg.get("allowance", 0.0))
	turn_counts = msg["counts"].filter(func(c): return c is Dictionary) if my_turn and msg.get("counts") is Array else []
	if is_dm:
		dm.on_message(msg)
	# With several characters it says which of ours is meant.
	var several: bool = party.entries.size() > 1
	var on := bool(msg.get("active", false))
	var ours: Dictionary = party.find(cur) if on and not is_dm else {}
	party.set_turn(cur if on else {})
	if on:
		_turn_text = "Initiative is being rolled" if bool(msg.get("rolling", false)) else ("YOUR TURN" + (": " + token_label.text if several else "")) if my_turn else \
			"YOUR %s'S TURN: %s plays them" % [str(ours.get("name", "?")).to_upper(), InputActions.key_text("next_character")] if not ours.is_empty() else "%s's turn%s" % [str(cur.get("name", "?")), " (disconnected)" if bool(cur.get("away", false)) else ""]
		_turn_text = "Round %d   %s" % [int(msg.get("round", 1)), _turn_text]
		if not held.is_empty():
			var names := held.filter(func(o): return str(o.get("name", "")) != "").map(func(o): return "you" if _is_us(o) else str(o["name"]))
			if names.has("you"):
				_turn_text += "\nYour turn waits. It goes on after this."
			elif not names.is_empty():
				_turn_text += "\nAfter this: %s again." % names[-1]
		if _steering():
			_turn_text += ": you steer it"
		elif not turn_active:
			_turn_text += "\n%s not in this fight." % (token_label.text + " is" if several else "You are")
	var order := []
	if on and msg.get("order") is Array:
		var key_of := func(o: Dictionary): return str(o.get("userId", "")) + "|" + str(o.get("id", "")) + "|" + str(o.get("entry", ""))  # (one can have several turns)
		var place := str(cur.get("entry", ""))
		for o in msg["order"]:
			if o is Dictionary:
				order.append({"name": str(o.get("name", "?")), "now": not cur.is_empty() and key_of.call(o if place != "" else o.merged({"entry": ""}, true)) == key_of.call(cur),
					"mine": _is_us(o) or (not is_dm and not party.find(o).is_empty())})
	hud.set_turn_order(order)
	_update_turn_label()


var _turn_text := ""


# How much of the movement is really used up, when the rules bot counts something else than this screen.
func _on_turn_moved(msg: Dictionary) -> void:
	if int(msg.get("turnId", -1)) != turn_id:
		return
	if is_dm:
		dm.on_message(msg)
	if msg.has("raw") and turn_walker:
		turn_used = float(msg.get("used", 0.0)) + maxf(turn_walked - float(msg["raw"]), 0.0)
		ground_factor = float(msg.get("f", 0.0))


# The mount or vehicle we drive if it has its own turn in the fight that is on, else "": then it goes on that turn, not on ours.
func _own_mount() -> String:
	if not bool(turn_msg.get("active", false)) or not turn_msg.get("order") is Array:
		return ""
	var m: Dictionary = riding.mine()
	if m.is_empty() or str(m["v"].get("d", "")) != riding.my_key() or int(m["en"]["entry"].get("ot", 0)) == 0:
		return ""
	var there: Array = turn_msg["order"] + (turn_msg["waiting"] if turn_msg.get("waiting") is Array else []) + [turn_msg.get("current", {})]
	return m["id"] if there.any(func(o): return o is Dictionary and str(o.get("id", "")) == m["id"]) else ""


func _steering() -> bool:
	var id := _own_mount()
	return id != "" and turn_msg.get("current") is Dictionary and str(turn_msg["current"].get("id", "")) == id


func _may_walk() -> bool:
	return _steering() if _own_mount() != "" else my_turn


# How many metres of the movement a metre uses up where we stand.
func _ground_here() -> float:
	return ground_factor if ground_factor > 0.0 else 1.0 if _easy_ground() else view.hard.factor(token.position)


# Difficult ground is nothing to us, or to what we ride.
func _easy_ground() -> bool:
	var m: Dictionary = riding.mine()
	return my_easy if m.is_empty() else int(m["en"]["entry"].get("eg", 0)) == 1


func _speeds() -> Array:
	return turn_msg["speeds"].filter(func(s): return s is Dictionary) if turn_msg.get("speeds") is Array else []


# Whether this one of turn-state ({userId} or {id}) is us: our character, or the token the GM plays.
func _is_us(cur: Dictionary) -> bool:
	if possessing:
		if possess_enemy:
			return str(cur.get("id", "")) == possess_id
		return str(cur.get("userId", "")) == possess_owner
	return not is_dm and link.user_id != "" and str(cur.get("userId", "")) == link.user_id


func _update_turn_label() -> void:
	if not bool(turn_msg.get("active", false)):
		hud.set_turn_text("")
		return
	var t := _turn_text
	if my_turn or _steering():
		var have := [] if turn_allowance > NO_LIMIT or not _may_walk() else ["%.1f m left" % (maxf(turn_allowance - turn_used, 0.0) * Pointer.Models.SQUARE)]
		var ways := _speeds()
		for s in ways:
			if str(s.get("id", "")) == str(turn_msg.get("speed", "")) and _may_walk():
				have = ["%s: %s" % [str(s.get("name", "")), have[0] if not have.is_empty() else "no limit"]]
		for c in turn_counts:
			have.append("%s: %d of %d" % [str(c.get("name", "")), int(c.get("left", 0)), int(c.get("n", 0))])
		t += "   %s\n" % ", ".join(PackedStringArray(have)) + InputActions.fmt("{end_turn}: end turn" + ("   {reset_turn}: reset turn" if my_turn else "") + ("   {next_speed}: move another way" if ways.size() > 1 else ""))
	hud.set_turn_text(t)


# Our turn was reset: back to where it started (the bot undid the rest).
func _on_turn_reset(msg: Dictionary) -> void:
	turn_waiting = false
	token.position = _landing(msg)
	turn_used = 0.0
	turn_walked = 0.0
	ground_factor = 0.0
	path_buffer.clear()
	last_sent = Vector2(token.position.x, token.position.z)
	_update_camera()
	roll_label.text = "Turn reset."
	_update_turn_label()


# Where a jump lands: the height it names, or the ground there.
func _landing(msg: Dictionary) -> Vector3:
	var x := float(msg.get("x", 0.0))
	var z := float(msg.get("z", 0.0))
	var y = msg.get("y")
	# Land on the highest floor at or just above that level (ground level when none is given).
	var from_y := float(y) if (y is float or y is int) else 0.0
	return Vector3(x, view.floor_under(Vector2(x, z), from_y, true), z)


# Someone jumped (a reset turn): snap them there instead of walking.
func _on_teleport(msg: Dictionary) -> void:
	var id := str(msg.get("userId", ""))
	if _is_me(msg):
		# A trigger or the GM moved us (a reset turn sends turn-reset as well).
		me_led = {}
		resend_left = JUMP_DEAF
		token.position = _landing(msg)
		path_buffer.clear()
		last_sent = Vector2(token.position.x, token.position.z)
		_update_camera()
		return
	if msg.has("id") and enemies.has(str(msg["id"])):
		var en: Dictionary = enemies[str(msg["id"])]
		en["path"] = []
		if en["entry"].get("rv") is Dictionary:
			en["entry"]["rv"].erase("by")  # (let go: whoever pulls it doesn't take it along again)
		(en["node"] as Node3D).position = _landing(msg)
		en["target"] = Vector3(float(msg.get("x", 0.0)), 0, float(msg.get("z", 0.0)))
		en["elev"] = float(msg.get("y", 0.0))
	if not others.has(id):
		return
	var o: Dictionary = others[id]
	var p := _landing(msg)
	(o["queue"] as Array).clear()
	o["from"] = p
	o["to"] = p
	o["t"] = 1.0
	o["hold"] = 0.0
	o["last_path"] = Time.get_ticks_msec() / 1000.0  # an older "positions" can't pull them back
	(o["node"] as Node3D).position = p


# What we would attack with now, {name, range}: the weapon we hold, else bare hands
# (or the attack of the creature the GM plays).
func _held_weapon() -> Dictionary:
	for w in sheet.data.get("weapons", []):
		if bool(w.get("equipped", false)):
			return w
	return sheet.data["unarmed"] if sheet.data.get("unarmed") is Dictionary else {"name": "", "range": null}


# Darkness hides this character from us.
func _in_the_dark(key: String) -> bool:
	var them: Vector3 = (_target_entry(key)["node"] as Node3D).position
	return token.position.distance_to(them) > float(view.fx.vision["pierce"]) and view.fx.dark_between(token.position, them)


func _lay_reach_ring(w: Dictionary) -> void:
	Reach.lay_ground_ring(reach_ring, token.position, Reach.ring_of(w.get("range")) if bool(settings.value("reach_ring")) else 0.0,
			float(settings.value("reach_ring_width")) / 100.0 / Pointer.Models.SQUARE, settings.value("reach_ring_color"))


# The reach of our weapon on the ground, the distance to whoever the mouse (or the
# crosshair) is on, else to our target, and whether our weapon reaches.
func _update_reach(delta: float) -> void:
	var w := _held_weapon()
	_lay_reach_ring(w)
	reach_left -= delta
	if reach_left > 0.0:
		return
	reach_left = 0.1
	if area.active():
		hud.set_target(area.text, area.good)
		reach_left = 0.0
		return
	if throwing.busy():
		hud.set_target("")  # (its own line says how far)
		return
	var at: Vector2 = get_viewport().get_visible_rect().size / 2.0 \
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else get_viewport().get_mouse_position()
	var key := _char_at(at)
	if key != "" and not my_targets.has(key) and _in_the_dark(key):
		key = ""  # its name would give it away
	if key == "" and not my_targets.is_empty():
		key = my_targets[0]
	var entry = _target_entry(key) if key != "" else null
	if entry == null:
		hud.set_target("")
		return
	var them: Vector3 = (entry["node"] as Node3D).position
	var dist := token.position.distance_to(them)
	var verdict := Reach.judge(w.get("range"), dist, not view.blocks_line(token.position, them))
	hud.set_target(Reach.line(str(entry["name"]), str(w.get("name", "")), dist, verdict), verdict["ok"])


const NO_LIMIT := 100000.0  # squares: more than this = they walk as far as they like


func _update_move_ring() -> void:
	var left := turn_allowance - turn_used
	var show := (turn_active or _steering()) and _may_walk() and left > 0.02 and turn_allowance <= NO_LIMIT
	if not show:
		if move_ring == null:
			return
		move_ring.visible = false
		_update_turn_label()
		return
	# The ring marks how far we can still go; it shrinks as we walk.
	if absf(ring_left - left) > 0.01:
		ring_left = left
		_update_turn_label()
	_lay_move_ring(token.position, left, _easy_ground())


func _lay_move_ring(at: Vector3, left: float, easy: bool) -> void:
	if move_ring == null:
		move_ring = Reach.make_ground_ring()
		add_child(move_ring)
	move_ring.visible = left > 0.0
	var now := [at, left, easy, view.hard.rev]
	if left > 0.0 and now != ring_laid:
		ring_laid = now
		Reach.lay_ground_ring(move_ring, at, left, 0.06, Color(0.95, 0.8, 0.2, 0.8), PackedFloat32Array() if easy else view.hard.reach(at, left))


# The GM sees how far whoever has the turn still gets, over hidden difficult ground too.
func _update_gm_ring() -> void:
	var left: float = dm.turn_allowance - dm.turn_used
	var whose: String = dm.turn_key.get_slice("|", 0)
	var who = null
	if dm.turn_on and not dm.edit_mode and left > 0.02 and dm.turn_allowance <= NO_LIMIT:
		who = others.get(whose.substr(2)) if whose.begins_with("p:") else enemies.get(whose.substr(2))
	if not who is Dictionary:
		if move_ring != null:
			move_ring.visible = false
		return
	var m: Dictionary = riding.of(whose)
	var on: Dictionary = m.get("en", who)
	_lay_move_ring((on["node"] as Node3D).position, left, int((on["entry"] if on.has("entry") else on).get("eg", 0)) == 1)


# ---------------- Character sheet ----------------

# A sheet or hotbar button. Ability tests go the usual way; the rest go to the
# rules bot as sheet actions.
func _run_action(action: Dictionary) -> void:
	area.stop()
	throwing.stop()
	if str(action.get("kind", "")) == "animate":
		_act_mine(str(action.get("id", "")))
		return
	if str(action.get("kind", "")) == "torch":
		_toggle_torch()
		return
	if str(action.get("kind", "")) == "throw":
		throwing.ask(str(action.get("itemId", "")))
		return
	if str(action.get("kind", "")) == "place":
		placing.ask(str(action.get("itemId", "")))
		return
	if turn_active and not my_turn and not str(action.get("kind", "")) in anytime_kinds:
		roll_label.text = "Wait for your turn."
		sheet.set_status("Wait for your turn.")
		return
	if sheet.is_changed(action):
		roll_label.text = "..."
		_send({"type": "macro-run", "button": Sheet.key_of(action, use_kinds), "action": action}.merged(_seen_now()))
		return
	if str(action.get("kind", "")) == "test":
		_roll(str(action.get("ability", "")))
		return
	if str(action.get("kind", "")) == "macro":
		roll_label.text = "..."
		_send({"type": "macro-run", "id": str(action.get("id", ""))}.merged(_seen_now()))
		return
	if str(action.get("kind", "")) == "attack":
		_try_attack(str(action.get("itemId", "")))
		sheet.set_status(roll_label.text)
		return
	var all := _area_of("use:" + str(action.get("itemId", ""))) if str(action.get("kind", "")) in use_kinds else {}
	if not all.is_empty():
		_aim_area(all, func(at: Dictionary, who: Array): _send({"type": "sheet-action", "action": action}.merged(_on_everyone(at, who))))
		return
	sheet.set_status("...")
	_send({"type": "sheet-action", "action": action}.merged(_seen_now()))


# What the rules bot has to know of our targets, and of where we stand.
func _seen_now() -> Dictionary:
	my_targets = my_targets.filter(func(k): return _target_entry(k) != null)
	var inside: bool = view.fx.weather.inside(token.position)
	return {"targets": my_targets.map(target_of), "inside": inside, "self": {"a": view.fx.light_at(token.position), "in": [inside]},
		"light": my_targets.map(func(k): return light_pair(token.position, (_target_entry(k)["node"] as Node3D).position))}


func _on_sheet(data: Dictionary) -> void:
	sheet.show_data(data)
	hud.show_sheet(data)
	if not possess_enemy and str(data.get("name", "")) != "":  # (a creature's own name is its token's)
		hud.set_name_text(str(data["name"]))


# Each character's hotbar is kept on this PC, per Foundry server.
func _hotbar_path(character: String) -> String:
	var safe := ""
	for ch in character.to_lower():
		safe += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "_"
	return _cache_path("x").get_base_dir().replace("user://scenes/", "user://hotbar/") + "/" + safe + ".json"



# Everything that can go on a hotkey slot: the sheet's buttons, the torch, our macros.
func _slot_choices() -> Array:
	var out: Array = sheet.actions + [{"label": "Torch", "action": {"kind": "torch"}}, {"label": "Place torch", "action": {"kind": "place", "itemId": ""}}]
	for m in macro_editor.macros:
		out.append({"label": str(m["name"]), "action": {"kind": "macro", "id": str(m["id"])}})
	out.append({"label": "Animations"})
	for id in Avatar.Moves.MOVES:
		out.append({"label": str(Avatar.Moves.MOVES[id]["label"]), "action": {"kind": "animate", "id": id}})
	return out


# While we play, windows and the roll question look like the game system's skin
# (hud_skin.gd); the GM's menus and the launch screens keep the game's own look.
func _dress_ui() -> void:
	if roll_prompt == null:
		return  # still starting
	var on := making or joined and _playing()
	var t: Theme = hud.skin.theme() if on else null
	# (A theme doesn't pass through a CanvasLayer, so each of them gets it.)
	for c in [hud, hud.hotbar.pop, acts_menu, settings._root, sheet.panel, char_creator.panel, loot_window.panel, trade_window.panel, shop_window.panel, thing_window.panel, cargo_window.panel, macro_editor.panel, sheet_import.panel, look_editor.panel, roll_prompt.panel, roll_log.panel, handouts.panel, lost_panel, placing.bar]:
		c.theme = t
	if not on and not joined:
		settings._root.theme = Opening.theme()
	sheet.panel.add_theme_stylebox_override("panel", hud.skin.box("window"))
	for w in [char_creator.panel, loot_window.panel, trade_window.panel, shop_window.panel, thing_window.panel, cargo_window.panel, macro_editor.panel, sheet_import.panel, look_editor.panel, roll_prompt.panel, roll_log.panel, handouts.panel, lost_panel, placing.bar]:
		if not w.has_meta("plain"):
			w.set_meta("plain", w.get_theme_stylebox("panel"))
		w.add_theme_stylebox_override("panel", hud.skin.box("window") if t != null else w.get_meta("plain"))
	sheet.dress(hud.skin)
	if not on:
		roll_prompt.place()


# ---------------- Mouse-look ----------------

# Tab switches mouse-look on and off. Caught here, before the buttons: Godot
# would otherwise spend Tab on moving keyboard focus between controls.
func _input(event: InputEvent) -> void:
	if not _playing() and macro_editor != null and macro_editor.is_open() and event.is_action_pressed("cancel"):
		macro_editor.close()  # what an ability of a creature does
		get_viewport().set_input_as_handled()
		return
	if sheet.edit.is_open() and not (macro_editor != null and macro_editor.is_open()) and look_editor != null and not look_editor.is_open() and event.is_action_pressed("cancel"):
		if not sheet.edit.cancel_typing():
			sheet.edit.close()
		get_viewport().set_input_as_handled()
		return
	if not npc_edit.is_empty() and event.is_action_pressed("cancel"):
		_ask_leave_look()  # the GM was dressing an NPC
		get_viewport().set_input_as_handled()
		return
	if not joined or not _playing() or look_editor.is_open() or not event.is_action_pressed("free_mouse"):
		return
	if InputActions.is_typing(self):
		return  # typing (a macro can hold a Tab)
	get_viewport().gui_release_focus()
	look_mode = not look_mode
	roll_label.text = ("Mouse-look on (%s frees the mouse)." if look_mode else "Mouse free for buttons (%s to look around again).") % InputActions.key_text("free_mouse")
	get_viewport().set_input_as_handled()


# The typing guard (no hotkey while a text field has focus) is InputActions.is_typing().


# Tab switches mouse-look on and off; while it's on, moving the mouse turns
# the character and tilts the view. True if the event was used.
func _look_input(event: InputEvent) -> bool:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sens: float = MOUSE_SENS * float(settings.value("mouse_sens"))
		var dy: float = -event.relative.y if bool(settings.value("invert_y")) else event.relative.y
		if death.active():
			death.look(-event.relative.x * sens, -dy * sens)
			_update_camera()
			return true
		token.rotation.y = wrapf(token.rotation.y - event.relative.x * sens, -PI, PI)
		look_pitch = clampf(look_pitch - dy * sens, -PITCH_LIMIT, PITCH_LIMIT)
		_update_camera()
		return true
	return false


# The mouse is captured only while playing with mouse-look on and nothing
# needs it: no window open, no typing, the panel menu shut.
func _update_mouse_capture() -> void:
	var want: bool = joined and _playing() and look_mode and load_state == "" and not look_editor.is_open() and not sheet.is_open() and not _warning_open() \
			and not roll_log.is_open() and not handouts.is_open() and not macro_editor.is_open() and not sheet_import.is_open() and not hud.editor.is_open() and not hud.hotbar.pop.visible and not acts_menu.visible \
			and not char_creator.is_open() and not loot_window.is_open() and not trade_window.is_open() and not shop_window.is_open() and not cargo_window.is_open() and not dm.prompt_open() and not death.wants_mouse() and not placing.moving() \
			and get_window().has_focus()
	if InputActions.is_typing(self):
		want = false
	var mode := Input.MOUSE_MODE_CAPTURED if want else Input.MOUSE_MODE_VISIBLE
	if not want and is_dm and dm.holds_mouse() and get_window().has_focus():
		mode = Input.MOUSE_MODE_CONFINED
	if Input.mouse_mode != mode:
		Input.mouse_mode = mode
	hud.show_piece("crosshair", want and not death.active())
