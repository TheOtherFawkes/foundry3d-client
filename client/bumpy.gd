extends RefCounted
# Bumpy surfaces from noise (step 7): uneven cave walls, floors and ceilings,
# and the same trick for generated trees and bushes. Everything is seeded from
# the scene data (a room's first corner, an object's position), so every
# player sees exactly the same bumps. Walking still uses the flat outline.

const STEP := 0.25              # how fine the bumpy meshes are


static func noise(seed: int, size: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 1.0 / maxf(size, 0.01)
	n.fractal_octaves = 2
	return n


static func seed_of(p: Vector2) -> int:
	return int(floor(p.x * 73.0)) * 92821 + int(floor(p.y * 37.0)) * 68917 + 7


# A wall from a to b, `height` tall, pushed in and out by noise (both faces).
# na / nb: the outward direction at each end (shared with the neighbouring
# wall), so the bumps of walls meeting at a corner line up.
# Bumps only grow away from the floor (along na/nb), never into the walkable
# side; `both` (free-standing walls) thickens both faces a little instead.
static func wall(a: Vector2, b: Vector2, height: float, thick: float, amp: float, size: float, seed: int,
		na := Vector2.ZERO, nb := Vector2.ZERO, both := false) -> ArrayMesh:
	var n := noise(seed, size)
	var length := a.distance_to(b)
	var dir := (b - a) / maxf(length, 0.001)
	var side := Vector2(-dir.y, dir.x)
	if na == Vector2.ZERO:
		na = side
	if nb == Vector2.ZERO:
		nb = side
	# Long or tall walls get coarser bumps rather than huge meshes.
	var cols := clampi(ceili(length / STEP), 1, 160)
	var rows := clampi(ceili(height / STEP), 1, 32)
	# Two surfaces: 0 = the face pushed along the normal, 1 = the other face
	# (so each side can have its own texture).
	var mesh := ArrayMesh.new()
	var pts := PackedVector2Array()    # along the wall
	var out := PackedVector2Array()    # the way it is pushed there
	for c in cols + 1:
		var t := length * c / cols
		pts.append(a + dir * t)
		# Noise is read at the world position and pushed along a
		# direction blended between the corners, so walls sharing a
		# corner move it the same way and stay joined.
		out.append(na.lerp(nb, t / maxf(length, 0.001)).normalized())
	var bump := PackedFloat32Array()
	for r in rows + 1:
		var y := height * r / rows
		for g in pts:
			bump.append((n.get_noise_3d(g.x, y, g.y) + 1.0) / 2.0 * amp)
	for face: float in [1.0, -1.0]:
		var grid := PackedVector3Array()
		var i := 0
		for r in rows + 1:
			var y := height * r / rows
			for c in cols + 1:
				var off: float
				if both:
					off = face * (thick / 2.0 + bump[i] * 0.4)
				elif face > 0.0:
					# The far face stays at least amp + thick/2 out, so the floor
					# reaching under the wall (scene_view _grown) never shows past it.
					off = amp + thick / 2.0 + bump[i] * 0.5
				else:
					# The floor side moves outwards by the bump, never closer
					# than the flat wall.
					off = bump[i] - thick / 2.0
				var o := pts[c] + out[c] * off
				grid.append(Vector3(o.x, y, o.y))
				i += 1
		var verts := PackedVector3Array()
		var uvs := PackedVector2Array()
		for r in rows:
			for c in cols:
				var k := r * (cols + 1) + c
				var p00 := grid[k]
				var p01 := grid[k + 1]
				var p10 := grid[k + cols + 1]
				var p11 := grid[k + cols + 2]
				verts.append_array([p00, p01, p11, p00, p11, p10] if face > 0.0 else [p00, p11, p01, p00, p10, p11])
		for v in verts:
			uvs.append(Vector2(v.x, v.z))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		var st := SurfaceTool.new()
		st.create_from_arrays(arrays)
		st.generate_normals()
		st.commit(mesh)
	return mesh


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	for v in [a, b, c]:
		st.set_uv(Vector2(v.x, v.z))
		st.add_vertex(v)


# How fine the bumps of a floor are, for rooms of this size together: finer for small ones,
# coarser for big ones. In steps, so that a room that moves doesn't change it all the time.
static func step_for(size: float) -> float:
	var raw := maxf(STEP * 2.0, sqrt(size / 2800.0))
	return STEP * 2.0 * pow(2.0, floorf(log(raw / (STEP * 2.0)) / log(2.0) * 2.0 + 0.001) / 2.0)


# A piece of a rough floor or ceiling. Its slopes come from the noise itself, so that the
# pieces beside each other are lit alike where they meet.
const Self := preload("res://bumpy.gd")  # (an inner class doesn't see these functions)


class Patch:
	var n: FastNoiseLite
	var amp := 0.0
	var step := 0.5
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()

	func _init(seed: int, high: float, size: float, fine: float) -> void:
		n = Self.noise(seed + 101, size)
		amp = high
		step = fine

	# Ground triangles (three points each) made finer, then lifted by noise.
	# down = true for a ceiling (bumps hang down from y).
	func bumpy(tris: PackedVector2Array, y: float, down: bool, both: bool) -> void:
		var fine := PackedVector2Array()
		for i in range(0, tris.size() - 2, 3):
			Self._split(tris[i], tris[i + 1], tris[i + 2], fine, step)
		var at := {}
		var first := verts.size()
		var order := PackedInt32Array()
		var k := amp / 2.0 * (-1.0 if down else 1.0)
		for q in fine:
			var i = at.get(q)
			if i == null:
				i = verts.size()
				at[q] = i
				verts.append(Vector3(q.x, y + (n.get_noise_2d(q.x, q.y) + 1.0) * k, q.y))
				normals.append(Vector3((n.get_noise_2d(q.x - 0.1, q.y) - n.get_noise_2d(q.x + 0.1, q.y)) * k, 0.2,
						(n.get_noise_2d(q.x, q.y - 0.1) - n.get_noise_2d(q.x, q.y + 0.1)) * k).normalized())
				uvs.append(q)
			order.append(i)
		var count := verts.size() - first
		var sides := [true, false] if both else [not down]
		if both or down:
			var from := verts.size()
			if both:
				verts.append_array(verts.slice(first))
				uvs.append_array(uvs.slice(first))
				normals.append_array(normals.slice(first))
			else:
				from = first
			for i in range(from, from + count):
				normals[i] = -normals[i]
		for up in sides:
			var more := count if both and not up else 0
			for i in range(0, fine.size() - 2, 3):
				# Godot draws clockwise faces; on the map counter-clockwise faces down.
				var ccw := (fine[i + 1] - fine[i]).cross(fine[i + 2] - fine[i]) > 0.0
				index.append(order[i] + more)
				index.append(order[i + (1 if ccw == up else 2)] + more)
				index.append(order[i + (2 if ccw == up else 1)] + more)

	func flat(tris: PackedVector2Array, y: float, both: bool) -> void:
		for up in [true, false] if both else [true]:
			for i in range(0, tris.size() - 2, 3):
				var ccw := (tris[i + 1] - tris[i]).cross(tris[i + 2] - tris[i]) > 0.0
				for k in [0, 1, 2] if ccw == up else [0, 2, 1]:
					var q := tris[i + k]
					index.append(verts.size())
					verts.append(Vector3(q.x, y, q.y))
					normals.append(Vector3.UP if up else Vector3.DOWN)
					uvs.append(q)

	# What was gathered becomes a surface of the mesh; the next one starts empty.
	func commit(mesh: ArrayMesh, m: Material) -> void:
		if not index.is_empty():
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_INDEX] = index
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(mesh.get_surface_count() - 1, m)
		verts = PackedVector3Array()
		normals = PackedVector3Array()
		uvs = PackedVector2Array()
		index = PackedInt32Array()


