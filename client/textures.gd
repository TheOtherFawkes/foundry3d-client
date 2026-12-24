extends Node
# Textures for floors, walls and objects.
#
# Built-in textures are made in code (no files), the same on every computer.
# Custom textures are image files (.png, .jpg, .webp) the host puts in Foundry's
# data folder, under foundry3d-textures/. Their id is "file:<file name>"; every
# client downloads them from the Foundry server the first time they're used.
#
# A texture "spec" says how a surface looks: {"t": id, "s": scale, "r": quarter
# turns 0-3, "c": tint "rrggbb"}. Scale = how many squares one copy of the
# image covers.

signal texture_loaded(id: String)
signal icon_loaded(id: String)   # a library picture's icon is ready (icon_later)

const SIZE := 256
const FOLDER := "foundry3d-textures"
const MAX_SIDE := 1024          # bigger custom images are shrunk to this
const LIBRARIES := ["assets", "assets-external"]   # asset library folders (tools/import_assets.py)
const AssetCache := preload("res://asset_cache.gd")

# id -> label, in list order.
const BUILT_IN := {
	"stone": "Stone", "bricks": "Bricks", "flagstones": "Flagstones", "cobble": "Cobblestones",
	"tiles": "Tiles", "marble": "Marble", "plaster": "Plaster", "rock": "Rough rock",
	"moss": "Mossy stone", "planks": "Wood planks", "wood": "Wood", "bark": "Bark",
	"dirt": "Dirt", "mud": "Mud", "grass": "Grass", "sand": "Sand", "leaves": "Leaves",
	"straw": "Straw", "cloth": "Cloth", "metal": "Metal", "water": "Still water",
}
# Images with see-through parts, used by plants (not offered for painting).
const SPRITES := ["_grass", "_flowers", "_fern"]

var base_url := ""             # set by main: the Foundry server
var session := ""              # set by main: our Foundry session cookie
var loading := {}              # file id -> true while downloading
var failed := {}               # file id -> true when it couldn't be loaded

static var _cache := {}        # "id|turns" / "id|icon" -> WeakRef to the Texture2D (freed once nothing shows it)
static var _images := {}       # id -> Image (unturned)
static var _normals := {}      # "pack/name" -> library file key of its depth (normal) map, read with _library
static var _library = null     # library texture id -> {"path", "category", "hidden"}, read once


static func is_valid_id(id) -> bool:
	if not id is String:
		return false
	if BUILT_IN.has(id) or SPRITES.has(id):
		return true
	return id.begins_with("file:") and is_valid_file(id.substr(5))


static var _file_name: RegEx

# Any letters of any language, as in rules-bot/files.js; only what no file name can hold is refused.
static func is_valid_file(name: String) -> bool:
	if _file_name == null:
		_file_name = RegEx.create_from_string("^([a-z0-9-]{1,60}/)?[^/\\\\:*?\"<>|\\x00-\\x1f]+\\.(png|jpg|jpeg|webp)$")
	return name.length() <= 255 and _file_name.search(name.to_lower()) != null and not name.contains("..")


static func label(id: String) -> String:
	if BUILT_IN.has(id):
		return BUILT_IN[id]
	if id.begins_with("file:"):
		var entry: Dictionary = library().get(id, {})
		if not entry.is_empty():
			return "%s (%s)" % [id.get_file().get_basename(), entry["category"]]
		return id.substr(5).get_basename()
	return id


# Cleans a spec from a scene file; returns {} for "no texture".
static func clean_spec(spec) -> Dictionary:
	if not spec is Dictionary or not is_valid_id(spec.get("t")):
		return {}
	var out := {"t": spec["t"], "s": 1.0, "r": 0, "c": "ffffff"}
	var s = spec.get("s")
	if s is float or s is int:
		out["s"] = maxf(snappedf(float(s), 0.01), 0.01)
	var r = spec.get("r")
	if r is float or r is int:
		out["r"] = posmod(int(r), 4)
	var c = spec.get("c")
	if c is String and c.length() == 6 and c.is_valid_html_color():
		out["c"] = c.to_lower()
	return out


