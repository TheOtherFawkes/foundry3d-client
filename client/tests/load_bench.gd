extends Node
# How smooth the loading screen's game stays while a scene loads, and how long loading takes:
#   godot --path client res://tests/load_bench.tscn -- --scene=town|cave|rooms [--file=<scene.json>]
# Goes the players' real way (main.gd _show_scene). Prints the frames that took long.

var m
var frames: Array = []     # [ms, step, items built]
var last := 0
var watch := false


func _ready() -> void:
	process_priority = -1000
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	for i in 30:
		await get_tree().process_frame
	m._show_only(null)
	var which := "town"
	var file := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			which = a.trim_prefix("--scene=")
		elif a.begins_with("--file="):
			file = a.trim_prefix("--file=")
	var data: Dictionary
	if file != "":
		data = JSON.parse_string(FileAccess.get_file_as_string(file))
	else:
		var Gen = load("res://dungeon_gen.gd")
		var o: Dictionary = Gen.clean({"kind": which, "rooms": 40, "size": 7.0, "vary": 0.5, "clutter": 0.6, "hills": 2.0,
				"roofs": true, "theme": "village" if which == "town" else "dungeon", "style": "theme", "doors": 0.9, "floor": "planks", "wall": "plaster"})
		o["seed"] = 4
		data = JSON.parse_string(JSON.stringify(Gen.generate(o)["scene"]))
	for round in ["first", "again"]:
		await _load(round, data)
		print("BUILT %s" % _fingerprint(m.view))
	get_tree().quit()


# What stands in the scene: meshes, their points, their textures.
func _fingerprint(root: Node) -> String:
	var list: Array = []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or mi.is_queued_for_deletion():
			continue
		var line := "%s %s" % [str(mi.global_transform.origin.snapped(Vector3.ONE * 0.01)), str(mi.get_aabb().size.snapped(Vector3.ONE * 0.01))]
		for i in mi.mesh.get_surface_count():
			var mat = mi.get_active_material(i)
			line += " %d" % (mi.mesh as ArrayMesh).surface_get_array_len(i) if mi.mesh is ArrayMesh else " p"
			if mat is BaseMaterial3D:
				var t: Texture2D = mat.albedo_texture
				line += "/%s%d%d%s" % [t.get_size() if t != null else "-", mat.transparency, mat.cull_mode, mat.albedo_color.to_html()]
				if t != null and not _seen.has(t):
					var img := t.get_image()
					_seen[t] = img.get_data().slice(0, 200000).hex_encode().hash() if img != null else 0
				line += ":%s:%s" % [_seen.get(t, 0), mat.normal_texture != null]
		list.append(line)
	list.sort()
	return "%d meshes, %x" % [list.size(), "\n".join(list).hash()]


var _seen := {}


func _load(round: String, data: Dictionary) -> void:
	frames = []
	last = Time.get_ticks_usec()
	watch = true
	var t0 := Time.get_ticks_msec()
	m._load_begin("Bench")
	m._show_scene_now("Bench", data)  # no server here: the files are the library's own
	while m.load_state != "" and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	var all := Time.get_ticks_msec() - t0
	# What comes right after the screen has gone.
	var n := frames.size()
	for i in 20:
		await get_tree().process_frame
	watch = false
	var ms: Array = frames.slice(0, n).map(func(f): return f[0])
	ms.sort()
	print("LOAD %s: %d ms, %d frames, middle %.1f, 95%% %.1f, longest %.1f ms; over 25 ms: %d, over 50: %d, over 100: %d, stopped in all %d ms" % [round, all, n,
			ms[n / 2], ms[int(n * 0.95)], ms[-1], ms.filter(func(v): return v > 25).size(), ms.filter(func(v): return v > 50).size(),
			ms.filter(func(v): return v > 100).size(), int(ms.reduce(func(a, v): return a + maxf(v - 17.0, 0.0), 0.0))])
	var long := frames.duplicate()
	long.sort_custom(func(a, b): return a[0] > b[0])
	for f in long.slice(0, 14):
		print("   %.0f ms  %s  %s" % f)


func _process(_d: float) -> void:
	if watch:
		var now := Time.get_ticks_usec()
		frames.append([(now - last) / 1000.0, m.load_step, "%d/%d" % [m.view._load_done, m.view._load_total]])
		last = now
