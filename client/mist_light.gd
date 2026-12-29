extends RefCounted
# How the scene's lamps light the mist (scene_fog.gd owns one).
#
# The mist is many sheets above each other. With Godot's own shadows every sheet showed
# its own sharp copy of the shadow of everything near a lamp, so the lamps leave the mist
# out (LAYER) and its second pass works them out all at once, with CODE. Shadows of objects and
# characters stay on the ground. Walls, shut doors, floors, roofs and darkness still stop
# the light: for each lamp and each storey its light can reach, a row of a picture says
# from where to where it gets in each direction. Edges (beside a doorway) are soft.

const Rooms := preload("res://rooms.gd")
const LAYER := 8          # visual layer 4: only the mist, no lamp shines on it
const LAMPS := 32         # as many as scene_fx.gd ever lets shine, with the darkvision light
const DIRS := 256         # directions in a row
const CELL := 4.0         # walls are looked up in squares of this many metres
const MOVED := 0.05       # a lamp that moved this far gets new rows
const BUDGET_USEC := 1500 # making rows takes at most this long per frame
const FAR := 100000.0
const CODE := """
uniform sampler2D lamp_ways : filter_nearest, repeat_disable;   // direction, row -> lit from, lit to (m)
uniform sampler2D lamp_table : filter_nearest, repeat_disable;  // lamp, storey -> row, -1 = no light there
uniform int lamp_count = 0;
uniform vec4 lamp_at[32];     // place, range
uniform vec4 lamp_look[32];   // colour, bright radius / range
instance uniform int storey = 0;

vec3 encoded(vec3 c) {
	return mix(c * 12.92, pow(c, vec3(1.0 / 2.4)) * 1.055 - 0.055, step(vec3(0.0031308), c));
}

vec3 lamps(vec3 p, vec3 colour) {
	vec3 most = vec3(0.0);
	for (int i = 0; i < lamp_count; i++) {
		vec3 d = p - lamp_at[i].xyz;
		float x = length(d) / lamp_at[i].w;
		if (x >= 1.0) {
			continue;
		}
		int row = int(texelFetch(lamp_table, ivec2(i, storey), 0).r);
		if (row < 0) {
			continue;
		}
		float r = length(d.xz);
		float turn = atan(d.z, d.x) / 6.2831853 * 256.0 + 256.0;
		int first = int(floor(turn)) - 2;
		float open = 0.0;
		float all = 0.0;
		for (int k = 0; k < 5; k++) {
			float off = (float(first + k) + 0.5 - turn) / 2.5;
			float weight = 1.0 - off * off;
			vec2 way = texelFetch(lamp_ways, ivec2((first + k) & 255, row), 0).rg;
			open += weight * step(r, way.g) * smoothstep(way.r - 0.01, way.r + 0.3, r + 0.3 * step(way.r, 0.0));
			all += weight;
		}
		open = smoothstep(0.5, 1.0, open / all);  // soft on the lit side only: nothing gets through a wall
		// The same falloff as every other material (scene_fx.gd LIGHT_CODE), lit from every side.
		float level = clamp((1.0 - x) / max(1.0 - lamp_look[i].w * 0.5, 0.001), 0.0, 1.0);
		// The brightest lamp counts, as everywhere (lamp_share.gd). (What this pass gives goes
		// to the screen as it is: Godot doesn't encode it.)
		most = max(most, encoded(min(lamp_look[i].rgb * colour * pow(level, 2.2) * open, vec3(1.0))));
	}
	return most;
}
"""

var fog                        # scene_fog.gd
var mats: Array = []           # the materials with CODE
var _cells := {}               # Vector2i -> [[a, b, bottom, top, door key or ""], ...]
var _storeys: Array = []       # floor heights with mist
var _walls_gen := 0            # goes up when walls and floors changed
var _known := {}               # lamp's node id -> {at, reach, sig, rows: {storey: row}}
var _free: Array = []          # rows nobody uses
var _ways := PackedFloat32Array()
var _ways_tex: ImageTexture
var _table := PackedFloat32Array()
var _table_tex: ImageTexture


