extends RefCounted
# What scene_view.gd rebuild_rooms has built, piece by piece, and which of it a change touches:
# moving one room makes only the walls, floors and ceilings anew that are next to where it was
# and is. The result is the same as building everything anew (tests/build_check.tscn).
#
# - Every room, line wall, door ... is compared with how it was at the last build (_diff);
#   the squares around those that differ are marked (mark).
# - Rooms merge in groups that touch each other; a group nothing changed in keeps its shapes.
# - A wall edge or line wall is a Unit: its meshes and what it adds to the view's lists
#   (wall_parts, segments ...). One that is still there and has no marked square stays.
# - Rough floors and ceilings are made in tiles, so a big cave needn't be made as a whole.
# - Village kit pieces that are taken away are used again in the same build (pool).

const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const Areas := preload("res://areas.gd")
const Bumpy := preload("res://bumpy.gd")
const Models := preload("res://models.gd")

const CELL := 2.0              # squares are marked in this size
const TILE := 8.0              # rough floors and ceilings
const REACH := 1.0             # how far something can change what is beside it


class Unit:
	var nodes: Array = []
	var parts: Array = []      # its share of the view's lists of the same kind
	var segs: Array = []
	var seg_door: Array = []
	var seg_y: Array = []
	var seg_box: Array = []
	var seg_height: Array = []
	var seg_room: Array = []
	var builds: Array = []     # doors: {.., unit}
	var gaps: Array = []
	var ends: Array = []
	var claims: Array = []     # doors it built (their entries in door_info)
	var posts: Array = []      # corner posts it built
	var owner: Array = []
	var look := 0
	var a: Vector2             # from here
	var b: Vector2             # to here
	var hole := false          # on the outline of a hole
	var cells: Array = []
	var stale := false
	var door := ""             # of a door: its key


var view
var whole := false             # everything that stands fits the lists below
var pool := {}                 # kit pieces to use again
var marked := {}               # Vector3i(x, z, level) -> true
var marked_box := Rect2()
var lines: Array = []          # Units, one per line wall
var _was := {}                 # kind -> {h: hashes, r: boxes, y: levels, ab: ends}
var _shift := {}               # kind -> [from this index on, by how many] the places in the list moved
var _merges := {}              # kind and level -> {hash of a group's first room -> the group}
var _at := {}                  # Vector3i -> Units there
var _shapes: Array = []        # the shapes that stand
var _roofs: Array = []         # the shapes that have a roof
var _ramps: Array = []         # [hash, mesh or null, taken over in this build] each
var _rough: Array = []         # [mesh instance, its two materials] of bumpy walls without a mesh yet
var _meshes := {}              # bumpy walls taken away in this build: how they were made -> mesh
var ramp_nodes := {}           # index in ramps -> its mesh, while building
var _tiles := {}               # "floor" / "roof" and level -> {Vector2i -> [{nodes, pt, look}, ...]}
var _spare := {}               # level -> {edge -> Unit} of shapes that go
var _new_shapes: Array = []    # shapes whose edges are looked at anew
var _line_hash: PackedInt64Array = []
var _next := 1                 # numbers for the shapes


func _init(of) -> void:
	view = of


static func level(y: float) -> int:
	return roundi(y * 100.0)


# ---------------- What changed ----------------

func mark(r: Rect2, y: float) -> void:
	r = r.grow(REACH)
	marked_box = r if marked.is_empty() else marked_box.merge(r)
	var lv := level(y)
	var a := Vector2i((r.position / CELL).floor())
	var b := Vector2i((r.end / CELL).floor())
	for z in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			marked[Vector3i(x, z, lv)] = true


func is_marked(p: Vector2, y: float) -> bool:
	return marked.has(Vector3i(floori(p.x / CELL), floori(p.y / CELL), level(y)))


# Marked at any height: Vector2i -> true, those within `more` squares as well.
func marked_flat(more := 0.0) -> Dictionary:
	var out := {}
	var n := ceili(more / CELL)
	for c: Vector3i in marked:
		for z in range(c.y - n, c.y + n + 1):
			for x in range(c.x - n, c.x + n + 1):
				out[Vector2i(x, z)] = true
	return out


