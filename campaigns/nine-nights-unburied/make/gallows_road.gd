extends RefCounted
# 2. The gallows road: a travel scene. The party walks north (-z): Ketil's gallows at 50 m, the robbed wagon at
# 105 m, the toll house of Tollen Water at 165 m, whose gate only opens to whoever pays with the right thing.


# A gallows: a post, its bracket and a rope, with or without somebody on it.
static func gallows(b, B, x: float, z: float, turn: float, who := "") -> void:
	var size := 1.75
	b.prop(B.KIT + "Corner_Exterior_Wood.gltf", x, z, turn, 1.0, {"tall": 1.55, "block": 1})
	var arm := Vector2(0, 0.62 * size).rotated(-turn)
	b.prop(B.KIT + "Prop_Support.gltf", x + arm.x, z + arm.y, turn, size, {"up": 1.15, "block": 0})
	var end := Vector2(0, 1.1 * size).rotated(-turn)
	if who != "":
		b.prop(B.PROPS + "Rope_1.gltf", x + end.x, z + end.y, turn, 0.8, {"up": 2.62, "tall": 7.0, "block": 0})
		b.prop(who, x + end.x, z + end.y, turn + PI, 1.0, {"up": 1.35, "tx": 0.06, "block": 0, "i": b.tex("Wall_14", 1.0, "9a9a8a")})
	else:
		b.prop(B.PROPS + "Rope_1.gltf", x + end.x, z + end.y, turn, 0.8, {"up": 1.9, "tall": 14.0, "block": 0})


