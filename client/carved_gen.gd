extends RefCounted
# Generated caves carved out of rock (carved.gd): chambers at any height, joined by tunnels that
# climb, dip, wind and now and then turn over themselves like a corkscrew; more tunnels close
# loops, over and under the others. No storeys and no stairs: every floor is one smooth sheet
# whose slope never gets steeper than GRADE.
#
# First the plan: outlines on the map with a height for every spot, each clear of all others
# sideways or by CRUST of rock in height (_plan). Then the rock's field from it (carve), and what
# lies about in it (_furnish). dungeon_gen.gd has the settings: climb = squares from the lowest
# floor to the highest, loops = extra tunnels per chamber, h_vary and w_vary = how much heights
# (chambers and tunnels) and the width of tunnels differ, as vary does for the size of chambers.

const Carved := preload("res://carved.gd")
const Props := preload("res://props.gd")
const Bumpy := preload("res://bumpy.gd")
const AR := preload("res://asset_roles.gd")
const N := Carved.N
const CELL := Carved.CELL
const CRUST := 0.7              # squares of rock at least between a ceiling and the floor above
const HEAD := 1.5               # squares free over the way
const LEAST := 1.7              # squares from floor to ceiling at least, whatever the settings
const GRADE := 0.36              # height per square of way at most (about 20 degrees)
const TILT := 0.09              # ... of a chamber's floor
const STEP := 0.5               # squares between two points of a tunnel's line
const TURNS := 48               # directions in which a chamber's outline is known
const PICK := 8                 # ways to the next chamber among which the best is taken
const HASH := 6.0               # squares: cells in which volumes are looked up
const TOP := 36.0               # no floor higher: levels end at 40 (scene_view.gd MAX_LEVEL)


static func make(o: Dictionary) -> Dictionary:
	var Gen = load("res://dungeon_gen.gd")
	var scene: Dictionary = Gen._empty_scene(o)
	var plan := _plan(o)
	var rock := carve(plan, float(o["rough"]), int(o["seed"]))
	var floors: int = Gen._texture(scene, o, "floor", 0)
	_furnish(Gen, scene, o, plan, floors)
	_settle(scene, rock)
	var c: Vector2 = plan["chambers"][0]["c"]
	scene["spawn"] = [snappedf(c.x, 0.05), snappedf(c.y, 0.05), snappedf(rock.near(c, _floor(plan, 0, c), 1.0), 0.05)]
	var data := rock.to_data(func(_look): return -1)
	rock.free()
	data["w"] = Gen._texture(scene, o, "wall", 0)
	data["f"] = floors
	scene["rock"] = data
	return {"scene": scene, "rooms": plan["chambers"].size(), "wanted": int(o["rooms"]), "cave": plan}


# ---------------- The plan ----------------