static func box(a: Vector2, b: Vector2) -> Rect2:
	return Rect2(a, Vector2.ZERO).expand(b)


# Marks where the entries of a list differ from the last build. now: [what counts, ...] each;
# info(i) -> [box, level].
func _diff(kind: String, now: Array, info: Callable) -> void:
	var old: Dictionary = _was.get(kind, {"h": PackedInt64Array(), "r": [], "y": []})
	var h := PackedInt64Array()
	h.resize(now.size())
	for i in now.size():
		h[i] = hash(now[i])
	_shift[kind] = [0, 0]
	if h == old["h"]:
		return
	var n := h.size()
	var m: int = old["h"].size()
	var lo := 0
	while lo < n and lo < m and h[lo] == old["h"][lo]:
		lo += 1
	var hi := 0
	while hi < n - lo and hi < m - lo and h[n - 1 - hi] == old["h"][m - 1 - hi]:
		hi += 1
	_shift[kind] = [m - hi, n - m]
	var r: Array = old["r"].slice(0, lo)
	var y: Array = old["y"].slice(0, lo)
	for i in range(lo, n - hi):
		var x: Array = info.call(i)
		r.append(x[0])
		y.append(x[1])
	r.append_array(old["r"].slice(m - hi))
	y.append_array(old["y"].slice(m - hi))
	for i in range(lo, m - hi):
		if i >= n - hi or h[i] != old["h"][i]:
			_mark_entry(old["r"][i], old["y"][i])
	for i in range(lo, n - hi):
		if i >= m - hi or h[i] != old["h"][i]:
			_mark_entry(r[i], y[i])
	_was[kind] = {"h": h, "r": r, "y": y}


func _mark_entry(r: Rect2, y) -> void:
	for one in (y if y is Array else [y]):
		mark(r, one)


# Compares everything but the doors, which first have to find their place on the walls.
func changes() -> void:
	marked = {}
	marked_box = Rect2()
	_diff("rooms", view.rooms.map(_room_key), func(i): return [Areas.bbox(view.rooms[i]["pts"]), float(view.rooms[i]["y"])])
	_diff("windows", view.windows, func(i): return [Rect2(view.windows[i]["p"], Vector2.ZERO), float(view.windows[i]["y"])])
	_diff("pieces", view.pieces, func(i): return [box(view.pieces[i]["a"], view.pieces[i]["b"]), float(view.pieces[i]["y"])])
	_diff("ramps", view.ramps, func(i): return [_ramp_box(view.ramps[i]), _ramp_levels(view.ramps[i])])
	var had: Array = _was["lines"]["ab"] if _was.has("lines") else []
	var before: PackedInt64Array = _was["lines"]["h"] if _was.has("lines") else PackedInt64Array()
	_diff("lines", view.lines, func(i): return [box(view.lines[i]["a"], view.lines[i]["b"]), float(view.lines[i]["y"])])
	var now: PackedInt64Array = _was["lines"]["h"] if _was.has("lines") else PackedInt64Array()
	if now != before and whole:
		for i in before.size():
			if i >= now.size() or now[i] != before[i]:
				view._corner_edge(had[i][0], had[i][1], had[i][2], true)
		for i in now.size():
			if i >= before.size() or now[i] != before[i]:
				view._corner_edge(view.lines[i]["a"], view.lines[i]["b"], view.lines[i]["y"])
	if _was.has("lines"):
		_was["lines"]["ab"] = view.lines.map(func(l): return [l["a"], l["b"], l["y"]])
	grounds_changed()


func grounds_changed() -> void:
	_diff("grounds", view.grounds.map(func(g): return [g["outer"], g["holes"], g["f"], g["y"], g["u"]]),
			func(i): return [Areas.bbox(view.grounds[i]["outer"]), float(view.grounds[i]["y"])])


func door_changes() -> void:
	_diff("doors", range(view.doors.size()).map(func(i): return [view.doors[i], view.door_info[i]]),
			func(i): return [Rect2(view.doors[i], Vector2.ZERO), float(view.door_info[i]["y"])])


func _ramp_box(r: Dictionary) -> Rect2:
	return Rect2(r["a"], Vector2.ZERO).grow((r["a"] as Vector2).distance_to(r["b"])) if r["k"] == "spiral" \
			else box(r["a"], r["b"]).grow(float(r["w"]) / 2.0)


