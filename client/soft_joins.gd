extends RefCounted
# Soft edges where different surfaces meet (soft_edges.gd has those between two textures that
# lie side by side): each look goes on a little over the other one, with the same ragged rim.
# Where the GM asked for it: areas in view.soft with a kind "k":
#   "floor"   a room's floor and the ground outside it, where no wall stands between them
#   "foot"    a wall and the floor or ground it stands on
#   "corner"  two walls that meet at an angle
#   "roof"    a wall and the ceiling on it
#   "eave"    the outside of a wall and the roof on it, seen from outside and above
# A wall has two sides: an area counts for the side whose line, PROBE from the wall's middle,
# lies in it. Objects and stairs carry their own ("se" in view.props and view.ramps: how wide what
# they stand on climbs up on them; for objects that can be another object).
# Shut doors count as walls: the band lies on the leaf and turns with it.
#
# How it is drawn: the triangles that are really there are cut out along the edge
# (sticker_cut.gd finds them), and the other surface's texture is laid on them, fading with the
# distance from the edge. Village walls and objects bring textures that can't be laid on
# anything else, so there only the other side goes on over them.
#
# After a change only what is near it is looked at anew (changed), some milliseconds per
# frame (work); the cutting goes on on other threads meanwhile.

const Bumpy := preload("res://bumpy.gd")
const Cut := preload("res://sticker_cut.gd")
const RoomBuild := preload("res://room_build.gd")
const Areas := preload("res://areas.gd")
const Regions := preload("res://regions.gd")
const Rooms := preload("res://rooms.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const KINDS := ["floor", "foot", "corner", "roof", "eave"]
const PROBE := 0.15
const TAPER := 1.8               # as in soft_edges.gd
const THIN := 0.04               # points this near are one
const VERTEX_CELL := 2.0
const AT_ONCE := 200             # jobs that other threads have at a time

var fx                           # soft_edges.gd
var view
var _stale = null                # Rect2: what there has to be looked at anew
var _recs := {}                  # what is drawn: key -> {box, nodes, left, fresh}
var _todo: Array = []            # [record, job] that wait
var _props := {}                 # id, or "=" and the node of stairs -> what its band was made from
var _props_seen := -1
var _pictures := {}              # texture -> its Image, small (_small)
var _bumps := {}                 # shape -> its floor's noise, while looking
var _solids := {}                # [mesh, its surfaces that count] -> [its triangles, those of these surfaces] (_solid_tris)
var _looks := {}                 # what the sides of walls show, while looking (_side_look)
var _scan := {}                  # the look that goes on: {r, list: [Callable, ...], at, here: keys, done: keys -> box}
var _area := {}                  # shapes, grounds, rooms, ceilings near the stretch that is looked at
var _cutting: Array = []         # what other threads are at, in the order it is shown: {id, rec, job, out}
var _hills: Hills = null         # for them


# The terrain's heights as they are now, for other threads.
class Hills:
	var origin: Vector2
	var cell: float
	var w: int
	var h: int
	var heights: PackedFloat32Array

	func _init(t) -> void:
		origin = t.origin
		cell = t.cell
		w = t.w
		h = t.h
		heights = t.heights

	# As soft_edges.gd _ground_y.
	func at(p: Vector2) -> float:
		var q := (p - origin) / cell
		var i := clampi(floori(q.x), 0, w - 2)
		var j := clampi(floori(q.y), 0, h - 2)
		var u := clampf(q.x - i, 0.0, 1.0)
		var v := clampf(q.y - j, 0.0, 1.0)
		var a := heights[j * w + i]
		var c := heights[(j + 1) * w + i + 1]
		if q.x - i > q.y - j:
			var b := heights[j * w + i + 1]
			return a + u * (b - a) + v * (c - b)
		var d := heights[(j + 1) * w + i]
		return a + v * (d - a) + u * (c - d)


func _init(of) -> void:
	fx = of
	view = of.view


# ---------------- What has to be made anew ----------------

func changed(r: Rect2) -> void:
	_stale = r if _stale == null else (_stale as Rect2).merge(r)


# The building's meshes are gone, and the bands with them.
func forget() -> void:
	for k in _recs.keys():
		if not _is_own(k):
			_drop(k)
	_scan = {}
	_stale = view.EVERYWHERE


# Keys of objects (their id) and stairs, looked after by _look_at_props.
static func _is_own(key) -> bool:
	return key is int or (key as String).begins_with("=")


func clear() -> void:
	for k in _recs.keys():
		_drop(k)
	_props = {}
	_pictures = {}
	_solids = {}
	_todo = []
	_scan = {}
	_stale = view.EVERYWHERE


func waiting() -> bool:
	return _stale != null or not _scan.is_empty() or not _todo.is_empty() or not _cutting.is_empty() or _props_seen != view.props_moved


func work(ms: float) -> void:
	if not waiting():
		return
	var until := Time.get_ticks_usec() + int(ms * 1000.0)
	_hills = null  # as they are now
	while true:
		var idle := true
		while not _cutting.is_empty() and WorkerThreadPool.is_task_completed(_cutting[0]["id"]):
			_finish(_cutting.pop_front())
			idle = false
			if Time.get_ticks_usec() > until:
				return
		if _stale != null or not _scan.is_empty() or _props_seen != view.props_moved:
			_look(0)  # one stretch, while other threads cut for the ones before
			idle = false
		if not _todo.is_empty() and _cutting.size() < AT_ONCE and (view.sticker_fx._index_ok or view.sticker_fx._build_index(until)):
			_start(_todo.pop_front())
			idle = false
		if idle or Time.get_ticks_usec() > until:
			return


# One of the waiting jobs goes to another thread.
func _start(x: Array) -> void:
	if x[0].get("gone", false):
		return
	var j: Dictionary = x[1]
	_ready(j)
	if j.get("at") == fx._ground_y:
		if _hills == null:
			_hills = Hills.new(view.terrain)
		j["at"] = _hills.at
		j["hills"] = _hills  # (or nobody holds them)
	var c := {"rec": x[0], "job": j, "out": []}
	c["id"] = WorkerThreadPool.add_task(func(): c["out"] = _cut(j), true)
	_cutting.append(c)


func _finish(c: Dictionary) -> void:
	WorkerThreadPool.wait_for_task_completion(c["id"])
	_show(c["rec"], c["job"], c["out"])


func _drop(key) -> void:
	var rec: Dictionary = _recs[key]
	rec["gone"] = true
	for n in rec["nodes"] + rec["fresh"]:
		_free(n)
	_recs.erase(key)


static func _free(n) -> void:
	if is_instance_valid(n):
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


# These jobs take the place of what is drawn for the key; the old bands stay until they are done.
func _put(key, box: Rect2, jobs: Array) -> void:
	if jobs.is_empty():
		if _recs.has(key):
			_drop(key)
		return
	var rec := {"box": box, "nodes": [], "fresh": [], "left": jobs.size()}
	if _recs.has(key):
		var old: Dictionary = _recs[key]
		old["gone"] = true
		for n in old["fresh"]:
			_free(n)
		rec["nodes"] = old["nodes"]
	_recs[key] = rec
	for j in jobs:
		_todo.append([rec, j])


# Goes through what changed, a stretch at a time. True when it is through.
func _look(until: int) -> bool:
	if _stale != null:
		var r: Rect2 = _stale
		var done := {}
		if not _scan.is_empty():  # not through with the one before
			for key in _scan["done"]:
				if not (_scan["done"][key] as Rect2).intersects(r):
					done[key] = _scan["done"][key]
			r = r.merge(_scan["r"])
		_stale = null
		_bumps = {}
		_looks = {}
		_scan = {"r": r, "list": [], "at": 0, "here": {}, "done": done}
		if view.soft.any(func(z): return z["k"] != ""):
			_scan["list"] = _walls_of(r) + _openings(r)
	while not _scan.is_empty():
		var list: Array = _scan["list"]
		if _scan["at"] < list.size():
			list[_scan["at"]].call()
			_scan["at"] += 1
			_area = {}
		else:
			for key in _recs.keys():
				if not _is_own(key) and not _scan["here"].has(key) and (_recs[key]["box"] as Rect2).intersects(_scan["r"]):
					_drop(key)
			var all: Rect2 = _scan["r"]
			_scan = {}
			_look_at_props(all)
		if Time.get_ticks_usec() > until:
			return _scan.is_empty()
	if _props_seen != view.props_moved:
		_look_at_props(null)
	return true


# Is there still something to look at for this key? Notes what is near its box.
func _begin(key: String, box: Rect2) -> bool:
	_scan["here"][key] = true
	if _scan["done"].has(key):
		return false
	_scan["done"][key] = box
	_area = {"shapes": view.shapes.filter(func(sh): return view._shape_box(sh).intersects(box)),
			"grounds": view.grounds.filter(func(g): return view.Ground.box_of(g).intersects(box)),
			"rooms": view.rooms.filter(func(m): return not m["cut"] and Areas.bbox(m["pts"]).intersects(box)),
			"roofs": view._roof_shapes.filter(func(e): return view._shape_box(e[0]).intersects(box))}
	return true


# ---------------- The walls and where they meet ----------------

# The walls near a box as straight stretches that only meet at their ends:
# {list: [{a, b, dir, long, y, low, h, front, part (-1 = an old grid wall), spec, v: [its two points]}],
#  star: per point, [[stretch, which end, the way it leaves], ...]}
func walls_in(r: Rect2) -> Dictionary:
	r = r.grow(1.0)
	var list: Array = []
	for i in view.wall_parts.size():
		var wp: Dictionary = view.wall_parts[i]
		if wp["t"] in ["none", "invisible", "glass", "force"] or not r.intersects(RoomBuild.box(wp["a"], wp["b"]).grow(0.01)):
			continue
		list.append(_stretch(wp["a"], wp["b"], wp["y"], float(wp["y0"]), float(wp["h"]), wp["front"], i, {}))
	for w in view.walls.values():
		var at := Vector2(w["x"], w["z"])
		if r.has_point(at):
			var d := Vector2(0.5, 0.0) if w["axis"] == "x" else Vector2(0.0, 0.5)
			list.append(_stretch(at - d, at + d, 0.0, 0.0, view.WALL_HEIGHT, d.orthogonal() * 2.0, -1, w["spec"]))
	_add_doors(r, list)
	return _joined(list)


# Shut leaves of doors are walls down to the floor. A hidden door shows the wall's look and is no
# different from it; others only take a band, their own look goes on nothing else.
func _add_doors(r: Rect2, list: Array) -> void:
	for hinge in view._door_nodes.values():
		if not is_instance_valid(hinge):
			continue
		var d: Dictionary = hinge.get_meta("leaf")
		if not r.intersects(RoomBuild.box(d["a"], d["b"]).grow(0.01)):
			continue
		var part := -1
		for s in list:  # a village wall's hidden door is a wall part as well
			if s["part"] >= 0 and view.wall_parts[s["part"]].get("leaf", false) and (s["a"] as Vector2).distance_to(d["a"]) < 0.01:
				s["door"] = hinge
				part = s["part"]
		if part < 0:
			var s := _stretch(d["a"], d["b"], d["y"], 0.0, d["h"], d["front"], -1, d["spec"])
			s["door"] = hinge
			s["own"] = not d["hidden"]
			list.append(s)


static func _stretch(a: Vector2, b: Vector2, y: float, low: float, h: float, front: Vector2, part: int, spec: Dictionary) -> Dictionary:
	return {"a": a, "b": b, "y": y, "low": low, "h": h, "front": front, "part": part, "spec": spec}


static func _joined(list: Array) -> Dictionary:
	var points: Array = []            # Vector2
	var cells := {}
	var cell := func(p: Vector2, y: float): return Vector3i(floori(p.x / VERTEX_CELL), floori(p.y / VERTEX_CELL), roundi(y * 100.0))
	var near := func(box: Rect2, y: float) -> Array:
		var from: Vector3i = cell.call(box.position, y)
		var to: Vector3i = cell.call(box.end, y)
		var out: Array = []
		for x in range(from.x, to.x + 1):
			for z in range(from.y, to.y + 1):
				out.append_array(cells.get(Vector3i(x, z, from.z), []))
		return out
	for s in list:
		s["v"] = []
		for p: Vector2 in [s["a"], s["b"]]:
			var id := -1
			for q in near.call(Rect2(p, Vector2.ZERO).grow(THIN), s["y"]):
				if (points[q] as Vector2).distance_to(p) < THIN:
					id = q
					break
			if id < 0:
				id = points.size()
				points.append(p)
				(cells.get_or_add(cell.call(p, s["y"]), []) as Array).append(id)
			s["v"].append(id)
	# Where a wall runs into the middle of another one, that one is two stretches.
	var out: Array = []
	for s in list:
		var a: Vector2 = s["a"]
		var long := a.distance_to(s["b"])
		if long < 0.02:
			continue
		var dir: Vector2 = ((s["b"] as Vector2) - a) / long
		var cuts: Array = [[0.0, s["v"][0]], [long, s["v"][1]]]
		for q in near.call(RoomBuild.box(a, s["b"]).grow(0.12), s["y"]):
			var d: Vector2 = points[q] - a
			var t := d.dot(dir)
			if t > 0.1 and t < long - 0.1 and absf(d.cross(dir)) < 0.12:
				cuts.append([t, q])
		cuts.sort_custom(func(x, y): return x[0] < y[0])
		for i in cuts.size() - 1:
			if cuts[i + 1][0] - cuts[i][0] < 0.02:
				continue
			var n: Dictionary = s.duplicate()
			n["a"] = a + dir * cuts[i][0]
			n["b"] = a + dir * cuts[i + 1][0]
			n["v"] = [cuts[i][1], cuts[i + 1][1]]
			n["dir"] = dir
			n["long"] = cuts[i + 1][0] - cuts[i][0]
			out.append(n)
	var star := {}
	for s in out:
		(star.get_or_add(s["v"][0], []) as Array).append([s, 0, s["dir"]])
		(star.get_or_add(s["v"][1], []) as Array).append([s, 1, -(s["dir"] as Vector2)])
	return {"list": out, "star": star}


# The next wall round the end of a stretch, turning from it towards its side n:
# [stretch, the way it leaves, angle, which side of it that is], or [] at a free end. fits(stretch): does it count?
static func _next(net: Dictionary, s: Dictionary, end: int, n: Vector2, fits: Callable) -> Array:
	var out: Vector2 = s["dir"] if end == 0 else -(s["dir"] as Vector2)
	var best: Array = []
	for x in net["star"].get(s["v"][end], []):
		if is_same(x[0], s) or not fits.call(x[0]):
			continue
		var d: Vector2 = x[2]
		var turn := fposmod(atan2(d.dot(n), d.dot(out)), TAU)
		if turn > 0.05 and turn < TAU - 0.05 and (best.is_empty() or turn < best[2]):
			best = [x[0], d, turn, out * sin(turn) - n * cos(turn)]
	return best


# How far a side's surface is from the wall's middle, more or less.
func _half(s: Dictionary, n: Vector2) -> float:
	var half: float = view.WALL_THICK / 2.0
	if s["part"] < 0:
		return half
	var wp: Dictionary = view.wall_parts[s["part"]]
	if wp.has("run"):
		return Models.KIT_CORE * Models.UNIT
	var amp: float = wp["amp"]
	if amp > 0.0:  # (bumpy.gd wall)
		if wp["owner"][0] == "line":
			return half + amp * 0.2
		return half - amp * 0.5 if n.dot(s["front"]) > 0.0 else half + amp * 1.25
	return half


func _amp(s: Dictionary) -> float:
	return 0.0 if s["part"] < 0 else float(view.wall_parts[s["part"]]["amp"])


# What a side shows: [look, true if it is a village wall's own, name]. low: at its foot.
func _side_look(s: Dictionary, n: Vector2, low: bool) -> Array:
	if s.get("own", false):
		return [{}, true, "door", false]
	var i: int = s["part"]
	var face := 0 if n.dot(s["front"]) > 0.0 else 1
	var id := i * 4 + face * 2 + int(low)
	if i >= 0 and _looks.has(id):
		return _looks[id]
	var spec: Dictionary = s["spec"]
	var own := false
	var kit := false
	if i >= 0:
		var wp: Dictionary = view.wall_parts[i]
		kit = wp.has("run")
		spec = fx.look(i, face, -1 if not kit or face == 0 else (2 if low and _base_top(s) > 0.01 else 1))
		own = kit and spec.is_empty()
	var out := [spec, own, fx.key_of(spec) if not spec.is_empty() else ("own" if own else "wall"), kit]
	if i >= 0:
		_looks[id] = out
	return out


# How far up a village wall's base goes.
func _base_top(s: Dictionary) -> float:
	return view.kit_base_top(s["part"]) - float(s["y"]) if s["part"] >= 0 and view.wall_parts[s["part"]].has("run") else 0.0


# ---------------- Floors and ceilings beside them ----------------

# What one stands on at p beside something on level y, or {}: {spec, name, y: which level its soft
# areas are on, at: a Callable, the height at a point, even: is it flat}
func floor_at(p: Vector2, y: float) -> Dictionary:
	for sh in _area.get("shapes", view.shapes):
		if absf(float(sh["y"]) - y) > view.STEP_UP or not view._shape_box(sh).has_point(p) or not Rooms.inside([sh], p):
			continue
		var sy: float = sh["y"]
		var spec = _spec_at(p, sy)
		if spec == null:
			spec = {}
		var room: Dictionary = view.rooms[sh["room"]]
		var amp := float(room["b"][0]) * 0.3
		var lift: float = sy + view.FLOOR_THICK / 2.0
		if amp <= 0.0:
			return {"spec": spec, "name": _floor_name(spec), "y": sy, "at": func(_p): return lift, "even": true, "id": sy}
		if not _bumps.has(sh["id"]):
			_bumps[sh["id"]] = Bumpy.noise(Bumpy.seed_of(view.seed_point(room)) + 101, float(room["b"][1]))
		var noise: FastNoiseLite = _bumps[sh["id"]]
		return {"spec": spec, "name": _floor_name(spec), "y": sy, "even": false, "id": sh["id"],
				"at": func(q: Vector2): return lift + (noise.get_noise_2d(q.x, q.y) + 1.0) / 2.0 * amp}
	if view._on_terrain(y):
		var spec = _spec_at(p, 0.0)
		if spec == null:
			return {}
		var flat: bool = view.terrain.top == view.terrain.bottom
		return {"spec": spec, "name": _floor_name(spec), "y": 0.0, "at": (func(_p): return 0.0) if flat else fx._ground_y, "even": flat, "id": "ground"}
	var up = _spec_at(p, y)
	if up == null:
		return {}
	return {"spec": up, "name": _floor_name(up), "y": y, "at": func(_p): return y + 0.012, "even": true, "id": y}


# As scene_view.gd floor_spec_at, but only among what is near the stretch that is looked at.
func _spec_at(p: Vector2, y: float):
	if _area.is_empty():
		return view.floor_spec_at(p, y)
	var top = null  # ground outside goes on under rooms
	var grounds: Array = _area["grounds"]
	for i in range(grounds.size() - 1, -1, -1):
		var g: Dictionary = grounds[i]
		if (top == null or not g["u"]) and absf(float(g["y"]) - y) < 0.01 and Rooms.inside([g], p):
			if not g["u"]:
				return g["f"]
			top = g["f"]
	var rooms: Array = _area["rooms"]
	for i in range(rooms.size() - 1, -1, -1):
		var m: Dictionary = rooms[i]
		if absf(float(m["y"]) - y) < 0.01 and Geometry2D.is_point_in_polygon(p, m["pts"]):
			return m["f"] if _area["shapes"].any(func(sh): return absf(float(sh["y"]) - y) < 0.01 and Rooms.inside([sh], p)) else null
	return top if top != null else (view.base if absf(y) < 0.01 else null)


func _floor_name(spec: Dictionary) -> String:
	return fx.key_of(spec) if not spec.is_empty() else "floor"


# The ceiling that lies on a wall with its top at `top`, over p: as floor_at, or {}.
func _ceiling_at(p: Vector2, y: float, top: float) -> Dictionary:
	for e in _area.get("roofs", view._roof_shapes):
		var room: Dictionary = e[1]
		if absf(float(room["y"]) - y) > 0.01 or absf(y + float(room["h"]) - top) > 0.05 or not Rooms.inside([e[0]], p):
			continue
		var amp := float(room["b"][0])
		var spec: Dictionary = room["r"]
		if amp <= 0.0:
			return {"spec": spec, "name": _roof_name(spec), "y": y, "at": func(_p): return top, "even": true, "id": "flat", "amp": 0.0}
		var noise := Bumpy.noise(Bumpy.seed_of(view.seed_point(room)) + 101, float(room["b"][1]))
		return {"spec": spec, "name": _roof_name(spec), "y": y, "even": false, "id": e[0]["id"], "amp": amp,
				"at": func(q: Vector2): return top - (noise.get_noise_2d(q.x, q.y) + 1.0) / 2.0 * amp}
	var r = view.roofs.get(view.floor_key(roundi(p.x), roundi(p.y))) if absf(y) < 0.01 and absf(top - view.WALL_HEIGHT) < 0.05 else null
	return {} if r == null else {"spec": r["spec"], "name": _roof_name(r["spec"]), "y": y, "at": func(_p): return top, "even": true, "id": "flat"}


func _roof_name(spec: Dictionary) -> String:
	return fx.key_of(spec) if not spec.is_empty() else "wall"


# Along a line: [[from, to, what at(point) gives there], ...], without where it is {}.
static func _spans(a: Vector2, dir: Vector2, long: float, at: Callable) -> Array:
	var n := maxi(1, ceili(long / 0.5))
	var same := func(x: Dictionary, y: Dictionary): return x.get("name") == y.get("name") and str(x.get("id")) == str(y.get("id"))
	var out: Array = []
	var from := 0.0
	var was: Dictionary = {}
	var was_t := 0.0
	for i in n:
		var t := long * (i + 0.5) / n
		var here: Dictionary = at.call(a + dir * t)
		if i > 0 and not same.call(was, here):
			var lo := was_t
			var hi := t
			while hi - lo > 0.01:
				var mid := (lo + hi) / 2.0
				if same.call(at.call(a + dir * mid), was):
					lo = mid
				else:
					hi = mid
			if not was.is_empty():
				out.append([from, hi, was])
			from = hi
		was = here
		was_t = t
	if not was.is_empty():
		out.append([from, long, was])
	return out


# ---------------- Where they are soft ----------------

# The stretches of a line that lie in soft areas of a kind: [[from, to, width, mask], ...].
func _soft_on(kind: String, y: float, a: Vector2, b: Vector2) -> Array:
	var out: Array = []
	var box := RoomBuild.box(a, b).grow(0.01)
	var dir := (b - a).normalized()
	for z in view.soft:
		if z["k"] != kind or absf(float(z["y"]) - y) > fx.SAME or not fx.box_of(z).intersects(box):
			continue
		var lines: Array = Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([a, b]), z["outer"])
		for h in z["holes"]:
			var left: Array = []
			for l in lines:
				left.append_array(Geometry2D.clip_polyline_with_polygon(l, h))
			lines = left
		for l in lines:
			var t0 := (l[0] as Vector2 - a).dot(dir)
			var t1 := (l[-1] as Vector2 - a).dot(dir)
			if absf(t1 - t0) > 0.01:
				out.append([minf(t0, t1), maxf(t0, t1), float(z["w"]), z["mask"]])
	return out


