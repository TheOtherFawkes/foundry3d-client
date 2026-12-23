extends Node
# The Music window. In both modes, for everybody at once: Stop all, what plays now with its
# volumes, and Foundry's playlists: make, rename, delete, play, order and fill them. Any
# number of them play at the same time (rules-bot/music.js).
# Folded away below: the fade times, the combat music (Play mode: the world's; Scene mode:
# the scene's own) and, in Scene mode, what starts with the scene (scene_view.gd mix).
# Files from this computer: asset_upload.gd sends them one after the other, on_file puts
# each where it was meant to go.

const Sounds := preload("res://sounds.gd")
const MixPlayer := preload("res://mix_player.gd")
const SceneView := preload("res://scene_view.gd")
const TagEditor := preload("res://tag_editor.gd")
const COMBAT_MODES := [["shuffle", "Shuffle"], ["loop", "In order, over and over"], ["once", "In order, once"], ["one", "Only the first track, over and over"]]
const WAYS := [["order", "In order, over and over", "One track after the other, then from the top again."],
	["shuffle", "Shuffled", "One track after the other, in a random order."],
	["all", "All at once", "Every track plays together: for ambience made of layers."],
	["hand", "Each on its own", "Play starts the tracks picked below. They add up, and nothing follows by itself."]]
const SEND_EVERY := 0.1        # seconds between a slider's steps on their way to Foundry

var dm                          # dm_mode.gd
var live: MixPlayer             # set by main: what everybody hears
var ear: MixPlayer              # what only the GM hears (Listen)
var entries := {}               # id -> {id, path, name, list, layer, v, loop, playing}: every sound in Foundry's playlists
var bad := {}                   # path -> true: this computer couldn't play it

var lists: Array = []           # Foundry's playlists: {id, name, layer: "music" | "ambience" | "mixed", way, ids: tracks in order}
var files: Array = []           # paths of the sound files sent from this game, for placed sounds and SOUND lines
var hushed := false             # Stop all: placed sounds and rain are silent too
var _list := ""                 # the picked playlist's id, "" = all sounds
var _tracks: Array = []         # the picked tracks' ids
var _want_list := ""            # a new playlist, to be picked as soon as it is there
var _first := true              # no playlist was picked yet
var _name_new := false          # the playlist that comes next was just made here: its name is typed first

var _hush_button: Button
var _live_rows: VBoxContainer
var _list_tree: Tree
var _list_box: VBoxContainer    # what belongs to the picked playlist
var _list_name: LineEdit
var _play_button: Button
var _layer_buttons := {}        # "music" / "ambience" -> Button
var _way: OptionButton
var _delete_button: Button
var _track_tree: Tree
var _track_hint: Label
var _search: LineEdit
var _remove_button: Button
var _copy_button: MenuButton
var _track_box: VBoxContainer   # what belongs to the picked tracks
var _track_name: Label
var _track_slider: HSlider
var _track_pct: Label
var _track_loop: CheckBox
var _own_fade: CheckBox
var _fade: SpinBox
var _listen_button: Button
var _said: Label
var _ask: ConfirmationDialog
var _upload_lines: Array = []   # {box, label, bar, cancel}: how an upload goes, wherever one can start

var _new_for := {}              # files that wait for the playlist made for them (on_file)
var _levels := {}               # place in the scene's sounds -> volume on its way to the players
var _levels_wait := 0.0
var _scene_rows: VBoxContainer
var _own_mix: CheckBox
var _rows := {}                 # "live:<id>" or "scene:<n>" -> {slider, pct, loop, name}
var _shape := {}                # "live" / "scene" -> which rows are there, as text
var _out := {}                  # id -> loudness on its way to Foundry
var _out_wait := 0.0
var _held := {}                 # id -> msec until which Foundry's echo doesn't move its slider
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


