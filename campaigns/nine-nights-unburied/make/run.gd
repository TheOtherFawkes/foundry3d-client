extends SceneTree
# Writes the campaign's scene files:
#   godot --headless --path client -s <this folder>/run.gd -- [scene names...]


func _initialize() -> void:
	go.call_deferred()


func go() -> void:
	var dir: String = (get_script() as Script).resource_path.get_base_dir()
	var only := OS.get_cmdline_user_args()
	_write(dir, "actors", load(dir.path_join("actors.gd")).make())
	if FileAccess.file_exists(dir.path_join("papers.gd")):
		_write(dir, "papers", load(dir.path_join("papers.gd")).make())
	for name in ["corpse-house", "gallows-road", "drowned-camp", "tollen", "the-quiet-mouth"]:
		if (not only.is_empty() and not name in only) or not FileAccess.file_exists(dir.path_join(name.replace("-", "_") + ".gd")):
			continue
		var d: Dictionary = load(dir.path_join(name.replace("-", "_") + ".gd")).make(load(dir.path_join("b.gd")))
		_write(dir, name, d)
		print(name, ": ", d["scene"].get("props", []).size(), " objects, ", d["creatures"].size(), " creatures")
	quit()


func _write(dir: String, name: String, d: Dictionary) -> void:
	var f := FileAccess.open(dir.path_join("../" + name + ".json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(d, "" if d.has("scene") else "\t", false) + "\n")
	f.close()
