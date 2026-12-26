extends RefCounted
# How things lie on a floor, a wall or a ceiling (view.resting), as the GM set it in the Place surface
# window (place_surface.gd). It counts for every object and laid item that looks like that, in every
# scene: the rules bot keeps it in Foundry (messages resting-set, resting) and tells everybody.
#
#   list      kind -> {"floor" | "wall" | "ceiling": [x, y, z, w, lift]}: how it is turned from the
#             surface's own axes (frame()), and how far its lowest point is off the surface at size 1.
#             Only one of them set: that one counts on every surface.
#   put()     where and how it goes for a spot on a surface. Knows nothing of the GM's builder: whoever
#             puts things down uses it.
#   status()  what an object counts as for what is put on it: what the GM says ("as"), else what it is
#             attached to, else what it lies on itself.
# An object's mount side "m" (props.gd mount) may also be a direction "x,y,z", away from the surface, in
# the object's own axes: for things on walls and ceilings that lie there some other way.

const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const SURFACES := ["floor", "wall", "ceiling"]
const SIDES := {"base": Vector3.UP, "back": Vector3.FORWARD, "top": Vector3.DOWN}

var view
var list := {}
var _hulls := {}               # kind -> the corners its lowest point can be one of


func _init(v) -> void:
	view = v


func on_message(msg: Dictionary) -> void:
	if msg.get("first", false):
		list = {}
	var kinds = msg.get("kinds")
	for k in kinds if kinds is Dictionary else {}:
		if kinds[k] is Dictionary and not kinds[k].is_empty():
			list[k] = kinds[k]
		else:
			list.erase(k)


# Pictures and stalagmites have their own way of being placed.
static func can(kind: String) -> bool:
	return kind != "" and not Props.is_stone(kind) and not Models.Pic.is_pic(kind)


func has(kind: String) -> bool:
	return list.has(kind) and can(kind)


# [turn, lift] on that surface, or [] when nothing is set for this kind.
func of(kind: String, surface: String) -> Array:
	return read(list.get(kind, {}), surface) if can(kind) else []


static func read(set: Dictionary, surface: String) -> Array:
	for s in [surface] + SURFACES:
		var e = set.get(s)
		if e is Array and e.size() == 5:
			return [Basis(Quaternion(e[0], e[1], e[2], e[3]).normalized()), float(e[4])]
	return []


static func written(turn: Basis, lift: float) -> Array:
	var q := turn.get_rotation_quaternion()
	return [snappedf(q.x, 0.00001), snappedf(q.y, 0.00001), snappedf(q.z, 0.00001), snappedf(q.w, 0.00001), snappedf(lift, 0.0001)]


# What it does on a surface nobody set anything for: its base, back or top against it.
static func usual(kind: String, surface: String) -> Array:
	var n := normal_of(surface)
	var out: Vector3 = SIDES[Props.mount(kind)]
	if surface == "floor" and out == Vector3.UP or surface == "ceiling" and out == Vector3.DOWN:
		return [frame(n).inverse(), 0.0]
	if surface == "wall" and out == Vector3.FORWARD:
		return [frame(n).inverse() * Basis(Vector3.UP, PI), 0.0]
	return [Basis(Quaternion(out, Vector3.UP)) if out.dot(Vector3.UP) > -0.999 else Basis(Vector3.RIGHT, PI), 0.0]


static func normal_of(surface: String) -> Vector3:
	return {"wall": Vector3.BACK, "ceiling": Vector3.DOWN}.get(surface, Vector3.UP)


static func surface_of(n: Vector3) -> String:
	return "floor" if n.y > 0.5 else "ceiling" if n.y < -0.5 else "wall"


# A surface's own axes: Y away from it; -Z up on a wall, north on a floor.
static func frame(n: Vector3) -> Basis:
	var ahead := Vector3.UP if absf(n.y) <= 0.5 else Vector3.FORWARD
	if n.y < -0.5:
		ahead = Vector3.BACK
	var z := -(ahead - n * n.dot(ahead)).normalized()
	return Basis(n.cross(z), n, z)


# {pos, turn, m, lift} for a thing put down at p on something facing n. rot: turned that much on the
# surface. The middle of what one sees of it from there is at p.
func put(kind: String, surface: String, p: Vector3, n: Vector3, rot := 0.0, size := 1.0, v := 1.0) -> Dictionary:
	var how := of(kind, surface)
	return place(hull(kind), how, p, n, rot, size, v) if not how.is_empty() else {}


