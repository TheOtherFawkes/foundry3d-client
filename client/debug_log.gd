extends Node
# The built-in debug log. Every run, GM and player, writes
#   logs/<YYYY-MM-DD_HH-MM-SS>.log in the folder the game is in: the full log, readable,
#                       in one file that a player can hand on: the session header, game events,
#                       engine errors and warnings with where they happened and the GDScript
#                       backtrace; at the end the error summary and the frame rates. If that
#                       folder can't be written to (and from source): user://game-logs/
# and a folder user://debug/<the same name>/ with the parts:
#   session.json        where the log is, how the session ended, whether it still has to go to
#                       the GM (log_sender.gd)
#   events.jsonl        the same events, one JSON object per line (for scripts)
#   errors-summary.txt  engine errors and warnings grouped by message (paths, names
#                       and numbers left out) and counted, biggest first; rewritten
#                       on quit, at scene changes (DebugLog.summary) and every
#                       SUMMARY_EVERY seconds while new errors come in
#   perf.csv            FPS, video memory, objects every PERF_EVERY seconds and
#                       whenever DebugLog.perf(reason) is called
# The newest KEEP_SESSIONS folders are kept. Past MAX_BYTES a session stops
# writing events and perf rows (the summary still updates). An error that comes again
# and again is only written the first REPEATS times, then ever more rarely, with its count.
#
# Nothing private is written: clean() takes out server addresses, the names and passwords people
# log in with (hide), session cookies and the name of this computer's user. Every line goes through it.
#
# A session that didn't end properly (a crash, or the game was killed) gets the end of its log
# at the next start, with what the engine itself last said (_mend).
#
# Engine errors arrive through a Logger (OS.add_logger, Godot 4.5+). It may be
# called from other threads, so entries are queued under a lock and written on the
# main thread; it never prints or pushes errors itself (that would loop).
# Other scripts: DebugLog.event(category, message, data, detail). detail = true
# events are written only while Settings > "Detailed debug log" is on.

const ROOT := "user://debug"
const KEEP_SESSIONS := 10
const MAX_BYTES := 50 * 1024 * 1024
const REPEATS := 10
const RECENT := 400               # lines kept at hand for the GM when something goes wrong
const ALIVE_EVERY := 5.0          # the file "running" is written anew this often ...
const DEAD_AFTER := 25            # ... and after so many seconds without, that game is gone
const LAUNCH_FILE := "user://launch.cfg"
const PERF_EVERY := 5.0
const SUMMARY_EVERY := 10.0
const MAX_QUEUE := 20000          # engine entries waiting at most (a flood drops the rest, counted)
const SESSION_NAME := "^\\d{4}-\\d{2}-\\d{2}_\\d{2}-\\d{2}-\\d{2}(_\\d+)?$"

static var instance: Node = null
static var detailed := false      # Settings: "Detailed debug log" (each model, texture ...)

signal went_wrong(why: String)    # a critical error: a new script or shader error, or critical()

static var _hidden := {}          # text in lower case -> what stands in its place
static var _hidden_rx: RegEx      # all of them
static var _users := 0
static var _rx: Array = []        # [RegEx, replacement]: addresses, cookies, home folders

var stamp := ""                   # this session's name
var folder := ""                  # this session's folder (user://debug/...)
var log_path := ""                # the full log
var beside_game := false          # it is in the game's own folder
var _state := {}                  # session.json
var _recent := PackedStringArray()
var _alive_left := 0.0
var _mend_left := 0.0
var _t0 := 0
var _log: FileAccess
var _jsonl: FileAccess
var _perf: FileAccess
var _bytes := 0
var _capped := false
var _unflushed := false
var _logger: EngineLogger
var _groups := {}                 # normalized key -> {kind, msg, at, count, examples, trace}
var _summary_dirty := false
var _perf_left := 0.0
var _summary_left := SUMMARY_EVERY
var _norm: Array = []             # [RegEx, replacement]


