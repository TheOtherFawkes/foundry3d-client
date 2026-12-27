extends RefCounted
# Where creatures can walk in the 3D model that is the scene (scene_model.gd), for their ways (pathfind.gd):
# Godot's own navigation mesh (Recast) finds the floors, on every storey, up stairs and slopes, as wide as a
# body needs. pathfind.gd works with flat levels, so its polygons are parted into sheets that have one height
# at every spot, joined by links where one goes over into the next, and round the model into the open land.
# The same questions as carved_ways.gd; its outlines are already in by a body's width.

const Areas := preload("res://areas.gd")
const Models := preload("res://models.gd")
const CELL := 0.05
const TILE := 64.0             # squares: bigger models are worked out in parts
const BORDER := 0.999
const MARGIN := 1.0            # the ground so far around the model belongs to it
const SPREAD := 0.5            # squares between two links along one edge
const HASH := 1.0
const CLOSE := 0.1

var hull                       # scene_model.gd
var sheets: Array = []         # [[polygon, ...], ...]
var outlines: Array = []       # as in carved_ways.gd
var links: Array = []
var _polys: Array = []         # [PackedVector3Array, sheet]
var _at := {}                  # Vector2i -> polygons there
var _rect := Rect2()
var _for = null


func _init(h) -> void:
	hull = h


func update(tree: SceneTree) -> void:
	while _for != _state():
		_for = _state()
		await _work(tree)


func _state() -> Array:
	if hull.is_empty():
		return []
	var t = hull.view.terrain
	return [hull.rev, t.bottom, t.top, 0 if t.bottom == t.top else hash(t.heights)]


func _work(tree: SceneTree) -> void:
	sheets = []
	outlines = []
	links = []
	_polys = []
	_at = {}
	_rect = Rect2()
	if hull.is_empty():
		return
	var box: AABB = hull.box()
	_rect = Rect2(Vector2(box.position.x, box.position.z), Vector2(box.size.x, box.size.z)).grow(MARGIN)
	_rect.position = (_rect.position / CELL).floor() * CELL
	_rect.size = (_rect.size / CELL).ceil() * CELL
	var ground := _ground()
	var faces: PackedVector3Array = hull._faces
	var out: Array = []
	var task := WorkerThreadPool.add_task(func(): out.append(_upwards(faces)))
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	var data := NavigationMeshSourceGeometryData3D.new()
	data.add_faces(out[0], Transform3D.IDENTITY)
	data.add_faces(ground, Transform3D.IDENTITY)
	var tiles := []
	var n := (_rect.size / TILE).ceil().max(Vector2.ONE)
	for x in int(n.x):
		for z in int(n.y):
			var part := Rect2(_rect.position + Vector2(x, z) * TILE, Vector2(TILE, TILE)).intersection(_rect)
			var mesh := NavigationMesh.new()
			mesh.cell_size = CELL
			mesh.cell_height = CELL
			mesh.agent_radius = 0.2  # (whole cells, and a little under a creature's: narrow doors)
			mesh.agent_height = hull.BODY_TOP
			mesh.agent_max_climb = 0.45
			mesh.agent_max_slope = 60.0
			mesh.region_min_size = 4.0
			mesh.edge_max_error = 1.0
			mesh.filter_low_hanging_obstacles = true
			mesh.filter_walkable_low_height_spans = true
			mesh.border_size = BORDER
			var low := minf(box.position.y, hull.view.terrain.bottom) - 1.0
			mesh.filter_baking_aabb = AABB(Vector3(part.position.x - BORDER, low, part.position.y - BORDER),
					Vector3(part.size.x + BORDER * 2.0, box.end.y + 3.0 - low, part.size.y + BORDER * 2.0))
			NavigationServer3D.bake_from_source_geometry_data_async(mesh, data)
			tiles.append(mesh)
	for mesh in tiles:
		while NavigationServer3D.is_baking_navigation_mesh(mesh):
			await tree.process_frame
	out = []
	task = WorkerThreadPool.add_task(func(): out.append(_part(tiles, _rect)))
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	var got: Dictionary = out[0]
	sheets = got["sheets"]
	outlines = got["outlines"]
	links = got["links"]
	_polys = got["polys"]
	_at = got["at"]


