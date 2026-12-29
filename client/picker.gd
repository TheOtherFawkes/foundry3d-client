extends Node3D
# What the mouse is on: the one test behind every click on the map and the outline
# shown before it: the GM's in Scene and Play mode (a child of dm_mode.gd), and the
# players' (thing_window.gd, which stands in for dm_mode.gd).
#   Things (objects, creatures, lights, sounds, effects, doors, windows, markers)
#   come before surfaces (floors, walls, roofs, terrain). Under the mouse the
#   frontmost thing wins, else the nearest one within NEAR_PX.
#   Things wholly behind a surface come only with a further click on the same
#   spot, or with ignore_surfaces on. Hidden levels are never picked.
#   Characters and bodies come first in Play mode and for players; in Scene mode
#   only what stands clearly in front of them goes before them (BODY_FIRST).
#   A cave's rock never hides them from the GM, who looks through it.
# The engine's own culling finds the few meshes at the mouse; only those are
# tested triangle by triangle.
# A pick is an entry as in dm_builder.gd's sel, or {"t": "char", "i": id, "p": player?}.

const SceneView := preload("res://scene_view.gd")
const Models := preload("res://models.gd")
const Avatar := preload("res://avatar.gd")
const NEAR_PX := 8.0       # a thing this near the mouse is still hit
const SAME_PX := 4.0       # the mouse may move this far and still be on the same spot
const SINK := 0.3          # how deep a thing may sit in a surface it sticks out of and still count as seen
const BODY_SINK := 0.5     # the same for a character: a body lies in the lumps of a floor, in grass, on a slope
const BODY_FIRST := 0.6    # squares something may be in front of a character and still come after them (Scene mode)
enum {SCENE, PLAY, CHARS, PLAYER}  # who clicks: what there is to pick
const DOOR_H := 2.0        # a door leaf's height (scene_view.gd _build_door)
const RINGS := [3.0, 5.5, 8.0]
const REFRESH := 0.1       # seconds between outline updates while nothing moves
const SURFACES := ["room", "edge", "line", "end", "seg", "ground", "ramp"]
const FONT_PX := 32        # Label3D's own font size (the markers don't change it)

var dm                      # dm_mode.gd (set before add_child)
var view: SceneView
var ignore_surfaces := false
var for_player := false     # script objects can be clicked too, and hidden doors are walls
var skip := Callable()      # (id, player?) -> true: a character that can't be picked
var pressed := {}           # what the last press picked ({} = nothing)

var _at := Vector2(INF, INF)  # where that was
var _last = null            # the entry picked there last
var _again := false         # let go without moving: the next thing behind
var _roots := {}            # instance id of a child of the view -> what it is
var _boxes := {}            # instance id of an object's node -> its box (_bounds)
var _parts := {}            # Vector2i cell -> [wall part indices]
var _open_parts: Array = [] # wall parts that aren't drawn, only marked
var _parts_key := []
var _hover: MeshInstance3D
var _hover_key := ""
var _seen := []
var _left := 0.0


func _ready() -> void:
	view = dm.view
	_hover = MeshInstance3D.new()
	_hover.top_level = true
	_hover.visible = false
	_hover.layers = 1 << 19  # (thing_card.gd MARKS)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(0.3, 0.8, 1.0)
	m.no_depth_test = true
	_hover.material_override = m
	add_child(_hover)


# ---------------- Clicks ----------------

# The mouse went down. play: in Play mode. add: Shift (no stepping through), only what can be picked together.
func press(screen: Vector2, double: bool, add: bool, play: bool) -> Dictionary:
	var list := stack(screen, play)
	if add:
		list = list.filter(func(r): return (r.get("t", "") == "char") == play or r.get("t", "") == "laid")
	var k := -1 if add else _place_in(list, screen)
	_again = k >= 0 and not double and list.size() > 1
	pressed = list[maxi(k, 0)] if not list.is_empty() else {}
	_last = pressed
	_at = screen
	return pressed


# The mouse went up: the next thing behind after a second click on the same spot, else null.
func release(screen: Vector2, play: bool) -> Variant:
	var step := _again and screen.distance_to(_at) <= SAME_PX
	_again = false
	if not step:
		return null
	var list := stack(screen, play)
	if list.is_empty():
		return null
	_last = list[(_index_of(list, _last) + 1) % list.size()]
	pressed = _last
	return _last


func forget() -> void:
	_last = null
	_again = false
	pressed = {}


# Where the current selection is in the list when the mouse is still on the spot it was picked at, or -1.
func _place_in(list: Array, screen: Vector2) -> int:
	if _last == null or screen.distance_to(_at) > SAME_PX or not _is_selected(_last):
		return -1
	return _index_of(list, _last)


func _index_of(list: Array, r) -> int:
	for k in list.size():
		if _key(list[k]) == _key(r):
			return k
	return -1


func _key(r) -> String:
	return "" if r == null or r.is_empty() else "%s:%s:%s" % [r["t"], r["i"], r.get("e", "")]


func _is_selected(r: Dictionary) -> bool:
	var b = dm.builder
	if r.is_empty():
		return b.sel.is_empty() and dm.laid.picked.is_empty() and dm.selection.is_empty() and dm.selected_player == ""
	if r["t"] == "laid":
		return dm.laid.picked == [r["i"]]
	if not dm.edit_mode and r["t"] != "char":
		return _key(dm.play_pick) == _key(r)
	if r["t"] == "char":
		return dm.selection.is_empty() and dm.picked_players == [r["i"]] if r["p"] else dm.selection == [r["i"]] and dm.picked_players.is_empty()
	b._validate()
	if not b._has(r):
		return false
	var g: int = b._group_of(r)
	return b.sel.size() == 1 or (g > 0 and b.sel.all(func(x): return b._group_of(x) == g))


# The object at a screen point, or -1. direct: exactly under the mouse. The surface switch never counts here.
func prop_at(screen: Vector2, direct := false) -> int:
	if direct:
		var from: Vector3 = dm.camera.project_ray_origin(screen)
		var found: Array = []
		_find_meshes(screen, from, dm.camera.project_ray_normal(screen), found, {}, true)
		found.sort_custom(func(a, b): return a["d"] < b["d"])
		for e in found:
			if e["r"]["t"] == "prop" and not _behind(from, e):
				return int(e["r"]["i"])
		return -1
	for e in _find(screen, SCENE, false)["seen"]:
		if e["r"]["t"] == "prop":
			return int(e["r"]["i"])
	return -1


