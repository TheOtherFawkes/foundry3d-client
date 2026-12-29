extends RefCounted
# The ground as it is drawn, and how bodies, cameras and objects stand on it (view.footing).
#
# Walking, ways, stairs and lines of sight go by the level of a floor (scene_view.gd
# ground_at). What is seen lies a little higher: a floor has a thickness, a rough one has
# bumps as high as a hand, and hills are drawn in flat triangles. So:
# - bodies walk on the level and are drawn on the ground that is seen (foot, avatar.gd stand_on);
# - a player's camera goes by the average of the ground around it (glide), so bumps don't shake it;
# - objects are put on the ground that is seen where they stand (seat). That gives ordinary
#   numbers (height above the floor, tilt), which are saved: nobody else has to work them out,
#   and objects placed before this stay as they are until they are moved.

const Bumpy := preload("res://bumpy.gd")
const Props := preload("res://props.gd")
const Models := preload("res://models.gd")
const Rooms := preload("res://rooms.gd")
const AUTO := 0                # an object's "sit": small things lean with the ground, big ones stay level
const LEVEL := 1
const TILTED := 2
const NOT_YET := -1            # (the generator's: put on the ground when the scene is loaded)
const AROUND := 0.8            # squares around a camera whose average height counts
const SMALL := 0.75            # squares: up to this big things lean, on hills. On bumps: half as big as those
const STEEPEST := 0.7          # radians
const HIDES := 0.6             # the part of its height that may stick in the ground at most

var view
var _bounds := {}              # kind -> its box at size 1
var _noted_in := Rect2()
var _noted := {}               # objects the terrain is being shaped under -> whether they stood on it


func _init(v) -> void:
	view = v


# ---------------- The ground that is seen ----------------

# What lies there: a merged room, a ground area, or the terrain (null). follows: the object
# stands on whatever the ground storey has there; else what is on level y (false = nothing).
func what(p: Vector2, y: float, follows := false):
	var sh
	if follows:
		view._terrain_shapes()
		var cell := Vector2i(floori(p.x / view.ON_CELL), floori(p.y / view.ON_CELL))
		sh = _first(view._on_cells.get(cell, []), p)
	else:
		sh = _first(view.shapes_at(y), p)
	if not view.hollow.is_empty():
		var ground: float = (view.terrain.height_at(p.x, p.y) if sh == null else float(sh["y"])) if follows else y
		var cave: float = view.hollow.low(p, ground, sh != null) if follows else view.hollow.stand(p, y, 1.5, 1.5, sh != null)
		if cave > -INF:
			return {"rock": true, "y": cave}
	if follows:
		return sh
	if sh != null:
		return sh
	if absf(y) < 0.01:
		return null
	var gi: int = view.ground_index_at(p, y)
	return view.grounds[gi] if gi >= 0 else false


func _first(list: Array, p: Vector2):
	for sh in list:
		if view._shape_box(sh).has_point(p) and Rooms.inside([sh], p):
			return sh
	return null


# How high it is drawn at p.
func top(on, p: Vector2) -> float:
	if on == null:
		return view.terrain.drawn_at(p)
	var y := float(on["y"])
	if on.has("rock"):
		var got: float = view.hollow.near(p, y)
		return got if got > -INF else y
	if not on.has("room"):
		return y + 0.012  # (scene_view.gd _build_upper_grounds)
	var b: Array = view.rooms[on["room"]]["b"]
	if float(b[0]) <= 0.0:
		return y + view.FLOOR_THICK / 2.0
	var got: float = _on_tile(y, p)
	return got if got > -INF else y + view.FLOOR_THICK / 2.0 + _bump(on, b, p)


# A rough floor is met by its real triangles: in big caves they are too large to follow the noise.
func _on_tile(y: float, p: Vector2) -> float:
	var best := -INF
	for mi: MeshInstance3D in view.built.tile_nodes("floor", y, p):
		var tm: TriangleMesh = view._tri_mesh(mi.mesh)
		if tm == null:
			continue
		var hit := tm.intersect_ray(Vector3(p.x, 1000.0, p.y), Vector3.DOWN)
		if not hit.is_empty():
			best = maxf(best, y + float(hit["position"].y))
	return best


