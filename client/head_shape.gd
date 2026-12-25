extends RefCounted
# Shapes the head a 3D model already has: KayKit parts, modular characters and imported models alike.
# Nothing is added or swapped. Where brow, eyes, nose, cheeks, mouth, jaw, chin and ears are is worked
# out once per head (_places: its skeleton, its eyes, its profile), and every slider moves the points
# around its place, less and less towards the edge. What lies there comes along: eyes, brows, beards,
# hats. A look keeps the settings in look["head"] {key: number, 0 = as made}, and new colours for the
# head's own ones in look["colors"] {"rrggbb" as made: "rrggbb"} (only where the texture is made of
# plain colours).
# (The addons there are, DeformableMesh for one, bend whole meshes without a skeleton.)

const Eyes := preload("res://eyes.gd")
const AutoRig := preload("res://auto_rig.gd")

# key -> [name, usual least, usual most, tooltip]
const NUMBERS := {
	"skull_w": ["Head width", -1.0, 1.0, "The whole head narrower or wider."],
	"skull_h": ["Skull height", -1.0, 1.0, "Everything above the eyes."],
	"brow": ["Brow", -1.0, 1.0, "The ridge over the eyes, back or forward."],
	"eye_size": ["Eye size", -1.0, 1.0, "Eyes and lids together."],
	"eye_gap": ["Eye spacing", -1.0, 1.0, "Closer together or further apart."],
	"eye_y": ["Eye height", -1.0, 1.0, "Lower or higher in the face."],
	"nose_size": ["Nose size", -1.0, 1.0, "The whole nose."],
	"nose_out": ["Nose length", -1.0, 1.0, "How far it stands out."],
	"nose_w": ["Nose width", -1.0, 1.0, "Narrow or broad."],
	"nose_y": ["Nose height", -1.0, 1.0, "Lower or higher."],
	"cheeks": ["Cheeks", -1.0, 1.0, "Hollow or full."],
	"mouth_w": ["Mouth width", -1.0, 1.0, "Narrow or wide."],
	"lips": ["Lips", -1.0, 1.0, "The mouth back or forward."],
	"jaw": ["Jaw width", -1.0, 1.0, "Narrow or broad."],
	"chin_out": ["Chin", -1.0, 1.0, "Back or forward."],
	"chin_len": ["Chin length", -1.0, 1.0, "Short or long."],
	"ear_size": ["Ear size", -1.0, 1.0, "The ears, where the model has some."],
	"ear_tip": ["Ear tips", -1.0, 1.0, "Pulled up to points, or down."],
}
const PLAIN := 0.2     # a piece of the head whose texture differs less than this is one plain colour
const SAME := 0.07     # two colours closer than this are one

static var _found := {}    # head key -> its places
static var _moves := {}    # "mesh|head key" -> {mesh, surfaces: [...]}: which points, and where each slider takes them
static var _made := {}     # the same + the settings -> the finished mesh
static var _pixels := {}   # texture -> its image


static func clean(v) -> Dictionary:
	var out := {}
	for k in NUMBERS:
		var n = v.get(k) if v is Dictionary else null
		if (n is float or n is int) and absf(float(n)) > 0.004:
			out[k] = snappedf(float(n), 0.01)
	return out


static func clean_colors(v) -> Dictionary:
	var out := {}
	if v is Dictionary:
		for k in v:
			if _is_hex(k) and _is_hex(v[k]) and str(k).to_lower() != str(v[k]).to_lower():
				out[str(k).to_lower()] = str(v[k]).to_lower()
	return out


static func _is_hex(c) -> bool:
	return c is String and c.length() == 6 and c.is_valid_html_color()


