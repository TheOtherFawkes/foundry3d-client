extends RefCounted
# The slow work of loading a scene (scene_view.gd load_data), done in the background so
# that the picture never stops. First the models and pictures it needs are read; the main
# thread only hands them to the graphics card, a few milliseconds per frame. What is read
# lands in the caches of models.gd and textures.gd; anything left out here is still read
# by them when it is needed. Later scene_view.gd has big meshes worked out here (off, many).

const Models := preload("res://models.gd")
const Road := preload("res://road.gd")
const Textures := preload("res://textures.gd")
const Modular := preload("res://modular_chars.gd")
const Parts := preload("res://character_parts.gd")
const CustomModels := preload("res://custom_models.gd")
const Flat := preload("res://flat_figure.gd")
const AssetCache := preload("res://asset_cache.gd")
const Props := preload("res://props.gd")
const AutoRig := preload("res://auto_rig.gd")
const BUDGET_MS := 4
const WORKERS := 4             # at once: each may hold a big picture

var view                       # scene_view.gd
var gen := 0                   # the load this belongs to
var _keep: Array = []          # the caches hold textures weakly: ours stay until the scene is built
var _lock := Mutex.new()
var _out: Array = []           # finished: [job, result]
var _task := -1                # the group of jobs that is running


func _init(scene_view) -> void:
	view = scene_view
	gen = view._load_gen


# Reads everything the scene data needs. Returns at once when it is all there already.
func run(data: Dictionary) -> void:
	Models.ready_for_threads()
	var pictures := _pictures(data)
	var kinds := _models(data)
	view._load_total += pictures.size() + kinds.size()
	await _model_pictures(kinds, pictures)
	await _all(kinds, func(j):
		var root = Models._read(j["path"])
		if root != null and not j["kit"]:
			Models.find_foot(j["kind"], root)
		return root, _model_read)


# Reads these pictures and those the models use: each file once, however many share it.
func _model_pictures(kinds: Array, pictures: Array) -> void:
	var files := {}
	var before := pictures.size()
	await _all(kinds, func(j): return _pictures_of(j["path"]), func(_j, list):
		for f in list:
			files[f] = true, false)
	for f in files:
		var held = Models.held_texture(f)
		if held != null:
			_keep.append(held)
		else:
			pictures.append({"file": f})
	view._load_total += pictures.size() - before
	await _all(pictures, _read_picture, _picture_read)


# Reads what characters are made of (looks), and the game's own models (paths), so that
# their bodies stand there at once.
func characters(looks: Array, paths: Array) -> void:
	Models.ready_for_threads()
	var own := {}       # the game's own models
	for path in paths:
		own[path] = true
	var files := {}     # modular characters
	var kinds := {}     # objects
	var rigged := {}
	var flat := {}
	var things := []    # the game's own objects: made of the same pictures as in a scene
	looks = looks.map(Parts.clean)
	for look in looks:
		if look.has("flat"):
			var local: String = AssetCache.instance.local_path(Flat.key(look["art"])) if AssetCache.instance != null and Flat.key(look["art"]) != "" else ""
			if local != "" and not Flat._pictures.has(local) and FileAccess.file_exists(local):
				flat[local] = true
		elif look.has("obj"):
			things.append([look["obj"]])
			var path: String = Models.file_path(look["obj"]) if not Props.KINDS.has(look["obj"]) else ""
			if path != "" and not Models._cache.has(look["obj"]) and FileAccess.file_exists(path):
				kinds[look["obj"]] = {"kind": look["obj"], "path": path, "kit": false}
		elif look.has("model"):
			if not CustomModels.rigged.has(look["model"]):
				rigged[look["model"]] = true
		elif look.has("base") and Modular.has_base(look["base"]):
			for path in Modular.look_files(look):
				if not Modular._scenes.has(path) and FileAccess.file_exists(path):
					files[path] = {"path": path}
	if not Parts._loaded and not looks.is_empty():
		for path in Parts.model_files():
			own[path] = true
	await _all(own.keys(), func(path): return ResourceLoader.load(path), func(_path, r): _keep.append(r), false)
	var pictures := _pictures({"props": things}) if not things.is_empty() else []
	view._load_total += pictures.size()
	await _model_pictures(files.values() + kinds.values(), pictures)
	await _all(files.values(), func(j): return Modular.read_file(j["path"]), func(j, r): Modular.keep_file(j["path"], r), false)
	await _all(kinds.values(), func(j): return Models._read(j["path"]), _model_read, false)
	await _all(rigged.keys(), CustomModels.read_rigged, func(id, r):
		if not r.is_empty():
			CustomModels.rigged[id] = r, false)
	await _all(flat.keys(), Flat._load, func(local, r):
		if not r.is_empty():
			Flat._pictures[local] = r, false)
	# Bodies under clothes.
	var fits := {}
	var skeletons := {}
	for look in looks:
		if gen == view._load_gen and look.has("base") and not look.has("flat") and not look.has("obj") and not look.has("model"):
			fits.merge(Modular.fit_jobs(look, skeletons))
	await _all(fits.values(), func(j): return Modular.fit(j["sk"], j["base"], j["clothes"]), func(j, r): Modular.keep_fit(j["key"], r), false)
	for sk in skeletons.values():
		sk.free()


