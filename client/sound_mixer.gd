extends Node
# The GM's music and ambience. Two places, one set of controls:
# - the Music window in Play mode: what everybody hears now. Changes
#   reach the players at once.
# - the Music window in Scene mode: the music and ambience
#   saved with the scene (scene_view.gd mix), which start when it is shown.
# The sounds are those of Foundry's own playlists (rules-bot/music.js); a file
# added here becomes a sound of the playlist "3D Music" or "3D Ambience" there.
# Both places also have the combat music: the world's (Play mode, kept by the rules
# bot) and the scene's own instead of it (Scene mode, scene_view.gd combat).

const Sounds := preload("res://sounds.gd")
const MixPlayer := preload("res://mix_player.gd")
const SceneView := preload("res://scene_view.gd")
const COMBAT_MODES := [["shuffle", "Shuffle"], ["loop", "In order, over and over"], ["once", "In order, once"], ["one", "Only the first track, over and over"]]
const SEND_EVERY := 0.15        # seconds between a slider's steps on their way to Foundry

var dm                          # dm_mode.gd
var live: MixPlayer             # set by main: what everybody hears
var ear: MixPlayer              # what only the GM hears (Listen)
var entries := {}               # id -> {id, path, name, list, layer, v, loop, playing}: every sound in Foundry's playlists
var bad := {}                   # path -> true: this computer couldn't play it

var _live_rows := {}            # layer -> VBoxContainer
var _scene_rows: VBoxContainer
var _own_mix: CheckBox
var _rows := {}                 # "live:<id>" or "scene:<n>" -> {slider, pct, loop, name}
var _shape := {}                # "live" / "scene" -> which rows are there, as text
var _picks: Array = []          # the two lists of sounds: {list, search, filter, layer, listen, status}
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
var _dirty := false             # the lists of sounds need filling
var _syncing := false
var _usual: SpinBox             # the fade time of sounds without their own


# The panel in Play mode.
func build(owner_dm, box: VBoxContainer) -> void:
	dm = owner_dm
	ear = MixPlayer.new()
	add_child(ear)
	ear.failed.connect(func(_id): _say("That sound can't be played in the game."))
	for l in [["music", "MUSIC"], ["ambience", "AMBIENCE"]]:
		_label(box, l[1])
		_live_rows[l[0]] = VBoxContainer.new()
		box.add_child(_live_rows[l[0]])
	var row := HFlowContainer.new()
	box.add_child(row)
	dm._button(row, "Stop all", func(): _do("stopAll")).tooltip_text = "Silence: stops the music and all ambience for everyone."
	dm._button(row, "Play the scene's mix", _play_scene_mix).tooltip_text = \
		"Back to the mix saved with the scene the players are on (made in Scene mode, Music)."
	row = HFlowContainer.new()
	box.add_child(row)
	var l: Label = dm._label(row, "Usual fade (s)")
	_usual = _seconds(row, "Seconds that sounds take to fade in when they start and out when they stop; music crossfades. 0 = they cut.\nFor every sound without a fade time of its own in Foundry (or in its playlist there).\nAmbience that plays only once starts at once.")
	l.tooltip_text = _usual.tooltip_text
	_usual.value_changed.connect(func(v: float):
		if not _syncing:
			_do("usual", {"v": v}))
	box.add_child(HSeparator.new())
	_combat_part(box, "world", "Combat music",
		"On: these tracks start by themselves when turns begin, in place of the music that plays; it comes back when the fight ends.\nAnother music track started during a fight, by you or a script, plays instead of them until it ends.\nA scene can have its own tracks (Scene mode, Music). Off: fights leave the music alone, in every scene.",
		func(on: bool): _set_world({"on": on}))
	box.add_child(HSeparator.new())
	_pick_list(box, "Play", "Play it for everyone. A music track takes the place of the one playing; ambience adds up.",
		func(e): _do("play", {"id": e["id"]}), "world")
	_fill_live()