static func spec_key(spec: Dictionary) -> String:
	if spec.is_empty():
		return ""
	return "%s|%s|%d|%s" % [spec["t"], spec["s"], spec["r"], spec["c"]]


# The texture for an id, turned by quarter turns. Built-in ones are made now;
# a file starts downloading and null comes back (texture_loaded fires later).
func get_texture(id: String, turns := 0) -> Texture2D:
	var key := "%s|%d" % [id, turns]
	var held = _cache[key].get_ref() if _cache.has(key) else null
	if held != null:
		return held
	var img: Image = _images.get(id)
	if img == null:
		if id.begins_with("file:"):
			img = _load_library(id)
			if img == null:
				if library().has(id):
					# A library texture this computer doesn't have yet (never into a real library).
					if is_cache_root(LIBRARIES.find(str(library()[id]["key"]).get_slice("/", 0))):
						_fetch_library(id)
				else:
					_download(id)
				return null
		else:
			img = make_image(id)
		if img == null:
			return null
		_images[id] = img
	return keep(id, turns, img, turned(img, turns))


# A picture turned by quarter turns, with mipmaps.
static func turned(img: Image, turns: int) -> Image:
	if turns == 0 and img.has_mipmaps():
		return img
	var out: Image = img.duplicate()
	for i in turns:
		out.rotate_90(CLOCKWISE)
	if not out.has_mipmaps():
		out.generate_mipmaps()
	return out


# The texture (or its depth map) if something shows it already, else null.
func held(id: String, turns: int, normal := false) -> Texture2D:
	var ref = _cache.get("%s|%d" % [normal_key(id) if normal else id, turns])
	return ref.get_ref() if ref != null else null


# Pictures that were read come in here, also from scene_warm.gd: img as it is, ready = turned().
func keep(id: String, turns: int, img: Image, ready: Image) -> Texture2D:
	var there := held(id, turns)
	if there != null:
		return there
	_images[id] = img
	var tex := ImageTexture.create_from_image(ready)
	_cache["%s|%d" % [id, turns]] = weakref(tex)
	return tex


func _download(id: String) -> void:
	if loading.has(id) or failed.has(id) or base_url == "":
		return
	var file := id.substr(5)
	if not is_valid_file(file):
		failed[id] = true
		return
	var ac = AssetCache.instance
	if ac == null:
		failed[id] = true
		return
	loading[id] = true
	var key := "files/" + FOLDER + "/" + file
	var use := func():
		# Read in the background: a big picture would stop the game for a moment.
		var local: String = ac.local_path(key)
		var task := [-1]
		var here := func(img: Image):
			WorkerThreadPool.wait_for_task_completion(task[0])
			loading.erase(id)
			if img == null:
				failed[id] = true
				push_warning("Could not load texture %s" % file)
				return
			_images[id] = img
			texture_loaded.emit(id)
		task[0] = WorkerThreadPool.add_task(func(): here.call_deferred(_read_own(local)))
	if not ac.ensure([key], use):
		use.call()


# A picture file the host put in Foundry's folder, or null.
static func _read_own(path: String) -> Image:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var body := FileAccess.get_file_as_bytes(path)
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match path.get_extension().to_lower():
		"png": err = img.load_png_from_buffer(body)
		"jpg", "jpeg": err = img.load_jpg_from_buffer(body)
		"webp": err = img.load_webp_from_buffer(body)
	if err != OK or img.is_empty():
		return null
	var side := maxi(img.get_width(), img.get_height())
	if side > MAX_SIDE:
		var k := float(MAX_SIDE) / side
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)))
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	return img


# A library texture missing here: the asset cache downloads it from Foundry.
func _fetch_library(id: String) -> void:
	var ac = AssetCache.instance
	if ac == null or loading.has(id):
		return
	loading[id] = true
	var file := str(library()[id]["path"])
	if not ac.ensure([str(library()[id]["key"])], func():
			loading.erase(id)
			if FileAccess.file_exists(file):
				texture_loaded.emit(id)):
		loading.erase(id)


