extends Node3D
# A character as one flat picture that always faces the viewer, like the figures in
# Doom, in place of a 3D model. The picture is the avatar of its actor in Foundry
# (the rules bot sends its address, "art" in a look), downloaded and kept like other
# files of the server. character_parts.gd builds it like any other model, in the same
# units, facing +Z; avatar.gd tells it to walk, act and fall, as it has no skeleton.

const AssetCache := preload("res://asset_cache.gd")
const Eyes := preload("res://eyes.gd")
const TOP := 1.2 / 0.45       # as tall as the realistic bodies: 1.2 squares, before size and height
const EYES := 0.92            # the eyes, as a part of the height, until someone clicks them
const MAX_SIDE := 1024        # bigger pictures are shrunk when loaded: it saves video memory
const FALL_TIME := 0.45
const ACT_TIME := 0.35
const TILT_FROM := 0.35       # seen from this far above (radians) it begins to lean back ...
const TILT_FULL := 0.9        # ... and from here on it lies square to the view (the GM's bird's eye)
enum { WAITING, READY, FAILED }

static var _pictures := {}    # local file -> {tex, aspect, cut}, or {} = can't be used

var art := ""
var aspect := 0.6             # width / height
var _quad: MeshInstance3D
var _mat: StandardMaterial3D
var _fall := 0.0              # 0 = standing, 1 = lying
var _falls := false
var _step := 0.0
var _moving := 0.0
var _act := ""
var _act_t := 0.0


# ---------------- The picture ----------------

static func _key(path: String) -> String:
	if path.contains("://"):
		return "web/" + path
	var clean := path.uri_decode().get_slice("?", 0).lstrip("/")
	return "" if clean == "" or clean.contains("..") else "files/" + clean


# Whether the picture can be shown now. WAITING: it is being downloaded; characters
# are built again when it is here (asset_cache.gd want_look).
static func state(path: String) -> int:
	var key := _key(path)
	var ac = AssetCache.instance
	if path == "" or key == "" or ac == null:
		return FAILED
	var local: String = ac.local_path(key)
	if local == "":
		return FAILED
	var need: Array = ac.missing([key])
	if not need.is_empty() and ac.base_url != "":
		ac.want_look(need)
		return WAITING
	if not _pictures.has(local):
		if not FileAccess.file_exists(local):
			return FAILED
		_pictures[local] = _load(local)
		if _pictures[local].is_empty():
			push_warning("This picture can't be shown as a flat character: " + path)
	return FAILED if _pictures[local].is_empty() else READY


static func _load(local: String) -> Dictionary:
	var data := FileAccess.get_file_as_bytes(local)
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	# By what is in the file: addresses often have a wrong ending, or none.
	if data.size() < 12:
		return {}
	if data[0] == 0x89 and data[1] == 0x50:
		err = img.load_png_from_buffer(data)
	elif data[0] == 0xFF and data[1] == 0xD8:
		err = img.load_jpg_from_buffer(data)
	elif data.slice(0, 4).get_string_from_ascii() == "RIFF":
		err = img.load_webp_from_buffer(data)
	elif data[0] == 0x42 and data[1] == 0x4D:
		err = img.load_bmp_from_buffer(data)
	elif data.get_string_from_utf8().contains("<svg"):
		err = img.load_svg_from_buffer(data)
		if err == OK and not img.is_empty() and maxi(img.get_width(), img.get_height()) < 512:
			err = img.load_svg_from_buffer(data, 512.0 / maxi(img.get_width(), img.get_height()))
	if err != OK or img.is_empty():
		return {}
	if img.is_compressed() and img.decompress() != OK:
		return {}
	img.convert(Image.FORMAT_RGBA8)
	# Without its empty edges, so that the feet stand on the ground.
	var used := img.get_used_rect()
	if used.size.x < 1 or used.size.y < 1:
		return {}
	if used.size != img.get_size():
		img = img.get_region(used)
	var side := maxi(img.get_width(), img.get_height())
	if side > MAX_SIDE:
		var k := float(MAX_SIDE) / side
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	# What is see-through all over (a ghost) still shows: cut relative to its most solid part.
	var solid := 0.0
	var small: Image = img.duplicate()
	small.resize(mini(48, img.get_width()), mini(48, img.get_height()), Image.INTERPOLATE_BILINEAR)
	for y in small.get_height():
		for x in small.get_width():
			solid = maxf(solid, small.get_pixel(x, y).a)
	img.fix_alpha_edges()
	img.generate_mipmaps()
	return {"tex": ImageTexture.create_from_image(img), "aspect": float(img.get_width()) / img.get_height(), "cut": clampf(solid * 0.4, 0.02, 0.4)}


