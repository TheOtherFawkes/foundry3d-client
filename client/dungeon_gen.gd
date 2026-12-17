extends RefCounted
# Dungeon generator: builds scene data (the same format the builder saves) from
# a few settings. Pure data in, data out; the DM panel (dm_generator.gd) calls
# generate() and loads the result. Same settings + seed = same dungeon.
#
# Layout per level: rectangles (rooms and hallways) grown out from a start
# room. Touching rectangles merge into one floor (rooms.gd), so where two of
# them meet the generator stands a line wall on the shared edge: with a door or
# doorway when they are linked, solid when they only happen to touch. Hallway
# length 0 = rooms placed straight against each other (a sprawl, no hallways).
# Levels stack upwards: the lower level's first room is a stair hall twice as
# tall: its walls reach the floor above, where the same room continues with a
# well around the stairs, its own walls and a roof.
#
# Kinds (key "kind"):
#   rooms - rooms and hallways (above).
#   cave  - organic chambers (noise-shaped blobs) joined by winding tunnels;
#           hallway length 0 = chambers melting into each other.
#   town  - houses of varying size spread over grass, joined by paths
#           (hallway length = space between houses, hallway width = paths).
#   building - one house of 1 or 2 rooms (rooms setting) for the DM to place
#           by hand into the scene being built (no ground, centred on 0,0).

const Rooms := preload("res://rooms.gd")
const Areas := preload("res://areas.gd")

const PARAMS := {
	# key: [default, min, max, step]
	"rooms": [10, 1, 60, 1],
	"size": [6.0, 3.0, 20.0, 0.5],
	"vary": [0.3, 0.0, 1.0, 0.05],
	"height": [3.0, 1.5, 8.0, 0.25],
	"hall_len": [4.0, 0.0, 20.0, 0.5],
	"hall_w": [2.0, 1.0, 5.0, 0.5],
	"levels": [1, 1, 4, 1],
	"clutter": [0.4, 0.0, 1.0, 0.05],
	"round": [0.0, 0.0, 1.0, 0.05],
	"rough": [0.0, 0.0, 1.0, 0.05],
	"doors": [0.5, 0.0, 1.0, 0.05],
}
const KINDS := ["rooms", "cave", "town", "building"]
const STYLES := ["plain", "arch", "framed", "battlement", "pillars"]

const THEMES := {
	"crypt": ["coffin", "coffin", "gravestone", "pillar", "altar", "brazier", "rock", "statue"],
	"castle": ["table", "chair", "chair", "bench", "bookshelf", "barrel", "crate", "chest", "rug", "brazier", "cupboard", "bed", "statue", "pillar"],
	"cave": ["rock", "rock", "boulder", "boulder", "mushrooms", "mushrooms", "dead_tree", "brazier"],
	"ruin": ["pillar", "pillar", "statue", "rock", "boulder", "crate", "barrel", "altar", "mushrooms"],
	"storage": ["barrel", "barrel", "crate", "crate", "chest", "cupboard", "table"],
	"village": ["table", "chair", "chair", "bed", "chest", "cupboard", "barrel", "crate", "bookshelf", "rug", "candles", "stool"],
}
# What grows and stands outside in a town (by chance, weighted by repeats).
const TOWN_OUTSIDE := ["tree_gen", "tree_gen", "pine", "bush_gen", "bush_gen", "bush", "flowers", "grass", "grass", "rock", "fern"]

const PRESETS := {
	"Crypt": {"rooms": 10, "size": 5.0, "vary": 0.3, "height": 2.5, "hall_len": 5.0, "hall_w": 1.5, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.6, "roofs": true,
		"floor": "flagstones", "wall": "stone", "theme": "crypt", "style": "arch"},
	"Castle keep": {"rooms": 12, "size": 8.0, "vary": 0.4, "height": 4.0, "hall_len": 3.0, "hall_w": 2.5, "levels": 2,
		"clutter": 0.6, "round": 0.1, "rough": 0.0, "doors": 0.8, "roofs": true,
		"floor": "tiles", "wall": "bricks", "theme": "castle", "style": "arch"},
	"Cave": {"kind": "cave", "rooms": 14, "size": 8.0, "vary": 0.6, "height": 3.5, "hall_len": 5.0, "hall_w": 2.5, "levels": 1,
		"clutter": 0.4, "round": 1.0, "rough": 0.6, "doors": 0.0, "roofs": true,
		"floor": "dirt", "wall": "rock", "theme": "cave"},
	"Cavern (no tunnels)": {"kind": "cave", "rooms": 12, "size": 9.0, "vary": 0.7, "height": 4.0, "hall_len": 0.0, "hall_w": 2.5, "levels": 1,
		"clutter": 0.4, "round": 1.0, "rough": 0.7, "doors": 0.0, "roofs": true,
		"floor": "mud", "wall": "rock", "theme": "cave"},
	"Town": {"kind": "town", "rooms": 12, "size": 7.0, "vary": 0.5, "height": 3.0, "hall_len": 5.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.9, "roofs": true,
		"floor": "planks", "wall": "plaster", "theme": "village", "style": "framed", "ground": "grass", "path": "dirt"},
	"One building": {"kind": "building", "rooms": 2, "size": 5.0, "vary": 0.4, "height": 3.0, "hall_len": 5.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.9, "roofs": true,
		"floor": "planks", "wall": "plaster", "theme": "village", "style": "framed"},
	"Sprawl (no hallways)": {"rooms": 16, "size": 6.0, "vary": 0.5, "height": 3.0, "hall_len": 0.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.5, "roofs": true,
		"floor": "planks", "wall": "plaster", "theme": "storage"},
}