func build(owner_dm, box: VBoxContainer, play_box: VBoxContainer, scene_box: VBoxContainer) -> void:
	dm = owner_dm
	ear = MixPlayer.new()
	add_child(ear)
	ear.failed.connect(func(_id): _say("That sound can't be played in the game."))
	_ask = ConfirmationDialog.new()
	_ask.title = "Delete playlist"
	_ask.ok_button_text = "Delete"
	_ask.confirmed.connect(func(): _do("list-delete", {"id": _ask.get_meta("list")}))
	add_child(_ask)
	get_window().files_dropped.connect(_on_dropped)

	var row: Container = HFlowContainer.new()
	box.add_child(row)
	dm._button(row, "■ Stop all", _stop_all).tooltip_text = "Silence on every screen: music, ambience, sounds placed in the scene, rain, and sounds that triggers play."
	_hush_button = dm._button(row, "Scene sounds back on", func(): _do("hush", {"on": false}))
	_hush_button.tooltip_text = "Sounds placed in the scene and the rain are silent since Stop all. This brings them back; so does showing a scene to the players."
	_hush_button.visible = false
	upload_line(box)
	_said = _label(box, "")
	_said.visible = false
	_label(box, "PLAYING NOW")
	_live_rows = VBoxContainer.new()
	box.add_child(_live_rows)
	box.add_child(HSeparator.new())
	_build_lists(box)
	_build_tracks(box)

	var fades := _fold(box, "Fades", "How sounds come in and go out.")
	row = HFlowContainer.new()
	fades.add_child(row)
	var l: Label = dm._label(row, "Usual fade (s)")
	_usual = _seconds(row, "Seconds that sounds take to fade in when they start and out when they stop; music crossfades. 0 = they cut.\nFor every sound without a fade time of its own in Foundry (or in its playlist there).\nAmbience that plays only once starts at once.")
	l.tooltip_text = _usual.tooltip_text
	_usual.value_changed.connect(func(v: float):
		if not _syncing:
			_do("usual", {"v": v}))
	row = HFlowContainer.new()
	fades.add_child(row)
	_own_fade = CheckBox.new()
	_own_fade.text = "Own fade of the picked tracks (s)"
	_own_fade.focus_mode = Control.FOCUS_NONE
	_own_fade.tooltip_text = "On: the picked tracks fade in and out in their own time, also into their end when they don't loop.\nOff: in the time of their playlist in Foundry, or else in the usual one.\nKept in Foundry as the sound's fade duration."
	row.add_child(_own_fade)
	_fade = _seconds(row, "Seconds the picked tracks take to fade in and out. 0 = they cut.")
	_own_fade.toggled.connect(func(on: bool):
		if not _syncing:
			_set_tracks({"fade": _fade.value if on else null}))
	_fade.value_changed.connect(func(v: float):
		if not _syncing:
			_set_tracks({"fade": v}))

	dm._button(play_box, "Play the scene's mix", _play_scene_mix).tooltip_text = \
		"In place of what plays: the music and ambience saved with the scene the players are on (made in Scene mode, Music)."
	_combat_part(_fold(play_box, "Combat music", "Music that starts by itself when turns begin."), "world", "Fights have their own music",
		"On: these tracks start by themselves when turns begin, in place of the music that plays; it comes back when the fight ends.\nOther music started during a fight, by you or a script, plays instead of them until it ends.\nA scene can have its own tracks (Scene mode, Music). Off: fights leave the music alone, in every scene.",
		func(on: bool): _set_world({"on": on}))

	var mix := _fold(scene_box, "Starts with this scene", "What begins to play when this scene is shown to the players.")
	_own_mix = CheckBox.new()
	_own_mix.text = "This scene has its own mix"
	_own_mix.tooltip_text = "On: showing the scene to the players starts this mix in place of what plays (an empty mix is silence).\nOff: what plays goes on."
	_own_mix.focus_mode = Control.FOCUS_NONE
	_own_mix.toggled.connect(func(on: bool):
		if not _syncing:
			dm.view.mix = [] if on else null
			sync_scene())
	mix.add_child(_own_mix)
	_scene_rows = VBoxContainer.new()
	mix.add_child(_scene_rows)
	row = HFlowContainer.new()
	mix.add_child(row)
	dm._button(row, "Add picked playlist", _add_list_to_scene).tooltip_text = "The playlist picked above starts with this scene."
	dm._button(row, "Add picked tracks", func(): _with_tracks(_add_to_scene)).tooltip_text = "The tracks picked above start with this scene, with their own volumes here."
	dm._button(row, "Take over what plays now", _take_live).tooltip_text = "Makes what everybody hears now, with its volumes, this scene's mix."
	_listen_mix = dm._button(row, "Listen to the mix", func(): _listen_to("" if _listen == "mix" else "mix"))
	_listen_mix.tooltip_text = "Only you hear it, in place of what the players hear."
	_combat_part(_fold(scene_box, "This scene's combat music", "Its own tracks for fights, in place of the world's."), "own", "It has its own combat music",
		"On: a fight in this scene plays these tracks instead of the world's combat music (an empty list: the music goes on as it is).\nOff: the world's (Play mode, Music).",
		func(on: bool):
			dm.view.combat = {"mode": "shuffle", "list": []} if on else null
			sync_scene())
	sync_scene()
	_fill_live()
	_dirty = true