# Receives the engine's errors, warnings and printed lines (any thread).
class EngineLogger extends Logger:
	var lock := Mutex.new()
	var queue: Array = []
	var dropped := 0

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
		var trace := PackedStringArray()
		for bt in script_backtraces:
			if bt == null:
				continue
			for i in bt.get_frame_count():
				trace.append("%s (%s:%d)" % [bt.get_frame_function(i), bt.get_frame_file(i), bt.get_frame_line(i)])
		var kind: String = ["error", "warning", "script error", "shader error"][clampi(error_type, 0, 3)]
		_add({"kind": kind, "msg": rationale if rationale != "" else code, "code": code,
			"at": "%s (%s:%d)" % [function, file, line], "trace": trace})

	func _log_message(message: String, error: bool) -> void:
		_add({"kind": "stderr" if error else "print", "msg": message.strip_edges()})

	func _add(e: Dictionary) -> void:
		lock.lock()
		if queue.size() < MAX_QUEUE:
			queue.append(e)
		else:
			dropped += 1
		lock.unlock()

	func take() -> Array:
		lock.lock()
		var out := queue
		queue = []
		if dropped > 0:
			out.append({"kind": "print", "msg": "(debug log: %d engine messages dropped, too many at once)" % dropped})
			dropped = 0
		lock.unlock()
		return out


# ------------------------------------------------------------ for other scripts

# One event: category (scene, model, download, bot ...), a short message, extra data.
static func event(cat: String, msg: String, data := {}, detail := false) -> void:
	if instance != null and (not detail or detailed):
		instance._event(cat, msg, data)


# A perf.csv row now (reason: "scene loaded", "quit" ...).
static func perf(reason: String) -> void:
	if instance != null:
		instance._perf_row(reason)


# Rewrites errors-summary.txt now (scene changes call this).
static func summary() -> void:
	if instance != null:
		instance._take_engine()
		instance._write_summary()


# Something the game can't get over by itself. Written, and sent to the GM if the player wants that.
static func critical(why: String) -> void:
	if instance != null:
		instance._event("critical", why, {})
		instance.went_wrong.emit(why)


# The folder with the full logs, as the system's file manager understands it, or "".
static func folder_path() -> String:
	return ProjectSettings.globalize_path(instance.log_path).get_base_dir() if instance != null and instance.log_path != "" else ""


# ------------------------------------------------------------ nothing private

# From now on this text never gets into the log.
static func hide(text: String, shown := "<hidden>") -> void:
	text = text.strip_edges()
	var key := text.to_lower()
	if text == "" or _hidden.has(key):
		return
	_hidden[key] = shown
	var all := _hidden.keys()
	all.sort_custom(func(a, b): return a.length() > b.length())
	_hidden_rx = RegEx.create_from_string("(?i)(?<![\\p{L}\\p{N}])(?:%s)(?![\\p{L}\\p{N}])" % "|".join(all.map(_escaped)))


# The name of a Foundry user.
static func hide_user(user: String) -> void:
	if user.strip_edges() != "" and not _hidden.has(user.strip_edges().to_lower()):
		_users += 1
		hide(user, "<user %d>" % _users)


# A server's address, as it is typed or used.
static func hide_server(url: String) -> void:
	var host := url.strip_edges().get_slice("://", 1) if url.contains("://") else url.strip_edges()
	host = host.get_slice("/", 0).get_slice("@", host.get_slice("/", 0).get_slice_count("@") - 1)
	hide(host, "<server>")
	if not host.begins_with("["):
		hide(host.get_slice(":", 0), "<server>")
	else:
		hide(host.get_slice("]", 0).trim_prefix("["), "<server>")


static func _escaped(text: String) -> String:
	var out := ""
	for ch in text:
		var c := ch.unicode_at(0)
		out += ch if c > 127 or c < 33 or (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) else "\\" + ch
	return out


