extends RefCounted
# Open country for the Generator (dungeon_gen.gd, kind "land"): hills and valleys, lakes and
# rivers, forests, rocks and paths. Written as ordinary scene data: terrain, ground areas, water
# (water.gd) and objects.
#
# All of it stands a little higher than the flat world around it (the water's depth), so that no
# ground is ever below 0; a rim around the area runs down to that flat land. Lakes and rivers all
# have one surface height. Paths go around lakes and steep places and wade rivers in fords.

const Gen := preload("res://dungeon_gen.gd")
const Terrain := preload("res://terrain.gd")
const Water := preload("res://water.gd")
const Regions := preload("res://regions.gd")
const GroundMix := preload("res://ground_mix.gd")
const Rooms := preload("res://rooms.gd")
const Models := preload("res://models.gd")
const AR := preload("res://asset_roles.gd")

# Settings: key: [default, min, max, step] (dungeon_gen.gd PARAMS). Lengths in metres. Only shares
# have an upper limit (max 1).
const PARAMS := {
	"land": [90.0, 10.0, 1000.0, 5.0],        # across the area
	"valleys": [0.35, 0.0, 1.0, 0.05],        # share of the land that is low and flat
	"lakes": [1, 0, 10, 1],
	"lake_size": [22.0, 2.0, 300.0, 1.0],
	"rivers": [1, 0, 5, 1],
	"river_w": [5.0, 1.0, 50.0, 0.5],
	"deep": [0.6, 0.1, 10.0, 0.1],
	"forest": [0.45, 0.0, 1.0, 0.05],         # share of the land under trees
	"wood_size": [30.0, 4.0, 500.0, 1.0],     # across one wood
	"trees": [4.0, 0.5, 50.0, 0.25],          # from tree to tree
	"rocks": [0.3, 0.0, 1.0, 0.05],
	"trails": [2, 0, 10, 1],
	"clearings": [1, 0, 10, 1],
	"clear_size": [14.0, 2.0, 200.0, 1.0],
}
const FREEBOARD := 0.08     # squares the land lies above the water
const STEEP := 0.6          # rise per square from which ground counts as steep
const FORD := 0.12          # squares of water left where a path crosses


# Everything that is known about the land while it is being made: one value per sample of the terrain.
class Land:
	var ter
	var box: Rect2           # the area
	var rim: float           # squares around it in which it runs down to flat land
	var lift := 0.0          # height of the lowest dry land
	var shore: PackedFloat32Array  # squares to the nearest water's edge, below 0 in the water
	var bed: PackedFloat32Array    # how deep the water is there, 0 - 1 of what was asked for
	var wet: Array = []      # lakes and rivers: {"c", "r", "wob"} or {"line", "w"}
	var clear: Array = []    # clearings: [middle, radius]
	var trails: Array = []   # PackedVector2Array each
	var taken := {}          # what stands where: Vector2i of 2 x 2 squares -> [[spot, radius], ...]

	func spot(k: int) -> Vector2:
		return ter.origin + Vector2(k % ter.w, k / ter.w) * ter.cell

	func index(p: Vector2) -> int:
		var q: Vector2 = ((p - ter.origin) / ter.cell).round()
		return clampi(int(q.y), 0, ter.h - 1) * ter.w + clampi(int(q.x), 0, ter.w - 1)

	func to_shore(p: Vector2) -> float:
		return shore[index(p)]

	func slope(p: Vector2) -> float:
		return Vector2(ter.height_at(p.x + 0.5, p.y) - ter.height_at(p.x - 0.5, p.y), ter.height_at(p.x, p.y + 0.5) - ter.height_at(p.x, p.y - 0.5)).length()

	func to_trail(p: Vector2) -> float:
		var best := INF
		for t: PackedVector2Array in trails:
			for q in t:
				best = minf(best, q.distance_squared_to(p))
		return sqrt(best)

	# Is there room for something this wide? (and takes it)
	func take(p: Vector2, r: float) -> bool:
		var c := Vector2i((p / 2.0).floor())
		var n := ceili((r + 1.5) / 2.0)
		for x in range(-n, n + 1):
			for z in range(-n, n + 1):
				for o in taken.get(c + Vector2i(x, z), []):
					if o[0].distance_to(p) < r + o[1]:
						return false
		(taken.get_or_add(c, []) as Array).append([p, r])
		return true