# Shapes and colours the head of a model just built (character_parts.gd). model: in its rest pose.
static func apply(model: Node3D, look: Dictionary) -> void:
	var set: Dictionary = look.get("head", {})
	var colors: Dictionary = look.get("colors", {})
	if set.is_empty() and colors.is_empty():
		return
	Eyes.of(model)   # measured on the head as made: kept for everybody with this head
	var at := _places(model)
	if at.is_empty():
		return
	if not colors.is_empty() and colors_of(model).is_empty():
		colors = {}
	var say := JSON.stringify([set, colors])
	for e in _meshes(model):
		var mi: MeshInstance3D = e[0]
		var src: Mesh = mi.mesh
		var key := "%d|%s" % [src.get_instance_id(), at["key"]]
		var tint := Color.WHITE
		if mi.material_override is StandardMaterial3D:
			tint = mi.material_override.albedo_color
		var recolor: bool = not colors.is_empty() and e[1]
		var own := []   # tinted surface by surface (imported and modular models): [tint, grown] for each
		if recolor:
			for s in mi.get_surface_override_material_count():
				var m = mi.get_surface_override_material(s)
				own.append([m.get_meta("tint"), m.grow_amount if m.grow else 0.0] if m is BaseMaterial3D and m.has_meta("tint") else null)
		var full := "%s|%s|%s" % [key, say, [tint.to_html(), own] if recolor else ""]
		if not _made.has(full):
			if _made.size() > 120:
				_made.clear()  # dragging a slider makes many; those in use stay with their models
			if not _moves.has(key):
				if _moves.size() > 200:
					_moves.clear()
				_moves[key] = _read(mi, model, at)
			_made[full] = _make(_moves[key], at, set, colors if recolor else {}, tint if recolor else Color.WHITE, own)
		if _made[full] == null:
			continue   # nothing of it is on the head
		mi.set_meta("as_made", src)
		for s in own.size():  # (its surfaces are others now, with the tint in them)
			mi.set_surface_override_material(s, null)
		mi.mesh = _made[full]
		if recolor:
			mi.material_override = null


# The model's own plain colours on the head, most of them first: ["rrggbb", ...]. None when its
# texture is a painting or a photo.
static func colors_of(model: Node3D) -> Array:
	var at := _places(model)
	if at.is_empty():
		return []
	if not at.has("colors"):
		var sum := []   # [Color, area]
		var plain := 0.0
		var all := 0.0
		for e in _meshes(model):
			if not e[1]:
				continue
			var mi: MeshInstance3D = e[0]
			var src: Mesh = mi.get_meta("as_made", mi.mesh)
			var key := "%d|%s" % [src.get_instance_id(), at["key"]]
			if not _moves.has(key):
				_moves[key] = _read(mi, model, at)
			for s in _moves[key]["surfaces"]:
				for p in _pieces(s)["list"]:
					all += p[1]
					if p[2]:
						plain += p[1]
						_count(sum, p[0], p[1])
		sum.sort_custom(func(a, b): return a[1] > b[1])
		var list := []
		for c in sum:
			if c[1] > all * 0.004:
				list.append((c[0] as Color).to_html(false))
		at["colors"] = list if plain > all * 0.6 and list.size() <= 12 else []
	return at["colors"]


static func _count(sum: Array, c: Color, area: float) -> void:
	for s in sum:
		if _off(s[0], c) < SAME:
			s[1] += area
			return
	sum.append([Color(c.r, c.g, c.b), area])


# How different two colours are; light and dark of the same one count little (painted shading).
static func _off(a: Color, b: Color) -> float:
	var va := Vector3(a.r, a.g, a.b)
	var vb := Vector3(b.r, b.g, b.b)
	var ma := maxf(maxf(a.r, a.g), a.b)
	var mb := maxf(maxf(b.r, b.g), b.b)
	var bright := absf(ma - mb)
	if minf(ma, mb) < 0.15:
		return bright
	return (va / ma - vb / mb).length() + bright * 0.25