# The ground the model stands on, as triangles.
func _ground() -> PackedVector3Array:
	var t = hull.view.terrain
	var out := PackedVector3Array()
	var r := _rect.grow(BORDER + 0.5)
	var flat: bool = t.flat_in(r)
	var step := maxf(r.size.x, r.size.y) if flat else 0.5
	var n := Vector2i((r.size / step).ceil()) if not flat else Vector2i.ONE
	var size := r.size / Vector2(n)
	for x in n.x:
		for z in n.y:
			var c: Array = []
			for q in [Vector2(x, z), Vector2(x + 1, z), Vector2(x + 1, z + 1), Vector2(x, z + 1)]:
				var p: Vector2 = r.position + q * size
				c.append(Vector3(p.x, t.height_at(p.x, p.y), p.y))
			out.append_array(PackedVector3Array([c[0], c[1], c[2], c[0], c[2], c[3]]))
	return out


# Every triangle with its face up: many models have floors that are only seen from below.
static func _upwards(faces: PackedVector3Array) -> PackedVector3Array:
	var out := faces.duplicate()
	for i in range(0, out.size(), 3):
		if (out[i + 2] - out[i]).cross(out[i + 1] - out[i]).y < 0.0:
			var a := out[i + 1]
			out[i + 1] = out[i + 2]
			out[i + 2] = a
	return out


# ---------------- Sheets (in the background) ----------------

static func _part(tiles: Array, rect: Rect2) -> Dictionary:
	# Its corners, the same ones as one.
	var points: Array[Vector3] = []
	var known := {}
	var polys: Array = []      # [corner numbers]
	for mesh: NavigationMesh in tiles:
		var num := PackedInt32Array()
		for v in mesh.get_vertices():
			var key := Vector2i(roundi(v.x / 0.01), roundi(v.z / 0.01))
			var found := -1
			for i in known.get(key, []):
				if absf(points[i].y - v.y) < 0.3:
					found = i
			if found < 0:
				found = points.size()
				points.append(v)
				known.get_or_add(key, []).append(found)
			num.append(found)
		for i in mesh.get_polygon_count():
			var p := PackedInt32Array()
			for q in mesh.get_polygon(i):
				if p.is_empty() or (p[-1] != num[q] and p[0] != num[q]):
					p.append(num[q])
			if p.size() >= 3:
				polys.append(p)
	var by_edge := {}          # Vector2i(lower, higher corner) -> polygons
	for i in polys.size():
		var p: PackedInt32Array = polys[i]
		for k in p.size():
			by_edge.get_or_add(_edge(p[k], p[(k + 1) % p.size()]), []).append(i)
	var flats: Array = polys.map(func(p): return PackedVector2Array(Array(p).map(func(q): return Vector2(points[q].x, points[q].z))))
	var solid: Array = polys.map(func(p): return PackedVector3Array(Array(p).map(func(q): return points[q])))
	# From one polygon to those beside it, as long as none lies over another.
	var of := PackedInt32Array()
	of.resize(polys.size())
	of.fill(-1)
	var sheets: Array = []
	for first in polys.size():
		if of[first] >= 0:
			continue
		var me := sheets.size()
		var mine: Array = []
		var cells := {}
		var todo := [first]
		var refused := {}
		var at := 0
		while at < todo.size():
			var i: int = todo[at]
			at += 1
			if of[i] >= 0 or refused.has(i):
				continue
			var box := Areas.bbox(flats[i])
			var over := false
			for c in _cells(box.grow(CLOSE)):
				for o in cells.get(c, []):
					if _overlap(flats[i], flats[o]) or _over_beside(solid[i], flats[i], solid[o], flats[o]):
						over = true
						break
				if over:
					break
			if over:
				refused[i] = true
				continue
			of[i] = me
			mine.append(i)
			for c in _cells(box):
				cells.get_or_add(c, []).append(i)
			var p: PackedInt32Array = polys[i]
			for k in p.size():
				for o in by_edge[_edge(p[k], p[(k + 1) % p.size()])]:
					if of[o] < 0:
						todo.append(o)
		sheets.append(mine)
	# Their outlines: the edges only one of its polygons has.
	var outlines: Array = []
	var links: Array = []
	var rims: Array = []       # edges nothing is beside: [a, b, sheet]
	for s in sheets.size():
		var next := {}         # corner -> corners after it
		for i in sheets[s]:
			var p: PackedInt32Array = polys[i]
			var turn := range(p.size())
			if Geometry2D.is_polygon_clockwise(flats[i]):
				turn.reverse()
			for k in p.size():
				var a: int = p[turn[k]]
				var b: int = p[turn[(k + 1) % p.size()]]
				var beside: Array = by_edge[_edge(a, b)]
				if beside.any(func(o): return o != i and of[o] == s):
					continue
				next.get_or_add(a, []).append(b)
				if beside.size() < 2:
					rims.append([points[a], points[b], s])
				for o in beside:
					if of[o] > s:
						_link(links, points[a], points[b], s, of[o])
		outlines.append(_loops(next, points))
	# Where two parts of a big model meet, and at its edge into the open land.
	for r in rims:
		var a: Vector3 = r[0]
		var b: Vector3 = r[1]
		for side in 4:
			var axis := side % 2
			var line: float = [rect.position.x, rect.position.y, rect.end.x, rect.end.y][side]
			var ua := a.x if axis == 0 else a.z
			var ub := b.x if axis == 0 else b.z
			if absf(ua - line) < 0.12 and absf(ub - line) < 0.12:
				_link(links, a, b, r[2], -1)
	if tiles.size() > 1:
		_join_tiles(links, rims, rect)
	var at := {}
	var out: Array = []
	for i in polys.size():
		out.append([PackedVector3Array(Array(polys[i]).map(func(q): return points[q])), of[i], flats[i]])
		for c in _cells(Areas.bbox(flats[i])):
			at.get_or_add(c, []).append(i)
	return {"sheets": sheets, "outlines": outlines, "links": links, "polys": out, "at": at}


