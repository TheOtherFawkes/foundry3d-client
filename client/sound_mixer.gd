extends Node
# The Music window, as in other virtual tabletops: playlists on the left (▶, name, volume), the
# picked one's tracks on the right, each with its volume. On top the volumes for everyone, those of the scene,
# Stop all, and which playlists start when the scene is shown (scene_view.gd mix). The same in Scene and
# Play mode; "this scene" is the one the GM is viewing (dm.loaded_scene), which the window names. What everybody hears of all these volumes: volumes.gd. What is rarely
# needed is folded away under a "More" of the thing it belongs to: nothing else belongs in sight.
# Any number of playlists play at the same time; they are kept in Foundry, but the game plays them (rules-bot/music.js).
# Files from this computer: asset_upload.gd sends them one after the other, on_file puts
# each where it was meant to go. Picking from what is in Foundry: sound_picker.gd.

const Sounds := preload("res://sounds.gd")
const MixPlayer := preload("res://mix_player.gd")
const SceneView := preload("res://scene_view.gd")
const SoundPicker := preload("res://sound_picker.gd")
const TagEditor := preload("res://tag_editor.gd")
const COMBAT_MODES := [["shuffle", "Shuffle"], ["loop", "In order, over and over"], ["once", "In order, once"], ["one", "Only the first track, over and over"]]
const WAYS := [["order", "In order, over and over", "One track after the other, then from the top again."],
	["shuffle", "Shuffled", "One track after the other, in a random order."],
	["all", "All at once", "Every track plays together: for ambience made of layers."],
	["hand", "Each on its own", "Play starts the picked tracks. They add up, and nothing follows by itself."]]
const SEND_EVERY := 0.1        # seconds between a slider's steps on their way to Foundry

var dm                          # dm_mode.gd
var live: MixPlayer             # set by main: what everybody hears
var ear: MixPlayer              # what only the GM hears (Listen)
var entries := {}               # id -> {id, path, name, list, layer, v, loop, playing}: every sound in Foundry's playlists
var bad := {}                   # path -> true: this computer couldn't play it

var lists: Array = []           # Foundry's playlists: {id, name, layer: "music" | "ambience" | "mixed", way, ids: tracks in order, v: its volume}
var files: Array = []           # paths of the sound files sent from this game, for placed sounds and SOUND lines
var hushed := false             # Stop all: placed sounds and rain are silent too
var _list := ""                 # the picked playlist's id
var _tracks: Array = []         # the picked tracks' ids
var _want_list := ""            # a new playlist, to be picked as soon as it is there
var _name_new := false          # the playlist that comes next was just made here: its name is typed first

var _hush_button: Button
var picker: SoundPicker
var _level_sliders := {}        # "master" / "music" / "ambience" / "effects" -> HSlider, for everyone
var _off_row: HBoxContainer     # this computer's own volume is at 0
var _off_text: Label
var _own_wait := 0.0
var _now: Label                 # what plays
var _choice := {}               # "music" / "ambience" -> OptionButton: what starts with the scene
var _start_now: Button
var _scene_title: Label         # which scene that is
var _scene_hint: Label
var _silence: CheckBox
var _list_rows := {}            # "music" / "ambience" -> VBoxContainer
var _new_buttons := {}          # the same -> Button
var _no_list: Label
var _list_box: VBoxContainer    # what belongs to the picked playlist
var _list_name: LineEdit
var _layer_buttons := {}        # "music" / "ambience" -> Button
var _way: OptionButton
var _track_tree: Tree
var _track_hint: Label
var _remove_button: Button
var _copy_button: MenuButton
var _track_box: VBoxContainer   # what belongs to the picked tracks
var _track_name: Label
var _sliding: Array = []        # the tracks whose volume is being dragged in the list
var _track_loop: CheckBox
var _own_fade: CheckBox
var _fade: SpinBox
var _listen_button: Button
var _said: Label
var _ask: ConfirmationDialog
var _upload_lines: Array = []   # {box, label, bar, cancel}: how an upload goes, wherever one can start

var _new_for := {}              # files that wait for the playlist made for them (on_file)
var _scene_sliders := {}       # "music" / "ambience" / "effects" -> HSlider, for the loaded scene
var _scene_out := {}           # the same or "weather" -> volume on its way to the players
var _levels := {}               # place in the scene's sounds -> volume on its way to the players
var _levels_wait := 0.0
var _scene_rows: VBoxContainer
var _rain_row: HBoxContainer    # the rain and wind of the scene's weather, among the ambience
var _rain_name: Label
var _rain_slider: HSlider
var _rain_pct: SpinBox          # the same as a number, which may be above 100
var _rows := {}                 # "list:<id>", "scene:<n>" or "combat ..:<n>" -> {slider, pct, loop, name}
var _shape := {}                # "list" / "scene" / .. -> which rows are there, as text
var _out := {}                  # volumes on their way to the players: "<what> <id>" -> [what, id, loudness]
var _out_wait := 0.0
var _held := {}                 # the same -> msec until which Foundry's echo doesn't move its slider
var world_combat := {"on": true, "mode": "shuffle", "list": []}  # the world's combat music
var _combat := {}               # "world" / "own" -> {on, body, mode, rows}
var _combat_out := false        # the world's changed here and is on its way to Foundry
var _combat_held := 0           # msec until which Foundry's echo doesn't change it back
var _listen := ""               # "" or "mix" or the id of the sound the GM listens to
var _listen_mix: Button
var _asked := -10000            # msec of the last thing asked of the rules bot
var _dirty := false             # the lists need filling
var _syncing := false
var _usual: SpinBox             # the fade time of sounds without their own


func build(owner_dm, top: VBoxContainer, box: VBoxContainer) -> void:
	dm = owner_dm
	ear = MixPlayer.new()
	add_child(ear)
	ear.failed.connect(func(_id): _say("That sound can't be played in the game."))
	_ask = ConfirmationDialog.new()
	_ask.title = "Delete playlist"
	_ask.ok_button_text = "Delete"
	_ask.confirmed.connect(func(): _do("list-delete", {"id": _ask.get_meta("list")}))
	add_child(_ask)
	picker = SoundPicker.new()
	picker.visible = false
	add_child(picker)
	picker.build(self)
	get_window().files_dropped.connect(_on_dropped)

	# The volumes for all sounds of a kind: everywhere, and in this scene
	_level_sliders = _level_row(top, "Global", "How loud everybody hears %s, in every scene. The volumes of the scene, of playlists and of tracks, and what players set for themselves (Settings > Audio), count on top.",
		func(kind: String, v: float): _volume("all", kind, v), [["master", "Master", "everything"]])
	_scene_sliders = _level_row(top, "This scene", "How loud %s is in the scene you are viewing. Saved with the scene, and heard at once by the players in it. All other volumes count on top.",
		func(kind: String, v: float):
			dm.view.set_vol(kind, v)
			scene_level(kind, v))
	var row := HBoxContainer.new()
	top.add_child(row)
	dm._button(row, "■ Stop all", _stop_all).tooltip_text = "Silence on every screen: music, ambience, sounds placed in the scene, rain, and sounds that triggers play. Nothing starts again by itself; playlists you play do."
	_hush_button = dm._button(top, "Scene and trigger sounds back on", func(): _do("hush", {"on": false}))
	_hush_button.tooltip_text = "Since Stop all, sounds placed in the scene and the rain are silent, and triggers, macros and fights start no sound or music. This ends that; so does showing a scene to the players."
	_hush_button.visible = false
	_off_row = HBoxContainer.new()
	_off_row.visible = false
	top.add_child(_off_row)
	_off_text = _label(_off_row, "")
	_off_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_off_text.modulate = Color(1.0, 0.75, 0.4)
	dm._button(_off_row, "Turn it on", func():
		for k in _own_off():
			dm.set_setting.call(k, 100.0)
		_check_own()).tooltip_text = "Sets it to 100 % in your Settings > Audio. The players keep theirs."
	_said = _label(top, "")
	_said.modulate = Color(1.0, 0.75, 0.4)
	_said.visible = false
	upload_line(top)
	_now = _label(top, "")
	top.add_child(HSeparator.new())

	_build_scene(top)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 14)
	box.add_child(cols)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(330, 0)
	cols.add_child(left)
	cols.add_child(VSeparator.new())
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(330, 0)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	_build_lists(left)
	_build_tracks(right)

	var more := _fold(box, "More: fades, music for fights", "How sounds come in and go out, and music that starts by itself when turns begin.")
	row = HBoxContainer.new()
	more.add_child(row)
	var l: Label = dm._label(row, "Usual fade (s)")
	_usual = _seconds(row, "Seconds that sounds take to fade in when they start and out when they stop; music crossfades. 0 = they cut.\nFor every sound without a fade time of its own in Foundry (or in its playlist there).\nAmbience that plays only once starts at once.")
	l.tooltip_text = _usual.tooltip_text
	_usual.value_changed.connect(func(v: float):
		if not _syncing:
			_do("usual", {"v": v}))
	_combat_part(more, "world", "Fights have own music",
		"On: these tracks start by themselves when turns begin, in place of the music that plays; it comes back when the fight ends.\nOther music started during a fight, by you or a script, plays instead of them until it ends.\nA scene can have its own tracks (More for this scene). Off: fights leave the music alone, in every scene.",
		func(on: bool): _set_world({"on": on}))
	sync_scene()
	_show_now()
	_show_rain()
	_dirty = true


