extends Node3D
# A travel scene: an endless straight road the party walks along, with scenery on both sides.
# Scene data `travel` (SceneView.travel, {} = the scene has none):
#   {on, path: look of the path, w: how wide it is, v: how fast the party walks (squares a second),
#    spread: how far one can get ahead of or behind the middle of the group,
#    clutter: [[id, how often, [[object kind, how often], ...]], ...],
#    dens: objects per 100 square metres, reach: how far from the path they stand, seed}
# The road runs along x = 0, the party walks towards -Z. The shoulder is the world's own ground.
#
# The party really walks through the world; nothing slides under its feet, so camps, bodies,
# creatures and buildings simply stay where they are. The ground has no end anyway: the path is
# drawn into it by the shader. The scenery is made in strips around the camera, and let go behind
# it. What stands in a strip follows from the seed and the strip's number alone, so everybody sees
# the same, whenever they come. Nobody bumps into it.
# None grows in rooms, on ground the GM laid, or where walls and objects stand.

const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const Rooms := preload("res://rooms.gd")
const SceneFx := preload("res://scene_fx.gd")
const AR := preload("res://asset_roles.gd")

const NUMBERS := {"w": 3.0, "v": 1.2, "spread": 4.0, "dens": 5.0, "reach": 25.0}
const STRIP := 24.0
const VARIANTS := 6            # shapes of a plant that is made from a seed
const DRIFT := 0.7             # how fast one moves within the group (squares a second)
const BESIDE := 0.5            # how far beside the path one can walk
const BACK := 1.5              # how fast one comes back onto it
const CATCH_UP := 3.0          # how much faster than the party one catches up, at least
const LOST := 80.0             # farther behind than this: no walking after them, one is there at once
const LOOK_AGAIN := 300        # ms between two looks at whether something was built in the way
const NO_FADE := 150.0         # how far scenery is made where nothing fades out

