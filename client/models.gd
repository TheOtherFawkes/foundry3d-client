extends RefCounted
# Clutter models from the asset libraries (tools/import_assets.py): the list for
# the Clutter panel, reading .gltf / .glb / .obj / .fbx files from disk while the
# game runs (the editor doesn't import the libraries: .gdignore), and a default
# size from words in the model's name.
#
# A placed model's kind in a scene is "asset:<library>/<path>": library
# "bundled" (client/assets) or "external" (client/assets-external), path as in
# that library's index.json. A model stands centred on its spot with its bottom
# on the floor. Animated models stand still for now.

const Textures := preload("res://textures.gd")
const Pic := preload("res://picture_piece.gd")
const AutoRig := preload("res://auto_rig.gd")
const PREFIX := "asset:"
const LIBS := {"bundled": "assets", "external": "assets-external"}
const TOLERANCE := 1.5          # a model within this factor of its word's size keeps its own size
const SQUARE := 1.5             # metres one grid square stands for (a character takes one, a kit wall is two high)
const UNIT := 1.0 / SQUARE      # squares per metre: every library model is shown at this scale

# Wall kits (wall styles in scene_view.gd): pieces of a modular set 2 m wide and
# 3.12 m high, outside face at z = 0 facing +z, the wall's middle 0.1 m behind it.
const KIT_DIR := "asset:bundled/clutter/medieval-village-megakit/"
const KIT_W_M := 2.0            # metres: one wall piece
const KIT_W := KIT_W_M / SQUARE # squares
const KIT_H := 3.12 / SQUARE    # squares: one row of wall
const KIT_OPENING := 1.3        # metres: the door piece's opening (stretched to the door gap)
const KIT_CORE := 0.1           # metres from a piece's outside face to the wall's middle
const KIT_LEAF_W := 1.12        # metres: the door leaf's width, from x = -0.05
const KIT_LEAF_X := 0.05
const KIT_SLATS := "Wall_Plaster_WoodGrid"
const KIT_BASE_H := 0.88        # metres: the top of the base strip (plaster walls, outside)
const KIT_DOOR_TOP := 2.3       # metres: the top of a door piece's opening
# A kit wall's style is "kit:" + one value per option below, in this order,
# joined with "." (the first value is the default). Options that don't apply to
# the wall face are ignored: base and lumber for brick faces, top beam for plaster.
const KIT_OPTIONS := [
	["face", "Wall face", ["plaster", "uneven", "brick", "redbrick"]],
	["base", "Base", ["stone", "brick", "uneven", "plaster"]],
	["lumber", "Support lumber", ["posts", "cross", "braces", "none"]],
	["beam", "Beams", ["on"]],  # always: the top and sill beams are part of the wall (not offered)
	["door", "Door shape", ["flat", "round", "inset"]],
	["frame", "Door frame", ["wood", "stone", "none"]],
	["leaf", "Door", ["1", "2", "4", "8"]],
	["window", "Window", ["wideflat", "wideround", "thinround", "slats"]],
	["shutters", "Shutters", ["none", "open", "closed", "mixed"]],
	["corner", "Corners", ["post", "widepost", "stone", "widestone", "none"]],
	["joint", "Strip between rows", ["on", "off"]],
]
const KIT_LABELS := {"plaster": "Plaster", "uneven": "Uneven brick", "brick": "Brick", "redbrick": "Red brick",
	"stone": "Stone", "none": "None", "on": "On", "off": "Off",
	"posts": "Posts between segments", "cross": "Posts and St Andrew's crosses", "braces": "Posts and alternating braces",
	"flat": "Flat", "round": "Round", "inset": "Round, set in", "wood": "Wood",
	"1": "Style 1 (glass window)", "2": "Style 2", "4": "Style 4", "8": "Style 8",
	"wideflat": "Wide, flat top", "wideround": "Wide, round top", "thinround": "Narrow, round top",
	"slats": "Wooden slats (whole piece)",
	"open": "Open", "closed": "Closed", "mixed": "Mixed (each window)",
	"post": "Wood post", "widepost": "Wide wood post", "widestone": "Wide stone"}
# Timber cut out of kit pieces (Models.lumber): the upright in the middle of
# Wall_Plaster_Straight, the diagonals of Wall_Plaster_Straight_L / _R, and the
# low horizontal (sill) beam of Wall_Plaster_Straight_Base, which brick faces lack.
const LUMBER_SOURCES := {"post": "Wall_Plaster_Straight", "diag_l": "Wall_Plaster_Straight_L",
	"diag_r": "Wall_Plaster_Straight_R", "sill": "Wall_Plaster_Straight_Base"}
# The wall styles of the first kit version, as option sets.
const OLD_KITS := {
	"kit_plaster": "kit:plaster.brick.frame.on.flat.wood.1.wideflat.none.post.on",
	"kit_plaster_arch": "kit:plaster.brick.frame.on.round.wood.1.wideround.none.post.on",
	"kit_brick": "kit:uneven.brick.frame.on.flat.stone.1.wideflat.none.post.on",
	"kit_brick_arch": "kit:uneven.brick.frame.on.round.stone.1.wideround.none.post.on",
}
# Pieces that carry each material a kit may swap in.
const KIT_MATERIAL_SOURCES := {"MI_Brick": "Floor_Brick", "MI_RedBrick": "Floor_RedBrick", "MI_UnevenBrick": "Floor_UnevenBrick",
	"MI_Plaster": "Wall_Plaster_Straight", "MI_RockTrim": "Corner_Exterior_Brick"}