# This scene: a playlist for music and one for ambience, which start when the scene is shown.
func _build_scene(box: VBoxContainer) -> void:
	_scene_title = dm._label(box, "")
	_scene_title.tooltip_text = "This scene is the one you are viewing, in both modes. What you choose here is saved with it."
	_scene_title.mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	for l in [["music", "Music", "The playlist for this scene's music. It starts by itself when the scene is shown to the players, in place of what plays."],
			["ambience", "Ambience", "The playlist for this scene's background sounds. It starts by itself when the scene is shown to the players, in place of what plays."]]:
		var kind: String = l[0]
		dm._label(row, l[1])
		var o := OptionButton.new()
		o.focus_mode = Control.FOCUS_NONE
		o.fit_to_longest_item = false
		o.clip_text = true
		o.custom_minimum_size = Vector2(180, 0)
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		o.tooltip_text = l[2]
		o.item_selected.connect(func(i: int): _choose(kind, o.get_item_metadata(i)))
		row.add_child(o)
		_choice[kind] = o
	_start_now = dm._button(row, "Start now", func():
		_say("")
		_asked = Time.get_ticks_msec()
		dm.send.call({"type": "music-scene", "mix": dm.view.mix}))
	_start_now.tooltip_text = "The players are in this scene already: starts its music and ambience for them now, in place of what plays."
	_scene_hint = _label(box, "")
	_scene_hint.modulate.a = 0.6

	var more := _fold(box, "More for this scene", "Several playlists or single tracks, silence, and music for fights here.")
	_silence = CheckBox.new()
	_silence.text = "Silence if nothing is chosen"
	_silence.tooltip_text = "On: a scene without music and ambience stops what plays.\nOff: what plays goes on."
	_silence.focus_mode = Control.FOCUS_NONE
	_silence.toggled.connect(func(on: bool):
		if not _syncing:
			dm.view.mix = [] if on else null
			sync_scene())
	more.add_child(_silence)
	_scene_rows = VBoxContainer.new()
	more.add_child(_scene_rows)
	row = HBoxContainer.new()
	more.add_child(row)
	dm._button(row, "Add picked playlist", _add_list_to_scene).tooltip_text = "The playlist picked below starts with this scene as well."
	dm._button(row, "Add picked tracks", func(): _with_tracks(_add_to_scene)).tooltip_text = "The tracks picked below start with this scene as well, with their own volumes here."
	dm._button(row, "Take over what plays now", _take_live).tooltip_text = "Makes what everybody hears now, with its volumes, this scene's sound."
	_listen_mix = dm._button(row, "Listen to all of it", func(): _listen_to("" if _listen == "mix" else "mix"))
	_listen_mix.tooltip_text = "Only you hear it, in place of what the players hear."
	_combat_part(more, "own", "Own music for fights here",
		"On: a fight in this scene plays these tracks instead of the world's (an empty list: the music goes on as it is).\nOff: the world's (at the bottom of this window).",
		func(on: bool):
			dm.view.combat = {"mode": "shuffle", "list": []} if on else null
			sync_scene())
	box.add_child(HSeparator.new())


# A slider for music, ambience and effects each, after those in first. change(kind, loudness).
func _level_row(box: Node, title: String, tip: String, change: Callable, first := []) -> Dictionary:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	dm._label(row, title).custom_minimum_size.x = 80  # the sliders of both rows stand below each other
	var out := {}
	for l in first + [["music", "Music", "music"], ["ambience", "Ambience", "ambience (playlists, sounds placed in the scene, rain and wind)"],
			["effects", "Effects", "the sound of effects (what triggers play)"]]:
		var kind: String = l[0]
		var text := tip % l[2]
		dm._label(row, l[1]).tooltip_text = text
		var s := _slider(row, text)
		s.custom_minimum_size.x = 70
		s.value = 100
		s.value_changed.connect(func(v: float):
			if not _syncing:
				change.call(kind, _loudness(v)))
		out[kind] = s
	return out


func _build_lists(box: VBoxContainer) -> void:
	for l in [["music", "MUSIC", "Makes an empty playlist for music: its tracks play one after the other. Give it a name, then add sounds."],
			["ambience", "AMBIENCE", "Makes an empty playlist for ambience: its sounds play all at once, over and over. Give it a name, then add sounds."]]:
		var kind: String = l[0]
		var row := HBoxContainer.new()
		box.add_child(row)
		dm._label(row, l[1]).size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var b: Button = dm._button(row, "+ New", func():
			_name_new = true
			_do("list-new", {"name": _free_name(), "layer": kind}))
		b.tooltip_text = l[2]
		b.set_meta("id", "new " + kind)
		_new_buttons[kind] = b
		_list_rows[kind] = VBoxContainer.new()
		box.add_child(_list_rows[kind])
	# It sounds like ambience, so its volume is here, though it comes from the weather and no playlist.
	_rain_row = HBoxContainer.new()
	box.add_child(_rain_row)
	_rain_name = _label(_rain_row, "")
	_rain_name.custom_minimum_size = Vector2(110, 0)
	_rain_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rain_slider = _slider(_rain_row, "How loud the rain and the wind of this scene's weather are, for everyone in it. They belong to no playlist: the weather itself is set in World.")
	_rain_slider.size_flags_horizontal = Control.SIZE_FILL
	_rain_pct = SpinBox.new()
	_rain_pct.max_value = 100
	_rain_pct.allow_greater = true  # any number can be typed
	_rain_pct.custom_arrow_step = 5
	_rain_pct.suffix = "%"
	_rain_pct.tooltip_text = _rain_slider.tooltip_text + "\nA number above 100 makes them louder than they are by themselves."
	_rain_pct.get_line_edit().focus_mode = Control.FOCUS_CLICK
	_rain_row.add_child(_rain_pct)
	for r in [_rain_slider, _rain_pct]:
		r.value_changed.connect(func(v: float):
			if not _syncing:
				dm.builder.set_weather_loud(_loudness(v))
				_show_rain())


