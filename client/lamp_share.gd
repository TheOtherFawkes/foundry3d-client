extends RefCounted
# Where several lamps shine on the same spot, it is as bright as the brightest of them makes
# it, not as all of them together (scene_fx.gd owns one).
#
# Godot's Compatibility renderer draws every lamp with shadows on its own, one over the
# other, and always adds them up, after turning each into screen colours: two dim lamps gave
# a bright spot. So each lamp works out here what all the others give the same spot, and
# gives only its share: share = own / sum of all * the brightest, worked out for red, green
# and blue on their own. Together that is exactly the brightest. Where an object keeps one of
# them off, the others still give their share, so shadows look as they always did.
#
# What the others give has to know where their light can't get, or a lamp in the next room
# would take light away in this one. Each lamp that meets another has a small picture of how
# far it sees in every direction (walls, shut doors, floors, roofs, rock, darkness), made on
# another thread when it moved or something in its way changed. Objects are left out of it.

const Rooms := preload("res://rooms.gd")
const Carved := preload("res://carved.gd")
const LAMPS := 32          # as many as scene_fx.gd ever lets shine, with the darkvision light
const ROWS := 11           # of lamps_info: place + reach, screen colour + bright share, how many others, others (4 each)
const WIDE := 256          # directions around ...
const HIGH := 32           # ... and from straight down to straight up
const ROCK := 2            # rock is asked for every so many of them, each way
const MOVED := 0.08        # a lamp that moved this far gets a new picture
const DEEP := 0.4          # so far into the rock counts as seen: it is lumpy, and never this thin
const THICK := 0.1         # half of a wall
const CHECK := 0.1         # seconds between looks at what may stand in the way
# Goes before a shader's fragment(); scene_fx.gd with_light() puts it there.
const HEAD := """
global uniform sampler2D lamps_info : filter_nearest, repeat_disable;
global uniform sampler2D lamps_sight : filter_linear, repeat_enable;
varying highp vec3 lamp_spot;  // where this pixel is in the world

vec3 lamp_encoded(vec3 c) {
	return mix(c * 12.92, pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) * 1.055 - 0.055, step(vec3(0.0031308), c));
}
vec3 lamp_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}
// x = distance / reach: full light to the bright radius, then evenly down to nothing
// (for the eye; the light itself is that to the power of 2.2).
float lamp_even(float x, float bright) {
	return clamp((1.0 - x) / max(1.0 - bright, 0.001), 0.0, 1.0);
}
// How much of a lamp's light gets to a spot (d = from the lamp to it). Asked for a
// little off the surface: along a floor seen from very low, a small error of the picture is far.
float lamp_seen(int lamp, vec3 d) {
	float far = length(d);
	float up = clamp(asin(clamp(d.y / max(far, 0.001), -1.0, 1.0)) / 3.14159265 + 0.5, 0.5 / 32.0, 31.5 / 32.0);
	float near = textureLod(lamps_sight, vec2(atan(d.z, d.x) / 6.2831853, (float(lamp) + up) / 32.0), 0.0).r;
	return near <= 0.0 ? 1.0 : 1.0 - smoothstep(0.05, 0.25, far - 1.0 / near);
}
"""

static var _known := false     # the shaders' two pictures exist
static var _info_tex: ImageTexture
static var _sight_tex: ImageTexture

var fx                         # scene_fx.gd
var _slots: Array = []         # slot -> the lamp's node id, 0 = free
var _seen: Array = []          # slot -> {at, reach, sig: what its picture was made for} or null
var _jobs := {}                # slot -> {task, id, at, reach, sig, out: [Image]}
var _info := PackedFloat32Array()
var _sight: Image
var _walls: Array = []         # [a, b, bottom, top]: what stops light (never changed, only replaced)
var _planes: Array = []        # [height, outer, holes, box]
var _rock: Node                # a copy of the rock's field that only the threads read
var _rock_rev := -1
var _sig := 0
var _t_check := 0.0


func _init() -> void:
	_slots.resize(LAMPS)
	_slots.fill(0)
	_seen.resize(LAMPS)
	_sight = Image.create_empty(WIDE, HIGH * LAMPS, false, Image.FORMAT_RH)
	setup()


