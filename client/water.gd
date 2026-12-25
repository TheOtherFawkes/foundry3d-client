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
const GRID := 1.0               # squares between the points of a sheet
const FINE := 0.25              # ... of small ones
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
var _rev := -1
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
	var node := MeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = _material(w["c"])
	node.position.y = w["y"]
	add_child(node)
	w["node"] = node
	list.append(w)
	_build(w)


# The number of the sheet that shows at p, or -1.
func at(p: Vector2) -> int:
	for i in range(list.size() - 1, -1, -1):
		var w: Dictionary = list[i]
		if view.terrain.height_at(p.x, p.y) < w["y"] and Regions.inside([{"outer": w["outer"], "holes": w["holes"]}], p):
			return i
	return -1


# How deep the water is at p (0 = none), in squares.
func depth(p: Vector2) -> float:
	var i := at(p)
	return list[i]["y"] - view.terrain.height_at(p.x, p.y) if i >= 0 else 0.0


# Fills the hollow around p up to height y. False: it isn't closed, the water would run off for ever.
func fill(p: Vector2, y: float, color := COLOR) -> bool:
	var area := hollow(view.terrain, p, y)
	if area.is_empty():
		return false
	# One water in a hollow: what was there is gone, lower or higher.
	for i in range(list.size() - 1, -1, -1):
		if Regions.overlap(area, [{"outer": list[i]["outer"], "holes": list[i]["holes"]}], 0.5):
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


# The ground around p that is lower than y, and a little beyond its shore, as an area; [] = open.
static func hollow(ter, p: Vector2, y: float) -> Array:
	var g := FINE * 2.0
	var box: Rect2 = ter.box()
	if y > 0.0 and not box.has_point(p):
		return []
	var start := Vector2i((p / g).floor())
	var low := {start: true}
	var next: Array = [start]
	while not next.is_empty():
		var c: Vector2i = next.pop_back()
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if low.has(n):
				continue
			var q := (Vector2(n) + Vector2(0.5, 0.5)) * g
			if ter.height_at(q.x, q.y) >= y:
				continue
			if not box.has_point(q):
				return []  # out on the open land, which goes on for ever
			low[n] = true
			next.append(n)
	return outline(low, g)


# Cells {Vector2i: true} g wide with one more all around, as an area on the map.
static func outline(cells: Dictionary, g: float) -> Array:
	var wide := cells.duplicate()
	for c: Vector2i in cells:
		for x in [-1, 0, 1]:
			for z in [-1, 0, 1]:
				wide[c + Vector2i(x, z)] = true
	return Areas.trace(wide, g).map(func(s): return Regions.piece(Areas.simplify(s["outer"], g * 0.4),
			(s["holes"] as Array).filter(func(h): return Rooms.area(h) > 4.0).map(func(h): return Areas.simplify(h, g * 0.4))))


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


func _process(_delta: float) -> void:
	if list.is_empty():
		return
	if not is_same(_on, view.terrain) or _rev != view.terrain_rev:
		if Time.get_ticks_msec() - _at > REST:
			_on = view.terrain
			_rev = view.terrain_rev
			for w in list:
				_build(w)
			_at = Time.get_ticks_msec()
	if _top != view.levels_shown:
		_top = view.levels_shown
		for w in list:
			w["node"].visible = w["y"] <= _top + 0.01 or w["y"] <= view.terrain.top + 0.01


# Squares of the sheet wherever the ground is lower than the surface, with the depth at every point (UV.x).
func _build(w: Dictionary) -> void:
	var box := Regions.box([w])
	var g := GRID if box.get_area() > 60.0 else FINE
	var x0 := floori(box.position.x / g)
	var z0 := floori(box.position.y / g)
	var nx := ceili(box.end.x / g) - x0
	var nz := ceili(box.end.y / g) - z0
	var ter = view.terrain
	var deep := PackedFloat32Array()
	for j in nz + 1:
		for i in nx + 1:
			deep.append(w["y"] - ter.height_at((x0 + i) * g, (z0 + j) * g))
	# Which squares lie in the area: along every row, between the places where the outline crosses it.
	var rings: Array = [w["outer"]] + w["holes"]
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	var known := {}
	for j in nz:
		var z := (z0 + j + 0.5) * g
		var cuts: Array = []
		for ring: PackedVector2Array in rings:
			for k in ring.size():
				var a := ring[k]
				var b := ring[(k + 1) % ring.size()]
				if (a.y <= z) != (b.y <= z):
					cuts.append(a.x + (b.x - a.x) * (z - a.y) / (b.y - a.y))
		cuts.sort()
		for k in range(0, cuts.size() - 1, 2):
			for i in range(maxi(ceili(cuts[k] / g - 0.5) - x0, 0), mini(floori(cuts[k + 1] / g - 0.5) - x0 + 1, nx)):
				var c := j * (nx + 1) + i
				if maxf(maxf(deep[c], deep[c + 1]), maxf(deep[c + nx + 1], deep[c + nx + 2])) <= 0.0:
					continue
				var four: Array = []
				for n in [c, c + 1, c + nx + 2, c + nx + 1]:
					if not known.has(n):
						known[n] = verts.size()
						verts.append(Vector3((x0 + n % (nx + 1)) * g, 0.0, (z0 + n / (nx + 1)) * g))
						uvs.append(Vector2(deep[n], 0.0))
					four.append(known[n])
				for t in [0, 1, 2, 0, 2, 3]:
					index.append(four[t])
	if index.is_empty():
		w["node"].mesh = null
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
	w["node"].mesh = mesh
