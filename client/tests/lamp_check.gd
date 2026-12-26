extends "res://tests/ground_check.gd"
# Several lights on one spot are as bright as the brightest of them, never more (lamp_share.gd):
#   xvfb-run godot --path client res://tests/lamp_check.tscn -- [--time]   (SHOTS=<folder>: pictures)

var pictures := OS.get_environment("SHOTS")
var cam: Camera3D
var look := Vector3(0, 0, 0.5)
var eye := Vector3(0, 11, 7.5)


func _ready() -> void:
	get_window().size = Vector2i(1280, 720)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	var v = dm.view
	v.fx.dm = false
	v.fx.quality = 2
	m.set_process(false)
	for c in m.find_children("*", "CanvasLayer", true, false):
		c.visible = false
	cam = m.camera
	var fires := [_light(-3, 0), _light(3, 0)]
	# Two campfires on open ground: alone and together.
	var one: Image = await _shot("fire_left", {"lights": [fires[0]]})
	var two: Image = await _shot("fire_right", {"lights": [fires[1]]})
	var both: Image = await _shot("fires_both", {"lights": fires})
	_compare("two fires", both, [one, two])
	_compare("three lamps of different colours", await _shot("three", {"lights": [fires[0], _light(3, 0, "4060ff"), _light(0, 3, "40ff60", 1, 5)]}),
			[one, await _shot("blue", {"lights": [_light(3, 0, "4060ff")]}), await _shot("green", {"lights": [_light(0, 3, "40ff60", 1, 5)]})])
	# A wall between them, then with a door in it: neither takes light from the other's room.
	var room := {"rooms": [{"p": [[-8, -5], [8, -5], [8, 5], [-8, 5]], "h": 2.0}], "lines": [{"a": [0, -5], "b": [0, 5], "h": 2.0, "w": -1, "bump": [0, 0], "g": 0}]}
	for open in [false, true]:
		var here := room.duplicate(true)
		if open:
			here["doors"] = [[0, 0]]
		var l: Image = await _shot("", here.merged({"lights": [_light(-2, 0)]}))
		var r: Image = await _shot("", here.merged({"lights": [_light(2, 0)]}))
		_compare("a wall between them" + (" with a doorway" if open else ""), await _shot("rooms_open" if open else "rooms", here.merged({"lights": [_light(-2, 0), _light(2, 0)]})), [l, r])
	# A room upstairs: the lamp below takes nothing from the one above, nor through the floor.
	var tower := {"rooms": [{"p": [[-6, -4], [6, -4], [6, 4], [-6, 4]], "h": 2.0}, {"p": [[-6, -4], [6, -4], [6, 4], [-6, 4]], "h": 2.0, "y": 2.0}]}
	var up := _light(1, 0)
	up["y"] = 2.0
	_compare("a lamp upstairs and one below it", await _shot("storeys", tower.merged({"lights": [_light(-1, 0), up]})),
			[await _shot("", tower.merged({"lights": [_light(-1, 0)]})), await _shot("", tower.merged({"lights": [up]}))])
	# A carried torch beside a campfire, and walking.
	var walker := Node3D.new()
	add_child(walker)
	walker.position = Vector3(1, 0, 0)
	v.fx.set_carried("t", walker, [2.0, 7.0, "ffb060"])
	var torch: Image = await _shot("", {})
	_compare("a campfire and a carried torch", await _shot("torch", {"lights": [fires[0]]}), [one, torch])
	v.fx.set_carried("t", walker, null)
	walker.queue_free()
	# A carved cave: rock between the lamps.
	var opts: Dictionary = load("res://dungeon_gen.gd").clean({"kind": "cave", "caves": "carved", "rooms": 4, "clutter": 0.0, "drip_density": 0.0, "climb": 0.0})
	opts["seed"] = 3
	var cave: Dictionary = load("res://dungeon_gen.gd").generate(opts)["scene"]
	cave.erase("props")
	var at_spawn: Array = cave["spawn"]
	var l1 := _light(at_spawn[0], at_spawn[1])
	var l2 := _light(at_spawn[0] + 3.0, at_spawn[1] + 1.0)
	for l in [l1, l2]:
		l["y"] = at_spawn[2] if at_spawn.size() > 2 else 0.0
	look = Vector3(at_spawn[0], l1["y"], at_spawn[1])
	eye = Vector3(-1.0, 1.0, 1.0)
	var c1: Image = await _shot("cave_one", cave.merged({"lights": [l1]}, true))
	var c2: Image = await _shot("", cave.merged({"lights": [l2]}, true))
	_compare("two lamps in a carved cave", await _shot("cave", cave.merged({"lights": [l1, l2]}, true)), [c1, c2])
	look = Vector3(0, 0, 0.5)
	eye = Vector3(0, 11, 7.5)
	# An object that casts no shadow: the ground behind it is as if it weren't there.
	var pillar := ["pillar", 0, 0, 0, 1.0, -1, 0, -1, 0]
	var lamp := {"lights": [_light(-2, 0)]}
	var bare: Image = await _shot("", lamp)
	var dark: Image = await _shot("shadow", lamp.merged({"props": [pillar]}))
	var id: int = dm.view.props.keys()[0]
	dm.view.set_prop_shadow(id, false)
	var saved: Dictionary = dm.view.to_data()
	ok("it is saved with the scene", saved["props"][0].size() == 24 and int(saved["props"][0][23]) == 1, str(saved["props"][0]))
	var none: Image = await _shot("no_shadow", saved)
	var spot := Vector2i(cam.unproject_position(Vector3(1.5, 0, 0)))
	var at := func(i: Image) -> float: return i.get_pixelv(spot).get_luminance()
	ok("with a shadow it is dark behind it, without one as bright as before", at.call(dark) < at.call(bare) * 0.75 and absf(at.call(none) - at.call(bare)) < 0.03, "%.2f %.2f %.2f" % [at.call(bare), at.call(dark), at.call(none)])
	await dm.view.apply_data(saved, saved.merged({"props": [pillar]}, true))
	ok("undone it casts one again", not dm.view.props.values()[0].get("ns", false) and dm.view.to_data()["props"][0].size() < 24, "")
	if "--time" in OS.get_cmdline_user_args():
		for n in [1, 2, 6, 12, 24]:
			var list := []
			for i in n:
				list.append(_light((i % 6) * 2.5 - 6, (i / 6) * 2.5 - 4))
			await _shot("many" if n == 24 else "", {"lights": list})
			var t := Time.get_ticks_usec()
			for i in 30:
				await get_tree().process_frame
			print("%2d lamps: %.1f ms a frame" % [n, (Time.get_ticks_usec() - t) / 30000.0])
	print("LAMP CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _light(x: float, z: float, c := "ffb060", b := 2.0, d := 7.0) -> Dictionary:
	return {"x": x, "z": z, "y": 0, "h": 1.0, "b": b, "d": d, "c": c, "neg": 0, "on": ""}


func _shot(file: String, scene: Dictionary) -> Image:
	await dm.view.load_data(scene.merged({"format": 1, "lighting": {"on": 1, "amb": 0}, "sky": {"k": "dark"}}, true))
	for i in 40:
		cam.current = true
		cam.global_transform = Transform3D(Basis(), look + eye).looking_at(look)
		dm.view.fx._post.visible = false
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if pictures != "" and file != "":
		img.save_png(pictures.path_join(file + ".png"))
	return img


# Every spot of `all` against the brightest of the pictures with one lamp each.
func _compare(what: String, all: Image, alone: Array) -> void:
	var off := 0
	var worst := 0.0
	var spots := 0
	var lit := 0.0
	for y in range(4, all.get_height(), 8):
		for x in range(4, all.get_width(), 8):
			var a := all.get_pixel(x, y)
			for ch in 3:
				var want := 0.0
				for i: Image in alone:
					want = maxf(want, i.get_pixel(x, y)[ch])
				lit = maxf(lit, want)
				spots += 1
				worst = maxf(worst, absf(a[ch] - want))
				if absf(a[ch] - want) > 0.04:
					off += 1
	ok("%s: as bright as the brightest (%.2f %% of the picture is off by more than 4 %%, most %.2f)" % [what, 100.0 * off / spots, worst], off < spots * 0.01 and lit > 0.3, "brightest %.2f" % lit)
