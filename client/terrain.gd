extends RefCounted
# Terrain: the heights of the ground storey. It has no edge: it grows by itself wherever
# something is built or shaped (cover), and beyond it the ground is flat at 0.
# Scene JSON key "terrain" (a flat scene has none):
#   {"cell": squares between samples, "at": [x, z] of the first sample of block 0,0,
#    "blocks": {"i,j": base64 of a PackedFloat32Array, BLOCK * BLOCK heights, x fastest}}
# with only the blocks that aren't flat at 0. Older scenes have one sheet instead, which
# still loads: {"origin": [x, z], "cell", "w", "h", "heights": base64, w * h heights}.
# Heights are squares above or below level 0. Drawn as two triangles per cell with smooth
# normals (terrain_sheet.gd); height_at samples bilinearly. Buildings standing on it cut
# it away inside them. Whatever changes heights says where (_changed), so that only that
# part is drawn anew.

const Areas := preload("res://areas.gd")
const MAX_HEIGHT := 1000000000.0  # no limit, as scene_view MAX_LEVEL
const BLOCK := 32
const RUN_OUT := 24.0           # squares in which hills at the edge of an older or generated map run out to 0

var origin := Vector2.ZERO      # the first sample (x, z)
var cell := 1.0
var w := 0                      # always whole blocks and one sample more; the outermost samples are 0
var h := 0
var heights := PackedFloat32Array()
var top := 0.0                  # the highest sample (0 if all are lower)
var bottom := 0.0               # the lowest sample (0 if all are higher)
var first := Vector2i.ZERO      # the block that starts at the first sample
var used := Vector2i.ZERO       # samples setup() was asked for
var _normals := PackedVector3Array()  # per sample, made when first needed (zero = not yet)
var _dirty := Rect2i()          # samples changed since take_dirty()
var _ranges := PackedVector2Array()  # lowest and highest in and just around every block
var _saved := {}                # "i,j" -> base64 of that block, or "" (flat); missing = not made yet
var _held := {}                 # sample -> [height, weight] of a levelling stroke


# A flat terrain covering r.
func setup(r: Rect2, cell_size: float) -> void:
	cell = clampf(cell_size, 0.25, 10.0)
	origin = r.position.snapped(Vector2(0.01, 0.01))  # (as it is saved)
	first = Vector2i.ZERO
	used = Vector2i(maxi(2, ceili(r.size.x / cell) + 1), maxi(2, ceili(r.size.y / cell) + 1))
	w = ceili((used.x - 1) / float(BLOCK)) * BLOCK + 1
	h = ceili((used.y - 1) / float(BLOCK)) * BLOCK + 1
	heights = PackedFloat32Array()
	heights.resize(w * h)
	_saved = {}
	_changed()


# Where the first sample of block 0,0 lies.
func _at_zero() -> Vector2:
	return origin - Vector2(first * BLOCK) * cell


# Grows until r lies inside, with room for hills to end. True if it grew.
func cover(r: Rect2) -> bool:
	var size := BLOCK * cell
	var a := ((r.position - _at_zero()) / size - Vector2(0.1, 0.1)).floor()
	var b := ((r.end - _at_zero()) / size + Vector2(0.1, 0.1)).ceil()
	return _grow(Rect2i(Vector2i(a), Vector2i(b - a)))


# Grows to hold these blocks too.
func _grow(blocks: Rect2i) -> bool:
	var have := Rect2i(first, Vector2i(w, h) / BLOCK)
	if have.encloses(blocks):
		return false
	var all := have.merge(blocks)
	var nw := all.size.x * BLOCK + 1
	var nh := all.size.y * BLOCK + 1
	var by := (have.position - all.position) * BLOCK
	var out := PackedFloat32Array()
	out.resize(by.y * nw)
	var left := PackedFloat32Array()
	left.resize(by.x)
	var right := PackedFloat32Array()
	right.resize(nw - w - by.x)
	for j in h:
		out.append_array(left)
		out.append_array(heights.slice(j * w, j * w + w))
		out.append_array(right)
	out.resize(nw * nh)
	var was := _ranges
	_ranges = PackedVector2Array()
	_ranges.resize(all.size.x * all.size.y)
	for j in have.size.y:
		for i in have.size.x:
			_ranges[(j + have.position.y - all.position.y) * all.size.x + i + have.position.x - all.position.x] = was[j * have.size.x + i]
	heights = out
	w = nw
	h = nh
	origin = _at_zero() + Vector2(all.position * BLOCK) * cell
	first = all.position
	_dirty.position += by
	_normals = PackedVector3Array()
	_normals.resize(w * h)
	return true


