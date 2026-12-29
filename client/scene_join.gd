extends RefCounted
# Joining scenes: works out the scene data (scene_view.gd to_data) and the triggers of the open
# scene with a whole other scene laid into it, turned and moved as one piece. Plain data in,
# plain data out: what is given in never changes. dm_join.gd holds the piece and shows the result.
#
# A piece turns by any angle around its pivot (a whole square in its middle). What lies on whole
# squares (effects, trigger zones, roof squares) takes the squares it comes nearest to.
# Creatures and laid items are Foundry's: the entry in the triggers' `joins` tells the rules bot
# (rules-bot/joins.js) which to copy, and undo takes the entry and with it the copies away:
#   {id, from: scene, x, z, t: turn, y: level, px, pz: pivot, names: {old: new}, g: [groups], l: group of what had none}

const Terrain := preload("res://terrain.gd")
const Textures := preload("res://textures.gd")
const Ground := preload("res://ground.gd")
const Rooms := preload("res://rooms.gd")
const Areas := preload("res://areas.gd")
const Stickers := preload("res://stickers.gd")
const Footing := preload("res://footing.gd")
const SceneView := preload("res://scene_view.gd")
const WALL_HEIGHT := 2.0       # scene_view.gd WALL_HEIGHT: what one-square walls of old scenes are high
const RIM := 3.0               # squares around the piece in which its ground runs over into the ground there
const SAME := 0.01


# ---------------- The piece ----------------

# Reads a saved scene as a piece: {scene, logic, creatures, name, pivot, box (all that is built),
# land (box of the ground that comes along), ground: is there ground worth bringing}.
static func piece(from: String, scene: Dictionary, logic: Dictionary, creatures: Array) -> Dictionary:
	var s := Ground.modern(scene).duplicate(true)
	for k in ["rooms", "lines", "props", "lights", "sounds", "ramps", "effects", "doors", "windows", "pieces", "grounds", "soft", "roofs", "stickers", "textures", "propLights", "water"]:
		if not s.get(k) is Array:
			s[k] = []
	s["lines"].append_array(_walls_as_lines(s.get("walls", [])))
	var pts: Array = []
	for r in s["rooms"]:
		pts.append_array(r["p"])
	for l in s["lines"] + s["ramps"]:
		pts.append_array([l["a"], l["b"]])
	for g in s["grounds"]:
		pts.append_array(g["p"])
	for o in s["props"]:
		pts.append([o[1], o[2]])
	for o in s["effects"] + s["roofs"]:
		pts.append([o[0], o[1]])
	for o in s["lights"] + s["sounds"] + creatures:
		pts.append([o["x"], o["z"]])
	for o in s["stickers"]:
		if int(o.get("u", 0)) == 0:
			pts.append([o["p"][0], o["p"][2]])
	for t in logic.get("triggers", []) + logic.get("ground", []):
		pts.append_array(t["cells"])
	for c in logic.get("checkpoints", []):
		pts.append([c["x"], c["z"]])
	var hills := Terrain.new()
	var has_hills: bool = s.get("terrain") is Dictionary and hills.load_dict(s["terrain"]) and (hills.top != 0.0 or hills.bottom != 0.0)
	var box := Rect2(_v(pts[0]), Vector2.ZERO) if not pts.is_empty() else Rect2()
	for q in pts:
		box = box.expand(_v(q))
	var land := box
	if has_hills:
		var hb := _hilly(hills)
		land = land.merge(hb) if not pts.is_empty() else hb
	return {"name": from, "outline": outline(s), "scene": s, "logic": logic, "creatures": creatures, "pivot": land.get_center().round() if pts.is_empty() else box.get_center().round(),
			"box": box, "land": land.grow(RIM), "hills": hills if has_hills else null, "empty": pts.is_empty() and not has_hills,
			"ground": has_hills or str(s.get("sky", {}).get("k", "dark")) != "dark" or s["grounds"].any(func(g): return int(g.get("u", 0)) == 1)}


static func _v(q) -> Vector2:
	return Vector2(float(q[0]), float(q[1]))


# The box of all samples that aren't flat at 0.
static func _hilly(t: Terrain) -> Rect2:
	var lo := Vector2i(t.w, t.h)
	var hi := Vector2i(-1, -1)
	for j in t.h:
		var row := t.heights.slice(j * t.w, (j + 1) * t.w)
		if row.count(0.0) == row.size():
			continue
		var a := 0
		while row[a] == 0.0:
			a += 1
		var b := row.size() - 1
		while row[b] == 0.0:
			b -= 1
		lo = lo.min(Vector2i(a, j))
		hi = hi.max(Vector2i(b, j))
	return Rect2(t.origin + Vector2(lo) * t.cell, Vector2(hi - lo) * t.cell)


