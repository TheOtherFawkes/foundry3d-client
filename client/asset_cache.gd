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

signal arrived                      # files arrived: characters and lists refresh
signal progress(left: int)          # files still to download

const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const Modular := preload("res://modular_chars.gd")
const FOLDER := "foundry3d-library"
const PARALLEL := 4                 # downloads at a time
const BATCH := 250                  # keys per asset-need message (Godot reads at most 64 KB a message)
const ASK_WAIT := 240.0             # seconds to wait for the rules bot's uploads

static var instance: Node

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


func _ready() -> void:
	instance = self


func _exit_tree() -> void:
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
		DirAccess.remove_absolute(local_path(k))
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
	if key == "modular.json":
		return ProjectSettings.globalize_path(Modular.catalog_path())
	var i := Textures.LIBRARIES.find(key.get_slice("/", 0))
	if i < 0:
		return ""
	return (Textures.library_roots()[i] as String).path_join(key.substr(key.find("/") + 1))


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
		if Models.is_kind(v):
			_with_deps(Models.kind_key(v), out)
		elif v.begins_with("file:"):
			var e: Dictionary = Textures.library().get(v, {})
			if not e.is_empty():
				out[str(e["key"])] = true
		elif not kit[0] and Models.is_kit(v):
			kit[0] = true


# Every library file a character look uses (modular bodies, parts, animations).
func look_files(look) -> Array:
	var out := {}
	if look is Dictionary and look.has("base"):
		for path in Modular.look_files(look):
			_with_deps(key_of(str(path)), out)
	return out.keys()


# Keys whose files aren't on this computer (and weren't already found missing).
func missing(keys: Array) -> Array:
	return keys.filter(func(k): return not str(k).ends_with(".bin") and not _failed.has(k) \
		and local_path(str(k)) != "" and not FileAccess.file_exists(local_path(str(k))))


# ------------------------------------------------------------ downloading

# Downloads the files of these keys that aren't here; cb runs when all are done
# (or found missing). Returns false (and cb won't run) when nothing was needed.
func ensure(keys: Array, cb: Callable) -> bool:
	var need := missing(keys)
	if need.is_empty() or base_url == "":
		return false
	_jobs.append({"keys": need, "cb": cb, "req": "", "asked": false, "replies": 0, "deadline": 0.0})
	for k in need:
		if not _active.has(k) and not _queue.has(k):
			_queue.append(k)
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
		send.call({"type": "asset-need", "req": "push", "files": keys.slice(i, i + BATCH)})


func left() -> int:
	return _queue.size() + _active.size()


func _pump() -> void:
	while _active.size() < PARALLEL and not _queue.is_empty():
		var key: String = _queue.pop_front()
		var path := local_path(key)
		if path == "" or FileAccess.file_exists(path):
			continue
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var http := HTTPRequest.new()
		http.download_file = path + ".part"
		http.timeout = 600.0
		add_child(http)
		_active[key] = http
		http.request_completed.connect(_done.bind(key, http))
		var url := base_url + "/" + FOLDER + "/" + "/".join(Array(key.split("/")).map(func(p): return str(p).uri_encode()))
		if http.request(url, PackedStringArray(["Cookie: session=" + session])) != OK:
			_done(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray(), key, http)
	progress.emit(left())


func _done(result: int, code: int, _h: PackedStringArray, _body: PackedByteArray, key: String, http: HTTPRequest) -> void:
	_active.erase(key)
	http.queue_free()
	var path := local_path(key)
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and FileAccess.file_exists(path + ".part"):
		DirAccess.rename_absolute(path + ".part", path)
		_absent.erase(key)
	else:
		DirAccess.remove_absolute(path + ".part")
		_absent[key] = true
	_check_jobs()
	_pump()


func _check_jobs() -> void:
	var finished := []
	for job in _jobs:
		var busy := false
		for k in job["keys"]:
			if _active.has(k) or _queue.has(k):
				busy = true
				break
		if busy:
			continue
		var absent: Array = (job["keys"] as Array).filter(func(k): return _absent.has(k) and not FileAccess.file_exists(local_path(k)))
		if not absent.is_empty() and not job["asked"] and send.is_valid():
			# Not on the server yet: ask the rules bot to put them there.
			job["asked"] = true
			job["req"] = "r%d" % _next_req
			_next_req += 1
			job["deadline"] = Time.get_ticks_msec() / 1000.0 + ASK_WAIT
			for i in range(0, absent.size(), BATCH):
				job["replies"] += 1
				send.call({"type": "asset-need", "req": job["req"], "files": absent.slice(i, i + BATCH)})
			continue
		if not absent.is_empty() and job["asked"] and job["replies"] > 0 and Time.get_ticks_msec() / 1000.0 < job["deadline"]:
			continue  # the bot is still uploading
		# Only what the bot answered for is missing for good; after a timeout (the bot
		# busy with other uploads) the next request tries again.
		var answered: bool = job["replies"] == -1 or not job["asked"]
		for k in absent:
			if answered and not _failed.has(k):
				_failed[k] = true
			push_warning("Asset missing on the Foundry server (shown as a placeholder): " + str(k))
		finished.append(job)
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
		if not _jobs.is_empty() and _active.is_empty() and _queue.is_empty():
			_check_jobs()  # a wait for the bot ran out


# A character look's files (character_parts.gd): downloaded once, however often
# the stand-in is rebuilt meanwhile; characters refresh when they arrive.
func want_look(need: Array) -> void:
	var fresh: Array = need.filter(func(k): return not _look_wait.has(k))
	if fresh.is_empty():
		return
	for k in fresh:
		_look_wait[k] = true
	ensure(fresh, func():
		for k in fresh:
			_look_wait.erase(k)
		refresh_avatars())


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