func _build_tracks(box: VBoxContainer) -> void:
	_no_list = _label(box, "Make a playlist on the left, then add sounds to it here.")
	_list_box = VBoxContainer.new()
	box.add_child(_list_box)
	_list_name = LineEdit.new()
	_list_name.tooltip_text = "The playlist's name, here and in Foundry. Type another one to rename it."
	_list_name.add_theme_font_size_override("font_size", 18)
	_list_name.text_submitted.connect(func(_t): _list_name.release_focus())
	_list_name.focus_exited.connect(_rename)
	_list_box.add_child(_list_name)
	_track_tree = _tree(_list_box, 200, "Click ▶ or ■ to play or stop a track for everyone, drag tracks to change their order or onto another playlist. Ctrl or Shift picks several.")
	_track_tree.columns = 3  # the last one is the volume
	_track_tree.set_column_expand(2, false)
	_track_tree.set_column_custom_minimum_width(2, 150)
	_track_tree.select_mode = Tree.SELECT_MULTI
	_track_tree.multi_selected.connect(func(_i, _c, _s): _on_tracks_picked.call_deferred())
	_track_tree.item_activated.connect(func():
		if not _tracks.is_empty():
			_toggle_track(_tracks[0]))
	_track_tree.gui_input.connect(func(e: InputEvent):
		if _slide_tracks(e):
			_track_tree.accept_event()
		elif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			var it := _track_tree.get_item_at_position(e.position)
			if it != null and _track_tree.get_column_at_position(e.position) == 0:
				_toggle_track(str(it.get_metadata(1))))
	_track_tree.set_drag_forwarding(_drag_tracks, _can_drop_on_tracks, _drop_on_tracks)
	_track_hint = _label(_list_box, "Empty. Press Add sounds..., or drop sound files here.")
	_track_hint.modulate.a = 0.6
	var row: Container = HBoxContainer.new()
	_list_box.add_child(row)
	dm._button(row, "Add sounds...", func():
		_rename()
		picker.open(_list)).tooltip_text = "Every sound in Foundry to pick from, also those in no playlist yet, and the way to upload new ones."
	_remove_button = dm._button(row, "Remove", func(): _do("remove", {"ids": _tracks}))
	_remove_button.tooltip_text = "Takes the picked tracks out of this playlist. The files stay in Foundry."

	_track_box = _fold(_list_box, "More about the picked track", "Its loop and fade, listening to it alone, and copying it.")
	_track_name = _label(_track_box, "")
	row = HFlowContainer.new()
	_track_box.add_child(row)
	_track_loop = CheckBox.new()
	_track_loop.text = "Loop"
	_track_loop.focus_mode = Control.FOCUS_NONE
	_track_loop.tooltip_text = "On: starts over at its end, so in a playlist that plays one by one the next track doesn't come.\nOff: ends there, and the next one follows if the playlist plays one by one."
	_track_loop.toggled.connect(func(on: bool):
		if not _syncing:
			_set_tracks({"loop": on}))
	row.add_child(_track_loop)
	_own_fade = CheckBox.new()
	_own_fade.text = "Own fade (s)"
	_own_fade.focus_mode = Control.FOCUS_NONE
	_own_fade.tooltip_text = "On: the picked tracks fade in and out in their own time, also into their end when they don't loop.\nOff: in the time of their playlist in Foundry, or else in the usual one (at the bottom of this window).\nKept in Foundry as the sound's fade duration."
	row.add_child(_own_fade)
	_fade = _seconds(row, "Seconds the picked tracks take to fade in and out. 0 = they cut.")
	_own_fade.toggled.connect(func(on: bool):
		if not _syncing:
			_set_tracks({"fade": _fade.value if on else null}))
	_fade.value_changed.connect(func(v: float):
		if not _syncing:
			_set_tracks({"fade": v}))
	row = HFlowContainer.new()
	_track_box.add_child(row)
	_listen_button = dm._button(row, "Listen", func():
		if _listen != "" and _listen != "mix":
			_listen_to("")
		else:
			_with_tracks(func(e): _listen_to(e["id"]) if _listen in ["", "mix"] else null))
	_listen_button.tooltip_text = "Only you hear it, in place of what the players hear."
	_copy_button = MenuButton.new()
	_copy_button.text = "Copy to..."
	_copy_button.flat = false
	_copy_button.focus_mode = Control.FOCUS_NONE
	_copy_button.tooltip_text = "Puts the picked tracks in another playlist too."
	_copy_button.about_to_popup.connect(func():
		var m := _copy_button.get_popup()
		m.clear()
		for l in lists:
			if l["id"] != _list:
				m.add_item(l["name"])
				m.set_item_metadata(m.item_count - 1, l["id"]))
	_copy_button.get_popup().index_pressed.connect(func(i: int):
		_do("list-copy", {"id": _copy_button.get_popup().get_item_metadata(i), "ids": _tracks}))
	row.add_child(_copy_button)

	var more := _fold(_list_box, "More about this playlist", "Music or ambience, how it plays, and deleting it.")
	row = HBoxContainer.new()
	more.add_child(row)
	dm._label(row, "This is")
	for l in [["music", "Music", "All its tracks are music: they follow the Music volumes, and music for fights takes their place."],
			["ambience", "Ambience", "All its tracks are ambience: they follow the Ambience volumes, and go on during fights."]]:
		var kind: String = l[0]
		var b: Button = dm._button(row, l[1], func():
			_do("list-set", {"id": _list, "layer": kind})
			_dirty = true)
		b.toggle_mode = true
		b.tooltip_text = l[2]
		_layer_buttons[kind] = b
	row = HBoxContainer.new()
	more.add_child(row)
	dm._label(row, "Plays")
	_way = OptionButton.new()
	_way.focus_mode = Control.FOCUS_NONE
	_way.fit_to_longest_item = false
	_way.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for w in WAYS:
		_way.add_item(w[1])
	_way.tooltip_text = "How the playlist goes through its tracks.\n" + "\n".join(WAYS.map(func(w): return "%s: %s" % [w[1], w[2]]))
	_way.item_selected.connect(func(i: int): _do("list-set", {"id": _list, "way": WAYS[i][0]}))
	row.add_child(_way)
	var delete: Button = dm._button(more, "Delete this playlist...", _ask_delete)
	delete.tooltip_text = "Deletes this playlist in Foundry too. The sound files stay."
	delete.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _pct(row: Node) -> Label:
	var l := Label.new()
	l.custom_minimum_size = Vector2(46, 0)
	row.add_child(l)
	return l


func _pick_list(id: String) -> void:
	_rename()
	if id != _list:
		_tracks.clear()
	_list = id
	_dirty = true


func _shown_tracks() -> Array:
	return _list_of(_list).get("ids", []).filter(func(id): return entries.has(id))


# The rows on the left: ▶ or ■, the name, the volume.
func _fill_rows() -> void:
	var key := lists.map(func(l): return [l["id"], l["layer"] == "ambience"])
	if _reshape("list", key, [_list_rows["music"], _list_rows["ambience"]]):
		for l in lists:
			var id: String = l["id"]
			var row := HBoxContainer.new()
			_list_rows["ambience" if l["layer"] == "ambience" else "music"].add_child(row)
			var play: Button = dm._button(row, "▶", func(): _toggle_list(id))
			play.custom_minimum_size = Vector2(32, 0)
			var name_button: Button = dm._button(row, "", func(): _pick_list(id))
			name_button.set_meta("id", "playlist")
			name_button.toggle_mode = true
			name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			name_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			name_button.custom_minimum_size = Vector2(120, 0)
			name_button.set_drag_forwarding(func(_at): return null,
				func(_at, data): return data is Dictionary and data.has("tracks") and data["list"] != id,
				func(_at, data): _do("list-copy", {"id": id, "ids": data["tracks"]}))
			var slider := _slider(row, "This playlist's volume, for everyone. The volumes of its tracks count on top.")
			slider.size_flags_horizontal = Control.SIZE_FILL
			var pct := _pct(row)
			slider.value_changed.connect(func(v: float):
				pct.text = "%d %%" % int(v)
				if not _syncing:
					_volume("list", id, _loudness(v)))
			_rows["list:" + id] = {"play": play, "name": name_button, "slider": slider, "pct": pct}
		for k in _list_rows:
			if _list_rows[k].get_child_count() == 0:
				_label(_list_rows[k], "No playlists yet.").modulate.a = 0.6
	for l in lists:
		var r: Dictionary = _rows["list:" + l["id"]]
		var plays := _list_plays(l)
		r["play"].text = "■" if plays else "▶"
		r["play"].tooltip_text = "Stop it for everyone" if plays else "Play it for everyone. Other playlists go on."
		r["name"].text = l["name"]
		r["name"].tooltip_text = "%s: click to see its tracks on the right." % l["name"]
		r["name"].set_pressed_no_signal(l["id"] == _list)
		r["name"].modulate = Color(0.65, 1.0, 0.65) if plays else Color.WHITE
		if _free("list", l["id"]):
			r["slider"].set_value_no_signal(_percent(l["v"]))
		r["pct"].text = "%d %%" % int(r["slider"].value)


func _fill_lists() -> void:
	if _list != "" and _list_of(_list).is_empty():
		_list = ""  # it was deleted
	if _list == "" and not lists.is_empty() and _want_list == "":
		_list = lists[0]["id"]
	_fill_rows()
	_fill_choices()
	var l := _list_of(_list)
	_no_list.visible = l.is_empty()
	_list_box.visible = not l.is_empty()
	_tracks = _tracks.filter(func(id): return entries.has(id))
	if l.is_empty():
		return
	_syncing = true
	if not _list_name.has_focus() or _list_name.get_meta("list", "") != _list:
		_list_name.text = l["name"]
		_list_name.set_meta("list", _list)
	for k in _layer_buttons:
		_layer_buttons[k].set_pressed_no_signal(l["layer"] == k)
	for i in WAYS.size():
		if WAYS[i][0] == l["way"]:
			_way.select(i)
	var ids := _shown_tracks()
	var scroll := _scroll_of(_track_tree)
	_track_tree.clear()
	var root := _track_tree.create_item()
	for i in ids.size():
		var e: Dictionary = entries[ids[i]]
		var it := _track_tree.create_item(root)
		var why := _why_not(e["path"])
		it.set_text(0, "■" if e["playing"] else "▶")
		it.set_selectable(0, false)
		it.set_tooltip_text(0, "Stop it for everyone" if e["playing"] else "Play it for everyone")
		it.set_metadata(1, e["id"])
		it.set_text(1, "%d. %s" % [i + 1, e["name"]] + ("  (loops)" if l["way"] in ["order", "shuffle"] and e["loop"] else "") + ("" if why == "" else "  (can't play)"))
		it.set_tooltip_text(1, e["name"] + "\n" + e["path"] + ("" if why == "" else "\n" + why))
		it.set_selectable(2, false)
		it.set_metadata(2, e["id"])
		it.set_cell_mode(2, TreeItem.CELL_MODE_CUSTOM)
		it.set_custom_draw_callback(2, _draw_track_level)
		it.set_tooltip_text(2, "This track's volume within its playlist, for everyone.\nWith several tracks picked, all of them get it.")
		if why != "":
			it.set_custom_color(1, Color(0.9, 0.6, 0.4))
		elif e["playing"]:
			it.set_custom_color(1, Color(0.6, 0.9, 0.6))
		if e["id"] in _tracks:
			it.select(1)
	_scroll_back(_track_tree, scroll)
	_syncing = false
	_track_hint.visible = ids.is_empty()
	_show_tracks_picked()