func _build_lists(box: VBoxContainer) -> void:
	var row: Container = HFlowContainer.new()
	box.add_child(row)
	dm._label(row, "PLAYLISTS").size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dm._button(row, "New playlist", func():
		_name_new = true
		_do("list-new", {"name": _free_name(), "layer": "music"})).tooltip_text = "Makes an empty playlist. Give it a name, then add files or tracks to it."
	_list_tree = _tree(box, 130, "Click a playlist to see its tracks; click its ▶ or ■ to play or stop it. Drop tracks on one to put them in there too.")
	_list_tree.item_selected.connect(func():
		if not _syncing:
			_pick_list(str(_list_tree.get_selected().get_metadata(1))))
	_list_tree.item_activated.connect(func(): _toggle_list(_list))
	_list_tree.gui_input.connect(func(e: InputEvent):
		var id = _pressed_first(_list_tree, e)
		if id is String and id != "":
			_toggle_list(id))
	_list_tree.set_drag_forwarding(func(_at): return null, _can_drop_on_list, _drop_on_list)

	_list_box = VBoxContainer.new()
	box.add_child(_list_box)
	_play_button = dm._button(_list_box, "▶ Play", func(): _toggle_list(_list))
	_play_button.set_meta("id", "play")  # (its text has the playlist's name)
	_play_button.tooltip_text = "Plays or stops this playlist for everyone. Other playlists go on."
	_play_button.custom_minimum_size = Vector2(0, 40)
	_play_button.add_theme_font_size_override("font_size", 18)
	_play_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row = HBoxContainer.new()
	_list_box.add_child(row)
	dm._label(row, "Name")
	_list_name = LineEdit.new()
	_list_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_name.tooltip_text = "The playlist's name, here and in Foundry. Type another one to rename it."
	_list_name.text_submitted.connect(func(_t): _list_name.release_focus())
	_list_name.focus_exited.connect(_rename)
	row.add_child(_list_name)
	_delete_button = dm._button(row, "Delete...", _ask_delete)
	_delete_button.tooltip_text = "Deletes this playlist in Foundry too. The sound files stay."
	row = HFlowContainer.new()
	_list_box.add_child(row)
	dm._label(row, "This is")
	for l in [["music", "Music", "All its tracks are music: they follow the players' own Music volume, and combat music takes their place."],
			["ambience", "Ambience", "All its tracks are ambience: they follow the players' own Ambience volume, and go on during fights."]]:
		var kind: String = l[0]
		var b: Button = dm._button(row, l[1], func():
			_do("list-set", {"id": _list, "layer": kind})
			_dirty = true)
		b.toggle_mode = true
		b.tooltip_text = l[2]
		_layer_buttons[kind] = b
	row = HBoxContainer.new()
	_list_box.add_child(row)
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