const DIRS := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]
const EPS := 0.01


# Fills in missing or bad settings with defaults and clamps the rest.
static func clean(o: Dictionary) -> Dictionary:
	var out := {}
	for k in PARAMS:
		var d: Array = PARAMS[k]
		var v = o.get(k, d[0])
		v = float(v) if (v is float or v is int) else float(d[0])
		v = clampf(snappedf(v, d[3]), d[1], d[2])
		out[k] = int(v) if d[0] is int else v
	out["roofs"] = bool(o.get("roofs", true))
	out["floor"] = str(o.get("floor", "stone"))
	out["wall"] = str(o.get("wall", "stone"))
	out["theme"] = str(o.get("theme", "castle")) if THEMES.has(str(o.get("theme", ""))) else "castle"
	out["kind"] = str(o.get("kind", "rooms")) if str(o.get("kind", "")) in KINDS else "rooms"
	out["style"] = str(o.get("style", "plain")) if str(o.get("style", "")) in STYLES else "plain"
	out["ground"] = str(o.get("ground", "grass"))
	out["path"] = str(o.get("path", "dirt"))
	out["seed"] = int(o.get("seed", 1)) if (o.get("seed") is int or o.get("seed") is float) else 1
	return out


# Returns {"scene": scene data, "rooms": rooms made, "wanted": rooms asked for}.
static func generate(opts: Dictionary) -> Dictionary:
	var o := clean(opts)
	if o["kind"] == "cave":
		return _gen_cave(o)
	if o["kind"] == "town":
		return _gen_town(o)
	if o["kind"] == "building":
		return _gen_building(o)
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var h: float = o["height"]
	var gap := snappedf(h + 0.5, 0.05)  # level to level
	var ramp_len := ceilf(gap * 1.6)
	var ramp_w := minf(o["hall_w"], 1.5)
	var scene := {"format": 1, "floors": [], "walls": [], "effects": [], "props": [], "rooms": [], "lines": [],
		"doors": [], "roofs": [], "pieces": [], "ramps": [],
		"textures": [{"t": o["floor"], "s": 1.0, "r": 0, "c": "ffffff"}, {"t": o["wall"], "s": 1.0, "r": 0, "c": "ffffff"}]}
	var made := 0
	var start := Rect2()
	var blocked: Array = []       # areas the next level must leave empty (unused now; the well is cut)
	var well := Rect2()           # the stair well cut into the next level's first room
	var levels: int = o["levels"]
	for lv in levels:
		var y := snappedf(lv * gap, 0.05)
		var per: int = maxi(1, int(round(float(o["rooms"]) / levels)))
		var stairs_up := lv < levels - 1
		var first: Rect2
		if lv == 0:
			var w := _side(o, rng)
			var d := _side(o, rng)
			if stairs_up:
				w = maxf(w, ramp_len + 4.0)
				d = maxf(d, 4.0)
			first = Rect2(-floorf(w / 2.0), -floorf(d / 2.0), w, d)
		else:
			first = start
		var lay := _layout(o, rng, first, per, blocked, stairs_up, ramp_len)
		made += lay["count"]
		blocked = []
		# The stair hall (first room below a level) is tall enough to reach the
		# floor above; the room above it is the hall's upper half.
		lay["tall_first"] = gap if stairs_up else 0.0
		lay["well"] = well if lv > 0 else Rect2()
		_emit_level(scene, o, rng, lay, y, h)
		if lv == 0:
			scene["spawn"] = _spawn_spot(lay["rects"][0], stairs_up)
		if stairs_up:
			# Stairs in this level's first room, along x, climbing to the next level.
			var r: Rect2 = lay["rects"][0]["r"]
			var zr := r.position.y + r.size.y - 1.5
			var a := Vector2(r.position.x + 1.0, zr)
			var b := Vector2(a.x + ramp_len, zr)
			scene["ramps"].append({"a": [a.x, a.y], "b": [b.x, b.y], "w": ramp_w, "y0": y, "y1": snappedf(y + gap, 0.05), "k": "stairs", "s": 1})
			# The next level starts with the same room (the hall's upper half);
			# a well over the stairs stays open, all but the landing at the top.
			start = r
			well = Rect2(a.x - 0.5, zr - ramp_w / 2.0 - 0.25, (b.x - 0.7) - (a.x - 0.5), ramp_w + 0.5)
	return {"scene": scene, "rooms": made, "wanted": int(o["rooms"])}


# A room side: the size give or take the variation.
static func _side(o: Dictionary, rng: RandomNumberGenerator) -> float:
	var s: float = o["size"]
	var v: float = s * float(o["vary"])
	return clampf(roundf(s + rng.randf_range(-v, v)), 2.0, 40.0)