static func place(pts: PackedVector3Array, how: Array, p: Vector3, n: Vector3, rot := 0.0, size := 1.0, v := 1.0) -> Dictionary:
	var turned: Basis = Basis(Vector3.UP, rot) * how[0]
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for q in pts:
		var c := turned * (q * Vector3(size, size * v, size))
		lo = lo.min(c)
		hi = hi.max(c)
	if pts.is_empty():
		lo = Vector3.ZERO
		hi = Vector3.ZERO
	var f := frame(n)
	var mid := (lo + hi) / 2.0
	var out: Vector3 = (how[0] as Basis).inverse() * Vector3.UP
	return {"pos": p + f * Vector3(-mid.x, float(how[1]) * size - lo.y, -mid.z), "turn": (f * turned).orthonormalized(),
			"m": "%s,%s,%s" % [snappedf(out.x, 0.001), snappedf(out.y, 0.001), snappedf(out.z, 0.001)]}


# How a laid item goes on a surface, as the rules bot keeps it (bot.js lies): {x, y (the floor under it), z, h, r, m}.
# how: of() or usual() or upright_on().
func lie_on(kind: String, how: Array, p: Vector3, n: Vector3, rot := 0.0, size := 1.0) -> Dictionary:
	var at := place(hull(kind), how, p, n, rot, size)
	var o: Vector3 = at["pos"]
	var e: Vector3 = (at["turn"] as Basis).get_euler()
	var y: float = view.laid_y({"x": o.x, "z": o.z, "y": p.y})
	return {"x": o.x, "y": y, "z": o.z, "h": o.y - y, "r": [e.x, e.y, e.z], "m": at["m"]}


# On a wall that nobody set anything for: it hangs there upright, its back to the wall. The front of a model of
# the Library is +Z, as is usual in glTF files; our own objects face -Z.
func upright_on(kind: String, n: Vector3) -> Array:
	var away := Vector3(n.x, 0, n.z).normalized()
	if away == Vector3.ZERO:
		return usual(kind, surface_of(n))
	return [frame(n).inverse() * Basis.looking_at(-away if Models.is_kind(kind) else away), 0.0]


# It stands there as every object does, only turned on the spot: the ground's bumps and slopes count as usual.
static func upright(how: Array) -> bool:
	return absf(float(how[1])) < 0.0005 and ((how[0] as Basis).y - Vector3.UP).length() < 0.001


# ---------------- Sides ----------------

static func is_side(m) -> bool:
	return m is String and (SIDES.has(m) or side(m) != Vector3.ZERO)


# The direction away from the surface in the object's own axes; ZERO = not a side.
static func side(m: String) -> Vector3:
	if SIDES.has(m):
		return SIDES[m]
	var n := m.split_floats(",")
	return Vector3(n[0], n[1], n[2]).normalized() if n.size() == 3 and m.count(",") == 2 else Vector3.ZERO


# How far the object's origin is from the surface that this side of it lies on.
func offset(kind: String, m: String, size: float, v: float) -> float:
	var out := side(m)
	var low := INF
	for q in hull(kind):
		low = minf(low, (q * Vector3(size, size * v, size)).dot(out))
	return (-low if low < INF else 0.0) + lift(kind, out) * size


# The lift that was set for lying on this side, 0 when it lies some other way.
func lift(kind: String, out: Vector3) -> float:
	var set: Dictionary = list.get(kind, {})
	for s in set:
		var how := read(set, s)
		if not how.is_empty() and ((how[0] as Basis).inverse() * Vector3.UP).dot(out) > 0.9995:
			return how[1]
	return 0.0


# An object that lies on the floor as it was set for its kind, not simply upright.
func is_laid(o: Dictionary) -> bool:
	var how := of(o["kind"], "floor") if list.has(o["kind"]) else []
	if how.is_empty() or upright(how):
		return false
	var up := Basis.from_euler(Vector3(float(o.get("rx", 0.0)), 0.0, float(o.get("rz", 0.0)))).inverse() * Vector3.UP
	return up.dot((how[0] as Basis).inverse() * Vector3.UP) > 0.9995


func hull(kind: String) -> PackedVector3Array:
	if _hulls.has(kind):
		return _hulls[kind]
	var n: Node3D = Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, func(_spec, _local): return null)
	var pts := corners(n)
	n.free()
	if not Models.is_kind(kind) or not Models._load(kind).is_empty():  # (not here yet: another shape later)
		_hulls[kind] = pts
	return pts


# The outermost points of everything drawn, in the node's own space.
static func corners(node: Node3D) -> PackedVector3Array:
	var pts := PackedVector3Array()
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var xf: Transform3D = Models._local_xf(mi, node)
		for i in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(i)
			if not arrays.is_empty() and arrays[Mesh.ARRAY_VERTEX] != null:
				pts.append_array(xf * (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array))
	if pts.size() < 9:
		return pts
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	var shape := mesh.create_convex_shape(true, false)
	return shape.points if shape != null and shape.points.size() >= 3 else pts


# ---------------- What it counts as ----------------