func _bump(sh: Dictionary, b: Array, p: Vector2) -> float:
	return (_noise(sh, b).get_noise_2d(p.x, p.y) + 1.0) / 2.0 * float(b[0]) * 0.3


func _noise(sh: Dictionary, b: Array) -> FastNoiseLite:
	var seed := Bumpy.seed_of(view.seed_point(view.rooms[sh["room"]])) + 101
	var n: FastNoiseLite = sh.get("noise")
	if n == null or n.seed != seed or not is_equal_approx(n.frequency, 1.0 / maxf(float(b[1]), 0.01)):
		n = Bumpy.noise(seed, float(b[1]))
		sh["noise"] = n
	return n


# ---------------- Bodies and cameras ----------------

# How much higher than y the feet of a body are drawn, whose own height at p is y.
func foot(p: Vector2, y: float) -> float:
	var g: float = view.ground_at(p, y)
	if view.on_ramp or absf(y - g) > 0.3:
		return 0.0  # steps are where they are; whoever falls isn't there yet
	return top(view.on_floor, p) - y


# The height a gravestone stands at that is on level y at p: as deep as its foot reaches.
func under(p: Vector2, y: float) -> float:
	var up := 0.0
	for q in [Vector2.ZERO, Vector2(0.2, 0), Vector2(-0.2, 0), Vector2(0, 0.2), Vector2(0, -0.2)]:
		up += foot(p + q, y) / 5.0
	return y + up


var glide_on := ""            # what glide() found there: from one to the other its answer jumps


# The same for a camera, without the bumps: the middle of a rough floor's, the average of
# the ground around it on hills.
func glide(p: Vector2, y: float) -> float:
	var g: float = view.ground_at(p, y)
	glide_on = "stairs" if view.on_ramp else "air"
	if view.on_ramp or y - g > 0.02:
		return 0.0
	var on = view.on_floor
	if on != null and on.has("rock"):
		glide_on = "rock"
		var all := 0.0
		for i in 7:
			var h: float = view.hollow.near(p + (Vector2.from_angle(i * TAU / 6.0) * AROUND * 0.6 if i > 0 else Vector2.ZERO), y, 0.6)
			all += h - y if h > -INF else 0.0
		return clampf(all / 7.0, -0.3, 0.3)
	glide_on = "floor %s" % on["id"] if on != null and on.has("room") and on.has("id") else "floor" if on != null else "ground"
	if on != null:
		return (view.FLOOR_THICK / 2.0 + float(view.rooms[on["room"]]["b"][0]) * 0.15) if on.has("room") else 0.0
	var sum := 0.0
	for i in 13:  # here, and on two rings around it
		var q := p
		if i > 0:
			q += Vector2.from_angle(i * TAU / 6.0 + (0.5 if i > 6 else 0.0)) * AROUND * (0.5 if i <= 6 else 1.0)
		sum += view.terrain.drawn_at(q) - y
	return clampf(sum / 13.0, -0.5, 0.5)


# ---------------- Objects ----------------

func bounds(kind: String) -> AABB:
	if not _bounds.has(kind):
		var n: Node3D = Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, func(_spec, _local): return null)
		_bounds[kind] = Models._bounds(n)
		n.free()
	return _bounds[kind]


# Whether an object of this kind stands on the ground at all: not hanging, not on a wall.
static func stands(kind: String, mount := "") -> bool:
	return (mount if mount != "" else Props.mount(kind)) == "base" and kind != "column_gen"


