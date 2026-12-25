extends Node3D
# Caves dug out of solid rock (child of SceneView, `view.rock`): floors and ceilings can be
# any shape, passages can cross over and under each other.
#
# The rock is a field: for every half square (CELL) one byte says how far that point is from
# the rock's surface, above 128 = air, up to one square each way. Rock nobody dug near is not
# kept at all. Only the surface between air and rock is drawn, and only that surface stops
# bodies, sight and light, from both sides: rooms and open ground right beside, above or below
# a cave stay as they are, and an opening is a hole in a skin. From above one looks in (faces are seen from inside,
# scene_view.gd show_roofs). Kept in blocks of 16 x 16 x 16; a change makes only the meshes
# of the blocks it touches anew, on other threads ("surface nets").
# Walking, sight, light and creatures' ways ask the field, never the mesh.
#
# Scene JSON "rock" (a scene without a carved cave has none):
#   {"blocks": {"i,j,k": base64 of 4096 bytes, deflated; x fastest, then y, then z},
#    "w": texture of walls and ceilings, "f": texture of floors,
#    "open": [[x, y, z, r], ...] where the crust is open to what is outside}
# A cave can't go below 0, like the ground. Tools: dm_carve.gd; generated ones: from_rooms().

const N := 16
const CELL := 0.5               # squares between two samples
const ZERO := 128               # the surface; above it is air
const LOWEST := 0.06            # no floor lower than this: the ground storey's ground lies at 0
const BIAS := 1 << 20           # makes numbers positive before they are divided
const FEET := [0.5, 0.95]       # heights above the feet at which a body has to fit
const LOW := 1.5                # a cave's floor up to this far above the ground belongs to the ground storey
const STOREY := 1.5             # squares between the levels one builds on in a sloping cave (levels, cells)
const KNEE := 0.4               # how much the floor may rise from one column to the next to be one way
const OVER := 0.7               # outside, feet may be on a floor a cave's ceiling pokes through a little: tested from here up
const ROUND: Array[Vector3] = [Vector3(1, 0, 0), Vector3(0.924, 0, 0.383), Vector3(0.707, 0, 0.707), Vector3(0.383, 0, 0.924),
		Vector3(0, 0, 1), Vector3(-0.383, 0, 0.924), Vector3(-0.707, 0, 0.707), Vector3(-0.924, 0, 0.383),
		Vector3(-1, 0, 0), Vector3(-0.924, 0, -0.383), Vector3(-0.707, 0, -0.707), Vector3(-0.383, 0, -0.924),
		Vector3(0, 0, -1), Vector3(0.383, 0, -0.924), Vector3(0.707, 0, -0.707), Vector3(0.924, 0, -0.383)]
const FLAT := 0.6               # normals steeper up than this are floor: openings leave it
const SHEETS := 1.0e7           # pathfind.gd: levels from here on are floors of a cave
const Areas := preload("res://areas.gd")

var view
var blocks := {}                # Vector3i -> PackedByteArray, N * N * N samples
var w := {}                     # texture specs ({} = plain)
var f := {}
var open: Array = []            # [[Vector3, radius], ...]
var rev := 0                    # changes with every change
var _text := {}                 # block -> what is saved of it, made when needed
var _span := {}                 # Vector2i (block column) -> Vector2i(lowest, highest block)
var _cols := {}                 # Vector2i (sample column) -> its floors and ceilings (_col)
var _box := AABB()              # around all blocks
var _nodes := {}                # block -> MeshInstance3D
var _dirty := {}                # blocks whose mesh has to be made anew
var _jobs := {}                 # block -> [task, where the result goes]
var _through := false           # one looks in from above


func setup(owner_view) -> void:
	view = owner_view


func is_empty() -> bool:
	return blocks.is_empty()


func clear() -> void:
	_wait()
	for n in _nodes.values():
		n.queue_free()
	_nodes = {}
	_dirty = {}
	blocks = {}
	open = []
	w = {}
	f = {}
	_text = {}
	_forget_shape()


func _forget_shape() -> void:
	rev += 1
	_cols = {}
	_span = {}
	_box = AABB()
	for b: Vector3i in blocks:
		_known(b)


func _known(b: Vector3i) -> void:
	var c := Vector2i(b.x, b.z)
	var s: Vector2i = _span.get(c, Vector2i(b.y, b.y))
	_span[c] = Vector2i(mini(s.x, b.y), maxi(s.y, b.y))
	var box := AABB(Vector3(b * N) * CELL, Vector3.ONE * N * CELL)
	_box = _box.merge(box) if _box.has_volume() else box


# ---------------- Scene data ----------------

func to_data(pal: Callable) -> Dictionary:
	if blocks.is_empty():
		return {}
	var out := {}
	var keys := blocks.keys()
	keys.sort()
	for b: Vector3i in keys:
		if not _text.has(b):
			_text[b] = Marshalls.raw_to_base64((blocks[b] as PackedByteArray).compress(FileAccess.COMPRESSION_DEFLATE))
		out["%d,%d,%d" % [b.x, b.y, b.z]] = _text[b]
	return {"blocks": out, "w": pal.call(w), "f": pal.call(f),
			"open": open.map(func(o): return [snappedf(o[0].x, 0.01), snappedf(o[0].y, 0.01), snappedf(o[0].z, 0.01), snappedf(o[1], 0.01)])}


