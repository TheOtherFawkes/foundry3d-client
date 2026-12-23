extends RefCounted
# The shapes of stairs, spiral stairs and ramps (scene_view.gd "Ramps and stairs"), each
# in two versions: filled (solid down to the floor) and floating (steps or a slope with
# something that carries them, open below).
#
# Everything is made of flat faces that carry their own texture places in squares, laid
# along the stairs: a texture is as big here as on walls and floors and is never smeared,
# whichever way the stairs run. Corners and undersides are a little darker (vertex
# colours), so steps can be told apart when all of it has one texture.
#
# Built in the stairs' own space: x = along (low end to high end), y = up from the low
# end, z = across.

const RISE := 0.14             # a comfortable step is this high (a character is 1.2 tall),
const RISE_STEEP := 0.25       # where there is little room up to this high,
const TREAD_MIN := 0.2         # so that a tread stays about this deep
const SLAB := 0.05             # thickness of a tread,
const NOSE := 0.03             # and how far it reaches over the one below
const INSET := 0.02            # a filled body stands back this far under its treads
const UNDER := 0.2             # floating: this far under the steps is still stairs (beams)
const BOARD := 0.06            # thickness of the boards beside floating stairs
const BEAM_EVERY := 1.6        # wide floating stairs have a beam under them this often
const ARC := 0.14              # round edges have a corner this often (radians)

const TOP := 1.0               # shades
const FRONT := 0.8
const SIDE := 0.88
const BELOW := 0.62

var _v := PackedVector3Array()
var _n := PackedVector3Array()
var _uv := PackedVector2Array()
var _c := PackedColorArray()


# How many steps stairs of this height have, `run` squares long.
static func steps(height: float, run: float) -> int:
	var fits := floori(run / TREAD_MIN)
	return maxi(1, clampi(fits, ceili(height / RISE_STEEP - 0.001), ceili(height / RISE - 0.001)))


# Half the thickness of a spiral's post.
static func post(radius: float) -> float:
	return minf(clampf(radius * 0.09, 0.06, 0.2), radius * 0.4)


# The mesh of ramp r (scene_view.gd ramps) with n steps. `below`: a filled one goes on
# this far under its low end (uneven ground). Put it where place() says.
static func mesh(r: Dictionary, n: int, below := 0.0) -> ArrayMesh:
	var s := new()
	var high := absf(float(r["y1"]) - float(r["y0"]))
	var run: float = (r["a"] as Vector2).distance_to(r["b"])
	if r["k"] == "spiral":
		s._spiral(run, maxf(high, 0.02), n, r["fill"], below, -1.0 if r["y1"] < r["y0"] else 1.0)
	elif r["k"] == "stairs" and high > 0.01:
		s._stairs(run, high, float(r["w"]), n, r["fill"], below)
	else:
		s._ramp(run, high, float(r["w"]), r["fill"], below)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = s._v
	arrays[Mesh.ARRAY_NORMAL] = s._n
	arrays[Mesh.ARRAY_TEX_UV] = s._uv
	arrays[Mesh.ARRAY_COLOR] = s._c
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


static func place(r: Dictionary) -> Transform3D:
	var a: Vector2 = r["a"]
	var b: Vector2 = r["b"]
	if r["k"] != "spiral" and r["y1"] < r["y0"]:
		a = r["b"]
		b = r["a"]
	return Transform3D(Basis(Vector3.UP, -(b - a).angle()), Vector3(a.x, minf(r["y0"], r["y1"]), a.y))


# ---------------- Straight ----------------