func _soft_at(kind: String, y: float, p: Vector2) -> Dictionary:
	for z in view.soft:
		if z["k"] == kind and absf(float(z["y"]) - y) <= fx.SAME and fx.box_of(z).has_point(p) and Rooms.inside([z], p):
			return z
	return {}


# Which surfaces the other's look goes on over: {surface: 1 = half the width, 2 = all of it}.
# Two of them, [spec, can't be laid on others]. Beside one the mask protects the fade lies on the other only.
static func _who(a: Array, b: Array, mask: Dictionary, may: Callable) -> Dictionary:
	var a_may: bool = may.call(mask, a[0])
	var b_may: bool = may.call(mask, b[0])
	var both: bool = a_may and b_may and not a[1] and not b[1]
	var out := {}
	if a_may and not b[1]:
		out[0] = 1 if both else 2
	if b_may and not a[1]:
		out[1] = 1 if both else 2
	return out


# ---------------- The bands of a box ----------------

func _walls_of(r: Rect2) -> Array:
	var net := walls_in(r)
	var out: Array = []
	for s in net["list"]:
		var box := RoomBuild.box(s["a"], s["b"]).grow(1.0)
		if box.intersects(r):
			out.append(_look_at_wall.bind(net, s, s["front"], box))
			out.append(_look_at_wall.bind(net, s, -(s["front"] as Vector2), box))
	return out


