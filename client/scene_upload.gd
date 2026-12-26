extends Node
# File > Save (and Show to players) send the scene to the rules bot in 30 KB
# pieces ("scene-chunk"), one piece at a time. Godot sends at most 64 KB per
# message (WebSocketPeer.outbound_buffer_size); a bigger scene sent in one
# message was refused before it left this computer, so nothing was saved and
# nothing said so. The bot puts the pieces together, answers "scene-received",
# then saves the scene as before ("scene-saved" with the same uploadId), or
# answers with an error. Pieces pass through Foundry, which hands them to every
# client; players ignore them (to: "bot").

signal progress(scene_name: String, percent: int)
signal failed(scene_name: String, reason: String)

const CHUNK := 30000                  # bytes; base64 makes it 40 KB, under 64 KB
const MAX_BYTES := 256 * 1024 * 1024  # a safety limit only (rules-bot/bot.js MAX_SCENE_BYTES)
const ANSWER_WAIT := 60.0             # seconds for the bot to confirm the last piece
const SAVE_WAIT := 330.0              # seconds for it to store the scene (it gives Foundry 300)
const STALL_WAIT := 60.0              # seconds the connection may refuse to take the next piece

var send: Callable      # set by the DM layer: sends a message to the rules bot
var link                # foundry_link (send-buffer pacing), may be null
var _sending: Array = []   # scenes still going out: {name, id, pieces, total}; the first is sent now
var _waiting := {}         # uploadId -> {name, left}: every piece sent, waiting for the bot
var _stall := 0.0


# Queues a scene (json: the text of {"scene", "logic"}) and returns its upload
# id, or "" when it is empty or over the safety limit. A newer save of the same
# name replaces one still waiting to go out.
func save(scene_name: String, json: String) -> String:
	var bytes := json.to_utf8_buffer()
	if bytes.is_empty() or bytes.size() > MAX_BYTES:
		return ""
	var pieces: Array = []
	var i := 0
	while i < bytes.size():
		pieces.append(bytes.slice(i, mini(i + CHUNK, bytes.size())))
		i += CHUNK
	var keep: Array = []
	for job in _sending:
		if str(job["name"]) != scene_name:
			keep.append(job)
	_sending = keep
	var id := str(Time.get_ticks_msec()) + "-" + str(randi() % 100000)
	_sending.append({"name": scene_name, "id": id, "pieces": pieces, "total": pieces.size()})
	return id


# The bot has every piece ("scene-received"): now it stores the scene in Foundry.
func on_received(upload_id: String) -> void:
	if _waiting.has(upload_id):
		_waiting[upload_id]["left"] = SAVE_WAIT


# The bot saved it ("scene-saved").
func on_saved(upload_id: String) -> void:
	_waiting.erase(upload_id)


# A scene has another name now: what is on its way to it goes by that. (Pieces already sent: bot.js nowCalled.)
func renamed(was: String, now: String) -> void:
	for job in _sending + _waiting.values():
		if str(job["name"]) == was:
			job["name"] = now


# The bot answered with an error: stop sending and waiting.
func cancel_all() -> void:
	_sending.clear()
	_waiting.clear()
	_stall = 0.0


func _process(delta: float) -> void:
	for id in _waiting.keys():
		var w: Dictionary = _waiting[id]
		w["left"] = float(w["left"]) - delta
		if float(w["left"]) <= 0.0:
			_waiting.erase(id)
			failed.emit(str(w["name"]), "The rules bot didn't answer. Check that it is running and connected to Foundry.")
	if _sending.is_empty() or not send.is_valid() or (link != null and link.lost):
		_stall = 0.0
		return
	# One piece at a time, so the connection's send buffer never overflows.
	if link != null and link.has_method("outbound_buffered") and link.outbound_buffered() > 0:
		_stall += delta
		if _stall >= STALL_WAIT:
			var stuck: Dictionary = _sending[0]
			cancel_all()
			failed.emit(str(stuck["name"]), "The connection to Foundry stopped taking data.")
		return
	_stall = 0.0
	var job: Dictionary = _sending[0]
	var pieces: Array = job["pieces"]
	var total: int = job["total"]
	var index := total - pieces.size()
	var piece: PackedByteArray = pieces.pop_front()
	send.call({"type": "scene-chunk", "uploadId": job["id"], "name": job["name"],
		"index": index, "total": total, "data": Marshalls.raw_to_base64(piece)})
	if pieces.is_empty():
		_sending.pop_front()
		_waiting[job["id"]] = {"name": job["name"], "left": ANSWER_WAIT}
	progress.emit(str(job["name"]), int(100.0 * (index + 1) / total))