static func _key(text: String) -> Variant:
	var p := text.split(",")
	return Vector3i(int(p[0]), int(p[1]), int(p[2])) if p.size() == 3 and p[0].is_valid_int() and p[1].is_valid_int() and p[2].is_valid_int() else null


static func _bytes(text) -> PackedByteArray:
	var got := Marshalls.base64_to_raw(text).decompress(N * N * N, FileAccess.COMPRESSION_DEFLATE) if text is String and text != "" else PackedByteArray()
	return got if got.size() == N * N * N else PackedByteArray()


# Another scene, an undone step, or the GM's changes at the players: what is the same stays.
func load_data(d, spec_at: Callable) -> void:
	var new: Dictionary = d["blocks"] if d is Dictionary and d.get("blocks") is Dictionary else {}
	var want := {}
	for k in new:
		var b = _key(str(k))
		if b != null and new[k] is String:
			want[b] = new[k]
	var had_open := open
	open = []
	for o in d["open"] if d is Dictionary and d.get("open") is Array else []:
		if o is Array and o.size() >= 4 and o.all(func(v): return v is float or v is int):
			open.append([Vector3(o[0], o[1], o[2]), maxf(float(o[3]), 0.05)])
	for o in had_open + open:
		if not (had_open.has(o) and open.has(o)):
			_mark(_samples(AABB(o[0], Vector3.ZERO).grow(o[1])))
	for b in blocks.keys():
		if not want.has(b):
			blocks.erase(b)
			_text.erase(b)
			_mark_block(b)
	for b in want:
		if _text.get(b) == want[b]:
			continue
		var got := _bytes(want[b])
		if got.is_empty():
			continue
		blocks[b] = got
		_text[b] = want[b]
		_mark_block(b)
	var nw: Dictionary = spec_at.call([d.get("w", -1)], 0) if d is Dictionary else {}
	var nf: Dictionary = spec_at.call([d.get("f", -1)], 0) if d is Dictionary else {}
	if nw != w or nf != f:
		set_looks(nw, nf)
	if not _dirty.is_empty():
		_forget_shape()


# Whether two versions of a scene have other caves (the same texture can have another number).
func differs(old: Dictionary, data: Dictionary) -> bool:
	if old.get("rock") != data.get("rock"):
		return true
	return data.has("rock") and old.get("textures") != data.get("textures")


# Patches (dm_mode.gd _scene_diff) go block by block, as the terrain's.
static func difference(a: Dictionary, b: Dictionary) -> Dictionary:
	for k in ["w", "f", "open"]:
		if a.get(k) != b.get(k):
			return {}
	var out := {}
	for k in b["blocks"]:
		if a["blocks"].get(k) != b["blocks"][k]:
			out[k] = b["blocks"][k]
	for k in a["blocks"]:
		if not b["blocks"].has(k):
			out[k] = null
	return {"blocks": out}


# ---------------- The field ----------------

static func _blk(s: int) -> int:
	return (s + BIAS) / N - BIAS / N


func _sample(x: int, y: int, z: int) -> int:
	var b = blocks.get(Vector3i(_blk(x), _blk(y), _blk(z)))
	return 0 if b == null else b[(x & 15) + (y & 15) * 16 + (z & 15) * 256]


# How far p (squares) is from the rock's surface, + = in the air, at most 1 either way;
# -1 = rock with no air near, or nothing at all.
func at(p: Vector3) -> float:
	var q := p / CELL
	var x := floori(q.x)
	var y := floori(q.y)
	var z := floori(q.z)
	var u := q.x - x
	var v := q.y - y
	var t := q.z - z
	var c: PackedInt32Array
	if (x & 15) < 15 and (y & 15) < 15 and (z & 15) < 15:
		var b = blocks.get(Vector3i(_blk(x), _blk(y), _blk(z)))
		if b == null:
			return -1.0
		var i := (x & 15) + (y & 15) * 16 + (z & 15) * 256
		return _value(lerpf(lerpf(lerpf(b[i], b[i + 1], u), lerpf(b[i + 16], b[i + 17], u), v),
				lerpf(lerpf(b[i + 256], b[i + 257], u), lerpf(b[i + 272], b[i + 273], u), v), t))
	return _value(lerpf(lerpf(lerpf(_sample(x, y, z), _sample(x + 1, y, z), u), lerpf(_sample(x, y + 1, z), _sample(x + 1, y + 1, z), u), v),
			lerpf(lerpf(_sample(x, y, z + 1), _sample(x + 1, y, z + 1), u), lerpf(_sample(x, y + 1, z + 1), _sample(x + 1, y + 1, z + 1), u), v), t))


static func _value(byte: float) -> float:
	return maxf((byte - ZERO - 0.5) / 127.0, -1.0)


func _is_open(p: Vector3) -> bool:
	for o in open:
		if p.distance_squared_to(o[0]) < o[1] * o[1]:
			return true
	return false


