extends Node
# Imported character models (auto-rigged by auto_rig.gd).
#
# A model's id is the first 16 hex digits of the SHA-256 of its rigged GLB file,
# so the same file always has the same id and a downloaded copy can be checked.
# Files live in Foundry's data folder under foundry3d-models/ (the rules bot saves
# them there when a look or scene that uses one is saved, big ones in parts:
# rules-bot/models.js); every client downloads them from the Foundry server the
# first time it needs one and keeps a copy in user://models/.
#
# A look that uses a model has "model": "<id>"; the head/body/arms/legs parts are
# then ignored, the hat, back and hand items still hang on the model's bones.

#
# A model can also be kept as it is, without a rig: an animal, a thing, or one with its
# own skeleton and animations (look key "obj": "model:<id>", object_figure.gd).

signal model_ready(id: String)       # a model became available (rig and mesh)
signal import_done(result: Dictionary)   # {ok, id, info} or {ok: false, error}
signal upload_status(text: String)

const PICTURES := ["png", "jpg", "jpeg", "webp", "tga", "bmp"]
const AutoRig := preload("res://auto_rig.gd")
const Models := preload("res://models.gd")
const ObjectFigure := preload("res://object_figure.gd")
const FOLDER := "foundry3d-models"
const CACHE_DIR := "user://models"
const CHUNK := 30000                 # raw bytes a message (40 KB as base64)
const TRIES := 5                     # of each file that is downloaded
const STALL := 30.0                  # seconds without data: that try is over

static var rigged := {}              # id -> AutoRig.load_rigged() result
static var instance: Node            # the one in the scene tree (downloads)
static var shared: Array = []  # models everyone may choose, from the bot: { id, name, whole, hidden }
static var names := {}  # id -> file name of a model imported since the start

var base_url := ""                   # set by main: the Foundry server
var session := ""                    # set by main: our Foundry session cookie
var link                             # set by main: foundry_link (send-buffer pacing)
var send: Callable                   # set by main: sends a message to the rules bot
var _queue: Array = []               # [id, done] of the uploads after this one
var saved_on_server := {}            # ids the bot confirmed this session
var _loading := {}                   # id -> [bytes here, bytes in all (0 = not known yet)]
var _failed := {}
var _for_body := {}                  # ids somebody wants to wear: read as a body when they come
var _thread: Thread
var _file: FileAccess                # being sent in pieces to a bot on another computer
var _upload_id := ""
var _upload_model := ""
var _after_upload: Callable
var _if_not: Callable                # told why it couldn't be stored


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
		instance._for_body[id] = true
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


# Asks for it once more.
static func retry(id: String) -> void:
	if instance != null:
		instance._failed.erase(id)


# How far its download is: [bytes here, bytes in all (0 = not known yet)].
static func progress(id: String) -> Array:
	return instance._loading.get(id, [0, 0]) if instance != null else [0, 0]


# Keeps a freshly made model (in memory and on disk). Returns its id.
static func add_local(glb: PackedByteArray, as_is := false) -> String:
	var id := id_for(glb)
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open(CACHE_DIR.path_join(id + ".glb"), FileAccess.WRITE)
	if f != null:
		f.store_buffer(glb)
		f.close()
	var r := {} if as_is else AutoRig.load_rigged(glb)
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
static func _as_it_is(path: String, picture := "") -> Dictionary:
	var glb := FileAccess.get_file_as_bytes(path)
	if not path.get_extension().to_lower() in ["glb", "vrm"]:
		var kind := path.get_extension().to_lower()
		var scene: Node3D = _stl_scene(glb) if kind == "stl" else _obj_parts(path, picture) if kind == "obj" else Models._read(path)
		if scene == null:
			return {"ok": false, "error": "Could not read the model."}
		glb = AutoRig.export_glb(scene)
		scene.free()
	if glb.is_empty():
		return {"ok": false, "error": "Could not read the model."}
	return {"ok": true, "glb": glb, "as_is": true, "info": {"file": path.get_file(), "bytes": glb.size()}}