# The topmost sticker at a screen point, or -1.
func sticker_at(screen: Vector2) -> int:
	for e in _find(screen, SCENE, false)["seen"]:
		if e["r"]["t"] == "sticker":
			return int(e["r"]["i"])
	return -1


# The player character a click hits, or "".
func player_at(screen: Vector2) -> String:
	for e in _find(screen, CHARS, false)["seen"]:
		if e["r"]["p"]:
			return str(e["r"]["i"])
	return ""


# Any character there, as the rules bot takes a target: {"userId"} or {"id"}, or {}.
func char_at(screen: Vector2) -> Dictionary:
	for e in _find(screen, CHARS, false)["seen"]:
		return {"userId" if e["r"]["p"] else "id": str(e["r"]["i"])}
	return {}


# ---------------- The test ----------------

# Everything a click at this point can pick, in the order repeated clicks pick it. {} = nothing.
func stack(screen: Vector2, play := false) -> Array:
	return _in_order(_find(screen, PLAY if play else SCENE, ignore_surfaces))


# The same for a player: characters, laid items, doors, objects and so on, nothing that only the GM sees.
func player_stack(screen: Vector2) -> Array:
	return _in_order(_find(screen, PLAYER, false))


func _in_order(f: Dictionary) -> Array:
	var seen: Array = f["seen"].map(func(e): return e["r"])
	var hidden: Array = f["hidden"].map(func(e): return e["r"])
	var surfaces: Array = f["surfaces"]
	var all: Array = seen + hidden + surfaces
	if seen.is_empty() and not hidden.is_empty():
		all = (surfaces if not surfaces.is_empty() else [{}]) + hidden  # a first click never picks what can't be seen
	var out: Array = []
	var had := {}
	for r in all:
		if not had.has(_key(r)):
			had[_key(r)] = true
			out.append(r)
	return out


# {"seen": [...], "hidden": [...], "surfaces": [...]}; seen and hidden hold {"r": entry, "d": distance, "gap": pixels}.
func _find(screen: Vector2, who: int, through: bool) -> Dictionary:
	var play := who == CHARS
	var cam: Camera3D = dm.camera
	var from := cam.project_ray_origin(screen)
	var dir := cam.project_ray_normal(screen)
	var found: Array = []   # {"r", "d", "gap", "pos", optional "root" (may be sunk), "slack", "front" (drawn over everything), "back" (after the other things)}
	var rest := {}          # key -> [entry, root, meshes]: near the mouse, not under it
	_find_creatures(screen, from, found)
	if not play:
		_find_meshes(screen, from, dir, found, rest)
		_find_doors(from, dir, found)
		_find_effects(screen, from, found)
		if who != PLAYER:
			_find_markers(screen, from, dir, found)
		var near := 0.0
		for h in view.sticker_fx.hits(from, dir):  # topmost first; just before what they lie on
			near = maxf(near + 0.0001, from.distance_to(h[1]) - 0.03)
			found.append({"r": {"t": "sticker", "i": h[0]}, "d": near, "gap": 0.0, "pos": h[1], "slack": 0.1})
	var hit := {}
	if not play:
		hit = _surface(from, dir, dm.camera.far)
	if not hit.is_empty():
		var wi := _window_at(hit)
		if wi >= 0:
			found.append({"r": {"t": "window", "i": wi}, "d": hit["d"], "gap": 0.0, "pos": hit["position"], "slack": 0.1})
	var seen: Array = []
	var hidden: Array = []
	for e in found:
		if through or e.has("front") or not _behind(from, e, who == PLAYER):
			seen.append(e)
		elif e["gap"] <= 0.0 and not e.has("back"):
			hidden.append(e)
	# Nothing right under the mouse: what is near it.
	if not seen.any(func(e): return e["gap"] <= 0.0 and not e.has("back")):
		var near := _find_near(screen, from, rest, through)
		seen.append_array(near)
	else:
		seen = seen.filter(func(e): return e["gap"] <= 0.0 or e.has("back"))
	var depth := func(e) -> float: return e["d"] - (BODY_FIRST if e["r"]["t"] == "char" else 0.0)
	var order := func(a, b) -> bool:
		if who != SCENE and (a["r"]["t"] == "char") != (b["r"]["t"] == "char"):
			return a["r"]["t"] == "char"
		if a.has("back") != b.has("back"):
			return b.has("back")
		if a.has("front") != b.has("front"):
			if (a["r"]["t"] == "char" and a["gap"] <= 0.0) or (b["r"]["t"] == "char" and b["gap"] <= 0.0):
				return a["r"]["t"] == "char"  # somebody standing on a marker
			return a.has("front")
		if absf(a["gap"] - b["gap"]) > 0.01:
			return a["gap"] < b["gap"]
		return depth.call(a) < depth.call(b)
	seen.sort_custom(order)
	hidden.sort_custom(order)
	return {"seen": seen, "hidden": hidden, "surfaces": [] if play or through or who == PLAYER else _surface_entries(from, dir, hit)}


# Meshes and particles within NEAR_PX of the mouse, found by the engine's culling.
func _near_nodes(screen: Vector2, from: Vector3, dir: Vector3) -> Array:
	var cam: Camera3D = dm.camera
	var c: Array = []
	for o in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
		c.append(cam.project_ray_normal(screen + o * NEAR_PX))
	var planes: Array[Plane] = []
	for k in 4:
		var n: Vector3 = (c[k] as Vector3).cross(c[(k + 1) % 4]).normalized()
		if n.dot(dir) > 0.0:
			n = -n
		planes.append(Plane(n, n.dot(from)))
	planes.append(Plane(-dir, -dir.dot(from + dir * 0.02)))
	planes.append(Plane(dir, dir.dot(from + dir * float(dm.camera.far))))
	return _nodes_of(RenderingServer.instances_cull_convex(planes, view.get_world_3d().scenario))


func _nodes_of(ids: PackedInt64Array) -> Array:
	var out: Array = []
	for id in ids:
		var n := instance_from_id(id) as GeometryInstance3D
		if n != null and view.is_ancestor_of(n):
			out.append(n)
	return out


