extends RefCounted
# 1. Crow's Rest: the corpse-house. From west to east under one long roof: the ossuary, the slab hall, the
# lobby with Hedda's office, and the taller chapel of the three saints. South of the chapel the graveyard.


static func make(B) -> Dictionary:
	var b = B.new(11)
	var s: Dictionary = b.s
	var K: float = B.K
	var P: String = B.PROPS
	var KT: String = B.KIT
	var N: String = B.NATURE
	var hall := 4 * K          # where the slab hall ends
	var e := 7 * K             # the main house's east wall
	var end := 12 * K          # the chapel's
	var axis := 1.5 * K        # the chapel's middle
	var st: String = B.kit({"face": "uneven", "base": "stone", "lumber": "posts", "beam": "on", "door": "round", "frame": "stone", "leaf": "8", "window": "thinround", "shutters": "none", "corner": "stone"})
	var inner: String = B.kit({"face": "plaster", "base": "none", "lumber": "posts", "beam": "on", "door": "flat", "frame": "wood", "leaf": "2", "window": "slats", "shutters": "none", "corner": "post"})
	var slabs: int = b.tex("Floor_12", 2.0, "b8b4ac")
	var chapel_floor: int = b.tex("Floor_11", 2.0, "a8a49a")
	var bone_floor: int = b.tex("Stone_10", 3.0, "8a8078")
	var boards: int = b.tex("planks", 1.0, "7a6a58")
	var grime: int = b.tex("Wall_13", 3.0, "c8c0a8")
	var stone: int = b.tex("Brick_11", 3.0, "c8c4bc")
	var ceil_: int = b.tex("planks", 1.0, "7a6452")
	var saint: int = b.tex("Stone_12", 1.0, "c4c0b4")
	var slab_tex: int = b.tex("Stone_11", 1.0, "9a968e")
	var box_tex: int = b.tex("wood", 1.0, "7a6656")

	# ---- The buildings
	b.room(B.box(0, 0, hall, 4 * K), slabs, st, {"r": ceil_, "kf": stone})
	b.room(B.box(hall, 0, e, 4 * K), boards, st, {"r": ceil_, "kf": stone})
	b.room(B.box(-4 * K, 0, 0, 4 * K), bone_floor, st, {"r": ceil_, "kf": stone})
	b.room(B.box(e, 0, end, 3 * K), chapel_floor, st, {"roof": 0, "kf": stone})
	b.upper(e, 0, end, 3 * K, st, {"r": ceil_, "kf": stone})
	b.line([0, 0], [0, 4 * K], st, {"kf": stone})
	b.line([hall, 0], [hall, 4 * K], inner, {"kf": grime})
	b.line([hall, 2 * K], [e, 2 * K], inner, {"kf": grime})
	b.line([e, 0], [e, 3 * K], st, {"kf": stone})
	b.door(0, 1.5 * K, 1, "Ossuary")
	b.door(hall, 1.5 * K, 1)
	b.door(hall + K / 2.0, 2 * K, 1)
	b.door(e, axis, 1, "Chapel door")
	b.door(e + 3.5 * K, 3 * K, 1, "Lych door", 1)
	for q in [[1, 1], [2, 1], [1, -1], [2, -1], [5, 1], [6, 1], [5, -1]]:
		b.window((q[0] + 0.5) * K, 4 * K if q[1] > 0 else 0.0)
	for x in [0, 1, 2, 3, 4]:
		b.window(e + (x + 0.5) * K, 0, "wideround.none", B.H)
		b.window(e + (x + 0.5) * K, 3 * K, "wideround.none", B.H)
	b.window(end, 0.5 * K, "wideround.none", B.H)
	b.window(end, 2.5 * K, "wideround.none", B.H)
	b.roof(e / 2.0 - 0.55, 2 * K, 8, 14, 1)
	b.roof(-2 * K - 0.3, 2 * K, 8, 8, 1, 1, 0.04)
	b.roof(e + 2.5 * K, axis, 6, 10, 1, 2)

	# ---- The slab hall
	var slabs_at := [[1.05, 1.15], [2.75, 1.15], [1.05, 4.2], [2.75, 4.2], [4.35, 4.2]]
	for i in slabs_at.size():
		var t: Array = b.prop(P + "Table_Large.gltf", slabs_at[i][0], slabs_at[i][1], PI / 2.0, 0.85, {"i": slab_tex})
		b.on(P + "Candle_%d.gltf" % (1 + i % 2), t, 1.2, 0, 0.2, -0.65 if i > 1 else 0.65)
		b.sticker("Stain_0%d" % (1 + i % 5), [slabs_at[i][0], 0.0, slabs_at[i][1] + (-0.9 if i > 1 else 0.9)], 0.9, 0.9, i * 1.3, [0, 1, 0], {"c": "8a6a60"})
	b.sticker("Stain_01", [2.1, 0.0, 2.7], 1.3, 1.3, 0.6, [0, 1, 0], {"c": "9a7068"})
	b.sticker("Stain_04", [4.2, 0.0, 1.6], 1.5, 1.5, 2.0, [0, 1, 0], {"c": "8a7a70"})
	for p in [[0.35, 2.75], [5.0, 0.35], [5.0, 3.1]]:
		b.prop(P + "CandleStick_Stand.gltf", p[0], p[1], 0.3, 1.0)
	b.prop(P + "Chandelier.gltf", 2.67, 2.67, 0.2, 0.9, {"up": 1.15, "block": 0})
	b.prop(P + "Bucket_Metal.gltf", 1.9, 0.6, 0.4)
	b.prop(P + "Bucket_Wooden_1.gltf", 3.6, 4.9, 1.4)
	b.prop(P + "Workbench.gltf", 4.35, 0.45, 0.0, 0.9)
	b.prop(P + "SmallBottles_1.gltf", 4.1, 0.4, 0.0, 1.0, {"up": 0.55, "block": 0})
	b.prop(P + "Bottle_1.gltf", 4.6, 0.42, 0.0, 1.0, {"up": 0.55, "block": 0})
	b.prop(P + "Table_Knife.gltf", 4.35, 0.5, 0.8, 1.4, {"up": 0.55, "block": 0})
	b.prop(P + "Rope_2.gltf", 0.5, 2.0, 1.0, 0.9, {"block": 0})
	for p in [[1.05, 1.0], [2.75, 4.35]]:
		b.prop(B.RPG + "Skull.obj", p[0] + 0.15, p[1] + 0.2, 2.4, 1.0, {"up": 0.46, "block": 0})

	# ---- Lobby and Hedda's office
	b.prop(P + "Peg_Rack.gltf", 7.3, 0.12, 0.0, 1.0, {"up": 1.1, "block": 0})
	b.prop(P + "Bench.gltf", 7.7, 2.35, 0.0, 0.8)
	b.prop("coffin", 8.1, 0.5, PI / 2.0, 0.8, {"i": box_tex})
	b.prop(P + "CandleStick_Stand.gltf", 5.7, 0.4, 0.0, 0.9)
	var desk: Array = b.prop(P + "Table_Large.gltf", 7.7, 3.95, 0.0, 0.85)
	b.on(P + "CandleStick_Triple.gltf", desk, 1.0, 0.3, -0.55, 0.05)
	b.on(B.RPG + "Book1_Open.obj", desk, 1.8, PI, 0.05, 0.05, {"name": "Ledger"})
	b.on(P + "Book_Stack_1.gltf", desk, 1.2, 0.7, 0.5, -0.1)
	b.on(B.RPG + "Skull2.obj", desk, 0.9, 0.5, 0.35, 0.18)
	b.prop(P + "Chair_1.gltf", 7.7, 4.75, 0.0, 1.0)
	b.prop(P + "Bookcase_2.gltf", 5.6, 4.55, PI / 2.0, 0.9)
	b.prop(P + "Cabinet.gltf", 8.7, 2.95, 0.0, 0.9)
	b.prop(P + "Vase_4.gltf", 8.75, 2.98, 0.0, 0.8, {"up": 0.6, "block": 0})
	b.prop(P + "Scroll_1.gltf", 7.2, 3.8, 0.7, 1.2, {"up": 0.46, "block": 0})
	b.sticker("Floor_03", [7.6, 0.0, 4.1], 2.6, 1.8, 0.05, [0, 1, 0], {"c": "b05040"})

	# ---- The ossuary
	for i in 40:
		var q := Vector2(b.rng.randf_range(-5.0, -0.4), b.rng.randf_range(0.3, 5.0))
		if q.distance_to(Vector2(-0.6, 2.0)) > 0.9:
			b.prop(B.RPG + ["Skull.obj", "Skull2.obj", "Bone.obj", "Bone.obj"][i % 4], q.x, q.y, b.rng.randf_range(-3, 3), b.rng.randf_range(1.0, 1.7), {"block": 0})
	for z in [0.8, 2.67, 4.5]:
		b.prop(P + "Bookcase_2.gltf", -5.05, z, PI / 2.0, 1.0, {"i": slab_tex})
		for k in 9:
			b.prop(B.RPG + ["Skull.obj", "Skull2.obj"][k % 2], -5.01, z - 0.3 + 0.3 * (k % 3), PI / 2.0 + b.rng.randf_range(-0.4, 0.4), 1.2, {"up": [0.12, 0.55, 0.98][k / 3], "block": 0})
	b.prop("coffin", -2.0, 4.6, PI / 2.0, 0.85, {"i": box_tex})
	b.prop(P + "Cage_Small.gltf", -0.6, 4.8, 0.3, 1.0)
	b.prop(P + "CandleStick_Stand.gltf", -2.9, 0.45, 0, 1.0)

	# ---- The chapel of the three saints
	var plinth := KT + "Stairs_Exterior_Platform.gltf"
	var sx := e + 2.1
	for q in [[sx, 0.62, 0.0, "asset:bundled/characters/ultimate-modular-women-april-2022/Medieval.gltf", "Saint Orla"], [sx, 3 * K - 0.62, PI, "asset:bundled/characters/ultimate-modular-men-feb-2022/Farmer.gltf", "Saint Vael"]]:
		b.prop(plinth, q[0], q[1], 0.0, 0.6, {"i": saint})
		b.prop(q[3], q[0], q[1], q[2], 1.25, {"i": saint, "up": 0.4, "name": q[4], "block": 0})
	b.prop(P + "Vase_2.gltf", sx + 0.05, 1.15, 0.0, 0.7, {"i": saint})
	b.prop(B.WEAPONS + "Scythe.obj", sx + 0.42, 3 * K - 0.75, PI, 1.5, {"up": 0.4, "block": 0})
	b.prop("altar", end - 0.75, axis, PI / 2.0, 1.2, {"i": saint})
	b.prop("asset:bundled/characters/ultimate-modular-men-feb-2022/King.gltf", end - 0.75, axis - 0.75, 0.0, 1.15, {"i": saint, "up": 1.32, "tx": PI / 2.0, "name": "Saint Hob", "block": 0})
	b.prop(P + "Banner_2.gltf", end - 0.12, axis, -PI / 2.0, 1.3, {"up": 1.9, "block": 0})
	for x in [0.75, 1.35]:
		b.prop(P + "Bench.gltf", e + x + 2.6, 0.62, 0.0, 0.62) if x < 1.0 else null
	for p in [[end - 0.4, 0.45], [end - 0.4, 3 * K - 0.45], [sx - 0.8, 0.4], [sx - 0.8, 3 * K - 0.4]]:
		b.prop(P + "CandleStick_Stand.gltf", p[0], p[1], 0.0, 1.1)
	b.prop(P + "Chandelier.gltf", sx + 0.4, axis, 0.0, 1.1, {"up": 2.2, "block": 0})
	b.sticker("Stain_15", [sx, 1.4, 0.06], 2.4, 1.6, 0.0, [0, 0, 1], {"a": 0.7})
	b.sticker("Floor_03", [e + 3.0, 0.0, axis], 5.4, 1.0, 0.0, [0, 1, 0], {"c": "b05040"})

	# ---- The graveyard
	var mud: int = b.tex("Stone_08", 4.0, "a89c88")
	var path: int = b.tex("Misc_06", 3.0, "a09888")
	s["base"] = b.tex("Stone_08", 6.0, "8c8c74")
	b.ground(B.ring(17.5, 7.0, 13.0, 30, 0.12, 3), mud)
	b.ground(B.band([[14, 3.9], [14.1, 6], [16, 8.3], [20, 9], [26.6, 9], [34, 9.4], [60, 14]], 1.7), path)
	var fence := KT + "Prop_MetalFence_Ornament.gltf"
	var F := 1.3
	for i in 13:
		b.prop(fence, 9.65 + F / 2.0 + i * F, 17.0, 0.0)
	for i in 9:
		b.prop(fence, 9.65, 17.0 - F / 2.0 - i * F, PI / 2.0)
	for i in 8:
		b.prop(fence, end + 0.2 + F / 2.0 + i * F, -1.4, 0.0) if end + 0.2 + F * (i + 1) < 27 else null
	b.prop(fence, end + 0.1, -0.75, PI / 2.0, 1.0)
	for i in 14:
		var z := -1.4 + F / 2.0 + i * F
		if absf(z - 9.0) > 1.4 and z < 17.2:
			b.prop(fence, 26.55, z, PI / 2.0)
	var gate: String = B.kit({"face": "uneven", "base": "stone", "lumber": "none", "beam": "on", "door": "round", "frame": "stone", "leaf": "8", "corner": "stone"})
	b.line([26.55, 9.0 - 1.5 * K], [26.55, 9.0 + 1.5 * K], gate, {"kf": stone})
	b.door(26.55, 9.0, 1, "Graveyard gate")
	for row in [[0.6, 17.8, 4], [4.4, 17.6, 4], [12.0, 11.2, 6], [14.8, 12.0, 6]]:
		for i in row[2]:
			if b.rng.randf() < 0.1:
				continue
			var x: float = row[1] + i * 2.3 + b.rng.randf_range(-0.2, 0.2)
			var z: float = row[0]
			b.prop("gravestone", x, z, b.rng.randf_range(-0.12, 0.12), b.rng.randf_range(1.0, 1.5), {"i": saint, "tx": b.rng.randf_range(-0.1, 0.1), "tz": b.rng.randf_range(-0.12, 0.12)})
			b.sticker("Stone_10", [x, 0.0, z + 0.95], 0.8, 1.5, 0.0, [0, 1, 0], {"c": "6a5c4c"})
	b.prop("coffin", 11.6, 8.2, 0.5, 0.9, {"i": box_tex})
	b.prop("coffin", 10.8, 7.2, 1.2, 0.9, {"i": box_tex})
	b.prop(KT + "Prop_Wagon.gltf", 22.5, 10.9, 1.3, 1.0)
	b.prop("coffin", 22.75, 11.0, 1.3, 0.75, {"i": box_tex, "up": 0.5, "block": 0})
	b.prop(B.OLD + "Willow_Dead_1.obj", 19.5, 6.6, 0.7, 1.0)
	b.prop(N + "DeadTree_2.gltf", 24.6, 1.5, 0.7, 0.9)
	b.prop(N + "DeadTree_4.gltf", 11.0, 15.6, 2.1, 0.85)
	b.prop(P + "Crate_Wooden.gltf", 10.3, 5.9, 0.4)
	b.prop(P + "Barrel.gltf", 11.0, 5.0, 0.4)
	var road := func(q): return q.x > 13 and absf(q.y - 9.0) < 1.2 or absf(q.x - 14) < 1.1 and q.y < 9
	b.strew([N + "Grass_Wispy_Short.gltf", N + "Grass_Wispy_Tall.gltf", N + "Fern_1.gltf", N + "Pebble_Square_1.gltf", N + "Pebble_Round_2.gltf"], 200, Rect2(9.9, -1.2, 16.4, 18), 0.45,
			func(q): return not road.call(q) and not Rect2(5, -3, 11.3, 7.4).has_point(q), [0.7, 1.3], {"block": 0})
	b.strew([N + "DeadTree_1.gltf", N + "DeadTree_3.gltf", N + "DeadTree_5.gltf", N + "DeadTree_2.gltf", B.TREES + "DeadBirch_4.obj", N + "TwistedTree_2.gltf"], 90, Rect2(-26, -26, 84, 66), 3.2,
			func(q): return not Rect2(-8.5, -4.5, 38, 24).has_point(q) and not (q.x > 24 and q.x < 60 and absf(q.y - 10) < 4), [0.8, 1.25])
	b.strew([N + "Grass_Wispy_Short.gltf", N + "Fern_1.gltf", N + "Bush_Common.gltf"], 160, Rect2(-14, -10, 54, 36), 1.0,
			func(q): return not Rect2(-6.2, -1.6, 33.2, 19).has_point(q) and not (q.x > 24 and absf(q.y - 9.2) < 1.6), [0.6, 1.1], {"block": 0, "i": b.tex("leaves", 1.0, "6a6a48")})

	# ---- Light, air, sound
	s["lighting"] = {"on": 1, "amb": 62}
	s["sky"] = {"k": "image", "t": "file:skies/Overcast.jpg"}
	s["distance"] = {"on": 1, "d": 70, "trees": 1, "hills": 1, "mountains": 0, "clouds": 0, "size": 100}
	s["fog"] = {"on": 1, "c": "8a8c84", "dd": 0.02, "st": 14, "md": 0.35, "h": 0.6, "sp": 0.2, "dir": 80, "in": 0, "out": 1}
	# Loose candles only look lit: a player's computer shows the 12 nearest lights.
	s["propLights"] = [[P + "Candle_1.gltf"], [P + "Candle_2.gltf"]]
	b.light(2.67, 2.67, 1.6, 4.5, "ffb878")
	b.light(sx + 0.4, axis, 2.0, 5.0, "ffc890", 1.0)
	b.light(end - 1.4, axis, 1.5, 3.5, "ffd8a0", 0.8)
	b.light(-2.9, 0.8, 1.0, 4.0, "c8e0a0", -0.4)
	b.light(7.6, 4.2, 1.2, 3.4, "ffb060", 0.2)
	b.prop(P + "Lantern_Wall.gltf", 14.9, 4.32, 0.0, 0.8, {"up": 1.1, "block": 0})
	b.prop(P + "Lantern_Wall.gltf", 26.3, 10.2, -PI / 2.0, 0.8, {"up": 1.0, "block": 0})
	b.sound(sx, axis, "wind", 8, 0.35)
	b.sound(4.8, 4.8, "drip", 6, 0.5)
	b.sound(17, 9, "wind", 18, 0.6)
	s["spawn"] = [2.0, 2.7, 0.0]

	# ---- Who is here
	b.creature("hedda", 7.7, 4.55, 0.0)
	b.creature("risen", -2.6, 1.3, -1.2)
	b.creature("risen-woman", -2.3, 3.9, -0.8)
	b.creature("grave-rat", -1.2, 4.4, 0.4)
	b.item("lych-coin", 12.9, 0.55, "chest")

	b.trigger("Hedda writes", [], """
		WHEN scene STARTS
		ACT "Hedda Grole" sit KEEP
		""")

	# ---- The three saints: she weeps, he sleeps, the reaper reaps
	b.flags(["Orla has wept", "Hob sleeps"])
	b.trigger("Touch Saint Orla, who weeps", B.cells(roundi(sx) - 1, 1, roundi(sx), 1), """
		WHEN player USES
		IF locked "Lych door"
		OPEN "Orla has wept"
		CLOSE "Hob sleeps"
		SOUND chime
		SAY "Water runs down the stone face. It is warm."
		ELSE
		SAY "The stone is dry."
		END""")
	b.trigger("Touch Saint Hob, who sleeps", B.cells(roundi(end) - 2, 1, roundi(end) - 2, 3), """
		WHEN player USES
		IF locked "Lych door"
		IF open "Orla has wept"
		OPEN "Hob sleeps"
		SOUND chime
		SAY "The stone chest sinks, and does not rise again."
		ELSE
		SOUND thud
		SAY "Saint Hob will not sleep. Nobody has wept for him."
		END
		ELSE
		SAY "He sleeps."
		END""")
	b.trigger("Touch Saint Vael, who reaps", B.cells(roundi(sx) - 1, 3, roundi(sx), 3), """
		WHEN player USES
		IF locked "Lych door"
		IF open "Hob sleeps"
		SOUND bell
		UNLOCK "Lych door"
		OPEN "Lych door"
		SAY "The scythe comes down on nothing. The lych door swings open."
		ELSE
		SOUND whoosh
		CLOSE "Orla has wept"
		CLOSE "Hob sleeps"
		TEST agility DR 10
		IF failed
		DAMAGE d2
		END
		SAY "The scythe swings too early. Something in the chapel starts over."
		END
		ELSE
		SAY "The scythe is still."
		END""")
	return b.file("corpse-house")
