extends Node
# Pictures for flat characters: everybody can send their own from this computer, and choose
# among them (look_kind.gd, picture_picker.gd). They go through the rules bot into Foundry's
# data folder, foundry3d-pictures/<user id>/, which is the whole list: no other record is
# kept. The GM can also choose from everybody's, from what Foundry's actors and folders
# have, and from the Library. A look names its picture by its path there ("pic", character_parts.gd).

const AssetUpload := preload("res://asset_upload.gd")
const AssetCache := preload("res://asset_cache.gd")
const Textures := preload("res://textures.gd")
const Flat := preload("res://flat_figure.gd")
const THUMB := 88
const LOADING := 2             # small pictures read at a time

signal listed(msg: Dictionary)          # a part of a list: {source, dir, list: [{p, n, d}], first, last}
signal status(text: String)             # how an upload goes ("" = done)

static var instance: Node

var send: Callable
var gm := false
var uploader: AssetUpload
var _done: Callable
var _thumbs := {}              # path -> Texture2D, or null while it is read or can't be
var _reading := 0


func _ready() -> void:
	instance = self
	uploader = AssetUpload.new()
	uploader.send = func(m): send.call(m)
	uploader.status.connect(func(t: String): status.emit(t))
	uploader.saved.connect(func(_kind, _name, path: String, _item):
		status.emit("")
		if _done.is_valid():
			_done.call(path))
	add_child(uploader)


func _exit_tree() -> void:
	if instance == self:
		instance = null


# Another server: nothing of the last one's.
func reset() -> void:
	_thumbs.clear()
	uploader.reset()


# What the lists can show: source -> name.
func sources() -> Dictionary:
	if gm:
		return {"uploads": "Uploaded pictures", "actors": "Pictures of Foundry's actors", "folder": "Foundry's files", "library": "Library"}
	return {"uploads": "My pictures"}


func ask(source: String, dir := "") -> void:
	if source != "library":
		send.call({"type": "pictures-list", "source": source, "dir": dir})
		return
	var list := []
	var all := Textures.library()
	for id in all:
		if not all[id]["hidden"]:
			list.append({"p": AssetCache.FOLDER + "/" + str(all[id]["key"]), "n": Textures.label(id)})
	list.sort_custom(func(a, b): return str(a["n"]).naturalnocasecmp_to(str(b["n"])) < 0)
	listed.emit({"source": source, "dir": "", "list": list, "first": true, "last": true})


# Picks a file on this computer (or takes this one) and sends it; done gets its path in Foundry.
# kind: "handout", "splash" = kept as large as it is (asset_upload.gd KINDS).
func upload(done: Callable, file := "", kind := "picture") -> void:
	if uploader.busy():
		status.emit("Still sending the last picture ...")
		return
	_done = done
	if file == "":
		uploader.pick(kind)
	else:
		uploader.add(kind, [file])


# What a picture is called in the lists.
static func label(path: String) -> String:
	var n := path.uri_decode().get_file().get_basename()
	var tail := n.get_slice("-", n.get_slice_count("-") - 1)
	if path.contains("foundry3d-pictures/") and tail.length() == 8 and tail.is_valid_hex_number():
		n = n.left(-9)  # (what keeps two files of one name apart)
	return n


# A small copy for the lists, or null: it is being fetched, or can't be shown.
func thumb(path: String) -> Texture2D:
	if _thumbs.get(path) != null:
		return _thumbs[path]
	var ac = AssetCache.instance
	var key := Flat.key(path)
	if _thumbs.has(path) or ac == null or key == "":
		return null
	if not ac.missing([key]).is_empty():
		_thumbs[path] = null
		if not ac.ensure([key], func(): _thumbs.erase(path)):
			_thumbs.erase(path)
		return null
	if _reading >= LOADING:
		return null
	_thumbs[path] = null
	var file: String = ac.local_path(key)
	if file == "":
		_thumbs.erase(path)
		return null
	_reading += 1
	WorkerThreadPool.add_task(func():
		var img := Flat.read(FileAccess.get_file_as_bytes(file), THUMB)
		_have.call_deferred(path, img))
	return null


func _have(path: String, img: Image) -> void:
	_reading -= 1
	if img != null:
		_thumbs[path] = ImageTexture.create_from_image(img)
