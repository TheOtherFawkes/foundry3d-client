extends RefCounted
# Ways for creatures the GM sends somewhere or a script moves, on Godot's built-in
# 2D navigation (NavigationServer2D). Every level of the scene is baked into one
# navigation map, side by side (level i is shifted i * _gap along x). Floors are
# walkable outlines; walls, doors and solid objects are obstructions. What joins the
# parts are links: through every door, and up and down stairs and ramps. A locked
# door's link is on a layer of its own (LOCKED): ways normally leave it out, and one
# search with it says which locked door is in the way. The rules bot opens shut doors
# as a creature reaches them; those that open none (`doors` off) only use what is open now (CLEAR).
# A bake is kept, for every order, until floors, walls, stairs or objects change;
# locking a door only changes its link.
#
#   var pf := Pathfind.new(view)
#   if await pf.ready(get_tree()): var way := pf.find(from, to)

const SceneView := preload("res://scene_view.gd")
const BODY := 0.22             # a creature's radius, a little under a player's: it fits wherever they do
const CELL := 0.01             # navigation cell size: small, or edges in rough caves fall together and part the map
const TRIES := [0.0, 0.003, 0.007, 0.012, 0.02]  # Godot can't always divide a cave's floor up, and then makes nothing: again with a hair less
const SMALLEST := 4.0          # squares: parts this small aren't divided further when that fails
const OPEN_RANGE := 60.0       # the ground storey is open ground this far around everything
const DOOR_OUT := 0.4          # a door's link ends this far to each side of the wall
const STAIR_OUT := 0.6         # a stair's link starts this far beyond the foot and the top
const LINK_REACH := 0.5        # how far a link's end may be from the walkable area
const SPACE := 0.8             # how close a creature may stop to another one or a player
const RING := 0.9              # places to stop at are looked for in rings this far apart
const AROUND := 0.7            # one that stands in the way is passed at this distance
const OPEN := 1                # navigation layers: everything but locked doors,
const LOCKED := 2              # locked doors,
const CLEAR := 4               # everything but shut doors
const SHEETS := SceneView.Carved.SHEETS  # levels from here on are floors in carved caves (carved_ways.gd)
const CarvedWays := preload("res://carved_ways.gd")
const HollowWays := preload("res://hollow_ways.gd")

# The current bake, shared by all orders.
static var _map := RID()
static var _regions: Array = []
static var _links := {}        # link -> {a, b: map points, pts: [Vector3 from a to b], door: key or "", layers}
static var _state := 0         # the scene it was made for (_scene_state)
static var _sig := 0           # the outlines and links it was made from
static var _baking := false
static var _levels: Array = [] # level heights, in map order
static var _gap := 100.0
static var _land := Rect2()      # the ground storey's part of the map; beyond it is nothing but open land
static var _storeys: Array = []  # [lowest, highest] floor heights walked as one level

var view: SceneView
var doors := true              # false: for a creature that opens none, a shut one is a wall
static var _caves: HollowWays   # kept from order to order, as the bake is
var _own := {}                 # room or line -> its level (_level_of_wall)


func _init(v: SceneView) -> void:
	view = v
	if _caves == null or _caves.rock != view.rock:
		_caves = HollowWays.new(view.hollow)


# ---------------- Levels ----------------

# Floors a body steps between without stairs (SceneView.STEP_UP apart or less,
# like a house floor a little above the ground) are one level.
func _find_storeys() -> void:
	_storeys = []
	var ys := {0.0: true}
	for sh in view.shapes + view.grounds:
		if not view._on_terrain(float(sh["y"])):
			ys[snappedf(float(sh["y"]), 0.01)] = true
	var heights: Array = ys.keys()
	heights.sort()
	for y in heights:
		if not _storeys.is_empty() and y - float(_storeys[-1][1]) <= SceneView.STEP_UP:
			_storeys[-1][1] = y
		else:
			_storeys.append([y, y])


# The level of something at p, height y. Whatever stands on the terrain is on level
# 0, at any height; a floor above another floor there is a level of its own.
func _key(p: Vector2, y: float) -> float:
	if view._on_terrain(y):
		if y < -0.01 and view.terrain.height_at(p.x, p.y) - y > SceneView.HEAD_ROOM:
			return snappedf(y, 0.01)  # under the ground
		for sh in view.shapes:
			if float(sh["y"]) < -0.01 and (not view._on_terrain(float(sh["y"])) or view._buried(sh)):
				continue  # a cellar: what stands on the ground above it is on the ground storey all the same
			if float(sh["y"]) < y - SceneView.STEP_UP and SceneView.Rooms.inside([sh], p):
				return snappedf(y, 0.01)
		return 0.0
	var best := 0.0
	for s in _storeys:
		if y >= float(s[0]) - 0.01:
			best = float(s[0])
	return best


# The level a body at q stands on: that of the highest floor its feet can be on.
func _level_at(q: Vector3) -> float:
	var at := Vector2(q.x, q.z)
	var cave := _caves.sheet_at(at, q.y)
	if cave >= 0:
		return SHEETS + cave
	var best := -INF
	for sh in view.shapes + view.grounds:
		var y := float(sh["y"])
		if y > best and y <= q.y + SceneView.STEP_UP and SceneView.Rooms.inside([sh], at):
			best = y
	if best < -0.01 and best > -INF:
		var ground: float = view.terrain.height_at(at.x, at.y)
		if best < ground - 0.01 and q.y + SceneView.STEP_UP >= ground:
			return 0.0  # on the ground over a cellar
	return _key(at, best) if best > -INF else 0.0


