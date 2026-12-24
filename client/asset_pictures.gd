extends Node
# Pictures of textures and objects for asset_viewer.gd. It is told what is in view
# (want) and gets those, nearest first: files are read in the background, objects are
# photographed here, one per frame. What is no longer wanted is let go.

const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const ObjectFigure := preload("res://object_figure.gd")
const AssetCache := preload("res://asset_cache.gd")
const WORKERS := 4             # at once: each may hold a big picture
const BODY := -1               # in place of a side: the object itself, to turn about
const BODIES := 24             # objects kept, as those of a pack share their pictures

signal came(key: String)       # its picture (or object) is there, or it can't be had

var bodies := {}               # item key -> Node3D, the oldest first
var _want: Array = []          # [[item key, side]], the most urgent first
var _have := {}                # item key -> [Texture2D, side]
var _none := {}                # item key -> true: can't be read
var _asked := {}               # item key -> true: its files were looked for on the server
var _fetching := {}            # item key -> true: they are on their way
var _busy := {}                # item key -> its task
var _out: Array = []           # finished: [item key, side, result]
var _lock := Mutex.new()
var _shots: Array = []         # [item key, side]: objects to photograph
var _shot: Array = []          # the one the stage shows now
var _stage: Stage


# Something to look at in a small world of its own, always wholly in the picture.
class Stage extends SubViewport:
	var _camera := Camera3D.new()
	var _pivot := Node3D.new()
	var _radius := 1.0
	var _node: Node3D

	func _init() -> void:
		own_world_3d = true
		transparent_bg = true
		msaa_3d = Viewport.MSAA_4X
		render_target_update_mode = SubViewport.UPDATE_DISABLED
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-45, -30, 0)
		add_child(sun)
		var env := WorldEnvironment.new()
		env.environment = Environment.new()
		env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.environment.ambient_light_color = Color.WHITE
		env.environment.ambient_light_energy = 0.5
		add_child(env)
		_camera.fov = 40.0
		add_child(_camera)
		add_child(_pivot)

	# The node still belongs to the caller: put(null) gives it back.
	func put(node: Node3D) -> void:
		if _node != null:
			_pivot.remove_child(_node)
		_node = node
		if node == null:
			return
		_pivot.add_child(node)
		var box := Models._bounds(node)
		node.position = -box.get_center()
		_radius = maxf(box.size.length() / 2.0, 0.0001)
		aim(0.6, 0.42, 1.0)

	func aim(turn: float, tilt: float, zoom: float) -> void:
		_pivot.rotation.y = turn
		var far := _radius / sin(deg_to_rad(_camera.fov / 2.0)) / zoom
		_camera.near = maxf(far - _radius * 1.5, _radius * 0.02)
		_camera.far = far + _radius * 2.0
		_camera.position = Vector3(0, sin(tilt), cos(tilt)) * far
		_camera.rotation = Vector3(-tilt, 0, 0)


func _ready() -> void:
	_stage = Stage.new()
	add_child(_stage)


func _exit_tree() -> void:
	for key in _busy:
		WorkerThreadPool.wait_for_task_completion(_busy[key])
	_busy.clear()
	for o in _out:
		if o[2] is Node:
			o[2].free()
	_out.clear()
	_forget_bodies(0)


# list: [[item key, side]], the most urgent first; whatever isn't in it is let go.
func want(list: Array) -> void:
	_want = list
	var keep := {}
	for w in list:
		keep[w[0]] = true
	for key in _have.keys():
		if not keep.has(key):
			_have.erase(key)
	_shots = _shots.filter(func(s): return keep.has(s[0]))


# Nothing is looked at any more. What couldn't be read is tried again next time.
func rest() -> void:
	want([])
	_none.clear()
	_asked.clear()
	_forget_bodies(0)


# The picture as far as it is there: a smaller one until the wanted one comes. Or null.
func picture(key: String) -> Texture2D:
	return _have[key][0] if _have.has(key) else null


func is_missing(key: String) -> bool:
	return _none.has(key)


func _has(key: String, side: int) -> bool:
	return bodies.has(key) if side == BODY else (_have.has(key) and _have[key][1] >= side)


func _process(_delta: float) -> void:
	_lock.lock()
	var done := _out
	_out = []
	_lock.unlock()
	for o in done:
		WorkerThreadPool.wait_for_task_completion(_busy[o[0]])
		_busy.erase(o[0])
		_take(o[0], o[1], o[2])
	_photograph()
	for w in _want:
		if _busy.size() >= WORKERS or _shots.size() >= WORKERS:
			break
		if not _has(w[0], w[1]) and not _none.has(w[0]) and not _busy.has(w[0]) and not _fetching.has(w[0]) \
				and not _posing(w[0]):
			_begin(w[0], w[1])


