extends Node3D
# Stickers: pictures lying on the scene's surfaces (a child of scene_view.gd).
#
# A sticker is a point on a surface and which way that surface faces, a size and a
# picture. Its mesh is cut out of the triangles under it, so it always has the very
# shape of the surface. Around a corner it folds like paper: every flat side is a
# "frame" (its own axes and where the picture continues on it), opened from the side
# next to it along the edge they share. What bends less than BEND, and relief lower
# than RELIEF (bricks, beams), stays in one frame.
#
# view.stickers: [{p, n: Vector3, r: turn, w, h: metres, t: texture id, c: tint "rrggbb",
#   a: 0-1 how solid, name, on: shown at the start, g: group, o: also over what it
#   touches, u: persistent id of the object it is on (0 = the building or ground)}].
# On an object, p, n, w and h are in that object's own space, so the sticker moves,
# turns and grows with it. The list's order is the drawing order: later ones on top.
#
# The picture is drawn a hair towards the camera, so it never flickers with its surface.

const SceneFx := preload("res://scene_fx.gd")
const BEND := 0.87             # cos of the angle that still counts as the same side (30 degrees)
const RELIEF := 0.06           # bumps lower than this don't fold the picture
const LEDGE := 0.2             # on a wall: frames and leaves this deep belong to it; what stands higher hides what is behind it
const TOL := 0.035             # surfaces this near touch
const FIND := 0.35             # the surface is looked for this far from the saved point
const SLICE_USEC := 5000       # work per frame when many are cut again
const SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;
uniform sampler2D picture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
void vertex() {
	vec3 v = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = max(length(v), 0.001);
	v *= 1.0 - min(max(d * 0.0006, 0.001), d * 0.5) / d;  // (more than the ground areas: scene_view.gd ground_material)
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}
void fragment() {
	vec4 c = texture(picture, UV) * tint;
	ALBEDO = c.rgb;
	ALPHA = c.a;
	ROUGHNESS = 0.92;
}
"""

var view                       # the SceneView
var hold := Callable()         # GM: true while a mouse button is down (the surfaces still move)
var ghosts := false            # GM building: stickers hidden at the start show faintly
var states := {}               # name (lower case) -> shown? as scripts left it
var surfaces_changed := false  # GM: something stickers may have lain on changed (dm_mode.gd prunes)

var _index := {}               # Vector2i cell -> [entries] of the building's meshes; "wide" -> large ones
var _index_ok := false
var _mesh_cache := {}          # mesh instance id -> [WeakRef(mesh), its triangles]
var _mats := {}                # key -> WeakRef(material)
var _wait := {}                # texture id -> [WeakRef(material)] until it is here
var _alpha := {}               # texture id -> Image (for clicks), null = solid
var _ranks_ok := true
var _touched := {}             # ids of objects that moved: stickers over them are cut again
var _touch_ms := 0
var _inside := {}              # while cutting: objects around the picture's middle, which hide nothing
var _shader: Shader


func _ready() -> void:
	view.tex.texture_loaded.connect(_on_texture)


# ---------------- The list ----------------

static func make(from: Dictionary) -> Dictionary:
	var s := {"p": Vector3.ZERO, "n": Vector3.UP, "r": 0.0, "w": 1.0, "h": 1.0, "t": "", "c": "ffffff", "a": 1.0,
			"name": "", "on": true, "g": 0, "o": false, "u": 0}
	for k in s:
		if from.has(k):
			s[k] = from[k]
	return s


static func _num(v) -> bool:
	return (v is float or v is int) and is_finite(float(v))


static func _vec(v):
	return Vector3(v[0], v[1], v[2]) if v is Array and v.size() == 3 and v.all(_num) else null


# A sticker of the scene data, or {} when it is damaged.
static func from_data(d) -> Dictionary:
	if not d is Dictionary or not d.get("t") is String or _vec(d.get("p")) == null or _vec(d.get("n")) == null:
		return {}
	var s := make({"p": _vec(d["p"]), "n": _vec(d["n"]), "t": d["t"], "name": str(d.get("name", "")).strip_edges()})
	if (s["n"] as Vector3).length() < 0.01:
		return {}
	s["n"] = (s["n"] as Vector3).normalized()
	for k in ["r", "w", "h", "a"]:
		if _num(d.get(k)):
			s[k] = float(d[k])
	s["w"] = maxf(s["w"], 0.001)
	s["h"] = maxf(s["h"], 0.001)
	s["a"] = clampf(s["a"], 0.0, 1.0)
	if Color.html_is_valid(str(d.get("c", ""))):
		s["c"] = str(d["c"])
	for k in ["g", "u"]:
		if _num(d.get(k)):
			s[k] = maxi(0, int(d[k]))
	s["on"] = not (_num(d.get("off")) and int(d["off"]) == 1)
	s["o"] = _num(d.get("o")) and int(d["o"]) == 1
	return s


static func to_data(s: Dictionary) -> Dictionary:
	var p: Vector3 = s["p"]
	var n: Vector3 = s["n"]
	var d := {"t": s["t"], "p": [snappedf(p.x, 0.001), snappedf(p.y, 0.001), snappedf(p.z, 0.001)],
			"n": [snappedf(n.x, 0.0001), snappedf(n.y, 0.0001), snappedf(n.z, 0.0001)],
			"r": snappedf(s["r"], 0.0001), "w": snappedf(s["w"], 0.001), "h": snappedf(s["h"], 0.001)}
	if s["c"] != "ffffff":
		d["c"] = s["c"]
	if s["a"] < 1.0:
		d["a"] = snappedf(s["a"], 0.01)
	if s["name"] != "":
		d["name"] = s["name"]
	if not s["on"]:
		d["off"] = 1
	if s["o"]:
		d["o"] = 1
	for k in ["g", "u"]:
		if int(s[k]) > 0:
			d[k] = int(s[k])
	return d


func add(s: Dictionary, at := -1) -> int:
	if at < 0:
		view.stickers.append(s)
		at = view.stickers.size() - 1
	else:
		view.stickers.insert(at, s)
	redo(s)
	return at


func remove(i: int) -> void:
	_drop(view.stickers[i])
	view.stickers.remove_at(i)
	_ranks_ok = false


func clear() -> void:
	for s in view.stickers:
		_drop(s)
	view.stickers.clear()
	_index_ok = false
	_alpha.clear()
	_touched.clear()


func _drop(s: Dictionary) -> void:
	for q in s.get("pieces", []):
		if is_instance_valid(q):
			(q as Node).queue_free()
	s["pieces"] = []


# Cut this one again, at once (also while something is dragged).
func redo(s: Dictionary) -> void:
	s["stale"] = true
	s["now"] = true


# The same mesh with another picture, tint or visibility.
func repaint(s: Dictionary) -> void:
	for q in s.get("pieces", []):
		if is_instance_valid(q):
			_paint(s, q)


# The building or the ground changed: what lies on it is cut again.
# ground: the terrain, only within `area` if given.
func surfaces_moved(ground := false, area = null) -> void:
	_index_ok = false
	_index = {}
	surfaces_changed = true
	for s in view.stickers:
		if area != null:
			var b: AABB = s.get("box", AABB())
			if not (area as Rect2).grow(0.5 * Vector2(s["w"], s["h"]).length()).has_point(Vector2(s["p"].x, s["p"].z)) \
					and not (area as Rect2).intersects(Rect2(b.position.x, b.position.z, b.size.x, b.size.z)):
				continue
		if int(s["u"]) == 0 or s["o"]:
			s["stale"] = true
			if ground and hold.is_valid() and s.get("ground", false):
				s["fall"] = true


# GM: a sticker on the ground goes up or down with it.
func _fall(s: Dictionary) -> void:
	s.erase("fall")
	var p: Vector3 = s["p"]
	var best = null
	for e in _near(AABB(Vector3(p.x - 0.01, -1.0e6, p.z - 0.01), Vector3(0.02, 2.0e6, 0.02))):
		var mi: MeshInstance3D = e["mi"]
		if not mi.has_meta("terrain"):
			continue
		var tm: TriangleMesh = view._tri_mesh(mi.mesh)
		if tm == null:
			continue
		var inv: Transform3D = mi.global_transform.affine_inverse()
		var r := tm.intersect_ray(inv * Vector3(p.x, 100000.0, p.z), inv.basis * Vector3.DOWN)
		if not r.is_empty():
			var at: Vector3 = mi.global_transform * (r["position"] as Vector3)
			if best == null or at.y > best[0].y:
				best = [at, (mi.global_transform.basis * (r["normal"] as Vector3)).normalized()]
	if best != null:
		s["p"] = best[0]
		s["n"] = best[1]


# GM: takes away the stickers whose surface or object is gone. How many.
func prune() -> int:
	surfaces_changed = false
	var n := 0
	for i in range(view.stickers.size() - 1, -1, -1):
		if view.stickers[i].has("fall"):
			_fall(view.stickers[i])
		if not has_surface(view.stickers[i]):
			remove(i)
			n += 1
	return n


# An object moved, was rebuilt or came: stickers that wrap over it are cut again.
func object_moved(id: int) -> void:
	if not view.stickers.is_empty():
		_touched[id] = true
		_touch_ms = Time.get_ticks_msec()


func object_rebuilt(o: Dictionary) -> void:
	var u := int(o.get("u", 0))
	for s in view.stickers:
		if u > 0 and int(s["u"]) == u:
			redo(s)


# Objects may have been built anew under their stickers.
func check_hosts() -> void:
	for s in view.stickers:
		if int(s["u"]) > 0 and not s.get("stale", false):
			var node = host(s)
			if (node.get_instance_id() if node is Node3D else 0) != int(s.get("host", 0)):
				redo(s)


func on_object(u: int) -> Array:
	return range(view.stickers.size()).filter(func(i): return u > 0 and int(view.stickers[i]["u"]) == u)


func shown(s: Dictionary) -> bool:
	return bool(states.get(str(s["name"]).to_lower(), s["on"])) if s["name"] != "" else bool(s["on"])


func set_states(list: Dictionary) -> void:
	states = list
	for s in view.stickers:
		repaint(s)


# What a sticker is fastened to: the object's node, or null for the building. false = that object is gone.
func host(s: Dictionary):
	if int(s["u"]) == 0:
		return null
	var id: int = view.prop_by_uid(int(s["u"]))
	return view.props[id]["node"] if id >= 0 and view.props[id]["node"] != null else false


# Its place in the world: x = the picture's right, y = its top, z = off the surface.
func world(s: Dictionary) -> Transform3D:
	var ax := axes(s["n"], s["r"])
	var t := Transform3D(Basis(ax[0], -ax[1], s["n"]), s["p"])
	var node = host(s)
	return node.global_transform * t if node is Node3D else t


# How much larger the object it is on makes it.
func grown(s: Dictionary) -> float:
	var node = host(s)
	return maxf((node as Node3D).global_transform.basis.get_scale().x, 0.0001) if node is Node3D else 1.0


# Puts a sticker on the surface that surface_hit() found. Its size on screen stays.
func put(s: Dictionary, hit: Dictionary) -> void:
	var was := grown(s)
	var id: int = view.prop_of_node(hit["node"])
	var p: Vector3 = hit["position"]
	var n: Vector3 = hit["normal"]
	s["u"] = 0
	if id >= 0 and not view.props[id].has("world"):
		s["u"] = int(view.props[id]["u"])
		var inv: Transform3D = (view.props[id]["node"] as Node3D).global_transform.affine_inverse()
		p = inv * p
		n = (inv.basis * n).normalized()
	s["p"] = p
	s["n"] = n
	var now := grown(s)
	s["w"] = float(s["w"]) * was / now
	s["h"] = float(s["h"]) * was / now


# Puts it there with the picture's right side towards `right` (in the world).
func lay(s: Dictionary, hit: Dictionary, right: Vector3) -> void:
	put(s, hit)
	spin(s, right)


func spin(s: Dictionary, right: Vector3) -> void:
	var node = host(s)
	if node is Node3D:
		right = (node as Node3D).global_transform.basis.inverse() * right
	s["r"] = _turn_to(s["n"], right, s["r"])
	redo(s)


static func _turn_to(n: Vector3, right: Vector3, else_r: float) -> float:
	var flat := right - n * right.dot(n)
	return axes(n, 0.0)[0].signed_angle_to(flat.normalized(), n) if flat.length() > 0.01 else else_r


# Moves one on the building with the wall or room it is on: xf from where it was
# ({p, n, r}). Its mesh moves along until it can be cut again.
func carry(s: Dictionary, was: Dictionary, xf: Transform3D) -> void:
	s["p"] = xf * (was["p"] as Vector3)
	s["n"] = (xf.basis * (was["n"] as Vector3)).normalized()
	s["r"] = _turn_to(s["n"], xf.basis * axes(was["n"], was["r"])[0], was["r"])
	s["stale"] = true
	for q in s.get("pieces", []):
		if is_instance_valid(q) and q.get_parent() == self:
			(q as Node3D).transform = xf


# A sticker that isn't in the scene (yet): the one under the mouse.
func show_loose(s: Dictionary) -> void:
	var ok := _ranks_ok
	s["rank"] = 254
	build(s)
	_ranks_ok = ok


# Moves it up (1) or down (-1) past the next sticker it overlaps, or to the very
# front (2) or back (-2). Returns its new index.
func reorder(i: int, how: int) -> int:
	var s: Dictionary = view.stickers[i]
	var to: int = view.stickers.size() - 1 if how > 0 else 0
	if absi(how) == 1:
		var box: AABB = (s.get("box", AABB()) as AABB).grow(0.02)
		to = i
		var k := i + how
		while k >= 0 and k < view.stickers.size():
			if box.intersects(view.stickers[k].get("box", AABB())):
				to = k
				break
			k += how
	view.stickers.remove_at(i)
	view.stickers.insert(to, s)
	_ranks_ok = false
	return to


# The picture's edges on the surface in the world, two points per line.
func outline(s: Dictionary) -> PackedVector3Array:
	if s.get("now", false):
		build(s)
	var out := PackedVector3Array()
	if not s.has("edges"):
		s["edges"] = []
		for mi in s.get("pieces", []):
			if not is_instance_valid(mi):
				continue
			var arr: Array = mi.mesh.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			var e := PackedVector3Array()
			for k in v.size():
				var j := k + 1 if k % 3 < 2 else k - 2
				var a := uv[k]
				var b := uv[j]
				if (absf(a.x - b.x) < 0.0001 and (a.x < 0.001 or a.x > 0.999)) or (absf(a.y - b.y) < 0.0001 and (a.y < 0.001 or a.y > 0.999)):
					e.append(v[k] + n[k] * 0.01)
					e.append(v[j] + n[j] * 0.01)
			s["edges"].append([mi, e])
	for x in s["edges"]:
		if is_instance_valid(x[0]):
			out.append_array((x[0] as Node3D).global_transform * (x[1] as PackedVector3Array))
	if out.is_empty():  # no surface, or none of its edges on one
		var t := world(s)
		var w: Vector3 = t.basis.x.normalized() * float(s["w"]) * grown(s) * 0.5
		var h: Vector3 = t.basis.y.normalized() * float(s["h"]) * grown(s) * 0.5
		var c := [t.origin - w - h, t.origin + w - h, t.origin + w + h, t.origin - w + h]
		for k in 4:
			out.append(c[k])
			out.append(c[(k + 1) % 4])
	return out


# The storey it is on.
func level(s: Dictionary) -> float:
	var node = host(s)
	if node is Node3D:
		return float(view.props[view.prop_by_uid(int(s["u"]))]["y"])
	for mi in s.get("pieces", []):
		if is_instance_valid(mi):
			return float(mi.get_meta("lvl"))
	return s["p"].y


# The picture's right and down on a surface facing n, turned by r (counter-clockwise).
static func axes(n: Vector3, r: float) -> Array:
	var up := Vector3.UP if absf(n.y) < 0.75 else Vector3.FORWARD
	var u := up.cross(n).normalized().rotated(n, r)
	return [u, u.cross(n)]


# ---------------- Every frame ----------------

func _process(_delta: float) -> void:
	if view.stickers.is_empty() or view.scene_loading:
		return
	if not _touched.is_empty() and Time.get_ticks_msec() - _touch_ms > 150:
		_find_touched()
	var held: bool = hold.is_valid() and hold.call()
	var start := Time.get_ticks_usec()
	for s in view.stickers:
		if s.get("stale", false) and (not held or s.get("now", false)):
			if s.has("fall"):
				_fall(s)
			build(s)
			if Time.get_ticks_usec() - start > SLICE_USEC:
				break
	if not _ranks_ok:
		_rank()


func _find_touched() -> void:
	var ids := _touched
	_touched = {}
	var boxes: Array = []
	for id in ids:
		if view.props.has(id) and view.props[id]["node"] != null:
			for mi: MeshInstance3D in (view.props[id]["node"] as Node).find_children("*", "MeshInstance3D", true, false):
				if not mi.has_meta("sticker") and mi.mesh != null:
					boxes.append(mi.global_transform * mi.get_aabb())
	for s in view.stickers:
		if not s["o"]:
			continue
		var r := Vector2(s["w"], s["h"]).length() * 0.5 * grown(s) + 0.1
		var b := AABB(world(s).origin - Vector3.ONE * r, Vector3.ONE * r * 2.0)
		if boxes.any(func(x): return x.intersects(b)) or s.get("over", []).any(func(id): return ids.has(id)):
			s["stale"] = true


# Drawing order: a sticker comes after every earlier one it overlaps. Counted only
# among overlapping ones, so the engine's 255 steps are for one spot, not the scene.
func _rank() -> void:
	_ranks_ok = true
	var cells := {}
	for s in view.stickers:
		var rank := 0
		var box: AABB = s.get("box", AABB())
		if box.size != Vector3.ZERO:
			box = box.grow(0.02)
			var a := Vector3i((box.position / 4.0).floor())
			var b := Vector3i((box.end / 4.0).floor())
			for x in range(a.x, b.x + 1):
				for y in range(a.y, b.y + 1):
					for z in range(a.z, b.z + 1):
						var here: Array = cells.get_or_add(Vector3i(x, y, z), [])
						for o in here:
							if o["rank"] >= rank and box.intersects(o["box"]):
								rank = int(o["rank"]) + 1
						here.append(s)
		if int(s.get("rank", -1)) != rank:
			s["rank"] = rank
			repaint(s)


# ---------------- Drawing ----------------

# Cuts a sticker's mesh and shows it. False when there is no surface there.
func build(s: Dictionary) -> bool:
	s.erase("stale")
	s.erase("now")
	s.erase("edges")
	_drop(s)
	_ranks_ok = false
	s["box"] = AABB()
	var on = host(s)
	s["host"] = on.get_instance_id() if on is Node3D else 0
	var res := cut(s)
	for g in res.get("groups", {}).values():
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = g["v"]
		arrays[Mesh.ARRAY_NORMAL] = g["n"]
		arrays[Mesh.ARRAY_TEX_UV] = g["uv"]
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mi := MeshInstance3D.new()
		mi.mesh = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("sticker", s)
		mi.set_meta("no_pick", true)
		mi.set_meta("lvl", g["lvl"])
		mi.set_meta("roof_part", g["roof"])
		_paint(s, mi)
		(g["node"] as Node).add_child(mi)
		s["pieces"].append(mi)
		var b: AABB = mi.global_transform * mi.get_aabb()
		s["box"] = b if (s["box"] as AABB).size == Vector3.ZERO else (s["box"] as AABB).merge(b)
	s["over"] = res.get("over", [])
	s["ground"] = res.get("ground", false)
	return not s["pieces"].is_empty()


func _paint(s: Dictionary, mi: MeshInstance3D) -> void:
	var rank := int(s.get("rank", 0))
	var vis := shown(s)
	var a := float(s["a"])
	if ghosts:
		vis = true
		if not s["on"]:
			a *= 0.4
	mi.visible = vis and _level_shown(mi)
	mi.material_override = _material(s["t"], str(s["c"]), a, mini(rank, 127) - 128)
	mi.sorting_offset = maxf(0.0, rank - 127) * 100.0


func _level_shown(mi: MeshInstance3D) -> bool:
	return mi.get_parent() != self or (view._shown(float(mi.get_meta("lvl"))) and (view.roofs_visible or not mi.get_meta("roof_part")))


# The GM hides levels or roofs: their stickers go with them.
func levels_changed() -> void:
	for s in view.stickers:
		for q in s.get("pieces", []):
			if is_instance_valid(q):
				(q as MeshInstance3D).visible = (ghosts or shown(s)) and _level_shown(q)


func _material(id: String, tint: String, a: float, order: int) -> ShaderMaterial:
	var key := "%s|%s|%.3f|%d" % [id, tint, a, order]
	var m = _mats[key].get_ref() if _mats.has(key) else null
	if m != null:
		return m
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER + SceneFx.LIGHT_CODE.replace("instance uniform float holds_light", "const float holds_light")
	m = ShaderMaterial.new()
	m.shader = _shader
	m.render_priority = order
	var t: Texture2D = view.tex.get_texture(id, 0) if id != "" else null
	var c := Color.html(tint)
	c.a = a if t != null else 0.0
	m.set_shader_parameter("tint", c)
	if t != null:
		m.set_shader_parameter("picture", t)
	elif id != "":
		m.set_meta("a", a)
		_wait.get_or_add(id, []).append(weakref(m))
		view._waiting.get_or_add(id, [])  # the loading screen waits for it too
	if _mats.size() > 500:
		for k in _mats.keys():
			if _mats[k].get_ref() == null:
				_mats.erase(k)
	_mats[key] = weakref(m)
	return m


func _on_texture(id: String) -> void:
	var t: Texture2D = view.tex.get_texture(id, 0)
	if t == null:
		return
	for w in _wait.get(id, []):
		var m = w.get_ref()
		if m != null:
			m.set_shader_parameter("picture", t)
			var c: Color = m.get_shader_parameter("tint")
			c.a = m.get_meta("a")
			m.set_shader_parameter("tint", c)
	_wait.erase(id)


# ---------------- Clicks ----------------

# The stickers a ray meets, nearest first and the topmost first where they overlap:
# [[index, position]]. See-through parts of the picture don't count.
func hits(from: Vector3, dir: Vector3) -> Array:
	var out := []
	for i in view.stickers.size():
		var s: Dictionary = view.stickers[i]
		var box: AABB = s.get("box", AABB())
		if box.size == Vector3.ZERO or (int(s["u"]) == 0 and not s["o"] and box.grow(0.05).intersects_ray(from, dir) == null):
			continue
		var best = null
		for mi in s["pieces"]:
			if not is_instance_valid(mi) or not mi.is_visible_in_tree():
				continue
			var inv: Transform3D = mi.global_transform.affine_inverse()
			var a := inv * from
			var d := inv.basis * dir
			if mi.get_aabb().grow(0.01).intersects_ray(a, d) == null:
				continue
			var arr: Array = mi.mesh.surface_get_arrays(0)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			for k in range(0, v.size(), 3):
				if (v[k + 2] - v[k]).cross(v[k + 1] - v[k]).dot(d) >= 0.0:
					continue
				var q = Geometry3D.ray_intersects_triangle(a, d, v[k], v[k + 1], v[k + 2])
				if q == null:
					continue
				var w := Geometry3D.get_triangle_barycentric_coords(q, v[k], v[k + 1], v[k + 2])
				if not _solid(s["t"], uv[k] * w.x + uv[k + 1] * w.y + uv[k + 2] * w.z):
					continue
				var at: Vector3 = mi.global_transform * (q as Vector3)
				if best == null or from.distance_to(at) < from.distance_to(best):
					best = at
		if best != null:
			out.append([i, best])
	out.sort_custom(func(x, y):
		var dx := snappedf(from.distance_to(x[1]), 0.02)
		var dy := snappedf(from.distance_to(y[1]), 0.02)
		return x[0] > y[0] if is_equal_approx(dx, dy) else dx < dy)
	return out


func _solid(id: String, uv: Vector2) -> bool:
	if not _alpha.has(id):
		var t: Texture2D = view.tex.get_texture(id, 0) if id != "" else null
		if t == null:
			return true
		var im := t.get_image()
		if im != null and im.is_compressed():
			im.decompress()
		_alpha[id] = im if im != null and im.detect_alpha() != Image.ALPHA_NONE else null
	var img: Image = _alpha[id]
	if img == null:
		return true
	# A few pixels around count too: thin lines and speckles can be clicked.
	var size := img.get_size()
	var step := maxi(1, size.x / 64)
	for dx in [0, -step, step]:
		for dy in [0, -step, step]:
			var q := Vector2i(clampi(int(uv.x * size.x) + dx, 0, size.x - 1), clampi(int(uv.y * size.y) + dy, 0, size.y - 1))
			if img.get_pixelv(q).a > 0.08:
				return true
	return false


# ---------------- Surfaces ----------------

# The building's and the ground's meshes by place, made once after every change.
func _build_index() -> void:
	_index_ok = true
	_index = {"wide": []}
	for list in [view.walls, view.roofs]:
		for v in list.values():
			_index_mesh(v["node"], 0.0, null, is_same(list, view.roofs))
	for root in view._room_root.get_children():
		if root is MeshInstance3D:
			_index_mesh(root, 0.0, null)
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			_index_mesh(mi, float(root.get_meta("lvl", 0.0)), root)


static func _usable(mi: MeshInstance3D) -> bool:
	return mi.mesh != null and not mi.has_meta("dm_mark") and not mi.has_meta("no_pick") and not mi.has_meta("sticker") and not mi.is_queued_for_deletion()


func _index_mesh(mi: MeshInstance3D, lvl: float, root, roof := false) -> void:
	if not _usable(mi):
		return
	# A door leaf counts as shut, wherever it stands now; the sticker turns with it.
	var hinge = null
	var n: Node = mi
	while n != null and n != root:
		if n.has_meta("swing"):
			hinge = n
			break
		n = n.get_parent()
	roof = roof or mi.has_meta("roof")
	var xf := mi.global_transform
	var shut := Transform3D.IDENTITY
	if hinge != null:
		var h := hinge as Node3D
		var still := h.transform
		still.basis = Basis(Vector3.UP, float(h.get_meta("closed"))) * Basis.from_scale(still.basis.get_scale())
		shut = (h.get_parent() as Node3D).global_transform * still
		xf = shut * h.global_transform.affine_inverse() * xf
	var e := {"mi": mi, "xf": xf, "box": xf * mi.get_aabb(), "lvl": lvl, "roof": roof, "node": hinge if hinge != null else self,
			"node_xf": shut, "key": "%s|%s" % [hinge.get_instance_id() if hinge != null else 0, "%.2f%s" % [lvl, roof]]}
	var a := Vector2i((Vector2(e["box"].position.x, e["box"].position.z) / 4.0).floor())
	var b := Vector2i((Vector2(e["box"].end.x, e["box"].end.z) / 4.0).floor())
	if (b.x - a.x + 1) * (b.y - a.y + 1) > 36:
		_index["wide"].append(e)
		return
	for x in range(a.x, b.x + 1):
		for z in range(a.y, b.y + 1):
			_index.get_or_add(Vector2i(x, z), []).append(e)


# The building's meshes near a box.
func _near(box: AABB) -> Array:
	if not _index_ok:
		_build_index()
	var seen := {}
	var out: Array = []
	var a := Vector2i((Vector2(box.position.x, box.position.z) / 4.0).floor())
	var b := Vector2i((Vector2(box.end.x, box.end.z) / 4.0).floor())
	var lists: Array = [_index["wide"]]
	for x in range(a.x, b.x + 1):
		for z in range(a.y, b.y + 1):
			if _index.has(Vector2i(x, z)):
				lists.append(_index[Vector2i(x, z)])
	for l in lists:
		for e in l:
			if is_instance_valid(e["mi"]) and (e["box"] as AABB).intersects(box) and not seen.has(e["mi"]):
				seen[e["mi"]] = true
				out.append(e)
	return out


func _of_object(id: int, box: AABB) -> Array:
	var out: Array = []
	var node: Node3D = view.props[id]["node"]
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if _usable(mi):
			var b := mi.global_transform * mi.get_aabb()
			if b.intersects(box):
				out.append({"mi": mi, "xf": mi.global_transform, "box": b, "lvl": 0.0, "roof": false, "node": node, "node_xf": node.global_transform,
						"key": "o%d" % id, "id": id})
	return out


# A mesh's triangles: {s: [[vertices, normals, indices, count]], cells, size, wide} (cells only for large ones).
func _tris_of(m: Mesh) -> Dictionary:
	var c = _mesh_cache.get(m.get_instance_id())
	if c != null and c[0].get_ref() == m:
		return c[1]
	var out := {"s": [], "cells": {}, "size": 0.0, "wide": []}
	var total := 0
	for i in m.get_surface_count():
		if m is ArrayMesh and m.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var arr := m.surface_get_arrays(i)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nn = arr[Mesh.ARRAY_NORMAL]
		var ix = arr[Mesh.ARRAY_INDEX]
		var idx: PackedInt32Array = ix if ix != null else PackedInt32Array()
		var n: int = (idx.size() if not idx.is_empty() else v.size()) / 3
		out["s"].append([v, nn if nn != null else PackedVector3Array(), idx, n])
		total += n
	if total > 300:
		var box := m.get_aabb()
		var size := maxf(maxf(box.size.x, maxf(box.size.y, box.size.z)) / clampf(sqrt(total / 4.0), 4.0, 64.0), 0.0001)
		out["size"] = size
		for si in out["s"].size():
			var sf: Array = out["s"][si]
			var v: PackedVector3Array = sf[0]
			var idx: PackedInt32Array = sf[2]
			for t in sf[3]:
				var p := v[idx[t * 3]] if not idx.is_empty() else v[t * 3]
				var q := v[idx[t * 3 + 1]] if not idx.is_empty() else v[t * 3 + 1]
				var r := v[idx[t * 3 + 2]] if not idx.is_empty() else v[t * 3 + 2]
				var a := Vector3i((p.min(q).min(r) / size).floor())
				var b := Vector3i((p.max(q).max(r) / size).floor())
				var ref := Vector2i(si, t)
				if (b.x - a.x + 1) * (b.y - a.y + 1) * (b.z - a.z + 1) > 64:
					out["wide"].append(ref)
					continue
				for x in range(a.x, b.x + 1):
					for y in range(a.y, b.y + 1):
						for z in range(a.z, b.z + 1):
							out["cells"].get_or_add(Vector3i(x, y, z), []).append(ref)
	if _mesh_cache.size() > 2000:
		for k in _mesh_cache.keys():
			if _mesh_cache[k][0].get_ref() == null:
				_mesh_cache.erase(k)
	_mesh_cache[m.get_instance_id()] = [weakref(m), out]
	return out


# Adds a mesh's triangles near `box` (in the sticker's space): [a, b, c, normal, na, nb, nc, box, entry].
func _gather(e: Dictionary, to_base: Transform3D, box: AABB, out: Array) -> void:
	var mesh: Mesh = (e["mi"] as MeshInstance3D).mesh
	var data := _tris_of(mesh)
	var xf: Transform3D = to_base * (e["xf"] as Transform3D)
	if is_zero_approx(xf.basis.determinant()):
		return
	var nb := xf.basis.inverse().transposed()
	var flip := xf.basis.determinant() < 0.0
	var local := (xf.affine_inverse() * box).grow(0.0001)
	var refs: Array = []
	if data["size"] > 0.0:
		var size: float = data["size"]
		var full := mesh.get_aabb().grow(size * 0.01)
		if not full.intersects(local):
			return
		var near := full.intersection(local)
		var a := Vector3i((near.position / size).floor())
		var b := Vector3i((near.end / size).floor())
		var seen := {}
		for x in range(a.x, b.x + 1):
			for y in range(a.y, b.y + 1):
				for z in range(a.z, b.z + 1):
					for ref in data["cells"].get(Vector3i(x, y, z), []):
						seen[ref] = true
		refs = seen.keys()
		refs.append_array(data["wide"])
	else:
		for si in data["s"].size():
			for t in data["s"][si][3]:
				refs.append(Vector2i(si, t))
	for ref: Vector2i in refs:
		var sf: Array = data["s"][ref.x]
		var v: PackedVector3Array = sf[0]
		var idx: PackedInt32Array = sf[2]
		var i := ref.y * 3
		var j := i + (2 if flip else 1)
		var k := i + (1 if flip else 2)
		if not idx.is_empty():
			i = idx[i]
			j = idx[j]
			k = idx[k]
		var p := v[i]
		var q := v[j]
		var r := v[k]
		var lo := p.min(q).min(r)
		if not AABB(lo, p.max(q).max(r) - lo).grow(0.00001).intersects(local):
			continue
		p = xf * p
		q = xf * q
		r = xf * r
		var n := (r - p).cross(q - p)
		var area := n.length()
		if area < 1e-9:
			continue
		n /= area
		var ns: PackedVector3Array = sf[1]
		var smooth := ns.size() == v.size()
		lo = p.min(q).min(r)
		out.append([p, q, r, n, (nb * ns[i]).normalized() if smooth else n, (nb * ns[j]).normalized() if smooth else n,
				(nb * ns[k]).normalized() if smooth else n, AABB(lo, p.max(q).max(r) - lo), e])


# ---------------- Cutting ----------------

# The surface under a sticker, cut to the picture: {groups: {key: {node, v, n, uv, lvl, roof}},
# over: [object ids], ground: bool}, or {} when nothing is there.
func cut(s: Dictionary) -> Dictionary:
	var node = host(s)
	if node is bool:
		return {}  # its object is gone
	var base: Transform3D = (node as Node3D).global_transform if node != null else Transform3D.IDENTITY
	var unit := 1.0 / maxf(base.basis.get_scale().x, 0.0001)  # a metre, in the sticker's space
	var p: Vector3 = s["p"]
	var n: Vector3 = s["n"]
	var w: float = s["w"]
	var h: float = s["h"]
	var reach := Vector2(w, h).length() * 0.5 + FIND * unit
	var box := AABB(p - Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
	var wbox: AABB = base * box
	var meshes: Array = []
	if node != null:
		meshes = _of_object(view.prop_by_uid(int(s["u"])), wbox)
		if s["o"]:
			meshes.append_array(_near(wbox))
	else:
		meshes = _near(wbox)
	if s["o"]:
		for id in view.props:
			if int(view.props[id].get("u", 0)) != int(s["u"]) or int(s["u"]) == 0:
				var at: Vector3 = (view.props[id]["node"] as Node3D).global_position
				if wbox.grow(20.0).has_point(at) and not view.props[id].has("world"):
					meshes.append_array(_of_object(id, wbox))
	var inv := base.affine_inverse()
	var tris: Array = []
	for e in meshes:
		_gather(e, inv, box, tris)
	_inside.clear()
	for e in meshes:
		if e.has("id") and int(view.props[e["id"]].get("u", 0)) != int(s["u"]) and (e["box"] as AABB).has_point(base * (p + n * 0.05 * unit)):
			_inside[e["id"]] = true  # it stands on the picture's middle
	var start := _start(tris, p, n, unit, int(s["u"]))
	if start.is_empty():
		start = _start_beside(tris, s, unit)
	if start.is_empty():
		return {}
	var ax := axes(n, s["r"])
	# Every facet: [polygon [[position, normal, uv in metres]], frame, triangle].
	var facets := _unfold(tris, start[0], start[1], n, ax[0], ax[1], w, h, unit)
	facets = _uncover(facets, tris, unit)
	var groups := {}
	var over := {}
	for f in facets:
		var e: Dictionary = tris[f[2]][8]
		var g = groups.get(e["key"])
		if g == null:
			g = {"node": e["node"], "lvl": e["lvl"], "roof": e["roof"], "xf": (e["node_xf"] as Transform3D).affine_inverse() * base,
					"v": PackedVector3Array(), "n": PackedVector3Array(), "uv": PackedVector2Array()}
			groups[e["key"]] = g
		if e.has("id"):
			over[e["id"]] = true
		var xf: Transform3D = g["xf"]
		var nb := xf.basis.inverse().transposed()
		var poly: Array = f[0]
		for k in range(1, poly.size() - 1):
			for q in [poly[0], poly[k], poly[k + 1]]:
				g["v"].append(xf * (q[0] as Vector3))
				g["n"].append((nb * (q[1] as Vector3)).normalized())
				g["uv"].append(Vector2(q[2].x / w + 0.5, q[2].y / h + 0.5))
	return {"groups": groups, "over": over.keys(), "ground": (tris[start[0]][8]["mi"] as Node).has_meta("terrain") and n.y > 0.3}


# True when the surface a sticker lies on is still there.
func has_surface(s: Dictionary) -> bool:
	var node = host(s)
	if node is bool:
		return false
	if node != null:
		return true
	var p: Vector3 = s["p"]
	var box := AABB(p - Vector3.ONE * FIND, Vector3.ONE * FIND * 2.0)
	var tris: Array = []
	for e in _near(box):
		_gather(e, Transform3D.IDENTITY, box, tris)
	if not _start(tris, p, s["n"], 1.0, 0).is_empty():
		return true
	box = box.grow(Vector2(s["w"], s["h"]).length() * 0.5)
	tris = []
	for e in _near(box):
		_gather(e, Transform3D.IDENTITY, box, tris)
	return not _start_beside(tris, s, 1.0).is_empty()


# A hole (a new doorway) is where the picture's middle was: the surface nearest to it
# under the rest of the picture, so what still has a wall behind it stays.
func _start_beside(tris: Array, s: Dictionary, unit: float) -> Array:
	var ax := axes(s["n"], s["r"])
	var spots: Array = []
	for x in range(-4, 5):
		for y in range(-4, 5):
			spots.append(ax[0] * (x * float(s["w"]) * 0.12) + ax[1] * (y * float(s["h"]) * 0.12))
	spots.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	for d in spots:
		var r := _start(tris, s["p"] + d, s["n"], unit, int(s["u"]))
		if not r.is_empty():
			return [r[0], r[1] - d]
	return []


# The triangle under the point, nearest first: [index, where], or [].
func _start(tris: Array, p: Vector3, n: Vector3, unit: float, u: int) -> Array:
	var best := []
	var best_d := INF
	var far := FIND * unit
	for i in tris.size():
		var t: Array = tris[i]
		if (t[3] as Vector3).dot(n) < 0.5 or not (t[7] as AABB).grow(far).has_point(p):
			continue
		if int(view.props[t[8]["id"]].get("u", -1)) != u if t[8].has("id") else u > 0:
			continue  # it is on that object, not on what the object stands on; or on the floor, not inside what stands there
		for off in [Vector3.ZERO, Vector3(0.0031, 0.0017, 0.0023) * unit, Vector3(-0.0029, -0.0013, -0.0027) * unit]:  # not in the seam between two
			var a: Vector3 = p + off
			var q = Geometry3D.segment_intersects_triangle(a + n * far, a - n * far, t[0], t[1], t[2])
			if q != null:
				var d := absf(((q as Vector3) - p).dot(n)) - (0.0001 * unit if (t[3] as Vector3).dot(n) > 0.9 else 0.0)
				# Of several in one place the topmost.
				if d < best_d:
					best_d = d
					best = [i, q]
				break
	return best


# Spreads the picture from the first triangle over all it reaches.
func _unfold(tris: Array, first: int, at: Vector3, n: Vector3, u: Vector3, v: Vector3, w: float, h: float, unit: float) -> Array:
	var tol := TOL * unit
	var relief := RELIEF * unit
	var rect: Array = [[Vector2(1, 0), -w / 2], [Vector2(-1, 0), -w / 2], [Vector2(0, 1), -h / 2], [Vector2(0, -1), -h / 2]]
	# Which triangles share a corner or lie in the same part of space.
	var corner := {}
	var cells := {}
	var size := maxf(maxf(w, h) / 8.0, 0.1 * unit)
	var wide: Array = []
	var reach := Vector3.ONE * (Vector2(w, h).length() * 0.5 + tol)
	var lim := AABB(at - reach, reach * 2.0)
	for i in tris.size():
		for k in 3:
			corner.get_or_add(Vector3i((tris[i][k] / (0.002 * unit)).round()), []).append(i)
		if not (tris[i][7] as AABB).grow(tol).intersects(lim):
			continue
		var b := (tris[i][7] as AABB).grow(tol).intersection(lim)
		var c0 := Vector3i((b.position / size).floor())
		var c1 := Vector3i((b.end / size).floor())
		if (c1.x - c0.x + 1) * (c1.y - c0.y + 1) * (c1.z - c0.z + 1) > 150:
			wide.append(i)
			continue
		for x in range(c0.x, c1.x + 1):
			for y in range(c0.y, c1.y + 1):
				for z in range(c0.z, c1.z + 1):
					cells.get_or_add(Vector3i(x, y, z), []).append(i)
	var frames: Array = []
	var facets: Array = []
	var taken := {}
	var folds: Array = []  # [distance, triangle, frame it was reached from, contact point]
	frames.append(_frame(at, Vector2.ZERO, n, u, v, null, false, tris, unit, w + h))
	var queue: Array = [[first, 0]]
	var visited := {}  # Vector2i(triangle, frame)
	var beside: Array = []  # those surfaces, on the picture: [corner, corner, corner]
	var covers := {}        # triangle -> whether it is the side of a frame, hinge or such on them
	if absf(n.y) < 0.5:
		# On a wall: what lies beside a door's leaf, a frame or a window belongs to the same side.
		for i in tris.size():
			var t: Array = tris[i]
			if i == first or t[8].has("id") or (t[3] as Vector3).dot(n) < BEND or not (t[7] as AABB).intersects(lim):
				continue
			if absf((t[0] - at).dot(n)) < LEDGE * unit and absf((t[1] - at).dot(n)) < LEDGE * unit and absf((t[2] - at).dot(n)) < LEDGE * unit:
				queue.push_front([i, 0])
				beside.append([_map(frames[0], t[0]), _map(frames[0], t[1]), _map(frames[0], t[2])])
	while true:
		if queue.is_empty():
			# The nearest edge next: the picture reaches every side the short way.
			var bi := -1
			for i in folds.size():
				if not taken.has(folds[i][1]) and (bi < 0 or folds[i][0] < folds[bi][0]):
					bi = i
			if bi < 0:
				break
			var fold: Array = folds[bi]
			folds.remove_at(bi)
			var from: Dictionary = frames[fold[2]]
			var tn: Vector3 = tris[fold[1]][3]
			var c: Vector3 = fold[3]
			var fi := -1
			for i in frames.size():
				var g: Dictionary = frames[i]
				if (g["n"] as Vector3).dot(tn) > 0.985 and absf((c - g["o"]).dot(g["n"])) < tol:
					fi = i
					break
			if fi < 0:
				var axis: Vector3 = (from["n"] as Vector3).cross(tn)
				if axis.length() < 0.01:
					axis = from["u"]  # folded right back
				axis = axis.normalized()
				var turn := Basis(axis, (from["n"] as Vector3).signed_angle_to(tn, axis))
				var into := axis.cross(tn)
				if into.dot((tris[fold[1]][0] + tris[fold[1]][1] + tris[fold[1]][2]) / 3.0 - c) < 0.0:
					into = -into
				var sharp := (from["n"] as Vector3).dot(tn) < 0.5
				if sharp:
					# Going on over the edge must lead onto this side, not onto its back.
					var on := axis.cross(from["n"])
					var way := _map(from, c)
					if Vector2(on.dot(from["u"]), on.dot(from["v"])).dot(way) < 0.0:
						on = -on
					if (turn * on).dot(into) < 0.0:
						continue
				fi = frames.size()
				frames.append(_frame(c, _map(from, c), tn, turn * from["u"], turn * from["v"], into, sharp, tris, unit, w + h))
			queue.append([fold[1], fi])
			continue
		var it: Array = queue.pop_back()
		var ti: int = it[0]
		var fi: int = it[1]
		if taken.has(ti) or visited.has(Vector2i(ti, fi)):
			continue
		visited[Vector2i(ti, fi)] = true
		var t: Array = tris[ti]
		var fr: Dictionary = frames[fi]
		var poly: Array = []
		for k in 3:
			poly.append([t[k], t[4 + k], _map(fr, t[k])])
		for pl in rect:
			poly = _clip(poly, pl[0], pl[1])
		for pl in fr["planes"]:
			poly = _clip(poly, pl[0], pl[1])
		if poly.size() < 3:
			continue
		var parts: Array = [poly]
		for wedge in fr["wedges"]:
			var next: Array = []
			for q in parts:
				next.append_array(_subtract(q, wedge))
			parts = next
			if parts.is_empty():
				break
		if parts.is_empty():
			continue
		taken[ti] = fi
		for q in parts:
			facets.append([q, fi, ti])
		# What touches it.
		var pbox := AABB(parts[0][0][0], Vector3.ZERO)
		for q in parts:
			for c in q:
				pbox = pbox.expand(c[0])
		pbox = pbox.grow(tol)
		var near := {}
		for k in 3:
			for o in corner[Vector3i((t[k] / (0.002 * unit)).round())]:
				near[o] = t[k]
		var c0 := Vector3i((pbox.position / size).floor())
		var c1 := Vector3i((pbox.end / size).floor())
		for x in range(c0.x, c1.x + 1):
			for y in range(c0.y, c1.y + 1):
				for z in range(c0.z, c1.z + 1):
					for o in cells.get(Vector3i(x, y, z), []):
						if not near.has(o):
							near[o] = null
		for o in wide:
			if not near.has(o):
				near[o] = null
		for o: int in near:
			if o == ti or taken.has(o) or visited.has(Vector2i(o, fi)):
				continue
			var x: Array = tris[o]
			if not (x[7] as AABB).intersects(pbox):
				continue
			var facing := (x[3] as Vector3).dot(fr["n"])
			var same := facing >= BEND
			if not same and facing > -0.2:
				var a: float = (x[0] - fr["o"]).dot(fr["n"])
				var b: float = (x[1] - fr["o"]).dot(fr["n"])
				var c: float = (x[2] - fr["o"]).dot(fr["n"])
				same = maxf(a, maxf(b, c)) - minf(a, minf(b, c)) < relief
			var touch = near[o] if same else null
			for q in parts:
				if touch != null:
					break
				touch = _contact(q, t, x, tol)
			if touch == null:
				continue
			if same:
				queue.append([o, fi])
			elif not beside.is_empty() and _covers(covers, o, x, at, n, frames[0], beside, unit):
				pass  # the picture stays flat there instead of folding round every strip
			else:
				folds.append([_map(fr, touch).length(), o, fi, touch])
	return facets


# True for the narrow side of something that sticks out of the wall the picture is on
# (a door's frame): the wall goes on behind the place just next to it.
static func _covers(known: Dictionary, o: int, t: Array, at: Vector3, n: Vector3, f: Dictionary, wall: Array, unit: float) -> bool:
	if not known.has(o):
		known[o] = _on_wall(t, at, n, f, wall, unit)
	return known[o]


static func _on_wall(t: Array, at: Vector3, n: Vector3, f: Dictionary, wall: Array, unit: float) -> bool:
	for k in 3:
		if absf((t[k] - at).dot(n)) > LEDGE * unit:
			return false
	var c := _map(f, (t[0] + t[1] + t[2]) / 3.0 + t[3] * 0.02 * unit)
	return wall.any(func(q): return Geometry2D.point_is_inside_triangle(c, q[0], q[1], q[2]))


# Where a point falls on the picture, in metres from its middle.
static func _map(f: Dictionary, p: Vector3) -> Vector2:
	var d: Vector3 = p - f["o"]
	return f["uv"] + Vector2(d.dot(f["u"]), d.dot(f["v"]))


# One flat side. into: from the edge it was reached over into this side; the picture
# lies only beyond a sharp edge. Walls standing on it hide what is behind them, seen
# from the picture's middle: a picture that goes up a wall doesn't come out behind it.
func _frame(o: Vector3, uv: Vector2, n: Vector3, u: Vector3, v: Vector3, into, sharp: bool, tris: Array, unit: float, far: float) -> Dictionary:
	var f := {"o": o, "uv": uv, "n": n, "u": u, "v": v, "planes": [], "wedges": []}
	var dir := Vector2.ZERO
	if into != null:
		dir = Vector2((into as Vector3).dot(u), (into as Vector3).dot(v)).normalized()
		if sharp:
			f["planes"].append([dir, uv.dot(dir) - 0.004 * unit])
	var up := LEDGE * unit
	for t in tris:
		if absf((t[3] as Vector3).dot(n)) > 0.5 or _inside.has(t[8].get("id")):
			continue
		var ends: Array = []
		for k in 3:
			var a: Vector3 = t[k]
			var b: Vector3 = t[(k + 1) % 3]
			var ha := (a - o).dot(n) - up
			var hb := (b - o).dot(n) - up
			if (ha > 0.0) != (hb > 0.0):
				ends.append(_map(f, a.lerp(b, ha / (ha - hb))))
		if ends.size() != 2:
			continue
		var a: Vector2 = ends[0]
		var b: Vector2 = ends[1]
		if into != null and maxf((a - uv).dot(dir), (b - uv).dot(dir)) < 0.15 * unit:
			continue  # the side it came from
		if minf(a.length(), b.length()) > far and Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b).length() > far:
			continue
		if absf(a.cross(b)) < 1e-7 * unit * unit:
			continue
		var quad := PackedVector2Array([a, b, b + b.normalized() * far * 1000.0, a + a.normalized() * far * 1000.0])
		f["wedges"].append(quad)
	return f


# Where a triangle touches a facet, or null.
static func _contact(poly: Array, t: Array, x: Array, tol: float):
	var box: AABB = (x[7] as AABB).grow(tol)
	for i in poly.size():
		var a: Vector3 = poly[i][0]
		var b: Vector3 = poly[(i + 1) % poly.size()][0]
		if box.intersects_segment(a, b) == null and not box.has_point(a):
			continue
		var hit = Geometry3D.segment_intersects_triangle(a, b, x[0], x[1], x[2])
		if hit != null:
			return hit
		hit = Geometry3D.segment_intersects_triangle(a + x[3] * tol, a - x[3] * tol, x[0], x[1], x[2])
		if hit != null:
			return hit
		for k in 3:
			var c := Geometry3D.get_closest_points_between_segments(a, b, x[k], x[(k + 1) % 3])
			if c[0].distance_to(c[1]) < tol:
				return c[0]
	# A corner or an edge of it inside the facet.
	for k in 3:
		for seg in [[x[k] + t[3] * tol, x[k] - t[3] * tol], [x[k], x[(k + 1) % 3]]]:
			for i in range(1, poly.size() - 1):
				var hit = Geometry3D.segment_intersects_triangle(seg[0], seg[1], poly[0][0], poly[i][0], poly[i + 1][0])
				if hit != null:
					return hit
	return null


# Keeps the part of a polygon where uv . n >= d.
static func _clip(poly: Array, n: Vector2, d: float) -> Array:
	var out: Array = []
	var count := poly.size()
	for i in count:
		var a: Array = poly[i]
		var b: Array = poly[(i + 1) % count]
		var da := n.dot(a[2]) - d
		var db := n.dot(b[2]) - d
		if da >= 0.0:
			out.append(a)
		if (da > 0.0 and db < 0.0) or (da < 0.0 and db > 0.0):
			var k := da / (da - db)
			out.append([a[0].lerp(b[0], k), a[1].lerp(b[1], k), a[2].lerp(b[2], k)])
	return out if out.size() >= 3 else []


# A polygon without the part under a convex shape: its pieces.
static func _subtract(poly: Array, shape: PackedVector2Array) -> Array:
	var area := 0.0
	for i in shape.size():
		area += shape[i].cross(shape[(i + 1) % shape.size()])
	if absf(area) < 1e-9:
		return [poly]
	var planes: Array = []
	for i in shape.size():
		var a := shape[i]
		var e := shape[(i + 1) % shape.size()] - a
		if e.length() < 1e-7:
			continue
		var n := Vector2(-e.y, e.x).normalized() * signf(area)  # inwards
		var out_of_it := true
		for q in poly:
			if n.dot(q[2]) - n.dot(a) > 1e-6:
				out_of_it = false
				break
		if out_of_it:
			return [poly]
		planes.append([n, n.dot(a)])
	var out: Array = []
	var rest := poly
	for pl in planes:
		var outside := _clip(rest, -(pl[0] as Vector2), -float(pl[1]))
		if outside.size() >= 3 and _area(outside) > 1e-8:
			out.append(outside)
		rest = _clip(rest, pl[0], pl[1])
		if rest.is_empty():
			break
	return out


static func _area(poly: Array) -> float:
	var out := 0.0
	for i in range(1, poly.size() - 1):
		out += (poly[i][2] - poly[0][2]).cross(poly[i + 1][2] - poly[0][2])
	return absf(out) * 0.5


# Two layers close over each other (a carpet of grass on a floor): only the upper one
# carries the picture, or it would show twice.
func _uncover(facets: Array, tris: Array, unit: float) -> Array:
	var infos: Array = []
	for f in facets:
		var r := Rect2(f[0][0][2], Vector2.ZERO)
		for q in f[0]:
			r = r.expand(q[2])
		infos.append([r, f, _area(f[0]) > 1e-7 * unit * unit])
	infos.sort_custom(func(a, b): return a[0].position.x < b[0].position.x)
	var hide := {}  # index -> [shapes over it]
	for i in infos.size():
		if not infos[i][2]:
			continue
		var ri: Rect2 = infos[i][0]
		for j in range(i + 1, infos.size()):
			var rj: Rect2 = infos[j][0]
			if rj.position.x >= ri.end.x:
				break
			if not infos[j][2] or infos[i][1][1] != infos[j][1][1] or rj.position.y >= ri.end.y or rj.end.y <= ri.position.y:
				continue
			var ti: Array = tris[infos[i][1][2]]
			var tj: Array = tris[infos[j][1][2]]
			if infos[i][1][2] != infos[j][1][2] and [ti[0], ti[1], ti[2]].any(func(c): return c == tj[0] or c == tj[1] or c == tj[2]):
				continue  # neighbours in one mesh
			var a: Array = infos[i][1][0]
			var b: Array = infos[j][1][0]
			var both := a
			var shape := _shape(b)
			var turn := 0.0
			for k in shape.size():
				turn += shape[k].cross(shape[(k + 1) % shape.size()])
			for k in shape.size():
				var e := shape[(k + 1) % shape.size()] - shape[k]
				var n := Vector2(-e.y, e.x) * signf(turn)
				both = _clip(both, n, n.dot(shape[k]))
				if both.is_empty():
					break
			if both.is_empty() or _area(both) < 1e-6 * unit * unit:
				continue
			var mid := Vector2.ZERO
			var pa := Vector3.ZERO
			for q in both:
				mid += q[2]
				pa += q[0]
			mid /= both.size()
			pa /= both.size()
			# b's surface at the same spot of the picture.
			var tb: Array = tris[infos[j][1][2]]
			var na: Vector3 = tris[infos[i][1][2]][3]
			var gap := 0.0
			var den := na.dot(tb[3])
			if absf(den) > 0.1:
				gap = (tb[0] - pa).dot(tb[3]) / den
			if absf(gap) > 0.12 * unit:
				continue
			if gap > 0.0004 * unit or (gap > -0.0004 * unit and infos[j][1][2] < infos[i][1][2]):
				hide.get_or_add(i, []).append(shape)
			else:
				hide.get_or_add(j, []).append(_shape(a))
	var out: Array = []
	for i in infos.size():
		var parts: Array = [infos[i][1][0]]
		for shape in hide.get(i, []):
			var next: Array = []
			for q in parts:
				next.append_array(_subtract(q, shape))
			parts = next
		for q in parts:
			out.append([q, infos[i][1][1], infos[i][1][2]])
	return out


static func _shape(poly: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for q in poly:
		out.append(q[2])
	return out
