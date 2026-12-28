extends Node
# Asset delivery for copies of the game without the asset library (players).
#
# The library (client/assets, client/assets-external) ships only with the GM's
# copy. The rules bot puts the files a scene or a character look uses into
# Foundry's data folder, foundry3d-library/<library folder>/<path> (one folder
# for all worlds; rules-bot/library.js), and this downloads them on demand into
# user://library/<server>/<library folder>/<path>, the same layout as a real
# library: textures.gd library_roots() points there, so models.gd,
# modular_chars.gd and textures.gd read the files as if the library were here.
#
# A key names one file: "<library folder>/<path>" (e.g. "assets/clutter/x/y.gltf"),
# or "modular.json" (the character files' headers). Files missing on the server
# are asked for ("asset-need"); the bot uploads them and answers "asset-ready".
# Files still missing after that show as placeholders, with a log line.
#
# Pictures come as small WebP copies, "webp-<side>/<key>.webp" on the server (side: the player's
# setting "Downloads"); here they lie under the key itself (textures.gd read_file). A server or rules
# bot that has none gives the picture as before. Pictures from older versions stay in use.

signal arrived                      # files arrived: characters and lists refresh
signal progress(left: int)          # files still to download
signal failed_changed(count: int)   # files that couldn't be downloaded (the Retry button)

const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const Modular := preload("res://modular_chars.gd")
const FOLDER := "foundry3d-library"
const PARALLEL := 4                 # downloads at a time
const BATCH := 250                  # keys per asset-need message
const ASK_WAIT := 240.0             # seconds to wait for the rules bot's uploads
const TRIES := 4                    # tries per file before it counts as failed (network errors, 5xx, 429)
const BACKOFF := [1.0, 2.0, 4.0, 8.0]  # seconds before each new try (plus up to 50% jitter)
const STALL := 15.0                 # no bytes for this long: the download is cancelled and tried again
const BIG_PICTURE_BYTES := 10 * 1024 * 1024

const SIDES := [512, 1024, 2048]    # the setting "Downloads" (settings.gd)

static var instance: Node
static var side := 1024             # longest side of pictures to download

var base_url := ""                  # the Foundry server
var session := ""                   # our Foundry session cookie
var send: Callable                  # sends a message to the rules bot
var ready_now := false              # the library lists are here (or not needed)
var _ready_cbs: Array = []
var _queue: Array = []              # keys to download
var _active := {}                   # key -> HTTPRequest
var _absent := {}                   # key -> true: not on the server (this round)
var _failed := {}                   # key -> true: missing even after asking the bot
var _jobs: Array = []               # {keys, cb, req, asked, replies, deadline}
var _index := {}                    # library folder -> {path: [files it needs]}
var _next_req := 1
var _look_wait := {}                # keys a character look is waiting for
var _refresh_queued := false
var _pushed := {}                   # keys the GM already sent to the bot this session
var _tick := 0.0
var server_dir := ""                # user://files/<server>: files from Foundry's data folder ("files/<path>" keys)
var _batch := {}                    # keys asked for since downloads were last idle (Downloads panel)
var _bytes_done := 0                # bytes of this batch's finished files
var _speed := 0.0                   # bytes per second, smoothed
var _speed_t := 0                   # msec of the last stats() sample
var _speed_b := 0                   # bytes at that sample
var _moved_at := 0                  # msec when bytes last arrived or a file finished
var _done_seen := 0                 # files done at the last sample
var _tries := {}                    # key -> failed tries so far
var _retry_at := {}                 # key -> msec time its next try may start
var _seen := {}                     # key -> [bytes, msec]: last progress of an active download
var _errors := {}                   # key -> why: failed after every try (the Retry button)
var _checked := {}                  # "files/" keys compared with the server this session
var _none := {}                     # index.json of libraries that the GM hasn't got
var _sides := {}                    # picture key -> the side it was downloaded with (not listed: 1024, or an older version's)
var _sides_path := ""              # where they belong (another server may be next)
var _sides_wait := 0                # seconds since they were written
var _sides_new := false             # still to be written to _sides_file()
var _plain := {}                    # pictures there is no small copy of
var _head := {}                     # key -> true while a HEAD request checks a cached copy
var _look_keys := {}                # files requested by flat character pictures
var _big_allowed := {}              # picture paths the GM allowed
var _big_stopped := {}              # oversized picture paths awaiting a GM
var _big_reported := {}             # paths already reported this session
var _big_limit_bytes := BIG_PICTURE_BYTES