# ---------------- Walls and floors ----------------

# They changed: called by scene_fog.gd once they stay the same.
func set_scene(storeys: Array) -> void:
	var v = fog.fx.view
	_walls_gen += 1
	var before := _storeys
	_storeys = storeys
	_cells = {}
	for wp in v.wall_parts:
		if not v._wall_passes(wp, v.LIGHT_PASS, "lb"):
			var y: float = wp["y"]
			_add_wall(wp["a"], wp["b"], y + float(wp.get("y0", 0.0)), y + float(wp["h"]), "")
	for i in v.segments.size():
		if v._seg_door[i] != "":
			_add_wall(v.segments[i][0], v.segments[i][1], v._seg_y[i], v._seg_y[i] + v._seg_height[i], v._seg_door[i])
	for w in v.walls.values():
		var half := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
		_add_wall(Vector2(w["x"], w["z"]) - half, Vector2(w["x"], w["z"]) + half, 0.0, v.WALL_HEIGHT, "")
	if storeys != before:  # they may have other numbers now
		for id in _known:
			_free.append_array(_known[id]["rows"].values())
		_known = {}


func storey(y: float) -> int:
	return maxi(_storeys.find(y), 0)


func _add_wall(a: Vector2, b: Vector2, bottom: float, top: float, door: String) -> void:
	var w := [a, b, bottom, top, door]
	var n := maxi(1, ceili(a.distance_to(b) / CELL * 2.0))
	var last := Vector2i.MAX
	for i in n + 1:
		var c := Vector2i((a.lerp(b, float(i) / n) / CELL).floor())
		if c != last:
			last = c
			if not _cells.has(c):
				_cells[c] = []
			_cells[c].append(w)


# ---------------- Every frame ----------------

# True when any lamp shines.
func update() -> bool:
	var fx = fog.fx
	var shining: Array = fx.shining()
	shining.resize(mini(shining.size(), LAMPS))
	var at := PackedVector4Array()
	var look := PackedVector4Array()
	var ids := {}
	var start := Time.get_ticks_usec()
	var redrawn := false
	var doors := hash(fx.view.door_open.keys())
	var darks: Array = fx._dark_volumes().filter(func(d): return not d.smoke)  # (smoke stops no light)
	for n: OmniLight3D in shining:
		var p := n.global_position
		var c := n.light_color.srgb_to_linear() * n.light_energy
		at.append(Vector4(p.x, p.y, p.z, n.omni_range))
		look.append(Vector4(c.r, c.g, c.b, fog.fx.LampShare.bright_of(n)))
		var id := n.get_instance_id()
		ids[id] = true
		var near := darks.filter(func(d): return d.global_position.distance_to(p) < d.radius * 2.0 + n.omni_range)
		var sig := hash([_walls_gen, fx.view.hull.rev, fx.view.fog["h"], doors, near.map(func(d): return [d._at, d._sig, d.radius])])
		var k = _known.get(id)
		if k != null and k["sig"] == sig and k["reach"] == n.omni_range and p.distance_to(k["at"]) < MOVED:
			continue
		if Time.get_ticks_usec() - start > BUDGET_USEC:
			continue  # next frame; until then as it was
		_make_rows(id, p, n.omni_range, sig, near)
		redrawn = true
	for id in _known.keys():
		if not ids.has(id):
			_free.append_array(_known[id]["rows"].values())
			_known.erase(id)
	if redrawn:
		var img := Image.create_from_data(DIRS, _ways.size() / DIRS / 2, false, Image.FORMAT_RGF, _ways.to_byte_array())
		_ways_tex = _show("lamp_ways", _ways_tex, img)
	var table := PackedFloat32Array()
	table.resize(LAMPS * maxi(_storeys.size(), 1))
	table.fill(-1.0)
	for i in shining.size():
		var k = _known.get(shining[i].get_instance_id())
		if k != null:
			for s in k["rows"]:
				table[s * LAMPS + i] = k["rows"][s]
	if table != _table or _table_tex == null:
		_table = table
		var img := Image.create_from_data(LAMPS, table.size() / LAMPS, false, Image.FORMAT_RF, table.to_byte_array())
		_table_tex = _show("lamp_table", _table_tex, img)
	for m: ShaderMaterial in mats:
		m.set_shader_parameter("lamp_count", at.size() if _ways_tex != null else 0)
		m.set_shader_parameter("lamp_at", at)
		m.set_shader_parameter("lamp_look", look)
	return not at.is_empty() and _ways_tex != null