# Reads scene data; false (and unchanged) when it is missing or bad.
func load_dict(d: Dictionary) -> bool:
	if not _num(d.get("cell")):
		return false
	if d.get("blocks") is Dictionary:
		return _load_blocks(d)
	var o = d.get("origin")
	if not (o is Array and o.size() >= 2 and _num(o[0]) and _num(o[1])):
		return false
	if not (_num(d.get("w")) and _num(d.get("h")) and d.get("heights") is String):
		return false
	var nw := int(d["w"])
	var nh := int(d["h"])
	if nw < 2 or nh < 2:
		return false
	var hs := _floats(d["heights"])
	if hs.size() != nw * nh:
		return false
	cell = clampf(float(d["cell"]), 0.25, 10.0)
	setup(Rect2(float(o[0]), float(o[1]), (nw - 1) * cell - 0.001, (nh - 1) * cell - 0.001), cell)
	for j in nh:
		for i in nw:
			heights[j * w + i] = hs[j * nw + i]
	used = Vector2i(nw, nh)
	run_out()
	return true


func _load_blocks(d: Dictionary) -> bool:
	var o = d.get("at")
	if not (o is Array and o.size() >= 2 and _num(o[0]) and _num(o[1])):
		return false
	var all := {}
	var span := Rect2i()
	for k in d["blocks"]:
		var at := Vector2i(int(str(k).get_slice(",", 0)), int(str(k).get_slice(",", 1)))
		var hs := _floats(d["blocks"][k])
		if hs.size() != BLOCK * BLOCK or maxi(absi(at.x), absi(at.y)) > 100000:
			continue
		span = Rect2i(at, Vector2i.ONE) if all.is_empty() else span.merge(Rect2i(at, Vector2i.ONE))
		all[at] = hs
	cell = clampf(float(d["cell"]), 0.25, 10.0)
	origin = Vector2(float(o[0]), float(o[1]))
	first = Vector2i.ZERO
	setup(Rect2(origin, Vector2.ZERO), cell)
	if all.is_empty():
		return true
	# One block more all round: its slopes go on into the neighbours.
	_grow(span.grow(1))
	for at: Vector2i in all:
		var from := (at - first) * BLOCK
		for j in BLOCK:
			for i in BLOCK:
				heights[(from.y + j) * w + from.x + i] = all[at][j * BLOCK + i]
	_changed()
	return true


static func _floats(text) -> PackedFloat32Array:
	var hs := Marshalls.base64_to_raw(str(text)).to_float32_array()
	for k in hs.size():
		if not is_finite(hs[k]):
			hs[k] = 0.0
	return hs


# {} when all of it is flat at 0.
func to_data() -> Dictionary:
	var blocks := {}
	var n := Vector2i(w, h) / BLOCK
	for j in n.y:
		for i in n.x:
			if _ranges[j * n.x + i] == Vector2.ZERO:
				continue
			var key := "%d,%d" % [first.x + i, first.y + j]
			if not _saved.has(key):
				var part := PackedFloat32Array()
				for row in BLOCK:
					var k := (j * BLOCK + row) * w + i * BLOCK
					part.append_array(heights.slice(k, k + BLOCK))
				_saved[key] = Marshalls.raw_to_base64(part.to_byte_array()) if part.count(0.0) < part.size() else ""
			if _saved[key] != "":
				blocks[key] = _saved[key]
	if blocks.is_empty():
		return {}
	var at := _at_zero()
	return {"at": [snappedf(at.x, 0.01), snappedf(at.y, 0.01)], "cell": cell, "blocks": blocks}