# A ramp opens the walls of every level it comes up to.
func _ramp_levels(r: Dictionary) -> Array:
	var out := [float(r["y0"]), float(r["y1"])]
	for o in view.rooms:
		if absf(maxf(r["y0"], r["y1"]) - float(o["y"])) <= view.STEP_UP + 0.01 and not float(o["y"]) in out:
			out.append(float(o["y"]))
	return out


# ---------------- Merged rooms ----------------

# The floors the rooms make: each level (height) merges its own rooms.
func merged() -> Array:
	var by := {}
	for i in view.rooms.size():
		by.get_or_add(level(view.rooms[i]["y"]), []).append(i)
	var levels := by.keys()
	levels.sort()
	var out: Array = []
	for lv in levels:
		out.append_array(_merge("floor%d" % lv, by[lv]))
	for k in _merges.keys():
		if k.begins_with("floor") and not by.has(int(k.trim_prefix("floor"))):
			_merges.erase(k)
	return out


# The ceilings: [[shape, its room, level], ...]. Rooms without a roof leave a gap.
func roofed(shapes: Array) -> Array:
	var by := {}
	for i in view.rooms.size():
		by.get_or_add(level(view.rooms[i]["y"]), []).append(i)
	var levels := by.keys()
	levels.sort()
	var out: Array = []
	for lv in levels:
		var ids: Array = by[lv].filter(func(i): return view.rooms[i]["roof"] or view.rooms[i]["cut"])
		if not ids.any(func(i): return view.rooms[i]["roof"]):
			continue
		var y: float = view.rooms[by[lv][0]]["y"]
		var list: Array = shapes.filter(func(s): return level(s["y"]) == lv) if ids.size() == by[lv].size() else _merge("roof%d" % lv, ids)
		for s in list:
			out.append([s, view.rooms[s["room"]], y])
	return out


func _merge(kind: String, ids: Array) -> Array:
	var h: PackedInt64Array = _was["rooms"]["h"]
	var boxes: Array = _was["rooms"]["r"]
	var old: Dictionary = _merges.get(kind, {})
	var now := {}
	var all: Array = []
	for group in _groups(ids, boxes):
		var hashes: Array = group.map(func(i): return h[i])
		var had := {}
		for x in hashes:
			if old.has(x):
				had = old[x]
				break
		var order: Array = range(group.size())
		if view.moving_rooms and not had.is_empty() and not group.any(func(i): return view.rooms[i]["cut"]):
			# While rooms are dragged they come last: then nothing else has to be merged again.
			# (The outcome is the same but for the point an outline starts at.)
			var place := {}
			for k in had["h"].size():
				place[had["h"][k]] = k
			order.sort_custom(func(a, b): return [place.get(hashes[a], 1 << 30), a] < [place.get(hashes[b], 1 << 30), b])
			hashes = order.map(func(k): return hashes[k])
		var g := had
		if had.is_empty() or had["h"] != hashes or had["order"] != order:
			g = {"h": hashes, "order": order, "steps": [], "shapes": []}
			var same := 0
			if not had.is_empty():
				while same < hashes.size() and same < had["h"].size() and hashes[same] == had["h"][same] and order[same] == had["order"][same]:
					same += 1
				g["steps"] = had["steps"].slice(0, same)
			var cur: Array = g["steps"][-1] if same > 0 else []
			for k in range(same, group.size()):
				cur = Rooms.fold(cur, view.rooms[group[order[k]]], order[k])
				g["steps"].append(cur)
			var size := 0.0
			for i in group:
				if not view.rooms[i]["cut"]:
					size += Rooms.area(view.rooms[i]["pts"])
			for f in cur:
				var s := {}
				for x in had.get("shapes", []):
					if is_same(x["from"], f):
						s = x
				if s.is_empty():
					s = {"outer": f["outer"], "holes": f["holes"], "y": float(view.rooms[group[0]]["y"]), "from": f, "id": _next}
					_next += 1
				s["size"] = size
				g["shapes"].append(s)
		for x in hashes:
			now[x] = g
		for s in g["shapes"]:
			s["room"] = group[s["from"]["room"]]
			all.append([group[s["from"]["at"]], all.size(), s])
	_merges[kind] = now
	all.sort()
	return all.map(func(x): return x[2])