# The level of a merged room or a ground (by a point inside it).
func _shape_key(sh: Dictionary) -> float:
	var y := float(sh["y"])
	if not view._on_terrain(y):
		return _key(Vector2.ZERO, y)
	var tris := Geometry2D.triangulate_polygon(sh["outer"])
	var p: Vector2 = sh["outer"][0]
	if tris.size() >= 3:
		p = (sh["outer"][tris[0]] + sh["outer"][tris[1]] + sh["outer"][tris[2]]) / 3.0
	return _key(p, y)


# The level of wall segment i: that of the room it belongs to.
func _wall_key(i: int) -> float:
	var y := float(view._seg_y[i])
	if not view._on_terrain(y):
		return _key(Vector2.ZERO, y)
	var id := "%s %s" % view._seg_room[i]
	if not _own.has(id):
		var a: Vector2 = view.segments[i][0]
		var b: Vector2 = view.segments[i][1]
		var n := (b - a).orthogonal().normalized() * 0.15
		_own[id] = maxf(_key((a + b) / 2.0 + n, y), _key((a + b) / 2.0 - n, y))
	return _own[id]


# The height of the ground at p on level k: its highest floor there, else the terrain.
func _floor_y(p: Vector2, k: float) -> float:
	if k >= SHEETS:
		return _caves.floor_of(int(k - SHEETS), p)
	var best := -INF
	for sh in view.shapes + view.grounds:
		var y := float(sh["y"])
		if y > best and SceneView.Rooms.inside([sh], p) and _key(p, y) == k:
			best = y
	if k == 0.0 and not SceneView.Rooms.inside(view._terrain_shapes(), p):
		best = view.terrain.height_at(p.x, p.y)
	if best == -INF:
		best = k
	for r in view.ramps:  # low steps and ramps are walked over
		if _low_ramp(r):
			var t := SceneView._ramp_t(r, p)
			if t >= 0.0 and absf(SceneView._ramp_height(r, t) - best) <= SceneView.STEP_UP:
				best = maxf(best, SceneView._ramp_height(r, t))
	return best


# ---------------- The map ----------------

# Makes the map if the scene changed since the last time, and waits until it can be
# used. False if there is nothing to walk on. shut: someone who opens no doors is asked for too.
func ready(tree: SceneTree, shut := false) -> bool:
	while _baking or view.scene_loading or view._rebuild_queued:
		await tree.process_frame
	if not view.hollow.is_empty():
		_baking = true
		await _caves.update(tree)
		_baking = false
	var state := _scene_state()
	if not _map.is_valid() or state != _state:
		_baking = true
		await _update(tree)
		_state = state
		_baking = false
	var locked := {}
	for i in view.doors.size():
		var dk := view.door_key(i)
		if bool(view.door_locks.get(dk, view.door_info[i].get("lock", false))) and not view.door_open.has(dk):
			locked[dk] = true
	var changed := false
	for l in _links:
		var d: String = _links[l]["door"]
		if d == "":
			continue
		# (which doors stand open only matters to those who open none: nobody else waits for it)
		var clear := (CLEAR if view.door_open.has(d) else 0) if shut else int(_links[l]["layers"]) & CLEAR
		var layers := LOCKED if locked.has(d) else OPEN | clear
		if layers != _links[l]["layers"]:
			_links[l]["layers"] = layers
			NavigationServer2D.link_set_navigation_layers(l, layers)
			changed = true
	if changed:
		await _synced(tree)
	return NavigationServer2D.map_get_iteration_id(_map) > 0


# Changes whenever floors, walls, stairs, objects or the ground do.
func _scene_state() -> int:
	var parts: Array = [view.get_instance_id(), view._build_gen, view.hollow.rev, view.shapes_known, view.walls.keys(),
			view.terrain.origin, view.terrain.w, view.terrain.heights]
	var list := PackedFloat32Array()
	for id in view.props:
		var o: Dictionary = view.props[id]
		list.append_array([id, o["x"], o["y"], o["z"], o["rot"], o["size"], o.get("v", 1.0), o.get("b", -1), str(o["kind"]).hash() % 1000003])
	parts.append(list)
	return parts.hash()


# Bakes anew if what creatures can walk on really changed.
func _update(tree: SceneTree) -> void:
	_find_storeys()
	var keys := {0.0: true}
	for sh in view.shapes + view.grounds:
		keys[_shape_key(sh)] = true
	for i in _caves.sheets.size() if not view.hollow.is_empty() else 0:
		keys[SHEETS + i] = true
	var list: Array = keys.keys()
	list.sort()
	if not view.hollow.is_empty():
		await _caves.block(tree, list.filter(func(k): return k < SHEETS))
	var src := _sources(list)
	var links := _find_links()
	var sig := [list, src, links].hash()
	if _map.is_valid() and sig == _sig:
		return
	await _bake(tree, list, src, links)
	_sig = sig


# Waits until the navigation server has taken in the last changes.
func _synced(tree: SceneTree) -> void:
	var was := NavigationServer2D.map_get_iteration_id(_map)
	for i in 60:
		await tree.physics_frame
		if NavigationServer2D.map_get_iteration_id(_map) != was:
			return


