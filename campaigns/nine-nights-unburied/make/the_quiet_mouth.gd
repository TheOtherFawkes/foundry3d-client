extends RefCounted
# 5. The Quiet Mouth: the cave under the chapel. The shaft, the pews of the unrung choir, Orm Veil's ledge, and
# the pool of the toad that swallowed the bell. Three of the bell's ropes hang out of the dark.


# A cave chamber: an uneven ring, wider or deeper as wanted.
static func hall(B, x: float, z: float, rx: float, rz: float, seed_: int) -> Array:
	return B.ring(0, 0, 1.0, 26, 0.13, seed_).map(func(q): return [B.r(x + q[0] * rx), B.r(z + q[1] * rz)])


static func make(B) -> Dictionary:
	var b = B.new(55)
	var s: Dictionary = b.s
	var P: String = B.PROPS
	var KT: String = B.KIT
	var N: String = B.NATURE
	var rock: int = b.tex("Stone_08", 3.0, "9a968c")
	var roof: int = b.tex("Stone_02", 3.0, "6e6c68")
	var mud: int = b.tex("Stone_10", 2.5, "8a8072")
	var cave := func(p: Array, h: float, bump := 0.6) -> void:
		b.room(p, mud, "plain", {"w": rock, "r": roof, "h": h, "b": [bump, 1.6]})
	# The shaft, the choir, Orm's ledge, the great cave: rooms that touch become one
	var boss: Array = hall(B, 36.0, 0.0, 13.0, 11.0, 8)
	cave.call(hall(B, 0, 0, 4.6, 4.2, 3), 5.5)
	cave.call(B.band([[3, 0], [6, 1.6], [9.5, 0.6]], 2.8), 2.6, 0.35)
	cave.call(hall(B, 14.5, -0.6, 6.6, 5.8, 5), 4.0)
	cave.call(B.band([[14.8, 4], [14.2, 7.2], [15.6, 10.4]], 2.4), 2.4, 0.3)
	cave.call(hall(B, 16.5, 12.6, 3.7, 3.2, 6), 3.0)
	cave.call(B.band([[19.5, -1.2], [22.5, -2.4], [26, -0.8]], 3.2), 3.0, 0.4)
	cave.call(boss, 7.0, 0.8)

	# ---- 1. Under the crypt: the hole, and what fell with the bell
	var stone: int = b.tex("Stone_12", 1.0, "c4c0b4")
	var wood: int = b.tex("wood", 1.0, "7a6656")
	b.light(-0.4, 0, 4.0, 8.0, "a8b8e8", 2.0, {"h": 1.2})
	b.prop(P + "Rope_1.gltf", 0.2, -0.3, 0.0, 0.25, {"up": 0.4, "tall": 330.0, "block": 0})
	b.prop(P + "Rope_2.gltf", 0.3, -0.1, 0.0, 1.0, {"block": 0})
	for k in 16:
		var a: float = b.rng.randf() * TAU
		var d: float = b.rng.randf_range(0.8, 2.6)
		b.prop([KT + "Prop_Brick1.gltf", KT + "Prop_Brick3.gltf", KT + "Prop_Brick4.gltf", N + "Pebble_Square_2.gltf"][k % 4], cos(a) * d, sin(a) * d, a * 3, 1.5, {"block": 0})
	b.prop("coffin", -1.9, 1.7, 0.7, 0.95, {"i": wood, "tz": 0.35, "up": 0.1})
	b.prop("coffin", -2.4, -1.4, 2.2, 0.95, {"i": wood, "tx": -0.2})
	b.prop(N + "Rock_Medium_1.gltf", 1.2, 2.6, 0.4, 0.55, {"i": rock})
	b.prop(N + "Rock_Medium_3.gltf", -3.1, 0.4, 0.4, 0.5, {"i": rock})
	b.prop(B.RPG + "Skull.obj", -1.2, 1.0, 0.7, 1.0, {"block": 0})
	b.prop(B.RPG + "Bone.obj", -1.4, 0.7, 1.7, 1.0, {"block": 0})
	# The bell went on from here: a furrow in the floor
	b.sticker("Stain_15", [2.6, 0.0, 0.6], 3.2, 1.6, 0.3, [0, 1, 0], {"c": "3a3228"})

	# ---- 2. The unrung choir: chapel benches in rows before a cantor's desk
	for k in 3:
		for q in [[-1, 0.1], [1, -0.1]]:
			b.prop(P + "Bench.gltf", 12.4 + k * 1.35, -0.8 + q[0] * 1.35, PI / 2.0 + q[1], 0.75)
	b.prop("altar", 18.6, -2.6, PI / 2.0 - 0.5, 0.8, {"i": stone})
	b.prop(B.RPG + "Book3_Open.obj", 18.5, -2.55, PI / 2.0 - 0.5, 1.8, {"up": 0.72, "block": 0})
	for q in [[11.0, -4.2], [18.9, 1.8]]:
		b.prop(P + "CandleStick_Stand.gltf", q[0], q[1], 0.4, 1.2)
	b.light(16.4, -2.4, 3.0, 8.0, "9fc8ff", 1.0)
	b.light(11.4, -3.2, 2.0, 6.0, "ffb060")
	for q in [[10.2, 2.7, 0.4], [12.4, 3.6, -0.5], [16.6, -5.2, 0.2], [13.8, -5.4, 0.1]]:
		b.prop("gravestone", q[0], q[1], q[2], 1.1, {"i": stone, "tx": 0.12, "tz": q[2] * 0.4})

	# ---- 3. Orm's ledge: nine nights of a man with a rope
	b.fire(17, 12, 0.8, 2.0)
	b.prop(P + "Bed_Twin1.gltf" if false else B.OLD + "WoodLog.obj", 17.7, 13.4, 0.6, 0.7)
	b.sticker("Wall_03", [15.0, 0.0, 13.6], 1.5, 0.8, 0.5, [0, 1, 0], {"c": "5a4a3a"})
	b.prop(B.RPG + "Backpack.obj", 15.0, 12.4, 0.4, 1.8)
	b.prop(P + "Bucket_Wooden_1.gltf", 18.3, 12.0, 0.4, 0.8)
	b.prop(P + "Anvil.gltf" if false else P + "Barrel.gltf", 18.6, 11.2, 0.4, 0.8)
	b.prop(P + "Rope_3.gltf", 16.1, 14.0, 0.5, 0.9, {"block": 0})
	for k in 9:  # nine candles, one a night
		b.prop(P + ["Candle_1.gltf", "Candle_2.gltf"][k % 2], 14.6 + 0.18 * k, 15.1 - 0.06 * absi(k - 4), 0.0, 1.1, {"block": 0})

	# ---- 4. The great cave: a black pool, the toad on its island, three bell ropes
	s["water"] = [load("res://water.gd").to_data({"outer": PackedVector2Array(hall(B, 39.0, 0.4, 7.4, 6.6, 12).map(func(q): return Vector2(q[0], q[1]))), "holes": [], "y": 0.14, "c": "101c18"})]
	b.sticker("Stain_15", [39.0, 0.0, 0.2], 8.0, 7.0, 0.7, [0, 1, 0], {"c": "1c2018"})
	var ropes := [[30.2, -6.4], [30.8, 6.6], [44.8, -5.6]]
	for q in ropes:
		b.prop(KT + "Corner_Exterior_Wood.gltf", q[0] + 0.55, q[1], 0.0, 1.35)
		b.prop(P + "Rope_1.gltf", q[0], q[1], 0.0, 0.28, {"up": 0.4, "tall": 300.0, "block": 0})
		b.prop(P + "Rope_2.gltf", q[0] - 0.2, q[1] + 0.2, 0.0, 1.0, {"block": 0})
		b.prop(P + "CandleStick_Stand.gltf", q[0] + 0.9, q[1] + 0.5, 0.0, 1.1)
		b.light(q[0], q[1], 2.5, 6.0, "ffb060")
	b.light(34.0, 0.6, 6.0, 12.0, "d8e4d8", 2.6)
	b.light(41.5, 5.0, 3.0, 9.0, "8fd8a8", 2.0)
	b.light(41.0, -5.5, 3.0, 9.0, "8fd8a8", 2.0)
	# What it ate: bells' worth of bones, coffins, a boat
	for q in [[33.6, 8.3, 0.4], [41.5, -8.2, 1.2], [45.6, 3.8, -0.6], [36.4, -9.0, 0.1]]:
		b.prop("coffin", q[0], q[1], q[2], 0.95, {"i": wood, "tz": 0.3 * q[2]})
	b.strew([B.RPG + "Skull.obj", B.RPG + "Skull2.obj", B.RPG + "Bone.obj", B.RPG + "Bone.obj"], 46, Rect2(26, -9, 20, 18), 0.6,
			func(p): return Vector2((p.x - 36) / 10.5, p.y / 8.5).length() < 1.0 and Vector2((p.x - 39) / 7.6, (p.y - 0.4) / 6.8).length() > 1.0, [0.8, 1.3], {"block": 0})
	# The bell, still inside the dark: it comes out with the third toll
	b.prop(P + "Cauldron.gltf", 53.0, 0.4, 0.0, 2.3, {"up": 1.75, "tx": PI, "i": b.tex("metal", 1.0, "8a6a3c"), "name": "Mother Hush", "block": 0})

	# ---- Stone teeth
	var floor_free := func(p: Vector2) -> bool:
		if Vector2(p.x, p.y).length() < 2.6 or p.distance_to(Vector2(14.6, -0.9)) < 3.7 or p.distance_to(Vector2(16.5, 12.6)) < 2.3:
			return false
		if absf(p.y) < 2.2 and p.x > 4 and p.x < 33 or p.x > 12.5 and p.x < 17 and p.y > 2 and p.y < 11:
			return false
		if Vector2((p.x - 39) / 7.8, (p.y - 0.4) / 7.0).length() < 1.0 and p.distance_to(Vector2(39, 0.4)) < 5.0:
			return false
		for q in ropes:
			if p.distance_to(Vector2(q[0], q[1])) < 2.2:
				return false
		return true
	var first: int = load("res://bumpy.gd").seed_of(Vector2(s["rooms"][0]["p"][0][0], s["rooms"][0]["p"][0][1]))  # (one ceiling over all: the shaft's)
	var halls := [[0.0, 0.0, 4.0, 3.6, 7, 4.6], [14.5, -0.6, 5.9, 5.1, 13, 4.0], [36.0, 0.0, 11.8, 9.9, 34, 7.0], [16.5, 12.6, 3.2, 2.7, 4, 3.0]]
	for h in halls:
		var in_hall := func(p: Vector2) -> bool: return Vector2((p.x - h[0]) / h[2], (p.y - h[1]) / h[3]).length() < 1.0
		var box := Rect2(h[0] - h[2], h[1] - h[3], h[2] * 2, h[3] * 2)
		var near_wall := func(p: Vector2) -> bool: return in_hall.call(p) and Vector2((p.x - h[0]) / h[2], (p.y - h[1]) / h[3]).length() > 0.72 and floor_free.call(p)
		for i in int(h[4]):
			for t in 30:
				var p := Vector2(b.rng.randf_range(box.position.x, box.end.x), b.rng.randf_range(box.position.y, box.end.y))
				if near_wall.call(p):
					b.prop("stalagmite_gen", p.x, p.y, b.rng.randf_range(-3, 3), b.rng.randf_range(0.8, 1.7), {"seed": i % 40, "tall": b.rng.randf_range(1.0, 1.7)})
					break
		for i in int(h[4]) * 2:
			for t in 30:
				var p := Vector2(b.rng.randf_range(box.position.x, box.end.x), b.rng.randf_range(box.position.y, box.end.y))
				if in_hall.call(p) and (h[0] > 1 or p.length() > 1.6):
					b.prop("stalactite_gen", p.x, p.y, b.rng.randf_range(-3, 3), b.rng.randf_range(1.0, 2.2), {"seed": (i * 7) % 40, "up": 5.6 - load("res://bumpy.gd").ceiling_drop(p, 0.6, 1.6, first), "tall": b.rng.randf_range(1.0, 1.9)})
					break
	for q in [[26.8, -5.2], [27.2, 5.4], [40.6, 9.0], [33.4, -8.6]]:
		b.prop("column_gen", q[0], q[1], q[0], 1.6, {"seed": int(q[0]) % 40, "tall": 1.6})
	b.strew([N + "Rock_Medium_1.gltf", N + "Rock_Medium_2.gltf", N + "Rock_Medium_3.gltf"], 12, Rect2(25, -9, 22, 18), 2.0,
			func(p): return Vector2((p.x - 36) / 11.0, p.y / 9.0).length() < 1.0 and Vector2((p.x - 36) / 11.0, p.y / 9.0).length() > 0.75 and floor_free.call(p), [0.35, 0.7], {"i": rock})
	b.strew([N + "Mushroom_Common.gltf", N + "Mushroom_Laetiporus.gltf"], 26, Rect2(8, -8, 40, 24), 0.7,
			func(p): return floor_free.call(p) and halls.any(func(h): return Vector2((p.x - h[0]) / h[2], (p.y - h[1]) / h[3]).length() < 0.95), [0.8, 1.6], {"block": 0})
	b.strew([N + "Pebble_Round_1.gltf", N + "Pebble_Square_4.gltf"], 70, Rect2(-4, -8, 50, 24), 0.5,
			func(p): return halls.any(func(h): return Vector2((p.x - h[0]) / h[2], (p.y - h[1]) / h[3]).length() < 0.95), [0.7, 1.4], {"block": 0})

	# ---- Light, air, sound
	s["lighting"] = {"on": 1, "amb": 88}
	s["sky"] = {"k": "dark"}
	s["base"] = b.tex("Stone_02", 6.0, "2c2a28")
	s["fog"] = {"on": 1, "c": "26342e", "dd": 0.02, "st": 14, "md": 0.45, "h": 0.5, "sp": 0.12, "dir": 90, "in": 1, "out": 1}
	b.sound(0, 0, "drip", 10, 0.7)
	b.sound(36, 0, "drip", 18, 0.7)
	b.sound(38, 0, "hum", 20, 0.8)
	b.sound(16.6, 12.4, "fire", 6, 0.6)
	b.checkpoint("Before the pool", 26.0, -0.8)
	s["spawn"] = [1.6, 0.6, 0.0]

	# ---- Who is here
	b.creature("orm", 16.0, 13.3, 2.6)
	b.creature("cantor", 17.6, -1.2, PI / 2.0)
	for q in [[12.4, -2.3], [13.75, 0.7], [15.1, -2.0], [12.4, 0.3], [15.1, 0.9]]:
		b.creature("unrung", q[0], q[1], -PI / 2.0)
	b.creature("quiet-mouth", 39.0, 0.4, PI / 2.0)

	# ---- The choir, the three ropes, the bell
	b.flags(["First toll", "Second toll", "Bell is free"])
	b.trigger("The choir sits", [], """
		WHEN scene STARTS
		ACT "The Unrung" sit KEEP
		ACT "The Cantor" cast
		""")
	b.trigger("The choir turns", B.cells(9, -3, 10, 3), """
		WHEN player ENTERS
		ONCE
		SAY "Their mouths open. You hear nothing. You hear nothing at all."
		ACT "The Unrung" stop
		WAIT 0.5
		ACT "The Unrung" tremble
		""")
	var names := ["Pull the first rope you see", "Pull the rope", "Pull the wet rope"]
	for i in 3:
		var q: Array = ropes[i]
		b.trigger("Pull the bell rope", B.cells(roundi(q[0]) - 1, roundi(q[1]) - 1, roundi(q[0]) + 1, roundi(q[1]) + 1), """
			WHEN player USES
			ONCE
			SOUND bell VOLUME 100
			ACT "The Quiet Mouth" tremble
			IF open "Second toll"
			OPEN "Bell is free"
			SAY "It tolls a third time, and the toad gives her up."
			MOVE "Mother Hush" TO 33.5 0.4 SPEED 14 STRAIGHT
			WAIT 1.5
			SOUND thud
			WAIT 1
			SOUND bell VOLUME 100
			ELSE
			IF open "First toll"
			OPEN "Second toll"
			SAY "It tolls again. Something in the pale belly cracks."
			ELSE
			OPEN "First toll"
			SAY "The bell tolls inside the toad. Its skin splits."
			END
			END
			""")
	b.trigger("Ring Mother Hush", B.cells(32, -1, 35, 2), """
		WHEN player USES
		IF open "Bell is free"
		SOUND bell VOLUME 100
		SAY "She waits. Say one name aloud."
		WAIT 6
		SOUND bell VOLUME 100
		ACT "The Unrung" sleep KEEP
		ACT "The Cantor" sleep KEEP
		SAY "One lies down for good. The others are let go."
		END
		""")
	return b.file("the-quiet-mouth")
