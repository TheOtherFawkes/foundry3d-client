extends Node
# Logs into a Foundry server without a browser, the way Foundry's own join page
# does, then keeps Foundry's Socket.IO connection open to exchange messages with
# the rules bot (through the "foundry3d" module). No extra ports are needed.
#
# Steps: GET /join (session cookie) -> socket asks "getJoinData" (user list)
#        -> POST /join (log in) -> new socket with the logged-in session.
#
# This speaks Foundry's unofficial connection protocol, so a Foundry update can
# break it. The places most likely to change are marked "FOUNDRY PROTOCOL".

signal users_received(users: Array)   # [{id, name, active, gm}]
signal world_known(world: Dictionary)   # {id, background}: before users_received
signal logged_in(user_id: String)
signal module_message(data: Dictionary)
signal failed(message: String)
signal disconnected
signal not_sent                      # a message was too big for Foundry's server

const DebugLog := preload("res://debug_log.gd")
const MODULE_EVENT := "module.foundry3d"
const GAMEMASTER_ROLE := 4
const MOST := 900000                # bytes in one message
const FIRST_TRY_TIMEOUT := 6.0      # seconds for guessing https before trying http

var base_url := ""
var session := "":
	set(v):
		session = v
		DebugLog.hide(v)  # (nothing private in the log)
var user_id := ""

var _ws: WebSocketPeer = null
var _mode := ""          # "users" while reading the user list, "game" once logged in
var _was_open := false
var _next_ack := 1
var _acks := {}          # ack id -> Callable
var _last_in := ""       # type of the last message received and sent, for the log when the connection drops
var _last_out := ""
var lost := false        # set by main: the connection was lost and we go back in; what is sent in pieces waits
var _login := []         # [id, name, password] we got in with, for going back in
var _again := false      # going back in with the session we had
var _http: HTTPRequest = null
var gms := {}            # user id -> Gamemaster or Assistant (the bot may be either), from the user list
var _has_list := false   # any user list was received from this server
var _no_list := false    # server never gave a user list: believe senders as before
var _bot := ""           # the rules bot's user, known from its messages: ours go only to it
var _told := false       # this server says who sent a message
var _looking := false   # the user list is being read again; what came meanwhile: _held
var _held: Array = []
var _looked := 0         # when the user list was last read again (_look_again)
var _looker: Node = null
var _part := {}          # a message that comes in pieces: {id, n: how many are here, data}
var _said := {}          # what the log was told already
var _silence := 0.0      # seconds without anything from the server
var doubt := false       # set by main: the rules bot is silent too, so a missing ping is enough
var _ping_max := 60.0
var _silence_max := 60.0 # more than that, and nobody is there any more (the server says how often it is heard)


# ---------------- Public ----------------

func fetch_users(url_text: String) -> void:
	close()
	gms = {}
	_has_list = false
	_no_list = false
	_looked = 0
	var raw := url_text.strip_edges()
	session = ""
	user_id = ""
	if raw == "" or has_scheme(raw):
		base_url = _normalize(raw)
		DebugLog.hide_server(base_url)
		_get_join(func(): _open_socket("users"))
		return
	# No scheme typed: try https first with a short limit, then fall back to http.
	base_url = _normalize(raw, "https://")
	DebugLog.hide_server(base_url)
	_get_join(func(): _open_socket("users"), FIRST_TRY_TIMEOUT, func():
		base_url = _normalize(raw, "http://")
		DebugLog.hide_server(base_url)
		_get_join(func(): _open_socket("users")))


# The join page, which gives us a session.
func _get_join(then: Callable, timeout := 30.0, fallback = null) -> void:
	var http := _new_http()
	http.timeout = timeout
	http.max_redirects = 0
	var try_next := func() -> bool:
		if fallback is Callable:
			fallback.call()
			return true
		return false
	http.request_completed.connect(func(result, code, headers, _body):
		http.queue_free()
		if _http != http:
			return
		if result != HTTPRequest.RESULT_SUCCESS:
			if not try_next.call():
				failed.emit("Could not reach " + base_url + ". Check the address.")
			return
		if code >= 300 and code < 400:
			failed.emit("No game world is running on that Foundry server. Launch the world first.")
			return
		if code != 200:
			if not try_next.call():
				failed.emit("That address answered with error %d. Is it a Foundry server?" % code)
			return
		var s := _session_from(headers)
		if s == "":
			if not try_next.call():
				failed.emit("That address didn't behave like a Foundry server (no session).")
			return
		session = s
		then.call())
	if http.request(base_url + "/join") != OK:
		http.queue_free()
		if not try_next.call():
			failed.emit("Could not start connecting to " + base_url + ".")


