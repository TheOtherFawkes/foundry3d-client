extends RefCounted
# 4. Tollen: the village whose bell is gone. The streets and houses come from the Generator (layout 5); the
# chapel with its empty belfry, the churchyard and the crypt are built by hand to the east of the square.


static func make(B) -> Dictionary:
	var b = B.new(44)
	var K: float = B.K
	var P: String = B.PROPS
	var KT: String = B.KIT
	var N: String = B.NATURE
	var hor := func(n: String) -> String: return "file:sbs-horror-texture-pack-512x512/Horror_%s-512x512.png" % n
	var o: Dictionary = B.Gen.PRESETS["Town"].duplicate(true)
	o.merge({"seed": 5, "rooms": 8, "hills": 4.0, "plaza": 15.0, "towers": 0, "clutter": 0.75, "soft": 0.9,
			"ground": [[hor.call("Stone_08"), 3.0], ["dirt", 1.0]], "path": [["cobble", 3.0], ["mud", 1.0]],
			"face": [[hor.call("Wall_13"), 2.0], [hor.call("Wall_12"), 2.0], [hor.call("Wall_09"), 1.0], [hor.call("Wall_14"), 1.0], ["", 1.0]]}, true)
	var made: Dictionary = B.Gen.generate(o)
	b.take(made["scene"])
	var s: Dictionary = b.s
	# The green goes: dead trees, dry grass.
	var dead := ["DeadTree_1", "DeadTree_2", "DeadTree_3", "DeadTree_4", "DeadTree_5"]
	var keep := []
	var i := 0
	for p in s["props"]:
		var name: String = str(p[0]).get_file().get_basename()
		var far_east: bool = p[1] > 9.5 and p[1] < 35 and absf(p[2]) < 16
		if far_east and str(p[0]).begins_with("asset:") and not "medieval" in p[0]:
			continue
		if name.contains("Flower") or name.contains("Berries") or name.begins_with("Plant") or name.begins_with("Petal"):
			i += 1
			if i % 3 != 0:
				continue
			p[0] = N + "Grass_Wispy_Tall.gltf"
		elif name.contains("Tree") or name.begins_with("Pine") or name.begins_with("Willow") or name.begins_with("Birch"):
			p[0] = N + dead[i % 5] + ".gltf" if i % 7 != 0 else N + "TwistedTree_2.gltf"
			i += 1
		elif name.begins_with("Bush") or name.begins_with("Clover"):
			p[0] = N + "Fern_1.gltf"
		elif name.begins_with("Grass"):
			p[0] = N + "Grass_Wispy_Short.gltf"
		keep.append(p)
	s["props"] = keep

	# ---- Chapel hill
	var y0 := 1.75
	var x0 := 14.0             # the tower's west wall
	var t1 := x0 + 2 * K       # tower | nave
	var n1 := t1 + 5 * K       # nave | crypt
	var c1 := n1 + 2 * K
	b.shape(Rect2(6, -15, 34, 34), func(p: Vector2, was: float) -> float:
		var yard := Rect2(12.6, -9.5, 17.5, 21.5)
		return lerpf(y0, was, smoothstep(0.0, 5.5, p.distance_to(p.clamp(yard.position, yard.end)))))
	var stone_path: int = b.tex("cobble", 1.0)
	b.ground(B.band([[4.2, -0.4], [8, -0.8], [11.5, 0], [14.2, 0]], 1.6), stone_path)
	b.ground(B.band([[12.6, 0.2], [12.7, 3.5], [14.5, 6.2], [20, 7.4], [26, 6.8]], 1.0), b.tex("mud", 1.5, "9a8c78"))

	var st: String = B.kit({"face": "uneven", "base": "stone", "lumber": "posts", "beam": "on", "door": "round", "frame": "stone", "leaf": "8", "window": "wideround", "shutters": "none", "corner": "stone"})
	var kf: int = b.tex("Brick_11", 3.0, "d0ccc4")
	var tiles: int = b.tex("Floor_11", 2.0, "b0a898")
	var planks: int = b.tex("planks", 1.0, "7a6452")
	var stone: int = b.tex("Stone_12", 1.0, "c4c0b4")
	var box_tex: int = b.tex("wood", 1.0, "7a6656")
	var hx := K                # half the tower
	var hz := 1.5 * K          # half the nave
	b.room(B.box(x0, -hx, t1, hx), tiles, st, {"kf": kf, "roof": 0, "y": y0})
	b.room(B.box(t1, -hz, n1, hz), tiles, st, {"kf": kf, "roof": 0, "y": y0})
	b.room(B.box(n1, -K, c1, K), b.tex("Stone_02", 2.0), st, {"kf": kf, "r": planks, "y": y0})
	for k in [1, 2, 3]:
		b.upper(x0, -hx, t1, hx, st, {"kf": kf, "roof": 0}, y0 + k * B.H)
	b.upper(t1, -hz, n1, hz, st, {"kf": kf, "r": planks}, y0 + B.H)
	b.line([t1, -hx], [t1, hx], st, {"kf": kf, "y": y0})
	b.line([n1, -K], [n1, K], st, {"kf": kf, "y": y0})
	b.door(x0, 0.5 * K, 1, "", 0, y0)
	b.door(t1, 0.5 * K, 0, "", 0, y0)
	b.door(n1, -0.5 * K, 1, "Crypt door", 1, y0)
	for k in 5:
		for z in [-hz, hz]:
			b.window(t1 + (k + 0.5) * K, z, "wideround.none", y0)
			b.window(t1 + (k + 0.5) * K, z, "wideround.none", y0 + B.H)
	# The belfry: open on every side, and empty.
	for k in 2:
		for z in [-hx, hx]:
			b.window(x0 + (k + 0.5) * K, z, "wideround.none", y0 + 3 * B.H)
			b.window(x0 + (k + 0.5) * K, z, "thinround.none", y0 + 2 * B.H)
		for x in [x0, t1]:
			b.window(x, (k - 0.5) * K, "wideround.none", y0 + 3 * B.H)
	b.roof((t1 + n1) / 2.0 + 0.2, 0, 6, 10, 1, 2, y0)
	var q = b.site((x0 + t1) / 2.0, 0, 0, y0)
	var kind := KT + "Roof_Tower_RoundTiles.gltf"
	q.prop(kind, Vector2.ZERO, 4, 0.0, -B.Houses.ROOF_SINK * B.Models.UNIT - (B.Models._load(kind)["offset"] as Vector3).y, 1.0, 0)
	b.roof((n1 + c1) / 2.0 + 0.4, 0, 4, 4, 1, 1, y0)
	# Inside: the cut rope, the hole it fell through, benches, the altar
	b.prop(P + "Rope_1.gltf", (x0 + t1) / 2.0, 0.0, 0.0, 0.28, {"y": y0, "up": 1.2, "tall": 380.0, "block": 0})
	b.prop(P + "Rope_2.gltf", (x0 + t1) / 2.0 + 0.2, 0.2, 0.0, 1.1, {"y": y0, "block": 0})
	b.sticker("Stain_15", [(x0 + t1) / 2.0, y0 - b.land((x0 + t1) / 2.0, -0.1), -0.1], 2.2, 2.0, 0.4)
	for k in 4:
		for z in [-1.05, 1.05]:
			b.prop(P + "Bench.gltf", t1 + 1.0 + k * 0.95, z, PI / 2.0 + b.rng.randf_range(-0.06, 0.06), 0.72, {"y": y0})
	var altar: Array = b.prop("altar", n1 - 0.75, 0.95, PI / 2.0, 0.95, {"y": y0, "i": stone})
	b.prop(P + "CandleStick_Triple.gltf", altar[1], altar[2], PI / 2.0, 1.0, {"y": y0, "up": 0.86, "block": 0})
	b.prop(B.RPG + "Book3_Open.obj", altar[1] - 0.15, altar[2] - 0.4, PI / 2.0, 1.8, {"y": y0, "up": 0.86, "block": 0})
	b.prop(P + "Chandelier.gltf", (t1 + n1) / 2.0, 0.0, 0.0, 1.1, {"y": y0, "up": 2.2, "block": 0})
	for z in [-1.7, 1.7]:
		b.prop(P + "CandleStick_Stand.gltf", t1 + 0.4, z, 0.0, 1.1, {"y": y0})
	b.sticker("cloth", [(t1 + n1) / 2.0, y0 - b.land((t1 + n1) / 2.0, 0), 0], 5.6, 0.9, 0.0, [0, 1, 0], {"c": "a05048"})
	# The crypt: the hole the bell made
	var cx := (n1 + c1) / 2.0
	b.sticker("Misc_05", [cx + 0.25, y0 - b.land(cx + 0.25, 0.1), 0.1], 1.9, 1.9, 0.0, [0, 1, 0], {"c": "101014"})
	for k in 13:
		var a := TAU * k / 13.0
		b.prop([KT + "Prop_Brick1.gltf", KT + "Prop_Brick3.gltf", N + "Pebble_Square_1.gltf", KT + "Prop_Brick2.gltf"][k % 4], cx + 0.25 + cos(a) * 0.86, 0.1 + sin(a) * 0.86, a * 3.0, 1.3, {"y": y0, "block": 0})
	b.prop(P + "Chain_Coil.gltf", cx - 0.9, 0.95, 0.5, 0.9, {"y": y0, "block": 0})
	b.prop(P + "Rope_3.gltf", cx + 0.9, -0.9, 0.5, 0.8, {"y": y0, "block": 0})
	b.prop(P + "CandleStick_Stand.gltf", c1 - 0.35, 0.95, 0.0, 1.0, {"y": y0})

	# ---- The churchyard
	var fence := KT + "Prop_MetalFence_Ornament.gltf"
	var F := 1.3
	for k in 13:
		b.prop(fence, 13.2 + F / 2.0 + k * F, 11.6, 0.0, 1.0, {"y": y0})
		if k > 6 or true:
			b.prop(fence, 13.2 + F / 2.0 + k * F, -9.2, 0.0, 1.0, {"y": y0})
	for k in 16:
		b.prop(fence, 13.2 + 13 * F, -9.2 + F / 2.0 + k * F, PI / 2.0, 1.0, {"y": y0})
		var z := -9.2 + F / 2.0 + k * F
		if absf(z - 0.0) > 2.2 and absf(z - 3.4) > 1.0:
			b.prop(fence, 13.2, z, PI / 2.0, 1.0, {"y": y0})
	var graves := [[16.0, 4.6, "Aldis Krane. Nine tolls."], [18.4, 4.4, "Old Tove. Nine tolls."], [21.0, 4.7, "Two brothers, one stone. Nine tolls, and nine."], [16.2, 9.0, "A stranger. Nine tolls all the same."], [18.6, 9.2, "Miller Jost. Nine tolls."],
			[21.4, 9.4, "Gerda, who sang. Nine tolls."], [23.9, 9.0, "The stone is new. Nine tolls."], [16.4, -4.4, "Worn smooth. Nine tolls, by feel."], [19.0, -4.8, "Reeve Osk Krane. Nine tolls."], [21.8, -4.4, "Nobody remembers. Nine tolls."], [24.6, -5.0, "Bell-founder Hanne. Nine tolls."]]
	for g in graves:
		b.prop("gravestone", g[0], g[1], b.rng.randf_range(-0.12, 0.12), b.rng.randf_range(1.05, 1.5), {"y": y0, "i": stone, "tx": b.rng.randf_range(-0.1, 0.1), "tz": b.rng.randf_range(-0.1, 0.1)})
		b.sticker("Stone_10", [g[0], y0 - b.land(g[0], g[1] + 0.95), g[1] + 0.95], 0.8, 1.5, 0.0, [0, 1, 0], {"c": "7a6a58"})
	for g in [[24.2, 4.3, 0.3], [26.2, 9.6, -0.2], [27.4, -4.0, 0.1]]:  # opened from below
		b.sticker("Stone_01", [g[0], y0 - b.land(g[0], g[1]), g[1]], 1.0, 1.7, g[2], [0, 1, 0], {"c": "3a3028"})
		b.prop("coffin", g[0] + 1.0, g[1] + 0.2, g[2] + 0.5, 0.9, {"y": y0, "i": box_tex, "tz": 0.12})
		b.prop(N + "Rock_Medium_2.gltf", g[0] - 0.85, g[1] + 0.3, 1.0, 0.32, {"y": y0, "i": b.tex("Stone_10", 2.0, "6a5c4c"), "block": 0})
	# Liv's grave, under the willow
	var lx := 26.4
	var lz := 5.6
	b.prop("gravestone", lx, lz, 0.05, 0.75, {"y": y0, "i": stone, "name": "Liv's stone"})
	b.sticker("Stone_10", [lx, y0 - b.land(lx, lz + 0.6), lz + 0.6], 0.55, 1.0, 0.0, [0, 1, 0], {"c": "7a6a58"})
	b.prop(B.OLD + "Willow_Dead_1.obj", 28.2, 5.6, 1.9, 0.95, {"y": y0})
	for k in 5:
		b.prop(N + "Flower_3_Group.gltf", lx - 0.3 + 0.15 * k, lz + 0.35 + 0.12 * (k % 2), k, 0.9, {"y": y0, "block": 0})
	b.prop(P + "Candle_2.gltf", lx + 0.4, lz + 0.3, 0.0, 1.2, {"y": y0, "block": 0})
	b.light(lx + 0.3, lz + 0.5, 0.8, 2.8, "ffc070", y0 - b.land(lx + 0.3, lz + 0.5) - 0.8 if false else 0.0)
	b.prop(N + "DeadTree_1.gltf", 28.0, -7.0, 0.3, 0.9, {"y": y0})
	b.prop(N + "DeadTree_4.gltf", 14.6, 10.3, 0.3, 0.7, {"y": y0})
	b.strew([N + "Grass_Wispy_Short.gltf", N + "Grass_Wispy_Tall.gltf", N + "Pebble_Square_4.gltf"], 110, Rect2(13.6, -8.8, 16, 20), 0.5,
			func(p): return not Rect2(x0 - 0.8, -hz - 0.8, c1 - x0 + 1.6, 2 * hz + 1.6).has_point(p) and p.x > 13.6, [0.7, 1.2], {"block": 0})
	b.prop(P + "Lantern_Wall.gltf", x0 - 0.12, -0.45, -PI / 2.0, 0.9, {"y": y0, "up": 1.1, "block": 0})

	# ---- The square and the inn
	b.prop(P + "Banner_1.gltf", -4.05, 6.6, PI / 2.0, 1.1, {"y": 1.45, "up": 1.9, "block": 0})
	b.prop(P + "Lantern_Wall.gltf", -3.9, 8.9, PI / 2.0, 0.9, {"y": 1.45, "up": 1.1, "block": 0})
	b.prop("coffin", 3.2, -2.6, 0.7, 0.9, {"i": box_tex})
	b.prop("coffin", 4.0, -1.9, 0.9, 0.9, {"i": box_tex})
	b.prop(KT + "Prop_Wagon.gltf", -3.0, -3.0, 0.8, 1.0)

	for t in s["textures"]:
		if str(t["t"]).contains("Stone_08"):
			t.merge({"s": 5.0, "c": "77745e"}, true)

	# ---- Light, air, sound
	s["lighting"] = {"on": 1, "amb": 74}
	s["sky"] = {"k": "image", "t": "file:skies/Dusk.jpg"}
	s["distance"] = {"on": 1, "d": 75, "trees": 1, "hills": 1, "mountains": 1, "clouds": 0, "size": 110}
	s["fog"] = {"on": 1, "c": "6a6066", "dd": 0.02, "st": 18, "md": 0.35, "h": 0.6, "sp": 0.2, "dir": 100, "in": 0, "out": 1}
	b.light((t1 + n1) / 2.0, 0, 1.8, 5.0, "ffc890", 1.0)
	b.light(cx, 0.1, 0.8, 3.0, "88a0ff", 0.0)
	b.sound(0, 0, "wind", 24, 0.4)
	b.sound(-7, 8, "crowd", 8, 0.35)
	b.sound(cx, 0, "hum", 9, 0.8)
	s["spawn"] = [1.0, 13.0, b.land(1.0, 13.0)]
	b.checkpoint("The square", 0.0, 3.6)

	# ---- Who is here
	b.creature("krane", 2.2, 1.8, 2.6)
	b.creature("brida", -3.7, 8.0, -PI / 2.0)
	b.creature("marta", lx - 0.9, lz + 1.1, -0.8, {"y": y0})
	b.creature("pim", 24.9, 7.3, 1.4, {"y": y0})
	b.creature("villager", -1.6, -2.2, 0.8, {"behave": {"move": "wander", "radius": 4, "speed": 0.8, "pause": 8}})
	b.creature("village-woman", 1.6, -3.0, -2.0, {"behave": {"move": "wander", "radius": 4, "speed": 0.8, "pause": 9}})
	b.creature("village-woman", 3.4, 3.1, 2.2)
	b.creature("villager", -3.6, 1.8, -1.4)
	for g in [[24.8, -7.0], [21.0, -7.4], [27.8, -1.5]]:
		b.creature("risen" if g[0] != 21.0 else "risen-woman", g[0], g[1], 2.0, {"y": y0, "behave": {"move": "wander", "radius": 3, "speed": 0.5, "pause": 5}})
	b.item("hammer-of-hanne", n1 - 0.6, -1.45, "chest", {"y": y0})

	# ---- The stones, and the one that is different
	for g in graves:
		var c := Vector2i(roundi(g[0]), roundi(g[1] + 0.9))
		b.trigger("Read the stone", B.cells(c.x, c.y, c.x, c.y), "WHEN player USES\nSAY \"%s\"" % g[2])
	b.trigger("Read the small stone", B.cells(roundi(lx) - 0, roundi(lz) + 1, roundi(lx) + 1, roundi(lz) + 1), """
		WHEN player USES
		IF locked "Crypt door"
		SAY "Liv. Seven years. No tolls at all. A key lies in the grass, where a father knelt."
		GIVE "Sexton's Key"
		SOUND click
		UNLOCK "Crypt door"
		ELSE
		SAY "Liv. Seven years. No tolls at all."
		END""")
	b.trigger("Pull the cut rope", B.cells(15, 0, 16, 0), """
		WHEN player USES
		SOUND whoosh
		SAY "The rope comes down in your hands. Cut clean through, with one stroke."
		""")
	b.trigger("Climb down the hole", B.cells(roundi(cx), 0, roundi(cx) + 1, 1), """
		WHEN player USES
		SOUND bell VOLUME 25
		SAY "Far below something tolls, once, and is swallowed."
		""")
	return b.file("tollen")