func _bake(tree: SceneTree, list: Array, src: Array, links: Array) -> void:
	for r in _regions + _links.keys():
		NavigationServer2D.free_rid(r)
	_regions = []
	_links = {}
	if _map.is_valid():
		NavigationServer2D.free_rid(_map)
	_levels = list
	var all := Rect2()
	for s in src:
		for o in s[0] + s[1]:
			for p in o:
				all = all.expand(p)
	_gap = ceilf(maxf(absf(all.position.x), absf(all.end.x)) * 2.0) + 20.0
	_map = NavigationServer2D.map_create()
	NavigationServer2D.map_set_cell_size(_map, CELL)
	NavigationServer2D.map_set_link_connection_radius(_map, LINK_REACH)
	NavigationServer2D.map_set_use_async_iterations(_map, false)  # all of it ready after one update
	NavigationServer2D.map_set_active(_map, true)
	for i in list.size():
		var shift := Vector2(i * _gap, 0)
		var data := NavigationMeshSourceGeometryData2D.new()
		for o in src[i][0]:
			data.add_traversable_outline(_moved(o, shift))
		for o in src[i][1]:
			data.add_obstruction_outline(_moved(o, shift))
		var wide := 0.0 if _is_model(list[i]) else BODY
		var poly := await _divide(tree, data, Rect2(), wide)
		if poly.get_polygon_count() > 0 or src[i][0].is_empty():
			_add_region(poly)
			continue
		# Not with a hair less either (big land with many trees): piece by piece.
		NavigationServer2D.map_set_edge_connection_margin(_map, 2.0 * CELL)
		var box := Rect2(src[i][0][0][0], Vector2.ZERO)
		for o in src[i][0]:
			for p in o:
				box = box.expand(p)
		box.position += shift
		var parts: Array = _quarters(box.grow(1.0))
		while not parts.is_empty():
			var part: Rect2 = parts.pop_back()
			poly = await _divide(tree, data, part, wide)
			if poly.get_polygon_count() > 0:
				_add_region(poly)
			elif part.size.x > SMALLEST:  # (nothing to walk on there, or it failed again)
				parts.append_array(_quarters(part))
	for l in links:
		var link := NavigationServer2D.link_create()
		var a := _on_map(l["pts"][0], l["ka"])
		var b := _on_map(l["pts"][-1], l["kb"])
		NavigationServer2D.link_set_map(link, _map)
		NavigationServer2D.link_set_bidirectional(link, true)
		NavigationServer2D.link_set_start_position(link, a)
		NavigationServer2D.link_set_end_position(link, b)
		NavigationServer2D.link_set_navigation_layers(link, OPEN | CLEAR)
		_links[link] = {"a": a, "b": b, "pts": l["pts"], "door": l["door"], "layers": OPEN | CLEAR}
	await _synced(tree)


func _add_region(poly: NavigationPolygon) -> void:
	var region := NavigationServer2D.region_create()
	NavigationServer2D.region_set_use_async_iterations(region, false)
	NavigationServer2D.region_set_map(region, _map)
	NavigationServer2D.region_set_navigation_layers(region, OPEN | CLEAR)
	NavigationServer2D.region_set_navigation_polygon(region, poly)
	_regions.append(region)


# A floor of the scene's 3D model, whose outlines are in by a body's width already?
static func _is_model(k: float) -> bool:
	return k >= SHEETS and _caves.is_model(int(k - SHEETS))


# The walkable floor of a level, or of the part of it in `part`; without polygons if Godot can't make it.
func _divide(tree: SceneTree, data: NavigationMeshSourceGeometryData2D, part: Rect2, wide: float) -> NavigationPolygon:
	var poly: NavigationPolygon
	for less in TRIES if part.has_area() else TRIES.slice(0, 2):
		poly = NavigationPolygon.new()
		poly.agent_radius = maxf(wide - less, 0.0)
		poly.cell_size = CELL
		if part.has_area():  # with a border that is cut off again, or a gap as wide as a body stays between parts
			poly.border_size = 1.0
			poly.baking_rect = part.grow(1.0)
		NavigationServer2D.bake_from_source_geometry_data_async(poly, data)
		while NavigationServer2D.is_baking_navigation_polygon(poly):
			await tree.process_frame
		if poly.get_polygon_count() > 0:
			break
	return poly


static func _quarters(r: Rect2) -> Array:
	var half := (r.size / 2.0).snappedf(CELL)
	var out := []
	for x in 2:
		for y in 2:
			out.append(Rect2(r.position + half * Vector2(x, y), r.size - half if x + y == 2 else Vector2(r.size.x - half.x if x == 1 else half.x, r.size.y - half.y if y == 1 else half.y)))
	return out


