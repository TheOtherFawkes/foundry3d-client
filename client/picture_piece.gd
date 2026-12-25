extends RefCounted
# Pictures as scenery: a picture from the Library or the GM's computer as an object of the scene:
# a standing cutout, a piece of wall, floor or ceiling, or a wide strip of trees, hills or
# mountains. For everything else it is an object like any other (scene JSON "props"); only its
# kind says what it looks like:
#   pic:<repeat>,<bend>,<v or ->,<tint rrggbb>|<texture id>
# repeat: the picture so many times side by side; bend: degrees, the ends come forward like a
# piece of a ring; v: turns to whoever looks. At size 1 it is one square high.
# models.gd asks this file for such kinds; dm_pictures.gd is the GM's side.

const Textures := preload("res://textures.gd")
const START := "pic:"
const DEFAULTS := {"n": 1.0, "bend": 0.0, "face": false, "c": "ffffff"}
const SOFT_SHARE := 0.1        # with more half see-through pixels than this it is drawn soft, not cut out

static var tex: Textures       # the scene's textures (scene_view.gd)
static var _re: RegEx
static var _cuts := {}         # texture id -> BaseMaterial3D transparency
static var _full := {}         # texture id -> WeakRef to the picture in its full size


static func is_pic(kind) -> bool:
	if not kind is String or not kind.begins_with(START) or kind.contains(".."):
		return false
	if _re == null:
		_re = RegEx.create_from_string("^pic:[0-9.]{1,9},-?[0-9.]{1,7},[v-],[0-9a-f]{6}\\|(file:)?[^|\"\\\\<>\\x00-\\x1f]{1,300}$")
	return _re.search(kind) != null


static func parse(kind: String) -> Dictionary:
	var p := kind.substr(START.length()).get_slice("|", 0).split(",")
	return {"t": kind.substr(kind.find("|") + 1), "n": maxf(float(p[0]), 0.01), "bend": clampf(float(p[1]), -350.0, 350.0),
			"face": p[2] == "v", "c": p[3]}


static func code(d: Dictionary) -> String:
	return "%s%s,%s,%s,%s|%s" % [START, String.num(maxf(d["n"], 0.01), 2), String.num(clampf(d["bend"], -350.0, 350.0), 1), "v" if d["face"] else "-", d["c"], d["t"]]


static func label(kind: String) -> String:
	return Textures.label(parse(kind)["t"])


# Width divided by height of the picture itself.
static func aspect(id: String) -> float:
	var t := picture(id) if id != "" else null
	return float(t.get_width()) / maxf(t.get_height(), 1.0) if t != null else 1.0


# The picture, finer than textures.gd keeps it (a tree line is very wide); null while it isn't here
# yet: textures.gd fetches it, and scene_view.gd builds the objects anew when it has come.
static func picture(id: String) -> Texture2D:
	var held = _full[id].get_ref() if _full.has(id) else null
	if held != null:
		return held
	var t: Texture2D = tex.get_texture(id) if tex != null else null
	if t == null or maxi(t.get_width(), t.get_height()) < Textures.MAX_SIDE:
		return t
	var path := ""
	if Textures.library().has(id):
		path = Textures.library()[id]["path"]
	elif id.begins_with("file:") and Textures.AssetCache.instance != null:
		path = Textures.AssetCache.instance.local_path("files/%s/%s" % [Textures.FOLDER, id.substr(5)])
	var img: Image = Textures.read_file(path) if path != "" and FileAccess.file_exists(path) else null
	if img == null or img.is_empty():
		return t
	if img.is_compressed():
		img.decompress()
	var most := 4096.0 if img.get_width() > img.get_height() * 3 else 2048.0
	var k := minf(1.0, most / maxi(img.get_width(), img.get_height()))
	if k < 1.0:
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)))
	img.fix_alpha_edges()
	img.generate_mipmaps()
	var out := ImageTexture.create_from_image(img)
	_full[id] = weakref(out)
	return out


# What models.gd keeps of a kind, or {} while the picture isn't here yet.
static func info(kind: String) -> Dictionary:
	var d := parse(kind)
	var t := picture(d["t"])
	if t == null:
		return {}
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = _mesh(aspect(d["t"]) * d["n"], d["n"], 0.0 if d["face"] else deg_to_rad(d["bend"]), not d["face"])
	mi.mesh.surface_set_material(0, _material(d, t))
	if d["face"]:  # (turned by its material: as wide from every side)
		var w: float = mi.mesh.get_aabb().size.x
		mi.custom_aabb = AABB(Vector3(-w / 2.0, 0, -w / 2.0), Vector3(w, 1, w))
	root.add_child(mi)
	var box: AABB = mi.mesh.get_aabb()
	var c := box.get_center()
	return {"scene": root, "fit": 1.0, "offset": -Vector3(c.x, 0.0, c.z), "half": [maxf(box.size.x / 2.0, 0.05), maxf(box.size.z / 2.0, 0.05)],
			"height": 1.0, "foot": []}