# A small square picture of a texture, for lists.
func icon(id: String) -> Texture2D:
	var key := "%s|icon" % id
	var held = _cache[key].get_ref() if _cache.has(key) else null
	if held != null:
		return held
	if not _images.has(id) and library().has(id):
		var small := _load_library(id)  # library: icon from a shrunken copy, the full image isn't kept
		if small == null:
			return null
		small.resize(24, 24)
		var t := ImageTexture.create_from_image(small)
		_cache[key] = weakref(t)
		return t
	if not _images.has(id):
		if get_texture(id) == null:
			return null
	var img: Image = (_images[id] as Image).duplicate()
	if img.has_mipmaps():
		img.clear_mipmaps()
	img.resize(24, 24)
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = weakref(tex)
	return tex


# icon() without the wait: a library picture (up to 4096 px) is read in the
# background, one at a time; null until icon_loaded says it is there.
var _icons_kept := {}          # id -> Texture2D
var _icon_queue: Array = []    # ids still to read
var _icon_task := -1

func icon_later(id: String) -> Texture2D:
	if _icons_kept.has(id):
		return _icons_kept[id]
	if not library().has(id) or _images.has(id):
		var t := icon(id)
		if t != null:
			_icons_kept[id] = t
		return t
	if not _icon_queue.has(id):
		_icon_queue.append(id)
		_next_icon()
	return null


func has_image(id: String) -> bool:
	return _images.has(id)


func _next_icon() -> void:
	if _icon_task >= 0 or _icon_queue.is_empty():
		return
	var id: String = _icon_queue[0]
	_icon_task = WorkerThreadPool.add_task(func():
		var img := _load_library(id)
		if img != null:
			img.resize(24, 24)
		if not is_instance_valid(self):  # the game was closed meanwhile
			return
		_icon_read.call_deferred(id, img))


func _icon_read(id: String, img: Image) -> void:
	WorkerThreadPool.wait_for_task_completion(_icon_task)
	_icon_task = -1
	_icon_queue.erase(id)
	if img != null:
		_icons_kept[id] = ImageTexture.create_from_image(img)
		icon_loaded.emit(id)
	_next_icon()


# ---------------- Asset library (tools/import_assets.py) ----------------

# The library folders: in the project when run from the editor, else next to the
# game. A copy without the library (players) uses its download cache instead
# (asset_cache.gd): the same layout, holding only files that were needed.
static var cache_base := "user://library/local"
static var _roots = null
static var _real := []


static func library_roots() -> Array:
	if _roots != null:
		return _roots
	_roots = []
	_real = []
	for name in LIBRARIES:
		var real: String = ProjectSettings.globalize_path("res://" + name) if OS.has_feature("editor") \
				else OS.get_executable_path().get_base_dir().path_join(name)
		if name == "assets-external" and not FileAccess.file_exists(real.path_join("index.json")):
			real = _external_root(real)
		if FileAccess.file_exists(real.path_join("index.json")):
			_roots.append(real)
			_real.append(true)
		else:
			_roots.append(ProjectSettings.globalize_path(cache_base.path_join(name)))
			_real.append(false)
	return _roots


# The external library is never part of a build. A GM build (rules-bot/ next to
# it) still inside the project folder ("Test Builds/<build>/") uses the project's.
static func _external_root(real: String) -> String:
	var here := real.get_base_dir()
	if OS.has_feature("editor") or not DirAccess.dir_exists_absolute(here.path_join("rules-bot")):
		return real
	return here.get_base_dir().get_base_dir().path_join("client/assets-external")


# True when library i (LIBRARIES) is the download cache, not a real library.
static func is_cache_root(i: int) -> bool:
	library_roots()
	return i >= 0 and i < _real.size() and not _real[i]


# A new download cache (another Foundry server): library lists are read again.
static func set_cache_base(base: String) -> void:
	cache_base = base
	_roots = null
	_library = null


