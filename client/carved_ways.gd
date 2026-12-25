extends RefCounted
# Where one can walk in carved caves (carved.gd), for creatures' ways (pathfind.gd): the floors
# as outlines. Passages can lie above each other, so the floors are parted into sheets that have
# one height at every spot; each is a level of its own on the map (SHEETS + its number), joined
# by links where one walks from one to the next, and at the openings to what is outside.
# Worked out anew when the rock changed, a few milliseconds per frame.

const Areas := preload("res://areas.gd")
const CELL := 0.5
const ASIDE := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const SPREAD := 1.0             # squares between two links along one border

var rock                        # carved.gd
var sheets: Array = []          # [{Vector2i: height of the floor}, ...]
var outlines: Array = []        # per sheet: its loops, the outer ones turning the other way than the holes
var links: Array = []           # [[Vector3, sheet or -1 (outside), Vector3, sheet or -1], ...]
var _of := {}                   # Vector2i -> [[height, sheet], ...]
var _blocked := {}              # height of a level -> outlines of the crust there
var _rev := -1
var _t := 0


func _init(r) -> void:
	rock = r


func _breathe(tree: SceneTree) -> void:
	if Time.get_ticks_usec() - _t > 6000:
		await tree.process_frame
		_t = Time.get_ticks_usec()


func update(tree: SceneTree) -> void:
	while _rev != rock.rev:
		_rev = rock.rev
		_t = Time.get_ticks_usec()
		await _work(tree)


func _work(tree: SceneTree) -> void:
	sheets = []
	outlines = []
	links = []
	_of = {}
	_blocked = {}
	var spots := {}  # Vector2i -> [[height, room to the rock], ...]
	for c: Vector2i in rock._span.keys():
		for z in 16:
			for x in 16:
				var at := Vector2i(c.x * 16 + x, c.y * 16 + z)
				var col: PackedFloat32Array = rock._col(at.x, at.y)
				for i in range(0, col.size(), 2):
					var free := _free(at, col[i])
					if free > 0.0:
						spots.get_or_add(at, []).append([col[i], free])
			await _breathe(tree)
	var borders := {}  # "a b" -> [[spot in a, spot in b], ...]
	for at0: Vector2i in spots:
		for s0 in spots[at0]:
			if s0.size() > 2:
				continue
			var me := sheets.size()
			var mine := {at0: s0[0]}
			sheets.append(mine)
			s0.append(me)
			var todo: Array = [[at0, s0]]
			var i := 0
			while i < todo.size():
				var at: Vector2i = todo[i][0]
				var s: Array = todo[i][1]
				i += 1
				for d in ASIDE:
					for n in spots.get(at + d, []):
						if absf(n[0] - s[0]) > rock.KNEE:
							continue
						if n.size() == 2 and not mine.has(at + d) and _fits(mine, at + d, n[0]):
							mine[at + d] = n[0]
							n.append(me)
							todo.append([at + d, n])
						elif n.size() > 2 and n[2] != me:  # (both ways: whoever comes second finds the first)
							borders.get_or_add("%d %d" % [mini(n[2], me), maxi(n[2], me)], []).append([at, s, at + d, n])
				if i % 50 == 0:
					await _breathe(tree)
	for at in spots:
		_of[at] = spots[at].map(func(s): return [s[0], s[2]])
	for m in sheets:
		outlines.append(await _outline(tree, m))
	for k in borders:
		var had: Array = []
		for b in borders[k]:
			var p := Vector2(b[0]) * CELL
			if had.any(func(q): return q.distance_to(p) < SPREAD):
				continue
			had.append(p)
			# (a step further in on each side: the edges are cut off by a body's width)
			links.append([_inner(b[0], b[0] - b[2], b[1]), b[1][2], _inner(b[2], b[2] - b[0], b[3]), b[3][2]])
	_find_mouths()


# Beside a floor of another height it would be one outline with it.
func _fits(mine: Dictionary, at: Vector2i, y: float) -> bool:
	for x in range(-1, 2):
		for z in range(-1, 2):
			var q := at + Vector2i(x, z)
			if mine.has(q) and absf(mine[q] - y) > rock.KNEE:
				return false
	return true


func _inner(at: Vector2i, d: Vector2i, s: Array) -> Vector3:
	var m: Dictionary = sheets[s[2]]
	var q := at + d if m.has(at + d) else at
	return Vector3(q.x * CELL, m[q], q.y * CELL)


# Room round a body on that floor; at an opening nothing is in its way.
func _free(at: Vector2i, y: float) -> float:
	var best := 1.0
	for h in rock.FEET:
		var p := Vector3(at.x * CELL, y + h, at.y * CELL)
		var v: float = rock.at(p)
		if v < best and not rock._is_open(p):
			best = v
	return best - 0.06  # (the field is a little steeper than true distance in places)


# One goes in and out where the crust is open: from the cave's floor to a free spot beyond it.
func _find_mouths() -> void:
	var view = rock.view
	for o in rock.open:
		var c := Vector2(o[0].x, o[0].z)
		var n := ceili(o[1] / CELL)
		var mid := Vector2i((c / CELL).round())
		var had: Array = []
		for x in range(-n, n + 1):
			for z in range(-n, n + 1):
				var at := mid + Vector2i(x, z)
				for s in _of.get(at, []):
					var p := Vector3(at.x * CELL, s[0], at.y * CELL)
					if p.distance_to(o[0]) > o[1] or had.any(func(q): return q.distance_to(p) < SPREAD):
						continue
					for i in 16:
						var q2: Vector2 = Vector2(p.x, p.z) + Vector2.from_angle(TAU * i / 16.0) * 1.0
						if rock.near(q2, p.y, 1.0) > -INF:
							continue
						var g: float = view.ground_at(q2, p.y)
						var q := Vector3(q2.x, g, q2.y)
						if absf(g - p.y) < view.STEP_UP and view.has_floor(q2, g) and view._wall_gap(q, 0.25) >= 0.0 \
								and not view.room_wall_between(Vector2(p.x, p.z), q2, g):
							links.append([p, s[1], q, -1])
							had.append(p)
							break