# Where a mesh is as this camera sees it: one that turns to the viewer is turned by its material
# only, so whoever asks what the mouse is on has to turn it the same way (Godot's "fixed Y").
static func place(mi: MeshInstance3D, cam: Camera3D) -> Transform3D:
	var xf := mi.global_transform
	if cam == null or mi.mesh == null or mi.mesh.get_surface_count() != 1:
		return xf
	var m := mi.mesh.surface_get_material(0) as BaseMaterial3D
	if m == null or m.billboard_mode != BaseMaterial3D.BILLBOARD_FIXED_Y:
		return xf
	var x := Vector3.UP.cross(cam.global_basis.z)
	if x.length() < 0.0001:
		return xf
	x = x.normalized()
	return Transform3D(Basis(x, Vector3.UP, x.cross(Vector3.UP)) * Basis.from_scale(xf.basis.get_scale()), xf.origin)


static func _material(d: Dictionary, t: Texture2D) -> Material:
	var m := StandardMaterial3D.new()
	m.albedo_texture = t
	m.albedo_color = Color.html(d["c"])
	m.roughness = 1.0
	m.metallic_specular = 0.0
	m.texture_repeat = d["n"] > 1.0
	m.transparency = _cut(d["t"], t)
	m.alpha_scissor_threshold = 0.4
	if d["face"]:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
		m.billboard_keep_scale = true
	return m


# How it is cut out: sharp edges, or see-through in parts (clouds, glass).
static func _cut(id: String, t: Texture2D) -> int:
	if not _cuts.has(id):
		var img := t.get_image()
		var how := BaseMaterial3D.TRANSPARENCY_DISABLED
		if img != null and not img.is_empty() and img.detect_alpha() != Image.ALPHA_NONE:
			var small: Image = img.duplicate()
			small.clear_mipmaps()
			if small.is_compressed():
				small.decompress()
			small.resize(mini(512, img.get_width()), mini(128, img.get_height()), Image.INTERPOLATE_NEAREST)
			var half := 0
			var some := 0
			for y in small.get_height():
				for x in small.get_width():
					var a := small.get_pixel(x, y).a
					some += int(a > 0.05)
					half += int(a > 0.05 and a < 0.9)
			how = BaseMaterial3D.TRANSPARENCY_ALPHA if half > some * SOFT_SHARE else BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_cuts[id] = how
	return _cuts[id]


# w wide, 1 high, standing on y = 0; the picture's front looks to -Z, as with other objects. The
# back shows it too, the right way round. The light falls on it as if it leaned back a little, so that it is as bright
# as the ground before it.
static func _mesh(w: float, n: float, bend: float, both: bool) -> ArrayMesh:
	var steps := maxi(1, ceili(absf(bend) / deg_to_rad(5.0)))
	var pos := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for side in [1.0, -1.0] if both else [1.0]:
		var first := pos.size()
		for i in steps + 1:
			var f := float(i) / steps
			var at := Vector3((0.5 - f) * w, 0, 0)  # seen from -Z, left is +X
			var out := Vector3(0, 0, -1)
			if absf(bend) > 0.001:
				var r := w / bend
				var a := (0.5 - f) * bend
				at = Vector3(sin(a) * r, 0, (cos(a) - 1.0) * r)
				out = Vector3(-sin(a), 0, -cos(a))
			for y in 2:
				pos.append(at + Vector3(0, y, 0))
				nrm.append((out * side + Vector3.UP).normalized())
				uv.append(Vector2((f if side > 0.0 else 1.0 - f) * n, 1.0 - y))
		for i in steps:
			var a := first + i * 2
			idx.append_array([a, a + 1, a + 2, a + 2, a + 1, a + 3] if side > 0.0 else [a, a + 2, a + 1, a + 2, a + 3, a + 1])
	if not both:  # what turns to the viewer is seen from +Z
		for i in pos.size():
			pos[i] = Vector3(-pos[i].x, pos[i].y, -pos[i].z)
			nrm[i] = Vector3(-nrm[i].x, nrm[i].y, -nrm[i].z)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos
	arrays[Mesh.ARRAY_NORMAL] = nrm
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = idx
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out