# Rooms that may touch, together: [[indices, ascending], ...].
func _groups(ids: Array, boxes: Array) -> Array:
	var head := {}
	var cells := {}
	for i in ids:
		head[i] = i
		var r: Rect2 = (boxes[i] as Rect2).grow(0.01)
		var a := Vector2i((r.position / 16.0).floor())
		var b := Vector2i((r.end / 16.0).floor())
		for z in range(a.y, b.y + 1):
			for x in range(a.x, b.x + 1):
				var here: Array = cells.get_or_add(Vector2i(x, z), [])
				for j in here:
					if r.intersects(boxes[j], true):
						var p := _head(head, i)
						var q := _head(head, j)
						head[maxi(p, q)] = mini(p, q)
				here.append(i)
	var out := {}
	for i in ids:
		out.get_or_add(_head(head, i), []).append(i)
	return out.values()


static func _head(head: Dictionary, i: int) -> int:
	while head[i] != i:
		i = head[i]
	return i


func up_to_date() -> bool:
	if not whole:
		return false
	var h: PackedInt64Array = _was["rooms"]["h"] if _was.has("rooms") else PackedInt64Array()
	return h.size() == view.rooms.size() and range(h.size()).all(func(i): return h[i] == hash(_room_key(view.rooms[i])))


# What of a room counts for what is built.
static func _room_key(r: Dictionary) -> Array:
	return [r["pts"], r["cut"], r["roof"], r["f"], r["w"], r["r"], r["h"], r["b"], r["y"], r.get("st"), r.get("kf"), r.get("kb")]


func boxes(kind: String) -> Array:
	return _was[kind]["r"] if _was.has(kind) else []


# ---------------- Edges ----------------

# The edges of the new shapes, compared with those that stood: marks what differs.
func edges(shapes: Array) -> void:
	_spare = {}
	_new_shapes = []
	var stay := {}
	for s in shapes:
		if s.has("units"):
			stay[s["id"]] = true
			if s["look"] != look_of(view.rooms[s["room"]]):  # its walls change all around
				for k in s["edges"]:
					mark(_edge_box(k), s["y"])
		else:
			_list_edges(s)
			_new_shapes.append(s)
	for s in _shapes:
		if not stay.has(s["id"]):
			(_spare.get_or_add(level(s["y"]), {}) as Dictionary).merge(s["units"])
	var seen := {}
	for s in _new_shapes:
		var lv := level(s["y"])
		var had: Dictionary = _spare.get(lv, {})
		var here: Dictionary = seen.get_or_add(lv, {})
		var look := look_of(view.rooms[s["room"]])
		for k in s["edges"]:
			here[k] = true
			if not whole:
				continue
			if not had.has(k):
				view._corner_edge(Vector2(k.x, k.y), Vector2(k.z, k.w), s["y"])
			elif had[k].look == look and had[k].hole == s["edges"][k]:
				continue
			mark(_edge_box(k), s["y"])
	for lv in _spare:
		for k: Vector4 in _spare[lv]:
			if not (seen.get(lv, {}) as Dictionary).has(k):
				mark(_edge_box(k), lv / 100.0)
				view._corner_edge(Vector2(k.x, k.y), Vector2(k.z, k.w), lv / 100.0, true)


static func _edge_box(k: Vector4) -> Rect2:
	return box(Vector2(k.x, k.y), Vector2(k.z, k.w))


# s["edges"] = edge (from, to) -> whether it is a hole's
static func _list_edges(s: Dictionary) -> void:
	var list := {}
	var hole := false
	for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
		for i in ring.size():
			var b := ring[(i + 1) % ring.size()]
			list[Vector4(ring[i].x, ring[i].y, b.x, b.y)] = hole
		hole = true
	s["edges"] = list


# Which Units have a marked square.
func find_stale() -> void:
	for c in marked:
		for u in _at.get(c, []):
			u.stale = true


func look_of(room: Dictionary) -> int:
	return hash([room["w"], room["h"], room["b"], room.get("st", "plain"), room.get("kf"), room.get("kb"), view.bump_seed(room),
			Models.kit_ready(room["st"]) if Models.is_kit(room.get("st", "plain")) else false])


