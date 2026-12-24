extends Node
# Sounds that triggers play, and the loading of every other sound file (scene
# sounds: scene_fx.gd; music and ambience: mix_player.gd). A few are built in: recorded, openly licensed files
# in res://sounds/ (see sounds/CREDITS.md): bell, chime, thud, alarm, whoosh, click. Any other name is a sound file in Foundry's
# data folder (.ogg, .mp3 or .wav), downloaded from the Foundry server the first
# time and kept in memory.

const BUILT_IN := ["bell", "chime", "thud", "alarm", "whoosh", "click"]
# Looping background sounds for the scene's sound sources (scene_fx.gd): res://sounds/<name>_loop.ogg.
const LOOPS := ["fire", "wind", "drip", "water", "hum", "crowd", "rain"]
# Audio buses (Settings > Audio sets their volumes): trigger sounds, ambience and
# music. Made in _ready, all feed into the master bus.
const BUS_EFFECTS := "Effects"
const BUS_AMBIENT := "Ambient"  # placed sounds and the ambience layer
const BUS_MUSIC := "Music"
const BUS_WEATHER := "Weather"  # rain, through a filter that dulls it indoors (scene_weather.gd); part of Ambient
const AssetCache := preload("res://asset_cache.gd")

var base_url := ""             # set by main: the Foundry server
var session := ""              # set by main: our Foundry session cookie
var cache := {}                # name -> AudioStream
var loading := {}              # file path -> true while downloading
var hushed := false            # Stop all (main.gd): nothing starts until the GM has the sounds back
var _cut := 0                  # goes up with stop_all: what was still downloading then stays silent


func _ready() -> void:
	for b in [BUS_EFFECTS, BUS_AMBIENT, BUS_MUSIC]:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.get_bus_count() - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, AudioServer.get_bus_name(0))  # the master bus
	if AudioServer.get_bus_index(BUS_WEATHER) < 0:
		AudioServer.add_bus()
		var w := AudioServer.get_bus_count() - 1
		AudioServer.set_bus_name(w, BUS_WEATHER)
		AudioServer.set_bus_send(w, BUS_AMBIENT)
		AudioServer.add_bus_effect(w, AudioEffectLowPassFilter.new())


# Nobody at this computer can hear that bus: its volume, or that of one it goes through, is at 0.
static func silent(bus: String) -> bool:
	var i := AudioServer.get_bus_index(bus)
	while i > 0 and not AudioServer.is_bus_mute(i):
		i = AudioServer.get_bus_index(AudioServer.get_bus_send(i))
	return i >= 0 and AudioServer.is_bus_mute(i)


# Once; not at all while it couldn't be heard.
func play(sound: String, v := 1.0) -> void:
	if hushed or silent(BUS_EFFECTS):
		return
	var s = cache.get(sound)
	if s == null and BUILT_IN.has(sound):
		s = _builtin("res://sounds/%s.ogg" % sound, false)
		cache[sound] = s
	if s != null:
		_play_stream(s, v)
	elif not loading.has(sound):
		_download(sound, Callable(), v)


