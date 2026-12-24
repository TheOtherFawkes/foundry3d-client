extends Node
# How smooth the loading screen's game stays while a scene loads, and how long loading takes:
#   godot --path client res://tests/load_bench.tscn -- --scene=town|cave|rooms [--file=<scene.json>] [--soft] [--people=30]
# --soft: every edge of the scene is a soft one, as "Whole scene" in Smooth edges makes them. --people: so many different characters stand there.
# Goes the players' real way (main.gd _show_scene). Prints the frames that took long.

var m
var frames: Array = []     # [ms, step, items built]
var last := 0
var watch := false
var people := 0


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
	var soft := false
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			which = a.trim_prefix("--scene=")
		elif a.begins_with("--file="):
			file = a.trim_prefix("--file=")
		elif a == "--soft":
			soft = true
		elif a.begins_with("--people="):
			people = int(a.trim_prefix("--people="))
	var data: Dictionary
	if file != "":
		data = JSON.parse_string(FileAccess.get_file_as_string(file))
		data = data.get("scene", data)  # (the game's own copies: user://scenes)
	else:
		var Gen = load("res://dungeon_gen.gd")
		var o: Dictionary = Gen.clean({"kind": which, "rooms": 40, "size": 7.0, "vary": 0.5, "clutter": 0.6, "hills": 2.0,
				"roofs": true, "theme": "village" if which == "town" else "dungeon", "style": "theme", "doors": 0.9, "floor": "planks", "wall": "plaster"})
		o["seed"] = 4
		data = JSON.parse_string(JSON.stringify(Gen.generate(o)["scene"]))
	if soft:
		data["soft"] = []
		var levels := {0.0: true}
		for r in data.get("rooms", []):
			levels[float(r.get("y", 0.0))] = true
		for y in levels:
			for k in ["", "floor", "foot", "corner", "roof"]:
				data["soft"].append({"p": [[-90, -90], [90, -90], [90, 90], [-90, 90]], "h": [], "y": y, "w": 0.67, "k": k})
		for o in data.get("props", []):
			while o.size() < 21:
				o.append([0, -1, 0, "", -1, 0, 0, 0, 0, 0, "", 1, 0, 0, 0.67][o.size() - 6])
			o[20] = 0.67
	for round in ["first", "again"]:
		await _load(round, data)
		print("BUILT %s" % _fingerprint(m.view))
		if people > 0:
			var there: Array = m.others.values() + m.enemies.values()
			print("BUILT %d characters: %s" % [there.size(), " ".join(there.map(func(o): return _fingerprint(o["node"], false).get_slice(" ", 2)))])
	get_tree().quit()


# What stands in the scene: meshes, their points, their textures.
func _fingerprint(root: Node, places := true) -> String:
	var list: Array = []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or mi.is_queued_for_deletion():
			continue
		var line := "" if not places else "%s %s" % [str(mi.global_transform.origin.snapped(Vector3.ONE * 0.01)), str(mi.get_aabb().size.snapped(Vector3.ONE * 0.01))]
		for i in mi.mesh.get_surface_count():
			var mat = mi.get_active_material(i)
			if mi.mesh is ArrayMesh:
				if not _seen.has(mi.mesh):
					_seen[mi.mesh] = {}
				if not _seen[mi.mesh].has(i):
					var arrays: Array = mi.mesh.surface_get_arrays(i)
					_seen[mi.mesh][i] = hash([arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_NORMAL], arrays[Mesh.ARRAY_TEX_UV], arrays[Mesh.ARRAY_TEX_UV2], arrays[Mesh.ARRAY_INDEX]])
				line += " %x" % _seen[mi.mesh][i]
			else:
				line += " p"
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
	var creatures := _creatures(people)
	await get_tree().process_frame
	last = Time.get_ticks_usec()
	watch = true
	var t0 := Time.get_ticks_msec()
	m._load_begin("Bench")
	if people > 0:
		var list := []
		for i in people:
			list.append({"userId": "p%d" % i, "name": "Somebody %d" % i, "x": (i % 10) - 5.0, "z": floorf(i / 10.0), "rot": 0.0, "y": 0.0})
		m.held_positions = {"type": "positions", "scene": "Bench", "players": list, "enemies": creatures}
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


# The game's own models, and ones with a look: an object, a classic character, a modular one.
func _creatures(n: int) -> Array:
	var Avatar = load("res://avatar.gd")
	var kinds: Array = Avatar.ENEMY_MODELS.keys()
	var out := []
	for i in n:
		var e := {"id": "e%d" % i, "name": "Creature", "type": kinds[i % kinds.size()], "x": (i % 10) - 5.0, "z": 5.0 + floorf(i / 10.0), "y": 0.0, "rot": 0.0, "hp": 5, "maxHp": 5}
		if i % 2 == 1:
			e["lk"] = "k%d" % i
			var look: Dictionary = [Avatar.default_look("Creature %d" % i), load("res://character_parts.gd").preset("Mage"), {"v": 1, "obj": "barrel"}][i / 2 % 3]
			m.enemy_looks[e["id"]] = {"lk": e["lk"], "look": look}
		out.append(e)
	return out