# Rough real sizes (longest side, metres) by words in a model's name. A word
# counts when a part of the name ends with it ("CookingPot" -> pot), the longest
# such word per part; when several are found their sizes are averaged.
const SIZE_WORDS := {
	# Weapons and gear
	"sword": 1.0, "claymore": 1.5, "dagger": 0.35, "knife": 0.25, "axe": 0.8, "hammer": 0.8,
	"spear": 2.2, "scythe": 1.6, "bow": 1.4, "arrow": 0.75, "dart": 0.2, "staff": 1.7, "shield": 0.8,
	"helmet": 0.35, "armor": 0.7, "glove": 0.25,
	# Small things
	"coin": 0.05, "pile": 0.2, "gems": 0.15, "crystal": 0.3, "mineral": 0.3, "ingots": 0.3, "ring": 0.03,
	"necklace": 0.3, "crown": 0.25, "key": 0.1, "padlock": 0.1, "potion": 0.2, "bottle": 0.3,
	"smallbottle": 0.12, "chalice": 0.2, "mug": 0.15, "jar": 0.25, "plate": 0.25, "book": 0.28,
	"scroll": 0.3, "parchment": 0.3, "paper": 0.3, "pouch": 0.2, "bag": 0.6, "backpack": 0.6,
	"skull": 0.22, "bone": 0.3,
	# Containers and cookware
	"chest": 0.9, "barrel": 0.9, "crate": 0.8, "pot": 0.4, "pan": 0.4,
	# Food
	"apple": 0.08, "avocado": 0.12, "bacon": 0.25, "banana": 0.2, "bread": 0.3, "slice": 0.12,
	"broccoli": 0.15, "burger": 0.12, "burgerlarge": 0.15, "patty": 0.11, "cheese": 0.1, "carrot": 0.2,
	"leg": 0.15, "chocolatebar": 0.15, "chopsticks": 0.25, "coconut": 0.15, "corndog": 0.2,
	"croissant": 0.15, "cupcake": 0.08, "donut": 0.1, "egg": 0.06, "eggplant": 0.2, "fish": 0.4,
	"fork": 0.2, "fries": 0.15, "hotdog": 0.2, "icecream": 0.15, "cone": 0.15, "lettuce": 0.2,
	"mustard": 0.2, "orange": 0.08, "pancake": 0.15, "pancakes": 0.15, "butter": 0.12, "pepper": 0.1,
	"pizza": 0.35, "popsicle": 0.12, "pumpkin": 0.4, "sashimi": 0.08, "sausage": 0.15, "soda": 0.15,
	"sauce": 0.1, "spoon": 0.18, "steak": 0.25, "sushi": 0.06, "tentacle": 0.2, "tomato": 0.08,
	"turnip": 0.15, "waffle": 0.18,
	# Animals
	"cow": 2.2, "horse": 2.4, "llama": 2.0, "pig": 1.3, "pug": 0.4, "sheep": 1.3, "zebra": 2.4,
	"frog": 0.15, "rat": 0.3, "snake": 1.5, "spider": 0.3, "wasp": 0.1,
	# Plants
	"tree": 7.0, "pine": 8.0, "birch": 9.0, "willow": 7.0, "fern": 1.0, "grass": 0.6, "flower": 0.4,
	"mushroom": 0.15,
}

static var _list = null         # [{kind, name, source, external}] for the Clutter panel
static var _cache := {}         # kind -> {scene, fit, offset, half}, or {} when it can't be read
static var _re: RegEx
static var _words: RegEx
static var _raws := {}          # kind -> the model as it is (kit pieces), or null when it can't be read
static var _kit_ok := {}        # style -> every piece of that kit is here
static var _specs := {}         # style -> the pieces and materials it uses (kit_spec)
static var _kit_mats := {}      # material name -> Material from the kit, or null
static var _hidden: StandardMaterial3D
static var _splits := {}        # piece -> a copy whose plaster is split into its inside and the rest (_split), or null
static var _lumber := {}        # "post" / "diag_l" / "diag_r" -> the timber part as its own node, or null
# Model textures: each image file is loaded once and shared by every model that
# uses it (a kit's 2048 x 2048 trim sheet was loaded once per piece before). The
# longest side follows Graphics quality (main.gd sets it: 512 / 1024 / 2048).
# Held weakly: a texture is freed as soon as no model uses it any more.
static var texture_side := 1024
static var _shared := {}        # "image file@side" -> WeakRef to the shared texture


# A model somebody imported as it is (custom_models.gd keeps the file): "model:<id>".
static func is_import(kind) -> bool:
	return kind is String and kind.length() == 22 and kind.begins_with("model:") and kind.substr(6).is_valid_hex_number()


# Is it a part of a house's roof (kit roofs and gables, chimneys)? Goes with "Show roofs".
static func is_roof(kind: String) -> bool:
	return kind.begins_with(KIT_DIR) and (kind.substr(KIT_DIR.length()).begins_with("Roof_") or kind.substr(KIT_DIR.length()).begins_with("Prop_Chimney"))


# True for a well-formed model kind ("asset:<library>/<path>").
static func is_kind(kind) -> bool:
	if Pic.is_pic(kind):
		return true  # a picture as scenery
	if not kind is String or not kind.begins_with(PREFIX) or kind.contains(".."):
		return false
	if _re == null:
		_re = RegEx.create_from_string("^asset:(bundled|external)/[A-Za-z0-9_./-]{1,200}\\.(?i:gltf|glb|obj|fbx)$")
	return _re.search(kind) != null


# The model's file on this computer, or "" (bad kind, or no such library here).
static func file_path(kind: String) -> String:
	if is_import(kind):
		return "user://models/" + kind.substr(6) + ".glb"
	if not is_kind(kind) or Pic.is_pic(kind):
		return ""
	var rest := kind.substr(PREFIX.length())
	var lib := rest.get_slice("/", 0)
	var i := Textures.LIBRARIES.find(LIBS[lib])
	var roots := Textures.library_roots()
	if i < 0 or i >= roots.size():
		return ""
	return (roots[i] as String).path_join(rest.substr(lib.length() + 1))


# The asset cache key ("<library folder>/<path>", asset_cache.gd) of a model kind, or "".
static func kind_key(kind: String) -> String:
	if not is_kind(kind) or Pic.is_pic(kind):
		return ""
	var rest := kind.substr(PREFIX.length())
	var lib := rest.get_slice("/", 0)
	return str(LIBS[lib]) + "/" + rest.substr(lib.length() + 1)