# One-square walls of old scenes as straight walls, which can stand at any angle.
static func _walls_as_lines(walls: Array) -> Array:
	var rows := {}  # axis, texture, the line they are on -> places along it
	for w in walls:
		var along_x := str(w[2]) == "x"
		rows.get_or_add([str(w[2]), int(w[3]) if w.size() > 3 else -1, float(w[1] if along_x else w[0])], []).append(float(w[0] if along_x else w[1]))
	var out: Array = []
	for k in rows:
		var list: Array = rows[k]
		list.sort()
		var from: float = list[0]
		for i in list.size():
			if i + 1 < list.size() and list[i + 1] - list[i] < 1.01:
				continue
			var a := from - 0.5
			var b: float = list[i] + 0.5
			out.append({"a": [a, k[2]] if k[0] == "x" else [k[2], a], "b": [b, k[2]] if k[0] == "x" else [k[2], b], "h": WALL_HEIGHT, "w": k[1], "bump": [0.0, 1.0], "g": 0, "y": 0.0})
			if i + 1 < list.size():
				from = list[i + 1]
	return out


# ---------------- Joining ----------------

# The open scene {scene, logic} with the piece in it. at = where its pivot goes, turn in radians (as Vector2.rotated),
# y = the level, ground = its hills, paths and land too, between = keep the walls where rooms touch,
# id = the join's own, taken = names of the creatures there.
static func joined(open: Dictionary, p: Dictionary, at: Vector2, turn: float, y: float, ground: bool, between: bool, id: String, taken: Array) -> Dictionary:
	var src: Dictionary = p["scene"]
	var out: Dictionary = open["scene"].duplicate(true)
	for k in ["grounds", "soft", "windows", "stickers", "propLights", "water"]:
		if not out.has(k):
			out[k] = []
	var pivot: Vector2 = p["pivot"]
	var spin := spin_of(p, at, turn)
	var level := absf(y) > SAME
	ground = ground and not level  # only the lowest storey has land
	var fine := func(q, step := 0.01) -> Array:
		var v: Vector2 = spin * _v(q)
		return [snappedf(v.x, step), snappedf(v.y, step)]
	var fine3 := func(q) -> Array: return fine.call(q, 0.001)
	var up := func(v) -> float: return snappedf(float(v) + y, 0.01) if v != null else y
	var left_out := 0

	# Textures: those there already are used.
	var tex := {}
	var have := {}
	for i in out["textures"].size():
		have[Textures.spec_key(Textures.clean_spec(out["textures"][i]))] = i
	for i in src["textures"].size():
		var key := Textures.spec_key(Textures.clean_spec(src["textures"][i]))
		if not have.has(key):
			have[key] = out["textures"].size()
			out["textures"].append(src["textures"][i])
		tex[i] = have[key]
	var pal := func(v) -> int: return tex.get(int(v), -1) if v != null and int(v) >= 0 else (int(v) if v != null else -1)
	var paint := func(o: Dictionary, keys: Array) -> Dictionary:
		for k in keys:
			if o.has(k):
				o[k] = pal.call(o[k])
		return o

	# Groups: its own stay apart; everything together is the piece (dm_builder.gd).
	var last := highest_group(out, open["logic"])
	var groups := {}
	for g in [0] + _groups_of(src, p["logic"]):
		last += 1
		groups[g] = last
	var grp := func(v) -> int: return groups[int(v) if v != null else 0]

	var names := _names(out, open["logic"], p, taken)
	var called := func(n: String) -> String: return names["beings"].get(n.to_lower(), n)

	var quarter := turn / (PI / 2.0)
	var wider := _touching(src["rooms"]) if absf(quarter - roundf(quarter)) > 0.0001 else {}
	for ri in src["rooms"].size():
		var r: Dictionary = src["rooms"][ri]
		var n: Dictionary = paint.call(r.duplicate(true), ["f", "w", "r", "kf", "kb"])
		n["p"] = (_wider(n["p"]) if wider.has(ri) else n["p"]).map(fine)
		if not n.has("sd"):
			n["sd"] = [r["p"][0][0], r["p"][0][1]]  # its bumps stay as they are
		if not (r.get("b") is Array and float(r["b"][0]) > 0.0):
			n.erase("sd")
		n["y"] = up.call(r.get("y"))
		n["g"] = grp.call(r.get("g"))
		out["rooms"].append(n)
	for l in src["lines"]:
		var n: Dictionary = paint.call(l.duplicate(true), ["w", "kf", "kb"])
		n["a"] = fine.call(l["a"])
		n["b"] = fine.call(l["b"])
		n["y"] = up.call(l.get("y"))
		n["g"] = grp.call(l.get("g"))
		out["lines"].append(n)
	if between:
		for w in walls_between(open["scene"], p, spin, y):
			var r: Dictionary = w[3]
			var n := {"a": [snappedf(w[0].x, 0.01), snappedf(w[0].y, 0.01)], "b": [snappedf(w[1].x, 0.01), snappedf(w[1].y, 0.01)], "h": maxf(float(r.get("h", WALL_HEIGHT)), w[4]),
					"w": pal.call(r.get("w")), "bump": r.get("b", [0.0, 1.0]).duplicate(), "g": groups[0], "y": snappedf(w[2], 0.01)}
			for k in ["kf", "kb"]:
				if r.has(k):
					n[k] = pal.call(r[k])
			if r.has("st"):
				n["st"] = r["st"]
			out["lines"].append(n)
	for r in src["ramps"]:
		var n: Dictionary = paint.call(r.duplicate(true), ["s"])
		n["a"] = fine.call(r["a"])
		n["b"] = fine.call(r["b"])
		n["y0"] = up.call(r.get("y0"))
		n["y1"] = up.call(r.get("y1"))
		n["g"] = grp.call(r.get("g"))
		out["ramps"].append(n)
	for v in src["pieces"]:
		var n: Dictionary = v.duplicate(true)
		n["a"] = fine.call(v["a"])
		n["b"] = fine.call(v["b"])
		n["y"] = up.call(v.get("y"))
		for k in ["f", "k"]:
			if n.has(k):
				n[k] = n[k].map(pal)
		out["pieces"].append(n)
	for d in src["doors"]:
		var q: Array = fine.call(d)
		if d.size() > 2 or level:
			var nm := str(d[4]) if d.size() > 4 else ""
			q.append_array([int(d[2]) if d.size() > 2 else 0, int(d[3]) if d.size() > 3 else 0, names["doors"].get(nm.to_lower(), nm), up.call(d[5] if d.size() > 5 else 0.0)])
			if d.size() > 6:
				q.append(d[6])
		out["doors"].append(q)
	for w in src["windows"]:
		out["windows"].append(fine.call(w) + [up.call(w[2]), w[3]])

	# The land: what the world is made of there, its paths, its hills.
	if ground:
		var land: Rect2 = p["land"]
		var ring := [land.position, Vector2(land.end.x, land.position.y), land.end, Vector2(land.position.x, land.end.y)].map(func(q): return fine3.call([q.x, q.y]))
		var is_num := func(v) -> bool: return v is float or v is int
		var base = src["textures"][int(src["base"])] if is_num.call(src.get("base")) and int(src["base"]) >= 0 else ({} if src.has("base") else null)
		var base_there = open["scene"]["textures"][int(open["scene"]["base"])] if is_num.call(open["scene"].get("base")) and int(open["scene"]["base"]) >= 0 else ({} if open["scene"].has("base") else null)
		var spec := func(v) -> String: return "grass" if v == null else ("" if v.is_empty() else Textures.spec_key(Textures.clean_spec(v)))
		var under := Areas.bbox(PackedVector2Array(ring.map(_v)))
		if spec.call(base) != spec.call(base_there) or out["grounds"].any(func(g): return int(g.get("u", 0)) == 1 and Areas.bbox(PackedVector2Array(g["p"].map(_v))).intersects(under)):
			var i := -1
			if base == null:
				base = {"t": "grass", "s": 1.0, "r": 0, "c": "ffffff"}
			if not base.is_empty():
				var key: String = Textures.spec_key(Textures.clean_spec(base))
				if not have.has(key):
					have[key] = out["textures"].size()
					out["textures"].append(base)
				i = have[key]
			out["grounds"].append({"p": ring, "f": i, "y": 0.0, "u": 1})
	for g in src["grounds"]:
		if int(g.get("u", 0)) == 1 and not ground and absf(float(g.get("y", 0.0))) < SAME:
			continue
		var n: Dictionary = paint.call(g.duplicate(true), ["f"])
		n["p"] = g["p"].map(fine3)
		if g.has("h"):
			n["h"] = g["h"].map(func(h): return h.map(fine3))
		n["y"] = up.call(g.get("y"))
		out["grounds"].append(n)
	for z in src["soft"]:
		var n: Dictionary = z.duplicate(true)
		n["p"] = z["p"].map(fine3)
		if z.has("h"):
			n["h"] = z["h"].map(func(h): return h.map(fine3))
		n["y"] = up.call(z.get("y"))
		out["soft"].append(n)
	for w in src["water"] if ground else []:
		var n: Dictionary = w.duplicate(true)
		n["p"] = w["p"].map(fine)
		if w.has("h"):
			n["h"] = w["h"].map(func(h): return h.map(fine))
		out["water"].append(n)
	var there := Terrain.new()
	var hilly: bool = out.get("terrain") is Dictionary and there.load_dict(out["terrain"])
	if ground and (p["hills"] != null or hilly):
		_lay_hills(there, hilly, p, spin)
		var t := there.to_data()
		if t.is_empty():
			out.erase("terrain")
		else:
			out["terrain"] = t

	var next := 0
	for o in out["props"]:
		if o.size() > 14:
			next = maxi(next, maxi(int(o[14]), int(o[15])))
	for o in src["props"]:
		out["props"].append(_object(o, p, fine, up, turn, level, ground or p["hills"] != null or hilly, {"tex": pal, "g": grp, "next": next, "called": called}))
	for s in src["stickers"]:
		var n: Dictionary = s.duplicate(true)
		n["g"] = grp.call(s.get("g"))
		if str(s.get("name", "")) != "":
			n["name"] = names["stickers"].get(str(s["name"]).to_lower(), s["name"])
		if int(s.get("u", 0)) > 0:
			n["u"] = int(s["u"]) + next  # it lies in the space of its object
		else:
			var at2: Array = fine3.call([s["p"][0], s["p"][2]])
			var basis := Basis(Vector3.UP, -turn)
			var normal := Vector3(s["n"][0], s["n"][1], s["n"][2]).normalized()
			var now := (basis * normal).normalized()
			n["p"] = [at2[0], snappedf(float(s["p"][1]) + y, 0.001), at2[1]]
			n["n"] = [snappedf(now.x, 0.0001), snappedf(now.y, 0.0001), snappedf(now.z, 0.0001)]
			n["r"] = snappedf(Stickers._turn_to(now, basis * Stickers.axes(normal, float(s.get("r", 0.0)))[0], float(s.get("r", 0.0))), 0.0001)
		out["stickers"].append(n)
	for k in ["lights", "sounds"]:
		for l in src[k]:
			var n: Dictionary = l.duplicate(true)
			var q: Array = fine.call([l["x"], l["z"]])
			n["x"] = q[0]
			n["z"] = q[1]
			n["y"] = up.call(l.get("y"))
			n["g"] = grp.call(l.get("g"))
			if str(l.get("on", "")) != "":
				n["on"] = called.call(str(l["on"]))
			out[k].append(n)

	# Whole squares.
	var taken_squares := {}
	for e in out["effects"]:
		taken_squares["%d,%d,%s,%s" % [e[0], e[1], e[2], e[5] if e.size() > 5 else 0.0]] = true
	for e in src["effects"]:
		var c := square(spin * _v(e))
		var high: float = up.call(e[5]) if e.size() > 5 else 0.0  # (in a carved cave)
		var key := "%d,%d,%s,%s" % [c.x, c.y, e[2], high]
		if level and high == 0.0 or taken_squares.has(key):
			left_out += 1
			continue
		taken_squares[key] = true
		out["effects"].append([c.x, c.y, e[2], snappedf(wrapf(float(e[3]) - turn, -PI, PI), 0.00001), grp.call(e[4] if e.size() > 4 else 0)] + ([high] if high > 0.0 else []))
	var roofs := {}
	for f in src["roofs"]:
		roofs[Vector2i(roundi(f[0]), roundi(f[1]))] = int(f[2]) if f.size() > 2 else -1
	if level:
		left_out += roofs.size()
	else:
		var over := turned_squares(roofs, spin)
		out["roofs"] = out["roofs"].filter(func(f): return not over.has(Vector2i(roundi(f[0]), roundi(f[1]))))
		for c in over:
			var i: int = pal.call(over[c])
			out["roofs"].append([c.x, c.y] if i < 0 else [c.x, c.y, i])

	# Objects that give another light than usual: the open scene's own settings go first.
	var kinds := {}
	for o in open["scene"]["props"]:
		kinds[o[0]] = true
	for v in out["propLights"]:
		kinds[v[0]] = true
	out["propLights"].append_array(src["propLights"].filter(func(v): return not kinds.has(v[0])))
	if not out.has("spawn") and src.get("spawn") is Array:
		out["spawn"] = fine.call(src["spawn"]) + [up.call(src["spawn"][2] if src["spawn"].size() > 2 else 0.0)]
	for k in ["grounds", "soft", "windows", "stickers", "propLights", "water"]:
		if out[k].is_empty():
			out.erase(k)

	var logic := _logic(open["logic"], p, spin, y, names, id, grp)
	logic["joins"].append({"id": id, "from": p["name"], "x": snappedf(at.x, 0.01), "z": snappedf(at.y, 0.01), "t": snappedf(turn, 0.00001), "y": snappedf(y, 0.01),
			"px": pivot.x, "pz": pivot.y, "names": names["beings"], "g": groups.values(), "l": groups[0]})
	return {"scene": out, "logic": logic, "left_out": left_out}