# Places rooms (and hallways) on one level. Entries: {r: Rect2, round, hall}.
# links: [i, j] pairs that should open into each other.
static func _layout(o: Dictionary, rng: RandomNumberGenerator, first: Rect2, want: int, blocked: Array,
		keep_first_square: bool, _ramp_len: float) -> Dictionary:
	var rects: Array = [{"r": first, "round": false, "hall": false}]
	var links: Array = []
	var count := 1
	var tries := 0
	var hall_len: float = o["hall_len"]
	var hw: float = o["hall_w"]
	while count < want and tries < want * 60:
		tries += 1
		# Grow from a random room (not a hallway).
		var pi := rng.randi_range(0, rects.size() - 1)
		if rects[pi]["hall"]:
			continue
		var parent: Rect2 = rects[pi]["r"]
		var round_room: bool = rng.randf() < float(o["round"])
		var w := _side(o, rng)
		var d := w if round_room else _side(o, rng)
		var dir: Vector2 = DIRS[rng.randi_range(0, 3)]
		var room: Rect2
		var hall = null
		if hall_len > 0.0:
			var length := maxf(1.0, roundf(hall_len * rng.randf_range(0.7, 1.3)))
			hall = _hall_from(parent, dir, length, hw, rng, rects[pi]["round"])
			if hall == null:
				continue
			room = _room_at_end(hall, dir, w, d, rng, round_room)
		else:
			room = _room_beside(parent, dir, w, d, rng, round_room or rects[pi]["round"])
			if room.size.x <= 0.0:
				continue
		# Nothing may overlap, except a hallway reaching into a round room it links.
		var ok := true
		var new_list: Array = [room] if hall == null else [hall, room]
		for nr in new_list:
			for b in blocked:
				if _overlap(nr, b) > EPS:
					ok = false
			for i in rects.size():
				var other: Rect2 = rects[i]["r"]
				var linked := (i == pi)
				if hall != null and nr == room:
					linked = false
				var ov := _overlap(nr, other)
				if ov > EPS and not (linked and (rects[i]["round"] or round_room)):
					ok = false
				elif ov <= EPS and not linked and _corner_touch(nr, other):
					ok = false
			if not ok:
				break
		if hall != null and ok and _overlap(hall, room) > EPS and not round_room:
			ok = false
		if not ok:
			continue
		if hall != null:
			rects.append({"r": hall, "round": false, "hall": true})
			links.append([pi, rects.size() - 1])
			rects.append({"r": room, "round": round_room, "hall": false})
			links.append([rects.size() - 2, rects.size() - 1])
		else:
			rects.append({"r": room, "round": round_room, "hall": false})
			links.append([pi, rects.size() - 1])
		count += 1
	return {"rects": rects, "links": links, "count": count, "keep_first": keep_first_square}


# A hallway leaving `parent` through its side facing `dir`.
static func _hall_from(parent: Rect2, dir: Vector2, length: float, hw: float, rng: RandomNumberGenerator, parent_round: bool) -> Variant:
	var horizontal := dir.y == 0.0
	var side_len := parent.size.y if horizontal else parent.size.x
	if side_len < hw + 1.0:
		return null
	var lo := (parent.position.y if horizontal else parent.position.x) + 0.5
	var hi := lo + side_len - 1.0 - hw
	var off := snappedf(rng.randf_range(lo, hi), 0.5)
	if parent_round:
		off = (parent.get_center().y if horizontal else parent.get_center().x) - hw / 2.0
	# Into a round room the hallway starts at its centre, so they surely meet.
	var depth := 0.0
	if parent_round:
		depth = (parent.size.x if horizontal else parent.size.y) / 2.0
	if dir.x > 0:
		return Rect2(parent.end.x - depth, off, length + depth, hw)
	if dir.x < 0:
		return Rect2(parent.position.x - length, off, length + depth, hw)
	if dir.y > 0:
		return Rect2(off, parent.end.y - depth, hw, length + depth)
	return Rect2(off, parent.position.y - length, hw, length + depth)


# A room at the far end of a hallway, the hallway meeting it within its side.
static func _room_at_end(hall: Rect2, dir: Vector2, w: float, d: float, rng: RandomNumberGenerator, round_room: bool) -> Rect2:
	var horizontal := dir.y == 0.0
	var hw := hall.size.y if horizontal else hall.size.x
	var along := d if horizontal else w   # the room's side that the hallway meets
	var start := (hall.position.y if horizontal else hall.position.x)
	var slack := maxf(0.0, along - hw - 1.0)
	var off := start - 0.5 - (slack / 2.0 if round_room else snappedf(rng.randf_range(0.0, slack), 0.5))
	if round_room:
		off = start + hw / 2.0 - along / 2.0
	# A round room overlaps the hallway's end by a little so they join.
	var into := minf(w, d) * 0.25 if round_room else 0.0
	if dir.x > 0:
		return Rect2(hall.end.x - into, off, w, d)
	if dir.x < 0:
		return Rect2(hall.position.x - w + into, off, w, d)
	if dir.y > 0:
		return Rect2(off, hall.end.y - into, w, d)
	return Rect2(off, hall.position.y - d + into, w, d)


# A room right against `parent` (hallway length 0), sharing at least 2 squares of side.
static func _room_beside(parent: Rect2, dir: Vector2, w: float, d: float, rng: RandomNumberGenerator, any_round: bool) -> Rect2:
	var horizontal := dir.y == 0.0
	var p_lo := parent.position.y if horizontal else parent.position.x
	var p_len := parent.size.y if horizontal else parent.size.x
	var along := d if horizontal else w
	var share := 2.0
	if p_len < share or along < share:
		return Rect2()
	var off := snappedf(rng.randf_range(p_lo - along + share, p_lo + p_len - share), 0.5)
	var into := minf(w, d) * 0.2 if any_round else 0.0  # round ones overlap a little to join
	if dir.x > 0:
		return Rect2(parent.end.x - into, off, w, d)
	if dir.x < 0:
		return Rect2(parent.position.x - w + into, off, w, d)
	if dir.y > 0:
		return Rect2(off, parent.end.y - into, w, d)
	return Rect2(off, parent.position.y - d + into, w, d)