# code: a place in the code, where no names of people can be.
static func clean(text: String, code := false) -> String:
	if _rx.is_empty():
		var home := OS.get_environment("USERPROFILE" if OS.has_feature("windows") else "HOME")
		if home.length() > 3:
			_rx.append([RegEx.create_from_string("(?i)" + "[\\\\/]+".join(Array(home.replace("\\", "/").split("/")).map(_escaped))), "<home>"])
		for p in [
			["((?:/home/|/Users/|[A-Za-z]:[\\\\/]+Users[\\\\/]+))[^\\\\/\\s\"']+", "$1<me>"],
			["(?i)((?:https?|wss?)://)[^\\s/\"'<>\\\\)]+", "$1<server>"],
			["(?i)\\b(session|password|token)=[^\\s;&\"'<>)]+", "$1=<hidden>"],
			["(?<![\\w.])\\d{1,3}(?:\\.\\d{1,3}){3}(?::\\d+)?(?![\\w.])", "<address>"],
		]:
			_rx.append([RegEx.create_from_string(p[0]), p[1]])
	for r in _rx:
		text = (r[0] as RegEx).sub(text, r[1], true)
	if code or _hidden_rx == null:
		return text
	var out := ""
	var at := 0
	for m in _hidden_rx.search_all(text):
		out += text.substr(at, m.get_start() - at) + str(_hidden.get(m.get_string().to_lower(), "<hidden>"))
		at = m.get_end()
	return out + text.substr(at)


# What this computer remembers of servers and logins (main.gd).
func _hide_known() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(LAUNCH_FILE) != OK:
		return
	hide_server(str(cfg.get_value("last", "url", "")))
	var urls = cfg.get_value("last", "urls", [])
	for u in (urls if urls is Array else []):
		hide_server(str(u))
	for s in cfg.get_sections():
		if s.begins_with("server "):
			hide_server(s.trim_prefix("server "))
			for k in cfg.get_section_keys(s):
				if k.ends_with("password"):
					hide(str(cfg.get_value(s, k)))
				else:
					hide_user(str(cfg.get_value(s, k)))


# ------------------------------------------------------------ session

func _enter_tree() -> void:
	instance = self
	_t0 = Time.get_ticks_msec()
	_setup_norm()
	_hide_known()
	_open_session()
	_logger = EngineLogger.new()
	OS.add_logger(_logger)
	_header()
	_perf_row("start")
	print("Debug log " + stamp)  # (so that the engine's own log of this session can be found: _mend)


func _exit_tree() -> void:
	finish()
	if instance == self:
		instance = null


# The end of this session's log. Nothing is written after it.
func finish() -> void:
	if _logger == null:
		return
	_take_engine()
	_perf_row("quit")
	_event("session", "end", {})
	_write_summary()
	OS.remove_logger(_logger)
	_logger = null
	for f in [_log, _jsonl, _perf]:
		if f != null:
			f.close()
	_log = null
	_jsonl = null
	_perf = null
	if folder == "":
		return
	_complete(log_path, folder)
	_state["ended"] = true
	_save_state(folder, _state)
	DirAccess.remove_absolute(folder.path_join("running"))


func _open_session() -> void:
	DirAccess.make_dir_recursive_absolute(ROOT)
	var name := Time.get_datetime_string_from_system(false, true).replace(":", "-").replace(" ", "_")
	var path := ROOT.path_join(name)
	var n := 2
	while DirAccess.dir_exists_absolute(path):
		path = ROOT.path_join("%s_%d" % [name, n])
		n += 1
	if DirAccess.make_dir_recursive_absolute(path) != OK:
		return  # no folder: the game runs on without a debug log
	folder = path
	stamp = path.get_file()
	_alive()
	_open_log()
	_state = {"log": log_path, "ended": false, "for": "", "sent": false}
	_save_state(folder, _state)
	_mend()
	_prune_old()
	_jsonl = FileAccess.open(folder.path_join("events.jsonl"), FileAccess.WRITE)
	_perf = FileAccess.open(folder.path_join("perf.csv"), FileAccess.WRITE)
	_write(_perf, "seconds,reason,fps,video_mem_mb,texture_mem_mb,buffer_mem_mb,static_mem_mb,objects,resources,nodes,orphan_nodes,draw_calls,primitives,process_ms,physics_ms")