func _show(key: String, old: ImageTexture, img: Image) -> ImageTexture:
	if old != null and old.get_size() == Vector2(img.get_size()):
		old.update(img)
		return old
	var tex := ImageTexture.create_from_image(img)
	for m: ShaderMaterial in mats:
		m.set_shader_parameter(key, tex)
	return tex


# ---------------- How far a lamp's light gets ----------------

func _make_rows(id: int, p: Vector3, reach: float, sig: int, darks: Array) -> void:
	if _known.has(id):
		_free.append_array(_known[id]["rows"].values())
	var rows := {}
	_known[id] = {"at": p, "reach": reach, "sig": sig, "rows": rows}
	var walls := _walls_near(Vector2(p.x, p.z), reach)
	for s in _storeys.size():
		if not _reaches(p, reach, _storeys[s]):
			continue
		if _free.is_empty():
			var had := _ways.size() / DIRS / 2
			_ways.resize(maxi(16, had * 2) * DIRS * 2)
			for i in range(_ways.size() / DIRS / 2 - 1, had - 1, -1):
				_free.append(i)
		var row: int = _free.pop_back()
		rows[s] = row
		_make_row(row, p, reach, _storeys[s], walls, darks)


func _reaches(p: Vector3, reach: float, y: float) -> bool:
	if absf(y) < 0.01:
		return true  # the ground storey is everywhere
	if p.y - reach > y + fog.fx.view.fog["h"] or p.y + reach < y:
		return false
	var box := Rect2(p.x - reach, p.z - reach, reach * 2.0, reach * 2.0)
	return (fog._areas + fog._balconies).any(func(a): return absf(a["y"] - y) < 0.01 and a["bb"].intersects(box))


func _walls_near(p: Vector2, reach: float) -> Array:
	var out := {}
	var a := Vector2i(((p - Vector2(reach, reach)) / CELL).floor())
	var b := Vector2i(((p + Vector2(reach, reach)) / CELL).floor())
	for x in range(a.x, b.x + 1):
		for z in range(a.y, b.y + 1):
			for w in _cells.get(Vector2i(x, z), []):
				if (w[4] == "" or not fog.fx.view.door_open.has(w[4])) \
						and Geometry2D.get_closest_point_to_segment(p, w[0], w[1]).distance_to(p) < reach:
					out[w] = true
	return out.keys()