func _look_at_wall(net: Dictionary, s: Dictionary, n: Vector2, box: Rect2) -> void:
	var key := "%.2f %.2f %.2f %.2f %.2f %.2f %.2f %d" % [s["a"].x, s["a"].y, s["b"].x, s["b"].y, s["y"], s["low"], s["h"], 0 if n.is_equal_approx(s["front"]) else 1]
	if not _begin(key, box):
		return
	var jobs: Array = []
	if s["low"] < 0.01:
		_foot(net, s, n, jobs)
	_roof(net, s, n, jobs)
	_eave(net, s, n, jobs)
	for end in 2:
		_corner(net, s, n, end, jobs)
	if s.has("door"):
		for j in jobs:
			if j["on"] == "wall":
				j["door"] = s["door"]
	_put(key, box, jobs)


static func _low(s: Dictionary) -> bool:
	return s["low"] < 0.01


func _foot(net: Dictionary, s: Dictionary, n: Vector2, jobs: Array) -> void:
	if not view.soft.any(func(z): return z["k"] == "foot"):
		return
	var a: Vector2 = s["a"] + n * PROBE
	var b: Vector2 = s["b"] + n * PROBE
	var levels := {s["y"]: _soft_on("foot", s["y"], a, b), 0.0: _soft_on("foot", 0.0, a, b)}
	for sh in _area["shapes"]:
		if absf(float(sh["y"]) - float(s["y"])) < view.STEP_UP and not levels.has(sh["y"]):
			levels[sh["y"]] = _soft_on("foot", sh["y"], a, b)
	if levels.values().all(func(l): return l.is_empty()):
		return
	var look := _side_look(s, n, true)
	for sp in _spans(a, s["dir"], s["long"], floor_at.bind(s["y"])):
		var fl: Dictionary = sp[2]
		if fl["name"] == look[2]:
			continue
		for x in _cuts(net, s, n, "foot", fl["y"], sp, levels.get(fl["y"], []), _low):
			var who := _who(look, [fl["spec"], false], x["mask"], fx.may_change)
			var line := {"a": s["a"], "dir": s["dir"], "n": n, "half": _half(s, n), "amp": _amp(s), "y": s["y"], "at": fl["at"], "even": fl["even"]}
			line.merge(x)
			if who.has(0):
				jobs.append(_job(line, "wall", "up", fl["spec"], who[0], false, false))
			if who.has(1):
				jobs.append(_job(line, "up", "across", look[0], who[1], true, true, look[3]))