# Every kit piece any kit style can use (model kinds), for downloading them.
static func kit_kinds() -> Array:
	var names := {"Wall_BottomCover": true}
	for n in LUMBER_SOURCES.values() + KIT_MATERIAL_SOURCES.values():
		names[n] = true
	var opts := {}
	for o in KIT_OPTIONS:
		opts[o[0]] = o[2]
	for face in opts["face"]:
		for door in opts["door"]:
			for frame in opts["frame"]:
				for window in opts["window"]:
					for i in maxi(opts["leaf"].size(), opts["corner"].size()):
						var v := {"face": face, "door": door, "frame": frame, "window": window,
							"leaf": opts["leaf"][i % opts["leaf"].size()], "corner": opts["corner"][i % opts["corner"].size()]}
						var s := kit_spec(kit_code(v))
						for key in ["wall", "door", "frame", "leaf", "window", "win", "shut_open", "shut_closed", "corner"]:
							if str(s.get(key, "")) != "":
								names[str(s[key])] = true
	var out := []
	for n in names:
		out.append(KIT_DIR + str(n) + ".gltf")
	return out


# The kit pieces these wall styles use (model kinds).
static func kit_kinds_of(styles: Array) -> Array:
	var names := {"Wall_BottomCover": true}
	for n in LUMBER_SOURCES.values() + KIT_MATERIAL_SOURCES.values():
		names[n] = true
	for style in styles:
		var s := kit_spec(style)
		for key in ["wall", "door", "frame", "leaf", "window", "win", "shut_open", "shut_closed", "corner"]:
			if str(s.get(key, "")) != "":
				names[str(s[key])] = true
	return names.keys().map(func(n): return KIT_DIR + str(n) + ".gltf")


static var _bare := {}           # model file -> pictures of it that weren't here when it was read


# Forgets models that couldn't be read (they may have been downloaded since), or whose pictures came later.
static func forget_missing() -> void:
	_shared_lock.lock()
	var late := _bare.keys().filter(func(p): return _bare[p].any(func(f): return FileAccess.file_exists(f)))
	for p in late:
		_bare.erase(p)
	_shared_lock.unlock()
	for k in _cache.keys():
		if (_cache[k] as Dictionary).is_empty():
			_cache.erase(k)
		elif not late.is_empty() and late.has(file_path(k)):
			if _cache[k]["scene"] is Node:
				(_cache[k]["scene"] as Node).free()
			_cache.erase(k)
	for k in _raws.keys():
		if _raws[k] == null:
			_raws.erase(k)
	for k in _kit_ok.keys():
		if not _kit_ok[k]:
			_kit_ok.erase(k)
	for k in _kit_mats.keys():
		if _kit_mats[k] == null:
			_kit_mats.erase(k)
	for k in _lumber.keys():
		if _lumber[k] == null:
			_lumber.erase(k)
	for k in _splits.keys():
		if _splits[k] == null:
			_splits.erase(k)
	_list = null


# A scene was loaded (scene_view.gd): cached models of kinds it doesn't use are
# freed, and the kit pieces too when it has no kit walls. Their shared textures
# go with them (held weakly), so VRAM drops when a big map is followed by a small one.
static func release_unused(keep: Dictionary, kits_used: bool) -> void:
	for k in _cache.keys():
		if keep.has(k):
			continue
		var info: Dictionary = _cache[k]
		if not info.is_empty() and info["scene"] is Node:
			(info["scene"] as Node).free()
		_cache.erase(k)
	if kits_used:
		return
	for k in _raws:
		if _raws[k] is Node:
			(_raws[k] as Node).free()
	_raws.clear()
	for k in _lumber:
		if _lumber[k] is Node:
			(_lumber[k] as Node).free()
	_lumber.clear()
	for k in _splits:
		if _splits[k] is Node:
			(_splits[k] as Node).free()
	_splits.clear()
	_kit_mats.clear()
	_kit_ok.clear()


# scene_warm.gd reads models in the background: what they share is made first, and
# _shared is only touched under its lock.
static var _shared_lock := Mutex.new()


static func ready_for_threads() -> void:
	is_kind("")
	target_size("")


# The texture of an image file if some model has it already, else null.
static func held_texture(path: String) -> Texture2D:
	_shared_lock.lock()
	var ref = _shared.get("%s@%d" % [path, texture_side])
	var held = ref.get_ref() if ref != null else null
	_shared_lock.unlock()
	return held


static func keep_texture(path: String, img: Image) -> Texture2D:
	var held := held_texture(path)
	if held != null:
		return held
	var tex := ImageTexture.create_from_image(img)
	tex.set_meta("solid", img.get_meta("solid"))
	_shared_lock.lock()
	_shared["%s@%d" % [path, texture_side]] = weakref(tex)
	_shared_lock.unlock()
	return tex


# The one texture of an image file at the current size, with mipmaps; null if it can't be read.
static func shared_texture(path: String) -> Texture2D:
	var held := held_texture(path)
	if held != null:
		return held
	var img := read_picture(path)
	return keep_texture(path, img) if img != null else null


# An image file at the current size, with mipmaps, or null. Its meta "solid": nothing see-through in it.
static func read_picture(path: String) -> Image:
	var img := Textures.read_file(path)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	var side := maxi(img.get_width(), img.get_height())
	if side > texture_side:
		var k := float(texture_side) / side
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	img.set_meta("solid", img.detect_alpha() == Image.ALPHA_NONE)
	if not img.has_mipmaps():
		img.generate_mipmaps()
	return img


# Every texture of a loaded file's materials (images inside the file too) made at
# most the current size, with mipmaps. Shared textures (shared_texture) already are.
static func limit_textures(state: GLTFState) -> void:
	var done := {}  # texture -> its limited copy (one image can fill several slots)
	_shared_lock.lock()
	for wr in _shared.values():
		var s = wr.get_ref()
		if s != null:
			done[s] = s
	_shared_lock.unlock()
	for m in state.get_materials():
		if not m is BaseMaterial3D:
			continue
		for slot in BaseMaterial3D.TEXTURE_MAX:
			var t: Texture2D = (m as BaseMaterial3D).get_texture(slot)
			if t == null:
				continue
			if not done.has(t):
				done[t] = t
				var img := t.get_image()
				if img != null and not img.is_empty():
					if img.is_compressed():
						img.decompress()
					var side := maxi(img.get_width(), img.get_height())
					if side > texture_side or not img.has_mipmaps():
						if side > texture_side:
							var k := float(texture_side) / side
							img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
						if not img.has_mipmaps():
							img.generate_mipmaps()
						done[t] = ImageTexture.create_from_image(img)
			(m as BaseMaterial3D).set_texture(slot, done[t])