# Takes over what can stay, frees the rest. Then `units` holds a Unit or null (to be built) per edge.
func take_over(shapes: Array) -> void:
	for s in shapes:
		var look := look_of(view.rooms[s["room"]])
		var had: Dictionary = s["units"] if s.has("units") else _spare.get(level(s["y"]), {})
		var units := {}
		for k in s["edges"]:
			var u: Unit = had.get(k)
			if u != null and (u.stale or u.look != look or u.hole != s["edges"][k]):
				if s.has("units"):
					drop(u)
				u = null
			elif u != null and not s.has("units"):
				had.erase(k)
			units[k] = u
			if u != null:
				u.owner[1] = s["room"]
				_renumber(u)
		s["units"] = units
		s["look"] = look
	for lv in _spare:
		for u in _spare[lv].values():
			drop(u)
	_spare = {}
	# Line walls: found by what they are.
	var h: PackedInt64Array = _was["lines"]["h"] if _was.has("lines") else PackedInt64Array()
	var old := {}
	for i in _line_hash.size():
		if lines[i].stale:
			drop(lines[i])
		else:
			old.get_or_add(_line_hash[i], []).append(lines[i])
	lines = []
	for i in h.size():
		var list: Array = old.get(h[i], [])
		var u: Unit = null if list.is_empty() else list.pop_front()
		if u != null:
			u.owner[1] = i
			_renumber(u)
		lines.append(u)
	for list in old.values():
		for u in list:
			drop(u)
	_line_hash = h
	_settle_claims(shapes)
	# What they built before stays built by them.
	for u in standing(shapes):
		for d in u.builds:
			view._door_claimed[d["i"]] = true
		view._kit_door_ends.append_array(u.ends)
		for k in u.posts:
			view._kit_posts[k] = true


# A door close to two walls belongs to the first of them, as when everything is built in
# order. Where that is another one now, both are made anew.
func _settle_claims(shapes: Array) -> void:
	var rank := {}
	var gone := {}
	for u in standing(shapes):
		for d in u.builds:
			var p: Vector2 = view.doors[d["i"]]
			var a := Vector2i(((p - Vector2(0.35, 0.35)) / CELL).floor())
			var b := Vector2i(((p + Vector2(0.35, 0.35)) / CELL).floor())
			for z in range(a.y, b.y + 1):
				for x in range(a.x, b.x + 1):
					for o in _at.get(Vector3i(x, z, level(d["y"])), []):
						if o == u or not _takes(o, p):
							continue
						if rank.is_empty():
							for v in standing(shapes):
								rank[v] = rank.size()
						if rank.get(o, INF) < rank[u]:
							gone[u] = true
							gone[o] = true
	if gone.is_empty():
		return
	for s in shapes:
		for k in s["units"]:
			if gone.has(s["units"][k]):
				s["units"][k] = null
	for i in lines.size():
		if gone.has(lines[i]):
			lines[i] = null
	for u in gone:
		drop(u)


# Would a door at p be put into this wall? (As scene_view.gd _build_edge decides.)
static func _takes(u: Unit, p: Vector2) -> bool:
	var dir := (u.b - u.a).normalized()
	var t := (p - u.a).dot(dir)
	return absf((p - u.a).cross(dir)) < 0.35 and t > 0.0 and t < u.a.distance_to(u.b)


func standing(shapes: Array) -> Array:
	var out: Array = []
	for s in shapes:
		out.append_array(s["units"].values())
	out.append_array(lines)
	return out.filter(func(u): return u != null)


# Doors and wall pieces before others in their lists went or came: their numbers moved.
func _renumber(u: Unit) -> void:
	var p: Array = _shift["pieces"]
	var d: Array = _shift["doors"]
	if p[1] == 0 and d[1] == 0:
		return
	if p[1] != 0:
		for wp in u.parts:
			if wp["piece"] >= p[0]:
				wp["piece"] += p[1]
	for db in u.builds:
		if db["look"] >= p[0]:
			db["look"] += p[1]
		if db["i"] >= d[0]:
			db["i"] += d[1]


# ---------------- Units ----------------