func _make_row(row: int, p: Vector3, reach: float, floor_y: float, walls: Array, darks: Array) -> void:
	var c := Vector2(p.x, p.z)
	var from := PackedFloat32Array()
	from.resize(DIRS)
	var to := PackedFloat32Array()
	to.resize(DIRS)
	to.fill(FAR)
	# The mist's middle there, seen from the lamp, and the floors and roofs in between.
	var base := floor_y
	if absf(floor_y) < 0.01:
		base = maxf(0.0, fog.fx.view.terrain.height_at(p.x, p.z))
	var mist := base + minf(float(fog.fx.view.fog["h"]) * 0.5, 0.5)
	var between := false
	for plane in _planes(c, reach, minf(mist, p.y), maxf(mist, p.y)):
		between = true
		_cut_plane(c, plane[1], (p.y - plane[0]) / (p.y - mist), from, to)
	var none := PackedFloat32Array()
	var most := lerpf(mist, p.y, 0.6)  # a wall lower than this only shades what is close behind it
	for w in walls:
		var stops: bool
		if between:
			stops = (w[2] <= mist and w[3] > mist) or (w[2] <= p.y and w[3] > p.y)
		else:
			stops = w[2] <= minf(mist, most) and w[3] >= maxf(mist, most)
		if stops:
			_cast(w[0] - c, w[1] - c, to, none)
	for d in darks:
		var low: float = d._at.y + d._low
		var high: float = d._at.y + minf(d._high, d.radius)
		if minf(mist, p.y) > high or maxf(mist, p.y) < low:
			continue
		var mid := Vector2(d._at.x, d._at.z) - c
		var rim := PackedVector2Array()
		for i in 48:
			var ang := (i + 0.5) * TAU / 48.0
			rim.append(mid + Vector2.from_angle(ang) * minf(d.radius, d._walls[int((i + 0.5) * d.RAYS / 48.0)] - 0.02))
		for i in 48:
			_cast(rim[i], rim[(i + 1) % 48], to, none)
	fog.fx.view.hull.first_walls(p, reach, mist, to)
	var o := row * DIRS * 2
	for i in DIRS:
		_ways[o + i * 2] = from[i]
		_ways[o + i * 2 + 1] = to[i]


# Floors and roofs near c between two heights: [[height, {outer, holes}], ...].
func _planes(c: Vector2, reach: float, low: float, high: float) -> Array:
	var out: Array = []
	var box := Rect2(c.x - reach, c.y - reach, reach * 2.0, reach * 2.0)
	for a in fog._areas + fog._balconies:
		if not a["bb"].intersects(box):
			continue
		var tops := [a["y"]]
		if a.get("cap", INF) < INF:
			tops.append(a["y"] + a["cap"] + fog.GAP)
		for y in tops:
			if y > low and y < high:
				out.append([y, a])
	var roof: float = fog.fx.view.WALL_HEIGHT
	if roof > low and roof < high:
		for r in fog._squares:
			if r.intersects(box):
				out.append([roof, {"outer": Rooms.rect(r.position, r.end), "holes": []}])
	return out


# A floor in the way: past its edge the light gets by, `share` = how much of the way it is up to there.
func _cut_plane(c: Vector2, s: Dictionary, share: float, from: PackedFloat32Array, to: PackedFloat32Array) -> void:
	var first := PackedFloat32Array()
	first.resize(DIRS)
	first.fill(FAR)
	var second := first.duplicate()
	for ring in [s["outer"]] + s["holes"]:
		for i in ring.size():
			_cast(ring[i] - c, ring[(i + 1) % ring.size()] - c, first, second)
	share = maxf(share, 0.001)
	var above := Rooms.inside([s], c)
	for i in DIRS:
		if above:
			from[i] = maxf(from[i], first[i] / share)
			to[i] = minf(to[i], second[i] / share)
		else:
			to[i] = minf(to[i], first[i] / share)


# Puts the distance to a line from a to b (seen from the lamp) in every direction it crosses.
# second (may be empty): the distance to the line behind the nearest.
static func _cast(a: Vector2, b: Vector2, near: PackedFloat32Array, second: PackedFloat32Array) -> void:
	var along := b - a
	var side := a.cross(along)
	if absf(side) < 0.0001:
		return  # it points straight at the lamp
	var start := a.angle()
	var turn := wrapf(b.angle() - start, -PI, PI)
	if turn < 0.0:
		start += turn
		turn = -turn
	for i in range(ceili(start / TAU * DIRS - 0.5), floori((start + turn) / TAU * DIRS - 0.5) + 1):
		var t := side / Vector2.from_angle((i + 0.5) * TAU / DIRS).cross(along)
		if t <= 0.0:
			continue
		var k := posmod(i, DIRS)
		if t < near[k]:
			if not second.is_empty():
				second[k] = near[k]
			near[k] = t
		elif not second.is_empty() and t < second[k]:
			second[k] = t