static func spin_of(p: Dictionary, at: Vector2, turn: float) -> Transform2D:
	return Transform2D(turn, at) * Transform2D(0.0, -(p["pivot"] as Vector2))


static func square(q: Vector2) -> Vector2i:
	return Vector2i(floori(q.x + 0.501), floori(q.y + 0.501))


# Squares {Vector2i: anything} where they come to lie. Turned at an angle, every square whose
# middle is on one of them counts, so there are no gaps.
static func turned_squares(cells: Dictionary, spin: Transform2D) -> Dictionary:
	var out := {}
	if cells.is_empty():
		return out
	var quarter := spin.get_rotation() / (PI / 2.0)
	if absf(quarter - roundf(quarter)) < 0.0001:
		for c in cells:
			out[square(spin * Vector2(c))] = cells[c]
		return out
	var box := Rect2(spin * Vector2(cells.keys()[0]), Vector2.ZERO)
	for c in cells:
		box = box.expand(spin * Vector2(c))
	box = box.grow(1.0)
	var back := spin.affine_inverse()
	for x in range(floori(box.position.x), ceili(box.end.x) + 1):
		for z in range(floori(box.position.y), ceili(box.end.y) + 1):
			var from := square(back * Vector2(x, z))
			if cells.has(from):
				out[Vector2i(x, z)] = cells[from]
	return out


