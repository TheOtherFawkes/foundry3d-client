extends "res://tests/ground_check.gd"
# Checks the Generator's groups: each house's picks, the same layout number, saving, presets,
# placing a building, and that settings without groups make the map they always made:
#   godot --headless --path client res://tests/generator_check.tscn

const Gen := preload("res://dungeon_gen.gd")
const BEFORE := "fd8a6c4"      # the last commit without groups
const FACES := [["bricks", 2], ["moss", 1], ["", 1]]
const BASES := [["rock", 1], ["cobble", 1]]
const FLOORS := [["planks", 1], ["tiles", 1]]
const WALLS := [["stone", 1], ["marble", 1]]
const WALL_STYLES := [["kit_plaster", 1], ["kit_brick", 1], ["plain", 1]]

var ended := 0


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	_same_as_before()
	await _check()
	await _window()
	ok("every part ran to its end", ended == 3, ended)  # (a script error stops one)
	print("GENERATOR CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


# Every shipped preset, with the generator of BEFORE (from git) and with this one.
func _same_as_before() -> void:
	var out := []
	var done := OS.execute("git", ["-C", ProjectSettings.globalize_path("res://"), "show", BEFORE + ":./dungeon_gen.gd"], out)
	var was := GDScript.new()
	was.source_code = str(out[0]) if not out.is_empty() else ""
	if done != 0 or was.reload() != OK:
		ok("the generator of " + BEFORE + " can be read from git", false, out)
		return
	var other := []
	for preset in Gen.PRESETS:
		for i in 6:
			var o: Dictionary = Gen.PRESETS[preset].duplicate()
			o.merge({"seed": i + 1, "levels": 1 + i % 3, "hills": 0.6 * (i % 2), "round": 0.2 * (i % 3)}, true)
			if i > 2:
				o["style"] = ["theme", "kit_plaster", "plain"][i - 3]
			if o["hall_len"] == 0.0 and o["round"] > 0.0 and o.get("kind", "rooms") == "rooms":
				continue  # (round rooms side by side meet widely enough to walk through since then)
			# (but for the clutter: what stands in the way is taken out since then)
			var maps: Array = [was.generate(o), Gen.generate(o)]
			for map in maps:
				map["scene"].erase("props")
				map["scene"].erase("propLights")
			var chambers := true
			if o.get("kind", "") == "cave":
				# (a cave's tunnels are wider since then, and stretches are added where the way was too narrow)
				var both: Array = maps.map(func(map): return map["scene"]["rooms"].map(func(r): return JSON.stringify(r)))
				chambers = both[0].filter(func(r): return r in both[1]).size() >= maps[0]["rooms"] + int(o["levels"]) - 1  # (and the wells)
				for map in maps:
					map["scene"].erase("rooms")
			if not chambers or JSON.stringify(maps[0]) != JSON.stringify(maps[1]):
				other.append("%s, layout %d" % [preset, i + 1])
	# Only the halls the slopes run up in are open above, whatever is added.
	var open_top := []
	for i in 40:
		var o: Dictionary = Gen.PRESETS["Cave"].duplicate()
		o.merge({"seed": i + 1, "levels": 3, "height": 8.0}, true)
		if Gen.generate(o)["scene"]["rooms"].filter(func(r): return r["cut"] == 0 and r["roof"] == 0).size() != 2:
			open_top.append(i + 1)
	ok("caves: no holes in the ceiling", open_top.is_empty(), open_top)
	ok("settings without groups make the same maps as before", other.is_empty(), other)
	ended += 1


func _settings(kind: String) -> Dictionary:
	return {"kind": kind, "rooms": 60 if kind == "town" else 6, "size": 6.0, "seed": 7, "theme": "village", "hills": 0.5, "clutter": 0.2,
			"face": FACES, "base": BASES, "floor": FLOORS, "wall": WALLS, "style": WALL_STYLES}


# The texture of a room's part in scene data; "" = none of its own.
func _tex(data: Dictionary, r: Dictionary, key: String) -> String:
	return str(data["textures"][r[key]]["t"]) if r.has(key) and r[key] >= 0 else ""


func _ids(group: Array) -> Array:
	return group.map(func(e): return e[0])


func _check() -> void:
	var v = dm.view
	var data: Dictionary = Gen.generate(_settings("town"))["scene"]
	var kit: Array = data["rooms"].filter(func(r): return Gen.Models.is_kit(str(r.get("st", ""))))
	ok("a town with all three styles", _ids(WALL_STYLES).all(func(s): return data["rooms"].any(func(r): return str(r.get("st", "plain")) == s)))
	ok("every kit house has a face and a base of its group", kit.all(func(r): return _tex(data, r, "kf") in _ids(FACES) and _tex(data, r, "kb") in _ids(BASES)))
	for part in [["kf", FACES, kit], ["kb", BASES, kit], ["f", FLOORS, data["rooms"]], ["w", WALLS, data["rooms"]]]:
		ok("all of the group come up: " + part[0], _ids(part[1]).all(func(id): return part[2].any(func(r): return _tex(data, r, part[0]) == id)))
	# The walls inside a house are those of the house.
	ok("a house looks whole", data["lines"].all(func(l):
		var mid := Vector2(l["a"][0] + l["b"][0], l["a"][1] + l["b"][1]) / 2.0
		return data["rooms"].any(func(r):
			var pts := PackedVector2Array(r["p"].map(func(q): return Vector2(q[0], q[1])))
			return Geometry2D.is_point_in_polygon(mid, pts) and ["st", "kf", "kb", "w"].all(func(k): return r.get(k) == l.get(k)))))
	ok("the same layout number: the same town", JSON.stringify(Gen.generate(_settings("town"))["scene"]) == JSON.stringify(data))
	var other := _settings("town")
	other.merge({"face": "plaster", "base": "", "floor": "stone", "wall": "wood"}, true)
	ok("other textures: the same layout", JSON.stringify(Gen.generate(other)["scene"]["rooms"].map(func(r): return r["p"])) == JSON.stringify(data["rooms"].map(func(r): return r["p"])))
	for styles in [["kit_plaster", WALL_STYLES], ["theme", [["theme", 1], ["kit_brick", 1]]]]:
		var towns: Array = styles.map(func(st):
			other["style"] = st
			return JSON.stringify(Gen.generate(other)["scene"]["rooms"].map(func(r): return r["p"])))
		ok("one more style beside %s: the same layout" % styles[0], towns[0] == towns[1])
	# In the game, saved and loaded.
	var looks := func(d: Dictionary) -> Array:
		return d["rooms"].map(func(r): return ["f", "w", "kf", "kb"].map(func(k): return _tex(d, r, k)) + [str(r.get("st", "plain"))])
	await v.load_data(data)
	await _wait(3)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	ok("saved as made", looks.call(saved) == looks.call(data))
	await v.load_data(saved)
	await _wait(3)
	ok("loaded and saved again", looks.call(v.to_data()) == looks.call(data))
	# A single building, placed in a scene that has textures already.
	var house: Dictionary = Gen.generate(_settings("building"))["scene"]
	var had: int = v.rooms.size()
	dm.undo_mark("Place building")
	dm.stamp = house
	await dm._place_stamp(Vector2(300, 300))
	dm.stamp = null
	await _wait(3)
	ok("a placed building keeps its looks", v.rooms.size() == had + 1 and looks.call(v.to_data())[-1] == looks.call(house)[0], [looks.call(v.to_data())[-1], looks.call(house)[0]])
	var cave := Gen.generate(_settings("cave"))["scene"] as Dictionary
	var deep := _settings("rooms")
	deep["levels"] = 2
	var dungeon := Gen.generate(deep)["scene"] as Dictionary
	ok("dungeon and cave: floors of the group", (cave["rooms"] + []).all(func(r): return r["cut"] == 1 or _tex(cave, r, "f") in _ids(FLOORS))
			and dungeon["rooms"].all(func(r): return r["cut"] == 1 or _tex(dungeon, r, "f") in _ids(FLOORS)))
	ended += 1


# The Generator window: what it is given comes back, old presets too.
func _window() -> void:
	var g = dm.generator
	for preset in Gen.PRESETS:
		g._apply(Gen.PRESETS[preset])
		var now: Dictionary = g.settings()
		var want := Gen.clean(Gen.PRESETS[preset])
		ok("window, preset " + preset, Gen.GROUPS.keys().all(func(k): return JSON.stringify(now[k]) == JSON.stringify(want[k])), now)
	g._apply(_settings("town"))
	var full: Dictionary = Gen.clean(_settings("town"))
	ok("window with groups", Gen.GROUPS.keys().all(func(k): return JSON.stringify(g.settings()[k]) == JSON.stringify(full[k])), g.settings())
	var stored: Dictionary = Gen.clean(JSON.parse_string(JSON.stringify(g.settings())))
	ok("a preset file keeps them", JSON.stringify(stored) == JSON.stringify(g.settings()))
	for kind in ["town", "rooms", "building", "cave"]:
		for made in ["kit_brick", "plain"]:
			var o := _settings(kind)
			o["style"] = made
			g._apply(o)
			var on: bool = made == "kit_brick" and kind != "cave"
			ok("window, %s %s: only the textures of what is built" % [kind, made], g._parts["face"][0].visible == on and g._parts["base"][0].visible == on
					and g._group_rows["wall"][3].text == ("Roofs" if on else "Walls"))
	g._apply(_settings("town"))
	g._select(g._made, "procedural")
	g._change_made()
	ok("procedural: none of its styles is modular", not g._modular(g._groups["style"]) and not g._parts["face"][0].visible, g._groups["style"])
	g._select(g._made, "modular")
	g._change_made()
	ok("back to modular: the styles as they were", JSON.stringify(g.settings()["style"]) == JSON.stringify(full["style"]), g.settings()["style"])
	g._open_group("face")
	await _wait(3)
	ok("the group's own window", g._group_list.visible and g._group_list._items.get_root().get_child_count() == FACES.size())
	g._group_list.hide()
	ended += 1