# What a node belongs to: its object, effect, floor square ... ({} = nothing that can be picked).
func _root_of(n: Node) -> Array:
	while n.get_parent() != view:
		n = n.get_parent()
	if n == view._room_root:
		return [n, {"t": "built"}]
	var id := n.get_instance_id()
	var r: Dictionary = _roots.get(id, {})
	if not _roots.has(id) or not _still(r, n):
		# Those that are nothing stay known, or two of them would undo each other's place here.
		for k in _roots.keys():
			if not _roots[k].is_empty() or not is_instance_id_valid(k):
				_roots.erase(k)
		for k in view.props:
			_note(view.props[k], {"t": "prop", "i": k})
		for k in view.effects:
			_note(view.effects[k], {"t": "effect", "i": k})
		for k in view.walls:
			_note(view.walls[k], {"t": "wall", "i": k})
		for k in view.roofs:
			_note(view.roofs[k], {"t": "roof", "i": k})
		if not _roots.has(id):
			_roots[id] = {}
		r = _roots[id]
	return [n, r]


func _note(o: Dictionary, r: Dictionary) -> void:
	if o["node"] != null:
		_roots[(o["node"] as Node).get_instance_id()] = r


func _still(r: Dictionary, n: Node) -> bool:
	if r.is_empty():
		return true
	var from: Dictionary = {"prop": view.props, "effect": view.effects, "wall": view.walls, "roof": view.roofs}[r["t"]]
	return from.has(r["i"]) and from[r["i"]]["node"] == n


# {"d", "position", "normal", "node"} where the ray meets a mesh, or {}.
func _ray(mi: MeshInstance3D, from: Vector3, dir: Vector3) -> Dictionary:
	if mi.mesh == null:
		return {}
	var xf := SceneView.Models.Pic.place(mi, dm.camera)
	if (xf * mi.get_aabb()).intersects_ray(from, dir) == null:
		return {}
	var tm := view._tri_mesh(mi.mesh)
	if tm == null:
		return {}
	var inv := xf.affine_inverse()
	var r := tm.intersect_ray(inv * from, inv.basis * dir)
	if r.is_empty():
		return {}
	var pos: Vector3 = xf * (r["position"] as Vector3)
	var n: Vector3 = (xf.basis.inverse().transposed() * (r["normal"] as Vector3)).normalized()
	return {"d": from.distance_to(pos), "position": pos, "normal": -n if n.dot(dir) > 0.0 else n, "node": mi}


# The first floor, wall, roof or terrain along the ray. solid: not the see-through ones.
func _surface(from: Vector3, dir: Vector3, reach: float, solid := false) -> Dictionary:
	var best := {}
	for n in _nodes_of(RenderingServer.instances_cull_ray(from, from + dir * reach, view.get_world_3d().scenario)):
		if not n is MeshInstance3D or n.has_meta("dm_mark"):
			continue
		var r: Dictionary = _root_of(n)[1]
		if not r.get("t", "") in ["built", "wall", "roof"] or _leaf_door(n) != "":
			continue
		if solid and _see_through(n):
			continue
		var h := _ray(n, from, dir)
		if not h.is_empty() and h["d"] <= reach and (best.is_empty() or h["d"] < best["d"]):
			h["root"] = r
			best = h
	return best


func _see_through(mi: MeshInstance3D) -> bool:
	var m: Material = mi.material_override
	if m == null and mi.mesh != null and mi.mesh.get_surface_count() == 1:
		m = mi.get_active_material(0)
	return m is BaseMaterial3D and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and m.albedo_color.a < 0.95


# True when a surface covers this thing at the point tested.
# rock: a cave's rock hides characters too.
func _behind(from: Vector3, e: Dictionary, rock := false) -> bool:
	var to: Vector3 = e["pos"]
	var d := from.distance_to(to)
	if d < 0.05:
		return false
	var dir := (to - from) / d
	var cave: Dictionary = view.hollow.ray(from, dir, d) if rock or e["r"]["t"] != "char" else {}
	if not cave.is_empty() and from.distance_to(cave["position"]) < d - 0.3:
		return true
	var h := _surface(from, dir, d, true)
	if h.is_empty() or h["d"] >= d - 0.01:
		return false
	var n: Vector3 = h["normal"]
	var deep := -n.dot(to - (h["position"] as Vector3))
	if e.has("slack"):
		return deep > float(e["slack"])
	if deep > SINK or not e.has("root"):
		return true
	# Partly sunk in: some of it sticks out on the camera's side of the surface.
	for q in _box_points(_bounds(e["root"]), (e["root"] as Node3D).global_transform):
		if n.dot(q - (h["position"] as Vector3)) > 0.005:
			return false
	return true


# ---------------- Things ----------------

func _find_meshes(screen: Vector2, from: Vector3, dir: Vector3, found: Array, rest: Dictionary, direct := false, only_laid := false) -> void:
	var things := {}  # root -> [entry, meshes, particles?]
	var doors := {}   # key -> number
	# direct: only objects exactly under the mouse.
	for n in _nodes_of(RenderingServer.instances_cull_ray(from, from + dir * float(dm.camera.far), view.get_world_3d().scenario)) if direct else _near_nodes(screen, from, dir):
		if n.has_meta("sticker"):
			continue  # stickers.gd finds these itself (hits)
		var door := _leaf_door(n)
		var root: Node = n
		var r := {}
		if door != "":
			if direct or only_laid:
				continue
			root = view._door_nodes[door]
			if doors.is_empty():
				for i in view.doors.size():
					doors[view.door_key(i)] = i
			if doors.has(door):
				r = {"t": "door", "i": doors[door]}
		else:
			var x := _root_of(n)
			root = x[0]
			r = x[1]
		if r.get("t", "") == "prop" and view.props[r["i"]].has("laid"):
			r = {"t": "laid", "i": view.props[r["i"]]["laid"]}
		elif only_laid or not r.get("t", "") in ["prop", "effect", "door"] or (r["t"] == "prop" and not for_player and view.props[r["i"]].has("world")) or (for_player and r["t"] == "door" and dm.secret(r)):
			continue  # a surface, or not part of the scene (script objects)
		if not things.has(root):
			things[root] = [r, []]
		if n is MeshInstance3D:
			things[root][1].append(n)
	for root in things:
		var r: Dictionary = things[root][0]
		var best := {}
		for mi in things[root][1]:
			var h := _ray(mi, from, dir)
			if not h.is_empty() and (best.is_empty() or h["d"] < best["d"]):
				best = h
		if not best.is_empty():
			var e := {"r": r, "d": best["d"], "gap": 0.0, "pos": best["position"], "root": root}
			if r["t"] == "door":
				e["slack"] = SINK
			found.append(e)
			continue
		if not things[root][1].is_empty():
			rest[root] = things[root]


