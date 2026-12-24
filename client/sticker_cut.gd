extends RefCounted
# Cuts a sticker's mesh out of the surfaces under it (stickers.gd says how they fold).
# This can take long under a large picture on a house or a tree, so stickers.gd runs it
# on another thread: it only reads what it is given (no nodes, no scene), and `stop`
# ends it early.

const BEND := 0.87             # cos of the angle that still counts as the same side (30 degrees)
const RELIEF := 0.06           # bumps lower than this don't fold the picture
const LEDGE := 0.2             # on a wall: frames and leaves this deep belong to it; what stands higher hides what is behind it
const TOL := 0.035             # surfaces this near touch
const FIND := 0.35             # the surface is looked for this far from the saved point

var s := {}                    # the sticker: a copy of p, n, r, w, h, u
var base := Transform3D.IDENTITY  # of the object it is on
var unit := 1.0                # a metre, in the sticker's space
var box := AABB()              # what is looked at, in the sticker's space
var meshes: Array = []         # entries: {xf, box, key, node, node_xf, lvl, roof, ground, data, and on objects id, u}
var result := {}               # what comes out: {groups: {key: {node, v, n, uv, lvl, roof}}, over: [object ids], ground: bool}
var stop := false
var task := -1                 # its number in the WorkerThreadPool
var todo: Array = []           # stickers.gd: the surfaces whose triangles still have to be fetched, null = not looked for yet
static var _sorting := Mutex.new()  # guards "sorted" of the meshes
var _inside := {}              # objects around the picture's middle, which hide nothing


func run() -> void:
	result = _cut()


func _cut() -> Dictionary:
	var p: Vector3 = s["p"]
	var n: Vector3 = s["n"]
	var w: float = s["w"]
	var h: float = s["h"]
	var inv := base.affine_inverse()
	var tris: Array = []
	for e in meshes:
		gather(e, inv, box, tris)
	for e in meshes:
		if e.has("id") and int(e["u"]) != int(s["u"]) and (e["box"] as AABB).has_point(base * (p + n * 0.05 * unit)):
			_inside[e["id"]] = true  # it stands on the picture's middle
	var from := start(tris, p, n, unit, int(s["u"]))
	if from.is_empty():
		from = start_beside(tris, s, unit)
	if from.is_empty() or stop:
		return {}
	var ax := axes(n, s["r"])
	# Every facet: [polygon [[position, normal, uv in metres]], frame, triangle].
	var facets := _unfold(tris, from[0], from[1], n, ax[0], ax[1], w, h, unit)
	facets = _uncover(facets, tris, unit)
	if stop:
		return {}
	var groups := {}
	var over := {}
	for f in facets:
		var e: Dictionary = tris[f[2]][8]
		var g = groups.get(e["key"])
		if g == null:
			g = {"node": e["node"], "lvl": e["lvl"], "roof": e["roof"], "xf": (e["node_xf"] as Transform3D).affine_inverse() * base,
					"v": PackedVector3Array(), "n": PackedVector3Array(), "uv": PackedVector2Array()}
			groups[e["key"]] = g
		if e.has("id"):
			over[e["id"]] = true
		var xf: Transform3D = g["xf"]
		var nb := xf.basis.inverse().transposed()
		var poly: Array = f[0]
		for k in range(1, poly.size() - 1):
			for q in [poly[0], poly[k], poly[k + 1]]:
				g["v"].append(xf * (q[0] as Vector3))
				g["n"].append((nb * (q[1] as Vector3)).normalized())
				g["uv"].append(Vector2(q[2].x / w + 0.5, q[2].y / h + 0.5))
	return {"groups": groups, "over": over.keys(), "ground": bool(tris[from[0]][8]["ground"]) and n.y > 0.3}


# The picture's right and down on a surface facing n, turned by r (counter-clockwise).
static func axes(n: Vector3, r: float) -> Array:
	var up := Vector3.UP if absf(n.y) < 0.75 else Vector3.FORWARD
	var u := up.cross(n).normalized().rotated(n, r)
	return [u, u.cross(n)]


# ---------------- Triangles ----------------

# Sorts a large mesh's triangles by place, once per mesh: one thread does it, the others that need this one wait.
static func _cells(out: Dictionary) -> Dictionary:
	if _is_sorted(out):
		return out
	(out["lock"] as Mutex).lock()
	if not _is_sorted(out):
		_sort(out)
		_sorting.lock()
		out["sorted"] = true
		_sorting.unlock()
	(out["lock"] as Mutex).unlock()
	return out


