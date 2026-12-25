extends Node3D
# Gravestones for the dead characters of the players, near the spawn point of the
# scene, with their names on them. The rules bot sends who is dead (message
# "graves"), if the game system's rules module has gravestones at all (Mörk Borg's does:
# its rule "graves"); this only draws them. Nothing of it is saved with the scene. Every computer works out the
# places by itself, the same way: grave number n always gets place n.
# They are only to look at: nobody bumps into them.
#
# Places: rows of graves above and below the spawn point, facing it, on ground one can
# walk to from there. When a room has no space left for tidy rows, the free
# spots between them, and after that the rooms behind its doors.

const Props := preload("res://props.gd")

const CELL := 0.5              # squares: the ground is searched in steps of this
const BODY := 0.25
const ROW := Vector2(1.2, 2.2) # from grave to grave, and from row to row
const FIRST := 2.8             # from the spawn point to the first row's stones
const HALF := 0.35             # half a grave's width; it is LONG long, from its stone on
const LONG := 1.5
const FREE := 1.2              # nothing closer to the spawn point, doors and stairs
const WAY := 3.0               # narrower ways stay free
const FAR := 160               # steps of CELL: how far from the spawn point at most
const NEARBY := 8.0
const TEXT := Vector2(0.44, 0.5) # the room for the name on the stone, in squares
const PIXEL := 0.0015
const NEAR := 1.3

var view                       # set by main: the SceneView
var list: Array = []           # [{id, n, name, what, how}] (the rules bot's)
var stones: Array = []         # [{node, at: Vector3, text}]
var _sig := 0
var _rev := 0                  # the terrain's heights at the last look
var _wait := 0.0
var _job := 0                  # a newer search stops an older one
var _t0 := 0


func show_list(graves: Array) -> void:
	list = graves
	_sig = 0
	_wait = 0.0


# What a grave within reach says, or "".
func text_near(p: Vector3) -> String:
	var best := ""
	var best_d := NEAR
	for s in stones:
		var at: Vector3 = s["at"]
		var d := Vector2(at.x - p.x, at.z - p.z).length()
		if d < best_d and absf(at.y - p.y) < 1.0:
			best_d = d
			best = s["text"]
	return best


func _process(delta: float) -> void:
	_wait -= delta
	if view.scene_loading and _sig != 0:
		_sig = 0
		_job += 1  # a search still going on is for the scene before
	if _wait > 0.0 or view.scene_loading:
		return
	_wait = 0.5
	for s in stones:
		s["node"].visible = view._shown(s["at"].y)
	if list.is_empty() and stones.is_empty():
		return
	if view.terrain_rev != _rev:
		_rev = view.terrain_rev  # being shaped: they are placed again once it stays the same
		return
	var sig := hash([list, view.spawn, view._load_gen, view._build_gen, _rev, view.walls.size(),
			view.props.size(), view.doors.size(), view.ramps.size()])
	if sig != _sig:
		_sig = sig
		_place()


func _place() -> void:
	_job += 1
	var job := _job
	var most := 0
	for g in list:
		most = maxi(most, int(g["n"]) + 1)
	var places: Array = await _places(most, job)
	if job != _job:
		return
	for s in stones:
		s["node"].queue_free()
	stones.clear()
	for g in list:
		if int(g["n"]) < places.size():
			_add_stone(g, places[int(g["n"])])


func _add_stone(g: Dictionary, place: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(str(g["id"]))
	var n := Props.build("gravestone", {}, view.material_for)
	var at: Vector3 = place["at"]
	n.position = at + Vector3(rng.randf_range(-0.07, 0.07), 0, rng.randf_range(-0.07, 0.07))
	n.rotation = Vector3(deg_to_rad(rng.randf_range(-3, 2)), float(place["rot"]) + deg_to_rad(rng.randf_range(-5, 5)), deg_to_rad(rng.randf_range(-3, 3)))
	n.scale = Vector3.ONE * rng.randf_range(0.94, 1.06)
	n.visible = view._shown(at.y)
	add_child(n)
	var l := Label3D.new()
	l.text = str(g["name"])
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.width = TEXT.x / PIXEL
	l.pixel_size = PIXEL
	l.outline_size = 0
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	l.modulate = Color(0.05, 0.04, 0.03)
	l.shaded = true
	l.double_sided = false
	l.position = Vector3(0, 0.6, 0.066)
	var font := ThemeDB.fallback_font
	var px := 72
	while px > 10:
		var size := font.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_CENTER, l.width, px)
		var word := 0.0  # no word broken in two, as long as it can be read
		for w in l.text.split(" "):
			word = maxf(word, font.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x)
		if size.y <= TEXT.y / PIXEL and word <= l.width:
			break
		px -= 2
	l.font_size = px
	n.add_child(l)
	var text := str(g["name"])
	if str(g.get("what", "")) != "":
		text += ", " + str(g["what"])
	if str(g.get("how", "")) != "":
		text += ". Killed by " + str(g["how"])
	stones.append({"node": n, "at": at, "text": text + "."})


