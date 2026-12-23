extends RefCounted
# Floor areas on the ground plane (x, z): pure 2D maths used by scene_view.gd,
# the builder and the generators.
#
#   * fill(): the area a click is in, closed in by walls (flood fill on a fine
#     grid), turned into polygons. Used by the "Fill" floor tool and by the
#     Paint tool's room scope.
#   * empty_cells(): the squares of a dragged box that hold no floor yet
#     ("Fill empty ground").
#   * trace(): grid cells -> outline polygons {outer, holes}.
#   * partition(): splits floor triangles between stacked layers (later layers
#     win), so one merged room can show several floor textures.
#
# Shapes use the same convention as rooms.gd: {outer: counter-clockwise points,
# holes: [clockwise or any-way points]}.

const MAX_CELLS := 40000


# ---------------- Masks ----------------

# Cells (Vector2i, cell size g, cell i covers i*g..(i+1)*g) whose centre is
# inside any of the shapes, as a Dictionary set, within the cell box `box`
# (Rect2i of cells). Even-odd scanline per shape (outer + holes).
static func shape_mask(shapes: Array, g: float, box: Rect2i) -> Dictionary:
	var out := {}
	for s in shapes:
		var bb := _bbox(s["outer"])
		var j0 := maxi(box.position.y, floori(bb.position.y / g) - 1)
		var j1 := mini(box.end.y, ceili(bb.end.y / g) + 1)
		for j in range(j0, j1):
			for r in _row(s, j, g):
				for i in range(maxi(box.position.x, r[0]), mini(box.end.x - 1, r[1]) + 1):
					out[Vector2i(i, j)] = true
	return out


# The cells of row j whose centre is inside a shape: [[first, last], ...].
static func _row(s: Dictionary, j: int, g: float) -> Array:
	var zc := (j + 0.5) * g
	var xs: Array = []
	for ring in [s["outer"]] + s.get("holes", []):
		var n: int = ring.size()
		for k in n:
			var a: Vector2 = ring[k]
			var b: Vector2 = ring[(k + 1) % n]
			if (a.y <= zc) != (b.y <= zc):
				xs.append(a.x + (zc - a.y) / (b.y - a.y) * (b.x - a.x))
	xs.sort()
	var out: Array = []
	for k in range(0, xs.size() - 1, 2):
		var r := [ceili(xs[k] / g - 0.5), floori(xs[k + 1] / g - 0.5)]
		if r[1] >= r[0]:
			out.append(r)
	return out


# ---------------- Flood fill ----------------

# Which way is barred between neighbouring cells by walls ([[a, b], ...]), worked out row by
# row as they are asked for. One serves every flood until the walls change.
class Walls:
	var list: Array
	var g: float
	var _near := {}            # row of whole squares -> [index in list, ...]
	var _across := {}          # row -> [i, ...] sorted: barred between cell i and i + 1
	var _down := {}            # row j -> [i, ...] sorted: barred between rows j and j + 1

	func _init(barriers: Array, cell: float) -> void:
		list = barriers
		g = cell
		for k in list.size():
			var y0: float = list[k][0].y
			var y1: float = list[k][1].y
			for z in range(floori(minf(y0, y1) - 0.01), floori(maxf(y0, y1) + 0.01) + 1):
				(_near.get_or_add(z, []) as Array).append(k)

	func across(j: int) -> Array:
		if not _across.has(j):
			var y := (j + 0.5) * g
			_across[j] = _barred(_near.get(floori(y), []), y, y, func(i): return [Vector2((i + 0.5) * g, y), Vector2((i + 1.5) * g, y)])
		return _across[j]

	func down(j: int) -> Array:
		if not _down.has(j):
			var y0 := (j + 0.5) * g
			var y1 := (j + 1.5) * g
			var near: Array = _near.get(floori(y0), [])
			if floori(y1) != floori(y0):
				near = near + _near.get(floori(y1), []).filter(func(k): return not k in near)
			_down[j] = _barred(near, y0, y1, func(i): return [Vector2((i + 0.5) * g, y0), Vector2((i + 0.5) * g, y1)])
		return _down[j]

	# The steps (i -> its two ends) that one of these walls crosses between heights y0 and y1.
	func _barred(near: Array, y0: float, y1: float, step: Callable) -> Array:
		var found := {}
		for k in near:
			var a: Vector2 = list[k][0]
			var b: Vector2 = list[k][1]
			if minf(a.y, b.y) > y1 + 0.001 or maxf(a.y, b.y) < y0 - 0.001:
				continue
			# Where it runs between those heights.
			var x0 := minf(a.x, b.x)
			var x1 := maxf(a.x, b.x)
			if absf(b.y - a.y) > 0.01:
				var u := a.x + (y0 - a.y) / (b.y - a.y) * (b.x - a.x)
				var v := a.x + (y1 - a.y) / (b.y - a.y) * (b.x - a.x)
				x0 = maxf(x0, minf(u, v))
				x1 = minf(x1, maxf(u, v))
			for i in range(floori((x0 - 0.001) / g - 0.5) - (0 if y0 == y1 else 1), floori((x1 + 0.001) / g - 0.5) + 2):
				if not found.has(i):
					var s: Array = step.call(i)
					if Geometry2D.segment_intersects_segment(s[0], s[1], a, b) != null:
						found[i] = true
		var out := found.keys()
		out.sort()
		return out


