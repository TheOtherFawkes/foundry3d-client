extends Node
# Files that come late or not at all (asset_cache.gd, scene_view.gd):
#   godot --headless --path client res://tests/late_files_check.tscn
# An item whose model arrives after it was laid gets its own look, a model whose picture arrives
# after it was read gets it, and a check for a newer copy that got no answer is made again.

const Cache := preload("res://asset_cache.gd")
const Models := preload("res://models.gd")
const Textures := preload("res://textures.gd")
const SceneView := preload("res://scene_view.gd")
const KEY := "files/late_files_check.txt"

var bad := 0


func _ready() -> void:
	get_tree().create_timer(60.0).timeout.connect(func(): get_tree().quit(1))  # (a script error ends the check without a word)
	_late_model()
	_late_picture()
	_no_answer()
	print("LATE FILES CHECK: %s" % ("all right" if bad == 0 else "%d problem(s)" % bad))
	get_tree().quit(1 if bad else 0)


func _ok(good: bool, text: String) -> void:
	print(("ok       " if good else "PROBLEM  ") + text)
	if not good:
		bad += 1


func _late_model() -> void:
	var view := SceneView.new()
	add_child(view)
	var look := "asset:bundled/late_files_check.obj"
	var list := [{"id": "1", "name": "Coin", "x": 1.0, "z": 1.0, "y": 0.0, "look": look}]
	Models._cache[look] = {}  # not here yet
	view.set_loot(list)
	var stand_in: int = view.laid["1"]
	_ok(view.props[stand_in]["kind"] != look, "something stands in for a model that isn't here: " + view.props[stand_in]["kind"])
	view.set_loot(list)
	_ok(view.laid["1"] == stand_in, "... and stays as long as nothing changes")
	var node := Node3D.new()
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	node.add_child(box)
	Models._cache[look] = Models._info(look, node)  # it arrived
	view.set_loot(list)
	_ok(view.props[view.laid["1"]]["kind"] == look, "the model arrives: the item gets its own look")
	var own: int = view.laid["1"]
	view.set_loot(list)
	_ok(view.laid["1"] == own, "... once")
	view.queue_free()


func _late_picture() -> void:
	var kind := "asset:bundled/late_files_check/box.gltf"
	Textures.set_cache_base("user://late_files_check")
	var path := Models.file_path(kind)
	if not path.begins_with("user://"):
		path = path.replace("/box.gltf", "_%d/box.gltf" % OS.get_process_id())
		kind = kind.replace("/box.gltf", "_%d/box.gltf" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var node := Node3D.new()
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	node.add_child(box)
	box.owner = node
	doc.append_from_scene(node, state)
	doc.write_to_filesystem(state, path)
	node.free()
	var j: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	j["images"] = [{"uri": "box.png"}]
	j["textures"] = [{"source": 0}]
	j["materials"] = [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}]
	j["meshes"][0]["primitives"][0]["material"] = 0
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(j))
	f.close()
	_ok(not Models._load(kind).is_empty() and not _has_picture(kind), "a model whose picture isn't here is there without it")
	var view := SceneView.new()
	add_child(view)
	var list := [{"id": "1", "name": "Box", "x": 1.0, "z": 1.0, "y": 0.0, "look": kind}]
	view.set_loot(list)
	var bare: int = view.laid["1"]
	Models.forget_missing()
	_ok(Models._cache.has(kind), "... and isn't read again as long as nothing came")
	view.set_loot(list)
	_ok(view.laid["1"] == bare, "... nor laid again")
	Image.create_empty(4, 4, false, Image.FORMAT_RGBA8).save_png(path.get_base_dir().path_join("box.png"))
	Models.forget_missing()
	_ok(not Models._load(kind).is_empty() and _has_picture(kind), "the picture arrives: the model has it")
	view.set_loot(list)
	_ok(_pictured(view.props[view.laid["1"]]["node"]), "... and so has the item that lay there already")
	view.queue_free()
	for file in DirAccess.get_files_at(path.get_base_dir()):
		DirAccess.remove_absolute(path.get_base_dir().path_join(file))
	DirAccess.remove_absolute(path.get_base_dir())


func _has_picture(kind: String) -> bool:
	var scene = Models._load(kind).get("scene")
	return _pictured(scene.instantiate() if scene is PackedScene else scene)


func _pictured(root: Node) -> bool:
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		var m := mi.get_active_material(0)
		if m is BaseMaterial3D and (m as BaseMaterial3D).albedo_texture != null:
			return true
	return false


func _no_answer() -> void:
	var cache := Cache.new()
	add_child(cache)
	cache.server_dir = "user://late_files_check"
	var path: String = cache.local_path(KEY)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("old")
	f.close()
	for n in 2:
		cache._queue.erase(KEY)
		_head(cache, HTTPRequest.RESULT_CANT_CONNECT, 0)
		var last: bool = n == 1
		_ok(cache._queue.has(KEY) != last and cache._checked.has(KEY) == last, "no answer, try %d: %s" % [n + 1, "the copy that is here will do" if last else "asked again"])
	cache._checked.clear()
	_head(cache, HTTPRequest.RESULT_SUCCESS, 404)
	_ok(cache._checked.has(KEY) and not cache._queue.has(KEY), "gone from the server: not asked again")
	DirAccess.remove_absolute(path)
	cache.queue_free()


# The answer to a HEAD request for KEY.
func _head(cache: Node, result: int, code: int) -> void:
	var http := HTTPRequest.new()
	cache.add_child(http)
	cache._active[KEY] = http
	cache._head[KEY] = true
	cache._done(result, code, PackedStringArray(), PackedByteArray(), KEY, http)