# The panel in Scene mode.
func build_scene(box: VBoxContainer) -> void:
	_own_mix = CheckBox.new()
	_own_mix.text = "This scene has its own mix"
	_own_mix.tooltip_text = "On: showing the scene to the players starts this mix in place of what plays (an empty mix is silence).\nOff: what plays goes on."
	_own_mix.focus_mode = Control.FOCUS_NONE
	_own_mix.toggled.connect(func(on: bool):
		if not _syncing:
			dm.view.mix = [] if on else null
			sync_scene())
	box.add_child(_own_mix)
	_scene_rows = VBoxContainer.new()
	box.add_child(_scene_rows)
	var row := HFlowContainer.new()
	box.add_child(row)
	dm._button(row, "Take over what plays now", _take_live).tooltip_text = "Makes what everybody hears now, with its volumes, this scene's mix."
	_listen_mix = dm._button(row, "Listen to the mix", func(): _listen_to("" if _listen == "mix" else "mix"))
	_listen_mix.tooltip_text = "Only you hear it, in place of what the players hear."
	box.add_child(HSeparator.new())
	_combat_part(box, "own", "It has its own combat music",
		"On: a fight in this scene plays these tracks instead of the world's combat music (an empty list: the music goes on as it is).\nOff: the world's (Play mode, Music).",
		func(on: bool):
			dm.view.combat = {"mode": "shuffle", "list": []} if on else null
			sync_scene())
	box.add_child(HSeparator.new())
	_pick_list(box, "Add to the mix", "Add it to this scene's mix. A music track takes the place of the mix's music; ambience adds up.", _add_to_scene, "own")
	sync_scene()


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


# ---------------------------------------------------------------- the sounds in Foundry

func _pick_list(box: VBoxContainer, action: String, tip: String, act: Callable, combat: String) -> void:
	_label(box, "SOUNDS IN FOUNDRY'S PLAYLISTS")
	var p := {}
	var row := HBoxContainer.new()
	box.add_child(row)
	var search := LineEdit.new()
	search.placeholder_text = "Search"
	search.tooltip_text = "Part of a sound's name."
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.text_changed.connect(func(_t): _dirty = true)
	row.add_child(search)
	var filter := OptionButton.new()
	filter.focus_mode = Control.FOCUS_NONE
	filter.fit_to_longest_item = false
	filter.custom_minimum_size = Vector2(110, 0)
	filter.tooltip_text = "Show everything, one layer, or one playlist."
	filter.add_item("All")
	filter.set_item_metadata(0, "")
	filter.item_selected.connect(func(_i): _dirty = true)
	row.add_child(filter)
	var list := ItemList.new()
	list.custom_minimum_size = Vector2(240, 180)
	list.focus_mode = Control.FOCUS_NONE
	list.tooltip_text = "Click one, then use the buttons below."
	list.item_selected.connect(func(_i): _show_pick())
	list.item_activated.connect(func(_i): _with_pick(p, act))
	box.add_child(list)
	var buttons := HFlowContainer.new()
	box.add_child(buttons)
	dm._button(buttons, action, func(): _with_pick(p, act)).tooltip_text = tip + " Double-click does the same."
	dm._button(buttons, "Add to combat music", func(): _with_pick(p, _add_to_combat.bind(combat))).tooltip_text = \
		"Adds it at the end of the combat music above. The same sounds can also play outside fights."
	var hear: Button = dm._button(buttons, "Listen", func():
		if _listen != "" and _listen != "mix":
			_listen_to("")
		else:
			_with_pick(p, func(e): _listen_to(e["id"])))
	hear.tooltip_text = "Only you hear it, in place of what the players hear."
	var layer := OptionButton.new()
	layer.focus_mode = Control.FOCUS_NONE
	layer.add_item("Counts as music")
	layer.add_item("Counts as ambience")
	layer.tooltip_text = "The layer of the picked sound: it decides which volume setting of the players it follows.\nKept in Foundry as the sound's audio channel (Music or Environment)."
	layer.item_selected.connect(func(i: int): _with_pick(p, func(e): _do("set", {"id": e["id"], "layer": "music" if i == 0 else "ambience"})))
	buttons.add_child(layer)
	var fade_row := HFlowContainer.new()
	box.add_child(fade_row)
	var own := CheckBox.new()
	own.text = "Own fade (s)"
	own.focus_mode = Control.FOCUS_NONE
	own.tooltip_text = "On: the picked sound fades in and out in its own time, also into its end when it doesn't loop.\nOff: in the time of its playlist in Foundry, or else in the usual one (Play mode, Usual fade).\nKept in Foundry as the sound's fade duration."
	fade_row.add_child(own)
	var fade := _seconds(fade_row, "Seconds the picked sound takes to fade in and out. 0 = it cuts.")
	own.toggled.connect(func(on: bool):
		if not _syncing:
			_with_pick(p, func(e): _do("set", {"id": e["id"], "fade": fade.value if on else null})))
	fade.value_changed.connect(func(v: float):
		if not _syncing:
			_with_pick(p, func(e): _do("set", {"id": e["id"], "fade": v})))
	var add := HFlowContainer.new()
	box.add_child(add)
	for l in [["music", "Music from my computer..."], ["ambience", "Ambience from my computer..."]]:
		var kind: String = l[0]
		dm._button(add, l[1], func(): dm.uploader.pick("sound", kind)).tooltip_text = \
			"A sound file from this computer (.ogg, .mp3, .wav). It's saved in Foundry, in the playlist \"3D %s\"." % kind.capitalize()
	var status := _label(box, "")
	p.merge({"list": list, "search": search, "filter": filter, "layer": layer, "own": own, "fade": fade, "listen": hear, "status": status})
	_picks.append(p)
	_dirty = true