# Flames and smoke have no surface: a post where they rise.
func _find_effects(screen: Vector2, from: Vector3, found: Array) -> void:
	for k in view.effects:
		var n: Node3D = view.effects[k]["node"]
		if n.is_visible_in_tree() and not found.any(func(e): return e["r"]["t"] == "effect" and str(e["r"]["i"]) == str(k)):
			_post({"t": "effect", "i": k}, screen, from, n.global_position + Vector3(0, 0.1, 0), n.global_position + Vector3(0, 0.9, 0), 0.22, found)


# Of the things not right under the mouse, those within NEAR_PX.
func _find_near(screen: Vector2, from: Vector3, rest: Dictionary, through: bool) -> Array:
	var out: Array = []
	if rest.is_empty():
		return out
	var cam: Camera3D = dm.camera
	var rays: Array = []
	for px in RINGS:
		for k in 8:
			rays.append([px, cam.project_ray_normal(screen + Vector2(px, 0).rotated((k + (0.5 if px == 5.5 else 0.0)) * PI / 4.0))])
	for root in rest:
		var hit := {}
		for ray in rays:
			if not hit.is_empty() and ray[0] > hit["gap"]:
				break
			for mi in rest[root][1]:
				var h := _ray(mi, from, ray[1])
				if h.is_empty() or (not hit.is_empty() and h["d"] >= hit["d"]):
					continue
				var e := {"r": rest[root][0], "d": h["d"], "gap": ray[0], "pos": h["position"], "root": root}
				if through or not _behind(from, e):
					hit = e
		if hit.is_empty():
			# Too thin or small for those rays: its outline on the screen.
			for mi: MeshInstance3D in rest[root][1]:
				var gap := _thin_gap(mi, screen)
				var mid := mi.global_transform * mi.get_aabb().get_center()
				var e := {"r": rest[root][0], "d": from.distance_to(mid), "gap": gap, "pos": mid, "root": root}
				if gap <= NEAR_PX and (hit.is_empty() or gap < hit["gap"]) and (through or not _behind(from, e)):
					hit = e
		if not hit.is_empty():
			out.append(hit)
	return out


# Pixels from the mouse to a mesh that is only a few pixels thin on the screen, else INF.
func _thin_gap(mi: MeshInstance3D, screen: Vector2) -> float:
	var cam: Camera3D = dm.camera
	var pts := PackedVector2Array()
	for q in _box_points(mi.get_aabb(), SceneView.Models.Pic.place(mi, cam)):
		if cam.is_position_behind(q):
			return INF
		pts.append(cam.unproject_position(q))
	var hull := Geometry2D.convex_hull(pts)
	var area := 0.0
	var longest := 0.001
	var gap := INF
	for k in hull.size() - 1:
		area += hull[k].cross(hull[k + 1]) / 2.0
		for j in hull.size():
			longest = maxf(longest, hull[k].distance_to(hull[j]))
		gap = minf(gap, Geometry2D.get_closest_point_to_segment(screen, hull[k], hull[k + 1]).distance_to(screen))
	return maxf(gap, 1.0) if absf(area) / longest <= NEAR_PX * 2.0 else INF


# An upright (or fallen) post between two points as something to hit: creatures, flames.
func _post(r: Dictionary, screen: Vector2, from: Vector3, a: Vector3, b: Vector3, radius: float, found: Array) -> void:
	var cam: Camera3D = dm.camera
	if cam.is_position_behind(a) or cam.is_position_behind(b):
		return
	var sa := cam.unproject_position(a)
	var sb := cam.unproject_position(b)
	var q := Geometry2D.get_closest_point_to_segment(screen, sa, sb)
	var t := sa.distance_to(q) / maxf(sa.distance_to(sb), 0.001)
	var pos := a.lerp(b, clampf(t, 0.0, 1.0))
	var gap := maxf(0.0, q.distance_to(screen) - radius * _px_per_m(pos))
	if gap <= NEAR_PX:
		found.append({"r": r, "d": maxf(from.distance_to(pos) - radius, 0.0), "gap": gap, "pos": pos})
		if r["t"] == "char":
			found[-1]["slack"] = BODY_SINK


func _px_per_m(p: Vector3) -> float:
	var cam: Camera3D = dm.camera
	return cam.unproject_position(p).distance_to(cam.unproject_position(p + cam.global_basis.x))


func _find_creatures(screen: Vector2, from: Vector3, found: Array) -> void:
	var cam: Camera3D = dm.camera
	for list in [dm.enemies, dm.others]:
		for id in list:
			var n: Node3D = list[id]["node"]
			var at := n.global_position
			var size := n.global_basis.get_scale().y
			if not n.is_visible_in_tree() or cam.is_position_behind(at) or (skip.is_valid() and skip.call(id, is_same(list, dm.others))):
				continue
			if cam.unproject_position(at).distance_to(screen) > 4.0 * size * _px_per_m(at) + NEAR_PX:
				continue  # nowhere near: no need to look at its pose
			var ab := _body_of(n)
			_post({"t": "char", "i": id, "p": is_same(list, dm.others)}, screen, from, ab[0], ab[1], ab[2] if ab.size() > 2 else 0.25 * maxf(ab[0].distance_to(ab[1]), 0.5), found)


