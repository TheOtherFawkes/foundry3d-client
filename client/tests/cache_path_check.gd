extends Node

const AssetCache := preload("res://asset_cache.gd")
const Textures := preload("res://textures.gd")

var bad := 0


func _ready() -> void:
	var cache := AssetCache.new()
	add_child(cache)
	cache.server_dir = ProjectSettings.globalize_path("user://cache_path_check/files")
	for key in ["files/../../x", "assets/../../x", "assets/..\\x"]:
		_check(key, cache.local_path(key) == "")
	for key in ["files/a.png", "files/a..b.png", "files/a name ü%#.png", "files/C:x", "assets/a.png", "assets-external/a.png", "modular.json", "web/https://example.test/a/../b"]:
		var path := cache.local_path(key)
		_check(key, path != "" and _inside(key, path, cache))
	var odd_root := cache._cache_path("user://cache_path_check/root/../library", "safe/a.png", false)
	_check("library root with ..", odd_root != "")
	var look := {"flat": true, "pic": "foundry3d-library/files/../../x"}
	var keys: Array = cache.look_files(look)
	_check("bad look is unavailable", keys.is_empty() and cache.missing(keys).is_empty())
	var start := Time.get_ticks_usec()
	for i in 10000:
		cache.local_path("files/a.png")
	print("CACHE PATH CHECK: 10000 calls in %.2f ms" % ((Time.get_ticks_usec() - start) / 1000.0))
	print("CACHE PATH CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	cache.free()
	get_tree().quit(1 if bad else 0)


func _inside(key: String, path: String, cache) -> bool:
	var root := ""
	if key.begins_with("files/") or key.begins_with("web/"):
		root = cache.server_dir
	elif key == "modular.json":
		root = Textures.cache_base
	else:
		root = Textures.library_roots()[Textures.LIBRARIES.find(key.get_slice("/", 0))]
	var base := ProjectSettings.globalize_path(root).simplify_path().trim_suffix("/") + "/"
	return path.simplify_path().begins_with(base)


func _check(what: String, good: bool) -> void:
	if not good:
		bad += 1
	print("ok     " if good else "WRONG  ", what)