func _stairs(run: float, high: float, w: float, n: int, fill: bool, below: float) -> void:
	var d := run / n
	var h := high / n
	var slab := minf(SLAB, h * 0.5)
	var nose := minf(NOSE, d * 0.2)
	var half := w / 2.0
	var board := minf(BOARD, w * 0.15)
	var inner := half if fill else half - board * 0.8
	for k in n:
		var x0 := d * k
		var x1 := minf(d * (k + 1) + nose, run)
		var top := h * (k + 1)
		var along := (d + h) * k
		_slab(x0, x1, top, slab, inner, along)
		if fill:
			var zb := half - minf(INSET, half * 0.2)
			var xa := x0 + nose
			var xb := x1
			var low := -below if k == 0 else top - h
			_rect(Vector3(xa, low, -zb), Vector3(0, 0, 2.0 * zb), Vector3(0, top - slab - low, 0), Vector3.LEFT, Vector2(-zb, -along - (top - slab - low)), FRONT)
			for z in [-zb, zb]:
				_rect(Vector3(xa, -below, z), Vector3(xb - xa, 0, 0), Vector3(0, top - slab + below, 0), Vector3(0, 0, z), Vector2(xa, -(top - slab)), SIDE)
	if fill:
		_back_and_bottom(run, high - slab, minf(nose, run), half - minf(INSET, half * 0.2), below)
		return
	# A board on each side, along the noses of the steps, level at the foot and the top.
	var s := h / d
	var over := h + 0.03
	var deep := (0.2 + slab) * sqrt(1.0 + s * s)
	var board_side := _cut(PackedVector2Array([Vector2(0, over), Vector2(run, high + over), Vector2(run, high + over - deep), Vector2(0, over - deep)]), run, high)
	for z in [-half + board / 2.0, half - board / 2.0]:
		_prism(board_side, z, board / 2.0, SIDE, Vector2(d, h).normalized())
	# Wide ones: beams with a notch for every step.
	var beams := ceili(w / BEAM_EVERY) - 1
	for b in beams:
		var z := -half + w * (b + 1) / (beams + 1)
		for k in n:
			var top := h * (k + 1) - slab
			var xa := d * k
			var xb := d * (k + 1)
			_prism(_cut(PackedVector2Array([Vector2(xa, top), Vector2(xb, top), Vector2(xb, s * xb - slab - 0.12), Vector2(xa, s * xa - slab - 0.12)]), run, high), z, board / 2.0, SIDE, Vector2(d, h).normalized())


func _ramp(run: float, high: float, w: float, fill: bool, below: float) -> void:
	var s := high / run
	var k := sqrt(1.0 + s * s)
	var half := w / 2.0
	var slab := (0.06 if fill else 0.08) * k
	_prism(_cut(PackedVector2Array([Vector2(0, 0), Vector2(run, high), Vector2(run, high - slab), Vector2(0, -slab)]), run, high), 0.0, half, FRONT)
	if fill:
		var zb := half - minf(INSET, half * 0.2)
		var body := PackedVector2Array([Vector2(0, 0), Vector2(run, high), Vector2(run, -below), Vector2(0, -below)])
		if below <= 0.0:
			body.remove_at(3)
		if high - slab > 0.0:
			for i in body.size():
				if body[i].y > 0.0:
					body[i].y -= slab * 0.5
		_prism(body, 0.0, zb, SIDE)
		return
	var beam := minf(0.1, w * 0.2)
	var deck := _cut(PackedVector2Array([Vector2(0, -slab), Vector2(run, high - slab), Vector2(run, high - slab - 0.12 * k), Vector2(0, -slab - 0.12 * k)]), run, high)
	var beams := maxi(2, ceili(w / BEAM_EVERY) + 1)
	for b in beams:
		_prism(deck, lerpf(-half + beam, half - beam, float(b) / (beams - 1)), beam / 2.0, SIDE, Vector2(run, high) / (run * k))


# ---------------- Spiral ----------------