# The cells reachable from p without crossing a wall. floors: if there are any, only cells on
# these shapes, within `box` (a Rect2i of cells). Returns {cells: Dictionary,
# rows: [[row, first, last], ...], box: Rect2i, open: true if it isn't closed in (then no cells)}.
static func flood(p: Vector2, walls: Walls, floors := [], box := Rect2i(), limit := MAX_CELLS) -> Dictionary:
	var g := walls.g
	var start := Vector2i(floori(p.x / g), floori(p.y / g))
	var out := {"cells": {}, "rows": [], "box": Rect2i(), "open": false}
	var free := {}                 # row -> the stretches of cells one can walk along: [first, last]
	var first := _stretch(_stretches(start.y, walls, floors, box, free), start.x)
	if first < 0:
		return out
	var had := {Vector2i(start.y, first): true}
	var todo: Array = [Vector2i(start.y, first)]
	var count := 0
	while not todo.is_empty():
		var at: Vector2i = todo.pop_back()
		var s: Array = free[at.x][at.y]
		count += s[1] - s[0] + 1
		if count >= limit:
			return {"cells": {}, "rows": [], "box": Rect2i(), "open": true}
		out["rows"].append([at.x, s[0], s[1]])
		for d in [-1, 1]:
			var there: Array = _stretches(at.x + d, walls, floors, box, free)
			var barred: Array = walls.down(at.x + mini(d, 0))
			for k in range(maxi(_stretch(there, s[0], true), 0), there.size()):
				if there[k][0] > s[1]:
					break
				var next := Vector2i(at.x + d, k)
				if had.has(next):
					continue
				var lo := maxi(s[0], there[k][0])
				var hi := mini(s[1], there[k][1])
				if hi >= lo and barred.bsearch(hi, false) - barred.bsearch(lo) < hi - lo + 1:
					had[next] = true
					todo.append(next)
	var cells: Dictionary = out["cells"]
	for r in out["rows"]:
		for i in range(r[1], r[2] + 1):
			cells[Vector2i(i, r[0])] = true
		var here := Rect2i(r[1], r[0], r[2] - r[1] + 1, 1)
		out["box"] = here if not out["box"].has_area() else out["box"].merge(here)
	return out


# The free stretches of row j, from left to right.
static func _stretches(j: int, walls: Walls, floors: Array, box: Rect2i, free: Dictionary) -> Array:
	if free.has(j):
		return free[j]
	var on: Array = [[-(1 << 30), 1 << 30]]
	if not floors.is_empty():
		on = []
		if j >= box.position.y and j < box.end.y:
			for s in floors:
				on.append_array(_row(s, j, walls.g))
			on = on.map(func(r): return [maxi(r[0], box.position.x), mini(r[1], box.end.x - 1)]).filter(func(r): return r[1] >= r[0])
			on.sort()
			var joined: Array = []
			for r in on:
				if not joined.is_empty() and r[0] <= joined[-1][1] + 1:
					joined[-1][1] = maxi(joined[-1][1], r[1])
				else:
					joined.append(r)
			on = joined
	var out: Array = []
	var barred := walls.across(j)
	for r in on:
		var from: int = r[0]
		for k in range(barred.bsearch(from), barred.size()):
			if barred[k] >= r[1]:
				break
			out.append([from, barred[k]])
			from = barred[k] + 1
		out.append([from, r[1]])
	free[j] = out
	return out


# The one that holds cell i, or -1. after: else the next one (or how many there are).
static func _stretch(list: Array, i: int, after := false) -> int:
	var lo := 0
	var hi := list.size()
	while lo < hi:
		var mid := (lo + hi) / 2
		if list[mid][1] < i:
			lo = mid + 1
		else:
			hi = mid
	return lo if after or (lo < list.size() and list[lo][0] <= i) else -1


# ---------------- Cells -> polygons ----------------

