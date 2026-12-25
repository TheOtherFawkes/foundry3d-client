extends RefCounted
# 3. The drowned camp: four pilgrims at a fire on the shore of Tollen Mere, at night. A drowned shrine stands in
# the water. One of the four has been dead for nine days, and the mere sends for him.

const DRY := 1.9
const WATER := 1.5


static func make(B) -> Dictionary:
	var b = B.new(33)
	var s: Dictionary = b.s
	var K: float = B.K
	var P: String = B.PROPS
	var KT: String = B.KIT
	var N: String = B.NATURE
	var O: String = B.OLD

	# ---- The land: a shore, a mere in the east, hummocks and pools
	var area := Rect2(-46, -44, 96, 88)
	var n := FastNoiseLite.new()
	n.seed = 7
	n.frequency = 0.045
	n.fractal_octaves = 3
	var wet := func(x: float, z: float) -> float:  # squares from the shore, below 0 = in the water
		var wob := n.get_noise_2d(x * 1.4, z * 1.4) * 5.0
		var mere := Vector2((x - 21.0) / 1.15, z + 3.0).length() - 15.5 + wob
		var pools := INF
		for q in [[-20, -14, 4.5], [-17, 17, 4.0], [-30, 3, 3.2], [2, 22, 3.6], [-5, -26, 3.8]]:
			pools = minf(pools, Vector2(x - q[0], z - q[1]).length() - q[2] + wob * 0.4)
		return minf(mere, pools)
	var way: Array = [[-44, 9], [-30, 9], [-21, 5], [-12, 5.5], [-6, 3], [-3.5, 0.5], [-4.5, -6], [-9, -13], [-10, -22], [-13, -30], [-13, -43]]
	var way2 := PackedVector2Array(way.map(func(q): return Vector2(q[0], q[1])))
	var to_way := func(p: Vector2) -> float:
		var best := INF
		for i in way2.size() - 1:
			best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, way2[i], way2[i + 1])))
		return best
	b.hills(area, func(x: float, z: float) -> float:
		var p := Vector2(x, z)
		var w: float = wet.call(x, z)
		var dry := DRY + maxf(n.get_noise_2d(x + 300, z) * 2.6, -0.15) * smoothstep(0.0, 6.0, w)
		dry = lerpf(dry, DRY, 1.0 - smoothstep(5.5, 10.0, p.length()))
		dry = lerpf(dry, DRY + 0.05, 1.0 - smoothstep(1.2, 4.0, to_way.call(p)))
		var y := lerpf(0.0, dry, smoothstep(-5.0, 1.0, w)) if to_way.call(p) > 1.5 else dry
		var edge := minf(minf(x - area.position.x, area.end.x - x), minf(z - area.position.y, area.end.y - z))
		return y * smoothstep(0.0, 11.0, edge))
	var low := {}
	for i in b.ter.w * b.ter.h:
		var q: Vector2 = b.ter.origin + Vector2(i % b.ter.w, i / b.ter.w) * b.ter.cell
		if wet.call(q.x, q.y) < 1.0 and b.ter.heights[i] < WATER and q.length() < 46 and minf(minf(q.x + 46, 50 - q.x), minf(q.y + 44, 44 - q.y)) > 9:
			low[i] = true
	var Water = load("res://water.gd")
	s["water"] = Water.outline(b.ter, low).filter(func(q): return B.Gen.Rooms.area(q["outer"]) > 6.0).map(func(q): return Water.to_data({"outer": q["outer"], "holes": q["holes"], "y": WATER, "c": "24423c"}))
	s["base"] = b.tex("Stone_08", 5.0, "6e7058")
	var mud: int = b.tex("mud", 1.5, "6c6050")
	b.ground(B.band(way, 1.9), mud)
	b.ground(B.ring(0, 0, 4.4, 24, 0.12, 2), mud)
	s["soft"] = [{"p": B.box(-46, -44, 50, 44), "y": 0.0, "w": 0.7}]

	# ---- The camp
	b.fire(0, 0, 1.1, 3.2)
	b.effect(0, 0, "smoke")
	for q in [[1.6, -1.1, 0.9], [-0.3, 1.9, 1.57], [-1.7, -0.9, -0.8]]:
		b.prop(O + "WoodLog.obj", q[0], q[1], q[2], 0.85)
	b.prop(B.FOOD + "CookingPot_Soup.obj", 0.75, 0.35, 0.4, 1.2, {"block": 0})
	b.prop(O + "TreeStump.obj", 2.1, 0.9, 0.4, 0.7)
	b.prop(B.FOOD + "Bread.obj", 2.1, 0.9, 0.4, 1.3, {"up": 0.27, "block": 0})
	b.prop(P + "Mug.gltf", 1.9, 0.75, 0.4, 1.2, {"up": 0.27, "block": 0})
	b.prop(KT + "Prop_Wagon.gltf", -4.3, -3.4, 0.7, 1.05)
	for i in 4:
		b.prop([P + "Barrel.gltf", P + "Crate_Wooden.gltf", P + "Bag.gltf", P + "Barrel.gltf"][i], -4.45 + (i % 2) * 0.5, -3.75 + (i / 2) * 0.65, 0.4 * i, 0.75, {"up": 0.42, "block": 0})
	# Four beds under lean-tos of old boards, each with its owner's pack
	var beds := [[-0.6, -4.0, 0.15, "Anselm"], [3.6, -2.5, -0.75, "Ysolde"], [3.9, 1.9, -1.8, "Wenna"], [0.6, 4.2, 3.0, "Tomas"]]
	var cloth := ["7a5a3a", "7a3a34", "7a7a52", "4a5a62"]
	for i in 4:
		var q: Array = beds[i]
		var turn: float = q[2]
		var back := Vector2(0, -0.62).rotated(-turn)
		b.prop(KT + "Roof_Wooden_2x1.gltf", q[0] + back.x, q[1] + back.y, turn, 1.25, {"up": 0.35, "tx": 0.12, "block": 1})
		for k in [-0.75, 0.75]:
			var post := Vector2(k, 0.05).rotated(-turn)
			b.prop(KT + "Corner_Exterior_Wood.gltf", q[0] + post.x, q[1] + post.y, turn, 0.6, {"block": 0})
		b.sticker("Wall_03", [q[0], 0.0, q[1]], 1.5, 0.75, -turn, [0, 1, 0], {"c": cloth[i]})
		var pack := Vector2(0.85, 0.75).rotated(-turn)
		b.prop(B.RPG + "Backpack.obj", q[0] + pack.x, q[1] + pack.y, turn, 2.0, {"name": q[3] + "'s pack"})
	b.prop(P + "Lantern_Wall.gltf", -2.6, 2.8, 0.0, 0.8, {"up": 0.9, "block": 0})
	b.prop(KT + "Corner_Exterior_Wood.gltf", -2.6, 2.45, 0.0, 1.0)
	b.prop(B.WEAPONS + "Sword.obj", 4.6, -2.3, 0.4, 1.0, {"up": 0.05, "tx": 0.25, "block": 0})
	# Shoes by the fire: five and a half pairs of pilgrims' things
	b.prop(P + "Rope_3.gltf", -2.8, -1.9, 0.5, 0.8, {"block": 0})

	# ---- The way sign, the way on
	b.prop("gravestone", -5.4, 4.3, 0.6, 1.4, {"i": b.tex("Stone_12", 1.0, "9a988e"), "tz": 0.1})
	b.prop("gravestone", -8.4, -8.6, 0.9, 1.2, {"i": b.tex("Stone_12", 1.0, "9a988e"), "tz": -0.15})

	# ---- The drowned shrine, up to its windows in the water
	var st: String = B.kit({"face": "uneven", "base": "stone", "lumber": "posts", "beam": "on", "door": "round", "frame": "stone", "leaf": "1", "window": "wideround", "shutters": "none", "corner": "stone"})
	var kf: int = b.tex("Brick_13", 3.0, "a8b0a4")
	var sx := 12.0
	var sz := -10.0
	var cs: Array = B.box(sx, sz, sx + 3 * K, sz + 5 * K)
	for y in [0.0, B.H]:  # walls alone: the water goes on inside
		for i in 4:
			b.line(cs[i], cs[(i + 1) % 4], st, {"kf": kf, "y": y})
		for i in 5:
			b.window(sx, sz + (i + 0.5) * K, "wideround.none", y)
			b.window(sx + 3 * K, sz + (i + 0.5) * K, "wideround.none", y)
	for q in [[0, 2], [0, 3], [3, 4], [3, 1]]:  # fallen stretches of its upper walls
		s["pieces"].append({"a": [B.r(sx + q[0] * K), B.r(sz + q[1] * K)], "b": [B.r(sx + q[0] * K), B.r(sz + (q[1] + 1) * K)], "t": "none", "f": [-1, -1, -1, -1, -1, -1], "y": B.H})
	b.door(sx + 1.5 * K, sz + 5 * K, 0)
	var q2 = b.site(sx + 1.5 * K, sz + 2.5 * K, 0)
	q2.piece("Roof_Front_Brick6", Vector2(0, -2.5 * K - 0.02), 2, PI, -0.36, 1.0, 0, 0)
	for z in [-0.4, 1.2]:
		b.prop(KT + "Roof_FrontSupports.gltf", sx + 1.5 * K, sz + 2.5 * K + z, 0.0, 1.05, {"y": 0.0, "up": 4.0, "block": 0})
	b.prop(KT + "Prop_Vine2.gltf", sx - 0.12, sz + 3.5 * K, -PI / 2.0, 1.0, {"y": 0.0, "up": 1.5, "block": 0})
	b.prop(P + "CandleStick_Stand.gltf", sx + 1.5 * K, sz + 1.0, 0.0, 1.2, {"y": 0.0, "up": 0.9, "block": 0})
	b.light(sx + 1.5 * K, sz + 1.4, 1.5, 6.0, "9fe0c8", 0.6)

	# ---- Reeds, dead trees, stones, lilies
	var free := func(p: Vector2) -> bool: return p.length() > 6.2 and to_way.call(p) > 1.6 and not Rect2(sx - 2, sz - 2, 3 * K + 4, 5 * K + 4).has_point(p)
	b.strew([N + "DeadTree_1.gltf", N + "DeadTree_2.gltf", N + "DeadTree_3.gltf", N + "DeadTree_4.gltf", N + "DeadTree_5.gltf", B.TREES + "DeadBirch_2.obj", B.TREES + "DeadBirch_5.obj", O + "Willow_Dead_1.obj"], 85, Rect2(-40, -38, 84, 76), 3.6,
			func(p): return free.call(p) and wet.call(p.x, p.y) > 0.4 and p.length() > 8.5, [0.8, 1.25])
	b.strew([O + "WheatDark.obj" if false else N + "Grass_Wispy_Tall.gltf", N + "Grass_Wispy_Short.gltf"], 330, Rect2(-32, -32, 66, 62), 0.45,
			func(p): return free.call(p) and wet.call(p.x, p.y) > -1.6 and wet.call(p.x, p.y) < 1.8, [1.0, 1.9], {"block": 0})
	b.strew([N + "Grass_Wispy_Short.gltf", N + "Fern_1.gltf", N + "Pebble_Square_4.gltf", N + "Pebble_Round_1.gltf"], 170, Rect2(-34, -32, 60, 60), 0.9, func(p): return free.call(p) and wet.call(p.x, p.y) > 1.5, [0.7, 1.3], {"block": 0})
	b.strew([N + "Rock_Medium_1.gltf", N + "Rock_Medium_2.gltf", N + "Rock_Medium_3.gltf"], 22, Rect2(-36, -34, 74, 68), 4.0, func(p): return free.call(p) and wet.call(p.x, p.y) > -1.0, [0.4, 0.95])
	for i in 60:
		var p := Vector2(b.rng.randf_range(4, 34), b.rng.randf_range(-20, 14))
		if wet.call(p.x, p.y) < -1.5 and not Rect2(sx - 1, sz - 1, 3 * K + 2, 5 * K + 2).has_point(p):
			b.prop(O + "Lilypad.obj", p.x, p.y, i, b.rng.randf_range(0.6, 1.1), {"y": WATER, "up": 0.01, "block": 0})
	b.prop(KT + "Prop_Wagon.gltf", 8.6, 4.4, 2.2, 1.0, {"tz": 0.35, "tx": 0.2})

	# ---- Light, air, sound
	b.light(15.0, 3.0, 3.0, 17.0, "8aa4cc", 5.0)   # the moon on the mere, and on the road
	b.light(-16.0, 5.0, 2.2, 14.0, "8aa4cc", 5.0)
	b.light(-10.0, -18.0, 2.2, 14.0, "8aa4cc", 5.0)
	s["lighting"] = {"on": 1, "amb": 130}
	s["sky"] = {"k": "image", "t": "file:skies/Moonlit night.jpg"}
	s["distance"] = {"on": 1, "d": 60, "trees": 1, "hills": 1, "mountains": 0, "clouds": 0, "size": 90}
	s["fog"] = {"on": 1, "c": "3c4a4c", "dd": 0.02, "st": 16, "md": 0.45, "h": 0.55, "sp": 0.25, "dir": 270, "in": 0, "out": 1}
	b.sound(0, 0, "fire", 9, 0.7)
	b.sound(12, 0, "water", 16, 0.5)
	b.sound(-10, -10, "wind", 22, 0.4)
	b.checkpoint("The fire", -2.2, 1.4)
	s["spawn"] = [-20.0, 5.2, b.land(-20, 5.2)]

	# ---- Who is here
	b.creature("anselm", -1.7, -0.9, -2.06)
	b.creature("ysolde", 2.6, -2.3, 0.85 + PI)
	b.creature("wenna", 1.6, -1.1, 2.17)
	b.creature("tomas", -0.3, 1.9, 0.16)
	for q in [[13.0, 1.5], [14.5, -0.5], [12.5, 4.0], [15.5, 2.8]]:
		b.creature("drowned", q[0], q[1], PI / 2.0)
	b.item("drowned-bell-rope", sx + 1.5 * K, sz + 1.6, "chest", {"y": 0.0})

	b.trigger("At the fire", [], """
		WHEN scene STARTS
		ACT "Brother Anselm" sit KEEP
		ACT "Wenna" sit KEEP
		ACT "Tomas the Cooper" sit KEEP
		""")

	# ---- The packs, and the night
	var says := {"Anselm": "Half a loaf, a psalter with a page torn out, dry socks.", "Ysolde": "A whetstone. A man's coat, and a name sewn into it: Halvard.", "Wenna": "A knife, three turnips and a boy's shoes, too small for her.",
			"Tomas": "A cooper's mallet, rusted. Bread, green for nine days. A toe tag."}
	for i in 4:
		var q: Array = beds[i]
		var pack: Vector2 = Vector2(0.85, 0.75).rotated(-float(q[2])) + Vector2(q[0], q[1])
		var c := Vector2i(pack.round())
		b.trigger("Look into %s's pack" % q[3], B.cells(c.x, c.y, c.x, c.y), "WHEN player USES\nSAY \"%s\"" % says[q[3]])
	b.trigger("Sleep by the fire", B.cells(-3, 1, -2, 2), """
		WHEN player USES
		ONCE
		SOUND bell VOLUME 30
		SAY "You dream of a bell under water. Then of the water."
		WAIT 2
		ACT "Tomas the Cooper" stop
		ACT "Tomas the Cooper" look
		MOVE "Drowned Pilgrim 1" TO 6 1 SPEED 1.4 STRAIGHT
		MOVE "Drowned Pilgrim 2" TO 6 -2 SPEED 1.4 STRAIGHT
		MOVE "Drowned Pilgrim 3" TO 6 3 SPEED 1.4 STRAIGHT
		MOVE "Drowned Pilgrim 4" TO 7 0 SPEED 1.4 STRAIGHT
		WAIT 5
		SOUND alarm
		SAY "The mere stands up."
		WAIT 2
		TURNS START WITH "Drowned Pilgrim"
		""")
	# Way posts with lanterns lead north; far off, the windows of Tollen
	for q in [[-14.8, -29.0], [-10.9, -34.0], [-15.2, -39.0]]:
		b.prop(P + "Lantern_Wall.gltf", q[0], q[1] + 0.1, PI, 1.0, {"up": 1.0, "block": 0})
		b.prop(B.TREES + "DeadBirch_7.obj", q[0], q[1] - 0.12, q[1], 0.35)
		b.light(q[0], q[1] + 0.4, 2.6, 8.0, "ffb060")
	b.trigger("The way to Tollen", B.cells(-15, -36, -11, -35), """
		WHEN player ENTERS
		ONCE
		SAY "Lights on a hill. No bell."
		""")
	return b.file("drowned-camp")