func _begin(key: String, side: int) -> void:
	var id := key.substr(2)
	var object := key.begins_with("o:")
	if not _asked.has(key):
		_asked[key] = true
		if _fetch(key, id, object):
			return
	var work: Callable
	if not object:
		var file := ""
		if id.begins_with("file:") and not Textures.library().has(id) and AssetCache.instance != null:
			file = AssetCache.instance.local_path(_own_key(id))
		work = Textures.picture.bind(id, file, side)
	elif bodies.has(key):
		_shots.append([key, side])
		return
	elif Props.KINDS.has(id):
		work = _make_pictures.bind(_pictures_of(id))
	else:
		Models.ready_for_threads()
		var path := Models.file_path(id)
		work = func(): return Models._read(path) if path != "" and FileAccess.file_exists(path) else null
	_busy[key] = WorkerThreadPool.add_task(func():
		var result = work.call()
		_lock.lock()
		_out.append([key, side, result])
		_lock.unlock())


static func _own_key(id: String) -> String:
	return "files/" + Textures.FOLDER + "/" + id.substr(5)


# Files that aren't on this computer come from the Foundry server first. True = they do.
func _fetch(key: String, id: String, object: bool) -> bool:
	var ac = AssetCache.instance
	if ac == null:
		return false
	var files := []
	if object:
		if Models.is_kind(id) and _on_server(Models.kind_key(id)):
			files = ac.scene_files([id])
	elif Textures.library().has(id):
		if _on_server(str(Textures.library()[id]["key"])):
			files = [Textures.library()[id]["key"]]
	elif id.begins_with("file:"):
		files = [_own_key(id)]
	if files.is_empty() or not ac.ensure(files, func(): _fetching.erase(key)):
		return false
	_fetching[key] = true
	return true


static func _on_server(file: String) -> bool:
	return Textures.is_cache_root(Textures.LIBRARIES.find(file.get_slice("/", 0)))


func _take(key: String, side: int, result) -> void:
	if result is Image:
		if _wanted(key):
			_have[key] = [ImageTexture.create_from_image(result), side]
	elif result is Node3D:
		_add_body(key, result, side)
	elif result is Array:
		# One of the game's own objects: built here, of the pictures just made.
		var held: Array = result.map(func(p): return ObjectFigure.material_for.get_object().tex.keep(p[0], p[1], p[2], p[3]))
		_add_body(key, Props.build(key.substr(2), {}, ObjectFigure.material_for), side)
		held.clear()
	else:
		_none[key] = true
	came.emit(key)


func _wanted(key: String) -> bool:
	return _want.any(func(w): return w[0] == key)


# ---------------- Objects ----------------

# The textures one of the game's own objects is made of and that nothing shows yet: [[id, turns]].
func _pictures_of(kind: String) -> Array:
	var out := {}
	if not ObjectFigure.material_for.is_valid():
		return []
	var tex = ObjectFigure.material_for.get_object().tex
	Props.build(kind, {}, func(spec, _local := false):
		var id := str(spec.get("t", ""))
		var turns := int(spec.get("r", 0))
		if (Textures.BUILT_IN.has(id) or Textures.SPRITES.has(id)) and tex.held(id, turns) == null:
			out["%s|%d" % [id, turns]] = [id, turns]
		return null).free()
	return out.values()


static func _make_pictures(list: Array) -> Array:
	return list.map(func(p):
		var img := Textures.make_image(p[0])
		return [p[0], p[1], img, Textures.turned(img, p[1])])


func _add_body(key: String, node: Node3D, side: int) -> void:
	bodies[key] = node
	if side != BODY:
		_shots.append([key, side])
	_forget_bodies(BODIES)


func _posing(key: String) -> bool:
	return (not _shot.is_empty() and _shot[0] == key) or _shots.any(func(s): return s[0] == key)


func _forget_bodies(most: int) -> void:
	if most == 0:
		_stage.put(null)
		_shot = []
		_shots = []
	for key in bodies.keys():
		if bodies.size() <= most:
			return
		if _posing(key):
			continue
		bodies[key].free()
		bodies.erase(key)


# What the stage was given in the last frame has been drawn: keep it, and put up the next.
func _photograph() -> void:
	if not _shot.is_empty():
		var img := _stage.get_texture().get_image()
		_stage.put(null)
		var key: String = _shot[0]
		if img == null or img.is_empty():
			_none[key] = true
		elif _wanted(key):
			img.generate_mipmaps()
			_have[key] = [ImageTexture.create_from_image(img), _shot[1]]
		_shot = []
		came.emit(key)
	while not _shots.is_empty() and _shot.is_empty():
		var next: Array = _shots.pop_front()
		if bodies.has(next[0]):
			_shot = next
			_stage.size = Vector2i(next[1], next[1])
			_stage.put(bodies[next[0]])
			_stage.render_target_update_mode = SubViewport.UPDATE_ONCE