func _picked(p: Dictionary) -> Dictionary:
	var l: ItemList = p["list"]
	var at := l.get_selected_items()
	return entries.get(str(l.get_item_metadata(at[0])), {}) if not at.is_empty() else {}


func _with_pick(p: Dictionary, act: Callable) -> void:
	var e := _picked(p)
	if e.is_empty():
		_say("Pick a sound in the list first.")
	else:
		_say("" if Sounds.playable(e["path"]) else _why_not(e["path"]))
		act.call(e)


func _why_not(path: String) -> String:
	if not Sounds.playable(path):
		return "The game can't play .%s files, only .ogg, .mp3 and .wav." % Sounds.extension(path)
	return "It couldn't be downloaded or played." if bad.has(path) else ""


func _show_pick() -> void:
	for p in _picks:
		var e := _picked(p)
		_syncing = true
		p["own"].disabled = e.is_empty()
		p["own"].button_pressed = not e.is_empty() and e["f"] != null
		p["fade"].editable = p["own"].button_pressed
		if not e.is_empty():
			(p["layer"] as OptionButton).select(0 if e["layer"] == "music" else 1)
			for f in [e["f"], e["lf"], _usual.value]:
				if f != null:
					p["fade"].value = f
					break
		_syncing = false


func _fill_picks() -> void:
	var all := entries.values().filter(func(e): return not e["c"])
	all.sort_custom(func(a, b): return (a["list"] + "\n" + a["name"]).naturalnocasecmp_to(b["list"] + "\n" + b["name"]) < 0)
	var lists := {}
	for e in all:
		lists[e["list"]] = true
	for p in _picks:
		var f: OptionButton = p["filter"]
		var want = f.get_item_metadata(maxi(f.selected, 0))
		f.clear()
		for o in [["All", ""], ["Music", "layer:music"], ["Ambience", "layer:ambience"]] + lists.keys().map(func(n): return [n, "list:" + n]):
			f.add_item(o[0])
			f.set_item_metadata(f.item_count - 1, o[1])
			if o[1] == want:
				f.select(f.item_count - 1)
		want = f.get_item_metadata(maxi(f.selected, 0))
		var l: ItemList = p["list"]
		var keep := str(_picked(p).get("id", ""))
		if p.has("select"):
			keep = p["select"]
			p.erase("select")
		var scroll := l.get_v_scroll_bar().value
		l.clear()
		var words: String = p["search"].text.strip_edges()
		for e in all:
			if want != "" and want != "layer:" + e["layer"] and want != "list:" + e["list"]:
				continue
			if words != "" and not (e["name"] + " " + e["list"]).containsn(words):
				continue
			var why := _why_not(e["path"])
			var i := l.add_item("%s%s  (%s)" % ["▶ " if e["playing"] else "", e["name"], e["list"]])
			l.set_item_metadata(i, e["id"])
			l.set_item_tooltip(i, "%s, %s\n%s%s" % [e["layer"].capitalize(), e["list"], e["path"], "" if why == "" else "\n" + why])
			if why != "":
				l.set_item_custom_fg_color(i, Color(0.9, 0.6, 0.4))
			if e["id"] == keep:
				l.select(i)
		if l.item_count == 0:
			l.add_item("No sounds in Foundry's playlists yet." if entries.is_empty() else "Nothing found.", null, false)
		l.get_v_scroll_bar().set_deferred("value", scroll)
	_show_pick()