# Shaders with HEAD need these to exist.
static func setup() -> void:
	if _known:
		return
	_known = true
	_info_tex = ImageTexture.create_from_image(Image.create_empty(LAMPS, ROWS, false, Image.FORMAT_RGBAF))
	_sight_tex = ImageTexture.create_from_image(Image.create_empty(WIDE, HIGH * LAMPS, false, Image.FORMAT_RH))
	RenderingServer.global_shader_parameter_add("lamps_info", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _info_tex)
	RenderingServer.global_shader_parameter_add("lamps_sight", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, _sight_tex)


func clear() -> void:
	for j in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(j["task"])
	_jobs = {}
	if _rock != null:
		_rock.free()
		_rock = null


# Every frame, with the lamps that shine now.
func update(shining: Array, delta: float) -> void:
	_t_check -= delta
	if _t_check <= 0.0:
		_t_check = CHECK
		_look_around()
	var by_id := {}
	for n: OmniLight3D in shining:
		by_id[n.get_instance_id()] = n
	for s in LAMPS:
		if _slots[s] != 0 and not by_id.has(_slots[s]):
			_slots[s] = 0
			_seen[s] = null
	var here: Array = []   # [slot, node, place, reach]
	for id in by_id:
		var s := _slots.find(id)
		if s < 0:
			s = _slots.find(0)
			if s < 0:
				break
			_slots[s] = id
			_seen[s] = null
		var n: OmniLight3D = by_id[id]
		if n.light_specular != s + 0.5:  # tells the shader which one it is
			n.light_specular = s + 0.5
		here.append([s, n, n.global_position, n.omni_range])
	var others := {}
	for i in here.size():
		for k in range(i + 1, here.size()):
			if here[i][2].distance_to(here[k][2]) < here[i][3] + here[k][3]:
				others.get_or_add(i, []).append(here[k][0])
				others.get_or_add(k, []).append(here[i][0])
	_take()
	var info := PackedFloat32Array()
	info.resize(LAMPS * ROWS * 4)
	for i in here.size():
		var s: int = here[i][0]
		var p: Vector3 = here[i][2]
		var c: Color = here[i][1].light_color
		var e := pow(here[i][1].light_energy, 1.0 / 2.2)
		_put(info, s, 0, [p.x, p.y, p.z, here[i][3]])
		_put(info, s, 1, [c.r * e, c.g * e, c.b * e, bright_of(here[i][1])])
		if not others.has(i):
			continue
		var list: Array = others[i].filter(func(k): return _seen[k] != null)  # (its picture is ready)
		info[(2 * LAMPS + s) * 4] = list.size()
		for k in list.size():
			info[((3 + k / 4) * LAMPS + s) * 4 + k % 4] = list[k]
		_ask(s, p, here[i][3])
	if info != _info:
		_info = info
		_info_tex.update(Image.create_from_data(LAMPS, ROWS, false, Image.FORMAT_RGBAF, info.to_byte_array()))


# The bright radius of a lamp as a share of its reach.
static func bright_of(n: OmniLight3D) -> float:
	return float(n.get_meta("bright", 0.0))


static func _put(info: PackedFloat32Array, slot: int, row: int, v: Array) -> void:
	for i in v.size():
		info[(row * LAMPS + slot) * 4 + i] = v[i]


# ---------------- What stands in the way ----------------

func _look_around() -> void:
	var v = fx.view
	var darks: Array = fx._dark_volumes().filter(func(d): return not d.smoke)
	var sig := hash([v._load_gen, v._build_gen, v.wall_parts.size(), v.segments.size(), v.walls.size(), v.roofs.size(), v.shapes.size(), v.grounds.size(),
			v.door_open.keys(), v.pieces, v.hollow.rev, darks.map(func(d): return [d.global_position.snappedf(0.1), d.radius])])
	if sig == _sig:
		return
	_sig = sig
	_walls = []
	for wp in v.wall_parts:
		if not v._wall_passes(wp, v.LIGHT_PASS, "lb"):
			_walls.append([wp["a"], wp["b"], float(wp["y"]) + float(wp.get("y0", 0.0)), float(wp["y"]) + float(wp["h"])])
	for i in v.segments.size():
		if v._seg_door[i] != "" and not v._seg_open(i):
			_walls.append([v.segments[i][0], v.segments[i][1], v._seg_y[i], v._seg_y[i] + v._seg_height[i]])
	for w in v.walls.values():
		var half := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
		_walls.append([Vector2(w["x"], w["z"]) - half, Vector2(w["x"], w["z"]) + half, 0.0, v.WALL_HEIGHT])
	_planes = []
	for s in v.shapes:
		if absf(float(s["y"])) > 0.01:
			_add_plane(float(s["y"]), s["outer"], s["holes"])
		if v.rooms[s["room"]]["roof"]:
			_add_plane(float(s["y"]) + float(v.rooms[s["room"]]["h"]), s["outer"], s["holes"])
	for g in v.grounds:
		if absf(float(g["y"])) > 0.01:
			_add_plane(float(g["y"]), g["outer"], g["holes"])
	for r in v.roofs.values():
		var at := Vector2(r["x"], r["z"])
		_add_plane(v.WALL_HEIGHT, Rooms.rect(at - Vector2(0.5, 0.5), at + Vector2(0.5, 0.5)), [])