# Textures in the libraries' index.json files, read once: "file:<source>/<name>" -> entry.
# Empty when no library is there (player release).
static func library() -> Dictionary:
	if _library != null:
		return _library
	_library = {}
	_normals = {}
	for root in library_roots():
		var path: String = root.path_join("index.json")
		if not FileAccess.file_exists(path):
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not data is Dictionary or not data.get("entries") is Array:
			continue
		for e in data["entries"]:
			if not e is Dictionary:
				continue
			for f in e["files"] if e.get("files") is Array else []:
				if str(f).get_basename().to_lower().ends_with("_normal") and not str(f).contains(".."):
					_normals[_map_name(str(e.get("source", "")), str(f))] = str(LIBRARIES[library_roots().find(root)]) + "/" + str(f)
			if e.get("kind") != "texture":
				continue
			var id := "file:" + str(e.get("id", ""))
			var rel := str(e.get("path", ""))
			if _library.has(id) or not is_valid_file(id.substr(5)) or rel.contains(".."):
				continue
			_library[id] = {"path": root.path_join(rel), "key": str(LIBRARIES[library_roots().find(root)]) + "/" + rel,
					"category": str(e.get("category", "other")), "size": Vector2i(int(e.get("width", 0)), int(e.get("height", 0))),
					"hidden": e.get("hidden") == true}
	return _library


# "Pack/T_Brick_Normal.png" and "Pack/T_Brick_BaseColor.png" both give "pack/t_brick".
static func _map_name(pack: String, file: String) -> String:
	var stem := file.get_file().get_basename().to_lower()
	for end in ["_normal", "_basecolor"]:
		stem = stem.trim_suffix(end)
	return pack.to_lower() + "/" + stem


# The library key of the depth (normal) map that came with a texture, or "".
static func normal_key(id: String) -> String:
	if not library().has(id):
		return ""
	return str(_normals.get(_map_name(id.trim_prefix("file:").get_slice("/", 0), id), ""))


# That map as a texture, turned with the picture; null when there is none (here).
static func normal_map(id: String, turns := 0) -> Texture2D:
	var key := normal_key(id)
	if key == "":
		return null
	var held = _cache.get("%s|%d" % [key, turns])
	if held != null and held.get_ref() != null:
		return held.get_ref()
	var img := normal_image(id, turns)
	return keep_normal(id, turns, img) if img != null else null


static func keep_normal(id: String, turns: int, img: Image) -> Texture2D:
	var tex := ImageTexture.create_from_image(img)
	_cache["%s|%d" % [normal_key(id), turns]] = weakref(tex)
	return tex


# A picture file of the library, or null. By what is in it: players keep the small WebP copies that
# the rules bot makes under the names the library has (asset_cache.gd), so that everything finds them.
static func read_file(path: String) -> Image:
	var f := FileAccess.open(path, FileAccess.READ) if path != "" else null
	if f == null:
		return null
	if f.get_buffer(4).get_string_from_ascii() != "RIFF":
		f.close()
		return Image.load_from_file(path)
	f.seek(0)
	var img := Image.new()
	return img if img.load_webp_from_buffer(f.get_buffer(f.get_length())) == OK else null


static func normal_image(id: String, turns: int) -> Image:
	var key := normal_key(id)
	var path: String = (library_roots()[LIBRARIES.find(key.get_slice("/", 0))] as String).path_join(key.substr(key.find("/") + 1))
	var img := read_file(path)
	if img == null or img.is_empty():
		return null
	var side := maxi(img.get_width(), img.get_height())
	if side > MAX_SIDE:
		img.resize(maxi(1, img.get_width() * MAX_SIDE / side), maxi(1, img.get_height() * MAX_SIDE / side))
	img.convert(Image.FORMAT_RGB8)
	if turns != 0:
		if side > 512:  # each pixel is turned by hand below
			img.resize(maxi(1, img.get_width() / 2), maxi(1, img.get_height() / 2))
		for i in turns:
			img.rotate_90(CLOCKWISE)
		# The directions in it turn too: a quarter clockwise makes right down and up right.
		var d := img.get_data()
		for i in range(0, d.size(), 3):
			var x := d[i]
			var y := d[i + 1]
			for k in turns:
				var was := x
				x = y
				y = 255 - was
			d[i] = x
			d[i + 1] = y
		img = Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGB8, d)
	img.generate_mipmaps(true)
	return img


# Library textures to offer in lists (not hidden), sorted by category, then name.
static func library_ids() -> Array:
	var lib := library()
	var ids: Array = lib.keys().filter(func(id): return not lib[id]["hidden"])
	ids.sort_custom(func(a, b): return (lib[a]["category"] + "|" + a) < (lib[b]["category"] + "|" + b))
	return ids


