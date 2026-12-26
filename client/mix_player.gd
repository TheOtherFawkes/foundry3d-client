extends Node
# Plays music and ambience: heard the same everywhere in the scene, on top of the
# placed sounds. It is given the list of what should sound now (the rules bot's
# "mix" message, or what the GM listens to) and starts, stops and adjusts to match.
# Nothing cuts: every sound has its own player, and one that stops fades out in
# "leaving" while others already come in. The fade times come with the list.
# The files lie on this computer (sounds.gd). At a track's end the next one of its playlist comes by itself,
# without waiting for the rules bot, which does the same at that moment: a list from before it came to that,
# or a new one that says so, changes nothing (_settle).
# What nobody here could hear (a volume at 0) doesn't play: it comes in where the others are
# as soon as the volume is up.

const QUICK := 0.15             # seconds: a step of a volume slider
const SAME := 1.5               # seconds: as far apart two games' ideas of where a sound is may be
const LATE := 10.0              # the same where a track has just followed another: lengths of files are known differently well
const AHEAD := 15.0             # seconds before a track's end the next one is read

signal failed(id: String)       # that sound can't be had or played here
signal started(id: String)

const Sounds := preload("res://sounds.gd")
const Volumes := preload("res://volumes.gd")

var sounds: Sounds              # set by main: loads the files
var hushed := false:            # silent without losing its place (the GM listens to something else)
	set(v):
		hushed = v
		for c in _on.values() + _leaving:
			_level(c)
# id -> {e: entry, p: AudioStreamPlayer, t0: msec when it began, env: 0 (silent) to 1 (in),
# rate: how much env changes a second, v, v_rate: the same for its loudness,
# off: it doesn't play (not begun yet, or its volume is at 0), loading: its file is being read,
# waits: the music it takes the place of, which plays on until this one can begin,
# past: [[id, k]] of the tracks it came after by itself, ahead: {id, s: the next track's stream}}
var _on := {}
var _leaving: Array = []        # the same for those fading out


# list: [{id, path, layer ("music" or "ambience"), v, lv: loudness, its own and its playlist's (volumes.gd),
# next: [the tracks that follow it, one after the other, as entries without k, at and next],
# loop, at: seconds since it began, k: changes when it begins anew,
# in, out, end: seconds it fades when it starts, when it is stopped, and into its own end,
# g: seconds until it is as this list says (missing: at once)}].
# outs: {id: seconds} for sounds this list stops, in place of their own "out".
func set_list(list: Array, outs := {}) -> void:
	var keep := {}
	var gone: Array = []        # the music that stops now
	var fresh: Array = []       # the music that starts now
	for e in list:
		if e is Dictionary:
			keep[str(e.get("id", ""))] = e
	_settle(keep)
	for id in _on.keys():
		var e = keep.get(id)
		if e == null or _on[id]["e"].get("k") != e.get("k") or _on[id]["e"].get("path") != e.get("path"):
			var c := _stop(id, float(outs.get(id, _on[id]["e"].get("out", 0.0))))
			if not c.is_empty() and c["e"].get("layer") == "music":
				gone.append(c)
	for id in keep:
		var e: Dictionary = keep[id]
		if not _on.has(id):
			_start(id, e)
			if e.get("layer") == "music":
				fresh.append(_on[id])
			continue
		var c: Dictionary = _on[id]
		if _loud(c["e"]) != _loud(e):
			c["v_rate"] = absf(_loud(e) - c["v"]) / maxf(float(e.get("g", QUICK)), 0.001)
		var looped := bool(c["e"].get("loop", false))
		c["e"] = e
		# News can come late, never early: whoever says it began earlier is right.
		var behind := _behind(c, e, looped)
		if behind > 0.3:
			c["t0"] -= int(behind * 1000.0)
			if c["p"].playing:
				_play(id, c, false)
		if looped and not bool(e.get("loop", false)) and c["p"].stream != null:
			# No loop any more: it plays this time round to its end.
			var length: float = c["p"].stream.get_length()
			if length > 0.0:
				c["t0"] += int(floorf((Time.get_ticks_msec() - int(c["t0"])) / 1000.0 / length) * length * 1000.0)
		_level(c)
		if c["p"].stream != null:
			Sounds.set_loop(c["p"].stream, bool(e.get("loop", false)))
	# A track that must be downloaded first doesn't leave silence behind.
	for c in fresh:
		if c["loading"]:
			c["waits"] = gone
			for old in gone:
				old["held"] = true


