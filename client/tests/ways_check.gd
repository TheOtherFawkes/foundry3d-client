extends "res://tests/ground_check.gd"
# Checks that generated maps can be walked: from the spawn point to both sides of every
# door, to every room and up and down all stairs, for creatures (pathfind.gd) and for a
# player's body along the same way:
#   godot --headless --path client res://tests/ways_check.tscn -- [--seeds=N] [--kind=rooms|town|cave|carved|building|land] [--bare] [--layout=N]

const Gen := preload("res://dungeon_gen.gd")
const Pathfind := preload("res://pathfind.gd")
const PLAYER := 0.25  # main.gd BODY_RADIUS

var wider: GDScript   # pathfind.gd for a body as wide as a player
var maps := 0
var goals := 0
var narrow := 0        # places a player only gets to along a creature's way


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	wider = GDScript.new()
	wider.source_code = (Pathfind as GDScript).source_code.replace("const BODY := 0.22", "const BODY := %s" % (PLAYER + 0.02))
	wider.reload()
	var seeds := 6
	var only := ""
	var bare := false
	var one := 0
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--seeds="):
			seeds = int(a.get_slice("=", 1))
		elif a.begins_with("--kind="):
			only = a.get_slice("=", 1)
		elif a == "--bare":
			bare = true  # without clutter: what the layout itself blocks
		elif a.begins_with("--layout="):
			one = int(a.get_slice("=", 1))  # only this one, with its places
	for preset in Gen.PRESETS:
		var base: Dictionary = Gen.PRESETS[preset]
		var kind: String = base.get("kind", "rooms")
		if only != "" and kind != ("cave" if only == "carved" else only):
			continue
		var wrong: Array = []
		for i in seeds:
			if one > 0 and i + 1 != one:
				continue
			if (base.get("caves", "") == "carved") != (only == "carved" or only == "") and only != "":
				continue
			var o := base.duplicate()
			o["seed"] = i + 1
			if kind in ["rooms", "cave"]:
				o["levels"] = [3, 4, 2][i % 3]
				o["rooms"] = [12, 24, 8][i / 3 % 3]
				o["hall_w"] = [base["hall_w"], 1.0, 3.0][i / 2 % 3]
				o["size"] = [base["size"], 3.0, 10.0][i / 4 % 3]
				o["round"] = [0.0, 0.4, 0.0, 1.0][i % 4]
				o["climb"] = [base.get("climb", 0.0), 14.0, 0.0, 4.0][i % 4]
				o["loops"] = [0.4, 1.0, 0.0][i % 3]
				o["h_vary"] = [0.6, 1.0, 0.0][i % 3]
				o["w_vary"] = [0.5, 0.0, 1.0][i % 3]
				if base.get("caves", "") == "carved" and i % 6 == 5:
					o["hall_len"] = 0.0
			elif kind == "land":
				o["levels"] = 1
				o["size"] = o["land"]
				o["clutter"] = [0.5, 1.0][i % 2]
				o["forest"] = [base["forest"], 1.0, 0.2][i % 3]
			else:
				o["clutter"] = [0.5, 1.0][i % 2]
				o["hills"] = [0.0, 0.5, 2.0][i % 3]
			if bare:
				o["clutter"] = 0.0
			for w in await _map_wrong(o):
				wrong.append("layout %d (%d levels, size %s): %s" % [i + 1, o["levels"], o["size"], w])
		ok(preset + ": everything can be reached", wrong.is_empty(), "%d wrong\n    " % wrong.size() + "\n    ".join(wrong.slice(0, 40)))
	print("%d maps, %d places, %d of them along a creature's way" % [maps, goals, narrow])
	print("WAYS CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


# What can't be reached in the map these settings make.
func _map_wrong(o: Dictionary) -> Array:
	var v = dm.view
	var made := Gen.generate(o)
	var data: Dictionary = made["scene"]
	await v.load_data(data)
	await _wait(2)
	maps += 1
	var out: Array = []
	var pf := Pathfind.new(v)
	var pf2 = wider.new(v)
	if not await pf.ready(get_tree()) or not await pf2.ready(get_tree()):
		return ["no map to walk on"]
	for i in v.doors.size():
		v.door_open[v.door_key(i)] = true
	var spawn = data.get("spawn")
	var start := Vector3(0, 0, 0)
	if spawn is Array:
		start = Vector3(spawn[0], spawn[2], spawn[1])
	else:
		start = Vector3(40, 0, 40)  # (a building by itself: from outside)
	start.y = v.ground_at(Vector2(start.x, start.z), start.y)
	var aims: Array = []  # [what, place]
	for i in v.doors.size():
		var d: Dictionary = v.door_info[i]
		var at: Vector2 = v.doors[i]
		for side in _sides(v, at, float(d.get("y", 0.0))):
			aims.append(["door %s level %s" % [at, d.get("y", 0.0)], side])
	var rooms: Array = data["rooms"]
	if made.has("cave"):  # every chamber, and all along every tunnel
		var CG = load("res://carved_gen.gd")
		var cave: Dictionary = made["cave"]
		for i in cave["chambers"].size():
			var c: Vector2 = cave["chambers"][i]["c"]
			aims.append(["chamber %d" % i, Vector3(c.x, CG._floor(cave, i, c), c.y)])
		for i in cave["tunnels"].size():
			var t: Dictionary = cave["tunnels"][i]
			for part in [0.25, 0.5, 0.75]:
				var k := int(lerpf(t["from"], t["to"], part))
				aims.append(["tunnel %d (%d to %d) at %.2f" % [i, t["a"], t["b"], part], Vector3(t["pts"][k].x, t["y"][k], t["pts"][k].y)])
		for a in aims:
			var on: float = v.rock.near(Vector2(a[1].x, a[1].z), a[1].y + 0.2, 0.8)
			if on == -INF:
				out.append("%s: no floor there" % a[0])
			else:
				a[1].y = on
	for r in rooms:
		if r["cut"] == 0:
			var mid := _inner(PackedVector2Array(r["p"].map(func(q): return Vector2(q[0], q[1]))))
			aims.append(["room %s level %s" % [mid, r["y"]], Vector3(mid.x, r["y"], mid.y)])
	for r in data["ramps"]:
		aims.append(["top of stairs", Vector3(r["b"][0], r["y1"], r["b"][1]) + Vector3(r["b"][0] - r["a"][0], 0, r["b"][1] - r["a"][1]).normalized() * 0.6])
	if made.has("land"):  # all along the paths, the clearings, and out over the edge
		for t: PackedVector2Array in made["land"].trails:
			for i in range(0, t.size(), 12):
				aims.append(["path at %s" % t[i].snapped(Vector2.ONE * 0.1), Vector3(t[i].x, v.ground_at(t[i], 50.0), t[i].y)])
		for c in made["land"].clear:
			aims.append(["clearing %s" % c[0], Vector3(c[0].x, v.ground_at(c[0], 50.0), c[0].y)])
		var far: float = made["land"].box.size.x / 2.0 + made["land"].rim + 5.0
		for q in [Vector2(far, 0), Vector2(-far, 0), Vector2(0, far), Vector2(0, -far)]:
			aims.append(["outside at %s" % q, Vector3(q.x, 0, q.y)])
	for a in aims:
		goals += 1
		var way: Dictionary = pf.find(start, a[1])
		if made.has("land") and not way["reached"] and not way["points"].is_empty() and way["points"][-1].distance_to(a[1]) < 0.6:
			way["reached"] = true  # (a rock or trunk beside the spot)
			a[1] = way["points"][-1]
		if not way["reached"]:
			out.append("%s: no way for a creature, it ends at %s" % [a[0], [start] if way["points"].is_empty() else way["points"].slice(-1)])
			continue
		var end: Vector3 = way["points"][-1] if not way["points"].is_empty() else start
		if a[0].begins_with("door") and Vector2(end.x - a[1].x, end.z - a[1].z).length() > 0.35 \
				and not v.ramps.any(func(r): return Geometry2D.get_closest_point_to_segment(Vector2(a[1].x, a[1].z), r["a"], r["b"]).distance_to(Vector2(a[1].x, a[1].z)) < 0.6):  # (steps up to the door)
			out.append("%s: something stands in it" % a[0])
			continue
		way = pf2.find(start, a[1])
		if made.has("land") and not way["reached"] and not way["points"].is_empty() and way["points"][-1].distance_to(a[1]) < 0.6:
			way["reached"] = true
		if not way["reached"] and made.has("cave"):
			# (Godot sometimes can't divide such a floor up for this one width; players use no map)
			var walked: Array = pf.find(start, a[1])["points"]
			if _on_foot(v, start, walked) == null:
				narrow += 1
				continue
		if not way["reached"]:
			out.append("%s: no way for a player, it ends at %s" % [a[0], [start] if way["points"].is_empty() else way["points"].slice(-1)])
			continue
		var stuck = _on_foot(v, start, way["points"])
		if stuck != null:
			out.append("%s: a player is stopped at %s" % [a[0], stuck])
			continue
		var back: Dictionary = pf.find(end, start)
		if not back["reached"]:
			out.append("%s: no way back" % a[0])
	return out


# The place in a room farthest from its walls. (The middle of a bent tunnel's corners lies in the rock.)
static func _inner(pts: PackedVector2Array) -> Vector2:
	var box := Gen.Areas.bbox(pts)
	var best := box.get_center()
	var most := Gen._edge_dist(best, pts) if Geometry2D.is_point_in_polygon(best, pts) else -1.0
	for x in 24:
		for z in 24:
			var q := box.position + box.size * Vector2(x + 0.5, z + 0.5) / 24.0
			if Geometry2D.is_point_in_polygon(q, pts) and Gen._edge_dist(q, pts) > most + 0.01:
				most = Gen._edge_dist(q, pts)
				best = q
	return best


# Just in front of a door, on both sides.
func _sides(v, at: Vector2, y: float) -> Array:
	var best := Vector2(1, 0)
	var near := INF
	for i in v.segments.size():
		if absf(float(v._seg_y[i]) - y) > 0.3:
			continue
		var s: Array = v.segments[i]
		var d: float = Geometry2D.get_closest_point_to_segment(at, s[0], s[1]).distance_to(at)
		if d < near and s[0].distance_to(s[1]) > 0.01:
			near = d
			best = (s[1] - s[0]).normalized()
	var n := Vector2(-best.y, best.x) * 0.6
	return [Vector3(at.x + n.x, y, at.y + n.y), Vector3(at.x - n.x, y, at.y - n.y)]


# A player's body along the way: where it gets stuck, or null.
func _on_foot(v, from: Vector3, points: Array) -> Variant:
	var p := from
	v._near_frame = -1000  # (another map may be in the same frame; along the way it looks anew every half square)
	for q: Vector3 in points:
		var tries := 40 + int(Vector2(q.x - p.x, q.z - p.z).length() * 40.0)
		while Vector2(q.x - p.x, q.z - p.z).length() > 0.12:
			var d := Vector3(q.x - p.x, 0, q.z - p.z)
			var got := p
			for turn in [0.0, 0.7, -0.7, 1.3, -1.3]:  # along a corner one steers a little
				got = v.slide_move(p, d.limit_length(0.08).rotated(Vector3.UP, turn), PLAYER)
				if not got.is_equal_approx(p):
					break
			got.y = maxf(v.ground_at(Vector2(got.x, got.z), p.y), p.y - 0.15)  # (as fast as one falls)
			tries -= 1
			if tries < 0 or got.is_equal_approx(p):
				return p.snapped(Vector3.ONE * 0.01)
			p = got
		if absf(p.y - q.y) > 0.6:
			return "%s, not at height %.2f of %s" % [p.snapped(Vector3.ONE * 0.01), q.y, points.map(func(x): return x.snapped(Vector3.ONE * 0.01))]
	return null
