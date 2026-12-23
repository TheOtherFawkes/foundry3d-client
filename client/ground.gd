extends RefCounted
# Laying and erasing ground: the one way for every tool (Floor, Paint, Fill, boxes).
# A spot shows one texture, so what is laid takes the place of what was there; what was
# laid last wins. Works on scene_view.gd `grounds`:
#   u = true   the ground outside: goes on under the rooms built on it, whose own floors
#              hide it. Take the room away and it is there again.
#   u = false  painted on a room's floor.
# In older scenes the two also lie over each other; whatever is laid here sorts that out.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const TUCK := 0.3              # how far ground laid around a room reaches in under its floor
const SAME := 0.01             # heights this near are one level

var view                       # the SceneView


# Lays `spec` ({} = plain) over the area ([{outer, holes}]) on level y. keep_rooms: only
# outside of rooms. Changes view.grounds (never a ground in it); returns the box to draw anew.
func lay(area: Array, spec, y: float, keep_rooms := false) -> Rect2:
	var box := Regions.box(area)
	area = _snapped(area)
	var rooms := _rooms_at(y, box)
	var outside := area
	var under := area
	for sh in rooms:
		outside = Regions.less(outside, [sh])
		under = Regions.less(under, Regions.grown([sh], -TUCK))
		if not keep_rooms:
			var inside := Regions.common(area, [sh])
			if not inside.is_empty():
				_put(inside, inside, spec, float(sh["y"]), false)
	if not outside.is_empty():
		_put(outside, [], null, y, false)
		_put(under, under, spec, y, true)
	return box.grow(0.05)


# Takes the ground in the area away: the world's own ground, and rooms' own floors, show again.
func erase(area: Array, y: float, keep_rooms := false) -> Rect2:
	return lay(area, null, y, keep_rooms)


# The rooms the ground of level y goes around: on the ground storey those standing on the terrain.
func _rooms_at(y: float, box: Rect2) -> Array:
	var all: Array = view._terrain_shapes() if y < SAME else view.shapes_at(y)
	return all.filter(func(sh): return view._shape_box(sh).intersects(box))


# Cuts `off` out of the grounds of that level and kind, then lays `on` there (spec null = nothing).
func _put(off: Array, on: Array, spec, y: float, u: bool) -> void:
	var box := Regions.box(off)
	var out: Array = []
	for g in view.grounds:
		if g["u"] != u or absf(float(g["y"]) - y) > SAME or not box_of(g).intersects(box):
			out.append(g)
			continue
		var left := Regions.less([g], off)
		if left.size() == 1 and left[0]["outer"].size() == g["outer"].size() and not Regions.overlap([g], off, 0.0001):
			out.append(g)  # beside it
			continue
		for s in left:
			out.append(_like(g, s))
	view.grounds = out
	if spec == null:
		return
	for s in _snapped(on):
		_join(s, spec, y, u)


# One piece of new ground: part of ground of the same look that it touches, else a new one.
func _join(s: Dictionary, spec: Dictionary, y: float, u: bool) -> void:
	var box := Areas.bbox(s["outer"]).grow(0.01)
	for i in range(view.grounds.size() - 1, -1, -1):
		var g: Dictionary = view.grounds[i]
		if g["u"] != u or absf(float(g["y"]) - y) > SAME or g["f"] != spec or not box_of(g).intersects(box):
			continue
		var both := Regions.add([g], [s])
		if both.size() == 1:
			view.grounds[i] = _like(g, both[0])
			return
	view.grounds.append({"outer": s["outer"], "holes": s["holes"], "f": spec, "y": y, "u": u})


static func _like(g: Dictionary, s: Dictionary, spec = null) -> Dictionary:
	return {"outer": s["outer"], "holes": s["holes"], "f": g["f"] if spec == null else spec, "y": g["y"], "u": g["u"]}


# A ground's box, kept with it (grounds are replaced, not changed).
static func box_of(g: Dictionary) -> Rect2:
	if not g.has("bb"):
		g["bb"] = Areas.bbox(g["outer"])
	return g["bb"]