# From here on what the view builds belongs to this Unit.
func begin(u: Unit) -> void:
	view._unit = u
	view._seg_hash_ok = false
	view.wall_parts = u.parts
	view.segments = u.segs
	view._seg_door = u.seg_door
	view._seg_y = u.seg_y
	view._seg_boxes = u.seg_box
	view._seg_height = u.seg_height
	view._seg_room = u.seg_room
	view._door_builds = u.builds
	view._door_gaps = u.gaps


func finish(u: Unit, from: Vector2, to: Vector2, y: float) -> void:
	view._unit = null
	u.a = from
	u.b = to
	var r := box(from, to)
	var lv := level(y)
	var a := Vector2i((r.position / CELL).floor())
	var b := Vector2i((r.end / CELL).floor())
	for z in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			var c := Vector3i(x, z, lv)
			u.cells.append(c)
			_at.get_or_add(c, []).append(u)


func drop(u: Unit) -> void:
	for n in u.nodes:
		_away(n)
	for db in u.builds:
		var d: Unit = db.get("unit")
		if d != null:
			for n in d.nodes:
				_away(n)
			if d.door != "" and d.nodes.any(func(n): return is_same(n, view._door_nodes.get(d.door))):
				view._door_nodes.erase(d.door)
	for c in u.cells:
		(_at[c] as Array).erase(u)
		if _at[c].is_empty():
			_at.erase(c)


func _away(n: Node3D) -> void:
	if n.has_meta("rough"):
		_meshes[n.get_meta("rough")] = (n as MeshInstance3D).mesh
	if n.has_meta("kit"):
		view.batch.away(n)
		pool.get_or_add(n.get_meta("kit"), []).append(n)
	else:
		view._drop_node(n)


# A kit piece that was taken away just now, or null.
func pooled(key: Array) -> Node3D:
	var list = pool.get(key)
	return null if list == null or list.is_empty() else list.pop_back()


# A bumpy wall (args: of bumpy.gd wall). make_walls gives those that wait their meshes.
func rough_wall(n: MeshInstance3D, args: Array, m0: Material, m1: Material) -> void:
	n.set_meta("rough", args)
	_rough.append([n, m0, m1])


# warm: scene_warm.gd, while a scene loads: then in the background.
func make_walls(warm = null) -> void:
	var todo: Array = _rough.map(func(x): return x[0].get_meta("rough")).filter(func(args): return not _meshes.has(args))
	if warm != null:
		var build: int = view._build_gen
		await warm.many(todo, func(args): return Bumpy.wall.callv(args), _keep_wall)
		if build != view._build_gen:
			return
	else:
		var made := at_once(todo.map(func(args): return Bumpy.wall.bindv(args)))
		for i in todo.size():
			_keep_wall(todo[i], made[i])
	for x in _rough:
		x[0].mesh = _meshes[x[0].get_meta("rough")]
		x[0].set_surface_override_material(0, x[1])
		x[0].set_surface_override_material(1, x[2])
	_rough = []


func _keep_wall(args: Array, surfaces: Array) -> void:
	var mesh := ArrayMesh.new()
	for a in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_meshes[args] = mesh


# Runs jobs that touch nothing they share, on all threads. What each returned.
static func at_once(jobs: Array) -> Array:
	var out := []
	out.resize(jobs.size())
	if jobs.size() < 2:
		for i in jobs.size():
			out[i] = jobs[i].call()
		return out
	var id := WorkerThreadPool.add_group_task(func(i): out[i] = jobs[i].call(), jobs.size(), -1, true)
	WorkerThreadPool.wait_for_group_task_completion(id)
	return out


func empty_pool() -> void:
	_meshes = {}
	for list in pool.values():
		for n in list:
			view._drop_node(n)
	pool = {}


# The view's lists, in the order in which everything is built from nothing.
func gather(shapes: Array) -> void:
	var all := Unit.new()
	for s in shapes:
		for u in s["units"].values():
			_add(all, u)
	for u in lines:
		_add(all, u)
	for db in all.builds:
		if db.has("unit"):
			_add(all, db["unit"])
	begin(all)
	view._unit = null
	view._seg_hash_ok = false