static func make(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var S := Models.SQUARE
	var scene := Gen._empty_scene(o)
	scene["textures"] = [{"t": Gen._main(o, "ground"), "s": 1.0, "r": 0, "c": "ffffff"}]
	scene["sky"] = {"k": "day"}
	scene["base"] = 0
	scene["grounds"] = []
	var land := Land.new()
	var half := maxf(o["land"] / S / 2.0, 3.0)
	land.box = Rect2(-half, -half, half * 2.0, half * 2.0)
	if o["lakes"] > 0 or o["rivers"] > 0:
		land.lift = snappedf(o["deep"] / S, 0.01) + FREEBOARD
	land.rim = maxf(10.0, maxf(land.lift * 5.0, o["hills"] / S * 2.5))
	_place_water(o, rng, land)
	_place_clearings(o, rng, land)
	_heights(o, rng, land)
	if Gen.stopped:
		return {"scene": scene, "rooms": 0, "wanted": 0, "land": land}
	_make_trails(o, rng, land)
	land.ter._changed()
	if Gen.stopped:
		return {"scene": scene, "rooms": 0, "wanted": 0, "land": land}

	# What the ground is made of; later ones lie on the ones before.
	var woods := _woods(o, rng, land)
	Gen._patch(scene, o, "ground", [Regions.piece(Rooms.rect(land.box.position, land.box.end))], 0.0, 1, 0, true)
	_cover(scene, o, land, "woods", 1, func(p: Vector2) -> bool: return woods.has(Vector2i(p.floor())))
	_cover(scene, o, land, "steep", 2, func(p: Vector2) -> bool: return land.slope(p) > STEEP)
	_cover(scene, o, land, "shore", 3, func(p: Vector2) -> bool: return land.to_shore(p) < 0.7)
	if Gen.stopped:
		return {"scene": scene, "rooms": 0, "wanted": 0, "land": land}
	var area: Array = []
	var pw: float = o["hall_w"]
	for t: PackedVector2Array in land.trails:
		var b := Gen._band(t, pw / 2.0, 600)
		if b.size() >= 3:
			area = Regions.add(area, [Regions.piece(b)])
	_lay(scene, o, "path", area)
	Gen._patch(scene, o, "path", area, 0.0, 1, 0)
	if float(o["soft"]) > 0.0:
		var all := land.box.grow(land.rim + float(o["soft"]) + GroundMix.FADE)
		scene["soft"] = [{"p": Gen._arr(Rooms.rect(all.position, all.end)), "y": 0.0, "w": snappedf(float(o["soft"]) / S, 0.001)}]

	if land.lift > 0.0:
		var y := land.lift - FREEBOARD
		var low := {}
		for k in land.shore.size():
			if land.shore[k] < 1.0 and land.ter.heights[k] < y and land.box.has_point(land.spot(k)):
				low[k] = true
		scene["water"] = Water.outline(land.ter, low).map(func(s): return Water.to_data({"outer": s["outer"], "holes": s["holes"], "y": y, "c": Water.COLOR}))

	var spawn := _spawn(land)
	land.taken[Vector2i((spawn / 2.0).floor())] = [[spawn, 1.5]]
	var trees := _plant(scene, o, rng, land, woods)
	if Gen.stopped:
		return {"scene": scene, "rooms": 0, "wanted": 0, "land": land}
	Gen._clear_lines(scene, 0, land.trails)
	scene["terrain"] = land.ter.to_data()
	if scene["terrain"].is_empty():
		scene.erase("terrain")
	scene["spawn"] = [snappedf(spawn.x, 0.01), snappedf(spawn.y, 0.01), snappedf(land.ter.height_at(spawn.x, spawn.y), 0.01)]
	_sounds(scene, land)
	return {"scene": scene, "rooms": trees, "wanted": 0, "land": land}


# ---------------- Water and clearings ----------------

static func _place_water(o: Dictionary, rng: RandomNumberGenerator, land: Land) -> void:
	var S := Models.SQUARE
	var half := land.box.size.x / 2.0
	for i in o["lakes"]:
		var r: float = minf(o["lake_size"] / S / 2.0 * rng.randf_range(0.75, 1.15), half * 0.8)
		for attempt in 30:
			var room := maxf(half - r - 2.0, 0.0)
			var c := Vector2(rng.randf_range(-room, room), rng.randf_range(-room, room))
			if land.wet.all(func(w): return w["c"].distance_to(c) > w["r"] + r + 3.0):
				land.wet.append({"c": c, "r": r, "wob": rng.randi()})
				break
	var lakes := land.wet.duplicate()
	for i in o["rivers"]:
		var w: float = o["river_w"] / S / 2.0
		# From a spring near one edge into a lake, or a pool by the other edge.
		var ang := rng.randf() * TAU
		var to := Vector2.from_angle(ang + PI) * half * 0.82
		var from := Vector2.from_angle(ang) * half * 0.88
		if i < lakes.size():
			to = lakes[i]["c"]
			from = (Vector2.from_angle((-to).angle() + rng.randf_range(-0.5, 0.5)) if to.length() > 1.0 else Vector2.from_angle(ang)) * half * 0.88
		else:
			land.wet.append({"c": to, "r": w * 2.6, "wob": rng.randi()})
		land.wet.append({"c": from, "r": w * 1.5, "wob": rng.randi()})
		land.wet.append({"line": _winding(rng, from, to), "w": w})


# A winding line, a point every square.
static func _winding(rng: RandomNumberGenerator, from: Vector2, to: Vector2) -> PackedVector2Array:
	var bend := FastNoiseLite.new()
	bend.seed = rng.randi()
	bend.frequency = 1.0 / 34.0
	bend.fractal_octaves = 2
	var long := from.distance_to(to)
	var side: Vector2 = (to - from).normalized().orthogonal()
	var out := PackedVector2Array()
	for k in maxi(int(long), 2) + 1:
		var t := float(k) / maxi(int(long), 2)
		out.append(from.lerp(to, t) + side * bend.get_noise_1d(k) * long * 0.4 * sin(t * PI))
	return out


static func _place_clearings(o: Dictionary, rng: RandomNumberGenerator, land: Land) -> void:
	var half := land.box.size.x / 2.0
	for i in o["clearings"]:
		var r: float = minf(o["clear_size"] / Models.SQUARE / 2.0, half * 0.8)
		for attempt in 60:
			# The first one near the middle.
			var room := maxf(half - r - 2.0, 0.0) * (0.35 + attempt * 0.01 if i == 0 else 1.0)
			var c := Vector2(rng.randf_range(-room, room), rng.randf_range(-room, room))
			if land.clear.any(func(q): return q[0].distance_to(c) < q[1] + r + 2.0):
				continue
			if land.wet.any(func(w): return _off(w, c) < r + 1.5):
				continue
			land.clear.append([c, r])
			break


# About how far p is from a lake or river.
static func _off(w: Dictionary, p: Vector2) -> float:
	if w.has("c"):
		return p.distance_to(w["c"]) - w["r"] * 1.25
	var best := INF
	for q: Vector2 in w["line"]:
		best = minf(best, q.distance_to(p))
	return best - w["w"] * 1.3


# ---------------- Heights ----------------

static func _heights(o: Dictionary, rng: RandomNumberGenerator, land: Land) -> void:
	var S := Models.SQUARE
	var high: float = o["hills"] / S
	var ter := Terrain.new()
	# A narrow river needs finer samples; on very wide land it becomes wider instead (_find_shores).
	var all := land.box.grow(land.rim + 2.0)
	var cell := 0.5 if land.box.size.x <= 80.0 else 1.0
	while o["rivers"] > 0 and cell > 0.25 and o["river_w"] / S < cell * 2.6 and all.get_area() * 4.0 / (cell * cell) < 300000.0:
		cell /= 2.0
	ter.setup(all, cell)
	land.ter = ter
	var bank := maxf(high * 1.6, 4.0)     # squares from the shore to the full height of the hills
	_find_shores(land, bank)
	ter.fill_noise(rng.randi(), 1.0, maxf(o["hill_size"] / S, 1.0))
	var flat: float = o["valleys"] * 0.9
	var level: Array = land.clear.map(func(c): return _hill(ter.heights[land.index(c[0])], flat) * high * smoothstep(0.0, bank, land.to_shore(c[0])))
	for j in ter.used.y:
		if Gen.stopped:
			return
		for i in ter.used.x:
			var k: int = j * ter.w + i
			var p: Vector2 = ter.origin + Vector2(i, j) * ter.cell
			var y: float = _hill(ter.heights[k], flat) * high
			var d := land.shore[k]
			if d < bank:
				y *= smoothstep(0.0, bank, d)
			for c in land.clear.size():
				var far: float = p.distance_to(land.clear[c][0]) - land.clear[c][1]
				if far < 6.0:
					y = lerpf(level[c], y, smoothstep(-1.0, 6.0, far))
			y += land.lift
			if d < 0.0:
				y = land.lift * (1.0 - land.bed[k])
			var out := p.distance_to(p.clamp(land.box.position, land.box.end))
			ter.heights[k] = maxf(y * (1.0 - smoothstep(0.0, land.rim, out)), 0.0)


static func _hill(n: float, flat: float) -> float:
	var v := maxf(n - flat, 0.0) / (1.0 - flat)
	return v * v * (3.0 - 2.0 * v)


# For every sample how far it is to the nearest water's edge, up to `most`, and how deep the water is.
static func _find_shores(land: Land, most: float) -> void:
	var ter: Terrain = land.ter
	land.shore.resize(ter.w * ter.h)
	land.shore.fill(most)
	land.bed.resize(ter.w * ter.h)
	# The narrowest these samples can show in one piece, with a smooth edge.
	var least := ter.cell * 1.3
	var slope := 1.0 + land.lift * 1.5    # squares from the shore to the full depth, where there is room
	for w in land.wet:
		var wob := FastNoiseLite.new()
		wob.seed = w.get("wob", 5)
		wob.frequency = 0.45 / maxf(w.get("r", w.get("w", 1.0) * 5.0), 1.0)
		var spots: PackedVector2Array = w.get("line", PackedVector2Array([w.get("c", Vector2.ZERO)] if w.has("c") else []))
		var r: float = w.get("r", w.get("w", 1.0))
		var reach := maxf(r * 1.5, least) + most
		var far := {}    # sample -> how far from the middle
		for n in maxi(spots.size() - 1, 1):
			if Gen.stopped:
				return
			var s := spots[n]
			var e := spots[mini(n + 1, spots.size() - 1)]
			var a := ((s.min(e) - Vector2(reach, reach) - ter.origin) / ter.cell).ceil().max(Vector2.ZERO)
			var b := ((s.max(e) + Vector2(reach, reach) - ter.origin) / ter.cell).floor().min(Vector2(ter.w - 1, ter.h - 1))
			for j in range(int(a.y), int(b.y) + 1):
				for i in range(int(a.x), int(b.x) + 1):
					var p := ter.origin + Vector2(i, j) * ter.cell
					var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, s, e) if s != e else s)
					var k := j * ter.w + i
					if d < far.get(k, INF):
						far[k] = d
		for k: int in far:
			var half := maxf(r * (1.0 + 0.45 * wob.get_noise_2dv(land.spot(k))), least)
			var d: float = far[k] - half
			land.shore[k] = minf(land.shore[k], d)
			if d < 0.0:  # (the middle always gets all of the depth)
				land.bed[k] = maxf(land.bed[k], smoothstep(0.0, minf(slope, minf(half * 0.75, half - ter.cell * 0.5)), -d))


