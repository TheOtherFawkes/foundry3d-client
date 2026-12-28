extends Node

const AssetCache := preload("res://asset_cache.gd")
var cache
var reports: Array = []
var url := ""

func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--url="):
			url = arg.trim_prefix("--url=")
	cache = AssetCache.new()
	add_child(cache)
	cache.send = func(msg: Dictionary): reports.append(msg)
	cache.setup(url, "")
	call_deferred("_check")


func _check() -> void:
	cache.want_look(["files/small.png", "files/large.png"])
	await get_tree().create_timer(12.0).timeout
	var small: String = cache.local_path("files/small.png")
	var large: String = cache.local_path("files/large.png")
	var big := reports.filter(func(m): return m.get("type") == "picture-big")
	var ok := FileAccess.file_exists(small) and not FileAccess.file_exists(large) and big.size() == 1 and int(big[0].get("bytes", -1)) == 0
	print("BIG_PICTURE_CACHE ", JSON.stringify({"ok": ok, "small": FileAccess.file_exists(small), "large": FileAccess.file_exists(large), "reported": big}))
	get_tree().quit(0 if ok else 1)