# path "": an empty figure, until its picture is known.
static func build(path: String) -> Node3D:
	var f = new()
	f.art = path
	f.set_meta("top", TOP)
	var pic: Dictionary = {}
	if path != "":
		pic = _pictures.get(AssetCache.instance.local_path(_key(path)), {})
	if pic.is_empty():
		return f
	f.aspect = pic["aspect"]
	f.set_meta("eye_key", "flat:" + path)
	Eyes.found("flat:" + path, {"y": TOP * EYES, "at": Vector3(0, TOP * EYES, 0), "how": "head", "head_y": 0.0, "top": TOP})
	f._mat = StandardMaterial3D.new()
	f._mat.albedo_texture = pic["tex"]
	f._mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	f._mat.alpha_scissor_threshold = pic["cut"]
	f._mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	f._mat.roughness = 1.0
	f._mat.metallic_specular = 0.0
	f._mat.texture_repeat = false
	var w: float = TOP * f.aspect / 2.0
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-w, 0, 0), Vector3(-w, TOP, 0), Vector3(w, TOP, 0), Vector3(w, 0, 0)])
	arr[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1)])
	# Half upwards, so that the light on it hardly changes with where it is seen from.
	var n := Vector3(0, 1, 1).normalized()
	arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([n, n, n, n])
	arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	mesh.surface_set_material(0, f._mat)
	f._quad = MeshInstance3D.new()
	f._quad.name = "Picture"
	f._quad.mesh = mesh
	f._quad.extra_cull_margin = TOP * maxf(1.0, f.aspect)  # it turns and falls out of its own box
	f._quad.set_instance_shader_parameter("holds_light", 1.0)  # lights reach it from every side (scene_fx.gd)
	f.add_child(f._quad)
	return f


# ---------------- What avatar.gd tells it ----------------

func walk(speed: float, delta: float) -> void:
	_moving = move_toward(_moving, clampf(speed / 2.0, 0.0, 1.0) if speed > 0.3 else 0.0, delta * 5.0)
	_step = fmod(_step + delta * (5.0 + 2.5 * minf(speed, 6.0)), TAU) if _moving > 0.0 else 0.0


func act(anim_name: String) -> void:
	_act = anim_name
	_act_t = ACT_TIME


func acting() -> bool:
	return _act_t > 0.0


func fall(on: bool, instant: bool) -> void:
	_falls = on
	_act_t = 0.0
	if instant:
		_fall = 1.0 if on else 0.0


# ---------------- Every frame ----------------

func _process(delta: float) -> void:
	if _quad == null or not is_visible_in_tree():
		return
	_fall = move_toward(_fall, 1.0 if _falls else 0.0, delta / FALL_TIME)
	_act_t = maxf(_act_t - delta, 0.0)
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_face(cam)


func _face(cam: Camera3D) -> void:
	var size := global_basis.get_scale()
	var tall := TOP * size.y
	var lying := _fall * _fall  # falls faster and faster
	var to := cam.global_position - global_position
	var flat := Vector2(to.x, to.z).length()
	var view := cam.global_basis.get_euler()
	# Square to the view, as in Doom. From the side it stands upright; from above it leans
	# back, else the GM would only see its upper edge.
	var above := smoothstep(TILT_FROM, TILT_FULL, atan2(to.y - tall * lerpf(1.0, 0.3, lying), maxf(flat, 0.001)))
	var q := Quaternion.from_euler(Vector3(minf(view.x, 0.0) * above, view.y, 0))
	if lying > 0.0:
		# A body on the ground stays put when the view above it turns.
		q = q.slerp(Quaternion.from_euler(Vector3(-PI / 2.0, global_basis.get_euler().y + PI, 0)), above * lying)
	var roll := lying * PI / 2.0
	var at := global_position
	var red := 0.0
	if _fall == 0.0:
		roll += sin(_step) * 0.04 * _moving
		at.y += absf(sin(_step)) * 0.04 * tall * _moving
		if _act_t > 0.0:
			var k := sin((1.0 - _act_t / ACT_TIME) * PI)
			var ahead := global_basis.z.normalized()
			match _act:
				"Hit_A":
					red = k
					at -= ahead * 0.12 * k
					roll += 0.1 * k
				"Block":
					at -= ahead * 0.1 * k
				"1H_Ranged_Shoot":
					at -= ahead * 0.06 * k
				_:
					at += ahead * 0.3 * k
	_mat.albedo_color = Color.WHITE.lerp(Color(1.0, 0.35, 0.3), red * 0.6)
	var b := Basis(q)
	var t := Transform3D(b * Basis(Vector3(0, 0, 1), roll) * Basis.from_scale(Vector3(size.x, size.y, 1.0)), at + b * Vector3(tall / 2.0 * lying, 0, 0))
	if roll != 0.0 or above > 0.0:
		# No corner of it below the ground.
		var low := INF
		for x in [-0.5, 0.5]:
			for y in [0.0, 1.0]:
				low = minf(low, (t * Vector3(x * TOP * aspect, y * TOP, 0)).y)
		t.origin.y += maxf(at.y + 0.03 * lying - low, 0.0)
	_quad.global_transform = t


# Its middle line from the feet to the head as it stands or lies now, and half its
# width (picker.gd).
func line() -> Array:
	if _quad == null:
		return [global_position, global_position + Vector3(0, TOP * global_basis.get_scale().y, 0), 0.25]
	var t := _quad.global_transform
	return [t * Vector3(0, TOP * 0.05, 0), t * Vector3(0, TOP * 0.95, 0), TOP * aspect / 2.0 * global_basis.get_scale().x]