# What everybody hears, in a line.
func _show_now() -> void:
	var on := entries.values().filter(func(e): return e["playing"])
	on.sort_custom(func(a, b): return (a["layer"] + a["name"]).naturalnocasecmp_to(b["layer"] + b["name"]) > 0)  # music first
	_now.text = "Nothing plays. Press ▶ in front of a playlist." if on.is_empty() else \
		"Playing: " + ", ".join(on.map(func(e): return e["name"] + ("" if _why_not(e["path"]) == "" else " (can't play)") + (" (fight)" if e["c"] else "")))
	# What sounds without a playlist: else nobody finds where a sound comes from.
	var more := []
	if dm.view.fx != null and dm.view.SceneWeather.heard(dm.view.fx.weather.now()):
		more.append(_weather_name().to_lower())
	if not dm.view.sounds.is_empty():
		more.append("%d placed sound%s (click one with Select)" % [dm.view.sounds.size(), "" if dm.view.sounds.size() == 1 else "s"])
	if not more.is_empty() and not hushed:
		_now.text += "\nAlso in this scene: " + ", ".join(more)


# ---------------------------------------------------------------- volumes

# A slider moved: the rules bot passes it straight on to everybody, and to Foundry once it rests.
# what: "track", "list" or "all" (id: "master", "music", "ambience" or "effects"). here: only while that
# track plays now, as the scene's mix has it; its own volume stays.
func _volume(what: String, id: String, v: float, here := false) -> void:
	_out[what + " " + id] = [what, id, v, here]
	_held[what + " " + id] = Time.get_ticks_msec() + 1500
	if what == "track" and entries.has(id):
		entries[id]["v"] = v
		_track_tree.queue_redraw()
	elif what == "list":
		_list_of(id)["v"] = v


# What is heard of the scene's weather.
func _weather_name() -> String:
	var w: Dictionary = dm.view.fx.weather.now()
	return "Wind" if w["k"] != "rain" else "Rain and wind" if float(w["w"]) > dm.view.SceneWeather.CALM else "Rain"


func _show_rain() -> void:
	_rain_row.visible = dm.view.fx != null and dm.view.SceneWeather.heard(dm.view.fx.weather.now())
	if not _rain_row.visible:
		return
	_rain_name.text = _weather_name() + " (weather)"
	var v := roundf(percent_of(dm.view.fx.weather.now()["v"]))
	_syncing = true
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):  # (it doesn't change under the mouse)
		_rain_slider.max_value = maxf(100.0, v)
	_rain_slider.value = v
	if not _rain_pct.get_line_edit().has_focus():
		_rain_pct.value = v
	_syncing = false


# ---- The volume of each track, in the last column of their list. It is drawn, as a real slider for
# every one of hundreds of tracks would be slow.

# The slider's part of that cell.
static func _level_rect(cell: Rect2) -> Rect2:
	return Rect2(cell.position.x + 8, cell.position.y, maxf(cell.size.x - 60, 1), cell.size.y)


func _draw_track_level(it: TreeItem, cell: Rect2) -> void:
	var e: Dictionary = entries.get(str(it.get_metadata(2)), {})
	if e.is_empty():
		return
	var t := _track_tree
	var percent := _percent(e["v"])
	var r := _level_rect(cell)
	var y := r.get_center().y
	var x := r.position.x + r.size.x * percent / 100.0
	var line := t.get_theme_stylebox("slider", "HSlider")
	var thick := maxf(line.get_minimum_size().y, 4.0)
	t.draw_style_box(line, Rect2(r.position.x, y - thick / 2.0, r.size.x, thick))
	t.draw_style_box(t.get_theme_stylebox("grabber_area", "HSlider"), Rect2(r.position.x, y - thick / 2.0, x - r.position.x, thick))
	var knob := t.get_theme_icon("grabber", "HSlider")
	t.draw_texture(knob, Vector2(x, y) - knob.get_size() / 2.0)
	var font := t.get_theme_font("font")
	var font_size := t.get_theme_font_size("font_size")
	t.draw_string(font, Vector2(r.end.x + 10, y + (font.get_ascent(font_size) - font.get_descent(font_size)) / 2.0), "%d %%" % int(percent),
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, t.get_theme_color("font_color"))


# The mouse on those sliders: true if this was for them.
func _slide_tracks(e: InputEvent) -> bool:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if not e.pressed:
			var was := not _sliding.is_empty()
			_sliding = []
			return was
		var it := _track_tree.get_item_at_position(e.position)
		if it == null or _track_tree.get_column_at_position(e.position) != 2:
			return false
		var id := str(it.get_metadata(2))
		_sliding = _tracks.duplicate() if id in _tracks else [id]
	elif not e is InputEventMouseMotion or _sliding.is_empty():
		return false
	var row := _track_tree.get_root().get_first_child()
	if row == null:
		return true
	var r := _level_rect(_track_tree.get_item_area_rect(row, 2))  # (they all begin and end at the same place)
	var v := _loudness(clampf(roundf((e.position.x - r.position.x) / r.size.x * 100.0), 0.0, 100.0))
	for id in _sliding:
		_volume("track", id, v)
	return true


# Nobody is moving that slider here: it may follow what the rules bot says.
func _free(what: String, id: String) -> bool:
	return Time.get_ticks_msec() > int(_held.get(what + " " + id, 0))


# The settings of this computer that keep its user from hearing anything.
func _own_off() -> Array:
	return ["vol_master", "vol_music", "vol_ambient"].filter(func(k): return float(dm.setting.call(k)) <= 0.0) if dm.setting.is_valid() else []


func _check_own() -> void:
	var off := _own_off()
	_off_row.visible = not off.is_empty()
	if off.is_empty():
		return
	_off_text.text = "You don't hear %s: your own volume for it is at 0 in Settings > Audio. The players do hear it." % \
		("anything" if "vol_master" in off else " or ".join(off.map(func(k): return {"vol_music": "music", "vol_ambient": "ambience"}[k])))


# ---------------------------------------------------------------- the scene's own music and ambience

# The two choices: None, the playlists of that kind, then the others.
func _fill_choices() -> void:
	var mix: Array = dm.view.mix if dm.view.mix != null else []
	for kind in _choice:
		var o: OptionButton = _choice[kind]
		var own := mix.filter(func(m): return m["l"] == kind)
		var items := [["None", ""]]
		var others := []
		for l in lists:
			(items if (l["layer"] == "ambience") == (kind == "ambience") else others).append([l["name"], l["id"]])
		if own.size() == 1 and own[0].has("p") and _list_of(own[0]["p"]).is_empty():
			items.append([own[0]["n"] + " (no longer in Foundry)", own[0]["p"]])
		var several: bool = own.size() > 1 or (own.size() == 1 and not own[0].has("p"))
		if several:
			items.append(["Several (see More)" if own.size() > 1 else own[0]["n"] + " (one track)", null])
		var text := JSON.stringify([items, others])
		if o.get_meta("items", "") != text:
			o.set_meta("items", text)
			o.clear()
			for i in items + others:
				if not others.is_empty() and is_same(i, others[0]):
					o.add_separator("Music playlists" if kind == "ambience" else "Ambience playlists")
				o.add_item(i[0])
				o.set_item_metadata(-1, i[1])
		var want = null if several else "" if own.is_empty() else own[0]["p"]
		for i in o.item_count:
			if not o.is_item_separator(i) and o.get_item_metadata(i) == want:
				o.select(i)
	var here: bool = dm.players_on(dm.loaded_scene)
	_scene_title.text = "WHEN PLAYERS COME TO THIS SCENE (%s), PLAY" % (dm.loaded_scene if dm.loaded_scene != "" else "Untitled")
	_start_now.visible = here and dm.view.mix != null
	_scene_hint.text = "Nothing chosen: " + ("silence." if dm.view.mix != null else "what plays when they arrive goes on.") if mix.is_empty() else \
		"The players are here already: press Start now. After that it starts by itself whenever you show this scene." if here else "Starts by itself when you show this scene to the players."
	var others: Array = dm._groups().keys().filter(func(n): return n != dm.loaded_scene)
	if not others.is_empty() and not here:
		_scene_hint.text += " (They are in %s now.)" % ", ".join(others)