func _ready() -> void:
	instance = self


func _exit_tree() -> void:
	_keep_sides()
	if instance == self:
		instance = null


# Logged into a server: its own cache folder, then the library lists.
func setup(url: String, sess: String) -> void:
	base_url = url
	session = sess
	var safe := ""
	for ch in url.get_slice("://", 1):
		safe += ch if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") else "_"
	Textures.set_cache_base("user://library/" + (safe if safe != "" else "local"))
	server_dir = "user://files/" + (safe if safe != "" else "local")
	_batch.clear()
	_bytes_done = 0
	_speed = 0.0
	_reset_lists()
	for k in _active:
		(_active[k] as HTTPRequest).cancel_request()
		(_active[k] as HTTPRequest).queue_free()
	_active.clear()
	_queue.clear()
	_jobs.clear()
	_absent.clear()
	_ready_cbs.clear()
	_look_wait.clear()
	_failed.clear()
	_pushed.clear()
	_tries.clear()
	_retry_at.clear()
	_seen.clear()
	_errors.clear()
	_none.clear()
	_checked.clear()
	_head.clear()
	_big_allowed.clear()
	_look_keys.clear()
	_big_stopped.clear()
	_big_reported.clear()
	_big_limit_bytes = BIG_PICTURE_BYTES
	_plain.clear()
	_keep_sides()
	_sides = {}
	var kept = JSON.parse_string(FileAccess.get_file_as_string(_sides_file())) if FileAccess.file_exists(_sides_file()) else null
	if kept is Dictionary:
		_sides = kept
	failed_changed.emit(0)
	ready_now = false
	var keys := []
	for i in Textures.LIBRARIES.size():
		if Textures.is_cache_root(i):
			keys.append(Textures.LIBRARIES[i] + "/index.json")
	if keys.is_empty():
		_lists_ready()
		return
	keys.append("modular.json")
	for k in keys:  # always fresh: the library may have changed
		var path := local_path(k)
		if path != "":
			DirAccess.remove_absolute(path)
	if not ensure(keys, _lists_ready):
		_lists_ready()


func _lists_ready() -> void:
	_reset_lists()
	ready_now = true
	var cbs := _ready_cbs
	_ready_cbs = []
	for cb in cbs:
		cb.call()
	arrived.emit()
	refresh_avatars()


func _reset_lists() -> void:
	_index.clear()
	Textures.set_cache_base(Textures.cache_base)
	Models.forget_missing()
	Modular.reset()


# Calls cb once the library lists are here.
func when_ready(cb: Callable) -> void:
	if ready_now:
		cb.call()
	else:
		_ready_cbs.append(cb)


func local_path(key: String) -> String:
	if key.begins_with("files/"):
		return _cache_path(server_dir, key.substr(6))
	if key.begins_with("web/"):  # a file on another site (music in a Foundry playlist)
		return "" if server_dir == "" else ProjectSettings.globalize_path(server_dir.path_join("web/" + key.md5_text()))
	if key == "modular.json":
		return _cache_path(Modular.catalog_path().get_base_dir(), "modular.json")
	var i := Textures.LIBRARIES.find(key.get_slice("/", 0))
	if i < 0:
		return ""
	return _cache_path(Textures.library_roots()[i], key.substr(key.find("/") + 1), false)


# The picture path of a look key: without the leading "files/" or "web/".
func _picture_path(key: String) -> String:
	if key.begins_with("files/"):
		return key.substr(6)
	if key.begins_with("web/"):
		return key.substr(4)
	return key


func _cache_path(root: String, relative: String, globalize := true) -> String:
	if root == "" or relative == "" or relative.contains("\\") or relative.is_absolute_path() \
			or relative.begins_with("/"):
		return ""
	for segment in relative.split("/"):
		if segment == "..":
			return ""
	var base := ProjectSettings.globalize_path(root).simplify_path().trim_suffix("/") + "/"
	var path := ProjectSettings.globalize_path(root.path_join(relative)).simplify_path()
	if not path.begins_with(base):
		return ""
	return ProjectSettings.globalize_path(root.path_join(relative)) if globalize else root.path_join(relative)