# The triangles in pieces that hang together (hair, face, an eye), each with its colour:
# {list: [[Color, area, is it one plain colour], ...], of: which piece each triangle is in, -1 = none of the head's}
static func _pieces(s: Dictionary) -> Dictionary:
	if s.has("pieces"):
		return s["pieces"]
	var pos: PackedVector3Array = s["arr"][Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = s["idx"]
	var up := PackedInt32Array()
	up.resize(pos.size())
	for i in up.size():
		up[i] = i
	# Points are the same where place and texture are the same.
	var uv = s["arr"][Mesh.ARRAY_TEX_UV]
	var seen := {}
	for i in pos.size():
		var k := [pos[i].snapped(Vector3.ONE * 0.00001), uv[i] if uv != null else Vector2.ZERO]
		if seen.has(k):
			up[i] = seen[k]
		else:
			seen[k] = i
	var tris := idx.size() / 3
	var on := PackedByteArray()
	on.resize(tris)
	for t in tris:
		if s["share"][idx[t * 3]] > 0.5 and s["share"][idx[t * 3 + 1]] > 0.5 and s["share"][idx[t * 3 + 2]] > 0.5:
			on[t] = 1
		var a := _root(up, idx[t * 3])
		for k in [1, 2]:
			up[_root(up, idx[t * 3 + k])] = a
	var of := PackedInt32Array()
	of.resize(tris)
	of.fill(-1)
	var number := {}
	var parts := []   # [sum of colours, area, plain area, [[colour, area], ...]]
	for t in tris:
		if on[t] == 0:
			continue
		var r := _root(up, idx[t * 3])
		if not number.has(r):
			number[r] = parts.size()
			parts.append([Vector3.ZERO, 0.0, 0.0, []])
		of[t] = number[r]
		var p: Array = parts[of[t]]
		var area := (pos[idx[t * 3 + 1]] - pos[idx[t * 3]]).cross(pos[idx[t * 3 + 2]] - pos[idx[t * 3]]).length()
		var c := _color_at(s, t * 3)
		p[1] += area
		if c.a > 0.5:
			p[0] += Vector3(c.r, c.g, c.b) * area
			p[2] += area
			p[3].append([c, area])
	var list := []
	for p in parts:
		if p[2] <= 0.0:
			list.append([Color.WHITE, p[1], false])
			continue
		var v: Vector3 = p[0] / p[2]
		var c := Color(v.x, v.y, v.z)
		var same := 0.0
		for q in p[3]:
			if _off(q[0], c) < PLAIN:
				same += q[1]
		list.append([c, p[1], same > p[1] * 0.85])
	# Skin that goes on below the neck belongs to the face.
	for t in tris:
		var r := _root(up, idx[t * 3]) if on[t] == 0 else -1
		if r >= 0 and number.has(r) and list[number[r]][2]:
			var c := _color_at(s, t * 3)
			if c.a > 0.5 and _off(c, list[number[r]][0]) < PLAIN:
				of[t] = number[r]
	s["pieces"] = {"list": list, "of": of}
	return s["pieces"]


static func _root(up: PackedInt32Array, i: int) -> int:
	while up[i] != i:
		up[i] = up[up[i]]
		i = up[i]
	return i


# A triangle's colour as made; alpha 0 = its texture isn't plain there.
static func _color_at(s: Dictionary, t: int) -> Color:
	var mat := s["mat"] as BaseMaterial3D
	if mat == null:
		return Color(1, 1, 1, 0)
	var base := mat.albedo_color
	base.a = 1.0
	if mat.albedo_texture == null or s["arr"][Mesh.ARRAY_TEX_UV] == null:
		return base
	var tex := mat.albedo_texture
	if not _pixels.has(tex):
		var img := tex.get_image()
		if img != null and img.is_compressed():
			img = img.duplicate()
			img.decompress()
		_pixels[tex] = img
	var img: Image = _pixels[tex]
	if img == null or img.is_empty():
		return Color(1, 1, 1, 0)
	var uv: PackedVector2Array = s["arr"][Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = s["idx"]
	var mid := (uv[idx[t]] + uv[idx[t + 1]] + uv[idx[t + 2]]) / 3.0
	var c := _pixel(img, mid)
	for k in 3:
		if _off(c, _pixel(img, uv[idx[t + k]].lerp(mid, 0.3))) > PLAIN:
			return Color(1, 1, 1, 0)
	return Color(c.r * base.r, c.g * base.g, c.b * base.b)


static func _pixel(img: Image, uv: Vector2) -> Color:
	return img.get_pixel(clampi(int(fposmod(uv.x, 1.0) * img.get_width()), 0, img.get_width() - 1),
			clampi(int(fposmod(uv.y, 1.0) * img.get_height()), 0, img.get_height() - 1))


# ---------------------------------------------------------------- the head

# [MeshInstance3D, is it the head itself (not worn on it)] for everything that can be on the head.
static func _meshes(model: Node3D) -> Array:
	var out := []
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		if mi.skin != null:
			out.append([mi, not Eyes.is_headgear(mi)])
		elif Eyes.on_head(mi, model):
			out.append([mi, false])
	return out


static func _places(model: Node3D) -> Dictionary:
	var key := Eyes.key_of(model)
	if key.begins_with("face:"):
		return {}   # made in code (face_builder.gd): it has sliders of its own
	if key != "" and _found.has(key):
		return _found[key]
	var out := _find(model)
	if not out.is_empty():
		out["key"] = key if key != "" else str(model.get_instance_id())
	if key != "":
		_found[key] = out
	return out


# Where things are on this head, in the model's space at rest (it faces +Z).
static func _find(model: Node3D) -> Dictionary:
	var sk := AutoRig.body_skeleton(model)
	if sk == null:
		return {}
	var on := Eyes._head(model, sk)
	if on.size() < Eyes.MIN_HEAD:
		return {}
	var box := AABB(on[0], Vector3.ZERO)
	for p in on:
		box = box.expand(p)
	var eyes := Eyes.of(model)
	var cx := box.get_center().x
	var eye_y := clampf(eyes["y"], box.position.y + box.size.y * 0.2, box.position.y + box.size.y * 0.85)
	# The eyes themselves, where they are parts of their own.
	var ex := box.size.x * 0.19
	var ez := -INF
	var sum := 0.0
	var n := 0
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or mi.skin == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			var said := (str(mi.name) + " " + (mat.resource_name if mat != null else "")).to_lower()
			if said.contains("eye") and not said.contains("brow") and not said.contains("lash"):
				for p in Eyes.points(mi, s, model, sk)[0]:
					sum += absf(p.x - cx)
					ez = maxf(ez, p.z)
					n += 1
	if n > 0 and sum / n > box.size.x * 0.08 and sum / n < box.size.x * 0.4:
		ex = sum / n
	# The profile: how far the front stands out in the middle, row by row, from the triangles.
	var rows := 40
	var front := PackedFloat32Array()
	front.resize(rows + 1)
	front.fill(-INF)
	var step := box.size.y / rows
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or mi.skin == null or Eyes.is_headgear(mi):
			continue
		for s in mi.mesh.get_surface_count():
			var pts: PackedVector3Array = Eyes.points(mi, s, model, sk)[0]
			var idx = mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX]
			if idx == null or pts.size() < mi.mesh.surface_get_array_len(s):
				continue
			for t in range(0, idx.size(), 3):
				var a := pts[idx[t]]
				var b := pts[idx[t + 1]]
				var c := pts[idx[t + 2]]
				if minf(a.x, minf(b.x, c.x)) > cx + 0.001 or maxf(a.x, maxf(b.x, c.x)) < cx - 0.001 or maxf(a.y, maxf(b.y, c.y)) < box.position.y:
					continue
				# Where the triangle crosses the middle: a line from side to side.
				var cut := []
				for pair in [[a, b], [b, c], [c, a]]:
					var d0: float = pair[0].x - cx
					var d1: float = pair[1].x - cx
					if absf(d0) < 0.001:
						cut.append(pair[0])
					elif d0 * d1 < 0.0:
						cut.append((pair[0] as Vector3).lerp(pair[1], d0 / (d0 - d1)))
				if cut.size() < 2:
					continue
				var steps := maxi(int(absf(cut[0].y - cut[1].y) / step * 2.0), 1)
				for i in steps + 1:
					var p: Vector3 = cut[0].lerp(cut[1], float(i) / steps)
					var r := int(round((p.y - box.position.y) / step))
					if r >= 0 and r <= rows:
						front[r] = maxf(front[r], p.z)
	var eye_row := int((eye_y - box.position.y) / step)
	var under := eye_y - box.position.y
	# The nose stands out most under the eyes; the chin is where the front falls back to the neck.
	var nose_y := eye_y - under * 0.3
	var nose_z := -INF
	for r in range(int(eye_row * 0.4), eye_row):
		if front[r] > nose_z + box.size.z * 0.002:
			nose_z = front[r]
			nose_y = box.position.y + r * step
	if nose_z == -INF:
		nose_z = box.end.z
	var nose_row := int((nose_y - box.position.y) / step)
	var chin_y := box.position.y
	for r in range(nose_row, -1, -1):
		if front[r] < nose_z - box.size.z * 0.32:
			chin_y = box.position.y + (r + 1) * step
			break
	if nose_y - chin_y < under * 0.15:
		chin_y = maxf(box.position.y, nose_y - under * 0.6)
	var mouth_y := lerpf(nose_y, chin_y, 0.45)
	var z_at := func(y: float) -> float:
		var r := clampi(int(round((y - box.position.y) / step)), 0, rows)
		return front[r] if front[r] > box.get_center().z else nose_z - box.size.z * 0.06
	var h := box.end.y - chin_y
	return {"cx": cx, "top": box.end.y, "h": h, "w": box.size.x * 0.5, "d": box.size.z * 0.5, "cz": box.get_center().z,
		"eye": Vector3(ex, eye_y, ez if ez > -INF else z_at.call(eye_y)), "nose": Vector3(0, nose_y, nose_z), "mouth": Vector3(0, mouth_y, z_at.call(mouth_y)),
		"chin": Vector3(0, chin_y, z_at.call(chin_y + h * 0.03)), "face": maxf(eye_y - chin_y, h * 0.1)}


# Falls from 1 at the place to 0 at the edge of an egg of these radii around it.
static func _near(p: Vector3, c: Vector3, r: Vector3) -> float:
	var q := ((p - c) / r).length_squared()
	return (1.0 - q) * (1.0 - q) if q < 1.0 else 0.0


# The same, but one all through the middle: what lies there keeps its form.
static func _around(p: Vector3, c: Vector3, r: Vector3) -> float:
	return minf(_near(p, c, r) * 2.0, 1.0)


# Where a slider at 1 takes a point of the head. The left half is the right one mirrored.
static func _move(k: String, from: Vector3, at: Dictionary) -> Vector3:
	var side := 1.0 if from.x >= at["cx"] else -1.0
	var p := Vector3(absf(from.x - at["cx"]), from.y, from.z)
	var h: float = at["h"]
	var w: float = at["w"]
	var d: float = at["d"]
	var f: float = at["face"]
	var eye: Vector3 = at["eye"]
	var nose: Vector3 = at["nose"]
	var mouth: Vector3 = at["mouth"]
	var chin: Vector3 = at["chin"]
	var out := Vector3.ZERO
	match k:
		"skull_w":
			out.x = p.x * 0.3 * smoothstep(chin.y - h * 0.05, chin.y + h * 0.3, p.y)
		"skull_h":
			out.y = maxf(p.y - eye.y, 0.0) * 0.4
		"brow":
			var c := Vector3(eye.x * 0.8, eye.y + f * 0.28, eye.z)
			out.z = d * 0.22 * _near(p, c, Vector3(w * 0.75, f * 0.35, d * 0.7))
		"eye_size":
			out = (p - eye) * 0.55 * _around(p, eye, Vector3(eye.x * 1.05, f * 0.45, d * 0.6))
		"eye_gap":
			out.x = w * 0.16 * _around(p, eye, Vector3(eye.x * 1.05, f * 0.5, d * 0.7))
		"eye_y":
			out.y = f * 0.2 * _around(p, Vector3(eye.x * 0.7, eye.y, eye.z), Vector3(w * 1.1, f * 0.7, d * 0.8))
		"nose_size":
			var c := nose - Vector3(0, -f * 0.05, d * 0.2)
			out = (p - c) * 0.7 * _near(p, nose, Vector3(w * 0.38, f * 0.42, d * 0.5))
		"nose_out":
			out.z = d * 0.35 * _near(p, nose, Vector3(w * 0.32, f * 0.42, d * 0.5))
		"nose_w":
			out.x = p.x * 0.9 * _near(p, nose, Vector3(w * 0.42, f * 0.4, d * 0.5))
		"nose_y":
			out.y = f * 0.18 * _near(p, nose, Vector3(w * 0.42, f * 0.5, d * 0.5))
		"cheeks":
			var c := Vector3(w * 0.62, lerpf(eye.y, mouth.y, 0.8), lerpf(at["cz"], nose.z, 0.6))
			out = Vector3(w * 0.2, 0, d * 0.13) * _near(p, c, Vector3(w * 0.6, f * 0.5, d * 0.85))
		"mouth_w":
			out.x = p.x * 0.6 * _near(p, mouth, Vector3(w * 0.7, f * 0.26, d * 0.7))
		"lips":
			out.z = d * 0.17 * _near(p, mouth, Vector3(w * 0.45, f * 0.24, d * 0.5))
		"jaw":
			var y := lerpf(mouth.y, chin.y, 0.5)
			out.x = p.x * 0.4 * _near(Vector3(0, p.y, 0), Vector3(0, y, 0), Vector3(1, f * 0.75, 1))
		"chin_out":
			out.z = d * 0.3 * _near(p, chin, Vector3(w * 0.6, f * 0.4, d * 0.8))
		"chin_len":
			out.y = -f * 0.35 * _near(p, chin, Vector3(w * 0.8, f * 0.5, d * 1.1))
		"ear_size":
			var c := Vector3(w * 0.82, lerpf(eye.y, nose.y, 0.4), at["cz"])
			out = (p - c) * 0.8 * _near(p, Vector3(w * 1.05, c.y, c.z), Vector3(w * 0.32, f * 0.7, d * 0.6))
		"ear_tip":
			var c := Vector3(w * 1.1, eye.y + f * 0.15, at["cz"])
			out = Vector3(w * 0.25, f * 0.7, -d * 0.1) * _near(p, c, Vector3(w * 0.32, f * 0.5, d * 0.6))
	out.x *= side
	return out


# ---------------------------------------------------------------- the meshes

# What of a mesh is on the head: per surface its arrays, how far each point belongs to the head
# (share), and those points in the model's space at rest with the way back into the mesh's own.
static func _read(mi: MeshInstance3D, model: Node3D, at: Dictionary) -> Dictionary:
	var src: Mesh = mi.get_meta("as_made", mi.mesh)
	var sk := AutoRig.body_skeleton(model)
	var out := {"mesh": src, "surfaces": [], "any": false}
	var mats: Array[Transform3D] = []
	var hit := PackedByteArray()
	var still := Eyes.rest_place(mi, model)
	if mi.skin != null:
		var base := AutoRig._global(sk, model)
		var head := AutoRig.find_role(sk, "head")
		for i in mi.skin.get_bind_count():
			var bn := str(mi.skin.get_bind_name(i))
			var bi := sk.find_bone(bn) if bn != "" else mi.skin.get_bind_bone(i)
			mats.append(base * sk.get_bone_global_rest(bi) * mi.skin.get_bind_pose(i) if bi >= 0 else base)
			var b := bi
			while b >= 0 and b != head:
				b = sk.get_bone_parent(b)
			hit.append(1 if b >= 0 else 0)
	for s in src.get_surface_count():
		var arr: Array = src.surface_get_arrays(s)
		var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var share := PackedFloat32Array()
		share.resize(pos.size())
		var ids := PackedInt32Array()
		var rest := PackedVector3Array()
		var back: Array[Basis] = []
		var per: int = arr[Mesh.ARRAY_BONES].size() / maxi(pos.size(), 1) if mi.skin != null and arr[Mesh.ARRAY_BONES] != null else 0
		for i in pos.size():
			var m := still
			var here := 1.0
			if per > 0:
				m = Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)
				here = 0.0
				for k in per:
					var wt: float = arr[Mesh.ARRAY_WEIGHTS][i * per + k]
					var b: int = arr[Mesh.ARRAY_BONES][i * per + k]
					if wt > 0.0 and b < mats.size():
						var t := mats[b]
						m.basis.x += t.basis.x * wt
						m.basis.y += t.basis.y * wt
						m.basis.z += t.basis.z * wt
						m.origin += t.origin * wt
						here += wt * hit[b]
			elif mi.skin != null:
				here = 0.0
			share[i] = here
			if here > 0.01 and absf(m.basis.determinant()) > 0.0000001:
				ids.append(i)
				rest.append(m * pos[i])
				back.append(m.basis.inverse())
		var idx := PackedInt32Array()
		if arr[Mesh.ARRAY_INDEX] != null:
			idx = arr[Mesh.ARRAY_INDEX]
		else:
			for i in pos.size():
				idx.append(i)
		out["any"] = out["any"] or not ids.is_empty()
		out["surfaces"].append({"arr": arr, "idx": idx, "share": share, "ids": ids, "rest": rest, "back": back, "mat": src.surface_get_material(s),
			"kind": src.surface_get_primitive_type(s), "format": src.surface_get_format(s), "name": src.surface_get_name(s) if src is ArrayMesh else "", "by": {}})
	return out