func _build_tracks(box: VBoxContainer) -> void:
	var row: Container = HBoxContainer.new()
	box.add_child(row)
	dm._label(row, "TRACKS")
	_search = LineEdit.new()
	_search.placeholder_text = "Search"
	_search.tooltip_text = "Part of a track's name. To look through everything, pick All sounds in the list of playlists."
	_search.clear_button_enabled = true
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t): _dirty = true)
	row.add_child(_search)
	_track_tree = _tree(box, 180, "Click ▶ or ■ to play or stop a track, drag tracks to change their order. Ctrl or Shift picks several.")
	_track_tree.select_mode = Tree.SELECT_MULTI
	_track_tree.multi_selected.connect(func(_i, _c, _s): _on_tracks_picked.call_deferred())
	_track_tree.item_activated.connect(func():
		if not _tracks.is_empty():
			_toggle_track(_tracks[0]))
	_track_tree.gui_input.connect(func(e: InputEvent):
		var id = _pressed_first(_track_tree, e)
		if id is String:
			_toggle_track(id))
	_track_tree.set_drag_forwarding(_drag_tracks, _can_drop_on_tracks, _drop_on_tracks)
	_track_hint = _label(box, "")
	_track_hint.modulate.a = 0.6
	row = HFlowContainer.new()
	box.add_child(row)
	dm._button(row, "Add files...", _add_files).tooltip_text = \
		"Sound files from this computer (.ogg, .mp3, .wav): pick as many as you like, or drop files and folders on the game while this window is open.\nThey go into the picked playlist, one after the other, while you go on working."
	_remove_button = dm._button(row, "Remove", func(): _do("remove", {"ids": _tracks}))
	_remove_button.tooltip_text = "Takes the picked tracks out of this playlist. The files stay in Foundry."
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
	_track_box = VBoxContainer.new()
	box.add_child(_track_box)
	_track_name = _label(_track_box, "")
	row = HBoxContainer.new()
	_track_box.add_child(row)
	_track_slider = _slider(row, "Volume of the picked tracks, for everyone")
	_track_pct = Label.new()
	_track_pct.custom_minimum_size = Vector2(46, 0)
	row.add_child(_track_pct)
	_track_slider.value_changed.connect(func(v: float):
		_track_pct.text = "%d %%" % int(v)
		if not _syncing:
			for id in _tracks:
				_out[id] = _loudness(v))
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
	_listen_button = dm._button(row, "Listen", func():
		if _listen != "" and _listen != "mix":
			_listen_to("")
		else:
			_with_tracks(func(e): _listen_to(e["id"]) if _listen in ["", "mix"] else null))
	_listen_button.tooltip_text = "Only you hear it, in place of what the players hear."


# A list with a ▶ / ■ in front of every row.
func _tree(box: Node, height: float, tip: String) -> Tree:
	var t := Tree.new()
	t.columns = 2
	t.hide_root = true
	t.focus_mode = Control.FOCUS_NONE
	t.set_column_expand(0, false)
	t.set_column_custom_minimum_width(0, 26)
	t.set_column_clip_content(1, true)
	t.custom_minimum_size = Vector2(240, height)
	t.tooltip_text = tip
	t.add_theme_constant_override("scroll_border", 0)  # (tag_editor.gd drag_scroll does it)
	box.add_child(t)
	return t


func _fold(box: Node, title: String, tip: String) -> VBoxContainer:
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
	slider.custom_minimum_size = Vector2(110, 0)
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
	l.custom_minimum_size = Vector2(240, 0)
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
		_say("%s is empty. Add files or tracks to it first." % l["name"])
	else:
		_say("")
		_do("list-play", {"id": id, "with": _tracks if id == _list and l["way"] == "hand" else []})


func _toggle_track(id: String) -> void:
	var e: Dictionary = entries.get(id, {})
	if e.is_empty():
		return
	_say(_why_not(e["path"]))
	_do("stop" if e["playing"] else "play", {"id": id})


# The row whose ▶ / ■ was clicked, or null.
func _pressed_first(tree: Tree, e: InputEvent):
	if not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT):
		return null
	var it := tree.get_item_at_position(e.position)
	return str(it.get_metadata(1)) if it != null and tree.get_column_at_position(e.position) == 0 else null


func _pick_list(id: String) -> void:
	_rename()
	_list = id
	_tracks.clear()
	_dirty = true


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
		_say("Pick a track in the list of tracks first.")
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
	_track_box.visible = not none
	_remove_button.disabled = none
	_copy_button.disabled = none
	_syncing = true
	_own_fade.disabled = none
	_own_fade.button_pressed = false
	if not none:
		var e: Dictionary = entries[_tracks[0]]
		_track_name.text = e["name"] if _tracks.size() == 1 else "%d tracks" % _tracks.size()
		if not _out.has(e["id"]) and Time.get_ticks_msec() > int(_held.get(e["id"], 0)):
			_track_slider.value = _percent(e["v"])
			_track_pct.text = "%d %%" % int(_track_slider.value)
		_track_loop.button_pressed = e["loop"]
		_own_fade.button_pressed = e["f"] != null
		for f in [e["f"], e["lf"], _usual.value]:
			if f != null:
				_fade.value = f
				break
	_fade.editable = _own_fade.button_pressed
	_syncing = false