# ---------------- Paths ----------------

# Ways from edge to edge through the clearings; more of them branch off to the other edges.
static func _make_trails(o: Dictionary, rng: RandomNumberGenerator, land: Land) -> void:
	if o["trails"] == 0:
		return
	var ter: Terrain = land.ter
	var pw: float = o["hall_w"]
	var all := land.box.grow(land.rim * 0.8)
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i(all.position.floor()), Vector2i(all.size.ceil()) + Vector2i.ONE)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ALWAYS
	grid.update()
	var whim := FastNoiseLite.new()
	whim.seed = rng.randi()
	whim.frequency = 1.0 / 9.0
	for z in range(grid.region.position.y, grid.region.end.y):
		if Gen.stopped:
			return
		for x in range(grid.region.position.x, grid.region.end.x):
			var p := Vector2(x, z)
			var v := 1.0 + 2.5 * (whim.get_noise_2dv(p) + 1.0) + land.slope(p) * 12.0
			var d := land.to_shore(p)
			if d < pw / 2.0 + 0.8:
				v += 12.0 if d > -0.5 else 25.0
			grid.set_point_weight_scale(Vector2i(x, z), v)
	# Lakes are gone around (rivers waded).
	for w in land.wet:
		if w.has("c") and w["r"] > o["river_w"] / Models.SQUARE:
			for z in range(int(-w["r"] * 1.4), int(w["r"] * 1.4) + 1):
				for x in range(int(-w["r"] * 1.4), int(w["r"] * 1.4) + 1):
					var c := Vector2i(w["c"]) + Vector2i(x, z)
					if grid.region.has_point(c) and land.to_shore(Vector2(c)) < pw / 2.0 + 0.3 and _off(w, Vector2(c)) < 0.5:
						grid.set_point_weight_scale(c, 400.0)
	var first := rng.randi_range(0, 3)
	var stops: Array = land.clear.map(func(c): return c[0])
	for i in o["trails"]:
		if Gen.stopped:
			return
		var side: int = (first + [0, 1, 3, 2][i % 4]) % 4
		var from: Vector2 = _at_edge(rng, all, side)
		var via: Array = [from]
		if i == 0:
			stops.sort_custom(func(a, b): return a.distance_to(from) < b.distance_to(from))
			via.append_array(stops)
			via.append(_at_edge(rng, all, (side + 2) % 4))
		else:
			# To the nearest point of the ways there are, a bit from its ends.
			var best := Vector2.INF
			for t: PackedVector2Array in land.trails:
				for k in range(t.size() / 5, t.size() * 4 / 5):
					if t[k].distance_to(from) < best.distance_to(from):
						best = t[k]
			via.append(best)
		var raw := PackedVector2Array()
		for k in via.size() - 1:
			var way := grid.get_point_path(_in(grid, via[k]), _in(grid, via[k + 1]))
			raw.append_array(way if raw.is_empty() else way.slice(1))
		if raw.size() < 3:
			continue
		if i > 0:
			raw[raw.size() - 1] = via[-1]
		var line := _smooth(raw)
		_bed(land, line, pw)
		land.trails.append(line)