func _roof(net: Dictionary, s: Dictionary, n: Vector2, jobs: Array) -> void:
	if not view.soft.any(func(z): return z["k"] == "roof"):
		return
	var a: Vector2 = s["a"] + n * PROBE
	var b: Vector2 = s["b"] + n * PROBE
	var top: float = s["y"] + s["h"]
	var soft := _soft_on("roof", s["y"], a, b)
	if soft.is_empty():
		return
	var look := _side_look(s, n, false)
	for sp in _spans(a, s["dir"], s["long"], _ceiling_at.bind(s["y"], top)):
		var ce: Dictionary = sp[2]
		if ce["name"] == look[2]:
			continue
		for x in _cuts(net, s, n, "roof", s["y"], sp, soft, func(o): return absf(o["y"] + o["h"] - top) < 0.05):
			var who := _who(look, [ce["spec"], false], x["mask"], fx.may_change)
			var line := {"a": s["a"], "dir": s["dir"], "n": n, "half": _half(s, n), "amp": _amp(s), "y": s["y"], "at": ce["at"], "even": ce["even"]}
			line.merge(x)
			if who.has(0):
				jobs.append(_job(line, "wall", "down", ce["spec"], who[0], false, true))
			if who.has(1):
				jobs.append(_job(line, "down", "across", look[0], who[1], true, true, look[3]))
			for j in jobs.slice(-who.size()) if not who.is_empty() else []:
				j["roof"] = j["on"] == "down"


# The outside of a wall and the roof on it. The edge between them is the wall's outer top corner, or
# where a rough room's roof ends that reaches over it.
func _eave(net: Dictionary, s: Dictionary, n: Vector2, jobs: Array) -> void:
	if not view.soft.any(func(z): return z["k"] == "eave"):
		return
	var a: Vector2 = s["a"] + n * PROBE
	var soft := _soft_on("eave", s["y"], a, s["b"] + n * PROBE)
	if soft.is_empty():
		return
	var top: float = s["y"] + s["h"]
	var look := _side_look(s, n, false)
	for sp in _spans(a, s["dir"], s["long"], roof_beyond.bind(n, s["y"], top)):
		var ro: Dictionary = sp[2]
		if ro["name"] == look[2]:
			continue
		var reaches: bool = ro["over"] > 0.0
		var out: float = ro["over"] if reaches else _half(s, n)
		var lies: float = ro["lies"]
		for x in _cuts(net, s, n, "eave", s["y"], sp, soft, func(o): return absf(o["y"] + o["h"] - top) < 0.05):
			var who := _who(look, [ro["spec"], false], x["mask"], fx.may_change)
			var line := {"a": s["a"], "dir": s["dir"], "n": n, "half": _half(s, n), "amp": _amp(s), "y": s["y"], "at": func(_p): return top, "even": true}
			line.merge(x)
			if who.has(0):
				jobs.append(_job(line, "wall", "down", ro["spec"], who[0], false, true))
			line["at"] = func(_p): return lies
			if who.has(0) and not reaches:  # the wall's own top shows the roof's look
				line["half"] = 0.0
				var j := _job(line, "up", "across", ro["spec"], 2, false, true)
				j["mat"] = fx.join_material(ro["spec"], false, true, false, true)
				j["reach"] = out + 0.01
				j["solid"] = true
				j["thin"] = [false, false]
				j["roof"] = true
				jobs.append(j)
			if who.has(1):
				line["n"] = -n
				line["half"] = -out if who.has(0) or reaches else 0.0
				line["back"] = 0.0
				var j := _job(line, "up", "across", look[0], who[1], true, true, look[3])
				j["roof"] = true
				jobs.append(j)


# The roof on the other side of a wall with its top at `top`, over p beside it, where that is outside: as
# _ceiling_at, with lies: the height of its upper side, over: how far it reaches over the wall's middle. Or {}.
func roof_beyond(p: Vector2, n: Vector2, y: float, top: float) -> Dictionary:
	if not _ceiling_at(p, y, top).is_empty():
		return {}
	var q := p - n * PROBE * 2.0
	var ro := _ceiling_at(q, y, top)
	if not ro.has("amp"):
		return {}
	for sh in _area.get("shapes", view.shapes):  # another storey stands on it
		if absf(float(sh["y"]) - top) < 0.6 and Rooms.inside([sh], q):
			return {}
	ro["over"] = ro["amp"] + view.WALL_THICK if ro["amp"] > 0.0 else 0.0
	ro["lies"] = top + (0.01 if ro["amp"] > 0.0 else 0.0)
	return ro


# The soft stretches of one side of a wall within a span, and how each ends: at a corner on the line
# halfway to the next wall; getting narrower where nothing soft goes on.
func _cuts(net: Dictionary, s: Dictionary, n: Vector2, kind: String, y: float, span: Array, soft: Array, fits: Callable) -> Array:
	var out: Array = []
	var dir: Vector2 = s["dir"]
	for z in soft:
		var t0 := maxf(z[0], span[0])
		var t1 := minf(z[1], span[1])
		if t1 - t0 < 0.01:
			continue
		var x := {"w": z[2], "mask": z[3], "from": t0, "to": t1, "thin": [false, false], "planes": []}
		for end in 2:
			var t := t0 if end == 0 else t1
			var into := dir if end == 0 else -dir
			var p: Vector2 = s["a"] + dir * t
			var is_end := t < 0.02 if end == 0 else t > float(s["long"]) - 0.02
			if not is_end:
				x["planes"].append(_plane(into, p))
				var cut_short: bool = absf(t - float(z[end])) < 0.001 and absf(t - float(span[end])) > 0.001
				x["thin"][end] = cut_short and not soft.any(func(o): return not is_same(o, z) and absf(float(o[1 - end]) - t) < 0.02)
				continue
			var g := _next(net, s, end, n, fits)
			if g.is_empty():
				x["planes"].append(_plane(into, p))
				x["thin"][end] = true
				continue
			var q: Vector2 = p + g[1] * minf(0.3, g[0]["long"] / 2.0) + g[3] * PROBE
			x["thin"][end] = _soft_at(kind, y, q).is_empty()
			var half_turn: float = g[2] / 2.0
			x["planes"].append(_plane(into * sin(half_turn) - n * cos(half_turn), p))
			x["planes"].append(_plane(into, p - into * (z[2] + 0.5)))
		out.append(x)
	return out


# What is on the side of p that k points to.
static func _plane(k: Vector2, p: Vector2) -> Vector3:
	return Vector3(k.x, k.y, k.dot(p))


# A job: which triangles, which distance from the edge counts, whose texture goes over them.
#   on: "wall" / "up" (floors) / "down" (ceilings) / "prop"
#   by: "up" / "down" from the height line["at"], "across" away from the wall, "along" it from line["zero"]
#   share: 1 = half of the width lies on this surface, 2 = all of it
#   solid: no fade, and lit like the ground
#   flip: the rim's noise the other way round, so that both sides of an edge show one rim
func _job(line: Dictionary, on: String, by: String, spec: Dictionary, share: int, flip: bool, wall_look: bool, kit := false) -> Dictionary:
	var j := line.duplicate()
	j["on"] = on
	j["by"] = by
	j["share"] = share
	j["reach"] = line["w"] * (0.5 if share == 1 else 1.0)
	j["mat"] = fx.join_material(spec, flip, wall_look, kit)
	return j


# Where one side of a wall meets the next wall at an angle.
func corner_of(net: Dictionary, s: Dictionary, n: Vector2, end: int) -> Dictionary:
	var g := _next(net, s, end, n, func(o): return o["low"] < s["h"] - 0.01 and o["h"] > s["low"] + 0.01)
	if g.is_empty() or absf(g[2] - PI) < 0.14:
		return {}
	var into: Vector2 = s["dir"] if end == 0 else -(s["dir"] as Vector2)
	var p: Vector2 = s["a"] if end == 0 else s["b"]
	var mid: Vector2 = into * cos(g[2] / 2.0) + n * sin(g[2] / 2.0)
	return {"next": g, "into": into, "p": p, "spot": p + mid * PROBE / maxf(sin(g[2] / 2.0), 0.3)}