# {"chambers": [{c, r, y, tilt, h, out: distance to the wall in TURNS directions}],
#  "tunnels": [{a, b: its chambers, pts, y: heights along it, hw, h, from, to: the stretch outside them}],
#  "melt": [[a, b], ...] chambers that run into each other}
static func _plan(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var climb := minf(o["climb"], TOP)
	var plan := {"chambers": [], "tunnels": [], "melt": [], "vols": {}, "gap": 0.5 + float(o["rough"]) * 0.8}
	var chambers: Array = plan["chambers"]
	var first := _chamber(o, rng, Vector2.ZERO)
	first["y"] = rng.randf() * climb
	chambers.append(first)
	_take(plan, first["c"], _wide(first), _low(first), _high(first), 0)
	var want: int = o["rooms"]
	var tries := 0
	var found: Array = []     # [how good, chamber, its tunnel, where from]
	while chambers.size() < want and tries < want * 120:
		tries += 1
		# Often on from one of the last ones: a way deeper in, not a star.
		var pi := rng.randi_range(maxi(chambers.size() - 3, 0) if rng.randf() < 0.5 else 0, chambers.size() - 1)
		var from: Dictionary = chambers[pi]
		var dir := Vector2.from_angle(rng.randf() * TAU)
		var ch := _chamber(o, rng, Vector2.ZERO)
		var aim := rng.randf() * climb
		if float(o["hall_len"]) <= 0.0:
			var far: float = (from["r"] + ch["r"]) * rng.randf_range(0.6, 0.8)
			ch["c"] = from["c"] + dir * far
			var most: float = minf(from["r"], ch["r"]) * 0.25
			ch["y"] = clampf(aim, from["y"] - most, from["y"] + most)
			# It runs into every one it touches, so it has to lie at about their height.
			var into: Array = []
			for k in chambers.size():
				var other: Dictionary = chambers[k]
				var apart: float = ch["c"].distance_to(other["c"])
				if apart > _wide(ch) + _wide(other) + plan["gap"] or _low(ch) > _high(other) + CRUST or _low(other) > _high(ch) + CRUST:
					continue
				if apart < (ch["r"] + other["r"]) * 0.59 or absf(ch["y"] - other["y"]) > minf(ch["r"], other["r"]) * 0.25 + 0.01:
					into = []
					break
				into.append([k, chambers.size()])
			if not into.is_empty():
				plan["melt"].append_array(into)
				chambers.append(ch)
			continue
		# A tunnel between far heights is longer.
		var length: float = maxf(1.0, float(o["hall_len"]) * rng.randf_range(0.7, 1.3))
		length = clampf(absf(aim - from["y"]) / GRADE * 0.8, length, length * 2.5)
		ch["c"] = from["c"] + dir * (from["r"] + ch["r"] + length)
		var t := _tunnel(o, rng, from, ch, absf(aim - from["y"]))
		if t.is_empty():
			continue
		var run: float = (t["to"] - t["from"]) * STEP
		var most := maxf(run - _ease(run), 0.0) * GRADE * 0.85
		ch["y"] = clampf(aim, from["y"] - most, from["y"] + most)
		if not _clear(plan, ch["c"], _wide(ch), _low(ch), _high(ch), []):
			continue
		if not _fits(plan, rng, t, from, ch, pi, -1, minf(1.5, climb * 0.5 + 0.5)):
			continue
		# Of a few that go, the one that leads over or under what is there already.
		found.append([_crosses(plan, t) + rng.randf() * 0.8 + absf(ch["y"] - from["y"]) * 0.1, ch, t, pi])
		if found.size() < PICK and tries < want * 120:
			continue
		found.sort_custom(func(x, y): return x[0] > y[0])
		ch = found[0][1]
		_take(plan, ch["c"], _wide(ch), _low(ch), _high(ch), chambers.size())
		_dig(plan, found[0][2], found[0][3], chambers.size())
		chambers.append(ch)
		found = []
	# Loops: tunnels between chambers near each other that have none.
	var loops := roundi(float(o["loops"]) * chambers.size()) if float(o["hall_len"]) > 0.0 else 0
	var pairs: Array = []
	for i in chambers.size() if loops > 0 else 0:
		for k in i:
			var far: float = chambers[i]["c"].distance_to(chambers[k]["c"]) - chambers[i]["r"] - chambers[k]["r"]
			if far < float(o["hall_len"]) * 5.0 and not plan["tunnels"].any(func(t): return t["a"] == k and t["b"] == i):
				pairs.append([far * rng.randf_range(0.6, 1.4), k, i])
	pairs.sort()
	while loops > 0 and not pairs.is_empty():
		var good: Array = []  # [how good, tunnel, its pair]
		for p in pairs.slice(0, 24):
			var a: Dictionary = chambers[p[1]]
			var b: Dictionary = chambers[p[2]]
			for n in 12:
				var t := _tunnel(o, rng, a, b, absf(a["y"] - b["y"]), 0.15 + n * 0.04)
				if not t.is_empty() and _fits(plan, rng, t, a, b, p[1], p[2], minf(5.0, climb * 0.5 + 0.5)):
					good.append([_crosses(plan, t) + rng.randf() * 0.8, t, p])
		if good.is_empty():
			pairs = pairs.slice(24)
			continue
		good.sort_custom(func(x, y): return x[0] > y[0])
		var p: Array = good[0][2]
		_dig(plan, good[0][1], p[1], p[2])
		pairs.erase(p)
		loops -= 1
	# The lowest floor lies on the ground storey.
	var low := INF
	for ch in chambers:
		low = minf(low, _low(ch))
	for t in plan["tunnels"]:
		for y in t["y"]:
			low = minf(low, y)
	for ch in chambers:
		ch["y"] -= low
	for t in plan["tunnels"]:
		for i in t["y"].size():
			t["y"][i] -= low
	plan.erase("vols")
	return plan


static func _chamber(o: Dictionary, rng: RandomNumberGenerator, c: Vector2) -> Dictionary:
	var r := maxf(load("res://dungeon_gen.gd")._side(o, rng) * 0.6, 1.5)
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.45
	n.fractal_octaves = 2
	var out := PackedFloat32Array()
	for i in TURNS:
		var q := Vector2.from_angle(TAU * i / TURNS) * 1.6
		out.append(r * clampf(1.0 + n.get_noise_2dv(q) * 0.6, 0.65, 1.4))
	return {"c": c, "r": r, "y": 0.0, "tilt": Vector2.from_angle(rng.randf() * TAU) * rng.randf() * (TILT if float(o["climb"]) > 0.0 else 0.0),
			"h": maxf(_varied(o["height"], o["h_vary"], rng), LEAST), "out": out}


# A length give or take a share of it.
static func _varied(v: float, share: float, rng: RandomNumberGenerator) -> float:
	return v * rng.randf_range(1.0 - share, 1.0 + share)


# How far p is inside a chamber's outline.
static func _in(ch: Dictionary, p: Vector2) -> float:
	var d: Vector2 = p - ch["c"]
	var far := d.length()
	if far < 0.01:
		return ch["r"]
	var a := fposmod(d.angle(), TAU) / TAU * TURNS
	var i := int(a) % TURNS
	return lerpf(ch["out"][i], ch["out"][(i + 1) % TURNS], a - floorf(a)) - far


static func _wide(ch: Dictionary) -> float:
	return Array(ch["out"]).max()


static func _low(ch: Dictionary) -> float:
	return ch["y"] - ch["tilt"].length() * _wide(ch)


static func _high(ch: Dictionary) -> float:
	return ch["y"] + ch["tilt"].length() * _wide(ch) + ch["h"]


# A chamber's floor by itself: a plane that leans a little.
static func _plane(ch: Dictionary, p: Vector2) -> float:
	return ch["y"] + ch["tilt"].dot((p - ch["c"]).limit_length(_wide(ch)))


# Chamber i's floor: where another one runs into it, both have the same.
static func _floor(plan: Dictionary, i: int, p: Vector2) -> float:
	var ch: Dictionary = plan["chambers"][i]
	var own := _plane(ch, p)
	var sum := 0.0
	var all := 0.0
	for m in plan["melt"]:
		if not i in m:
			continue
		var other: Dictionary = plan["chambers"][m[1] if m[0] == i else m[0]]
		var wide: float = minf(ch["r"], other["r"]) * 0.6
		var there := maxf(_in(other, p) + wide, 0.0)
		if there > 0.0:
			sum += there * there * _plane(other, p)
			all += there * there
	if all <= 0.0:
		return own
	var here: float = maxf(_in(ch, p) + ch["r"] * 0.6, 0.01)
	return (own * here * here + sum) / (all + here * here)


static func _ease(run: float) -> float:
	return minf(1.5, run * 0.3)


# A line from chamber to chamber: a bend, two, or once round a corkscrew when it has far to climb.
# {} = it turns too sharply for its width.
static func _tunnel(o: Dictionary, rng: RandomNumberGenerator, a: Dictionary, b: Dictionary, climb: float, wild := 0.3) -> Dictionary:
	var w := _varied(o["hall_w"], o["w_vary"], rng)
	var hw := maxf(w / 2.0, 0.75)
	var h := maxf(_varied(minf(o["height"], maxf(w * 0.6 + 0.6, 1.9)), o["h_vary"], rng), LEAST)
	var d: Vector2 = b["c"] - a["c"]
	var dir := d.normalized()
	var side := dir.orthogonal() * (1.0 if rng.randf() < 0.5 else -1.0)
	var from: Vector2 = a["c"] + dir * a["r"]
	var to: Vector2 = b["c"] - dir * b["r"]
	var len := from.distance_to(to)
	var line: Array = [a["c"]]
	var kind := rng.randf()
	if climb > h + CRUST + 0.4 and kind < 0.45:
		var big := maxf(hw * 2.0 + 1.0, (h + CRUST + 0.5) / GRADE / TAU * 1.15) + rng.randf() * 1.5
		var mid := from.lerp(to, 0.5)
		var more := rng.randf_range(0.0, 0.5)
		for i in 9:
			var out := big * (1.0 + more * sin(PI * i / 8.0))
			line.append(mid + side * big + (-side * out).rotated(i / 8.0 * TAU * signf(dir.cross(side))))
	elif kind < 0.72 or len < 5.0:
		line.append(from.lerp(to, rng.randf_range(0.35, 0.65)) + side * d.length() * rng.randf_range(0.0, wild))
	else:
		line.append(from.lerp(to, 0.25) + side * len * rng.randf_range(0.1, wild + 0.1))
		line.append(from.lerp(to, 0.75) - side * len * rng.randf_range(0.1, wild + 0.1))
	line.append(b["c"])
	var curve := Curve2D.new()
	curve.bake_interval = STEP
	for i in line.size():
		var t: Vector2 = (line[mini(i + 1, line.size() - 1)] - line[maxi(i - 1, 0)]) / 6.0
		if i > 0 and i < line.size() - 1:  # (as long as its shorter neighbour allows)
			t = t.limit_length(minf(line[i].distance_to(line[i - 1]), line[i].distance_to(line[i + 1])) * 0.4)
		curve.add_point(line[i], -t, t)
	var pts := PackedVector2Array()
	var n := maxi(roundi(curve.get_baked_length() / STEP), 2)
	for i in n + 1:
		pts.append(curve.sample_baked(curve.get_baked_length() * i / n))
	var i0 := 0
	while i0 < n and _in(a, pts[i0]) > 0.0:
		i0 += 1
	var i1 := n
	while i1 > 0 and _in(b, pts[i1]) > 0.0:
		i1 -= 1
	if (i1 - i0) * STEP < 1.0:
		return {}
	for i in range(1, n):
		if absf((pts[i] - pts[i - 1]).angle_to(pts[i + 1] - pts[i])) > STEP / (hw * 1.3 + 0.7):  # (steps on the inside of a bend are steeper)
			return {}
	return {"pts": pts, "hw": hw, "h": h, "from": i0, "to": i1}


# Gives a tunnel its heights and says whether it goes there: not too steep, clear of everything
# else and of itself. ia, ib: the numbers of its chambers, ib -1 = a new one. high: it goes up and down
# by so much at most between them.
static func _fits(plan: Dictionary, rng: RandomNumberGenerator, t: Dictionary, a: Dictionary, b: Dictionary, ia: int, ib: int, high: float) -> bool:
	var pts: PackedVector2Array = t["pts"]
	var i0: int = t["from"]
	var i1: int = t["to"]
	var run := (i1 - i0) * STEP
	var soft := _ease(run)
	var y0 := _plane(a, pts[i0])
	var y1 := _plane(b, pts[i1])
	var grade := absf(y1 - y0) / (run - soft)
	if grade > GRADE:
		return false
	# Up and down on the way, as far as the slope leaves room for it.
	var waves := 1 if rng.randf() < 0.5 else rng.randi_range(1, maxi(1, roundi(run / 8.0)))
	var most := (GRADE - grade) * 0.9 * run / (PI * (waves + 1 if waves > 1 else 1))
	var dip := clampf(rng.randf_range(-high, high), -most, most)
	var ys := PackedFloat32Array()
	for i in pts.size():
		if i <= i0:
			ys.append(_plane(a, pts[i]))
		elif i >= i1:
			ys.append(_plane(b, pts[i]))
		else:
			var s := (i - i0) * STEP
			var e := minf(s, run - s)
			var part := (e * e / (2.0 * soft) if e < soft else e - soft / 2.0) / (run - soft)
			var u := s / run
			ys.append(lerpf(y0, y1, part if s < run / 2.0 else 1.0 - part) + dip * sin(PI * waves * u) * sin(PI * u))
	t["y"] = ys
	var h: float = t["h"]
	var hw: float = t["hw"]
	var gap: float = plan["gap"]
	for i in range(i0, i1 + 1):
		var y := ys[i]
		if y < -TOP or y > TOP:
			return false
		if not _clear(plan, pts[i], hw, y, y + h, [ia, ib]):
			return false
		for m in [[a, i - i0], [b, i1 - i]]:
			var need := minf(m[1] * STEP * 0.5, hw + gap)
			if -_in(m[0], pts[i]) < need - 0.3 and y < _high(m[0]) + CRUST and y + h + CRUST > _low(m[0]):
				return false
		for k in range(i0, i - ceili((hw * 2.0 + gap) * 1.6 / STEP)):
			if pts[k].distance_to(pts[i]) < hw * 2.0 + gap and absf(ys[k] - y) < h + CRUST:
				return false
	return true


# How many others (and itself) a tunnel that fits leads over or under.
static func _crosses(plan: Dictionary, t: Dictionary) -> float:
	var out := {}
	var turns := 0.0
	var pts: PackedVector2Array = t["pts"]
	for i in range(t["from"], t["to"] + 1, 2):
		for v in plan["vols"].get(Vector2i((pts[i] / HASH).floor()), []):
			if pts[i].distance_to(v[0]) < v[1] and (v[2] > t["y"][i] + 1.5 or v[3] < t["y"][i]):
				out[v[4]] = true
		for k in range(t["from"], i - 12, 2):
			if pts[i].distance_to(pts[k]) < t["hw"]:
				turns = 0.25
	return out.size() + turns


static func _dig(plan: Dictionary, t: Dictionary, a: int, b: int) -> void:
	t["a"] = a
	t["b"] = b
	plan["tunnels"].append(t)
	for i in range(t["from"], t["to"] + 1, 2):
		_take(plan, t["pts"][i], t["hw"], t["y"][i], t["y"][i] + t["h"], -plan["tunnels"].size())


static func _take(plan: Dictionary, c: Vector2, r: float, low: float, high: float, who: int) -> void:
	var a := Vector2i(((c - Vector2(r, r)) / HASH).floor())
	var e := Vector2i(((c + Vector2(r, r)) / HASH).floor())
	for x in range(a.x, e.x + 1):
		for z in range(a.y, e.y + 1):
			plan["vols"].get_or_add(Vector2i(x, z), []).append([c, r, low, high, who])


# Nothing else there, beside it or closer than CRUST above or below? but: chambers that don't count.
static func _clear(plan: Dictionary, c: Vector2, r: float, low: float, high: float, but: Array) -> bool:
	var far: float = r + plan["gap"]
	var a := Vector2i(((c - Vector2(far, far)) / HASH).floor())
	var e := Vector2i(((c + Vector2(far, far)) / HASH).floor())
	for x in range(a.x, e.x + 1):
		for z in range(a.y, e.y + 1):
			for v in plan["vols"].get(Vector2i(x, z), []):
				if low < v[3] + CRUST and high + CRUST > v[2] and c.distance_to(v[0]) < far + v[1] and (v[4] < 0 or not v[4] in but):
					return false
	return true


# ---------------- The rock ----------------

static func carve(plan: Dictionary, rough: float, seed: int) -> Carved:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 2
	noise.frequency = 0.12
	var cols := {}    # Vector2i -> [[how far inside, floor, ceiling], ...]
	var reach := 1.0 + rough * 0.5
	for i in plan["chambers"].size():
		var ch: Dictionary = plan["chambers"][i]
		var box := Rect2(ch["c"], Vector2.ZERO).grow(_wide(ch) + reach)
		for x in range(ceili(box.position.x / CELL), floori(box.end.x / CELL) + 1):
			for z in range(ceili(box.position.y / CELL), floori(box.end.y / CELL) + 1):
				var p := Vector2(x, z) * CELL
				var d := _in(ch, p)
				if d > -reach:
					_column(cols, Vector2i(x, z), d, _floor(plan, i, p), ch["h"], rough, noise)
	for t in plan["tunnels"]:
		_sweep(plan, t, cols, rough, reach, noise)
	var want := {}
	for c: Vector2i in cols:
		for l in cols[c]:
			for j in range(Carved._blk(floori(l[1] / CELL) - 3), Carved._blk(ceili(l[2] / CELL) + 3) + 1):
				want[Vector3i(Carved._blk(c.x), j, Carved._blk(c.y))] = true
	var keys: Array = want.keys()
	var made: Array = []
	made.resize(keys.size())
	var work := func(i: int) -> void: made[i] = _block(keys[i], cols, rough, noise)
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, keys.size(), -1, true))
	var rock := Carved.new()
	for i in keys.size():
		if (made[i] as PackedByteArray).count(0) < N * N * N:
			rock.blocks[keys[i]] = made[i]
	rock._forget_shape()
	return rock


