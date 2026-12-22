extends RefCounted
# A head made in code, with every feature adjustable: skull shape, eyes, brows,
# nose, mouth, ears, hair, beard, horns and tusks, each with its own colours.
# It hangs on the "head" bone in place of a model's head and is the same size
# as the KayKit heads, so their hats still fit. Everything is simple shapes
# (spheres, cones, boxes) to match the chunky low-poly look and stay cheap.
#
# Coordinates are the head bone's: +Z is the front of the face, +Y is up, the
# neck is at the origin. A look keeps the settings in look["face"] (see
# DEFAULTS); unknown or missing keys use the defaults, so new features can be
# added later without breaking saved characters.

const CENTER := Vector3(0, 0.54, 0.02)
const RADII := Vector3(0.54, 0.55, 0.5)

# Choices for each style setting; the first is the default unless DEFAULTS says.
const STYLES := {
	"eye_style": ["round", "narrow", "big", "sleepy", "angry"],
	"brow_style": ["thin", "thick", "angry", "worried", "none"],
	"nose_style": ["button", "pointy", "broad", "hooked", "snub", "none"],
	"mouth_style": ["smile", "line", "frown", "open", "grin", "smirk"],
	"ear_style": ["round", "pointy", "long", "big", "none"],
	"hair_style": ["short", "none", "buzz", "bob", "long", "ponytail", "bun", "mohawk", "spiky", "braids"],
	"beard_style": ["none", "stubble", "full", "long", "goatee", "mustache"],
	"horns": ["none", "small", "curved", "ram", "unicorn"],
	"tusks": ["none", "small", "big"],
}
# Numbers: [label, min, max, default]
const NUMBERS := {
	"head_w": ["Head width", 0.8, 1.2, 1.0],
	"head_h": ["Head height", 0.85, 1.15, 1.0],
	"jaw": ["Jaw width", 0.65, 1.3, 1.0],
	"chin": ["Chin", -1.0, 1.0, 0.0],
	"cheeks": ["Cheeks", 0.0, 1.0, 0.0],
	"eye_size": ["Eye size", 0.6, 1.6, 1.0],
	"eye_gap": ["Eye spacing", 0.7, 1.4, 1.0],
	"eye_y": ["Eye height", -1.0, 1.0, 0.0],
	"eye_tilt": ["Eye tilt", -1.0, 1.0, 0.0],
	"brow_y": ["Brow height", -1.0, 1.0, 0.0],
	"nose_size": ["Nose size", 0.5, 1.8, 1.0],
	"nose_y": ["Nose height", -1.0, 1.0, 0.0],
	"mouth_w": ["Mouth width", 0.6, 1.6, 1.0],
	"mouth_y": ["Mouth height", -1.0, 1.0, 0.0],
	"ear_size": ["Ear size", 0.6, 1.6, 1.0],
	"hair_len": ["Hair length", 0.5, 1.6, 1.0],
	"beard_len": ["Beard length", 0.5, 1.8, 1.0],
	"horn_size": ["Horn size", 0.5, 1.8, 1.0],
}
const COLORS := {
	"skin": ["Skin", "e8b48c"],
	"eye_color": ["Eyes", "4a6fa5"],
	"hair_color": ["Hair", "5a3a22"],
	"lip_color": ["Lips", "b0564c"],
	"horn_color": ["Horns / tusks", "e8e0cc"],
}
const STYLE_LABELS := {
	"eye_style": "Eyes", "brow_style": "Brows", "nose_style": "Nose", "mouth_style": "Mouth",
	"ear_style": "Ears", "hair_style": "Hair", "beard_style": "Beard", "horns": "Horns", "tusks": "Tusks",
}

static var _mats := {}


static func defaults() -> Dictionary:
	var d := {}
	for k in STYLES:
		d[k] = STYLES[k][0]
	for k in NUMBERS:
		d[k] = NUMBERS[k][3]
	for k in COLORS:
		d[k] = COLORS[k][1]
	return d


# Only known keys, numbers in range, colours as hex; anything else = default.
static func clean(face) -> Dictionary:
	var out := defaults()
	if not face is Dictionary:
		return out
	for k in STYLES:
		if STYLES[k].has(str(face.get(k, ""))):
			out[k] = str(face[k])
	for k in NUMBERS:
		var v = face.get(k)
		if v is float or v is int:
			# No limits, only no sizes of zero or less (min and max are the slider's ends).
			var lo: float = NUMBERS[k][1]
			out[k] = snappedf(float(v) if lo < 0.0 else maxf(float(v), minf(lo, 0.01)), 0.01)
	for k in COLORS:
		var c = face.get(k)
		if c is String and c.length() == 6 and c.is_valid_html_color():
			out[k] = c.to_lower()
	return out