# A library texture from disk, shrunk like downloaded ones; null if it isn't in the library.
static func _load_library(id: String) -> Image:
	var entry: Dictionary = library().get(id, {})
	if entry.is_empty() or not FileAccess.file_exists(entry["path"]):
		return null
	var img := read_file(entry["path"])
	if img == null or img.is_empty():
		return null
	var side := maxi(img.get_width(), img.get_height())
	if side > MAX_SIDE:
		var k := float(MAX_SIDE) / side
		img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)))
	img.convert(Image.FORMAT_RGBA8)
	return img


# A picture to look at (asset_pictures.gd), at most `side` long; may run in the background.
# file: where the host's own picture is on this computer, "" for the others.
static func picture(id: String, file: String, side: int) -> Image:
	var img := _load_library(id) if library().has(id) else (_read_own(file) if file != "" else make_image(id))
	if img == null:
		return null
	img.clear_mipmaps()
	var long := maxi(img.get_width(), img.get_height())
	if long > side:
		img.resize(maxi(1, img.get_width() * side / long), maxi(1, img.get_height() * side / long), Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	return img


# ---------------- Built-in textures (made in code) ----------------

static func make_image(id: String) -> Image:
	match id:
		"stone": return _stone(Color(0.5, 0.49, 0.47), 11, 0.03)
		"rock": return _rock()
		"moss": return _moss()
		"bricks": return _bricks()
		"flagstones": return _cells(0.012, Color(0.48, 0.46, 0.42), 0.18, 3, 21)
		"cobble": return _cells(0.03, Color(0.45, 0.43, 0.4), 0.22, 3, 22)
		"tiles": return _tiles()
		"marble": return _marble()
		"plaster": return _stone(Color(0.8, 0.76, 0.68), 12, 0.012, 0.12)
		"planks": return _planks()
		"wood": return _grain(Color(0.5, 0.33, 0.18), 31, false)
		"bark": return _grain(Color(0.3, 0.22, 0.15), 32, true)
		"dirt": return _speckled(Color(0.38, 0.27, 0.18), 41, 0.25)
		"mud": return _speckled(Color(0.28, 0.21, 0.14), 42, 0.15)
		"grass": return _grass()
		"sand": return _speckled(Color(0.82, 0.72, 0.52), 43, 0.12)
		"leaves": return _leaves()
		"straw": return _straw()
		"cloth": return _cloth()
		"metal": return _metal()
		"water": return _water()
		"_grass": return _sprite_grass(false)
		"_flowers": return _sprite_grass(true)
		"_fern": return _sprite_fern()
	return null


static func _noise(seed: int, freq: float, octaves := 4, type := FastNoiseLite.TYPE_SIMPLEX_SMOOTH) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = type
	n.frequency = freq
	n.fractal_octaves = octaves
	n.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	return n.get_seamless_image(SIZE, SIZE, false, false, 0.1, true)


static func _cell_noise(seed: int, freq: float, ret: int) -> Image:
	var n := FastNoiseLite.new()
	n.seed = seed
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_NONE
	n.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	n.cellular_return_type = ret
	n.cellular_jitter = 0.9
	return n.get_seamless_image(SIZE, SIZE, false, false, 0.1, true)


static func _v(img: Image, x: int, y: int) -> float:
	return img.get_pixel(posmod(x, SIZE), posmod(y, SIZE)).r


static func _hash(a: int, b: int, seed: int) -> float:
	var v := sin(a * 12.9898 + b * 78.233 + seed * 37.719) * 43758.5453
	return v - floorf(v)


static func _new_image() -> Image:
	return Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)


static func _shade(c: Color, k: float) -> Color:
	return Color(clampf(c.r * k, 0, 1), clampf(c.g * k, 0, 1), clampf(c.b * k, 0, 1))


static func _stone(base: Color, seed: int, freq: float, contrast := 0.35) -> Image:
	var img := _new_image()
	var a := _noise(seed, freq, 5)
	var b := _noise(seed + 100, freq * 6.0, 2)
	for y in SIZE:
		for x in SIZE:
			var k := 1.0 + (a.get_pixel(x, y).r - 0.5) * contrast * 2.0 + (b.get_pixel(x, y).r - 0.5) * contrast * 0.6
			img.set_pixel(x, y, _shade(base, k))
	return img