# Uneven floor and ceiling. The same bumps for all that lies at a spot, so chamber and tunnel stay one floor.
static func _column(cols: Dictionary, c: Vector2i, d: float, y: float, h: float, rough: float, noise: FastNoiseLite) -> void:
	var p := Vector2(c) * CELL
	var low := 0.12 + clampf(noise.get_noise_2d(p.x, p.y - 300.0) + 0.5, 0.0, 1.0) * rough * 0.35
	var up := h * (0.86 + 0.14 * clampf(noise.get_noise_2d(p.x + 500.0, p.y) * 2.0, -1.0, 1.0))
	cols.get_or_add(c, []).append([d, y + low, y + maxf(up, minf(h, low + HEAD))])


# A tunnel's floor is level from side to side; round bends its heights run into each other.
static func _sweep(plan: Dictionary, t: Dictionary, cols: Dictionary, rough: float, reach: float, noise: FastNoiseLite) -> void:
	var pts: PackedVector2Array = t["pts"]
	var ys: PackedFloat32Array = t["y"]
	var far: float = t["hw"] + reach
	var all := {}  # Vector2i -> [[distance squared, sum of parts, sum of heights, height last seen], ...]
	for i in range(maxi(t["from"] - 6, 0), mini(t["to"] + 6, pts.size() - 1) + 1):
		var box := Rect2(pts[i], Vector2.ZERO).grow(far)
		for x in range(ceili(box.position.x / CELL), floori(box.end.x / CELL) + 1):
			for z in range(ceili(box.position.y / CELL), floori(box.end.y / CELL) + 1):
				var at := Vector2(x, z) * CELL
				var d := pts[i].distance_squared_to(at)
				if d > far * far:
					continue
				var side: float = at.distance_squared_to(Geometry2D.get_closest_point_to_segment(at, pts[i], pts[mini(i + 1, pts.size() - 1)]))
				var part := 1.0 / ((d + 0.15) * (d + 0.15))
				var list: Array = all.get_or_add(Vector2i(x, z), [])
				var e = null
				for had in list:
					if absf(had[3] - ys[i]) < 1.0:
						e = had
						break
				if e == null:  # (another turn of a corkscrew)
					list.append([side, part, part * ys[i], ys[i]])
				else:
					e[0] = minf(e[0], side)
					e[1] += part
					e[2] += part * ys[i]
					e[3] = ys[i]
	for c: Vector2i in all:
		var p := Vector2(c) * CELL
		for e in all[c]:
			var y: float = e[2] / e[1]
			for k in [t["a"], t["b"]]:  # out of a chamber it begins as that one's floor
				var there := _floor(plan, k, p)
				if absf(there - y) < 1.2:
					y = lerpf(y, there, smoothstep(-1.2, 0.2, _in(plan["chambers"][k], p)))
			_column(cols, c, t["hw"] - sqrt(e[0]), y, t["h"], rough, noise)