func _corner(net: Dictionary, s: Dictionary, n: Vector2, end: int, jobs: Array) -> void:
	if not view.soft.any(func(z): return z["k"] == "corner"):
		return
	var c := corner_of(net, s, n, end)
	if c.is_empty():
		return
	var z := _soft_at("corner", s["y"], c["spot"])
	if z.is_empty():
		return
	var o: Dictionary = c["next"][0]
	var turn: float = c["next"][2]
	var into: Vector2 = c["into"]
	var zero := (_half(o, c["next"][3]) + _half(s, n) * cos(turn)) / sin(turn)
	var lo := maxf(s["low"], o["low"])
	var hi := minf(s["h"], o["h"])
	var heights: Array = [lo, hi]
	for t in [_base_top(s), _base_top(o)]:
		if t > lo + 0.01 and t < hi - 0.01:
			heights.append(t)
	heights.sort()
	for i in heights.size() - 1:
		if heights[i + 1] - heights[i] < 0.01:
			continue
		var mine := _side_look(s, n, heights[i] < _base_top(s) - 0.005)
		var other := _side_look(o, c["next"][3], heights[i] < _base_top(o) - 0.005)
		if mine[2] == other[2]:
			continue
		var who := _who(mine, other, z["mask"], fx.may_change)
		if not who.has(0):
			continue
		var w: float = minf(z["w"], (2.0 if who[0] == 1 else 1.0) * minf(s["long"], o["long"]))
		# Which of the two shows the rim turned round: the same on both sides of the edge.
		var flip: bool = [mine[2], roundi(n.x * 40.0), roundi(n.y * 40.0)] < [other[2], roundi(c["next"][3].x * 40.0), roundi(c["next"][3].y * 40.0)]
		var y: float = s["y"]
		jobs.append(_job({"a": c["p"], "dir": into, "n": n, "half": _half(s, n), "amp": maxf(_amp(s), _amp(o)), "y": y, "w": w, "zero": zero, "even": true,
				"from": 0.0, "to": s["long"], "thin": [false, false], "planes": [_plane(-into, c["p"] + into * s["long"])],
				"span": Vector2(y + heights[i] - (0.3 if i == 0 and s["low"] < 0.01 else 0.0), y + heights[i + 1])}, "wall", "along", other[0], who[0], flip, true, other[3]))


# Where a room's floor and what is outside meet without a wall between them.
func _openings(r: Rect2) -> Array:
	if not view.soft.any(func(z): return z["k"] == "floor"):
		return []
	var walled := {}  # edge -> the stretches with a wall one can't see through at the floor
	for wp in view.wall_parts:
		if wp["owner"][0] == "room" and wp["y0"] < 0.01 and wp["t"] in ["wall", "window", "phantom"]:
			var e: Array = wp["edge"]
			(walled.get_or_add([Vector4(e[0].x, e[0].y, e[1].x, e[1].y), e[2]], []) as Array).append(wp)
	var list: Array = []
	for sh in view.shapes:
		if not view._shape_box(sh).grow(1.0).intersects(r):
			continue
		for k: Vector4 in sh["edges"]:
			var a := Vector2(k.x, k.y)
			var b := Vector2(k.z, k.w)
			if not RoomBuild.box(a, b).grow(2.0).intersects(r):
				continue
			var dir := (b - a).normalized()
			var cuts: Array = walled.get([k, sh["y"]], []).map(func(wp): return [(wp["a"] - a).dot(dir), (wp["b"] - a).dot(dir)])
			cuts.sort()
			var at := 0.0
			var side := -dir.orthogonal()
			if not Rooms.inside([sh], (a + b) / 2.0 + side * 0.02):
				side = -side
			for c in cuts + [[a.distance_to(b), INF]]:
				if c[0] - at > 0.02:
					list.append(_stretch(a + dir * at, a + dir * c[0], sh["y"], 0.0, 1.0, side, -1, {}))
				at = maxf(at, c[1])
	var net := _joined(list)
	var out: Array = []
	for s in net["list"]:
		var box := RoomBuild.box(s["a"], s["b"]).grow(1.0)
		if box.intersects(r):
			out.append(_look_at_opening.bind(net, s, box))
	return out


func _look_at_opening(net: Dictionary, s: Dictionary, box: Rect2) -> void:
	var key := "open %.2f %.2f %.2f %.2f %.2f" % [s["a"].x, s["a"].y, s["b"].x, s["b"].y, s["y"]]
	if not _begin(key, box):
		return
	var jobs: Array = []
	var n: Vector2 = s["front"]
	var both := func(p: Vector2) -> Dictionary:
		var x := floor_at(p + n * 0.03, s["y"])
		var y := floor_at(p - n * 0.03, s["y"])
		if x.is_empty() or y.is_empty() or x["name"] == y["name"] or absf(float(x["at"].call(p)) - float(y["at"].call(p))) > view.STEP_UP:
			return {}
		return {"name": [x["name"], y["name"]], "id": [x["id"], y["id"]], "in": x, "out": y}
	for sp in _spans(s["a"], s["dir"], s["long"], both):
		var two: Array = [sp[2]["in"], sp[2]["out"]]
		var level: float = two[0]["y"]
		var soft := _soft_on("floor", level, s["a"] + n * 0.05, s["b"] + n * 0.05)
		if soft.is_empty():
			level = two[1]["y"]
			soft = _soft_on("floor", level, s["a"] - n * 0.05, s["b"] - n * 0.05)
		for q in 2:
			for x in _cuts(net, s, n if q == 0 else -n, "floor", level, sp, soft, func(_o): return true):
				# (whether the next one is soft is asked beside the line, on either side)
				var who := _who([two[q]["spec"], false], [two[1 - q]["spec"], false], x["mask"], fx.may_change)
				if not who.has(0):
					continue
				var line := {"a": s["a"], "dir": s["dir"], "n": n if q == 0 else -n, "half": 0.0, "amp": 0.0, "y": s["y"], "at": two[q]["at"], "even": two[q]["even"]}
				line.merge(x)
				jobs.append(_job(line, "up", "across", two[1 - q]["spec"], who[0], q == 1, false))
		# The rim of the house's foundation between them gets the look of what is outside, under the fades.
		for x in _cuts(net, s, n, "floor", level, sp, soft, func(_o): return true):
			var step := {"a": s["a"], "dir": s["dir"], "n": -n, "half": 0.0, "amp": 0.0, "y": s["y"], "at": two[1]["at"], "even": two[1]["even"]}
			step.merge(x)
			var j := _job(step, "wall", "up", two[1]["spec"], 2, false, false)
			j["mat"] = fx.join_material(two[1]["spec"], false, false, false, true)
			j["reach"] = view.STEP_UP + 0.05
			j["span"] = Vector2(s["y"] - view.STEP_UP - 0.2, s["y"] + view.FLOOR_THICK / 2.0 + 0.002)
			j["solid"] = true
			j["thin"] = [false, false]
			jobs.append(j)
	_put(key, box, jobs)


# ---------------- Objects and stairs ----------------

func _look_at_props(r) -> void:
	_props_seen = view.props_moved
	for id in _props.keys():
		if id is int and (not view.props.has(id) or float(view.props[id].get("se", 0.0)) <= 0.0):
			_props.erase(id)
			if _recs.has(id):
				_drop(id)
	for id in view.soft_props:
		if not view.props.has(id):
			continue
		var o: Dictionary = view.props[id]
		var node = o["node"]
		if float(o.get("se", 0.0)) <= 0.0 or not is_instance_valid(node):
			continue
		var at := Vector2(o["x"], o["z"])
		var made := [node.get_instance_id(), node.transform, o["se"], _parent_look(o)]
		if _props.get(id) == made and not (r != null and (r as Rect2).grow(1.0).has_point(at)):
			continue
		_props[id] = made
		var on := _under(id)
		var w: float = o["se"]
		var jobs: Array = []
		if not on.is_empty():
			var j := _job({"id": id, "a": at, "dir": Vector2.RIGHT, "n": Vector2.DOWN, "half": 0.0, "amp": 0.0, "y": o["y"], "w": w, "at": on["at"], "even": on["even"],
					"from": -INF, "to": INF, "thin": [false, false], "planes": []}, "prop", "up", on.get("spec", {}), 2, false, false)
			if on.has("colour"):
				j["mat"] = fx.colour_material(on["colour"])
			jobs.append(j)
		_put(id, Rect2(at, Vector2.ZERO), jobs)
	_look_at_ramps(r)


# What an object is attached to may be painted: part of what its band was made from.
func _parent_look(o: Dictionary) -> String:
	var pid: int = view.prop_by_uid(int(o["p"])) if int(o.get("p", 0)) > 0 else -1
	return "" if pid < 0 else "%d %s" % [pid, view.props[pid]["spec"]]