static func build(face_in: Dictionary) -> Node3D:
	var f := clean(face_in)
	var root := Node3D.new()
	root.name = "CustomHead"
	var r := RADII * Vector3(f["head_w"], f["head_h"], 1.0)
	var skin := _mat(f["skin"])
	var hair := _mat(f["hair_color"])
	_add(root, _skull_mesh(r, f), skin)

	# --- Eyes ---
	var es: float = f["eye_size"]
	var ey: float = 0.03 + 0.07 * float(f["eye_y"])
	var ex: float = 0.2 * float(f["eye_gap"]) * float(f["head_w"])
	var eye_h := {"round": 1.0, "narrow": 0.55, "big": 1.35, "sleepy": 1.0, "angry": 0.8}[f["eye_style"]] as float
	var eye_w := 1.25 if f["eye_style"] == "big" else 1.0
	for side in [-1.0, 1.0]:
		var p := _surface(r, side * ex, ey)
		var eye := Node3D.new()
		eye.name = "EyeR" if side < 0.0 else "EyeL"  # eyes.gd finds them by name
		eye.position = p
		eye.rotation.z = side * -0.35 * float(f["eye_tilt"])
		root.add_child(eye)
		_add(eye, _sphere(Vector3(0.13 * eye_w, 0.15 * eye_h, 0.05) * es), _mat("f4f4f0"))
		_add(eye, _sphere(Vector3(0.085, 0.1 * minf(eye_h, 1.0), 0.04) * es), _mat(f["eye_color"]), Vector3(0, -0.005, 0.02 * es))
		_add(eye, _sphere(Vector3(0.045, 0.055 * minf(eye_h, 1.0), 0.03) * es), _mat("101010"), Vector3(0, -0.005, 0.034 * es))
		_add(eye, _sphere(Vector3(0.02, 0.02, 0.012) * es), _mat("ffffff"), Vector3(0.025, 0.025, 0.048) * es)
		if f["eye_style"] == "sleepy" or f["eye_style"] == "angry":
			# A lid of skin over the top of the eye (slanted inwards when angry).
			var lid := _add(eye, _sphere(Vector3(0.145 * eye_w, 0.09, 0.07) * es), skin, Vector3(0, 0.07 * es, 0.012 * es))
			if f["eye_style"] == "angry":
				lid.rotation.z = side * 0.45

		# --- Brows ---
		if f["brow_style"] != "none":
			var by := ey + 0.08 * es * eye_h + 0.07 + 0.05 * float(f["brow_y"])
			var bp := _surface(r, side * ex, by) + Vector3(0, 0, 0.01)
			var thick := 0.045 if f["brow_style"] == "thick" else 0.025
			var brow := _add(root, _box(Vector3(0.2, thick * 1.3, 0.05)), hair, bp)
			var tilt := {"thin": 0.08, "thick": 0.05, "angry": -0.35, "worried": 0.35}[f["brow_style"]] as float
			brow.rotation.z = side * tilt
			brow.rotation.y = side * 0.25

	# --- Nose ---
	var ns: float = f["nose_size"] * 1.3
	var ny: float = -0.1 + 0.05 * float(f["nose_y"])
	var np := _surface(r, 0.0, ny)
	match f["nose_style"]:
		"button":
			_add(root, _sphere(Vector3(0.055, 0.05, 0.05) * ns), skin, np + Vector3(0, 0, 0.01))
		"broad":
			_add(root, _sphere(Vector3(0.09, 0.055, 0.055) * ns), skin, np + Vector3(0, -0.01, 0.01))
		"snub":
			var n := _add(root, _cone(0.05 * ns, 0.07 * ns), skin, np + Vector3(0, 0, 0.02))
			n.rotation.x = PI / 2.0 - 0.5
		"pointy":
			var n := _add(root, _cone(0.05 * ns, 0.14 * ns), skin, np + Vector3(0, 0, 0.04 * ns))
			n.rotation.x = PI / 2.0
		"hooked":
			var n := _add(root, _cone(0.05 * ns, 0.14 * ns), skin, np + Vector3(0, 0.01, 0.04 * ns))
			n.rotation.x = PI / 2.0 + 0.5

	# --- Mouth ---
	var mw: float = f["mouth_w"]
	var my: float = -0.24 + 0.05 * float(f["mouth_y"])
	var mp := _surface(r * Vector3(lerpf(1.0, f["jaw"], 0.5), 1, 1), 0.0, my) + Vector3(0, 0, -0.005)
	var lip := _mat(f["lip_color"])
	match f["mouth_style"]:
		"open":
			_add(root, _sphere(Vector3(0.07 * mw, 0.05, 0.03)), _mat("3a1414"), mp)
			_add(root, _sphere(Vector3(0.05 * mw, 0.02, 0.02)), _mat("c05a5a"), mp + Vector3(0, -0.02, 0.01))
		"grin":
			_add(root, _box(Vector3(0.15 * mw, 0.04, 0.03)), _mat("f4f0e4"), mp)
			_add(root, _box(Vector3(0.16 * mw, 0.012, 0.035)), lip, mp + Vector3(0, -0.025, 0))
		_:
			var curve := {"smile": 0.35, "line": 0.0, "frown": -0.35, "smirk": 0.0}[f["mouth_style"]] as float
			for i in 3:
				var t := float(i - 1)
				var seg := _add(root, _box(Vector3(0.08 * mw, 0.026, 0.04)), lip,
					mp + Vector3(t * 0.07 * mw, absf(t) * curve * 0.05, -absf(t) * 0.012))
				seg.rotation.z = t * curve * 0.9
				if f["mouth_style"] == "smirk" and i == 2:
					seg.rotation.z = 0.4
					seg.position.y += 0.012

	# --- Ears ---
	var esz: float = f["ear_size"]
	if f["ear_style"] != "none":
		for side in [-1.0, 1.0]:
			var p := CENTER + Vector3(side * r.x * 0.97, -0.03, -0.02)
			match f["ear_style"]:
				"round", "big":
					var s := 1.4 if f["ear_style"] == "big" else 1.0
					_add(root, _sphere(Vector3(0.04, 0.11, 0.08) * esz * s), skin, p)
				"pointy", "long":
					var length := 0.3 if f["ear_style"] == "long" else 0.17
					var e := _add(root, _cone(0.07 * esz, length * esz), skin, p + Vector3(side * 0.04, 0.04, -0.02))
					e.rotation = Vector3(-0.5, 0, side * -1.05)

	_hair(root, f, r, hair)
	_beard(root, f, r, hair, my)

	# --- Horns and tusks ---
	var hs: float = f["horn_size"]
	var horn := _mat(f["horn_color"])
	match f["horns"]:
		"small":
			for side in [-1.0, 1.0]:
				var h := _add(root, _cone(0.06 * hs, 0.16 * hs), horn, CENTER + Vector3(side * 0.22, r.y * 0.85, 0.12))
				h.rotation.z = side * -0.35
		"curved":
			for side in [-1.0, 1.0]:
				var base := CENTER + Vector3(side * 0.26, r.y * 0.78, 0.08)
				var dir := Vector3(side * 0.6, 1.0, -0.2).normalized()
				var rad := 0.07 * hs
				for i in 4:
					_point(_add(root, _cylinder(rad * 0.75, rad, 0.1 * hs), horn), base + dir * 0.045 * hs, dir)
					base += dir * 0.09 * hs
					dir = (dir + Vector3(0, -0.35, -0.45)).normalized()
					rad *= 0.75
				_point(_add(root, _cone(rad, 0.08 * hs), horn), base + dir * 0.04 * hs, dir)
		"ram":
			for side in [-1.0, 1.0]:
				var t := TorusMesh.new()
				t.inner_radius = 0.06 * hs
				t.outer_radius = 0.16 * hs
				t.rings = 12
				t.ring_segments = 8
				var ram := _add(root, t, horn, CENTER + Vector3(side * (r.x + 0.02), 0.12, -0.05))
				ram.rotation = Vector3(0, 0, PI / 2.0)
		"unicorn":
			var u := _add(root, _cone(0.05 * hs, 0.3 * hs), horn, _surface(r, 0.0, r.y * 0.62) + Vector3(0, 0.08, -0.04))
			u.rotation.x = 0.45
	if f["tusks"] != "none":
		var tl := 0.07 if f["tusks"] == "small" else 0.13
		for side in [-1.0, 1.0]:
			var tp := mp + Vector3(side * 0.08 * mw, -0.01, 0.01)
			var tk := _add(root, _cone(0.022, tl), horn, tp + Vector3(0, tl * 0.4, 0))
			tk.rotation.z = side * -0.15
	return root