# After a lost connection: back in with the session we had, or (fresh) by logging in anew, as
# the server forgets its sessions when it is restarted. Ends with logged_in, failed or disconnected.
func log_in_again(fresh: bool) -> void:
	close()
	if fresh:
		session = ""
		_get_join(func(): login.callv(_login))
	else:
		_again = true
		_open_socket("game")


func can_log_in_again() -> bool:
	return not _login.is_empty()


# `id` may be empty when Foundry didn't send a user list and the player typed a name.
func login(id: String, user_name: String, password: String) -> void:
	close()
	_login = [id, user_name, password]
	DebugLog.hide_user(user_name)
	DebugLog.hide(password)
	# FOUNDRY PROTOCOL: the join form's fields. v14 posts username + userId;
	# older builds used userid. All are sent so every build finds the user.
	var fields := {"action": "join", "username": user_name, "password": password}
	if id != "":
		fields["userId"] = id
		fields["userid"] = id
	var body := JSON.stringify(fields)
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"Cookie: session=" + session,
		"Origin: " + base_url,
	])
	var http := _new_http()
	http.request_completed.connect(func(result, code, resp_headers, resp_body):
		http.queue_free()
		if result != HTTPRequest.RESULT_SUCCESS:
			failed.emit("Lost contact with the Foundry server while logging in.")
			return
		var data = JSON.parse_string(resp_body.get_string_from_utf8())
		var ok: bool = code == 200 and data is Dictionary and str(data.get("status", "")) == "success"
		if not ok:
			var msg := "Login failed. Check the password."
			if data is Dictionary and data.has("message"):
				msg = "Login failed: " + str(data["message"])
			failed.emit(msg)
			return
		# Foundry 14.371+ gives a new session cookie on login; older builds keep the old one.
		var fresh := _session_from(resp_headers)
		if fresh != "":
			session = fresh
		_open_socket("game"))
	if http.request(base_url + "/join", headers, HTTPClient.METHOD_POST, body) != OK:
		failed.emit("Could not send the login.")


func send_module(data: Dictionary) -> void:
	_last_out = str(data.get("type", ""))
	if _last_out == "join":
		_bot = ""  # it may be another user by now
	if _bot != "":
		_emit(MODULE_EVENT, [data, {"recipients": [_bot]}])
	else:
		_emit(MODULE_EVENT, [data])


# Whether what we send now goes to the rules bot alone.
func knows_bot() -> bool:
	return _bot != ""


# Another connection for the same user and login, which isn't open yet.
func twin() -> Node:
	var o: Node = (get_script() as GDScript).new()
	o.base_url = base_url
	o.session = session
	o.gms = gms.duplicate()
	o._has_list = _has_list or not gms.is_empty()
	o._no_list = _no_list
	o._login = _login.duplicate()
	return o


# Whether the server itself was heard within the time in which it always says something.
func server_heard() -> bool:
	return _ws != null and _was_open and _silence < _ping_max


# Bytes still waiting to go out (big uploads are sent a piece at a time).
func outbound_buffered() -> int:
	return _ws.get_current_outbound_buffered_amount() if _ws != null else 0


func close() -> void:
	if _ws != null:
		_ws.close()
	_ws = null
	_mode = ""
	_was_open = false
	_again = false
	_acks.clear()
	_bot = ""
	_told = false
	_looking = false
	_held = []
	if is_instance_valid(_looker):
		_looker.close()
		_looker.queue_free()
	_looker = null
	if is_instance_valid(_http):
		_http.cancel_request()
		_http.queue_free()
	_http = null


# ---------------- Socket.IO over WebSocket ----------------