static func _in(grid: AStarGrid2D, p: Vector2) -> Vector2i:
	return Vector2i(p.round()).clamp(grid.region.position, grid.region.end - Vector2i.ONE)


static func _at_edge(rng: RandomNumberGenerator, r: Rect2, side: int) -> Vector2:
	var t := rng.randf_range(0.3, 0.7)
	return [Vector2(lerpf(r.position.x, r.end.x, t), r.end.y), Vector2(r.position.x, lerpf(r.position.y, r.end.y, t)),
			Vector2(lerpf(r.position.x, r.end.x, t), r.position.y), Vector2(r.end.x, lerpf(r.position.y, r.end.y, t))][side]


# The middle of the squares around each point: no more corners; ends stay.
static func _smooth(raw: PackedVector2Array) -> PackedVector2Array:
	var out := raw
	for turn in 2:
		var next := PackedVector2Array()
		for k in out.size():
			var n := mini(mini(k, out.size() - 1 - k), 3)
			var sum := Vector2.ZERO
			for j in range(k - n, k + n + 1):
				sum += out[j]
			next.append(sum / (2 * n + 1))
		out = next
	return out


# The ground follows the path smoothly and is level across it; through water it is a ford.
static func _bed(land: Land, line: PackedVector2Array, pw: float) -> void:
	var ter: Terrain = land.ter
	var low := maxf(land.lift - FREEBOARD - FORD, 0.0)
	var ys := PackedFloat32Array()
	for k in line.size():
		var sum := 0.0
		var n := 0
		for j in range(maxi(0, k - 4), mini(line.size(), k + 5)):
			sum += maxf(ter.height_at(line[j].x, line[j].y), low if land.box.has_point(line[j]) else 0.0)
			n += 1
		ys.append(sum / n)
	var half := pw / 2.0 + 0.3
	var soft := 2.5
	var near := {}   # sample -> [distance, height]
	for k in line.size() - 1:
		var a := ((line[k].min(line[k + 1]) - Vector2.ONE * (half + soft) - ter.origin) / ter.cell).ceil()
		var b := ((line[k].max(line[k + 1]) + Vector2.ONE * (half + soft) - ter.origin) / ter.cell).floor()
		for j in range(maxi(int(a.y), 0), mini(int(b.y), ter.h - 1) + 1):
			for i in range(maxi(int(a.x), 0), mini(int(b.x), ter.w - 1) + 1):
				var p := ter.origin + Vector2(i, j) * ter.cell
				var q := Geometry2D.get_closest_point_to_segment(p, line[k], line[k + 1])
				var d := q.distance_to(p)
				var at := j * ter.w + i
				if not near.has(at) or d < near[at][0]:
					near[at] = [d, lerpf(ys[k], ys[k + 1], q.distance_to(line[k]) / maxf(line[k].distance_to(line[k + 1]), 0.001))]
	for at in near:
		var far := smoothstep(half, half + soft, near[at][0])
		if near[at][0] < half + soft:
			var old: float = ter.heights[at]
			ter.heights[at] = lerpf(near[at][1], old, far)
			if land.shore[at] < 0.0:  # (the average of a narrow river and its banks would dam it)
				ter.heights[at] = minf(ter.heights[at], maxf(old, low))