# ---------------- Hair and beards ----------------

static func _hair(root: Node3D, f: Dictionary, r: Vector3, hair: Material) -> void:
	var style: String = f["hair_style"]
	if style == "none":
		return
	var hl: float = f["hair_len"]
	var hr := r * 1.06
	match style:
		"buzz":
			_add(root, _shell(r * 1.02, func(v: Vector3): return v.y > 0.3 - (0.2 if v.z < 0 else 0.0)), hair)
		"short", "ponytail", "bun", "spiky", "braids":
			_add(root, _shell(hr, func(v: Vector3): return v.y > (0.32 if v.z > 0.15 else -0.15 * hl) and not (absf(v.x) > 0.9 and v.y < 0.0)), hair)
		"bob", "long":
			_add(root, _shell(hr, func(v: Vector3): return (v.y > 0.32 if v.z > 0.25 else v.y > -0.55 * hl)), hair)
		"mohawk":
			for i in 7:
				var a := lerpf(-0.9, 1.25, float(i) / 6.0)
				var p := CENTER + Vector3(0, cos(a) * r.y, sin(a) * r.z)
				var tuft := _add(root, _box(Vector3(0.07, 0.2 * hl, 0.12)), hair, p)
				tuft.rotation.x = a
	match style:
		"long":
			var back := _add(root, _box(Vector3(r.x * 1.7, 0.55 * hl, 0.12)), hair, CENTER + Vector3(0, -0.25 - 0.27 * (hl - 1.0), -r.z * 0.92))
			back.rotation.x = 0.12
		"ponytail":
			var tail := _add(root, _capsule(0.07, 0.45 * hl), hair, CENTER + Vector3(0, -0.05 - 0.15 * hl, -r.z - 0.08))
			tail.rotation.x = 0.35
		"bun":
			_add(root, _sphere(Vector3(0.15, 0.15, 0.15) * hl), hair, CENTER + Vector3(0, r.y * 0.75, -r.z * 0.75))
		"spiky":
			for i in 7:
				var a := TAU * float(i) / 7.0
				var dir := Vector3(cos(a) * 0.55, 1.0, sin(a) * 0.55 - 0.15).normalized()
				var p := CENTER + dir * r * 1.02
				_point(_add(root, _cone(0.09, 0.2 * hl), hair), p + dir * 0.08 * hl, dir)
		"braids":
			for side in [-1.0, 1.0]:
				for i in 4:
					_add(root, _sphere(Vector3(0.06, 0.07, 0.06)), hair,
						CENTER + Vector3(side * r.x * 0.95, -0.2 - i * 0.11 * hl, -0.08))