# Every clutter model in the libraries' index.json files (not hidden ones, not
# character pieces: a file name a character model of the same pack also has),
# sorted by pack, then name. Read once.
static func list() -> Array:
	if _list != null:
		return _list
	_list = []
	var roots := Textures.library_roots()
	for lib in LIBS:
		var i := Textures.LIBRARIES.find(LIBS[lib])
		if i < 0 or i >= roots.size():
			continue
		var path: String = (roots[i] as String).path_join("index.json")
		if not FileAccess.file_exists(path):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not data is Dictionary or not data.get("entries") is Array:
			continue
		var char_files := {}
		for e in data["entries"]:
			if e is Dictionary and e.get("kind") == "model" and e.get("usage") == "characters":
				char_files[str(e.get("source", "")) + "|" + str(e.get("path", "")).get_file().to_lower()] = true
		for e in data["entries"]:
			if not e is Dictionary or e.get("kind") != "model" or e.get("usage") != "clutter" or e.get("hidden") == true:
				continue
			var rel := str(e.get("path", ""))
			var src := str(e.get("source", ""))
			var kind: String = PREFIX + lib + "/" + rel
			if not is_kind(kind) or char_files.has(src + "|" + rel.get_file().to_lower()):
				continue
			_list.append({"kind": kind, "name": rel.get_file().get_basename(), "source": src, "external": lib == "external", "figure": false})
		# Models with a skeleton that the character editor can't use (animals,
		# monsters, a chest with a lid): placed as objects, standing still.
		var chars = load("res://modular_chars.gd")  # (preloading it here would be a loop: it preloads this file)
		chars.scan()
		for e in data["entries"]:
			if not e is Dictionary or e.get("kind") != "model" or e.get("usage") != "characters" or e.get("hidden") == true:
				continue
			var rel := str(e.get("path", ""))
			var src := str(e.get("source", ""))
			var kind: String = PREFIX + lib + "/" + rel
			if is_kind(kind) and not chars.people.has(src):
				_list.append({"kind": kind, "name": rel.get_file().get_basename(), "source": src, "external": lib == "external", "figure": true})
	_list.sort_custom(func(a, b): return (str(a["source"]) + "|" + str(a["name"]).to_lower()) < (str(b["source"]) + "|" + str(b["name"]).to_lower()))
	return _list


# Which reading of its file a model's copies come from now (0: none). It changes when the model was read again.
static func reading(kind: String) -> int:
	var root = (_cache.get(kind, {}) as Dictionary).get("scene")
	return root.get_instance_id() if root is Object else 0


# A new copy of the model, centred on its origin with its bottom at y = 0 and
# sized; a plain box when the file isn't here or can't be read.
static func instance(kind: String) -> Node3D:
	var root := Node3D.new()
	var info := _load(kind)
	if info.is_empty() and Pic.is_pic(kind):
		return root  # still on its way
	if info.is_empty():
		# Missing file (not downloaded, or not on the server): a plain purple box.
		var box := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.6, 0.6, 0.6)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.55, 0.3, 0.75)
		mesh.material = mat
		box.mesh = mesh
		box.position.y = 0.3
		root.add_child(box)
		return root
	var n := (info["scene"] as Node3D).duplicate() as Node3D
	n.scale = Vector3.ONE * float(info["fit"])
	n.position = info["offset"]
	root.add_child(n)
	return root


# [half width, half depth] of the model on the ground at size 1.
static func footprint(kind: String) -> Array:
	var info := _load(kind)
	return info["half"] if not info.is_empty() else [0.3, 0.3]


# What stops walking at size 1: [half width, half depth] of the model, or for something
# tall on a narrow foot (a tree) only that foot, [.., .., its middle's x, z]: one walks
# under the crown. Something as low as a body or with a foot nearly as wide stays whole.
static func foot(kind: String) -> Array:
	var info := _load(kind)
	if info.is_empty():
		return [0.3, 0.3]
	if not info.has("foot"):
		info["foot"] = find_foot(kind, info["scene"])
	return info["foot"] if not info["foot"].is_empty() else info["half"]


const FOOT_FROM := 1.3      # squares: only what is higher than this has a foot of its own
const FOOT_SHARE := 0.2     # and only if that covers less than this much of the ground the model does
const FOOT_BANDS := [[0.0, 0.15], [0.15, 0.3]]  # heights looked at: the narrower one counts, without a tree's roots or lowest twigs


# The foot of a model that was read, or []. Kept on it, so that it can be found in the background.
static func find_foot(kind: String, root: Node3D) -> Array:
	if root.has_meta("foot"):
		return root.get_meta("foot")
	var out := []
	var box := _bounds(root)
	var fit := _fit(kind, box)
	if box.size.y * fit > FOOT_FROM:
		var c := box.get_center()
		var to := Transform3D(Basis.from_scale(Vector3.ONE * fit), -Vector3(c.x, box.position.y, c.z) * fit)
		var tris := PackedVector3Array()
		for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh != null:
				tris.append_array(to * _local_xf(mi, root) * mi.mesh.get_faces())
		var least := box.size.x * box.size.z * fit * fit * FOOT_SHARE
		for band in FOOT_BANDS:
			var r := _slice(tris, band[0], band[1])
			if r.has_area() and r.get_area() < least:
				least = r.get_area()
				out = [maxf(r.size.x / 2.0, 0.05), maxf(r.size.y / 2.0, 0.05), r.get_center().x, r.get_center().y]
	root.set_meta("foot", out)
	return out