# A looping sound for a scene sound source: a built-in loop, or a file from
# Foundry's data folder (set to loop). cb(stream) runs once it is ready.
func fetch_loop(sound: String, cb: Callable) -> void:
	var key := "loop:" + sound
	if cache.has(key):
		cb.call(cache[key])
		return
	if LOOPS.has(sound):
		var w := _builtin("res://sounds/%s_loop.ogg" % sound, true)
		if w != null:
			cache[key] = w
			cb.call(w)
		return
	_download(sound, func(s: AudioStream):
		var l := s.duplicate() as AudioStream
		if l is AudioStreamOggVorbis or l is AudioStreamMP3:
			l.loop = true
		elif l is AudioStreamWAV:
			(l as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
			(l as AudioStreamWAV).loop_end = int((l as AudioStreamWAV).get_length() * (l as AudioStreamWAV).mix_rate)
		cache[key] = l
		cb.call(l))


func _play_stream(s: AudioStream, v := 1.0) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.bus = BUS_EFFECTS
	p.volume_db = linear_to_db(maxf(v, 0.0001))
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


# Silence: every sound that play() started.
func stop_all() -> void:
	_cut += 1
	for c in get_children():
		if c is AudioStreamPlayer:
			c.stop()
			c.queue_free()


func _download(path: String, on_ready := Callable(), v := 1.0) -> void:
	if base_url == "" or path.begins_with("/") or path.contains("..") or path.contains("://"):
		return
	var ext := path.get_extension().to_lower()
	if not ext in ["ogg", "mp3", "wav"]:
		return
	var ac = AssetCache.instance
	if ac == null:
		return
	loading[path] = true
	var cut := _cut
	var key := "files/" + path
	var use := func():
		loading.erase(path)
		var local: String = ac.local_path(key)
		var body := PackedByteArray()
		if local != "" and FileAccess.file_exists(local):
			body = FileAccess.get_file_as_bytes(local)
		if body.is_empty():
			push_warning("Could not download sound %s" % path)
			return
		var s: AudioStream = null
		match ext:
			"ogg":
				s = AudioStreamOggVorbis.load_from_buffer(body)
			"mp3":
				var m := AudioStreamMP3.new()
				m.data = body
				s = m
			"wav":
				s = AudioStreamWAV.load_from_buffer(body)
		if s != null:
			cache[path] = s
			if on_ready.is_valid():
				on_ready.call(s)
			elif cut == _cut:
				_play_stream(s, v)
	if not ac.ensure([key], use):
		use.call()


# A sound file for the music and ambience layers, by its path as Foundry's playlists
# keep it: a file on the Foundry server or a web address. Read apart from the game's
# own work, as music can be big, and not kept in memory. cb(stream) once; null when
# it can't be had or played.
func open_stream(path: String, cb: Callable) -> void:
	var ac = AssetCache.instance
	var key := _file_key(path)
	if key == "":
		cb.call(null)
		return
	var use := func():
		var local: String = ac.local_path(key)
		if local == "" or not FileAccess.file_exists(local):
			cb.call(null)
			return
		WorkerThreadPool.add_task(func():
			var s := read_stream(local, extension(path))
			(func(): cb.call(s)).call_deferred())
	if not ac.ensure([key], use):
		use.call()


# Gets a file for open_stream ahead of time.
func fetch(path: String) -> void:
	var key := _file_key(path)
	if key != "":
		AssetCache.instance.ensure([key], func(): pass)


# Where the asset cache keeps it; "" when it can't be had or played.
func _file_key(path: String) -> String:
	var web := path.contains("://")
	var clean := path if web else path.uri_decode().lstrip("/")
	if AssetCache.instance == null or not playable(path) or (not web and clean.contains("..")):
		return ""
	return ("web/" if web else "files/") + clean


static func extension(path: String) -> String:
	return path.get_slice("?", 0).get_slice("#", 0).get_extension().to_lower()


# Godot plays these; Foundry also knows aac, flac, m4a, mid, opus and webm.
static func playable(path: String) -> bool:
	return extension(path) in ["ogg", "mp3", "wav"]


static func read_stream(file: String, ext: String) -> AudioStream:
	var body := FileAccess.get_file_as_bytes(file)
	if body.is_empty():
		return null
	match ext:
		"ogg":
			return AudioStreamOggVorbis.load_from_buffer(body)
		"mp3":
			var m := AudioStreamMP3.new()
			m.data = body
			return m if m.get_length() > 0.0 else null
		"wav":
			return AudioStreamWAV.load_from_buffer(body)
	return null


static func set_loop(s: AudioStream, on: bool) -> void:
	if s is AudioStreamOggVorbis or s is AudioStreamMP3:
		s.loop = on
	elif s is AudioStreamWAV:
		var w := s as AudioStreamWAV
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD if on else AudioStreamWAV.LOOP_DISABLED
		w.loop_end = int(w.get_length() * w.mix_rate)


# ---------------- Built-in sounds ----------------

# A bundled recording (res://sounds/), set to loop when asked.
static func _builtin(path: String, loop: bool) -> AudioStream:
	if not ResourceLoader.exists(path):
		push_warning("Missing built-in sound " + path)
		return null
	var s: AudioStream = load(path)
	if loop:
		s = s.duplicate()
		if s is AudioStreamOggVorbis or s is AudioStreamMP3:
			s.loop = true
		elif s is AudioStreamWAV:
			(s as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
			(s as AudioStreamWAV).loop_end = int((s as AudioStreamWAV).get_length() * (s as AudioStreamWAV).mix_rate)
	return s