func _add_plane(y: float, outer: PackedVector2Array, holes: Array) -> void:
	var box := Rect2(outer[0], Vector2.ZERO)
	for p in outer:
		box = box.expand(p)
	_planes.append([y, outer.duplicate(), holes.duplicate(true), box])


# ---------------- How far a lamp sees ----------------

func _ask(slot: int, p: Vector3, reach: float) -> void:
	if _jobs.has(slot):
		return
	var had = _seen[slot]
	if had != null and had["sig"] == _sig and had["reach"] == reach and p.distance_to(had["at"]) < MOVED:
		return
	var rock = fx.view.rock
	if _rock_rev != rock.rev and _jobs.values().all(func(j): return not j["rock"]):
		_rock_rev = rock.rev
		if _rock != null:
			_rock.free()
			_rock = null
		if not rock.is_empty():
			_rock = Carved.new()
			_rock.blocks = rock.blocks.duplicate()
			_rock.open = rock.open.duplicate(true)
			_rock._box = rock._box
	var darks := []
	for d in fx._dark_volumes():
		if not d.smoke and d.global_position.distance_to(p) < d.radius + reach:
			darks.append([d.global_position - p, d.radius])
	var job := {"id": _slots[slot], "at": p, "reach": reach, "sig": _sig, "out": [], "rock": _rock != null}
	var hull: TriangleMesh = fx.view.hull.light_mesh()  # (only read there)
	job["task"] = WorkerThreadPool.add_task(_look.bind(p, reach, _walls, _planes, darks, _rock, hull, job["out"]))
	_jobs[slot] = job


func _take() -> void:
	var fresh := false
	for s in _jobs.keys():
		var j: Dictionary = _jobs[s]
		if not WorkerThreadPool.is_task_completed(j["task"]):
			continue
		WorkerThreadPool.wait_for_task_completion(j["task"])
		_jobs.erase(s)
		if _slots[s] != j["id"]:
			continue  # another lamp has this place now
		_seen[s] = {"at": j["at"], "reach": j["reach"], "sig": j["sig"]}
		_sight.blit_rect(j["out"][0], Rect2i(0, 0, WIDE, HIGH), Vector2i(0, s * HIGH))
		fresh = true
	if fresh:
		_sight_tex.update(_sight)