func _choose(kind: String, id) -> void:
	if id == null:
		return  # "Several" is what it is already
	var mix: Array = (dm.view.mix if dm.view.mix != null else []).filter(func(m): return m["l"] != kind)
	if id != "":
		mix.append({"p": id, "n": _list_of(id).get("name", ""), "l": kind})
		mix.sort_custom(func(a, b): return a["l"] > b["l"])  # music first
	dm.view.mix = null if mix.is_empty() else mix
	sync_scene()


# Shows the loaded scene's mix (dm_mode: another scene, an undo).
func sync_scene() -> void:
	if _scene_rows == null:
		return
	var mix = dm.view.mix
	var list: Array = mix if mix != null else []
	_syncing = true
	for k in _scene_sliders:
		_scene_sliders[k].value = _percent(dm.view.vol.get(k, 1.0))
	_silence.button_pressed = mix != null and list.is_empty()
	_syncing = false
	_silence.visible = list.is_empty()
	if _reshape("scene", list.map(func(m): return [m.get("id"), m.get("s"), m.get("p")]), [_scene_rows]):
		for i in list.size():
			# By its place in the list: an undo puts another list there.
			if list[i].has("p"):
				_row(_scene_rows, "scene:%d" % i, "Remove", func(): _scene_remove(i))
			else:
				_row(_scene_rows, "scene:%d" % i, "Remove", func(): _scene_remove(i), func(v): _scene_set(i, "v", snappedf(v, 0.0001)),
					func(b): _scene_set(i, "loop", 1 if b else 0))
	for i in list.size():
		var m: Dictionary = list[i]
		if m.has("p"):
			_rows["scene:%d" % i]["name"].text = "%s playlist: %s" % ["Music" if m["l"] == "music" else "Ambience", m["n"]]
			_rows["scene:%d" % i]["name"].tooltip_text = "Starts with the scene, the way the playlist plays." if not _list_of(m["p"]).is_empty() else "This playlist is no longer in Foundry."
			continue
		var title: String = m["n"] if m["n"] != "" else str(m["s"]).get_file().get_basename()
		_show_row("scene:%d" % i, "%s: %s" % ["Music" if m["l"] == "music" else "Ambience", title], m["s"], m["v"], m["loop"] == 1)
	if _listen == "mix":
		_listen_to("mix")
	_fill_choices()
	_fill_combat("own")


func _add_list_to_scene() -> void:
	var l := _list_of(_list)
	if l.is_empty():
		_say("Make a playlist first.")
		return
	var mix: Array = dm.view.mix if dm.view.mix != null else []
	dm.view.mix = mix.filter(func(m): return m.get("p") != l["id"]) + [_list_entry(l)]
	sync_scene()


# A file in Foundry, only for the GM (sound_picker.gd); "" = stop.
func listen_file(path: String) -> void:
	_listen_to("")
	if path == "":
		return
	ear.sounds = live.sounds
	ear.set_list([{"id": path, "path": path, "layer": "music", "v": 0.35, "loop": false}])
	live.hushed = true


# A list with a ▶ / ■ in front of every row.
func _tree(box: Node, height: float, tip: String) -> Tree:
	var t := Tree.new()
	t.columns = 2
	t.hide_root = true
	t.focus_mode = Control.FOCUS_NONE
	t.set_column_expand(0, false)
	t.set_column_custom_minimum_width(0, 30)
	t.hide_folding = true
	t.add_theme_constant_override("item_margin", 0)  # nothing is indented: the first column is only the ▶
	t.set_column_clip_content(1, true)
	t.custom_minimum_size = Vector2(200, height)
	t.tooltip_text = tip
	t.add_theme_constant_override("scroll_border", 0)  # (tag_editor.gd drag_scroll does it)
	box.add_child(t)
	return t


static func _fold(box: Node, title: String, tip: String) -> VBoxContainer:
	var f := FoldableContainer.new()
	f.title = title
	f.folded = true
	f.focus_mode = Control.FOCUS_NONE
	f.tooltip_text = tip
	box.add_child(f)
	var inside := VBoxContainer.new()
	f.add_child(inside)
	return inside