# The floors and ceilings above a sample column: [floor, ceiling, floor, ceiling, ...] upwards.
func _col(x: int, z: int) -> PackedFloat32Array:
	var key := Vector2i(x, z)
	var got = _cols.get(key)
	if got != null:
		return got
	var out := PackedFloat32Array()
	var span = _span.get(Vector2i(_blk(x), _blk(z)))
	if span != null:
		var before := 0
		var i0 := (x & 15) + (z & 15) * 256
		for j in range(span.x, span.y + 1):
			var b = blocks.get(Vector3i(_blk(x), j, _blk(z)))
			for y in N:
				var v: int = 0 if b == null else b[i0 + y * 16]
				if (v > ZERO) != (before > ZERO):
					out.append((j * N + y - 1 + (ZERO + 0.5 - before) / float(v - before)) * CELL)
				before = v
		if out.size() % 2 == 1:
			out.append(((span.y + 1) * N) * CELL)
	_cols[key] = out
	return out


# The cave's floor under a body at p whose feet are at from_y, or -INF: it isn't in a cave.
# Straight down through the rock's own field: whoever is in the air of a cave always has a floor,
# on a ledge and beside a steep drop too.
func floor_at(p: Vector2, from_y: float) -> float:
	if blocks.is_empty() or not Rect2(_box.position.x, _box.position.z, _box.size.x, _box.size.z).has_point(p):
		return -INF
	var y: float = from_y + view.STEP_UP
	if at(Vector3(p.x, y, p.y)) <= 0.0:
		# It stands in the rock: up, if a floor with room for a body is close.
		while y < from_y + 1.5:
			y += 0.1
			if at(Vector3(p.x, y, p.y)) > 0.0:
				y = _cross(p, y - 0.1, y)
				return y if at(Vector3(p.x, y + 0.8, p.y)) > 0.0 and normal(Vector3(p.x, y, p.y)).y > 0.5 else -INF
		return -INF
	# On a hill whose ground the ceiling of a cave below pokes through a little?
	if at(Vector3(p.x, from_y + OVER, p.y)) <= 0.0 and absf(view.terrain.height_at(p.x, p.y) - from_y) < 0.3:
		return -INF
	while true:
		var lower := y - maxf(at(Vector3(p.x, y, p.y)) * 0.7, 0.05)
		if at(Vector3(p.x, lower, p.y)) <= 0.0:
			y = _cross(p, lower, y)
			break
		y = lower
		if y < _box.position.y - 1.0:
			return -INF
	if _gone(Vector3(p.x, y, p.y)):  # the foot of a wall that an opening took away: as high as the floor beside it
		var beside := _floor(p, from_y - 1.0, from_y + view.STEP_UP, from_y)
		if beside > -INF:
			y = minf(y, beside)
	return y


# Where the field changes between rock at height lo and air at hi.
func _cross(p: Vector2, lo: float, hi: float) -> float:
	for i in 7:
		var m := (lo + hi) / 2.0
		if at(Vector3(p.x, m, p.y)) > 0.0:
			hi = m
		else:
			lo = m
	return hi


# In a cave's air, just over a floor at y? (deep: how far in; less than 0 = the foot of its walls counts too.)
func inside(p: Vector2, y: float, deep := -0.05) -> bool:
	return not blocks.is_empty() and at(Vector3(p.x, y + 0.45, p.y)) > deep


# The cave's floor that something at p on a floor at y stands on instead, or -INF: one at most
# `down` lower and `up` higher, whose air is there. strict: there is a room's floor too.
func stand(p: Vector2, y: float, down: float, up: float, strict: bool) -> float:
	if blocks.is_empty():
		return -INF
	var got := _floor(p, y - down, y + up, y - down)
	return got if got > -INF and inside(p, maxf(got, y), 0.0 if strict else -0.25) else -INF


# The floor nearest to y at p, no further away than `far`, or -INF.
func near(p: Vector2, y: float, far := 1.5) -> float:
	return _floor(p, y - far, y + far, y - far) if not blocks.is_empty() else -INF


# The floor there if it belongs to the ground storey, whose own ground (a room's floor, room, or the
# terrain) is at y: what lies on the ground lies on it. Not a passage above it or deep below a hill.
func low(p: Vector2, y: float, room: bool) -> float:
	return stand(p, y, 0.6, LOW, room)


# Between the four columns around p: of each the highest floor from lo to hi whose ceiling is above `under`.
func _floor(p: Vector2, lo: float, hi: float, under: float) -> float:
	var q := p / CELL
	var x := floori(q.x)
	var z := floori(q.y)
	var u := q.x - x
	var t := q.y - z
	var got := PackedFloat32Array()
	var parts := PackedFloat32Array()
	var first := -1  # the closest one: passages of other heights beside it don't count
	for k in 4:
		var c := _col(x + (k & 1), z + (k >> 1))
		var best := -INF
		for i in range(0, c.size(), 2):
			if c[i] >= lo and c[i] <= hi and c[i + 1] > under:
				best = c[i]
		if best > -INF:
			got.append(best)
			parts.append(((u if k & 1 else 1.0 - u) * (t if k >> 1 else 1.0 - t)) + 0.0001)
			if first < 0 or parts[-1] > parts[first]:
				first = parts.size() - 1
	var sum := 0.0
	var all := 0.0
	for i in got.size():
		if absf(got[i] - got[first]) < 1.0:
			sum += got[i] * parts[i]
			all += parts[i]
	return sum / all if all > 0.02 else -INF