# What plays here already, under another id or beginning (k): it plays on. Changes keep and _on so that they agree.
func _settle(keep: Dictionary) -> void:
	# A list from before a track followed another: here it is that one already.
	for id in _on:
		for was in _on[id].get("past", []):
			var old = keep.get(was[0])
			if old == null or old.get("k") != was[1]:
				continue
			keep.erase(was[0])
			var e: Dictionary = _on[id]["e"].duplicate()
			e["at"] = (Time.get_ticks_msec() - int(_on[id]["t0"])) / 1000.0
			var next := _next_of(old)
			for i in next.size():
				if str(next[i].get("id", "")) == id:
					e.merge(next[i], true)
					e["next"] = next.slice(i + 1)
					break
			keep[id] = e
			break
	# The same file at the same place: another playlist has it now, or it is said to have begun at another time.
	for id in keep:
		var e: Dictionary = keep[id]
		if _on.has(id) and _on[id]["e"].get("k") == e.get("k"):
			continue
		for from in [id] + _on.keys():
			var c = _on.get(from)
			if c == null or c["e"].get("path") != e.get("path") or absf(_behind(c, e, bool(c["e"].get("loop", false)))) > (LATE if c.has("past") else SAME):
				continue
			if from != id and keep.has(from) and keep[from].get("k") == c["e"].get("k"):
				continue  # that one plays on for itself
			if from != id and _on.has(id):
				_stop(id, 0.0)
			_on.erase(from)
			_on[id] = c
			c["e"] = c["e"].merged({"id": id, "k": e.get("k")}, true)
			c.erase("past")
			var at := float(e.get("at", 0.0)) - _behind(c, e, bool(c["e"].get("loop", false)))
			c["t0"] = Time.get_ticks_msec() - int(at * 1000.0)  # the same place, counted as they do
			break


# How many seconds e, the same sound, is further on than what plays here (below 0: less far). looped = it is or
# was a loop, so whole rounds don't count.
func _behind(c: Dictionary, e: Dictionary, looped: bool) -> float:
	var d: float = float(e.get("at", 0.0)) - (Time.get_ticks_msec() - int(c["t0"])) / 1000.0
	var length: float = c["p"].stream.get_length() if c["p"].stream != null else 0.0
	return d if length <= 0.0 or not (looped or bool(e.get("loop", false))) else fposmod(d + length / 2.0, length) - length / 2.0


static func _next_of(e: Dictionary) -> Array:
	return e["next"].filter(func(n): return n is Dictionary) if e.get("next") is Array else []


# Its end has come: the next track of its playlist follows, if there is one.
func _follow(id: String, c: Dictionary, length: float) -> void:
	var next := _next_of(c["e"])
	if next.is_empty():
		return
	var e: Dictionary = next[0].duplicate()
	var to := str(e.get("id", ""))
	var past: Array = c.get("past", []) + [[id, c["e"].get("k")]]
	e["next"] = next.slice(1)
	e["at"] = (Time.get_ticks_msec() - int(c["t0"])) / 1000.0 - length
	_on.erase(id)
	_let_go(c)
	c["p"].queue_free()
	if _on.has(to):
		_stop(to, 0.0)
	_start(to, e, c["ahead"]["s"] if c.has("ahead") and c["ahead"]["path"] == e.get("path") else null)
	_on[to]["past"] = past


# Reads the next track before it is due.
func _read_ahead(c: Dictionary) -> void:
	var next := _next_of(c["e"])
	if next.is_empty() or c.get("ahead", {}).get("path") == next[0].get("path"):
		return
	var a := {"path": next[0].get("path"), "s": null}
	c["ahead"] = a
	sounds.open_stream(str(a["path"]), func(s: AudioStream): a["s"] = s)


func _start(id: String, e: Dictionary, stream: AudioStream = null) -> void:
	var p := AudioStreamPlayer.new()
	add_child(p)
	var c := {"e": e, "p": p, "t0": Time.get_ticks_msec() - int(float(e.get("at", 0.0)) * 1000.0),
		"env": 0.0, "rate": 0.0, "v": _loud(e), "v_rate": 0.0, "waits": [], "off": true, "loading": false}
	p.stream = stream
	_on[id] = c
	_level(c)
	if _quiet(c):
		return
	if stream != null:
		_play(id, c)
	else:
		_load(id, c)


# Nobody here could hear it.
func _quiet(c: Dictionary) -> bool:
	return Sounds.silent(c["p"].bus) or (c["v"] <= 0.0 and _loud(c["e"]) <= 0.0)