# Hills that reach the edge of the used samples go on beyond it and run out to 0.
func run_out() -> void:
	var n := ceili(RUN_OUT / cell)
	var edge := false
	for i in used.x:
		edge = edge or heights[i] != 0.0 or heights[(used.y - 1) * w + i] != 0.0
	for j in used.y:
		edge = edge or heights[j * w] != 0.0 or heights[j * w + used.x - 1] != 0.0
	if edge:
		var was := first
		cover(Rect2(origin, Vector2(used - Vector2i.ONE) * cell).grow(n * cell))
		var by := (was - first) * BLOCK
		var fade := PackedFloat32Array()
		for d in n + 1:
			fade.append(1.0 - smoothstep(0.0, 1.0, d / float(n)))
		for j in range(-n, used.y + n):
			var cj := clampi(j, 0, used.y - 1)
			for i in range(-n, used.x + n):
				var ci := clampi(i, 0, used.x - 1)
				if ci == i and cj == j:
					continue
				var d := minf(Vector2(i - ci, j - cj).length(), n)
				heights[(j + by.y) * w + i + by.x] = heights[(cj + by.y) * w + ci + by.x] * lerpf(fade[int(d)], fade[mini(int(d) + 1, n)], d - int(d))
	_changed()


# Takes the heights of o (scene data read anew: undo, or the GM's change at a player).
# False when its samples lie elsewhere: then it has to be put in place of this one.
func take(o) -> bool:
	var by: Vector2 = (o._at_zero() - _at_zero()) / (BLOCK * cell)
	if o.cell != cell or not by.is_equal_approx(by.round()):
		return false
	o.first += Vector2i(by.round())
	_grow(Rect2i(o.first, Vector2i(o.w, o.h) / BLOCK))
	o._grow(Rect2i(first, Vector2i(w, h) / BLOCK))
	var r := _differing(heights, o.heights, w, h)
	if r.has_area():
		heights = o.heights.duplicate()
		_changed(r)
	return true


# Flat at 0 everywhere.
func clear() -> void:
	var flat := heights.duplicate()
	flat.fill(0.0)
	var r := _differing(heights, flat, w, h)
	if r.has_area():
		heights = flat
		_changed(r)


# The smallest box of samples outside which both are the same.
static func _differing(all_a: PackedFloat32Array, all_b: PackedFloat32Array, w: int, h: int) -> Rect2i:
	var r := Rect2i()
	for j in h:
		var a := all_a.slice(j * w, j * w + w)
		var b := all_b.slice(j * w, j * w + w)
		if a == b:
			continue
		var i0 := 0
		while a[i0] == b[i0]:
			i0 += 1
		var i1 := w - 1
		while a[i1] == b[i1]:
			i1 -= 1
		var row := Rect2i(i0, j, i1 - i0 + 1, 1)
		r = r.merge(row) if r.has_area() else row
	return r


# Scene patches (dm_mode.gd _scene_diff, rules-bot/bot.js): what makes terrain a into b,
# as {blocks: {key: the new block, or null for one that is flat now}}, or {} when their
# samples lie in different places.
static func difference(a: Dictionary, b: Dictionary) -> Dictionary:
	if not (a.get("blocks") is Dictionary and b.get("blocks") is Dictionary and a.get("at") == b.get("at") and a.get("cell") == b.get("cell")):
		return {}
	var out := {}
	for k in b["blocks"]:
		if a["blocks"].get(k) != b["blocks"][k]:
			out[k] = b["blocks"][k]
	for k in a["blocks"]:
		if not b["blocks"].has(k):
			out[k] = null
	return {"blocks": out}


# Terrain a with the patch p (see difference) in it.
static func patched(a: Dictionary, p: Dictionary) -> Dictionary:
	var out := a.duplicate(true)
	for k in p["blocks"]:
		if p["blocks"][k] == null:
			out["blocks"].erase(k)
		else:
			out["blocks"][k] = p["blocks"][k]
	return out


# The samples changed since the last call.
func take_dirty() -> Rect2i:
	var r := _dirty
	_dirty = Rect2i()
	return r


# The ground whose shape the samples in r have a say in.
func area_of(r: Rect2i) -> Rect2:
	return Rect2(origin + Vector2(r.position - Vector2i.ONE) * cell, Vector2(r.size + Vector2i.ONE) * cell)


func box() -> Rect2:
	return Rect2(origin, Vector2(w - 1, h - 1) * cell)


