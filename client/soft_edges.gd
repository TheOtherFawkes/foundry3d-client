extends RefCounted
# Soft edges: where two textures lie side by side, one fades into the other with a ragged
# rim instead of a hard cut. Only where the GM asked for it:
# - ground and floors: view.soft, areas in which every edge between two textures is soft
#   ({outer, holes, y, w: how wide the fade is, in squares}). Any level, rooms' floors too.
#   "mask" ({m: 1 only / 2 never, t: texture ids}; may_change): the textures it protects stay
#   whole, the fade lies wholly on the other side of the edge.
# - walls: a wall piece's "s" says how wide its look fades into the next one's at its ends:
#   [front a, front b, back a, back b] (scene_view.gd FACES), 0 = a hard edge. Its "e" says on
#   which side of that end the fade lies: 0 both, 1 only on this piece, 2 only on the next one.
#
# - where floors, walls, ceilings and objects meet: the areas in view.soft with a kind "k"
#   (soft_joins.gd). Those without one ("") are for textures side by side on the ground.
#
# The ground is drawn as always, with its hard edges. Over them lies a band of fine
# triangles, a hair nearer to the eye, in which all textures that meet there are drawn over
# each other, each fading at its own edge. Every point of the band knows how far it is
# from the edges (UV2), the shader makes the rim from that, so it costs no pictures.
# The band is made in tiles of about TILE squares; only tiles where something changed are
# made anew, and shaping the terrain just moves their points.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const SceneFx := preload("res://scene_fx.gd")
const SoftJoins := preload("res://soft_joins.gd")
const TILE := 8.0
const TAPER := 1.8              # how fast a fade gets narrower towards the rim of its area
const SAME := 0.01              # heights this near are one level

const SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, CULL, diffuse_burley, specular_schlick_ggx;
uniform sampler2D picture : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform sampler2D bumps : filter_linear_mipmap, repeat_enable, hint_normal;
uniform vec4 tint : source_color = vec4(1.0);
uniform float scale = 1.0;
uniform float roughness = 0.92;
uniform float nearer = 0.999996;  // (nearer than the ground areas: scene_view.gd ground_material)
uniform float rim = 1.0;
varying vec3 at;
varying vec3 side;
varying vec3 spot;
void vertex() {
	vec3 n = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	spot = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	side = abs(n) / dot(abs(n), vec3(1.0));
	at = spot * scale * vec3(1.0, -1.0, 1.0);
	Z_CLIP_SCALE = nearer;
#ifdef BUMPS
	TANGENT = normalize(vec3(0.0, 0.0, -1.0) * abs(n.x) + vec3(1.0, 0.0, 0.0) * (abs(n.y) + abs(n.z)));
	BINORMAL = normalize(vec3(0.0, 1.0, 0.0) * (abs(n.x) + abs(n.z)) + vec3(0.0, 0.0, -1.0) * abs(n.y));
#endif
}
// The same three-sided mapping as Godot's own material, so the band joins what is around it.
vec4 laid(sampler2D t) {
	return texture(t, at.xy) * side.z + texture(t, at.xz) * side.y + texture(t, at.zy * vec2(-1.0, 1.0)) * side.x;
}
float hash(ivec3 p) {
	uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u + uint(p.z) * 2147483647u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	return float((h ^ (h >> 16u)) & 65535u) / 65535.0;
}
float noise(vec3 p) {
	ivec3 i = ivec3(floor(p));
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + ivec3(1, 0, 0)), f.x), mix(hash(i + ivec3(0, 1, 0)), hash(i + ivec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + ivec3(0, 0, 1)), hash(i + ivec3(1, 0, 1)), f.x), mix(hash(i + ivec3(0, 1, 1)), hash(i + ivec3(1, 1, 1)), f.x), f.y), f.z);
}
void fragment() {
	vec4 c = laid(picture);
	ALBEDO = c.rgb * tint.rgb;
	ROUGHNESS = roughness;
	SPECULAR = 0.0;
#ifdef BUMPS
	NORMAL_MAP = laid(bumps).rgb;
#endif
#ifdef FADE
	// 0 = the other texture, 1 = this one. The rim is ragged from noise, and light parts of
	// the picture (blades, pebbles) reach a little further than its dark ones.
	float t = clamp(UV2.x / max(UV2.y, 0.0001) + 0.5, 0.0, 1.0);
	float loose = 4.0 * t * (1.0 - t);
	float rag = noise(spot * 2.7) * 0.5 + noise(spot * 7.3 + 11.0) * 0.3 + noise(spot * 19.0 + 5.0) * 0.2 - 0.5;
	ALPHA = smoothstep(0.2, 0.8, t + (rag * rim * 1.1 + (dot(c.rgb, vec3(0.3, 0.6, 0.1)) - 0.4) * 0.3) * loose);
#endif
}
"""


# One surface the band lies on: the ground storey's ground, a room's floor or an upper level.
class Sheet:
	var y := 0.0                   # its level: which of view.soft counts
	var parent: Node3D
	var hills := false             # lies on the terrain, else flat
	var lift := 0.0                # flat: how high the band lies in its parent
	var bumps: Array = []          # a rough floor: [FastNoiseLite, amplitude]
	var work_out := Callable()     # flat: gives parts, when they are first needed
	var parts := {}:               # flat: texture key -> area (regions.gd)
		get:
			if work_out.is_valid():
				parts = work_out.call()
				work_out = Callable()
			return parts
	var tiles := {}                # Vector2i -> Tile


class Tile:
	var node: MeshInstance3D = null
	var box := Rect2()
	var made := 0                  # what it was made from
	var spots := PackedVector2Array()
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var layers: Array = []         # [material, UV2, index]


var view                        # the SceneView
var joins: SoftJoins            # where floors, walls, ceilings and objects meet
var specs := {}                 # texture key -> its look
var ground := Sheet.new()       # the ground storey
var floors: Array = []          # Sheets of rooms and upper levels, as long as they are built
var joints: Array = []          # where two looks meet on a wall (find_joints)
var _joints_of := -1
var _widest := 0.0
var _todo := {}                 # tiles that wait to be made anew: [Sheet, which] -> its box
var _shaders := {}
var _mats := {}                 # key -> ShaderMaterial
var _walls: Array = []          # nodes


func _init(of) -> void:
	view = of
	ground.hills = true
	joins = SoftJoins.new(self)


# ---------------- Where edges are soft ----------------

# How far from an edge its area has to reach for the full width.
static func reach(w: float) -> float:
	return w * 0.5 + w / TAPER


# The same for a fade that may lie wholly on one side of the edge.
static func deep(w: float) -> float:
	return w + w / TAPER


# Around the outlines of an area, for a fade w wide. masked: it may lie wholly on one side.
static func rim(area: Array, w: float, masked := false) -> Array:
	var far := deep(w) if masked else reach(w)
	return Regions.less(Regions.grown(area, far), Regions.grown(area, -far))


# Does a mask ({m: 1 only / 2 never, t: texture ids}, {} = none) let this look change?
static func may_change(mask: Dictionary, spec: Dictionary) -> bool:
	return mask.is_empty() or (str(spec.get("t", "")) in mask["t"]) == (int(mask["m"]) == 1)


# Every edge in the area on level y gets a fade w wide; w = 0: hard edges.
# kind: of which edges (soft_joins.gd), "" = between two textures side by side.
func put(area: Array, y: float, w: float, mask := {}, kind := "") -> void:
	if area.is_empty() or (w <= 0.0 and view.soft.is_empty()):
		return
	var box := Regions.box(area)
	var out: Array = []
	var fresh := area
	for z in view.soft:
		if z["k"] != kind or absf(float(z["y"]) - y) > SAME or not box_of(z).intersects(box):
			out.append(z)
		elif is_equal_approx(float(z["w"]), w) and z["mask"] == mask:
			fresh = Regions.add(fresh, [z])
		else:
			for s in Regions.less([z], area):
				out.append({"outer": s["outer"], "holes": s["holes"], "y": z["y"], "w": z["w"], "mask": z["mask"], "k": kind})
	if w > 0.0:
		for s in view.ground._snapped(Regions.simple(fresh, 0.01)):
			out.append({"outer": s["outer"], "holes": s["holes"], "y": y, "w": w, "mask": mask, "k": kind})
	view.soft = out


static func box_of(z: Dictionary) -> Rect2:
	if not z.has("bb"):
		z["bb"] = Areas.bbox(z["outer"])
	return z["bb"]


# The widest fade there is: how far a change can be seen beyond where it is.
func widest() -> float:
	var w := 0.0
	for z in view.soft:
		if z["k"] == "":
			w = maxf(w, z["w"])
	return w


# The areas for textures side by side on a level.
func _zones(y: float) -> Array:
	return view.soft.filter(func(z): return z["k"] == "" and absf(float(z["y"]) - y) <= SAME)


# ---------------- Ground and floors ----------------

# Rooms are built anew: what lay in them is gone.
func forget() -> void:
	floors = []
	_walls = []
	_joints_of = -1
	joins.forget()


func clear() -> void:
	forget()
	forget_ground()
	joins.clear()
	_widest = 0.0
	_mats = {}
	specs = {}


func forget_ground() -> void:
	for t: Tile in ground.tiles.values():
		_drop(t)
	ground.tiles = {}
	_todo = {}


# A floor of its own: a room's, or the ground areas of an upper level. parts: texture key -> area.
func add_floor(parts: Callable, looks: Dictionary, y: float, parent: Node3D, lift: float, bumps := []) -> Sheet:
	var s := Sheet.new()
	s.work_out = parts
	specs.merge(looks, true)
	s.y = y
	s.parent = parent
	s.lift = lift
	s.bumps = bumps
	floors.append(s)
	return s


func drop_floor(s: Sheet) -> void:
	for t: Tile in s.tiles.values():
		_drop(t)
	floors.erase(s)


func _drop(t: Tile) -> void:
	if is_instance_valid(t.node):
		t.node.get_parent().remove_child(t.node)
		t.node.queue_free()


# Makes the tiles that wait, a few milliseconds per frame: a stroke of the brush stays smooth.
func work(ms := 5.0) -> void:
	if _todo.is_empty():
		return
	var t := Time.get_ticks_usec()
	for k in _todo.keys():
		var s: Sheet = k[0]
		var box: Rect2 = _todo[k]
		_todo.erase(k)
		if s == ground or s in floors:
			_lay_tile(s, k[1], box, view.terrain.cell if s.hills else 1.0, _zones(s.y))
		if Time.get_ticks_usec() - t > ms * 1000.0:
			return


func waiting() -> int:
	return _todo.size()


# The bands of a sheet where something changed (r: only there, by and by: work). Cheap where nothing is soft.
func lay(s: Sheet, r = null) -> void:
	var zones := _zones(s.y)
	if zones.is_empty() and s.tiles.is_empty():
		return
	var cell: float = view.terrain.cell if s.hills else 1.0
	var size := maxf(1.0, roundf(TILE / cell)) * cell
	var from: Vector2 = view.terrain._at_zero() if s.hills else Vector2(-0.5, -0.5)
	_widest = maxf(_widest, widest())  # (also what has just become narrower)
	var near = null if r == null else (r as Rect2).grow(_widest * 1.1 + 0.5)
	var spots := {}
	for at in s.tiles:
		spots[at] = true
	if not zones.is_empty():
		var wide := 0.0
		for z in zones:
			wide = maxf(wide, z["w"])
		var areas: Array = []  # what has edges
		if s.hills:
			areas = view.sheet.layers.filter(func(l): return l["key"] != null and (near == null or (l["bb"] as Rect2).intersects(near))).map(func(l): return l["area"])
		else:
			areas = s.parts.values()
		for area in areas:
			_tiles_along(area, from, size, wide * (0.55 if zones.all(func(z): return z["mask"].is_empty()) else 1.1) + size * 0.25 + 0.3, near, spots)
	for at in spots:
		var box := Rect2(from + Vector2(at) * size, Vector2(size, size))
		if near == null:
			_lay_tile(s, at, box, cell, zones)
		elif box.intersects(near):
			_todo[[s, at]] = box


# The tiles the outlines of an area run through.
static func _tiles_along(area: Array, from: Vector2, size: float, reach_out: float, near, spots: Dictionary) -> void:
	var r := Vector2(reach_out, reach_out)
	for p in area:
		for ring: PackedVector2Array in [p["outer"]] + p["holes"]:
			var a := ring[ring.size() - 1]
			for b in ring:
				var c := a
				a = b
				if near != null and not Rect2(c, Vector2.ZERO).expand(b).grow(0.01).intersects(near):
					continue
				var n := maxi(1, ceili(c.distance_to(b) / (size * 0.5)))
				for i in n:
					var q := c.lerp(b, (i + 0.5) / n)
					if near != null and not (near as Rect2).grow(size).has_point(q):
						continue
					var lo := Vector2i(((q - r - from) / size).floor())
					var hi := Vector2i(((q + r - from) / size).floor())
					for x in range(lo.x, hi.x + 1):
						for y in range(lo.y, hi.y + 1):
							spots[Vector2i(x, y)] = true


func _lay_tile(s: Sheet, at: Vector2i, box: Rect2, cell: float, zones: Array) -> void:
	var t: Tile = s.tiles.get(at)
	var here := zones.filter(func(z): return box_of(z).intersects(box))
	var parts := {}
	var w := 0.0
	var fine := INF
	for z in here:
		w = maxf(w, z["w"])
		fine = minf(fine, z["w"])
	if not here.is_empty():
		var room := box.grow(w * 1.1 + 0.8)
		var frame := [Regions.piece(Rooms.rect(room.position, room.end))]
		here = here.map(func(z): return {"area": Regions.common([z], frame), "w": z["w"], "mask": z["mask"]}).filter(func(z): return not z["area"].is_empty())
		if not here.is_empty():
			parts = _ground_parts(room, frame) if s.hills else _parts_in(s.parts, room, frame)
	if parts.size() < 2:
		if t != null:
			_drop(t)
			s.tiles.erase(at)
		return
	var sum := hash([parts, here])  # (heights that change move its points: ground_moved)
	if t != null and t.made == sum and is_instance_valid(t.node):
		return
	var step := cell / clampi(ceili(cell / clampf(fine * 0.4, 0.125, 0.5)), 1, 80)
	var fresh := _band(parts, here, box, step, w)
	if fresh == null:
		if t != null:
			_drop(t)
			s.tiles.erase(at)
		return
	fresh.made = sum
	fresh.box = box
	if t != null and is_instance_valid(t.node):
		fresh.node = t.node
	else:
		fresh.node = _new_node()
		s.parent.add_child(fresh.node)
	s.tiles[at] = fresh
	_raise(s, fresh)
	_show(fresh)


func _new_node() -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.set_meta("no_pick", true)  # clicks and stickers mean the ground under it
	return n


func _parts_in(all: Dictionary, room: Rect2, frame: Array) -> Dictionary:
	var out := {}
	for k in all:
		var near: Array = all[k].filter(func(p): return Areas.bbox(p["outer"]).intersects(room))
		var here := Regions.common(near, frame)
		if not here.is_empty():
			out[k] = here
	return out


# What shows on the ground storey in `room`: texture key -> area.
func _ground_parts(room: Rect2, frame: Array) -> Dictionary:
	var near: Array = []
	for l in view.sheet.layers:
		if (l["bb"] as Rect2).intersects(room):
			var area := Regions.common(l["area"], frame)
			if not area.is_empty():
				near.append({"area": area, "key": l["key"]})
	if near.all(func(l): return l["key"] == null):
		return {}
	var out: Dictionary = view.TerrainSheet.shares(frame, near)
	if out.has(""):  # the world's own ground
		var own := key_of(view.base)
		specs[own] = view.base
		out[own] = out.get(own, []) + out[""]
		out.erase("")
	return out


static func key_of(spec: Dictionary) -> String:
	return "=" + Textures.spec_key(spec)


# The heights in this box changed: the points there move along.
func ground_moved(area: Rect2) -> void:
	for t: Tile in ground.tiles.values():
		var hit := false
		for i in t.spots.size() if t.box.grow(0.01).intersects(area) else 0:
			if area.has_point(t.spots[i]):
				hit = true
				break
		if hit:
			_raise(ground, t, area)
			_show(t)


# The world's own ground looks different.
func base_changed() -> void:
	lay(ground)


# Puts the points of a tile at their heights.
func _raise(s: Sheet, t: Tile, area = null) -> void:
	var fresh := t.verts.size() != t.spots.size()
	if fresh:
		t.verts.resize(t.spots.size())
		t.normals.resize(t.spots.size())
		t.normals.fill(Vector3.UP)
	var ter = view.terrain
	for i in t.spots.size():
		var p := t.spots[i]
		if not fresh and area != null and not (area as Rect2).has_point(p):
			continue
		var y := s.lift
		if s.hills:
			y = _ground_y(p)
			t.normals[i] = ter.normal_at(p.x, p.y)
		elif not s.bumps.is_empty():
			y += _bump(s, p)
			t.normals[i] = Vector3(_bump(s, p - Vector2(0.1, 0)) - _bump(s, p + Vector2(0.1, 0)), 0.2, _bump(s, p - Vector2(0, 0.1)) - _bump(s, p + Vector2(0, 0.1))).normalized()
		t.verts[i] = Vector3(p.x, y, p.y)


# The height of the drawn ground (two flat halves per cell, not terrain.gd height_at).
func _ground_y(p: Vector2) -> float:
	var t = view.terrain
	var q: Vector2 = (p - t.origin) / t.cell
	var i := clampi(floori(q.x), 0, t.w - 2)
	var j := clampi(floori(q.y), 0, t.h - 2)
	return t._surface(p, i, j, q.x - i > q.y - j)


# As bumpy.gd surface() does it.
static func _bump(s: Sheet, p: Vector2) -> float:
	return ((s.bumps[0] as FastNoiseLite).get_noise_2d(p.x, p.y) + 1.0) / 2.0 * float(s.bumps[1])


func _show(t: Tile) -> void:
	t.node.mesh = _mesh(t.verts, t.normals, t.spots, t.layers)


static func _mesh(verts: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, layers: Array) -> ArrayMesh:
	var m := ArrayMesh.new()
	for l in layers:
		if l[2].is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_TEX_UV2] = l[1]
		arrays[Mesh.ARRAY_INDEX] = l[2]
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		m.surface_set_material(m.get_surface_count() - 1, l[0])
	return m


# ---------------- The band ----------------

# The points of a grid, row by row: how far each is from the outlines of an area (squared;
# INF beyond far), and whether it is inside.
class Grid:
	var from: Vector2
	var step: float
	var n: int                     # points per side

	func away(area: Array, far: float) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(n * n)
		out.fill(INF)
		var all := Rect2(from, Vector2(step, step) * (n - 1)).grow(far)
		var far2 := far * far
		for s in area:
			for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
				var a := ring[ring.size() - 1]
				for b in ring:
					var lo := a.min(b)
					var hi := a.max(b)
					var p := a
					var d := b - a
					a = b
					if hi.x < all.position.x or hi.y < all.position.y or lo.x > all.end.x or lo.y > all.end.y:
						continue
					var long := maxf(d.length_squared(), 1e-12)
					var i0 := maxi(0, ceili((lo.x - far - from.x) / step))
					var i1 := mini(n - 1, floori((hi.x + far - from.x) / step))
					for j in range(maxi(0, ceili((lo.y - far - from.y) / step)), mini(n - 1, floori((hi.y + far - from.y) / step)) + 1):
						var pz := from.y + j * step - p.y
						var k := j * n + i0
						for i in range(i0, i1 + 1):
							var px := from.x + i * step - p.x
							var t := clampf((px * d.x + pz * d.y) / long, 0.0, 1.0)
							var ex := px - d.x * t
							var ez := pz - d.y * t
							var q := ex * ex + ez * ez
							if q < out[k] and q <= far2:
								out[k] = q
							k += 1
		return out

	func inside(area: Array) -> PackedByteArray:
		var out := PackedByteArray()
		out.resize(n * n)
		for s in area:
			for j in n:
				var z := from.y + j * step
				var xs := PackedFloat32Array()
				for ring: PackedVector2Array in [s["outer"]] + s["holes"]:
					var a := ring[ring.size() - 1]
					for b in ring:
						if (a.y <= z) != (b.y <= z):
							xs.append((a.x + (z - a.y) / (b.y - a.y) * (b.x - a.x) - from.x) / step)
						a = b
				xs.sort()
				for k in range(0, xs.size() - 1, 2):
					for i in range(maxi(0, ceili(xs[k])), mini(n - 1, floori(xs[k + 1])) + 1):
						out[j * n + i] = 1
		return out


# The band's triangles in a box: a Tile without heights, or null when no edge is soft there.
func _band(parts: Dictionary, zones: Array, box: Rect2, step: float, w: float) -> Tile:
	var g := Grid.new()
	g.from = box.position
	g.step = step
	g.n = roundi(box.size.x / step) + 1
	var n := g.n
	# How wide the fade is at every point: less and less towards the rim of the soft area.
	var wide := PackedFloat32Array()
	wide.resize(n * n)
	var masks: Array = []               # per point: which textures are protected there (per key), [] = none
	masks.resize(n * n)
	masks.fill([])
	var keys := parts.keys()
	keys.sort()  # the same order everywhere: later ones are drawn over earlier ones
	var part_wide := 0.5                # how much of the fade can lie on one side of an edge
	var any := false
	for z in zones:
		var zw: float = z["w"]
		var kept: Array = [] if z["mask"].is_empty() else keys.map(func(k): return not may_change(z["mask"], specs.get(k, {})))
		if not kept.has(true):
			kept = []
		else:
			part_wide = 1.0
		if zones.size() == 1 and _covers(z["area"], box.grow(zw)):  # nothing but soft edges here
			wide.fill(zw)
			masks.fill(kept)
			any = true
			break
		var on := g.inside(z["area"])
		var d := g.away(z["area"], zw / TAPER)
		for k in n * n:
			if on[k] == 1:
				var here_wide := minf(zw, TAPER * sqrt(d[k]))
				if here_wide >= wide[k]:
					wide[k] = here_wide
					masks[k] = kept
				any = true
	if not any:
		return null
	# How far every point is from each texture (0 = it is there).
	var far := w + step * 2.2
	var dist: Array = []
	# Two that fill everything have the same edges: worked out once.
	var both := keys.size() == 2 and _size(parts[keys[0]]) + _size(parts[keys[1]]) > pow(box.size.x + 2.0 * (w * 1.1 + 0.8), 2.0) - 0.05
	var edges := g.away(parts[keys[0]], far) if both else PackedFloat32Array()
	for k in keys:
		var d := edges.duplicate() if both else g.away(parts[k], far)
		var on := g.inside(parts[k])
		for i in n * n:
			d[i] = 0.0 if on[i] == 1 or d[i] < 1e-6 else sqrt(d[i])
		dist.append(d)
	# What each texture has against those under it: above 0 where it is nearer.
	var second := PackedFloat32Array()  # from the second nearest texture = from the nearest edge
	second.resize(n * n)
	var off := PackedByteArray()        # nothing is there at all
	off.resize(n * n)
	var close := {}                     # the cells an edge may fade in: their first point
	var limit := w * part_wide + step * 0.72
	var over: Array = []
	for k in keys:
		var e := PackedFloat32Array()
		e.resize(n * n)
		over.append(e)
	for i in n * n:
		var m1 := INF
		var m2 := INF
		var k1 := 0  # the nearest and the second nearest texture
		var k2 := 0
		for k in dist.size():
			var q: float = dist[k][i]
			if q < m1:
				m2 = m1
				k2 = k1
				m1 = q
				k1 = k
			elif q < m2:
				m2 = q
				k2 = k
		second[i] = m2
		if m1 > 0.0:
			off[i] = 1
		if m2 == INF:
			continue  # far from every edge
		if m2 <= limit:
			for c in [i, i - 1, i - n, i - n - 1]:
				close[c] = true
		# The fade moves off a protected texture by half its width, so that one stays whole.
		var kept: Array = masks[i]
		var move := 0.0
		var in_kept := false
		var kept_q := INF  # how far the nearest protected texture is
		if not kept.is_empty():
			if kept[k1] and kept[k2]:
				wide[i] = 0.0  # both are protected: a hard edge
			else:
				move = wide[i] * 0.5
				in_kept = m1 == 0.0 and (kept[k1] or (m2 == 0.0 and kept[k2]))
				for k in keys.size():
					if kept[k]:
						kept_q = minf(kept_q, dist[k][i])
		var under := -INF
		for k in keys.size():
			var q: float = dist[k][i]
			var own := minf(m2, far) if q <= m1 and m1 == 0.0 else -minf(q, far)
			if move > 0.0:
				if in_kept:
					own += move if kept[k] and q == 0.0 else -move
				elif kept[k]:  # (where two of them meet the nearer one shows, nearly without a fade)
					own = move - minf(kept_q, far) - (minf(q, far) - minf(kept_q, far)) * 8.0
				else:
					own -= move
			over[k][i] = far if under == -INF else (own - under) * 0.5
			under = maxf(under, own)
	var t := Tile.new()
	var made := PackedInt32Array()      # point of the grid -> its vertex
	made.resize(n * n)
	made.fill(-1)
	var from_grid := PackedInt32Array() # vertex -> its point of the grid
	var solid := {}                     # key number -> index
	var fading := {}
	var cut := {}                       # vertex of a cut triangle -> [its fades by key number, width]
	for c: int in close:
		if c >= 0 and c % n < n - 1 and c < n * (n - 1) and (c + 1) % n > 0:
			var four := [c, c + 1, c + n + 1, c + n]
			var most := 0.0
			var near := INF
			var gone := 0
			for v: int in four:
				most = maxf(most, wide[v])
				near = minf(near, second[v])
				gone += off[v]
			if most < 0.01 or gone == 4 or near > most * part_wide + step * 0.72:
				continue
			# The textures in this cell, the lowest one solid.
			var low := -1
			var here: Array = []
			for k in keys.size():
				var d: PackedFloat32Array = dist[k]
				var e: PackedFloat32Array = over[k]
				if minf(minf(d[four[0]], d[four[1]]), minf(d[four[2]], d[four[3]])) >= most + step:
					continue
				if low < 0:
					low = k
				elif maxf(maxf(e[four[0]], e[four[1]]), maxf(e[four[2]], e[four[3]])) > -most * 0.5:
					here.append(k)
			if low < 0:
				continue
			if gone == 0:
				for v: int in four:
					if made[v] < 0:
						made[v] = t.spots.size()
						from_grid.append(v)
						t.spots.append(g.from + Vector2(v % n, v / n) * step)
				var quad := [made[four[0]], made[four[1]], made[four[2]], made[four[0]], made[four[2]], made[four[3]]]
				(solid.get_or_add(low, []) as Array).append_array(quad)
				for k in here:
					(fading.get_or_add(k, []) as Array).append_array(quad)
				continue
			for tri in [[four[0], four[1], four[2]], [four[0], four[2], four[3]]]:
				var idx := PackedInt32Array()
				# A building or the end of the floor runs through: only what is there.
				var p: Array = tri.map(func(v): return g.from + Vector2(v % n, v / n) * step)
				var whole := [{"outer": PackedVector2Array(p), "holes": []}]
				for key in keys:
					for q in Regions.triangles(Regions.common(whole, parts[key])):
						var b := _weights(q, p[0], p[1], p[2])
						var e: Array = keys.map(func(_k): return 0.0)
						for k in keys.size():
							e[k] = over[k][tri[0]] * b.x + over[k][tri[1]] * b.y + over[k][tri[2]] * b.z
						cut[t.spots.size()] = [e, wide[tri[0]] * b.x + wide[tri[1]] * b.y + wide[tri[2]] * b.z]
						idx.append(t.spots.size())
						from_grid.append(-1)
						t.spots.append(q)
				(solid.get_or_add(low, []) as Array).append_array(idx)
				for k in here:
					(fading.get_or_add(k, []) as Array).append_array(idx)
	if t.spots.is_empty():
		return null
	for k in keys.size():
		var uv := PackedVector2Array()
		if solid.has(k) or fading.has(k):
			uv.resize(t.spots.size())
			for v in t.spots.size():
				var i := from_grid[v]
				uv[v] = Vector2(over[k][i], wide[i]) if i >= 0 else Vector2(cut[v][0][k], cut[v][1])
		if solid.has(k):
			t.layers.append([material(keys[k], -1), uv, PackedInt32Array(solid[k])])
		if fading.has(k):
			t.layers.append([material(keys[k], k), uv, PackedInt32Array(fading[k])])
	return t


static func _size(area: Array) -> float:
	var sum := 0.0
	for s in area:
		sum += Rooms.area(s["outer"])
		for h in s["holes"]:
			sum -= Rooms.area(h)
	return sum


# Is the area a plain box around r?
static func _covers(area: Array, r: Rect2) -> bool:
	if area.size() != 1 or area[0]["outer"].size() != 4 or not area[0]["holes"].is_empty():
		return false
	var b := Areas.bbox(area[0]["outer"])
	return b.encloses(r) and absf(Rooms.area(area[0]["outer"]) - b.get_area()) < 0.01


static func _weights(p: Vector2, a: Vector2, b: Vector2, c: Vector2) -> Vector3:
	var all := (b - a).cross(c - a)
	var v := (p - a).cross(c - a) / all
	var w := (b - a).cross(p - a) / all
	return Vector3(1.0 - v - w, v, w)


# rank: which of the textures that meet there it is (drawn later = higher), -1 = the solid one
# under them. on: 0 the ground, 1 a wall, 2 a village wall (with the depth picture).
func material(key: String, rank: int, on := 0) -> ShaderMaterial:
	var id := "%s|%d|%d" % [key, mini(rank, 90), on]
	if _mats.has(id):
		return _mats[id]
	var spec: Dictionary = specs.get(key, {})
	var like: StandardMaterial3D
	if spec.is_empty():
		like = view.wall_mat if on > 0 else view.floor_mat
	else:
		like = view._kit_mat(spec) if on == 2 else view.material_for(spec)
	_mats[id] = _make(like, rank >= 0, on == 2)
	_mats[id].render_priority = -126 + mini(rank, 90)  # before anything else one can see through
	return _mats[id]


# The look of one surface going on over another one (soft_joins.gd). wall: plain means the plain wall. under: other ones go over it.
func join_material(spec: Dictionary, flip: bool, wall: bool, kit := false, under := false) -> ShaderMaterial:
	var id := "%s|join%d%d%d%d" % [key_of(spec), int(flip), int(wall), int(kit), int(under)]
	if not _mats.has(id):
		var like: StandardMaterial3D = view._kit_mat(spec) if kit and not spec.is_empty() \
				else (view.material_for(spec) if not spec.is_empty() else (view.wall_mat if wall else view.floor_mat))
		var m := _make(like, true, false)
		m.set_shader_parameter("nearer", 0.999994)  # (nearer than the bands of the ground)
		m.set_shader_parameter("rim", -1.0 if flip else 1.0)
		m.render_priority = -36 if under else -35  # after those
		_mats[id] = m
	return _mats[id]


# One plain colour going on over something: that of an object whose own picture can't be laid there.
func colour_material(c: Color) -> ShaderMaterial:
	var id := "colour|" + c.to_html(false)
	if not _mats.has(id):
		var like := StandardMaterial3D.new()
		like.roughness = 0.92
		like.albedo_color = Color.html(c.to_html(false))
		var m := _make(like, true, false)
		m.set_shader_parameter("nearer", 0.999994)
		m.render_priority = -35
		_mats[id] = m
	return _mats[id]


func _make(like: StandardMaterial3D, fade: bool, both_sides: bool) -> ShaderMaterial:
	var depth: Texture2D = like.normal_texture if like.normal_enabled else null
	var flags := ("#define FADE\n" if fade else "") + ("#define BUMPS\n" if depth != null else "")
	var cull := "cull_disabled" if both_sides else "cull_back"
	if not _shaders.has(flags + cull):
		var sh := Shader.new()
		sh.code = SHADER.replace("shader_type spatial;", "shader_type spatial;\n" + flags).replace("CULL", cull) + SceneFx.LIGHT_CODE.replace("instance uniform float holds_light", "const float holds_light")
		_shaders[flags + cull] = sh
	var m := ShaderMaterial.new()
	m.shader = _shaders[flags + cull]
	m.set_shader_parameter("tint", like.albedo_color)
	m.set_shader_parameter("roughness", like.roughness)
	m.set_shader_parameter("scale", like.uv1_scale.x)
	m.set_shader_parameter("picture", like.albedo_texture)
	if depth != null:
		m.set_shader_parameter("bumps", depth)
	m.set_meta("like", like)
	return m


# A picture has arrived.
func texture_loaded() -> void:
	for m: ShaderMaterial in _mats.values():
		m.set_shader_parameter("picture", (m.get_meta("like") as StandardMaterial3D).albedo_texture)


# ---------------- Walls ----------------

# Where two different looks meet side by side on a wall: {p, n: which way that side faces,
# y0, y1, w: how wide the fade is there (0 = hard), only: the side it lies on (0 / 1, -1 = both),
# sides: two of {part, face, kit: 0 inside,
# 1 outside, 2 base, -1 no village wall, end, spec, into: the way it goes from p, long}}.
func find_joints() -> Array:
	if _joints_of == view._build_gen:
		return joints
	_joints_of = view._build_gen
	joints = []
	var ends := {}
	for i in view.wall_parts.size():
		var wp: Dictionary = view.wall_parts[i]
		var a: Vector2 = wp["a"]
		var b: Vector2 = wp["b"]
		var long := a.distance_to(b)
		if long < 0.02 or wp["t"] in ["none", "invisible", "glass", "force"]:
			continue
		var y: float = wp["y"]
		var kit: bool = wp.has("run")
		var base: float = view.kit_base_top(i) if kit else y
		var looks: Array = view.kit_looks_at(i, (a + b) / 2.0) if kit else []
		var at := [view._pt_key(a), view._pt_key(b)]
		for face in 2:
			var n: Vector2 = wp["front"] if face == 0 else -(wp["front"] as Vector2)
			for part: int in [-1] if not kit else ([0] if face == 0 else ([1, 2] if base > y + 0.01 else [1])):
				var spec: Dictionary = looks[part] if kit else look(i, face)
				var name := key_of(spec)
				for end in 2:
					var p := a if end == 0 else b
					var s := {"part": i, "face": face, "kit": part, "end": end, "spec": spec, "name": name, "into": (b - a) / long * (1.0 if end == 0 else -1.0), "long": long}
					var key := [at[end], snappedf(y, 0.01), roundi(n.x * 40.0), roundi(n.y * 40.0), part]
					for o in ends.get(key, []):
						if (o["into"] as Vector2).dot(s["into"]) > -0.99 or o["name"] == name:
							continue
						var y0 := y + maxf(float(wp["y0"]), float(view.wall_parts[o["part"]]["y0"]))
						var y1 := y + minf(float(wp["h"]), float(view.wall_parts[o["part"]]["h"]))
						if part == 1:
							y0 = maxf(y0, base)
						elif part == 2:
							y1 = base
						var j := {"p": p, "n": n, "y": y, "y0": y0, "y1": y1, "sides": [o, s], "w": 0.0, "only": -1}
						for q in 2:
							var pe := _piece_end(j["sides"][q], p)
							if pe.x >= 0 and view.pieces[pe.x].has("s") and view.pieces[pe.x]["s"][pe.y] > j["w"]:
								j["w"] = view.pieces[pe.x]["s"][pe.y]
								j["only"] = [-1, q, 1 - q][view.pieces[pe.x].get("e", [0, 0, 0, 0])[pe.y]]
						if y1 > y0 + 0.01:
							joints.append(j)
					(ends.get_or_add(key, []) as Array).append(s)
	return joints


# What a wall part shows on one side ({} = plain, or a village wall's own).
func look(i: int, face: int, kit := -1) -> Dictionary:
	var wp: Dictionary = view.wall_parts[i]
	if wp.has("run"):
		return view.kit_look_at(i, kit if kit >= 0 else face, ((wp["a"] as Vector2) + wp["b"]) / 2.0)
	var pi: int = wp["piece"]
	if pi >= 0 and pi < view.pieces.size() and not view.pieces[pi]["f"][face].is_empty():
		return view.pieces[pi]["f"][face]
	var list: Array = view.rooms if wp["owner"][0] == "room" else view.lines
	return list[wp["owner"][1]]["w"] if wp["owner"][1] < list.size() else {}


# The wall piece that ends at the joint on this side, and which number of its "s" that end is; x = -1: none.
func _piece_end(side: Dictionary, p: Vector2) -> Vector2i:
	var pi: int = view.wall_parts[side["part"]]["piece"]
	if pi >= 0 and pi < view.pieces.size():
		for e in 2:
			if (view.pieces[pi][["a", "b"][e]] as Vector2).distance_to(p) < 0.03:
				return Vector2i(pi, side["face"] * 2 + e)
	return Vector2i(-1, 0)


# How soft one end of a wall piece is, and on which side of it ("s" and "e").
static func _set_end(pc: Dictionary, end: int, w: float, e: int) -> void:
	for v in [["s", w, 0.0], ["e", e if w > 0.0 else 0, 0]]:
		var list: Array = pc.get(v[0], [v[2], v[2], v[2], v[2]]).duplicate()
		list[end] = v[1]
		pc[v[0]] = list


# Makes the edges at these joints soft (w = 0: hard), on the side(s) their "only" says.
func set_joints(list: Array, w: float) -> void:
	for j in list:
		var done := false
		for n in 2:
			var pe := _piece_end(j["sides"][n], j["p"])
			if pe.x >= 0:
				_set_end(view.pieces[pe.x], pe.y, w, 0 if j["only"] < 0 else (1 if j["only"] == n else 2))
				done = true
		if not done and w > 0.0:
			var side: Dictionary = j["sides"][0]
			var wp: Dictionary = view.wall_parts[side["part"]]
			var np := {"a": wp["a"], "b": wp["b"], "t": wp["t"], "f": [{}, {}, {}, {}, {}, {}], "y": wp["y"]}
			if wp["piece"] >= 0:
				np = view.pieces[wp["piece"]].duplicate(true)
				np["a"] = wp["a"]
				np["b"] = wp["b"]
			np.erase("s")
			np.erase("e")
			_set_end(np, side["face"] * 2 + side["end"], w, 0 if j["only"] < 0 else (1 if j["only"] == 0 else 2))
			view.pieces.append(np)
			view.wall_parts[side["part"]]["piece"] = view.pieces.size() - 1
	if not list.is_empty():
		_joints_of = -1
		_drop_hard()
		view.request_rebuild()


# Piece pi has just been painted on this face (-1 = all): its ends fade w wide, or are hard
# (0), whatever was there before. Beside a look the mask protects they fade on this piece only.
func piece_painted(pi: int, face: int, w: float) -> void:
	var pc: Dictionary = view.pieces[pi]
	for f in [0, 1]:
		if face == f or face < 0:
			wall_painted(pc["a"], pc["b"], float(pc["y"]), f, w, pc["f"][f] if not pc.has("k") else pc["k"][f])
	if w <= 0.0 and not view.pieces.any(func(o): return o.has("s")):
		return
	for f in 2:
		if face != f and face >= 0:
			continue
		_set_end(pc, f * 2, w, 0 if _may_fade(pc["a"], pc["b"], float(pc["y"]), f) else 1)
		_set_end(pc, f * 2 + 1, w, 0 if _may_fade(pc["b"], pc["a"], float(pc["y"]), f) else 1)
		for o in view.pieces:  # the neighbours' ends that touch it
			if is_same(o, pc) or not o.has("s") or absf(float(o["y"]) - float(pc["y"])) > SAME:
				continue
			for e in 2:
				if [pc["a"], pc["b"]].any(func(q): return (o[["a", "b"][e]] as Vector2).distance_to(q) < 0.03):
					_set_end(o, f * 2 + e, 0.0, 0)
	_drop_hard()


# The same for where a painted side of a wall meets the floor, the ceiling and other walls.
func wall_painted(a: Vector2, b: Vector2, y: float, face: int, w: float, spec: Dictionary) -> void:
	if w <= 0.0 and not view.soft.any(func(z): return z["k"] != ""):
		return
	if w < 0.0:
		return
	for wp in view.wall_parts:
		if absf(float(wp["y"]) - y) > SAME or Geometry2D.get_closest_point_to_segment((a + b) / 2.0, wp["a"], wp["b"]).distance_to((a + b) / 2.0) > 0.03 \
				or absf(((wp["b"] - wp["a"]) as Vector2).normalized().cross((b - a).normalized())) > 0.02:
			continue
		var n: Vector2 = wp["front"] if face == 0 else -(wp["front"] as Vector2)
		joins.put(joins.edges_of(a, b, y, n, w), w, view.ground.mask_for(spec) if w > 0.0 else {})
		return
	var across := (b - a).normalized().orthogonal()  # an old grid wall
	joins.put(joins.edges_of(a, b, y, across if face == 0 else -across, w), w, view.ground.mask_for(spec) if w > 0.0 else {})


# Is what goes on past the end p of a wall section (its other end is q) free to change (view.paint_ok)?
func _may_fade(p: Vector2, q: Vector2, y: float, face: int) -> bool:
	if not view.paint_ok.is_valid():
		return true
	var out := (p - q).normalized()
	for i in view.wall_parts.size():
		var wp: Dictionary = view.wall_parts[i]
		if absf(float(wp["y"]) - y) <= SAME:
			for ends in [[wp["a"], wp["b"]], [wp["b"], wp["a"]]]:
				if (ends[0] as Vector2).distance_to(p) < 0.03 and ((ends[1] - ends[0]) as Vector2).normalized().dot(out) > 0.99:
					return view.paint_ok.call(look(i, face))
	return true


func _drop_hard() -> void:
	for pc in view.pieces:
		if pc.has("s") and pc["s"].all(func(v): return v <= 0.0):
			pc.erase("s")
		if not pc.has("s") or pc.get("e", []).all(func(v): return v == 0):
			pc.erase("e")


# The bands on the walls, once everything is built.
func lay_walls(sliced := false) -> void:
	for n in _walls:
		if is_instance_valid(n):
			view._drop_node(n)
	_walls = []
	if not view.pieces.any(func(pc): return pc.has("s")):
		return
	for j in find_joints():
		if j["w"] > 0.0:
			_lay_joint(j)
			if sliced:
				var gen: int = view._build_gen
				await view._breathe()
				if gen != view._build_gen:
					return


func _lay_joint(j: Dictionary) -> void:
	var a: Dictionary = j["sides"][0]
	var b: Dictionary = j["sides"][1]
	var kit: bool = a["kit"] >= 0
	var w := minf(j["w"], 2.0 * minf(a["long"], b["long"]))  # (not past the next edge)
	var along: Vector2 = b["into"]
	var t := Tile.new()
	var ka := key_of(a["spec"])
	var kb := key_of(b["spec"])
	specs[ka] = a["spec"]
	specs[kb] = b["spec"]
	# Along the wall, how far a point is on b's side.
	var from := -w * 0.5
	var to := w * 0.5
	var move := 0.0
	var own: bool = kit and (a["spec"].is_empty() or b["spec"].is_empty())
	var only: int = j["only"]
	if own and only == (1 if a["spec"].is_empty() else 0):
		return  # the kit's own face is the protected one: it can't be laid over the other, so the edge stays hard
	if own or only >= 0:  # the kit's own face can't be laid over others: the other one fades out over it
		var on_a: bool = a["spec"].is_empty() if own else only == 0
		if only >= 0:
			w = minf(j["w"], j["sides"][only]["long"])
		from = -w if on_a else 0.0
		to = 0.0 if on_a else w
		move = w * 0.5 if on_a else -w * 0.5
	var at := PackedFloat32Array()
	_wall_triangles(j, along, from, to, t, at)
	if t.verts.is_empty():
		return
	var b_over: bool = a["spec"].is_empty() if own else kb > ka
	var uv := PackedVector2Array()
	for x in at:
		uv.append(Vector2((x + move) * (1.0 if b_over else -1.0), w))
	var index := PackedInt32Array(range(t.verts.size()))
	var on := 2 if kit else 1
	if not own:
		t.layers.append([material(ka if b_over else kb, -1, on), uv, index])
	t.layers.append([material(kb if b_over else ka, 1, on), uv, index])
	var node := _new_node()
	node.mesh = _mesh(t.verts, t.normals, t.spots, t.layers)
	var root: Node3D = view._level_root(j["y"])
	root.add_child(node)
	node.transform = root.global_transform.affine_inverse()
	_walls.append(node)


# The wall's own triangles at a joint, cut off at from and to along it.
func _wall_triangles(j: Dictionary, along: Vector2, from: float, to: float, t: Tile, at: PackedFloat32Array) -> void:
	var p := Vector3(j["p"].x, 0.0, j["p"].y)
	var n := Vector3(j["n"].x, 0.0, j["n"].y)
	var dir := Vector3(along.x, 0.0, along.y)
	var amp := 0.0
	var looks: Array = []
	var kit := false
	for s in j["sides"]:
		amp = maxf(amp, view.wall_parts[s["part"]]["amp"])
		kit = s["kit"] >= 0
		looks.append(view.material_for(s["spec"]) if not s["spec"].is_empty() else view.wall_mat)
	var parts := ["base"] if j["sides"][0]["kit"] == 2 else ["in", "out"]
	var box := AABB(p + dir * from + Vector3.UP * j["y0"], Vector3.ZERO).expand(p + dir * to + Vector3.UP * j["y1"]).grow(0.3 + amp * 1.6)
	for e in view.sticker_fx._near(box):
		if not is_same(e["node"], view.sticker_fx):
			continue  # on a door leaf
		var mi: MeshInstance3D = e["mi"]
		var xf: Transform3D = mi.global_transform
		var turn := xf.basis.inverse().transposed()
		for s in mi.mesh.get_surface_count():
			if kit:
				var m := mi.mesh.surface_get_material(s)
				if m == null or not Models._paint_part(mi.mesh, s) in parts:
					continue
			elif not mi.get_active_material(s) in looks:
				continue
			var arr := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if idx.is_empty():
				idx = PackedInt32Array(range(verts.size()))
			for k in range(0, idx.size() - 2, 3):
				var poly: Array = []  # [point, normal, how far along]
				var lo := INF
				var hi := -INF
				var mid := Vector3.ZERO
				var facing := 0.0
				for q in 3:
					var v := xf * verts[idx[k + q]]
					var vn := (turn * normals[idx[k + q]]).normalized()
					var x := (v - p).dot(dir)
					lo = minf(lo, x)
					hi = maxf(hi, x)
					mid += v / 3.0
					facing += vn.dot(n) / 3.0
					poly.append([v, vn, x])
				if hi <= from or lo >= to or facing < 0.3 or mid.y < j["y0"] - 0.01 or mid.y > j["y1"] + 0.01 \
						or absf((mid - p).dot(n)) > 0.35 + amp * 1.6:
					continue
				poly = _clip(_clip(poly, from, 1.0), to, -1.0)
				for q in range(1, poly.size() - 1):
					for c in [poly[0], poly[q], poly[q + 1]]:
						t.verts.append(c[0])
						t.normals.append(c[1])
						t.spots.append(Vector2(c[2], c[0].y))
						at.append(c[2])


static func _clip(poly: Array, x: float, side: float) -> Array:
	var out: Array = []
	for i in poly.size():
		var a: Array = poly[i]
		var b: Array = poly[(i + 1) % poly.size()]
		var da: float = (a[2] - x) * side
		var db: float = (b[2] - x) * side
		if da >= 0.0:
			out.append(a)
		if da * db < 0.0:
			var q := da / (da - db)
			out.append([(a[0] as Vector3).lerp(b[0], q), (a[1] as Vector3).lerp(b[1], q).normalized(), x])
	return out
