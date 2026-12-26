extends RefCounted
# Where a creature that moves by itself goes next: the rules bot (behave.js) says what it wants,
# this finds a place for it that it can really get to. Only the clients know the walls.
#   {to: [x, z, y], crowd}               there (crowd: or to a free place beside it)
#   {wander: [x, z, y], radius,          a random place at most `radius` from that point, farther than
#    away: [[x, z, y], ...], within}     `within` from all of `away`
#   {flee: [[x, z, y], ...], within,     away from those, till they are farther than `within`;
#    seen}                               seen: only from those it can see
#   {follow: [x, z, y], lead, keep}      after that one (lead: its key), up to `keep` squares behind (short: no way there)
# With `nd` it opens no doors: shut ones are walls to it.
# The answer: {points: [Vector3, ...]}, empty = it stays; {unseen: true} = it sees none of them.

const Pathfind := preload("res://pathfind.gd")
const TRIES := 8               # random places looked at for one walk
const WAYS := 6                # ways worked out for one flight


static func answer(pf: Pathfind, view, from: Vector3, ask: Dictionary, others: Dictionary) -> Dictionary:
	pf.doors = not ask.get("nd")
	if ask.has("flee"):
		var from_whom := _points(ask["flee"])
		if ask.get("seen"):
			from_whom = from_whom.filter(func(t): return not view.blocks_line(from, t))
			if from_whom.is_empty():
				return {"points": [], "unseen": true}
		return {"points": _flee(pf, from, from_whom, float(ask["within"]), others)}
	if ask.has("follow"):
		return _follow(pf, from, _point(ask["follow"], from.y), float(ask["keep"]), others)
	if ask.has("wander"):
		return {"points": _wander(pf, from, _point(ask["wander"], from.y), float(ask["radius"]), _points(ask.get("away")), float(ask.get("within", 0.0)), others)}
	var to := _point(ask["to"], from.y)
	if ask.get("crowd"):
		var free := pf.places(to, 1, others)
		if not free.is_empty():
			to = free[0]
	return {"points": pf.find(from, to)["points"]}


static func _point(p, y: float) -> Vector3:
	return Vector3(float(p[0]), y if p.size() < 3 or p[2] == null else float(p[2]), float(p[1]))


static func _points(list) -> Array:
	return (list as Array).map(func(p): return _point(p, 0.0)) if list is Array else []


static func _nearest(q: Vector3, list: Array) -> float:
	var d := INF
	for t in list:
		d = minf(d, q.distance_to(t))
	return d


# The way to whom it follows, cut off a little before; farther back while others stand there.
static func _follow(pf: Pathfind, from: Vector3, lead: Vector3, keep: float, others: Dictionary) -> Dictionary:
	var way := pf.find(from, lead)
	var pts: Array = way["points"]
	if not way["reached"]:
		return {"points": pts, "short": true}
	var k := pf._level_at(lead)
	for i in 6:
		pts = _cut(from, pts, keep if i == 0 else Pathfind.SPACE)
		if pts.is_empty() or not Pathfind._crowded(Vector2(pts[-1].x, pts[-1].z), others, k, Pathfind.SPACE * 0.8):
			break
	return {"points": pts}


# A way without its last `far` squares.
static func _cut(from: Vector3, pts: Array, far: float) -> Array:
	var out := pts.duplicate()
	while not out.is_empty():
		var a: Vector3 = out[-2] if out.size() > 1 else from
		var d := Vector2(out[-1].x - a.x, out[-1].z - a.z).length()
		if d > far:
			out[-1] = out[-1].lerp(a, far / d)
			return out
		far -= d
		out.pop_back()
	return out


static func _wander(pf: Pathfind, from: Vector3, centre: Vector3, radius: float, away: Array, within: float, others: Dictionary) -> Array:
	var k := pf._level_at(centre)
	for i in TRIES:
		var q := centre + Vector3(sqrt(randf()) * radius, 0, 0).rotated(Vector3.UP, randf() * TAU)
		if _nearest(q, away) <= within or Pathfind._crowded(Vector2(q.x, q.z), others, k, Pathfind.SPACE):
			continue
		var way := pf.find(from, q, others)
		var pts: Array = way["points"]
		# (behind a wall it goes as near as it can, if that is still in its area)
		if pts.is_empty() or Vector2(pts[-1].x - centre.x, pts[-1].z - centre.z).length() > radius + 0.05 or _nearest(pts[-1], away) <= within:
			continue
		# Not a long way round to a place just behind the wall, unless it is outside its area anyway.
		if float(way["length"]) > radius * 3.0 + maxf(0.0, from.distance_to(centre) - radius) * 3.0:
			continue
		return pts
	return []


static func _flee(pf: Pathfind, from: Vector3, threats: Array, within: float, others: Dictionary) -> Array:
	var now := _nearest(from, threats)
	var far := within * 1.25 + 1.0  # this far from them is far enough
	var push := Vector3.ZERO
	for t in threats:
		var d: Vector3 = from - t
		d.y = 0.0
		push += d / maxf(d.length_squared(), 0.01)
	var start := randf() * TAU if push.length() < 0.001 else atan2(push.z, push.x)
	push = Vector3(cos(start), 0, sin(start))
	var k := pf._level_at(from)
	var open := pf._beyond(from)
	var spots: Array = []  # [how good, place]
	for ring in [far - now, far, far * 2.0]:
		for i in 16:
			var turn: float = start + TAU * i / 16.0
			var q := from + Vector3(cos(turn), 0, sin(turn)) * maxf(ring, 1.0)
			if not (open or pf._beyond(q)):
				q = pf.nearest(q, k)
			var d := _nearest(q, threats)
			if d < now + 0.3:
				continue
			var good := minf(d, far) * 2.0 - from.distance_to(q) * 0.3 + (q - from).normalized().dot(push)
			if Pathfind._crowded(Vector2(q.x, q.z), others, k, Pathfind.SPACE):
				good -= 1.0
			spots.append([good, q])
	spots.sort_custom(func(a, b): return a[0] > b[0])
	var best: Array = []
	var best_d := now + 0.3
	var tried: Array = []
	for s in spots:
		if tried.size() >= WAYS:
			break
		if tried.any(func(t): return t.distance_to(s[1]) < 0.8):
			continue
		tried.append(s[1])
		var pts: Array = pf.find(from, s[1])["points"]
		if pts.is_empty() or _passes(from, pts, threats) < now * 0.7:
			continue  # past the very ones it runs from
		var d := _nearest(pts[-1], threats)
		if d >= far - 0.5:
			return pts
		if d > best_d:
			best_d = d
			best = pts
	return best


# How near a way comes to any of them.
static func _passes(from: Vector3, pts: Array, threats: Array) -> float:
	var d := INF
	var at := from
	for p in pts:
		for t in threats:
			d = minf(d, Geometry3D.get_closest_point_to_segment(t, at, p).distance_to(t))
		at = p
	return d
