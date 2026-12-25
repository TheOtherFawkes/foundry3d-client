extends RefCounted
# Village houses for the Generator (dungeon_gen.gd, "houses": "village"): several storeys that
# may stick out over the one below, a wing on the side, tiled gable roofs, chimneys, balconies,
# windows, stairs and furnished rooms. Everything ends up as ordinary scene data (rooms, walls,
# doors, windows, stairs, objects), so all of it can be changed by hand afterwards.
#
# plan() decides what a house is like, in its own directions: the front is +z, the ridge of the
# roof runs along z ("gable": the door is under the gable) or along x ("side"). Sizes are in
# metres there, because the kit's pieces are 2 m wide and its roofs fit whole metres only.
# build() writes it into the scene: turned by quarter turns, standing on `base`.

const Models := preload("res://models.gd")
const AR := preload("res://asset_roles.gd")
const Rooms := preload("res://rooms.gd")

const U := Models.UNIT           # squares per metre
const KIT := Models.KIT_DIR
# The kit's gable roofs: width of the house -> its lengths (metres).
const ROOFS := {4: [4, 6, 8], 6: [4, 6, 8, 10, 12, 14], 8: [8, 10, 12, 14]}
const ROOF_END := 0.84           # metres a roof reaches past the house at both ends
const ROOF_SINK := 0.1           # metres the roof sits below the top of the walls
const RISE := {4: 3.73, 6: 4.89, 8: 6.0}  # metres from the walls' top to the ridge
const STAIR_W := 0.85            # squares
const LANDING := 0.8             # squares kept free before and behind a flight of stairs
const WALL_IN := 0.1             # squares from a wall's line to where things can stand

# Settings of village houses: key: [default, min, max, step] (dungeon_gen.gd PARAMS). Only shares end
# at their maximum; numbers and lengths may be larger.
const PARAMS := {
	"floors_min": [1, 1, 6, 1],       # storeys
	"floors_max": [3, 1, 6, 1],
	"overhang": [0.6, 0.0, 1.0, 0.05],   # upper storeys that stick out (share of the houses that could)
	"wings": [0.4, 0.0, 1.0, 0.05],      # a lower part at the side
	"balconies": [0.35, 0.0, 1.0, 0.05],
	"chimneys": [0.8, 0.0, 1.0, 0.05],
	"windows": [0.6, 0.0, 1.0, 0.05],    # share of the wall sections that have one
	"stone": [0.5, 0.0, 1.0, 0.05],      # stone ground floors under timbered storeys
	"plaza": [12.0, 4.0, 60.0, 0.5],     # town: metres across the square
	"yard": [2.0, 0.0, 20.0, 0.5],       # town: metres at most from the street to a house
	"towers": [1, 0, 6, 1],              # town: how many of the houses are towers
	"vines": [0.25, 0.0, 1.0, 0.05],     # share of the wall sections with greenery
}


# ---------------- What a house is like ----------------