func _shown_tracks() -> Array:
	var ids: Array
	if _list != "":
		ids = _list_of(_list)["ids"]
	else:
		ids = entries.values().filter(func(e): return not e["c"]).map(func(e): return e["id"])
		ids.sort_custom(func(a, b): return (entries[a]["name"] + entries[a]["list"]).naturalnocasecmp_to(entries[b]["name"] + entries[b]["list"]) < 0)
	var words := _search.text.strip_edges()
	return ids.filter(func(id): return entries.has(id) and (words == "" or entries[id]["name"].containsn(words)))


func _fill_lists() -> void:
	if _list != "" and _list_of(_list).is_empty():
		_list = ""  # it was deleted
	var l := _list_of(_list)
	_syncing = true
	var scroll := _scroll_of(_list_tree)
	_list_tree.clear()
	var root := _list_tree.create_item()
	for o in lists + [{"id": "", "name": "All sounds", "layer": "", "ids": entries.values().filter(func(e): return not e["c"])}]:
		var it := _list_tree.create_item(root)
		var plays: bool = o["id"] != "" and _list_plays(o)
		it.set_text(0, "" if o["id"] == "" else "■" if plays else "▶")
		it.set_selectable(0, false)
		it.set_tooltip_text(0, "Stop it" if plays else "Play it")
		it.set_metadata(1, o["id"])
		it.set_text(1, "%s  (%s%d)" % [o["name"], {"music": "Music, ", "ambience": "Ambience, ", "mixed": "Music and ambience, "}.get(o["layer"], ""), o["ids"].size()])
		it.set_tooltip_text(1, "Every sound in Foundry's playlists" if o["id"] == "" else o["name"])
		if plays:
			it.set_custom_color(1, Color(0.6, 0.9, 0.6))
		if o["id"] == _list:
			it.select(1)
	_scroll_back(_list_tree, scroll)
	_list_box.visible = not l.is_empty()
	if not l.is_empty():
		var on := _list_plays(l)
		_play_button.text = ("■ Stop %s" if on else "▶ Play %s") % l["name"]
		if not _list_name.has_focus() or _list_name.get_meta("list", "") != _list:
			_list_name.text = l["name"]
			_list_name.set_meta("list", _list)
		for k in _layer_buttons:
			_layer_buttons[k].set_pressed_no_signal(l["layer"] == k)
		for i in WAYS.size():
			if WAYS[i][0] == l["way"]:
				_way.select(i)
	var ids := _shown_tracks()
	scroll = _scroll_of(_track_tree)
	_track_tree.clear()
	root = _track_tree.create_item()
	for i in ids.size():
		var e: Dictionary = entries[ids[i]]
		var it := _track_tree.create_item(root)
		var why := _why_not(e["path"])
		it.set_text(0, "■" if e["playing"] else "▶")
		it.set_selectable(0, false)
		it.set_tooltip_text(0, "Stop it" if e["playing"] else "Play it")
		it.set_metadata(1, e["id"])
		var one_by_one: bool = l.get("way", "") in ["order", "shuffle"]
		it.set_text(1, ("%d. %s" % [l["ids"].find(e["id"]) + 1, e["name"]] if not l.is_empty() else "%s  (%s)" % [e["name"], e["list"]]) + ("  (loops)" if one_by_one and e["loop"] else ""))
		it.set_tooltip_text(1, e["name"] + "\n" + e["path"] + ("" if why == "" else "\n" + why))
		if why != "":
			it.set_custom_color(1, Color(0.9, 0.6, 0.4))
		elif e["playing"]:
			it.set_custom_color(1, Color(0.6, 0.9, 0.6))
		if e["id"] in _tracks:
			it.select(1)
	_scroll_back(_track_tree, scroll)
	_syncing = false
	_track_hint.visible = ids.is_empty()
	_track_hint.text = "Nothing found." if _search.text.strip_edges() != "" else \
		"No sounds yet: make a playlist and add files to it." if l.is_empty() else "This playlist is empty: press Add files..., or drop sound files here."
	_remove_button.visible = not l.is_empty()
	_show_tracks_picked()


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
	if it == null or _track_tree.get_column_at_position(at) == 0:
		return null
	var id := str(it.get_metadata(1))
	var ids: Array = _shown_tracks().filter(func(i): return i in _tracks) if id in _tracks else [id]
	var l := Label.new()
	l.text = entries[ids[0]]["name"] if ids.size() == 1 else "%d tracks" % ids.size()
	_track_tree.set_drag_preview(l)
	return {"tracks": ids, "list": _list}