# (On any thread.)
static func _block(b: Vector3i, cols: Dictionary, rough: float, noise: FastNoiseLite) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(N * N * N)
	for z in N:
		for x in N:
			var c := Vector2i(b.x * N + x, b.z * N + z)
			var here = cols.get(c)
			if here == null:
				continue
			for y in N:
				var q := Vector3(c.x * CELL, (b.y * N + y) * CELL, c.y * CELL)
				var v := -1.0
				for l in here:
					if q.y < l[1] - 1.0 or q.y > l[2] + 1.0:
						continue
					# A round corner between wall and ceiling; high ones are vaults.
					var tall: float = l[2] - l[1]
					var big := minf(tall * 0.5, 1.5) + maxf(tall - 3.0, 0.0) * 0.5
					var side: float = l[0] + (noise.get_noise_3dv(q * 2.0) * 0.5 + 0.5) * rough * 0.6
					var i := maxf(big - side, 0.0)
					var k := maxf(q.y - (l[2] - big), 0.0)
					var d := big - sqrt(i * i + k * k) if i > 0.0 or k > 0.0 else 1.0
					v = maxf(v, minf(d, q.y - l[1]))
				v = minf(v, q.y - Carved.LOWEST)
				out[x + y * 16 + z * 256] = clampi(roundi(v * 127.0 + Carved.ZERO + 0.5), 0, 255)
	return out


