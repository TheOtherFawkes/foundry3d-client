extends Node
# "From my computer...": picks pictures (textures) or sound files on this computer
# and sends them to the rules bot in 30 KB pieces, one file after the other, while
# everything else goes on. The bot saves them in Foundry's data folder
# (foundry3d-textures/ or foundry3d-sounds/), where every player's game downloads
# them from. A file that can't be used is noted (failures), and the next one goes on.

signal saved(kind: String, name: String, path: String, item: Dictionary)  # item: see _queue
signal status(text: String)
signal changed                          # how far it is; what failed

const CHUNK := 30000
const MAX_BYTES := 256 * 1024 * 1024    # rules-bot/bot.js MAX_ASSET_BYTES
const ANSWER_WAIT := 330.0              # seconds for Foundry to save a file (the bot gives up after 300)
const PICTURES := ["png", "jpg", "jpeg", "webp", "bmp", "svg"]
const KINDS := {
	"texture": ["*.png, *.jpg, *.jpeg, *.webp ; Pictures"],
	"handout": ["*.png, *.jpg, *.jpeg, *.webp ; Pictures"],  # to show to players (dm_handouts.gd), as it is
	"splash": ["*.png, *.jpg, *.jpeg, *.webp ; Pictures"],   # behind the log-in screens (dm_splash.gd)
	"sound": ["*.ogg, *.mp3, *.wav ; Sounds"],
	"picture": ["*.png, *.jpg, *.jpeg, *.webp, *.bmp, *.svg ; Pictures"],  # of characters, from anybody (pictures.gd)
}

var send: Callable      # set by the DM layer: sends a message to the rules bot
var link                # foundry_link (send-buffer pacing), may be null
var failures: Array = []  # of this batch: [file name, why]
var _dialog: FileDialog
var _pick := []         # [kind, target] of the open dialog
var _queue: Array = []  # {kind, file, target: what it is for (shared by files picked together)}; the first is on its way
var _count := 0         # files in this batch, and how many of them are through
var _done := 0
var _kind := ""         # of this batch
var _bytes := PackedByteArray()
var _at := 0            # bytes sent of the first one; -1 = not begun
var _name := ""
var _upload_id := ""
var _waited := 0.0      # since its last piece went out
var _again := false     # it is sent a second time


func busy() -> bool:
	return not _queue.is_empty()


func kind() -> String:
	return _kind


# Opens the file picker for a kind (KINDS). Sounds: any number of files at once.
func pick(what: String, target := {}) -> void:
	_pick = [what, target]
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.use_native_dialog = true
		_dialog.file_selected.connect(func(f: String): add(_pick[0], [f], _pick[1]))
		_dialog.files_selected.connect(func(f: PackedStringArray): add(_pick[0], f, _pick[1]))
		add_child(_dialog)
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES if what == "sound" else FileDialog.FILE_MODE_OPEN_FILE
	_dialog.title = {"texture": "Pick a picture to use as a texture", "sound": "Pick sound files"}.get(what, "Pick a picture")
	_dialog.filters = PackedStringArray(KINDS[what])
	_dialog.popup_centered_ratio(0.6)


# Sends these files; of folders, everything in them that fits.
func add(what: String, list: Array, target := {}) -> void:
	var all: Array = []
	for f in list:
		if DirAccess.dir_exists_absolute(f):
			_look_in(f, what, all)
		else:
			all.append(f)
	if _queue.is_empty():
		forget()
	_kind = what
	all.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	for f in all:
		_queue.append({"kind": what, "file": f, "target": target})
	_count += all.size()
	if all.is_empty():
		status.emit("There are no files in there that can be used.")
	elif _count > 1:
		status.emit("%d files are on their way to Foundry." % _count)
	changed.emit()


func _look_in(dir: String, what: String, out: Array) -> void:
	for f in DirAccess.get_files_at(dir):
		if f.get_extension().to_lower() in _fitting(what):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		if not DirAccess.open(dir).is_link(d):  # (a link can lead back up)
			_look_in(dir.path_join(d), what, out)


static func _fitting(what: String) -> Array:
	return {"texture": ["png", "jpg", "jpeg", "webp"], "handout": ["png", "jpg", "jpeg", "webp"], "splash": ["png", "jpg", "jpeg", "webp"], "sound": ["ogg", "mp3", "wav"]}.get(what, PICTURES)


func forget() -> void:
	failures.clear()
	_count = 0
	_done = 0
	changed.emit()


# Leaves out what isn't sent yet.
func cancel() -> void:
	_queue.clear()
	_clear()
	failures.clear()
	status.emit("Upload cancelled. %d of %d files are in Foundry." % [_done, _count])
	changed.emit()


