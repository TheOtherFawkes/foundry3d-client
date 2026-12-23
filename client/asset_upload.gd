extends Node
# The DM's "From my computer..." buttons: pick a picture (texture) or a sound
# file on this computer; it goes to the rules bot in 30 KB pieces, and the bot
# saves it in Foundry's data folder (foundry3d-textures/ or foundry3d-sounds/),
# where every player's game downloads it from. Nothing needs uploading to
# Foundry by hand first.

signal saved(kind: String, name: String, path: String)
signal status(text: String)

const CHUNK := 30000
const MAX_BYTES := 256 * 1024 * 1024    # rules-bot/bot.js MAX_ASSET_BYTES
const PICTURES := ["png", "jpg", "jpeg", "webp", "bmp", "svg"]
const KINDS := {
	"texture": ["*.png, *.jpg, *.jpeg, *.webp ; Pictures"],
	"sound": ["*.ogg, *.mp3, *.wav ; Sounds"],
	"picture": ["*.png, *.jpg, *.jpeg, *.webp, *.bmp, *.svg ; Pictures"],  # of characters, from anybody (pictures.gd)
}

var send: Callable      # set by the DM layer: sends a message to the rules bot
var link                # foundry_link (send-buffer pacing), may be null
var purpose := ""       # what the picked file is for ("" = the panel's own tool; sound_mixer.gd sets its own)
var _dialog: FileDialog
var _kind := ""
var _pieces: Array = []
var _total := 0
var _name := ""
var _upload_id := ""


func busy() -> bool:
	return not _pieces.is_empty() or _name != ""


# Opens the file picker for a kind (KINDS).
func pick(kind: String, what_for := "") -> void:
	if busy():
		status.emit("Still sending the last file ...")
		return
	_kind = kind
	purpose = what_for
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.use_native_dialog = true
		_dialog.file_selected.connect(func(f: String): take(_kind, f))
		add_child(_dialog)
	_dialog.title = {"texture": "Pick a picture to use as a texture", "sound": "Pick a sound file"}.get(kind, "Pick a picture")
	_dialog.filters = PackedStringArray(KINDS[kind])
	_dialog.popup_centered_ratio(0.6)


# The file name Foundry will keep: letters, digits, spaces and . ( ) - _ only.
static func clean_name(file: String) -> String:
	var base := file.get_file()
	var ext := base.get_extension().to_lower()
	var stem := base.get_basename()
	var out := ""
	for ch in stem:
		var c := ch.unicode_at(0)
		var plain := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or ch in " .-_"
		out += ch if plain else "_"
	out = out.strip_edges().left(60)
	if out == "" or out.contains(".."):
		out = "file"
	return out + "." + ext


# Sends this file.
func take(kind: String, file: String) -> void:
	_kind = kind
	var ext := file.get_extension().to_lower()
	var ok_ext: Array = {"texture": ["png", "jpg", "jpeg", "webp"], "sound": ["ogg", "mp3", "wav"]}.get(_kind, PICTURES)
	if not ext in ok_ext:
		status.emit("That kind of file can't be used here (%s)." % ", ".join(ok_ext))
		return
	var bytes := FileAccess.get_file_as_bytes(file)
	if bytes.is_empty():
		status.emit("Couldn't read that file.")
		return
	_name = clean_name(file)
	if _kind == "picture":
		# Sent the size it is shown in, as PNG: whatever kind of file it was, everybody can read it.
		var img: Image = load("res://flat_figure.gd").read(bytes)
		if img == null:
			_name = ""
			status.emit("That picture can't be read, or is empty.")
			return
		bytes = img.save_png_to_buffer()
		_name = "%s-%s.png" % [_name.get_basename(), FileAccess.get_md5(file).left(8)]  # two files of one name stay two
	if bytes.size() > MAX_BYTES:
		_name = ""
		status.emit("That file is too big (256 MB at most).")
		return
	_pieces.clear()
	var i := 0
	while i < bytes.size():
		_pieces.append(bytes.slice(i, mini(i + CHUNK, bytes.size())))
		i += CHUNK
	_total = _pieces.size()
	_upload_id = str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	status.emit("Sending %s ..." % _name)


# The bot saved it (message "asset-saved").
func on_saved(msg: Dictionary) -> void:
	var n := str(msg.get("name", ""))
	if n != _name:
		return
	_name = ""
	saved.emit(str(msg.get("kind", _kind)), n, str(msg.get("path", "")))


func on_error() -> void:
	_pieces.clear()
	_name = ""


func _process(_delta: float) -> void:
	if _pieces.is_empty() or not send.is_valid():
		return
	# One piece at a time, so the connection's send buffer never overflows.
	if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > 0:
		return
	var index := _total - _pieces.size()
	var piece: PackedByteArray = _pieces.pop_front()
	send.call({"type": "asset-chunk", "uploadId": _upload_id, "kind": _kind, "name": _name,
		"index": index, "total": _total, "data": Marshalls.raw_to_base64(piece)})
	if _pieces.is_empty():
		status.emit("Saving %s in Foundry ..." % _name)
	else:
		status.emit("Sending %s ... %d%%" % [_name, int(100.0 * (index + 1) / _total)])