static func _is_sorted(out: Dictionary) -> bool:
	_sorting.lock()
	var yes: bool = out["sorted"]
	_sorting.unlock()
	return yes


static func _sort(out: Dictionary) -> void:
	var total: int = out["total"]
	var box: AABB = out["box"]
	var cells := {}
	var wide: Array = []
	var size := maxf(maxf(box.size.x, maxf(box.size.y, box.size.z)) / clampf(sqrt(total / 4.0), 4.0, 64.0), 0.0001)
	for si in out["s"].size():
		var sf: Array = out["s"][si]
		var v: PackedVector3Array = sf[0]
		var idx: PackedInt32Array = sf[2]
		for t in sf[3]:
			var p := v[idx[t * 3]] if not idx.is_empty() else v[t * 3]
			var q := v[idx[t * 3 + 1]] if not idx.is_empty() else v[t * 3 + 1]
			var r := v[idx[t * 3 + 2]] if not idx.is_empty() else v[t * 3 + 2]
			var a := Vector3i((p.min(q).min(r) / size).floor())
			var b := Vector3i((p.max(q).max(r) / size).floor())
			var ref := Vector2i(si, t)
			if (b.x - a.x + 1) * (b.y - a.y + 1) * (b.z - a.z + 1) > 64:
				wide.append(ref)
				continue
			for x in range(a.x, b.x + 1):
				for y in range(a.y, b.y + 1):
					for z in range(a.z, b.z + 1):
						cells.get_or_add(Vector3i(x, y, z), []).append(ref)
	out["cells"] = cells
	out["wide"] = wide
	out["size"] = size


# Which of a mesh's triangles may be near a box in its own space: [Vector2i(surface, number), ...].
static func near(data: Dictionary, local: AABB) -> Array:
	var refs: Array = []
	if data["size"] > 0.0:
		var size: float = data["size"]
		var full := (data["box"] as AABB).grow(size * 0.01)
		if not full.intersects(local):
			return refs
		var part := full.intersection(local)
		var a := Vector3i((part.position / size).floor())
		var b := Vector3i((part.end / size).floor())
		var seen := {}
		for x in range(a.x, b.x + 1):
			for y in range(a.y, b.y + 1):
				for z in range(a.z, b.z + 1):
					for ref in data["cells"].get(Vector3i(x, y, z), []):
						seen[ref] = true
		refs = seen.keys()
		refs.append_array(data["wide"])
	else:
		for si in data["s"].size():
			for t in data["s"][si][3]:
				refs.append(Vector2i(si, t))
	return refs


# Adds a mesh's triangles near `box` (in the sticker's space): [a, b, c, normal, na, nb, nc, box, entry].
func gather(e: Dictionary, to_base: Transform3D, box: AABB, out: Array) -> void:
	var data := _cells(e["data"])
	var xf: Transform3D = to_base * (e["xf"] as Transform3D)
	if is_zero_approx(xf.basis.determinant()):
		return
	var nb := xf.basis.inverse().transposed()
	var flip := xf.basis.determinant() < 0.0
	var local := (xf.affine_inverse() * box).grow(0.0001)
	var refs := near(data, local)
	for ref: Vector2i in refs:
		if stop:
			return
		var sf: Array = data["s"][ref.x]
		var v: PackedVector3Array = sf[0]
		var idx: PackedInt32Array = sf[2]
		var i := ref.y * 3
		var j := i + (2 if flip else 1)
		var k := i + (1 if flip else 2)
		if not idx.is_empty():
			i = idx[i]
			j = idx[j]
			k = idx[k]
		var p := v[i]
		var q := v[j]
		var r := v[k]
		var lo := p.min(q).min(r)
		if not AABB(lo, p.max(q).max(r) - lo).grow(0.00001).intersects(local):
			continue
		p = xf * p
		q = xf * q
		r = xf * r
		var n := (r - p).cross(q - p)
		var area := n.length()
		if area < 1e-9:
			continue
		n /= area
		var ns: PackedVector3Array = sf[1]
		var smooth := ns.size() == v.size()
		lo = p.min(q).min(r)
		out.append([p, q, r, n, (nb * ns[i]).normalized() if smooth else n, (nb * ns[j]).normalized() if smooth else n,
				(nb * ns[k]).normalized() if smooth else n, AABB(lo, p.max(q).max(r) - lo), e])


