extends RefCounted
# Shape rooms (roadmap step 7): the DM draws rooms of any shape (rectangles,
# circles, free polygons). Overlapping rooms merge into one: only the outline
# of the merged shape gets walls, so two overlapping circles make one cave.
# A "cut" room takes floor away (a pillar, a pit, a courtyard). Doors are gaps
# cut into the outline walls.
#
# Everything here is plain 2D maths on the ground plane (x, z) using Godot's
# polygon tools (Geometry2D); scene_view.gd turns the result into meshes.

const CIRCLE_SIDES := 28
const MAX_POINTS := 64          # per room
const DOOR_WIDTH := 1.0


# A rectangle between two corners.
static func rect(a: Vector2, b: Vector2) -> PackedVector2Array:
	var lo := Vector2(minf(a.x, b.x), minf(a.y, b.y))
	var hi := Vector2(maxf(a.x, b.x), maxf(a.y, b.y))
	return PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)])


# A circle (many-sided) around `centre` reaching `edge`.
static func circle(centre: Vector2, edge: Vector2) -> PackedVector2Array:
	var r := centre.distance_to(edge)
	var pts := PackedVector2Array()
	var sides := clampi(int(r * 6.0), 10, CIRCLE_SIDES)
	for i in sides:
		var a := TAU * i / sides
		pts.append(snap(centre + Vector2(cos(a), sin(a)) * r))
	return pts


# Points are kept to 1 cm, as saved, so everyone's bumps (seeded from them) match.
static func snap(p: Vector2) -> Vector2:
	return Vector2(snappedf(p.x, 0.01), snappedf(p.y, 0.01))


static func area(p: PackedVector2Array) -> float:
	var s := 0.0
	for i in p.size():
		var a := p[i]
		var b := p[(i + 1) % p.size()]
		s += a.x * b.y - b.x * a.y
	return absf(s) / 2.0


# A copy: what is built keeps its outline when the room's corners are changed in place.
static func _ccw(p: PackedVector2Array) -> PackedVector2Array:
	var r := p.duplicate()
	if Geometry2D.is_polygon_clockwise(p):
		r.reverse()
	return r


static func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	return not Geometry2D.intersect_polygons(a, b).is_empty()


# Adds a hole to a list, merging it with any hole it overlaps.
static func _add_hole(holes: Array, h: PackedVector2Array) -> void:
	var cur := _ccw(h)
	var keep: Array = []
	for o in holes:
		var oc := _ccw(o)
		if _overlap(oc, cur):
			for piece in Geometry2D.merge_polygons(oc, cur):
				if not Geometry2D.is_polygon_clockwise(piece):
					cur = piece
		else:
			keep.append(o)
	keep.append(cur)
	holes.assign(keep)


# Merges rooms in order. rooms: [{pts: PackedVector2Array, cut: bool, ...}].
# Returns [{outer: PackedVector2Array (counter-clockwise), holes: [..], room: index}]
# where room is the earliest room in the shape (its textures are used).
static func merge(rooms: Array) -> Array:
	var shapes: Array = []
	for ri in rooms.size():
		shapes = fold(shapes, rooms[ri], ri)
	return shapes


# One more room. The shapes before stay as they are (those it doesn't touch are passed on).
# at = the last room that made a shape what it is; the shapes are in this order.
static func fold(shapes: Array, room: Dictionary, ri: int) -> Array:
	var p := _ccw(room["pts"])
	if p.size() < 3 or area(p) < 0.05:
		return shapes
	return _cut(shapes, p) if room.get("cut", false) else _add(shapes, p, ri)


static func _box(s: Dictionary) -> Rect2:
	if not s.has("bb"):
		s["bb"] = _bbox(s["outer"])
	return s["bb"]


static func _bbox(p: PackedVector2Array) -> Rect2:
	var r := Rect2(p[0], Vector2.ZERO)
	for q in p:
		r = r.expand(q)
	return r