# One long piece of work in the background; its result. It must only read what it is given.
func off(work: Callable):
	var out := [null]
	await many([0], func(_j): return work.call(), func(_j, r): out[0] = r)
	return out[0]


# The same for many: done(job, result) here for each. Nothing is done once the building
# has been stopped or begun anew (stop).
func many(jobs: Array, work: Callable, done: Callable) -> void:
	var build: int = view._build_gen
	await _all(jobs, work, func(j, r):
		if build == view._build_gen and gen == view._load_gen:
			done.call(j, r), false)


# Waits for a task of the WorkerThreadPool. It may itself wait for the graphics card, which only the main thread
# serves: so that goes on meanwhile, or both would wait for ever.
static func wait_for(task: int, group := false) -> void:
	while not (WorkerThreadPool.is_group_task_completed(task) if group else WorkerThreadPool.is_task_completed(task)):
		RenderingServer.force_sync()
		OS.delay_usec(200)
	if group:
		WorkerThreadPool.wait_for_group_task_completion(task)
	else:
		WorkerThreadPool.wait_for_task_completion(task)


# Something else changes the scene now: what is worked out from it ends first.
func stop() -> void:
	if _task >= 0:
		wait_for(_task, true)
		_task = -1


# Does work(job) for every job in the background and done(job, result) here as they
# finish. When another load takes over, what hasn't begun is left out.
func _all(jobs: Array, work: Callable, done: Callable, counts := true) -> void:
	if jobs.is_empty() or gen != view._load_gen:
		return
	_task = WorkerThreadPool.add_group_task(func(i: int):
		var result = work.call(jobs[i]) if gen == view._load_gen else null
		_lock.lock()
		_out.append([jobs[i], result])
		_lock.unlock(), jobs.size(), clampi(OS.get_processor_count() - 1, 1, WORKERS), true)
	var left := jobs.size()
	while left > 0:
		await view.get_tree().process_frame
		var start := Time.get_ticks_usec()
		while Time.get_ticks_usec() - start < BUDGET_MS * 1000:
			_lock.lock()
			var one = _out.pop_front()
			_lock.unlock()
			if one == null:
				break
			left -= 1
			if one[1] != null:
				done.call(one[0], one[1])
			if counts and gen == view._load_gen:
				view._load_done += 1
	stop()
	if gen == view._load_gen:
		view._show_load_progress()


# ---------------- Pictures ----------------

# The textures the scene shows and doesn't have yet: [{id, turns, normal}].
func _pictures(data: Dictionary) -> Array:
	var out := {}
	var want := func(spec, normal := false):
		if not spec is Dictionary or str(spec.get("t", "")) == "":
			return
		var id := str(spec["t"])
		if id.begins_with("file:") and not Textures.library().has(id):
			return  # from the host's folder: textures.gd downloads it
		var turns := int(spec.get("r", 0))
		var held = view.tex.held(id, turns, normal)
		if held != null:
			_keep.append(held)
		else:
			out["%s|%d|%s" % [id, turns, normal]] = {"id": id, "turns": turns, "normal": normal, "from": view.tex._images.get(id)}
	var palette: Array = (data["textures"] if data.get("textures") is Array else []).map(Textures.clean_spec)
	for spec in palette:
		want.call(spec)
	want.call(view.base if data.get("base") == null else {})
	# Paint on kit walls comes with its depth picture.
	for key in ["rooms", "lines", "pieces"]:
		for r in data[key] if data.get(key) is Array else []:
			if r is Dictionary:
				for i in [r.get("kf"), r.get("kb")] + (r["k"] if r.get("k") is Array else []):
					if view._is_num(i) and int(i) >= 0 and int(i) < palette.size() and Textures.normal_key(str(palette[int(i)].get("t", ""))) != "":
						want.call(palette[int(i)], true)
	# What the built-in objects are made of.
	var seen := {}
	for o in _objects(data):
		if o is Array and not o.is_empty() and Props.KINDS.has(str(o[0])) and not seen.has(o[0]) and not Props.is_stone(str(o[0])):
			seen[o[0]] = true
			var n := Props.build(str(o[0]), {}, func(spec, _local := false):
				want.call(spec)
				return null, 0)
			n.free()
	return out.values()