# ---------------- Folding ----------------

# A hole (a new doorway) is where the picture's middle was: the surface nearest to it
# under the rest of the picture, so what still has a wall behind it stays.
func start_beside(tris: Array, s: Dictionary, unit: float) -> Array:
	var ax := axes(s["n"], s["r"])
	var spots: Array = []
	for x in range(-4, 5):
		for y in range(-4, 5):
			spots.append(ax[0] * (x * float(s["w"]) * 0.12) + ax[1] * (y * float(s["h"]) * 0.12))
	spots.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	for d in spots:
		var r := start(tris, s["p"] + d, s["n"], unit, int(s["u"]))
		if not r.is_empty():
			return [r[0], r[1] - d]
	return []


# The triangle under the point, nearest first: [index, where], or [].
func start(tris: Array, p: Vector3, n: Vector3, unit: float, u: int) -> Array:
	var best := []
	var best_d := INF
	var far := FIND * unit
	for i in tris.size():
		var t: Array = tris[i]
		if (t[3] as Vector3).dot(n) < 0.5 or not (t[7] as AABB).grow(far).has_point(p):
			continue
		if int(t[8]["u"]) != u if t[8].has("id") else u > 0:
			continue  # it is on that object, not on what the object stands on; or on the floor, not inside what stands there
		for off in [Vector3.ZERO, Vector3(0.0031, 0.0017, 0.0023) * unit, Vector3(-0.0029, -0.0013, -0.0027) * unit]:  # not in the seam between two
			var a: Vector3 = p + off
			var q = Geometry3D.segment_intersects_triangle(a + n * far, a - n * far, t[0], t[1], t[2])
			if q != null:
				var d := absf(((q as Vector3) - p).dot(n)) - (0.0001 * unit if (t[3] as Vector3).dot(n) > 0.9 else 0.0)
				# Of several in one place the topmost.
				if d < best_d:
					best_d = d
					best = [i, q]
				break
	return best