static func _add(shapes: Array, p: PackedVector2Array, ri: int) -> Array:
	var cur := p
	var bb := _bbox(p)
	var first := ri
	var at := ri
	var holes: Array = []
	var out: Array = []
	var absorbed: Array = []
	for s in shapes:
		if not _box(s).grow(0.01).intersects(bb, true):
			out.append(s)
			continue
		var merged := Geometry2D.merge_polygons(s["outer"], cur)
		# Overlapping, or sharing an edge (rooms drawn side by side join up).
		var outers := merged.filter(func(q): return not Geometry2D.is_polygon_clockwise(q))
		if outers.size() != 1 and not _overlap(s["outer"], cur):
			out.append(s)
			continue
		absorbed.append(s)
		first = mini(first, int(s["room"]))
		at = maxi(at, int(s["at"]))
		for h in s["holes"]:
			holes.append([h, s])  # with the shape it came from
		var biggest := PackedVector2Array()
		if outers.size() == 1:
			biggest = outers[0]
		else:
			for piece in outers:
				if area(piece) > area(biggest):
					biggest = piece
		for piece in merged:
			if Geometry2D.is_polygon_clockwise(piece):
				holes.append([piece, null])  # the merge closed a ring
		if biggest.size() >= 3:
			cur = biggest
			bb = bb.merge(_box(s))
	# The new room fills whatever part of the old holes it covers; a shape
	# that sits wholly inside a hole stays its own island.
	var left: Array = []
	var islands: Array = []
	for entry in holes:
		var pieces: Array = [_ccw(entry[0])]
		var clippers: Array = [{"outer": p, "holes": [], "room": ri}]
		for a in absorbed:
			if not is_same(a, entry[1]):  # a shape's own outline holds its own holes
				clippers.append(a)
		for c in clippers:
			var next: Array = []
			for piece in pieces:
				var parts := Geometry2D.clip_polygons(piece, c["outer"])
				var inside := false
				for part in parts:
					if Geometry2D.is_polygon_clockwise(part):
						inside = true
				if inside:
					# c lies inside this hole: an island (keep the hole whole).
					if not islands.any(func(o): return is_same(o, c)):
						islands.append(c)
					next.append(piece)
				else:
					for part in parts:
						next.append(part)
			pieces = next
		for piece in pieces:
			if area(piece) >= 0.01:
				_add_hole(left, piece)
	for c in islands:
		out.append({"outer": c["outer"], "holes": c["holes"], "room": c["room"], "at": maxi(ri, c["at"])})
	out.append({"outer": cur, "holes": left, "room": first, "at": at})
	return out


static func _cut(shapes: Array, c: PackedVector2Array) -> Array:
	var out: Array = []
	for s in shapes:
		if not _box(s).intersects(_bbox(c), true) or not _overlap(s["outer"], c):
			out.append(s)
			continue
		var outers: Array = []
		var new_holes: Array = []
		for piece in Geometry2D.clip_polygons(s["outer"], c):
			if Geometry2D.is_polygon_clockwise(piece):
				new_holes.append(piece)
			elif area(piece) >= 0.05:
				outers.append(piece)
		for o in outers:
			var holes: Array = []
			for h in s["holes"] + new_holes:
				var hc := _ccw(h)
				if Geometry2D.is_point_in_polygon(hc[0], o) or _overlap(hc, o):
					# Only the part of an old hole that is still inside this piece.
					for part in Geometry2D.intersect_polygons(hc, o):
						if not Geometry2D.is_polygon_clockwise(part):
							_add_hole(holes, part)
			out.append({"outer": o, "holes": holes, "room": s["room"], "at": s["at"]})
	return out


# True when a ground point is on the floor of a merged shape.
static func inside(shapes: Array, p: Vector2) -> bool:
	for s in shapes:
		if Geometry2D.is_point_in_polygon(p, s["outer"]):
			var in_hole := false
			for h in s["holes"]:
				if Geometry2D.is_point_in_polygon(p, h):
					in_hole = true
					break
			if not in_hole:
				return true
	return false


# Triangles (as a flat list of points, three per triangle) covering a shape.
# Holes are joined to the outline by a thin cut so one polygon remains.
static func triangulate(shape: Dictionary) -> PackedVector2Array:
	var poly: PackedVector2Array = shape["outer"]
	# Holes furthest right first (the usual order), each bridge checked
	# against every hole so no cut crosses one.
	var holes: Array = shape["holes"].duplicate()
	holes.sort_custom(func(a, b): return _max_x(a) > _max_x(b))
	for h in holes:
		poly = _bridge(poly, h, holes)
	var idx := Geometry2D.triangulate_polygon(poly)
	var out := PackedVector2Array()
	for i in idx:
		out.append(poly[i])
	# Check the triangles cover the right area; if not, use the sturdy way.
	var want := area(shape["outer"])
	for h in shape["holes"]:
		want -= area(h)
	if idx.is_empty() or absf(_tri_area(out) - want) > maxf(0.02, want * 0.01):
		return _fallback(shape)
	return out


static func _max_x(p: PackedVector2Array) -> float:
	var m := -INF
	for q in p:
		m = maxf(m, q.x)
	return m


static func _tri_area(t: PackedVector2Array) -> float:
	var s := 0.0
	for i in range(0, t.size() - 2, 3):
		s += absf((t[i + 1] - t[i]).cross(t[i + 2] - t[i])) / 2.0
	return s