# The ground covered by the triangles' parts between two heights.
static func _slice(tris: PackedVector3Array, low: float, high: float) -> Rect2:
	var lo := Vector2.INF
	var hi := -Vector2.INF
	for i in range(0, tris.size() - 2, 3):
		if tris[i].y > high and tris[i + 1].y > high and tris[i + 2].y > high:
			continue
		for e in 3:
			var a := tris[i + e]
			var b := tris[i + (e + 1) % 3]
			if minf(a.y, b.y) > high or maxf(a.y, b.y) < low:
				continue
			var d := b.y - a.y
			for y in [clampf(a.y, low, high), clampf(b.y, low, high)]:
				var q := a.lerp(b, (y - a.y) / d) if absf(d) > 0.0001 else a
				lo = lo.min(Vector2(q.x, q.z))
				hi = hi.max(Vector2(q.x, q.z))
	return Rect2(lo, hi - lo) if lo.x <= hi.x else Rect2()


# The model's height at size 1 (squares), or 0 when it can't be read.
static func height(kind: String) -> float:
	var info := _load(kind)
	return float(info.get("height", 0.0))


# True for a wall style drawn with kit pieces.
static func is_kit(style: String) -> bool:
	return not kit_values(style).is_empty()


# A kit style's option values (key -> value), or {} when it isn't a kit style.
static func kit_values(style: String) -> Dictionary:
	var code: String = OLD_KITS.get(style, style)
	if not code.begins_with("kit:") or code.length() > 90:
		return {}
	var parts := code.substr(4).split(".")
	var out := {}
	for i in KIT_OPTIONS.size():
		var opt: Array = KIT_OPTIONS[i]
		var v: String = parts[i] if i < parts.size() else ""
		out[opt[0]] = v if (opt[2] as Array).has(v) else opt[2][0]
	return out


static func kit_code(values: Dictionary) -> String:
	var parts := PackedStringArray()
	for opt in KIT_OPTIONS:
		parts.append(str(values.get(opt[0], opt[2][0])))
	return "kit:" + ".".join(parts)


# The pieces a kit style uses: wall, door (wall piece), frame ("" = none), leaf,
# window (wall piece), win (the window), shut_open / shut_closed, corner ("" = none),
# swap (material name -> material shown instead), hide (materials not shown on
# wall pieces), joint (strip between rows), shutters (option value).
static func kit_spec(style: String) -> Dictionary:
	if _specs.has(style):
		return _specs[style]
	var v := kit_values(style)
	if v.is_empty():
		return {}
	var plaster: bool = v["face"] == "plaster"
	var fam := "Wall_Plaster_" if plaster else "Wall_UnevenBrick_"
	var s := {"swap": {}, "hide": [], "joint": v["joint"] == "on", "shutters": v["shutters"], "lumber": v["lumber"],
			"sill": not plaster}  # brick pieces have only the top beam: lay the sill beam over them
	if plaster:
		var base: String = {"plaster": "MI_Plaster", "brick": "MI_Brick", "stone": "MI_RockTrim", "uneven": "MI_UnevenBrick"}[v["base"]]
		s["swap"] = {"MI_Brick": base, "MI_RockTrim": base}
		s["wall"] = "Wall_Plaster_Straight_Base"  # beams only; the lumber is laid over it
	else:
		var brick: String = {"uneven": "MI_UnevenBrick", "brick": "MI_Brick", "redbrick": "MI_RedBrick"}[v["face"]]
		s["swap"] = {"MI_UnevenBrick": brick, "MI_Brick": brick}  # MI_Brick: the foot of the slats
		s["wall"] = "Wall_UnevenBrick_Straight"
	# Rows above the first: a plaster wall shows its base strip (MI_Brick, the
	# bottom of the outside face) only on the bottom row, so upper rows hide it.
	s["upper_swap"] = {} if plaster else s["swap"]
	s["upper_hide"] = ((s["hide"] as Array) + ["MI_Brick", "MI_RockTrim"]) if plaster else s["hide"]
	var shape := "Flat" if v["door"] == "flat" else "Round"
	s["door"] = fam + ("Door_Flat" if v["door"] == "flat" else ("Door_RoundInset" if v["door"] == "inset" and plaster else "Door_Round"))
	s["frame"] = "" if v["frame"] == "none" else "DoorFrame_%s_%s" % [shape, "WoodDark" if v["frame"] == "wood" else "Brick"]
	s["leaf"] = "Door_%s_%s" % [v["leaf"], shape]
	if v["window"] == "slats":
		s["window"] = KIT_SLATS  # the slats are the whole piece: no window or shutters
		s["win"] = ""
		s["shut_open"] = ""
		s["shut_closed"] = ""
	else:
		var w: Array = {"wideflat": ["Window_Wide_Flat", "Window_Wide_Flat1", "Wide_Flat"],
				"wideround": ["Window_Wide_Round", "Window_Wide_Round1", "Wide_Round"],
				"thinround": ["Window_Thin_Round", "Window_Thin_Round1", "Thin_Round"]}[v["window"]]
		s["window"] = fam + w[0]
		s["win"] = w[1]
		s["shut_open"] = "WindowShutters_%s_Open" % w[2]
		s["shut_closed"] = "WindowShutters_%s_Closed" % w[2]
	s["corner"] = {"post": "Corner_Exterior_Wood", "widepost": "Corner_ExteriorWide_Wood",
			"stone": "Corner_Exterior_Brick", "widestone": "Corner_ExteriorWide_Brick", "none": ""}[v["corner"]]
	_specs[style] = s
	return s


# True when every piece that kit style uses can be read here.
static func kit_ready(style: String) -> bool:
	if not _kit_ok.has(style):
		var s := kit_spec(style)
		var ok := not s.is_empty()
		for key in ["wall", "door", "frame", "leaf", "window", "win", "shut_open", "shut_closed", "corner"]:
			if ok and str(s.get(key, "")) != "" and _raw(KIT_DIR + str(s[key]) + ".gltf") == null:
				ok = false
		if ok and s["joint"] and _raw(KIT_DIR + "Wall_BottomCover.gltf") == null:
			ok = false
		if ok and s["lumber"] != "none":
			for part in LUMBER_SOURCES:
				if lumber(part) == null:
					ok = false
		_kit_ok[style] = ok
	return _kit_ok[style]