# Halves the longest edge until none is longer than step. Neighbours halve the edge
# they share at the same points, so no cracks; long thin triangles come out fine too.
static func _split(a: Vector2, b: Vector2, c: Vector2, out: PackedVector2Array, step: float) -> void:
	var todo := [[a, b, c]]
	var limit := step * step
	while not todo.is_empty():
		var t: Array = todo.pop_back()
		var ab := (t[0] as Vector2).distance_squared_to(t[1])
		var bc := (t[1] as Vector2).distance_squared_to(t[2])
		var ca := (t[2] as Vector2).distance_squared_to(t[0])
		var most := maxf(ab, maxf(bc, ca))
		if most <= limit:
			out.append_array(t)
			continue
		var k := 0 if most == ab else (1 if most == bc else 2)
		var p: Vector2 = t[k]
		var q: Vector2 = t[(k + 1) % 3]
		var o: Vector2 = t[(k + 2) % 3]
		var m := (p + q) / 2.0
		todo.append([p, m, o])
		todo.append([m, q, o])


# A lumpy ball (leaves of a tree or a bush).
static func blob(radius: Vector3, amp: float, seed: int) -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 10
	sphere.rings = 6
	var arrays := sphere.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var n := noise(seed, 0.6)
	for i in verts.size():
		var v := verts[i]
		var k := 1.0 + n.get_noise_3dv(v * 1.7) * amp
		verts[i] = v * radius * k
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = null
	arrays[Mesh.ARRAY_TANGENT] = null
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.generate_normals()
	return st.commit()