static func _overlap(a: Rect2, b: Rect2) -> float:
	var r := a.intersection(b)
	return r.get_area() if r.size.x > 0.0 and r.size.y > 0.0 else 0.0


# Touching at a corner only (or along less than a square): that would make
# odd floors, so it is refused.
static func _corner_touch(a: Rect2, b: Rect2) -> bool:
	var seg := _shared_edge(a, b)
	if seg.is_empty():
		# Touching at all? (grown a hair they would overlap)
		return _overlap(a.grow(EPS), b.grow(EPS)) > 0.0
	return (seg[0] as Vector2).distance_to(seg[1]) < 1.0


# The stretch of edge two touching rectangles share, or null.
static func _shared_edge(a: Rect2, b: Rect2) -> Array:
	if absf(a.end.x - b.position.x) < EPS or absf(b.end.x - a.position.x) < EPS:
		var x := a.end.x if absf(a.end.x - b.position.x) < EPS else a.position.x
		var lo := maxf(a.position.y, b.position.y)
		var hi := minf(a.end.y, b.end.y)
		if hi - lo > EPS:
			return [Vector2(x, lo), Vector2(x, hi)]
	if absf(a.end.y - b.position.y) < EPS or absf(b.end.y - a.position.y) < EPS:
		var z := a.end.y if absf(a.end.y - b.position.y) < EPS else a.position.y
		var lo := maxf(a.position.x, b.position.x)
		var hi := minf(a.end.x, b.end.x)
		if hi - lo > EPS:
			return [Vector2(lo, z), Vector2(hi, z)]
	return []


# Writes one level's rooms, dividing walls, doors and clutter into the scene.
static func _emit_level(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, lay: Dictionary, y: float, h: float) -> void:
	var rects: Array = lay["rects"]
	var bump := [snappedf(float(o["rough"]), 0.05), 1.5]
	var group := 0
	for i in rects.size():
		var e: Dictionary = rects[i]
		var r: Rect2 = e["r"]
		var pts: PackedVector2Array
		if e["round"]:
			pts = Rooms.circle(r.get_center(), r.get_center() + Vector2(minf(r.size.x, r.size.y) / 2.0, 0))
		else:
			pts = Rooms.rect(r.position, r.end)
		var p := []
		for q in pts:
			p.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		# The stair hall has no roof of its own: its walls reach the floor above,
		# where the same room goes on (with the well) and has the roof.
		var tall: float = float(lay.get("tall_first", 0.0))
		var stair_hall := i == 0 and tall > 0.0
		var roof: bool = o["roofs"] and not stair_hall
		var room := {"p": p, "cut": 0, "roof": 1 if roof else 0, "f": 0, "w": 1, "r": 1,
			"h": tall if stair_hall else h, "b": bump, "g": group, "y": y}
		if o["style"] != "plain":
			room["st"] = o["style"]
		scene["rooms"].append(room)
	var well: Rect2 = lay.get("well", Rect2())
	if well.has_area():
		scene["rooms"].append({"p": [[well.position.x, well.position.y], [well.end.x, well.position.y], [well.end.x, well.end.y], [well.position.x, well.end.y]],
			"cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1, "h": h, "b": [0, 1], "g": 0, "y": y})
	# Shared edges between rectangles: a wall, with a door or doorway if linked.
	var linked := {}
	for l in lay["links"]:
		linked[Vector2i(mini(l[0], l[1]), maxi(l[0], l[1]))] = true
	var sprawl: bool = float(o["hall_len"]) <= 0.0
	var door_spots: Array = []
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i]["round"] or rects[j]["round"]:
				continue
			var seg := _shared_edge(rects[i]["r"], rects[j]["r"])
			if seg.is_empty():
				continue
			var a: Vector2 = seg[0]
			var b: Vector2 = seg[1]
			var is_link := linked.has(Vector2i(i, j))
			var door := rng.randf() < float(o["doors"])
			# Walls on the stair hall reach the floor above, like the hall's own.
			var hall_wall: bool = i == 0 and float(lay.get("tall_first", 0.0)) > 0.0
			if is_link and not sprawl and not door and not hall_wall:
				continue  # an open hallway mouth
			if is_link and a.distance_to(b) < 1.5 and not hall_wall:
				continue  # too narrow for a door: leave it open
			var line := {"a": [a.x, a.y], "b": [b.x, b.y], "h": float(lay["tall_first"]) if hall_wall else h, "w": 1, "bump": [0, 1], "g": 0, "y": y}
			if o["style"] != "plain":
				line["st"] = o["style"]
			scene["lines"].append(line)
			if is_link:
				var m := ((a + b) / 2.0).snapped(Vector2(0.01, 0.01))
				scene["doors"].append([m.x, m.y, 1 if door else 0, 0, "", y])
				door_spots.append(m)
	# Clutter in rooms (not hallways), kept off doorways and the stairs.
	var kinds: Array = THEMES[o["theme"]]
	for i in rects.size():
		var e: Dictionary = rects[i]
		if e["hall"]:
			continue
		var r: Rect2 = e["r"]
		var n := mini(14, int(round(r.get_area() * float(o["clutter"]) * 0.06)))
		for k in n:
			var spot := Vector2(rng.randf_range(r.position.x + 1.0, r.end.x - 1.0), rng.randf_range(r.position.y + 1.0, r.end.y - 1.0))
			if r.size.x < 2.5 or r.size.y < 2.5:
				break
			if e["round"] and spot.distance_to(r.get_center()) > minf(r.size.x, r.size.y) / 2.0 - 1.0:
				continue
			if i == 0 and lay["keep_first"] and spot.y > r.end.y - 3.0:
				continue  # the stairs run along this side
			if well.has_area() and well.grow(0.8).has_point(spot):
				continue  # the stair well above them
			var near_door := false
			for dsp in door_spots:
				if (dsp as Vector2).distance_to(spot) < 1.5:
					near_door = true
			if near_door:
				continue
			var kind: String = kinds[rng.randi_range(0, kinds.size() - 1)]
			var rot := snappedf(rng.randi_range(0, 3) * PI / 2.0, 0.01)
			var size := snappedf(rng.randf_range(0.8, 1.2), 0.05)
			var prop := [kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), rot, size, -1, 0, -1]
			if y > 0.0:
				prop.append(y)
			scene["props"].append(prop)