# ---------------- Finding places ----------------

var _from: Vector3             # the spawn point
var _seen := {}                # Vector2i cell -> height of the ground there
var _wide := {}                # cells that are no narrow way
var _found: Array = []         # [{at, rot, box: Rect2}]
var _taken := {}               # rows' places that are used
var _keep_off: Array = []      # doors and ends of stairs: Vector2


# `most` places. Always the same ones in the same order for the same scene.
func _places(most: int, job: int) -> Array:
	_t0 = Time.get_ticks_usec()
	_seen = {}
	_wide = {}
	_found = []
	_taken = {}
	_from = view.spawn if view.spawn != null else Vector3.ZERO
	_from.y = view.ground_at(Vector2(_from.x, _from.z), _from.y)
	_keep_off = []
	var shut: Array = []  # real doors: rooms behind them come last
	for i in view.doors.size():
		if absf(float(view.door_info[i]["y"]) - _from.y) < 0.6:
			_keep_off.append(view.doors[i])
			if view.door_info[i]["k"] != "gap":
				shut.append({"p": view.doors[i], "way": view.door_info[i]["k"] != "hidden" and not view.door_info[i]["lock"], "tried": false})
	for r in view.ramps:
		_keep_off.append(r["a"])
		_keep_off.append(r["b"])
	if most == 0 or not view.has_floor(Vector2(_from.x, _from.z), _from.y):
		return []
	var edge: Array = [Vector2i.ZERO]
	_seen[Vector2i.ZERO] = _from.y
	while true:
		var step := 0
		while not edge.is_empty() and step < FAR and _found.size() < most:
			edge = await _spread(edge, shut, job)
			if job != _job:
				return []
			step += 1
			if step % 4 == 0 or edge.is_empty():
				_rows(step * CELL)
			if step * CELL == NEARBY and _found.size() < 6:  # winding places: rather any free spot nearby
				if not await _gaps(most, job, true):
					return []
		if _found.size() >= most:
			break
		if not await _gaps(most, job, true):
			return []
		if _found.size() >= most:
			break
		edge = _behind_doors(shut)
		if edge.is_empty():
			if not await _gaps(most, job, false):  # no tidy place anywhere
				return []
			break
	return _found


func _at(c: Vector2i) -> Vector3:
	return Vector3(_from.x + c.x * CELL, float(_seen.get(c, _from.y)), _from.z + c.y * CELL)


func _pause() -> void:
	if Time.get_ticks_usec() - _t0 > 3000:
		await get_tree().process_frame
		_t0 = Time.get_ticks_usec()


# One step further in all directions a body can walk.
func _spread(edge: Array, shut: Array, job: int) -> Array:
	var next: Array = []
	for c: Vector2i in edge:
		await _pause()
		if job != _job:
			return []
		var p := _at(c)
		for d: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var to: Vector2i = c + d
			if _seen.has(to):
				continue
			var q := Vector2(_from.x + to.x * CELL, _from.z + to.y * CELL)
			if shut.any(func(o): return o["p"].distance_to(q) < 0.8) or not view.has_floor(q, p.y):
				continue
			var got: Vector3 = view.slide_move(p, Vector3(q.x - p.x, 0, q.y - p.z), BODY)
			if Vector2(got.x, got.z).distance_to(q) > 0.02:
				continue
			var y: float = view.ground_at(q, p.y)
			if absf(y - p.y) > 0.45:
				continue
			_seen[to] = y
			next.append(to)
	return next


# The tidy places within r of the spawn point that weren't found yet, nearest first.
func _rows(r: float) -> void:
	var new: Array = []
	for side in [-1.0, 1.0]:
		for row in maxi(ceili((r - FIRST) / ROW.y), 0) + 1:
			var n := ceili(r / ROW.x)
			for i in range(-n, n + 1):
				if i == 0:
					continue  # an aisle, straight ahead of the spawn point
				var key := Vector3i(int(side), row, i)
				if not _taken.has(key):
					new.append({"key": key, "x": i * ROW.x - signi(i) * 0.1, "z": side * (FIRST + row * ROW.y), "rot": 0.0 if side < 0.0 else PI})
	new.sort_custom(func(a, b):
		var da: float = snappedf(Vector2(a["x"], a["z"]).length(), 0.001)
		var db: float = snappedf(Vector2(b["x"], b["z"]).length(), 0.001)
		return da < db if da != db else a["key"] < b["key"])
	for v in new:
		if _try(Vector2(_from.x + v["x"], _from.z + v["z"]), v["rot"], true):
			_taken[v["key"]] = true