# How far slider k at 1 moves each of a surface's head points and turns its normal, in the mesh's space.
static func _by(s: Dictionary, k: String, at: Dictionary) -> Array:
	if not s["by"].has(k):
		var ids: PackedInt32Array = s["ids"]
		var rest: PackedVector3Array = s["rest"]
		var nrm = s["arr"][Mesh.ARRAY_NORMAL]
		var d := PackedVector3Array()
		var dn := PackedVector3Array()
		d.resize(ids.size())
		dn.resize(ids.size())
		var e: float = at["h"] * 0.01
		for i in ids.size():
			var p := rest[i]
			var m := _move(k, p, at)
			if m == Vector3.ZERO:
				continue
			var back: Basis = s["back"][i]
			var here: float = s["share"][ids[i]]
			d[i] = back * m * here
			if nrm != null:
				var n := (back.inverse() * (nrm[ids[i]] as Vector3)).normalized()
				var j := Vector3((_move(k, p + Vector3(e, 0, 0), at) - m).dot(n), (_move(k, p + Vector3(0, e, 0), at) - m).dot(n), (_move(k, p + Vector3(0, 0, e), at) - m).dot(n)) / e
				dn[i] = (back * (n - j * here)).normalized() - (nrm[ids[i]] as Vector3).normalized()
		s["by"][k] = [d, dn]
	return s["by"][k]


