extends Node
# Imported character models (auto-rigged by auto_rig.gd).
#
# A model's id is the first 16 hex digits of the SHA-256 of its rigged GLB file,
# so the same file always has the same id and a downloaded copy can be checked.
# Files live in Foundry's data folder under foundry3d-models/<id>.glb (the rules
# bot saves them there when a player saves a look that uses one); every client
# downloads them from the Foundry server the first time it needs one and keeps a
# copy in user://models/.
#
# A look that uses a model has "model": "<id>"; the head/body/arms/legs parts are
# then ignored, the hat, back and hand items still hang on the model's bones.

#
# A model can also be kept as it is, without a rig: an animal, a thing, or one with its
# own skeleton and animations (look key "obj": "model:<id>", object_figure.gd).

signal model_ready(id: String)       # a model became available (rig and mesh)
signal import_done(result: Dictionary)   # {ok, id, info} or {ok: false, error}
signal upload_status(text: String)

const AutoRig := preload("res://auto_rig.gd")
const Models := preload("res://models.gd")
const FOLDER := "foundry3d-models"
const CACHE_DIR := "user://models"
const MAX_BYTES := 256 * 1024 * 1024  # a safety limit only (rules-bot/bot.js MAX_MODEL_BYTES)
const CHUNK := 30000                 # raw bytes a message (40 KB as base64)

static var rigged := {}              # id -> AutoRig.load_rigged() result
static var instance: Node            # the one in the scene tree (downloads)

var base_url := ""                   # set by main: the Foundry server
var session := ""                    # set by main: our Foundry session cookie
var link                             # set by main: foundry_link (send-buffer pacing)
var send: Callable                   # set by main: sends a message to the rules bot
var _queue: Array = []               # [id, done] of the uploads after this one
var saved_on_server := {}            # ids the bot confirmed this session
var _loading := {}
var _failed := {}
var _thread: Thread
var _pieces: Array = []
var _upload_id := ""
var _upload_model := ""
var _total := 0
var _after_upload: Callable


func _ready() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
	if _thread != null:
		_thread.wait_to_finish()


static func is_valid_id(id: String) -> bool:
	if id.length() != 16:
		return false
	for ch in id:
		if not "0123456789abcdef".contains(ch):
			return false
	return true


