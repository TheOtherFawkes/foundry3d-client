extends RefCounted
# Terrain (phase B): a heightmap under storey 0 of a scene. Scene JSON key "terrain":
#   {"origin": [x, z], "cell": squares between samples, "w": samples along x,
#    "h": samples along z, "heights": base64 of a PackedFloat32Array, w * h, x fastest}
# Heights are squares above or below level 0. Scenes without the key have no
# terrain and stay flat. Drawn as two triangles per cell with smooth normals;
# height_at samples bilinearly. Buildings standing on it cut it away inside them.

const Areas := preload("res://areas.gd")
const MAX_SAMPLES := 512        # per side
const MAX_HEIGHT := 40.0        # as scene_view MAX_LEVEL

var origin := Vector2.ZERO      # the first sample (x, z)
var cell := 1.0
var w := 0
var h := 0
var heights := PackedFloat32Array()
var top := 0.0                  # the highest sample (0 if all are lower)
var bottom := 0.0               # the lowest sample (0 if all are higher)
var _normals := PackedVector3Array()  # per sample, made when first needed


# A flat terrain covering r.
func setup(r: Rect2, cell_size: float) -> void:
	cell = clampf(cell_size, 0.25, 10.0)
	origin = r.position
	w = clampi(ceili(r.size.x / cell) + 1, 2, MAX_SAMPLES)
	h = clampi(ceili(r.size.y / cell) + 1, 2, MAX_SAMPLES)
	heights = PackedFloat32Array()
	heights.resize(w * h)
	heights.fill(0.0)
	_changed()


# Reads scene data; false (and unchanged) when it is missing or bad.
func load_dict(d: Dictionary) -> bool:
	var o = d.get("origin")
	if not (o is Array and o.size() >= 2 and _num(o[0]) and _num(o[1])):
		return false
	if not (_num(d.get("cell")) and _num(d.get("w")) and _num(d.get("h")) and d.get("heights") is String):
		return false
	var nw := int(d["w"])
	var nh := int(d["h"])
	if nw < 2 or nh < 2 or nw > MAX_SAMPLES or nh > MAX_SAMPLES:
		return false
	var hs := Marshalls.base64_to_raw(str(d["heights"])).to_float32_array()
	if hs.size() != nw * nh:
		return false
	for k in hs.size():
		hs[k] = clampf(hs[k], -MAX_HEIGHT, MAX_HEIGHT) if is_finite(hs[k]) else 0.0
	origin = Vector2(clampf(float(o[0]), -2000.0, 2000.0), clampf(float(o[1]), -2000.0, 2000.0))
	cell = clampf(float(d["cell"]), 0.25, 10.0)
	w = nw
	h = nh
	heights = hs
	_changed()
	return true


func to_data() -> Dictionary:
	return {"origin": [snappedf(origin.x, 0.01), snappedf(origin.y, 0.01)], "cell": cell, "w": w, "h": h,
		"heights": Marshalls.raw_to_base64(heights.to_byte_array())}


func contains(p: Vector2) -> bool:
	return p.x >= origin.x and p.y >= origin.y and p.x <= origin.x + (w - 1) * cell and p.y <= origin.y + (h - 1) * cell


# Bilinear height at (x, z); outside the grid, the nearest edge's.
func height_at(x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / cell, 0.0, w - 1.0)
	var fz := clampf((z - origin.y) / cell, 0.0, h - 1.0)
	var i := mini(floori(fx), w - 2)
	var j := mini(floori(fz), h - 2)
	var u := fx - i
	var v := fz - j
	return lerpf(lerpf(_at(i, j), _at(i + 1, j), u), lerpf(_at(i, j + 1), _at(i + 1, j + 1), u), v)


