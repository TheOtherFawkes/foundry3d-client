extends Node3D
# One 3D model as the whole scene (scene JSON "model"): its real shape counts. One walks on its floors,
# stairs and slopes, on every storey, and its walls stop bodies, sight and light, without anything having
# to be drawn over it. hollow.gd asks it together with the carved caves (carved.gd), with the same questions.
#
#   "model": {"id", "n": name, "s": size (1 = as modelled, 1 unit = 1 m), "x", "y", "z": where its origin
#             lies (squares), "r": turn in degrees, "u": which way is up in the file (UPS; missing = Y)}
#
# The file is a GLB in custom_models.gd (kept as it is; id = its SHA-256). It is read in the background.
# For rays (floors, sight, light, the mouse) all its triangles are in Godot's TriangleMesh; bodies are tested
# against them in a physics space of our own that never runs (nothing else in the game uses physics).
#
# Names in the file mean something, as in Godot's own import and in Unreal:
#   door ...            a door: it turns on its origin (or its edge), with "slide" in its name it slides
#   ...-colonly, UCX_   isn't drawn, but stops bodies
#   ...-nocol           is drawn, but stops nobody

const CustomModels := preload("res://custom_models.gd")
const Models := preload("res://models.gd")
const LADDER_RUN := 0.27        # a ladder steeper than 1 : this is climbed as if it leaned so much
const TREAD := 0.04            # squares: how deep the unseen steps on a ladder are
const FLAT := 0.5              # what is less steep than this (cosine) is floor: up to 60 degrees
const LIFT := 0.02             # above the world's ground, or both would show in turns
const HEAD := 0.6              # a floor needs that much room above it
const BODY_TOP := 1.0          # a body is tested from one step up (SceneView.STEP_UP) to here
const NARROW := 0.12           # gaps between boards: the floor beside the feet, so far off, holds them too
const CHUNK := 8000            # triangles in one physics shape
const BIG := 24.0              # squares: a mesh wider than this and with
const MANY := 20000            # ... more triangles than this is drawn in parts, so that lamps and the camera only take what they need
const PART := 16.0
const CUT := 1.5               # Roofs off: the GM sees what is up to so far above the build level
const NOT_LEAF := ["frame", "way", "doorway", "jamb", "trim", "sill", "hinge", "hinges", "casing", "threshold", "step"]

const UPS := ["Y", "Z", "X", "-Y", "-Z", "-X"]

signal finished                # what was asked for is there (or can't be had)

var view
var spec := {}                 # as in the scene ({} = no model)
var rev := 0                   # changes with every change of the shape
var problem := ""              # why it isn't there
var leaves := {}               # name -> its door: {a, b, y, h, at: hinge, node, closed, swing, slide}
var _ladders: Array = []       # (_find_ladders)
var _file := {}                # what was read of the file: {id, root, tris, ...} (_read)
var _task := -1
var _out: Array = []
var _made_for := []            # what is built now
var _solid: TriangleMesh       # what bodies are stopped by and stand on
var _faces := PackedVector3Array()  # its corners
var _seen: TriangleMesh        # what stops sight and light
var _drawn: TriangleMesh       # everything one sees, glass too
var _box := AABB()
var _root: Node3D
var _space := RID()
var _body := RID()
var _shapes: Array = []
var _waiting := PackedVector3Array()  # triangles that aren't in the physics space yet
var _waiting_at := 0
var _probe: PhysicsShapeQueryParameters3D
var _probe_shape := RID()
var _probe_r := 0.0
var _levels: Array = []
var _cells := {}
var _cut := INF                # the GM looks in from above: nothing above this height shows
var _cut_mats := {}            # material -> the one that is cut off


func setup(owner_view) -> void:
	view = owner_view


func is_empty() -> bool:
	return _solid == null


# Something is asked for that isn't built yet.
func busy() -> bool:
	return not spec.is_empty() and problem == "" and _made_for != _want()


func clear() -> void:
	spec = {}
	problem = ""
	_forget()


func _forget() -> void:
	_wait()
	if _made_for.is_empty() and _root == null:
		return
	rev += 1
	_made_for = []
	_solid = null
	_seen = null
	_drawn = null
	_faces = PackedVector3Array()
	_ladders = []
	_box = AABB()
	_levels = []
	_cells = {}
	leaves = {}
	_waiting = PackedVector3Array()
	_waiting_at = 0
	_free_space()
	if _root != null:
		remove_child(_root)
		_root.queue_free()
		_root = null


func _exit_tree() -> void:
	_wait()
	_free_space()
	_drop_file()


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		for o in _out:
			if o is Dictionary and o.has("root") and not is_same(o.get("root"), _file.get("root")):
				(o["root"] as Node).free()
		_out = []


func _drop_file() -> void:
	if _file.has("root"):
		(_file["root"] as Node).free()
	_file = {}


# ---------------- In the scene ----------------

static func file_of(scene: Dictionary) -> String:
	return str(clean(scene.get("model")).get("id", ""))


static func clean(d) -> Dictionary:
	if not d is Dictionary or not CustomModels.is_valid_id(str(d.get("id", ""))):
		return {}
	var num := func(k: String, usual: float, most: float) -> float:
		var v = d.get(k)
		return clampf(float(v), -most, most) if (v is float or v is int) and is_finite(float(v)) else usual
	var out := {"id": str(d["id"]), "n": str(d.get("n", "")).left(120), "s": maxf(num.call("s", 1.0, 1.0e6), 0.0001),
			"x": num.call("x", 0.0, 1.0e6), "y": num.call("y", 0.0, 1.0e6), "z": num.call("z", 0.0, 1.0e6), "r": num.call("r", 0.0, 1.0e6)}
	var up := int(num.call("u", 0.0, 99.0))
	if up > 0 and up < UPS.size():
		out["u"] = up
	return out


# What of the file is wanted: which one, stood up which way.
static func key_of(d: Dictionary) -> String:
	return "" if d.is_empty() else str(d["id"]) + ("+%d" % d["u"] if d.has("u") else "")


func to_data() -> Dictionary:
	return spec.duplicate()


