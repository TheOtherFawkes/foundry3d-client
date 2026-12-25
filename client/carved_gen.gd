extends RefCounted
# Generated caves carved out of rock (carved.gd): takes the layout that dungeon_gen.gd made
# (_gen_cave: chambers, tunnels, slopes) and hollows it out with domed ceilings, uneven floors
# and walls. The walls only ever give way outwards, so what was wide enough to walk stays so.

const Carved := preload("res://carved.gd")
const Rooms := preload("res://rooms.gd")
const Props := preload("res://props.gd")
const Bumpy := preload("res://bumpy.gd")
const Areas := preload("res://areas.gd")
const N := Carved.N
const CELL := Carved.CELL
const REACH := 2.5              # squares beside an edge in which distances are worked out exactly
const CRUST := 0.45             # squares of rock at least between a ceiling and the level above
const HEAD := 1.5               # squares free over the way
const SLOPE_HEAD := 2.2         # ... over a slope


# Rooms and slopes of `scene` become its "rock". rough: squares.
static func carve(scene: Dictionary, rough: float, seed: int, wall: int, floors: int) -> void:
	var rock := Carved.new()
	var levels := {}  # height -> its rooms
	for r in scene["rooms"]:
		if r["cut"] == 0:
			levels.get_or_add(float(r["y"]), []).append(r)
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_octaves = 2
	noise.frequency = 0.12
	var cols := {}    # Vector2i -> [[level, how far inside, floor, ceiling], ...]
	var tops := {}    # height -> its highest ceiling
	var slopes: Array = scene["ramps"].map(func(s): return [Vector2(s["a"][0], s["a"][1]), Vector2(s["b"][0], s["b"][1]), float(s["w"]) / 2.0, float(s["y0"]) + 0.15, float(s["y1"]) + 0.15])
	for y in levels:
		tops[y] = 0.0
		for r in levels[y]:
			tops[y] = maxf(tops[y], float(r["h"]))
		_columns(levels[y], y, slopes, rough, noise, cols)
	var want := {}
	for c: Vector2i in cols:
		for l in cols[c]:
			for j in range(Carved._blk(floori(l[0] / CELL) - 3), Carved._blk(ceili((l[0] + tops[l[0]]) / CELL) + 3) + 1):
				want[Vector3i(Carved._blk(c.x), j, Carved._blk(c.y))] = true
	var keys: Array = want.keys()
	var made: Array = []
	made.resize(keys.size())
	var work := func(i: int) -> void: made[i] = _block(keys[i], cols, slopes, rough, noise)
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, keys.size(), -1, true))
	for i in keys.size():
		if (made[i] as PackedByteArray).count(0) < N * N * N:
			rock.blocks[keys[i]] = made[i]
	rock._forget_shape()
	_settle(scene, rock)
	var data := rock.to_data(func(_look): return -1)
	rock.free()
	data["w"] = wall
	data["f"] = floors
	scene["rock"] = data
	scene["rooms"] = []
	scene["ramps"] = []
	scene["grounds"] = []


# How far inside the chambers and tunnels of one level every spot is, its floor and its ceiling.
static func _columns(rooms: Array, y: float, slopes: Array, rough: float, noise: FastNoiseLite, cols: Dictionary) -> void:
	var high := {}  # the tall chamber round a slope up
	for r in rooms:
		if r["roof"] == 0 or r["h"] > rooms[-1]["h"]:
			high = r
	var h: float = rooms[-1]["h"]
	var tall := PackedVector2Array(high["p"].map(func(q): return Vector2(q[0], q[1]))) if not high.is_empty() else PackedVector2Array()
	for sh in Rooms.merge(rooms.map(func(r): return {"pts": PackedVector2Array(r["p"].map(func(q): return Vector2(q[0], q[1])))})):
		var near := {}  # spot -> distance to the nearest edge
		for loop: PackedVector2Array in [sh["outer"]] + sh["holes"]:
			for i in loop.size():
				var a := loop[i]
				var b := loop[(i + 1) % loop.size()]
				var box := Rect2(a, Vector2.ZERO).expand(b).grow(REACH)
				for x in range(ceili(box.position.x / CELL), floori(box.end.x / CELL) + 1):
					for z in range(ceili(box.position.y / CELL), floori(box.end.y / CELL) + 1):
						var p := Vector2(x, z) * CELL
						var d := p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))
						var c := Vector2i(x, z)
						if d < REACH and d < near.get(c, INF):
							near[c] = d
		var all: Rect2 = Areas.bbox(sh["outer"]).grow(REACH)
		for x in range(ceili(all.position.x / CELL), floori(all.end.x / CELL) + 1):
			for z in range(ceili(all.position.y / CELL), floori(all.end.y / CELL) + 1):
				var c := Vector2i(x, z)
				var p := Vector2(x, z) * CELL
				var d: float = near.get(c, REACH)
				if not Rooms.inside([sh], p + Vector2(0.0013, 0.0017)):
					d = -d
				if d < -1.0 - rough * 0.5:
					continue
				var up := h * (0.86 + 0.14 * clampf(noise.get_noise_2d(p.x + 500.0, p.y) * 2.0, -1.0, 1.0))
				if not tall.is_empty() and Geometry2D.is_point_in_polygon(p, tall):
					up = maxf(up, float(high["h"]) - CRUST)
				var low := 0.12 + clampf(noise.get_noise_2d(p.x, p.y - 300.0) + 0.5, 0.0, 1.0) * rough * 0.5
				for s in slopes:  # level round their feet and tops, so that one walks on and off
					var off := p.distance_to(Geometry2D.get_closest_point_to_segment(p, s[0], s[1]))
					low = lerpf(0.15, low, smoothstep(2.0, 4.0, off))
				cols.get_or_add(c, []).append([y, d, y + low, y + maxf(up, minf(h, low + HEAD))])