func _open_socket(mode: String) -> void:
	_mode = mode
	_was_open = false
	_silence = 0.0
	_last_in = ""
	_last_out = ""
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 4 * 1024 * 1024  # the default (64 KB) drops the connection on a bigger message
	_ws.outbound_buffer_size = 4 * 1024 * 1024  # (with the default a bigger message was never sent, without a word)
	# FOUNDRY PROTOCOL: v14 reads the session from the cookie, v13 from the query.
	_ws.handshake_headers = PackedStringArray([
		"Cookie: session=" + session,
		"Origin: " + base_url,
	])
	var ws_url := base_url.replace("https://", "wss://").replace("http://", "ws://")
	ws_url += "/socket.io/?EIO=4&transport=websocket&session=" + session.uri_encode()
	if _ws.connect_to_url(ws_url) != OK:
		_ws = null
		failed.emit("Could not open Foundry's connection.")


func _process(delta: float) -> void:
	if _ws == null:
		return
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		_was_open = true
		_silence += minf(delta, 1.0)  # (a frame that took long says nothing about the server)
		if _silence > (_silence_max if not doubt else _ping_max):
			print("Foundry connection: nothing came for %d seconds" % int(_silence))
			_ws.close()
			_ws = null
			_ended(_mode, true)
			return
		while _ws != null and _ws.get_available_packet_count() > 0:
			_silence = 0.0
			_on_packet(_ws.get_packet().get_string_from_utf8())
	elif state == WebSocketPeer.STATE_CLOSED:
		var mode := _mode
		var had_opened := _was_open
		print("Foundry connection closed: code %d, reason '%s', last message received '%s', last sent '%s'" % [
				_ws.get_close_code(), _ws.get_close_reason(), _last_in, _last_out])
		_ws = null
		_ended(mode, had_opened)


func _ended(mode: String, had_opened: bool) -> void:
	_mode = ""
	_again = false
	if mode == "game" and had_opened:
		disconnected.emit()
	elif mode == "users" and had_opened:
		failed.emit("Foundry closed the connection before sending its user list.")
	elif not had_opened:
		failed.emit("Foundry refused the connection.")


func _on_packet(text: String) -> void:
	if text.begins_with("0"):          # Engine.IO open -> join the default namespace
		var info = JSON.parse_string(text.substr(1))
		if info is Dictionary and float(info.get("pingInterval", 0)) > 0.0:
			_silence_max = (float(info["pingInterval"]) + float(info.get("pingTimeout", 20000))) / 1000.0 + 10.0
			_ping_max = float(info["pingInterval"]) / 1000.0 + 5.0
		_ws.send_text("40")
	elif text == "2":                  # Engine.IO ping -> pong
		_ws.send_text("3")
	elif text.begins_with("40"):       # namespace joined
		if _mode == "users":
			# FOUNDRY PROTOCOL: the join page asks for its user list like this.
			_emit("getJoinData", [], func(args: Array): _on_join_data(args))
			# If Foundry never answers, let the player type their name instead.
			var ws_now := _ws
			get_tree().create_timer(8.0).timeout.connect(func():
				if _ws == ws_now and _mode == "users":
					close()
					users_received.emit([]))
	elif text.begins_with("44"):       # connect error
		failed.emit("Foundry refused the connection: " + text.substr(2))
	elif text.begins_with("42"):       # event from the server
		var arr = _parse_array(text.substr(2))
		if arr is Array and arr.size() > 0:
			_on_event(str(arr[0]), arr.slice(1))
	elif text.begins_with("43"):       # answer to one of our requests
		var rest := text.substr(2)
		var digits := ""
		while rest.length() > 0 and rest[0] >= "0" and rest[0] <= "9":
			digits += rest[0]
			rest = rest.substr(1)
		var args = JSON.parse_string(rest)
		var id := int(digits)
		if _acks.has(id):
			var cb: Callable = _acks[id]
			_acks.erase(id)
			cb.call(args if args is Array else [])


func _on_event(event_name: String, args: Array) -> void:
	_last_in = event_name
	if event_name == "session" and _mode == "game":
		# FOUNDRY PROTOCOL: a logged-in socket is told its user id here.
		var info = args[0] if args.size() > 0 else null
		var id := ""
		if info is Dictionary and info.get("userId") != null:
			id = str(info["userId"])
		if id == "" and _again:
			log_in_again(true)  # it no longer knows our session
			return
		_again = false
		if id == "":
			failed.emit("Foundry didn't accept the login on the connection. Try again.")
			close()
			return
		user_id = id
		logged_in.emit(user_id)
	elif event_name == MODULE_EVENT and args.size() > 0 and args[0] is Dictionary:
		_last_in = str(args[0].get("type", ""))
		if _is_from_bot(args):
			var msg = args[0] if _last_in != "part" else _joined_part(args[0])
			if msg is Dictionary:
				_last_in = str(msg.get("type", ""))
				module_message.emit(msg)