# Room between a body and the rock's surface, for scene_view.gd _wall_gap; negative = in it.
func gap(p: Vector3, radius: float) -> float:
	var best := INF
	if not _box.grow(1.0).has_point(p + Vector3(0, 0.5, 0)):
		return best
	for h in FEET:
		var q := p + Vector3(0, h, 0)
		var v := at(q)
		if v < 0.0 and h < OVER:
			q.y = p.y + OVER
			v = at(q)
		if absf(v) >= 0.99 or _is_open(q):
			continue
		var free := absf(v) - radius
		if free < 0.0:  # so close it is measured: the field is flatter than true distance in places
			free = 0.0
			for d in ROUND:
				var w := at(q + d * radius)
				if (w > 0.0) != (v > 0.0):
					var far := radius * v / (v - w)
					if far - radius < free and not _is_open(q + d * far):
						free = far - radius
		best = minf(best, free)
	return best


# The rock's surface between two points (at their real heights)?
func between(a: Vector3, b: Vector3) -> bool:
	if blocks.is_empty() or not _box.intersects_segment(a, b) and not _box.has_point(a):
		return false
	var far := a.distance_to(b)
	var dir := (b - a) / maxf(far, 0.0001)
	var v := at(a)
	var d := 0.0
	while d < far:
		var had := d
		d = minf(d + maxf(0.1, absf(v) * 0.7), far)
		var now := at(a + dir * d)
		if (now > 0.0) != (v > 0.0):
			var lo := had
			var hi := d
			for i in 6:
				var m := (lo + hi) / 2.0
				if (at(a + dir * m) > 0.0) == (now > 0.0):
					hi = m
				else:
					lo = m
			if not _gone(a + dir * hi):
				return true
		v = now
	return false


# Is the surface at p cut away by an opening? Floors never are: one walks on them.
func _gone(p: Vector3) -> bool:
	return _is_open(p) and normal(p).y < FLAT


# A ceiling of rock over p? The highest air there (-INF = none): what falls from the sky lies on that.
func over(p: Vector3) -> bool:
	if inside(Vector2(p.x, p.z), p.y, 0.0):
		return true
	var c := _col(roundi(p.x / CELL), roundi(p.z / CELL)) if not blocks.is_empty() else PackedFloat32Array()
	for i in range(1, c.size(), 2):
		if c[i] > p.y + 0.5:
			return true
	return false


func top(p: Vector2) -> float:
	if blocks.is_empty():
		return -INF
	var c := _col(roundi(p.x / CELL), roundi(p.y / CELL))
	if not c.is_empty():
		return c[-1] + 0.2
	# Close to a wall that column can be rock all the way up: one beside it, if its air reaches p.
	var a := Vector2i((p / CELL).floor())
	var best := -INF
	for k in 4:
		c = _col(a.x + (k & 1), a.y + (k >> 1))
		for i in range(0, c.size(), 2):
			if c[i + 1] > best and range(1, 4).any(func(n): return at(Vector3(p.x, lerpf(c[i], c[i + 1], n / 4.0), p.y)) > 0.0):
				best = c[i + 1]
	return best + 0.2


# The ceiling over a spot on a floor at y, or -INF where no cave is.
func ceiling(p: Vector2, y: float) -> float:
	var q := Vector3(p.x, y + 0.6, p.y)
	if blocks.is_empty():
		return -INF
	if at(q) <= 0.0:  # (a floor that slopes: higher here than its level)
		var on := stand(p, y, 0.0, STOREY, false)
		if on == -INF or at(Vector3(p.x, on + 0.6, p.y)) <= 0.0:
			return -INF
		q.y = on + 0.6
	while at(q) > 0.0 and q.y < _box.end.y:
		q.y += maxf(at(q) * 0.7, 0.02)
	return q.y


# The heights of its storeys, from below: heights at which a good part of its floor lies.
var _levels: Array = []
var _levels_rev := -1
func levels() -> Array:
	if _levels_rev == rev:
		return _levels
	_levels_rev = rev
	_levels = []
	var bins := {}
	for c: Vector2i in _span:
		for z in range(0, 16, 2):
			for x in range(0, 16, 2):
				var col := _col(c.x * 16 + x, c.y * 16 + z)
				for i in range(0, col.size(), 2):
					if col[i + 1] - col[i] > 1.0:
						var b := floori(col[i] * 10.0)
						bins[b] = bins.get(b, 0) + 1
	var keys: Array = bins.keys().filter(func(b): return bins[b] >= 5)  # (5 squares in a tenth of height: slopes have less)
	keys.sort()
	for i in keys.size():
		# (where floors slope all the way there are no storeys: a level every STOREY of height)
		if i == 0 or keys[i] - keys[i - 1] > 3 or keys[i] / 10.0 - 0.1 - _levels[-1] > STOREY - 0.01:
			var y := maxf(keys[i] / 10.0 - 0.1, 0.0)  # (dug floors begin 0.12 above the level they were dug on)
			_levels.append(0.0 if y < 0.5 else snappedf(y, 0.05))
	return _levels


