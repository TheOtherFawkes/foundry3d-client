extends Node
# Sends the log (debug_log.gd) to the GM, for players who ticked "Send error logs to the GM" (at the
# start screen or in Settings > Logs; off at first). Without the tick nothing leaves this computer.
#   - a critical error (a new script or shader error, no connection for a minute, a scene that can't
#     be loaded): only the last lines of the log, once per error, at most one message a minute
#   - when the window closes: the whole log
#   - what couldn't be sent then (a crash, no rules bot there any more): when we are in the same
#     world again
# It goes through Foundry to the rules bot alone (rules-bot/player_logs.js), which writes it on the GM's
# computer. If we have left the game when the window closes, a short connection of our own does it.
#
# Messages: log-hello -> log-ready; log-part {id, i, of, kind: "full" | "error", session, n, data} (gzip)
# -> log-got {id} or log-again {id} (a piece is missing).

const DebugLog := preload("res://debug_log.gd")
const PIECE := 30000
const FIRST_WAIT := 3000      # msec after an error, so that what follows is in it too
const NEXT_WAIT := 60000      # between two errors
const MOST_ERRORS := 20       # per session
const ANSWER := 20000         # msec for the bot to say it has all of it
const LOST_LONG := 60.0       # seconds
const CLOSE_WAIT := 6000      # msec, at most, for closing the window
const NO_BOT := 3000          # ... and if no rules bot answers

var main
var closing := false
var _world := ""              # from the user list
var _whom := ""               # the world we are logged into, as a number nobody can read an address from
var _twin: Node               # logged in as we are; opened only if the game's own connection is gone at the end
var _own: Node                # that one, open
var _ready_link: Node         # the rules bot takes logs over this connection
var _asked := 0               # msec when it was asked, 0 = not yet
var _jobs: Array = []         # {kind, session, n, text or file}; the first is on its way
var _id := ""
var _data := PackedByteArray()
var _at := -1                 # bytes sent, -1 = not begun
var _sent_at := 0
var _tries := 0
var _why := PackedStringArray()   # errors not sent yet
var _due := 0
var _errors := 0
var _lost := 0.0
var _look := 0.0


func _ready() -> void:
	DebugLog.instance.went_wrong.connect(func(why: String):
		if _why.is_empty():
			_due = maxi(_due, Time.get_ticks_msec() + FIRST_WAIT)
		if _why.size() < 20:
			_why.append(why))
	main.link.world_known.connect(func(w: Dictionary): _world = str(w.get("id", "")))
	main.link.logged_in.connect(func(_id_):
		_whom = (main.link.base_url + " " + _world).sha256_text().left(16)
		_asked = 0
		_ready_link = null
		if _twin != null:
			_twin.queue_free()
		_twin = main.link.twin()
		add_child(_twin)
		_note_whom())
	main.link.module_message.connect(_on_message)
	main.settings.changed.connect(func(key: String):
		if key == "send_logs":
			_note_whom())


func wanted() -> bool:
	return bool(main.settings.value("send_logs")) and not main.bot.running()  # (the GM's own computer: it is there already)


func _note_whom() -> void:
	if wanted():
		if _whom != "":
			DebugLog.instance.send_to(_whom)
	elif not bool(main.settings.value("send_logs")):
		DebugLog.instance.send_none()
		_jobs.clear()
		_why.clear()
		_at = -1
	else:
		DebugLog.instance.send_to("")


# The connection to use now, or null.
func _link() -> Node:
	if _own != null:
		return _own if _own.user_id != "" else null
	return main.link if main.link.user_id != "" and not main.link.lost and (main.joined or main.making) else null