# A creature's body as a line from its feet to its head, as it stands or lies now; a flat picture also has half its width.
func _body_of(n: Node3D) -> Array:
	var size := n.global_basis.get_scale().y
	var a := n.global_position + Vector3(0, 0.1 * size, 0)
	var model = n.get("model")
	if not is_instance_valid(model):
		return [a, a + Vector3(0, 0.8 * size, 0)]
	if model is Avatar.Flat:
		return model.line()
	if n is Avatar and n.is_object():
		var box: AABB = n.body_box()
		var t: Transform3D = n.pivot.global_transform
		# Along its longest side: a cow is long, a tree is tall.
		var long := box.size.max_axis_index()
		var r := maxf(box.size[(long + 1) % 3], box.size[(long + 2) % 3]) / 2.0
		var half := Vector3.ZERO
		half[long] = maxf(box.size[long] / 2.0 - r, 0.01)
		return [t * (box.get_center() - half), t * (box.get_center() + half), r * size]
	var sk: Skeleton3D = Avatar.Parts.AutoRig.body_skeleton(model)
	var i: int = Avatar.Parts.AutoRig.find_role(sk, "head") if sk != null else -1
	if i >= 0:
		return [a, sk.global_transform * sk.get_bone_global_pose(i).origin]
	return [a, a + n.global_basis.y.normalized() * 0.8 * size]


func _leaf_door(n: Node) -> String:
	while n != null and n != view:
		if n.has_meta("swing"):
			var k = view._door_nodes.find_key(n)
			return str(k) if k != null else ""
		n = n.get_parent()
	return ""


# Doors as flat boxes in their wall. An open one, or a doorway, comes after the things seen through it.
func _find_doors(from: Vector3, dir: Vector3, found: Array) -> void:
	for db in view._door_builds:
		var i: int = db["i"]
		if i >= view.doors.size() or not view._shown(float(db["y"])) or (for_player and dm.secret({"t": "door", "i": i})):
			continue
		var h := minf(DOOR_H, float(db["h"]))
		var mid := Vector3((db["a"].x + db["b"].x) / 2.0, float(db["y"]) + h / 2.0, (db["a"].y + db["b"].y) / 2.0)
		if (mid - from).cross(dir).length_squared() > 4.0:
			continue
		var along: Vector2 = db["b"] - db["a"]
		var basis := Basis(Vector3.UP, -atan2(along.y, along.x))
		var half := Vector3(along.length() / 2.0, h / 2.0, SceneView.WALL_THICK / 2.0)
		var hit = AABB(-half, half * 2.0).intersects_ray(basis.inverse() * (from - mid), basis.inverse() * dir)
		if hit == null:
			continue
		var pos: Vector3 = basis * (hit as Vector3) + mid
		var e := {"r": {"t": "door", "i": i}, "d": from.distance_to(pos), "gap": 0.0, "pos": pos, "slack": SINK}
		if view.door_info[i]["k"] == "gap" or view.door_open.has(view.door_key(i)):
			e["back"] = true
		found.append(e)


# ---------------- Markers (what only the GM sees) ----------------

func _find_markers(screen: Vector2, from: Vector3, dir: Vector3, found: Array) -> void:
	for kind in ["light", "sound"]:
		var list: Array = view.lights if kind == "light" else view.sounds
		for i in list.size():
			var e: Dictionary = list[i]
			if not view.shown_at(Vector3(e["x"], e["y"], e["z"])):
				continue
			var at := _icon_at(e)
			if (at - from).cross(dir).length_squared() > 16.0:
				continue
			var text := ""
			if view.fx.show_marks:  # the words scene_fx.gd writes there
				text = "sound: " + str(e["s"]).get_file() if kind == "sound" else ["light", "darkness", "smoke"][int(e["neg"])]
			_label({"t": kind, "i": i}, text, 0.01, at, screen, from, found)
	if not dm.logic_root.visible:
		return
	for i in dm.checkpoints.size():
		var c: Dictionary = dm.checkpoints[i]
		var at := Vector3(c["x"], dm.checkpoint_height(c) + 0.08, c["z"])
		_disc({"t": "checkpoint", "i": i}, at + Vector3(0, 0.06, 0), 0.3, screen, from, dir, found)
		_label({"t": "checkpoint", "i": i}, "@ " + str(c["name"]), 0.012, at + Vector3(0, 0.4, 0), screen, from, found)
	if view.spawn != null and view.shown_at(view.spawn):
		var at: Vector3 = view.spawn + Vector3(0, 0.09, 0)
		_disc({"t": "spawn", "i": 0}, at + Vector3(0, 0.08, 0), 0.4, screen, from, dir, found)
		_label({"t": "spawn", "i": 0}, "Spawn", 0.012, at + Vector3(0, 0.45, 0), screen, from, found)
	for i in dm.triggers.size():
		var cells: Dictionary = dm.triggers[i]["cells"]
		if cells.is_empty():
			continue
		var y: float = dm.zone_height(dm.triggers[i], cells.keys()[0])
		var xz := str(cells.keys()[0]).split(",")
		if not view.shown_at(Vector3(int(xz[0]), y, int(xz[1]))):
			continue
		var g = Plane(Vector3.UP, y + 0.07).intersects_ray(from, dir)
		if cells.values()[0] is float:  # (up and down with a cave's floor)
			g = dm._cave_point(screen)
		_label({"t": "zone", "i": i}, str(dm.triggers[i]["name"]), 0.012, Vector3(int(xz[0]), y + 0.37, int(xz[1])), screen, from, found)
		if g != null:
			_zone_edge(i, cells, g, screen, from, found)
	_undrawn_walls(screen, from, dir, found)


func _icon_at(e: Dictionary) -> Vector3:
	return Vector3(float(e["x"]), float(e["y"]) + 0.3, float(e["z"]))  # as scene_fx.gd puts it


# A word floating at a point, drawn over everything. No text: just the point.
func _label(r: Dictionary, text: String, pixel_size: float, at: Vector3, screen: Vector2, from: Vector3, found: Array) -> void:
	var cam: Camera3D = dm.camera
	if cam.is_position_behind(at):
		return
	var half := Vector2.ZERO
	if text != "":
		half = ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_PX) * pixel_size * _px_per_m(at) / 2.0
	var off := (screen - cam.unproject_position(at)).abs() - half
	var gap := Vector2(maxf(off.x, 0.0), maxf(off.y, 0.0)).length()
	if gap > NEAR_PX:
		return
	var e := {"r": r, "d": from.distance_to(at), "gap": gap, "pos": at}
	if text != "":
		e["front"] = true
	found.append(e)


# A flat round marker.
func _disc(r: Dictionary, at: Vector3, radius: float, screen: Vector2, from: Vector3, dir: Vector3, found: Array) -> void:
	var cam: Camera3D = dm.camera
	var q = Plane(Vector3.UP, at.y).intersects_ray(from, dir)
	if q == null or cam.is_position_behind(at):
		return
	var pos: Vector3 = at + ((q as Vector3) - at).limit_length(radius)
	var gap := cam.unproject_position(pos).distance_to(screen)
	if gap <= NEAR_PX:
		found.append({"r": r, "d": from.distance_to(pos), "gap": gap if gap > 0.5 else 0.0, "pos": pos})