# Spreads the picture from the first triangle over all it reaches.
func _unfold(tris: Array, first: int, at: Vector3, n: Vector3, u: Vector3, v: Vector3, w: float, h: float, unit: float) -> Array:
	var tol := TOL * unit
	var relief := RELIEF * unit
	var rect: Array = [[Vector2(1, 0), -w / 2], [Vector2(-1, 0), -w / 2], [Vector2(0, 1), -h / 2], [Vector2(0, -1), -h / 2]]
	# Which triangles share a corner or lie in the same part of space.
	var corner := {}
	var cells := {}
	var size := maxf(maxf(w, h) / 8.0, 0.1 * unit)
	var wide: Array = []
	var reach := Vector3.ONE * (Vector2(w, h).length() * 0.5 + tol)
	var lim := AABB(at - reach, reach * 2.0)
	for i in tris.size():
		for k in 3:
			corner.get_or_add(Vector3i((tris[i][k] / (0.002 * unit)).round()), []).append(i)
		if not (tris[i][7] as AABB).grow(tol).intersects(lim):
			continue
		var b := (tris[i][7] as AABB).grow(tol).intersection(lim)
		var c0 := Vector3i((b.position / size).floor())
		var c1 := Vector3i((b.end / size).floor())
		if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) * (c1.z - c0.z + 1) > 150:
			wide.append(i)
			continue
		for x in range(c0.x, c1.x + 1):
			for y in range(c0.y, c1.y + 1):
				for z in range(c0.z, c1.z + 1):
					cells.get_or_add(Vector3i(x, y, z), []).append(i)
	var frames: Array = []
	var facets: Array = []
	var taken := {}
	var folds: Array = []  # a heap, the nearest first: [distance, number, triangle, frame it was reached from, contact point]
	var fold_n := 0
	frames.append(_frame(at, Vector2.ZERO, n, u, v, null, false, tris, unit, w + h))
	var queue: Array = [[first, 0]]
	var visited := {}  # Vector2i(triangle, frame)
	var beside: Array = []  # those surfaces, on the picture: [corner, corner, corner]
	var covers := {}        # triangle -> whether it is the side of a frame, hinge or such on them
	if absf(n.y) < 0.5:
		# On a wall: what lies beside a door's leaf, a frame or a window belongs to the same side.
		for i in tris.size():
			var t: Array = tris[i]
			if i == first or t[8].has("id") or (t[3] as Vector3).dot(n) < BEND or not (t[7] as AABB).intersects(lim):
				continue
			if absf((t[0] - at).dot(n)) < LEDGE * unit and absf((t[1] - at).dot(n)) < LEDGE * unit and absf((t[2] - at).dot(n)) < LEDGE * unit:
				queue.push_front([i, 0])
				beside.append([_map(frames[0], t[0]), _map(frames[0], t[1]), _map(frames[0], t[2])])
	while not stop:
		if queue.is_empty():
			# The nearest edge next: the picture reaches every side the short way.
			var fold: Array = []
			while not folds.is_empty() and (fold.is_empty() or taken.has(fold[1])):
				fold = _heap_pop(folds).slice(1)
			if fold.is_empty() or taken.has(fold[1]):
				break
			var from: Dictionary = frames[fold[2]]
			var tn: Vector3 = tris[fold[1]][3]
			var c: Vector3 = fold[3]
			var fi := -1
			for i in frames.size():
				var g: Dictionary = frames[i]
				if (g["n"] as Vector3).dot(tn) > 0.985 and absf((c - g["o"]).dot(g["n"])) < tol:
					fi = i
					break
			if fi < 0:
				var axis: Vector3 = (from["n"] as Vector3).cross(tn)
				if axis.length() < 0.01:
					axis = from["u"]  # folded right back
				axis = axis.normalized()
				var turn := Basis(axis, (from["n"] as Vector3).signed_angle_to(tn, axis))
				var into := axis.cross(tn)
				if into.dot((tris[fold[1]][0] + tris[fold[1]][1] + tris[fold[1]][2]) / 3.0 - c) < 0.0:
					into = -into
				var sharp := (from["n"] as Vector3).dot(tn) < 0.5
				if sharp:
					# Going on over the edge must lead onto this side, not onto its back.
					var on := axis.cross(from["n"])
					var way := _map(from, c)
					if Vector2(on.dot(from["u"]), on.dot(from["v"])).dot(way) < 0.0:
						on = -on
					if (turn * on).dot(into) < 0.0:
						continue
				fi = frames.size()
				frames.append(_frame(c, _map(from, c), tn, turn * from["u"], turn * from["v"], into, sharp, tris, unit, w + h))
			queue.append([fold[1], fi])
			continue
		var it: Array = queue.pop_back()
		var ti: int = it[0]
		var fi: int = it[1]
		if taken.has(ti) or visited.has(Vector2i(ti, fi)):
			continue
		visited[Vector2i(ti, fi)] = true
		var t: Array = tris[ti]
		var fr: Dictionary = frames[fi]
		var poly: Array = []
		for k in 3:
			poly.append([t[k], t[4 + k], _map(fr, t[k])])
		for pl in rect:
			poly = _clip(poly, pl[0], pl[1])
		for pl in fr["planes"]:
			poly = _clip(poly, pl[0], pl[1])
		if poly.size() < 3:
			continue
		var parts: Array = [poly]
		var r := Rect2(poly[0][2], Vector2.ZERO)
		for q in poly:
			r = r.expand(q[2])
		var mid := r.get_center()
		var half := r.size * 0.5
		for wedge: Array in fr["wedges"]:
			# Wholly beside it, as most are.
			var beside_it := false
			for pl in wedge[1]:
				var wn: Vector2 = pl[0]
				if wn.dot(mid) + absf(wn.x) * half.x + absf(wn.y) * half.y - pl[1] <= 0.0:
					beside_it = true
					break
			if beside_it:
				continue
			var next: Array = []
			for q in parts:
				next.append_array(_subtract(q, wedge[0]))
			parts = next
			if parts.is_empty():
				break
		if parts.is_empty():
			continue
		taken[ti] = fi
		for q in parts:
			facets.append([q, fi, ti])
		# What touches it.
		var pbox := AABB(parts[0][0][0], Vector3.ZERO)
		for q in parts:
			for c in q:
				pbox = pbox.expand(c[0])
		pbox = pbox.grow(tol)
		var near := {}
		for k in 3:
			for o in corner[Vector3i((t[k] / (0.002 * unit)).round())]:
				near[o] = t[k]
		var c0 := Vector3i((pbox.position / size).floor())
		var c1 := Vector3i((pbox.end / size).floor())
		for x in range(c0.x, c1.x + 1):
			for y in range(c0.y, c1.y + 1):
				for z in range(c0.z, c1.z + 1):
					for o in cells.get(Vector3i(x, y, z), []):
						if not near.has(o):
							near[o] = null
		for o in wide:
			if not near.has(o):
				near[o] = null
		for o: int in near:
			if o == ti or taken.has(o) or visited.has(Vector2i(o, fi)):
				continue
			var x: Array = tris[o]
			if not (x[7] as AABB).intersects(pbox):
				continue
			var facing := (x[3] as Vector3).dot(fr["n"])
			var same := facing >= BEND
			if not same and facing > -0.2:
				var a: float = (x[0] - fr["o"]).dot(fr["n"])
				var b: float = (x[1] - fr["o"]).dot(fr["n"])
				var c: float = (x[2] - fr["o"]).dot(fr["n"])
				same = maxf(a, maxf(b, c)) - minf(a, minf(b, c)) < relief
			var touch = near[o] if same else null
			for q in parts:
				if touch != null:
					break
				touch = _contact(q, t, x, tol)
			if touch == null:
				continue
			if same:
				queue.append([o, fi])
			elif not beside.is_empty() and _covers(covers, o, x, at, n, frames[0], beside, unit):
				pass  # the picture stays flat there instead of folding round every strip
			else:
				fold_n += 1
				_heap_put(folds, [_map(fr, touch).length(), fold_n, o, fi, touch])
	return facets