static func _add(all: Unit, u: Unit) -> void:
	all.parts.append_array(u.parts)
	if not u.segs.is_empty():
		all.segs.append_array(u.segs)
		all.seg_door.append_array(u.seg_door)
		all.seg_y.append_array(u.seg_y)
		all.seg_box.append_array(u.seg_box)
		all.seg_height.append_array(u.seg_height)
		all.seg_room.append_array(u.seg_room)
	if not u.builds.is_empty():
		all.builds.append_array(u.builds)
		all.gaps.append_array(u.gaps)


# ---------------- Floors and ceilings ----------------

# Frees the floors and what else belongs to shapes that went. shapes: those that are there now.
func forget_gone(shapes: Array) -> void:
	var stay := {}
	for s in shapes:
		stay[s["id"]] = true
	for s in _shapes:
		if not stay.has(s["id"]):
			for n in s.get("floor_nodes", []):
				view._drop_node(n)
			if s.get("found") != null:
				view._drop_node(s["found"])
			if s.has("soft"):
				view.soft_fx.drop_floor(s["soft"])
	_shapes = shapes.duplicate()


# Does this shape have a marked square? (any_level: also above and below it)
func touched(s: Dictionary, any_level := false) -> bool:
	if marked.is_empty() or not view._shape_box(s).grow(CELL).intersects(marked_box):
		return false
	var bb: Rect2 = view._shape_box(s)
	var lv := level(s["y"])
	for c: Vector3i in marked:
		if (any_level or c.z == lv) and bb.intersects(Rect2(Vector2(c.x, c.y) * CELL, Vector2(CELL, CELL)), true):
			return true
	return false


# Rough floors or ceilings of a level, tile by tile. list: [[shape, look, how far it reaches
# past its outline, make(piece, frame) -> surfaces, show(surfaces) -> nodes, what else counts(frame)], ...].
# warm: scene_warm.gd, while a scene loads: then in the background.
func tiles(kind: String, y: float, list: Array, warm = null) -> void:
	var key := "%s%d" % [kind, level(y)]
	var have: Dictionary = _tiles.get(key, {})
	if list.is_empty() and have.is_empty():
		return
	var lv := level(y)
	var far := 0.0
	for x in list:
		far = maxf(far, x[2])
	var changed := {}
	for c: Vector3i in marked:
		if c.z == lv:
			var a := ((Vector2(c.x, c.y) * CELL - Vector2(far, far)) / TILE).floor()
			var b := ((Vector2(c.x + 1, c.y + 1) * CELL + Vector2(far, far)) / TILE).floor()
			for z in range(int(a.y), int(b.y) + 1):
				for x in range(int(a.x), int(b.x) + 1):
					changed[Vector2i(x, z)] = true
	var want := {}
	for x in list:
		var bb: Rect2 = view._shape_box(x[0]).grow(x[2])
		var a := Vector2i((bb.position / TILE).floor())
		var b := Vector2i((bb.end / TILE).floor())
		for j in range(a.y, b.y + 1):
			for i in range(a.x, b.x + 1):
				want.get_or_add(Vector2i(i, j), []).append(x)
	var out := {}
	var spots := []
	for at: Vector2i in want:
		var recs = have.get(at)
		if recs != null and not changed.has(at) and recs.all(func(q): return _tile_fits(q, want[at])):
			out[at] = recs
			have.erase(at)
			continue
		spots.append(at)
	var work := func(at): return _tile(at, want[at], have.get(at, []))
	var put := func(at, recs):
		if recs == null:  # nothing of it changed after all
			out[at] = have[at]
			have.erase(at)
			return
		out[at] = recs
		for q in recs:
			q["nodes"] = q["show"].call(q["nodes"])
	if warm != null:
		var build: int = view._build_gen
		await warm.many(spots, work, put)
		if build != view._build_gen:
			return
	else:
		var made := at_once(spots.map(func(at): return work.bind(at)))
		for i in spots.size():
			put.call(spots[i], made[i])
	for recs in have.values():
		for q in recs:
			for n in q["nodes"]:
				view._drop_node(n)
	if out.is_empty():
		_tiles.erase(key)
	else:
		_tiles[key] = out