static func _make(read: Dictionary, at: Dictionary, set: Dictionary, colors: Dictionary, tint: Color, own := []):
	if not read["any"]:
		return null
	var out := ArrayMesh.new()
	out.resource_name = (read["mesh"] as Mesh).resource_name
	for si in read["surfaces"].size():
		var s: Dictionary = read["surfaces"][si]
		var mine = own[si] if si < own.size() else null
		var arr: Array = (s["arr"] as Array).duplicate()
		var ids: PackedInt32Array = s["ids"]
		if not ids.is_empty() and not set.is_empty():
			var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX].duplicate()
			var nrm = arr[Mesh.ARRAY_NORMAL].duplicate() if arr[Mesh.ARRAY_NORMAL] != null else null
			for k in set:
				var by := _by(s, k, at)
				var d: PackedVector3Array = by[0]
				var dn: PackedVector3Array = by[1]
				var v: float = set[k]
				for i in ids.size():
					if d[i] != Vector3.ZERO:
						pos[ids[i]] += d[i] * v
						if nrm != null:
							nrm[ids[i]] += dn[i] * v
			if nrm != null:
				for i in ids:
					nrm[i] = (nrm[i] as Vector3).normalized()
			arr[Mesh.ARRAY_VERTEX] = pos
			arr[Mesh.ARRAY_NORMAL] = nrm
		# The head's triangles by the colour they get; "" = as made.
		var groups := {"": s["idx"]}
		if not colors.is_empty() and s["kind"] == Mesh.PRIMITIVE_TRIANGLES:
			groups = _by_color(s, colors, at["colors"])
		var flags: int = s["format"] & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | (0xFFF << Mesh.ARRAY_FORMAT_CUSTOM_BASE))
		for c in groups:
			var part := arr.duplicate()
			part[Mesh.ARRAY_INDEX] = groups[c]
			out.add_surface_from_arrays(s["kind"], part, [], {}, flags)
			var n := out.get_surface_count() - 1
			out.surface_set_name(n, s["name"])
			var mat: Material = s["mat"]
			if mine != null and not mat is BaseMaterial3D:
				mat = StandardMaterial3D.new()
			if mat is BaseMaterial3D and (c != "" or tint != Color.WHITE or mine != null):
				mat = mat.duplicate()
				if c != "":
					_paint(mat, Color.html(c.get_slice(">", 0)), Color.html(c.get_slice(">", 1)))
				mat.albedo_color *= tint
				if mine != null:
					mat.albedo_color *= mine[0]
					if mine[1] > 0.0:
						mat.grow = true
						mat.grow_amount = mine[1]
			out.surface_set_material(n, mat)
	return out