# Where an object stands on the ground at (x, z): {h, rx, rz} = its height above y and its
# tilt; {} = there is no ground. y, follows: as an object's "y" and "t"; v: its stretch.
func seat(kind: String, x: float, z: float, y: float, follows: bool, rot: float, size: float, v := 1.0, sit := AUTO) -> Dictionary:
	var at := Vector2(x, z)
	var on = what(at, y, follows)
	if on is bool:
		return {}
	var out := {"h": 0.0, "rx": 0.0, "rz": 0.0, "uneven": false}
	var box := bounds(kind)
	var tall := box.size.y * size * v
	# Models made round their middle stand on their lowest point. A rock or a tree that reaches
	# a little into the ground is made that way; through an upper floor it would show below.
	var under := 0.0
	if not Props.is_stone(kind) and (not follows or -box.position.y > box.size.y * 0.35):
		under = -box.position.y * size * v
	var even: bool = (view.terrain.flat_in(Rect2(at, Vector2.ZERO).grow(0.1 + box.size.length() * size))) if on == null \
			else not on.has("rock") and (not on.has("room") or float(view.rooms[on["room"]]["b"][0]) <= 0.0)
	if even:
		out["h"] = _tidy(top(on, at) - y + under)
		return out
	# What it stands on: a tree on its trunk, everything else on all of it.
	var solid: Array = Models.foot(kind) if Models.is_kind(kind) else (Props.KINDS[kind]["solid"] if Props.KINDS.has(kind) and not Props.is_stone(kind) else [])
	var half := Vector2(box.size.x, box.size.z) / 2.0
	var mid := Vector2(box.get_center().x, box.get_center().z)
	if solid.size() >= 2 and minf(solid[0], solid[1]) > 0.0 and solid[0] * solid[1] < half.x * half.y * 0.3:
		half = Vector2(solid[0], solid[1])
		mid = Vector2(solid[2], solid[3]) if solid.size() >= 4 else Vector2.ZERO
	elif Props.is_stone(kind):
		half *= 0.5  # (its foot is wider than what one sees of it)
	half *= size * 0.95
	mid *= size
	var nx := clampi(ceili(half.x / 0.2), 1, 3)
	var nz := clampi(ceili(half.y / 0.2), 1, 3)
	var spots := PackedVector2Array()   # in the object's own directions, from its origin
	var ups := PackedFloat32Array()
	var sum := 0.0
	for j in range(-nz, nz + 1):
		for i in range(-nx, nx + 1):
			var q := mid + Vector2(half.x * i / nx, half.y * j / nz)
			var g := at + q.rotated(-rot)
			if on != null and not (i == 0 and j == 0) and (view.hollow.near(g, on["y"]) == -INF if on.has("rock") else not Rooms.inside([on], g)):
				continue  # (beyond the wall it stands at)
			var h := top(on, g) - y
			spots.append(q)
			ups.append(h)
			sum += h
	var mean := sum / ups.size()
	# The plane that fits the ground best: height at the origin, slope along both directions.
	var slope := Vector2.ZERO
	var c := Vector2.ZERO
	for q in spots:
		c += q / spots.size()
	var xx := 0.0
	var xy := 0.0
	var yy := 0.0
	var xh := 0.0
	var yh := 0.0
	var least := INF
	var most := -INF
	for i in spots.size():
		var q := spots[i] - c
		xx += q.x * q.x
		xy += q.x * q.y
		yy += q.y * q.y
		xh += q.x * (ups[i] - mean)
		yh += q.y * (ups[i] - mean)
		least = minf(least, ups[i])
		most = maxf(most, ups[i])
	out["uneven"] = most - least > 0.02
	if leans(kind, box.size * Vector3(size, size * v, size), sit, on):
		var det := xx * yy - xy * xy
		if det > 1e-9:
			slope = Vector2(xh * yy - yh * xy, yh * xx - xh * xy) / det
			slope = slope.limit_length(tan(STEEPEST))
	var over := 0.0  # how far the ground sticks out of that plane
	for i in spots.size():
		over = maxf(over, ups[i] - mean - slope.dot(spots[i] - c))
	# At its average height, but never so that only a bit of it looks out.
	out["h"] = _tidy(mean - slope.dot(c) + maxf(0.0, over - tall * HIDES) + under)
	if slope != Vector2.ZERO:
		# Leaning, and still facing the same way seen from above.
		var n := Vector3(-slope.x, 1.0, -slope.y).normalized()
		var back := Vector3(0.0, slope.y, 1.0).normalized()
		var e := Basis(n.cross(back), n, back).get_euler()
		out["rx"] = snappedf(e.x, 0.00001)
		out["rz"] = snappedf(e.z, 0.00001)
	return out


