extends TextureRect
# The picture behind the log-in screens. Until the server is known: our own. Then the first of these
# that can be shown: the GM's (File > Log-in picture...), the one the world has in Foundry for its own
# log-in page, the game system's (the rules module's splash.jpg), our own. The rules bot keeps which
# they are in Foundry's folder foundry3d-splash/ (<world id>.json), where they can be read before
# anybody has logged in. Shown while one of `screens` is, and until the player stands in a scene (`hold`).

const Flat := preload("res://flat_figure.gd")
const OWN := preload("res://splash/default.jpg")
const LARGEST := 2560          # pixels: more isn't seen on a screen
const FOLDER := "foundry3d-splash/"

var screens: Array = []        # set by main
var hold: Callable             # also show it now? (making a character, no scene yet)
var shown := ""                # which picture it is, "" = our own
var _run := 0                  # a new server: answers of the last one don't count


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture = OWN


func _process(_delta: float) -> void:
	var on: bool = screens.any(func(p): return p.visible) or hold.is_valid() and hold.call()
	if on != visible:
		visible = on


# No server (yet).
func reset() -> void:
	_run += 1
	shown = ""
	texture = OWN


# world: {id, background} as Foundry tells everybody at its log-in page.
func find(base_url: String, world: Dictionary) -> void:
	_run += 1
	var run := _run
	var list := []
	var data = await _get_file(base_url + "/" + FOLDER + str(world.get("id", "")).uri_encode() + ".json?t=%d" % int(Time.get_unix_time_from_system()))
	var known = JSON.parse_string(data.get_string_from_utf8()) if not data.is_empty() else null
	if known is Dictionary:
		list = [known.get("picture"), world.get("background"), known.get("system")]
	else:
		list = [world.get("background")]
	for path in list:
		if not path is String or path == "":
			continue
		if run != _run:
			return
		if path == shown:
			return
		var bytes: PackedByteArray = await _get_file(address(base_url, path))
		if bytes.is_empty() or run != _run:
			continue
		var got := []
		var job := WorkerThreadPool.add_task(func():
			var img := Flat.read(bytes, LARGEST)
			got.append(img))
		while not WorkerThreadPool.is_task_completed(job):
			await get_tree().process_frame
		WorkerThreadPool.wait_for_task_completion(job)
		if got[0] != null and run == _run:
			texture = ImageTexture.create_from_image(got[0])
			shown = path
			return
	if run == _run:
		shown = ""
		texture = OWN


static func address(base_url: String, path: String) -> String:
	if path.begins_with("http://") or path.begins_with("https://"):
		return path
	return base_url + "/" + "/".join(Array(path.uri_decode().trim_prefix("/").split("/")).map(func(p): return str(p).uri_encode()))


# What is there, or nothing.
func _get_file(url: String) -> PackedByteArray:
	var http := HTTPRequest.new()
	http.timeout = 60.0
	add_child(http)
	if http.request(url) != OK:
		http.queue_free()
		return PackedByteArray()
	var r: Array = await http.request_completed
	http.queue_free()
	return r[3] if r[0] == HTTPRequest.RESULT_SUCCESS and r[1] == 200 else PackedByteArray()