# (On any thread.)
static func _block(b: Vector3i, cols: Dictionary, slopes: Array, rough: float, noise: FastNoiseLite) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(N * N * N)
	for z in N:
		for x in N:
			var c := Vector2i(b.x * N + x, b.z * N + z)
			var here: Array = cols.get(c, [])
			var p := Vector2(c) * CELL
			var ways: Array = []  # [height of the slope here, how far inside its passage]
			for s in slopes:
				var to: Vector2 = s[1] - s[0]
				var t: float = (p - s[0]).dot(to) / to.length_squared()
				var aside: float = absf((p - s[0]).cross(to.normalized()))
				if t > -0.1 and t < 1.0 and aside < s[2] + 1.5:
					ways.append([lerpf(s[3], s[4], maxf(t, 0.0)) - maxf(aside - s[2], 0.0) * 6.0, s[2] + 0.25 - aside, s[3]])
			if here.is_empty() and ways.is_empty():
				continue
			for y in N:
				var q := Vector3(p.x, (b.y * N + y) * CELL, p.y)
				var v := -1.0
				for l in here:
					if q.y < l[2] - 1.0 or q.y > l[3] + 1.0:
						continue
					# A round corner between wall and ceiling.
					var big := minf((l[3] - l[2]) * 0.5, 1.5)
					var side: float = l[1] + (noise.get_noise_3dv(q * 2.0) * 0.5 + 0.5) * rough * 0.6
					var i := maxf(big - side, 0.0)
					var k := maxf(q.y - (l[3] - big), 0.0)
					var d := big - sqrt(i * i + k * k) if i > 0.0 or k > 0.0 else 1.0
					v = maxf(v, minf(d, q.y - l[2]))
				for s in ways:
					if q.y < s[2] - 0.1:
						continue
					v = minf(v, maxf(q.y - s[0], -1.0))  # the slope itself is rock
					v = maxf(v, minf(minf(s[1], (q.y - s[0]) * 0.9), s[0] + SLOPE_HEAD - q.y))
				v = minf(v, q.y - Carved.LOWEST)
				out[x + y * 16 + z * 256] = clampi(roundi(v * 127.0 + Carved.ZERO + 0.5), 0, 255)
	return out


# What stands on the level floors comes to lie on the uneven ones, what hangs reaches the new
# ceiling. Where there is no room for it any more it is left out.
static func _settle(scene: Dictionary, rock: Carved) -> void:
	var keep: Array = []
	for o in scene["props"]:
		var p := Vector2(o[1], o[2])
		var hangs := Props.mount(o[0]) == "top"
		var column: bool = o[0] == "column_gen"
		var y: float = maxf(float(o[8]), 0.0) if o.size() > 8 else 0.0
		var on: float = rock.near(p, y + 0.2, 0.8)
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
				if column:
					o[17] = snappedf((top - on + 0.3) / tall, 0.001)
				else:
					o[17] = snappedf(minf(v, maxf(top - on - HEAD, 0.25) / tall), 0.01)
			if hangs:
				o[8] = 0.0
				o[11] = snappedf(top + 0.05, 0.01)
		if not hangs and y > 0.0:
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