func _sides_file() -> String:
	return Textures.cache_base.path_join("pictures.json")


# Whether a file is a picture of the library, which the rules bot can make small.
static func _is_picture(key: String) -> bool:
	return Textures.LIBRARIES.has(key.get_slice("/", 0)) and key.get_extension().to_lower() in ["png", "jpg", "jpeg"]


# What a file is called on the server.
func _remote(key: String) -> String:
	return "webp-%d/%s.webp" % [side, key] if _is_picture(key) and not _plain.has(key) else key


# Whether a file is here, and as good as the setting wants it.
func _have(key: String) -> bool:
	var path := local_path(key)
	return path != "" and FileAccess.file_exists(path) and (not _is_picture(key) or int(_sides.get(key, 1024)) >= side \
		or not Textures.is_cache_root(Textures.LIBRARIES.find(key.get_slice("/", 0))))


# The key of a full path inside a library folder (or the cache), or "".
func key_of(path: String) -> String:
	var roots := Textures.library_roots()
	for i in roots.size():
		var r: String = (roots[i] as String).trim_suffix("/") + "/"
		if path.begins_with(r):
			return Textures.LIBRARIES[i] + "/" + path.substr(r.length())
	return ""


# ------------------------------------------------------------ what is needed

# A model file and the files it reads (its index.json entry's "files"; a .gltf's
# own .bin buffers are written into it on the server, so they aren't fetched).
func _with_deps(key: String, out: Dictionary) -> void:
	if key == "" or out.has(key):
		return
	out[key] = true
	var lib := key.get_slice("/", 0)
	if not _index.has(lib):
		_index[lib] = {}
		var i := Textures.LIBRARIES.find(lib)
		var path: String = (Textures.library_roots()[i] as String).path_join("index.json") if i >= 0 else ""
		var data = JSON.parse_string(FileAccess.get_file_as_string(path)) if path != "" and FileAccess.file_exists(path) else null
		if data is Dictionary and data.get("entries") is Array:
			for e in data["entries"]:
				if e is Dictionary and e.get("files") is Array:
					_index[lib][str(e.get("path", ""))] = e["files"]
	for f in _index[lib].get(key.substr(lib.length() + 1), []):
		if not str(f).ends_with(".bin") and not str(f).contains(".."):
			out[lib + "/" + str(f)] = true


# Every library file a scene uses: any text in it that names a library model
# ("asset:..."), a kit wall style ("kit:...") or a library texture ("file:...").
func scene_files(data) -> Array:
	var out := {}
	var kit := [false]
	_walk(data, out, kit)
	_walk(load("res://scene_sky.gd").pictures(data), out, kit)  # those it has without naming them
	if kit[0]:
		for kind in Models.kit_kinds():
			_with_deps(Models.kind_key(kind), out)
	return out.keys()


func _walk(v, out: Dictionary, kit: Array) -> void:
	if v is Dictionary:
		for k in v:
			_walk(v[k], out, kit)
	elif v is Array:
		for x in v:
			_walk(x, out, kit)
	elif v is String:
		if Models.Pic.is_pic(v):
			_walk(Models.Pic.parse(v)["t"], out, kit)
		elif Models.is_kind(v):
			_with_deps(Models.kind_key(v), out)
		elif v.begins_with("file:"):
			var e: Dictionary = Textures.library().get(v, {})
			if not e.is_empty():
				out[str(e["key"])] = true
				if Textures.normal_key(v) != "":  # its depth map (kit walls use it)
					out[Textures.normal_key(v)] = true
		elif not kit[0] and Models.is_kit(v):
			kit[0] = true


# Every library file a character look uses (modular bodies, parts, animations).
func look_files(look) -> Array:
	var out := {}
	if look is Dictionary and look.has("base"):
		for path in Modular.look_files(look):
			_with_deps(key_of(str(path)), out)
	if look is Dictionary and Models.is_kind(look.get("obj")):
		_with_deps(Models.kind_key(look["obj"]), out)
	if look is Dictionary and look.has("obj") and look.get("spec") is Dictionary:
		_walk(look["spec"], out, [true])
	if look is Dictionary and look.get("flat") and str(look.get("pic", "")).begins_with(FOLDER + "/"):
		var key := str(look["pic"]).trim_prefix(FOLDER + "/")
		if local_path(key) != "":
			out[key] = true
	return out.keys()