# The free squares on its floors at level y: clear of the rock, for whatever is placed at random.
func cells(y: float) -> Array:
	var out: Array = []
	for c: Vector2i in _span:
		for z in range(0, 16, 2):
			for x in range(0, 16, 2):
				var p := Vector2(c * 16 + Vector2i(x, z)) * CELL
				var on := stand(p, y, 0.6, 1.0, true)
				if on > -INF and gap(Vector3(p.x, on, p.y), 0.3) >= 0.0:
					out.append(Vector2i(p))
	return out


# Where a ray meets the rock's surface: {position, normal, node}, or {}.
# floors: as if one always looked in from above.
func ray(from: Vector3, dir: Vector3, far := 4000.0, floors := false) -> Dictionary:
	if blocks.is_empty():
		return {}
	var d := 0.0
	if not _box.has_point(from):
		var into = _box.intersects_ray(from, dir)
		if into == null:
			return {}
		d = from.distance_to(into)
	var end := _box.grow(0.01)
	var v := at(from + dir * d)
	var had := d
	while d < far:
		had = d
		d += clampf(absf(v) * 0.9, 0.08, 0.5)
		var q := from + dir * d
		if not end.has_point(q):
			return {}
		var now := at(q)
		if (now > 0.0) != (v > 0.0) and (not (_through or floors) or now <= 0.0):
			var a := had
			var b := d
			for i in 8:
				var m := (a + b) / 2.0
				if (at(from + dir * m) > 0.0) == (now > 0.0):
					b = m
				else:
					a = m
			var hit := from + dir * b
			if not _gone(hit):
				var n := normal(hit)
				return {"position": hit, "normal": -n if n.dot(dir) > 0.0 else n, "node": _nodes.get(_block_of(hit))}
		v = now
	return {}


func normal(p: Vector3) -> Vector3:
	var e := 0.25
	var n := Vector3(at(p + Vector3(e, 0, 0)) - at(p - Vector3(e, 0, 0)), at(p + Vector3(0, e, 0)) - at(p - Vector3(0, e, 0)),
			at(p + Vector3(0, 0, e)) - at(p - Vector3(0, 0, e)))
	return n.normalized() if n.length_squared() > 1e-8 else Vector3.UP


static func _block_of(p: Vector3) -> Vector3i:
	return Vector3i((p / (N * CELL)).floor())


# ---------------- Digging and filling ----------------

# The samples in a box of space, one more on each side.
static func _samples(box: AABB) -> AABB:
	var a := (box.position / CELL).floor() - Vector3.ONE
	return AABB(a, (box.end / CELL).ceil() + Vector3.ONE - a)


const DIG := 0
const FILL := 1
const SMOOTH := 2


# Changes the samples around a box, its blocks side by side on all processor cores.
func _alter(box: AABB, what: int, c: Vector3, r: float, h: float, rough: float) -> void:
	var s := _samples(box.grow(1.0))
	var a := Vector3i(s.position)
	var e := Vector3i(s.end)
	a.y = maxi(a.y, -2)
	var list: Array = []
	for bx in range(_blk(a.x), _blk(e.x) + 1):
		for by in range(_blk(a.y), _blk(e.y) + 1):
			for bz in range(_blk(a.z), _blk(e.z) + 1):
				var b := Vector3i(bx, by, bz)
				if blocks.has(b) or what == DIG:
					list.append([b, blocks.get(b), null])
	if list.is_empty():
		return
	_noise()
	var before := blocks if what == SMOOTH else {}
	var work := func(i: int) -> void:
		var had = list[i][1]
		list[i][2] = _block_with(had, list[i][0], a, e, what, c, r, h, rough, before)
	if list.size() > 1:
		WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, list.size(), -1, true))
	else:
		work.call(0)
	for l in list:
		if l[2] == null:
			continue
		var b: Vector3i = l[0]
		_text.erase(b)
		if (l[2] as PackedByteArray).count(0) == N * N * N:
			blocks.erase(b)
		else:
			blocks[b] = l[2]
			if l[1] == null:
				_known(b)
	if what != DIG:
		_drop_solid(list.map(func(l): return l[0]))
	_changed(s)


# Blocks with no air in them nor in any beside them are solid rock again.
func _drop_solid(list: Array) -> void:
	var airy := {}
	var has_air := func(b: Vector3i) -> bool:
		if not airy.has(b):
			airy[b] = blocks.has(b) and Array(blocks[b]).max() > ZERO
		return airy[b]
	for b: Vector3i in list:
		if not blocks.has(b):
			continue
		var any := false
		for i in 27:
			if has_air.call(b + Vector3i(i % 3 - 1, i / 3 % 3 - 1, i / 9 - 1)):
				any = true
				break
		if not any:
			blocks.erase(b)
			_text.erase(b)
	if blocks.is_empty():
		open = []