# Per level: [walkable outlines, obstruction outlines]. Outlines turn one way, holes
# in them the other.
func _sources(list: Array) -> Array:
	var out: Array = []
	var g := list.find(0.0)  # the ground storey.
	for k in list:
		out.append([[], []])
	var floors_of: Array = []  # per level: the outlines that have a floor
	for k in list:
		floors_of.append([])
	var holes: Array = []      # per level: [hole, the outline it is in]
	for k in list:
		holes.append([])
	for sh in view.shapes + view.grounds:
		var i := list.find(_shape_key(sh))
		floors_of[i].append(sh["outer"])
		for h in sh["holes"]:
			holes[i].append([h, sh["outer"]])
	# The ground storey is ground everywhere.
	var land := _open_land()
	_land = SceneView.Areas.bbox(land).grow(-1.0)
	out[g][0].append(_ring(land))
	holes[g] = []
	for i in list.size():
		if i != g:
			for o in floors_of[i]:
				out[i][0].append(_ring(o))
		# A hole counts where no other floor lies in it.
		for h in holes[i]:
			var left: Array = [_ring(h[0])]
			for o in floors_of[i]:
				if is_same(o, h[1]) or not _bounds(o).intersects(_bounds(h[0])):
					continue
				var next: Array = []
				for q in left:
					# (what turns the other way is a floor in the hole already)
					next.append_array([q] if Geometry2D.is_polygon_clockwise(q) else Geometry2D.clip_polygons(q, o))
				left = next
			out[i][1].append_array(left)
	# Carved caves: their floors, and for those outside the rock round them.
	for i in list.size():
		if float(list[i]) >= SHEETS:
			for l in _caves.outlines[int(list[i] - SHEETS)]:
				out[i][1 if CarvedWays.is_hole(l) else 0].append(_ring(l))
		elif not view.hollow.is_empty():
			for l in _caves.blocked(list[i]):
				out[i][1].append(_ring(l))
	# Walls: room and line walls with their doors, and old grid walls.
	var half := SceneView.WALL_THICK / 2.0
	for i in view.segments.size():
		var wk := _wall_key(i)
		var box := _box(view.segments[i][0], view.segments[i][1], half, half)
		for j in list.size():
			var k: float = list[j]
			# (a wall higher than its storey stands on the next one too)
			if wk == k or (wk < k and k < SHEETS and view._seg_meets(i, k) and _wall_reaches(i, k)) or (k >= SHEETS and _wall_in(i, k)):
				out[j][1].append(_wider(box) if _is_model(k) else box)
	for w in view.walls.values():
		var c := Vector2(float(w["x"]), float(w["z"]))
		var d := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
		out[g][1].append(_box(c - d, c + d, half, half))
	var flat: bool = view.terrain.top == view.terrain.bottom
	# Solid objects: boxes turned with the object.
	for o in view.props.values():
		var solid: Array = view.solid_of(o)
		if solid.is_empty():
			continue
		var at := SceneView.solid_middle(o, solid)
		var oy := float(o["y"])
		var pk := _key(at, oy)
		var foot := oy + float(o.get("h", 0.0))
		var cave := _caves.sheet_at(at, foot)
		var side := Vector2(cos(float(o["rot"])), -sin(float(o["rot"]))) * float(solid[0]) * float(o["size"])
		var on := {}  # the parts of a cave's floor it stands on: it may stand where two meet
		if cave >= 0:
			on[int(SHEETS) + cave] = true
			var deep := side.orthogonal().normalized() * (float(solid[1]) * float(o["size"]) + BODY)
			var wide := side + side.normalized() * BODY
			for q in [at + wide, at - wide, at + deep, at - deep, at + wide + deep, at + wide - deep, at - wide + deep, at - wide - deep]:
				var part := _caves.sheet_at(q, foot)
				if part >= 0:
					on[int(SHEETS) + part] = true
		var box := _box(at - side, at + side, float(solid[1]) * float(o["size"]), 0.0)
		for j in list.size():
			if on.has(int(list[j])) or cave < 0 and list[j] == pk or cave < 0 and absf(oy - float(list[j])) <= 1.2 and (flat or not view._on_terrain(oy)):
				out[j][1].append(_wider(box) if _is_model(list[j]) else box)
	# Stairs and ramps to another level: only their links lead over them.
	for r in view.ramps:
		if _low_ramp(r):
			continue
		var a: Vector2 = r["a"]
		var b: Vector2 = r["b"]
		var low := a if float(r["y0"]) < float(r["y1"]) else b
		var j := list.find(_level_at(Vector3(low.x, minf(r["y0"], r["y1"]), low.y)))
		if j < 0:
			continue
		# (floating ones are open below from where there is head room)
		var part := 1.0
		if not r["fill"]:
			part = minf(1.0, (SceneView.HEAD_ROOM + SceneView.Stairs.UNDER) / absf(float(r["y1"]) - float(r["y0"])))
		if r["k"] != "spiral":
			out[j][1].append(_box(low, low.lerp(b if low == a else a, part), float(r["w"]) / 2.0, 0.0))
		elif part >= 1.0:
			out[j][1].append(_ring(SceneView.Rooms.circle(a, b)))
		else:
			var turn := part * TAU * (1.0 if low == a else -1.0)
			var sector := PackedVector2Array([a])
			for i in 25:
				sector.append(a + (b - a).rotated(turn * i / 24.0))
			out[j][1].append(_ring(sector))
			var post := (b - a).normalized() * SceneView.Stairs.post(a.distance_to(b))
			out[j][1].append(_ring(SceneView.Rooms.circle(a, a + post)))
	return out


# ... for floors that are in by a body's width already, what stands on them is as much wider.
static func _wider(o: PackedVector2Array) -> PackedVector2Array:
	var out := Geometry2D.offset_polygon(o, BODY, Geometry2D.JOIN_MITER)
	return _ring(out[0]) if not out.is_empty() else o


# Does wall i stand in this part of a carved cave?
func _wall_in(i: int, k: float) -> bool:
	for t in [0.02, 0.5, 0.98]:
		var p: Vector2 = view.segments[i][0].lerp(view.segments[i][1], t)
		if _caves.sheet_at(p, view._seg_y[i]) == int(k - SHEETS):
			return true
	return false