func _process(delta: float) -> void:
	_lost = _lost + minf(delta, 0.5) if main.lost_panel.visible and not main.gm_alone else 0.0
	if _lost > LOST_LONG:
		_lost = -INF  # once, until it is back
		DebugLog.critical("No connection to the rules bot or Foundry for %d seconds" % int(LOST_LONG))
	if _whom == "" or not wanted():
		return
	var link := _link()
	if link == null:
		_at = -1
		_ready_link = null
		_asked = 0
		return
	var now := Time.get_ticks_msec()
	if _ready_link != link:
		if _asked == 0 or now - _asked > 30000:  # (an older rules bot never answers)
			_asked = now
			_say(link, {"type": "log-hello"})
		return
	if not _why.is_empty() and now >= _due and _errors < MOST_ERRORS and not closing:
		_errors += 1
		_due = now + NEXT_WAIT
		_jobs.append({"kind": "error", "session": DebugLog.instance.stamp, "n": _errors,
			"text": "Version %s\n%s\n\n%s" % [ProjectSettings.get_setting("application/config/version", ""), "\n".join(_why), DebugLog.instance.recent()]})
		_why.clear()
	_look -= delta
	if _look <= 0.0 and not closing:
		_look = 30.0
		for s in DebugLog.instance.unsent(_whom):
			if not _jobs.any(func(j): return j["kind"] == "full" and j["session"] == s[0]):
				_jobs.append({"kind": "full", "session": s[0], "n": 0, "file": s[1]})
	if not _jobs.is_empty():
		_send_on(link, now)


func _send_on(link: Node, now: int) -> void:
	var job: Dictionary = _jobs[0]
	if _at < 0:
		if _tries >= 3:
			_drop()
			return
		_tries += 1
		var raw: PackedByteArray = FileAccess.get_file_as_bytes(job["file"]) if job.has("file") else str(job["text"]).to_utf8_buffer()
		if raw.is_empty():
			_drop()
			return
		_data = raw.compress(FileAccess.COMPRESSION_GZIP)
		_id = "%d-%d" % [now, randi() % 100000]
		_at = 0
	if _at < _data.size():
		if link.outbound_buffered() > 0:
			return  # one piece at a time
		_say(link, {"type": "log-part", "id": _id, "i": _at / PIECE, "of": ceili(float(_data.size()) / PIECE), "kind": job["kind"],
			"session": job["session"], "n": job["n"], "data": Marshalls.raw_to_base64(_data.slice(_at, _at + PIECE))})
		_at += PIECE
		_sent_at = now
	elif now - _sent_at > ANSWER:
		_at = -1


# This one can't be sent (now).
func _drop() -> void:
	_jobs.pop_front()
	_at = -1
	_tries = 0


func _say(link: Node, data: Dictionary) -> void:
	data["to"] = "bot"
	data["from"] = link.user_id
	link.send_module(data)


func _on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"log-ready":
			var link := _link()
			if link != null and link.knows_bot():  # (else it would go to everybody)
				_ready_link = link
				_look = 0.0
		"log-got":
			if not _jobs.is_empty() and str(msg.get("id", "")) == _id:
				var job: Dictionary = _jobs[0]
				if job["kind"] == "full":
					DebugLog.instance.note_sent(job["session"])
				_drop()
		"log-again":
			if str(msg.get("id", "")) == _id:
				_at = -1
		"started":
			_ready_link = null  # another rules bot: ask it first
			_asked = 0
			_at = -1


# The window closes: the end of the log is written, and the whole of it goes to the GM, if there is
# somebody to take it within a few seconds.
func close() -> void:
	closing = true
	DebugLog.instance.finish()
	if not wanted() or _whom == "" or DebugLog.instance.log_path == "":
		return
	_jobs = [{"kind": "full", "session": DebugLog.instance.stamp, "n": 0, "file": DebugLog.instance.log_path}]
	_at = -1
	_tries = 0
	_show()
	if _link() == null:
		_own = _twin
		_own.module_message.connect(_on_message)
		_own.log_in_again(false)
	var began := Time.get_ticks_msec()
	while not _jobs.is_empty():
		var took := Time.get_ticks_msec() - began
		if took > CLOSE_WAIT or (_ready_link == null and took > NO_BOT):
			return  # it goes when we are in this world again
		await get_tree().process_frame


func _show() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 120
	add_child(layer)
	var back := ColorRect.new()
	back.color = Color(0, 0, 0, 0.7)
	back.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(back)
	var l := Label.new()
	l.text = "Sending your log to the GM ..."
	l.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	l.grow_horizontal = Control.GROW_DIRECTION_BOTH
	l.add_theme_font_size_override("font_size", 24)
	back.add_child(l)
