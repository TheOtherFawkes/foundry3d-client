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
		var rings: Array = [s["outer"]]
		rings.append_array(s.get("holes", []))
		var bb := _bbox(s["outer"])
		var j0 := maxi(box.position.y, floori(bb.position.y / g) - 1)
		var j1 := mini(box.end.y, ceili(bb.end.y / g) + 1)
		for j in range(j0, j1):
			var zc := (j + 0.5) * g
			var xs: Array = []
			for ring in rings:
				var n: int = ring.size()
				for k in n:
					var a: Vector2 = ring[k]
					var b: Vector2 = ring[(k + 1) % n]
					if (a.y <= zc) != (b.y <= zc):
						xs.append(a.x + (zc - a.y) / (b.y - a.y) * (b.x - a.x))
			xs.sort()
			for k in range(0, xs.size() - 1, 2):
				var i0 := maxi(box.position.x, ceili(xs[k] / g - 0.5))
				var i1 := mini(box.end.x - 1, floori(xs[k + 1] / g - 0.5))
				for i in range(i0, i1 + 1):
					out[Vector2i(i, j)] = true
	return out


# ---------------- Flood fill ----------------

# The cells reachable from p without crossing a barrier segment ([[a, b], ...]).
# allowed: if not empty, only these cells may be filled (e.g. cells with floor).
# Returns {cells: Dictionary, open: true if it hit the cell limit (not closed in)}.
static func flood(p: Vector2, barriers: Array, g: float, allowed := {}, limit := MAX_CELLS) -> Dictionary:
	var hash := {}
	for si in barriers.size():
		var sg: Array = barriers[si]
		var r := Rect2(sg[0], Vector2.ZERO).expand(sg[1]).grow(0.01)
		for x in range(floori(r.position.x), floori(r.end.x) + 1):
			for z in range(floori(r.position.y), floori(r.end.y) + 1):
				var k := Vector2i(x, z)
				if not hash.has(k):
					hash[k] = []
				hash[k].append(si)
	var start := Vector2i(floori(p.x / g), floori(p.y / g))
	if not allowed.is_empty() and not allowed.has(start):
		return {"cells": {}, "open": false}
	var cells := {start: true}
	var todo: Array = [start]
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not todo.is_empty():
		var c: Vector2i = todo.pop_back()
		var ca := (Vector2(c) + Vector2(0.5, 0.5)) * g
		for d in dirs:
			var n: Vector2i = c + d
			if cells.has(n) or (not allowed.is_empty() and not allowed.has(n)):
				continue
			var cb := (Vector2(n) + Vector2(0.5, 0.5)) * g
			if _crosses(ca, cb, barriers, hash):
				continue
			cells[n] = true
			if cells.size() >= limit:
				return {"cells": cells, "open": true}
			todo.append(n)
	return {"cells": cells, "open": false}


static func _crosses(a: Vector2, b: Vector2, barriers: Array, hash: Dictionary) -> bool:
	var seen := {}
	for x in range(floori(minf(a.x, b.x)), floori(maxf(a.x, b.x)) + 1):
		for z in range(floori(minf(a.y, b.y)), floori(maxf(a.y, b.y)) + 1):
			for si in hash.get(Vector2i(x, z), []):
				if seen.has(si):
					continue
				seen[si] = true
				var sg: Array = barriers[si]
				if Geometry2D.segment_intersects_segment(a, b, sg[0], sg[1]) != null:
					return true
	return false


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