# A kit material by name (from a piece that has it), or null.
static func kit_material(mat_name: String) -> Material:
	if not _kit_mats.has(mat_name):
		var found: Material = null
		var t: Node3D = _raw(KIT_DIR + str(KIT_MATERIAL_SOURCES[mat_name]) + ".gltf") if KIT_MATERIAL_SOURCES.has(mat_name) else null
		if t != null:
			for mi: MeshInstance3D in t.find_children("*", "MeshInstance3D", true, false):
				if mi.mesh == null:
					continue
				for s in mi.mesh.get_surface_count():
					var m := mi.mesh.surface_get_material(s)
					if m != null and m.resource_name == mat_name:
						found = m
		_kit_mats[mat_name] = found
	return _kit_mats[mat_name]


static func _hidden_material() -> Material:
	if _hidden == null:
		_hidden = StandardMaterial3D.new()
		_hidden.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		_hidden.alpha_scissor_threshold = 0.5
		_hidden.albedo_color = Color(1, 1, 1, 0)
		_hidden.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return _hidden


# Kit options that belong to doors and windows (the Doors / Windows tool), not to walls.
const DOOR_KEYS := ["door", "frame", "leaf"]
const WINDOW_KEYS := ["window", "shutters"]


# A wall's kit style with a window's own shape and shutters ("window.shutters") put in.
static func window_style(style: String, ws: String) -> String:
	var v := kit_values(style)
	var p := ws.split(".")
	if v.is_empty() or p.size() != 2:
		return style
	v["window"] = p[0]
	v["shutters"] = p[1]
	return kit_code(kit_values(kit_code(v)))  # unknown values fall back to the defaults


# A wall's kit style with a door's own shape, frame and leaf ("shape.frame.leaf") put in.
static func door_style(style: String, kd: String) -> String:
	var v := kit_values(style)
	var p := kd.split(".")
	if v.is_empty() or p.size() != 3:
		return style
	v["door"] = p[0]
	v["frame"] = p[1]
	v["leaf"] = p[2]
	return kit_code(v)


# A new copy of a timber part (LUMBER_SOURCES), in its piece's own place, or null.
static func lumber(which: String) -> Node3D:
	if not _lumber.has(which):
		_lumber[which] = _wood_part(str(LUMBER_SOURCES.get(which, "")), which)
	var t: Node3D = _lumber[which]
	return (t.duplicate() as Node3D) if t != null else null


# The MI_WoodTrim part of a piece that is an upright ("post": tall and narrow),
# a diagonal (tall and wide) or the sill beam ("sill": low and wide, below the
# top beam, on the outside face), as a mesh of its own. Parts are triangles that
# share corners.
static func _wood_part(piece: String, which: String) -> Node3D:
	var root := _raw(KIT_DIR + piece + ".gltf")
	if root == null:
		return null
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var xf := _local_xf(mi, root)
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat == null or mat.resource_name != "MI_WoodTrim" or mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arr := mi.mesh.surface_get_arrays(s)
			var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nrm = arr[Mesh.ARRAY_NORMAL]
			var uv = arr[Mesh.ARRAY_TEX_UV]
			var idx := PackedInt32Array()
			if arr[Mesh.ARRAY_INDEX] != null:
				idx = arr[Mesh.ARRAY_INDEX]
			if idx.is_empty():
				for i in pos.size():
					idx.append(i)
			var parent := {}
			for i in pos.size():
				parent[pos[i].snapped(Vector3.ONE * 0.001)] = pos[i].snapped(Vector3.ONE * 0.001)
			for t in range(0, idx.size() - 2, 3):
				var a: Vector3 = _uf_find(parent, pos[idx[t]].snapped(Vector3.ONE * 0.001))
				for k in [1, 2]:
					parent[_uf_find(parent, pos[idx[t + k]].snapped(Vector3.ONE * 0.001))] = a
			var groups := {}
			for t in range(0, idx.size() - 2, 3):
				var key: Vector3 = _uf_find(parent, pos[idx[t]].snapped(Vector3.ONE * 0.001))
				if not groups.has(key):
					groups[key] = []
				groups[key].append(t)
			for key in groups:
				var box := AABB(pos[idx[groups[key][0]]], Vector3.ZERO)
				for t in groups[key]:
					for k in 3:
						box = box.expand(pos[idx[t + k]])
				var fits: bool
				if which == "sill":
					fits = box.size.x > 1.5 and box.size.y < 0.5 and box.end.y < 1.5 and box.position.z > -0.1
				else:
					fits = box.size.y > 1.5 and (box.size.x < 0.3 if which == "post" else box.size.x > 1.5)
				if not fits:
					continue
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				for t in groups[key]:
					for k in 3:
						var i: int = idx[t + k]
						if nrm != null and i < (nrm as PackedVector3Array).size():
							st.set_normal((xf.basis * (nrm as PackedVector3Array)[i]).normalized())
						if uv != null and i < (uv as PackedVector2Array).size():
							st.set_uv((uv as PackedVector2Array)[i])
						st.add_vertex(xf * pos[i])
				if uv != null:
					st.generate_tangents()
				var mesh := st.commit()
				mesh.surface_set_material(0, mat)
				var out := Node3D.new()
				var part := MeshInstance3D.new()
				part.mesh = mesh
				out.add_child(part)
				return out
	return null


static func _uf_find(parent: Dictionary, k: Vector3) -> Vector3:
	while parent[k] != k:
		parent[k] = parent[parent[k]]
		k = parent[k]
	return k