# The connection was lost and is back: the file that was on its way goes once more from the beginning.
func restart() -> void:
	_clear()


# Another server: nothing of the last one's.
func reset() -> void:
	_queue.clear()
	_clear()
	forget()


func _clear() -> void:
	_bytes = PackedByteArray()
	_at = -1
	_name = ""
	_upload_id = ""
	_again = false


# 0 to 1, of the whole batch.
func part() -> float:
	return (_done + (float(maxi(_at, 0)) / maxi(_bytes.size(), 1) if busy() else 0.0)) / maxi(_count, 1)


func report() -> String:
	var out := ""
	if busy():
		out = "Uploading %d of %d: %s" % [_done + 1, _count, str(_queue[0]["file"]).get_file()]
	elif not failures.is_empty():
		out = "%d of %d files are in Foundry." % [_count - failures.size(), _count]
	for f in failures:
		out += "\nNot uploaded: %s (%s)" % f
	return out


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
	out = out.strip_edges().left(120)
	if out == "" or out.contains(".."):
		out = "file"
	return out + "." + ext


# Reads the first file; "" or why it can't be used.
func _begin() -> String:
	var what: String = _queue[0]["kind"]
	var file: String = _queue[0]["file"]
	if not file.get_extension().to_lower() in _fitting(what):
		return "only %s files can be used here" % ", ".join(_fitting(what))
	var f := FileAccess.open(file, FileAccess.READ)
	if f == null:
		return "it can't be read"
	if f.get_length() > MAX_BYTES:
		return "it is too big, 256 MB at most"
	_bytes = f.get_buffer(f.get_length())
	if _bytes.is_empty():
		return "it is empty"
	_name = clean_name(file)
	if what == "picture":
		# Sent the size it is shown in, as PNG: whatever kind of file it was, everybody can read it.
		var img: Image = load("res://flat_figure.gd").read(_bytes)
		if img == null:
			return "that picture can't be read, or is empty"
		_bytes = img.save_png_to_buffer()
		_name = "%s-%s.png" % [_name.get_basename(), FileAccess.get_md5(file).left(8)]  # two files of one name stay two
	_at = 0
	_waited = 0.0
	_upload_id = str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	return ""


func _next() -> void:
	_queue.pop_front()
	_done += 1
	_clear()
	if _queue.is_empty() and _count > 1:
		status.emit(report() if not failures.is_empty() else "All %d files are in Foundry." % _count)
	changed.emit()


func _fail(why: String) -> void:
	var file: String = str(_queue[0]["file"]).get_file()
	failures.append([file, why])
	if _count == 1:
		status.emit("%s wasn't uploaded: %s" % [file, why])
	_next()


# The bot saved it (message "asset-saved").
func on_saved(msg: Dictionary) -> void:
	if _queue.is_empty() or _upload_id == "" or str(msg.get("uploadId", "")) != _upload_id:
		return
	var item: Dictionary = _queue[0]
	_next()
	saved.emit(str(item["kind"]), str(msg.get("path", "")).get_file(), str(msg.get("path", "")), item)


# It couldn't be saved ("asset-failed").
func on_failed(msg: Dictionary) -> void:
	if _queue.is_empty() or _upload_id == "" or str(msg.get("uploadId", "")) != _upload_id:
		return
	var why := str(msg.get("message", ""))
	if why.contains("got lost") and not _again:
		_clear()
		_again = true  # the rules bot was started anew, say: once more from the beginning
		return
	_fail(why)


func _process(delta: float) -> void:
	if _queue.is_empty() or not send.is_valid() or (link != null and link.lost):
		return
	if _at < 0 or _name == "":
		var why := _begin()
		if why != "":
			_fail(why)
		return
	if _at >= _bytes.size():
		_waited += delta
		if _waited > ANSWER_WAIT:
			_fail("Foundry didn't answer")
		return
	# One piece at a time, so the connection's send buffer never overflows.
	if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > 0:
		return
	send.call({"type": "asset-chunk", "uploadId": _upload_id, "kind": _queue[0]["kind"], "name": _name, "index": _at / CHUNK,
		"total": ceili(float(_bytes.size()) / CHUNK), "data": Marshalls.raw_to_base64(_bytes.slice(_at, _at + CHUNK))})
	_at = mini(_at + CHUNK, _bytes.size())
	if _count == 1:
		status.emit("Sending %s ... %d%%" % [_name, int(100.0 * part())] if _at < _bytes.size() else "Saving %s in Foundry ..." % _name)
	changed.emit()