# A generated tree or bush: its shape comes from `seed`, so each one differs.
static func plant(kind: String, seed: int, bark: Material, leaves: Material) -> Node3D:
	var root := Node3D.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	if kind == "tree_gen":
		var tall := rng.randf_range(1.8, 3.2)
		var trunk := CylinderMesh.new()
		trunk.top_radius = rng.randf_range(0.07, 0.12)
		trunk.bottom_radius = trunk.top_radius * rng.randf_range(1.4, 2.0)
		trunk.height = tall
		trunk.radial_segments = 7
		var t := MeshInstance3D.new()
		t.mesh = trunk
		t.material_override = bark
		t.position.y = tall / 2.0
		t.rotation = Vector3(rng.randf_range(-0.08, 0.08), 0, rng.randf_range(-0.08, 0.08))
		root.add_child(t)
		for i in rng.randi_range(2, 4):
			var r := rng.randf_range(0.55, 0.95)
			var c := MeshInstance3D.new()
			c.mesh = blob(Vector3(r, r * rng.randf_range(0.7, 1.0), r), 0.35, seed + i)
			c.material_override = leaves
			c.position = Vector3(rng.randf_range(-0.35, 0.35), tall * rng.randf_range(0.8, 1.05), rng.randf_range(-0.35, 0.35))
			root.add_child(c)
	else:
		for i in rng.randi_range(2, 4):
			var r := rng.randf_range(0.25, 0.5)
			var c := MeshInstance3D.new()
			c.mesh = blob(Vector3(r, r * rng.randf_range(0.6, 0.9), r), 0.4, seed + i)
			c.material_override = leaves
			c.position = Vector3(rng.randf_range(-0.3, 0.3), r * 0.6, rng.randf_range(-0.3, 0.3))
			root.add_child(c)
	return root


# How far a bumpy ceiling hangs below its own height at p (a room's bumps "b" and
# the seed of its first corner; the same sum as surface() above).
static func ceiling_drop(p: Vector2, amp: float, size: float, seed: int) -> float:
	return (noise(seed + 101, size).get_noise_2d(p.x, p.y) + 1.0) / 2.0 * amp if amp > 0.0 else 0.0


# ---------------- Stalagmites, stalactites, columns ----------------

const STONE := {               # kind -> [height, usual radius] at size 1, in squares
	"stalagmite_gen": [1.2, 0.26],
	"stalactite_gen": [1.2, 0.2],
	"column_gen": [3.0, 0.34]}
const FOOT := 0.12             # how far a standing one reaches into the floor, at size 1
const ROOT := 0.2              # how far a hanging one reaches up into its ceiling, at size 1

static var _stones := {}       # kind + seed -> stone(): the same number shares one mesh