static func _edge(a: int, b: int) -> Vector2i:
	return Vector2i(mini(a, b), maxi(a, b))


static func _cells(box: Rect2) -> Array:
	var out: Array = []
	for x in range(floori(box.position.x / HASH), floori(box.end.x / HASH) + 1):
		for z in range(floori(box.position.y / HASH), floori(box.end.y / HASH) + 1):
			out.append(Vector2i(x, z))
	return out


static func _overlap(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	for q in Geometry2D.intersect_polygons(a, b):
		var sum := 0.0
		for i in q.size():
			sum += q[i].cross(q[(i + 1) % q.size()])
		if absf(sum) > 0.004:
			return true
	return false


# Side by side on the map, but far above one another: a steep ladder and the floor below its upper half.
# On one sheet one would walk from this to that.
static func _over_beside(a: PackedVector3Array, fa: PackedVector2Array, b: PackedVector3Array, fb: PackedVector2Array) -> bool:
	var high_a := Vector2(INF, -INF)
	var high_b := Vector2(INF, -INF)
	for v in a:
		high_a = Vector2(minf(high_a.x, v.y), maxf(high_a.y, v.y))
	for v in b:
		high_b = Vector2(minf(high_b.x, v.y), maxf(high_b.y, v.y))
	if maxf(high_a.y - high_b.x, high_b.y - high_a.x) < 0.5:
		return false
	for grown in Geometry2D.offset_polygon(fa, CLOSE):
		for q in Geometry2D.intersect_polygons(grown, fb):
			var mid := Vector2.ZERO
			for v in q:
				mid += v / q.size()
			if absf(_height(a, mid) - _height(b, mid)) > 0.5:
				return true
	return false


# Links over the edge a-b from sheet s to sheet t (-1: the open land), a little to each side of it.
static func _link(links: Array, a: Vector3, b: Vector3, s: int, t: int) -> void:
	var flat := Vector2(b.x - a.x, b.z - a.z)
	var n := maxi(1, roundi(flat.length() / SPREAD))
	var out := Vector3(flat.y, 0, -flat.x).normalized()  # (a and b go round s so that its inside is on the left)
	for i in n:
		var p := a.lerp(b, (i + 0.5) / n)
		links.append([p - out * 0.03, s, p + out * (0.03 if t >= 0 else 0.3 + 0.2), t, ""])


# Two parts of a big model: their polygons end at the same line, but not at the same corners.
static func _join_tiles(links: Array, rims: Array, rect: Rect2) -> void:
	var on := {}  # line -> [edge, ...]
	for r in rims:
		for axis in 2:
			var ua: float = r[0].x if axis == 0 else r[0].z
			var ub: float = r[1].x if axis == 0 else r[1].z
			var k := roundf((ua - rect.position[axis]) / TILE)
			var line := rect.position[axis] + k * TILE
			if k > 0.0 and absf(ua - line) < 0.12 and absf(ub - line) < 0.12:
				on.get_or_add(Vector2i(axis, int(k)), []).append(r)
	for l in on:
		var other: int = 1 - l.x
		var along := func(p: Vector3) -> float: return p.x if other == 0 else p.z
		for i in on[l].size():
			for j in i:
				var e: Array = on[l][i]
				var f: Array = on[l][j]
				var lo: float = maxf(minf(along.call(e[0]), along.call(e[1])), minf(along.call(f[0]), along.call(f[1])))
				var hi: float = minf(maxf(along.call(e[0]), along.call(e[1])), maxf(along.call(f[0]), along.call(f[1])))
				if hi - lo < 0.05:
					continue
				var spot := func(x: Array, u: float) -> Vector3:
					var ta: float = along.call(x[0])
					var tb: float = along.call(x[1])
					return x[0].lerp(x[1], (u - ta) / (tb - ta) if absf(tb - ta) > 0.001 else 0.5)
				var n := maxi(1, roundi((hi - lo) / SPREAD))
				for k in n:
					var u := lerpf(lo, hi, (k + 0.5) / n)
					var p: Vector3 = spot.call(e, u)
					var q: Vector3 = spot.call(f, u)
					if absf(p.y - q.y) < 0.5:
						links.append([p, e[2], q, f[2], ""])


static func _loops(next: Dictionary, points: Array[Vector3]) -> Array:
	var out: Array = []
	while not next.is_empty():
		var first: int = next.keys()[0]
		var loop := PackedVector2Array()
		var at := first
		var before := Vector2.ZERO
		while next.has(at):
			var p := Vector2(points[at].x, points[at].z)
			loop.append(p)
			# (where two parts of it touch at one corner: the sharpest turn back stays on this part)
			var best := 0
			for i in range(1, next[at].size()):
				var a: Vector2 = Vector2(points[next[at][best]].x, points[next[at][best]].z) - p
				var b: Vector2 = Vector2(points[next[at][i]].x, points[next[at][i]].z) - p
				if before.angle_to(b) > before.angle_to(a):
					best = i
			var to: int = next[at][best]
			next[at].remove_at(best)
			if next[at].is_empty():
				next.erase(at)
			before = Vector2(points[to].x, points[to].z) - p
			at = to
			if at == first:
				break
		if loop.size() >= 3:
			out.append(loop)
	return out


# ---------------- Asked by pathfind.gd ----------------

static func _height(p: PackedVector3Array, q: Vector2) -> float:
	for i in range(1, p.size() - 1):
		var a := Vector2(p[0].x, p[0].z)
		var b := Vector2(p[i].x, p[i].z)
		var c := Vector2(p[i + 1].x, p[i + 1].z)
		var all := (b - a).cross(c - a)
		if absf(all) < 0.000001:
			continue
		var u := (q - a).cross(c - a) / all
		var v := (b - a).cross(q - a) / all
		if u >= -0.02 and v >= -0.02 and u + v <= 1.02:
			return p[0].y + (p[i].y - p[0].y) * u + (p[i + 1].y - p[0].y) * v
	return p[0].y


# The spot of polygon i that is closest to p.
func _closest(i: int, p: Vector2) -> Vector2:
	var flat: PackedVector2Array = _polys[i][2]
	if Geometry2D.is_point_in_polygon(p, flat):
		return p
	var best := flat[0]
	for k in flat.size():
		var c := Geometry2D.get_closest_point_to_segment(p, flat[k], flat[(k + 1) % flat.size()])
		if c.distance_squared_to(p) < best.distance_squared_to(p):
			best = c
	return best


# [polygon, height] for a body at p whose feet are at y (only those of one sheet, if given).
func _under(p: Vector2, y: float, sheet := -1, reach := 0.6) -> Array:
	var best: Array = []
	var best_d := INF
	for c in _cells(Rect2(p, Vector2.ZERO).grow(reach)):
		for i in _at.get(c, []):
			if sheet >= 0 and _polys[i][1] != sheet:
				continue
			var q := _closest(i, p)
			var far := q.distance_to(p)
			if far > reach:
				continue
			var h := _height(_polys[i][0], q)
			var d := far + (absf(h - y) if sheet < 0 else 0.0)
			if d < best_d and (sheet >= 0 or absf(h - y) < 1.0):
				best_d = d
				best = [i, h]
	return best


func sheet_at(p: Vector2, y: float) -> int:
	if _polys.is_empty() or not _rect.has_point(p):
		return -1
	var got := _under(p, y)
	if got.is_empty():
		return -1
	# On a floor that was built in it?
	var view = hull.view
	for sh in view.shapes + view.grounds:
		if absf(float(sh["y"]) - y) < absf(got[1] - y) - 0.1 and float(sh["y"]) > 0.01 and view.Rooms.inside([sh], p):
			return -1
	return _polys[got[0]][1]


func floor_of(i: int, p: Vector2) -> float:
	var got := _under(p, 0.0, i)
	if got.is_empty():
		got = _under(p, 0.0, i, 3.0)
	if got.is_empty():
		return 0.0
	return hull.view.ground_at(p, got[1] - 0.2)  # (Recast's heights are a cell or two too high)


# The open land goes round it.
func blocked(y: float) -> Array:
	return [PackedVector2Array([_rect.position, Vector2(_rect.end.x, _rect.position.y), _rect.end, Vector2(_rect.position.x, _rect.end.y)])] \
			if _rect.has_area() and y < 0.01 else []