# Outline polygons of a set of cells: [{outer, holes}]. Points on straight runs
# are dropped. Diagonal-touching cells stay separate pieces.
static func trace(cells: Dictionary, g: float) -> Array:
	# Directed edges with the filled cell on the left (counter-clockwise round
	# each cell as Godot's polygon tools see it).
	var from := {}  # Vector2i corner -> [Vector2i corner, ...]
	for c in cells:
		var x: int = c.x
		var z: int = c.y
		if not cells.has(Vector2i(x, z - 1)):
			_edge(from, Vector2i(x, z), Vector2i(x + 1, z))
		if not cells.has(Vector2i(x + 1, z)):
			_edge(from, Vector2i(x + 1, z), Vector2i(x + 1, z + 1))
		if not cells.has(Vector2i(x, z + 1)):
			_edge(from, Vector2i(x + 1, z + 1), Vector2i(x, z + 1))
		if not cells.has(Vector2i(x - 1, z)):
			_edge(from, Vector2i(x, z + 1), Vector2i(x, z))
	var loops: Array = []
	while not from.is_empty():
		var start: Vector2i = from.keys()[0]
		if (from[start] as Array).size() > 1:
			for k in from:
				if (from[k] as Array).size() == 1:
					start = k  # not a corner two pieces share
					break
		var loop: Array = [start]
		var cur := start
		var prev_dir := Vector2i.ZERO
		var guard := 0
		while guard < 1000000:
			guard += 1
			var outs: Array = from.get(cur, [])
			if outs.is_empty():
				break
			var pick := 0
			if outs.size() > 1 and prev_dir != Vector2i.ZERO:
				# Two ways on (cells touching at a corner): turn so the piece stays apart.
				for k in outs.size():
					var d: Vector2i = outs[k] - cur
					if prev_dir.x * d.y - prev_dir.y * d.x > 0:  # keep turning round the same cell
						pick = k
			var nxt: Vector2i = outs[pick]
			outs.remove_at(pick)
			if outs.is_empty():
				from.erase(cur)
			prev_dir = nxt - cur
			if nxt == start:
				break
			loop.append(nxt)
			cur = nxt
		if loop.size() >= 4:
			loops.append(_simplify(loop, g))
	var outers: Array = []
	var holes: Array = []
	for l in loops:
		if l.size() < 3:
			continue
		if Geometry2D.is_polygon_clockwise(l):
			holes.append(l)
		else:
			outers.append({"outer": l, "holes": []})
	for h in holes:
		for o in outers:
			if Geometry2D.is_point_in_polygon(_inner_point(h), o["outer"]):
				o["holes"].append(h)
				break
	return outers


static func _edge(from: Dictionary, a: Vector2i, b: Vector2i) -> void:
	if not from.has(a):
		from[a] = []
	from[a].append(b)