# Where players start: on the first path a little way in, else in a clearing, else on dry ground.
static func _spawn(land: Land) -> Vector2:
	if not land.trails.is_empty():
		var inner := land.box.grow(-minf(4.0, land.box.size.x * 0.1))
		for p: Vector2 in land.trails[0]:
			if inner.has_point(p) and land.to_shore(p) > 1.0:
				return p
	if not land.clear.is_empty():
		return land.clear[0][0]
	var best := Vector2.ZERO
	var least := INF
	for x in range(int(land.box.position.x) + 1, int(land.box.end.x)):
		for z in range(int(land.box.position.y) + 1, int(land.box.end.y)):
			var p := Vector2(x, z)
			var bad := p.length() * 0.05 + land.slope(p) + (100.0 if land.to_shore(p) < 1.5 else 0.0)
			if bad < least:
				least = bad
				best = p
	return best


# ---------------- What the ground is made of ----------------

# The squares under trees {Vector2i: how deep in the wood, 0 - 1}: just the share asked for of the dry land.
static func _woods(o: Dictionary, rng: RandomNumberGenerator, land: Land) -> Dictionary:
	var out := {}
	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = Models.SQUARE / maxf(o["wood_size"], 1.0) / 2.0
	noise.fractal_octaves = 3
	var all: Array = []
	var box := land.box.grow(land.rim * 0.4)
	for z in range(floori(box.position.y), ceili(box.end.y)):
		if Gen.stopped:
			return out
		for x in range(floori(box.position.x), ceili(box.end.x)):
			var p := Vector2(x + 0.5, z + 0.5)
			if land.to_shore(p) < 1.2 or land.clear.any(func(c): return c[0].distance_to(p) < c[1]):
				continue
			var beyond := p.distance_to(p.clamp(land.box.position, land.box.end))
			all.append([noise.get_noise_2dv(p) - beyond / maxf(land.rim, 1.0) * 0.8, Vector2i(x, z)])
	all.sort_custom(func(a, b): return a[0] > b[0])
	var n := roundi(all.size() * float(o["forest"]))
	for i in n:
		out[all[i][1]] = 1.0 - float(i) / n
	return out