func _can_drop_on_tracks(_at: Vector2, data: Variant) -> bool:
	if not data is Dictionary or not data.has("tracks") or _list == "" or data["list"] != _list or _search.text.strip_edges() != "":
		return false
	_track_tree.drop_mode_flags = Tree.DROP_MODE_INBETWEEN
	return true


func _drop_on_tracks(at: Vector2, data: Variant) -> void:
	var ids: Array = data["tracks"]
	var all: Array = _list_of(_list)["ids"]
	var it := _track_tree.get_item_at_position(at)
	var place := all.size()  # below the last one
	if it == null and at.y < _track_tree.size.y / 2.0 and _track_tree.get_scroll().y <= 0.0 and all.size() > 1 and at.y < _track_tree.get_item_area_rect(_track_tree.get_root().get_child(0)).position.y + 4.0:
		place = 0
	elif it != null:
		place = all.find(str(it.get_metadata(1))) + (1 if _track_tree.get_drop_section_at_position(at) > 0 else 0)
	var now: Array = all.slice(0, place).filter(func(i): return not i in ids) + ids + all.slice(place).filter(func(i): return not i in ids)
	if now == all:
		return
	_list_of(_list)["ids"] = now
	_do("list-order", {"id": _list, "ids": now})
	_dirty = true


func _list_at(at: Vector2) -> String:
	var it := _list_tree.get_item_at_position(at)
	return str(it.get_metadata(1)) if it != null else ""


func _can_drop_on_list(at: Vector2, data: Variant) -> bool:
	_list_tree.drop_mode_flags = Tree.DROP_MODE_ON_ITEM
	return data is Dictionary and data.has("tracks") and _list_at(at) != "" and _list_at(at) != data["list"]


func _drop_on_list(at: Vector2, data: Variant) -> void:
	_do("list-copy", {"id": _list_at(at), "ids": data["tracks"]})


# ---------------- Files from this computer

func _add_files() -> void:
	dm.uploader.pick("sound", {"list": _list})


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
	name_label.custom_minimum_size = Vector2(120, 0)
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


func _fill_live() -> void:
	var on := entries.values().filter(func(e): return e["playing"])
	on.sort_custom(func(a, b): return (a["layer"] + a["name"] + a["id"]).naturalnocasecmp_to(b["layer"] + b["name"] + b["id"]) > 0)  # music first
	if _reshape("live", on.map(func(e): return e["id"]), [_live_rows]):
		for e in on:
			var id: String = e["id"]
			_row(_live_rows, "live:" + id, "Stop", func(): _do("stop", {"id": id}), func(v): _out[id] = v)
		if on.is_empty():
			_label(_live_rows, "Nothing. Press ▶ on a playlist or a track.").modulate.a = 0.6
	for e in on:
		if not _out.has(e["id"]) and Time.get_ticks_msec() > int(_held.get(e["id"], 0)):
			_show_row("live:" + e["id"], "%s: %s" % ["Music" if e["layer"] == "music" else "Ambience", e["name"]], e["path"], e["v"], e["loop"])


# ---------------------------------------------------------------- the scene's own mix

# Shows the loaded scene's mix (dm_mode: another scene, an undo).
func sync_scene() -> void:
	if _scene_rows == null:
		return
	var mix = dm.view.mix
	_syncing = true
	_own_mix.button_pressed = mix != null
	_syncing = false
	var list: Array = mix if mix != null else []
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
			_rows["scene:%d" % i]["name"].text = "Playlist: " + m["n"]
			_rows["scene:%d" % i]["name"].tooltip_text = "Starts with the scene, the way the playlist plays." if not _list_of(m["p"]).is_empty() else "This playlist is no longer in Foundry."
			continue
		var title: String = m["n"] if m["n"] != "" else str(m["s"]).get_file().get_basename()
		_show_row("scene:%d" % i, "%s: %s" % ["Music" if m["l"] == "music" else "Ambience", title], m["s"], m["v"], m["loop"] == 1)
	if _listen == "mix":
		_listen_to("mix")
	_fill_combat("own")