# In the background.
static func _read_picture(j: Dictionary):
	if j.has("file"):
		return Models.read_picture(j["file"])
	if j["normal"]:
		return Textures.normal_image(j["id"], j["turns"])
	var img: Image = j["from"]
	if img == null:
		img = Textures._load_library(j["id"]) if j["id"].begins_with("file:") else Textures.make_image(j["id"])
	return [img, Textures.turned(img, j["turns"])] if img != null else null


func _picture_read(j: Dictionary, r) -> void:
	if j.has("file"):
		_keep.append(Models.keep_texture(j["file"], r))
	elif j["normal"]:
		_keep.append(Textures.keep_normal(j["id"], j["turns"], r))
	else:
		_keep.append(view.tex.keep(j["id"], j["turns"], r[0], r[1]))


# In the background: the picture files a model names.
static func _pictures_of(path: String) -> Array:
	var out := []
	match path.get_extension().to_lower():
		"gltf":
			var j = JSON.parse_string(FileAccess.get_file_as_string(path))
			for img in j["images"] if j is Dictionary and j.get("images") is Array else []:
				var uri := str(img.get("uri", "")) if img is Dictionary else ""
				if uri != "" and not uri.begins_with("data:"):
					out.append(path.get_base_dir().path_join(uri.uri_decode()))
		"obj":
			AutoRig._load_mtl(path, FileAccess.get_file_as_string(path), func(f):
				out.append(f)
				return null)
	return out.filter(func(f): return FileAccess.file_exists(f))


# ---------------- Models ----------------

# The scene's objects, and what grows beside the road of a travel scene.
func _objects(data: Dictionary) -> Array:
	return (data["props"] if data.get("props") is Array else []) + Road.all_kinds(Road.clean(data.get("travel"))).map(func(k): return [k])


# The models the scene uses and that aren't read yet: [{kind, path, kit}].
func _models(data: Dictionary) -> Array:
	var out := {}
	for o in _objects(data):
		if o is Array and not o.is_empty() and Models.is_kind(str(o[0])) and not Models.Pic.is_pic(str(o[0])) and not Models._cache.has(str(o[0])):
			out[str(o[0])] = false
	var styles := {}
	var windows := {}
	var doors := {}
	for key in ["rooms", "lines"]:
		for r in data[key] if data.get(key) is Array else []:
			if r is Dictionary and Models.is_kit(str(r.get("st", ""))):
				styles[str(r["st"])] = true
	if not styles.is_empty():
		for v in data["windows"] if data.get("windows") is Array else []:
			if v is Array and v.size() >= 4:
				windows[str(v[3])] = true
		for v in data["pieces"] if data.get("pieces") is Array else []:
			if v is Dictionary and v.has("ws"):
				windows[str(v["ws"])] = true
		for v in data["doors"] if data.get("doors") is Array else []:
			if v is Array and v.size() >= 7:
				doors[str(v[6])] = true
		for s in styles.keys():
			for w in windows:
				styles[Models.window_style(s, w)] = true
			for d in doors:
				styles[Models.door_style(s, d)] = true
		for kind in Models.kit_kinds_of(styles.keys()):
			if not Models._raws.has(kind):
				out[kind] = true
	var list := []
	for kind in out:
		var path := Models.file_path(kind)
		if path != "" and FileAccess.file_exists(path):
			list.append({"kind": kind, "path": path, "kit": out[kind]})
	return list


func _model_read(j: Dictionary, root: Node3D) -> void:
	if j["kit"]:
		if Models._raws.get(j["kind"]) != null:
			root.free()  # someone else needed it meanwhile
		else:
			Models._raws[j["kind"]] = root
	elif Models._cache.has(j["kind"]):
		root.free()
	else:
		Models._cache[j["kind"]] = Models._info(j["kind"], root)
