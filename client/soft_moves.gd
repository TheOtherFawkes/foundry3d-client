extends RefCounted
# Rooms and walls take their soft edges (view.soft, soft_edges.gd) along when they move.
# dm_builder.gd makes one of these when a drag begins and calls move() at every step, always
# from how it was then:
# - a whole room or line wall: what of the soft areas lies on it and along its walls goes with it;
# - one side of a room, or one end of a line wall: every wall that gets longer, shorter or
#   turned is as soft along its new line as it was along the old one.
# What rooms, walls and ground that stay where they are have there stays with them.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const SoftEdges := preload("res://soft_edges.gd")
const BESIDE := 0.3              # how far from a wall's middle its edges are asked for (soft_joins.gd PROBE), and a little
const CORNER := 0.6              # the same in corners

var view
var _was: Array                  # view.soft as it was
var _left: Array = []            # without what goes along
var _go: Array = []              # whole ones: {area, z, y, ring: is it beside the room, not on it}
var _lay: Array = []             # {snap, e, side, from, to (parts of the way along it), near, far, z, y, ring}


# walls: dm_builder.gd's snapshots of what moves, before it has moved.
func _init(of, walls: Array) -> void:
	view = of
	_was = view.soft
	_left = _was
	if _was.is_empty() or walls.is_empty():
		return
	var cuts: Array = []         # [kind, level, area]
	for w in walls:
		if w["all"]:
			_whole(w, cuts)
		else:
			_sides(w, cuts)
	if cuts.is_empty():
		return
	var stay := _staying(walls, cuts)
	_left = []
	for z in _was:
		var here: Array = [z]
		for c in cuts:
			if c[0] == z["k"] and is_equal_approx(c[1], float(z["y"])) and Regions.box(c[2]).intersects(SoftEdges.box_of(z)):
				var off: Array = c[2]
				if z["k"] != "":
					off = Regions.less(off, stay[0])
				elif not Regions.less([z], Regions.grown(off, 0.02)).is_empty():  # (not just this room's own)
					off = Regions.less(off, stay[1])
				here = Regions.less(here, off)
		if here.size() == 1 and is_same(here[0], z):
			_left.append(z)
		else:
			for s in view.ground._snapped(here):
				_left.append(_like(z, s, float(z["y"])))


static func _like(z: Dictionary, s: Dictionary, y: float) -> Dictionary:
	return {"outer": s["outer"], "holes": s["holes"], "y": y, "w": z["w"], "mask": z["mask"], "k": z["k"]}


# The soft areas that can be of something on level y: on its own, or on the ground storey's beside it.
func _on(y: float, box: Rect2) -> Array:
	return _was.filter(func(z):
		var zy := float(z["y"])
		return (absf(zy - y) <= SoftEdges.SAME or (absf(zy) <= SoftEdges.SAME and view._on_terrain(y))) and SoftEdges.box_of(z).intersects(box))


func _whole(w: Dictionary, cuts: Array) -> void:
	var y: float = w["y"]
	var pts: PackedVector2Array = w["pts"]
	var on: Array = [Regions.piece(pts)] if w["room"] else []
	var box := Areas.bbox(pts).grow(CORNER * 2.0)
	var around := {}  # how far out -> the area
	for z in _on(y, box):
		if z["k"] == "" and not w["room"]:
			continue
		var far: float = {"": float(z["w"]) / SoftEdges.TAPER, "corner": CORNER}.get(z["k"], BESIDE)
		if not around.has(far):
			around[far] = Regions.grown(on, far) if w["room"] else [_strip(pts[0], pts[1], -far, far, far)]
		var parts: Array = [[around[far], false]]
		if absf(float(z["y"]) - y) > SoftEdges.SAME:  # the ground outside a room that stands higher
			parts = [[Regions.less(around[far], on), true]]
		elif w["room"]:
			parts = [[on, false], [Regions.less(around[far], on), true]]
		for p in parts:
			var here := Regions.common([z], p[0])
			if not here.is_empty():
				_go.append({"area": here, "z": z, "y": y, "ring": p[1]})
		cuts.append([z["k"], float(z["y"]), around[far]])


# What is along a wall from a to b: from `near` to `far` beside it, on its side in the direction of
# a.orthogonal(), and `past` beyond its ends.
static func _strip(a: Vector2, b: Vector2, near: float, far: float, past := 0.0) -> Dictionary:
	var d := (b - a).normalized()
	var n := d.orthogonal()
	return Regions.piece(PackedVector2Array([a - d * past + n * near, b + d * past + n * near, b + d * past + n * far, a - d * past + n * far]))


