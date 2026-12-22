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
	for face in [1.0, -1.0]:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var grid: Array = []
		for r in rows + 1:
			var row: Array = []
			var y := height * r / rows
			for c in cols + 1:
				var t := length * c / cols
				var g := a + dir * t
				# Noise is read at the world position and pushed along a
				# direction blended between the corners, so walls sharing a
				# corner move it the same way and stay joined.
				var normal: Vector2 = na.lerp(nb, t / maxf(length, 0.001)).normalized()
				var bump01 := (n.get_noise_3d(g.x, y, g.y) + 1.0) / 2.0 * amp
				var off: float
				if both:
					off = face * (thick / 2.0 + bump01 * 0.4)
				elif face > 0.0:
					# The far face stays at least amp + thick/2 out, so the floor
					# reaching under the wall (scene_view _grown) never shows past it.
					off = amp + thick / 2.0 + bump01 * 0.5
				else:
					# The floor side moves outwards by the bump, never closer
					# than the flat wall.
					off = bump01 - thick / 2.0
				var o: Vector2 = g + normal * off
				row.append(Vector3(o.x, y, o.y))
			grid.append(row)
		for r in rows:
			for c in cols:
				var p00: Vector3 = grid[r][c]
				var p01: Vector3 = grid[r][c + 1]
				var p10: Vector3 = grid[r + 1][c]
				var p11: Vector3 = grid[r + 1][c + 1]
				if face > 0.0:
					_tri(st, p00, p01, p11)
					_tri(st, p00, p11, p10)
				else:
					_tri(st, p00, p11, p01)
					_tri(st, p00, p10, p11)
		st.generate_normals()
		st.commit(mesh)
	return mesh


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	for v in [a, b, c]:
		st.set_uv(Vector2(v.x, v.z))
		st.add_vertex(v)


# Ground triangles (three points each) made finer, then lifted by noise.
# down = true for a ceiling (bumps hang down from y).
static func surface(tris: PackedVector2Array, y: float, amp: float, size: float, seed: int, down: bool, both: bool) -> ArrayMesh:
	var n := noise(seed + 101, size)
	# Finer for small rooms, coarser for big ones (about 30000 points at most).
	var total := 0.0
	for i in range(0, tris.size() - 2, 3):
		total += absf((tris[i + 1] - tris[i]).cross(tris[i + 2] - tris[i])) / 2.0
	var step := maxf(STEP, sqrt(total / 5000.0))
	var fine := PackedVector2Array()
	for i in range(0, tris.size() - 2, 3):
		_split(tris[i], tris[i + 1], tris[i + 2], fine, 0, step)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sides := [true, false] if both else [not down]
	for up in sides:
		for i in range(0, fine.size() - 2, 3):
			var pts: Array = []
			for k in 3:
				var q := fine[i + k]
				var h := (n.get_noise_2d(q.x, q.y) + 1.0) / 2.0 * amp
				pts.append(Vector3(q.x, y - h if down else y + h, q.y))
			# Godot draws clockwise faces; on the map counter-clockwise faces down.
			var ccw := (fine[i + 1] - fine[i]).cross(fine[i + 2] - fine[i]) > 0.0
			if ccw == up:
				_tri(st, pts[0], pts[1], pts[2])
			else:
				_tri(st, pts[0], pts[2], pts[1])
	st.generate_normals()
	return st.commit()


static func _split(a: Vector2, b: Vector2, c: Vector2, out: PackedVector2Array, depth: int, step: float) -> void:
	var longest := maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a)))
	if longest <= step * 2.0 or depth >= 6 or out.size() > 30000:
		out.append_array([a, b, c])
		return
	var ab := (a + b) / 2.0
	var bc := (b + c) / 2.0
	var ca := (c + a) / 2.0
	_split(a, ab, ca, out, depth + 1, step)
	_split(ab, b, bc, out, depth + 1, step)
	_split(ca, bc, c, out, depth + 1, step)
	_split(ab, bc, ca, out, depth + 1, step)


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