const SHADER := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
uniform sampler2D path : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform sampler2D side_pic : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_white;
uniform vec4 path_tint : source_color = vec4(1.0);
uniform vec4 side_tint : source_color = vec4(1.0);
uniform float path_scale = 1.0;
uniform float side_scale = 1.0;
uniform float half_wide = 1.5;
varying vec3 spot;
varying vec3 side;
void vertex() {
	vec3 n = abs(normalize(MODEL_NORMAL_MATRIX * NORMAL));
	spot = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	side = n / dot(n, vec3(1.0));
}
// The same three-sided mapping as Godot's own material: laid ground joins it.
vec4 laid(sampler2D t, vec3 at) {
	return texture(t, at.xy) * side.z + texture(t, at.xz) * side.y + texture(t, at.zy * vec2(-1.0, 1.0)) * side.x;
}
float hash(ivec2 p) {
	uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	return float((h ^ (h >> 16u)) & 65535u) / 65535.0;
}
float noise(vec2 p) {
	ivec2 i = ivec2(floor(p));
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + ivec2(1, 0)), f.x), mix(hash(i + ivec2(0, 1)), hash(i + ivec2(1, 1)), f.x), f.y);
}
void fragment() {
	vec3 at = spot * vec3(1.0, -1.0, 1.0);
	vec4 a = laid(path, at * path_scale) * path_tint;
	vec4 b = laid(side_pic, at * side_scale) * side_tint;
	// The rim wanders a little, is ragged up close, and light parts of the path reach further.
	float rim = half_wide + (noise(vec2(spot.z * 0.23, sign(spot.x) * 7.0)) - 0.5) * min(0.8, half_wide * 0.5);
	float rag = noise(spot.xz * 2.7) * 0.5 + noise(spot.xz * 7.3 + 11.0) * 0.3 + noise(spot.xz * 19.0 + 5.0) * 0.2 - 0.5;
	float t = rim - abs(spot.x) + rag * 0.7 + (dot(a.rgb, vec3(0.3, 0.6, 0.1)) - 0.4) * 0.2;
	ALBEDO = mix(b.rgb, a.rgb, smoothstep(-0.18, 0.18, t));
	ROUGHNESS = 0.92;
	SPECULAR = 0.0;
}
"""


class Strip:
	var placed := {}              # kind (and shape) -> [x, y, z, turn, size, ...]
	var nodes := {}               # the same key -> its MultiMeshInstance3Ds


var view                          # the SceneView
var trip := {}                    # the party's walk, from the rules bot: {on, s: its middle is at z = -s, v}
var strips := {}                  # number -> Strip (strip n goes from z = n * STRIP on)
var _mat: ShaderMaterial = null
var _like: Array = []             # the materials it takes its pictures from: [path, shoulder]
var _parts := {}                  # kind (and shape) -> [[mesh, where it is], ...]
var _halves := {}                 # kind -> how wide it is, from its middle
var _seen: Array = []             # what the strips were made from
var _next_look := 0
var _weights: Array = []          # what grows: [[how often so far, [[so far, kind], ...]], ...]


# ---------------- The scene's data ----------------

static func clean(d) -> Dictionary:
	if not d is Dictionary:
		return {}
	var out := {"on": 1 if d.get("on") else 0, "path": {}, "clutter": [], "seed": int(d["seed"]) if _num(d.get("seed")) else 1}
	for k in NUMBERS:
		out[k] = snappedf(maxf(0.0, float(d[k] if _num(d.get(k)) else NUMBERS[k])), 0.01)
	if d.get("path") is Dictionary:
		out["path"] = d["path"].duplicate()
	for e in d["clutter"] if d.get("clutter") is Array else []:
		if e is Array and e.size() == 3 and e[0] is String and _num(e[1]) and e[2] is Array:
			var kinds: Array = []
			for k in e[2]:
				if k is Array and k.size() == 2 and k[0] is String and _num(k[1]):
					kinds.append([k[0], snappedf(maxf(0.0, float(k[1])), 0.001)])
			out["clutter"].append([e[0], snappedf(maxf(0.0, float(e[1])), 0.001), kinds])
	return out


static func _num(v) -> bool:
	return (v is int or v is float) and is_finite(float(v))


# The objects of a clutter list (or "kind:<kind>") as they are now, for the scene's data.
static func kinds_of(id: String) -> Array:
	var c := AR._choices(id)
	return range(c["k"].size()).map(func(i): return [c["k"][i], snappedf(c["w"][i], 0.001)])


# Every object that can grow beside the road.
static func all_kinds(travel: Dictionary) -> Array:
	var out := {}
	for e in travel.get("clutter", []) if travel.get("on") else []:
		if e[1] > 0.0:
			for k in e[2]:
				if k[1] > 0.0 and (Props.KINDS.has(k[0]) or Models.is_kind(k[0])):
					out[k[0]] = true
	return out.keys()


func on() -> bool:
	return bool(view.travel.get("on", 0))


# ---------------- The walk ----------------

# The party is on its way.
func moving() -> bool:
	return bool(trip.get("on", false)) and on()


# One step of our own character: along with the party, plus what we do ourselves (own: sideways
# and along Z, at most 1 long). It keeps within the group; who fell behind catches up.
func walk(from: Vector3, own: Vector2, delta: float, radius: float) -> Vector3:
	var v: float = trip["v"]
	var spread: float = view.travel["spread"]
	var behind := from.z + float(trip["s"])
	if behind > LOST:
		return Vector3(clampf(from.x, -1.0, 1.0), from.y, spread - float(trip["s"]))
	var step := Vector2(own.x, own.y) * DRIFT
	var left := absf(from.x) - (float(view.travel["w"]) / 2.0 + BESIDE)
	if left > 0.0:  # back onto the path
		step.x = -signf(from.x) * minf(left / maxf(delta, 0.001), BACK)
	elif signf(step.x) == signf(from.x):
		step.x = signf(step.x) * minf(absf(step.x), -left / maxf(delta, 0.001))
	if behind > spread:
		step.y = -minf((behind - spread) / maxf(delta, 0.001), maxf(CATCH_UP, behind / 8.0))
	elif behind < -spread:
		step.y = minf((-spread - behind) / maxf(delta, 0.001), v)  # ahead: it waits
	else:
		step.y = clampf(step.y, (-spread - behind) / maxf(delta, 0.001), (spread - behind) / maxf(delta, 0.001))
	var motion := Vector3(step.x, 0.0, minf(step.y - v, 0.0)) * delta
	if behind > spread + 3.0:
		return from + motion  # something held us up: through it
	return view.slide_move(from, motion, radius)


# ---------------- The ground ----------------

# What the world's own ground is drawn with: the path runs through it.
func material() -> Material:
	if _mat == null:
		_mat = ShaderMaterial.new()
		_mat.shader = Shader.new()
		_mat.shader.code = SHADER + SceneFx.LIGHT_CODE.replace("instance uniform float holds_light", "const float holds_light")
	var path: Dictionary = view.travel["path"]
	_like = [view.material_for(path) if not path.is_empty() else view.floor_mat, view.material_for(view.base) if not view.base.is_empty() else view.floor_mat]
	for i in 2:
		var m: StandardMaterial3D = _like[i]
		_mat.set_shader_parameter(["path_tint", "side_tint"][i], m.albedo_color)
		_mat.set_shader_parameter(["path_scale", "side_scale"][i], m.uv1_scale.x)
	_mat.set_shader_parameter("half_wide", float(view.travel["w"]) / 2.0)
	texture_loaded()
	return _mat


# A picture has arrived.
func texture_loaded() -> void:
	if _mat != null and not _like.is_empty():
		_mat.set_shader_parameter("path", _like[0].albedo_texture)
		_mat.set_shader_parameter("side_pic", _like[1].albedo_texture)


# ---------------- The scenery ----------------

# Another scene: nothing of the old one is kept.
func clear() -> void:
	trip = {}
	for n in strips.keys():
		_drop(n)
	_parts = {}
	_halves = {}
	_like = []
	_seen = []


# The settings changed: everything is worked out anew, what stays the same stays.
func changed() -> void:
	_seen = []
	_next_look = 0


func _drop(n: int) -> void:
	for list in (strips[n] as Strip).nodes.values():
		for m in list:
			m.queue_free()
	strips.erase(n)


func _process(delta: float) -> void:
	if moving():
		trip["s"] += trip["v"] * delta
	if not on():
		if not strips.is_empty():
			clear()
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null or view.sheet == null or view.scene_loading or not is_visible_in_tree():
		return
	var at := cam.global_position
	view.sheet.follow(at.z)
	var far: float = float(view.distance["d"]) if view.distance["on"] else NO_FADE
	far += absf(at.y)
	var from := floori((at.z - far) / STRIP)
	var to := floori((at.z + far) / STRIP)
	for n in strips.keys():
		if n < from - 1 or n > to + 1:
			_drop(n)
	if Time.get_ticks_msec() >= _next_look:
		_next_look = Time.get_ticks_msec() + LOOK_AGAIN
		var now := [view._build_gen, view.ground_gen, view.props_moved, view.terrain_rev]
		if now != _seen:
			_seen = now
			_weigh()
			for n in strips:
				_lay(n)
	# From the camera outwards. One a frame while walking; all at once after a jump.
	var here := floori(at.z / STRIP)
	var jumped := not strips.has(here)
	for i in range(0, maxi(to - here, here - from) + 1):
		for n in [here - i, here + i]:
			if n >= from and n <= to and not strips.has(n):
				strips[n] = Strip.new()
				_lay(n)
				if not jumped:
					return


func _weigh() -> void:
	_weights = []
	var sum := 0.0
	for e in view.travel["clutter"]:
		var kinds: Array = []
		var part := 0.0
		for k in e[2]:
			if k[1] > 0.0 and (Props.KINDS.has(k[0]) or Models.is_kind(k[0])):
				part += k[1]
				kinds.append([part, k[0]])
		if e[1] > 0.0 and not kinds.is_empty():
			sum += e[1]
			_weights.append([sum, kinds])


static func _pick(list: Array, r: float) -> Array:
	for e in list:
		if r * list[-1][0] < e[0]:
			return e
	return list[-1]


# What stands in strip n: kind (and shape) -> [x, y, z, turn, size, ...].
func plan(n: int) -> Dictionary:
	var out := {}
	var t: Dictionary = view.travel
	var dens := float(t["dens"]) / 100.0
	var reach := float(t["reach"])
	if _weights.is_empty() or dens <= 0.0 or reach <= 0.0:
		return out
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d %d" % [int(t["seed"]), n])
	# One for every cell of a grid, shaken up: evenly spread, never in rows.
	var rows := maxi(1, roundi(STRIP * sqrt(dens)))
	var cols := maxi(1, roundi(reach * sqrt(dens)))
	var chance := dens * STRIP * reach / (rows * cols)
	var things := _in_the_way(n)
	for i in rows * cols * 2:
		# (always as many numbers for each: what is left out changes nothing else)
		var r: Array = range(8).map(func(_k): return rng.randf())
		if r[0] >= chance:
			continue
		var kind: String = _pick(_pick(_weights, r[1])[1], r[2])[1]
		var size := lerpf(0.8, 1.25, r[3])
		var half := _half(kind) * size
		var col := (i >> 1) % cols
		var x: float = float(t["w"]) / 2.0 + half * 0.8 + 0.2 + (col + 0.5 + (r[4] - 0.5) * 0.9) * reach / cols
		var p := Vector2(x if i % 2 == 0 else -x, (n + ((i >> 1) / cols + 0.5 + (r[5] - 0.5) * 0.9) / rows) * STRIP)
		if _blocked(p, half, things):
			continue
		var key := kind + ("|%d" % int(r[7] * VARIANTS) if kind.ends_with("_gen") else "")
		out.get_or_add(key, []).append_array([p.x, view.terrain.height_at(p.x, p.y), p.y, r[6] * TAU, size])
	return out


# Rooms, laid ground, walls and objects in or near strip n.
func _in_the_way(n: int) -> Dictionary:
	var box := Rect2(-1.0e5, n * STRIP, 2.0e5, STRIP).grow(8.0)
	var areas: Array = view.shapes.filter(func(s): return view._shape_box(s).intersects(box))
	areas.append_array(view.grounds.filter(func(g): return float(g["y"]) < 0.01 and view.Ground.box_of(g).intersects(box)))
	var walls: Array = view.lines.filter(func(l): return Rect2(l["a"], Vector2.ZERO).expand(l["b"]).grow(0.01).intersects(box))
	var objects: Array = []
	for o in view.props.values():
		if o.has("world") or absf(float(o["z"]) - box.get_center().y) > box.size.y / 2.0 + 8.0:
			continue
		objects.append([Vector2(o["x"], o["z"]), _half(str(o["kind"])) * float(o["size"])])
	return {"areas": areas, "walls": walls, "objects": objects}


func _blocked(p: Vector2, half: float, things: Dictionary) -> bool:
	for o in things["objects"]:
		if p.distance_to(o[0]) < half + o[1]:
			return true
	for l in things["walls"]:
		if Geometry2D.get_closest_point_to_segment(p, l["a"], l["b"]).distance_to(p) < half + 0.2:
			return true
	for s in things["areas"]:
		if not Rooms.inside([s], p):
			if half < 0.2:
				continue
			# Its edge, too, stays clear of what is wide.
			var near := false
			for q in 6:
				near = near or Rooms.inside([s], p + Vector2.from_angle(TAU * q / 6.0) * half)
			if not near:
				continue
		return true
	return false


# From an object's middle to its side at size 1, the mean of both ways.
func _half(kind: String) -> float:
	if not _halves.has(kind):
		var h: Array = Models.footprint(kind) if Models.is_kind(kind) else []
		if h.is_empty():
			for s in Props.KINDS.get(kind, {}).get("solid", []) if Props.KINDS.get(kind, {}).get("solid") is Array else []:
				if s is float or s is int:
					h.append(s)
		_halves[kind] = (float(h[0]) + float(h[1])) / 2.0 if h.size() >= 2 else 0.3
	return _halves[kind]


# Makes strip n what plan() says, and leaves alone what is right already.
func _lay(n: int) -> void:
	if _weights.is_empty():
		_weigh()
	var s: Strip = strips[n]
	var now := plan(n)
	for key in s.placed.keys():
		if now.get(key) != s.placed[key]:
			for m in s.nodes[key]:
				m.queue_free()
			s.nodes.erase(key)
			s.placed.erase(key)
	for key in now:
		if not s.nodes.has(key):
			s.placed[key] = now[key]
			s.nodes[key] = _plant(key, now[key], n)


func _plant(key: String, list: Array, n: int) -> Array:
	var out: Array = []
	var from := Vector3(0, 0, n * STRIP)
	for part in parts_of(key):
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part[0]
		mm.instance_count = list.size() / 5
		for i in mm.instance_count:
			var at := Transform3D(Basis(Vector3.UP, list[i * 5 + 3]).scaled(Vector3.ONE * list[i * 5 + 4]), Vector3(list[i * 5], list[i * 5 + 1], list[i * 5 + 2]) - from)
			mm.set_instance_transform(i, at * (part[1] as Transform3D))
		var m := MultiMeshInstance3D.new()
		m.multimesh = mm
		m.position = from
		add_child(m)
		out.append(m)
	return out


# The meshes an object is made of, each with its materials: [[mesh, where it is], ...].
func parts_of(key: String) -> Array:
	if _parts.has(key):
		return _parts[key]
	var kind := key.get_slice("|", 0)
	var root: Node3D = Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, view.material_for, int(key.get_slice("|", 1)) if key.contains("|") else 0)
	var out: Array = []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or not mi.visible:
			continue
		var mesh := mi.mesh
		var own := false
		for i in mesh.get_surface_count():
			own = own or mi.get_active_material(i) != mesh.surface_get_material(i)
		if own:
			mesh = mesh.duplicate()
			for i in mesh.get_surface_count():
				mesh.surface_set_material(i, mi.get_active_material(i))
		out.append([mesh, Models._local_xf(mi, root)])
	root.free()
	_parts[key] = out
	return out