func load_data(d) -> void:
	var now := clean(d)
	if now == spec:
		return
	spec = now
	problem = ""
	if spec.is_empty():
		_forget()
	set_process(true)


func _want() -> Array:
	return [key_of(spec), spec.get("s"), spec.get("x"), spec.get("y"), spec.get("z"), spec.get("r"), _active_doors()]


# Which of its doors are doors in this scene; the others belong to the walls.
func _active_doors() -> Array:
	var out: Array = []
	for info in view.door_info:
		if info.has("m"):
			out.append(info["m"])
	out.sort()
	return out


# From the file's own space (metres) to the scene.
static func place_of(d: Dictionary) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(d["r"])).scaled(Vector3.ONE * (float(d["s"]) / Models.SQUARE)), Vector3(d["x"], d["y"] + LIFT, d["z"]))


func _process(_delta: float) -> void:
	if work():
		set_process(false)


# One step on, a few milliseconds. True when nothing is left to do.
func work() -> bool:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return false
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		_take(_out.pop_back() if not _out.is_empty() else null)
		_out = []
	if spec.is_empty() or problem != "":
		return true
	if _made_for != _want():
		if _file.get("id") != key_of(spec):
			if not CustomModels.has_file(spec["id"]):
				if CustomModels.has_failed(spec["id"]):
					_fail("Its 3D model couldn't be loaded from Foundry")
					return true
				return false  # on its way (custom_models.gd)
			var path := CustomModels.CACHE_DIR.path_join(spec["id"] + ".glb")
			var up := int(spec.get("u", 0))
			_task = WorkerThreadPool.add_task(func(): _out.append(_read(path, up)))
			return false
		var want := _want()
		var at := place_of(spec)
		var file := _file
		_task = WorkerThreadPool.add_task(func(): _out.append(_shape(file, at, want)))
		return false
	if _waiting_at < _waiting.size():
		_fill_space()
		return _waiting_at >= _waiting.size()
	return true


func _fail(why: String) -> void:
	problem = why
	_forget()
	push_warning(why)
	finished.emit()


func _take(got) -> void:
	if not got is Dictionary:
		return
	if got.has("error"):
		_fail(got["error"])
	elif got.has("root"):
		if key_of(spec) != got["id_of"]:
			(got["root"] as Node).free()  # another one is wanted by now
			return
		_drop_file()
		_file = got
		_file["id"] = got["id_of"]
	elif got["want"] == _want():
		_show(got)


# ---------------- Reading the file (in the background) ----------------

static func _read(path: String, up := 0) -> Dictionary:
	var id := path.get_file().get_basename() + ("+%d" % up if up > 0 else "")
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return {"error": "The scene's 3D model can't be read"}
	var pics := _limit_pictures(state)
	var root = doc.generate_scene(state)
	if not root is Node3D:
		if root != null:
			root.free()
		return {"error": "There is nothing in the scene's 3D model"}
	if up > 0:
		var stand: Basis = [Basis(), Basis(Vector3.RIGHT, -PI / 2.0), Basis(Vector3.BACK, PI / 2.0), Basis(Vector3.RIGHT, PI),
				Basis(Vector3.RIGHT, PI / 2.0), Basis(Vector3.BACK, -PI / 2.0)][up]
		for c in root.get_children():
			if c is Node3D:
				c.transform = Transform3D(stand) * c.transform
	# Its lamps, cameras and movements stay out: lights are the GM's to place.
	for kind in ["Light3D", "Camera3D", "AnimationPlayer"]:
		for n in root.find_children("*", kind, true, false):
			for c in n.get_children():
				n.remove_child(c)
				n.get_parent().add_child(c)
			n.get_parent().remove_child(n)
			n.free()
	var parts: Array = []  # {node, xf, mesh, solid, shown, glass: per surface, faces: [corners per surface], door}
	var split := {}  # mesh -> the same with its glass apart
	var plain := {}
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		if not pics.is_empty() and mi.mesh is ArrayMesh and mi.mesh.get_blend_shape_count() == 0:
			if not split.has(mi.mesh):
				split[mi.mesh] = _split_glass(mi.mesh, pics, plain)
			mi.mesh = split[mi.mesh]
		var p := {"node": mi, "xf": Models._local_xf(mi, root), "solid": true, "shown": true, "ladder": false, "door": "", "faces": [], "glass": []}
		var n: Node = mi
		while n != null and n != root:
			var said := str(n.name).to_lower()
			if said.ends_with("colonly") or said.begins_with("ucx_"):
				p["shown"] = false
			elif said.ends_with("nocol"):
				p["solid"] = false
			if words(str(n.name)).any(func(w): return w in ["ladder", "ladders"]):
				p["ladder"] = true
			if _is_door(str(n.name)):
				p["door"] = str(n.name)  # (the topmost one: a door's handle belongs to it)
				p["door_node"] = n
			n = n.get_parent()
		for i in mi.mesh.get_surface_count():
			if mi.mesh is ArrayMesh and mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
				p["faces"].append(PackedVector3Array())
				p["glass"].append(true)
				continue
			var one := ArrayMesh.new()
			if mi.mesh.get_surface_count() > 1:
				one.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mi.mesh.surface_get_arrays(i))
			p["faces"].append(p["xf"] * (one if mi.mesh.get_surface_count() > 1 else mi.mesh).get_faces())
			p["glass"].append(_see_through(mi.get_active_material(i)))
		parts.append(p)
	if parts.is_empty():
		root.free()
		return {"error": "There is nothing in the scene's 3D model"}
	var out := {"id_of": id, "root": root, "parts": parts, "doors": _find_leaves(parts, root)}
	box_of(out)
	return out