# Rooms whose sides touch are one room. Turned at an angle their corners are rounded to a
# centimetre, which leaves gaps as thin as a hair, with walls in them: such rooms get a
# centimetre wider all around, so that they overlap instead.
static func _touching(rooms: Array) -> Dictionary:
	var out := {}
	var pts := rooms.map(func(r): return PackedVector2Array(r["p"].map(_v)))
	var boxes := pts.map(func(p): return Areas.bbox(p).grow(0.02))
	for i in rooms.size():
		for k in i:
			if absf(float(rooms[i].get("y", 0.0)) - float(rooms[k].get("y", 0.0))) > SAME or int(rooms[i].get("cut", 0)) + int(rooms[k].get("cut", 0)) > 0 \
					or not (boxes[i] as Rect2).intersects(boxes[k]) or (out.has(i) and out.has(k)):
				continue
			if Geometry2D.offset_polygon(pts[i], 0.02).any(func(g): return not Geometry2D.intersect_polygons(g, pts[k]).is_empty()):
				out[i] = true
				out[k] = true
	return out


static func _wider(p: Array) -> Array:
	var pts := PackedVector2Array(p.map(_v))
	var side := -1.0 if Geometry2D.is_polygon_clockwise(pts) else 1.0
	var out: Array = []
	for i in pts.size():
		var a := (pts[i] - pts[i - 1]).normalized().orthogonal() * side
		var b := (pts[(i + 1) % pts.size()] - pts[i]).normalized().orthogonal() * side
		var by := (a + b) / maxf(1.0 + a.dot(b), 0.3) * 0.01
		out.append([pts[i].x + by.x, pts[i].y + by.y])
	return out


