extends RefCounted
# Towns of village houses for the Generator (dungeon_gen.gd, "houses": "village"): streets that
# wind out from the square with lanes off them, houses along both sides facing the street, yards
# with fences, and hills: every house stands on level ground of its own, held by low stone walls
# where the slope is steep, and streets climb steep places in steps.
# Written as ordinary scene data, like everything the Generator makes.

const Gen := preload("res://dungeon_gen.gd")
const Houses := preload("res://house_gen.gd")
const Terrain := preload("res://terrain.gd")
const Regions := preload("res://regions.gd")
const Rooms := preload("res://rooms.gd")
const Models := preload("res://models.gd")
const AR := preload("res://asset_roles.gd")

const CELL := 0.5           # squares between height samples
const STEP := 1.0           # squares between the points of a street
const EDGE := 0.5           # squares of level ground around a house
const STEEP := 0.14          # rise per square from which a street has steps
const WALL_FROM := 0.3      # squares of height from which a yard's edge gets a wall

# A street: {"p": its points, "from": length of way from the square to its start, "parent": street
# it leaves (or -1), "at": number of the parent's point there, "used": points in use}


static func make(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var scene := Gen._empty_scene(o)
	for k in ["ground", "path"]:  # 2, 3
		scene["textures"].append({"t": Gen._main(o, k), "s": 1.0, "r": 0, "c": "ffffff"})
	scene["textures"].append({"t": "cobble", "s": 0.6, "r": 0, "c": "ffffff"})  # 4: low walls, steps
	scene["sky"] = {"k": "day"}
	scene["base"] = 2
	scene["grounds"] = []
	var th := AR.theme(o["theme"])
	var want: int = o["rooms"]
	var pw: float = o["hall_w"]
	var plaza_r: float = o["plaza"] / Models.SQUARE / 2.0
	var streets := _streets(rng, want, plaza_r)
	# What the houses are like. A tower stands out: put them in between.
	var plans: Array = []
	for i in want:
		plans.append(Houses.plan(o, rng))
	for i in mini(o["towers"], want):
		plans[int((i + 0.5) * want / float(o["towers"])) if o["towers"] < want else i] = Houses.tower(o, rng)
	var houses := _place(o, rng, plans, streets, plaza_r, pw)
	# The map.
	var bounds := Rect2(-plaza_r, -plaza_r, plaza_r * 2.0, plaza_r * 2.0)
	for hs in houses:
		bounds = bounds.merge(hs["r"])
	bounds = bounds.grow(14.0)
	bounds = Rect2(bounds.position.floor(), bounds.size.ceil())
	var ways: Array = []       # the streets as far as they are used: points
	for i in streets.size():
		var st: Dictionary = streets[i]
		if st["used"] < 2:
			continue
		var line := PackedVector2Array(st["p"].slice(0, st["used"]))
		ways.append({"p": line, "street": i})
	var ter := _hills(scene, o, bounds, ways, streets, houses, plaza_r, pw, rng)
	# The paths: one area of the streets, the square and the ways to the doors.
	var area: Array = [Regions.piece(Rooms.circle(Vector2.ZERO, Vector2(plaza_r, 0)))]
	var bands: Array = []
	var lines: Array = []
	for w in ways:
		var b := Gen._band(w["p"], pw / 2.0, 400)
		if b.size() >= 3:
			bands.append(b)
			area = Regions.add(area, [Regions.piece(b)])
		lines.append(w["p"])
	for hs in houses:
		var line := PackedVector2Array([hs["door"] + hs["out"] * 0.05, hs["gate"]])
		var b := Gen._band(line, 0.55, 40)
		if b.size() >= 3:
			bands.append(b)
			area = Regions.add(area, [Regions.piece(b)])
		lines.append(PackedVector2Array([hs["door"], hs["gate"]]))
	Gen._patch(scene, o, "ground", [Regions.piece(Rooms.rect(bounds.position, bounds.end))], 0.0, 1, 0, true)
	for s in area:
		if Rooms.area(s["outer"]) < 0.01:
			continue
		var g := {"p": Gen._arr(s["outer"]), "f": 3, "y": 0.0, "u": 0}
		if not s["holes"].is_empty():
			g["h"] = s["holes"].map(func(q): return Gen._arr(q))
		scene["grounds"].append(g)
	Gen._patch(scene, o, "path", area, 0.0, 0, 0)
	if float(o["soft"]) > 0.0:
		var all := bounds.grow(float(o["soft"]) + (Gen.GroundMix.FADE if Gen._in_patches(o, "ground") else 0.0))
		scene["soft"] = [{"p": Gen._arr(Rooms.rect(all.position, all.end)), "y": 0.0, "w": snappedf(float(o["soft"]) / Models.SQUARE, 0.001)}]
	# The houses and what stands around them.
	var made := 0
	var rects: Array = houses.map(func(hs): return hs["r"])
	for hs in houses:
		Gen._village_house(scene, o, rng, th, hs["plan"], hs["c"], hs["t"], hs["y"])
		made += 1
	var had: int = scene["props"].size()
	for hs in houses:
		Gen._house_outside(scene, o, rng, th, hs["walls"], hs["door"], bands, rects.filter(func(q): return q != hs["r"]) + hs["parts"], plaza_r)
	_square(scene, o, rng, th, plaza_r, ways)
	_green(scene, o, rng, th, bounds, houses, bands, plaza_r)
	# Nothing in the way on streets, at doors, or in the low walls.
	Gen._clear_lines(scene, had, lines)
	var walls: Array = scene["lines"].filter(func(l): return l.has("low")).map(func(l): return [Vector2(l["a"][0], l["a"][1]), Vector2(l["b"][0], l["b"][1])])
	for l in scene["lines"]:
		l.erase("low")
	var out: Array = scene["props"].slice(0, had)
	for q in scene["props"].slice(had):
		var at := Vector2(q[1], q[2])
		if not walls.any(func(w): return Geometry2D.get_closest_point_to_segment(at, w[0], w[1]).distance_to(at) < 0.45):
			out.append(q)
	scene["props"] = out
	if ter != null:
		scene["terrain"] = ter.to_data()
	scene["spawn"] = [0.0, snappedf(plaza_r - 0.8, 0.05), snappedf(ter.height_at(0.0, plaza_r - 0.8), 0.05) if ter != null else 0.0]
	return {"scene": scene, "rooms": made, "wanted": want, "houses": houses}


# ---------------- Streets and houses ----------------

# Winding streets from the square, with lanes off them; longer than needed, in the order in which
# they get houses.
static func _streets(rng: RandomNumberGenerator, want: int, plaza_r: float) -> Array:
	var out: Array = []
	var long := 20.0 + want * 4.0
	var turn := rng.randf_range(-0.25, 0.25)
	var count := 2 if want <= 5 else (3 if want <= 9 else 4)
	var first := rng.randi_range(0, 3)
	for i in count:
		var ang := (first + i * (2 if count == 2 else 1)) * PI / 2.0 + turn
		var dir := Vector2.from_angle(ang)
		out.append({"p": _wander(rng, dir * plaza_r * 0.8, ang, long), "from": 0.0, "parent": -1, "at": 0, "used": 0})
	for i in count:
		var s := plaza_r + rng.randf_range(12.0, 17.0)
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var main: Array = out[i]["p"]
		while s < main.size() - 4:
			var k := int(s)
			var ang: float = (main[k + 1] - main[k]).angle() + side * PI / 2.0
			var lane := _wander(rng, main[k], ang, 26.0)
			# As far as no other street is near.
			var ok := 0
			for q in lane.size():
				if q > 6 and out.any(func(st): return st["p"] != main and (st["p"] as Array).any(func(w): return w.distance_to(lane[q]) < 13.0)):
					break
				ok = q + 1
			if ok > 10:
				out.append({"p": lane.slice(0, ok), "from": s, "parent": i, "at": k, "used": 0})
			side = -side
			s += rng.randf_range(12.0, 18.0)
	return out


static func _wander(rng: RandomNumberGenerator, from: Vector2, ang: float, long: float) -> Array:
	var out: Array = [from]
	var bend := FastNoiseLite.new()
	bend.seed = rng.randi()
	bend.frequency = 1.0 / 26.0
	var p := from
	for k in int(long / STEP):
		p += Vector2.from_angle(ang + bend.get_noise_1d(k * STEP) * 1.1) * STEP
		out.append(p.snapped(Vector2(0.01, 0.01)))
	return out


# Every house beside a street, as near to the square as there is room.
static func _place(o: Dictionary, rng: RandomNumberGenerator, plans: Array, streets: Array, plaza_r: float, pw: float) -> Array:
	var out: Array = []
	var gap: float = o["hall_len"]
	var cells := {}            # the streets' points by 8 x 8 squares
	for st in streets:
		for q: Vector2 in st["p"]:
			(cells.get_or_add(Vector2i(floori(q.x / 8.0), floori(q.y / 8.0)), []) as Array).append(q)
	for plan in plans:
		var size := Houses.ground(plan)
		var best := {}
		var yard := rng.randf_range(0.7, 0.7 + float(o["yard"]) / Models.SQUARE)
		for i in streets.size():
			var st: Dictionary = streets[i]
			for k in range(2, st["p"].size() - 1):
				var way: float = st["from"] + k * STEP
				if not best.is_empty() and way >= best["way"]:
					break
				var at: Vector2 = st["p"][k]
				if at.length() < plaza_r + 0.5:
					continue
				for side in [1.0, -1.0]:
					var out_dir: Vector2 = (st["p"][k + 1] - st["p"][k - 1] as Vector2).normalized().orthogonal() * side
					# The front looks at the street: the quarter turn nearest to that.
					var t := 0
					for q in 4:
						if Houses.turn(Vector2(0, 1), q).dot(-out_dir) > Houses.turn(Vector2(0, 1), t).dot(-out_dir):
							t = q
					var front := Houses.turn(Vector2(0, 1), t)
					var r0 := Houses._turned(size, t)
					var door := Houses.turn(Houses.door_spot(plan), t)
					# Its front edge beside the street, its door at this point of it.
					var c := (at - front * (pw / 2.0 + yard) - door).snapped(Vector2(0.05, 0.05))
					for push in 5:
						var r := Rect2(r0.position + c, r0.size)
						if _clear(r, out, cells, plaza_r, pw, gap):
							best = {"plan": plan, "c": c, "t": t, "r": r, "door": door + c, "out": front, "way": way, "street": i, "k": k}
							break
						c -= front * 0.5
					if not best.is_empty() and best["way"] == way:
						break
		if best.is_empty():
			continue
		var parts: Array = Houses.footprints(plan).map(func(r): return Rect2(Houses._turned(r, best["t"]).position + best["c"], Houses._turned(r, best["t"]).size))
		best["parts"] = parts
		best["walls"] = parts[0] if parts.size() == 1 else (parts[0] as Rect2).merge(parts[1])
		var st: Dictionary = streets[best["street"]]
		best["gate"] = _nearest(st["p"], best["door"] + best["out"] * 0.8)
		_use(streets, best["street"], best["k"] + 2)
		out.append(best)
	return out


static func _nearest(line: Array, p: Vector2) -> Vector2:
	var best: Vector2 = line[0]
	for i in line.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
		if q.distance_to(p) < best.distance_to(p):
			best = q
	return best


static func _use(streets: Array, i: int, k: int) -> void:
	var st: Dictionary = streets[i]
	st["used"] = maxi(st["used"], mini(k, st["p"].size()))
	if st["parent"] >= 0:
		_use(streets, st["parent"], st["at"] + 1)


static func _clear(r: Rect2, houses: Array, cells: Dictionary, plaza_r: float, pw: float, gap: float) -> bool:
	if Gen._rect_hits_circle(r.grow(0.5), Vector2.ZERO, plaza_r):
		return false
	for hs in houses:
		if (hs["r"] as Rect2).grow(gap / 2.0).intersects(r.grow(gap / 2.0)):
			return false
	var near := pw / 2.0 + 0.3
	var box := r.grow(near)
	for x in range(floori(box.position.x / 8.0), floori(box.end.x / 8.0) + 1):
		for z in range(floori(box.position.y / 8.0), floori(box.end.y / 8.0) + 1):
			for q: Vector2 in cells.get(Vector2i(x, z), []):
				if box.has_point(q) and q.distance_to(q.clamp(r.position, r.end)) < near:
					return false
	return true


# ---------------- Hills ----------------

# The ground: hills, streets that follow them smoothly (steep places get steps), level ground under
# every house at the height of the street before it, and low walls at its edges. Gives the houses
# their "y". Without hills everything is at 0.
static func _hills(scene: Dictionary, o: Dictionary, bounds: Rect2, ways: Array, streets: Array, houses: Array, plaza_r: float, pw: float, _rng: RandomNumberGenerator) -> Terrain:
	for hs in houses:
		hs["y"] = 0.0
	if float(o["hills"]) <= 0.004:
		return null
	var ter := Terrain.new()
	ter.setup(bounds, CELL)
	ter.fill_noise(int(o["seed"]) * 7919 + 101, float(o["hills"]) / Models.SQUARE, float(o["hill_size"]) / Models.SQUARE)
	var plaza_y := snappedf(ter.height_at(0.0, 0.0), 0.05)
	_shape(ter, Rect2(-plaza_r, -plaza_r, plaza_r * 2.0, plaza_r * 2.0).grow(3.0), func(p: Vector2, was: float) -> float:
		return lerpf(plaza_y, was, smoothstep(plaza_r + 0.3, plaza_r + 3.0, p.length())))
	ter.run_out()
	# Heights along the streets, parents first.
	var levels := {}
	for w in ways:
		var st: Dictionary = streets[w["street"]]
		var line: PackedVector2Array = w["p"]
		var ys: Array = []
		for k in line.size():
			var sum := 0.0
			var n := 0
			for j in range(maxi(0, k - 3), mini(line.size(), k + 4)):
				sum += ter.height_at(line[j].x, line[j].y)
				n += 1
			ys.append(sum / n)
		var start: float = plaza_y
		if st["parent"] >= 0 and levels.has(st["parent"]):
			start = levels[st["parent"]][mini(st["at"], levels[st["parent"]].size() - 1)]
		for k in mini(5, ys.size()):
			ys[k] = lerpf(start, ys[k], k / 5.0)
		levels[w["street"]] = ys
		w["y"] = ys
		_steps(scene, w, pw)
	for w in ways:
		var line: PackedVector2Array = w["p"]
		var ys: Array = w["y"]
		var half := pw / 2.0 + 0.3
		var box := Rect2(line[0], Vector2.ZERO)
		for q in line:
			box = box.expand(q)
		var root: bool = streets[w["street"]]["parent"] < 0
		_shape(ter, box.grow(half + 2.5), func(p: Vector2, was: float) -> float:
			var near := INF
			var y := 0.0
			for k in line.size() - 1:
				if absf(line[k].x - p.x) > half + 4.0 or absf(line[k].y - p.y) > half + 4.0:
					continue
				var q := Geometry2D.get_closest_point_to_segment(p, line[k], line[k + 1])
				var d := q.distance_to(p)
				if d < near:
					near = d
					y = lerpf(ys[k], ys[k + 1], q.distance_to(line[k]) / maxf(line[k].distance_to(line[k + 1]), 0.001))
			if near > half + 2.5 or root and p.length() < plaza_r + 0.3:
				return was
			return lerpf(y, was, smoothstep(half, half + 2.5, near)))
	# Level ground for the houses.
	for hs in houses:
		var st: Array = levels.get(hs["street"], [])
		var y: float = ter.height_at(hs["gate"].x, hs["gate"].y) if not st.is_empty() else 0.0
		hs["y"] = snappedf(maxf(y, 0.0), 0.05)
	for hs in houses:
		_pad(scene, ter, hs, houses, ways, pw)
	ter._changed()
	return ter


# Calls how(point, height) for the height samples in r and puts in what it gives.
static func _shape(ter: Terrain, r: Rect2, how: Callable) -> void:
	var a := ((r.position - ter.origin) / ter.cell).ceil()
	var b := ((r.end - ter.origin) / ter.cell).floor()
	for j in range(maxi(int(a.y), 0), mini(int(b.y), ter.h - 1) + 1):
		for i in range(maxi(int(a.x), 0), mini(int(b.x), ter.w - 1) + 1):
			var k := j * ter.w + i
			ter.heights[k] = maxf(0.0, how.call(ter.origin + Vector2(i, j) * ter.cell, ter.heights[k]))


# Level ground under a house and just around it. Where the hill is much higher or lower beside it, a
# stone wall holds it; elsewhere the ground runs out softly.
static func _pad(scene: Dictionary, ter: Terrain, hs: Dictionary, houses: Array, ways: Array, pw: float) -> void:
	var y: float = hs["y"]
	var r: Rect2 = hs["r"].grow(EDGE)
	# On the height samples, so that walls stand right at the edge.
	r = Rect2(((r.position - ter.origin) / CELL).floor() * CELL + ter.origin, Vector2.ZERO).expand(((r.end - ter.origin) / CELL).ceil() * CELL + ter.origin)
	var own: Rect2 = hs["r"].grow(0.1)
	var zone := r.grow(6.0)
	var others: Array = houses.filter(func(q): return q != hs and zone.intersects(q["r"])).map(func(q): return q["r"].grow(0.1))
	var near: Array = []       # the points of streets close by
	for l in ways:
		near.append_array(Array(l["p"]).filter(func(q): return zone.has_point(q)))
	# What the ground does beyond each side (front left out: there is the street).
	var hard: Array = []
	for w in Houses._sides(r):
		var out: Vector2 = w[2]
		if out.dot(hs["out"]) > 0.5:
			continue
		var a: Vector2 = w[0]
		var b: Vector2 = w[1]
		var n := maxi(1, roundi(a.distance_to(b) / 2.0))
		for i in n:
			var p := a.lerp(b, float(i) / n)
			var q := a.lerp(b, float(i + 1) / n)
			var low := INF
			var high := -INF
			for t in [0.1, 0.5, 0.9]:
				var s: Vector2 = p.lerp(q, t) + out * 1.0
				var g := ter.height_at(s.x, s.y)
				low = minf(low, g)
				high = maxf(high, g)
			var mid := p.lerp(q, 0.5) + out * 0.25
			var taken: bool = others.any(func(z): return z.grow(0.4).has_point(mid)) or _way_near(near, mid) < pw / 2.0 + 0.5
			if taken or (high - y < WALL_FROM and y - low < WALL_FROM):
				continue
			hard.append([p, q, out])
			var up := high - y >= WALL_FROM
			var foot := snappedf(maxf(0.0, y - 0.05 if up else low - 0.15), 0.05)
			var top := ceilf((high if up else y) / 0.2 + 0.4) * 0.2
			var along := (q - p).normalized() * 0.25
			scene["lines"].append({"a": Gen._pt(p + out * 0.25 - (along if i == 0 else Vector2.ZERO)), "b": Gen._pt(q + out * 0.25 + (along if i == n - 1 else Vector2.ZERO)), "h": maxf(0.3, top - foot), "w": 4,
				"bump": [0.12, 0.8], "g": 0, "y": foot, "low": true})
	_shape(ter, r.grow(2.6), func(p: Vector2, was: float) -> float:
		var d := p.distance_to(p.clamp(r.position, r.end))
		if d < 0.01:
			return y
		if not own.has_point(p) and others.any(func(q): return q.has_point(p)):
			return was
		var soft := 2.5
		for s in hard:
			var along: Vector2 = (s[1] - s[0] as Vector2).normalized()
			var t: float = (p - s[0]).dot(along)
			if t > -0.3 and t < s[0].distance_to(s[1]) + 0.3 and (p - s[0]).dot(s[2]) > 0.0:
				return was
		var far := _way_near(near, p) - pw / 2.0 - 0.2  # streets stay as they are
		if far < soft and d > 0.3:
			return lerpf(y, was, maxf(smoothstep(0.0, soft, d), 1.0 - smoothstep(0.0, 1.0, maxf(far, 0.0))))
		return lerpf(y, was, smoothstep(0.0, soft, d)))


static func _way_near(line, p: Vector2) -> float:
	var best := INF
	for q in line:
		best = minf(best, q.distance_squared_to(p))
	return sqrt(best)


# Steep stretches of a street climb in steps: the rise is put together in a flight of stairs, with
# gentler ground before and after it.
static func _steps(scene: Dictionary, w: Dictionary, pw: float) -> void:
	var line: PackedVector2Array = w["p"]
	var ys: Array = w["y"]
	var k := 4
	while k < line.size() - 4:
		var rise: float = ys[k + 2] - ys[k]
		var straight := (line[k + 1] - line[k]).angle_to(line[k + 2] - line[k + 1])
		if absf(rise) / (2.0 * STEP) < STEEP or absf(straight) > 0.2:
			k += 1
			continue
		var a := line[k]
		var b := line[k + 2]
		var y0 := snappedf(maxf(0.0, ys[k]), 0.05)
		var y1 := snappedf(maxf(0.0, ys[k + 2]), 0.05)
		ys[k] = y0
		ys[k + 2] = y1
		ys[k + 1] = (y0 + y1) / 2.0
		if rise < 0.0:
			var c := a
			a = b
			b = c
			var y := y0
			y0 = y1
			y1 = y
		scene["ramps"].append({"a": Gen._pt(a), "b": Gen._pt(b), "w": snappedf(pw + 0.3, 0.05), "y0": y0, "y1": y1, "k": "stairs", "s": 4, "fill": 1})
		k += 4


# ---------------- What stands about ----------------

# The square: its middle piece, stalls and carts around it, off the streets.
static func _square(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, th: Dictionary, plaza_r: float, ways: Array) -> void:
	var mid := AR.pick(th["center"], rng)
	if mid != "":
		scene["props"].append([mid, 0.0, 0.0, 0.0, 1.0, -1, 0, -1])
	var size := AR.span(th, "plaza_size")
	var spots := roundi(AR.num(th, "plaza_items") * maxf(1.0, plaza_r / 4.0) * float(o["clutter"]) * 2.0)
	var taken: Array = []
	for k in spots:
		for attempt in 10:
			var ang := TAU * (float(k) + rng.randf()) / float(spots)
			var spot := Vector2.from_angle(ang) * (plaza_r - 1.0)
			if spot.distance_to(Vector2(0.0, plaza_r - 0.8)) < 1.6 or taken.any(func(q): return q.distance_to(spot) < 2.2):
				continue
			if ways.any(func(w): return _way_near(w["p"], spot) < 2.2):
				continue
			var kind := AR.pick(Gen._for_ground(scene, th["plaza"], spot, 0.0), rng)
			if kind != "":
				taken.append(spot)
				scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(atan2(-spot.x, -spot.y), 0.01),
					snappedf(rng.randf_range(size.x, size.y), 0.05), -1, 0, rng.randi_range(0, 99999)])
			break