static func _bridge(outer: PackedVector2Array, hole: PackedVector2Array, all_holes: Array) -> PackedVector2Array:
	var h := hole.duplicate()
	if not Geometry2D.is_polygon_clockwise(h):
		h.reverse()  # a hole runs the other way round
	var hi := 0
	for i in h.size():
		if h[i].x > h[hi].x:
			hi = i
	var best := -1
	var best_d := INF
	for i in outer.size():
		var d := outer[i].distance_squared_to(h[hi])
		if d < best_d and not _crosses(outer, h[hi], outer[i]) and not all_holes.any(func(o): return _crosses(o, h[hi], outer[i])):
			best_d = d
			best = i
	if best < 0:
		for i in outer.size():
			var d := outer[i].distance_squared_to(h[hi])
			if d < best_d:
				best_d = d
				best = i
	var out := PackedVector2Array()
	for i in best + 1:
		out.append(outer[i])
	for k in h.size() + 1:
		out.append(h[(hi + k) % h.size()])
	for i in range(best, outer.size()):
		out.append(outer[i])
	return out


static func _crosses(poly: PackedVector2Array, a: Vector2, b: Vector2) -> bool:
	for i in poly.size():
		var p := poly[i]
		var q := poly[(i + 1) % poly.size()]
		if p.is_equal_approx(b) or q.is_equal_approx(b) or p.is_equal_approx(a) or q.is_equal_approx(a):
			continue
		if Geometry2D.segment_intersects_segment(a, b, p, q) != null:
			return true
	return false


# The sturdy way: cut the shape into squares, each square's piece has no
# holes (holes smaller than a square are skipped), triangulate each piece.
static func _fallback(shape: Dictionary) -> PackedVector2Array:
	var r := Rect2(shape["outer"][0], Vector2.ZERO)
	for q in shape["outer"]:
		r = r.expand(q)
	var cell := maxf(1.0, sqrt(r.get_area() / 4000.0))
	var out := PackedVector2Array()
	var y := floorf(r.position.y)
	while y < r.end.y:
		var x := floorf(r.position.x)
		while x < r.end.x:
			var sq := PackedVector2Array([Vector2(x, y), Vector2(x + cell, y), Vector2(x + cell, y + cell), Vector2(x, y + cell)])
			var pieces: Array = []
			for piece in Geometry2D.intersect_polygons(sq, shape["outer"]):
				if not Geometry2D.is_polygon_clockwise(piece):
					pieces.append(piece)
			for h in shape["holes"]:
				var next: Array = []
				for piece in pieces:
					for part in Geometry2D.clip_polygons(piece, _ccw(h)):
						if not Geometry2D.is_polygon_clockwise(part):
							next.append(part)
				pieces = next
			for piece in pieces:
				var idx := Geometry2D.triangulate_polygon(piece)
				for i in idx:
					out.append(piece[i])
			x += cell
		y += cell
	return out


# The wall pieces along every outline and hole edge, leaving gaps for doors.
# Returns [[a, b], ...] as Vector2 pairs.
static func wall_segments(shapes: Array, doors: Array) -> Array:
	var segs: Array = []
	for s in shapes:
		var rings: Array = [s["outer"]]
		rings.append_array(s["holes"])
		for ring in rings:
			for i in ring.size():
				_door_cut(ring[i], ring[(i + 1) % ring.size()], doors, segs)
	return segs


static func _door_cut(a: Vector2, b: Vector2, doors: Array, segs: Array) -> void:
	var length := a.distance_to(b)
	if length < 0.01:
		return
	var dir := (b - a) / length
	var gaps: Array = []
	for d in doors:
		var dv: Vector2 = d
		var t := (dv - a).dot(dir)
		var off := absf((dv - a).cross(dir))
		if off < 0.35 and t > -DOOR_WIDTH / 2.0 and t < length + DOOR_WIDTH / 2.0:
			gaps.append([t - DOOR_WIDTH / 2.0, t + DOOR_WIDTH / 2.0])
	gaps.sort_custom(func(x, y): return x[0] < y[0])
	var start := 0.0
	for g in gaps:
		if g[0] > start + 0.05:
			segs.append([a + dir * start, a + dir * minf(g[0], length)])
		start = maxf(start, g[1])
	if start < length - 0.05:
		segs.append([a + dir * start, b])


# The point on the nearest wall edge to `p` (for placing a door), or null if
# no edge is within `reach`.
static func nearest_edge_point(shapes: Array, p: Vector2, reach: float):
	var best = null
	var best_d := reach
	for s in shapes:
		var rings: Array = [s["outer"]]
		rings.append_array(s["holes"])
		for ring in rings:
			for i in ring.size():
				var q := Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % ring.size()])
				var d := q.distance_to(p)
				if d < best_d:
					best_d = d
					best = q
	return best