# Keys whose files aren't on this computer (and weren't already found missing).
func missing(keys: Array) -> Array:
	return keys.filter(func(k): return not str(k).ends_with(".bin") and not _failed.has(k) \
		and local_path(str(k)) != "" and (not _have(str(k)) or _stale(str(k))))


# A file from Foundry's data folder ("files/...") not yet compared with the server this session.
func _stale(key: String) -> bool:
	return key.begins_with("files/") and not _checked.has(key)


# ------------------------------------------------------------ downloading

# Downloads the files of these keys that aren't here; cb runs when all are done
# (or found missing). Returns false (and cb won't run) when nothing was needed.
func ensure(keys: Array, cb: Callable, look := false) -> bool:
	var need := missing(keys)
	if not look:
		for k in need:
			_look_keys.erase(k)
			_big_stopped.erase(k)
			_big_reported.erase(k)
	if need.is_empty() or base_url == "":
		return false
	_jobs.append({"keys": need, "cb": cb, "req": "", "asked": false, "replies": 0, "deadline": 0.0})
	for k in need:
		_batch[k] = true
		if not _active.has(k) and not _queue.has(k):
			_queue.append(k)
	_moved_at = Time.get_ticks_msec()
	_pump()
	return true


# The GM's game shows or saves a scene: the bot puts its files on the server now,
# so players don't wait for them later. Nothing comes back.
func push(keys: Array) -> void:
	if not send.is_valid():
		return
	keys = keys.filter(func(k): return not _pushed.has(k))
	for k in keys:
		_pushed[k] = true
	for i in range(0, keys.size(), BATCH):
		send.call({"type": "asset-need", "req": "push", "files": keys.slice(i, i + BATCH).map(func(k): return "webp-1024/%s.webp" % k if _is_picture(str(k)) else k)})


func left() -> int:
	return _queue.size() + _active.size()


# Download progress for the Downloads panel (main.gd), per batch: the files asked
# for since nothing was last downloading. idle = seconds since data last arrived.
func stats() -> Dictionary:
	var now := Time.get_ticks_msec()
	var busy := left() > 0 or not _jobs.is_empty()
	if not busy:
		_batch.clear()
		_bytes_done = 0
		_speed = 0.0
		_speed_b = 0
		_done_seen = 0
	var pending := 0
	var bot := 0
	for k in _batch:
		if _active.has(k) or _queue.has(k):
			pending += 1
		elif _absent.has(k) and not _failed.has(k) and not _jobs.is_empty():
			pending += 1
			bot += 1
	var bytes := _bytes_done
	for k in _active:
		if not _head.has(k):
			bytes += (_active[k] as HTTPRequest).get_downloaded_bytes()
	if _speed_t > 0 and now > _speed_t:
		var inst := maxf(0.0, float(bytes - _speed_b)) * 1000.0 / float(now - _speed_t)
		_speed = lerpf(_speed, inst, 0.25)
	var done := _batch.size() - pending
	if bytes > _speed_b or done != _done_seen or not busy:
		_moved_at = now
	_done_seen = done
	_speed_t = now
	_speed_b = bytes
	return {"busy": busy, "done": done, "total": _batch.size(), "bytes": bytes, "speed": _speed,
		"idle": (now - _moved_at) / 1000.0, "active": _active.size() - _head.size(), "bot": bot, "failed": _errors.size()}