# The parts of a tile (nodes = still the surfaces), or null if they are as in old.
static func _tile(at: Vector2i, list: Array, old: Array):
	var frame := Rect2(Vector2(at) * TILE, Vector2(TILE, TILE))
	var parts := []
	for x in list:
		var wide := frame.grow(float(x[2]) + 0.05)
		for piece in Regions.common([x[0]], [Regions.piece(Rooms.rect(wide.position, wide.end))]):
			parts.append([piece, x])
	var h := parts.map(func(q): return hash([q[0]["outer"], q[0]["holes"], q[1][1], q[1][5].call(frame)]))
	if not old.is_empty() and old[0]["all"] == h:
		return null
	return parts.map(func(q): return {"nodes": q[1][3].call(q[0], frame), "show": q[1][4], "pt": _point_in(q[0]), "look": q[1][1], "all": h})


static func _tile_fits(q: Dictionary, list: Array) -> bool:
	if list.size() == 1:
		return list[0][1] == q["look"]
	return list.any(func(x): return x[1] == q["look"] and Rooms.inside([x[0]], q["pt"]))


static func _point_in(piece: Dictionary) -> Vector2:
	var t := Regions.triangles([piece])
	var best := 0
	var most := -1.0
	for i in range(0, t.size() - 2, 3):
		var size := absf((t[i + 1] - t[i]).cross(t[i + 2] - t[i]))
		if size > most:
			most = size
			best = i
	return (t[best] + t[best + 1] + t[best + 2]) / 3.0 if t.size() >= 3 else piece["outer"][0]


# The meshes of the tile of a level's rough floor or ceiling that holds p.
func tile_nodes(kind: String, y: float, p: Vector2) -> Array:
	var out := []
	for q in (_tiles.get("%s%d" % [kind, level(y)], {}) as Dictionary).get(Vector2i((p / TILE).floor()), []):
		out.append_array(q["nodes"])
	return out


func tile_levels(kind: String) -> Array:
	return _tiles.keys().filter(func(k): return k.begins_with(kind)).map(func(k): return int(k.trim_prefix(kind)) / 100.0)


# ---------------- Roofs and stairs ----------------

func drop_roof(s: Dictionary) -> void:
	for n in s.get("roof", []):
		view._drop_node(n)
	s.erase("roof")


# list: [[shape, room], ...] of now. The roofs of shapes that went go.
func roofs_built(list: Array) -> void:
	var stay := {}
	for x in list:
		stay[x[0]["id"]] = true
	for s in _roofs:
		if not stay.has(s["id"]):
			drop_roof(s)
	_roofs = list.map(func(x): return x[0])


# Is this ramp still as it was built? (Its number in the list may be another one.)
func ramp_stands(i: int) -> bool:
	var h: int = _was["ramps"]["h"][i]
	var r: Dictionary = view.ramps[i]
	for x in _ramps:
		if x[0] == h and x[1] != null and not x[2]:
			if r["fill"] and x[1].get_meta("below") != view._ramp_below(r):
				return false
			x[2] = true
			x[1].set_meta("ramp", i)
			ramp_nodes[i] = x[1]
			if r["fill"]:
				view._filled_ramps[i] = x[1]
			return true
	return false


func ramps_built() -> void:
	for x in _ramps:
		if x[1] != null and not x[2]:
			view._drop_node(x[1])
	_ramps = []
	for i in view.ramps.size():
		_ramps.append([_was["ramps"]["h"][i], ramp_nodes.get(i), false])
	ramp_nodes = {}
	for i in view._filled_ramps.keys():
		if i >= view.ramps.size() or not view.ramps[i]["fill"]:
			view._filled_ramps.erase(i)


func drop_ramp(i: int) -> void:
	view._drop_node(_ramps[i][1])
	_ramps[i][1] = null


# Nothing of it stands any more (the nodes went with their levels).
func start_over() -> void:
	whole = false
	pool = {}
	_rough = []
	_meshes = {}
	marked = {}
	lines = []
	_line_hash = PackedInt64Array()
	_was = {}
	_merges = {}
	_at = {}
	for s in _shapes:
		for k in ["units", "floor_nodes", "found", "soft"]:
			s.erase(k)
	_shapes = []
	for s in _roofs:
		s.erase("roof")
	_roofs = []
	_ramps = []
	ramp_nodes = {}
	_tiles = {}
	_spare = {}