# What an object stands on, as floor_at, or {}: another object (colour instead of spec where its
# look can't be laid on anything else), or the floor.
func _under(id: int) -> Dictionary:
	var o: Dictionary = view.props[id]
	var at := Vector2(o["x"], o["z"])
	var pid: int = view.prop_by_uid(int(o["p"])) if int(o.get("p", 0)) > 0 else -1
	if pid < 0 and float(o.get("h", 0.0)) <= 0.05:
		return floor_at(at, float(o["y"]))
	var xf: Transform3D = (o["node"] as Node3D).global_transform
	var up := xf.basis.y.normalized()
	if up.y < 0.5:
		return {}  # on a wall
	var box: AABB = view.footing.bounds(o["kind"])
	var foot: Vector3 = xf * Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var spot := AABB(foot, Vector3.ZERO).grow(0.06)
	if pid >= 0 and view.sticker_fx._of_object(pid, spot).is_empty():
		pid = -1
	if pid < 0:
		for k in view.props:
			var q: Dictionary = view.props[k]
			if k != id and absf(q["x"] - foot.x) + absf(q["z"] - foot.z) < 4.0 * maxf(1.0, q["size"]) and is_instance_valid(q["node"]) \
					and int(q.get("p", 0)) != int(o["u"]) and not view.sticker_fx._of_object(k, spot).is_empty():
				pid = k
				break
	if pid < 0:
		return floor_at(at, float(o["y"]))
	var out := {"at": func(p: Vector2): return foot.y - (up.x * (p.x - foot.x) + up.z * (p.y - foot.z)) / up.y, "even": up.y > 0.9999}
	var under: Dictionary = view.props[pid]
	if not under["spec"].is_empty():
		out["spec"] = under["spec"]
	elif Models.is_kind(under["kind"]):
		out["colour"] = _colour_at(pid, foot)
	else:
		out["spec"] = view.stone_spec(under) if Props.is_stone(under["kind"]) else Props.default_spec(under["kind"], "a")
	return out


# The colour an object of the Library shows near a point: its picture belongs to its own shape.
func _colour_at(id: int, p: Vector3) -> Color:
	var best := Color(0.5, 0.45, 0.4)
	var best_d := INF
	for e in view.sticker_fx._of_object(id, AABB(p, Vector3.ZERO).grow(0.15)):
		var mesh: Mesh = e["mi"].mesh
		var xf: Transform3D = e["xf"]
		var back := xf.affine_inverse()
		var data: Dictionary = view.sticker_fx._tris_of(mesh)
		if data["s"].size() != mesh.get_surface_count():
			continue
		for ref: Vector2i in Cut.near(Cut._cells(data), (back * AABB(p, Vector3.ZERO).grow(0.1)).grow(0.0001)):
			var sf: Array = data["s"][ref.x]
			var i := PackedInt32Array([ref.y * 3, ref.y * 3 + 1, ref.y * 3 + 2])
			if not sf[2].is_empty():
				i = PackedInt32Array([sf[2][i[0]], sf[2][i[1]], sf[2][i[2]]])
			var v := [sf[0][i[0]], sf[0][i[1]], sf[0][i[2]]]
			var plane := Plane(v[0], v[1], v[2])
			var w := Geometry3D.get_triangle_barycentric_coords(plane.project(back * p), v[0], v[1], v[2]).clamp(Vector3.ZERO, Vector3.ONE)
			var sum := w.x + w.y + w.z
			if not is_finite(sum) or sum <= 0.0:
				continue
			w /= sum
			var d: float = (xf * (v[0] * w.x + v[1] * w.y + v[2] * w.z)).distance_to(p)
			var m = e["mi"].get_active_material(ref.x)
			if d >= best_d or not m is BaseMaterial3D:
				continue
			best_d = d
			best = m.albedo_color
			var uvs = mesh.surface_get_arrays(ref.x)[Mesh.ARRAY_TEX_UV]
			var img := _small(m.albedo_texture)
			if img != null and uvs != null and not uvs.is_empty():
				var uv: Vector2 = uvs[i[0]] * w.x + uvs[i[1]] * w.y + uvs[i[2]] * w.z
				uv = uv.posmod(1.0) * 64.0
				best *= img.get_pixel(mini(int(uv.x), 63), mini(int(uv.y), 63))
	return best


# A picture 64 pixels wide, to ask for colours. null: it has none.
func _small(t: Texture2D) -> Image:
	if t == null:
		return null
	if not _pictures.has(t):
		var img := t.get_image()
		if img != null:
			if img.is_compressed():
				img.decompress()
			img.resize(64, 64, Image.INTERPOLATE_TRILINEAR)
		_pictures[t] = img
	return _pictures[t]


# Stairs and ramps: the floor climbs up at their foot, and the upper floor goes on over their end.
func _look_at_ramps(r) -> void:
	var all: Array = view.built._ramps
	if all.size() != view.ramps.size():
		return  # they are built anew any moment
	var here := {}
	for i in all.size():
		var o: Dictionary = view.ramps[i]
		var node = all[i][1]
		var w := float(o.get("se", 0.0))
		if w <= 0.0 or not is_instance_valid(node):
			continue
		var key := "=%d" % node.get_instance_id()
		here[key] = true
		var a: Vector2 = o["a"]
		var b: Vector2 = o["b"]
		var box := RoomBuild.box(a, b).grow(maxf(o["w"], a.distance_to(b) if o["k"] == "spiral" else 0.0) + 0.5)
		if _props.get(key) == w and not (r != null and (r as Rect2).intersects(box)):
			continue
		_props[key] = w
		if o["k"] != "spiral" and o["y1"] < o["y0"]:
			a = o["b"]
			b = o["a"]
		var low := minf(o["y0"], o["y1"])
		var high := maxf(o["y0"], o["y1"])
		var out := (b - a).normalized()
		var jobs: Array = []
		var line := {"ramp": node, "a": a, "dir": out.orthogonal(), "n": -out, "half": 0.0, "amp": 0.0, "y": low, "w": w, "from": -INF, "to": INF, "thin": [false, false], "planes": []}
		var fl := floor_at(a, low)
		if not fl.is_empty():
			var foot := line.duplicate()
			foot["at"] = fl["at"]
			foot["even"] = fl["even"]
			jobs.append(_job(foot, "prop", "up", fl["spec"], 2, false, false))
		fl = floor_at(b + out * 0.1, high) if o["k"] != "spiral" and high - low > 0.05 else {}
		if not fl.is_empty():
			var end := line.duplicate()
			end["a"] = b
			end["even"] = true
			end["back"] = 0.05
			end["span"] = Vector2(high - w, high + 0.05)
			jobs.append(_job(end, "prop", "across", fl["spec"], 2, false, false))
		_put(key, box, jobs)
	for key in _props.keys():
		if key is String and not here.has(key):
			_props.erase(key)
			if _recs.has(key):
				_drop(key)


# An object's triangles without its see-through surfaces: on leaves the whole picture would show.
func _solid_tris(mi: MeshInstance3D) -> Dictionary:
	var all: Dictionary = view.sticker_fx._tris_of(mi.mesh)
	var keep: Array = []
	for s in mi.mesh.get_surface_count():
		var m := mi.get_active_material(s)
		if not (m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED):
			keep.append(s)
	if keep.size() == mi.mesh.get_surface_count() or all["s"].size() != mi.mesh.get_surface_count():
		return all if not keep.is_empty() else {}
	var id := [mi.mesh.get_instance_id(), keep]
	if _solids.has(id) and is_same(_solids[id][0], all):
		return _solids[id][1]
	var out := {"s": keep.map(func(s): return all["s"][s]), "cells": {}, "size": 0.0, "wide": [], "box": all["box"], "total": 0, "sorted": false, "lock": Mutex.new()}
	for s in out["s"]:
		out["total"] += s[3]
	out["sorted"] = out["total"] <= 300
	if keep.is_empty():
		out = {}
	_solids[id] = [all, out]
	return out


# ---------------- Cutting ----------------