# Does wall i stand up through the floor of level k beside it? (Houses on hills: their storeys are one
# level although some lie a little higher, and the walls below end at the higher floor.)
func _wall_reaches(i: int, k: float) -> bool:
	var a: Vector2 = view.segments[i][0]
	var b: Vector2 = view.segments[i][1]
	var n := (b - a).orthogonal().normalized() * 0.15
	return view._seg_meets(i, maxf(_floor_y((a + b) / 2.0 + n, k), _floor_y((a + b) / 2.0 - n, k)))


# Low enough to step on from any side.
static func _low_ramp(r: Dictionary) -> bool:
	return absf(float(r["y1"]) - float(r["y0"])) <= SceneView.STEP_UP


# Open land on the ground storey: around everything in the scene, on whole 64 m steps.
func _open_land() -> PackedVector2Array:
	var r := Rect2()
	for sh in view.shapes + view.grounds:
		for p in sh["outer"]:
			r = r.expand(p)
	for sg in view.segments:
		r = r.expand(sg[0]).expand(sg[1])
	for o in view.props.values():
		r = r.expand(Vector2(float(o["x"]), float(o["z"])))
	for w in view.walls.values():
		r = r.expand(Vector2(float(w["x"]), float(w["z"])))
	r = r.merge(view.terrain.box())
	if not view.hollow.is_empty():
		for b: AABB in [view.rock._box, view.hull.box()]:
			if b.has_surface():
				r = r.merge(Rect2(b.position.x, b.position.z, b.size.x, b.size.z))
	r = r.grow(OPEN_RANGE)
	var a := (r.position / 64.0).floor() * 64.0
	var b := (r.end / 64.0).ceil() * 64.0
	return PackedVector2Array([a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)])


const HASH := 4.0

# What stops walking, by the squares it stands in: Vector2i -> [[middle, half its size, turn, foot], ...].
func _solids() -> Dictionary:
	var out := {}
	for o in view.props.values():
		var solid: Array = view.solid_of(o)
		if solid.is_empty():
			continue
		var at := SceneView.solid_middle(o, solid)
		var half := Vector2(solid[0], solid[1]) * float(o["size"])
		var far := Vector2.ONE * (half.length() + BODY)
		var low := Vector2i(((at - far) / HASH).floor())
		var high := Vector2i(((at + far) / HASH).floor())
		for x in range(low.x, high.x + 1):
			for z in range(low.y, high.y + 1):
				out.get_or_add(Vector2i(x, z), []).append([at, half, float(o["rot"]), float(o["y"]) + float(o.get("h", 0.0))])
	return out


# Whether one of them is in a body's way straight from a to b.
func _stands_in(solids: Dictionary, a: Vector3, b: Vector3) -> bool:
	var n := maxi(1, ceili(a.distance_to(b) / 0.1))
	for i in n + 1:
		var p := a.lerp(b, float(i) / n)
		var q := Vector2(p.x, p.z)
		for s in solids.get(Vector2i((q / HASH).floor()), []):
			if absf(s[3] - p.y) < 1.2 and ((q - s[0]).rotated(s[2]).abs() - s[1]).max(Vector2.ZERO).length() < BODY + 0.05:
				return true
	return false


# What joins the parts: [{pts: [Vector3, ...], ka, kb: levels of both ends, door: key or ""}].
func _find_links() -> Array:
	var out: Array = []
	var solids := _solids() if not view.hollow.is_empty() else {}
	for l in _caves.links + _caves.mouths(_way_over) if not view.hollow.is_empty() else []:
		if _stands_in(solids, l[0], l[2]):
			var short: Array = (l[5] if l.size() > 5 else []).filter(func(s): return not _stands_in(solids, s[0], s[1]))
			if short.is_empty():
				continue
			l = [short[0][0], l[1], short[0][1], l[3], ""]
		var ka: float = SHEETS + l[1]
		var kb: float = SHEETS + l[3] if l[3] >= 0 else _level_at(l[2])
		if ka != kb:
			out.append({"pts": [l[0], l[2]], "ka": ka, "kb": kb, "door": l[4] if l.size() > 4 else ""})
	for i in view.segments.size():
		if view._seg_door[i] == "":
			continue
		var a: Vector2 = view.segments[i][0]
		var b: Vector2 = view.segments[i][1]
		var mid := (a + b) / 2.0
		var n := (b - a).orthogonal().normalized() * DOOR_OUT
		var k := _wall_key(i)
		var ka := k
		var kb := k
		var y := float(view._seg_y[i])
		for side in 2 if not view.hull.is_empty() else 0:  # (a floor of the model on one side or both)
			var on := _caves.sheet_at(mid + (n if side else -n), y)
			if on >= 0 and _caves.is_model(on):
				if side:
					kb = SHEETS + on
				else:
					ka = SHEETS + on
		var pts := [_place(mid - n, ka), _place(mid + n, kb)]
		if _way_over(pts) != null:
			out.append({"pts": pts, "ka": ka, "kb": kb, "door": view._seg_door[i]})
	for r in view.ramps:
		if _low_ramp(r):
			continue
		var pts := _ramp_points(r)
		var foot: Vector3 = pts[0]
		var top: Vector3 = pts[-1]
		var door = _way_over(pts)
		if door == null:
			continue  # a wall across it
		var ka := _level_at(foot)
		var kb := _level_at(top)
		foot.y = _floor_y(Vector2(foot.x, foot.z), ka)
		top.y = _floor_y(Vector2(top.x, top.z), kb)
		pts[0] = foot
		pts[-1] = top
		out.append({"pts": pts, "ka": ka, "kb": kb, "door": door})
	return out