# What is too long for one message comes in pieces, one after the other (rules-bot/bot.js emit).
func _joined_part(p: Dictionary) -> Variant:
	var id := str(p.get("id", ""))
	if int(p.get("i", 0)) == 0:
		_part = {"id": id, "n": 0, "data": PackedByteArray()}
	if _part.get("id", "") != id or int(p.get("i", 0)) != _part["n"]:
		_part = {}  # the beginning is missing (we just came in)
		return null
	_part["data"].append_array(Marshalls.base64_to_raw(str(p.get("data", ""))))
	_part["n"] += 1
	if _part["n"] < int(p.get("of", 1)):
		return null
	var text: String = _part["data"].get_string_from_utf8()
	_part = {}
	return JSON.parse_string(text)


# Only the rules bot talks to the games, and it is a Gamemaster (or Assistant) user. The other games' messages
# to the bot come by here too, if the server hands them to everyone.
# FOUNDRY PROTOCOL: the server adds the id of the user who really sent it, after everything else.
func _is_from_bot(args: Array) -> bool:
	var msg: Dictionary = args[0]
	if str(msg.get("to", "")) == "bot":
		return false
	var sender := str(args[-1]) if args.size() > 1 and args[-1] is String else ""
	if sender != "":
		_told = true
		if not _no_list and not gms.get(sender, false):
			if gms.has(sender):
				_say_once("Left out a message in the rules bot's name from user " + sender)
			_look_again(sender, args)
			return false
		if gms.get(sender, false):
			_bot = sender
	elif _told:
		_say_once("Left out a message without its sender")
		return false
	var to := str(msg.get("to", ""))
	if user_id != "" and ((to != user_id and to != "all") or (to == "all" and msg.get("not") is Array and user_id in msg["not"]) \
			or (msg.get("only") is Array and not user_id in msg["only"])):
		if not _said.has("overheard"):
			_said["overheard"] = true
			send_module({"to": "bot", "from": user_id, "type": "overheard"})
		return false
	return true


# They may have become a Gamemaster (or are a new user) since the user list was read:
# read it anew, over a connection of its own. What they said waits for it.
func _look_again(sender: String, args: Array) -> void:
	if gms.has(sender) and _looked > 0 and Time.get_ticks_msec() < _looked + 20000:
		return
	if _looking:
		if _held.size() < 1000:
			_held.append(args)
		return
	_looking = true
	_held = [args]
	var other: Node = (get_script() as GDScript).new()
	_looker = other
	add_child(other)
	var end := func(_x = null):
		if other.is_queued_for_deletion():
			return
		other.close()
		other.queue_free()
		if _looker == other:
			_looker = null
		_looking = false
		var held := _held
		_held = []
		if other.gms.is_empty():
			if not _has_list and gms.is_empty():
				_no_list = true
				_say_once("Foundry didn't send a user list; accepting messages without checking who sent them")
				for a in held:
					_on_event(MODULE_EVENT, a)
			return  # no answer: drop held messages once a list was known
		_has_list = true
		_no_list = false
		_looked = Time.get_ticks_msec()
		for id in other.gms:
			if other.gms[id] and not gms.get(id, false):
				print("User %s is a Gamemaster now" % id)
		gms = other.gms
		var retry: Array = []
		for a in held:
			var s := str(a[-1])
			if gms.get(s, false):
				_on_event(MODULE_EVENT, a)
			elif not gms.has(s) and s != sender and retry.size() < 1000:
				retry.append(a)
			else:
				_say_once("Left out a message in the rules bot's name from user " + s)
		if not retry.is_empty():
			_look_again(str(retry[0][-1]), retry[0])
			for i in range(1, retry.size()):
				if _held.size() < 1000:
					_held.append(retry[i])
	other.failed.connect(end)
	other.users_received.connect(end)
	other.fetch_users(base_url)
	var timer := Timer.new()  # (goes with it)
	other.add_child(timer)
	timer.timeout.connect(end)
	timer.start(15.0)