# True for the narrow side of something that sticks out of the wall the picture is on
# (a door's frame): the wall goes on behind the place just next to it.
static func _covers(known: Dictionary, o: int, t: Array, at: Vector3, n: Vector3, f: Dictionary, wall: Array, unit: float) -> bool:
	if not known.has(o):
		known[o] = _on_wall(t, at, n, f, wall, unit)
	return known[o]


static func _on_wall(t: Array, at: Vector3, n: Vector3, f: Dictionary, wall: Array, unit: float) -> bool:
	for k in 3:
		if absf((t[k] - at).dot(n)) > LEDGE * unit:
			return false
	var c := _map(f, (t[0] + t[1] + t[2]) / 3.0 + t[3] * 0.02 * unit)
	return wall.any(func(q): return Geometry2D.point_is_inside_triangle(c, q[0], q[1], q[2]))


# ---------------- A heap: the smallest [distance, number, ...] first ----------------

static func _heap_put(a: Array, x: Array) -> void:
	var i := a.size()
	a.append(x)
	while i > 0:
		var up := (i - 1) >> 1
		if a[up][0] < x[0] or (a[up][0] == x[0] and a[up][1] < x[1]):
			break
		a[i] = a[up]
		i = up
	a[i] = x


static func _heap_pop(a: Array) -> Array:
	var top: Array = a[0]
	var x: Array = a.pop_back()
	var n := a.size()
	if n == 0:
		return top
	var i := 0
	while true:
		var c := i * 2 + 1
		if c >= n:
			break
		if c + 1 < n and (a[c + 1][0] < a[c][0] or (a[c + 1][0] == a[c][0] and a[c + 1][1] < a[c][1])):
			c += 1
		if x[0] < a[c][0] or (x[0] == a[c][0] and x[1] < a[c][1]):
			break
		a[i] = a[c]
		i = c
	a[i] = x
	return top


# Where a point falls on the picture, in metres from its middle.
static func _map(f: Dictionary, p: Vector3) -> Vector2:
	var d: Vector3 = p - f["o"]
	return f["uv"] + Vector2(d.dot(f["u"]), d.dot(f["v"]))