func _pump() -> void:
	var now := Time.get_ticks_msec()
	var i := 0
	while _active.size() < PARALLEL and i < _queue.size():
		var key: String = _queue[i]
		if int(_retry_at.get(key, 0)) > now:
			i += 1
			continue  # still waiting before its next try
		_queue.remove_at(i)
		var path := local_path(key)
		var head := path != "" and FileAccess.file_exists(path) and _stale(key)
		if _look_keys.has(key) and _big_stopped.has(key):
			continue
		if path == "" or (_have(key) and not head):
			continue
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var http := HTTPRequest.new()
		if not head and _look_keys.has(key) and not _big_allowed.has(_picture_path(key)):
			http.body_size_limit = _big_limit_bytes
		if not head:
			http.download_file = path + ".part"
		http.set_meta("side", side)
		http.timeout = 0.0  # big files take long; _check_stalls cancels one that stops moving
		add_child(http)
		_active[key] = http
		_seen[key] = [0, now]
		if head:
			_head[key] = true  # a cached copy: only ask whether it changed
		http.request_completed.connect(_done.bind(key, http))
		var rel := key.substr(6) if key.begins_with("files/") else FOLDER + "/" + _remote(key)
		var url := base_url + "/" + "/".join(Array(rel.split("/")).map(func(p): return str(p).uri_encode()))
		var send_headers := PackedStringArray(["Cookie: session=" + session])
		if key.begins_with("web/"):
			url = key.substr(4)
			send_headers.clear()  # our Foundry login is nobody else's business
		if http.request(url, send_headers, HTTPClient.METHOD_HEAD if head else HTTPClient.METHOD_GET) != OK:
			_done(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray(), key, http)
	progress.emit(left())


func _done(result: int, code: int, headers: PackedStringArray, _body: PackedByteArray, key: String, http: HTTPRequest) -> void:
	if _active.get(key) != http:
		return  # already handled (a stalled download that was cancelled)
	_active.erase(key)
	_seen.erase(key)
	var expect := http.get_body_size()
	var got_bytes := http.get_downloaded_bytes() if not _head.has(key) else 0
	var limited_picture := _look_keys.has(key) and not _big_allowed.has(_picture_path(key))
	http.queue_free()
	var path := local_path(key)
	if path == "":
		_check_jobs()
		_pump()
		return
	if _head.has(key):
		_head.erase(key)
		# No answer says nothing about the file: ask once more, then play with the copy that is here.
		if (result != HTTPRequest.RESULT_SUCCESS or code >= 500 or code == 408 or code == 429) and _again(key, not _tries.has(key)):
			_check_jobs()
			_pump()
			return
		_tries.erase(key)
		_retry_at.erase(key)
		_checked[key] = true
		if result == HTTPRequest.RESULT_SUCCESS and code == 200 and _meta(headers) != FileAccess.get_file_as_string(path + ".meta"):
			DirAccess.remove_absolute(path)  # changed on the server: download it again
			DirAccess.remove_absolute(path + ".meta")
			_queue.append(key)
		_check_jobs()
		_pump()
		return
	if limited_picture and result == HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED:
		DirAccess.remove_absolute(path + ".part")
		_queue.erase(key)
		_batch.erase(key)
		_big_stopped[key] = expect if expect > 0 else 0
		if not _big_reported.has(key):
			_big_reported[key] = true
			send.call({"type": "picture-big", "path": _picture_path(key), "bytes": expect if expect > 0 else 0})
		_check_jobs()
		_pump()
		return
	var why := ""
	if result != HTTPRequest.RESULT_SUCCESS:
		why = "result %d" % result
	elif code != 200:
		why = "HTTP %d" % code
	elif not FileAccess.file_exists(path + ".part"):
		why = "no file written"
	else:
		var got := -1
		var f := FileAccess.open(path + ".part", FileAccess.READ)
		if f != null:
			got = f.get_length()
			f.close()
		if expect >= 0 and _header(headers, "content-encoding") == "" and got != expect:
			why = "size %d of %d bytes" % [got, expect]
	if why == "":
		var err := DirAccess.rename_absolute(path + ".part", path)
		if err != OK:
			why = "could not be stored: " + error_string(err)
	if why == "":
		if _is_picture(key):
			_sides[key] = http.get_meta("side")
			_sides_new = true
			_sides_path = _sides_file()
		_absent.erase(key)
		_tries.erase(key)
		_retry_at.erase(key)
		_bytes_done += got_bytes
		if key.begins_with("files/"):
			_checked[key] = true
			var m := FileAccess.open(path + ".meta", FileAccess.WRITE)
			if m != null:
				m.store_string(_meta(headers))
				m.close()
	else:
		DirAccess.remove_absolute(path + ".part")
		var gone := code >= 400 and code < 500 and code != 408 and code != 429
		if gone and not key.begins_with("files/") and not key.begins_with("web/"):
			_absent[key] = true  # not on the server yet: the rules bot is asked for it (_check_jobs)
		else:
			var again := _again(key, not gone)
			var n: int = _tries[key]
			if again:
				push_warning("Asset download try %d of %d failed (%s), trying again: %s" % [n, TRIES, why, key])
			else:
				_errors[key] = why
				_failed[key] = true
				push_warning("Asset download failed (%s, %d tries): %s" % [why, n, key])
				failed_changed.emit(_errors.size())
	_check_jobs()
	_pump()


