extends RefCounted
# Pictures of status effects, from Foundry's server (or a web address): each on a dark round
# ground, as most of Foundry's are white. For the windows and the player's screen one by one, for
# above a character's head all of theirs in one picture, so that they always face the viewer together.

const AssetCache := preload("res://asset_cache.gd")
const FlatFigure := preload("res://flat_figure.gd")
const SIDE := 64
const GAP := 6
const IN_A_ROW := 6            # above a head

static var _images := {}      # local file -> Image
static var _textures := {}    # local file -> its texture
static var _rows := {}        # local files, joined -> texture
static var _asked := {}       # keys being downloaded
static var _ground: Image


# Where a picture is on this computer; "" while it is on its way, or if there is none.
static func _local(path: String) -> String:
	var ac = AssetCache.instance
	if path == "" or ac == null:
		return ""
	var key := FlatFigure.key(path)
	var local: String = ac.local_path(key) if key != "" else ""
	if local == "" or _images.has(local):
		return local
	if not ac.missing([key]).is_empty():
		if not _asked.has(key):
			_asked[key] = true
			if not ac.ensure([key], func(): _asked.erase(key)):
				_asked.erase(key)
		return ""
	if not FileAccess.file_exists(local):
		return ""
	_images[local] = _make(FlatFigure.read(FileAccess.get_file_as_bytes(local), SIDE))
	return local


static func _make(pic: Image) -> Image:
	if _ground == null:
		_ground = Image.create_empty(SIDE, SIDE, false, Image.FORMAT_RGBA8)
		for y in SIDE:
			for x in SIDE:
				var edge := SIDE / 2.0 - Vector2(x + 0.5, y + 0.5).distance_to(Vector2.ONE * SIDE / 2.0)
				_ground.set_pixel(x, y, Color(0.07, 0.07, 0.08, 0.85 * clampf(edge, 0.0, 1.0)))
	var out: Image = _ground.duplicate()
	if pic != null:
		var k := SIDE * 0.62 / Vector2(pic.get_size()).length() * sqrt(2.0)
		pic.resize(maxi(1, int(pic.get_width() * k)), maxi(1, int(pic.get_height() * k)), Image.INTERPOLATE_LANCZOS)
		out.blend_rect(pic, Rect2i(Vector2i.ZERO, pic.get_size()), (out.get_size() - pic.get_size()) / 2)
	return out


# One picture, or null while it isn't here (ask again later).
static func texture(path: String) -> Texture2D:
	var local := _local(path)
	if local == "":
		return null
	if not _textures.has(local):
		var img: Image = _images[local].duplicate()
		img.generate_mipmaps()
		_textures[local] = ImageTexture.create_from_image(img)
	return _textures[local]


# All of them side by side, IN_A_ROW in a line; null = none is here yet.
static func row(paths: Array) -> Texture2D:
	var files := paths.map(func(p): return _local(str(p))).filter(func(f): return f != "")
	if files.is_empty():
		return null
	var key := "|".join(PackedStringArray(files))
	if not _rows.has(key):
		var step := SIDE + GAP
		var lines := ceili(float(files.size()) / IN_A_ROW)
		var img := Image.create_empty(mini(files.size(), IN_A_ROW) * step, lines * step, false, Image.FORMAT_RGBA8)
		for i in files.size():
			var line: int = i / IN_A_ROW
			var in_line := mini(IN_A_ROW, files.size() - line * IN_A_ROW)
			var left := (img.get_width() - in_line * step) / 2 + GAP / 2
			img.blit_rect(_images[files[i]], Rect2i(0, 0, SIDE, SIDE), Vector2i(left + (i % IN_A_ROW) * step, line * step + GAP / 2))
		img.generate_mipmaps()
		_rows[key] = ImageTexture.create_from_image(img)
	return _rows[key]


# The effects of one entry of the message "positions": [{name, img, s, text, left}]. (Those of the
# dead, message "bodies", are in the entry itself.)
static func of(entry: Dictionary, table) -> Array:
	if not entry.get("fx") is Array:
		return []
	var all: Array = table if table is Array else []
	return entry["fx"].map(func(i): return i if i is Dictionary else all[int(i)] if int(i) >= 0 and int(i) < all.size() else null).filter(func(e): return e is Dictionary)