# One flat side. into: from the edge it was reached over into this side; the picture
# lies only beyond a sharp edge. Walls standing on it hide what is behind them, seen
# from the picture's middle: a picture that goes up a wall doesn't come out behind it.
func _frame(o: Vector3, uv: Vector2, n: Vector3, u: Vector3, v: Vector3, into, sharp: bool, tris: Array, unit: float, far: float) -> Dictionary:
	var f := {"o": o, "uv": uv, "n": n, "u": u, "v": v, "planes": [], "wedges": []}
	var dir := Vector2.ZERO
	if into != null:
		dir = Vector2((into as Vector3).dot(u), (into as Vector3).dot(v)).normalized()
		if sharp:
			f["planes"].append([dir, uv.dot(dir) - 0.004 * unit])
	var up := LEDGE * unit
	for t in tris:
		if absf((t[3] as Vector3).dot(n)) > 0.5 or (not _inside.is_empty() and _inside.has(t[8].get("id"))):
			continue
		var ends: Array = []
		for k in 3:
			var a: Vector3 = t[k]
			var b: Vector3 = t[(k + 1) % 3]
			var ha := (a - o).dot(n) - up
			var hb := (b - o).dot(n) - up
			if (ha > 0.0) != (hb > 0.0):
				ends.append(_map(f, a.lerp(b, ha / (ha - hb))))
		if ends.size() != 2:
			continue
		var a: Vector2 = ends[0]
		var b: Vector2 = ends[1]
		if into != null and maxf((a - uv).dot(dir), (b - uv).dot(dir)) < 0.15 * unit:
			continue  # the side it came from
		if minf(a.length(), b.length()) > far and Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b).length() > far:
			continue
		if absf(a.cross(b)) < 1e-7 * unit * unit:
			continue
		var quad := PackedVector2Array([a, b, b + b.normalized() * far * 1000.0, a + a.normalized() * far * 1000.0])
		f["wedges"].append([quad, _planes(quad)])
	return f


# The sides of a convex shape, facing inwards: [[normal, distance], ...].
static func _planes(shape: PackedVector2Array) -> Array:
	var area := 0.0
	for i in shape.size():
		area += shape[i].cross(shape[(i + 1) % shape.size()])
	var out: Array = []
	for i in shape.size():
		var e := shape[(i + 1) % shape.size()] - shape[i]
		if absf(area) >= 1e-9 and e.length() >= 1e-7:
			var n := Vector2(-e.y, e.x).normalized() * signf(area)
			out.append([n, n.dot(shape[i])])
	return out


# Where a triangle touches a facet, or null.
static func _contact(poly: Array, t: Array, x: Array, tol: float):
	var box: AABB = (x[7] as AABB).grow(tol)
	for i in poly.size():
		var a: Vector3 = poly[i][0]
		var b: Vector3 = poly[(i + 1) % poly.size()][0]
		if box.intersects_segment(a, b) == null and not box.has_point(a):
			continue
		var hit = Geometry3D.segment_intersects_triangle(a, b, x[0], x[1], x[2])
		if hit != null:
			return hit
		hit = Geometry3D.segment_intersects_triangle(a + x[3] * tol, a - x[3] * tol, x[0], x[1], x[2])
		if hit != null:
			return hit
		for k in 3:
			var c := Geometry3D.get_closest_points_between_segments(a, b, x[k], x[(k + 1) % 3])
			if c[0].distance_to(c[1]) < tol:
				return c[0]
	# A corner or an edge of it inside the facet.
	for k in 3:
		for seg in [[x[k] + t[3] * tol, x[k] - t[3] * tol], [x[k], x[(k + 1) % 3]]]:
			for i in range(1, poly.size() - 1):
				var hit = Geometry3D.segment_intersects_triangle(seg[0], seg[1], poly[0][0], poly[i][0], poly[i + 1][0])
				if hit != null:
					return hit
	return null


# Keeps the part of a polygon where uv . n >= d.
static func _clip(poly: Array, n: Vector2, d: float) -> Array:
	var out: Array = []
	var count := poly.size()
	for i in count:
		var a: Array = poly[i]
		var b: Array = poly[(i + 1) % count]
		var da := n.dot(a[2]) - d
		var db := n.dot(b[2]) - d
		if da >= 0.0:
			out.append(a)
		if (da > 0.0 and db < 0.0) or (da < 0.0 and db > 0.0):
			var k := da / (da - db)
			out.append([a[0].lerp(b[0], k), a[1].lerp(b[1], k), a[2].lerp(b[2], k)])
	return out if out.size() >= 3 else []