# Pictures at twice the size of those of objects: a whole scene is seen from close by.
# Returns those with see-through parts: {texture: its Image}.
static func _limit_pictures(state: GLTFState) -> Dictionary:
	var done := {}
	var clear := {}
	var most := Models.texture_side * 2
	for m in state.get_materials():
		if not m is BaseMaterial3D:
			continue
		for slot in BaseMaterial3D.TEXTURE_MAX:
			var t: Texture2D = m.get_texture(slot)
			if t == null:
				continue
			if not done.has(t):
				done[t] = t
				var img := t.get_image()
				if img != null and not img.is_empty():
					if img.is_compressed():
						img.decompress()
					var side := maxi(img.get_width(), img.get_height())
					if side > most:
						var k := float(most) / side
						img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
					if not img.has_mipmaps():
						img.generate_mipmaps()
					done[t] = ImageTexture.create_from_image(img)
					done[t].set_meta("solid", img.detect_alpha() == Image.ALPHA_NONE)
					if not done[t].get_meta("solid"):
						clear[done[t]] = img
			m.set_texture(slot, done[t])
		# Many programs save everything as see-through; what isn't is drawn like everything else.
		var pic: Texture2D = m.albedo_texture
		if m.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA and m.albedo_color.a > 0.98 and (pic == null or pic.get_meta("solid", false)):
			m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	return clear


# Often one picture is on everything, the glass of the windows too. The triangles that aren't see-through
# anywhere become a surface of their own, or the whole house would count, and be drawn, as glass.
static func _split_glass(mesh: ArrayMesh, pics: Dictionary, plain: Dictionary) -> ArrayMesh:
	var out := ArrayMesh.new()
	var split := false
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		var kind := mesh.surface_get_primitive_type(i)
		var arrays := mesh.surface_get_arrays(i)
		var clear := PackedInt32Array()
		if kind == Mesh.PRIMITIVE_TRIANGLES and _see_through(m) and m.albedo_color.a > 0.98 and pics.has(m.albedo_texture) and arrays[Mesh.ARRAY_TEX_UV] != null:
			var img: Image = pics[m.albedo_texture]
			var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var index := PackedInt32Array()
			if arrays[Mesh.ARRAY_INDEX] != null:
				index = arrays[Mesh.ARRAY_INDEX]
			else:
				index.resize(uvs.size())
				for k in index.size():
					index[k] = k
			var whole := PackedInt32Array()
			var by := Vector2(m.uv1_scale.x, m.uv1_scale.y)
			var off := Vector2(m.uv1_offset.x, m.uv1_offset.y)
			for k in range(0, index.size() - 2, 3):
				var three := index.slice(k, k + 3)
				(clear if _shows_through(img, uvs[three[0]] * by + off, uvs[three[1]] * by + off, uvs[three[2]] * by + off) else whole).append_array(three)
			if not whole.is_empty():
				split = true
				if not plain.has(m):
					plain[m] = m.duplicate()
					plain[m].transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
				arrays[Mesh.ARRAY_INDEX] = whole
				out.add_surface_from_arrays(kind, arrays)
				out.surface_set_material(out.get_surface_count() - 1, plain[m])
				if clear.is_empty():
					continue
				arrays[Mesh.ARRAY_INDEX] = clear
		out.add_surface_from_arrays(kind, arrays)
		out.surface_set_material(out.get_surface_count() - 1, m)
	return out if split else mesh


# Is the picture see-through anywhere in this triangle? Looked at every few pixels, a little inside its edge.
static func _shows_through(img: Image, a: Vector2, b: Vector2, c: Vector2) -> bool:
	var size := Vector2(img.get_size())
	var mid := (a + b + c) / 3.0
	a = a.lerp(mid, 0.1)
	b = b.lerp(mid, 0.1)
	c = c.lerp(mid, 0.1)
	var n := clampi(ceili(maxf(((b - a) * size).length(), ((c - a) * size).length()) / 8.0), 2, 24)
	for i in n + 1:
		for j in n + 1 - i:
			var at := a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n)
			if img.get_pixel(posmod(int(floorf(at.x * size.x)), int(size.x)), posmod(int(floorf(at.y * size.y)), int(size.y))).a < 0.9:
				return true
	return false


static func _see_through(m: Material) -> bool:
	return m is BaseMaterial3D and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED


static func words(text: String) -> Array:
	var out: Array = []
	var word := ""
	for i in text.length():
		var c := text[i]
		var letter := c.to_lower() != c.to_upper()
		if not letter or (c == c.to_upper() and word != "" and word[-1] == word[-1].to_lower()):
			if word != "":
				out.append(word.to_lower())
			word = ""
		if letter:
			word += c
	if word != "":
		out.append(word.to_lower())
	return out


static func _is_door(text: String) -> bool:
	var w := words(text)
	return "door" in w and not w.any(func(x): return x in NOT_LEAF)


# The door leaves among the parts: name -> {box: [middle, along, half length, half thickness], low, high, origin, slide}.
static func _find_leaves(parts: Array, root: Node3D) -> Dictionary:
	var by := {}
	for p in parts:
		if p["door"] != "":
			by.get_or_add(p["door"], []).append(p)
	var out := {}
	for name in by:
		var flat := PackedVector2Array()
		var low := INF
		var high := -INF
		for p in by[name]:
			for f: PackedVector3Array in p["faces"]:
				for v in f:
					flat.append(Vector2(v.x, v.z))
					low = minf(low, v.y)
					high = maxf(high, v.y)
		var box := _tight(flat)
		# (a whole wall with "door" in its name, or a trapdoor, isn't one)
		if box.is_empty() or box[3] > box[2] * 0.6 or high - low < box[2] * 0.5:
			for p in by[name]:
				p["door"] = ""
			continue
		var o: Vector3 = Models._local_xf(by[name][0]["door_node"], root).origin
		out[name] = {"box": box, "low": low, "high": high, "origin": Vector2(o.x, o.z),
				"slide": words(name).any(func(w): return w.begins_with("slid"))}
	return out


