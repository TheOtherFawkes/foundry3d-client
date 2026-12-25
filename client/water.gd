extends Node3D
# Still and flowing water: level sheets of water in hollows of the terrain (child of SceneView,
# `view.water`). A sheet is an area on the map at one height; it shows only where the ground is
# lower, so the shore is wherever the ground comes up through it, also after shaping. It stops
# nobody: characters wade through on the ground below.
# Scene JSON "water": [{"p": outline, "h": holes, "y": height of the surface, "c": tint rrggbb}, ...]
# Made by the Terrain tool (Water) and the Generator's landscapes.

const Areas := preload("res://areas.gd")
const Regions := preload("res://regions.gd")
const Rooms := preload("res://rooms.gd")

const COLOR := "2f5650"         # murky green, like lakes and slow rivers
const TILE := 32                # cells of the terrain across one mesh of a sheet
const REST := 100               # milliseconds between two renewals while the ground is being shaped
const SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx, shadows_disabled;
uniform vec4 tint : source_color;
varying vec3 world;
varying float deep;
// Small waves that run in several directions: their slope at p.
vec2 slope(vec2 p) {
	vec2 s = vec2(0.0);
	for (int i = 0; i < 6; i++) {
		float a = float(i) * 2.4 + 0.5;
		float f = 1.6 * pow(1.47, float(i));
		vec2 d = vec2(cos(a), sin(a));
		s += d * cos(dot(p, d) * f + TIME * (0.5 + 0.23 * f) + sin(dot(p, d.yx) * 0.37 * f) * 1.3);
	}
	return s;
}
void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	deep = UV.x;
}
void fragment() {
	vec2 s = slope(world.xz) * 0.028;
	NORMAL = normalize((VIEW_MATRIX * vec4(-s.x, 1.0, -s.y, 0.0)).xyz);
	float d = max(deep, 0.0);
	float edge = smoothstep(0.0, 0.07, d);
	float foam = (1.0 - smoothstep(0.03, 0.09, d + (s.x + s.y) * 0.25)) * edge;
	ALBEDO = mix(tint.rgb * mix(1.5, 0.75, smoothstep(0.0, 0.8, d)), vec3(0.8, 0.85, 0.85), foam * 0.35);
	ROUGHNESS = 0.12;
	SPECULAR = 0.6;
	float flat_view = 1.0 - abs(dot(NORMAL, VIEW));
	ALPHA = edge * clamp(mix(0.5, 0.94, 1.0 - exp(-d * 4.0)) + 0.25 * pow(flat_view, 3.0), 0.0, 0.97);
}
"""

var view                        # scene_view.gd
var list: Array = []            # [{"outer", "holes", "y", "c", "node"}, ...]
var _mats := {}                 # tint -> its material
var _on = null                  # the terrain the sheets were made for, and its state
var _moved := Rect2()          # where the ground changed since the sheets were made
var _at := 0
var _top := INF


func setup(owner_view) -> void:
	view = owner_view


func clear() -> void:
	for w in list:
		w["node"].queue_free()
	list = []


# ---------------- Scene data ----------------

static func from_data(d, points: Callable) -> Dictionary:
	if not d is Dictionary or not (d.get("y") is float or d.get("y") is int):
		return {}
	var outer: PackedVector2Array = points.call(d.get("p"))
	if outer.size() < 3:
		return {}
	var c := str(d.get("c", COLOR)).to_lower()
	return {"outer": outer, "holes": (d["h"].map(points) if d.get("h") is Array else []).filter(func(h): return h.size() >= 3),
			"y": float(d["y"]), "c": c if c.length() == 6 and c.is_valid_hex_number() else COLOR}


static func to_data(w: Dictionary) -> Dictionary:
	var pts := func(ring: PackedVector2Array) -> Array: return Array(ring).map(func(q): return [snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
	var out := {"p": pts.call(w["outer"]), "y": snappedf(w["y"], 0.01)}
	if not w["holes"].is_empty():
		out["h"] = w["holes"].map(pts)
	if w["c"] != COLOR:
		out["c"] = w["c"]
	return out


func load_list(data: Dictionary) -> void:
	clear()
	for d in data["water"] if data.get("water") is Array else []:
		var w := from_data(d, view._pts_in)
		if not w.is_empty():
			_add(w)


# Those that stay are kept as they are (undo, and the GM's changes at players).
func apply(old: Dictionary, data: Dictionary) -> void:
	if old.get("water") == data.get("water"):
		return
	var have := {}
	for w in list:
		have.get_or_add(JSON.stringify(to_data(w)), []).append(w)
	list = []
	for d in data["water"] if data.get("water") is Array else []:
		var w := from_data(d, view._pts_in)
		if w.is_empty():
			continue
		var same: Array = have.get(JSON.stringify(to_data(w)), [])
		if same.is_empty():
			_add(w)
		else:
			list.append(same.pop_front())
	for left in have.values():
		for w in left:
			w["node"].queue_free()


# ---------------- Laying and taking away ----------------

func _add(w: Dictionary) -> void:
	if list.is_empty():
		_on = view.terrain
		_moved = Rect2()
	var node := Node3D.new()
	node.position.y = w["y"]
	add_child(node)
	w["node"] = node
	list.append(w)
	_build(w)


# The number of the sheet that shows at p, or -1.
func at(p: Vector2) -> int:
	for i in range(list.size() - 1, -1, -1):
		var w: Dictionary = list[i]
		if view.terrain.drawn_at(p) < w["y"] and Regions.inside([{"outer": w["outer"], "holes": w["holes"]}], p):
			return i
	return -1


# How deep the water is at p (0 = none), in squares.
func depth(p: Vector2) -> float:
	var i := at(p)
	return list[i]["y"] - view.terrain.drawn_at(p) if i >= 0 else 0.0


# Fills the hollow around p up to height y. False: it isn't closed, the water would run off for ever.
func fill(p: Vector2, y: float, color := COLOR) -> bool:
	var area := hollow(view.terrain, p, y)
	if area.is_empty():
		return false
	# One water in a hollow: what was there is gone, lower or higher. (Two hollows can share the
	# cells a ridge runs through.)
	var least: float = 2.0 * view.terrain.cell * view.terrain.cell
	for i in range(list.size() - 1, -1, -1):
		if Regions.overlap(area, [{"outer": list[i]["outer"], "holes": list[i]["holes"]}], least):
			list[i]["node"].queue_free()
			list.remove_at(i)
	for s in area:
		_add({"outer": s["outer"], "holes": s["holes"], "y": snappedf(y, 0.01), "c": color})
	return true


func take(p: Vector2) -> bool:
	var i := at(p)
	if i < 0:
		return false
	list[i]["node"].queue_free()
	list.remove_at(i)
	return true


# The ground around p that is lower than y, as an area; [] = open. The terrain is drawn in
# triangles between its samples, so what is wet hangs together from sample to sample along their
# edges, and the narrowest ditch is found whole.
static func hollow(ter, p: Vector2, y: float) -> Array:
	if not ter.box().has_point(p):
		return []  # out on the open land, which goes on for ever
	var hs: PackedFloat32Array = ter.heights
	var w: int = ter.w
	var c := Vector2i(((p - ter.origin) / ter.cell).floor()).clamp(Vector2i.ZERO, Vector2i(w, ter.h) - Vector2i(2, 2))
	var start := c.y * w + c.x
	for k in [start + 1, start + w, start + w + 1]:
		if hs[k] < hs[start]:
			start = k
	if hs[start] >= y:
		return []
	var low := {start: true}
	var next := PackedInt32Array([start])
	while not next.is_empty():
		var at := next[-1]
		next.resize(next.size() - 1)
		var i := at % w
		var j := at / w
		if i == 0 or j == 0 or i == w - 1 or j == ter.h - 1:
			return []
		for n: int in [at - 1, at + 1, at - w, at + w, at - w - 1, at + w + 1]:
			if hs[n] < y and not low.has(n):
				low[n] = true
				next.append(n)
	return outline(ter, low)


# The cells around these samples of the terrain ({number: true}) as an area on the map.
static func outline(ter, low: Dictionary) -> Array:
	var cells := {}
	for k: int in low:
		var c := Vector2i(k % ter.w, k / ter.w)
		for by: Vector2i in [Vector2i.ZERO, Vector2i(-1, 0), Vector2i(0, -1), Vector2i(-1, -1)]:
			cells[c + by] = true
	var on_map := func(ring: PackedVector2Array) -> PackedVector2Array: return Transform2D(0.0, ter.origin) * Areas.simplify(ring, ter.cell * 0.2)
	return Areas.trace(cells, ter.cell).map(func(s): return Regions.piece(on_map.call(s["outer"]),
			(s["holes"] as Array).filter(func(h): return Rooms.area(h) > 4.0).map(on_map)))


# ---------------- The sheets ----------------

func _material(c: String) -> ShaderMaterial:
	if not _mats.has(c):
		var sh := Shader.new()
		sh.code = SHADER
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("tint", Color(c))
		m.render_priority = -20  # on the ground and its soft edges, under the mist
		_mats[c] = m
	return _mats[c]


# The ground changed there: only the water that touches it is made anew.
func ground_moved(area: Rect2) -> void:
	_moved = _moved.merge(area) if _moved.has_area() else area


func _process(_delta: float) -> void:
	if list.is_empty():
		_moved = Rect2()
		return
	if not is_same(_on, view.terrain):
		_on = view.terrain
		_moved = Rect2()
		for w in list:
			_build(w)
	if _moved.has_area() and Time.get_ticks_msec() - _at > REST:
		for w in list:
			if w["box"].intersects(_moved):
				for t: Vector2i in w["tiles"]:
					if _tile_box(t).intersects(_moved):
						_build_tile(w, t)
		_moved = Rect2()
		_at = Time.get_ticks_msec()
	if _top != view.levels_shown:
		_top = view.levels_shown
		for w in list:
			w["node"].visible = w["y"] <= _top + 0.01 or w["y"] <= view.terrain.top + 0.01


func _tile_box(t: Vector2i) -> Rect2:
	var size: float = TILE * view.terrain.cell
	return Rect2(view.terrain._at_zero() + Vector2(t) * size, Vector2(size, size))


# A sheet is drawn on the very cells and triangles the terrain is drawn with: so the shore is
# exactly where the ground comes through, and nothing falls between the points, however narrow.
# "in": which cells ("cells", counted from the terrain's block 0,0) lie in the area.
func _build(w: Dictionary) -> void:
	for t in w.get("tiles", {}).values():
		t.queue_free()
	w["tiles"] = {}
	w["box"] = Regions.box([w])
	var g: float = view.terrain.cell
	var zero: Vector2 = view.terrain._at_zero()
	var a := Vector2i(((w["box"].position - zero) / g + Vector2(0.01, 0.01)).floor())
	var b := Vector2i(((w["box"].end - zero) / g - Vector2(0.01, 0.01)).ceil())
	var n := (b - a).max(Vector2i.ONE)
	w["cells"] = Rect2i(a, n)
	var inside := PackedByteArray()
	inside.resize(n.x * n.y)
	# Cells whose inner half the area reaches into: along two lines through every row, between the
	# places where the outline crosses them.
	var cuts: Array = []
	for j in n.y * 2:
		cuts.append(PackedFloat32Array())
	for ring: PackedVector2Array in [w["outer"]] + w["holes"]:
		for k in ring.size():
			var p := (ring[k] - zero) / g - Vector2(a)
			var q := (ring[(k + 1) % ring.size()] - zero) / g - Vector2(a)
			if p.y > q.y:
				var was := p
				p = q
				q = was
			# (line l lies at l / 2 + 0.25)
			for l in range(maxi(ceili((p.y - 0.25) * 2.0), 0), mini(ceili((q.y - 0.25) * 2.0), n.y * 2)):
				cuts[l].append(p.x + (q.x - p.x) * (l * 0.5 + 0.25 - p.y) / (q.y - p.y))
	for l in cuts.size():
		cuts[l].sort()
		for k in range(0, cuts[l].size() - 1, 2):
			for i in range(maxi(ceili(cuts[l][k] - 0.75), 0), mini(floori(cuts[l][k + 1] - 0.25), n.x - 1) + 1):
				inside[(l / 2) * n.x + i] = 1
	w["in"] = inside
	for z in range(floori(float(a.y) / TILE), floori(float(b.y - 1) / TILE) + 1):
		for x in range(floori(float(a.x) / TILE), floori(float(b.x - 1) / TILE) + 1):
			var mi := MeshInstance3D.new()
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.material_override = _material(w["c"])
			w["node"].add_child(mi)
			w["tiles"][Vector2i(x, z)] = mi
			_build_tile(w, Vector2i(x, z))


# The cells of one tile wherever the ground is lower than the surface, with the depth at every point (UV.x).
func _build_tile(w: Dictionary, t: Vector2i) -> void:
	var ter = view.terrain
	var g: float = ter.cell
	var zero: Vector2 = ter._at_zero()
	var all: Rect2i = w["cells"]
	var inside: PackedByteArray = w["in"]
	var part := all.intersection(Rect2i(t * TILE, Vector2i(TILE, TILE)))
	var row := part.size.x + 1
	var by: Vector2i = part.position - ter.first * TILE  # the first point's sample
	var deep := PackedFloat32Array()
	var y: float = w["y"]
	for j in range(by.y, by.y + part.size.y + 1):
		for i in range(by.x, by.x + row):
			deep.append(y - (ter.heights[j * ter.w + i] if i >= 0 and j >= 0 and i < ter.w and j < ter.h else 0.0))
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	var known := PackedInt32Array()
	known.resize(deep.size())
	known.fill(-1)
	for j in part.size.y:
		var from := (part.position.y + j - all.position.y) * all.size.x + part.position.x - all.position.x
		for i in part.size.x:
			var c := j * row + i
			if inside[from + i] == 0 or (deep[c] <= 0.0 and deep[c + 1] <= 0.0 and deep[c + row] <= 0.0 and deep[c + row + 1] <= 0.0):
				continue
			for n: int in [c, c + 1, c + row + 1, c, c + row + 1, c + row]:
				if known[n] < 0:
					known[n] = verts.size()
					var at := zero + Vector2(part.position.x + n % row, part.position.y + n / row) * g
					verts.append(Vector3(at.x, 0.0, at.y))
					uvs.append(Vector2(deep[n], 0.0))
				index.append(known[n])
	var mi: MeshInstance3D = w["tiles"][t]
	if index.is_empty():
		mi.mesh = null
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mi.mesh = mesh