# turn: 1 = it climbs the way the angle grows, -1 = the other way.
func _spiral(radius: float, high: float, n: int, fill: bool, below: float, turn: float) -> void:
	var step := TAU / n
	var h := high / n
	var slab := minf(SLAB if fill else SLAB * 1.2, h * 0.5)
	var nose := minf(NOSE / radius, step * 0.2)
	var pole := post(radius)
	var body := radius - minf(INSET, radius * 0.1)
	for k in n:
		var a0 := step * k
		var a1 := minf(step * (k + 1) + nose, TAU)
		var top := h * (k + 1)
		_wedge(a0, a1, top, slab, 0.0 if fill else pole * 0.8, radius, turn)
		var mid := (a0 + step * (k + 1)) / 2.0
		if fill:
			var low := -below if k == 0 else top - h
			_upright(a0 + nose, 0.0, body, low, top - slab, turn, -1.0, FRONT)
			_round(a0 + nose, a1, body, -below, top - slab, turn, SIDE)
		else:
			# A rib under each step, thinner outwards.
			var deep := minf(minf(0.14, radius * 0.12), top - slab)
			var y := top - slab
			_rib(mid, pole * 0.8, radius * 0.92, y, deep, minf(0.025, radius * 0.03), turn)
	if fill:
		_upright(TAU, 0.0, body, -below, high - slab, turn, 1.0, SIDE)
	else:
		_round(0.0, TAU, pole, 0.0, high, turn, SIDE)
		_disc(pole, high, turn)


func _at(a: float, r: float, y: float, turn: float) -> Vector3:
	return Vector3(cos(a) * r, y, sin(a) * r * turn)


# One step: a piece of a ring from angle a0 to a1.
func _wedge(a0: float, a1: float, top: float, slab: float, r0: float, r1: float, turn: float) -> void:
	var parts := maxi(1, ceili((a1 - a0) / ARC))
	var mid := (a0 + a1) / 2.0
	# The texture lies along the step, and goes on with the next one.
	var uv := func(a: float, r: float) -> Vector2:
		return Vector2(r * sin(a - mid) + mid * r1 * 0.7, r * cos(a - mid))
	var bevel := minf(0.012, slab * 0.3)
	for i in parts:
		var b0 := lerpf(a0, a1, float(i) / parts)
		var b1 := lerpf(a0, a1, float(i + 1) / parts)
		for y in [top, top - slab]:
			_poly([_at(b0, r0, y, turn), _at(b0, r1, y, turn), _at(b1, r1, y, turn), _at(b1, r0, y, turn)],
					Vector3.UP if y == top else Vector3.DOWN, [uv.call(b0, r0), uv.call(b0, r1), uv.call(b1, r1), uv.call(b1, r0)], TOP if y == top else BELOW)
	_round(a0, a1, r1, top - slab, top, turn, FRONT)
	_upright(a0, r0, r1, top - slab, top - bevel, turn, -1.0, FRONT)
	_upright(a0, r0, r1, top - bevel, top, turn, -1.0, 1.12)  # worn edge
	_upright(a1, r0, r1, top - slab, top, turn, 1.0, FRONT)


# An upright face from the middle outwards at angle a, looking back (-1) or on (1). On
# the edges of the steps the texture lies along them.
func _upright(a: float, r0: float, r1: float, y0: float, y1: float, turn: float, way: float, shade: float) -> void:
	_poly([_at(a, r0, y0, turn), _at(a, r1, y0, turn), _at(a, r1, y1, turn), _at(a, r0, y1, turn)],
			Vector3(-sin(a), 0, cos(a) * turn) * way, [Vector2(r0, -y0), Vector2(r1, -y0), Vector2(r1, -y1), Vector2(r0, -y1)] if y1 - y0 > SLAB * 1.3
			else [Vector2(y0, r0), Vector2(y0, r1), Vector2(y1, r1), Vector2(y1, r0)], shade)


# A round outer face.
func _round(a0: float, a1: float, r: float, y0: float, y1: float, turn: float, shade: float) -> void:
	var parts := maxi(1, ceili((a1 - a0) / (ARC if r > 0.3 else 0.5)))
	for i in parts:
		var b0 := lerpf(a0, a1, float(i) / parts)
		var b1 := lerpf(a0, a1, float(i + 1) / parts)
		var n0 := _at(b0, 1.0, 0.0, turn)
		var n1 := _at(b1, 1.0, 0.0, turn)
		_poly([_at(b0, r, y0, turn), _at(b1, r, y0, turn), _at(b1, r, y1, turn), _at(b0, r, y1, turn)], n0 + n1,
				[Vector2(b0 * r, -y0), Vector2(b1 * r, -y0), Vector2(b1 * r, -y1), Vector2(b0 * r, -y1)], shade, [n0, n1, n1, n0])


