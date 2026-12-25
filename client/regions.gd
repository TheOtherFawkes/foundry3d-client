extends RefCounted
# Areas on the map (x, z) that are added to, cut out of and laid over each other. An area
# is a list of pieces that don't overlap: [{outer: counter-clockwise points, holes: [...]}].
#
# Geometry2D only takes one outline at a time and counts even-odd, so a whole area goes in
# as one line that runs from ring to ring and back again: what is run along twice doesn't
# count, and holes and separate pieces come out exact.

const Rooms := preload("res://rooms.gd")
const Areas := preload("res://areas.gd")
const SLIVER := 0.0005         # squares²: smaller pieces are rounding leftovers


static func piece(outer: PackedVector2Array, holes := []) -> Dictionary:
	return {"outer": Rooms._ccw(outer), "holes": holes}


static func box(area: Array) -> Rect2:
	var r := Rect2()
	for i in area.size():
		var bb: Rect2 = area[i]["bb"] if area[i].has("bb") else Areas.bbox(area[i]["outer"])
		r = bb if i == 0 else r.merge(bb)
	return r


# Both together.
static func add(a: Array, b: Array) -> Array:
	if a.is_empty() or b.is_empty():
		return a + b
	return _pieces(Geometry2D.merge_polygons(_line(a), _line(b)))


# a without b.
static func less(a: Array, b: Array) -> Array:
	if a.is_empty() or b.is_empty():
		return a
	return _pieces(Geometry2D.clip_polygons(_line(a), _line(b)))


# Where both are.
static func common(a: Array, b: Array) -> Array:
	if a.is_empty() or b.is_empty():
		return []
	return _pieces(Geometry2D.intersect_polygons(_line(a), _line(b)))


static func inside(area: Array, p: Vector2) -> bool:
	return Rooms.inside(area, p)


# As triangles, three points each, front side up.
static func triangles(area: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for s in area:
		for p in _solid(s):
			var idx := Geometry2D.triangulate_polygon(p)
			var t := PackedVector2Array()
			for i in idx:
				t.append(p[i])
			if idx.is_empty():
				t = Rooms._fallback({"outer": p, "holes": []})  # its outline touches itself
			for i in range(0, t.size() - 2, 3):
				var turn := (t[i + 1] - t[i]).cross(t[i + 2] - t[i])
				if absf(turn) > 1e-7:
					out.append_array([t[i], t[i + 1], t[i + 2]] if turn > 0.0 else [t[i], t[i + 2], t[i + 1]])
	return out


# A piece as outlines without holes: cut in two through a hole's middle until none is left.
static func _solid(s: Dictionary) -> Array:
	if (s["holes"] as Array).is_empty():
		return [s["outer"]]
	var bb := Areas.bbox(s["outer"]).grow(1.0)
	var x := Areas.bbox(s["holes"][0]).get_center().x
	var out: Array = []
	for half in [Rooms.rect(bb.position, Vector2(x, bb.end.y)), Rooms.rect(Vector2(x, bb.position.y), bb.end)]:
		for q in common([s], [{"outer": half, "holes": []}]):
			out.append_array(_solid(q))
	return out


# The area grown outwards by e on all sides (e < 0: shrunk).
static func grown(area: Array, e: float) -> Array:
	var out: Array = []
	for s in area:
		var outer := _pieces(Geometry2D.offset_polygon(s["outer"], e, Geometry2D.JOIN_MITER))
		for h in s["holes"]:
			outer = less(outer, _pieces(Geometry2D.offset_polygon(Rooms._ccw(h), -e, Geometry2D.JOIN_MITER)))
		out = add(out, outer)
	return out


# Fewer points, within tol.
static func simple(area: Array, tol: float) -> Array:
	var out: Array = []
	for s in area:
		var outer := Areas.simplify(s["outer"], tol)
		if outer.size() >= 3:
			out.append({"outer": outer, "holes": (s["holes"] as Array).map(func(h): return Areas.simplify(h, tol)).filter(func(h): return h.size() >= 3)})
	return out


# Lies over it by any amount worth naming?
static func overlap(a: Array, b: Array, least := 0.01) -> bool:
	for s in common(a, b):
		if Rooms.area(s["outer"]) > least:
			return true
	return false


static func _line(area: Array) -> PackedVector2Array:
	if area.size() == 1 and (area[0]["holes"] as Array).is_empty():
		return area[0]["outer"]
	var out := PackedVector2Array()
	var start: Vector2 = area[0]["outer"][0]
	for s in area:
		for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
			# (to the ring's nearest corner, so that the way there doesn't cut it in two)
			var k := 0
			for i in ring.size():
				if start.distance_squared_to(ring[i]) < start.distance_squared_to(ring[k]):
					k = i
			out.append_array(ring.slice(k))
			out.append_array(ring.slice(0, k + 1))
			out.append(start)
	return out


static func _pieces(polys: Array) -> Array:
	var out: Array = []
	var holes: Array = []
	for p: PackedVector2Array in polys:
		if p.size() < 3 or Rooms.area(p) < SLIVER:
			continue
		if Geometry2D.is_polygon_clockwise(p):
			holes.append(p)
		else:
			out.append({"outer": p, "holes": []})
	if holes.is_empty():
		return out
	if out.size() == 1:
		out[0]["holes"] = holes
		return out
	var boxes: Array = out.map(func(e): return Areas.bbox(e["outer"]))
	var sizes: Array = out.map(func(e): return Rooms.area(e["outer"]))
	# With very many pieces only those near a hole are looked at: by strips along x.
	var wide := 0.0
	for b in boxes:
		wide += b.size.x / boxes.size()
	wide = maxf(wide * 2.0, 0.5)
	var strips := {}
	for i in boxes.size():
		for x in range(floori(boxes[i].position.x / wide), floori(boxes[i].end.x / wide) + 1):
			(strips.get_or_add(x, []) as Array).append(i)
	for h in holes:
		var best := -1
		var small := INF
		var q := Areas._inner_point(h)
		for i in strips.get(floori(q.x / wide), []):
			var size: float = sizes[i]
			if size < small and boxes[i].grow(0.001).has_point(q) and Geometry2D.is_point_in_polygon(q, out[i]["outer"]):
				best = i
				small = size
		if best >= 0:
			out[best]["holes"].append(h)
	return out