# Lays the texture of a setting wherever `where` says so (asked for every square; "" = nothing).
static func _cover(scene: Dictionary, o: Dictionary, land: Land, key: String, num: int, where: Callable) -> void:
	if Gen._main(o, key) == "":
		return
	var box := land.box.grow(land.rim)
	var step := 0.5 if key == "shore" and land.ter.cell < 1.0 else 1.0
	var nx := ceili(box.size.x / step)
	var nz := ceili(box.size.y / step)
	var at := box.position.floor()
	var label := PackedInt32Array()
	label.resize(nx * nz)
	for z in nz:
		if Gen.stopped:
			return
		for x in nx:
			if where.call(at + Vector2(x + 0.5, z + 0.5) * step):
				label[z * nx + x] = 1
	var area := Regions._pieces(GroundMix._rings(label, nx, nz, 1, at, step, hash([o["seed"], key])))
	area = area.filter(func(s): return Rooms.area(s["outer"]) > 3.0)
	var laid := Gen._less_bare(o, key, area, num)
	_lay(scene, o, key, laid)
	Gen._patch(scene, o, key, laid, 0.0, 1, num, false, area)


static func _lay(scene: Dictionary, o: Dictionary, key: String, area: Array) -> void:
	for s in area:
		if Rooms.area(s["outer"]) < 0.01:
			continue
		var g := {"p": Gen._arr(s["outer"]), "f": Gen._index(scene, Gen._main(o, key)), "y": 0.0, "u": 1}
		var holes: Array = s["holes"].filter(func(h): return Rooms.area(h) > 0.5)
		if not holes.is_empty():
			g["h"] = holes.map(func(q): return Gen._arr(q))
		scene["grounds"].append(g)