static func _rock() -> Image:
	var img := _stone(Color(0.42, 0.4, 0.38), 13, 0.02, 0.45)
	var cracks := _cell_noise(14, 0.02, FastNoiseLite.RETURN_DISTANCE2_SUB)
	for y in SIZE:
		for x in SIZE:
			if cracks.get_pixel(x, y).r < 0.06:
				img.set_pixel(x, y, _shade(img.get_pixel(x, y), 0.55))
	return img


static func _moss() -> Image:
	var img := _stone(Color(0.46, 0.45, 0.42), 15, 0.025, 0.3)
	var m := _noise(16, 0.015, 4)
	var fine := _noise(17, 0.12, 2)
	var green := Color(0.25, 0.36, 0.14)
	for y in SIZE:
		for x in SIZE:
			var k := smoothstep(0.5, 0.62, m.get_pixel(x, y).r + (fine.get_pixel(x, y).r - 0.5) * 0.2)
			if k > 0.0:
				img.set_pixel(x, y, img.get_pixel(x, y).lerp(_shade(green, 0.8 + fine.get_pixel(x, y).r * 0.4), k))
	return img


static func _bricks() -> Image:
	var img := _new_image()
	var a := _noise(18, 0.08, 3)
	var rows := 8
	var cols := 4
	var bh := SIZE / rows
	var bw := SIZE / cols
	var mortar := Color(0.62, 0.6, 0.55)
	for y in SIZE:
		var row := y / bh
		var off := (bw / 2) * (row % 2)
		for x in SIZE:
			var xx := posmod(x + off, SIZE)
			var col := xx / bw
			var n := a.get_pixel(x, y).r
			if y % bh < 3 or xx % bw < 3:
				img.set_pixel(x, y, _shade(mortar, 0.85 + n * 0.3))
			else:
				var h := _hash(col, row, 18)
				var base := Color(0.55, 0.27, 0.2).lerp(Color(0.45, 0.33, 0.27), h)
				img.set_pixel(x, y, _shade(base, 0.8 + n * 0.4))
	return img


# Irregular stones with dark gaps between them (flagstones, cobbles).
static func _cells(freq: float, base: Color, spread: float, gap_px: int, seed: int) -> Image:
	var img := _new_image()
	var edge := _cell_noise(seed, freq, FastNoiseLite.RETURN_DISTANCE2_SUB)
	var val := _cell_noise(seed, freq, FastNoiseLite.RETURN_CELL_VALUE)
	var a := _noise(seed + 1, 0.06, 3)
	var gap := Color(0.22, 0.2, 0.18)
	var limit := 0.02 * gap_px
	for y in SIZE:
		for x in SIZE:
			var e := edge.get_pixel(x, y).r
			var n := a.get_pixel(x, y).r
			if e < limit:
				img.set_pixel(x, y, _shade(gap, 0.8 + n * 0.4))
			else:
				var k := 1.0 + (val.get_pixel(x, y).r - 0.5) * spread * 2.0 + (n - 0.5) * 0.25
				k *= lerpf(0.85, 1.0, clampf((e - limit) * 12.0, 0.0, 1.0))  # darker near the gap
				img.set_pixel(x, y, _shade(base, k))
	return img


static func _tiles() -> Image:
	var img := _new_image()
	var a := _noise(19, 0.05, 3)
	var t := SIZE / 4
	for y in SIZE:
		for x in SIZE:
			var n := a.get_pixel(x, y).r
			if x % t < 3 or y % t < 3:
				img.set_pixel(x, y, _shade(Color(0.3, 0.28, 0.26), 0.9 + n * 0.2))
			else:
				var h := _hash(x / t, y / t, 19)
				img.set_pixel(x, y, _shade(Color(0.66, 0.6, 0.52), 0.9 + h * 0.15 + (n - 0.5) * 0.1))
	return img