func _disc(r: float, y: float, turn: float) -> void:
	var pts := []
	var uv := []
	for i in 12:
		pts.append(_at(TAU * i / 12.0, r, y, turn))
		uv.append(Vector2(pts[-1].x, pts[-1].z))
	_poly(pts, Vector3.UP, uv, TOP)


func _rib(a: float, r0: float, r1: float, y: float, deep: float, half: float, turn: float) -> void:
	var out := _at(a, 1.0, 0.0, turn)
	var side := Vector3(-out.z, 0, out.x)
	var up := Vector3(0, y, 0)
	var tip := deep * 0.25
	for w in [-1.0, 1.0]:
		var o: Vector3 = side * half * w
		_poly([out * r0 + up + o, out * r1 + up + o, out * r1 + up + o + Vector3.DOWN * tip, out * r0 + up + o + Vector3.DOWN * deep], side * w,
				[Vector2(r0, -y), Vector2(r1, -y), Vector2(r1, -y + tip), Vector2(r0, -y + deep)], SIDE)
	var b := side * half
	_poly([out * r0 + up - b + Vector3.DOWN * deep, out * r1 + up - b + Vector3.DOWN * tip, out * r1 + up + b + Vector3.DOWN * tip, out * r0 + up + b + Vector3.DOWN * deep],
			Vector3.DOWN, [Vector2(r0, 0), Vector2(r1, 0), Vector2(r1, half * 2.0), Vector2(r0, half * 2.0)], BELOW)
	_poly([out * r1 + up - b, out * r1 + up + b, out * r1 + up + b + Vector3.DOWN * tip, out * r1 + up - b + Vector3.DOWN * tip], out,
			[Vector2(0, 0), Vector2(half * 2.0, 0), Vector2(half * 2.0, tip), Vector2(0, tip)], FRONT)


# ---------------- Parts ----------------

# A tread with a worn front edge; its texture lies across the stairs, like a board. along = how far up the stairs its front is, for the texture.
func _slab(x0: float, x1: float, top: float, slab: float, half: float, along: float) -> void:
	var b := minf(0.012, slab * 0.3)
	var across := Vector3(0, 0, 2.0 * half)
	_rect(Vector3(x0 + b, top, -half), across, Vector3(x1 - x0 - b, 0, 0), Vector3.UP, Vector2(-half, -along - x1 + x0), TOP, true)
	_rect(Vector3(x0, top - b, -half), across, Vector3(b, b, 0), Vector3(-1, 1, 0), Vector2(-half, -along - b), 1.12, true)
	_rect(Vector3(x0, top - slab, -half), across, Vector3(0, slab - b, 0), Vector3.LEFT, Vector2(-half, -along), FRONT, true)
	_rect(Vector3(x1, top - slab, -half), across, Vector3(0, slab, 0), Vector3.RIGHT, Vector2(-half, -along), FRONT, true)
	_rect(Vector3(x0, top - slab, -half), across, Vector3(x1 - x0, 0, 0), Vector3.DOWN, Vector2(-half, -along), BELOW, true)
	for z in [-half, half]:
		_poly([Vector3(x0, top - slab, z), Vector3(x1, top - slab, z), Vector3(x1, top, z), Vector3(x0 + b, top, z), Vector3(x0, top - b, z)], Vector3(0, 0, z),
				[Vector2(x0, slab - top), Vector2(x1, slab - top), Vector2(x1, -top), Vector2(x0 + b, -top), Vector2(x0, b - top)], FRONT)