# The narrowest box around points: [middle, direction along, half length, half width].
static func _tight(pts: PackedVector2Array) -> Array:
	var ring := Geometry2D.convex_hull(pts)
	var best: Array = []
	var least := INF
	for i in ring.size() - 1:
		var d := (ring[i + 1] - ring[i])
		if d.length() < 0.0001:
			continue
		d = d.normalized()
		var n := d.orthogonal()
		var a := Vector2(INF, INF)
		var b := Vector2(-INF, -INF)
		for q in ring:
			var at := Vector2(q.dot(d), q.dot(n))
			a = a.min(at)
			b = b.max(at)
		var size := (b - a) / 2.0
		if size.x * size.y < least:
			least = size.x * size.y
			var mid := (a + b) / 2.0
			best = [d * mid.x + n * mid.y, d, size.x, size.y] if size.x >= size.y else [d * mid.x + n * mid.y, n, size.y, size.x]
	return best


# ---------------- Its shape in the scene (in the background) ----------------

func _shape(file: Dictionary, at: Transform3D, want: Array) -> Dictionary:
	var solid := PackedVector3Array()
	var seen := PackedVector3Array()
	var drawn := PackedVector3Array()
	var same := true  # everything solid is seen, and the other way round
	var clear_too := false
	var climb := PackedVector3Array()
	for p in file["parts"]:
		if p["door"] in want[-1]:
			continue
		for i in p["faces"].size():
			var f: PackedVector3Array = at * (p["faces"][i] as PackedVector3Array)
			if p["ladder"]:
				climb.append_array(f)
			elif p["solid"]:
				solid.append_array(f)
			if p["shown"]:
				drawn.append_array(f)
				if not p["glass"][i]:
					seen.append_array(f)
				else:
					clear_too = true
			same = same and p["solid"] and p["shown"] and not p["ladder"]
	var out := {"want": want, "at": at, "walls": solid, "faces": solid, "solid": _tris(solid), "ladders": []}
	if not climb.is_empty():
		out["ladders"] = _find_ladders(climb, out["solid"])
		var steps := solid.duplicate()
		for l in out["ladders"]:
			steps.append_array(_treads(l))
		out["faces"] = steps
		out["solid"] = _tris(steps)
	out["drawn"] = out["solid"] if same else _tris(drawn)
	out["seen"] = out["drawn"] if not clear_too else _tris(seen)
	var box := AABB(drawn[0] if not drawn.is_empty() else at.origin, Vector3.ZERO)
	for f in [solid, drawn]:
		for v in f:
			box = box.expand(v)
	out["box"] = box
	out["levels"] = _find_levels(solid)
	var show: Array = []
	for p in file["parts"]:
		if p["shown"]:
			show.append([p, _in_parts(p["node"].mesh, p["xf"], at)])
	out["show"] = show
	return out


static func _tris(faces: PackedVector3Array) -> TriangleMesh:
	var tm := TriangleMesh.new()
	if faces.is_empty() or not tm.create_from_faces(faces):
		tm.create_from_faces(PackedVector3Array([Vector3(0, -1.0e6, 0), Vector3(0.001, -1.0e6, 0), Vector3(0, -1.0e6, 0.001)]))
	return tm


# The heights of its storeys: where a good part of its floors lies.
static func _find_levels(faces: PackedVector3Array) -> Array:
	var bins := {}
	for i in range(0, faces.size(), 3):
		var n := (faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i])
		if n.y > 0.0 and n.y * n.y > 0.9 * n.length_squared():
			var b := roundi((faces[i].y + faces[i + 1].y + faces[i + 2].y) / 3.0 * 20.0)
			bins[b] = bins.get(b, 0.0) + n.y / 2.0
	var keys: Array = bins.keys().filter(func(b): return bins[b] >= 4.0)
	keys.sort_custom(func(a, b): return bins[a] > bins[b])
	var out: Array = []
	for b in keys:  # the biggest first; close to one there is no other (a carpet, a step)
		var y := maxf(b / 20.0, 0.0)
		if not out.any(func(o): return absf(o - y) < 0.8):
			out.append(0.0 if y < 0.1 else snappedf(y, 0.05))
	out.sort()
	return out


# A big mesh in parts: [ArrayMesh, ...], [] = it stays as it is.
static func _in_parts(mesh: Mesh, xf: Transform3D, at: Transform3D) -> Array:
	var whole := at * xf
	var box := whole * mesh.get_aabb()
	var count := 0
	for i in mesh.get_surface_count():
		count += (mesh.surface_get_array_index_len(i) if mesh.surface_get_array_index_len(i) > 0 else mesh.surface_get_array_len(i)) / 3 if mesh is ArrayMesh else 0
	if count < MANY or maxf(box.size.x, box.size.z) < BIG:
		return []
	var out := {}  # square -> ArrayMesh
	for s in mesh.get_surface_count():
		if (mesh as ArrayMesh).surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
			return []
		var arrays: Array = mesh.surface_get_arrays(s)
		var pts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx == null or idx.is_empty():
			idx = PackedInt32Array(range(pts.size()))
		var world := whole * pts
		var where := {}  # square -> its corners
		for i in range(0, idx.size(), 3):
			var m := (world[idx[i]] + world[idx[i + 1]] + world[idx[i + 2]]) / 3.0
			var c := Vector2i(floori(m.x / PART), floori(m.z / PART))
			if not where.has(c):
				where[c] = PackedInt32Array()
			where[c].append_array(PackedInt32Array([idx[i], idx[i + 1], idx[i + 2]]))
		for c in where:
			var st := SurfaceTool.new()
			var piece := arrays.duplicate()
			piece[Mesh.ARRAY_INDEX] = where[c]
			# (only the corners it uses)
			var num := {}
			var used := PackedInt32Array()
			var order := PackedInt32Array()
			for i in where[c]:
				if not num.has(i):
					num[i] = used.size()
					used.append(i)
				order.append(num[i])
			for k in Mesh.ARRAY_MAX:
				if k == Mesh.ARRAY_INDEX or piece[k] == null:
					continue
				piece[k] = _pick(piece[k], used, pts.size())
			piece[Mesh.ARRAY_INDEX] = order
			st = null
			if not out.has(c):
				out[c] = ArrayMesh.new()
			out[c].add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, piece)
			out[c].surface_set_material(out[c].get_surface_count() - 1, mesh.surface_get_material(s))
	return out.values()