static func _beard(root: Node3D, f: Dictionary, r: Vector3, hair: Material, mouth_y: float) -> void:
	var style: String = f["beard_style"]
	var bl: float = f["beard_len"]
	var jaw_r := r * Vector3(f["jaw"], 1.0, 1.0) * 1.05
	match style:
		"stubble":
			var c := Color.html(f["skin"]).lerp(Color.html(f["hair_color"]), 0.45)
			_add(root, _shell(r * Vector3(f["jaw"], 1.0, 1.0) * 1.012,
				func(v: Vector3): return v.y < -0.35 and v.z > -0.2), _mat(c.to_html(false)))
		"full", "long":
			_add(root, _shell(jaw_r, func(v: Vector3): return v.y < -0.3 and v.z > -0.3 and not (v.y > -0.5 and absf(v.x) < 0.35 and v.z > 0.8)), hair)
			var chin := _add(root, _sphere(Vector3(0.24, 0.16 * bl, 0.14)), hair, CENTER + Vector3(0, -r.y * 0.82 - 0.04 * bl, r.z * 0.62))
			if style == "long":
				chin.scale *= Vector3(1.0, 2.2, 1.0)
				chin.position.y -= 0.12 * bl
	if style == "goatee" or style == "mustache" or style == "full" or style == "long":
		# A mustache over the mouth.
		var mp := _surface(r, 0.0, mouth_y + 0.05)
		for side in [-1.0, 1.0]:
			var m := _add(root, _capsule(0.025, 0.14), hair, mp + Vector3(side * 0.06, 0, 0.01))
			m.rotation.z = side * 1.2
	if style == "goatee":
		var g := _add(root, _cone(0.06, 0.12 * bl), hair, CENTER + Vector3(0, -r.y * 0.98, r.z * 0.6))
		g.rotation.x = PI


# ---------------- Shapes ----------------

# A point on the face's surface (the front of the skull ellipsoid), x/y from the centre.
static func _surface(r: Vector3, x: float, y: float) -> Vector3:
	var q := 1.0 - (x * x) / (r.x * r.x) - (y * y) / (r.y * r.y)
	return CENTER + Vector3(x, y, r.z * sqrt(maxf(q, 0.02)))


