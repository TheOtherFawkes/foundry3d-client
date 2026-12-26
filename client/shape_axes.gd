extends RefCounted
# A thing's own axes, for turning and moving it by hand: those of the tightest box around its
# shape, and that box's middle. Many models lie crooked in their file or far from its middle; a
# sheet of paper would then turn about three axes at once, and around a point beside it.
#
#   of(node, key, v)  the place of those axes in the node's own space (its size left out;
#                     v = how much it is stretched in height). Length 1, right-handed, and named
#                     so that they are turned as little as possible from the node's own: what
#                     stands upright keeps its Y pointing up. key = what the shape is known by.
#
# Knows nothing of the GM's builder: whoever moves things with a gizmo can use it.

const Models := preload("res://models.gd")
const POINTS := 20000          # corners looked at in a very detailed model
const FACES := 4000            # and faces
const OUTER := 260             # corners of its hull
const FLAT_SIDES := 0.15       # a turned box is taken when so much more of the surface lies along it
const MOSTLY := 0.5            # and at least this much in all
const CLEARLY := 0.8           # or when it is this much smaller than the straight one ...
const THIN := 0.1              # ... and the thing is flat (its thickness, as a part of its width)
const LONG := 5.0              # ... or long (its length, in widths)
const ALONG := 0.9985          # (within about 3 degrees)

static var _known := {}


static func of(node: Node3D, key: String, v := 1.0) -> Transform3D:
	var k := "%s|%.3f" % [key, v]
	if not _known.has(k):
		if _known.size() > 2000:
			_known.clear()
		_known[k] = _find(node, v)
	return _known[k]


static func _find(node: Node3D, v: float) -> Transform3D:
	var pts := PackedVector3Array()
	var sides: Array = []      # [direction, area]
	_read(node, v, pts, sides)
	if pts.is_empty():
		return Transform3D()
	pts = _outer(pts)
	var straight := Basis()
	var least := _room(pts, straight)
	var best := straight
	var room := least
	for n: Vector3 in _tries(pts, sides):
		var b := _around(pts, n)
		var r := _room(pts, b)
		if r < room * 0.999:
			room = r
			best = b
	for turn in 3:  # the best one, tightened from each of its sides
		var was := room
		for i in 3:
			var b := _around(pts, best[i])
			var r := _room(pts, b)
			if r < room * 0.999:
				room = r
				best = b
		if room == was:
			break
	best = _named(best) if _has_sides(pts, sides, best, room / least) else straight
	var box := _box(pts, best)
	return Transform3D(best, best * box.get_center())


# Whether the turned box shows how the thing was made. The tightest box around a tree or a
# creature leans anyhow: those keep the axes they stand by.
static func _has_sides(pts: PackedVector3Array, sides: Array, b: Basis, part: float) -> bool:
	var flat := _flat(sides, b)
	if part < 0.98 and flat > MOSTLY and flat > _flat(sides, Basis()) + FLAT_SIDES:
		return true
	if part >= CLEARLY:
		return false
	var now := _sorted(_box(pts, b).size)
	var was := _sorted(_box(pts, Basis()).size)
	return (now[0] < now[1] * THIN and was[0] >= was[1] * THIN) or (now[2] > now[1] * LONG and was[2] <= was[1] * LONG)


static func _sorted(s: Vector3) -> Array:
	var out := [s.x, s.y, s.z]
	out.sort()
	return out


# Corners and sides of everything drawn, in the node's own space.
static func _read(node: Node3D, v: float, pts: PackedVector3Array, sides: Array) -> void:
	var list: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		list.append(node)
	var all: Array = []
	var many := 0
	for mi: MeshInstance3D in list:
		if mi.mesh == null or mi.has_meta("dm_mark"):
			continue
		var xf := Transform3D(Basis.from_scale(Vector3(1, v, 1)), Vector3.ZERO) * Models._local_xf(mi, node)
		for i in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(i)
			if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX] == null:
				continue
			all.append([xf, arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_INDEX]])
			many += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var step := maxi(1, ceili(float(many) / POINTS))
	var areas := {}
	for a in all:
		var xf: Transform3D = a[0]
		var from: PackedVector3Array = a[1]
		for i in range(0, from.size(), step):
			pts.append(xf * from[i])
		var order = a[2]
		var indexed: bool = order != null and not (order as PackedInt32Array).is_empty()
		var faces: int = (order.size() if indexed else from.size()) / 3
		for f in range(0, faces, maxi(1, ceili(float(many) / FACES))):
			var p: Vector3 = xf * from[order[f * 3] if indexed else f * 3]
			var q: Vector3 = xf * from[order[f * 3 + 1] if indexed else f * 3 + 1]
			var r: Vector3 = xf * from[order[f * 3 + 2] if indexed else f * 3 + 2]
			var n := (q - p).cross(r - p)
			var area := n.length()
			if area <= 0.0:
				continue
			n /= area
			if n.y < -0.001 or (absf(n.y) <= 0.001 and (n.x < -0.001 or (absf(n.x) <= 0.001 and n.z < 0.0))):
				n = -n
			var k := n.snappedf(0.02)
			if areas.has(k):
				areas[k][0] += n * area
				areas[k][1] += area
			else:
				areas[k] = [n * area, area]
	for k in areas:
		sides.append([(areas[k][0] as Vector3).normalized(), areas[k][1]])
	sides.sort_custom(func(x, y): return x[1] > y[1])