func _back_and_bottom(run: float, high: float, x0: float, half: float, below: float) -> void:
	var across := Vector3(0, 0, 2.0 * half)
	_rect(Vector3(run, -below, -half), across, Vector3(0, high + below, 0), Vector3.RIGHT, Vector2(-half, -high), SIDE)
	_rect(Vector3(x0, -below, -half), across, Vector3(run - x0, 0, 0), Vector3.DOWN, Vector2(-half, 0), BELOW)


# A side view (x, y) without what is under the floor or over the top. Level or nearly
# level ones (a bridge) are thicker than high and keep what is under them.
func _cut(side: PackedVector2Array, run: float, high: float) -> PackedVector2Array:
	var low := 0.0 if high > UNDER * 1.5 else -UNDER * 1.5
	var got := Geometry2D.intersect_polygons(side, PackedVector2Array([Vector2(0, low), Vector2(run, low), Vector2(run, high), Vector2(0, high)]))
	return got[0] if not got.is_empty() else PackedVector2Array()


# A side view (x, y; no dents) made `half` thick to each side of z. along: the
# way a board runs; its texture runs with it.
func _prism(side: PackedVector2Array, z: float, half: float, shade: float, along := Vector2.ZERO) -> void:
	if side.size() < 3:
		return
	for w in [-half, half]:
		var pts := []
		var uv := []
		for p in side:
			pts.append(Vector3(p.x, p.y, z + w))
			uv.append(Vector2(p.x, -p.y) if along == Vector2.ZERO else Vector2(p.dot(along.orthogonal()), -p.dot(along)))
		_poly(pts, Vector3(0, 0, w), uv, shade)
	for i in side.size():
		var p := side[i]
		var q := side[(i + 1) % side.size()]
		var len := p.distance_to(q)
		if len < 0.0001:
			continue
		# (the texture's place comes from the way along the longer side)
		var at := func(t: Vector2) -> float: return -(t.x if absf(q.x - p.x) >= absf(q.y - p.y) else t.y) * len / maxf(absf(q.x - p.x), absf(q.y - p.y))
		var out := Vector2(q.y - p.y, p.x - q.x) / len
		if out.dot(p - (side[0] + side[1] + side[2]) / 3.0) < 0.0:
			out = -out
		_poly([Vector3(p.x, p.y, z - half), Vector3(q.x, q.y, z - half), Vector3(q.x, q.y, z + half), Vector3(p.x, p.y, z + half)], Vector3(out.x, out.y, 0),
				[Vector2(-half, at.call(p)), Vector2(-half, at.call(q)), Vector2(half, at.call(q)), Vector2(half, at.call(p))], TOP if out.y > 0.5 else (BELOW if out.y < -0.5 else FRONT))


# A flat rectangle from `o` along u and v. uv0 = the texture's place at its top left
# (seen with v going up): it runs along u, and down against v (turned: a quarter round).
func _rect(o: Vector3, u: Vector3, v: Vector3, normal: Vector3, uv0: Vector2, shade: float, turned := false) -> void:
	var lu := u.length()
	var lv := v.length()
	if lu < 0.0001 or lv < 0.0001:
		return
	var uv := [uv0 + Vector2(0, lv), uv0 + Vector2(lu, lv), uv0 + Vector2(lu, 0), uv0]
	if turned:
		uv = uv.map(func(p): return Vector2(-p.y, p.x))
	_poly([o, o + u, o + u + v, o + v], normal, uv, shade)


# A flat outline without dents, seen from the side `normal` points to.
func _poly(pts: Array, normal: Vector3, uv: Array, shade: float, normals := []) -> void:
	normal = normal.normalized()
	for i in range(1, pts.size() - 1):
		var tri := [0, i, i + 1]
		var face: Vector3 = ((pts[i] as Vector3) - pts[0]).cross((pts[i + 1] as Vector3) - pts[0])
		if face.length_squared() < 1e-14:
			continue
		if face.dot(normal) > 0.0:
			tri = [0, i + 1, i]  # Godot's front faces turn clockwise
		for t in tri:
			_v.append(pts[t])
			_n.append(normals[t] if not normals.is_empty() else normal)
			_uv.append(uv[t])
			_c.append(Color(shade, shade, shade))