# ---------------- Asked by pathfind.gd ----------------

# The sheet a body at p with its feet at y stands on, or -1.
func sheet_at(p: Vector2, y: float) -> int:
	if _of.is_empty():
		return -1
	var a := Vector2i((p / CELL).floor())
	var best := -1
	var best_d := INF
	for x in range(-1, 3):
		for z in range(-1, 3):
			var at := a + Vector2i(x, z)
			for s in _of.get(at, []):
				var d := absf(s[0] - y)
				if d < 1.0:
					d += (Vector2(at) * CELL).distance_to(p)
					if d < best_d:
						best_d = d
						best = s[1]
	if best >= 0 and rock.floor_at(p, y) == -INF:
		return -1  # beside it, outside
	return best


func floor_of(i: int, p: Vector2) -> float:
	var m: Dictionary = sheets[i]
	var a := Vector2i((p / CELL).floor())
	var best := INF
	var y := 0.0
	for r in [1, 3]:
		for x in range(1 - r, r + 1):
			for z in range(1 - r, r + 1):
				var at := a + Vector2i(x, z)
				if m.has(at):
					var d := (Vector2(at) * CELL).distance_squared_to(p)
					if d < best:
						best = d
						y = m[at]
		if best < INF:
			break
	var got: float = rock.near(p, y, 0.8)
	return got if got > -INF else y


# What is in the way of those outside on a level at height y: the crust and all it holds.
func blocked(y: float) -> Array:
	var key := snappedf(y, 0.01)
	if _blocked.has(key):
		return _blocked[key]
	var vals := {}
	if y + 1.0 > rock._box.position.y and y < rock._box.end.y:
		for c: Vector2i in rock._span:
			for z in 16:
				for x in 16:
					var at := Vector2i(c.x * 16 + x, c.y * 16 + z)
					var v := -1.0
					for h in rock.FEET:
						var p := Vector3(at.x * CELL, y + h, at.y * CELL)
						v = maxf(v, rock.at(p))
						if rock._is_open(p):
							v = -INF
							break
					if v > rock.CRUST:
						vals[at] = minf(v - rock.CRUST, 0.5)
	_blocked[key] = _loops(vals, {}).map(func(l): return Areas.simplify(l, 0.03))
	return _blocked[key]


# ---------------- Outlines ----------------

func _outline(tree: SceneTree, m: Dictionary) -> Array:
	var vals := {}
	var i := 0
	for at in m:
		vals[at] = maxf(_free(at, m[at]), 0.001)
		i += 1
		if i % 100 == 0:
			await _breathe(tree)
	# Outside: how deep in the rock it is there, at the height of the floor beside it.
	var out := {}
	for at in m:
		for x in range(-1, 2):
			for z in range(-1, 2):
				var q: Vector2i = at + Vector2i(x, z)
				if not vals.has(q):
					var v := _free(q, m[at])  # (open there: another sheet, or a ledge to stay off)
					if v < 0.0:
						v = minf(v, -0.02)
					else:
						v = -0.4 if _of.get(q, []).any(func(s): return absf(s[0] - m[at]) <= rock.KNEE) else -20.0
					out[q] = minf(out.get(q, INF), v)
	return _loops(vals, out).map(func(l): return Areas.simplify(l, 0.03))


# The lines round the spots in `vals` (all above 0), by how far below 0 those beside them are.
static func _loops(vals: Dictionary, beside: Dictionary) -> Array:
	const ROUND := [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1)]
	var next := {}   # crossing of a grid line -> the next one
	var where := {}  # crossing -> its place
	var cells := {}
	for at: Vector2i in vals:
		for r in ROUND:
			cells[at - r] = true
	for c: Vector2i in cells:
		var out: Array = []
		var into: Array = []
		for k in 4:
			var a: Vector2i = c + ROUND[k]
			var b: Vector2i = c + ROUND[(k + 1) % 4]
			if vals.has(a) == vals.has(b):
				continue
			var low := Vector2i(mini(a.x, b.x), mini(a.y, b.y))
			var key := Vector3i(low.x, low.y, int(a.x == b.x))
			if vals.has(a):
				var v: float = vals[a]
				where[key] = Vector2(a).lerp(Vector2(b), clampf(v / (v - beside.get(b, -v)), 0.02, 0.98)) * CELL
				out.append([k, key])
			else:
				into.append([k, key])
		for o in out:
			var best: Array = into[0]
			for i in into:
				if posmod(i[0] - o[0], 4) < posmod(best[0] - o[0], 4):
					best = i
			next[o[1]] = best[1]
	var loops: Array = []
	while not next.is_empty():
		var at = next.keys()[0]
		var loop := PackedVector2Array()
		while next.has(at):
			loop.append(where[at])
			var to = next[at]
			next.erase(at)
			at = to
		if loop.size() >= 3:
			loops.append(loop)
	return loops


static func is_hole(loop: PackedVector2Array) -> bool:
	var sum := 0.0
	for i in loop.size():
		sum += loop[i].cross(loop[(i + 1) % loop.size()])
	return sum < 0.0