# The blocks r touches, of those there are.
func blocks_in(r: Rect2) -> Array:
	var a := Vector2i(((r.position - _at_zero()) / (cell * BLOCK)).floor())
	var b := Vector2i(((r.end - _at_zero()) / (cell * BLOCK)).floor())
	var out: Array = []
	for j in range(maxi(a.y, first.y), mini(b.y, first.y + h / BLOCK - 1) + 1):
		for i in range(maxi(a.x, first.x), mini(b.x, first.x + w / BLOCK - 1) + 1):
			out.append(Vector2i(i, j))
	return out


# The one height all of a block has, slopes at its border included, or null.
func level_of(block: Vector2i):
	var at := block - first
	var q := _ranges[at.y * (w / BLOCK) + at.x]
	return q.x if q.x == q.y else null


# True where the ground is flat at 0.
func flat_in(r: Rect2) -> bool:
	if top == 0.0 and bottom == 0.0:
		return true
	return blocks_in(r).all(func(b): return level_of(b) == 0.0)


# Bilinear height at (x, z); 0 beyond the samples (the outermost are 0).
func height_at(x: float, z: float) -> float:
	var fx := clampf((x - origin.x) / cell, 0.0, w - 1.0)
	var fz := clampf((z - origin.y) / cell, 0.0, h - 1.0)
	var i := mini(floori(fx), w - 2)
	var j := mini(floori(fz), h - 2)
	var u := fx - i
	var v := fz - j
	return lerpf(lerpf(_at(i, j), _at(i + 1, j), u), lerpf(_at(i, j + 1), _at(i + 1, j + 1), u), v)


# The same as it is drawn: in two flat triangles per cell.
func drawn_at(p: Vector2) -> float:
	var fx := clampf((p.x - origin.x) / cell, 0.0, w - 1.0)
	var fz := clampf((p.y - origin.y) / cell, 0.0, h - 1.0)
	var i := mini(floori(fx), w - 2)
	var j := mini(floori(fz), h - 2)
	return _surface(p, i, j, fx - i >= fz - j)


# The smooth surface normal at (x, z): sample normals blended bilinearly.
func normal_at(x: float, z: float) -> Vector3:
	var fx := clampf((x - origin.x) / cell, 0.0, w - 1.0)
	var fz := clampf((z - origin.y) / cell, 0.0, h - 1.0)
	var i := mini(floori(fx), w - 2)
	var j := mini(floori(fz), h - 2)
	var u := fx - i
	var v := fz - j
	var a := sample_normal(i, j).lerp(sample_normal(i + 1, j), u)
	var b := sample_normal(i, j + 1).lerp(sample_normal(i + 1, j + 1), u)
	return a.lerp(b, v).normalized()


func sample_normal(i: int, j: int) -> Vector3:
	var k := j * w + i
	if _normals[k] == Vector3.ZERO:
		var i0 := maxi(i - 1, 0)
		var i1 := mini(i + 1, w - 1)
		var j0 := maxi(j - 1, 0)
		var j1 := mini(j + 1, h - 1)
		_normals[k] = Vector3((heights[j * w + i0] - heights[j * w + i1]) / (cell * (i1 - i0)), 1.0,
				(heights[j0 * w + i] - heights[j1 * w + i]) / (cell * (j1 - j0))).normalized()
	return _normals[k]


# Lowest and highest ground over r (samples inside it and its corners), as (min, max).
func range_in(r: Rect2) -> Vector2:
	if flat_in(r):
		return Vector2.ZERO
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
	for j in used.y:
		for i in used.x:
			var v := n.get_noise_2d(origin.x + i * cell, origin.y + j * cell)
			heights[j * w + i] = v
			lo = minf(lo, v)
			hi = maxf(hi, v)
	var span := hi - lo
	for j in used.y:
		for i in used.x:
			var k := j * w + i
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
	cover(Rect2(c, Vector2.ZERO).grow(r + cell * 2.0))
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
		_changed(Rect2i(i0, j0, i1 - i0 + 1, j1 - j0 + 1))
	return changed


# ---------------- Levelling: an area is a circle {c, r} or a box {rect} ----------------

static func area_box(area: Dictionary) -> Rect2:
	return area["rect"] if area.has("rect") else Rect2(area["c"], Vector2.ZERO).grow(area["r"])