# Where players start: the first room, clear of the stairs if it has them.
static func _spawn_spot(e: Dictionary, stairs: bool) -> Array:
	var r: Rect2 = e["r"]
	if stairs:
		return [snappedf(r.end.x - 1.5, 0.05), snappedf(r.position.y + 1.2, 0.05), 0.0]
	var c := r.get_center()
	return [snappedf(c.x, 0.05), snappedf(c.y, 0.05), 0.0]


# ---------------- Caves ----------------

# Organic caves: chambers are noise-shaped blobs, tunnels winding bands between
# them. Everything is ordinary rooms (which merge), so the builder can edit it.
static func _gen_cave(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var h: float = o["height"]
	var gap := snappedf(h + 0.5, 0.05)
	var ramp_len := ceilf(gap * 2.2)  # a natural slope, gentler than stairs
	var scene := _empty_scene(o)
	var levels: int = o["levels"]
	var made := 0
	var start_c := Vector2.ZERO
	var start_r := 0.0
	var start_pts := PackedVector2Array()
	var well := Rect2()
	for lv in levels:
		var y := snappedf(lv * gap, 0.05)
		var per: int = maxi(1, int(round(float(o["rooms"]) / levels)))
		var stairs_up := lv < levels - 1
		var chambers: Array = []   # [{c, r, pts}]
		var tunnels: Array = []    # [pts]
		if lv == 0:
			var r0 := maxf(_side(o, rng) * 0.6, (ramp_len / 2.0 + 2.0) if stairs_up else 1.5)
			chambers.append({"c": Vector2.ZERO, "r": r0, "pts": _blob(Vector2.ZERO, r0, rng, stairs_up)})
		else:
			chambers.append({"c": start_c, "r": start_r, "pts": start_pts})
		var tries := 0
		while chambers.size() < per and tries < per * 60:
			tries += 1
			var pi := rng.randi_range(0, chambers.size() - 1)
			var parent: Dictionary = chambers[pi]
			var r := maxf(_side(o, rng) * 0.6, 1.5)
			var ang := rng.randf() * TAU
			var dirv := Vector2(cos(ang), sin(ang))
			var hall_len: float = o["hall_len"]
			var dist: float
			if hall_len > 0.0:
				dist = parent["r"] + r + maxf(1.0, hall_len * rng.randf_range(0.7, 1.3))
			else:
				dist = (parent["r"] + r) * rng.randf_range(0.6, 0.8)  # chambers melt together
			var c: Vector2 = parent["c"] + dirv * dist
			var ok := true
			for k in chambers.size():
				var other: Dictionary = chambers[k]
				var need: float = (r + other["r"]) * 1.25 + 1.0
				if k == pi and hall_len <= 0.0:
					continue
				if c.distance_to(other["c"]) < need:
					ok = false
					break
			# A tunnel must not cut through a chamber other than its two ends.
			var path := PackedVector2Array()
			var w: float = float(o["hall_w"]) * rng.randf_range(0.8, 1.3)
			if ok and hall_len > 0.0:
				path = _winding(parent["c"], c, rng)
				for k in chambers.size():
					if k == pi:
						continue
					var other: Dictionary = chambers[k]
					for q in path:
						if q.distance_to(other["c"]) < other["r"] * 1.2 + w / 2.0 + 0.5:
							ok = false
							break
					if not ok:
						break
			if not ok:
				continue
			chambers.append({"c": c, "r": r, "pts": _blob(c, r, rng, false)})
			if not path.is_empty():
				var band := _band(path, w / 2.0)
				if band.size() >= 3:
					tunnels.append(band)
		made += chambers.size()
		var bump := [snappedf(maxf(float(o["rough"]), 0.0), 0.05), 1.5]
		for i in chambers.size():
			var ch: Dictionary = chambers[i]
			var stair_hall := i == 0 and stairs_up
			scene["rooms"].append({"p": _arr(ch["pts"]), "cut": 0, "roof": 1 if (o["roofs"] and not stair_hall) else 0,
				"f": 0, "w": 1, "r": 1, "h": gap if stair_hall else h, "b": bump, "g": 0, "y": y})
		for t in tunnels:
			scene["rooms"].append({"p": _arr(t), "cut": 0, "roof": 1 if o["roofs"] else 0,
				"f": 0, "w": 1, "r": 1, "h": h, "b": bump, "g": 0, "y": y})
		if well.has_area() and lv > 0:
			scene["rooms"].append({"p": _arr(Rooms.rect(well.position, well.end)), "cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1,
				"h": h, "b": [0, 1], "g": 0, "y": y})
		# Clutter inside chambers, away from their walls (and the slope).
		var kinds: Array = THEMES[o["theme"]]
		for i in chambers.size():
			var ch: Dictionary = chambers[i]
			var n := mini(12, int(round(PI * ch["r"] * ch["r"] * float(o["clutter"]) * 0.05)))
			for k in n:
				var spot: Vector2 = ch["c"] + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * ch["r"] * 0.8
				if not Geometry2D.is_point_in_polygon(spot, ch["pts"]) or _edge_dist(spot, ch["pts"]) < 1.0:
					continue
				if i == 0 and (stairs_up or (lv > 0 and well.has_area())) and absf(spot.y - ch["c"].y) < 2.0:
					continue  # the slope runs across the middle
				var prop := [kinds[rng.randi_range(0, kinds.size() - 1)], snappedf(spot.x, 0.01), snappedf(spot.y, 0.01),
					snappedf(rng.randf() * TAU, 0.01), snappedf(rng.randf_range(0.7, 1.3), 0.05), -1, 0, -1]
				if y > 0.0:
					prop.append(y)
				scene["props"].append(prop)
		if lv == 0:
			var sp: Vector2 = chambers[0]["c"] + (Vector2(0, -2.0) if stairs_up else Vector2.ZERO)
			scene["spawn"] = [snappedf(sp.x, 0.05), snappedf(sp.y, 0.05), 0.0]
		if stairs_up:
			var c0: Vector2 = chambers[0]["c"]
			var a := c0 + Vector2(-ramp_len / 2.0, 0)
			var b := c0 + Vector2(ramp_len / 2.0, 0)
			scene["ramps"].append({"a": [snappedf(a.x, 0.01), snappedf(a.y, 0.01)], "b": [snappedf(b.x, 0.01), snappedf(b.y, 0.01)],
				"w": 2.0, "y0": y, "y1": snappedf(y + gap, 0.05), "k": "ramp", "s": 0})
			start_c = c0
			start_r = chambers[0]["r"]
			start_pts = chambers[0]["pts"]
			well = Rect2(a.x - 0.3, a.y - 1.25, (b.x - 0.8) - (a.x - 0.3), 2.5)
	return {"scene": scene, "rooms": made, "wanted": int(o["rooms"])}


# A noise-shaped blob around c (about r across half), at most 40 points.
# round_core: keep it near-round (a chamber the slope runs through).
static func _blob(c: Vector2, r: float, rng: RandomNumberGenerator, round_core: bool) -> PackedVector2Array:
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.45
	n.fractal_octaves = 2
	var count := clampi(int(r * 5.0), 16, 40)
	var wob := 0.12 if round_core else 0.3
	var pts := PackedVector2Array()
	for i in count:
		var a := TAU * i / count
		var k := 1.0 + n.get_noise_2d(cos(a) * 1.6, sin(a) * 1.6) * wob * 2.0
		pts.append(Rooms.snap(c + Vector2(cos(a), sin(a)) * r * clampf(k, 0.6, 1.5)))
	return pts


# A wandering line from a to b (a bent middle and a little wiggle).
static func _winding(a: Vector2, b: Vector2, rng: RandomNumberGenerator) -> PackedVector2Array:
	var d := b - a
	var side := d.orthogonal().normalized()
	var bend := a + d * 0.5 + side * d.length() * rng.randf_range(-0.3, 0.3)
	var pts := PackedVector2Array()
	for i in 9:
		var t := i / 8.0
		var q := a.lerp(bend, t).lerp(bend.lerp(b, t), t)  # a soft curve through the bend
		if i > 0 and i < 8:
			q += side * rng.randf_range(-0.4, 0.4)
		pts.append(q)
	return pts


# A band (tunnel) of half width hw along a line, as one outline of 64 points at most.
static func _band(path: PackedVector2Array, hw: float, max_points := Rooms.MAX_POINTS) -> PackedVector2Array:
	var best := PackedVector2Array()
	for piece in Geometry2D.offset_polyline(path, hw, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND):
		if not Geometry2D.is_polygon_clockwise(piece) and Rooms.area(piece) > Rooms.area(best):
			best = piece
	var tol := 0.05
	var out := Areas.simplify(best, tol)
	while out.size() > max_points and tol < 2.0:
		tol *= 1.6
		out = Areas.simplify(best, tol)
	var snapped := PackedVector2Array()
	for q in out:
		var sq := Rooms.snap(q)
		if snapped.is_empty() or snapped[snapped.size() - 1].distance_to(sq) > 0.02:
			snapped.append(sq)
	return snapped


static func _edge_dist(p: Vector2, ring: PackedVector2Array) -> float:
	var best := INF
	for i in ring.size():
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % ring.size()]).distance_to(p))
	return best