func _sides(w: Dictionary, cuts: Array) -> void:
	var y: float = w["y"]
	var pts: PackedVector2Array = w["pts"]
	for e in (pts.size() if w["room"] else 1):
		var a := pts[e]
		var b := pts[(e + 1) % pts.size()]
		if not (w["corners"].has(e) or w["corners"].has((e + 1) % pts.size())) or a.distance_to(b) < 0.02:
			continue
		var d := (b - a).normalized()
		var long := a.distance_to(b)
		for z in _on(y, Rect2(a, Vector2.ZERO).expand(b).grow(CORNER)):
			if z["k"] == "":
				continue
			for side in [1.0, -1.0]:
				var n := d.orthogonal() * float(side)
				var ring: bool = w["room"] and Geometry2D.is_point_in_polygon((a + b) / 2.0 + n * 0.02, pts) == false
				var spans: Array = []  # [from, to] in squares
				if z["k"] == "corner":
					for end in 2:
						var p := a if end == 0 else b
						var q := p + (d if end == 0 else -d) * minf(0.5, long / 2.0)
						if Regions.overlap([z], [_strip(p, q, side * 0.02, side * BESIDE)], 0.0005):
							spans.append([0.0, minf(0.5, long / 2.0)] if end == 0 else [long - minf(0.5, long / 2.0), long])
				else:
					var at: float = 0.05 if z["k"] == "floor" else view.soft_fx.joins.PROBE
					for l in Geometry2D.intersect_polyline_with_polygon(PackedVector2Array([a + n * at, b + n * at]), z["outer"]):
						var left: Array = [l]
						for h in z["holes"]:
							var rest: Array = []
							for part in left:
								rest.append_array(Geometry2D.clip_polyline_with_polygon(part, h))
							left = rest
						for part in left:
							var t0 := (part[0] as Vector2 - a).dot(d)
							var t1 := (part[-1] as Vector2 - a).dot(d)
							if absf(t1 - t0) > 0.01:
								spans.append([minf(t0, t1), maxf(t0, t1)])
				for s in spans:
					_lay.append({"snap": w, "e": e, "side": side, "from": s[0] / long, "to": s[1] / long, "corner": z["k"] == "corner", "z": z, "y": y, "ring": ring})
					cuts.append([z["k"], float(z["y"]), [_strip(a + d * s[0], a + d * s[1], 0.0, side * BESIDE)]])


# What stays beside the areas that are cut out: [for the edges at walls, for those between textures].
func _staying(walls: Array, cuts: Array) -> Array:
	var levels := {}
	var box := Regions.box(cuts[0][2])
	for c in cuts:
		levels[c[1]] = true
		box = box.merge(Regions.box(c[2]))
	for w in walls:
		levels[w["y"]] = true
	var near := func(y: float) -> bool: return levels.keys().any(func(l): return absf(l - y) <= view.STEP_UP)
	var at_walls: Array = []
	var others: Array = []
	for r in view.rooms:
		if near.call(float(r["y"])) and not walls.any(func(w): return is_same(w["it"], r)) and Areas.bbox(r["pts"]).grow(CORNER).intersects(box):
			at_walls = Regions.add(at_walls, Regions.grown([Regions.piece(r["pts"])], BESIDE))
			if not r["cut"]:
				others = Regions.add(others, [Regions.piece(r["pts"])])
	var strips: Array = view.lines.filter(func(l): return near.call(float(l["y"])) and not walls.any(func(w): return is_same(w["it"], l))).map(func(l): return [l["a"], l["b"]])
	for g in view.walls.values():
		var half := Vector2(0.5, 0.0) if g["axis"] == "x" else Vector2(0.0, 0.5)
		strips.append([Vector2(g["x"], g["z"]) - half, Vector2(g["x"], g["z"]) + half])
	for w in walls:
		if not w["all"] and w["room"]:  # its walls that don't move
			for e in w["pts"].size():
				if not w["corners"].has(e) and not w["corners"].has((e + 1) % w["pts"].size()):
					strips.append([w["pts"][e], w["pts"][(e + 1) % w["pts"].size()]])
	for s in strips:
		if Rect2(s[0], Vector2.ZERO).expand(s[1]).grow(CORNER).intersects(box):
			at_walls = Regions.add(at_walls, [_strip(s[0], s[1], -BESIDE, BESIDE, BESIDE)])
	var wide: float = view.soft_fx.widest()
	if wide > 0.0:
		for g in view.grounds:
			if g["u"] and near.call(float(g["y"])) and view.ground.box_of(g).grow(SoftEdges.deep(wide)).intersects(box):
				others = Regions.add(others, SoftEdges.rim([g], wide, true))
	return [at_walls, others]


# Which levels something of a room on level y counts on: beside one that stands on the ground also the ground's.
func _levels(y: float, ring: bool) -> Array:
	return [y, 0.0] if ring and y > SoftEdges.SAME and view._on_terrain(y) else [y]


# Everything has been moved as in dm_builder.gd _move_by (tf: where a point goes, up: a level).
# still: it is back where it was.
func move(tf: Callable, up: Callable, still: bool) -> void:
	if _go.is_empty() and _lay.is_empty():
		return
	view.soft = _was if still else _left
	if still:
		return
	for g in _go:
		var go := func(ring): return PackedVector2Array(Array(ring).map(tf))
		var area: Array = (g["area"] as Array).map(func(s): return {"outer": go.call(s["outer"]), "holes": s["holes"].map(go)})
		_put(area, g, _levels(up.call(g["y"]), g["ring"]))
	for g in _lay:
		var it: Dictionary = g["snap"]["it"]
		var now: PackedVector2Array = it["pts"] if g["snap"]["room"] else PackedVector2Array([it["a"], it["b"]])
		var a := now[g["e"]]
		var b := now[(int(g["e"]) + 1) % now.size()]
		var side: float = g["side"]
		if a.distance_to(b) < 0.02:
			continue
		var from := a.lerp(b, g["from"])
		var to := a.lerp(b, g["to"])
		if g["corner"]:  # as big as it was, at its end of the wall
			var half := minf(0.5, a.distance_to(b) / 2.0) / a.distance_to(b)
			from = a if g["from"] < 0.01 else a.lerp(b, 1.0 - half)
			to = a.lerp(b, half) if g["from"] < 0.01 else b
		_put([_strip(from, to, 0.0, side * 0.25)], g, _levels(float(it["y"]), g["ring"]))


func _put(area: Array, g: Dictionary, levels: Array) -> void:
	for y in levels:
		view.soft_fx.put(area, y, g["z"]["w"], g["z"]["mask"], g["z"]["k"])