# Up to a hair (this is how heights are saved); never a hair too low.
static func _tidy(h: float) -> float:
	return ceilf(h * 100.0 - 0.01) / 100.0


# Whether it leans with the ground: when told to, or by itself when it is small.
func leans(kind: String, size: Vector3, sit: int, on) -> bool:
	if Props.is_stone(kind) or sit == LEVEL:
		return false
	if sit == TILTED:
		return true
	var small := SMALL
	if on != null and on.has("room"):
		small = clampf(float(view.rooms[on["room"]]["b"][1]) * 0.5, 0.4, 1.0)
	return maxf(size.x, maxf(size.y, size.z)) <= small


# Whether what a ray met (scene_view.gd surface_hit) is the floor or ground of a level.
func is_ground(hit: Dictionary, y: float) -> bool:
	var p: Vector3 = hit["position"]
	var at := Vector2(p.x, p.z)
	var on = what(at, y, absf(y) < 0.01)
	return not on is bool and absf(top(on, at) - p.y) < 0.06 and view.prop_of_node(hit.get("node")) < 0


# The setting makes a difference for it.
func can_sit(id: int) -> bool:
	var o: Dictionary = view.props[id]
	return int(o.get("p", 0)) == 0 and stands(o["kind"], str(o.get("m", ""))) and not Props.is_stone(o["kind"])


func set_sit(id: int, sit: int) -> void:
	if sit == AUTO:
		view.props[id].erase("sit")
	else:
		view.props[id]["sit"] = sit
	view.props[id].erase("seat")  # (one that lies on its side stands up)
	put(id)


func _seat_of(o: Dictionary) -> Dictionary:
	return seat(o["kind"], o["x"], o["z"], o["y"], o.get("t", false), o["rot"], o["size"], float(o.get("v", 1.0)), maxi(int(o.get("sit", AUTO)), 0))


# True for an object that stands on the ground as it is: moving it, it goes on doing so. One
# that was raised, sunk or tilted by hand keeps that. (Older ones stand on the bare level.)
func rests(id: int) -> bool:
	if not view.props.has(id):
		return false
	var o: Dictionary = view.props[id]
	if int(o.get("p", 0)) != 0 or not stands(o["kind"], str(o.get("m", ""))):
		return false
	if not _is_known(o):
		_know(o, _find_out(o))
	return o["seat"][4]


func _find_out(o: Dictionary) -> bool:
	var h := float(o.get("h", 0.0))
	var up := Basis.from_euler(Vector3(float(o.get("rx", 0.0)), 0.0, float(o.get("rz", 0.0)))).y
	if h == 0.0 and up.y > 0.99999:
		return true
	var s := _seat_of(o)
	if s.is_empty():
		return false
	if _is_tipped(o):  # it lies there, on its side perhaps
		return absf(h + _lowest(o) - _ground_of(o)) < 0.12
	var near := 0.08 if s["uneven"] else 0.021
	return absf(h - float(s["h"])) < near and up.angle_to(Basis.from_euler(Vector3(s["rx"], 0.0, s["rz"])).y) < near * 2.0


# Lying, not only at a slant: it stays as it was turned and touches the ground with its lowest point.
func _is_tipped(o: Dictionary) -> bool:
	return view.resting.is_laid(o) or Basis.from_euler(Vector3(float(o.get("rx", 0.0)), 0.0, float(o.get("rz", 0.0)))).y.y < 0.8 and not _is_seat(o)


# Tilted like this by the steep ground it stands on.
func _is_seat(o: Dictionary) -> bool:
	if o.has("seat") and o["seat"][5] and _is_known(o):
		return true
	var s := _seat_of(o)
	return not s.is_empty() and absf(float(o.get("rx", 0.0)) - s["rx"]) < 0.02 and absf(float(o.get("rz", 0.0)) - s["rz"]) < 0.02