static func _closest(c: Color, list: Array, best: float) -> String:
	var out := ""
	for k in list:
		var off := _off(Color.html(k), c)
		if off < best:
			best = off
			out = k
	return out


static func _by_color(s: Dictionary, colors: Dictionary, known: Array) -> Dictionary:
	var out := {}
	var idx: PackedInt32Array = s["idx"]
	var pieces := _pieces(s)
	var to := []
	for p in pieces["list"]:
		to.append("")
		if not p[2]:
			continue
		var own := _closest(p[0], known, PLAIN)   # which of the head's colours it is
		var key := _closest(Color.html(own), colors.keys(), SAME) if own != "" else ""
		if key != "":
			to[-1] = (p[0] as Color).to_html(false) + ">" + colors[key]
	for t in idx.size() / 3:
		var c: String = to[pieces["of"][t]] if pieces["of"][t] >= 0 else ""
		if not out.has(c):
			out[c] = PackedInt32Array()
		for k in 3:
			out[c].append(idx[t * 3 + k])
	return out


# The new colour over the texture's own light and dark; over something nearly black, plain.
static func _paint(mat: BaseMaterial3D, was: Color, now: Color) -> void:
	var a := was.srgb_to_linear()
	var b := now.srgb_to_linear()
	if minf(a.r, minf(a.g, a.b)) < 0.03:
		mat.albedo_texture = null
		mat.albedo_color = now
	else:
		mat.albedo_color *= Color(b.r / a.r, b.g / a.g, b.b / a.b).linear_to_srgb()