# In the background: a copy of a file from this computer, as a GLB that is used as it is, however big.
# {id, bytes} or {error}.
# picture: for an .obj whose own can't be found; "bare" in the answer = it has none, and room for one.
static func keep(path: String, picture := "") -> Dictionary:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var to := CACHE_DIR.path_join("import.new")
	var bare := false
	if path.get_extension().to_lower() in ["glb", "vrm"]:
		if DirAccess.copy_absolute(path, to) != OK:
			return {"error": "It can't be read, or this computer has no room for a copy."}
	else:
		if path.get_extension().to_lower() == "obj":
			bare = picture == "" and _is_bare(path)
			if bare:
				picture = _picture_beside(path)
				bare = picture == ""
		var r := _as_it_is(path, picture)
		if not r.get("ok", false):
			return {"error": str(r["error"])}
		var f := FileAccess.open(to, FileAccess.WRITE)
		if f == null or not f.store_buffer(r["glb"]):
			return {"error": "This computer has no room for a copy."}
		f.close()
	var f := FileAccess.open(to, FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "glTF":
		return {"error": "That isn't a real .glb file."}
	var bytes := f.get_length()
	f.close()
	var id := FileAccess.get_sha256(to).left(16)
	DirAccess.rename_absolute(to, CACHE_DIR.path_join(id + ".glb"))
	return {"id": id, "bytes": bytes, "bare": bare}


# The glTF extensions a GLB can't be read without.
static func wants(path: String) -> Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() < 20:
		return []
	f.seek(12)
	var n := f.get_32()
	f.seek(20)
	var j = JSON.parse_string(f.get_buffer(n).get_string_from_utf8())
	return j.get("extensionsRequired", []) if j is Dictionary else []


# Made for a picture, but nothing says which: its .mtl is missing, or names one that isn't there.
static func _is_bare(path: String) -> bool:
	var text := FileAccess.get_file_as_string(path)
	if not text.contains("\nvt "):
		return false
	return not AutoRig._load_mtl(path, text).values().any(func(m): return m.albedo_texture != null)


# The picture that is called like the model, or the only one in its folder. "" = can't be told.
static func _picture_beside(path: String) -> String:
	var dir := path.get_base_dir()
	var all := Array(DirAccess.get_files_at(dir)).filter(func(f): return f.get_extension().to_lower() in PICTURES)
	for f: String in all:
		if f.get_basename().to_lower() == path.get_file().get_basename().to_lower():
			return dir.path_join(f)
	return dir.path_join(all[0]) if all.size() == 1 else ""


# An .obj with its parts and their names. Whatever has a back of its own shows that one; the rest shows from both sides.
static func _obj_parts(path: String, picture: String) -> Node3D:
	var usual := StandardMaterial3D.new()
	if picture != "":
		var img := Image.load_from_file(picture)
		if img != null and not img.is_empty():
			AutoRig.put_picture(usual, ImageTexture.create_from_image(img))
	var root := Node3D.new()
	var parts := {}
	var mats := {}
	for s in AutoRig._load_obj(path, Callable(), true):
		var pos: PackedVector3Array = s["pos"]
		var sides := {}
		var three := func(t: int) -> Array:
			var c := [pos[t], pos[t + 1], pos[t + 2]]
			c.sort()
			return c
		for t in range(0, pos.size(), 3):
			var n := (pos[t + 1] - pos[t]).cross(pos[t + 2] - pos[t]).normalized()
			sides.get_or_add(three.call(t), []).append(n)
		for backed in [true, false]:
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var any := false
			for t in range(0, pos.size(), 3):
				var n := (pos[t + 1] - pos[t]).cross(pos[t + 2] - pos[t]).normalized()
				if (sides[three.call(t)] as Array).any(func(o): return o.dot(n) < -0.9) != backed:
					continue
				any = true
				for k in [t, t + 2, t + 1]:  # .obj faces are counter-clockwise; Godot's front faces are clockwise
					if s["nrm"].size() == pos.size():
						st.set_normal(s["nrm"][k])
					if s["uv"].size() == pos.size():
						st.set_uv(s["uv"][k])
					st.add_vertex(pos[k])
			if not any:
				continue
			if s["nrm"].size() != pos.size():
				st.generate_normals()
			if not parts.has(s["part"]):
				var mi := MeshInstance3D.new()
				mi.name = str(s["part"]).validate_node_name() if s["part"] != "" else "Model"
				mi.mesh = ArrayMesh.new()
				root.add_child(mi, true)
				mi.owner = root
				parts[s["part"]] = mi
			var mesh: ArrayMesh = parts[s["part"]].mesh
			st.commit(mesh)
			var m: StandardMaterial3D = s["mat"] if s["mat"] != null and (picture == "" or s["mat"].albedo_texture != null) else usual
			if not mats.has([m, backed]):
				mats[[m, backed]] = m.duplicate()
				mats[[m, backed]].cull_mode = BaseMaterial3D.CULL_BACK if backed else BaseMaterial3D.CULL_DISABLED
			mesh.surface_set_material(mesh.get_surface_count() - 1, mats[[m, backed]])
	if parts.is_empty():
		root.free()
		return null
	return root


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
		var id := add_local(glb, r.has("as_is"))
		names[id] = str(r["info"].get("file", "")).get_basename()
		if not rigged.has(id) and not r.has("as_is"):
			import_done.emit({"ok": false, "error": "The rigged model could not be read back."})
			return
		import_done.emit({"ok": true, "id": id, "as_is": r.has("as_is"), "info": r["info"]})
	else:
		import_done.emit(r)


# ---------------------------------------------------------------- sharing

func _size_of(id: String) -> int:
	var f := FileAccess.open(CACHE_DIR.path_join(id + ".glb"), FileAccess.READ)
	if f == null:
		return 0
	return f.get_length()


func _save_message(id: String) -> Dictionary:
	var whole := ObjectFigure._read().has("model:" + id)
	var title: String = str(names.get(id, ""))
	if title == "" and whole:
		title = ObjectFigure.label("model:" + id).get_basename()
	return {"type": "model-save", "id": id, "bytes": _size_of(id), "name": title, "whole": whole}

# Has the rules bot store a model in Foundry unless it's there already; then calls done, or
# if_not(why). A bot beside this game reads the file itself; another one gets it in pieces.
func upload(id: String, done: Callable, if_not := Callable()) -> void:
	if saved_on_server.has(id):
		done.call()
		return
	if _upload_model != "":
		_queue.append([id, done, if_not])  # one after the other
		return
	_upload_model = id
	_after_upload = done
	_if_not = if_not
	if not FileAccess.file_exists(CACHE_DIR.path_join(id + ".glb")):
		on_failed(id, "That model is missing on this computer: import it again.")
		return
	send.call(_save_message(id))


# One is on its way to Foundry.
func uploading() -> bool:
	return _upload_model != ""


func on_saved(id: String) -> void:
	saved_on_server[id] = true
	if id == _upload_model:
		var cb := _after_upload
		_end_upload()
		if cb.is_valid():
			cb.call()
		_next_upload()


# The bot isn't on this computer: it wants the file from us.
func on_wanted(id: String) -> void:
	if id != _upload_model:
		return
	_file = FileAccess.open(CACHE_DIR.path_join(id + ".glb"), FileAccess.READ)
	_upload_id = str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	if _file == null:
		on_failed(id, "That model is missing on this computer: import it again.")


func on_progress(id: String, part: float) -> void:
	if id == _upload_model:
		upload_status.emit("Storing the model in Foundry ... %d%%" % int(100.0 * part))


# A large model was asked about first: wait for the GM.
func on_waiting(id: String) -> void:
	if id == _upload_model:
		upload_status.emit("The GM is asked first, because the model is large. Please wait.")


func on_failed(id: String, why: String) -> void:
	if id != _upload_model:
		return
	var cb := _if_not
	_end_upload()
	upload_status.emit("The model couldn't be stored in Foundry: " + why)
	if cb.is_valid():
		cb.call(why)
	_next_upload()


# The connection was lost and is back: what was on its way is asked for once more.
func restart() -> void:
	_file = null
	if _upload_model != "":
		send.call(_save_message(_upload_model))


# Another server, or none: what waited for this one is given up.
func forget_uploads() -> void:
	_queue.clear()
	_end_upload()


func _end_upload() -> void:
	_file = null
	_upload_model = ""
	_after_upload = Callable()
	_if_not = Callable()


func _next_upload() -> void:
	if not _queue.is_empty() and _upload_model == "":
		var q: Array = _queue.pop_front()
		upload(q[0], q[1], q[2])


func _process(_delta: float) -> void:
	if _file == null or not send.is_valid():
		return
	# A few pieces at a time: the connection's send buffer never overflows, and moves needn't wait long behind them.
	var total := ceili(float(_file.get_length()) / CHUNK)
	var index := 0
	for n in 3:
		if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > CHUNK * 3:
			return
		index = int(_file.get_position() / CHUNK)
		send.call({"type": "model-chunk", "uploadId": _upload_id, "index": index, "total": total,
			"id": _upload_model, "data": Marshalls.raw_to_base64(_file.get_buffer(CHUNK))})
		if index + 1 >= total:
			_file = null
			break
	upload_status.emit("Sending the model to the rules bot ... %d%%" % int(100.0 * (index + 1) / total))


# ---------------------------------------------------------------- download

func _download(id: String) -> void:
	if _loading.has(id) or _failed.has(id) or base_url == "" or FileAccess.file_exists(CACHE_DIR.path_join(id + ".glb")):
		return
	_loading[id] = [0, 0]
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var why := await _fetch_all(id, CACHE_DIR.path_join(id))
	_loading.erase(id)
	if why != "":
		_failed[id] = true
		push_warning("Could not load model %s (%s)" % [id, why])
		return
	if _for_body.has(id):
		var r := read_rigged(id)  # {} = one that is used as it is
		if not r.is_empty():
			rigged[id] = r
	Models.forget_missing()
	saved_on_server[id] = true
	model_ready.emit(id)
	# Characters already shown with a stand-in get their model now.
	for n in get_tree().get_nodes_in_group("avatars"):
		if n.has_method("refresh_model"):
			n.refresh_model(id)


# The whole model as to + ".glb": one file, or the parts a big one lies there in. Parts that
# came already stay for the next try. "" or what went wrong.
func _fetch_all(id: String, to: String) -> String:
	var pieces := [to + ".part"]
	var why := await _fetch(id, id + ".glb", pieces[0])
	if why == "HTTP 404":
		why = await _fetch(id, id + ".json", to + ".json")
		var list = JSON.parse_string(FileAccess.get_file_as_string(to + ".json")) if why == "" else null
		DirAccess.remove_absolute(to + ".json")
		if not list is Dictionary:
			return why if why != "" else "its list of parts can't be read"
		_loading[id] = [0, int(list.get("bytes", 0))]
		pieces = []
		for i in int(list.get("parts", 0)):
			var piece := "%s.%03d" % [to, i]
			if not FileAccess.file_exists(piece):
				why = await _fetch(id, "%s.%03d.glb" % [id, i], piece + ".part")
				if why != "":
					return why
				DirAccess.rename_absolute(piece + ".part", piece)
			var f := FileAccess.open(piece, FileAccess.READ)
			_loading[id][0] += f.get_length() if f != null else 0
			pieces.append(piece)
	if why != "":
		return why
	var out := []
	var task := WorkerThreadPool.add_task(func(): out.append(_join(id, pieces, to + ".glb")))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return out[0]


# In the background: puts the pieces together and checks the whole.
static func _join(id: String, pieces: Array, path: String) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var whole := FileAccess.open(path + ".new", FileAccess.WRITE)
	if whole == null:
		return "it can't be written to this computer"
	for piece in pieces:
		var f := FileAccess.open(piece, FileAccess.READ)
		while f != null and f.get_position() < f.get_length():
			var b := f.get_buffer(1 << 20)
			ctx.update(b)
			if not whole.store_buffer(b):
				whole.close()
				DirAccess.remove_absolute(path + ".new")
				return "this computer has no room for it"
		f = null
		DirAccess.remove_absolute(piece)
	whole.close()
	if ctx.finish().hex_encode().substr(0, 16) != id:
		DirAccess.remove_absolute(path + ".new")
		return "it arrived damaged"
	DirAccess.rename_absolute(path + ".new", path)
	return ""


# One file from Foundry, tried again when the connection fails. "", "HTTP 404" or another reason.
func _fetch(id: String, file: String, to: String) -> String:
	var why := ""
	for n in TRIES:
		if n > 0:
			await get_tree().create_timer(1.0 * (1 << (n - 1))).timeout
		var http := HTTPRequest.new()
		http.use_threads = true  # (else a frame brings 64 KB at most)
		http.download_file = to
		add_child(http)
		var got := []
		http.request_completed.connect(func(result, code, _h, _b): got.append_array([result, code]))
		var before: int = _loading[id][0]
		var moved := Time.get_ticks_msec()
		var bytes := 0
		if http.request(base_url + "/" + FOLDER + "/" + file, PackedStringArray(["Cookie: session=" + session])) != OK:
			got = [HTTPRequest.RESULT_CANT_CONNECT, 0]
		while got.is_empty():
			await get_tree().process_frame
			if http.get_downloaded_bytes() != bytes:
				bytes = http.get_downloaded_bytes()
				moved = Time.get_ticks_msec()
				_loading[id][0] = before + bytes
				if file == id + ".glb":
					_loading[id][1] = maxi(http.get_body_size(), 0)
			elif Time.get_ticks_msec() - moved > STALL * 1000.0:
				http.cancel_request()
				got = [HTTPRequest.RESULT_TIMEOUT, 0]
		http.queue_free()
		_loading[id][0] = before
		if got[0] == HTTPRequest.RESULT_SUCCESS and got[1] == 200:
			return ""
		DirAccess.remove_absolute(to)
		why = "HTTP %d" % got[1] if got[0] == HTTPRequest.RESULT_SUCCESS else "result %d" % got[0]
		if got[1] >= 400 and got[1] < 500 and not got[1] in [408, 429]:
			return why
	return why