static func _marble() -> Image:
	var img := _new_image()
	var a := _noise(20, 0.01, 5)
	var b := _noise(21, 0.04, 3)
	for y in SIZE:
		for x in SIZE:
			var t := float(x + y) / SIZE * TAU * 2.0 + a.get_pixel(x, y).r * 10.0
			var vein := pow(1.0 - absf(sin(t)), 8.0)
			var k := 0.95 - vein * 0.35 + (b.get_pixel(x, y).r - 0.5) * 0.08
			img.set_pixel(x, y, _shade(Color(0.88, 0.87, 0.84), k))
	return img


static func _planks() -> Image:
	var img := _new_image()
	var grain := _noise(22, 0.02, 3)
	var fine := _noise(23, 0.15, 2)
	var boards := 4
	var w := SIZE / boards
	for x in SIZE:
		var board := x / w
		var joint := int(_hash(board, 0, 22) * SIZE)
		var tone := 0.85 + _hash(board, 1, 22) * 0.25
		for y in SIZE:
			var g := _v(grain, x * 6, y)  # stretched: grain runs along the board
			var k := tone * (0.8 + g * 0.35) * (0.92 + fine.get_pixel(x, y).r * 0.12)
			if x % w < 2 or absi(y - joint) < 2:
				k *= 0.45
			img.set_pixel(x, y, _shade(Color(0.52, 0.35, 0.2), k))
	return img


static func _grain(base: Color, seed: int, rough: bool) -> Image:
	var img := _new_image()
	var grain := _noise(seed, 0.02, 3)
	var fine := _noise(seed + 1, 0.2, 2)
	for y in SIZE:
		for x in SIZE:
			var g := _v(grain, x * 8, y)
			var k := 0.75 + g * 0.45
			if rough:
				k *= 0.7 + 0.6 * pow(_v(fine, x * 3, y), 2.0)
			else:
				k *= 0.94 + fine.get_pixel(x, y).r * 0.1
			img.set_pixel(x, y, _shade(base, k))
	return img


static func _speckled(base: Color, seed: int, contrast: float) -> Image:
	var img := _stone(base, seed, 0.02, contrast)
	var fine := _noise(seed + 50, 0.5, 1, FastNoiseLite.TYPE_VALUE)
	for y in SIZE:
		for x in SIZE:
			var f := fine.get_pixel(x, y).r
			if f > 0.8 or f < 0.15:
				img.set_pixel(x, y, _shade(img.get_pixel(x, y), 1.25 if f > 0.8 else 0.7))
	return img


static func _grass() -> Image:
	var img := _stone(Color(0.3, 0.45, 0.18), 44, 0.02, 0.2)
	for i in 2600:
		var x := int(_hash(i, 1, 44) * SIZE)
		var y := int(_hash(i, 2, 44) * SIZE)
		var len := 3 + int(_hash(i, 3, 44) * 6)
		var c := Color(0.22, 0.38, 0.12).lerp(Color(0.48, 0.6, 0.26), _hash(i, 4, 44))
		var lean := _hash(i, 5, 44) - 0.5
		for j in len:
			img.set_pixel(posmod(x + int(lean * j), SIZE), posmod(y - j, SIZE), c)
	return img


static func _leaves() -> Image:
	var img := _stone(Color(0.17, 0.3, 0.12), 45, 0.04, 0.2)
	for i in 900:
		var cx := int(_hash(i, 1, 45) * SIZE)
		var cy := int(_hash(i, 2, 45) * SIZE)
		var r := 3 + int(_hash(i, 3, 45) * 4)
		var c := Color(0.16, 0.32, 0.1).lerp(Color(0.35, 0.5, 0.18), _hash(i, 4, 45))
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if dx * dx * 2 + dy * dy <= r * r:
					img.set_pixel(posmod(cx + dx, SIZE), posmod(cy + dy, SIZE), c)
	return img


static func _straw() -> Image:
	var img := _new_image()
	var a := _noise(46, 0.03, 3)
	for y in SIZE:
		for x in SIZE:
			var s := _v(a, x * 10, y)
			img.set_pixel(x, y, _shade(Color(0.78, 0.65, 0.35), 0.65 + s * 0.5))
	return img