# ---------------- Groups ----------------

static func highest_group(scene: Dictionary, logic: Dictionary) -> int:
	return _groups_of(scene, logic).reduce(func(a, b): return maxi(a, b), 0)


static func _groups_of(scene: Dictionary, logic: Dictionary) -> Array:
	var out := {}
	for k in ["rooms", "lines", "ramps", "lights", "sounds", "stickers"]:
		for o in scene.get(k, []):
			out[int(o.get("g", 0))] = true
	for o in scene.get("props", []):
		out[int(o[6]) if o.size() > 6 else 0] = true
	for e in scene.get("effects", []):
		out[int(e[4]) if e.size() > 4 else 0] = true
	for k in ["triggers", "checkpoints", "ground"]:
		for o in logic.get(k, []):
			out[int(o.get("g", 0))] = true
	for j in logic.get("joins", []):
		for g in j["g"]:
			out[int(g)] = true  # (never used again while the piece is known)
	out.erase(0)
	return out.keys()


# ---------------- Objects ----------------

const PROP_REST := [0.0, 1.0, -1, 0, -1, -1.0, "", -1, 0.0, 0.0, 0.0, 0, 0, "", 1.0, 0, 0.0, 0.0, 0]  # entries 3 and on, when missing

static func _object(o: Array, p: Dictionary, fine: Callable, up: Callable, turn: float, level: bool, uneven: bool, of: Dictionary) -> Array:
	var n := o.duplicate()
	while n.size() < 9:
		n.append(PROP_REST[n.size() - 3])
	var q: Array = fine.call([o[1], o[2]])
	n[1] = q[0]
	n[2] = q[1]
	n[3] = snappedf(wrapf(float(n[3]) - turn, -PI, PI), 0.00001)
	n[5] = of["tex"].call(n[5])
	n[6] = of["g"].call(n[6])
	if float(n[8]) != -1.0:
		# On hills it is put on the ground as it is now: the samples lie elsewhere, or there are other hills.
		var stood: bool = uneven and not level and Footing.stands(str(o[0]), str(o[16]) if o.size() > 16 else "") and (o.size() < 22 or int(o[21]) == 0) \
				and (o.size() < 16 or int(o[15]) == 0) and absf(float(o[8]) + (float(o[11]) if o.size() > 11 else 0.0) - (p["hills"].height_at(o[1], o[2]) if p["hills"] != null else 0.0)) < 0.25 \
				and not _indoors(p, _v([o[1], o[2]]))
		n[8] = SceneView.saved_level(up.call(n[8]))
		if stood:
			while n.size() < 21:
				n.append(PROP_REST[n.size() - 3])
			if n.size() < 22:
				n.append(0)
			n[11] = 0.0
			n[12] = 0.0
			n[13] = 0.0
			n[21] = Footing.NOT_YET
	elif level:
		n[8] = SceneView.saved_level(up.call(0.0))
	if n.size() > 9 and str(n[9]) != "":
		n[9] = of["called"].call(str(n[9]))
	if n.size() > 15:
		for k in [14, 15]:
			if int(n[k]) > 0:
				n[k] = int(n[k]) + int(of["next"])
	return n