# A file from this computer is in Foundry now (dm_mode _on_asset_saved).
func add_file(layer: String, file_name: String, path: String) -> void:
	_do("add", {"path": path, "name": file_name.get_basename(), "layer": layer})


# How a script calls a sound: MUSIC "Tavern", with its playlist if the name alone
# isn't enough.
func script_name(e: Dictionary) -> String:
	if e["name"].contains("\""):
		return "\"%s\"" % e["path"]
	var twins := entries.values().filter(func(o): return o["name"].nocasecmp_to(e["name"]) == 0 and o["layer"] == e["layer"] and not o["c"])
	return "\"%s\"" % e["name"] + (" FROM \"%s\"" % e["list"] if twins.size() > 1 and not e["list"].contains("\"") else "")


# The sounds of a layer, by name.
func of_layer(layer: String) -> Array:
	var out := entries.values().filter(func(e): return e["layer"] == layer and not e["c"])
	out.sort_custom(func(a, b): return (a["name"] + a["id"]).naturalnocasecmp_to(b["name"] + b["id"]) < 0)
	return out


# ---------------------------------------------------------------- rows

# One sound of a mix: its name and Stop / Remove, below them its volume and Loop
# (or, in a list that plays in order, Up).
func _row(box: Node, key: String, off: String, on_volume: Callable, on_loop: Callable, on_off: Callable, on_up := Callable()) -> void:
	var top := HBoxContainer.new()
	box.add_child(top)
	var name_label := Label.new()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP  # shows its tooltip
	name_label.custom_minimum_size = Vector2(120, 0)
	top.add_child(name_label)
	dm._button(top, off, on_off).tooltip_text = "Takes it off this list; it stays in Foundry." if off == "Remove" else "Stops it for everyone."
	var low := HBoxContainer.new()
	box.add_child(low)
	var slider := HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false  # the wheel scrolls the panel
	slider.max_value = 100
	slider.step = 1
	slider.custom_minimum_size = Vector2(110, 0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = "Volume"
	low.add_child(slider)
	var pct := Label.new()
	pct.custom_minimum_size = Vector2(46, 0)
	low.add_child(pct)
	var loop: CheckBox = null
	if on_up.is_valid():
		dm._button(low, "Up", on_up).tooltip_text = "One place earlier in the list."
	else:
		loop = CheckBox.new()
		low.add_child(loop)
		loop.toggled.connect(func(b: bool):
			if not _syncing:
				on_loop.call(b))
		loop.text = "Loop"
		loop.focus_mode = Control.FOCUS_NONE
		loop.tooltip_text = "On: starts over at its end. Off: ends there; in Foundry's playlists that play in order or shuffled, the next sound follows."
	slider.value_changed.connect(func(v: float):
		pct.text = "%d %%" % int(v)
		if not _syncing:
			on_volume.call(pow(v / 100.0, 1.5)))  # the curve of Foundry's own sliders
	_rows[key] = {"slider": slider, "pct": pct, "loop": loop, "name": name_label}


func _show_row(key: String, title: String, path: String, v: float, loop: bool) -> void:
	var r: Dictionary = _rows[key]
	var why := _why_not(path)
	r["name"].text = title + ("" if why == "" else "  (can't play)")
	r["name"].tooltip_text = path if why == "" else path + "\n" + why
	_syncing = true
	r["slider"].value = roundf(pow(clampf(v, 0.0, 1.0), 1.0 / 1.5) * 100.0)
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
	on.sort_custom(func(a, b): return (a["name"] + a["id"]).naturalnocasecmp_to(b["name"] + b["id"]) < 0)
	if _reshape("live", on.map(func(e): return [e["id"], e["layer"]]), _live_rows.values()):
		for e in on:
			var id: String = e["id"]
			_row(_live_rows[e["layer"]], "live:" + id, "Stop", func(v): _out[id] = v,
				func(b): _do("set", {"id": id, "loop": b}), func(): _do("stop", {"id": id}))
		for l in _live_rows:
			if _live_rows[l].get_child_count() == 0:
				_label(_live_rows[l], "Nothing playing").modulate.a = 0.6
	for e in on:
		if not _out.has(e["id"]) and Time.get_ticks_msec() > int(_held.get(e["id"], 0)):
			_show_row("live:" + e["id"], e["name"], e["path"], e["v"], e["loop"])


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
	if _reshape("scene", list.map(func(m): return [m["id"], m["s"]]), [_scene_rows]):
		for i in list.size():
			# By its place in the list: an undo puts another list there.
			_row(_scene_rows, "scene:%d" % i, "Remove", func(v): _scene_set(i, "v", snappedf(v, 0.0001)),
				func(b): _scene_set(i, "loop", 1 if b else 0), func(): _scene_remove(i))
	for i in list.size():
		var m: Dictionary = list[i]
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
	var row := HBoxContainer.new()
	body.add_child(row)
	dm._label(row, "Play")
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
				func(v): _change_combat(which, func(k): k["list"][i]["v"] = snappedf(v, 0.0001)), Callable(),
				func(): _change_combat(which, func(k): k["list"].remove_at(i)),
				func(): _change_combat(which, func(k): k["list"].insert(maxi(i - 1, 0), k["list"].pop_at(i))))
		if list.is_empty():
			_label(ui["rows"], "No tracks yet: pick a sound in the list below and press Add to combat music.").modulate.a = 0.6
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
	mix = mix.filter(func(m): return m["id"] != e["id"] and not (e["layer"] == "music" and m["l"] == "music"))
	mix.append(_scene_entry(e))
	dm.view.mix = mix
	sync_scene()