# Collects the meshes a job cuts from (_cut then runs on other threads).
func _ready(j: Dictionary) -> void:
	j["from_meshes"] = []
	if j["on"] == "prop":
		var low := INF
		var all: Array
		if j.has("ramp"):
			var mi = j["ramp"]
			if not is_instance_valid(mi) or not mi.is_inside_tree():
				return
			all = [{"mi": mi, "xf": mi.global_transform, "box": mi.global_transform * mi.get_aabb()}]
		elif view.props.has(j["id"]):
			all = view.sticker_fx._of_object(j["id"], AABB(Vector3(-1e6, -1e6, -1e6), Vector3(2e6, 2e6, 2e6)))
		else:
			return
		var box := AABB()
		for e in all:
			low = minf(low, e["box"].position.y)
			box = e["box"] if box.size == Vector3.ZERO else box.merge(e["box"])
		if j.has("span"):  # the upper end of stairs
			j["box"] = AABB(Vector3(box.position.x, j["span"].x, box.position.z), Vector3(box.size.x, j["span"].y - j["span"].x, box.size.z))
			for e in all:
				e["data"] = _solid_tris(e["mi"])
				j["from_meshes"].append(e)
			return
		var ground: float = j["at"].call(j["a"])
		var lowest := ground
		var highest := ground
		if not j["even"]:
			for k in 4:
				var c := box.get_endpoint([0, 1, 4, 5][k])
				lowest = minf(lowest, j["at"].call(Vector2(c.x, c.z)))
				highest = maxf(highest, j["at"].call(Vector2(c.x, c.z)))
		if low > ground + 0.1:
			return  # it hangs in the air
		j["box"] = AABB(Vector3(box.position.x, lowest - 0.1, box.position.z), Vector3(box.size.x, highest - lowest + j["reach"] + 0.1, box.size.z))
		for e in all:
			var data := _solid_tris(e["mi"])
			if not data.is_empty():
				e["data"] = data
				j["from_meshes"].append(e)
		return
	var a: Vector2 = j["a"]
	var dir: Vector2 = j["dir"]
	var n: Vector2 = j["n"]
	var reach: float = j["reach"]
	var past := 0.3 + float(j["amp"]) * 1.6
	var flat := Rect2(a + dir * j["from"], Vector2.ZERO)
	if j["by"] == "along":
		flat = flat.expand(a + dir * (float(j["zero"]) + reach)).grow(past)
	else:
		flat = flat.expand(a + dir * j["to"])
		if j["on"] == "wall":
			flat = flat.grow(past)
		else:
			flat = flat.expand(a + dir * j["from"] + n * j["half"]).expand(a + dir * j["from"] + n * (j["half"] + reach)).expand(a + dir * j["to"] + n * (j["half"] + reach)).grow(0.05 + reach * 0.5)
	var lo := INF
	var hi := -INF
	if j.has("span"):
		lo = j["span"].x
		hi = j["span"].y
	else:
		var steps := 0 if j["even"] else ceili((j["to"] - j["from"]) / 0.5)
		for i in steps + 1:
			for k in [0.0] if j["even"] else [0.0, 1.0]:
				var h: float = j["at"].call(a + dir * lerpf(j["from"], j["to"], float(i) / maxi(steps, 1)) + n * (j["half"] + reach * k))
				lo = minf(lo, h)
				hi = maxf(hi, h)
		if not j["even"]:
			lo -= 0.3
			hi += 0.3
		if j["by"] == "up":
			hi += reach
		elif j["by"] == "down":
			lo -= reach
		lo -= 0.05
		hi += 0.05
	j["box"] = AABB(Vector3(flat.position.x, lo, flat.position.y), Vector3(flat.size.x, hi - lo, flat.size.y))
	for e in view.sticker_fx._near(j["box"]):
		if is_same(e["node"], j.get("door", view.sticker_fx)):  # (on a door's leaf only what is meant for it)
			if j.has("door"):
				j["shut"] = e["node_xf"]
			e = e.duplicate()
			e["data"] = view.sticker_fx._tris_of((e["mi"] as MeshInstance3D).mesh)
			j["from_meshes"].append(e)


# The band: [points, normals, UV, UV2], three corners per triangle. Touches nothing that others change.
static func _cut(j: Dictionary) -> Array:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var places := PackedVector2Array()
	var fades := PackedVector2Array()
	if j["from_meshes"].is_empty():
		return [points, normals, places, fades]
	var on: String = j["on"]
	var by: String = j["by"]
	var a: Vector2 = j["a"]
	var dir: Vector2 = j["dir"]
	var n: Vector2 = j["n"]
	var half: float = j["half"]
	var w: float = j["w"]
	var reach: float = j["reach"]
	var past: float = 0.35 + float(j["amp"]) * 1.6
	var from: float = j["from"]
	var to: float = j["to"]
	var thin: Array = j["thin"]
	# Cut where the width starts to go down, and often enough to follow uneven ground.
	var steps: Array = []
	if thin[0]:
		steps.append(minf(from + w / TAPER, (from + to) / 2.0 if thin[1] else INF))
	if thin[1]:
		steps.append(maxf(to - w / TAPER, (from + to) / 2.0 if thin[0] else -INF))
	if not j["even"] and on == "wall":
		for i in range(1, ceili((to - from) / 0.25)):
			steps.append(from + i * 0.25)
	var way := Vector3(dir.x, 0.0, dir.y)
	var start := a.dot(dir)
	# What is on the side of [normal, distance] its normal points to stays.
	var planes: Array = j["planes"].map(func(p): return [Vector3(p.x, 0.0, p.y), p.z])
	if j.has("span"):
		planes.append_array([[Vector3.UP, j["span"].x], [Vector3.DOWN, -float(j["span"].y)]])
	# How far a point is from the edge: side.dot(point) - zero, over uneven ground from its height there.
	var side: Vector3 = {"up": Vector3.UP, "down": Vector3.DOWN, "across": Vector3(n.x, 0.0, n.y), "along": way}[by]
	var zero := 0.0
	var at: Callable = j.get("at", Callable())
	var uneven: bool = not j["even"] and side.x == 0.0 and side.z == 0.0
	if by == "across" or by == "along":
		zero = side.x * a.x + side.z * a.y + (half if by == "across" else float(j["zero"]))
		planes.append([side, zero - (float(j.get("back", half)) if by == "across" else 0.05 + float(j["amp"]))])  # it goes on past the edge, hidden in the wall
	elif not uneven:
		zero = side.y * float(at.call(a))
	if not uneven:
		planes.append([-side, -zero - reach])
	steps.sort()
	var facing: Array = {"wall": [Vector3(n.x, 0.0, n.y), 0.3], "up": [Vector3.UP, 0.35], "down": [Vector3.DOWN, 0.35], "prop": [Vector3.ZERO, 0.0]}[on]
	var tris: Array = []
	for e in j["from_meshes"]:
		_gather(e, j["box"], facing[0], facing[1], planes, tris)
	var shift := 0.5 if j["share"] == 2 else 0.0
	var solid := j.has("solid")
	for t in tris:
		# Most lie wholly inside: nothing to cut off.
		if t[6]:
			var p: Vector3 = t[0]
			var q: Vector3 = t[1]
			var r: Vector3 = t[2]
			var x := PackedFloat64Array([way.dot(p) - start, way.dot(q) - start, way.dot(r) - start])
			var whole := true
			for s: float in steps:
				if s > minf(x[0], minf(x[1], x[2])) + 0.001 and s < maxf(x[0], maxf(x[1], x[2])) - 0.001:
					whole = false
					break
			var d: PackedFloat64Array  # how far they are from the edge
			if uneven:
				d = PackedFloat64Array([side.y * (p.y - at.call(Vector2(p.x, p.z))), side.y * (q.y - at.call(Vector2(q.x, q.z))), side.y * (r.y - at.call(Vector2(r.x, r.z)))])
				whole = whole and d[0] <= reach and d[1] <= reach and d[2] <= reach
			else:
				d = PackedFloat64Array([side.dot(p) - zero, side.dot(q) - zero, side.dot(r) - zero])
			if whole:
				var mid := p / 3 + q / 3 + r / 3
				if on == "wall":
					if absf((mid.x - a.x) * n.x + (mid.z - a.y) * n.y - half) > past:
						continue  # another wall's
				elif on != "prop" and absf(mid.y - float(at.call(Vector2(mid.x, mid.z)))) > 0.08:
					continue  # not this floor
				for k in 3:
					var c: Vector3 = t[k]
					points.append(c)
					normals.append(Vector3.UP if solid else t[k + 3])
					places.append(Vector2(c.x, c.z))
					if solid:
						fades.append(Vector2(9.0, 1.0))
						continue
					var here := w
					if thin[0]:
						here = minf(here, TAPER * maxf(0.0, x[k] - from))
					if thin[1]:
						here = minf(here, TAPER * maxf(0.0, to - x[k]))
					fades.append(Vector2(here * shift - d[k], here))
				continue
		var poly: Array = [[t[0], t[3]], [t[1], t[4]], [t[2], t[5]]]
		for p in planes:
			poly = _clip_plane(poly, p[0], p[1])
			if poly.is_empty():
				break
		if poly.is_empty():
			continue
		var parts: Array = [poly] if steps.is_empty() else []
		if not steps.is_empty():
			var least := INF
			var most := -INF
			for c in poly:
				var x: float = way.dot(c[0]) - start
				least = minf(least, x)
				most = maxf(most, x)
			for s: float in steps:
				if s > least + 0.001 and s < most - 0.001:
					parts.append(_clip_plane(poly, -way, -s - start))
					poly = _clip_plane(poly, way, s + start)
			parts.append(poly)
		for q in parts:
			if uneven:
				q = _clip(q, func(v: Vector3): return reach - side.y * (v.y - at.call(Vector2(v.x, v.z))))
			if q.size() < 3:
				continue
			var mid := Vector3.ZERO
			for c in q:
				mid += c[0] / q.size()
			if on == "wall":
				if absf((mid.x - a.x) * n.x + (mid.z - a.y) * n.y - half) > past:
					continue  # another wall's
			elif on != "prop" and absf(mid.y - float(at.call(Vector2(mid.x, mid.z)))) > 0.08:
				continue  # not this floor
			var uv: Array = []
			for c in q:
				var here := w
				if thin[0]:
					here = minf(here, TAPER * maxf(0.0, way.dot(c[0]) - start - from))
				if thin[1]:
					here = minf(here, TAPER * maxf(0.0, to + start - way.dot(c[0])))
				var d: float = side.y * (c[0].y - at.call(Vector2(c[0].x, c[0].z))) if uneven else side.dot(c[0]) - zero
				uv.append(Vector2(9.0, 1.0) if solid else Vector2(here * shift - d, here))
			for i in range(1, q.size() - 1):
				for k in [0, i, i + 1]:
					points.append(q[k][0])
					normals.append(Vector3.UP if solid else q[k][1])
					places.append(Vector2(q[k][0].x, q[k][0].z))
					fades.append(uv[k])
	return [points, normals, places, fades]


