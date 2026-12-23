extends RefCounted
# The ground of the ground storey: one skin over the terrain, whatever it is painted
# with. Every spot shows one texture: that of the topmost layer there (a ground area,
# laid later = higher), else the world's own ground (`base`). Buildings standing on the
# terrain are holes in it.
#
# It is cut into chunks of CHUNK x CHUNK cells (terrain.gd's blocks), each a mesh with one
# surface per texture. Where its triangles are on the map doesn't depend on the heights,
# so that is worked out once per chunk (build_chunk), when what lies there changes.
# Shaping the terrain only moves the points under the brush (refresh). A chunk that is
# flat needs no cells at all: its areas are cut into a few big triangles.
#
# The world's ground goes on beyond the chunks, flat to the horizon (_build_beyond).

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const CHUNK := 32
const EDGE := 0.001             # cells: outlines this close to a cell's border don't cut the cell
const HORIZON := 4000.0         # squares the ground reaches beyond the chunks
const SEAM := 0.05
const HOLE := 1                 # in a chunk's cells (as -HOLE): nothing there
const CUT := 2                  # (as -CUT): an outline runs through


# One texture in a chunk. Its first POINTS vertices are the samples (all of them, used or
# not), then come those of the cells an outline cuts.
class Part:
	var cuts := {}                     # cell in the chunk -> [upper half, first vertex, count, ...] of its cut pieces
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()


class Chunk:
	var at: Vector2i
	var mi: MeshInstance3D = null
	var parts := {}                    # texture (layer key, "" = the world's ground) -> Part
	var level = null                   # made for flat ground at this height; null = follows the samples
	var verts := PackedVector3Array()  # its samples, for parts that are made anew
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cut := {}                      # cell an outline cuts -> [[key, upper half, triangles], ...]


const POINTS := (CHUNK + 1) * (CHUNK + 1)
static var _cells := PackedInt32Array()  # the six corners of every cell's two triangles

var terrain                     # terrain.gd
var root: Node3D                # where the meshes go
var base: Material              # the world's ground
var over := {}                  # layer key -> material of the areas laid on it
var layers: Array = []          # low to high: {area: [{outer, holes}] (one), bb, key}; key null = a hole (last)
var chunks := {}                # block (Vector2i) -> Chunk (only those with something in them)
var beyond: Array = []          # the ground out to the horizon
var _near := {}                 # block -> the layers that touch it
var _made := {}                 # blocks that show what _near says
var _beyond_of := Rect2()       # how far the chunks reached when the ground around them was laid


# Other layers, or a terrain that has grown. Returns the blocks to make anew (build_chunk):
# those where something differs. r: only there, however long the outlines that changed are.
func set_layers(list: Array, r = null) -> Array:
	if _cells.is_empty():
		for j in CHUNK:
			for i in CHUNK:
				var v := j * (CHUNK + 1) + i
				_cells.append_array([v, v + 1, v + CHUNK + 2, v, v + CHUNK + 2, v + CHUNK + 1])  # the halves of terrain.gd _half_tri
	var was := _near
	layers = list
	_near = {}
	for l in layers:
		for at in terrain.blocks_in((l["bb"] as Rect2).grow(0.01)):
			_near.get_or_add(at, []).append(l)
	var out: Array = []
	for at in spots():
		if _made.has(at) and (r == null or _square(at).grow(0.01).intersects(r)) and not _alike(was.get(at, []), _near.get(at, [])):
			_made.erase(at)
		if not _made.has(at):
			out.append(at)
	return out


