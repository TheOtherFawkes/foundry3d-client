extends "res://tests/terrain_bench.gd"
# Checks how lamps light the mist (mist_light.gd): where a wall or shut door stands between
# a lamp and the mist it must stay dark, elsewhere it must be lit; and how long it takes:
#   godot --headless --path client res://tests/mist_check.tscn

const Rooms := preload("res://rooms.gd")
var bad := 0
var lamps


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	var Gen = load("res://dungeon_gen.gd")
	for o in [{"kind": "rooms", "rooms": 12, "levels": 2, "doors": 1.0}, {"kind": "cave", "rooms": 8}, {"kind": "town", "rooms": 20, "hills": 2.0, "doors": 0.9}]:
		var opts: Dictionary = o.duplicate()
		opts.merge({"size": 7.0, "vary": 0.5, "clutter": 0.0, "drip_density": 0.0, "roofs": true, "style": "plain", "floor": "planks", "wall": "plaster"})
		opts = Gen.clean(opts)
		opts["seed"] = 4
		var data: Dictionary = Gen.generate(opts)["scene"]
		data["lights"] = []
		for i in data["rooms"].size():
			var r: Dictionary = data["rooms"][i]
			if i % maxi(1, data["rooms"].size() / 14) == 0 and int(r.get("cut", 0)) == 0:
				var c := Vector2.ZERO
				for p in r["p"]:
					c += Vector2(p[0], p[1]) / r["p"].size()
				data["lights"].append({"x": c.x + 0.3, "z": c.y + 0.2, "y": r.get("y", 0.0), "h": 1.4, "b": 3, "d": 12, "c": "ffb040", "neg": 0})
		data["lighting"] = {"on": 1, "amb": 5}
		data["fog"] = {"on": 1, "c": "c4ccd4", "dd": 0.0, "md": 0.6, "h": 1.0, "sp": 0.3, "dir": 90, "in": 1, "out": 1}
		await dm.view.load_data(data)
		dm.view.fx.quality = 2
		await _wait(200)
		_scene(o["kind"])
	print("MIST CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


# Where the shader's middle direction says there is light.
func _lit(id: int, s: int, p: Vector3) -> int:
	var k = lamps._known.get(id)
	if k == null or not k["rows"].has(s):
		return -1
	var d := Vector2(p.x - k["at"].x, p.z - k["at"].z)
	var dirs: int = lamps.DIRS
	var i := posmod(floori(d.angle() / TAU * dirs), dirs)
	var o: int = (k["rows"][s] * dirs + i) * 2
	return 1 if d.length() > lamps._ways[o] and d.length() < lamps._ways[o + 1] else 0


func _scene(name: String) -> void:
	var v = dm.view
	lamps = v.fx.fog._lamps
	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var leaks := 0
	var dark := 0
	var n := 0
	var other := 0
	var other_lit := 0
	for l: OmniLight3D in v.fx.shining():
		var a := l.global_position
		for i in 1500:
			var q := Vector2(a.x, a.z) + Vector2.from_angle(rng.randf() * TAU) * rng.randf() * l.omni_range
			for area in v.fx.fog._areas:
				if not Rooms.inside([area], q) or absf(area["y"] - a.y) > 6.0:
					continue
				var at := Vector3(q.x, area["y"] + 0.5, q.y)
				var lit := _lit(l.get_instance_id(), lamps.storey(area["y"]), at)
				if a.y < area["y"] or a.y > area["y"] + 2.0:
					other += 1
					other_lit += int(lit == 1)
					continue
				n += 1
				var blocked: bool = v.light_blocked(a, at, "l")
				leaks += int(blocked and lit == 1)
				dark += int(not blocked and lit != 1)
	var t := Time.get_ticks_usec()
	var made := 0
	for id in lamps._known.keys():
		var k: Dictionary = lamps._known[id]
		lamps._make_rows(id, k["at"], k["reach"], k["sig"], [])
		made += 1
	t = Time.get_ticks_usec() - t
	print("%s: %d lamps, %d storeys, %d walls; %d spots, %d lit through walls, %d wrongly dark; other storeys %d spots, %d lit; %.2f ms for a lamp that moves" % [
			name, made, lamps._storeys.size(), v.wall_parts.size(), n, leaks, dark, other, other_lit, t / 1000.0 / maxi(made, 1)])
	if n < 1000 or leaks > n * 0.01 or dark > n * 0.02:
		bad += 1