# How far its lowest point is above its foot (mostly below: < 0) as it is turned now. (With the
# distance to the floor the GM set for lying like this, resting.gd.)
func _lowest(o: Dictionary) -> float:
	var b := Basis.from_euler(Vector3(float(o.get("rx", 0.0)), 0.0, float(o.get("rz", 0.0))))
	var low := INF
	for p in view.resting.hull(o["kind"]):
		low = minf(low, (b * (p * view.prop_scale(o))).y)
	return low - view.resting.lift(o["kind"], b.inverse() * Vector3.UP) * float(o["size"]) if low < INF else 0.0


func tipped(id: int) -> bool:
	var o: Dictionary = view.props[id]
	return int(o.get("p", 0)) == 0 and stands(o["kind"], str(o.get("m", ""))) and _is_tipped(o)


# It stood or lay on the ground and was turned by hand: it goes on touching the ground.
func turned(id: int) -> void:
	if tipped(id):
		_lay(id)
	elif absf(float(view.props[id].get("rx", 0.0))) < 0.01 and absf(float(view.props[id].get("rz", 0.0))) < 0.01:
		put(id)


func _lay(id: int) -> void:
	var o: Dictionary = view.props[id]
	view.set_prop_h(id, _tidy(_ground_of(o) - _lowest(o)))
	_know(o, true)


# What is known of an object on the GM's screen, "seat": [h, rx, rz, the ground under its middle
# over its level, whether it stands on it, whether its tilt is the ground's]. So one can tell when the floor under it was changed.
func _know(o: Dictionary, stood: bool, seated := false) -> void:
	o["seat"] = [o.get("h", 0.0), o.get("rx", 0.0), o.get("rz", 0.0), _ground_of(o), stood, seated]


func _is_known(o: Dictionary) -> bool:
	var k = o.get("seat")
	return k != null and k[0] == o.get("h", 0.0) and k[1] == o.get("rx", 0.0) and k[2] == o.get("rz", 0.0)


func _ground_of(o: Dictionary) -> float:
	var on = what(Vector2(o["x"], o["z"]), o["y"], o.get("t", false))
	return 0.0 if on is bool else top(on, Vector2(o["x"], o["z"])) - float(o["y"])


var _unknown: Array = []


# Every frame on the GM's screen: finds out about new ones, a little at a time.
func learn() -> void:
	var began := Time.get_ticks_usec()
	while not _unknown.is_empty() and Time.get_ticks_usec() - began < 1500:
		rests(_unknown.pop_back())


func forget(id: int) -> void:
	if view.fx != null and view.fx.dm:
		view.props[id].erase("seat")
		_unknown.append(id)


# The floors near it were built anew: it stands on them as they are now. (Not one whose floor
# is what it was.)
func floor_built(id: int) -> void:
	var o: Dictionary = view.props[id]
	if view.scene_loading or not o.has("seat"):
		return
	var own: bool = not o.has("world")
	if own and (view.applying or view.fx == null or not view.fx.dm):
		forget(id)  # the scene data says how it stands
	elif o["seat"][4] and _is_known(o) and absf(_ground_of(o) - float(o["seat"][3])) > 0.005:
		if own:
			put_in_time(id, view.settled_at)
		else:
			put(id)


# Puts it on the ground where it is now.
func put(id: int) -> void:
	var o: Dictionary = view.props[id]
	if not view.hollow.is_empty():
		_on_slope(id, o)
	if o.has("seat") and o["seat"][4] and not o["seat"][5] and _is_tipped(o):
		_lay(id)
		return
	var s := _seat_of(o)
	if s.is_empty():
		return
	if o.get("rx", 0.0) != s["rx"] or o.get("rz", 0.0) != s["rz"]:
		view.set_prop_tilt(id, s["rx"], s["rz"])
	if o.get("h", 0.0) != s["h"]:
		view.set_prop_h(id, s["h"])
	_know(o, true, true)