static func make(B) -> Dictionary:
	var b = B.new(22)
	var s: Dictionary = b.s
	var K: float = B.K
	var P: String = B.PROPS
	var KT: String = B.KIT
	var N: String = B.NATURE
	var MEN := "asset:bundled/characters/ultimate-modular-men-feb-2022/"
	s["base"] = b.tex("Stone_08", 5.0, "8a8468")
	var path: int = b.tex("mud", 1.5, "8c7c68")
	var box_tex: int = b.tex("wood", 1.0, "7a6656")
	var one := func(k: String, w: float): return ["kind:" + k, w, [[k, 1]]]
	s["travel"] = {"on": 1, "path": path, "w": 3.2, "v": 1.2, "spread": 4, "dens": 9, "reach": 34, "seed": 9, "clutter": [
		one.call(N + "DeadTree_1.gltf", 2), one.call(N + "DeadTree_2.gltf", 2), one.call(N + "DeadTree_3.gltf", 3), one.call(N + "DeadTree_4.gltf", 2), one.call(N + "DeadTree_5.gltf", 3),
		one.call(B.TREES + "DeadBirch_4.obj", 1), one.call(B.TREES + "DeadBirch_7.obj", 1), one.call(N + "TwistedTree_2.gltf", 0.4),
		one.call(B.OLD + "WoodLog_Moss.obj", 1), one.call(B.OLD + "TreeStump.obj", 1.5), one.call(N + "Rock_Medium_1.gltf", 0.8), one.call(N + "Rock_Medium_3.gltf", 0.8),
		one.call(N + "Grass_Wispy_Tall.gltf", 14), one.call(N + "Grass_Wispy_Short.gltf", 14), one.call(N + "Fern_1.gltf", 6), one.call(N + "Pebble_Square_4.gltf", 5)]}

	# ---- Behind: the wall of Crow's Rest is out of sight; a way stone and the first gallows
	b.prop("gravestone", 2.6, -3.0, -0.3, 1.5, {"i": b.tex("Stone_12", 1.0, "b4b0a4"), "tz": 0.1})
	gallows(b, B, -3.4, -13, 1.3, MEN + "Farmer.gltf")
	gallows(b, B, 3.6, -21, -1.4)

	# ---- Ketil One-Shoe's pitch under the big gallows
	var kz := -34.0
	b.ground(B.ring(4.6, kz, 3.6, 18, 0.15, 4), path, 1)
	gallows(b, B, 6.8, kz - 2.2, -1.1, MEN + "Adventurer.gltf")
	gallows(b, B, 5.6, kz + 3.2, -2.0, MEN + "Casual_2.gltf")
	var cart: Array = b.prop(P + "Stall_Cart_Empty.gltf", 4.3, kz - 1.3, -1.25, 1.0)
	for i in 5:
		b.prop([B.RPG + "Skull.obj", P + "Pot_1.gltf", P + "Potion_2.gltf", P + "Book_Stack_1.gltf", P + "Chalice.gltf"][i], 4.12 + 0.16 * i - 0.05, kz - 1.75 + 0.32 * i - 0.2, 0.5 * i, 1.1, {"up": 0.62, "block": 0})
	b.prop("campfire", 4.9, kz + 0.9, 0.0, 0.8)
	b.effect(5, kz + 1, "smoke")
	b.prop(P + "Bag.gltf", 6.2, kz - 0.1, 0.6)
	b.prop(P + "Crate_Wooden.gltf", 6.5, kz + 0.9, 0.3)
	b.prop(P + "Stool.gltf", 5.7, kz + 0.5, 0.3)
	for i in 7:
		b.prop(B.OLD + "WoodLog.obj", 6.9, kz + 2.0, 1.2, 0.7) if i == 0 else b.prop(P + ["Pouch_Large.gltf", "Bottle_1.gltf", "Mug.gltf"][i % 3], 5.4 + b.rng.randf_range(-0.9, 1.0), kz + b.rng.randf_range(-0.8, 1.6), i, 1.2, {"block": 0})
	b.creature("ketil", 3.6, kz - 0.1, PI / 2.0)

	# ---- The robbed wagon
	var wz := -70.0
	b.prop(KT + "Prop_Wagon.gltf", -0.9, wz, 1.9, 1.05, {"tz": 0.3, "up": 0.1})
	b.prop("coffin", 1.6, wz + 1.1, 0.7, 0.9, {"i": box_tex})
	b.prop("coffin", -2.6, wz + 1.9, 2.0, 0.9, {"i": box_tex, "tx": 0.12})
	b.sticker("Stain_01", [0.4, 0.0, wz + 1.8], 1.8, 1.8, 0.6, [0, 1, 0], {"c": "7a4a44"})
	b.sticker("Stain_03", [-1.2, 0.0, wz + 2.6], 1.6, 1.2, 2.6, [0, 1, 0], {"c": "7a4a44"})
	for q in [[2.6, 0.2, "Crate_Wooden.gltf"], [-3.4, 0.4, "Barrel.gltf"], [2.9, 1.7, "Bag.gltf"], [0.3, -1.6, "Rope_2.gltf"], [1.9, -0.9, "Bucket_Wooden_1.gltf"]]:
		b.prop(P + q[2], q[0], wz + q[1], q[0] * 2.0)
	b.prop(B.OLD + "WoodLog.obj", 1.2, wz - 1.0, 1.3, 1.6)
	b.creature("corpse-thief", 3.9, wz - 2.2, -2.4)
	b.creature("corpse-thief", -4.3, wz - 1.4, 2.5)
	b.creature("gallows-dog", 4.6, wz + 0.6, -1.9)
	b.creature("gallows-dog", -4.7, wz + 1.6, 1.8)
	b.item("name-tags", 0.9, wz + 0.2, "chest")
	b.trigger("Ambush at the wagon", B.cells(-6, roundi(wz) + 7, 6, roundi(wz) + 8), """
		WHEN player ENTERS
		ONCE
		SOUND alarm
		SAY "The coffins on the road are empty. Somebody whistles, and something growls."
		WAIT 1
		TURNS START WITH "Corpse Thief" "Gallows Dog"
		""")

	# ---- The toll house: two houses and a wall with a gate across the road
	var tz := -110.0
	var st: String = B.kit({"face": "uneven", "base": "stone", "lumber": "posts", "beam": "on", "door": "round", "frame": "stone", "leaf": "8", "window": "thinround", "shutters": "none", "corner": "stone"})
	var up: String = B.kit({"face": "plaster", "base": "none", "lumber": "cross", "beam": "on", "door": "flat", "frame": "wood", "leaf": "2", "window": "wideflat", "shutters": "mixed", "corner": "post"})
	var kf: int = b.tex("Brick_11", 3.0, "bcb8b0")
	var pf: int = b.tex("Wall_13", 3.0, "c0b8a0")
	var boards: int = b.tex("planks", 1.0, "7a6452")
	for side in [-1, 1]:
		var x0: float = 1.5 * K if side > 0 else -4.5 * K
		var x1: float = x0 + 3 * K
		b.room(B.box(x0, tz - 2 * K, x1, tz + 2 * K), boards, st, {"kf": kf, "r": boards})
		b.room(B.box(x0, tz - 2 * K, x1, tz + 2 * K), boards, up, {"kf": pf, "r": boards, "y": B.H})
		b.roof((x0 + x1) / 2.0, tz, 6, 8, 0, 2)
		for z in [-1.5, 1.5]:
			b.window(x0 if side > 0 else x1, tz + z * K)
		for z in [-1.5, 0.5]:
			b.window(x0 if side > 0 else x1, tz + z * K, "wideflat.mixed", B.H)
		b.window((x0 + x1) / 2.0, tz + 2 * K, "wideflat.open", B.H)
		b.window((x0 + x1) / 2.0, tz + 2 * K)
		b.line([x1 if side > 0 else x0, tz], [side * 22 * K, tz], st, {"kf": kf})
		b.strew([N + "Bush_Common.gltf", N + "DeadTree_3.gltf"], 14, Rect2(6.5 if side > 0 else -30.0, tz - 5, 23.5, 10), 2.0, func(q): return absf(q.y - tz) > 1.5, [0.7, 1.1], {"i": b.tex("bark", 1.0, "6a6048")})
	b.line([-1.5 * K, tz], [1.5 * K, tz], st, {"kf": kf})
	b.line([-1.5 * K, tz], [1.5 * K, tz], up, {"kf": pf, "y": B.H})
	b.door(0, tz, 1, "Toll gate", 1)
	b.window(0, tz, "wideflat.closed", B.H)
	b.door(1.5 * K, tz + K / 2.0, 1, "Marrow's door")
	b.prop(P + "Banner_1.gltf", 2.35, tz + 1.5, -PI / 2.0, 1.0, {"up": 1.7, "block": 0})
	b.prop(P + "Lantern_Wall.gltf", -1.45, tz + 0.75, PI / 2.0, 0.9, {"up": 1.1, "block": 0})
	b.prop(P + "Lantern_Wall.gltf", 1.45, tz + 2.0, -PI / 2.0, 0.9, {"up": 1.1, "block": 0})
	# His room
	b.prop(P + "Table_Large.gltf", 4.2, tz + 0.2, PI / 2.0, 0.8)
	b.prop(P + "CandleStick_Triple.gltf", 4.2, tz + 0.2, PI / 2.0, 1.0, {"up": 0.44, "block": 0})
	b.prop(P + "Chair_1.gltf", 4.9, tz + 0.2, -PI / 2.0)
	b.prop(P + "Bed_Twin1.gltf", 5.0, tz - 1.7, PI, 0.95)
	b.prop(P + "Bookcase_2.gltf", 3.6, tz - 2.4, 0.0, 0.95)
	b.prop(P + "Chest_Wood.gltf".replace("clutter", "characters"), 2.6, tz + 2.2, PI) if false else null
	b.prop(P + "WeaponStand.gltf", 5.2, tz + 2.1, 0.5, 0.9)
	b.prop(P + "Cabinet.gltf", -3.5, tz - 2.4, 0.0, 0.95)
	for i in 5:
		b.prop([P + "Barrel.gltf", P + "Crate_Wooden.gltf", "coffin"][i % 3], -5.3 + (i % 2) * 1.2, tz - 1.6 + i * 0.75, 0.2 * i, 0.9, {"i": box_tex} if i % 3 == 2 else {})
	# The three offerings, on stands before the gate
	var oz := tz + 5.0
	var stand := KT + "Stairs_Exterior_Platform.gltf"
	var stone: int = b.tex("Stone_12", 1.0, "b4b0a4")
	for i in 3:
		var x: float = [-2.9, 0.0, 2.9][i] if i != 1 else 3.6
		var z: float = oz - (0.0 if i != 1 else 2.0)
		if i == 2:
			z = oz + 1.6
			x = 3.4
		b.prop(stand, x, z, 0.0, 0.55, {"i": stone})
		if i == 0:
			b.prop(P + "Coin_Pile.gltf", x, z, 0.0, 2.2, {"up": 0.37, "block": 0})
			b.prop(P + "Coin_Pile_2.gltf", x + 0.1, z - 0.1, 1.0, 2.0, {"up": 0.37, "block": 0})
		elif i == 1:
			b.prop(B.FOOD + "Bread.obj", x, z, 0.4, 1.6, {"up": 0.37, "block": 0})
		else:
			b.prop(B.RPG + "Book2_Open.obj", x, z, PI, 2.2, {"up": 0.37, "block": 0})
		b.prop(P + "Candle_2.gltf", x + 0.25, z + 0.22, 0.0, 1.0, {"up": 0.37, "block": 0})
		b.light(x, z, 0.8, 2.6, "ffb060", -0.5)
	b.creature("toll-keeper", 1.0, tz + 1.6, PI)
	b.trigger("Lay a coin in the bowl", B.cells(-4, roundi(oz) - 1, -2, roundi(oz) + 1), """
		WHEN player USES
		SOUND thud
		SAY "The coin lies there. It has had a thousand owners."
		""")
	b.trigger("Break the bread", B.cells(3, roundi(oz) - 3, 4, roundi(oz) - 2), """
		WHEN player USES
		SOUND thud
		SAY "The bread is stone. Old Marrow shakes his head."
		""")
	b.trigger("Write your name in the book", B.cells(3, roundi(oz) + 1, 4, roundi(oz) + 2), """
		WHEN player USES
		IF locked "Toll gate"
		SOUND bell
		UNLOCK "Toll gate"
		OPEN "Toll gate"
		SAY "You write your name. For a moment you cannot think of it. The gate opens."
		ELSE
		SAY "Your name is in the book already."
		END
		""")

	# ---- Light, air, sound
	s["lighting"] = {"on": 1, "amb": 66}
	s["sky"] = {"k": "image", "t": "file:skies/Stormy.jpg"}
	s["distance"] = {"on": 1, "d": 62, "trees": 1, "hills": 1, "mountains": 1, "clouds": 0, "size": 110}
	s["fog"] = {"on": 1, "c": "74787a", "dd": 0.025, "st": 12, "md": 0.25, "h": 0.5, "sp": 0.5, "dir": 60, "in": 0, "out": 1}
	s["weather"] = {"k": "rain", "a": 70, "w": 3, "dir": 60, "v": 0.7}
	s["propLights"] = [[P + "Candle_1.gltf"], [P + "Candle_2.gltf"]]
	b.sound(0, kz, "wind", 14, 0.5)
	b.sound(0, tz, "water", 12, 0.4)
	b.checkpoint("Toll house", 0.0, tz + 9)
	s["spawn"] = [0.0, 0.0, 0.0]
	return b.file("gallows-road")