# ---------------- What stands about ----------------

# Trees, what grows under them, rocks in groups, plants at the water, and things here and there in
# the open. Returns how many trees.
static func _plant(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, land: Land, woods: Dictionary) -> int:
	var th := AR.theme(o["theme"])
	var pw: float = o["hall_w"]
	var squares := land.box.get_area()
	var full: float = o["clutter"]
	var put := func(slot: String, p: Vector2, room: float, grow := 1.0) -> bool:
		if land.to_trail(p) < pw / 2.0 + room or land.clear.any(func(c): return c[0].distance_to(p) < c[1]):
			return false
		var kind := AR.pick(Gen._for_ground(scene, th[slot], p, 0.0), rng)
		if kind == "" or not land.take(p, room):
			return false
		var size := AR.span(th, slot + "_size")
		scene["props"].append([kind, snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(rng.randf() * TAU, 0.01),
			snappedf(rng.randf_range(size.x, size.y) * grow, 0.05), -1, 0, rng.randi_range(0, 99999)])
		return true
	# Trees: about as far apart as asked, thinner at the edge of a wood.
	var trees := 0
	var gap: float = maxf(o["trees"] / Models.SQUARE, 0.4)
	var box := land.box.grow(land.rim * 0.4)
	for z in ceili(box.size.y / gap):
		if Gen.stopped:
			return trees
		for x in ceili(box.size.x / gap):
			var p := box.position + Vector2(x + rng.randf_range(0.1, 0.9), z + rng.randf_range(0.1, 0.9)) * gap
			var deep = woods.get(Vector2i(p.floor()))
			if deep == null or rng.randf() > 0.55 + deep:
				continue
			if put.call("woods", p, minf(0.45, gap * 0.35)):
				trees += 1
	var in_woods := woods.keys()
	for k in int(in_woods.size() * full * AR.num(th, "undergrowth_density")):
		if Gen.stopped:
			return trees
		var c: Vector2i = in_woods[rng.randi_range(0, in_woods.size() - 1)]
		put.call("undergrowth", Vector2(c) + Vector2(rng.randf(), rng.randf()), 0.3)
	# Rocks lie in groups, a large one with smaller ones around it, most of them on slopes.
	var groups := int(squares * float(o["rocks"]) * AR.num(th, "rocks_density"))
	for k in groups:
		if Gen.stopped:
			return trees
		var c := Vector2.ZERO
		for attempt in 6:
			c = land.box.position + Vector2(rng.randf(), rng.randf()) * land.box.size
			if land.slope(c) > 0.3:
				break
		var big := rng.randf_range(1.0, 1.7)
		put.call("rocks", c, 0.7 * big, big)
		for i in rng.randi_range(1, 4):
			put.call("rocks", c + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(1.0, 2.6) * big, 0.4, rng.randf_range(0.4, 0.8))
	# Along the water.
	if land.lift > 0.0:
		var edge: Array = []
		for k in land.shore.size():
			if absf(land.shore[k] - 0.3) < 0.6 and land.box.has_point(land.spot(k)):
				edge.append(land.spot(k))
		if not edge.is_empty():
			for k in int(edge.size() * land.ter.cell * land.ter.cell * full * AR.num(th, "shore_density")):
				if Gen.stopped:
					return trees
				put.call("shore", edge[rng.randi_range(0, edge.size() - 1)] + Vector2(rng.randf() - 0.5, rng.randf() - 0.5) * 0.6, 0.25)
	# The open land.
	for k in int(squares * full * AR.num(th, "outside_density") * 4.0):
		if Gen.stopped:
			return trees
		var p := land.box.position + Vector2(rng.randf(), rng.randf()) * land.box.size
		if not woods.has(Vector2i(p.floor())) and land.to_shore(p) > 0.8:
			put.call("outside", p, 0.4)
	return trees


# Running water is heard.
static func _sounds(scene: Dictionary, land: Land) -> void:
	var out: Array = []
	for w in land.wet:
		if w.has("line"):
			var line: PackedVector2Array = w["line"]
			for k in range(6, line.size(), 18):
				out.append({"x": snappedf(line[k].x, 0.01), "z": snappedf(line[k].y, 0.01), "y": snappedf(land.lift, 0.01), "s": "water", "r": 9.0, "v": 0.35})
	if not out.is_empty():
		scene["sounds"] = out