static func _pick(list, used: PackedInt32Array, points: int):
	var per: int = list.size() / points
	var out = list.duplicate()
	out.resize(used.size() * per)
	for i in used.size():
		for k in per:
			out[i * per + k] = list[used[i] * per + k]
	return out


# ---------------- Showing it ----------------

func _show(got: Dictionary) -> void:
	_forget()
	rev += 1
	_made_for = got["want"]
	_solid = got["solid"]
	_faces = got["faces"]
	_seen = got["seen"]
	_drawn = got["drawn"]
	_box = got["box"]
	_levels = got["levels"]
	_waiting = got["walls"]
	_ladders = got["ladders"]
	_waiting_at = 0
	_space = PhysicsServer3D.space_create()
	_body = PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(_body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_space(_body, _space)
	_root = Node3D.new()
	add_child(_root)
	var at: Transform3D = got["at"]
	var hinges := {}
	for d in _file["doors"]:
		hinges[d] = _hang(d, at)
	for x in got["show"]:
		var p: Dictionary = x[0]
		var src: MeshInstance3D = p["node"]
		for mesh in (x[1] if not x[1].is_empty() else [src.mesh]):
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			for i in src.get_surface_override_material_count():
				if x[1].is_empty() and src.get_surface_override_material(i) != null:
					mi.set_surface_override_material(i, src.get_surface_override_material(i))
			mi.material_override = src.material_override
			mi.set_meta("rock", true)  # rays go through ray(), not through the mesh
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if p["glass"].all(func(g): return g) \
					else GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
			var here: Transform3D = at * p["xf"]
			if p["door"] in _made_for[-1]:
				var hinge: Node3D = hinges[p["door"]]
				mi.remove_meta("rock")  # doors are found by the mouse one by one
				mi.transform = hinge.transform.affine_inverse() * here
				hinge.add_child(mi)
			else:
				mi.transform = here
				_root.add_child(mi)
	_cut_now()
	finished.emit()


# The doors in the file: their names.
# Its file is read: how big it is, and its doors, are known.
func is_read() -> bool:
	return not spec.is_empty() and _file.get("id") == key_of(spec)


# Around all of it, in the file's own space (metres).
func file_box() -> AABB:
	return box_of(_file)


static func box_of(file: Dictionary) -> AABB:
	if not file.has("box"):
		var b := AABB()
		var first := true
		for p in file["parts"]:
			for f: PackedVector3Array in p["faces"]:
				for v in f:
					b = AABB(v, Vector3.ZERO) if first else b.expand(v)
					first = false
		file["box"] = b
	return file["box"]


# The file of the model that is wanted now, read already (_read).
func give(file: Dictionary) -> void:
	if _task >= 0:
		(file["root"] as Node).free()  # it is being read here too
		return
	_take(file)


func found_doors() -> Array:
	return _file["doors"].keys() if _file.has("doors") else []


func door_middle(name: String) -> Vector3:
	var d: Dictionary = _file["doors"][name]
	return place_of(spec) * Vector3(d["box"][0].x, d["low"], d["box"][0].y)


# A door's hinge in the scene, and what scene_view.gd has to know about the door.
func _hang(name: String, at: Transform3D) -> Node3D:
	var d: Dictionary = _file["doors"][name]
	var k := at.basis.get_scale().x
	var flat := func(p: Vector2) -> Vector2:
		var v := at * Vector3(p.x, 0, p.y)
		return Vector2(v.x, v.z)
	var mid: Vector2 = flat.call(d["box"][0])
	var a: Vector2 = flat.call(d["box"][0] - d["box"][1] * d["box"][2])
	var b: Vector2 = flat.call(d["box"][0] + d["box"][1] * d["box"][2])
	var origin: Vector2 = flat.call(d["origin"])
	# The hinge: where its origin is, if that is at one edge; else the edge further from another door beside it.
	var length := a.distance_to(b)
	var beside := INF
	var other = null
	for o in _file["doors"]:
		var q: Vector2 = flat.call(_file["doors"][o]["box"][0])
		if o != name and q.distance_to(mid) < minf(beside, length * 1.6):
			beside = q.distance_to(mid)
			other = q
	var at_edge := origin.distance_to(a) < length * 0.3 or origin.distance_to(b) < length * 0.3
	if (origin.distance_to(b) < origin.distance_to(a)) if at_edge else (other != null and b.distance_to(other) > a.distance_to(other)):
		var x := a
		a = b
		b = x
	var hinge := Node3D.new()
	var y: float = (at * Vector3(0, d["low"], 0)).y
	var dir := (b - a) / maxf(length, 0.001)
	var closed := -atan2(dir.y, dir.x)
	hinge.transform = Transform3D(Basis(Vector3.UP, closed), Vector3(a.x, y, a.y))
	hinge.set_meta("closed", closed)
	hinge.set_meta("swing", 0.0)
	if d["slide"]:
		# To the side where there is no other door.
		var way := -dir if other == null or (other as Vector2).distance_to(b) < (other as Vector2).distance_to(a) else dir
		hinge.set_meta("slide", Vector3(way.x, 0, way.y) * length * 0.95)
		hinge.set_meta("shut", hinge.position)
	else:
		# To the side where there is more room.
		var side := Vector2(-dir.y, dir.x)
		var from := Vector3(a.x, y + (d["high"] - d["low"]) * k * 0.5, a.y) + Vector3(dir.x, 0, dir.y) * length * 0.5
		var room := func(s: float) -> float:
			var hit := _seen.intersect_ray(from + Vector3(side.x, 0, side.y) * s * (d["box"][3] * k + 0.05), Vector3(side.x, 0, side.y) * s)
			return minf(from.distance_to(hit["position"]) if not hit.is_empty() else INF, length * 1.1)
		var right: float = room.call(1.0)
		var left: float = room.call(-1.0)
		var middle := _box.get_center()
		var inwards := side.dot(Vector2(middle.x, middle.z) - mid) > 0.0
		# (a turn of -90 degrees takes +x to +z, which is `side`)
		hinge.set_meta("swing", -PI / 2.0 if (right > left if absf(right - left) > 0.05 else inwards) else PI / 2.0)
	_root.add_child(hinge)
	leaves[name] = {"a": a, "b": b, "y": maxf(y, 0.0), "h": (d["high"] - d["low"]) * k, "node": hinge}
	return hinge


# ---------------- Bodies ----------------

func _free_space() -> void:
	for r in _shapes + [_body, _space, _probe_shape]:
		if (r as RID).is_valid():
			PhysicsServer3D.free_rid(r)
	_shapes = []
	_body = RID()
	_space = RID()
	_probe_shape = RID()
	_probe = null


func _fill_space() -> void:
	var t := Time.get_ticks_usec()
	while _waiting_at < _waiting.size() and Time.get_ticks_usec() - t < 4000:
		var s := PhysicsServer3D.concave_polygon_shape_create()
		PhysicsServer3D.shape_set_data(s, {"faces": _waiting.slice(_waiting_at, _waiting_at + CHUNK * 3), "backface_collision": true})
		PhysicsServer3D.body_add_shape(_body, s)
		_shapes.append(s)
		_waiting_at += CHUNK * 3
	if _waiting_at >= _waiting.size():
		_waiting = PackedVector3Array()
		_waiting_at = 0
		_probe = PhysicsShapeQueryParameters3D.new()
		_probe_shape = PhysicsServer3D.cylinder_shape_create()
		_probe_r = 0.0
		_probe.shape_rid = _probe_shape


# Room between a body and the model's walls (INF = plenty); negative = so deep in one. What it can
# step over doesn't count.
func gap(p: Vector3, radius: float) -> float:
	if _probe == null or not _box.grow(1.0).has_point(p + Vector3(0, 0.5, 0)):
		return INF
	var low: float = view.STEP_UP + 0.02
	if _probe_r != radius:
		_probe_r = radius
		PhysicsServer3D.shape_set_data(_probe_shape, {"radius": radius, "height": BODY_TOP - low})
	p.y = _on_ladder(p, radius)
	_probe.transform = Transform3D(Basis.IDENTITY, p + Vector3(0, (low + BODY_TOP) / 2.0, 0))
	var pairs := PhysicsServer3D.space_get_direct_state(_space).collide_shape(_probe, 64)
	var deep := 0.0
	for i in range(0, pairs.size(), 2):
		deep = maxf(deep, Vector2(pairs[i].x - pairs[i + 1].x, pairs[i].z - pairs[i + 1].z).length())
	return -deep if deep > 0.002 else INF


# ---------------- Ladders ----------------

# Parts named "ladder" are climbed by walking at them, however steep they are: {a, b: foot and head on the map,
# w: half its width, y0, y1, c: how far on the floor at its head begins}. One part may hold several.
static func _find_ladders(faces: PackedVector3Array, solid: TriangleMesh) -> Array:
	# What lies close together is one ladder: its rungs often don't touch the poles.
	var heaps: Array = []  # [AABB, points]
	for i in range(0, faces.size(), 3):
		var me := [AABB(faces[i], Vector3.ZERO).expand(faces[i + 1]).expand(faces[i + 2]), faces.slice(i, i + 3)]
		for k in range(heaps.size() - 1, -1, -1):
			if heaps[k][0].grow(0.15).intersects(me[0].grow(0.15)):
				me = [me[0].merge(heaps[k][0]), heaps[k][1] + me[1]]
				heaps.remove_at(k)
		heaps.append(me)
	var out: Array = []
	for h in heaps:
		var box: AABB = h[0]
		var y0 := box.position.y
		var y1 := box.end.y
		if y1 - y0 < 0.5:
			continue
		var ends := [Rect2(), Rect2()]  # around its foot and its head
		var n := [0, 0]
		var flat := PackedVector2Array()
		for v: Vector3 in h[1]:
			flat.append(Vector2(v.x, v.z))
			for e in 2:
				if absf(v.y - [y0, y1][e]) < (y1 - y0) * 0.15:
					ends[e] = Rect2(flat[-1], Vector2.ZERO) if n[e] == 0 else ends[e].expand(flat[-1])
					n[e] += 1
		var a: Vector2 = ends[0].get_center()
		var b: Vector2 = ends[1].get_center()
		var dir := (b - a).normalized()
		if (b - a).length() < 0.1:
			# Upright: it leads to the side where there is a floor at its head.
			var tight := _tight(flat)
			if tight.is_empty():
				continue
			dir = (tight[1] as Vector2).orthogonal()
			if _landing(solid, b, dir, y0, y1).is_empty() and not _landing(solid, b, -dir, y0, y1).is_empty():
				dir = -dir
		var side := dir.orthogonal()
		var wide := 0.0
		for q in flat:
			wide = maxf(wide, absf((q - a).dot(side)))
		var l := {"y0": y0, "y1": y1, "w": maxf(wide, 0.4), "c": 0.0}
		var land := _landing(solid, b, dir, y0, y1)
		if not land.is_empty():
			# It often sticks out above the floor it leads to.
			var keep := clampf((land[1] - y0) / (y1 - y0), 0.0, 1.0)
			b = a.lerp(b, keep)
			l["c"] = maxf((land[0] - b).dot(dir), 0.0) + 0.05
			l["y1"] = land[1]
		var least: float = (l["y1"] - y0) * LADDER_RUN
		if (b - a).dot(dir) < least:
			a = b - dir * least
		l.merge({"a": a, "b": b})
		out.append(l)
	return out


# The floor at a ladder's head: [where, height], or [].
static func _landing(solid: TriangleMesh, b: Vector2, dir: Vector2, y0: float, y1: float) -> Array:
	for i in range(1, 9):
		var p := b + dir * (i * 0.1)
		var hit := solid.intersect_ray(Vector3(p.x, y1 + 0.3, p.y), Vector3.DOWN)
		if not hit.is_empty() and absf(hit["normal"].y) >= FLAT and hit["position"].y > lerpf(y0, y1, 0.5):
			return [p, hit["position"].y]
	return []


# Steps nobody sees, flat and close together, so everything that looks for floors finds them.
static func _treads(l: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	var run: Vector2 = l["b"] - l["a"]
	var dir := run.normalized()
	var side: Vector2 = dir.orthogonal() * l["w"]
	var n := maxi(ceili(run.length() / TREAD), 1)
	for i in n + (1 if l["c"] > 0.0 else 0):
		var p: Vector2 = l["a"] + run * (float(i) / n)
		var q: Vector2 = l["a"] + run * (float(i + 1) / n) if i < n else l["b"] + dir * l["c"]
		var y: float = lerpf(l["y0"], l["y1"], minf(float(i + 1) / n, 1.0))
		var c := [p - side, q - side, q + side, p + side].map(func(v): return Vector3(v.x, y, v.y))
		if (c[2] - c[0]).cross(c[1] - c[0]).y < 0.0:
			c.reverse()
		out.append_array(PackedVector3Array([c[0], c[1], c[2], c[0], c[2], c[3]]))
	return out


# How high a body counts for the walls around it: on a ladder it gets over the edge of the floor above it.
func _on_ladder(p: Vector3, radius: float) -> float:
	for l in _ladders:
		var run: Vector2 = l["b"] - l["a"]
		var d: Vector2 = Vector2(p.x, p.z) - (l["a"] as Vector2)
		var along: float = d.dot(run.normalized())
		if along < 0.0 or along > run.length() + l["c"] or absf(d.dot(run.normalized().orthogonal())) > l["w"]:
			continue
		var steep: float = (l["y1"] - l["y0"]) / run.length()
		if absf(minf(l["y0"] + along * steep, l["y1"]) - p.y) < 0.6:
			return maxf(p.y, minf(l["y0"] + (along + radius + 0.05) * steep, l["y1"]))
	return p.y


# ---------------- Floors ----------------

# Straight down from height hi to lo, everything there that is a floor: [heights], from above.
func _floors(p: Vector2, hi: float, lo: float) -> Array:
	var out: Array = []
	var from := Vector3(p.x, hi + HEAD, p.y)
	var above := INF
	var into := false  # the last surface was the top of something
	var n := 0
	while from.y > lo and n < 64:
		n += 1
		var hit := _solid.intersect_ray(from, Vector3.DOWN)
		if hit.is_empty() or hit["position"].y < lo - 0.001:
			break
		var y: float = hit["position"].y
		var i: int = hit["face_index"] * 3
		var top := (_faces[i + 2] - _faces[i]).cross(_faces[i + 1] - _faces[i]).y > 0.0
		if y <= hi + 0.001 and absf(hit["normal"].y) >= FLAT and above - y >= HEAD and not (into and not top):
			out.append(y)
		above = y
		into = top
		from.y = y - 0.004
	return out


# The floor under a body whose feet are at from_y: it steps up as much as one can. -INF = none.
func floor_at(p: Vector2, from_y: float) -> float:
	if _solid == null or not _over_it(p):
		return -INF
	var got := _drop(p, from_y)
	if got < from_y - 0.3:
		# Between two boards, or on the very edge.
		for d in [Vector2(NARROW, 0), Vector2(-NARROW, 0), Vector2(0, NARROW), Vector2(0, -NARROW)]:
			var y := _drop(p + d, from_y)
			if y > from_y - 0.3:
				got = maxf(got, y)
	return got


func _drop(p: Vector2, from_y: float) -> float:
	var from := Vector3(p.x, from_y + view.STEP_UP, p.y)
	for i in 16:
		var hit := _solid.intersect_ray(from, Vector3.DOWN)
		if hit.is_empty():
			return -INF
		if absf(hit["normal"].y) >= FLAT:
			return hit["position"].y
		from.y = hit["position"].y - 0.004
	return -INF


func _over_it(p: Vector2) -> bool:
	return p.x >= _box.position.x and p.x <= _box.end.x and p.y >= _box.position.z and p.y <= _box.end.z


# The floor nearest to y at p, no further away than `far`, or -INF.
func near(p: Vector2, y: float, far := 1.5) -> float:
	var best := -INF
	if _solid == null or not _over_it(p):
		return best
	for f in _floors(p, y + far, y - far):
		if absf(f - y) < absf(best - y) - 0.001:
			best = f
	return best


# The lowest floor from `down` below y to `up` above it, or -INF.
func stand(p: Vector2, y: float, down: float, up: float, _strict := false) -> float:
	if _solid == null or not _over_it(p):
		return -INF
	var all := _floors(p, y + up, y - down)
	return all[-1] if not all.is_empty() else -INF


# On one of its floors?
func inside(p: Vector2, y: float) -> bool:
	return near(p, y, 0.3) > -INF


func levels() -> Array:
	return _levels


# The free squares on its floors at level y, for whatever is placed at random.
func cells(y: float) -> Array:
	if _solid == null:
		return []
	var key := snappedf(y, 0.01)
	if not _cells.has(key):
		var out: Array = []
		for x in range(ceili(_box.position.x), floori(_box.end.x) + 1):
			for z in range(ceili(_box.position.z), floori(_box.end.z) + 1):
				var on := near(Vector2(x, z), y, 0.6)
				if on > -INF and gap(Vector3(x, on, z), 0.3) >= 0.0:
					out.append(Vector2i(x, z))
		_cells[key] = out
	return _cells[key]


# ---------------- Sight, light, rain, the mouse ----------------

func between(a: Vector3, b: Vector3) -> bool:
	return _seen != null and (_box.intersects_segment(a, b) or _box.has_point(a)) and not _seen.intersect_segment(a, b).is_empty()


# How far along the way from a to b its first wall stands, seen from above, for each of the directions `ways`
# is about (as in mist_light.gd). far = how far to look; b_y = how high it ends there.
func first_walls(a: Vector3, far: float, b_y: float, ways: PackedFloat32Array) -> void:
	if _seen == null or not _box.grow(far).has_point(a):
		return
	for i in ways.size():
		var way := Vector2.from_angle((i + 0.5) * TAU / ways.size())
		var hit := _seen.intersect_segment(a, Vector3(a.x + way.x * far, b_y, a.z + way.y * far))
		if not hit.is_empty():
			ways[i] = minf(ways[i], Vector2(hit["position"].x - a.x, hit["position"].z - a.z).length())


# Something of it over p?
func over(p: Vector3) -> bool:
	return _drawn != null and _over_it(Vector2(p.x, p.z)) and not _drawn.intersect_ray(p + Vector3(0, 1.0, 0), Vector3.UP).is_empty()


# Its highest point there, or -INF.
func top(p: Vector2) -> float:
	if _drawn == null or not _over_it(p):
		return -INF
	var hit := _drawn.intersect_ray(Vector3(p.x, _box.end.y + 1.0, p.y), Vector3.DOWN)
	return hit["position"].y if not hit.is_empty() else -INF


# What is over a spot on a floor at y, or -INF: nothing.
func ceiling(p: Vector2, y: float) -> float:
	if _drawn == null or not _over_it(p):
		return -INF
	var hit := _drawn.intersect_ray(Vector3(p.x, y + 0.6, p.y), Vector3.UP)
	return hit["position"].y if not hit.is_empty() else -INF


# Where the mouse ray meets what is seen of it: {position, normal, node}, or {}.
func ray(from: Vector3, dir: Vector3, far := 4000.0) -> Dictionary:
	if _drawn == null:
		return {}
	var start := from
	if from.y > _cut:
		if dir.y >= 0.0:
			return {}
		start = from + dir * ((from.y - _cut) / -dir.y)
	var hit := _drawn.intersect_ray(start, dir)
	if hit.is_empty() or hit["position"].y > _cut + 0.001 or from.distance_to(hit["position"]) > far:
		return {}
	return {"position": hit["position"], "normal": hit["normal"], "node": _root.get_child(0) if _root.get_child_count() > 0 else self}


# For other threads (lamp_share.gd): the same questions about light only.
func box() -> AABB:
	return _box


# (above: around all of it)
func light_mesh() -> TriangleMesh:
	return _seen


# ---------------- The GM looks in from above ----------------

func cut_at(y: float) -> void:
	if y == _cut:
		return
	_cut = y
	_cut_now()


func is_cut() -> bool:
	return _cut < INF and _drawn != null


func _cut_now() -> void:
	if _root == null:
		return
	var on := _cut < _box.end.y
	for mi: MeshInstance3D in _root.find_children("*", "MeshInstance3D", true, false):
		if not mi.has_meta("own"):
			if not on:
				continue
			var own: Array = [mi.material_override]
			for i in mi.get_surface_override_material_count():
				own.append(mi.get_surface_override_material(i))
			mi.set_meta("own", own)
		var own: Array = mi.get_meta("own")
		mi.material_override = null if on else own[0]
		for i in mi.get_surface_override_material_count():
			mi.set_surface_override_material(i, _cut_mat(own[0] if own[0] != null else own[i + 1] if own[i + 1] != null else mi.mesh.surface_get_material(i)) if on else own[i + 1])
	for m in _cut_mats.values():
		m.set_shader_parameter("cut", _cut)


static var _cut_shaders: Array = []


# The same look without what is higher than the cut; what one sees from behind there is dark.
func _cut_mat(m: Material) -> ShaderMaterial:
	if _cut_mats.has(m):
		return _cut_mats[m]
	if _cut_shaders.is_empty():
		for glass in 2:
			var s := Shader.new()
			s.code = view.fx.with_light(CUT_CODE.replace("//ALPHA", "ALPHA = c.a;" if glass == 1 else ""))
			_cut_shaders.append(s)
	var b := m as BaseMaterial3D
	var out := ShaderMaterial.new()
	out.shader = _cut_shaders[1 if b != null and b.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA else 0]
	if b != null:
		out.set_shader_parameter("tint", b.albedo_color)
		if b.albedo_texture != null:
			out.set_shader_parameter("picture", b.albedo_texture)
		if b.normal_enabled and b.normal_texture != null:
			out.set_shader_parameter("bumps", b.normal_texture)
			out.set_shader_parameter("bump", b.normal_scale)
		out.set_shader_parameter("rough", b.roughness)
		out.set_shader_parameter("points_tint", b.vertex_color_use_as_albedo)
		out.set_shader_parameter("uv_scale", b.uv1_scale)
		out.set_shader_parameter("uv_off", b.uv1_offset)
		out.set_shader_parameter("two_sides", b.cull_mode == BaseMaterial3D.CULL_DISABLED)
		if b.transparency in [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.TRANSPARENCY_ALPHA_HASH]:
			out.set_shader_parameter("holes", maxf(b.alpha_scissor_threshold, 0.01))
		if b.emission_enabled:
			out.set_shader_parameter("glow", Color(b.emission * b.emission_energy_multiplier, 1.0))
	out.set_shader_parameter("cut", _cut)
	_cut_mats[m] = out
	return out


const CUT_CODE := """shader_type spatial;
render_mode cull_disabled, specular_disabled;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec4 glow : source_color = vec4(0.0);
uniform sampler2D picture : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D bumps : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float bump = 0.0;
uniform float rough = 1.0;
uniform float holes = 0.0;
uniform float cut = 100000.0;
uniform bool two_sides = false;
uniform bool points_tint = false;
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_off = vec3(0.0);
varying float high;

void vertex() {
	high = (MODEL_MATRIX * vec4(VERTEX, 1.0)).y;
	UV = UV * uv_scale.xy + uv_off.xy;
}

void fragment() {
	if (high > cut) {
		discard;
	}
	vec4 c = tint * texture(picture, UV);
	if (points_tint) {
		c *= COLOR;
	}
	if (c.a < holes) {
		discard;
	}
	if (!FRONT_FACING && !two_sides) {
		ALBEDO = vec3(0.012);
	} else {
		ALBEDO = c.rgb;
		EMISSION = glow.rgb;
		if (bump > 0.0) {
			NORMAL_MAP = texture(bumps, UV).rgb;
			NORMAL_MAP_DEPTH = bump;
		}
	}
	ROUGHNESS = rough;
	//ALPHA
}
"""