func _take_live() -> void:
	dm.view.mix = entries.values().filter(func(e): return e["playing"] and not e["c"]).map(_scene_entry)
	sync_scene()


# ---------------------------------------------------------------- listening, only the GM

# "" = back to what everybody hears, "mix" = the scene's mix, else a sound's id.
func _listen_to(what: String) -> void:
	_listen = what
	var list := []
	if what == "mix":
		for m in (dm.view.mix if dm.view.mix != null else []):
			list.append({"id": m["id"] + m["s"], "path": m["s"], "layer": m["l"], "v": m["v"], "loop": m["loop"] == 1})
	elif entries.has(what):
		var e: Dictionary = entries[what]
		list.append({"id": what, "path": e["path"], "layer": e["layer"], "v": e["v"], "loop": e["loop"]})
	ear.sounds = live.sounds
	ear.set_list(list)
	live.hushed = what != ""
	if _listen_mix != null:
		_listen_mix.text = "Stop listening" if what == "mix" else "Listen to the mix"
	for p in _picks:
		p["listen"].text = "Stop listening" if what != "" and what != "mix" else "Listen"


func stop_listening() -> void:
	if _listen != "":
		_listen_to("")


# ---------------------------------------------------------------- the rules bot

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
	match str(msg.get("type", "")):
		"music-list":
			entries.clear()
			_take(msg.get("list", []))
		"music-changed":
			for id in msg.get("gone", []):
				entries.erase(str(id))
			_take(msg.get("list", []))
		"music-added":
			_take([msg.get("entry")])
			var e: Dictionary = msg["entry"] if msg.get("entry") is Dictionary else {}
			for p in _picks:
				p["search"].text = ""
				p["filter"].select(0)
				p["select"] = str(e.get("id", ""))
			_say("%s is in Foundry's playlist \"%s\" and picked in the list." % [e.get("name", "The sound"), e.get("list", "")])


func _take(list) -> void:
	for e in list if list is Array else []:
		if e is Dictionary and str(e.get("id", "")) != "":
			entries[str(e["id"])] = {"id": str(e["id"]), "path": str(e.get("path", "")), "name": str(e.get("name", "")), "list": str(e.get("list", "")),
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
	for p in _picks:
		p["status"].text = text


func show_status(text: String) -> void:
	_say(text)


# An error of the rules bot: ours if we just asked for something.
func show_error(text: String) -> void:
	if Time.get_ticks_msec() - _asked < 5000:
		_say(text)


func reset() -> void:
	stop_listening()
	entries.clear()
	bad.clear()
	_out.clear()
	_dirty = true
	_fill_live()


func _process(delta: float) -> void:
	if _dirty:
		_dirty = false
		_fill_picks()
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