# Reports every picture that is still stopped once more: the rules bot may have restarted and forgotten them.
func report_big_again() -> void:
	for key in _big_stopped.keys():
		var path := _picture_path(key)
		send.call({"type": "picture-big", "path": path, "bytes": _big_stopped[key]})


# Counts a failed try. True: it is in the queue again, after a wait.
func _again(key: String, may := true) -> bool:
	var n: int = int(_tries.get(key, 0)) + 1
	_tries[key] = n
	if n >= TRIES or not may:
		return false
	var wait: float = BACKOFF[mini(n - 1, BACKOFF.size() - 1)]
	_retry_at[key] = Time.get_ticks_msec() + int(wait * randf_range(1.0, 1.5) * 1000.0)
	_queue.append(key)
	return true


func _check_jobs() -> void:
	var finished := []
	var again := false
	for job in _jobs:
		var busy := false
		for k in job["keys"]:
			if _active.has(k) or _queue.has(k):
				busy = true
				break
		if busy:
			continue
		var absent: Array = (job["keys"] as Array).filter(func(k): return _absent.has(k) and not _have(k))
		if not absent.is_empty() and not job["asked"] and send.is_valid():
			# Not on the server yet: ask the rules bot to put them there.
			job["asked"] = true
			job["req"] = "r%d" % _next_req
			_next_req += 1
			job["deadline"] = Time.get_ticks_msec() / 1000.0 + ASK_WAIT
			for i in range(0, absent.size(), BATCH):
				job["replies"] += 1
				send.call({"type": "asset-need", "req": job["req"], "files": absent.slice(i, i + BATCH).map(_remote)})
			continue
		if not absent.is_empty() and job["asked"] and job["replies"] > 0 and Time.get_ticks_msec() / 1000.0 < job["deadline"]:
			continue  # the bot is still uploading
		# Only what the bot answered for is missing for good; after a timeout (the bot
		# busy with other uploads) the next request tries again.
		var answered: bool = job["replies"] == -1 or not job["asked"]
		var small: Array = absent.filter(func(k): return answered and _remote(k) != k)
		if not small.is_empty():
			# No small copies to be had (an older rules bot): the pictures as they are.
			for k in small:
				_plain[k] = true
				_absent.erase(k)
				_queue.append(k)
			job["asked"] = false
			job["replies"] = 0
			again = true
			continue
		for k in absent:
			var path := local_path(k)
			if path != "" and FileAccess.file_exists(path):
				_failed[k] = true  # no better one than the one here
				continue
			if _none.has(k):
				_failed[k] = true  # the GM has no such library: nothing is missing
				continue
			if answered and not _failed.has(k):
				_failed[k] = true
				_errors[k] = "missing on the server"
			push_warning("Asset missing on the Foundry server (shown as a placeholder): " + str(k))
		if answered and not absent.is_empty():
			failed_changed.emit(_errors.size())
		finished.append(job)
	if again:
		_pump.call_deferred()
	for job in finished:
		_jobs.erase(job)
	if not finished.is_empty():
		Models.forget_missing()
		Modular.forget_missing()
		for job in finished:
			if (job["cb"] as Callable).is_valid():
				job["cb"].call()
		arrived.emit()
	progress.emit(left())


# The rules bot's answer to "asset-need": try those files again.
func on_ready(msg: Dictionary) -> void:
	var req := str(msg.get("req", ""))
	if str(msg.get("note", "")) != "":
		push_warning("Rules bot: " + str(msg["note"]))
	for lib in msg["none"] if msg.get("none") is Array else []:
		_none[str(lib) + "/index.json"] = true
	for job in _jobs:
		if job["req"] != req:
			continue
		job["replies"] -= 1
		if job["replies"] > 0:
			return
		for k in job["keys"]:
			if _absent.has(k):
				_absent.erase(k)
				if not _active.has(k) and not _queue.has(k):
					_queue.append(k)
		job["replies"] = -1  # answered: what is still absent after this is missing
		job["deadline"] = 0.0
		_pump()
		_check_jobs()
		return