static func id_for(glb: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(glb)
	return ctx.finish().hex_encode().substr(0, 16)


# The rigged model, or {} while it isn't here yet (a download starts; model_ready
# fires when it arrives).
static func get_rigged(id: String) -> Dictionary:
	if not is_valid_id(id):
		return {}
	if rigged.has(id):
		return rigged[id]
	var r := read_rigged(id)
	if not r.is_empty():
		rigged[id] = r
		return r
	if instance != null:
		instance._download(id)
	return {}


# Also in the background (scene_warm.gd).
static func read_rigged(id: String) -> Dictionary:
	var path := CACHE_DIR.path_join(id + ".glb")
	if not FileAccess.file_exists(path):
		return {}
	var bytes := FileAccess.get_file_as_bytes(path)
	return AutoRig.load_rigged(bytes) if id_for(bytes) == id else {}


# Whether the file of a model used as it is is here (if not, a download starts).
static func has_file(id: String) -> bool:
	if not is_valid_id(id):
		return false
	if FileAccess.file_exists(CACHE_DIR.path_join(id + ".glb")):
		return true
	if instance != null:
		instance._download(id)
	return false


# It was asked for and Foundry doesn't have it.
static func has_failed(id: String) -> bool:
	return instance == null or instance._failed.has(id)


# Keeps a freshly made model (in memory and on disk). Returns its id.
static func add_local(glb: PackedByteArray) -> String:
	var id := id_for(glb)
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open(CACHE_DIR.path_join(id + ".glb"), FileAccess.WRITE)
	if f != null:
		f.store_buffer(glb)
		f.close()
	var r := AutoRig.load_rigged(glb)
	if not r.is_empty():
		rigged[id] = r
	return id


# ---------------------------------------------------------------- import

func busy() -> bool:
	return _thread != null


# Rigs a file in the background; import_done fires when it's finished.
func import_file(path: String, options := {}) -> bool:
	if _thread != null:
		return false
	AutoRig.kaykit()   # made once, here on the main thread
	_thread = Thread.new()
	_thread.start(_import_job.bind(path, options))
	return true


func _import_job(path: String, options: Dictionary) -> void:
	var r := _as_it_is(path) if options.get("as_is", false) else AutoRig.rig_file(path, options)
	if r.has("scene"):
		(r["scene"] as Node).free()
		r.erase("scene")
	_finish_import.call_deferred(r)


# The file as a GLB, nothing changed in it.
static func _as_it_is(path: String) -> Dictionary:
	var glb := FileAccess.get_file_as_bytes(path)
	if not path.get_extension().to_lower() in ["glb", "vrm"]:
		var scene: Node3D = Models._read(path) if path.get_extension().to_lower() != "stl" else _stl_scene(glb)
		if scene == null:
			return {"ok": false, "error": "Could not read the model."}
		glb = AutoRig.export_glb(scene)
		scene.free()
	if glb.is_empty():
		return {"ok": false, "error": "Could not read the model."}
	return {"ok": true, "glb": glb, "as_is": true, "info": {"file": path.get_file(), "bytes": glb.size()}}


static func _stl_scene(bytes: PackedByteArray) -> Node3D:
	var mesh := ArrayMesh.new()
	for s in AutoRig._load_stl(bytes):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in s["idx"]:
			st.add_vertex(s["pos"][i])
		st.generate_normals()
		st.commit(mesh)
	if mesh.get_surface_count() == 0:
		return null
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	mi.owner = root
	return root


func _finish_import(r: Dictionary) -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	if r.get("ok", false):
		var glb: PackedByteArray = r["glb"]
		if glb.size() > MAX_BYTES:
			import_done.emit({"ok": false, "error": "The model is too big to share (%d MB, %d MB at most)." % [glb.size() / 1048576, MAX_BYTES / 1048576]})
			return
		var id := add_local(glb)
		if not rigged.has(id) and not r.has("as_is"):
			import_done.emit({"ok": false, "error": "The rigged model could not be read back."})
			return
		import_done.emit({"ok": true, "id": id, "as_is": r.has("as_is"), "info": r["info"]})
	else:
		import_done.emit(r)


# ---------------------------------------------------------------- sharing

# Sends a model to the rules bot (which saves it in Foundry) unless it's there
# already; then calls done.
func upload(id: String, done: Callable) -> void:
	if saved_on_server.has(id):
		done.call()
		return
	if _upload_model != "":
		_queue.append([id, done])  # one after the other
		return
	var bytes := FileAccess.get_file_as_bytes(CACHE_DIR.path_join(id + ".glb"))
	if bytes.is_empty() or id_for(bytes) != id:
		upload_status.emit("That model is missing on this computer: import it again.")
		_next_upload()
		return
	_pieces.clear()
	var i := 0
	while i < bytes.size():
		_pieces.append(bytes.slice(i, mini(i + CHUNK, bytes.size())))
		i += CHUNK
	_total = _pieces.size()
	_upload_model = id
	_upload_id = str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	_after_upload = done


func on_saved(id: String) -> void:
	saved_on_server[id] = true
	if id == _upload_model and _after_upload.is_valid():
		var cb := _after_upload
		_after_upload = Callable()
		_upload_model = ""
		cb.call()
		_next_upload()


func on_error() -> void:
	_pieces.clear()
	_upload_model = ""
	_after_upload = Callable()
	_next_upload()


func _next_upload() -> void:
	if not _queue.is_empty():
		var q: Array = _queue.pop_front()
		upload(q[0], q[1])


func _process(_delta: float) -> void:
	if _pieces.is_empty() or not send.is_valid():
		return
	# One piece at a time, so the connection's send buffer never overflows.
	if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > 0:
		return
	var index := _total - _pieces.size()
	var piece: PackedByteArray = _pieces.pop_front()
	send.call({"type": "model-chunk", "uploadId": _upload_id, "index": index, "total": _total,
		"id": _upload_model, "data": Marshalls.raw_to_base64(piece)})
	if _pieces.is_empty():
		upload_status.emit("Saving the model in Foundry ...")
	else:
		upload_status.emit("Sending your model ... %d%%" % int(100.0 * (index + 1) / _total))


# ---------------------------------------------------------------- download

func _download(id: String) -> void:
	if _loading.has(id) or _failed.has(id) or base_url == "":
		return
	_loading[id] = true
	var http := HTTPRequest.new()
	http.body_size_limit = MAX_BYTES + 1024
	add_child(http)
	http.request_completed.connect(func(result, code, _h, body: PackedByteArray):
		http.queue_free()
		_loading.erase(id)
		if result != HTTPRequest.RESULT_SUCCESS or code != 200 or id_for(body) != id:
			_failed[id] = true
			push_warning("Could not load model %s (error %d)" % [id, code])
			return
		var r := AutoRig.load_rigged(body)  # {} = one that is used as it is
		DirAccess.make_dir_recursive_absolute(CACHE_DIR)
		var f := FileAccess.open(CACHE_DIR.path_join(id + ".glb"), FileAccess.WRITE)
		if f != null:
			f.store_buffer(body)
			f.close()
		if not r.is_empty():
			rigged[id] = r
		Models.forget_missing()
		saved_on_server[id] = true
		model_ready.emit(id)
		# Characters already shown with a stand-in get their model now.
		for n in get_tree().get_nodes_in_group("avatars"):
			if n.has_method("refresh_model"):
				n.refresh_model(id))
	var url := base_url + "/" + FOLDER + "/" + id + ".glb"
	if http.request(url, PackedStringArray(["Cookie: session=" + session])) != OK:
		http.queue_free()
		_loading.erase(id)
		_failed[id] = true