# The edge of a trigger's squares (inside them the floor is picked).
func _zone_edge(i: int, cells: Dictionary, g: Vector3, screen: Vector2, from: Vector3, found: Array) -> void:
	var cam: Camera3D = dm.camera
	var best := NEAR_PX
	var pos = null
	var c := Vector2i(roundi(g.x), roundi(g.z))
	for x in range(c.x - 1, c.x + 2):
		for z in range(c.y - 1, c.y + 2):
			var high = cells.get("%d,%d" % [x, z])
			if high == null or high is float and absf(high - g.y) > 1.0:
				continue
			for side: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
				if cells.has("%d,%d" % [x + side.x, z + side.y]):
					continue
				var m := Vector2(x, z) + Vector2(side) * 0.5
				var along := Vector2(side.y, side.x) * 0.5
				var q := Geometry2D.get_closest_point_to_segment(Vector2(g.x, g.z), m - along, m + along)
				var p := Vector3(q.x, g.y, q.y)
				if not cam.is_position_behind(p) and cam.unproject_position(p).distance_to(screen) <= best:
					best = cam.unproject_position(p).distance_to(screen)
					pos = p
	if pos != null:
		found.append({"r": {"t": "zone", "i": i}, "d": from.distance_to(pos), "gap": 0.0, "pos": pos, "back": true})


# Openings and invisible walls: their marker lines.
func _undrawn_walls(screen: Vector2, from: Vector3, dir: Vector3, found: Array) -> void:
	_index_parts()
	if not view.marks_visible:
		return
	var cam: Camera3D = dm.camera
	for i in _open_parts:
		var wp: Dictionary = view.wall_parts[i]
		var y := float(wp["y"])
		if not view._shown(y):
			continue
		for ly in [y + 0.06, y + float(wp["h"]) + 0.03]:
			var q := Geometry3D.get_closest_points_between_segments(from, from + dir * float(dm.camera.far), Vector3(wp["a"].x, ly, wp["a"].y), Vector3(wp["b"].x, ly, wp["b"].y))[1]
			if not cam.is_position_behind(q) and cam.unproject_position(q).distance_to(screen) <= NEAR_PX:
				found.append({"r": dm.builder._seg_entry(wp), "d": from.distance_to(q), "gap": 0.0, "pos": q, "back": true})
				break


# ---------------- Surfaces ----------------

func _index_parts() -> void:
	var key := [view._build_gen, view.wall_parts.size()]
	if key == _parts_key:
		return
	_parts_key = key
	_parts = {}
	_open_parts = []
	for i in view.wall_parts.size():
		var wp: Dictionary = view.wall_parts[i]
		if wp["t"] in ["none", "invisible"]:
			_open_parts.append(i)
			continue
		var a: Vector2 = wp["a"]
		var b: Vector2 = wp["b"]
		var steps := maxi(1, ceili(a.distance_to(b)))
		for k in steps + 1:
			var q := a.lerp(b, float(k) / steps)
			var c := Vector2i(floori(q.x / 2.0), floori(q.y / 2.0))
			var list: Array = _parts.get_or_add(c, [])
			if list.is_empty() or list[-1] != i:
				list.append(i)


# The wall section a point on a surface belongs to, or -1.
func _part_at(p: Vector3, reach := 0.35) -> int:
	_index_parts()
	var g := Vector2(p.x, p.z)
	var c := Vector2i(floori(g.x / 2.0), floori(g.y / 2.0))
	var best := -1
	var best_d := INF
	for x in range(c.x - 1, c.x + 2):
		for z in range(c.y - 1, c.y + 2):
			for i in _parts.get(Vector2i(x, z), []):
				var wp: Dictionary = view.wall_parts[i]
				var y := float(wp["y"])
				if p.y < y + float(wp.get("y0", 0.0)) - 0.05 or p.y > y + float(wp["h"]) + 0.45:
					continue
				var d := Geometry2D.get_closest_point_to_segment(g, wp["a"], wp["b"]).distance_to(g)
				if d <= reach + float(wp.get("amp", 0.0)) and d < best_d:
					best_d = d
					best = i
	return best


# The wall section a surface hit is on, or -1 (a floor, roof, stairs or terrain).
func _wall_of(hit: Dictionary) -> int:
	if hit["root"]["t"] != "built" or (hit["node"] as Node).has_meta("roof"):
		return -1
	var p: Vector3 = hit["position"]
	var flat: bool = hit["normal"].y > 0.6
	if (hit["node"] as Node).has_meta("ramp") or flat and _ramp_at(p, true) >= 0:
		return -1
	var i := _part_at(p)
	if i >= 0 and flat and p.y < float(view.wall_parts[i]["y"]) + 0.15:
		return -1
	return i


# The walkable-only ramp at a point (drawn ones know themselves: meta "ramp").
func _ramp_at(p: Vector3, top: bool) -> int:
	for i in range(view.ramps.size() - 1, -1, -1):
		var r: Dictionary = view.ramps[i]
		if not r.get("h", false):
			continue
		if p.y < minf(r["y0"], r["y1"]) - 0.05 or p.y > maxf(r["y0"], r["y1"]) + 0.05:
			continue
		var g := Vector2(p.x, p.z)
		var t := SceneView._ramp_t(r, g)
		if t < 0.0:  # a side is right on its edge
			var mid: Vector2 = r["a"] if r["k"] == "spiral" else (r["a"] + r["b"]) / 2.0
			t = SceneView._ramp_t(r, g.move_toward(mid, 0.03))
		if t >= 0.0 and (not top or absf(SceneView._ramp_height(r, t) - p.y) < 0.06):
			return i
	return -1