static func _indoors(p: Dictionary, q: Vector2) -> bool:
	if not p.has("floors"):
		p["floors"] = Rooms.merge(p["scene"]["rooms"].filter(func(r): return absf(float(r.get("y", 0.0))) < SAME).map(func(r):
			return {"pts": PackedVector2Array(r["p"].map(_v)), "cut": int(r.get("cut", 0)) == 1}))
	return Rooms.inside(p["floors"], q)


# ---------------- Ground ----------------

# The piece's hills take the place of the ground there; around it one runs over into the other.
static func _lay_hills(t: Terrain, has: bool, p: Dictionary, spin: Transform2D) -> void:
	var land: Rect2 = p["land"]
	var box := spin * land
	var hills: Terrain = p["hills"]
	if not has:
		t.setup(box.grow(2.0), hills.cell)
	t.cover(box.grow(t.cell * 2.0))
	var s := t._samples(box)
	var back := spin.affine_inverse()
	var step := back.basis_xform(Vector2(t.cell, 0.0))
	for j in range(s.position.y, s.end.y):
		var q := back * (t.origin + Vector2(s.position.x, j) * t.cell)
		for k in range(j * t.w + s.position.x, j * t.w + s.end.x):
			var deep := minf(minf(q.x - land.position.x, land.end.x - q.x), minf(q.y - land.position.y, land.end.y - q.y))
			if deep > 0.0:
				var h := hills.height_at(q.x, q.y) if hills != null else 0.0
				t.heights[k] = h if deep >= RIM else lerpf(t.heights[k], h, smoothstep(0.0, RIM, deep))
			q += step
	t._changed(s)


# ---------------- Names and triggers ----------------

# New names for what is called like something in the open scene, by its old name (lower case).
static func _names(scene: Dictionary, logic: Dictionary, p: Dictionary, taken: Array) -> Dictionary:
	var src: Dictionary = p["scene"]
	var of := func(list: Array, i: int) -> Array: return list.filter(func(o): return o.size() > i and str(o[i]) != "").map(func(o): return str(o[i]))
	var by := func(list: Array) -> Array: return list.map(func(o): return str(o.get("name", ""))).filter(func(n): return n != "")
	return {
		"beings": _renamed(of.call(src["props"], 9) + by.call(p["creatures"]), of.call(scene["props"], 9) + taken),
		"doors": _renamed(of.call(src["doors"], 4), of.call(scene["doors"], 4)),
		"stickers": _renamed(by.call(src["stickers"]), by.call(scene.get("stickers", []))),
		"checkpoints": _renamed(by.call(p["logic"].get("checkpoints", [])), by.call(logic.get("checkpoints", []))),
	}


static func _renamed(mine: Array, theirs: Array) -> Dictionary:
	var used := {}
	for n in theirs + mine:
		used[str(n).to_lower()] = true
	var there := {}
	for n in theirs:
		there[str(n).to_lower()] = true
	var out := {}
	for n in mine:
		var low := str(n).to_lower()
		if not there.has(low) or out.has(low):
			continue
		var base := str(n)
		var k := 2
		var parts := base.rsplit(" ", true, 1)
		if parts.size() == 2 and parts[1].is_valid_int():
			base = parts[0]
			k = int(parts[1]) + 1
		while used.has(("%s %d" % [base, k]).to_lower()):
			k += 1
		out[low] = "%s %d" % [base, k]
		used[out[low].to_lower()] = true
	return out


static func _logic(open: Dictionary, p: Dictionary, spin: Transform2D, y: float, names: Dictionary, id: String, grp: Callable) -> Dictionary:
	var out := {"triggers": open.get("triggers", []).duplicate(true), "checkpoints": open.get("checkpoints", []).duplicate(true), "joins": open.get("joins", []).duplicate(true), "ground": open.get("ground", []).duplicate(true)}
	var i := 0
	for t in p["logic"].get("triggers", []):
		i += 1
		var cells := {}
		for c in t["cells"]:
			cells[Vector2i(roundi(c[0]), roundi(c[1]))] = [float(c[2]) + y] if c.size() > 2 else []  # (its height in a carved cave)
		var turned := turned_squares(cells, spin)
		out["triggers"].append({"id": "%s_%d" % [id, i], "name": t["name"], "cells": turned.keys().map(func(c): return [c.x, c.y] + turned[c]),
				"script": rewritten(str(t["script"]), names, spin, y), "g": grp.call(t.get("g"))})
	for a in p["logic"].get("ground", []):  # (its heights are worked out anew, dm_hard_ground.gd)
		i += 1
		var cells := {}
		for c in a["cells"]:
			cells[Vector2i(roundi(c[0]), roundi(c[1]))] = [float(c[2]) + y] if c.size() > 2 else []
		var turned := turned_squares(cells, spin)
		out["ground"].append(a.merged({"id": "%s_%d" % [id, i], "cells": turned.keys().map(func(c): return [c.x, c.y] + turned[c]), "y": float(a.get("y", 0.0)) + y, "g": grp.call(a.get("g"))}, true))
	for c in p["logic"].get("checkpoints", []):
		var q := square(spin * Vector2(c["x"], c["z"]))
		out["checkpoints"].append({"name": names["checkpoints"].get(str(c["name"]).to_lower(), c["name"]), "x": q.x, "z": q.y, "y": float(c.get("y", 0.0)) + y, "g": grp.call(c.get("g"))})
	return out