func status(id: int) -> String:
	var seen := {}
	while view.props.has(id) and not seen.has(id):
		seen[id] = true
		var o: Dictionary = view.props[id]
		if int(o.get("as", 0)) > 0:
			return SURFACES[int(o["as"]) - 1]
		var on: int = view.prop_by_uid(int(o.get("p", 0)))
		if on >= 0:
			id = on
			continue
		if o.get("t", false) or view.footing.rests(id):
			return "floor"
		var m := str(o.get("m", ""))
		return surface_of(Basis.from_euler(Vector3(float(o.get("rx", 0.0)), float(o["rot"]), float(o.get("rz", 0.0)))) * side(m if m != "" else Props.mount(o["kind"])))
	return "floor"


# ---------------- Flat sides ----------------

# The sides a thing can lie on: those of the tightest skin around it, so a table's four feet are one
# side. [{n (outwards), tris: [a, b, c, ...]}, ...], the biggest first.
static func flat_sides(pts: PackedVector3Array) -> Array:
	var box := AABB(pts[0], Vector3.ZERO) if not pts.is_empty() else AABB()
	for p in pts:
		box = box.expand(p)
	var big := box.size.length()
	if pts.size() < 3 or big <= 0.0:
		return []
	var grid := big / 300.0
	while pts.size() > 300:  # (a round thing: neighbours count as one)
		var some := {}
		for p in pts:
			some[p.snappedf(grid)] = p
		pts = PackedVector3Array(some.values())
		grid *= 1.5
	var out: Array = []
	for t in _skin(pts, big * 0.0005):
		var a: Vector3 = t[0]
		var n: Vector3 = t[3]
		var area: float = (t[1] - a).cross(t[2] - a).length()
		var into = null
		for s in out:
			if n.dot(s["n"]) > 0.9995 and absf(n.dot(a) - n.dot(s["tris"][0])) < big * 0.004:
				into = s
				break
		if into == null:
			into = {"n": n, "tris": PackedVector3Array(), "area": 0.0}
			out.append(into)
		if area > into.get("most", 0.0):  # (its biggest triangle says best which way it faces)
			into["most"] = area
			into["n"] = n
		into["tris"].append_array([a, t[1], t[2]])
		into["area"] += area
	out.sort_custom(func(x, y): return x["area"] > y["area"])
	return out


# The convex skin of the points as triangles [a, b, c, normal outwards], built point by point.
static func _skin(pts: PackedVector3Array, eps: float) -> Array:
	var a := pts[0]
	var b := a
	for p in pts:
		if p.distance_squared_to(a) > b.distance_squared_to(a):
			b = p
	var c := a
	var far := 0.0
	for p in pts:
		var d := (p - a).cross(b - a).length()
		if d > far:
			far = d
			c = p
	if far <= 0.0:
		return []
	var n := (b - a).cross(c - a).normalized()
	var e := a
	far = eps
	for p in pts:
		if absf(n.dot(p - a)) > far:
			far = absf(n.dot(p - a))
			e = p
	if e == a:  # flat, like a sheet of paper: its front and its back
		var x := (b - a).normalized()
		var y := n.cross(x)
		var flat := PackedVector2Array()
		for p in pts:
			flat.append(Vector2((p - a).dot(x), (p - a).dot(y)))
		var ring := Geometry2D.convex_hull(flat)
		var out: Array = []
		for i in range(1, ring.size() - 2):
			var q := [ring[0], ring[i], ring[i + 1]].map(func(r: Vector2): return a + x * r.x + y * r.y)
			out.append([q[0], q[1], q[2], n])
			out.append([q[0], q[2], q[1], -n])
		return out
	var inside := (a + b + c + e) / 4.0
	var faces: Array = []
	for t in [[a, b, c], [a, b, e], [a, c, e], [b, c, e]]:
		faces.append(_face(t[0], t[1], t[2], inside))
	for p in pts:
		var seen := faces.filter(func(f): return (f[3] as Vector3).dot(p - f[0]) > eps)
		if seen.is_empty():
			continue
		var rim := {}
		for f in seen:
			for i in 3:
				var back := [f[(i + 1) % 3], f[i]]
				if rim.has(back):
					rim.erase(back)
				else:
					rim[[f[i], f[(i + 1) % 3]]] = true
		faces = faces.filter(func(f): return (f[3] as Vector3).dot(p - f[0]) <= eps)
		for r in rim:
			if (r[1] - r[0]).cross(p - r[0]).length() > 1e-12:
				faces.append(_face(r[0], r[1], p, inside))
	return faces


# (Its corners go round so that the normal points outwards.)
static func _face(a: Vector3, b: Vector3, c: Vector3, inside: Vector3) -> Array:
	var n := (b - a).cross(c - a).normalized()
	return [a, b, c, n] if n.dot(a - inside) >= 0.0 else [a, c, b, -n]
