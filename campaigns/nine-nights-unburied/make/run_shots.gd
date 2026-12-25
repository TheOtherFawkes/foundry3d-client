extends SceneTree


func _initialize() -> void:
	var n = load((get_script() as Script).resource_path.get_base_dir().path_join("shots.gd")).new()
	root.add_child.call_deferred(n)