# A trigger script (rules-bot/triggers.js) that means the same things and places as before:
# renamed ones by their new names, coordinates turned and moved, heights raised.
static func rewritten(script: String, names: Dictionary, spin: Transform2D, y: float) -> String:
	var lines := script.replace("\r\n", "\n").split("\n")
	for i in lines.size():
		lines[i] = _line(lines[i], names, spin, y)
	return "\n".join(lines)


static func _line(line: String, names: Dictionary, spin: Transform2D, y: float) -> String:
	var re := RegEx.create_from_string("\"([^\"]*)\"|([^\\s]+)")
	var words: Array = []  # [text, quoted, start, end]
	var code := RegEx.create_from_string("^((?:[^\"#]|\"[^\"]*\")*)#").search(line)
	for m in re.search_all(line if code == null else code.get_string(1)):
		var quoted := m.get_string().begins_with("\"") and m.get_string().length() > 1
		words.append([m.get_string(1) if quoted else m.get_string(2), quoted, m.get_start(), m.get_end()])
	if words.size() < 2:
		return line
	var low := func(i: int) -> String: return str(words[i][0]).to_lower() if i < words.size() and not words[i][1] else ""
	var swap: Array = []  # [start, end, new text]
	var is_num := func(i: int) -> bool: return i < words.size() and not words[i][1] and str(words[i][0]).is_valid_float()
	var pair := func(i: int) -> void:  # the words i and i + 1 are a place
		if is_num.call(i) and is_num.call(i + 1):
			swap.append([words[i][2], words[i + 1][3], _place(Vector2(float(words[i][0]), float(words[i + 1][0])), spin)])
	var rename := func(i: int, to: int, map: Dictionary) -> bool:  # the words i to `to` are a name
		var n := " ".join(PackedStringArray(words.slice(i, to + 1).map(func(w): return str(w[0])))).to_lower()
		if not map.has(n):
			return false
		swap.append([words[i][2], words[to][3], "\"%s\"" % map[n]])
		return true
	var op: String = low.call(0)
	match op:
		"open", "close", "toggle", "lock", "unlock":
			rename.call(1, words.size() - 1, names["doors"])
		"show", "hide":
			rename.call(1, words.size() - 1, names["stickers"])
		"teleport":
			rename.call(1, words.size() - 1, names["checkpoints"])
		"when", "if", "move", "patrol", "wander", "halt", "flee", "follow", "act", "turns":
			var group := false  # (names of groups stay: IN "Rats" OR "Bats", GROUP "Rats")
			for i in range(1, words.size()):
				if not words[i][1]:
					group = low.call(i) in ["in", "group"] or (group and low.call(i) == "or")
				if group:
					continue
				if op == "if" and low.call(i - 1) in ["open", "locked"]:
					rename.call(i, i, names["doors"])
				elif words[i][1] or low.call(i - 1) == "named":
					if not rename.call(i, i, names["beings"]) and low.call(i - 1) == "of":
						rename.call(i, i, names["checkpoints"])
	match op:
		"effect", "spawn", "place":
			var at := false
			var high := false
			for i in range(2, words.size()):
				if low.call(i) == "at":
					pair.call(i + 1)
					at = true
				elif low.call(i) == "level" and is_num.call(i + 1):
					high = true
					if y != 0.0:
						swap.append([words[i + 1][2], words[i + 1][3], _num(float(words[i + 1][0]) + y)])
			if at and not high and y != 0.0 and op != "effect":
				swap.append([words[-1][3], words[-1][3], " LEVEL " + _num(y)])
		"shoot":
			if low.call(2) == "from":
				pair.call(3)
		"move":
			if low.call(2) == "to":
				pair.call(3)
		"wander":
			for i in range(2, words.size()):
				if low.call(i) == "of":
					pair.call(i + 1)
		"patrol":
			var nums: Array = []
			var end := 0
			for i in range(2, words.size()):
				var parts := str(words[i][0]).replace(",", " ").split(" ", false)
				if words[i][1] or Array(parts).any(func(x): return not x.is_valid_float()):
					break
				for x in parts:
					nums.append(float(x))
				end = i
			if nums.size() >= 2 and nums.size() % 2 == 0:
				swap.append([words[2][2], words[end][3], ", ".join(range(0, nums.size(), 2).map(func(k): return _place(Vector2(nums[k], nums[k + 1]), spin)))])
	swap.sort_custom(func(a, b): return a[0] > b[0])
	for s in swap:
		line = line.substr(0, s[0]) + s[2] + line.substr(s[1])
	return line


