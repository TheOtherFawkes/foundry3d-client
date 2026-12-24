extends Node
# Checks the road of travel scenes (road.gd):
#   godot --headless --path client res://tests/travel_check.tscn
#   SHOTS=<folder> xvfb-run godot --path client res://tests/travel_check.tscn     also takes pictures

const Road := preload("res://road.gd")
const AR := preload("res://asset_roles.gd")

var m
var bad := 0


func _check(what: String, ok: bool) -> void:
	print(("ok       " if ok else "PROBLEM  ") + what)
	bad += 0 if ok else 1


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _look(player: bool, at: Vector3, to: Vector3) -> void:
	m.view.fx.dm = not player
	m.view.fx.fog.from_above = func(): return not player
	m.view.fx.apply_env()
	m.camera.near = 0.05
	m.camera.far = m.view.fx.sky.far_plane() if player else 4000.0
	m.camera.look_at_from_position(at, to)
	await _frames(20)


func _shot(title: String) -> void:
	var dir := OS.get_environment("SHOTS")
	if dir != "":
		await _frames(30)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(dir.path_join(title + ".png"))


func _same(what: String, a: Dictionary, b: Dictionary) -> void:
	_check(what, a == b)
	for k in a.merged(b):
		if a.get(k) != b.get(k):
			print("   ", k, ": ", str(a.get(k)).left(300), "\n    not ", str(b.get(k)).left(300))


func _objects(road) -> int:
	return road.strips.values().map(func(s): return s.placed.values().map(func(l): return l.size() / 5).reduce(func(a, b): return a + b, 0)).reduce(func(a, b): return a + b, 0)


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _frames(20)
	m.set_process(false)
	m._show_only(null)
	var v = m.view
	var road = v.road
	print("clutter lists: ", AR.role_names().map(func(n): return "%s (%d)" % [n, AR.role_items(n).size()]))
	var clutter: Array = [["tree_gen", 2.0, [["tree_gen", 1.0]]], ["kind:bush_gen", 2.0, [["bush_gen", 1.0]]], ["x", 5.0, [["grass", 3.0], ["flowers", 1.0]]], ["rocks", 1.0, [["rock", 1.0], ["boulder", 0.3]]]]
	var own: Array = Array(OS.get_environment("LISTS").split(",", false))
	if not own.is_empty():
		clutter = own.map(func(n): return [n, 1.0, Road.kinds_of(n)])
	var data := {"format": 1, "textures": [{"t": "dirt", "s": 2.0}, {"t": "leaves", "s": 2.0}], "base": 1, "sky": {"k": "day"},
			"distance": {"on": 1, "d": 120}, "travel": {"on": 1, "path": 0, "clutter": clutter, "dens": 8, "seed": 5}}
	data = JSON.parse_string(JSON.stringify(data))
	await v.load_data(data)
	await _look(true, Vector3(0.5, 0.85, 0), Vector3(0.3, 0.8, -10))
	var saved: Dictionary = v.to_data()
	_check("the road is saved", saved["travel"]["on"] == 1 and saved["textures"][int(saved["travel"]["path"])]["t"] == "dirt" and saved["travel"]["clutter"].size() == clutter.size())
	_check("scenery stands on both sides", _objects(road) > 100)
	await _shot("road")
	var first: Dictionary = road.plan(-3)
	# Far along the road, and back again.
	var t := Time.get_ticks_usec()
	await _look(true, Vector3(0.5, 0.85, -60000), Vector3(0.3, 0.8, -60010))
	_check("scenery far along the road", road.strips.has(-2501) and _objects(road) > 100)
	_check("the ground reaches there", v.sheet._beyond_at.distance_to(Vector2(0, -60000)) < 100.0)
	await _shot("road_far")
	await _look(true, Vector3(0.5, 0.85, 0), Vector3(0.3, 0.8, -10))
	_check("the same strip comes back the same", road.plan(-3) == first and road.strips[-3].placed == first)
	var worst := 0.0
	for i in 200:
		m.camera.position.z -= 0.5
		t = Time.get_ticks_usec()
		road._process(0.0)
		worst = maxf(worst, (Time.get_ticks_usec() - t) / 1000.0)
	print("longest step while walking: %.1f ms" % worst)
	# A clearing: laid ground, rooms.
	await _look(true, Vector3(0, 0.85, -60), Vector3(8, 0.8, -70))
	var before: Dictionary = v.to_data()
	v.ground_changed(v.ground.lay([{"outer": PackedVector2Array([Vector2(3, -80), Vector2(20, -80), Vector2(20, -60), Vector2(3, -60)]), "holes": []}], {"t": "sand", "s": 1.0, "r": 0, "c": "ffffff"}, 0.0))
	await get_tree().create_timer(0.5).timeout
	await _frames(5)
	var inside := 0
	for s in road.strips.values():
		for l in s.placed.values():
			for i in range(0, l.size(), 5):
				inside += 1 if l[i] > 3 and l[i] < 20 and l[i + 2] > -80 and l[i + 2] < -60 else 0
	_check("nothing grows on laid ground", inside == 0)
	await _shot("clearing")
	var after: Dictionary = v.to_data()
	v.apply_data(after, before, true)
	_same("undo brings the scene back", v.to_data(), before)
	var off: Dictionary = before.duplicate(true)
	off.erase("travel")
	off["textures"].pop_front()
	off["base"] = 0
	v.apply_data(before, off, true)
	await _frames(3)
	_same("without the road", v.to_data(), off)
	_check("undo takes the road away", road.strips.is_empty() and v.sheet.base != road._mat)
	v.apply_data(off, before, true)
	await _frames(20)
	_same("with it again", v.to_data(), before)
	_check("and brings it back", not road.strips.is_empty() and v.sheet.base == road._mat)
	await _look(false, Vector3(0, 40, 10), Vector3(0, 0, -5))
	await _shot("from_above")
	# Lamps don't light a piece of ground that is much more than a thousand squares wide.
	for at in [Vector3(3, 2, -3870), Vector3(70, 2, 40)]:
		await _look(true, at, at + Vector3(0, -1, -3))
		var big := 0.0
		var area := 0.0
		var all := Rect2(v.sheet.beyond[0].position.x, v.sheet.beyond[0].position.z, 0, 0)
		for n: MeshInstance3D in v.sheet.beyond:
			var b := n.global_transform * n.get_aabb()
			var r := Rect2(b.position.x, b.position.z, b.size.x, b.size.z)
			area += r.get_area()
			all = all.merge(r)
			if r.grow(500).has_point(Vector2(at.x, at.z)):
				big = maxf(big, maxf(r.size.x, r.size.y))
		_check("small pieces of ground around the camera (%d)" % int(big), big > 0 and big < 1000)
		var gone: float = v.sheet.reach().intersection(all).get_area()
		_check("together they are the whole ground", absf(area + gone - all.get_area()) < all.get_area() * 1e-5)
	print("%d problems" % bad)
	get_tree().quit(1 if bad else 0)