func _window_at(hit: Dictionary) -> int:
	if view.windows.is_empty():
		return -1
	var wi := _wall_of(hit)
	if wi < 0:
		return -1
	var wp: Dictionary = view.wall_parts[wi]
	var p: Vector3 = hit["position"]
	if p.y > float(wp["y"]) + float(wp["h"]) / Models.fit_count(float(wp["h"]), Models.KIT_H):
		return -1  # above the row the windows are in
	for i in view.windows.size():
		if absf(float(view.windows[i]["y"]) - float(wp["y"])) < 0.01 \
				and (view.windows[i]["p"] as Vector2).distance_to(Vector2(p.x, p.z)) < Models.KIT_W * 0.45:
			return i
	return -1


# What the surface at the mouse is, from first to last click.
func _surface_entries(from: Vector3, dir: Vector3, hit: Dictionary) -> Array:
	var out: Array = []
	if hit.is_empty():
		# No floor here: a hole cut in a room can still be picked, on the build level.
		var q = Plane(Vector3.UP, view.edit_level).intersects_ray(from, dir)
		if q != null:
			var ri := _room_on(Vector2(q.x, q.z), view.edit_level, true)
			if ri >= 0:
				out.append({"t": "room", "i": ri})
		return out
	var p: Vector3 = hit["position"]
	var g := Vector2(p.x, p.z)
	var wi := _wall_of(hit)
	if wi >= 0:
		var wp: Dictionary = view.wall_parts[wi]
		if wp["owner"][0] == "line" and int(wp["owner"][1]) < view.lines.size():
			var ln: Dictionary = view.lines[int(wp["owner"][1])]
			for k in 2:
				if (ln["a" if k == 0 else "b"] as Vector2).distance_to(g) < 0.25:
					out.append({"t": "end", "i": int(wp["owner"][1]), "e": k})
		out.append(dm.builder._seg_entry(wp))
		return out
	var kind: String = hit["root"]["t"]
	if kind == "wall" or kind == "roof":
		return out  # single grid walls and roof squares can't be selected
	var roof: bool = (hit["node"] as Node).has_meta("roof")
	var y := 0.0
	if kind == "built":
		var n: Node = hit["node"]
		while n != null and not n.has_meta("lvl"):
			n = n.get_parent()
		y = float(n.get_meta("lvl")) if n != null else 0.0
		var mi: int = -1 if roof else (hit["node"] as Node).get_meta("ramp", _ramp_at(p, false))
		if mi >= 0:
			out.append({"t": "ramp", "i": mi})
			return out
	var room := _room_on(g, y, false)
	if room >= 0:
		out.append({"t": "room", "i": room})
	if roof:
		return out
	var gi := view.ground_index_at(g, y)
	if gi >= 0:
		out.append({"t": "ground", "i": gi})
	return out


func _room_on(g: Vector2, y: float, cut: bool) -> int:
	for i in range(view.rooms.size() - 1, -1, -1):
		var r: Dictionary = view.rooms[i]
		if bool(r["cut"]) == cut and absf(float(r["y"]) - y) < 0.03 and Geometry2D.is_point_in_polygon(g, r["pts"]):
			return i
	return -1


# ---------------- Outlines ----------------

func _process(delta: float) -> void:
	_left -= delta
	if not _wanted():
		_hover.visible = false
		_seen = []
		return
	var mouse := get_viewport().get_mouse_position()
	var now := [mouse, dm.camera.global_transform, view._build_gen, ignore_surfaces, dm.edit_mode, _last]
	if now == _seen and _left > 0.0:
		return
	_seen = now
	_left = REFRESH
	var r := {}
	if dm.edit_mode and not dm.inspect_attach.is_empty():
		var id := prop_at(mouse)
		if id >= 0:
			r = {"t": "prop", "i": id}
	else:
		var list := stack(mouse, not dm.edit_mode)
		if not list.is_empty():
			r = list[(_place_in(list, mouse) + 1) % list.size()]
		if not dm.edit_mode and r.get("t", "") in SURFACES:
			r = {}  # (Play mode: no outline that jumps from room to room as the mouse goes along)
	var lines := outline(r)
	_hover.visible = not lines.is_empty()
	var key := str(hash(lines))
	if lines.is_empty() or key == _hover_key:
		return
	_hover_key = key
	_hover.mesh = _line_mesh(lines)


# The outline shows only where a click would select something.
func _wanted() -> bool:
	if not dm.active or dm.camera == null or dm.stamp != null or dm.orbit_button != 0 or Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) \
			or get_viewport().gui_get_hovered_control() != null:
		return false
	if dm.gizmo != null and dm.gizmo.visible and dm.gizmo._hovering:
		return false
	if dm.edit_mode:
		return dm.tool == "select"
	return dm.tool == "gm" and dm.gm_tool == "select"


static func _line_mesh(lines: PackedVector3Array) -> ImmediateMesh:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for q in lines:
		im.surface_add_vertex(q)
	im.surface_end()
	return im


static func _box_points(b: AABB, xf: Transform3D) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in 8:
		out.append(xf * b.get_endpoint(k))
	return out


# An object's box in its own axes.
func _bounds(root: Node3D) -> AABB:
	var id := root.get_instance_id()
	if _boxes.has(id):
		return _boxes[id]
	var out := AABB()
	var first := true
	var inv := root.global_transform.affine_inverse()
	var list: Array = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		list.append(root)
	for mi: MeshInstance3D in list:
		if mi.mesh == null or mi.has_meta("sticker"):
			continue
		var b := (inv * mi.global_transform) * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	if _boxes.size() > 20000:
		_boxes.clear()
	_boxes[id] = out
	return out