static func _place(q: Vector2, spin: Transform2D) -> String:
	var v := spin * q
	return _num(v.x) + " " + _num(v.y)


static func _num(v: float) -> String:
	v = snappedf(v, 0.01)
	return str(int(v)) if v == roundf(v) else String.num(v, 2)


# ---------------- Edges and corners ----------------

# The outer lines of what is built, to snap to: {edges: [[a, b, y, room or null]], corners: {height: points}}.
static func outline(scene: Dictionary) -> Dictionary:
	var edges: Array = []
	var ys := {}
	for r in scene.get("rooms", []):
		ys.get_or_add(snappedf(float(r.get("y", 0.0)), 0.01), []).append(r)
	for y in ys:
		var list: Array = ys[y]
		for s in Rooms.merge(list.map(func(r): return {"pts": PackedVector2Array(r["p"].map(_v)), "cut": int(r.get("cut", 0)) == 1})):
			for ring in [s["outer"]] + s["holes"]:
				for i in ring.size():
					edges.append([ring[i], ring[(i + 1) % ring.size()], y, list[s["room"]]])
	for l in scene.get("lines", []):
		edges.append([_v(l["a"]), _v(l["b"]), snappedf(float(l.get("y", 0.0)), 0.01), null])
	var corners := {}
	for e in edges:
		for q in [e[0], e[1]]:
			corners.get_or_add(e[2], {})[q] = true
	return {"edges": edges, "corners": corners}


# Edges by direction, so that those next to each other are found without looking at all:
# whole degrees (0 to 179) -> {at: how far from the origin, sorted, e: [[a, b, y, room], ...] in that order}.
static func by_direction(edges: Array) -> Dictionary:
	var out := {}
	for e in edges:
		var d: Vector2 = e[1] - e[0]
		if d.length() > 0.2:
			out.get_or_add(posmod(roundi(rad_to_deg(d.angle())), 180), []).append(e)
	for k in out:
		var n := _normal(k)
		var list: Array = out[k].map(func(e): return [n.dot((e[0] + e[1]) / 2.0), e])
		list.sort_custom(func(a, b): return a[0] < b[0])
		out[k] = {"at": PackedFloat64Array(list.map(func(x): return x[0])), "e": list.map(func(x): return x[1])}
	return out


static func _normal(degrees: int) -> Vector2:
	return Vector2.from_angle(deg_to_rad(degrees)).orthogonal()


# Edges of `there` (by_direction) that run along a-b no further away than reach: [[shift to get
# onto it, from, to (along a-b), its entry], ...].
static func alongside(there: Dictionary, a: Vector2, b: Vector2, y: float, reach: float) -> Array:
	var out: Array = []
	var long := a.distance_to(b)
	if long < 0.2:
		return out
	var d := (b - a) / long
	var deg := roundi(rad_to_deg(d.angle()))
	for k in [posmod(deg - 1, 180), posmod(deg, 180), posmod(deg + 1, 180)]:
		if not there.has(k):
			continue
		var list: Dictionary = there[k]
		var wide := reach + long * 0.02 + 0.1  # (the direction is only known to a degree)
		var mid := _normal(k).dot((a + b) / 2.0)
		var at: PackedFloat64Array = list["at"]
		var i := at.bsearch(mid - wide - 0.5)
		while i < at.size() and at[i] <= mid + wide + 0.5:
			var e: Array = list["e"][i]
			i += 1
			if absf(float(e[2]) - y) > 0.05 or absf(d.cross((e[1] - e[0]).normalized())) > 0.006:
				continue
			var n := d.orthogonal()
			var off := n.dot((e[0] + e[1]) / 2.0 - a)
			if absf(off) > reach:
				continue
			var p := d.dot(e[0] - a)
			var q := d.dot(e[1] - a)
			var from := maxf(minf(p, q), 0.0)
			var to := minf(maxf(p, q), long)
			if to - from > 0.1:
				out.append([n * off, from, to, e])
	return out


# Where a room of the piece touches a room that is there, both become one and the wall between them
# would go, with its doors. These straight walls keep it.
static func walls_between(open: Dictionary, p: Dictionary, spin: Transform2D, y: float) -> Array:
	var there := by_direction(outline(open)["edges"].filter(func(e): return e[3] != null))
	var out: Array = []
	for e in p["outline"]["edges"]:
		if e[3] == null:
			continue
		var a: Vector2 = Rooms.snap(spin * (e[0] as Vector2))
		var b: Vector2 = Rooms.snap(spin * (e[1] as Vector2))
		for x in alongside(there, a, b, float(e[2]) + y, 0.03):
			var d := (b - a).normalized()
			out.append([a + d * x[1], a + d * x[2], float(e[2]) + y, e[3], float(x[3][3].get("h", WALL_HEIGHT))])
	return out