# In a carved cave the floor rises and falls: what is moved along it is on a floor of another height
# after a while, the one that is closest to where it is.
func _on_slope(id: int, o: Dictionary) -> void:
	var at := Vector2(o["x"], o["z"])
	if what(at, o["y"], o.get("t", false)) is Dictionary:
		return
	var y := float(o["y"]) + float(o.get("h", 0.0))
	var got: float = view.hollow.near(at, y)
	if got > view.terrain.height_at(at.x, at.y) and view.hollow.inside(at, got):
		relevel(id, got)


# The object belongs to the floor at height y now, and what hangs on it too. It goes up or down with it.
func relevel(id: int, y: float) -> void:
	var o: Dictionary = view.props[id]
	var up := snappedf(y, 0.01) - float(o["y"])
	if o.get("t", false):
		o.erase("t")
	(o["node"] as Node3D).position.y += up
	view._follow(id)
	o["y"] = float(o["y"]) + up
	var on: Array = view.children_of(id)
	var seen := {}
	while not on.is_empty():
		var c: int = on.pop_back()
		if seen.has(c):
			continue
		seen[c] = true
		view.props[c]["y"] = snappedf(float(view.props[c]["y"]) + up, 0.01)
		view.props[c]["h"] = _tidy(float(view.props[c].get("h", 0.0)) - up)
		on.append_array(view.children_of(c))
	view._rel_update(id)


# While many objects are dragged: as many as there is time for, the others when it ends.
var _late := {}


func put_in_time(id: int, began: int) -> void:
	if Time.get_ticks_usec() - began < 4000:
		put(id)
		_late.erase(id)
	else:
		_late[id] = true


func finish() -> void:
	for id in _late:
		if view.props.has(id):
			put(id)
	_late = {}


# On its side, or as the GM set it for its kind: its tilt is its own, not the ground's.
func lies_flat(o: Dictionary) -> bool:
	return _is_tipped(o)


# It lies there as it was turned (resting.gd): on the floor or ground under it.
func lie(id: int) -> void:
	_know(view.props[id], true)
	put(id)


# Does something to an object (move, turn, resize); if it stood on the ground, it does after it too.
func keep(id: int, change: Callable) -> void:
	var on := rests(id)
	change.call()
	if on and view.props.has(id):
		put(id)


# A generated map (scene data): its objects are put on the ground when it is loaded, because
# only then the ground is there.
static func mark_new(scene: Dictionary) -> void:
	for o: Array in scene["props"]:
		if stands(o[0], str(o[16]) if o.size() > 16 else "") and (o.size() < 12 or (float(o[11]) == 0.0 and (o.size() < 14 or (float(o[12]) == 0.0 and float(o[13]) == 0.0)))):
			while o.size() < 21:
				o.append([-1, 0, -1, -1.0, "", -1, 0.0, 0.0, 0.0, 0, 0, "", 1.0, 0, 0.0, 0.0][o.size() - 5])
			o.append(NOT_YET)


func put_new(id: int) -> void:
	var o: Dictionary = view.props[id]
	if int(o.get("sit", 0)) == NOT_YET:
		o.erase("sit")
		put(id)


# Something a script or the GM laid down during the game, on level y.
func lay(id: int) -> void:
	var o: Dictionary = view.props[id]
	if not stands(o["kind"]):
		return
	var at := Vector2(o["x"], o["z"])
	var on = what(at, o["y"])
	if (on is bool or on == null) and absf(view.terrain_y(at) - float(o["y"])) < 1.0:
		o["t"] = true
		o["y"] = view.terrain_y(at)
	put(id)


# The terrain in r is about to be shaped: which objects stand on it?
func note(r: Rect2) -> void:
	if _noted_in.encloses(r):
		return
	_noted_in = r
	for id in view.props:
		var o: Dictionary = view.props[id]
		if o.get("t", false) and not _noted.has(id) and r.has_point(Vector2(o["x"], o["z"])):
			_noted[id] = rests(id)


# ... and now it is.
func shaped() -> void:
	_noted_in = Rect2()
	for id in _noted:
		if _noted[id] and view.props.has(id):
			put(id)
	_noted = {}