# (On any thread.) One block after a change to its samples from a to e, or null: it is the same.
static func _block_with(had, b: Vector3i, a: Vector3i, e: Vector3i, what: int, c: Vector3, r: float, h: float, rough: float, before: Dictionary) -> Variant:
	var list := PackedByteArray()
	if had != null:
		list = (had as PackedByteArray).duplicate()  # (a mesh may be made from it on another thread)
	else:
		list.resize(N * N * N)
	var o := b * N
	var other := false
	var far := r + rough + 1.0
	var small := minf(r, h) if h > 0.0 else r
	for z in range(maxi(a.z - o.z, 0), mini(e.z - o.z, N - 1) + 1):
		for x in range(maxi(a.x - o.x, 0), mini(e.x - o.x, N - 1) + 1):
			var qx := (o.x + x) * CELL - c.x
			var qz := (o.z + z) * CELL - c.z
			var flat := qx * qx + qz * qz
			if flat > far * far:
				continue
			var ground := (_n.get_noise_2d(qx + c.x, qz + c.z) + 0.7) * rough * 0.35 + 0.12 if what == DIG and h > 0.0 else 0.0
			for y in range(maxi(a.y - o.y, 0), mini(e.y - o.y, N - 1) + 1):
				var i := x + y * 16 + z * 256
				var was := list[i]
				if (what == DIG and was == 255) or (what == FILL and was == 0):
					continue
				var py := (o.y + y) * CELL
				var qy := py - c.y
				var d: float
				if what == SMOOTH:
					var part := clampf((r - sqrt(flat + qy * qy)) / maxf(r * 0.5, 0.01), 0.0, 1.0) * 0.6
					if part <= 0.0:
						continue
					var sum := 0
					for n in [Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 1, 0), Vector3i(0, -1, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)]:
						var q: Vector3i = o + Vector3i(x, y, z) + n
						var bl = before.get(Vector3i(_blk(q.x), _blk(q.y), _blk(q.z)))
						if bl != null:
							sum += bl[(q.x & 15) + (q.y & 15) * 16 + (q.z & 15) * 256]
					d = minf(lerpf((was - ZERO - 0.5) / 127.0, (sum / 6.0 - ZERO - 0.5) / 127.0, part), py - LOWEST)
				else:
					if what == FILL:
						d = r - (sqrt(flat) if h > 0.0 else sqrt(flat + qy * qy))
						if h > 0.0:
							d = minf(d, minf(qy + 1.0, h + 1.0 - qy))
					elif h > 0.0:
						var up := maxf(qy, 0.0) / h
						d = (1.0 - sqrt(flat / (r * r) + up * up)) * small
					else:
						d = r - sqrt(flat + qy * qy)
					if absf(d) < 1.0 + rough:
						d += _n.get_noise_3d(qx + c.x, py, qz + c.z) * rough
					if what == DIG:
						if h > 0.0:
							d = minf(d, qy - ground)
						d = minf(d, py - LOWEST)
				var now := clampi(roundi((-d if what == FILL else d) * 127.0 + ZERO + 0.5), 0, 255)
				if what == DIG:
					now = maxi(now, was)
				elif what == FILL:
					now = mini(now, was)
				if now != was:
					list[i] = now
					other = true
	return list if other else null


# A hollow. r: radius on the map; h: how high it is over c, with a floor there (0 = a ball round c).
func dig(c: Vector3, r: float, h: float, rough: float) -> void:
	_alter(_round(c, r, h, rough, 0.5), DIG, c, r, h, rough)


# Rock again: all the way up from c, or a ball of it.
func fill(c: Vector3, r: float, h: float, rough: float) -> void:
	_alter(_round(c, r, h, rough, 1.0), FILL, c, r, h, rough)


func smooth(c: Vector3, r: float) -> void:
	_alter(AABB(c, Vector3.ZERO).grow(maxf(r - 1.0, 0.1)), SMOOTH, c, r, 0.0, 0.0)


static func _round(c: Vector3, r: float, h: float, rough: float, below: float) -> AABB:
	var out := r + rough
	return AABB(c, Vector3.ZERO).grow(out) if h <= 0.0 else AABB(c - Vector3(out, below, out), Vector3(out * 2.0, h + below + (rough if below < 1.0 else 1.0), out * 2.0))


static var _n: FastNoiseLite


static func _noise() -> FastNoiseLite:
	if _n == null:
		_n = FastNoiseLite.new()
		_n.seed = 4711
		_n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_n.frequency = 0.3
		_n.fractal_octaves = 2
	return _n


func add_open(p: Vector3, r: float) -> void:
	open.append([p, r])
	_changed(_samples(AABB(p, Vector3.ZERO).grow(r)))


# Takes away the opening nearest to p, if one reaches there.
func take_open(p: Vector3) -> bool:
	var best := -1
	for i in open.size():
		if open[i][0].distance_to(p) < open[i][1] + 0.5 and (best < 0 or open[i][0].distance_to(p) < open[best][0].distance_to(p)):
			best = i
	if best < 0:
		return false
	var o: Array = open[best]
	open.remove_at(best)
	_changed(_samples(AABB(o[0], Vector3.ZERO).grow(o[1])))
	return true


# Samples in s are others now.
func _changed(s: AABB) -> void:
	rev += 1
	var a := Vector2i(int(s.position.x), int(s.position.z))
	var e := Vector2i(int(s.end.x), int(s.end.z))
	for z in range(a.y, e.y + 1):
		for x in range(a.x, e.x + 1):
			_cols.erase(Vector2i(x, z))
	_mark(s)