func _open_log() -> void:
	var dirs := ["user://game-logs"]
	if not OS.has_feature("editor"):
		dirs.push_front(OS.get_executable_path().get_base_dir().path_join("logs"))
	for d in dirs:
		if DirAccess.make_dir_recursive_absolute(d) != OK and not DirAccess.dir_exists_absolute(d):
			continue
		log_path = d.path_join(stamp + ".log")
		var n := 2
		while FileAccess.file_exists(log_path):  # (somebody else's, who plays from the same folder)
			log_path = d.path_join("%s_%d.log" % [stamp, n])
			n += 1
		_log = FileAccess.open(log_path, FileAccess.WRITE)
		if _log != null:
			beside_game = not d.begins_with("user://")
			return
	log_path = ""


func _alive() -> void:
	var f := FileAccess.open(folder.path_join("running"), FileAccess.WRITE)
	if f != null:
		f.store_string(str(int(Time.get_unix_time_from_system())))


static func _save_state(dir: String, state: Dictionary) -> void:
	var f := FileAccess.open(dir.path_join("session.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(state))


static func _read_state(dir: String) -> Dictionary:
	var s = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("session.json"))) if FileAccess.file_exists(dir.path_join("session.json")) else null
	return s if s is Dictionary else {}


# The sessions before this one, oldest first.
func _older() -> Array:
	var re := RegEx.create_from_string(SESSION_NAME)
	var out: Array = []
	for s in DirAccess.get_directories_at(ROOT):
		if re.search(s) != null and s != stamp:
			out.append(s)
	out.sort()
	return out


# The summary and the frame rates go to the end of the log, so that one file has everything.
static func _complete(path: String, dir: String, more := "") -> void:
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if path != "" else null
	if f == null:
		return
	f.seek_end()
	f.store_string(more)
	for part in [["errors-summary.txt", "Errors and warnings"], ["perf.csv", "Frame rate and memory"]]:
		var text := FileAccess.get_file_as_string(dir.path_join(part[0])) if FileAccess.file_exists(dir.path_join(part[0])) else ""
		if text != "":
			f.store_string("\n==== %s ====\n%s" % [part[1], text])


# Sessions that never ended: the game crashed or was killed. (Another one may still be running.)
func _mend() -> void:
	for s in _older():
		var dir := ROOT.path_join(s)
		var state := _read_state(dir)
		if state.is_empty() or bool(state.get("ended", false)):
			continue
		if Time.get_unix_time_from_system() - float(FileAccess.get_file_as_string(dir.path_join("running"))) < DEAD_AFTER:
			continue
		var more := "\n==== The game stopped without closing: it crashed or was killed ====\n"
		for g in DirAccess.get_files_at("user://logs"):
			var text := FileAccess.get_file_as_string("user://logs".path_join(g))
			if text.contains("Debug log %s\n" % s) or text.contains("Debug log %s\r" % s):
				more += "The last the engine said:\n%s\n" % clean(text.right(20000))
		_complete(str(state.get("log", "")), dir, more)
		state["ended"] = true
		state["crashed"] = true
		_save_state(dir, state)
		_event("session", "an earlier one stopped without closing", {"session": s})


# ------------------------------------------------------------ for the GM (log_sender.gd)

# whom: the world this log goes to when the game closes, "" = to nobody.
func send_to(whom: String) -> void:
	if folder != "" and str(_state.get("for", "")) != whom:
		_state["for"] = whom
		_save_state(folder, _state)


# The player doesn't want it any more: nothing waits to be sent.
func send_none() -> void:
	send_to("")
	for s in _older():
		var state := _read_state(ROOT.path_join(s))
		if str(state.get("for", "")) != "":
			state["for"] = ""
			_save_state(ROOT.path_join(s), state)


# Earlier sessions whose log never got to this world's GM: [name, path of the log].
func unsent(whom: String) -> Array:
	var out: Array = []
	for s in _older():
		var state := _read_state(ROOT.path_join(s))
		if str(state.get("for", "")) == whom and bool(state.get("ended", false)) and not bool(state.get("sent", false)) \
				and FileAccess.file_exists(str(state.get("log", ""))):
			out.append([s, str(state["log"])])
	return out


func note_sent(session: String) -> void:
	var state := _state if session == stamp else _read_state(ROOT.path_join(session))
	state["sent"] = true
	_save_state(ROOT.path_join(session), state)