func _say_once(text: String) -> void:
	if not _said.has(text):
		_said[text] = true
		print(text)


func _on_join_data(args: Array) -> void:
	var data = args[0] if args.size() > 0 else null
	close()
	if not data is Dictionary:
		failed.emit("Foundry didn't send its user list.")
		return
	# FOUNDRY PROTOCOL: the world with its own log-in picture ("background").
	var world = data.get("world")
	if world is Dictionary:
		world_known.emit({"id": str(world.get("id", world.get("_id", ""))), "background": world.get("background")})
	var active_ids := []
	for a in data.get("activeUsers", []):
		active_ids.append(str(a))
	var users := []
	var new_gms := {}
	for u in data.get("users", []):
		if not u is Dictionary:
			continue
		# Gamemaster users get the DM layer instead of a character. The rules bot is
		# one too; it shows as "already logged in".
		var gm := int(u.get("role", 0)) >= GAMEMASTER_ROLE
		var id := str(u.get("_id", u.get("id", "")))
		if id == "":
			continue
		new_gms[id] = int(u.get("role", 0)) >= GAMEMASTER_ROLE - 1
		DebugLog.hide_user(str(u.get("name", "")))
		users.append({
			"id": id,
			"name": str(u.get("name", "?")),
			"active": active_ids.has(id) or bool(u.get("active", false)),
			"gm": gm,
		})
	gms = new_gms
	if not gms.is_empty():
		_has_list = true
		_no_list = false
	users_received.emit(users)


func _emit(event_name: String, args: Array, on_answer = null) -> void:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	var payload := [event_name]
	payload.append_array(args)
	var prefix := "42"
	if on_answer is Callable:
		var id := _next_ack
		_next_ack += 1
		_acks[id] = on_answer
		prefix += str(id)
	var text := prefix + JSON.stringify(payload)
	# Foundry's server cuts the connection of whoever sends more than a megabyte at once (Socket.IO's usual limit).
	if text.to_utf8_buffer().size() > MOST or _ws.send_text(text) != OK:
		push_warning("Could not send '%s' (%d characters)" % [str(args[0].get("type", "")) if args.size() > 0 and args[0] is Dictionary else event_name, text.length()])
		not_sent.emit()


# ---------------- Helpers ----------------

func _parse_array(text: String):
	# Skip an ack id if the server asks for one (digits before the JSON array).
	var i := 0
	while i < text.length() and text[i] >= "0" and text[i] <= "9":
		i += 1
	return JSON.parse_string(text.substr(i))


func _session_from(headers: PackedStringArray) -> String:
	for h in headers:
		if not h.to_lower().begins_with("set-cookie:"):
			continue
		for part in h.substr(11).split(";"):
			var p := part.strip_edges()
			if p.begins_with("session="):
				return p.substr(8)
	return ""


func _new_http() -> HTTPRequest:
	var http := HTTPRequest.new()
	http.timeout = 30.0
	add_child(http)
	_http = http
	return http


static func has_scheme(text: String) -> bool:
	var low := text.strip_edges().to_lower()
	return low.begins_with("http://") or low.begins_with("https://")


# Whether a URL is plain http to another computer (not localhost, 127.0.0.1 or ::1).
static func is_remote_http(url: String) -> bool:
	if not url.to_lower().begins_with("http://"):
		return false
	var host := url.substr(7).get_slice("/", 0).get_slice("?", 0).get_slice("#", 0)
	if host.contains("@"):
		host = host.get_slice("@", host.get_slice_count("@") - 1)
	if host.begins_with("["):
		host = host.get_slice("]", 0).substr(1)
	else:
		host = host.get_slice(":", 0)
	host = host.to_lower()
	return host != "" and not host in ["localhost", "127.0.0.1", "::1"]


# "foundry.example.com" -> "http://foundry.example.com"; drops "/join", "/game" and trailing slashes.
func _normalize(text: String, scheme := "http://") -> String:
	var t := text.strip_edges()
	if t == "":
		t = "http://localhost:30000"
	if not has_scheme(t):
		t = scheme + t
	for suffix in ["/join", "/game"]:
		if t.ends_with(suffix):
			t = t.substr(0, t.length() - suffix.length())
	while t.ends_with("/"):
		t = t.substr(0, t.length() - 1)
	return t
