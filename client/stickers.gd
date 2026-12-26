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

# Cutting can take long under a large picture on a house or a tree (sticker_cut.gd): it
# runs on other threads. Until a sticker that was placed or moved is ready, the GM sees a
# stand-in: the picture thrown straight onto what the camera sees there.

const SceneFx := preload("res://scene_fx.gd")
const Cut := preload("res://sticker_cut.gd")
const FIND := Cut.FIND
const SLICE_USEC := 5000       # work per frame when many are cut again
const RUSH_USEC := 2000       # a moved sticker is waited for this long per frame, before its stand-in shows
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
# The stand-in: a box around the sticker's place, on whatever is seen inside it.
const STAND_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D picture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
varying flat mat4 to_local;
varying flat vec3 out_of;
void vertex() {
	to_local = inverse(MODEL_MATRIX);
	out_of = normalize(MODEL_MATRIX[2].xyz);
}
void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, textureLod(depth_tex, SCREEN_UV, 0.0).r) * 2.0 - 1.0, 1.0);
	v.xyz /= v.w;
	vec3 q = (to_local * INV_VIEW_MATRIX * vec4(v.xyz, 1.0)).xyz;
	vec3 n = normalize(cross(dFdx(v.xyz), dFdy(v.xyz)));
	n = dot(n, v.xyz) > 0.0 ? -n : n;
	vec2 at = vec2(q.x, -q.y) + 0.5;
	vec4 c = textureGrad(picture, at, dFdx(at), dFdy(at)) * tint;
	if (any(greaterThan(abs(q), vec3(0.5))) || dot(n, (VIEW_MATRIX * vec4(out_of, 0.0)).xyz) < 0.5) {
		discard;
	}
	NORMAL = n;
	LIGHT_VERTEX = v.xyz;
	ALBEDO = c.rgb;
	ALPHA = c.a;
	ROUGHNESS = 0.92;
}
"""

signal built(s: Dictionary)    # a sticker's mesh is ready

var view                       # the SceneView
var hold := Callable()         # GM: true while a mouse button is down (the surfaces still move)
var ghosts := false            # GM building: stickers hidden at the start show faintly
var states := {}               # name (lower case) -> shown? as scripts left it
var surfaces_changed := false  # GM: something stickers may have lain on changed (dm_mode.gd prunes)

var _index := {}               # Vector2i cell -> [entries] of the building's meshes; "wide" -> large ones
var _index_ok := false
var _index_left = null         # what still has to go into it, null = not begun
var _mesh_cache := {}          # mesh instance id -> [WeakRef(mesh), its triangles]
var _mats := {}                # key -> WeakRef(material)
var _wait := {}                # texture id -> [WeakRef(material)] until it is here
var _alpha := {}               # texture id -> Image (for clicks), null = solid
var _ranks_ok := true
var _touched := {}             # ids of objects that moved: stickers over them are cut again
var _touch_ms := 0
var _shader: Shader
var _stand_shader: Shader
var _stand_box: BoxMesh
var _ended: Array = []         # cuts called off, until their threads have stopped
var loose := {}                # GM: the next sticker, under the mouse (dm_stickers.gd)


func _ready() -> void:
	view.tex.texture_loaded.connect(_on_texture)


func _exit_tree() -> void:
	for s in view.stickers + [loose]:
		_call_off(s)
	for job in _ended:
		WorkerThreadPool.wait_for_task_completion(job.task)
	_ended = []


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
	if not (s["n"] as Vector3).is_normalized():  # (a saved one stays what it is)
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
	_index_left = null
	_alpha.clear()
	_touched.clear()


func _drop(s: Dictionary) -> void:
	_call_off(s)
	_hide_stand(s)
	_drop_pieces(s)


func _drop_pieces(s: Dictionary) -> void:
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
	_index_left = null
	_index = {}
	surfaces_changed = true
	view.soft_fx.joins.changed(view.EVERYWHERE if area == null else area)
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


# The sticker under the mouse, which isn't in the scene (yet), moved or changed: its new values.
func follow(d: Dictionary) -> void:
	loose.merge(d, true)
	loose["rank"] = 254
	loose["now"] = true
	_begin(loose)
	_rush(loose)


func let_go() -> void:
	if not loose.is_empty():
		_drop(loose)
		loose = {}


# The one under the mouse stays where it is, with what is cut of it so far. Its index.
func keep() -> int:
	var s := loose
	loose = {}
	view.stickers.append(s)
	_ranks_ok = false
	return view.stickers.size() - 1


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
		if s.get("stale", false):
			_begin(s)
		_rush(s)
	var out := PackedVector3Array()
	var moving: bool = s.get("now", false)  # its mesh isn't ready: just its size and place
	if not moving and not s.has("edges"):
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
	for x in s["edges"] if not moving else []:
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


static func axes(n: Vector3, r: float) -> Array:
	return Cut.axes(n, r)


# ---------------- Every frame ----------------

func _process(_delta: float) -> void:
	for i in range(_ended.size() - 1, -1, -1):
		if WorkerThreadPool.is_task_completed(_ended[i].task):
			WorkerThreadPool.wait_for_task_completion(_ended[i].task)
			_ended.remove_at(i)
	if view.scene_loading or (view.stickers.is_empty() and loose.is_empty()):
		return
	if not _touched.is_empty() and Time.get_ticks_msec() - _touch_ms > 150:
		_find_touched()
	work(hold.is_valid() and hold.call())
	if not loose.is_empty() and loose.has("job"):
		_go_on(loose, Time.get_ticks_usec() + RUSH_USEC)
	if not _ranks_ok:
		_rank()


# Cuts what has to be cut, a little per call. True when all are done.
func work(held := false) -> bool:
	var until := Time.get_ticks_usec() + SLICE_USEC
	var most := clampi(OS.get_processor_count() - 1, 1, 4)
	var busy := 0
	for s in view.stickers:
		if s.has("job"):
			busy += 1
	var done := true
	for s in view.stickers:
		var now: bool = s.get("now", false)
		if s.get("stale", false) and (not held or now) and (busy < most or now) and Time.get_ticks_usec() < until:
			if s.has("fall"):
				_fall(s)
			busy += 0 if s.has("job") else 1
			_begin(s)
			if now and hold.is_valid() and not view.scene_loading:
				_rush(s)
		if s.has("job"):
			_go_on(s, until)
		done = done and not s.has("job") and not s.get("stale", false)
	return done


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

# Starts cutting a sticker's mesh. The one it has stays until the new one is ready.
func _begin(s: Dictionary) -> void:
	_call_off(s)
	s.erase("stale")
	s.erase("edges")
	var job := Cut.new()
	for k in ["p", "n", "r", "w", "h", "u", "o"]:
		job.s[k] = s[k]
	s["job"] = job


func _call_off(s: Dictionary) -> void:
	if s.has("job"):
		var job: Cut = s["job"]
		job.stop = true
		if job.task >= 0:
			_ended.append(job)
		s.erase("job")


# One step further: finds its surfaces, starts the thread, shows the result.
func _go_on(s: Dictionary, until: int) -> void:
	var job: Cut = s["job"]
	if job.task < 0:
		if not _surfaces(job, until):
			return
		job.task = WorkerThreadPool.add_task(job.run, not view.scene_loading)
	if WorkerThreadPool.is_task_completed(job.task):
		WorkerThreadPool.wait_for_task_completion(job.task)
		s.erase("job")
		_show(s, job)


# Waits a moment for one the GM is moving; most are ready at once. Else its stand-in shows.
func _rush(s: Dictionary) -> void:
	var until := Time.get_ticks_usec() + RUSH_USEC
	while s.has("job") and Time.get_ticks_usec() < until:
		_go_on(s, until)
		if s.has("job"):
			OS.delay_usec(50)
	if s.has("job"):
		_stand(s)


# What a cut needs to know: its surfaces with their triangles. False = not yet ready.
func _surfaces(job: Cut, until: int) -> bool:
	if job.todo.is_empty() and job.meshes.is_empty():
		var s: Dictionary = job.s
		var node = host(s)
		if node is bool:
			return true  # its object is gone
		if (node == null or s["o"]) and not _index_ok and not _build_index(until):
			return false
		job.base = (node as Node3D).global_transform if node != null else Transform3D.IDENTITY
		job.unit = 1.0 / maxf(job.base.basis.get_scale().x, 0.0001)
		var reach := Vector2(s["w"], s["h"]).length() * 0.5 + FIND * job.unit
		job.box = AABB(s["p"] - Vector3.ONE * reach, Vector3.ONE * reach * 2.0)
		var wbox: AABB = job.base * job.box
		if node != null:
			job.todo = _of_object(view.prop_by_uid(int(s["u"])), wbox)
			if s["o"]:
				job.todo.append_array(_near(wbox))
		else:
			job.todo = _near(wbox)
		if s["o"]:
			for id in view.props:
				if int(view.props[id].get("u", 0)) != int(s["u"]) or int(s["u"]) == 0:
					var at: Vector3 = (view.props[id]["node"] as Node3D).global_position
					if wbox.grow(20.0).has_point(at) and not view.props[id].has("world"):
						job.todo.append_array(_of_object(id, wbox))
	while job.meshes.size() < job.todo.size():
		if Time.get_ticks_usec() > until:
			return false
		var e: Dictionary = job.todo[job.meshes.size()].duplicate()
		if is_instance_valid(e["mi"]) and (e["mi"] as MeshInstance3D).mesh != null:
			e["data"] = _tris_of((e["mi"] as MeshInstance3D).mesh)
			e["ground"] = (e["mi"] as Node).has_meta("terrain")
		else:
			e["data"] = {"s": [], "size": 0.0, "sorted": true}
		job.meshes.append(e)
	return true


# Puts the mesh that was cut in the scene; none when no surface is there.
func _show(s: Dictionary, job: Cut) -> void:
	s.erase("now")
	s.erase("edges")
	_hide_stand(s)
	_drop_pieces(s)
	_ranks_ok = _ranks_ok and is_same(s, loose)
	s["box"] = AABB()
	var on = host(s)
	s["host"] = on.get_instance_id() if on is Node3D else 0
	var res := job.result
	for g in res.get("groups", {}).values():
		if not is_instance_valid(g["node"]):
			s["stale"] = true  # what it was on was built anew meanwhile
			continue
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
	built.emit(s)


# The picture where the sticker will be, until its mesh is ready.
func _stand(s: Dictionary) -> void:
	for q in s.get("pieces", []):
		if is_instance_valid(q):
			(q as Node3D).visible = false
	var mi = s.get("stand")
	if mi == null:
		if _stand_shader == null:
			_stand_shader = Shader.new()
			_stand_shader.code = STAND_SHADER + SceneFx.LIGHT_CODE.replace("instance uniform float holds_light", "const float holds_light")
			_stand_box = BoxMesh.new()
		mi = MeshInstance3D.new()
		mi.mesh = _stand_box
		mi.material_override = ShaderMaterial.new()
		mi.material_override.shader = _stand_shader
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.set_meta("no_pick", true)
		mi.set_meta("sticker", s)
		add_child(mi)
		s["stand"] = mi
	var size := Vector2(s["w"], s["h"]) * grown(s)
	var at := world(s)
	mi.transform = Transform3D(Basis(at.basis.x.normalized() * size.x, at.basis.y.normalized() * size.y,
			at.basis.z.normalized() * maxf(0.6, maxf(size.x, size.y) * 0.5)), at.origin)
	var m: ShaderMaterial = mi.material_override
	var t: Texture2D = view.tex.get_texture(s["t"], 0) if s["t"] != "" else null
	var c := Color.html(str(s["c"]))
	c.a = float(s["a"])
	m.set_shader_parameter("tint", c)
	m.set_shader_parameter("picture", t)
	m.render_priority = mini(int(s.get("rank", 0)), 127)
	mi.visible = t != null


func _hide_stand(s: Dictionary) -> void:
	if s.has("stand"):
		(s["stand"] as Node).queue_free()
		s.erase("stand")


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
	return mi.get_parent() != self or (view._shown(float(mi.get_meta("lvl"))) and (not mi.get_meta("roof_part") or view.sees_roof((mi.transform * mi.get_aabb()).end.y)))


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

# The building's and the ground's meshes by place, made once after every change. False = the time is up, go on later.
func _build_index(until := -1) -> bool:
	if _index_left == null:
		_index = {"wide": []}
		_index_left = []
		for list in [view.walls, view.roofs]:
			for v in list.values():
				_index_left.append([v["node"], is_same(list, view.roofs)])
		for root in view._room_root.get_children() + view.rock.get_children():
			_index_left.append([root])
		_index_left.reverse()
	while not _index_left.is_empty():
		if until >= 0 and Time.get_ticks_usec() > until:
			return false
		var x: Array = _index_left.pop_back()
		var root = x[0]
		if not is_instance_valid(root):
			continue
		if x.size() > 1:
			_index_mesh(root, 0.0, null, x[1])
			continue
		if root is MeshInstance3D:
			_index_mesh(root, 0.0, null)
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			_index_mesh(mi, float(root.get_meta("lvl", 0.0)), root)
	_index_left = null
	_index_ok = true
	return true


static func _usable(mi: MeshInstance3D) -> bool:
	return mi.mesh != null and not mi.has_meta("dm_mark") and not mi.has_meta("no_pick") and not mi.has_meta("sticker") and not mi.is_queued_for_deletion()


func _index_mesh(mi: MeshInstance3D, lvl: float, root, roof := false) -> void:
	if not _usable(mi) or mi.has_meta("beyond"):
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
	# The open ground around the chunks goes along with the camera, so it isn't in the index.
	for mi: MeshInstance3D in view.sheet.beyond if view.sheet != null else []:
		var at := mi.global_transform * mi.get_aabb()
		if at.intersects(box) and _usable(mi):
			out.append({"mi": mi, "xf": mi.global_transform, "box": at, "lvl": 0.0, "roof": false, "node": self, "node_xf": Transform3D.IDENTITY, "key": "0|0.00false"})
	return out


func _of_object(id: int, box: AABB) -> Array:
	var out: Array = []
	var node: Node3D = view.props[id]["node"]
	for mi: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		if _usable(mi):
			var b := mi.global_transform * mi.get_aabb()
			if b.intersects(box):
				out.append({"mi": mi, "xf": mi.global_transform, "box": b, "lvl": 0.0, "roof": false, "node": node, "node_xf": node.global_transform,
						"key": "o%d" % id, "id": id, "u": int(view.props[id].get("u", 0))})
	return out


# A mesh's triangles: {s: [[vertices, normals, indices, count]], box, total, and by place (sticker_cut.gd _sort)}.
func _tris_of(m: Mesh) -> Dictionary:
	var c = _mesh_cache.get(m.get_instance_id())
	if c != null and c[0].get_ref() == m:
		return c[1]
	var out := {"s": [], "cells": {}, "size": 0.0, "wide": [], "box": m.get_aabb(), "total": 0, "sorted": false, "lock": Mutex.new()}
	for i in m.get_surface_count():
		if m is ArrayMesh and m.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		if m is ArrayMesh and m.surface_get_name(i) == "m":
			continue  # (carved.gd: lies over triangles that are there already)
		var arr := m.surface_get_arrays(i)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nn = arr[Mesh.ARRAY_NORMAL]
		var ix = arr[Mesh.ARRAY_INDEX]
		var idx: PackedInt32Array = ix if ix != null else PackedInt32Array()
		var n: int = (idx.size() if not idx.is_empty() else v.size()) / 3
		out["s"].append([v, nn if nn != null else PackedVector3Array(), idx, n])
		out["total"] += n
	out["sorted"] = out["total"] <= 300  # small ones are looked through whole
	if _mesh_cache.size() > 2000:
		for k in _mesh_cache.keys():
			if _mesh_cache[k][0].get_ref() == null:
				_mesh_cache.erase(k)
	_mesh_cache[m.get_instance_id()] = [weakref(m), out]
	return out


# True when the surface a sticker lies on is still there.
func has_surface(s: Dictionary) -> bool:
	var node = host(s)
	if node is bool:
		return false
	if node != null:
		return true
	var p: Vector3 = s["p"]
	var cut := Cut.new()
	var box := AABB(p - Vector3.ONE * FIND, Vector3.ONE * FIND * 2.0)
	var tris: Array = []
	for e in _near(box):
		e = e.duplicate()
		e["data"] = _tris_of((e["mi"] as MeshInstance3D).mesh)
		cut.gather(e, Transform3D.IDENTITY, box, tris)
	if not cut.start(tris, p, s["n"], 1.0, 0).is_empty():
		return true
	box = box.grow(Vector2(s["w"], s["h"]).length() * 0.5)
	tris = []
	for e in _near(box):
		e = e.duplicate()
		e["data"] = _tris_of((e["mi"] as MeshInstance3D).mesh)
		cut.gather(e, Transform3D.IDENTITY, box, tris)
	return not cut.start_beside(tris, s, 1.0).is_empty()