# ---------------- What lies about ----------------

# Clutter in the chambers, and stones everywhere (dungeon_gen.gd _drip), chamber by chamber and
# tunnel by tunnel as if each lay on a level of its own at height 1.
static func _furnish(Gen, scene: Dictionary, o: Dictionary, plan: Dictionary, floors: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([o["seed"], "clutter"])
	var th := AR.theme(o["theme"])
	var size := AR.span(th, "cave_size")
	var lines: Array = plan["tunnels"].map(func(t):
		var l := PackedVector2Array()
		for i in range(0, t["pts"].size(), 3):
			l.append(t["pts"][i])
		l.append(t["pts"][-1])
		return l)
	for i in plan["chambers"].size():
		var ch: Dictionary = plan["chambers"][i]
		var pts := PackedVector2Array()
		for k in TURNS:
			pts.append(ch["c"] + Vector2.from_angle(TAU * k / TURNS) * ch["out"][k])
		var part := _part(scene, pts, floors)
		var lanes: Array = []
		for k in lines.size():
			if i in [plan["tunnels"][k]["a"], plan["tunnels"][k]["b"]]:
				lanes.append(lines[k])
		for m in plan["melt"]:
			if i in m:
				lanes.append(PackedVector2Array([plan["chambers"][m[0]]["c"], plan["chambers"][m[1]]["c"]]))
		lanes.append(PackedVector2Array([ch["c"], ch["c"] + Vector2(0.1, 0)]))
		var most := mini(int(AR.num(th, "cave_most")), int(round(PI * ch["r"] * ch["r"] * float(o["clutter"]) * AR.num(th, "cave_density"))))
		for k in most:
			var spot: Vector2 = ch["c"] + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * ch["r"]
			var turn := rng.randf() * TAU
			var big := rng.randf_range(size.x, size.y)
			if _in(ch, spot) < 1.0:
				continue
			var kind := AR.pick(Gen._for_ground(part, th["cave"], spot, 1.0), rng)
			if kind != "":
				part["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(turn, 0.01), snappedf(big, 0.05), -1, 0, -1, 1.0])
		Gen._clear_lines(part, 0, lanes, 1.0)
		Gen._drip(o.merged({"height": ch["h"]}, true), part, 1.0, [{"c": ch["c"], "r": ch["r"], "pts": pts}], [], lanes, [], false, i)
		for p in part["props"]:
			p[8] = _floor(plan, i, Vector2(p[1], p[2]))
			scene["props"].append(p)
	for i in plan["tunnels"].size():
		var t: Dictionary = plan["tunnels"][i]
		var path: PackedVector2Array = t["pts"].slice(t["from"], t["to"] + 1)
		var part := _part(scene, Gen._band(path, t["hw"]), floors)
		var lanes: Array = []
		for k in lines.size():
			var other: Dictionary = plan["tunnels"][k]
			if [t["a"], t["b"]].any(func(c): return c in [other["a"], other["b"]]):
				lanes.append(lines[k])
		# (stretch by stretch: a corkscrew's own outline lies over itself)
		for from in range(0, path.size() - 1, 12):
			var piece := path.slice(from, mini(from + 13, path.size()))
			var band: PackedVector2Array = Gen._band(piece, t["hw"])
			if piece.size() < 3 or band.size() < 3:
				continue
			part["props"] = []
			Gen._drip(o.merged({"height": t["h"]}, true), part, 1.0, [], [{"path": piece, "w": t["hw"] * 2.0, "pts": band}], lanes, [], false, 1000 + i * 100 + from)
			for p in part["props"]:
				var at := Vector2(p[1], p[2])
				if [t["a"], t["b"]].any(func(c): return _in(plan["chambers"][c], at) > -0.5):
					continue
				var best := 0
				for k in piece.size():
					if piece[k].distance_squared_to(at) < piece[best].distance_squared_to(at):
						best = k
				p[8] = t["y"][t["from"] + from + best]
				scene["props"].append(p)


static func _part(scene: Dictionary, pts: PackedVector2Array, floors: int) -> Dictionary:
	return {"props": [], "textures": scene["textures"],
			"rooms": [{"p": Array(pts).map(func(q): return [q.x, q.y]), "cut": 0, "roof": 1, "y": 1.0, "f": floors}]}


# What stands on the planned floors comes to lie on the uneven ones, what hangs reaches the new
# ceiling. Where there is no room for it any more it is left out.
static func _settle(scene: Dictionary, rock: Carved) -> void:
	var keep: Array = []
	for o in scene["props"]:
		var p := Vector2(o[1], o[2])
		var hangs := Props.mount(o[0]) == "top"
		var column: bool = o[0] == "column_gen"
		var on: float = rock.near(p, o[8] + 0.2, 0.8)
		if on == -INF:
			continue
		if hangs or column:
			var top := _ceiling(rock, p, on)
			var v: float = o[17] if o.size() > 17 else 1.0
			if top - on < 0.8:
				continue
			if Props.is_stone(o[0]):
				var s: float = o[4]
				var tall: float = Bumpy.STONE[o[0]][0] * s
				if o.size() < 18:  # (one from the list of what lies about in caves)
					o.append_array(["", -1, 0.0, 0.0, 0.0, 0, 0, "", 1.0].slice(o.size() - 9))
				if column:
					o[17] = snappedf((top - on + 0.3) / tall, 0.001)
				else:
					o[17] = snappedf(minf(v, maxf(top - on - HEAD, 0.25) / tall), 0.01)
			if hangs:
				o[8] = 0.0
				o[11] = snappedf(top + 0.05, 0.01)
		if not hangs:
			o[8] = snappedf(on, 0.01)
			if o.size() > 11:
				o[11] = 0.0
		keep.append(o)
	scene["props"] = keep


static func _ceiling(rock: Carved, p: Vector2, on: float) -> float:
	var c := rock._col(roundi(p.x / CELL), roundi(p.y / CELL))
	for i in range(0, c.size() - 1, 2):
		if c[i] < on + 0.5 and c[i + 1] > on + 0.5:
			return c[i + 1]
	return on