func _place(p: Vector2, k: float) -> Vector3:
	return Vector3(p.x, _floor_y(p, k), p.y)


# Over stair or ramp r, from before its foot to beyond its top.
static func _ramp_points(r: Dictionary) -> Array:
	var a: Vector2 = r["a"]
	var b: Vector2 = r["b"]
	var y0 := float(r["y0"])
	var y1 := float(r["y1"])
	if r["k"] != "spiral":
		var dir := (b - a).normalized()
		var p := a - dir * STAIR_OUT
		var q := b + dir * STAIR_OUT
		return [Vector3(p.x, y0, p.y), Vector3(a.x, y0, a.y), Vector3(b.x, y1, b.y), Vector3(q.x, y1, q.y)]
	# Round the centre, on and off where the first and last step meet.
	var rad := a.distance_to(b)
	var start := (b - a).angle()
	var out: Array = []
	var off := a + Vector2.from_angle(start) * (rad + STAIR_OUT)
	out.append(Vector3(off.x, y0, off.y))
	for i in 13:
		var t := lerpf(0.01, 0.99, i / 12.0)
		var on := a + Vector2.from_angle(start + t * TAU) * rad * 0.65
		out.append(Vector3(on.x, lerpf(y0, y1, t), on.y))
	out.append(Vector3(off.x, y1, off.y))
	return out


# The door on the way over a stair, "" if there is none, null if a wall is in the way.
func _way_over(pts: Array) -> Variant:
	var door := ""
	for n in range(1, pts.size()):
		var a := Vector2(pts[n - 1].x, pts[n - 1].z)
		var b := Vector2(pts[n].x, pts[n].z)
		for i in view._segs_near(Rect2(a, Vector2.ZERO).expand(b)):
			var c = Geometry2D.segment_intersects_segment(a, b, view.segments[i][0], view.segments[i][1])
			if c == null:
				continue
			var t: float = a.distance_to(c) / maxf(a.distance_to(b), 0.01)
			if not view._seg_meets(i, lerpf(pts[n - 1].y, pts[n].y, t)):
				continue
			if view._seg_door[i] == "":
				return null
			door = view._seg_door[i]
	return door


static func _bounds(o: PackedVector2Array) -> Rect2:
	var r := Rect2(o[0], Vector2.ZERO)
	for p in o:
		r = r.expand(p)
	return r


# The outline turning the one way all of them do here.
static func _ring(o: PackedVector2Array) -> PackedVector2Array:
	if not Geometry2D.is_polygon_clockwise(o):
		return o
	var out := o.duplicate()
	out.reverse()
	return out


static func _moved(o: PackedVector2Array, shift: Vector2) -> PackedVector2Array:
	return Transform2D(0.0, shift) * o


# A box along a..b, `half` to each side, reaching `ext` past both ends.
static func _box(a: Vector2, b: Vector2, half: float, ext: float) -> PackedVector2Array:
	var d := (b - a).normalized()
	var n := Vector2(-d.y, d.x) * half
	var e := d * ext
	return _ring(PackedVector2Array([a - e - n, b + e - n, b + e + n, a - e + n]))


# ---------------- Ways ----------------

# The map's place of a point on the ground, on level k.
static func _on_map(p, k: float) -> Vector2:
	var q := Vector2(p.x, p.z) if p is Vector3 else p as Vector2
	return q + Vector2(maxi(_levels.find(k), 0) * _gap, 0)


# A map point as a place in the scene.
func _from_map(m: Vector2) -> Vector3:
	var i := clampi(roundi(m.x / _gap), 0, _levels.size() - 1)
	return _place(m - Vector2(i * _gap, 0), _levels[i])


# The nearest place to q on level k where a body can stand.
func nearest(q: Vector3, k: float) -> Vector3:
	return _from_map(NavigationServer2D.map_get_closest_point(_map, _on_map(q, k)))


# The way from one place to another:
#   points   what to walk along (Vector3, without the start); stairs and floors at their height
#   length   how far that is on the ground
#   reached  whether it ends at `to` (else it ends as near as there is a way)
#   locked   key of the door that is in the way (locked, or shut for one who opens none), "" if
#            it isn't one: then it ends in front of that door
# around: Vector2 -> level of those who stand still; they are walked round where there is room.
func find(from: Vector3, to: Vector3, around := {}) -> Dictionary:
	# Beyond the map a way goes straight, to or from the map's edge.
	var last := to
	var out := _beyond(from)
	if _beyond(to):
		var a := Vector2(from.x, from.z)
		var b := Vector2(to.x, to.z)
		if out and Geometry2D.intersect_polyline_with_polygon([a, b], SceneView.Rooms.rect(_land.position, _land.end)).is_empty():
			return {"points": [to], "length": a.distance_to(b), "reached": true, "locked": ""}
		to = _to_edge(to)
	var first := from
	if out:
		from = _to_edge(from)
	var goal := NavigationServer2D.map_get_closest_point(_map, _on_map(to, _level_at(to)))
	var best := _best(from, goal, false)
	if not best["reached"]:
		var through := _best(from, goal, true)
		if through["reached"]:
			best = through
			best["points"] = best["points"].slice(0, best["cut"])
			best["reached"] = false
	if not around.is_empty():
		_walk_round(best, from, around)
	if out:
		best["points"].push_front(from)
	if best["reached"] and last != to:
		best["points"].append(last)
	best["length"] = 0.0
	var at := first
	for p in best["points"]:
		best["length"] += Vector2(p.x - at.x, p.z - at.z).length()
		at = p
	return best