# A polygon without the part under a convex shape: its pieces.
static func _subtract(poly: Array, shape: PackedVector2Array) -> Array:
	var area := 0.0
	for i in shape.size():
		area += shape[i].cross(shape[(i + 1) % shape.size()])
	if absf(area) < 1e-9:
		return [poly]
	var planes: Array = []
	for i in shape.size():
		var a := shape[i]
		var e := shape[(i + 1) % shape.size()] - a
		if e.length() < 1e-7:
			continue
		var n := Vector2(-e.y, e.x).normalized() * signf(area)  # inwards
		var out_of_it := true
		for q in poly:
			if n.dot(q[2]) - n.dot(a) > 1e-6:
				out_of_it = false
				break
		if out_of_it:
			return [poly]
		planes.append([n, n.dot(a)])
	var out: Array = []
	var rest := poly
	for pl in planes:
		var outside := _clip(rest, -(pl[0] as Vector2), -float(pl[1]))
		if outside.size() >= 3 and _area(outside) > 1e-8:
			out.append(outside)
		rest = _clip(rest, pl[0], pl[1])
		if rest.is_empty():
			break
	return out


static func _area(poly: Array) -> float:
	var out := 0.0
	for i in range(1, poly.size() - 1):
		out += (poly[i][2] - poly[0][2]).cross(poly[i + 1][2] - poly[0][2])
	return absf(out) * 0.5


# Two layers close over each other (a carpet of grass on a floor): only the upper one
# carries the picture, or it would show twice.
func _uncover(facets: Array, tris: Array, unit: float) -> Array:
	var infos: Array = []
	for f in facets:
		var r := Rect2(f[0][0][2], Vector2.ZERO)
		for q in f[0]:
			r = r.expand(q[2])
		infos.append([r, f, _area(f[0]) > 1e-7 * unit * unit])
	infos.sort_custom(func(a, b): return a[0].position.x < b[0].position.x)
	var hide := {}  # index -> [shapes over it]
	var same_side := {}  # frame -> indices, from left to right
	var place := PackedInt32Array()
	for i in infos.size():
		var list: Array = same_side.get_or_add(infos[i][1][1], [])
		place.append(list.size())
		if infos[i][2]:
			list.append(i)
	for i in infos.size():
		if stop:
			return []
		if not infos[i][2]:
			continue
		var ri: Rect2 = infos[i][0]
		var list: Array = same_side[infos[i][1][1]]
		for at in range(place[i] + 1, list.size()):
			var j: int = list[at]
			var rj: Rect2 = infos[j][0]
			if rj.position.x >= ri.end.x:
				break
			if rj.position.y >= ri.end.y or rj.end.y <= ri.position.y:
				continue
			var ti: Array = tris[infos[i][1][2]]
			var tj: Array = tris[infos[j][1][2]]
			if infos[i][1][2] != infos[j][1][2] and [ti[0], ti[1], ti[2]].any(func(c): return c == tj[0] or c == tj[1] or c == tj[2]):
				continue  # neighbours in one mesh
			var a: Array = infos[i][1][0]
			var b: Array = infos[j][1][0]
			var both := a
			var shape := _shape(b)
			var turn := 0.0
			for k in shape.size():
				turn += shape[k].cross(shape[(k + 1) % shape.size()])
			for k in shape.size():
				var e := shape[(k + 1) % shape.size()] - shape[k]
				var n := Vector2(-e.y, e.x) * signf(turn)
				both = _clip(both, n, n.dot(shape[k]))
				if both.is_empty():
					break
			if both.is_empty() or _area(both) < 1e-6 * unit * unit:
				continue
			var mid := Vector2.ZERO
			var pa := Vector3.ZERO
			for q in both:
				mid += q[2]
				pa += q[0]
			mid /= both.size()
			pa /= both.size()
			# b's surface at the same spot of the picture.
			var tb: Array = tris[infos[j][1][2]]
			var na: Vector3 = tris[infos[i][1][2]][3]
			var gap := 0.0
			var den := na.dot(tb[3])
			if absf(den) > 0.1:
				gap = (tb[0] - pa).dot(tb[3]) / den
			if absf(gap) > 0.12 * unit:
				continue
			if gap > 0.0004 * unit or (gap > -0.0004 * unit and infos[j][1][2] < infos[i][1][2]):
				hide.get_or_add(i, []).append(shape)
			else:
				hide.get_or_add(j, []).append(_shape(a))
	var out: Array = []
	for i in infos.size():
		var parts: Array = [infos[i][1][0]]
		for shape in hide.get(i, []):
			var next: Array = []
			for q in parts:
				next.append_array(_subtract(q, shape))
			parts = next
		for q in parts:
			out.append([q, infos[i][1][1], infos[i][1][2]])
	return out


static func _shape(poly: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in poly:
		out.append(q[2])
	return out