# An entry's outline in the world, two points per line. dm_builder.gd's selection marks use it too.
func outline(r: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	if r.is_empty():
		return out
	var box := func(b: AABB, xf: Transform3D) -> void:
		var q := _box_points(b, xf)  # corner k: bit 4 = x, 2 = y, 1 = z
		for k in 8:
			for bit in [1, 2, 4]:
				if k & bit == 0:
					out.append(q[k])
					out.append(q[k | bit])
	var upright := func(a: Vector2, b: Vector2, y: float, h: float, thick: float) -> void:
		var d := b - a
		box.call(AABB(Vector3(0, 0, -thick / 2.0), Vector3(d.length(), h, thick)), Transform3D(Basis(Vector3.UP, -atan2(d.y, d.x)), Vector3(a.x, y, a.y)))
	var post := func(at: Vector3, half: float, h: float) -> void:
		box.call(AABB(Vector3(-half, 0, -half), Vector3(half * 2.0, h, half * 2.0)), Transform3D(Basis(), at))
	var flat := func(list: Array, y: float) -> void:
		for s in list:
			for q: Vector2 in s:
				var lift := y
				if absf(y) < 0.01:
					lift = maxf(y, view.terrain.height_at(q.x, q.y))
				out.append(Vector3(q.x, lift + 0.08, q.y))
	match r["t"]:
		"prop":
			var n: Node3D = view.props[r["i"]]["node"]
			if n != null:
				box.call(_bounds(n), n.global_transform)
		"laid":
			var id: int = view.laid.get(r["i"], -1)
			if view.props.has(id) and view.props[id]["node"] != null:
				box.call(_bounds(view.props[id]["node"]), (view.props[id]["node"] as Node3D).global_transform)
		"char":
			var list: Dictionary = dm.others if r["p"] else dm.enemies
			if list.has(r["i"]):
				var n: Node3D = list[r["i"]]["node"]
				if n is Avatar and n.is_object():
					box.call(n.body_box(), n.pivot.global_transform)
					return out
				var ab := _body_of(n)
				box.call(AABB(ab[0], Vector3.ZERO).expand(ab[1]).grow(0.22 * maxf((ab[0] as Vector3).distance_to(ab[1]), 0.5)), Transform3D())
		"light", "sound":
			post.call(_icon_at((view.lights if r["t"] == "light" else view.sounds)[r["i"]]) - Vector3(0, 0.15, 0), 0.25, 0.3)
		"door":
			for db in view._door_builds:
				if db["i"] == r["i"]:
					upright.call(db["a"], db["b"], float(db["y"]), minf(DOOR_H, float(db["h"])), 0.2)
			if out.is_empty():
				post.call(Vector3(view.doors[r["i"]].x, float(view.door_info[r["i"]]["y"]), view.doors[r["i"]].y), 0.3, DOOR_H)
		"window":
			var w: Dictionary = view.windows[r["i"]]
			var at: Vector2 = w["p"]
			var i := _part_at(Vector3(at.x, float(w["y"]) + 0.5, at.y))
			if i >= 0:
				var wp: Dictionary = view.wall_parts[i]
				var along: Vector2 = (wp["b"] - wp["a"]).normalized() * Models.KIT_W * 0.45
				upright.call(at - along, at + along, float(w["y"]), float(wp["h"]) / Models.fit_count(float(wp["h"]), Models.KIT_H), 0.25)
			else:
				post.call(Vector3(at.x, float(w["y"]), at.y), 0.4, 1.0)
		"seg":
			var list: Array = view.rooms if r["owner"][0] == "room" else view.lines
			var h: float = float(list[int(r["owner"][1])]["h"]) if int(r["owner"][1]) < list.size() else SceneView.WALL_HEIGHT
			upright.call(r["edge"][0], r["edge"][1], float(r["edge"][2]), h + 0.03, SceneView.WALL_THICK + 0.04)
		"edge":
			var rm: Dictionary = view.rooms[r["i"]]
			upright.call(rm["pts"][r["e"]], rm["pts"][(int(r["e"]) + 1) % rm["pts"].size()], float(rm["y"]), float(rm["h"]) + 0.03, SceneView.WALL_THICK + 0.04)
		"line":
			var ln: Dictionary = view.lines[r["i"]]
			upright.call(ln["a"], ln["b"], float(ln["y"]), float(ln["h"]) + 0.03, SceneView.WALL_THICK + 0.04)
		"end":
			var ln: Dictionary = view.lines[r["i"]]
			var q: Vector2 = ln["a" if r["e"] == 0 else "b"]
			post.call(Vector3(q.x, float(ln["y"]), q.y), 0.15, float(ln["h"]) + 0.05)
		"room":
			var rm: Dictionary = view.rooms[r["i"]]
			var pts: PackedVector2Array = rm["pts"]
			for k in pts.size():
				for q: Vector2 in [pts[k], pts[(k + 1) % pts.size()]]:
					out.append(Vector3(q.x, float(rm["y"]) + 0.08, q.y))
		"ramp":
			var m: Dictionary = view.ramps[r["i"]]
			var a: Vector2 = m["a"]
			var b: Vector2 = m["b"]
			if m["k"] == "spiral":
				for y in [m["y0"], m["y1"]]:
					for k in 24:
						for j in [k, k + 1]:
							var q: Vector2 = a + (b - a).rotated(j * TAU / 24.0)
							out.append(Vector3(q.x, float(y) + 0.05, q.y))
			else:
				var side: Vector2 = (b - a).normalized().orthogonal() * float(m["w"]) / 2.0
				var c := [Vector3(a.x + side.x, m["y0"], a.y + side.y), Vector3(b.x + side.x, m["y1"], b.y + side.y),
						Vector3(b.x - side.x, m["y1"], b.y - side.y), Vector3(a.x - side.x, m["y0"], a.y - side.y)]
				for k in 4:
					out.append(c[k] + Vector3(0, 0.05, 0))
					out.append(c[(k + 1) % 4] + Vector3(0, 0.05, 0))
		"sticker":
			out = view.sticker_fx.outline(view.stickers[r["i"]])
		"effect":
			var n: Node3D = view.effects[r["i"]]["node"]
			post.call(n.global_position, 0.45, 1.0)
		"checkpoint", "zone":  # where dm_mode.gd _redraw_logic draws them
			var on := func(q: Vector2) -> float:
				if r["t"] == "checkpoint":
					return dm.checkpoint_height(dm.checkpoints[r["i"]])
				var t: Dictionary = dm.triggers[r["i"]]
				var near := ""
				for d in [Vector2(0.1, 0.1), Vector2(-0.1, 0.1), Vector2(0.1, -0.1), Vector2(-0.1, -0.1)]:
					var key := "%d,%d" % [roundi(q.x + d.x), roundi(q.y + d.y)]
					near = key if t["cells"].has(key) else near
				return dm.zone_height(t, near)
			for s in dm.builder._outline_of(r):
				for q: Vector2 in s:
					out.append(Vector3(q.x, 0.12 + on.call(q), q.y))
		"spawn":
			for s in dm.builder._outline_of(r):
				for q: Vector2 in s:
					out.append(Vector3(q.x, view.spawn.y + 0.12, q.y))
		"ground":
			flat.call(dm.builder._outline_of(r), float(view.grounds[r["i"]]["y"]))
	return out