# o: the Generator's settings. most: [width, depth] in squares it may take up, or [].
static func plan(o: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var side := func() -> float:
		return maxf(2.0, o["size"] * (1.0 + rng.randf_range(-1.0, 1.0) * o["vary"])) / U
	var a: float = side.call()
	var b: float = side.call() * 0.75
	var p := {"n": rng.randi_range(mini(o["floors_min"], o["floors_max"]), maxi(o["floors_min"], o["floors_max"]))}
	# The nearest roof there is; for houses larger than the largest one it is scaled up.
	var long := maxf(a, b)
	var wide := minf(a, b)
	p["k"] = maxf(1.0, maxf(wide / 9.0, long / 15.0))
	var w: int = 4 if wide / p["k"] < 5.0 else (6 if wide / p["k"] < 7.4 else 8)
	if p["n"] > 1:
		long = maxf(long, 6.0)
	if p["n"] > 2:
		w = maxi(w, 6)
		long = maxf(long, 8.0)
	p["w"] = w
	p["l"] = _nearest(ROOFS[w], long / p["k"], 6 if p["n"] > 1 else 4)
	p["front"] = "gable" if rng.randf() < 0.55 else "side"
	p["door"] = 0.0
	p["wing"] = {}
	p["jut"] = ""
	p["seed"] = rng.randi()
	var can_wing: bool = p["n"] > 1 and p["front"] == "gable" and p["l"] >= 8
	if rng.randf() < o["wings"] and can_wing:
		var wl: float = [4.7, 6.75][rng.randi_range(0, 1)]
		var at: float = [-1.0, 0.0, 1.0][rng.randi_range(0, 2)] * (p["l"] - 4) / 2.0
		p["wing"] = {"s": 1 if rng.randf() < 0.5 else -1, "l": wl, "z": at, "roof": 4 if wl < 5.0 else 6}
	elif p["n"] > 1 and rng.randf() < o["overhang"]:
		# Both long sides, or the front only.
		if w < 8 and rng.randf() < 0.6 and (ROOFS[w + 2] as Array).has(p["l"]):
			p["jut"] = "sides"
		elif p["front"] == "gable":
			p["jut"] = "front"
	# (on a long side only where no stairs go up beside it)
	p["balcony"] = p["n"] > 1 and p["jut"] != "front" and not (p["front"] == "side" and (p["jut"] == "sides" or p["n"] > 2)) and rng.randf() < o["balconies"]
	p["chimney"] = rng.randf() < o["chimneys"]
	return p


# A tower: square, one storey higher than the houses, under a pointed roof.
static func tower(o: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	return {"n": maxi(maxi(o["floors_min"], o["floors_max"]) + 1, 3), "k": 1.0, "w": 6, "l": 6, "front": "gable", "door": 0.0, "wing": {}, "jut": "",
			"seed": rng.randi(), "balcony": false, "chimney": false, "tower": true}


static func _nearest(list: Array, v: float, least: int) -> int:
	var best := -1
	for x in list:
		if x >= least and (best < 0 or absf(x - v) < absf(best - v)):
			best = x
	return best


# The ground a house covers, roof included, in squares around its middle (front = +z).
static func ground(p: Dictionary) -> Rect2:
	var r := _main(p, 0).merge(_main(p, p["n"] - 1)).grow(0.5)
	if not p["wing"].is_empty():
		r = r.merge(_wing(p))
	return _turned(r, _own_turn(p))


# The outline of its ground storey(s) only: [main, wing] rects.
static func footprints(p: Dictionary) -> Array:
	var out := [_turned(_main(p, 0), _own_turn(p))]
	if not p["wing"].is_empty():
		out.append(_turned(_wing(p), _own_turn(p)))
	return out


# Where the front door is, squares from the middle (front = +z).
static func door_spot(p: Dictionary) -> Vector2:
	return turn(_front_door(p), _own_turn(p))


static func _own_turn(p: Dictionary) -> int:
	return 0 if p["front"] == "gable" else 3


# Storey k's main part in the house's own directions (ridge along z), squares.
static func _main(p: Dictionary, k: int) -> Rect2:
	var w: float = p["w"]
	var l: float = p["l"]
	var z1 := l / 2.0
	if k > 0 and p["jut"] == "sides":
		w += 2.0
	if k > 0 and p["jut"] == "front":
		z1 += 1.0
	return _scaled(Rect2(-w / 2.0, -l / 2.0, w, z1 + l / 2.0), p)


static func _wing(p: Dictionary) -> Rect2:
	var g: Dictionary = p["wing"]
	var x: float = p["w"] / 2.0
	var r := Rect2(x, g["z"] - 2.0, g["l"], 4.0) if g["s"] > 0 else Rect2(-x - g["l"], g["z"] - 2.0, g["l"], 4.0)
	return _scaled(r, p)


static func _scaled(r: Rect2, p: Dictionary) -> Rect2:
	return Rect2(r.position * U * p["k"], r.size * U * p["k"])


static func _front_door(p: Dictionary) -> Vector2:
	var r := _main(p, 0)
	return Vector2(p["door"], r.end.y) if p["front"] == "gable" else Vector2(r.end.x, p["door"])


# Quarter turns, as an object's facing turns: +z goes to +x first.
static func turn(v: Vector2, t: int) -> Vector2:
	match posmod(t, 4):
		1:
			return Vector2(v.y, -v.x)
		2:
			return -v
		3:
			return Vector2(-v.y, v.x)
	return v


static func _turned(r: Rect2, t: int) -> Rect2:
	return Rect2(turn(r.position, t), Vector2.ZERO).expand(turn(r.end, t))


# ---------------- Building it ----------------

# What is needed to write one house: the scene, where it goes, and what its parts are made of.
class Site:
	var scene: Dictionary
	var o: Dictionary
	var c: Vector2             # its middle in the scene
	var t: int                 # quarter turns
	var base: float
	var h: float               # one storey
	var k: float               # how much larger than the kit's own size
	var roof_group := 0
	var rng: RandomNumberGenerator

	func pt(v: Vector2) -> Vector2:
		return c + load("res://house_gen.gd").turn(v, t)

	func arr(v: Vector2) -> Array:
		var q := pt(v)
		return [snappedf(q.x, 0.01), snappedf(q.y, 0.01)]

	func y(storey: int) -> float:
		return snappedf(base + storey * h, 0.05)

	# Whether a clutter list may stand at v, going by the texture there.
	func fits(list: String, v: Vector2, storey: int) -> bool:
		return not AR.has_grounds(list) or AR.fits(list, load("res://dungeon_gen.gd")._look_under(scene, pt(v), y(storey)))

	# An object at v (squares). up = squares above that storey's floor.
	func prop(kind: String, v: Vector2, storey: int, yaw := 0.0, up := 0.0, size := 1.0, block := -1, group := 0) -> void:
		var q := pt(v)
		if up == 0.0 and block < 0 and storey > 0:
			up = 0.03  # on the floor's top, not in it: its underside would show in the ceiling below
		var p := [kind, snappedf(q.x, 0.001), snappedf(q.y, 0.001), snappedf(wrapf(yaw + t * PI / 2.0, -PI, PI), 0.0001), size, -1, group, -1, y(storey)]
		if block >= 0 or up != 0.0:
			p.append_array(["", block, snappedf(up, 0.001)])
		scene["props"].append(p)

	# A piece of the kit placed by its own zero point, at v and `up` metres above the floor.
	func piece(name: String, v: Vector2, storey: int, yaw := 0.0, up := 0.0, size := 1.0, block := 0, group := 0) -> void:
		var kind := KIT + name + ".gltf"
		var info := Models._load(kind)
		if info.is_empty():
			return
		var off: Vector3 = -(info["offset"] as Vector3) * size
		prop(kind, v + Vector2(off.x, off.z).rotated(-yaw), storey, yaw, up * U + off.y, size, block, group)


# Writes the house into the scene. at: its middle, t: quarter turns from "front = +z".
# looks: {"st": style, "w": wall texture, "f": storey -> floor texture, "dress": puts the style on a wall}.
# Returns how many rooms it has.
static func build(scene: Dictionary, o: Dictionary, p: Dictionary, at: Vector2, t: int, base: float, looks: Dictionary, th: Dictionary, roof_group := 0) -> int:
	var s := Site.new()
	s.scene = scene
	s.o = o
	s.c = at
	s.t = t + _own_turn(p)
	s.base = base
	s.h = snappedf(o["height"], 0.05)
	s.k = p["k"]
	s.roof_group = roof_group
	s.rng = RandomNumberGenerator.new()
	s.rng.seed = p["seed"]
	for key in ["pieces", "windows", "grounds"]:
		if not scene.has(key):
			scene[key] = []
	var gen = load("res://dungeon_gen.gd")
	var rng := s.rng
	var n: int = p["n"]
	var wing: bool = not p["wing"].is_empty()
	var styles := _styles(looks["st"], n, o, rng, p.has("tower"))
	var count := 0
	var flight := _flight(p)     # where the stairs are along z: [from, to] and the way the first one goes
	var stair_side: int = -int(p["wing"]["s"]) if wing else (-1 if p["front"] == "side" or rng.randf() < 0.5 else 1)
	var had_first: int = scene["props"].size()
	for k in n:
		var r := _main(p, k)
		var y := s.y(k)
		var st: String = styles[k]
		var first: int = scene["rooms"].size()
		var parts: Array = [[r, k == n - 1]]
		if wing and k == 0:
			parts.append([_wing(p), true])
		for part in parts:
			var room := {"p": _ring(s, part[0]), "cut": 0, "roof": 1 if part[1] and o["roofs"] else 0, "f": looks["f"].call(), "w": looks["w"], "r": looks["w"],
					"h": s.h, "b": [0, 1], "g": 0, "y": y}
			looks["dress"].call(room, st)
			scene["rooms"].append(room)
		# What is in the way on this storey: the hole the stairs come up through, and the next stairs.
		var holes: Array = []
		var keep: Array = []       # rects where nothing may stand
		var stops: Array = []      # places one has to get to
		if k > 0:
			var w := _well(p, stair_side * (1 if k % 2 == 1 else -1), flight, k - 1)
			holes.append(w)
			keep.append(w)
			scene["rooms"].append({"p": _ring(s, w), "cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1, "h": s.h, "b": [0, 1], "g": 0, "y": y})
			var c := [w.position, Vector2(w.end.x, w.position.y), w.end, Vector2(w.position.x, w.end.y)]
			for i in 4:
				scene["pieces"].append({"a": s.arr(c[i]), "b": s.arr(c[(i + 1) % 4]), "t": "none", "f": [-1, -1, -1, -1, -1, -1], "y": y})
			var up_way := _way(k - 1, flight)
			stops.append(Vector2(w.get_center().x, w.end.y + LANDING * 0.55 if up_way > 0 else w.position.y - LANDING * 0.55))
		if k < n - 1:
			var side := stair_side * (1 if k % 2 == 0 else -1)
			var x := _stair_x(p, k, side)
			var way := _way(k, flight)
			var a := Vector2(x, flight[0] if way > 0 else flight[1])
			var b := Vector2(x, flight[1] if way > 0 else flight[0])
			scene["ramps"].append({"a": s.arr(a), "b": s.arr(b), "w": STAIR_W, "y0": y, "y1": s.y(k + 1), "k": "stairs", "s": looks["stairs"], "fill": 0})
			var box := Rect2(x - STAIR_W / 2.0, flight[0], STAIR_W, flight[1] - flight[0])
			keep.append(box)
			holes.append(box)
			stops.append(a - Vector2(0, way) * LANDING * 0.6)
		gen._patch_floor(scene, o, first, y)
		stops.append(r.get_center())  # the middle of a storey can always be walked to
		# Doors and the walls inside.
		var doors: Array = []
		var outer: Array = []      # doors in the outside walls: no window beside them
		if k == 0:
			var d := _front_door(p)
			doors.append(d)
			outer.append(d)
			scene["doors"].append(s.arr(d) + [1 if rng.randf() < o["doors"] else 0, 0, "", y])
		if p["balcony"] and k == 1:
			var bd := _balcony(s, p, r, looks, rng)
			doors.append(bd)
			outer.append(bd)
			scene["doors"].append(s.arr(bd) + [1, 0, "", y])
		var cuts := _partitions(p, r, n, k, flight, doors, rng)
		var walls: Array = []
		var z0 := r.position.y
		var rooms: Array = []      # [rect, use]
		for z in cuts:
			walls.append([Vector2(r.position.x, z), Vector2(r.end.x, z), Vector2(0.0, z)])
			rooms.append([Rect2(r.position.x, z0, r.size.x, z - z0), ""])
			z0 = z
		rooms.append([Rect2(r.position.x, z0, r.size.x, r.end.y - z0), ""])
		for w in rooms:
			w[1] = "bedroom" if k > 0 else ("living" if _on_rim(w[0], doors[0]) else ["storeroom", "bedroom", "living"][rng.randi_range(0, 2)])
		if k > 0 and rooms.size() > 1 and rng.randf() < 0.4:
			rooms[rng.randi_range(0, rooms.size() - 1)][1] = "storeroom"
		if wing and k == 0:
			stops.append(_wing(p).get_center())
		if n == 1 and rooms.size() == 1:
			rooms[0][1] = "home"
		if wing and k == 0:
			var g := _wing(p)
			var x: float = r.end.x if p["wing"]["s"] > 0 else r.position.x
			var z := g.get_center().y
			for off in [0.0, 0.5, -0.5, 0.75, -0.75]:
				if not cuts.any(func(cz): return absf(cz - g.get_center().y - off) < 0.75):
					z = g.get_center().y + off
					break
			walls.append([Vector2(x, g.position.y), Vector2(x, g.end.y), Vector2(x, z)])
			rooms.append([g, "storeroom" if rng.randf() < 0.6 else "living"])
		for w in walls:
			var line := {"a": s.arr(w[0]), "b": s.arr(w[1]), "h": s.h, "w": looks["w"], "bump": [0, 1], "g": 0, "y": y}
			looks["dress"].call(line, st)
			scene["lines"].append(line)
			scene["doors"].append(s.arr(w[2]) + [1 if rng.randf() < 0.5 else 0, 0, "", y])
			doors.append(w[2])
		count += rooms.size()
		_windows(s, p, k, r, st, outer, rng)
		# Furniture, with the ways between doors and stairs left free.
		var had: int = scene["props"].size()
		for w in rooms:
			_furnish(s, w[0], k, _list(th, w[1]), keep, doors, stops, rng, float(o["clutter"]))
		for w in rooms:
			var ways: Array = doors.filter(func(d): return (w[0] as Rect2).grow(0.05).has_point(d)) + stops.filter(func(q): return (w[0] as Rect2).has_point(q))
			var ring := PackedVector2Array([w[0].position, Vector2(w[0].end.x, w[0].position.y), w[0].end, Vector2(w[0].position.x, w[0].end.y)])
			var turned := PackedVector2Array()
			for q in ring:
				turned.append(s.pt(q))
			gen._open_ways(scene, had, turned, [], ways.map(s.pt), holes.map(func(q): return Rect2(_turned(q, s.t).position + s.c, _turned(q, s.t).size)))
		if k > 0:
			_rail(s, holes[0], k, _way(k - 1, flight))
	_roof(s, p, styles, rng)
	return count


static func _ring(s: Site, r: Rect2) -> Array:
	return [s.arr(r.position), s.arr(Vector2(r.end.x, r.position.y)), s.arr(r.end), s.arr(Vector2(r.position.x, r.end.y))]


static func _on_rim(r: Rect2, q: Vector2) -> bool:
	return r.grow(0.05).has_point(q)


# The walls' style on each storey: a kit's timbered plaster often stands on stone.
static func _styles(st: String, n: int, o: Dictionary, rng: RandomNumberGenerator, tower: bool) -> Array:
	var out := []
	out.resize(n)
	out.fill(st)
	var v := Models.kit_values(st)
	if v.is_empty():
		return out
	if tower:  # stone all the way up
		var low := v.duplicate()
		low["face"] = "uneven"
		low["lumber"] = "none"
		low["corner"] = "stone"
		out.fill(Models.kit_code(low))
		return out
	if n > 1 and rng.randf() < o["stone"] and v["face"] == "plaster":
		var low := v.duplicate()
		low["face"] = "uneven"
		low["lumber"] = "none"
		low["corner"] = "stone"
		out[0] = Models.kit_code(low)
	elif n > 1 and v["face"] != "plaster" and rng.randf() < 0.7:
		var up := v.duplicate()
		up["face"] = "plaster"
		up["lumber"] = ["cross", "braces", "posts"][rng.randi_range(0, 2)]
		up["corner"] = "post"
		for k in range(1, n):
			out[k] = Models.kit_code(up)
	return out


# ---------------- Stairs ----------------

# [from, to] along z that every flight takes up (each on the other side from the one below).
static func _flight(p: Dictionary) -> Array:
	var r := _main(p, 0)
	var run := minf(3.0, r.size.y - 2.0 * (LANDING + WALL_IN))
	var z1 := r.end.y - WALL_IN - LANDING
	return [z1 - run, z1]


# The way flight k climbs along z: the first one away from the front.
static func _way(k: int, _flight_at: Array) -> int:
	return -1 if k % 2 == 0 else 1


static func _stair_x(p: Dictionary, k: int, side: int) -> float:
	return side * (minf(_main(p, k).size.x, _main(p, k + 1).size.x) / 2.0 - WALL_IN - STAIR_W / 2.0)


# The hole in the floor above flight k.
static func _well(p: Dictionary, side: int, flight: Array, k: int) -> Rect2:
	var x := _stair_x(p, k, side)
	# At the top end the last steps are the landing.
	var way := _way(k, flight)
	var a: float = flight[0] + (0.12 if way < 0 else 0.0)
	var b: float = flight[1] - (0.12 if way > 0 else 0.0)
	return Rect2(x - STAIR_W / 2.0 - 0.03, a, STAIR_W + 0.06, b - a)


# Railings: along the hole's open side and at its low end.
static func _rail(s: Site, w: Rect2, k: int, way: int) -> void:
	var inner := w.position.x if w.get_center().x > 0.0 else w.end.x
	var out := -signf(w.get_center().x)
	_fence_row(s, Vector2(inner + out * 0.04, w.position.y), Vector2(inner + out * 0.04, w.end.y), k, "Balcony_Simple_Straight", 0.8)
	var z := w.end.y + 0.04 if way < 0 else w.position.y - 0.04
	_fence_row(s, Vector2(w.position.x, z), Vector2(w.end.x, z), k, "Balcony_Simple_Straight", 0.8)


# Balcony railings from a to b, `high` = share of their height at most.
static func _fence_row(s: Site, a: Vector2, b: Vector2, k: int, name: String, high := 1.0) -> void:
	var length := a.distance_to(b)
	var count := maxi(1, ceili(length / (Models.KIT_W * high) - 0.05))
	var size := snappedf(length / (count * Models.KIT_W), 0.001)
	var yaw := 0.0 if absf(a.y - b.y) < 0.01 else PI / 2.0
	for i in count:
		s.prop(KIT + name + ".gltf", a.lerp(b, (i + 0.5) / count), k, yaw, 0.0, size, 1)


# ---------------- Rooms ----------------

# Where walls cross the house on storey k (z). Never in the way of the stairs or a door.
static func _partitions(p: Dictionary, r: Rect2, n: int, k: int, flight: Array, doors: Array, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	var from := r.position.y
	var to: float = r.end.y if n == 1 else flight[0] - LANDING - 0.1
	var least := 1.9
	if n == 1 and r.size.y < 2.0 * least + 0.5:
		return out
	if n > 1 and to - from < least:
		return out
	if rng.randf() < 0.2:
		return out
	var z := to if n > 1 else snappedf(lerpf(from, to, rng.randf_range(0.4, 0.6)), 0.05)
	out.append(z)
	if z - from > 2.0 * least + 0.6 and rng.randf() < 0.7:
		out.push_front(snappedf(lerpf(from, z, rng.randf_range(0.42, 0.58)), 0.05))
	var mid := r.get_center().y
	out = out.map(func(q): return snappedf(mid - 0.45, 0.05) if absf(q - mid) < 0.45 else q)
	return out.filter(func(q): return not doors.any(func(d): return absf(d.y - q) < 0.8 and absf(absf(d.x) - r.size.x / 2.0) < 0.3))


# The clutter lists for a use of a room; "home" = everything in one room.
static func _list(th: Dictionary, use: String) -> Array:
	return th["living"] + th["bedroom"] if use == "home" else th[use]


# Puts the list's things into the room: the first one for sure, each at most as often as its
# number says, with their backs to a wall; a table may stand free with seats around it.
static func _furnish(s: Site, room: Rect2, k: int, list: Array, keep: Array, doors: Array, stops: Array, rng: RandomNumberGenerator, clutter: float) -> void:
	if list.is_empty() or clutter <= 0.0:
		return
	var inside := room.grow(-WALL_IN)
	# Lists that ask for a ground ("Ground" in the Clutter window) and find it nowhere in here.
	if list.any(func(e): return AR.has_grounds(str(e[0]))):
		var spots: Array = []
		for x in 5:
			for z in 5:
				spots.append(inside.position + inside.size * Vector2(x, z) / 4.0)
		list = list.filter(func(e): return spots.any(func(q): return s.fits(str(e[0]), q, k)))
		if list.is_empty():
			return
	var taken: Array = keep.duplicate()
	for q in stops:
		taken.append(Rect2(q - Vector2.ONE * 0.4, Vector2.ONE * 0.8))
	var left := {}
	for e in list:
		left[e[0]] = left.get(e[0], 0.0) + ceilf(float(e[1]))
	var most := maxi(1, roundi(room.get_area() * clutter * 1.1))
	for i in most:
		var can: Array = list.filter(func(e): return left[e[0]] > 0.0)
		if can.is_empty():
			return
		var entry := str(can[0][0]) if i == 0 else AR.pick_entry(can, rng)
		if entry == "":
			return
		left[entry] -= 1.0
		var kind := AR.pick([[entry, 1.0]], rng)
		if kind == "":
			continue
		var half: Vector2 = load("res://dungeon_gen.gd")._half(kind)
		if entry == "rug":
			var c := inside.get_center() + Vector2(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.3, 0.3))
			if inside.encloses(Rect2(c - half, half * 2.0)) and s.fits(entry, c, k) and not keep.any(func(q): return q.intersects(Rect2(c - half, half * 2.0))):
				s.prop(kind, c, k, 0.0)
			continue
		if entry == "table" and _table(s, inside, k, kind, half, taken, doors, rng):
			continue
		for attempt in 14:
			var side := rng.randi_range(0, 3)
			var into: Vector2 = [Vector2(0, 1), Vector2(-1, 0), Vector2(0, -1), Vector2(1, 0)][side]
			var along := Vector2(absf(into.y), absf(into.x))
			var span := inside.size.dot(along)
			if span < half.x * 2.0:
				continue
			var t := rng.randf_range(half.x, span - half.x)
			if attempt % 3 == 0:  # into a corner
				t = half.x if rng.randf() < 0.5 else span - half.x
			var wall := inside.position + (Vector2(0, 0) if side in [0, 3] else inside.size * Vector2(absf(into.x), absf(into.y)))
			var c := wall + along * t + into * half.y
			var ext := along * half.x + Vector2(absf(into.x), absf(into.y)) * half.y
			var box := Rect2(c - ext, ext * 2.0)
			if not _free(box, taken, doors) or not s.fits(entry, c, k):
				continue
			taken.append(box)
			s.prop(kind, c, k, atan2(into.x, into.y))
			break


static func _free(box: Rect2, taken: Array, doors: Array) -> bool:
	return not taken.any(func(q): return q.intersects(box)) and not doors.any(func(d): return d.distance_to(d.clamp(box.position, box.end)) < 0.85)


# A table in the room with seats at its long sides. False when there is no room for it.
static func _table(s: Site, inside: Rect2, k: int, kind: String, half: Vector2, taken: Array, doors: Array, rng: RandomNumberGenerator) -> bool:
	for attempt in 12:
		var yaw := 0.0 if rng.randf() < 0.5 else PI / 2.0
		var e := half if yaw == 0.0 else Vector2(half.y, half.x)
		var room := inside.grow_individual(-e.x - 0.45, -e.y - 0.45, -e.x - 0.45, -e.y - 0.45)
		if room.size.x < 0.0 or room.size.y < 0.0:
			continue
		var c := room.position + room.size * Vector2(rng.randf(), rng.randf())
		var box := Rect2(c - e, e * 2.0)
		if not _free(box.grow(0.3), taken, doors) or not s.fits("table", c, k):
			continue
		taken.append(box.grow(0.3))
		s.prop(kind, c, k, yaw)
		var seat := AR.pick([["chair", 1.0], ["stool", 1.0]].filter(func(e): return s.fits(e[0], c, k)), rng)
		if seat != "":
			for i in rng.randi_range(1, 4):
				var x: float = [-0.5, 0.5, 0.5, -0.5][i] * half.x
				var z: float = (half.y + 0.12) * (1.0 if i % 2 == 0 else -1.0)
				s.prop(seat, c + Vector2(x, z).rotated(-yaw), k, yaw + (PI if z > 0.0 else 0.0))
		return true
	return false


# ---------------- Outside ----------------

# Windows, small roofs over them and greenery, one section of the kit after the other.
static func _windows(s: Site, p: Dictionary, k: int, r: Rect2, st: String, doors: Array, rng: RandomNumberGenerator) -> void:
	var v := Models.kit_values(st)
	if v.is_empty():
		return
	var shape: String = v["window"] if v["window"] != "slats" and rng.randf() < 0.6 else ["wideflat", "wideround", "thinround"][rng.randi_range(0, 2)]
	var shutters: String = v["shutters"] if rng.randf() < 0.6 else ["none", "open", "closed", "mixed"][rng.randi_range(0, 3)]
	var walls: Array = _sides(r)
	if k == 0 and not p["wing"].is_empty():
		var g := _wing(p)
		walls = walls.filter(func(w): return signf(w[2].x) != p["wing"]["s"])
		# (what is left of the side the wing stands at)
		var x: float = r.end.x if p["wing"]["s"] > 0 else r.position.x
		walls.append([Vector2(x, r.position.y), Vector2(x, g.position.y), Vector2(p["wing"]["s"], 0)])
		walls.append([Vector2(x, g.end.y), Vector2(x, r.end.y), Vector2(p["wing"]["s"], 0)])
		walls.append_array(_sides(g).filter(func(w): return signf(w[2].x) != -p["wing"]["s"]))
	for w in walls:
		var a: Vector2 = w[0]
		var b: Vector2 = w[1]
		var out: Vector2 = w[2]
		# (a door parts the wall in two)
		var ends: Array = [0.0, a.distance_to(b)]
		var dir: Vector2 = (b - a).normalized()
		for d in doors:
			if absf((d - a).dot(out)) < 0.05 and (d - a).dot(dir) > 0.0 and (d - a).dot(dir) < ends[1]:
				var t: float = (d - a).dot(dir)
				ends = [0.0, t - 0.77, t + 0.77, ends[1]]
		for i in range(0, ends.size(), 2):
			var length: float = ends[i + 1] - ends[i]
			var count := Models.fit_count(length, Models.KIT_W)
			if length < 0.85 or count < 1:
				continue
			for j in count:
				var c: Vector2 = a + dir * (ends[i] + length * (j + 0.5) / count)
				var yaw := atan2(out.x, out.y)
				var under_wing: bool = k == 1 and not p["wing"].is_empty() and signf(out.x) == p["wing"]["s"] and absf(c.y - _wing(p).get_center().y) < 2.6 * U * s.k
				if rng.randf() < s.o["windows"] and not under_wing:
					var q := s.pt(c)
					s.scene["windows"].append([snappedf(q.x, 0.01), snappedf(q.y, 0.01), s.y(k), shape + "." + shutters])
					if rng.randf() < 0.12:
						s.piece("Window_Roof_Thin" if shape == "thinround" else "Window_Roof_Wide", c + out * 0.07, k, yaw)
				elif rng.randf() < s.o["vines"] and not under_wing:
					s.piece(["Prop_Vine1", "Prop_Vine2", "Prop_Vine4"][rng.randi_range(0, 2)], c + out * 0.1, k, yaw, 2.8)


# [from, to, outwards] of the four sides.
static func _sides(r: Rect2) -> Array:
	return [[r.position, Vector2(r.end.x, r.position.y), Vector2(0, -1)], [Vector2(r.end.x, r.position.y), r.end, Vector2(1, 0)],
			[r.end, Vector2(r.position.x, r.end.y), Vector2(0, 1)], [Vector2(r.position.x, r.end.y), r.position, Vector2(-1, 0)]]


# A balcony on the first upper storey, over the front door or at the back: its floor, railings and
# beams. Returns where its door is.
static func _balcony(s: Site, p: Dictionary, r: Rect2, looks: Dictionary, rng: RandomNumberGenerator) -> Vector2:
	var front: bool = rng.randf() < 0.7
	var out := Vector2(0, 1.0 if front else -1.0)
	var wide := (4.0 if p["w"] >= 6 and rng.randf() < 0.5 else 2.0) * U
	var deep := 2.0 * U
	if p["front"] == "side":
		out = Vector2(1, 0)
	var m := Vector2(r.end.x if out.x > 0.0 else 0.0, 0.0 if out.y == 0.0 else (r.end.y if out.y > 0.0 else r.position.y))
	var along := Vector2(absf(out.y), absf(out.x))
	var a := m - along * wide / 2.0
	var b := m + along * wide / 2.0 + out * deep
	var box := Rect2(a, Vector2.ZERO).expand(b)
	s.scene["grounds"].append({"p": _ring(s, box), "f": looks["stairs"], "y": s.y(1), "u": 0})
	var yaw := atan2(out.x, out.y)
	for i in roundi(wide / Models.KIT_W):
		var c := m + along * (Models.KIT_W * (i + 0.5) - wide / 2.0) + out * deep / 2.0
		s.piece("Floor_WoodDark", c, 1, yaw, -0.03)
		s.prop(KIT + "Balcony_Cross_Straight.gltf", c + out * (deep / 2.0), 1, yaw, -0.11 * U, 1.0, 1)
	for e in [-1.0, 1.0]:
		s.prop(KIT + "Balcony_Cross_Straight.gltf", m + along * e * wide / 2.0 + out * deep / 2.0, 1, yaw + PI / 2.0, -0.11 * U, 1.0, 1)
		s.piece("Prop_Support", m + along * e * (wide / 2.0 - 0.1) + out * 0.07, 0, yaw, s.h / U - 3.0)
	return m


# The tiled roofs with their gables, brackets under what sticks out, and a chimney.
static func _roof(s: Site, p: Dictionary, styles: Array, rng: RandomNumberGenerator) -> void:
	if not s.o["roofs"]:
		return
	var n: int = p["n"]
	var top := _main(p, n - 1)
	var w := roundi(top.size.x / (U * s.k))
	var up := -ROOF_SINK
	if p.has("tower"):
		var kind := KIT + "Roof_Tower_RoundTiles.gltf"
		var info := Models._load(kind)
		if not info.is_empty():
			var size := snappedf(w / 4.0 * s.k, 0.01)
			s.prop(kind, top.get_center(), n, 0.0, up * U - (info["offset"] as Vector3).y * size, size, 0, s.roof_group)
		return
	_gable(s, n, w, p["l"], top.get_center(), 0.0, top.size.y / 2.0, up)
	if not p["wing"].is_empty():
		var g := _wing(p)
		var gs: float = p["wing"]["s"]
		# Its roof starts at the main house's wall.
		var long: float = {4: 5.56, 6: 7.57}[p["wing"]["roof"]] * U * s.k
		var c := Vector2((top.end.x if gs > 0 else top.position.x) + gs * (long / 2.0 + 0.05), g.get_center().y)
		_gable(s, 1, 4, p["wing"]["roof"], c, PI / 2.0 * gs, absf(g.end.x if gs > 0 else g.position.x) - absf(c.x), up, true)
	# Brackets.
	if p["jut"] != "":
		var low := _main(p, 0)
		var high := _main(p, 1)
		for w2 in _sides(low):
			var out: Vector2 = w2[2]
			var far := ((high.end if out.x + out.y > 0.0 else high.position) - (low.end if out.x + out.y > 0.0 else low.position)).dot(out)
			if far < 0.1:
				continue
			var a: Vector2 = w2[0]
			var b: Vector2 = w2[1]
			var count := maxi(1, roundi(a.distance_to(b) / (Models.KIT_W * s.k)))
			for i in count + 1:
				var q := a.lerp(b, clampf(float(i) / count, 0.03, 0.97))
				if q.distance_to(_front_door(p)) > 0.6:
					s.piece("Roof_Support2", q + out * 0.07, 1, atan2(out.x, out.y), -0.02, snappedf(far / 0.52, 0.01), 0)
	if p["chimney"]:
		# Through the tiles, a little beside the ridge.
		var x := (0.24 if rng.randf() < 0.5 else -0.24) * top.size.x
		var rise: float = RISE[w] * s.k
		var z := top.get_center().y + rng.randf_range(-0.3, 0.3) * top.size.y
		var at := rise * (1.0 - absf(x) / (top.size.x / 2.0))
		s.piece("Prop_Chimney" if rng.randf() < 0.5 else "Prop_Chimney2", Vector2(x, z), n, 0.0, maxf(0.1, minf(at - 1.0, rise - 2.2)), snappedf(s.k, 0.01), 0, s.roof_group)


# One roof of w x l metres on top of storey n - 1: c = its middle, `end` = squares from there to the
# walls under its gables. one: only the gable at its far end.
static func _gable(s: Site, n: int, w: int, l: int, c: Vector2, yaw: float, end: float, up: float, one := false) -> void:
	var size := snappedf(s.k, 0.01)
	var kind := KIT + "Roof_RoundTiles_%dx%d.gltf" % [w, l]
	var info := Models._load(kind)
	if info.is_empty():
		return
	s.prop(kind, c, n, yaw, up * U - (info["offset"] as Vector3).y * size, size, 0, s.roof_group)
	for e in [1.0] if one else [1.0, -1.0]:
		var out := Vector2(0, e).rotated(-yaw)
		s.piece("Roof_Front_Brick%d" % w, c + out * (end + 0.02), n, yaw + (0.0 if e > 0.0 else PI), up, size, 0, s.roof_group)