# Points as they are saved: what is drawn now is what is there after loading.
static func _snapped(area: Array) -> Array:
	var out: Array = []
	for s in area:
		var outer := _ring(s["outer"])
		if outer.size() >= 3 and Rooms.area(outer) > 0.001:
			out.append({"outer": outer, "holes": (s["holes"] as Array).map(_ring).filter(func(h): return h.size() >= 3)})
	return out


static func _ring(p: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in p:
		var s := q.snapped(Vector2(0.001, 0.001))
		if out.is_empty() or out[-1] != s:
			out.append(s)
	while out.size() > 1 and out[0] == out[-1]:
		out.remove_at(out.size() - 1)
	return out


# ---------------- Rooms that came and went ----------------

# The rooms' merged floors went from `had` to `now` while the grounds in `old` were
# already there: a new room shows its own floor, so what was painted there goes under it;
# paint on the floor of a room that is gone goes with it. True if grounds changed.
func follow_rooms(had: Array, now: Array, old: Array) -> bool:
	var levels := {}
	for sh in had + now:
		levels[float(sh["y"])] = true
	var out: Array = view.grounds.duplicate()
	var under: Array = []
	var changed := false
	for y in levels:
		var before := had.filter(func(sh): return absf(float(sh["y"]) - y) <= SAME)
		var after := now.filter(func(sh): return absf(float(sh["y"]) - y) <= SAME)
		var came := _off(after, before)
		var went := _off(before, after)
		for i in out.size():
			var g = out[i]
			if g == null or g["u"] or absf(float(g["y"]) - y) > SAME or not old.any(func(o): return is_same(o, g)):
				continue
			if not went.is_empty() and Regions.less([g], Regions.grown(went, 0.1)).is_empty():
				out[i] = null
				changed = true
				continue
			var hidden := Regions.common([g], came).filter(func(s): return Rooms.area(s["outer"]) > 0.01)
			if hidden.is_empty():
				continue
			changed = true
			under.append_array(hidden.map(func(s): return {"outer": s["outer"], "holes": s["holes"], "f": g["f"], "y": g["y"], "u": true}))
			out[i] = Regions.less([g], came).map(func(s): return _like(g, s))
	if changed:
		view.grounds = []
		for g in out:
			if g is Array:
				view.grounds.append_array(g)
			elif g != null:
				view.grounds.append(g)
		view.grounds.append_array(under)
	return changed


# a without b, both as lists of shapes that don't overlap among themselves.
static func _off(a: Array, b: Array) -> Array:
	var out: Array = []
	for s in a:
		var bb := Areas.bbox(s["outer"])
		var left: Array = [{"outer": s["outer"], "holes": s["holes"]}]
		for o in b:
			if is_same(o, s) or (o["outer"] == s["outer"] and o["holes"] == s["holes"]):
				left = []
			elif not left.is_empty() and Areas.bbox(o["outer"]).intersects(bb):
				left = Regions.less(left, [o])
		out.append_array(left.filter(func(q): return Rooms.area(q["outer"]) > 0.01))
	return out


# ---------------- Older scenes ----------------

# Scene data with its floor squares (what the first Floor tool laid) turned into ground areas.
static func modern(data: Dictionary) -> Dictionary:
	var list = data.get("floors")
	if not list is Array or list.is_empty():
		return data
	var by := {}  # texture number -> {cell: true}
	for f in list:
		if f is Array and f.size() >= 2 and (f[0] is float or f[0] is int) and (f[1] is float or f[1] is int):
			var i := int(f[2]) if f.size() >= 3 and (f[2] is float or f[2] is int) else -1
			by.get_or_add(i, {})[Vector2i(roundi(f[0]), roundi(f[1]))] = true
	var out := data.duplicate()
	out["floors"] = []
	var grounds: Array = data["grounds"].duplicate() if data.get("grounds") is Array else []
	for i in by:
		for s in Areas.trace(by[i], 1.0):
			var points := func(ring): return Array(ring).map(func(q): return [q.x - 0.5, q.y - 0.5])
			grounds.append({"p": points.call(s["outer"]), "h": s["holes"].map(points), "f": i, "y": 0.0, "u": 0})
	out["grounds"] = grounds
	return out