static func _cloth() -> Image:
	var img := _new_image()
	var a := _noise(47, 0.03, 3)
	for y in SIZE:
		for x in SIZE:
			var weave := 0.9 + 0.1 * (1.0 if ((x / 2) + (y / 2)) % 2 == 0 else -1.0)
			img.set_pixel(x, y, _shade(Color(0.62, 0.2, 0.18), weave * (0.85 + a.get_pixel(x, y).r * 0.25)))
	return img


static func _metal() -> Image:
	var img := _new_image()
	var a := _noise(48, 0.02, 3)
	var b := _noise(49, 0.1, 2)
	for y in SIZE:
		for x in SIZE:
			var k := 0.85 + _v(b, x * 6, y) * 0.15 + (a.get_pixel(x, y).r - 0.5) * 0.12
			img.set_pixel(x, y, _shade(Color(0.55, 0.56, 0.58), k))
	return img


static func _water() -> Image:
	var img := _new_image()
	var a := _noise(50, 0.02, 4)
	var b := _noise(51, 0.06, 2)
	for y in SIZE:
		for x in SIZE:
			var k := a.get_pixel(x, y).r * 0.6 + b.get_pixel(x, y).r * 0.4
			var c := Color(0.1, 0.22, 0.3).lerp(Color(0.25, 0.42, 0.5), k)
			if absf(b.get_pixel(x, y).r - 0.62) < 0.012:
				c = c.lightened(0.25)
			img.set_pixel(x, y, c)
	return img


# Tufts for plants: blades (and flowers) on a see-through background.
static func _sprite_grass(flowers: bool) -> Image:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var seed := 60 if flowers else 61
	for i in 70:
		var x0 := 20.0 + _hash(i, 1, seed) * (SIZE - 40)
		var h := SIZE * (0.4 + _hash(i, 2, seed) * 0.55)
		var lean := (_hash(i, 3, seed) - 0.5) * 60.0
		var c := Color(0.2, 0.36, 0.1).lerp(Color(0.5, 0.62, 0.25), _hash(i, 4, seed))
		var steps := int(h)
		for j in steps:
			var t := float(j) / steps
			var x := x0 + lean * t * t
			var w := 3.0 * (1.0 - t) + 0.6
			for dx in range(int(-w), int(w) + 1):
				var px := int(x) + dx
				if px >= 0 and px < SIZE:
					img.set_pixel(px, SIZE - 1 - j, c)
		if flowers and i % 4 == 0:
			var fc: Color = [Color(0.9, 0.85, 0.3), Color(0.85, 0.35, 0.5), Color(0.95, 0.95, 0.95), Color(0.5, 0.45, 0.9)][i % 16 / 4]
			var fx := int(x0 + lean)
			var fy := SIZE - 1 - steps
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					if dx * dx + dy * dy <= 30 and fx + dx >= 0 and fx + dx < SIZE and fy + dy >= 0 and fy + dy < SIZE:
						img.set_pixel(fx + dx, fy + dy, fc if dx * dx + dy * dy > 4 else Color(0.95, 0.8, 0.2))
	return img


static func _sprite_fern() -> Image:
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for f in 7:
		var ang := lerpf(-1.1, 1.1, f / 6.0)
		var length := SIZE * (0.7 - absf(ang) * 0.2)
		var c := Color(0.18, 0.38, 0.12).lerp(Color(0.3, 0.5, 0.2), _hash(f, 1, 62))
		var base := Vector2(SIZE / 2.0, SIZE - 1)
		var dir := Vector2(sin(ang), -cos(ang))
		var steps := int(length)
		for j in steps:
			var t := float(j) / steps
			var p := base + dir * j + Vector2(dir.y, -dir.x) * (t * t * 25.0 * signf(ang + 0.001))
			var leaf := 18.0 * sin(t * PI) * (1.0 - t * 0.5)
			var side := Vector2(-dir.y, dir.x)
			for s in range(int(-leaf), int(leaf) + 1):
				if (abs(s) + j) % 5 == 0:
					continue  # small gaps between leaflets
				var q := p + side * s
				if q.x >= 0 and q.x < SIZE and q.y >= 0 and q.y < SIZE:
					img.set_pixel(int(q.x), int(q.y), c)
	return img