# One dripstone: {mesh, half: Vector2 (its box on the ground, for walking), r: [radius
# from foot (or root) to tip in even steps], tall}. The shape comes from `seed`.
# Stalagmites and columns stand on y = 0, stalactites hang from it.
static func stone(kind: String, seed: int) -> Dictionary:
	var key := kind + str(seed)
	if _stones.has(key):
		return _stones[key]
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var tall: float = STONE[kind][0]
	var main: float = STONE[kind][1] * rng.randf_range(0.75, 1.35)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := Vector2.ZERO
	var radii := PackedFloat32Array()
	if kind == "column_gen":
		var waist := rng.randf_range(0.35, 0.65)
		var thin := rng.randf_range(0.4, 0.75)
		radii = _spire(st, Vector2.ZERO, main, tall, rng, 18, 12, func(t: float) -> float:
			var k := absf(t - waist) / maxf(waist, 1.0 - waist)
			return thin + (1.0 - thin) * k * k + 0.6 * exp(-t * 11.0) + 0.45 * exp(-(1.0 - t) * 7.0), false, FOOT)
		half = Vector2.ONE * main * 1.05
		for i in rng.randi_range(0, 3):  # small ones round its foot and its head
			var a := rng.randf() * TAU
			var r := main * rng.randf_range(0.3, 0.55)
			var at := Vector2(cos(a), sin(a)) * main * rng.randf_range(1.2, 1.7)
			_cone(st, at, r, tall * rng.randf_range(0.12, 0.3), rng, rng.randf() < 0.5, tall)
	else:
		var up := kind == "stalagmite_gen"
		radii = _cone(st, Vector2.ZERO, main, tall, rng, not up, 0.0)
		half = Vector2.ONE * main * 0.95
		for i in rng.randi_range(0, 3 if up else 4):
			var a := rng.randf() * TAU
			var r := main * rng.randf_range(0.35, 0.7)
			var h := tall * rng.randf_range(0.2, 0.65)
			var at := Vector2(cos(a), sin(a)) * (main * rng.randf_range(0.8, 1.2) + r * 0.4)
			_cone(st, at, r, h, rng, not up, 0.0)
			if h > tall * 0.4:
				half = half.max(at.abs() + Vector2.ONE * r * 0.7)
	st.index()
	st.generate_normals()
	var out := {"mesh": st.commit(), "half": half, "r": radii, "tall": tall}
	_stones[key] = out
	return out


static func _cone(st: SurfaceTool, at: Vector2, r: float, h: float, rng: RandomNumberGenerator, hangs: bool, top: float) -> PackedFloat32Array:
	var power := rng.randf_range(0.85, 1.35) if hangs else rng.randf_range(0.6, 1.0)
	var flare := rng.randf_range(0.2, 0.5) if hangs else rng.randf_range(0.4, 0.9)
	var soft := 5.0 if hangs else 9.0
	return _spire(st, at, r, h, rng, 11 if h > 0.6 else 6, 10 if h > 0.6 else 7,
			func(t: float) -> float: return pow(maxf(1.0 - t, 0.0), power) + flare * exp(-t * soft) * (1.0 - t), hangs, ROOT if hangs else FOOT, top)


# One round spike of rings: leaning a little, with ledges and dents. shape(t) = its
# width from foot (0) to tip (1). hangs: turned over, down from `top`.
static func _spire(st: SurfaceTool, at: Vector2, r: float, h: float, rng: RandomNumberGenerator, rings: int, sides: int, shape: Callable,
		hangs: bool, sink: float, top := 0.0) -> PackedFloat32Array:
	var n := noise(rng.randi(), 1.0)
	var bend := Vector2.from_angle(rng.randf() * TAU) * h * rng.randf_range(0.0, 0.1)
	var both := top == 0.0 and is_zero_approx(float(shape.call(1.0))) == false  # a column: no tip
	var radii := PackedFloat32Array()
	var grid: Array = []
	for i in rings + 2:
		var t := maxf(0.0, (i - 1.0) / rings)
		var y := -sink if i == 0 else h * t
		var wide := r * float(shape.call(t))
		if i > 0:
			radii.append(wide)
		wide *= 1.0 + 0.16 * n.get_noise_1d(t * h * 7.0 + 50.0)  # ledges
		var mid := at + bend * (sin(t * PI) if both else t * t)
		var ring := PackedVector3Array()
		for s in sides:
			var a := TAU * s / sides
			var d := Vector2(cos(a), sin(a))
			var k := 1.0 + 0.4 * n.get_noise_3d(d.x * 0.8, y * 1.1, d.y * 0.8)  # dents
			var q := mid + d * wide * k
			ring.append(Vector3(q.x, top - y if hangs else y, q.y))
		grid.append(ring)
	for i in grid.size() - 1:
		for s in sides:
			var z := (s + 1) % sides
			var a: Vector3 = grid[i][s]
			var b: Vector3 = grid[i][z]
			var c: Vector3 = grid[i + 1][z]
			var d: Vector3 = grid[i + 1][s]
			for tri in [[a, b, c], [a, c, d]]:  # clockwise from outside, as in surface()
				if hangs:
					tri.reverse()
				if (tri[1] - tri[0]).cross(tri[2] - tri[0]).length_squared() < 1e-14:
					continue  # the tip is one point
				for v in tri:
					st.set_smooth_group(0)
					st.add_vertex(v)
	return radii