static func _arr(pts: PackedVector2Array) -> Array:
	var out := []
	for q in pts:
		out.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
	return out


static func _empty_scene(o: Dictionary) -> Dictionary:
	return {"format": 1, "floors": [], "walls": [], "effects": [], "props": [], "rooms": [], "lines": [],
		"doors": [], "roofs": [], "pieces": [], "ramps": [],
		"textures": [{"t": o["floor"], "s": 1.0, "r": 0, "c": "ffffff"}, {"t": o["wall"], "s": 1.0, "r": 0, "c": "ffffff"}]}


# ---------------- Towns ----------------

# Houses of varying sizes spread over grass, each with a door, joined by paths
# to a square with a well. Grass and paths are ground areas (no walls).
static func _gen_town(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var scene := _empty_scene(o)
	scene["textures"].append({"t": o["ground"], "s": 1.0, "r": 0, "c": "ffffff"})  # 2
	scene["textures"].append({"t": o["path"], "s": 1.0, "r": 0, "c": "ffffff"})    # 3
	scene["sky"] = {"k": "day"}
	var want: int = o["rooms"]
	var spacing: float = maxf(2.0, float(o["hall_len"]))
	var pw: float = o["hall_w"]
	var h: float = o["height"]
	var plaza_r := 3.0 + pw
	# Houses: placed at random in a growing circle, clear of each other and the square.
	var houses: Array = []  # [{r: Rect2, door: Vector2, out: Vector2 (step outside the door)}]
	var radius := plaza_r + 6.0
	var tries := 0
	while houses.size() < want and tries < want * 80:
		tries += 1
		var w := maxf(_side(o, rng), 3.0)
		var d := maxf(_side(o, rng), 3.0)
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(plaza_r + 2.0, radius)
		var c := (Vector2(cos(ang), sin(ang)) * dist).snapped(Vector2(0.5, 0.5))
		var r := Rect2(c - Vector2(w, d) / 2.0, Vector2(w, d))
		var ok := r.grow(1.0).position.length() > 0.0 and not _rect_hits_circle(r.grow(1.0), Vector2.ZERO, plaza_r)
		for hs in houses:
			if (hs["r"] as Rect2).grow(spacing / 2.0).intersects(r.grow(spacing / 2.0)):
				ok = false
				break
		if not ok:
			radius += 0.4  # crowded: let the town spread
			continue
		# The door on the side that faces the square.
		var to_c := -c
		var door: Vector2
		var outv: Vector2
		if absf(to_c.x) * r.size.y > absf(to_c.y) * r.size.x:
			var x := r.position.x if to_c.x < 0 else r.end.x
			door = Vector2(x, clampf(snappedf(c.y, 0.5), r.position.y + 1.0, r.end.y - 1.0))
			outv = Vector2(signf(to_c.x), 0)
		else:
			var z := r.position.y if to_c.y < 0 else r.end.y
			door = Vector2(clampf(snappedf(c.x, 0.5), r.position.x + 1.0, r.end.x - 1.0), z)
			outv = Vector2(0, signf(to_c.y))
		houses.append({"r": r, "door": door, "out": door + outv * 1.0})
	# The map: grass over everything (under the houses' floors).
	var bounds := Rect2(-plaza_r, -plaza_r, plaza_r * 2.0, plaza_r * 2.0)
	for hs in houses:
		bounds = bounds.merge(hs["r"])
	bounds = bounds.grow(6.0)
	bounds.position = bounds.position.snapped(Vector2(1, 1))
	bounds.size = bounds.size.snapped(Vector2(1, 1))
	scene["grounds"] = [{"p": _arr(Rooms.rect(bounds.position, bounds.end)), "f": 2, "y": 0.0, "u": 1}]
	# Paths: from every door to the square, around the houses (grid search).
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i(bounds.position), Vector2i(bounds.size) + Vector2i.ONE)
	grid.cell_size = Vector2.ONE
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN
	grid.update()
	for hs in houses:
		var hr: Rect2 = (hs["r"] as Rect2).grow(0.6)
		for x in range(floori(hr.position.x), ceili(hr.end.x) + 1):
			for z in range(floori(hr.position.y), ceili(hr.end.y) + 1):
				var cell := Vector2i(x, z)
				if grid.is_in_boundsv(cell) and hr.has_point(Vector2(cell)):
					grid.set_point_solid(cell, true)
	var paths: Array = []
	# Nearest houses first; each path runs to the nearest bit of path already
	# laid (or the square), so the paths branch like a real village's.
	var network: Array = [Vector2i.ZERO]
	var order := houses.duplicate()
	order.sort_custom(func(x, y): return (x["out"] as Vector2).length() < (y["out"] as Vector2).length())
	for hs in order:
		var from := Vector2i(roundi(hs["out"].x), roundi(hs["out"].y))
		if not grid.is_in_boundsv(from):
			continue
		var goal: Vector2i = network[0]
		for nc in network:
			if Vector2(nc).distance_squared_to(Vector2(from)) < Vector2(goal).distance_squared_to(Vector2(from)):
				goal = nc
		var was := grid.is_point_solid(from)
		grid.set_point_solid(from, false)
		var cells := grid.get_id_path(from, goal, true)
		grid.set_point_solid(from, was)
		for k in range(0, cells.size(), 2):
			network.append(cells[k])
		if cells.size() < 2:
			continue
		var line := PackedVector2Array([hs["door"]])
		for cc in cells:
			line.append(Vector2(cc))
		var band := _band(_smooth(line), pw / 2.0, 400)
		if band.size() >= 3:
			paths.append(band)
	for band in paths:
		scene["grounds"].append({"p": _arr(band), "f": 3, "y": 0.0, "u": 0})
	scene["grounds"].append({"p": _arr(Rooms.circle(Vector2.ZERO, Vector2(plaza_r, 0))), "f": 3, "y": 0.0, "u": 0})
	# Houses: rooms with roofs, a door, big ones split in two inside.
	var kinds: Array = THEMES[o["theme"]]
	for hs in houses:
		var r: Rect2 = hs["r"]
		_add_house(scene, o, rng, r, hs["door"], kinds, r.size.x >= 7.0 or r.size.y >= 7.0)
	# The square: a well, and plants and rocks on the grass (not on paths or by houses).
	scene["props"].append(["well", 0.0, 0.0, 0.0, 1.0, -1, 0, -1])
	var count := int(bounds.get_area() * float(o["clutter"]) * 0.025)
	for k in mini(count, 600):
		var spot := Vector2(rng.randf_range(bounds.position.x + 1.0, bounds.end.x - 1.0), rng.randf_range(bounds.position.y + 1.0, bounds.end.y - 1.0))
		if spot.length() < plaza_r + 1.0:
			continue
		var clear := true
		for hs in houses:
			if (hs["r"] as Rect2).grow(1.5).has_point(spot):
				clear = false
				break
		if clear:
			for band in paths:
				if Geometry2D.is_point_in_polygon(spot, band) or _edge_dist(spot, band) < 0.8:
					clear = false
					break
		if not clear:
			continue
		var kind: String = TOWN_OUTSIDE[rng.randi_range(0, TOWN_OUTSIDE.size() - 1)]
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(rng.randf() * TAU, 0.01),
			snappedf(rng.randf_range(0.7, 1.4), 0.05), -1, 0, rng.randi_range(0, 99999)])
	scene["spawn"] = [0.0, snappedf(plaza_r - 1.0, 0.05), 0.0]
	return {"scene": scene, "rooms": houses.size(), "wanted": want}


