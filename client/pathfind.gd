extends RefCounted
# Simple grid pathfinding for enemies the DM orders around (A*, 8 directions).
# Squares are walkable if they have a floor (when the scene has floors) and no
# solid object stands on them; a step can't cross a wall, and a diagonal step
# can't cut a corner. Steps cost their length (a diagonal is about 1.4).

const SceneView := preload("res://scene_view.gd")
const Props := preload("res://props.gd")
const MAX_NODES := 6000        # gives up searching after this many squares
const OPEN_RANGE := 60         # without floors: how far from the start it may go
const BODY := 0.3              # an enemy's radius, for solid objects

var view: SceneView
var level := 0.0               # the height paths stay on (levels: no climbing ramps yet)
var blocked := {}              # Vector2i -> true: solid objects (and anything added)
var _walk_cache := {}          # Vector2i -> bool


func _init(v: SceneView, at_level := 0.0) -> void:
	view = v
	level = at_level
	for o in view.props.values():
		var solid: Array = Props.KINDS[o["kind"]]["solid"]
		if solid.size() != 2 or absf(float(o["y"]) - level) > 1.0:
			continue
		var hx := float(solid[0]) * float(o["size"])
		var hz := float(solid[1]) * float(o["size"])
		var reach := ceili(Vector2(hx, hz).length() + BODY)
		var cx := roundi(float(o["x"]))
		var cz := roundi(float(o["z"]))
		for z in range(cz - reach, cz + reach + 1):
			for x in range(cx - reach, cx + reach + 1):
				var local := Vector3(x - float(o["x"]), 0, z - float(o["z"])).rotated(Vector3.UP, -float(o["rot"]))
				var ox := absf(local.x) - hx
				var oz := absf(local.z) - hz
				var d := Vector2(maxf(ox, 0.0), maxf(oz, 0.0)).length() + minf(maxf(ox, oz), 0.0)
				if d < BODY:
					blocked[Vector2i(x, z)] = true


func walkable(c: Vector2i) -> bool:
	if blocked.has(c):
		return false
	if not _walk_cache.has(c):
		# A floor under it (grid square or room) and not standing in a room wall.
		_walk_cache[c] = view.has_floor(Vector2(c.x, c.y), level) and view.wall_clearance(Vector2(c.x, c.y), level) >= BODY
	return _walk_cache[c]


# True if a wall stands on the edge between two side-by-side squares.
func wall_between(a: Vector2i, b: Vector2i) -> bool:
	if view.room_wall_between(Vector2(a.x, a.y), Vector2(b.x, b.y), level):
		return true
	if level > 0.01:
		return false  # grid walls stand on the ground level
	if a.y == b.y:
		return view.walls.has(SceneView.wall_key((a.x + b.x) / 2.0, a.y, "z"))
	return view.walls.has(SceneView.wall_key(a.x, (a.y + b.y) / 2.0, "x"))


func can_step(a: Vector2i, b: Vector2i) -> bool:
	if not walkable(b):
		return false
	var d := b - a
	if d.x == 0 or d.y == 0:
		return not wall_between(a, b)
	# Diagonal: both ways round the corner must be open.
	var p := Vector2i(b.x, a.y)
	var q := Vector2i(a.x, b.y)
	return walkable(p) and walkable(q) and not wall_between(a, p) and not wall_between(p, b) \
		and not wall_between(a, q) and not wall_between(q, b)


# The squares from start (not included) to goal. If the goal can't be reached,
# the path ends at the reachable square closest to it. [] if no step helps.
func find_path(start: Vector2i, goal: Vector2i) -> Array:
	if start == goal:
		return []
	var g := {start: 0.0}
	var came := {}
	var heap: Array = [[_h(start, goal), start]]
	var best := start
	var best_h := _h(start, goal)
	var closed := {}
	var expanded := 0
	while not heap.is_empty() and expanded < MAX_NODES:
		var cur: Vector2i = _pop(heap)[1]
		if closed.has(cur):
			continue
		closed[cur] = true
		expanded += 1
		var h := _h(cur, goal)
		if h < best_h:
			best_h = h
			best = cur
		if cur == goal:
			break
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				if dx == 0 and dz == 0:
					continue
				var n := cur + Vector2i(dx, dz)
				if closed.has(n) or not can_step(cur, n):
					continue
				if view.floors.is_empty() and view.shapes.is_empty() and (absi(n.x - start.x) > OPEN_RANGE or absi(n.y - start.y) > OPEN_RANGE):
					continue
				var cost: float = g[cur] + (1.4142 if dx != 0 and dz != 0 else 1.0)
				if cost < float(g.get(n, INF)):
					g[n] = cost
					came[n] = cur
					_push(heap, [cost + _h(n, goal), n])
	var path := []
	var c := best
	while c != start:
		path.push_front(c)
		c = came[c]
	return path


# The walkable square nearest to `want` (within a few squares) not in `taken`.
func free_near(want: Vector2i, taken: Dictionary, radius := 4) -> Variant:
	for r in radius + 1:
		var options := []
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var c := want + Vector2i(dx, dz)
				if walkable(c) and not taken.has(c):
					options.append(c)
		if not options.is_empty():
			options.sort_custom(func(a, b): return Vector2(a - want).length() < Vector2(b - want).length())
			return options[0]
	return null


static func _h(a: Vector2i, b: Vector2i) -> float:
	var dx := absi(a.x - b.x)
	var dz := absi(a.y - b.y)
	return maxi(dx, dz) + 0.4142 * mini(dx, dz)


# A small binary heap of [priority, item].
static func _push(heap: Array, e: Array) -> void:
	heap.append(e)
	var i := heap.size() - 1
	while i > 0:
		var p := (i - 1) / 2
		if heap[p][0] <= heap[i][0]:
			break
		var t = heap[p]
		heap[p] = heap[i]
		heap[i] = t
		i = p


static func _pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last: Array = heap.pop_back()
	if heap.is_empty():
		return top
	heap[0] = last
	var i := 0
	var n := heap.size()
	while true:
		var l := i * 2 + 1
		var r := l + 1
		var m := i
		if l < n and heap[l][0] < heap[m][0]:
			m = l
		if r < n and heap[r][0] < heap[m][0]:
			m = r
		if m == i:
			break
		var t = heap[m]
		heap[m] = heap[i]
		heap[i] = t
		i = m
	return top