# On another thread: 1 / distance to the first thing in the way in every direction, 0 = nothing.
static func _look(p: Vector3, reach: float, walls: Array, planes: Array, darks: Array, rock: Node, hull: TriangleMesh, out: Array) -> void:
	var got := PackedFloat32Array()
	got.resize(WIDE * HIGH)
	var c := Vector2(p.x, p.z)
	var around: Array[Vector2] = []
	for i in WIDE:
		around.append(Vector2.from_angle((i + 0.5) * TAU / WIDE))
	var low := PackedFloat32Array()  # tangent, cosine and sine of each row's slope
	var cosine := PackedFloat32Array()
	var sine := PackedFloat32Array()
	for j in HIGH:
		var a := ((j + 0.5) / HIGH - 0.5) * PI
		low.append(tan(a))
		cosine.append(cos(a))
		sine.append(sin(a))
	for w in walls:
		var long := (w[1] - w[0] as Vector2).normalized() * THICK  # frames and corners stand out this far
		var a: Vector2 = w[0] - c - long
		var b: Vector2 = w[1] - c + long
		if Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b).length() > reach or w[2] > p.y + reach or w[3] < p.y - reach:
			continue
		var along := b - a
		var side := a.cross(along)
		if absf(side) < 0.0001:
			continue  # it points straight at the lamp
		var start := a.angle()
		var turn := wrapf(b.angle() - start, -PI, PI)
		if turn < 0.0:
			start += turn
			turn = -turn
		for i in range(ceili(start / TAU * WIDE - 0.5), floori((start + turn) / TAU * WIDE - 0.5) + 1):
			var k := posmod(i, WIDE)
			var t := side / around[k].cross(along)
			if t <= 0.0 or t > reach:
				continue
			# One row further down: the floor before the wall is nearer anyhow, and a row
			# half filled would let light through at the wall's foot.
			var from: float = tan(maxf(atan((w[2] - p.y) / t) - PI / HIGH, -PI / 2.0 + 0.001))
			var to: float = (w[3] - p.y) / t
			for j in HIGH:
				if low[j] >= from and low[j] <= to:
					got[j * WIDE + k] = maxf(got[j * WIDE + k], cosine[j] / t)
	for pl in planes:
		var up: float = pl[0] - p.y
		if absf(up) < 0.02 or absf(up) > reach or not (pl[3] as Rect2).intersects(Rect2(c - Vector2(reach, reach), Vector2(reach, reach) * 2.0)):
			continue
		for j in HIGH:
			var inv := sine[j] / up
			if inv * reach < 1.0:
				continue  # the other way, or too far
			for i in WIDE:
				if inv <= got[j * WIDE + i]:
					continue
				var q := c + around[i] * cosine[j] / inv
				if (pl[3] as Rect2).has_point(q) and Geometry2D.is_point_in_polygon(q, pl[1]) \
						and not (pl[2] as Array).any(func(h): return Geometry2D.is_point_in_polygon(q, h)):
					got[j * WIDE + i] = inv
	for d in darks:
		var m: Vector3 = d[0]
		var gap := m.length_squared() - float(d[1]) * float(d[1])
		for j in HIGH:
			for i in WIDE:
				var o := j * WIDE + i
				if gap <= 0.0:
					got[o] = 1000.0  # it stands in the dark
					continue
				var t := m.dot(Vector3(around[i].x * cosine[j], sine[j], around[i].y * cosine[j]))
				var root := t * t - gap
				if t > 0.0 and root > 0.0:
					got[o] = maxf(got[o], 1.0 / maxf(t - sqrt(root), 0.001))
	if rock != null:
		_look_at_rock(p, func(dir: Vector3) -> Dictionary: return rock.ray(p, dir, reach), got)
	if hull != null:
		_look_at_rock(p, func(dir: Vector3) -> Dictionary: return hull.intersect_ray(p, dir), got)
	var img := Image.create_from_data(WIDE, HIGH, false, Image.FORMAT_RF, got.to_byte_array())
	img.convert(Image.FORMAT_RH)
	out.append(img)


# Rock is round everywhere, so fewer directions do; those between are filled in evenly.
static func _look_at_rock(p: Vector3, ray: Callable, got: PackedFloat32Array) -> void:
	var w := WIDE / ROCK
	var h := HIGH / ROCK
	var few := PackedFloat32Array()
	for j in h:
		var a := ((j + 0.5) / h - 0.5) * PI
		for i in w:
			var flat := Vector2.from_angle((i + 0.5) * TAU / w) * cos(a)
			var hit: Dictionary = ray.call(Vector3(flat.x, sin(a), flat.y))
			few.append(0.0 if hit.is_empty() else 1.0 / (p.distance_to(hit["position"]) * 1.05 + DEEP))
	for j in HIGH:
		var y := clampf((j + 0.5) / ROCK - 0.5, 0.0, h - 1.0)
		var y0 := mini(int(y), h - 2)
		for i in WIDE:
			var x := (i + 0.5) / ROCK - 0.5
			var x0 := floori(x)
			var a := posmod(x0, w)
			var b := posmod(x0 + 1, w)
			var v := lerpf(lerpf(few[y0 * w + a], few[y0 * w + b], x - x0), lerpf(few[(y0 + 1) * w + a], few[(y0 + 1) * w + b], x - x0), y - y0)
			got[j * WIDE + i] = maxf(got[j * WIDE + i], v)