# How far p is outside it (0 inside).
static func _outside(area: Dictionary, p: Vector2) -> float:
	if area.has("rect"):
		var r: Rect2 = area["rect"]
		return Vector2(maxf(maxf(r.position.x - p.x, p.x - r.end.x), 0.0), maxf(maxf(r.position.y - p.y, p.y - r.end.y), 0.0)).length()
	return maxf(p.distance_to(area["c"]) - float(area["r"]), 0.0)


func _samples(r: Rect2) -> Rect2i:
	var a := Vector2i(((r.position - origin) / cell).ceil()).clamp(Vector2i.ZERO, Vector2i(w - 1, h - 1))
	var b := Vector2i(((r.end - origin) / cell).floor()).clamp(Vector2i.ZERO, Vector2i(w - 1, h - 1))
	return Rect2i(a, b - a + Vector2i.ONE)


# The lowest and highest ground in it, as (min, max).
func span_of(area: Dictionary) -> Vector2:
	var box := area_box(area)
	var mid := height_at(box.get_center().x, box.get_center().y)
	var out := Vector2(mid, mid)
	var s := _samples(box)
	for j in range(s.position.y, s.end.y):
		for i in range(s.position.x, s.end.x):
			if _outside(area, origin + Vector2(i, j) * cell) <= 0.0:
				out = Vector2(minf(out.x, heights[j * w + i]), maxf(out.y, heights[j * w + i]))
	return out


# A levelling stroke begins: however often it passes, the ground around it fades from
# how it was now.
func begin() -> void:
	_held = {}


# Everything in the area to height y; around it the ground slopes there over `soft`.
# way: -1 only lowers, 1 only raises, 0 both.
func level(area: Dictionary, y: float, soft: float, way := 0) -> bool:
	var box := area_box(area).grow(soft)
	cover(box.grow(cell * 2.0))
	var s := _samples(box)
	var by := first * BLOCK
	var changed := false
	for j in range(s.position.y, s.end.y):
		for i in range(s.position.x, s.end.x):
			var d := _outside(area, origin + Vector2(i, j) * cell)
			var f := 1.0 if d <= 0.0 else (1.0 - smoothstep(0.0, soft, d) if d < soft else 0.0)
			if f <= 0.0:
				continue
			var k := j * w + i
			var key := Vector2i(i, j) + by
			var was: Array = _held.get_or_add(key, [heights[k], 0.0])
			if f <= was[1]:
				continue
			was[1] = f
			var v := lerpf(was[0], y if way == 0 else (minf(was[0], y) if way < 0 else maxf(was[0], y)), f)
			if v != heights[k]:
				heights[k] = v
				changed = true
	if changed:
		_changed(s)
	return changed


# Brings the ground in the area nearer to the average around each spot: by all of it at
# amount 1. A circle fades to its edge, a box over `soft` around it.
func equalize(area: Dictionary, amount: float, soft: float) -> bool:
	var round_one := not area.has("rect")
	var box := area_box(area)
	var size := minf(box.size.x, box.size.y)
	if not round_one:
		box = box.grow(soft)
	var n := maxi(1, roundi(size / 4.0 / cell))  # samples to each side that count
	cover(box.grow((n + 2) * cell))
	var s := _samples(box)
	if s.size.x < 1 or s.size.y < 1:
		return false
	# Running sums, so the average costs the same however wide it is.
	var g := s.grow(n).intersection(Rect2i(0, 0, w, h))
	var tw := g.size.x + 1
	var sums := PackedFloat64Array()
	sums.resize(tw * (g.size.y + 1))
	for j in g.size.y:
		var line := 0.0
		for i in g.size.x:
			line += heights[(g.position.y + j) * w + g.position.x + i]
			sums[(j + 1) * tw + i + 1] = sums[j * tw + i + 1] + line
	var changed := false
	for j in range(s.position.y, s.end.y):
		for i in range(s.position.x, s.end.x):
			var p := origin + Vector2(i, j) * cell
			var f := 0.0
			if round_one:
				f = 1.0 - smoothstep(0.0, 1.0, p.distance_to(area["c"]) / maxf(float(area["r"]), 0.001))
			else:
				var d := _outside(area, p)
				f = 1.0 if d <= 0.0 else (1.0 - smoothstep(0.0, soft, d) if d < soft else 0.0)
			if f <= 0.0:
				continue
			var a := (Vector2i(i, j) - Vector2i(n, n)).max(g.position) - g.position
			var b := (Vector2i(i, j) + Vector2i(n + 1, n + 1)).min(g.end) - g.position
			var mean := (sums[b.y * tw + b.x] - sums[a.y * tw + b.x] - sums[b.y * tw + a.x] + sums[a.y * tw + a.x]) / float((b.x - a.x) * (b.y - a.y))
			var k := j * w + i
			var v := lerpf(heights[k], mean, f * amount)
			if v != heights[k]:
				heights[k] = v
				changed = true
	if changed:
		_changed(s)
	return changed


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
		if flat_in(bb):
			count += int(_put(st, [tri[0], tri[1], tri[2]], [lift, lift, lift], false))
			continue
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


