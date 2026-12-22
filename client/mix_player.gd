extends Node
# Plays music and ambience: heard the same everywhere in the scene, on top of the
# placed sounds. It is given the list of what should sound now (the rules bot's
# "mix" message, or what the GM listens to) and starts, stops and adjusts to match.
# Every sound has its own player, so a crossfade can later start one while
# another still fades out (_start and _stop).

signal failed(id: String)       # that sound can't be had or played here
signal started(id: String)

const Sounds := preload("res://sounds.gd")

var sounds: Sounds              # set by main: loads the files
var hushed := false:            # silent without losing its place (the GM listens to something else)
	set(v):
		hushed = v
		for id in _on:
			_level(_on[id])
var _on := {}                   # id -> {e: entry, p: AudioStreamPlayer, t0: msec when it began}


# list: [{id, path, layer ("music" or "ambience"), v: loudness (1 = as recorded),
# loop, at: seconds since it began, k: changes when it begins anew}].
func set_list(list: Array) -> void:
	var keep := {}
	for e in list:
		if not e is Dictionary:
			continue
		var id := str(e.get("id", ""))
		keep[id] = true
		if _on.has(id) and (_on[id]["e"].get("k") != e.get("k") or _on[id]["e"].get("path") != e.get("path")):
			_stop(id)
		if _on.has(id):
			_on[id]["e"] = e
			_level(_on[id])
			if _on[id]["p"].stream != null:
				Sounds.set_loop(_on[id]["p"].stream, bool(e.get("loop", false)))
		else:
			_start(id, e)
	for id in _on.keys():
		if not keep.has(id):
			_stop(id)


func _start(id: String, e: Dictionary) -> void:
	var p := AudioStreamPlayer.new()
	add_child(p)
	var c := {"e": e, "p": p, "t0": Time.get_ticks_msec() - int(float(e.get("at", 0.0)) * 1000.0)}
	_on[id] = c
	_level(c)
	sounds.open_stream(str(e.get("path", "")), func(s: AudioStream):
		if not is_instance_valid(p) or not is_same(_on.get(id), c):
			return  # stopped or replaced while it loaded
		if s == null:
			failed.emit(id)
			return
		var loop := bool(c["e"].get("loop", false))
		Sounds.set_loop(s, loop)
		p.stream = s
		# Everybody hears the same part, also who joined later or loaded slowly.
		var at := (Time.get_ticks_msec() - int(c["t0"])) / 1000.0
		var length := s.get_length()
		if at >= length:
			if not loop:
				return
			at = fmod(at, length) if length > 0.0 else 0.0
		p.play(at)
		started.emit(id))


func _stop(id: String) -> void:
	(_on[id]["p"] as Node).queue_free()
	_on.erase(id)


func _level(c: Dictionary) -> void:
	var p: AudioStreamPlayer = c["p"]
	p.bus = Sounds.BUS_MUSIC if str(c["e"].get("layer", "")) == "music" else Sounds.BUS_AMBIENT
	p.volume_db = linear_to_db(0.0 if hushed else maxf(0.0, float(c["e"].get("v", 0.0))))