# A new copy of a kit piece as the file has it (metres, its own origin), or null.
# swap: material name -> kit material shown there instead; hide: materials not shown.
# paint (wall, door and window pieces only): the GM's own material for "in" (the
# side towards the room), "out" (the outside) or "base" (the strip at its foot);
# a part left out keeps the kit's own. The timber is never painted.
static func kit_piece(piece: String, swap := {}, hide := [], paint := {}) -> Node3D:
	var t := _raw(KIT_DIR + piece + ".gltf") if paint.is_empty() and piece != KIT_SLATS else _split(piece)
	if t == null:
		return null
	var n := t.duplicate() as Node3D
	if swap.is_empty() and hide.is_empty() and paint.is_empty():
		return n
	for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			if m == null:
				continue
			var own = paint.get(_paint_part(mi.mesh, s)) if not paint.is_empty() else null
			if own != null:
				mi.set_surface_override_material(s, own)
				continue
			if hide.has(m.resource_name):
				mi.set_surface_override_material(s, _hidden_material())
			elif swap.has(m.resource_name) and swap[m.resource_name] != m.resource_name:
				var to := kit_material(swap[m.resource_name])
				if to != null:
					mi.set_surface_override_material(s, to)
	return n


# Which part of a wall surface s of a (split) kit piece is: "in", "out", "base", or "" (timber).
static func _paint_part(mesh: Mesh, s: int) -> String:
	match mesh.surface_get_material(s).resource_name:
		"MI_Plaster":
			if (mesh as ArrayMesh).surface_get_name(s) == "inside":
				return "in"
			return "out"
		"MI_UnevenBrick":
			return "out"
		"MI_Brick", "MI_RockTrim":
			return "base"
	return ""


# A kit piece whose plaster is two surfaces: "inside" (the flat side towards the
# room) and the rest. In the file both sides are one. The slats have only plaster at
# their foot outside: they get the base strip of the pieces beside them instead.
# Shared: duplicate it.
static func _split(piece: String) -> Node3D:
	if _splits.has(piece):
		return _splits[piece]
	var t := _raw(KIT_DIR + piece + ".gltf")
	_splits[piece] = null
	if t == null:
		return null
	var n := t.duplicate() as Node3D
	for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var mesh := ArrayMesh.new()
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var mat := mi.mesh.surface_get_material(s)
			var prim: int = mi.mesh.surface_get_primitive_type(s)
			var parts := [["", arr[Mesh.ARRAY_INDEX]]]
			if mat != null and mat.resource_name == "MI_Plaster" and prim == Mesh.PRIMITIVE_TRIANGLES and arr[Mesh.ARRAY_NORMAL] != null:
				var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				var idx := PackedInt32Array(range(nrm.size())) if arr[Mesh.ARRAY_INDEX] == null else arr[Mesh.ARRAY_INDEX] as PackedInt32Array
				var inside := PackedInt32Array()
				var rest := PackedInt32Array()
				for k in range(0, idx.size() - 2, 3):
					var tri := idx.slice(k, k + 3)
					if nrm[tri[0]].z + nrm[tri[1]].z + nrm[tri[2]].z < -1.5:
						inside.append_array(tri)
					else:
						rest.append_array(tri)
				parts = [["inside", inside], ["", rest if piece != KIT_SLATS else PackedInt32Array()]]
			for p in parts:
				if p[1] != null and (p[1] as PackedInt32Array).is_empty():
					continue
				var a := arr.duplicate()
				a[Mesh.ARRAY_INDEX] = p[1]
				mesh.add_surface_from_arrays(prim, a)
				mesh.surface_set_name(mesh.get_surface_count() - 1, p[0])
				mesh.surface_set_material(mesh.get_surface_count() - 1, mat)
		if piece == KIT_SLATS:
			_add_base_strip(mesh)
		mi.mesh = mesh
	_splits[piece] = n
	return n


static func _add_base_strip(mesh: ArrayMesh) -> void:
	var from := _raw(KIT_DIR + "Wall_Plaster_Straight_Base.gltf")
	if from == null:
		return
	for mi: MeshInstance3D in from.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count() if mi.mesh != null else 0:
			var mat := mi.mesh.surface_get_material(s)
			if mat != null and mat.resource_name == "MI_Brick":
				mesh.add_surface_from_arrays(mi.mesh.surface_get_primitive_type(s), mi.mesh.surface_get_arrays(s))
				mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


# How many pieces of `unit` size fill `length` with the least stretching or squeezing.
static func fit_count(length: float, unit: float) -> int:
	var n := maxi(1, floori(length / unit))
	var stretch := length / (n * unit)
	var squeeze := (n + 1) * unit / length
	return n if stretch <= squeeze else n + 1


static func _raw(kind: String) -> Node3D:
	if not _raws.has(kind):
		var path := file_path(kind)
		_raws[kind] = _read(path) if path != "" and FileAccess.file_exists(path) else null
	return _raws[kind]


# The real size (longest side, metres) its name suggests, or 0 if no word matches.
static func target_size(name: String) -> float:
	if _words == null:
		_words = RegEx.create_from_string("[a-z]+")
	var total := 0.0
	var count := 0
	for m in _words.search_all(name.to_lower()):
		var part := m.get_string()
		var best := ""
		for w in SIZE_WORDS:
			if part.ends_with(w) and str(w).length() > best.length():
				best = w
		if best != "":
			total += float(SIZE_WORDS[best])
			count += 1
	return total / count if count > 0 else 0.0


# Reads a model once: the scene to copy, its size factor, the offset that
# centres it, and its footprint.
static func _load(kind: String) -> Dictionary:
	if _cache.has(kind):
		return _cache[kind]
	if Pic.is_pic(kind):
		var made := Pic.info(kind)
		if not made.is_empty():
			_cache[kind] = made
		return made
	var path := file_path(kind)
	_cache[kind] = _info(kind, _read(path) if path != "" and FileAccess.file_exists(path) else null)
	return _cache[kind]


# What a model of this size is scaled by.
static func _fit(kind: String, box: AABB) -> float:
	var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
	var want := 1.2 * SQUARE if is_import(kind) else target_size(kind.get_file().get_basename())  # (files come in any unit)
	if want > 0.0 and longest > 0.0 and (longest > want * TOLERANCE or longest < want / TOLERANCE):
		return want / longest * UNIT
	return UNIT  # metres -> squares