func _slider(parent: Node, tip: String) -> HSlider:
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false  # the wheel scrolls the panel
	slider.max_value = 100
	slider.step = 1
	slider.custom_minimum_size = Vector2(80, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = tip
	parent.add_child(slider)
	return slider


# The curve of Foundry's own sliders.
static func _loudness(percent: float) -> float:
	return pow(percent / 100.0, 1.5)


static func _percent(loudness: float) -> float:
	return roundf(pow(clampf(loudness, 0.0, 1.0), 1.0 / 1.5) * 100.0)


# The same without an upper end, for number fields.
static func percent_of(loudness: float) -> float:
	return snappedf(pow(maxf(loudness, 0.0), 1.0 / 1.5) * 100.0, 0.1)


func _seconds(parent: Node, tip: String) -> SpinBox:
	var s := SpinBox.new()
	s.max_value = 10
	s.allow_greater = true  # any number can be typed
	s.step = 0.01
	s.custom_arrow_step = 0.5
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	return s


func _label(parent: Node, t: String) -> Label:
	var l: Label = dm._label(parent, t)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(200, 0)
	return l


# ---------------------------------------------------------------- playlists and their tracks

func _list_of(id: String) -> Dictionary:
	for l in lists:
		if l["id"] == id:
			return l
	return {}


func _list_plays(l: Dictionary) -> bool:
	return l["ids"].any(func(id): return entries.get(id, {}).get("playing", false))


func _toggle_list(id: String) -> void:
	var l := _list_of(id)
	if l.is_empty():
		return
	if _list_plays(l):
		_do("list-stop", {"id": id})
	elif l["ids"].is_empty():
		_say("%s is empty. Add sounds to it first." % l["name"])
	else:
		_say("")
		_do("list-play", {"id": id, "with": _tracks if id == _list and l["way"] == "hand" else []})


func _toggle_track(id: String) -> void:
	var e: Dictionary = entries.get(id, {})
	if e.is_empty():
		return
	_say(_why_not(e["path"]))
	_do("stop" if e["playing"] else "play", {"id": id})


func _free_name() -> String:
	var n := 1
	while lists.any(func(l): return l["name"] == ("New playlist" if n == 1 else "New playlist %d" % n)):
		n += 1
	return "New playlist" if n == 1 else "New playlist %d" % n


func _rename() -> void:
	var l := _list_of(_list)
	var text := _list_name.text.strip_edges()
	if l.is_empty() or str(_list_name.get_meta("list", "")) != _list or text == l["name"]:
		return
	if text == "":
		_list_name.text = l["name"]
		return
	l["name"] = text
	_do("list-set", {"id": _list, "name": text})
	_dirty = true


func _ask_delete() -> void:
	var l := _list_of(_list)
	if l.is_empty():
		return
	_ask.set_meta("list", _list)
	_ask.dialog_text = "Delete the playlist \"%s\" with its %d tracks, here and in Foundry? This can't be undone.\nThe sound files stay in Foundry." % [l["name"], l["ids"].size()]
	_ask.popup_centered()


func _why_not(path: String) -> String:
	if not Sounds.playable(path):
		return "The game can't play .%s files, only .ogg, .mp3 and .wav." % Sounds.extension(path)
	return "It couldn't be downloaded or played." if bad.has(path) else ""


# The picked tracks, one after the other.
func _with_tracks(act: Callable) -> void:
	if _tracks.is_empty():
		_say("Pick a track in a playlist first.")
		return
	_say("")
	for id in _tracks:
		if entries.has(id):
			act.call(entries[id])


func _set_tracks(change: Dictionary) -> void:
	for id in _tracks:
		_do("set", {"id": id}.merged(change))


func _on_tracks_picked() -> void:
	if _syncing:
		return
	_tracks.clear()
	var it := _track_tree.get_next_selected(null)
	while it != null:
		_tracks.append(str(it.get_metadata(1)))
		it = _track_tree.get_next_selected(it)
	_show_tracks_picked()


func _show_tracks_picked() -> void:
	_tracks = _tracks.filter(func(id): return entries.has(id))
	var none := _tracks.is_empty()
	_track_box.get_parent().visible = not none
	_remove_button.disabled = none
	_copy_button.disabled = none or lists.size() < 2
	_syncing = true
	_own_fade.disabled = none
	_own_fade.button_pressed = false
	if not none:
		var e: Dictionary = entries[_tracks[0]]
		_track_name.text = e["name"] if _tracks.size() == 1 else "%d tracks" % _tracks.size()
		_track_loop.button_pressed = e["loop"]
		_own_fade.button_pressed = e["f"] != null
		for f in [e["f"], e["lf"], _usual.value]:
			if f != null:
				_fade.value = f
				break
	_fade.editable = _own_fade.button_pressed
	_syncing = false


static func _bar(tree: Tree) -> VScrollBar:
	for c in tree.get_children(true):
		if c is VScrollBar:
			return c
	return null


static func _scroll_of(tree: Tree) -> float:
	return _bar(tree).value


static func _scroll_back(tree: Tree, v: float) -> void:
	_bar(tree).set_deferred("value", v)


# ---------------- Dragging tracks

func _drag_tracks(at: Vector2) -> Variant:
	var it := _track_tree.get_item_at_position(at)
	if it == null or _track_tree.get_column_at_position(at) != 1:
		return null
	var id := str(it.get_metadata(1))
	var ids: Array = _shown_tracks().filter(func(i): return i in _tracks) if id in _tracks else [id]
	var l := Label.new()
	l.text = entries[ids[0]]["name"] if ids.size() == 1 else "%d tracks" % ids.size()
	_track_tree.set_drag_preview(l)
	return {"tracks": ids, "list": _list}


func _can_drop_on_tracks(_at: Vector2, data: Variant) -> bool:
	if not data is Dictionary or not data.has("tracks") or _list == "" or data["list"] != _list:
		return false
	_track_tree.drop_mode_flags = Tree.DROP_MODE_INBETWEEN
	return true


func _drop_on_tracks(at: Vector2, data: Variant) -> void:
	var ids: Array = data["tracks"]
	var all: Array = _list_of(_list)["ids"]
	var y := at.y + _track_tree.get_scroll().y
	var place := 0  # after every row whose middle is above the mouse
	for row in _track_tree.get_root().get_children():
		var r := _track_tree.get_item_area_rect(row)
		if y > r.position.y + r.size.y / 2.0:
			place = all.find(str(row.get_metadata(1))) + 1
	var now: Array = all.slice(0, place).filter(func(i): return not i in ids) + ids + all.slice(place).filter(func(i): return not i in ids)
	if now == all:
		return
	_list_of(_list)["ids"] = now
	_do("list-order", {"id": _list, "ids": now})
	_dirty = true


# Files or folders dropped on the game while this window is open.
func _on_dropped(dropped: PackedStringArray) -> void:
	if not dm.active or not _track_tree.is_visible_in_tree():
		return
	dm.uploader.add("sound", dropped, {"list": _list})


# How an upload goes and which files failed; shows only while there is something to say.
func upload_line(parent: Node) -> void:
	var box := VBoxContainer.new()
	box.visible = false
	parent.add_child(box)
	var label := _label(box, "")
	var row := HBoxContainer.new()
	box.add_child(row)
	var bar := ProgressBar.new()
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 10)
	bar.tooltip_text = "How much of the files is in Foundry."
	row.add_child(bar)
	var stop: Button = dm._button(row, "Cancel", func():
		if dm.uploader.busy():
			dm.uploader.cancel()
		else:
			dm.uploader.forget())
	_upload_lines.append({"box": box, "label": label, "bar": bar, "stop": stop})


func show_upload() -> void:
	var up = dm.uploader
	for l in _upload_lines:
		l["box"].visible = up.kind() == "sound" and (up.busy() or not up.failures.is_empty())
		l["label"].text = up.report()
		l["bar"].visible = up.busy()
		l["bar"].value = up.part() * 100.0
		l["stop"].text = "Cancel" if up.busy() else "OK"
		l["stop"].tooltip_text = "Leaves out the files that aren't in Foundry yet." if up.busy() else "Takes this note away."


# A sound file is in Foundry now. target says what it was for: {list} a playlist ("" = a new
# one), {layer} the game's own playlist of that layer, {tool: true} the Sound tool, {line: true} a SOUND line.
func on_file(file: String, path: String, target: Dictionary) -> void:
	if not path in files:
		files.append(path)
		files.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
		dm.fx_panel.fill_sounds()
	var first: bool = not target.has("first")
	target["first"] = target.get("first", path)
	if target.has("tool"):
		if first:
			dm.fx_panel.use_sound_file(path)
		return
	if target.has("line"):
		dm.refresh_template(path if first else "")
		return
	var more := {"path": path, "name": file.get_file().get_basename()}
	if target.has("layer"):
		_do("add", more.merged({"layer": target["layer"], "ask": "line" if first else ""}))
	elif target["list"] == "" or (_list_of(target["list"]).is_empty() and target["list"] != _want_list):
		target.get_or_add("wait", []).append(more)  # until its playlist is there
		if target["wait"].size() == 1:
			_new_for = target
			_do("list-new", {"name": _free_name(), "layer": "music", "ask": "files"})
	else:
		_do("add", more.merged({"list": target["list"]}))


# How a script calls a sound: MUSIC "Tavern", with its playlist if the name alone
# isn't enough.
func script_name(e: Dictionary) -> String:
	if e["name"].contains("\""):
		return "\"%s\"" % e["path"]
	var twins := entries.values().filter(func(o): return o["name"].nocasecmp_to(e["name"]) == 0 and o["layer"] == e["layer"] and not o["c"])
	return "\"%s\"" % e["name"] + (" FROM \"%s\"" % e["list"] if twins.size() > 1 and not e["list"].contains("\"") else "")


# What a script line can name: [[text for a list, how the line writes it]]. kind: "MUSIC",
# "AMBIENCE" or "SOUND".
func script_choices(kind: String) -> Array:
	if kind == "SOUND":
		return Sounds.BUILT_IN.map(func(s): return [s.capitalize(), s]) + files.map(func(f): return [f.get_file().get_basename(), f])
	var layer := kind.to_lower()
	var out := lists.filter(func(l): return l["layer"] == layer and not l["name"].contains("\"") and not entries.values().any(func(e): return e["name"].nocasecmp_to(l["name"]) == 0 and not e["c"])) \
			.map(func(l): return ["Playlist: " + l["name"], "\"%s\"" % l["name"]])
	var own := entries.values().filter(func(e): return e["layer"] == layer and not e["c"])
	own.sort_custom(func(a, b): return (a["name"] + a["id"]).naturalnocasecmp_to(b["name"] + b["id"]) < 0)
	return out + own.map(func(e): return ["%s  (%s)" % [e["name"], e["list"]], script_name(e)])


# ---------------------------------------------------------------- rows

# One sound: its name and Stop / Remove, below them its volume and, in a scene's mix,
# Loop (in a list that plays in order: Up). A whole playlist has only the first line.
func _row(box: Node, key: String, off: String, on_off: Callable, on_volume := Callable(), on_loop := Callable(), on_up := Callable()) -> void:
	var top := HBoxContainer.new()
	box.add_child(top)
	var name_label := Label.new()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP  # shows its tooltip
	name_label.custom_minimum_size = Vector2(90, 0)
	top.add_child(name_label)
	dm._button(top, off, on_off).tooltip_text = "Takes it off this list; it stays in Foundry." if off == "Remove" else "Stops it for everyone."
	_rows[key] = {"slider": null, "pct": null, "loop": null, "name": name_label}
	if not on_volume.is_valid():
		return
	var low := HBoxContainer.new()
	box.add_child(low)
	var slider := _slider(low, "Volume, for everyone")
	var pct := Label.new()
	pct.custom_minimum_size = Vector2(46, 0)
	low.add_child(pct)
	var loop: CheckBox = null
	if on_up.is_valid():
		dm._button(low, "Up", on_up).tooltip_text = "One place earlier in the list."
	elif on_loop.is_valid():
		loop = CheckBox.new()
		low.add_child(loop)
		loop.toggled.connect(func(b: bool):
			if not _syncing:
				on_loop.call(b))
		loop.text = "Loop"
		loop.focus_mode = Control.FOCUS_NONE
		loop.tooltip_text = "On: starts over at its end. Off: ends there; in a playlist that plays one by one, the next track follows."
	slider.value_changed.connect(func(v: float):
		pct.text = "%d %%" % int(v)
		if not _syncing:
			on_volume.call(_loudness(v)))
	_rows[key].merge({"slider": slider, "pct": pct, "loop": loop}, true)