# Trees, bushes and rocks: few between the houses, more and more towards the edge of the map.
static func _green(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, th: Dictionary, bounds: Rect2, houses: Array, bands: Array, plaza_r: float) -> void:
	var size := AR.span(th, "outside_size")
	var count := int(bounds.get_area() * float(o["clutter"]) * AR.num(th, "outside_density") * 6.0)
	var rects: Array = houses.map(func(hs): return hs["r"])
	var big: Array = []
	for k in mini(count, int(AR.num(th, "outside_most"))):
		var spot := Vector2(rng.randf_range(bounds.position.x + 1.0, bounds.end.x - 1.0), rng.randf_range(bounds.position.y + 1.0, bounds.end.y - 1.0))
		if spot.length() < plaza_r + 1.0 or Gen._on_path(spot, bands, 0.9):
			continue
		var near := INF
		for r: Rect2 in rects:
			near = minf(near, spot.distance_to(spot.clamp(r.position, r.end)))
		if near < 0.8 or rng.randf() > 0.35 + near / 8.0:
			continue
		var kind := AR.pick(Gen._for_ground(scene, th["outside"], spot, 0.0), rng)
		if kind == "":
			continue
		var tall := Models.height(kind) > 1.5
		if tall and (near < 1.8 or big.any(func(q): return q.distance_to(spot) < 2.0)):
			continue
		if tall:
			big.append(spot)
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(rng.randf() * TAU, 0.01),
			snappedf(rng.randf_range(size.x, size.y), 0.05), -1, 0, rng.randi_range(0, 99999)])
