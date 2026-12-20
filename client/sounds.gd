extends Node
# Sounds that triggers play. A few are built in: recorded, openly licensed files
# in res://sounds/ (see sounds/CREDITS.md): bell, chime, thud, alarm, whoosh, click. Any other name is a sound file in Foundry's
# data folder (.ogg, .mp3 or .wav), downloaded from the Foundry server the first
# time and kept in memory.

const BUILT_IN := ["bell", "chime", "thud", "alarm", "whoosh", "click"]
# Looping background sounds for the scene's sound sources (scene_fx.gd): res://sounds/<name>_loop.ogg.
const LOOPS := ["fire", "wind", "drip", "water", "hum", "crowd"]
# Audio buses (Settings > Audio sets their volumes): trigger sounds and the
# scene's looping sounds. Made in _ready, both feed into the master bus.
const BUS_EFFECTS := "Effects"
const BUS_AMBIENT := "Ambient"

var base_url := ""             # set by main: the Foundry server
var session := ""              # set by main: our Foundry session cookie
var cache := {}                # name -> AudioStream
var loading := {}              # file path -> true while downloading


func _ready() -> void:
	for b in [BUS_EFFECTS, BUS_AMBIENT]:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.get_bus_count() - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, AudioServer.get_bus_name(0))  # the master bus


func play(sound: String) -> void:
	var s = cache.get(sound)
	if s == null and BUILT_IN.has(sound):
		s = _builtin("res://sounds/%s.ogg" % sound, false)
		cache[sound] = s
	if s != null:
		_play_stream(s)
	elif not loading.has(sound):
		_download(sound)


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


func _play_stream(s: AudioStream) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = s
	p.bus = BUS_EFFECTS
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func _download(path: String, on_ready := Callable()) -> void:
	if base_url == "" or path.begins_with("/") or path.contains("..") or path.contains("://"):
		return
	var ext := path.get_extension().to_lower()
	if not ext in ["ogg", "mp3", "wav"]:
		return
	loading[path] = true
	var http := HTTPRequest.new()
	add_child(http)
	http.request_completed.connect(func(result, code, _headers, body: PackedByteArray):
		http.queue_free()
		loading.erase(path)
		if result != HTTPRequest.RESULT_SUCCESS or code != 200:
			push_warning("Could not download sound %s (error %d)" % [path, code])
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
			else:
				_play_stream(s))
	var url := base_url + "/" + path.uri_encode().replace("%2F", "/")
	if http.request(url, PackedStringArray(["Cookie: session=" + session])) != OK:
		http.queue_free()
		loading.erase(path)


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