func area_of(s: AABB) -> Rect2:
	return Rect2(s.position.x * CELL, s.position.z * CELL, s.size.x * CELL, s.size.z * CELL)


# ---------------- Meshes ----------------

func _mark_block(b: Vector3i) -> void:
	_mark(AABB(Vector3(b * N), Vector3.ONE * (N - 1)))


# The blocks that draw something between these samples.
func _mark(s: AABB) -> void:
	var a := Vector3i(s.position) - Vector3i.ONE
	var e := Vector3i(s.end) + Vector3i.ONE
	for bx in range(_blk(a.x), _blk(e.x) + 1):
		for by in range(_blk(a.y), _blk(e.y) + 1):
			for bz in range(_blk(a.z), _blk(e.z) + 1):
				_dirty[Vector3i(bx, by, bz)] = true
	set_process(true)


func set_looks(rock: Dictionary, floors: Dictionary) -> void:
	var two := (w == f) != (rock == floors)
	w = rock
	f = floors
	rev += 1
	if two:
		for b in _nodes:
			_dirty[b] = true
		set_process(true)
	for n in _nodes.values():
		_dress(n)
	view.skin_stones()


func _material(part: String) -> StandardMaterial3D:
	var spec: Dictionary = w if part == "w" else f
	var key: String = view.Textures.spec_key(spec) + "|rock" + part + str(_through)
	if view._mats.has(key):
		return view._mats[key]
	var m: StandardMaterial3D
	if spec.is_empty():
		m = (view.wall_mat if part == "w" else view.floor_mat).duplicate()
		view._mats[key] = m
	else:
		m = view.material_for(spec, false, key)
	m.cull_mode = BaseMaterial3D.CULL_BACK if _through else BaseMaterial3D.CULL_DISABLED
	if part == "m":  # the floor's texture fading out over the rock's
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.vertex_color_use_as_albedo = true
		m.use_z_clip_scale = true
		m.z_clip_scale = 0.999998
	return m


func _dress(n: MeshInstance3D) -> void:
	for i in n.mesh.get_surface_count():
		n.set_surface_override_material(i, _material(n.mesh.surface_get_name(i)))


# The GM looks in from above, or a player sees its rock from all sides.
func see_through(on: bool) -> void:
	if on == _through:
		return
	_through = on
	for n in _nodes.values():
		_dress(n)


func _process(_delta: float) -> void:
	work()
	if _jobs.is_empty() and _dirty.is_empty():
		set_process(false)


# Makes meshes anew where something changed. All of a change is shown at once, so that no
# cracks open between its blocks. True when nothing is left to do.
func work() -> bool:
	if not _jobs.is_empty():
		for j in _jobs.values():
			if not WorkerThreadPool.is_task_completed(j[0]):
				return false
		_take()
	if _dirty.is_empty():
		return true
	var list := _dirty.keys()
	if view.scene_loading:
		list = list.slice(0, OS.get_processor_count() * 4)
	for b: Vector3i in list:
		_dirty.erase(b)
		var around: Array = []
		var any := false
		for z in 3:
			for y in 3:
				for x in 3:
					var got = blocks.get(b + Vector3i(x - 1, y - 1, z - 1))
					around.append(got)
					any = any or got != null
		var from := Vector3(b * N) * CELL
		var out: Array = []
		if any:
			var mouths := open.filter(func(o): return AABB(from, Vector3.ONE * N * CELL).grow(o[1] + 1.0).has_point(o[0])) \
					.map(func(o): return [o[0] - from, o[1]])
			_jobs[b] = [WorkerThreadPool.add_task(make_mesh.bind(around, mouths, w != f, out)), out]
		else:
			_show(b, out)
	return false


func _take() -> void:
	for b in _jobs:
		WorkerThreadPool.wait_for_task_completion(_jobs[b][0])
		_show(b, _jobs[b][1])
	_jobs = {}
	view.sticker_fx.surfaces_moved()


func _wait() -> void:
	for j in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(j[0])
	_jobs = {}


func _exit_tree() -> void:
	_wait()


func _show(b: Vector3i, parts: Array) -> void:
	var n: MeshInstance3D = _nodes.get(b)
	if parts.is_empty():
		if n != null:
			n.queue_free()
			_nodes.erase(b)
		return
	var mesh := ArrayMesh.new()
	for p in parts:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, p[1])
		mesh.surface_set_name(mesh.get_surface_count() - 1, p[0])
	if n == null:
		n = MeshInstance3D.new()
		n.position = Vector3(b * N) * CELL
		n.set_meta("rock", true)
		add_child(n)
		_nodes[b] = n
	n.mesh = mesh
	_dress(n)


# How flat a four-cornered piece is when it is split from a to c; the wrong way a half may face backwards.
static func _bend(pts: PackedVector3Array, a: int, b: int, c: int, d: int) -> float:
	var x := pts[c] - pts[a]
	return x.cross(pts[b] - pts[a]).normalized().dot((pts[d] - pts[a]).cross(x).normalized())