# A mesh's triangles near the box: those that face `way` at least
# `least`, and aren't all behind one of the planes [normal, distance]. Each is [its three points,
# their normals, true if no plane cuts it].
static func _gather(e: Dictionary, box: AABB, way: Vector3, least: float, planes: Array, out: Array) -> void:
	var data := Cut._cells(e["data"])
	var xf: Transform3D = e["xf"]
	if is_zero_approx(xf.basis.determinant()):
		return
	var nb := xf.basis.inverse().transposed()
	var flip := xf.basis.determinant() < 0.0
	var local := (xf.affine_inverse() * box).grow(0.0001)
	var refs: Array = Cut.near(data, local)
	var si := -1
	var v: PackedVector3Array
	var ns: PackedVector3Array
	var idx: PackedInt32Array
	var smooth := false
	for ref: Vector2i in refs:
		if ref.x != si:  # (all threads read the same meshes: getting these for every triangle makes them wait for each other)
			si = ref.x
			var sf: Array = data["s"][si]
			v = sf[0]
			ns = sf[1]
			idx = sf[2]
			smooth = ns.size() == v.size()
		var i := ref.y * 3
		var j := i + (2 if flip else 1)
		var k := i + (1 if flip else 2)
		if not idx.is_empty():
			i = idx[i]
			j = idx[j]
			k = idx[k]
		var p := v[i]
		var q := v[j]
		var r := v[k]
		var lo := p.min(q).min(r)
		if not AABB(lo, p.max(q).max(r) - lo).grow(0.00001).intersects(local):
			continue
		p = xf * p
		q = xf * q
		r = xf * r
		var n := (r - p).cross(q - p)
		var area := n.length()
		if area < 1e-9:
			continue
		n /= area
		if way.dot(n) < least:
			continue
		var inside := 3
		for c in planes:
			var w: Vector3 = c[0]
			var d: float = c[1]
			var on := int(w.dot(p) >= d) + int(w.dot(q) >= d) + int(w.dot(r) >= d)
			inside = mini(inside, on)
			if on == 0:
				break
		if inside > 0 or planes.is_empty():
			out.append([p, q, r, (nb * ns[i]).normalized() if smooth else n, (nb * ns[j]).normalized() if smooth else n, (nb * ns[k]).normalized() if smooth else n, inside == 3])


# The part of a polygon ([point, normal] each) with k.dot(point) above d.
static func _clip_plane(poly: Array, k: Vector3, d: float) -> Array:
	var gone := 0
	for c in poly:
		if k.dot(c[0]) < d:
			gone += 1
	if gone == 0:
		return poly
	return [] if gone == poly.size() else _clip(poly, func(v: Vector3): return k.dot(v) - d)


# The part of a polygon ([point, normal] each) where side(point) is above 0.
static func _clip(poly: Array, side: Callable) -> Array:
	if poly.is_empty():
		return poly
	var d: Array = poly.map(func(c): return side.call(c[0]))
	if d.min() >= 0.0:
		return poly
	if d.max() <= 0.0:
		return []
	var out: Array = []
	for i in poly.size():
		var k := (i + 1) % poly.size()
		if d[i] >= 0.0:
			out.append(poly[i])
		if d[i] * d[k] < 0.0:
			var q: float = d[i] / (d[i] - d[k])
			out.append([(poly[i][0] as Vector3).lerp(poly[k][0], q), (poly[i][1] as Vector3).lerp(poly[k][1], q).normalized()])
	return out


func _show(rec: Dictionary, j: Dictionary, made: Array) -> void:
	if rec.get("gone", false) or (j.has("id") and not view.props.has(j["id"])) or ["door", "ramp"].any(func(k): return j.has(k) and not is_instance_valid(j[k])):
		return
	if not made[0].is_empty():
		var parent: Node3D = view.props[j["id"]]["node"] if j.has("id") else (j["door"] if j.has("door") else (j["ramp"] if j.has("ramp") else view._level_root(j["y"])))
		var node: MeshInstance3D = fx._new_node()
		node.mesh = fx._mesh(made[0], made[1], made[2], [[j["mat"], made[3], PackedInt32Array(range(made[0].size()))]])
		node.set_meta("join", j["on"])
		if j.get("roof", false):
			node.set_meta("roof", node.mesh.get_aabb().end.y)  # (the points are where they are in the scene)
			node.visible = view.sees_roof(node.get_meta("roof"))
		parent.add_child(node)
		node.transform = (j["shut"] if j.has("shut") else parent.global_transform).affine_inverse()  # (a leaf may stand open)
		rec["fresh"].append(node)
	rec["left"] -= 1
	if rec["left"] == 0:
		for n in rec["nodes"]:
			_free(n)
		rec["nodes"] = rec["fresh"]
		rec["fresh"] = []


# ---------------- For the tools ----------------

# The edges along one side of the wall from a to b, as areas to make soft: [{k, y, area, and for
# the marker: n, a, b: along the wall, low, high}], only within r of the point `at` if r > 0.
func edges_of(a: Vector2, b: Vector2, y: float, n: Vector2, w: float, at := Vector3.ZERO, r := 0.0) -> Array:
	var out: Array = []
	var net := walls_in(RoomBuild.box(a, b))
	var dir := (b - a).normalized()
	for s in net["list"]:
		if absf(float(s["y"]) - y) > 0.01 or absf(dir.cross(s["dir"])) > 0.02 \
				or [s["a"], s["b"]].any(func(p): return Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) > 0.05):
			continue
		var d: Vector2 = s["dir"]
		var t0 := 0.0
		var t1: float = s["long"]
		if r > 0.0:
			var t := (Vector2(at.x, at.z) - (s["a"] as Vector2)).dot(d)
			t0 = maxf(t0, t - r)
			t1 = minf(t1, t + r)
		var p0: Vector2 = s["a"] + d * t0
		var p1: Vector2 = s["a"] + d * t1
		var far := n * 0.1
		var strip := [Regions.piece(PackedVector2Array([p0 + n * PROBE - far, p1 + n * PROBE - far, p1 + n * PROBE + far, p0 + n * PROBE + far]))]
		var top: float = s["y"] + s["h"]
		var mid: Vector2 = (p0 + p1) / 2.0 + n * PROBE
		if t1 - t0 > 0.02 and s["low"] < 0.01:
			for sp in _spans(p0 + n * PROBE, d, t1 - t0, floor_at.bind(y)):
				var low: float = sp[2]["at"].call(mid)
				if r <= 0.0 or at.y - low < r:
					out.append({"k": "foot", "y": sp[2]["y"], "area": strip, "n": n, "a": p0, "b": p1, "low": low, "high": minf(low + w / 2.0, top)})
		if t1 - t0 > 0.02 and (r <= 0.0 or top - at.y < r) and not _ceiling_at(mid, y, top).is_empty():
			out.append({"k": "roof", "y": y, "area": strip, "n": n, "a": p0, "b": p1, "low": maxf(top - w / 2.0, y + s["low"]), "high": top})
		if t1 - t0 > 0.02 and (r <= 0.0 or top - at.y < r) and not roof_beyond(mid, n, y, top).is_empty():
			out.append({"k": "eave", "y": y, "area": strip, "n": n, "a": p0, "b": p1, "low": maxf(top - w / 2.0, y + s["low"]), "high": top})
		for end in 2:
			var c := corner_of(net, s, n, end)
			if c.is_empty() or (r > 0.0 and absf((Vector2(at.x, at.z) - (c["p"] as Vector2)).dot(d)) > r):
				continue
			var q: Vector2 = c["spot"]
			var x0: Vector2 = c["p"]
			var x1: Vector2 = c["p"] + c["into"] * minf(w / 2.0, s["long"])
			out.append({"k": "corner", "y": y, "area": [Regions.piece(Rooms.rect(q - Vector2(0.05, 0.05), q + Vector2(0.05, 0.05)))],
					"n": n, "a": x0 if end == 0 else x1, "b": x1 if end == 0 else x0, "low": y + s["low"], "high": top})
	return out


# Those edges get a fade w wide (0 = sharp).
func put(list: Array, w: float, mask: Dictionary) -> void:
	for e in list:
		fx.put(e["area"], e["y"], w, mask, e["k"])
		changed(Regions.box(e["area"]).grow(0.5))