func _show_row(key: String, title: String, path: String, v: float, loop: bool) -> void:
	var r: Dictionary = _rows[key]
	var why := _why_not(path)
	r["name"].text = title + ("" if why == "" else "  (can't play)")
	r["name"].tooltip_text = path if why == "" else path + "\n" + why
	if r["slider"] == null:
		return
	_syncing = true
	r["slider"].value = _percent(v)
	r["pct"].text = "%d %%" % int(r["slider"].value)
	if r["loop"] != null:
		r["loop"].button_pressed = loop
	_syncing = false


# Empties the boxes when other rows are due; true if they must be made anew.
func _reshape(what: String, keys: Array, boxes: Array) -> bool:
	var text := JSON.stringify(keys)
	if _shape.get(what) == text:
		return false
	_shape[what] = text
	for k in _rows.keys():
		if str(k).begins_with(what + ":"):
			_rows.erase(k)
	for b in boxes:
		for c in b.get_children():
			b.remove_child(c)
			c.queue_free()
	return true


func _combat_part(box: VBoxContainer, which: String, title: String, tip: String, on_toggle: Callable) -> void:
	var on := CheckBox.new()
	on.text = title
	on.tooltip_text = tip
	on.focus_mode = Control.FOCUS_NONE
	on.toggled.connect(func(b: bool):
		if not _syncing:
			on_toggle.call(b))
	box.add_child(on)
	var body := VBoxContainer.new()
	box.add_child(body)
	var row: Container = HBoxContainer.new()
	body.add_child(row)
	dm._label(row, "Goes")
	var mode := OptionButton.new()
	mode.focus_mode = Control.FOCUS_NONE
	mode.fit_to_longest_item = false
	mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for o in COMBAT_MODES:
		mode.add_item(o[1])
	mode.tooltip_text = "How the combat music goes through its tracks.\nShuffle: all of them in a random order, then all again in another.\nIn order, once: silence after the last one, until the fight ends."
	mode.item_selected.connect(func(i: int): _change_combat(which, func(c): c["mode"] = COMBAT_MODES[i][0]))
	row.add_child(mode)
	var rows := VBoxContainer.new()
	body.add_child(rows)
	row = HFlowContainer.new()
	box.add_child(row)
	var where := "all fights" if which == "world" else "fights here"
	dm._button(row, "Add picked tracks to " + where, func(): _with_tracks(_add_to_combat.bind(which))).tooltip_text = \
		"The tracks picked in a playlist. They can also play outside fights."
	dm._button(row, "Add picked playlist to " + where, func(): _with_list(func(e): _add_to_combat(e, which))).tooltip_text = "All tracks of the playlist picked in this window."
	_combat[which] = {"on": on, "body": body, "mode": mode, "rows": rows}
	_fill_combat(which)


func _combat_of(which: String):
	return world_combat if which == "world" else dm.view.combat


func _fill_combat(which: String) -> void:
	if not _combat.has(which):
		return
	var c = _combat_of(which)
	var ui: Dictionary = _combat[which]
	_syncing = true
	ui["on"].button_pressed = c != null and c.get("on", true)
	for i in COMBAT_MODES.size():
		if c != null and COMBAT_MODES[i][0] == c["mode"]:
			ui["mode"].select(i)
	_syncing = false
	ui["body"].visible = c != null
	var list: Array = c["list"] if c != null else []
	if _reshape("combat " + which, list.map(func(m): return m["s"]) + [""], [ui["rows"]]):
		for i in list.size():
			# By its place in the list, as in the scene's mix.
			_row(ui["rows"], "combat %s:%d" % [which, i], "Remove",
				func(): _change_combat(which, func(k): k["list"].remove_at(i)),
				func(v): _combat_volume(which, i, snappedf(v, 0.0001)), Callable(),
				func(): _change_combat(which, func(k): k["list"].insert(maxi(i - 1, 0), k["list"].pop_at(i))))
		if list.is_empty():
			_label(ui["rows"], "No tracks yet: pick some in a playlist, then press the button below.").modulate.a = 0.6
	for i in list.size():
		var m: Dictionary = list[i]
		_show_row("combat %s:%d" % [which, i], "%d. %s" % [i + 1, m["n"] if m["n"] != "" else str(m["s"]).get_file().get_basename()], m["s"], m["v"], false)


func _change_combat(which: String, change: Callable) -> void:
	if _combat_of(which) == null:
		return
	change.call(_combat_of(which))
	if which == "world":
		_set_world({})
	else:
		_fill_combat.call_deferred(which)  # deferred: the button that was pressed may go


func _combat_volume(which: String, i: int, v: float) -> void:
	_change_combat(which, func(k): k["list"][i]["v"] = v)
	if which == "own" and dm.players_on(dm.loaded_scene):  # it may be playing now
		for e in entries.values():
			if e["c"] and e["playing"] and e["path"].uri_decode() == str(_combat_of(which)["list"][i]["s"]).uri_decode():
				_volume("track", e["id"], v)


func _set_world(more: Dictionary) -> void:
	world_combat.merge(more, true)
	_combat_out = true
	_combat_held = Time.get_ticks_msec() + 700
	_fill_combat.call_deferred("world")


func _add_to_combat(e: Dictionary, which: String) -> void:
	if which == "own" and dm.view.combat == null:
		dm.view.combat = {"mode": "shuffle", "list": []}
	if _combat_of(which)["list"].any(func(m): return m["s"] == e["path"]):
		_say("%s is in there already." % e["name"])
		return
	_change_combat(which, func(c): c["list"].append({"id": e["id"], "s": e["path"], "n": e["name"], "v": snappedf(e["v"], 0.0001)}))


func _scene_set(i: int, key: String, v) -> void:
	if dm.view.mix != null and i < dm.view.mix.size():
		dm.view.mix[i][key] = v
		# The players are on this scene and it plays: they hear the change at once.
		var id := str(dm.view.mix[i].get("id", ""))  # (a whole playlist has none)
		if key == "v" and dm.players_on(dm.loaded_scene) and entries.get(id, {}).get("playing", false):
			_volume("track", id, v, true)
		if _listen == "mix":
			_listen_to("mix")


func _scene_remove(i: int) -> void:
	if dm.view.mix != null and i < dm.view.mix.size():
		dm.view.mix.remove_at(i)
		sync_scene()


static func _scene_entry(e: Dictionary) -> Dictionary:
	return {"id": e["id"], "s": e["path"], "n": e["name"], "l": e["layer"], "v": snappedf(e["v"], 0.0001), "loop": 1 if e["loop"] else 0}


func _add_to_scene(e: Dictionary) -> void:
	var mix: Array = dm.view.mix if dm.view.mix != null else []
	mix = mix.filter(func(m): return m.get("id") != e["id"])
	mix.append(_scene_entry(e))
	dm.view.mix = mix
	sync_scene()


func _take_live() -> void:
	var mix := []
	for e in entries.values().filter(func(o): return o["playing"] and not o["c"]):
		var l := _list_of(e["p"])
		if not l.is_empty() and l["way"] in ["order", "shuffle"]:
			if not mix.any(func(m): return m.get("p") == l["id"]):
				mix.append(_list_entry(l))
		else:
			mix.append(_scene_entry(e))
	dm.view.mix = mix
	sync_scene()


static func _list_entry(l: Dictionary) -> Dictionary:
	return {"p": l["id"], "n": l["name"], "l": "ambience" if l["layer"] == "ambience" else "music"}


# Every track of the picked playlist.
func _with_list(act: Callable) -> void:
	if _list == "":
		_say("Make a playlist first.")
		return
	_say("")
	for id in _list_of(_list)["ids"]:
		if entries.has(id):
			act.call(entries[id])


# ---------------------------------------------------------------- listening, only the GM

# "" = back to what everybody hears, "mix" = the scene's mix, else a sound's id.
func _listen_to(what: String) -> void:
	_listen = what
	var list := []
	if what == "mix":
		for m in (dm.view.mix if dm.view.mix != null else []):
			if m.has("p"):
				var l := _list_of(m["p"])
				for id in l.get("ids", []) if l.get("way") == "all" else l.get("ids", []).slice(0, 1):
					list.append(_heard(entries[id]))
				continue
			list.append({"id": m["id"] + m["s"], "path": m["s"], "layer": m["l"], "v": m["v"], "loop": m["loop"] == 1})
	elif entries.has(what):
		list.append(_heard(entries[what]))
	ear.sounds = live.sounds
	ear.set_list(list)
	live.hushed = what != ""
	if _listen_mix != null:
		_listen_mix.text = "Stop listening" if what == "mix" else "Listen to all of it"
	_listen_button.text = "Stop listening" if what != "" and what != "mix" else "Listen"