# The last of the log.
func recent() -> String:
	_take_engine()
	return "\n".join(_recent) + "\n"


# Only the newest KEEP_SESSIONS sessions stay (only folders named like one are touched).
func _prune_old() -> void:
	var names := _older()
	while names.size() >= KEEP_SESSIONS:
		var old := ROOT.path_join(names.pop_front())
		var its := str(_read_state(old).get("log", ""))
		if its.get_extension() == "log" and FileAccess.file_exists(its):
			DirAccess.remove_absolute(its)
		_remove_dir(old)


static func _remove_dir(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for s in d.get_directories():
		_remove_dir(path.path_join(s))
	DirAccess.remove_absolute(path)


func _header() -> void:
	var v := Engine.get_version_info()
	_event("session", "start", {
		"version": str(ProjectSettings.get_setting("application/config/version", "")),
		"folder": ProjectSettings.globalize_path(folder),
		"engine": str(v.get("string", "")),
		"os": "%s %s" % [OS.get_name(), OS.get_version()],
		"gpu": "%s (%s)" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_vendor()],
		"renderer": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		"build": "editor" if OS.has_feature("editor") else ("debug" if OS.is_debug_build() else "release"),
		"call_stacks": bool(ProjectSettings.get_setting("debug/settings/gdscript/always_track_call_stacks", false)),
		"executable": OS.get_executable_path(),
		"game_from": Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(OS.get_executable_path()), true),
		"screen": str(DisplayServer.screen_get_size()),
	})


# ------------------------------------------------------------ writing

func _process(delta: float) -> void:
	if _logger == null:
		return
	_take_engine()
	_alive_left -= delta
	if _alive_left <= 0.0 and folder != "":
		_alive_left = ALIVE_EVERY
		_alive()
	_mend_left += delta
	if _mend_left > 40.0:  # (whoever seemed to run at our start and doesn't)
		_mend_left = 0.0
		_mend()
	_perf_left -= delta
	if _perf_left <= 0.0:
		_perf_left = PERF_EVERY
		_perf_row("every %ds" % int(PERF_EVERY))
	_summary_left -= delta
	if _summary_left <= 0.0:
		_summary_left = SUMMARY_EVERY
		if _summary_dirty:
			_write_summary()
	if _unflushed:
		_unflushed = false
		for f in [_log, _jsonl, _perf]:
			if f != null:
				f.flush()


func _write(f: FileAccess, line: String) -> void:
	if f == null:
		return
	f.store_line(line)
	_bytes += line.to_utf8_buffer().size() + 1
	_unflushed = true


func _put(line: String) -> void:
	_write(_log, line)
	_recent.append(line)
	if _recent.size() > RECENT * 2:
		_recent = _recent.slice(RECENT)


func _seconds() -> float:
	return (Time.get_ticks_msec() - _t0) / 1000.0


func _event(cat: String, msg: String, data: Dictionary, trace := PackedStringArray()) -> void:
	if _capped:
		return
	var t := _seconds()
	var line := "[%9.3f] %-12s %s" % [t, cat, msg]
	if not data.is_empty():
		line += "  " + JSON.stringify(data)
	_put(clean(line))
	for fr in trace:
		_put("              at " + clean(fr, true))
	var j := {"t": snappedf(t, 0.001), "cat": cat, "msg": msg}
	if not data.is_empty():
		j["data"] = data
	if not trace.is_empty():
		j["trace"] = Array(trace)
	_write(_jsonl, clean(JSON.stringify(j)))
	if _bytes > MAX_BYTES:
		_capped = true
		if _log != null:
			_log.store_line("[%9.3f] debug log reached %d MB: no more events this session (errors-summary.txt still updates)" % [t, MAX_BYTES / 1048576])