func _load(id: String, c: Dictionary) -> void:
	c["loading"] = true
	sounds.open_stream(str(c["e"].get("path", "")), func(s: AudioStream):
		c["loading"] = false
		_let_go(c)
		var now := str(c["e"].get("id", id))  # (another playlist may have it by now: _settle)
		if not is_same(_on.get(now), c):
			return  # stopped or replaced while it loaded
		if s == null:
			c["failed"] = true
			failed.emit(now)
			return
		c["p"].stream = s
		if not _quiet(c):
			_play(now, c))


# anew = false: only to another place in it.
func _play(id: String, c: Dictionary, anew := true) -> void:
	c["off"] = false
	var s: AudioStream = c["p"].stream
	var loop := bool(c["e"].get("loop", false))
	Sounds.set_loop(s, loop)
	# Everybody hears the same part, also who joined later or loaded slowly.
	var at := (Time.get_ticks_msec() - int(c["t0"])) / 1000.0
	var length := s.get_length()
	if at >= length:
		if not loop:
			if not anew:
				c["p"].stop()
			return
		at = fmod(at, length) if length > 0.0 else 0.0
	if not anew:
		c["p"].seek(at)
		return
	c["rate"] = 1.0 / maxf(_short(c, float(c["e"].get("in", 0.0))), 0.001)
	if c["rate"] >= 1000.0:
		c["env"] = 1.0
	_level(c)
	c["p"].play(at)
	started.emit(id)


# Fades it out; gives it back unless it is silent already.
func _stop(id: String, seconds: float) -> Dictionary:
	var c: Dictionary = _on[id]
	_on.erase(id)
	_let_go(c)
	if not c["p"].playing or seconds <= 0.0:
		c["p"].queue_free()
		return {}
	c["rate"] = -1.0 / maxf(_short(c, seconds), 0.001)
	_leaving.append(c)
	return c


# The music this one was to follow need not wait any more.
func _let_go(c: Dictionary) -> void:
	for old in c["waits"]:
		old["held"] = false
	c["waits"] = []


# As in Foundry, a sound that plays once fades for half of it at most.
func _short(c: Dictionary, seconds: float) -> float:
	if bool(c["e"].get("loop", false)):
		return seconds
	var length: float = c["p"].stream.get_length() if c["p"].stream != null else 0.0
	return minf(seconds, length / 2.0) if length > 0.0 else seconds


static func _loud(e: Dictionary) -> float:
	return Volumes.track(e)


func _process(delta: float) -> void:
	for id in _on.keys():
		if not _on.has(id):
			continue
		var c: Dictionary = _on[id]
		var length: float = c["p"].stream.get_length() if c["p"].stream != null else 0.0
		if length > 0.0 and not bool(c["e"].get("loop", false)):
			var left := length - (Time.get_ticks_msec() - int(c["t0"])) / 1000.0
			if left <= 0.0:
				_follow(id, c, length)
				continue
			if left < AHEAD and not _quiet(c):
				_read_ahead(c)
		if _quiet(c):
			c["p"].stop()
			c["off"] = true
			c["env"] = 1.0  # no fade when the volume comes up: the slider does that
		elif c["off"] and not c["loading"] and not c.get("failed", false):
			if c["p"].stream == null:
				_load(id, c)
			else:
				_play(id, c)
		c["env"] = clampf(c["env"] + c["rate"] * delta, 0.0, 1.0)
		c["v"] = move_toward(c["v"], _loud(c["e"]), c["v_rate"] * delta)
		_level(c)
	for i in range(_leaving.size() - 1, -1, -1):
		var c: Dictionary = _leaving[i]
		if not c.get("held", false):
			c["env"] += c["rate"] * delta
		if c["env"] <= 0.0 or not c["p"].playing:
			c["p"].queue_free()
			_leaving.remove_at(i)
		else:
			_level(c)


func _level(c: Dictionary) -> void:
	var p: AudioStreamPlayer = c["p"]
	p.bus = Sounds.BUS_MUSIC if str(c["e"].get("layer", "")) == "music" else Sounds.BUS_AMBIENT
	var env: float = c["env"]
	var end := _short(c, float(c["e"].get("end", 0.0)))
	if end > 0.0 and p.playing and not bool(c["e"].get("loop", false)):
		env *= clampf((p.stream.get_length() - p.get_playback_position()) / end, 0.0, 1.0)
	# The sine keeps a crossfade equally loud from beginning to end.
	p.volume_db = linear_to_db(0.0 if hushed else c["v"] * sin(env * PI / 2.0))