# Only the corners that can touch a box around it.
static func _outer(pts: PackedVector3Array) -> PackedVector3Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	var hull := mesh.create_convex_shape(true, false)
	if hull != null and hull.points.size() >= 3:
		pts = hull.points
	var box := _box(pts, Basis())
	var grid := box.size[box.size.max_axis_index()] / 200.0
	while pts.size() > OUTER and grid > 0.0:  # (a round thing: neighbours count as one)
		var some := {}
		for p in pts:
			some[p.snappedf(grid)] = p
		pts = PackedVector3Array(some.values())
		grid *= 1.5
	return pts


# Directions a side of the box may face: its own axes, the big sides, and the way it is spread out.
static func _tries(pts: PackedVector3Array, sides: Array) -> Array:
	var out: Array = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	for s in sides:
		if out.size() >= 15:
			break
		if out.all(func(o: Vector3): return absf(o.dot(s[0])) < 0.999):
			out.append(s[0])
	var mid := Vector3.ZERO
	for p in pts:
		mid += p / pts.size()
	var long := Vector3(1, 0.7, 0.4)
	for i in 12:
		var next := Vector3.ZERO
		for p in pts:
			next += (p - mid) * (p - mid).dot(long)
		if next.is_zero_approx():
			break
		long = next.normalized()
	out.append(long.normalized())
	return out


# The tightest box with one side facing n.
static func _around(pts: PackedVector3Array, n: Vector3) -> Basis:
	var u := n.cross(Vector3.RIGHT if absf(n.x) < 0.7 else Vector3.UP).normalized()
	var w := n.cross(u)
	var flat := PackedVector2Array()
	for p in pts:
		flat.append(Vector2(p.dot(u), p.dot(w)))
	var hull := Geometry2D.convex_hull(flat)
	var way := Vector2.RIGHT
	var least := INF
	for i in hull.size() - 1:
		var d := (hull[i + 1] - hull[i]).normalized()
		if d == Vector2.ZERO:
			continue
		var lo := Vector2(INF, INF)
		var hi := -lo
		for p in hull:
			var q := Vector2(p.dot(d), p.cross(d))
			lo = lo.min(q)
			hi = hi.max(q)
		var size := (hi - lo).x * (hi - lo).y + (hi - lo).length_squared() * 0.0001
		if size < least:
			least = size
			way = d
	var x := u * way.x + w * way.y
	return Basis(x, n, x.cross(n)).orthonormalized()


static func _box(pts: PackedVector3Array, b: Basis) -> AABB:
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for p in pts:
		var q := p * b  # (seen along b)
		lo = lo.min(q)
		hi = hi.max(q)
	return AABB(lo, hi - lo)


# How much room that box takes. A flat thing has none: a little is added to every side.
static func _room(pts: PackedVector3Array, b: Basis) -> float:
	var s := _box(pts, b).size
	var least := s.length() * 0.01
	return (s.x + least) * (s.y + least) * (s.z + least)


# The part of the surface that lies along the sides of a box.
static func _flat(sides: Array, b: Basis) -> float:
	var all := 0.0
	var along := 0.0
	for s in sides:
		all += s[1]
		var q := ((s[0] as Vector3) * b).abs()
		if q[q.max_axis_index()] > ALONG:
			along += s[1]
	return along / all if all > 0.0 else 0.0


# The same box, its axes named and pointed as near as can be to the thing's own.
static func _named(b: Basis) -> Basis:
	var best := b
	var most := -INF
	for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]:
		var c := Basis()
		for i in 3:
			c[i] = b[order[i]] * (1.0 if b[order[i]][i] >= 0.0 else -1.0)
		if c.determinant() < 0.0:
			var least := 0
			for i in 3:
				if absf(c[i][i]) < absf(c[least][least]):
					least = i
			c[least] = -c[least]
		var sum := c.x.x + c.y.y + c.z.z
		if sum > most + 0.0001:
			most = sum
			best = c
	return best