# ---------------------------------------------------------------- combat music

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
	dm._button(row, "Add picked tracks to combat", func(): _with_tracks(_add_to_combat.bind(which))).tooltip_text = \
		"The tracks picked in the list of tracks above. They can also play outside fights."
	dm._button(row, "Add playlist to combat", func(): _with_list(func(e): _add_to_combat(e, which))).tooltip_text = "All tracks of the playlist picked above."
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
			_label(ui["rows"], "No tracks yet: pick some in the list of tracks above, then press the button below.").modulate.a = 0.6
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
	if which == "own" and dm.loaded_scene == dm.shown_scene:  # it may be playing now
		for e in entries.values():
			if e["c"] and e["playing"] and e["path"].uri_decode() == str(_combat_of(which)["list"][i]["s"]).uri_decode():
				_out[e["id"]] = v


func _set_world(more: Dictionary) -> void:
	world_combat.merge(more, true)
	_combat_out = true
	_combat_held = Time.get_ticks_msec() + 700
	_fill_combat.call_deferred("world")


func _add_to_combat(e: Dictionary, which: String) -> void:
	if which == "own" and dm.view.combat == null:
		dm.view.combat = {"mode": "shuffle", "list": []}
	if _combat_of(which)["list"].any(func(m): return m["s"] == e["path"]):
		_say("%s is in the combat music already." % e["name"])
		return
	_change_combat(which, func(c): c["list"].append({"id": e["id"], "s": e["path"], "n": e["name"], "v": snappedf(e["v"], 0.0001)}))


func _scene_set(i: int, key: String, v) -> void:
	if dm.view.mix != null and i < dm.view.mix.size():
		dm.view.mix[i][key] = v
		# The players are on this scene and it plays: they hear the change at once.
		var id: String = dm.view.mix[i]["id"]
		if key == "v" and dm.loaded_scene != "" and dm.loaded_scene == dm.shown_scene and entries.get(id, {}).get("playing", false):
			_out[id] = v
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


func _add_list_to_scene() -> void:
	var l := _list_of(_list)
	if l.is_empty():
		_say("Pick a playlist first.")
		return
	var mix: Array = dm.view.mix if dm.view.mix != null else []
	dm.view.mix = mix.filter(func(m): return m.get("p") != l["id"]) + [_list_entry(l)]
	sync_scene()


# Every track of the picked playlist.
func _with_list(act: Callable) -> void:
	if _list == "":
		_say("Pick a playlist first.")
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
		_listen_mix.text = "Stop listening" if what == "mix" else "Listen to the mix"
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


func _play_scene_mix() -> void:
	_asked = Time.get_ticks_msec()
	dm.send.call({"type": "music-scene"})


func _do(what: String, more := {}) -> void:
	_asked = Time.get_ticks_msec()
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
				lists.append({"id": str(l.get("id", "")), "name": str(l.get("name", "")), "layer": str(l.get("layer", "")), "way": str(l.get("way", "")), "ids": Array(l.get("ids", []))})
		lists.sort_custom(func(a, b): return (a["name"] + a["id"]).naturalnocasecmp_to(b["name"] + b["id"]) < 0)
		if _list == "" and _first and not lists.is_empty():
			_list = lists[0]["id"]
			_first = false
	if _want_list != "" and not _list_of(_want_list).is_empty():
		_pick_list(_want_list)
		_want_list = ""
	match str(msg.get("type", "")):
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
			entries[str(e["id"])] = {"id": str(e["id"]), "p": str(e.get("p", "")), "path": str(e.get("path", "")), "name": str(e.get("name", "")), "list": str(e.get("list", "")),
				"layer": "music" if str(e.get("layer", "")) == "music" else "ambience", "v": float(e.get("v", 0.0)),
				"loop": bool(e.get("loop", false)), "playing": bool(e.get("playing", false)), "c": bool(e.get("c", false)), "f": e.get("f"), "lf": e.get("lf")}
	_dirty = true
	_fill_live()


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
	_fill_live()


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
	_first = true
	_tracks.clear()
	_levels.clear()
	hushed = false
	_hush_button.visible = false
	bad.clear()
	_out.clear()
	_dirty = true
	_fill_live()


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
	if not _levels.is_empty() and _levels_wait <= 0.0:
		_levels_wait = SEND_EVERY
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
		for id in _out:
			_held[id] = Time.get_ticks_msec() + 700
			if entries.has(id):
				entries[id]["v"] = _out[id]
			_do("set", {"id": id, "v": _out[id]})
		_out.clear()