func _beyond(p: Vector3) -> bool:
	return not _land.has_point(Vector2(p.x, p.z)) and _level_at(p) == 0.0


func _to_edge(p: Vector3) -> Vector3:
	var q := Vector2(p.x, p.z).clamp(_land.position, _land.end)
	return _place(q, 0.0)


func _best(from: Vector3, goal: Vector2, through_locked: bool) -> Dictionary:
	var best := {}
	for s in _starts(from):
		var way := _search(s, goal, through_locked)
		if best.is_empty() or (way["reached"] and not best["reached"]) \
				or (way["reached"] == best["reached"] and way["length"] < best["length"]):
			best = way
	return best


# Where a way from `from` can begin: there, or at either end of the stair it stands on.
func _starts(from: Vector3) -> Array:
	var p := Vector2(from.x, from.z)
	for l in _links:
		var pts: Array = _links[l]["pts"]
		if pts.size() < 4:
			continue  # a door
		for i in range(1, pts.size() - 2):
			var a := Vector2(pts[i].x, pts[i].z)
			var b := Vector2(pts[i + 1].x, pts[i + 1].z)
			var c := Geometry2D.get_closest_point_to_segment(p, a, b)
			var t := a.distance_to(c) / maxf(a.distance_to(b), 0.01)
			var y := lerpf(pts[i].y, pts[i + 1].y, t)
			if c.distance_to(p) > 0.6 or absf(y - from.y) > 0.4 or (i == 1 and t < 0.02) or (i == pts.size() - 3 and t > 0.98):
				continue
			var down: Array = pts.slice(0, i + 1)
			down.reverse()
			return [[_links[l]["a"], down, from], [_links[l]["b"], pts.slice(i + 1), from]]
	return [[_on_map(from, _level_at(from)), [], from]]


# start: [map point, places to pass before it, where the body is].
func _search(start: Array, goal: Vector2, through_locked: bool) -> Dictionary:
	var ask := NavigationPathQueryParameters2D.new()
	ask.map = _map
	ask.start_position = start[0]
	ask.target_position = goal
	ask.navigation_layers = OPEN | LOCKED | CLEAR if through_locked else _mine()
	ask.path_search_max_polygons = 0  # search the whole map, however big
	ask.path_search_max_distance = 0.0
	var res := NavigationPathQueryResult2D.new()
	NavigationServer2D.query_path(ask, res)
	var pts: Array = (start[1] as Array).duplicate()
	var locked := ""
	var cut := 0  # points up to that door
	var last: Vector2 = start[0]
	for i in res.path.size():
		var m: Vector2 = res.path[i]
		var over = _link_between(last, m, res.path_rids[i]) if i > 0 else null
		if over == null and i > 0:
			over = _link_between(last, m, res.path_rids[i - 1])
		if over != null:
			var l: Dictionary = _links[over[0]]
			var on: Array = l["pts"].duplicate()
			if over[1]:
				on.reverse()
			if not (l["layers"] & _mine()) and locked == "":
				locked = l["door"]
				cut = pts.size() + 1
			pts.append_array(on)
		else:
			# Over a cave's floor in short steps: it goes up and down on the way.
			var level := clampi(roundi(m.x / _gap), 0, _levels.size() - 1)
			if i > 0 and float(_levels[level]) >= SHEETS and roundi(last.x / _gap) == level:
				var n := ceili(last.distance_to(m) / 0.5)
				for k in range(1, n):
					pts.append(_from_map(last.lerp(m, float(k) / n)))
			elif i > 0 and absf(float(_levels[level])) < 0.01 and view.terrain != null and roundi(last.x / _gap) == level:
				# Over hills too, but only where they aren't as high as a straight line: the turn's movement goes by height
				# (difficult ground).
				var a := _from_map(last)
				var b := _from_map(m)
				var n := ceili(last.distance_to(m) / 0.5)
				for k in range(1, n):
					var p := _from_map(last.lerp(m, float(k) / n))
					if absf(p.y - lerpf(a.y, b.y, float(k) / n)) > 0.3:
						pts.append(p)
			pts.append(_from_map(m))
		last = m
	# Without points on the spot, and measured.
	var out: Array = []
	var at: Vector3 = start[2]
	var length := 0.0
	var out_cut := 0
	for i in pts.size():
		if i == cut:
			out_cut = out.size()
		var p: Vector3 = pts[i]
		var d := Vector2(p.x - at.x, p.z - at.z).length()
		if d < 0.02:
			continue
		length += d
		out.append(p)
		at = p
	return {"points": out, "length": length, "reached": last.distance_to(goal) < 0.1, "locked": locked, "cut": out_cut}


# [link, backwards] if a step from a to b on the map goes over link `rid`, else null.
static func _link_between(a: Vector2, b: Vector2, rid: RID) -> Variant:
	if not _links.has(rid):
		return null
	var l: Dictionary = _links[rid]
	if a.distance_to(l["a"]) < 0.1 and b.distance_to(l["b"]) < 0.1:
		return [rid, false]
	if a.distance_to(l["b"]) < 0.1 and b.distance_to(l["a"]) < 0.1:
		return [rid, true]
	return null