# A foundation: the outline pushed out by `out_d`, as walls from `top` down to `bottom`, facing out.
static func skirt(ring: PackedVector2Array, out_d: float, top_y: float, bottom: float) -> ArrayMesh:
	var outer := ring
	for piece in Geometry2D.offset_polygon(ring, out_d, Geometry2D.JOIN_MITER):
		if not Geometry2D.is_polygon_clockwise(piece):
			outer = piece
			break
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	if Geometry2D.is_polygon_clockwise(outer):
		outer = outer.duplicate()
		outer.reverse()
	for k in outer.size():
		var a := outer[k]
		var b := outer[(k + 1) % outer.size()]
		var d := b - a
		if d.length() < 0.001:
			continue
		var n := Vector3(d.y, 0.0, -d.x).normalized()
		# (Godot's front: corners clockwise as seen from it.)
		var p0 := Vector3(a.x, top_y, a.y)
		var p2 := Vector3(b.x, bottom, b.y)
		verts.append_array([p0, p2, Vector3(b.x, top_y, b.y), p0, Vector3(a.x, bottom, a.y), p2])
		normals.append_array([n, n, n, n, n, n])
	for q in verts:
		uvs.append(Vector2(q.x + q.z, -q.y))
	var mesh := ArrayMesh.new()
	if not verts.is_empty():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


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


# The heights of the samples in r changed (all of them without one).
func _changed(r := Rect2i()) -> void:
	if not r.has_area():
		r = Rect2i(0, 0, w, h)
	_dirty = _dirty.merge(r) if _dirty.has_area() else r
	if _normals.size() != w * h or r.size == Vector2i(w, h):
		_normals = PackedVector3Array()
		_normals.resize(w * h)
	else:
		var g := r.grow(1).intersection(Rect2i(0, 0, w, h))
		for j in range(g.position.y, g.end.y):
			for i in range(g.position.x, g.end.x):
				_normals[j * w + i] = Vector3.ZERO
	var n := Vector2i(w, h) / BLOCK
	_ranges.resize(n.x * n.y)
	for bj in range(maxi(0, (r.position.y - 2) / BLOCK), mini(n.y - 1, (r.end.y + 1) / BLOCK) + 1):
		for bi in range(maxi(0, (r.position.x - 2) / BLOCK), mini(n.x - 1, (r.end.x + 1) / BLOCK) + 1):
			_saved.erase("%d,%d" % [first.x + bi, first.y + bj])
			var lo := INF
			var hi := -INF
			for j in range(maxi(bj * BLOCK - 1, 0), mini((bj + 1) * BLOCK + 2, h)):
				var row := heights.slice(j * w + maxi(bi * BLOCK - 1, 0), j * w + mini((bi + 1) * BLOCK + 2, w))
				if row.count(row[0]) == row.size():
					lo = minf(lo, row[0])
					hi = maxf(hi, row[0])
					continue
				for v in row:
					lo = minf(lo, v)
					hi = maxf(hi, v)
			_ranges[bj * n.x + bi] = Vector2(lo, hi)
	top = 0.0
	bottom = 0.0
	for q in _ranges:
		top = maxf(top, q.y)
		bottom = minf(bottom, q.x)


static func _num(v) -> bool:
	return v is float or v is int
