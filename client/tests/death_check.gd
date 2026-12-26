extends "res://tests/cave_place_check.gd"
# Checks that the view of a player whose character is down rises no further than the ceiling, in carved
# caves, rooms and village houses, and that the reaper finds a place inside, and is seen coming:
#   xvfb-run -a godot --rendering-method gl_compatibility --audio-driver Dummy --path client res://tests/death_check.tscn


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	RenderingServer.render_loop_enabled = false  # (nothing here looks at the picture)
	Engine.max_fps = 60
	await _wait(20)
	v = m.view
	m.link.user_id = "p1"
	_msg({"type": "joined", "role": "player", "character": {"name": "Mike", "hp": 5, "maxHp": 5}, "position": {"x": 0, "z": 0, "y": 0}})
	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.PRESETS["Carved cave"].duplicate()
	o.merge({"seed": 4, "climb": 14.0, "loops": 1.0, "clutter": 0.0}, true)
	var made: Dictionary = Gen.generate(o)
	cave = made["cave"]
	await _scene(made["scene"])
	for p in _spots(cave).slice(0, 8):
		await _die(p, "cave at %s" % p, v.rock.ceiling(Vector2(p.x, p.z), p.y))
	for kit in [false, true]:
		var room := {"p": [[-4, -3], [4, -3], [4, 3], [-4, 3]], "h": 2.0, "roof": 1}
		if kit:
			room["st"] = "kit:plaster"
		await _scene({"format": 1, "rooms": [room]})
		await _wait(60)  # (kit walls are drawn together by now)
		for p in [Vector3.ZERO, Vector3(3.6, 0, 2.6)]:
			await _die(p, "%s at %s" % ["village house" if kit else "room", p], 2.0)
	await _scene({"format": 1, "rooms": []})
	await _die(Vector3.ZERO, "outside", INF)
	print("DEATH CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _scene(data: Dictionary) -> void:
	m.load_state = "run"
	await v.load_data(data)
	while not v.rock.work():
		await get_tree().process_frame
	m.load_state = ""
	m.load_name = "hall"
	await _wait(5)


func _die(p: Vector3, what: String, ceiling: float) -> void:
	m.death.reset()
	m.token.position = p
	m.token.rotation.y = randf() * TAU
	m._update_camera()  # (the view starts at the eyes)
	_msg({"type": "fallen", "as": "", "down": {"state": "out", "title": "Down", "text": "Broken", "after": ""}})
	await _wait(2)
	m.death.up_for = m.death.RISE_TIME  # all the way up
	var got := false
	var since := Time.get_ticks_msec()
	while not got and Time.get_ticks_msec() - since < 3000:
		await _wait(1)
		got = m.death.placed and m.death.reaper.visible
	await _wait(5)
	var c: Vector3 = m.camera.position
	var free: bool = c.y < ceiling and (v.rock.ceiling(Vector2(p.x, p.z), p.y) == -INF or v.rock.at(c) > 0.1)
	ok("%s: the view ends %.1f above the ground, ceiling %.1f" % [what, c.y - p.y, ceiling - p.y], free and c.y > p.y + 0.5 and (ceiling < INF or c.y > p.y + 3.0), c)
	ok("... and the reaper stands there", got)
	_msg({"type": "fallen", "as": "", "down": {"state": "dead", "title": "DEAD", "text": "Dead", "after": ""}})
	await _wait(2)
	m.death.t = m.death.NEVER_SEEN + 1.0
	var clear := true
	since = Time.get_ticks_msec()
	while Time.get_ticks_msec() - since < 8000:
		await _wait(1)
		if m.death.stage != "rush":
			break
		clear = clear and not v.blocks_line(m.camera.position - Vector3(0, v.EYE, 0), m.death.reaper.position)
	ok("... it comes in plain view", clear and m.death.stage == "black", m.death.stage)