# (In the background.) One block's surface from the samples of it and its neighbours:
# out gets ["w" rock | "f" floor | "m" floor fading out over rock, surface arrays].
static func make_mesh(around: Array, mouths: Array, two: bool, out: Array) -> void:
	const S := 18  # samples -1 .. 16
	var pad := PackedByteArray()
	var none := PackedByteArray()
	none.resize(N)
	for z in range(-1, N + 1):
		var bz := (z + N) / N
		for y in range(-1, N + 1):
			var row := bz * 9 + (y + N) / N * 3
			var i := (y & 15) * 16 + (z & 15) * 256
			pad.append(around[row][i + 15] if around[row] != null else 0)
			pad.append_array((around[row + 1] as PackedByteArray).slice(i, i + N) if around[row + 1] != null else none)
			pad.append(around[row + 2][i] if around[row + 2] != null else 0)
	var pts := PackedVector3Array()
	var normals := PackedVector3Array()
	var ids := PackedInt32Array()
	ids.resize(S * S * S)
	const CORNERS := [0, 1, S, S + 1, S * S, S * S + 1, S * S + S, S * S + S + 1]
	const EDGES := [0, 1, 2, 3, 4, 5, 6, 7, 0, 2, 1, 3, 4, 6, 5, 7, 0, 4, 1, 5, 2, 6, 3, 7]
	for z in S - 1:
		for y in S - 1:
			var i := (z * S + y) * S
			for x in S - 1:
				var full := 0
				if pad[i] > ZERO: full += 1
				if pad[i + 1] > ZERO: full += 1
				if pad[i + S] > ZERO: full += 1
				if pad[i + S + 1] > ZERO: full += 1
				if pad[i + S * S] > ZERO: full += 1
				if pad[i + S * S + 1] > ZERO: full += 1
				if pad[i + S * S + S] > ZERO: full += 1
				if pad[i + S * S + S + 1] > ZERO: full += 1
				if full > 0 and full < 8:
					var c := PackedFloat32Array()
					for k in CORNERS:
						c.append(pad[i + k] - ZERO - 0.5)
					var sum := Vector3.ZERO
					var n := 0
					for e in 12:
						var a: int = EDGES[e * 2]
						var b: int = EDGES[e * 2 + 1]
						if (c[a] > 0.0) != (c[b] > 0.0):
							var t := c[a] / (c[a] - c[b])
							sum += Vector3(a & 1, (a >> 1) & 1, a >> 2).lerp(Vector3(b & 1, (b >> 1) & 1, b >> 2), t)
							n += 1
					ids[i] = pts.size()
					pts.append((Vector3(x - 1, y - 1, z - 1) + sum / n) * CELL)
					normals.append(Vector3(c[1] + c[3] + c[5] + c[7] - c[0] - c[2] - c[4] - c[6],
							c[2] + c[3] + c[6] + c[7] - c[0] - c[1] - c[4] - c[5], c[4] + c[5] + c[6] + c[7] - c[0] - c[1] - c[2] - c[3]).normalized())
				i += 1
	if pts.is_empty():
		return
	var floors := PackedFloat32Array()  # how much of the floor's texture there is
	for n in normals:
		floors.append(smoothstep(0.55, 0.85, n.y) if two else 0.0)
	var rock := PackedInt32Array()
	var ground := PackedInt32Array()
	var mixed := PackedInt32Array()
	const SIDES := [[1, S, S * S], [S, S * S, 1], [S * S, 1, S]]
	for z in range(1, N + 1):
		for y in range(1, N + 1):
			var i := (z * S + y) * S + 1
			for x in N:
				var air := pad[i] > ZERO
				for side in SIDES:
					if (pad[i + side[0]] > ZERO) == air:
						continue
					var a := ids[i - side[1] - side[2]]
					var b := ids[i - side[2]]
					var c := ids[i]
					var d := ids[i - side[1]]
					if not air:
						var swap := b
						b = d
						d = swap
					var mid := (pts[a] + pts[b] + pts[c] + pts[d]) / 4.0
					var gone := false
					for m in mouths:
						if mid.distance_squared_to(m[0]) < m[1] * m[1] and (normals[a].y + normals[b].y + normals[c].y + normals[d].y) / 4.0 < FLAT:
							gone = true
							break
					if gone:
						continue
					for tri in ([[a, b, c], [a, c, d]] if _bend(pts, a, b, c, d) >= _bend(pts, b, c, d, a) else [[a, b, d], [b, c, d]]):
						var tri_ids := PackedInt32Array(tri)
						var least := minf(floors[tri[0]], minf(floors[tri[1]], floors[tri[2]]))
						var most := maxf(floors[tri[0]], maxf(floors[tri[1]], floors[tri[2]]))
						if least > 0.99:
							ground.append_array(tri_ids)
						else:
							rock.append_array(tri_ids)
							if most > 0.01:
								mixed.append_array(tri_ids)
				i += 1
	for part in [["w", rock], ["f", ground], ["m", mixed]]:
		if part[1].is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_INDEX] = part[1]
		if part[0] == "m":
			var colors := PackedColorArray()
			for v in floors:
				colors.append(Color(1, 1, 1, v))
			arrays[Mesh.ARRAY_COLOR] = colors
		out.append([part[0], arrays])