# The smooth surface normal at (x, z): sample normals blended bilinearly.
func normal_at(x: float, z: float) -> Vector3:
	_ensure_normals()
	var fx := clampf((x - origin.x) / cell, 0.0, w - 1.0)
	var fz := clampf((z - origin.y) / cell, 0.0, h - 1.0)
	var i := mini(floori(fx), w - 2)
	var j := mini(floori(fz), h - 2)
	var u := fx - i
	var v := fz - j
	var a := _normals[j * w + i].lerp(_normals[j * w + i + 1], u)
	var b := _normals[(j + 1) * w + i].lerp(_normals[(j + 1) * w + i + 1], u)
	return a.lerp(b, v).normalized()


# Lowest and highest ground over r (samples inside it and its corners), as (min, max).
func range_in(r: Rect2) -> Vector2:
	var lo := INF
	var hi := -INF
	for q in [r.position, r.end, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y)]:
		var y := height_at(q.x, q.y)
		lo = minf(lo, y)
		hi = maxf(hi, y)
	var i0 := maxi(ceili((r.position.x - origin.x) / cell), 0)
	var i1 := mini(floori((r.end.x - origin.x) / cell), w - 1)
	var j0 := maxi(ceili((r.position.y - origin.y) / cell), 0)
	var j1 := mini(floori((r.end.y - origin.y) / cell), h - 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			lo = minf(lo, heights[j * w + i])
			hi = maxf(hi, heights[j * w + i])
	return Vector2(lo, hi)


# Seeded smooth hills: heights from 0 to amp, features about `size` across.
func fill_noise(seed: int, amp: float, size: float) -> void:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 1.0 / maxf(size, 0.5)
	n.fractal_octaves = 3
	var lo := INF
	var hi := -INF
	for j in h:
		for i in w:
			var v := n.get_noise_2d(origin.x + i * cell, origin.y + j * cell)
			heights[j * w + i] = v
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var span := hi - lo
	for k in heights.size():
		heights[k] = clampf((heights[k] - lo) / span * amp, 0.0, MAX_HEIGHT) if span > 0.000001 else 0.0
	_changed()


# Level ground at y over r, blending smoothly back into the old ground over `falloff`.
func flatten(r: Rect2, y: float, falloff: float) -> void:
	for j in h:
		for i in w:
			var p := origin + Vector2(i, j) * cell
			var d := Vector2(maxf(maxf(r.position.x - p.x, p.x - r.end.x), 0.0),
					maxf(maxf(r.position.y - p.y, p.y - r.end.y), 0.0)).length()
			var k := j * w + i
			if d <= 0.0:
				heights[k] = y
			elif d < falloff:
				heights[k] = lerpf(y, heights[k], smoothstep(0.0, falloff, d))
	_changed()


# Raises (amount > 0) or lowers the ground within `radius` of c, most in the
# middle, fading smoothly to nothing at the edge. True if anything changed.
func brush(c: Vector2, radius: float, amount: float) -> bool:
	var r := maxf(radius, cell * 0.5)
	var i0 := maxi(floori((c.x - r - origin.x) / cell), 0)
	var i1 := mini(ceili((c.x + r - origin.x) / cell), w - 1)
	var j0 := maxi(floori((c.y - r - origin.y) / cell), 0)
	var j1 := mini(ceili((c.y + r - origin.y) / cell), h - 1)
	var changed := false
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var d := (origin + Vector2(i, j) * cell).distance_to(c)
			if d >= r:
				continue
			var f := 1.0 - d / r
			f = f * f * (3.0 - 2.0 * f)
			var k := j * w + i
			var v := clampf(heights[k] + amount * f, -MAX_HEIGHT, MAX_HEIGHT)
			if v != heights[k]:
				heights[k] = v
				changed = true
	if changed:
		_changed()
	return changed


# The terrain surface, cut away inside layers ([{outer, holes, key, bb}]).
func build_mesh(layers: Array) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for j in h - 1:
		for i in w - 1:
			var cb := Rect2(origin + Vector2(i, j) * cell, Vector2(cell, cell))
			var hit: Array = []
			for l in layers:
				if (l["bb"] as Rect2).intersects(cb):
					hit.append(l)
			for half in 2:
				var tri := _half_tri(i, j, half == 1)
				var keep: PackedVector2Array = tri if hit.is_empty() else Areas.partition(tri, hit, "keep").get("keep", PackedVector2Array())
				for t in range(0, keep.size() - 2, 3):
					count += int(_emit(st, keep[t], keep[t + 1], keep[t + 2], i, j, half == 1, 0.0))
	return st.commit() if count > 0 else ArrayMesh.new()


# Flat triangles (x, z) laid onto the surface, `lift` above it; outside the grid, at lift.
func drape(tris: PackedVector2Array, lift: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	var grid := Rect2(origin, Vector2(w - 1, h - 1) * cell)
	var gpoly := PackedVector2Array([grid.position, Vector2(grid.end.x, grid.position.y), grid.end, Vector2(grid.position.x, grid.end.y)])
	for t in range(0, tris.size() - 2, 3):
		var tri := PackedVector2Array([tris[t], tris[t + 1], tris[t + 2]])
		var bb := Rect2(tri[0], Vector2.ZERO).expand(tri[1]).expand(tri[2])
		if not grid.encloses(bb):
			for piece in Geometry2D.clip_polygons(tri, gpoly):
				if Geometry2D.is_polygon_clockwise(piece):
					continue  # a hole: only when the triangle surrounds the whole grid
				var idx := Geometry2D.triangulate_polygon(piece)
				for k in range(0, idx.size() - 2, 3):
					count += int(_put(st, [piece[idx[k]], piece[idx[k + 1]], piece[idx[k + 2]]], [lift, lift, lift], false))
		if not grid.intersects(bb):
			continue
		var i0 := clampi(floori((bb.position.x - origin.x) / cell), 0, w - 2)
		var i1 := clampi(floori((bb.end.x - origin.x) / cell), 0, w - 2)
		var j0 := clampi(floori((bb.position.y - origin.y) / cell), 0, h - 2)
		var j1 := clampi(floori((bb.end.y - origin.y) / cell), 0, h - 2)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				for half in 2:
					for piece in Geometry2D.intersect_polygons(tri, _half_tri(i, j, half == 1)):
						var idx := Geometry2D.triangulate_polygon(piece)
						for k in range(0, idx.size() - 2, 3):
							count += int(_emit(st, piece[idx[k]], piece[idx[k + 1]], piece[idx[k + 2]], i, j, half == 1, lift))
	return st.commit() if count > 0 else ArrayMesh.new()


# A static body with the heights (movement itself uses scene_view.ground_at).
func collision_body() -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := HeightMapShape3D.new()
	shape.map_width = w
	shape.map_depth = h
	shape.map_data = heights
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.scale = Vector3(cell, 1.0, cell)
	body.add_child(cs)
	body.position = Vector3(origin.x + (w - 1) * cell / 2.0, 0.0, origin.y + (h - 1) * cell / 2.0)
	return body


# A foundation: the outline pushed out by `out_d`, as walls from `top` down to `bottom`, facing out.
static func skirt(ring: PackedVector2Array, out_d: float, top_y: float, bottom: float) -> ArrayMesh:
	var outer := ring
	for piece in Geometry2D.offset_polygon(ring, out_d, Geometry2D.JOIN_MITER):
		if not Geometry2D.is_polygon_clockwise(piece):
			outer = piece
			break
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count := 0
	for k in outer.size():
		var a := outer[k]
		var b := outer[(k + 1) % outer.size()]
		var d := b - a
		if d.length() < 0.001:
			continue
		var n2 := Vector2(d.y, -d.x).normalized()
		if Geometry2D.is_point_in_polygon((a + b) / 2.0 + n2 * 0.01, outer):
			n2 = -n2
		var n := Vector3(n2.x, 0.0, n2.y)
		var p0 := Vector3(a.x, top_y, a.y)
		var p1 := Vector3(b.x, top_y, b.y)
		var p2 := Vector3(b.x, bottom, b.y)
		var p3 := Vector3(a.x, bottom, a.y)
		_face(st, p0, p1, p2, n)
		_face(st, p0, p2, p3, n)
		count += 2
	return st.commit() if count > 0 else ArrayMesh.new()


# One triangle facing n (Godot's front: corners clockwise as seen from it).
static func _face(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	var order := [a, c, b] if (b - a).cross(c - a).dot(n) > 0.0 else [a, b, c]
	st.set_normal(n)
	for q in order:
		st.set_uv(Vector2(q.x + q.z, -q.y))
		st.add_vertex(q)


func _at(i: int, j: int) -> float:
	return heights[clampi(j, 0, h - 1) * w + clampi(i, 0, w - 1)]


# Cell (i, j)'s triangle: upper = the half with u >= v (corners 00, 10, 11), else 00, 11, 01.
func _half_tri(i: int, j: int, upper: bool) -> PackedVector2Array:
	var p00 := origin + Vector2(i, j) * cell
	var p11 := p00 + Vector2(cell, cell)
	if upper:
		return PackedVector2Array([p00, p00 + Vector2(cell, 0.0), p11])
	return PackedVector2Array([p00, p11, p00 + Vector2(0.0, cell)])


# The height of cell (i, j)'s triangle (the drawn surface) at p.
func _surface(p: Vector2, i: int, j: int, upper: bool) -> float:
	var u := clampf((p.x - origin.x) / cell - i, 0.0, 1.0)
	var v := clampf((p.y - origin.y) / cell - j, 0.0, 1.0)
	var h00 := _at(i, j)
	var h11 := _at(i + 1, j + 1)
	if upper:
		var h10 := _at(i + 1, j)
		return h00 + u * (h10 - h00) + v * (h11 - h10)
	var h01 := _at(i, j + 1)
	return h00 + v * (h01 - h00) + u * (h11 - h01)


func _emit(st: SurfaceTool, a: Vector2, b: Vector2, c: Vector2, i: int, j: int, upper: bool, lift: float) -> bool:
	return _put(st, [a, b, c], [_surface(a, i, j, upper) + lift, _surface(b, i, j, upper) + lift, _surface(c, i, j, upper) + lift], true)


# A triangle facing up; smooth: normals from the terrain, else straight up.
func _put(st: SurfaceTool, pts: Array, ys: Array, smooth: bool) -> bool:
	var vs: Array = []
	for k in 3:
		vs.append(Vector3(pts[k].x, ys[k], pts[k].y))
	var cr: Vector3 = (vs[1] - vs[0]).cross(vs[2] - vs[0])
	if cr.length_squared() < 1e-12:
		return false
	var order := [0, 2, 1] if cr.y > 0.0 else [0, 1, 2]
	for k in order:
		st.set_normal(normal_at(pts[k].x, pts[k].y) if smooth else Vector3.UP)
		st.set_uv(pts[k])
		st.add_vertex(vs[k])
	return true


func _ensure_normals() -> void:
	if _normals.size() == w * h:
		return
	_normals.resize(w * h)
	for j in h:
		for i in w:
			var dx := (_at(i + 1, j) - _at(i - 1, j)) / (cell * float(mini(i + 1, w - 1) - maxi(i - 1, 0)))
			var dz := (_at(i, j + 1) - _at(i, j - 1)) / (cell * float(mini(j + 1, h - 1) - maxi(j - 1, 0)))
			_normals[j * w + i] = Vector3(-dx, 1.0, -dz).normalized()


func _changed() -> void:
	_normals = PackedVector3Array()
	top = 0.0
	bottom = 0.0
	for v in heights:
		top = maxf(top, v)
		bottom = minf(bottom, v)


static func _num(v) -> bool:
	return v is float or v is int