# Any free spot that is left, nearest first.
func _gaps(most: int, job: int, tidy: bool) -> bool:
	var cells := _seen.keys()
	cells.sort_custom(func(a, b): return a.length_squared() < b.length_squared() if a.length_squared() != b.length_squared() else a < b)
	for c: Vector2i in cells:
		await _pause()
		if job != _job:
			return false
		var ahead := 0.0 if c.y <= 0 else PI  # facing the spawn point, if it fits
		for rot in [ahead, PI - ahead, PI / 2.0, -PI / 2.0]:
			if _try(Vector2(_from.x + c.x * CELL, _from.z + c.y * CELL), rot, tidy):
				break
		if _found.size() >= most:
			break
	return true


# Ways on through doors that nothing tells against: not hidden, not locked.
func _behind_doors(shut: Array) -> Array:
	var out: Array = []
	for o in shut:
		if o["tried"] or not o["way"]:
			continue
		var d := (o["p"] as Vector2) - Vector2(_from.x, _from.z)
		var mid := Vector2i(roundi(d.x / CELL), roundi(d.y / CELL))
		var beside: Array = []
		for a in range(-3, 4):
			for b in range(-3, 4):
				beside.append(mid + Vector2i(a, b))
		var here: Array = beside.filter(func(c): return _seen.has(c))
		if here.is_empty():
			continue
		o["tried"] = true
		var y: float = _seen[here[0]]
		for c: Vector2i in beside:
			var q := Vector2(_from.x + c.x * CELL, _from.z + c.y * CELL)
			if not _seen.has(c) and q.distance_to(o["p"]) >= 0.8 and view.has_floor(q, y) and view._wall_gap(Vector3(q.x, y, q.y), BODY) >= 0.0:
				_seen[c] = view.ground_at(q, y)
				out.append(c)
	return out


# Takes the place for a grave whose stone stands at p, if it is free.
func _try(p: Vector2, rot: float, tidy := false) -> bool:
	var ahead := Vector2(sin(rot), cos(rot))
	var side := Vector2(ahead.y, -ahead.x)
	var box := Rect2(p - side * HALF - ahead * 0.1, Vector2.ZERO).expand(p + side * HALF + ahead * LONG).abs()
	for f in _found:
		if (f["box"] as Rect2).grow(0.1).intersects(box):
			return false
	var y := INF
	for a in [-0.1, 0.0, 0.25, 0.5, 0.75, 1.0, 1.25, LONG]:
		for b in [-HALF, 0.0, HALF]:
			var q: Vector2 = p + ahead * a + side * b
			var c := _cell(q)
			if not _seen.has(c):
				return false
			if y == INF:
				y = _seen[c]
			if absf(float(_seen[c]) - y) > 0.12 or q.distance_to(Vector2(_from.x, _from.z)) < FREE \
					or _keep_off.any(func(d): return d.distance_to(q) < FREE) or view._wall_gap(Vector3(q.x, y, q.y), 0.15) < 0.0:
				return false
	var mid := _cell(p + ahead * LONG / 2.0)
	if not _is_wide(mid):
		return false
	if tidy:  # not in front of a way out of the room either
		for a in range(-2, 3):
			for b in range(-2, 3):
				var c := mid + Vector2i(a, b)
				if _seen.has(c) and not _is_wide(c):
					return false
	_found.append({"at": Vector3(p.x, view.footing.under(p, view.ground_at(p, y)), p.y), "rot": rot, "box": box})
	return true


# No narrow way there. What was wide once stays so: the search only finds more ground.
func _is_wide(at: Vector2i) -> bool:
	if _wide.has(at):
		return true
	for d: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
		var free := 1
		for way in [d, -d]:
			var c: Vector2i = at + way
			while _seen.has(c) and free * CELL < WAY:
				free += 1
				c += way
		if free * CELL < WAY:
			return false
	_wide[at] = true
	return true


func _cell(q: Vector2) -> Vector2i:
	return Vector2i(roundi((q.x - _from.x) / CELL), roundi((q.y - _from.z) / CELL))
