extends RefCounted
# One surface lying on the terrain: the ground itself, or a ground area (grass, a path)
# laid over it. Cut into chunks of CHUNK x CHUNK cells, each a mesh of its own.
#
# Where its triangles are on the map doesn't depend on the heights, so that is worked out
# once (_plan), when rooms or grounds change. Shaping the terrain then only moves the
# points under the brush (refresh) and hands those few chunks to the graphics card.

const Areas := preload("res://areas.gd")
const CHUNK := 32
const EDGE := 0.001             # cells: outlines this close to a cell's border don't cut the cell


class Chunk:
	var at: Vector2i
	var mi: MeshInstance3D = null
	var points := PackedInt32Array()   # (CHUNK + 1)² samples -> its vertex, or -1
	var cuts := {}                     # cell in the chunk -> [upper half, first vertex, count, ...] of its cut pieces
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()


var terrain                     # terrain.gd
var root: Node3D                # where the meshes go
var material: Material
var lift := 0.0                 # above the ground
var shape := {}                 # {outer, holes, bb}: the area it covers; {} = the whole terrain
var layers: Array = []          # [{outer, holes, bb, key}]: cut away inside these
var ground := -1                # which ground area (scene_view.grounds), -1 = the terrain itself
var beyond: MeshInstance3D = null  # the ground area's part outside the terrain
var chunks := {}                # Vector2i -> Chunk (only those with something in them)


# Where its chunks are, for build_chunk: all of them, or those that touch the area r.
func spots(r = null) -> Array:
	var box := Rect2i(Vector2i.ZERO, Vector2i(ceili((terrain.w - 1.0) / CHUNK), ceili((terrain.h - 1.0) / CHUNK)))
	for area in [r, shape.get("bb")]:
		if area is Rect2:
			var a := Vector2i(((area.position - terrain.origin) / (terrain.cell * CHUNK)).floor())
			var b := Vector2i(((area.end - terrain.origin) / (terrain.cell * CHUNK)).floor())
			box = box.intersection(Rect2i(a, b - a + Vector2i.ONE))
	var out: Array = []
	for cj in range(box.position.y, box.end.y):
		for ci in range(box.position.x, box.end.x):
			out.append(Vector2i(ci, cj))
	return out


# The samples in d changed: the points on and beside them move. Returns how many meshes were made anew.
func refresh(d: Rect2i) -> int:
	var g := d.grow(1)  # the slope next to a changed sample changes too
	var made := 0
	for cj in range(maxi(0, floori((g.position.y - 1.0) / CHUNK)), floori((g.end.y - 1.0) / CHUNK) + 1):
		for ci in range(maxi(0, floori((g.position.x - 1.0) / CHUNK)), floori((g.end.x - 1.0) / CHUNK) + 1):
			var c: Chunk = chunks.get(Vector2i(ci, cj))
			if c != null and _move(c, g):
				_show(c)
				made += 1
	return made


func free_nodes() -> void:
	for c: Chunk in chunks.values():
		_drop(c)
	chunks.clear()
	if is_instance_valid(beyond):
		beyond.get_parent().remove_child(beyond)
		beyond.queue_free()


func _drop(c: Chunk) -> void:
	if is_instance_valid(c.mi):
		c.mi.get_parent().remove_child(c.mi)
		c.mi.queue_free()


func build_chunk(at: Vector2i) -> void:
	var c := Chunk.new()
	c.at = at
	_plan(c)
	var old: Chunk = chunks.get(at)
	if c.index.is_empty():
		if old != null:
			_drop(old)
			chunks.erase(at)
		return
	if old != null and is_instance_valid(old.mi):
		c.mi = old.mi
	else:
		c.mi = MeshInstance3D.new()
		c.mi.material_override = material
		c.mi.set_meta("terrain", true)
		root.add_child(c.mi)
	chunks[at] = c
	_move(c, Rect2i(at * CHUNK, Vector2i(CHUNK + 1, CHUNK + 1)))
	_show(c)


func _show(c: Chunk) -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = c.verts
	arrays[Mesh.ARRAY_NORMAL] = c.normals
	arrays[Mesh.ARRAY_TEX_UV] = c.uvs
	arrays[Mesh.ARRAY_INDEX] = c.index
	var m := ArrayMesh.new()  # a new one: clicks and stickers keep triangles by mesh
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	c.mi.mesh = m


# Puts the points on the samples g, and the cut pieces beside them, at their heights.
func _move(c: Chunk, g: Rect2i) -> bool:
	var t = terrain
	var verts := c.verts      # (shared with the chunk, not copies)
	var normals := c.normals
	var points := c.points
	var from := c.at * CHUNK
	var moved := false
	for j in range(maxi(g.position.y - from.y, 0), mini(g.end.y - from.y, CHUNK + 1)):
		for i in range(maxi(g.position.x - from.x, 0), mini(g.end.x - from.x, CHUNK + 1)):
			var v := points[j * (CHUNK + 1) + i]
			if v < 0:
				continue
			verts[v].y = t.heights[(from.y + j) * t.w + from.x + i] + lift
			normals[v] = t.sample_normal(from.x + i, from.y + j)
			moved = true
	if not c.cuts.is_empty():
		for j in range(maxi(g.position.y - 1 - from.y, 0), mini(g.end.y - from.y, CHUNK)):
			for i in range(maxi(g.position.x - 1 - from.x, 0), mini(g.end.x - from.x, CHUNK)):
				var list = c.cuts.get(j * CHUNK + i)
				if list == null:
					continue
				moved = true
				for k in range(0, list.size(), 3):
					for v in range(list[k + 1], list[k + 1] + list[k + 2]):
						var p := Vector2(verts[v].x, verts[v].z)
						verts[v].y = t._surface(p, from.x + i, from.y + j, list[k] == 1) + lift
						normals[v] = t.normal_at(p.x, p.y)
	c.verts = verts
	c.normals = normals
	return moved