func _process(delta: float) -> void:
	_tick += delta
	if _tick >= 1.0:
		_tick = 0.0
		_sides_wait += 1
		if _active.is_empty() or _sides_wait >= 10:
			_keep_sides()
		_check_stalls()
		if not _queue.is_empty():
			_pump()  # tries whose wait is over
		if not _jobs.is_empty() and _active.is_empty() and _queue.is_empty():
			_check_jobs()  # a wait for the bot ran out


# In which size each picture came: written when a download is over, every 10 seconds of a long one, and at the end.
func _keep_sides() -> void:
	_sides_wait = 0
	if not _sides_new or _sides_path == "":
		return
	_sides_new = false
	var f := FileAccess.open(_sides_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_sides))


# Active downloads that got no new bytes for STALL seconds are cancelled and tried again.
func _check_stalls() -> void:
	var now := Time.get_ticks_msec()
	for key in _active.keys():
		var http: HTTPRequest = _active[key]
		var b := http.get_downloaded_bytes()
		var s: Array = _seen.get(key, [0, now])
		if b != int(s[0]):
			_seen[key] = [b, now]
		elif now - int(s[1]) > STALL * 1000.0:
			http.cancel_request()
			_done(HTTPRequest.RESULT_TIMEOUT, 0, PackedStringArray(), PackedByteArray(), key, http)


# The Retry button: files that failed get new tries (main.gd shows the scene again).
func retry_failed() -> void:
	for k in _errors:
		_failed.erase(k)
		_tries.erase(k)
		_retry_at.erase(k)
		_absent.erase(k)
	_errors.clear()
	failed_changed.emit(0)
	refresh_avatars()


# One response header's value ("" when absent).
static func _header(headers: PackedStringArray, name: String) -> String:
	for h in headers:
		if h.to_lower().begins_with(name + ":"):
			return h.substr(name.length() + 1).strip_edges()
	return ""


# What says a server file changed: its Last-Modified and ETag.
static func _meta(headers: PackedStringArray) -> String:
	return _header(headers, "last-modified") + "|" + _header(headers, "etag")


# A character look's files (character_parts.gd): downloaded once, however often
# the stand-in is rebuilt meanwhile; characters refresh when they arrive.
func want_look(need: Array) -> void:
	var fresh: Array = need.filter(func(k): return not _look_wait.has(k) and not _big_stopped.has(k))
	if fresh.is_empty():
		return
	for k in fresh:
		_look_wait[k] = true
		if str(k).begins_with("files/") or str(k).begins_with("web/"):
			_look_keys[k] = true
	ensure(fresh, func():
		for k in fresh:
			_look_wait.erase(k)
		refresh_avatars(), true)


func pictures_rule(allowed: Array, limit: float, retry: Array) -> void:
	_big_limit_bytes = maxi(1, int(limit * 1024.0 * 1024.0))
	_big_allowed.clear()
	for path in allowed:
		_big_allowed[str(path)] = true
	for key in _look_keys:
		var path := _picture_path(key)
		if _big_allowed.has(path) and _active.has(key) and not _head.has(key) and (_active[key] as HTTPRequest).body_size_limit > 0:
			var http: HTTPRequest = _active[key]
			http.cancel_request()
			_active.erase(key)
			_seen.erase(key)
			http.queue_free()
			var local := local_path(key)
			if local != "":
				DirAccess.remove_absolute(local + ".part")
			if not _queue.has(key):
				_queue.append(key)
	for key in _big_stopped.keys():
		var path := _picture_path(key)
		if _big_allowed.has(path) or str(path) in retry:
			_big_stopped.erase(key)
			_big_reported.erase(key)
			if not _active.has(key) and not _queue.has(key):
				_queue.append(key)
	refresh_avatars()
	_pump()


# Characters shown with a stand-in get their real look once its files are here
# (once per frame, however many downloads finish together).
func refresh_avatars() -> void:
	if not _refresh_queued:
		_refresh_queued = true
		_refresh_now.call_deferred()


func _refresh_now() -> void:
	_refresh_queued = false
	if not is_inside_tree():
		return
	for n in get_tree().get_nodes_in_group("avatars"):
		if n.has_method("refresh_assets"):
			n.refresh_assets()