static func _info(kind: String, root: Node3D) -> Dictionary:
	var info := {}
	if root != null:
		var box := _bounds(root)
		var longest := maxf(box.size.x, maxf(box.size.y, box.size.z))
		if longest > 0.0:
			var fit := _fit(kind, box)
			var c := box.get_center()
			info = {"scene": root, "fit": fit, "offset": -Vector3(c.x, box.position.y, c.z) * fit,
					"half": [maxf(box.size.x * fit / 2.0, 0.05), maxf(box.size.z * fit / 2.0, 0.05)],
					"height": box.size.y * fit}
		else:
			root.free()
	if info.is_empty():
		push_warning("Could not read model " + kind)
	return info


static func _read(path: String) -> Node3D:
	var ext := path.get_extension().to_lower()
	if ext == "obj":
		return _obj_scene(path)
	var doc: GLTFDocument = null
	var state: GLTFState = null
	if ext == "gltf":
		# Its image files load once and are shared with every other model (_append_shared).
		doc = GLTFDocument.new()
		state = GLTFState.new()
		if not _append_shared(doc, state, path):
			doc = null
	if doc == null:
		# .glb / .fbx (images inside the file), or a .gltf that can't share: its own copies.
		if ext == "fbx":
			doc = FBXDocument.new()
			state = FBXState.new()
		else:
			doc = GLTFDocument.new()
			state = GLTFState.new()
		if doc.append_from_file(path, state) != OK:
			return null
	var root = doc.generate_scene(state)
	if root is Node3D:
		return root
	if root != null:
		root.free()
	return null


# Reads a .gltf whose images are files next to it without decoding them: each
# image is swapped for a tiny placeholder (a different one each, so none are
# merged), then every material's placeholder textures are replaced by the shared
# texture of that image file (shared_texture). False when the file can't be
# handled this way (no image files, or a load error; a missing image file only
# leaves its slots empty): the caller then loads it the plain way.
static func _append_shared(doc: GLTFDocument, state: GLTFState, path: String) -> bool:
	var j = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not j is Dictionary or not j.get("images") is Array:
		return false
	var images: Array = j["images"]
	var files: Array = []
	var missing := {}  # image index -> true: its file isn't there, so its slots stay empty
	for i in images.size():
		var img = images[i]
		var uri := str(img.get("uri", "")) if img is Dictionary else ""
		var file := "" if uri == "" or uri.begins_with("data:") else path.get_base_dir().path_join(uri.uri_decode())
		if file != "" and not FileAccess.file_exists(file):
			push_warning("Missing image " + file + " in " + path)
			missing[i] = true
			_shared_lock.lock()
			if not (_bare.get_or_add(path, []) as Array).has(file):
				_bare[path].append(file)
			_shared_lock.unlock()
		files.append(file)
		if file != "":
			img["uri"] = _placeholder(i)
			img["mimeType"] = "image/png"  # the placeholder is a PNG: a declared "image/jpeg" made Godot decode it as JPEG
	if not files.any(func(f): return f != ""):
		return false
	# Its binary buffers go into the data itself (as the server's copies already
	# are): parsed from a buffer, Godot looked for them one folder too high
	# ("Binary file not found: .../clutter/X.bin" for .../clutter/<pack>/X.bin).
	if j.get("buffers") is Array:
		for b in j["buffers"]:
			var buri := str(b.get("uri", "")) if b is Dictionary else ""
			if buri == "" or buri.begins_with("data:"):
				continue
			var bin := path.get_base_dir().path_join(buri.uri_decode())
			if not FileAccess.file_exists(bin):
				return false
			b["uri"] = "data:application/octet-stream;base64," + Marshalls.raw_to_base64(FileAccess.get_file_as_bytes(bin))
	# Images inside the data (our placeholders) stay in memory: no files are written.
	state.set("handle_binary_image", 3)
	state.set("handle_binary_image_mode", 3)
	if doc.append_from_buffer(JSON.stringify(j, "", false, true).to_utf8_buffer(), path.get_base_dir(), state) != OK:
		return false
	var loaded := state.get_images()
	var swap := {}
	for i in files.size():
		if files[i] == "":
			continue
		if missing.has(i):
			if i < loaded.size() and loaded[i] != null:
				swap[loaded[i]] = null
			continue
		var shared := shared_texture(files[i])
		if shared == null or i >= loaded.size() or loaded[i] == null:
			return false
		swap[loaded[i]] = shared
	for m in state.get_materials():
		if m is BaseMaterial3D:
			for slot in BaseMaterial3D.TEXTURE_MAX:
				var t: Texture2D = (m as BaseMaterial3D).get_texture(slot)
				if t != null and swap.has(t):
					(m as BaseMaterial3D).set_texture(slot, swap[t])
	return true


# A 1 x 1 PNG as a data URI, its colour made from i so every image of a file differs.
static func _placeholder(i: int) -> String:
	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	img.set_pixel(0, 0, Color8(i % 256, (i / 256) % 256, 128, 255))
	return "data:image/png;base64," + Marshalls.raw_to_base64(img.save_png_to_buffer())


# An .obj (and its .mtl colours) as one mesh, read with auto_rig.gd's reader.
static func _obj_scene(path: String) -> Node3D:
	var mesh := ArrayMesh.new()
	for s in AutoRig._load_obj(path, shared_texture):
		var pos: PackedVector3Array = s["pos"]
		var nrm: PackedVector3Array = s["nrm"]
		var uv: PackedVector2Array = s["uv"]
		var idx: PackedInt32Array = s["idx"]
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for t in range(0, idx.size() - 2, 3):
			for k in [0, 2, 1]:  # .obj faces are counter-clockwise; Godot's front faces are clockwise
				var i: int = idx[t + k]
				if nrm.size() == pos.size():
					st.set_normal(nrm[i])
				if uv.size() == pos.size():
					st.set_uv(uv[i])
				st.add_vertex(pos[i])
		if nrm.size() != pos.size():
			st.generate_normals()
		st.commit(mesh)
		var m = s["mat"]
		mesh.surface_set_material(mesh.get_surface_count() - 1, m if m is Material else StandardMaterial3D.new())
	if mesh.get_surface_count() == 0:
		return null
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	root.add_child(mi)
	return root


# The box around every mesh, in the root's own space.
static func _bounds(root: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var b := _local_xf(mi, root) * mi.get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


static func _local_xf(n: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t