# ---------------- Which triangles there are ----------------

func _plan(c: Chunk) -> void:
	var t = terrain
	var cell: float = t.cell
	var from := c.at * CHUNK
	var nx := mini(CHUNK, t.w - 1 - from.x)
	var nz := mini(CHUNK, t.h - 1 - from.y)
	var corner: Vector2 = t.origin + Vector2(from) * cell
	var here := Rect2(corner, Vector2(nx, nz) * cell)
	# Per cell: 0 = nothing, 1 = all of it, 2 = an outline runs through it.
	var state := PackedByteArray()
	state.resize(CHUNK * CHUNK)
	var near := layers.filter(func(l): return (l["bb"] as Rect2).intersects(here))
	if shape.is_empty():
		state.fill(1)
	else:
		_fill(state, shape, 1, corner, nx, nz)
	for l in near:
		_fill(state, l, 0, corner, nx, nz)
	if not shape.is_empty():
		_mark_edges(state, shape, corner, nx, nz)
	for l in near:
		_mark_edges(state, l, corner, nx, nz)
	c.points.resize((CHUNK + 1) * (CHUNK + 1))
	c.points.fill(-1)
	for j in nz:
		for i in nx:
			var s := state[j * CHUNK + i]
			if s == 1:
				var a := _point(c, i, j, corner)
				var b := _point(c, i + 1, j, corner)
				var d := _point(c, i + 1, j + 1, corner)
				var e := _point(c, i, j + 1, corner)
				c.index.append_array([a, b, d, a, d, e])  # the halves of terrain.gd _half_tri
			elif s == 2:
				_cut(c, near, i, j, Rect2(corner + Vector2(i, j) * cell, Vector2(cell, cell)))
	c.normals.resize(c.verts.size())


func _point(c: Chunk, i: int, j: int, corner: Vector2) -> int:
	var k := j * (CHUNK + 1) + i
	if c.points[k] < 0:
		c.points[k] = c.verts.size()
		var p: Vector2 = corner + Vector2(i, j) * terrain.cell
		c.verts.append(Vector3(p.x, 0.0, p.y))
		c.uvs.append(p)
	return c.points[k]


# What is left of a cell an outline runs through, as triangles of their own.
func _cut(c: Chunk, near: Array, i: int, j: int, box: Rect2) -> void:
	var from := c.at * CHUNK
	var hit: Array = []
	if not shape.is_empty():
		hit.append({"outer": shape["outer"], "holes": shape["holes"], "bb": shape["bb"], "key": "keep"})
	for l in near:
		if (l["bb"] as Rect2).intersects(box):
			hit.append(l)
	for half in 2:
		var tri: PackedVector2Array = terrain._half_tri(from.x + i, from.y + j, half == 1)
		var keep: PackedVector2Array = Areas.partition(tri, hit, "keep" if shape.is_empty() else "x").get("keep", PackedVector2Array())
		var first := c.verts.size()
		for k in range(0, keep.size() - 2, 3):
			var turn := (keep[k + 1] - keep[k]).cross(keep[k + 2] - keep[k])
			if absf(turn) < 1e-6:
				continue
			for q in ([0, 1, 2] if turn > 0.0 else [0, 2, 1]):  # Godot: clockwise from above = front
				c.index.append(c.verts.size())
				c.verts.append(Vector3(keep[k + q].x, 0.0, keep[k + q].y))
				c.uvs.append(keep[k + q])
		if c.verts.size() > first:
			(c.cuts.get_or_add(j * CHUNK + i, []) as Array).append_array([half, first, c.verts.size() - first])


# Sets the cells whose middle is inside s (even-odd, row by row, as areas.gd shape_mask).
func _fill(state: PackedByteArray, s: Dictionary, value: int, corner: Vector2, nx: int, nz: int) -> void:
	var cell: float = terrain.cell
	var bb: Rect2 = s["bb"]
	for j in range(maxi(0, floori((bb.position.y - corner.y) / cell) - 1), mini(nz, ceili((bb.end.y - corner.y) / cell) + 1)):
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
			for i in range(maxi(0, ceili(xs[k])), mini(nx - 1, floori(xs[k + 1])) + 1):
				state[j * CHUNK + i] = value


# Marks the cells an outline of s runs through (along their border doesn't count).
func _mark_edges(state: PackedByteArray, s: Dictionary, corner: Vector2, nx: int, nz: int) -> void:
	var cell: float = terrain.cell
	for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
		var a := (ring[ring.size() - 1] - corner) / cell
		for q in ring:
			var b := (q - corner) / cell
			var lo := a if a.y <= b.y else b
			var hi := b if a.y <= b.y else a
			a = b
			if hi.y < 0.0 or lo.y > nz or maxf(lo.x, hi.x) < 0.0 or minf(lo.x, hi.x) > nx:
				continue
			for j in range(maxi(0, floori(lo.y + EDGE)), mini(nz - 1, floori(hi.y - EDGE)) + 1):
				# The part of the edge in this row.
				var x0 := lo.x
				var x1 := hi.x
				if hi.y - lo.y > EDGE:
					x0 = lerpf(lo.x, hi.x, clampf((j - lo.y) / (hi.y - lo.y), 0.0, 1.0))
					x1 = lerpf(lo.x, hi.x, clampf((j + 1 - lo.y) / (hi.y - lo.y), 0.0, 1.0))
				for i in range(maxi(0, floori(minf(x0, x1) + EDGE)), mini(nx - 1, floori(maxf(x0, x1) - EDGE)) + 1):
					state[j * CHUNK + i] = 2