# One house: a roofed room with a door at dp, split in two by an inner wall
# with a doorway when `split`, and furniture.
static func _add_house(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, r: Rect2, dp: Vector2,
		kinds: Array, split: bool) -> void:
	var h: float = o["height"]
	var room := {"p": _arr(Rooms.rect(r.position, r.end)), "cut": 0, "roof": 1 if o["roofs"] else 0,
		"f": 0, "w": 1, "r": 1, "h": h, "b": [0, 1], "g": 0, "y": 0.0}
	if o["style"] != "plain":
		room["st"] = o["style"]
	scene["rooms"].append(room)
	var door_kind := 1 if rng.randf() < float(o["doors"]) else 0
	scene["doors"].append([dp.x, dp.y, door_kind, 0, "", 0.0])
	var inner_door := Vector2.INF
	if split:
		# A wall across the long side, with a doorway; a few tries to keep it
		# clear of the front door.
		var along_x := r.size.x >= r.size.y
		for attempt in 6:
			var cut := snappedf(r.position.x + r.size.x * rng.randf_range(0.35, 0.65), 0.5) if along_x \
				else snappedf(r.position.y + r.size.y * rng.randf_range(0.35, 0.65), 0.5)
			var a := Vector2(cut, r.position.y) if along_x else Vector2(r.position.x, cut)
			var b := Vector2(cut, r.end.y) if along_x else Vector2(r.end.x, cut)
			if a.distance_to(dp) > 1.2 and b.distance_to(dp) > 1.2 and (a.x != dp.x if along_x else a.y != dp.y):
				var line := {"a": [a.x, a.y], "b": [b.x, b.y], "h": h, "w": 1, "bump": [0, 1], "g": 0, "y": 0.0}
				if o["style"] != "plain":
					line["st"] = o["style"]
				scene["lines"].append(line)
				inner_door = (a + b) / 2.0
				scene["doors"].append([inner_door.x, inner_door.y, 1 if rng.randf() < 0.5 else 0, 0, "", 0.0])
				break
	# Furniture, away from the walls and doorways.
	var n := mini(10, int(round(r.get_area() * float(o["clutter"]) * 0.08)))
	for k in n:
		var spot := Vector2(rng.randf_range(r.position.x + 0.8, r.end.x - 0.8), rng.randf_range(r.position.y + 0.8, r.end.y - 0.8))
		if spot.distance_to(dp) < 1.5 or (inner_door != Vector2.INF and spot.distance_to(inner_door) < 1.3):
			continue
		scene["props"].append([kinds[rng.randi_range(0, kinds.size() - 1)], snappedf(spot.x, 0.01), snappedf(spot.y, 0.01),
			snappedf(rng.randi_range(0, 3) * PI / 2.0, 0.01), snappedf(rng.randf_range(0.85, 1.1), 0.05), -1, 0, -1])