static func _alike(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if a[i]["key"] != b[i]["key"]:
			return false
		var p: Dictionary = a[i]["area"][0]
		var q: Dictionary = b[i]["area"][0]
		if not is_same(p, q) and (p["outer"] != q["outer"] or p["holes"] != q["holes"]):
			return false
	return true


func spots() -> Array:
	return terrain.blocks_in((terrain.box() as Rect2).grow(-0.01))


func reach() -> Rect2:
	return _beyond_of


# The samples in d changed: the points on and beside them move. Returns how many meshes were made anew.
func refresh(d: Rect2i) -> int:
	var g := d.grow(1)  # the slope next to a changed sample changes too
	var made := 0
	var from: Vector2i = (g.position + terrain.first * CHUNK - Vector2i.ONE)
	var to: Vector2i = (g.end + terrain.first * CHUNK - Vector2i.ONE)
	for cj in range(floori(from.y / float(CHUNK)), floori(to.y / float(CHUNK)) + 1):
		for ci in range(floori(from.x / float(CHUNK)), floori(to.x / float(CHUNK)) + 1):
			var c: Chunk = chunks.get(Vector2i(ci, cj))
			if c == null:
				continue
			if c.level != null:
				if terrain.level_of(c.at) == c.level:
					continue
				build_chunk(c.at)
			elif _move(c, g):
				_show(c)
			made += 1
	return made


func free_nodes() -> void:
	for c: Chunk in chunks.values():
		_drop(c)
	chunks.clear()
	_made = {}
	for n in beyond:
		n.get_parent().remove_child(n)
		n.queue_free()
	beyond = []
	_beyond_of = Rect2()


func _drop(c: Chunk) -> void:
	if is_instance_valid(c.mi):
		c.mi.get_parent().remove_child(c.mi)
		c.mi.queue_free()


# The world's ground around the chunks. Cheap to call: does nothing while they reach as far as before.
func build_beyond() -> void:
	var r: Rect2 = terrain.box()
	if r == _beyond_of:
		return
	_beyond_of = r
	var far := r.grow(HORIZON)
	var sides := [Rect2(far.position, Vector2(far.size.x, r.position.y - far.position.y)),
			Rect2(far.position.x, r.end.y, far.size.x, far.end.y - r.end.y),
			Rect2(far.position.x, r.position.y, r.position.x - far.position.x, r.size.y),
			Rect2(r.end.x, r.position.y, far.end.x - r.end.x, r.size.y)]
	for i in 4:
		if beyond.size() <= i:
			var n := MeshInstance3D.new()
			n.mesh = PlaneMesh.new()
			n.material_override = base
			n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.set_meta("terrain", true)
			n.set_meta("beyond", true)
			root.add_child(n)
			beyond.append(n)
		(beyond[i].mesh as PlaneMesh).size = sides[i].size
		beyond[i].position = Vector3(sides[i].get_center().x, 0.0, sides[i].get_center().y)


func set_base(m: Material) -> void:
	if m == base:
		return
	base = m
	for n in beyond:
		n.material_override = m
	for c: Chunk in chunks.values():
		if c.parts.has(""):
			_show(c)


# r: what lies there changed only in r (and no height did).
func build_chunk(at: Vector2i, r = null) -> void:
	place(plan(at, r))


# The work of build_chunk that changes nothing here: a scene load does it in the background.
func plan(at: Vector2i, r = null) -> Chunk:
	var c := Chunk.new()
	c.at = at
	c.level = terrain.level_of(at)
	if c.level != null:
		_plan_flat(c)
	else:
		_plan(c, r)
	for k in c.parts.keys():
		if (c.parts[k] as Part).index.is_empty():
			c.parts.erase(k)
	return c


func place(c: Chunk) -> void:
	var at := c.at
	_made[at] = true
	var old: Chunk = chunks.get(at)
	if c.parts.is_empty():
		if old != null:
			_drop(old)
			chunks.erase(at)
		return
	if old != null and is_instance_valid(old.mi):
		c.mi = old.mi
	else:
		c.mi = MeshInstance3D.new()
		c.mi.set_meta("terrain", true)
		root.add_child(c.mi)
	chunks[at] = c
	_show(c)


func _show(c: Chunk) -> void:
	var m := ArrayMesh.new()  # a new one: clicks and stickers keep triangles by mesh
	for k in c.parts:
		var p: Part = c.parts[k]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = p.verts
		arrays[Mesh.ARRAY_NORMAL] = p.normals
		arrays[Mesh.ARRAY_TEX_UV] = p.uvs
		arrays[Mesh.ARRAY_INDEX] = p.index
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		m.surface_set_material(m.get_surface_count() - 1, base if k == "" else over[k])
	c.mi.mesh = m


# Puts the points on the samples g, and the cut pieces beside them, at their heights.
func _move(c: Chunk, g: Rect2i) -> bool:
	var t = terrain
	var from: Vector2i = (c.at - t.first) * CHUNK
	var a := (g.position - from).max(Vector2i.ZERO)
	var b := (g.end - from).min(Vector2i(CHUNK + 1, CHUNK + 1))
	if a.x >= b.x or a.y >= b.y:
		return false
	for j in range(a.y, b.y):
		for i in range(a.x, b.x):
			var v := j * (CHUNK + 1) + i
			c.verts[v].y = t.heights[(from.y + j) * t.w + from.x + i]
			c.normals[v] = t.sample_normal(from.x + i, from.y + j)
	for part: Part in c.parts.values():
		var verts := part.verts      # (shared with the part, not copies)
		var normals := part.normals
		for j in range(a.y, b.y):
			for v in range(j * (CHUNK + 1) + a.x, j * (CHUNK + 1) + b.x):
				verts[v] = c.verts[v]
				normals[v] = c.normals[v]
		if not part.cuts.is_empty():
			for j in range(maxi(a.y - 1, 0), mini(b.y, CHUNK)):
				for i in range(maxi(a.x - 1, 0), mini(b.x, CHUNK)):
					var list = part.cuts.get(j * CHUNK + i)
					if list == null:
						continue
					for k in range(0, list.size(), 3):
						for v in range(list[k + 1], list[k + 1] + list[k + 2]):
							var p := Vector2(verts[v].x, verts[v].z)
							verts[v].y = t._surface(p, from.x + i, from.y + j, list[k] == 1)
							normals[v] = t.normal_at(p.x, p.y)
		part.verts = verts
		part.normals = normals
	return true


# ---------------- Which triangles there are ----------------

# What of `whole` each layer shows, the topmost first: key -> area; "" = what no layer covers.
static func shares(whole: Array, stack: Array) -> Dictionary:
	var out := {}
	var rest := whole
	for i in range(stack.size() - 1, -1, -1):
		if rest.is_empty():
			break
		var l: Dictionary = stack[i]
		if l["key"] != null:
			var here := Regions.common(rest, l["area"])
			if here.is_empty():
				continue
			out[l["key"]] = out.get(l["key"], []) + here
		rest = Regions.less(rest, l["area"])
	if not rest.is_empty():
		out[""] = rest
	return out


# Along the edges of the areas the world's ground goes on under them, SEAM wide, so that
# no gap a hair wide shows there. (The areas are drawn a hair nearer to the eye:
# scene_view.gd ground_material.)
static func with_seams(parts: Dictionary) -> Dictionary:
	if parts.size() < 2:
		return parts
	var under: Array = parts.get("", [])
	for k in parts:
		if k != "":
			under = Regions.add(under, Regions.less(parts[k], Regions.grown(parts[k], -SEAM)))
	parts[""] = under
	return parts


func _square(at: Vector2i) -> Rect2:
	return Rect2(terrain.origin + Vector2((at - terrain.first) * CHUNK) * terrain.cell, Vector2(CHUNK, CHUNK) * terrain.cell)


# The layers near a chunk, cut down to what is in it (their outlines can be long).
func _layers_here(at: Vector2i) -> Array:
	var here := _square(at)
	var out: Array = []
	for l in _near.get(at, []):
		if (l["bb"] as Rect2).intersects(here):
			var room := here.grow(terrain.cell * 0.5)
			var area: Array = l["area"]
			if not room.encloses(l["bb"]):
				area = Regions.common(area, [Regions.piece(Rooms.rect(room.position, room.end))])
			if not area.is_empty():
				out.append({"area": area, "bb": Regions.box(area), "key": l["key"]})
	return out


func _plan_flat(c: Chunk) -> void:
	var here := _square(c.at).grow(0.004)  # (over the neighbours' edges: no hairline between them)
	var parts := with_seams(shares([Regions.piece(Rooms.rect(here.position, here.end))], _layers_here(c.at)))
	for k in parts:
		var part := Part.new()
		var tris := Regions.triangles(parts[k])
		for p in tris:
			part.verts.append(Vector3(p.x, c.level, p.y))
		part.uvs = tris
		part.normals.resize(tris.size())
		part.normals.fill(Vector3.UP)
		part.index = PackedInt32Array(range(tris.size()))
		c.parts[k] = part


func _plan(c: Chunk, r) -> void:
	var cell: float = terrain.cell
	var here := _square(c.at)
	var near := _layers_here(c.at)
	# Per cell: the layer it shows (index + 1, 0 = none), HOLE, or CUT.
	var state := PackedInt32Array()
	state.resize(CHUNK * CHUNK)
	var holes := PackedInt32Array()  # the same, minding only the holes
	holes.resize(CHUNK * CHUNK)
	for i in near.size():
		var hole: bool = near[i]["key"] == null
		for s in near[i]["area"]:
			_fill(state, s, -HOLE if hole else i + 1, here.position)
			if hole:
				_fill(holes, s, -HOLE, here.position)
	for i in near.size():
		for s in near[i]["area"]:
			_mark_edges(state, s, here.position)
			if near[i]["key"] == null:
				_mark_edges(holes, s, here.position)
	var old: Chunk = chunks.get(c.at)
	var known: bool = r != null and old != null and old.level == null
	if known:
		c.verts = old.verts
		c.normals = old.normals
		c.uvs = old.uvs
	else:
		for j in CHUNK + 1:
			for i in CHUNK + 1:
				var q := here.position + Vector2(i, j) * cell
				c.verts.append(Vector3(q.x, 0.0, q.y))
				c.uvs.append(q)
		c.normals.resize(POINTS)
	for j in CHUNK:
		var i := 0
		while i < CHUNK:
			var k := j * CHUNK + i
			var s := state[k]
			if s == -CUT:
				if holes[k] == 0:  # the world's ground goes on under the areas that meet there: with_seams
					_part(c, "").index.append_array(_cells.slice(k * 6, k * 6 + 6))
				var box := Rect2(here.position + Vector2(i, j) * cell, Vector2(cell, cell))
				if known and old.cut.has(k) and not box.grow(0.01).intersects(r):
					c.cut[k] = old.cut[k]
				else:
					c.cut[k] = _cut(c, near, i, j, box, holes[k] == -CUT)
				i += 1
				continue
			var n := 1  # as many cells of the row as are the same
			while i + n < CHUNK and state[k + n] == s:
				n += 1
			if s != -HOLE:
				_part(c, near[s - 1]["key"] if s > 0 else "").index.append_array(_cells.slice(k * 6, (k + n) * 6))
			i += n
	for k in c.cut:
		for piece in c.cut[k]:
			var part := _part(c, piece[0])
			var tris: PackedVector2Array = piece[2]
			var first := part.verts.size()
			for p in tris:
				part.index.append(part.verts.size())
				part.verts.append(Vector3(p.x, 0.0, p.y))
				part.normals.append(Vector3.UP)
				part.uvs.append(p)
			(part.cuts.get_or_add(k, []) as Array).append_array([piece[1], first, tris.size()])
	if known:
		_set_cuts(c)
	else:
		_move(c, Rect2i((c.at - terrain.first) * CHUNK, Vector2i(CHUNK + 1, CHUNK + 1)))


# Only the cut cells' points to their heights.
func _set_cuts(c: Chunk) -> void:
	var from: Vector2i = (c.at - terrain.first) * CHUNK
	for part: Part in c.parts.values():
		for cell in part.cuts:
			var list: Array = part.cuts[cell]
			for k in range(0, list.size(), 3):
				for v in range(list[k + 1], list[k + 1] + list[k + 2]):
					var p := part.uvs[v]
					part.verts[v].y = terrain._surface(p, from.x + cell % CHUNK, from.y + cell / CHUNK, list[k] == 1)
					part.normals[v] = terrain.normal_at(p.x, p.y)


func _part(c: Chunk, key: String) -> Part:
	if not c.parts.has(key):
		var p := Part.new()
		p.verts = c.verts.duplicate()
		p.normals = c.normals.duplicate()
		p.uvs = c.uvs.duplicate()
		c.parts[key] = p
	return c.parts[key]


# A cell an outline runs through: triangles of their own for each texture in it, as [key,
# half, triangles]. holed: a hole's outline does too, so the world's ground under them is cut as well.
func _cut(c: Chunk, near: Array, i: int, j: int, box: Rect2, holed: bool) -> Array:
	var from: Vector2i = (c.at - terrain.first) * CHUNK
	var hit := near.filter(func(l): return (l["bb"] as Rect2).intersects(box, true))
	var out: Array = []
	for half in 2:
		var tri: PackedVector2Array = terrain._half_tri(from.x + i, from.y + j, half == 1)
		var whole := [Regions.piece(tri)]
		var parts := shares(whole, hit)
		if holed:
			parts[""] = shares(whole, hit.filter(func(l): return l["key"] == null)).get("", [])
		else:
			parts.erase("")
		for k in parts:
			var tris := Regions.triangles(parts[k])
			if not tris.is_empty():
				out.append([k, half, tris])
	return out


# Sets the cells whose middle is inside s (even-odd, row by row, as areas.gd shape_mask).
func _fill(state: PackedInt32Array, s: Dictionary, value: int, corner: Vector2) -> void:
	var cell: float = terrain.cell
	var bb := Areas.bbox(s["outer"])
	for j in range(maxi(0, floori((bb.position.y - corner.y) / cell) - 1), mini(CHUNK, ceili((bb.end.y - corner.y) / cell) + 1)):
		var zc := corner.y + (j + 0.5) * cell
		var xs := PackedFloat32Array()
		for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
			var a := ring[ring.size() - 1]
			for b in ring:
				if (a.y <= zc) != (b.y <= zc):
					xs.append((a.x + (zc - a.y) / (b.y - a.y) * (b.x - a.x) - corner.x) / cell - 0.5)
				a = b
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			for i in range(maxi(0, ceili(xs[k])), mini(CHUNK - 1, floori(xs[k + 1])) + 1):
				state[j * CHUNK + i] = value


# Marks the cells an outline of s runs through (along their border doesn't count).
func _mark_edges(state: PackedInt32Array, s: Dictionary, corner: Vector2) -> void:
	var cell: float = terrain.cell
	for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
		var a := (ring[ring.size() - 1] - corner) / cell
		for q in ring:
			var b := (q - corner) / cell
			var lo := a if a.y <= b.y else b
			var hi := b if a.y <= b.y else a
			a = b
			if hi.y < 0.0 or lo.y > CHUNK or maxf(lo.x, hi.x) < 0.0 or minf(lo.x, hi.x) > CHUNK:
				continue
			for j in range(maxi(0, floori(lo.y + EDGE)), mini(CHUNK - 1, floori(hi.y - EDGE)) + 1):
				# The part of the edge in this row.
				var x0 := lo.x
				var x1 := hi.x
				if hi.y - lo.y > EDGE:
					x0 = lerpf(lo.x, hi.x, clampf((j - lo.y) / (hi.y - lo.y), 0.0, 1.0))
					x1 = lerpf(lo.x, hi.x, clampf((j + 1 - lo.y) / (hi.y - lo.y), 0.0, 1.0))
				for i in range(maxi(0, floori(minf(x0, x1) + EDGE)), mini(CHUNK - 1, floori(maxf(x0, x1) - EDGE)) + 1):
					state[j * CHUNK + i] = -CUT