# The skull: an ellipsoid with a narrower or wider jaw, a longer or shorter chin
# and fuller cheeks.
static func _skull_mesh(r: Vector3, f: Dictionary) -> Mesh:
	var src := SphereMesh.new()
	src.radial_segments = 20
	src.rings = 12
	var arrays := src.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var jaw: float = f["jaw"]
	var chin: float = f["chin"]
	var cheeks: float = f["cheeks"]
	for i in verts.size():
		var v: Vector3 = verts[i] * 2.0  # SphereMesh is radius 0.5: make it a unit sphere
		if v.y < 0.0:
			var t := -v.y
			v.x *= lerpf(1.0, jaw, t)
			if v.z > 0.0:
				v.z += chin * 0.18 * t * t * v.z
				v.y -= chin * 0.12 * t * t * maxf(v.z, 0.0)
		# Cheeks: the front sides, a little below the eyes.
		var ck := maxf(0.0, 1.0 - (Vector2(absf(v.x) - 0.6, v.y + 0.25).length() / 0.45)) * maxf(v.z, 0.0)
		v += Vector3(signf(v.x) * 0.12, 0.0, 0.05) * cheeks * ck
		verts[i] = CENTER + v * r
	arrays[Mesh.ARRAY_VERTEX] = verts
	return _with_normals(arrays)


# Part of a slightly bigger ellipsoid around the head, kept where keep(v) is true
# for v on the unit sphere (hair caps, beards).
static func _shell(r: Vector3, keep: Callable) -> Mesh:
	var src := SphereMesh.new()
	src.radial_segments = 20
	src.rings = 12
	var arrays := src.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(0)
	for t in range(0, idx.size(), 3):
		var ok := true
		for k in 3:
			if not keep.call(verts[idx[t + k]] * 2.0):
				ok = false
				break
		if ok:
			for k in 3:
				st.add_vertex(CENTER + verts[idx[t + k]] * 2.0 * r)
	st.index()
	st.generate_normals()
	return st.commit()  # materials draw both sides: hair is seen from inside too


static func _with_normals(arrays: Array) -> Mesh:
	var st := SurfaceTool.new()
	var am := ArrayMesh.new()
	arrays[Mesh.ARRAY_NORMAL] = null
	arrays[Mesh.ARRAY_TANGENT] = null
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	st.create_from(am, 0)
	st.generate_normals()
	return st.commit()


# An ellipsoid of the given size (the node gets the size as its scale).
static var _spheres := {}
static func _sphere(size: Vector3) -> Mesh:
	var key := str(size)
	if _spheres.has(key):
		return _spheres[key]
	var s := SphereMesh.new()
	s.radius = 0.5
	s.height = 1.0
	s.radial_segments = 10
	s.rings = 6
	s.set_meta("size", size)
	if _spheres.size() > 500:
		_spheres.clear()
	_spheres[key] = s
	return s


# Turns a node so its +Y (the axis of cones and cylinders) points along dir.
static func _point(node: Node3D, pos: Vector3, dir: Vector3) -> void:
	var sc := node.scale
	node.transform = Transform3D(Basis(Quaternion(Vector3.UP, dir.normalized())).scaled_local(sc) if sc != Vector3.ONE else Basis(Quaternion(Vector3.UP, dir.normalized())), pos)


static func _box(size: Vector3) -> Mesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _cone(radius: float, length: float) -> Mesh:
	var c := CylinderMesh.new()
	c.top_radius = 0.0
	c.bottom_radius = radius
	c.height = length
	c.radial_segments = 8
	c.rings = 1
	return c


static func _cylinder(top: float, bottom: float, length: float) -> Mesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = length
	c.radial_segments = 8
	c.rings = 1
	return c


static func _capsule(radius: float, length: float) -> Mesh:
	var c := CapsuleMesh.new()
	c.radius = radius
	c.height = maxf(length, radius * 2.0)
	c.radial_segments = 8
	c.rings = 3
	return c


static func _add(parent: Node3D, mesh: Mesh, mat: Material, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	if mesh.has_meta("size"):
		mi.scale = mesh.get_meta("size")
	parent.add_child(mi)
	return mi


static func _mat(hex: String) -> StandardMaterial3D:
	if _mats.has(hex):
		return _mats[hex]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.html(hex)
	m.roughness = 0.9
	m.cull_mode = BaseMaterial3D.CULL_DISABLED  # hair and beard shells are open
	if _mats.size() > 300:
		_mats.clear()
	_mats[hex] = m
	return m