func _take_engine() -> void:
	if _logger == null:
		return
	for e in _logger.take():
		var kind: String = e["kind"]
		if kind == "print" or kind == "stderr":
			if str(e["msg"]) != "":
				_event(kind, str(e["msg"]), {})
			continue
		var trace: PackedStringArray = e["trace"]
		var msg := clean(str(e["msg"]))
		var norm := _normalize(msg)
		var key: String = kind + "|" + norm + "|" + str(e["at"])
		if not _groups.has(key):
			_groups[key] = {"kind": kind, "msg": norm, "at": clean(str(e["at"]), true), "count": 0, "examples": [], "trace": trace,
				"first": snappedf(_seconds(), 0.001)}
		var g: Dictionary = _groups[key]
		g["count"] = int(g["count"]) + 1
		var n: int = g["count"]
		if n <= REPEATS:
			_event(kind, msg, {"at": e["at"]}, trace)
		elif n & (n - 1) == 0:
			_event(kind, msg, {"at": e["at"], "times": n})
		if (g["examples"] as Array).size() < 3 and not (g["examples"] as Array).has(msg):
			(g["examples"] as Array).append(msg)
		if n == 1 and kind in ["script error", "shader error"]:
			went_wrong.emit("%s: %s" % [kind, msg])
		_summary_dirty = true


func _perf_row(reason: String) -> void:
	if _capped or _perf == null:
		return
	var row := PackedStringArray([
		"%.1f" % _seconds(), reason.replace(",", ";"),
		"%.0f" % Performance.get_monitor(Performance.TIME_FPS),
		_mb(Performance.RENDER_VIDEO_MEM_USED), _mb(Performance.RENDER_TEXTURE_MEM_USED),
		_mb(Performance.RENDER_BUFFER_MEM_USED), _mb(Performance.MEMORY_STATIC),
		str(int(Performance.get_monitor(Performance.OBJECT_COUNT))),
		str(int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))),
		str(int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))),
		str(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))),
		str(int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))),
		str(int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))),
		"%.2f" % (Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0),  # (scripts and scene; the graphics card is not in it)
		"%.2f" % (Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0),
	])
	_write(_perf, ",".join(row))


func _mb(monitor: int) -> String:
	return "%.1f" % (Performance.get_monitor(monitor) / 1048576.0)


# ------------------------------------------------------------ error summary

func _setup_norm() -> void:
	for p in [
		["(res|user)://[^\\s'\",)]+", "<path>"],
		["(?<![\\w])/[^\\s'\",)]*", "<path>"],
		["[A-Za-z]:\\\\[^\\s'\",)]+", "<path>"],
		["'[^']*'", "'…'"],
		["\"[^\"]*\"", "\"…\""],
		["<[A-Za-z_][A-Za-z0-9_]*#-?\\d+>", "<object>"],
		["\\b0x[0-9a-fA-F]+\\b", "<hex>"],
		["-?\\b\\d+(\\.\\d+)?\\b", "<n>"],
	]:
		_norm.append([RegEx.create_from_string(p[0]), p[1]])


func _normalize(s: String) -> String:
	for r in _norm:
		s = (r[0] as RegEx).sub(s, str(r[1]), true)
	return s.strip_edges()


func _write_summary() -> void:
	_summary_dirty = false
	if folder == "":
		return
	var f := FileAccess.open(folder.path_join("errors-summary.txt"), FileAccess.WRITE)
	if f == null:
		return
	var list: Array = _groups.values()
	list.sort_custom(func(a, b): return int(a["count"]) > int(b["count"]))
	var total := 0
	for g in list:
		total += int(g["count"])
	f.store_line("Engine errors and warnings this session: %d, in %d groups (written %s, %.0f s in)" % [
		total, list.size(), Time.get_datetime_string_from_system(false, true), _seconds()])
	f.store_line("Grouped by message with paths, names and numbers left out; biggest first.")
	f.store_line("")
	for i in list.size():
		var g: Dictionary = list[i]
		f.store_line("#%d  %d x  %s  (first at %.1f s)" % [i + 1, int(g["count"]), g["kind"], float(g["first"])])
		f.store_line("    message: " + str(g["msg"]))
		f.store_line("    at:      " + str(g["at"]))
		for ex in g["examples"]:
			f.store_line("    e.g.     " + str(ex))
		var trace: PackedStringArray = g["trace"]
		for k in mini(trace.size(), 8):
			f.store_line("    script:  " + clean(trace[k], true))
		f.store_line("")
	f.close()