# The doors it can go through.
func _mine() -> int:
	return OPEN if doors else CLEAR


# Whether a body can go straight from a to b on level k.
func _clear(a: Vector2, b: Vector2, k: float) -> bool:
	var ma := _on_map(a, k)
	var mb := _on_map(b, k)
	if NavigationServer2D.map_get_closest_point(_map, mb).distance_to(mb) > 0.05 \
			or NavigationServer2D.map_get_closest_point(_map, ma).distance_to(ma) > 0.05:
		return false
	var way := NavigationServer2D.map_get_path(_map, ma, mb, true, _mine())
	var length := 0.0
	for i in range(1, way.size()):
		length += way[i - 1].distance_to(way[i])
	return length < ma.distance_to(mb) + 0.02


# Bends `way` round those who stand in it, where there is room beside them.
func _walk_round(way: Dictionary, from: Vector3, around: Dictionary) -> void:
	var out: Array = []
	var at := from
	for p in way["points"]:
		var a := Vector2(at.x, at.z)
		var b := Vector2(p.x, p.z)
		var full := a.distance_to(b)
		var k := _level_at(p)
		var hits: Array = []  # [how far along, who]
		if full > 0.1 and _level_at(at) == k:
			var dir := (b - a) / full
			for o in around:
				var t: float = (o - a).dot(dir)
				if t > 0.3 and t < full - 0.3 and absf((o - a).cross(dir)) < BODY * 2.0 and around[o] == k:
					hits.append([t, o])
			hits.sort_custom(func(x, y): return x[0] < y[0])
			for h in hits:
				var o: Vector2 = h[1]
				var side := dir.orthogonal() * AROUND
				if (o - a).cross(dir) > 0.0 == (side.cross(dir) > 0.0):
					side = -side  # the shorter way round first
				for q in [o + side, o - side]:
					if not _crowded(q, around, k, BODY * 2.0) and _clear(a, q, k) and _clear(q, b, k):
						out.append(_place(q, k))
						a = q
						break
		out.append(p)
		at = p
	way["points"] = out


static func _crowded(q: Vector2, others: Dictionary, k: float, reach: float) -> bool:
	for p in others:
		if others[p] == k and q.distance_squared_to(p) < reach * reach:
			return true
	return false


# Up to `count` places to stop at, in rings round `goal` and on its side of the walls,
# SPACE apart and as far from those in `taken` (Vector2 -> level) as that.
func places(goal: Vector3, count: int, taken: Dictionary) -> Array:
	var k := _level_at(goal)
	var shift := _on_map(Vector2.ZERO, k)
	var free := _beyond(goal)  # open land all round
	var mg := _on_map(goal, k)
	if not free:
		mg = NavigationServer2D.map_get_closest_point(_map, mg)
	var full := {}  # who is where, by squares of SPACE
	for p in taken:
		if taken[p] == k:
			_put(full, p)
	var out: Array = []
	var ring := 0
	var misses := 0
	while out.size() < count and misses < 4:
		var found := false  # floor in this ring
		# (right round the goal every angle is tried, so that nobody standing there takes two places)
		var n := 24 if ring == 1 else maxi(1, floori(TAU * ring))
		for i in n:
			var c := mg + Vector2.from_angle(TAU * i / n) * ring * RING
			var q := c if free else NavigationServer2D.map_get_closest_point(_map, c)
			if free:
				pass
			elif q.distance_to(c) > RING / 2.0 or (ring > 0 and not _near_by(mg, q)):
				continue
			found = true
			if not _is_full(full, q - shift):
				_put(full, q - shift)
				out.append(_place(q - shift, k))
		misses = 0 if found else misses + 1
		ring += 1
	return out


static func _square(p: Vector2) -> Vector2i:
	return Vector2i((p / SPACE).floor())


static func _put(full: Dictionary, p: Vector2) -> void:
	var c := _square(p)
	if not full.has(c):
		full[c] = []
	full[c].append(p)


static func _is_full(full: Dictionary, p: Vector2) -> bool:
	var c := _square(p)
	for dy in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			for o in full.get(c + Vector2i(dx, dy), []):
				if p.distance_squared_to(o) < SPACE * SPACE:
					return true
	return false


# Whether q is only a short walk from g (not behind a wall).
func _near_by(g: Vector2, q: Vector2) -> bool:
	var way := NavigationServer2D.map_get_path(_map, g, q, true, _mine())
	if way.is_empty() or way[-1].distance_to(q) > 0.1:
		return false
	var length := 0.0
	for i in range(1, way.size()):
		length += way[i - 1].distance_to(way[i])
	return length < g.distance_to(q) * 1.6 + 1.0


# What stopped `way` before its goal, in words ("" if nothing did).
func why(way: Dictionary) -> String:
	if way["reached"]:
		return ""
	if way["locked"] == "":
		return "No way on"
	for i in view.doors.size():
		if view.door_key(i) == way["locked"]:
			var info: Dictionary = view.door_info[i]
			var what := "Locked door" if bool(view.door_locks.get(way["locked"], info.get("lock", false))) else "Shut door"
			return what + (" \"%s\"" % info["name"] if str(info.get("name", "")) != "" else "")
	return "Locked door"


# The points as the rules bot takes them: [[x, z, height], ...].
static func to_list(points: Array) -> Array:
	return points.map(func(p): return [snappedf(p.x, 0.01), snappedf(p.z, 0.01), snappedf(p.y, 0.01)])