static func _heard(e: Dictionary) -> Dictionary:
	return {"id": e["id"], "path": e["path"], "layer": e["layer"], "v": e["v"], "loop": e["loop"]}


func stop_listening() -> void:
	if _listen != "":
		_listen_to("")


# ---------------------------------------------------------------- the rules bot

func _stop_all() -> void:
	stop_listening()
	_out.clear()
	_say("")
	_do("stopAll")


# A volume of a sound placed in the scene, while it is being changed (dm_mode.gd): players
# hear it at once; the scene itself is saved when the mouse is released.
func sound_level(i: int) -> void:
	_levels[i] = float(dm.view.sounds[i]["v"])


# The same for all of a kind in the scene, and for its rain and wind: "weather" = the scene's own,
# "weather-now" = what a script or the GM made of it for now.
func scene_level(kind: String, v: float) -> void:
	_scene_out[kind] = v


# An undo: players heard the volumes at once, maybe before they were saved, so they get these at once too.
func levels_again(was: Dictionary, now: Dictionary) -> void:
	for k in _scene_sliders:
		var v: float = now.get("vol", {}).get(k, 1.0)
		if v != was.get("vol", {}).get(k, 1.0):
			scene_level(k, v)
	var rain: float = now.get("weather", {}).get("v", 1.0)
	if rain != was.get("weather", {}).get("v", 1.0):
		scene_level("weather", rain)
	for i in dm.view.sounds.size():
		if i < was["sounds"].size() and was["sounds"][i]["v"] != dm.view.sounds[i]["v"]:
			sound_level(i)


func _do(what: String, more := {}) -> void:
	_asked = Time.get_ticks_msec()
	_say("")
	dm.send.call({"type": "music-do", "what": what}.merged(more))


func on_message(msg: Dictionary) -> void:
	if msg.get("fade") is float or msg.get("fade") is int:
		_syncing = true
		_usual.value = msg["fade"]
		_syncing = false
	if msg.get("combat") is Dictionary and Time.get_ticks_msec() > _combat_held:
		world_combat = SceneView.clean_combat(msg["combat"])
		world_combat["on"] = bool(msg["combat"].get("on", true))
		_fill_combat("world")
	if msg.get("lists") is Array:
		lists.clear()
		for l in msg["lists"]:
			if l is Dictionary:
				lists.append({"id": str(l.get("id", "")), "name": str(l.get("name", "")), "layer": str(l.get("layer", "")), "way": str(l.get("way", "")), "v": float(l.get("v", 1.0)), "ids": Array(l.get("ids", []))})
		lists.sort_custom(func(a, b): return (a["name"] + a["id"]).naturalnocasecmp_to(b["name"] + b["id"]) < 0)
		for l in lists:  # what is being moved here stays as it is
			if not _free("list", l["id"]) and _rows.has("list:" + l["id"]):
				l["v"] = _loudness(_rows["list:" + l["id"]]["slider"].value)
	if _want_list != "" and not _list_of(_want_list).is_empty():
		_pick_list(_want_list)
		_want_list = ""
	match str(msg.get("type", "")):
		"levels":
			for k in _level_sliders:
				if _free("all", k):
					_level_sliders[k].set_value_no_signal(_percent(float(msg.get(k, 1.0))))
			return
		"sound-files":
			picker.on_message(msg)
			return
		"hush":
			hushed = bool(msg.get("on", false))
			_hush_button.visible = hushed
		"music-list":
			entries.clear()
			files = Array(msg.get("files", []))
			dm.fx_panel.fill_sounds()
			_take(msg.get("list", []))
		"music-changed":
			for id in msg.get("gone", []):
				entries.erase(str(id))
			_take(msg.get("list", []))
		"music-made":
			_want_list = str(msg.get("id", ""))  # picked as soon as it comes with the lists
			if str(msg.get("ask", "")) == "files":
				_new_for["list"] = _want_list
				for m in _new_for.get("wait", []):
					_do("add", m.merged({"list": _want_list}))
				_new_for = {}
		"music-added":
			_take([msg.get("entry")])
			if str(msg.get("ask", "")) == "line" and msg.get("entry") is Dictionary:
				dm.refresh_template(script_name(entries[str(msg["entry"]["id"])]))
	picker.refresh()
	_show_now()
	_dirty = true
	sync_scene_names()


# A mix can name a playlist that is there only now, or has another name.
func sync_scene_names() -> void:
	if dm.view.mix != null and dm.view.mix.any(func(m): return m.has("p")):
		for m in dm.view.mix:
			if m.has("p") and not _list_of(m["p"]).is_empty():
				m["n"] = _list_of(m["p"])["name"]
		sync_scene()


func _take(list) -> void:
	for e in list if list is Array else []:
		if e is Dictionary and str(e.get("id", "")) != "":
			if entries.has(str(e["id"])) and not _free("track", str(e["id"])):
				e["v"] = entries[str(e["id"])]["v"]  # it is being moved here
			entries[str(e["id"])] = {"id": str(e["id"]), "p": str(e.get("p", "")), "path": str(e.get("path", "")), "name": str(e.get("name", "")), "list": str(e.get("list", "")),
				"layer": "music" if str(e.get("layer", "")) == "music" else "ambience", "v": float(e.get("v", 0.0)),
				"loop": bool(e.get("loop", false)), "playing": bool(e.get("playing", false)), "c": bool(e.get("c", false)), "f": e.get("f"), "lf": e.get("lf")}
	_dirty = true
	_show_now()


# A sound of what everybody hears did or didn't play on this computer.
func on_played(id: String, ok: bool) -> void:
	var path := str(entries.get(id, {}).get("path", ""))
	if path == "" or bad.has(path) != ok:
		return
	if ok:
		bad.erase(path)
	else:
		bad[path] = true
	_dirty = true
	_show_now()


func _say(text: String) -> void:
	_said.text = text
	_said.visible = text != ""


# An error of the rules bot: ours if we just asked for something.
func show_error(text: String) -> void:
	if Time.get_ticks_msec() - _asked < 5000:
		_say(text)


func reset() -> void:
	stop_listening()
	entries.clear()
	lists.clear()
	files.clear()
	_list = ""
	_want_list = ""
	_tracks.clear()
	_levels.clear()
	hushed = false
	_hush_button.visible = false
	bad.clear()
	_out.clear()
	_held.clear()
	picker.found.clear()
	picker.hide()
	_dirty = true
	_show_now()


func _process(delta: float) -> void:
	TagEditor.drag_scroll(_track_tree, delta)
	if _dirty and not get_viewport().gui_is_dragging():
		_dirty = false
		_fill_lists()
		if _name_new and not _list_of(_list).is_empty() and _list_name.is_visible_in_tree() and _list_of(_list)["ids"].is_empty() and _list_name.text.begins_with("New playlist"):
			_name_new = false
			_list_name.grab_focus()
			_list_name.select_all()
	_levels_wait -= delta
	if not (_levels.is_empty() and _scene_out.is_empty()) and _levels_wait <= 0.0:
		_levels_wait = SEND_EVERY
		for k in _scene_out:
			if dm.loaded_scene != "":
				dm.send.call({"type": "scene-level", "scene": dm.loaded_scene, "kind": k, "v": _scene_out[k]})
		_scene_out.clear()
		for i in _levels:
			if i < dm.view.sounds.size() and dm.loaded_scene != "":
				dm.send.call({"type": "sound-level", "scene": dm.loaded_scene, "i": i, "s": dm.view.sounds[i]["s"], "v": _levels[i]})
		_levels.clear()
	_out_wait -= delta
	if _out_wait <= 0.0 and _combat_out:
		_combat_out = false
		_out_wait = SEND_EVERY
		_combat_held = Time.get_ticks_msec() + 700
		_do("combat", world_combat)
	if _out_wait <= 0.0 and not _out.is_empty():
		_out_wait = SEND_EVERY
		for o in _out.values():
			dm.send.call({"type": "music-level", o[0]: o[1], "v": o[2], "here": o[3]})
		_out.clear()
	_own_wait -= delta
	if _own_wait <= 0.0:
		_own_wait = 0.5
		_check_own()
		_show_rain()
		_fill_choices()  # the players may have come here or gone
		_show_now()