# A single house (1 or 2 rooms) centred on 0,0, door on the +z side.
static func _gen_building(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var scene := _empty_scene(o)
	var two: bool = int(o["rooms"]) >= 2
	var w := maxf(_side(o, rng), 3.0)
	var d := maxf(_side(o, rng), 3.0)
	if two and maxf(w, d) < 6.0:
		w = 6.0  # room for two rooms and a doorway between them
	w = snappedf(w, 1.0)
	d = snappedf(d, 1.0)
	var r := Rect2(-w / 2.0, -d / 2.0, w, d)
	var dx := snappedf(rng.randf_range(r.position.x + 1.0, r.end.x - 1.0), 0.5)
	_add_house(scene, o, rng, r, Vector2(dx, r.end.y), THEMES[o["theme"]], two)
	return {"scene": scene, "rooms": 2 if scene["lines"].size() > 0 else 1, "wanted": 2 if two else 1}


static func _rect_hits_circle(r: Rect2, c: Vector2, rad: float) -> bool:
	var q := Vector2(clampf(c.x, r.position.x, r.end.x), clampf(c.y, r.position.y, r.end.y))
	return q.distance_to(c) < rad


# Grid steps -> a softer line (every corner cut a little).
static func _smooth(line: PackedVector2Array) -> PackedVector2Array:
	if line.size() < 3:
		return line
	var out := PackedVector2Array([line[0]])
	for i in range(1, line.size() - 1):
		out.append(line[i - 1].lerp(line[i], 0.75))
		out.append(line[i].lerp(line[i + 1], 0.25))
	out.append(line[line.size() - 1])
	return out