# Corner points -> world points without the ones in the middle of a straight run.
static func _simplify(loop: Array, g: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := loop.size()
	for i in n:
		var a: Vector2i = loop[(i - 1 + n) % n]
		var b: Vector2i = loop[i]
		var c: Vector2i = loop[(i + 1) % n]
		var d1 := b - a
		var d2 := c - b
		if d1.x * d2.y - d1.y * d2.x != 0:
			out.append(Vector2(b) * g)
	return out


# A point just inside a ring (beside its first edge's middle), for "which
# outline holds this hole".
static func _inner_point(ring: PackedVector2Array) -> Vector2:
	var a := ring[0]
	var b := ring[1 % ring.size()]
	return (a + b) / 2.0 + (b - a).normalized().orthogonal() * 0.01


# ---------------- Partition ----------------

# Splits a floor's triangles (flat list, three points each) between layers:
# each layer {outer, holes, key, bb: Rect2}; later layers win where they
# overlap. Returns {key: PackedVector2Array of triangles}; what no layer covers
# goes to default_key ("" with drop = true drops it).
static func partition(tris: PackedVector2Array, layers: Array, default_key: String) -> Dictionary:
	var pending: Array = []
	for i in range(0, tris.size() - 2, 3):
		pending.append(PackedVector2Array([tris[i], tris[i + 1], tris[i + 2]]))
	var polys := {}  # key -> [polygons]
	for li in range(layers.size() - 1, -1, -1):
		var layer: Dictionary = layers[li]
		var bb: Rect2 = layer["bb"]
		var rest: Array = []
		for poly in pending:
			if not _bbox(poly).intersects(bb):
				rest.append(poly)
				continue
			var res := _split(poly, layer, 0)
			if not res[0].is_empty():
				if not polys.has(layer["key"]):
					polys[layer["key"]] = []
				polys[layer["key"]].append_array(res[0])
			rest.append_array(res[1])
		pending = rest
	if not pending.is_empty():
		if not polys.has(default_key):
			polys[default_key] = []
		polys[default_key].append_array(pending)
	var out := {}
	for k in polys:
		var t := PackedVector2Array()
		for poly in polys[k]:
			t.append_array(_tris_of(poly))
		if not t.is_empty():
			out[k] = t
	return out


# [inside pieces, outside pieces] of a simple polygon against a layer.
static func _split(poly: PackedVector2Array, layer: Dictionary, depth: int) -> Array:
	# Untyped: the hole loop below swaps in a plain Array.
	var ins: Array = Geometry2D.intersect_polygons(poly, layer["outer"])
	var outs: Array = Geometry2D.clip_polygons(poly, layer["outer"])
	var odd := ins.any(func(q): return Geometry2D.is_polygon_clockwise(q)) or outs.any(func(q): return Geometry2D.is_polygon_clockwise(q))
	if not odd:
		for h in layer.get("holes", []):
			var keep: Array = []
			for q in ins:
				var hin := Geometry2D.intersect_polygons(q, h)
				var hout := Geometry2D.clip_polygons(q, h)
				if hin.any(func(x): return Geometry2D.is_polygon_clockwise(x)) or hout.any(func(x): return Geometry2D.is_polygon_clockwise(x)):
					odd = true
					break
				keep.append_array(hout)
				outs.append_array(hin)
			if odd:
				break
			ins = keep
	if not odd:
		return [ins, outs]
	# A piece with a hole in it: cut the triangle smaller and try again.
	if depth < 3:
		var a: Array = []
		var b: Array = []
		for t in _quarter(poly):
			var r := _split(t, layer, depth + 1)
			a.append_array(r[0])
			b.append_array(r[1])
		return [a, b]
	var c := Vector2.ZERO
	for q in poly:
		c += q
	c /= poly.size()
	var inside := Geometry2D.is_point_in_polygon(c, layer["outer"])
	for h in layer.get("holes", []):
		if Geometry2D.is_point_in_polygon(c, h):
			inside = false
	return [[poly], []] if inside else [[], [poly]]


# A polygon cut into smaller triangles (each triangle split in four).
static func _quarter(poly: PackedVector2Array) -> Array:
	var out: Array = []
	var t := _tris_of(poly)
	for i in range(0, t.size() - 2, 3):
		var a := t[i]
		var b := t[i + 1]
		var c := t[i + 2]
		var ab := (a + b) / 2.0
		var bc := (b + c) / 2.0
		var ca := (c + a) / 2.0
		out.append(PackedVector2Array([a, ab, ca]))
		out.append(PackedVector2Array([ab, b, bc]))
		out.append(PackedVector2Array([ca, bc, c]))
		out.append(PackedVector2Array([ab, bc, ca]))
	return out


# Triangles of a simple polygon as a flat list (fixing doubled points first).
static func _tris_of(poly: PackedVector2Array) -> PackedVector2Array:
	var p := PackedVector2Array()
	for q in poly:
		if p.is_empty() or p[p.size() - 1].distance_squared_to(q) > 1e-10:
			p.append(q)
	if p.size() > 1 and p[0].distance_squared_to(p[p.size() - 1]) <= 1e-10:
		p.remove_at(p.size() - 1)
	var out := PackedVector2Array()
	if p.size() < 3:
		return out
	var idx := Geometry2D.triangulate_polygon(p)
	if idx.is_empty():
		# Odd (nearly flat) piece: a fan from the first point is good enough.
		for i in range(1, p.size() - 1):
			out.append_array([p[0], p[i], p[i + 1]])
		return out
	for i in idx:
		out.append(p[i])
	return out


static func _bbox(p: PackedVector2Array) -> Rect2:
	if p.is_empty():
		return Rect2()
	var r := Rect2(p[0], Vector2.ZERO)
	for q in p:
		r = r.expand(q)
	return r


static func bbox(p: PackedVector2Array) -> Rect2:
	return _bbox(p)


# ---------------- Small helpers ----------------

# Douglas-Peucker: fewer points on a closed outline, within `tol`.
static func simplify(ring: PackedVector2Array, tol: float) -> PackedVector2Array:
	if ring.size() <= 8:
		return ring
	var open := PackedVector2Array(ring)
	open.append(ring[0])
	var keep := PackedByteArray()
	keep.resize(open.size())
	keep.fill(0)
	keep[0] = 1
	keep[open.size() - 1] = 1
	var stack: Array = [[0, open.size() - 1]]
	while not stack.is_empty():
		var s: Array = stack.pop_back()
		var a: int = s[0]
		var b: int = s[1]
		var best := -1
		var best_d := tol
		for i in range(a + 1, b):
			var d := Geometry2D.get_closest_point_to_segment(open[i], open[a], open[b]).distance_to(open[i])
			if d > best_d:
				best_d = d
				best = i
		if best >= 0:
			keep[best] = 1
			stack.append([a, best])
			stack.append([best, b])
	var out := PackedVector2Array()
	for i in open.size() - 1:
		if keep[i] == 1:
			out.append(open[i])
	return out
