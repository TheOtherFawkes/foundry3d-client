extends Node
# The built-in debug log. Every run, GM and player, writes a session folder
# user://debug/<YYYY-MM-DD_HH-MM-SS>/ with:
#   events.log          readable: the session header, game events, engine errors
#                       and warnings with where they happened and the GDScript backtrace
#   events.jsonl        the same events, one JSON object per line (for scripts)
#   errors-summary.txt  engine errors and warnings grouped by message (paths, names
#                       and numbers left out) and counted, biggest first; rewritten
#                       on quit, at scene changes (DebugLog.summary) and every
#                       SUMMARY_EVERY seconds while new errors come in
#   perf.csv            FPS, video memory, objects every PERF_EVERY seconds and
#                       whenever DebugLog.perf(reason) is called
# The newest KEEP_SESSIONS folders are kept. Past MAX_BYTES a session stops
# writing events and perf rows (the summary still updates).
#
# Engine errors arrive through a Logger (OS.add_logger, Godot 4.5+). It may be
# called from other threads, so entries are queued under a lock and written on the
# main thread; it never prints or pushes errors itself (that would loop).
# Other scripts: DebugLog.event(category, message, data, detail). detail = true
# events are written only while Settings > "Detailed debug log" is on.

const ROOT := "user://debug"
const KEEP_SESSIONS := 10
const MAX_BYTES := 50 * 1024 * 1024
const PERF_EVERY := 5.0
const SUMMARY_EVERY := 10.0
const MAX_QUEUE := 20000          # engine entries waiting at most (a flood drops the rest, counted)
const SESSION_NAME := "^\\d{4}-\\d{2}-\\d{2}_\\d{2}-\\d{2}-\\d{2}(_\\d+)?$"

static var instance: Node = null
static var detailed := false      # Settings: "Detailed debug log" (each model, texture ...)

var folder := ""                  # this session's folder (user://debug/...)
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


# The session folder as a path the system's file manager understands, or "".
static func folder_path() -> String:
	return ProjectSettings.globalize_path(instance.folder) if instance != null and instance.folder != "" else ""


# ------------------------------------------------------------ session

func _enter_tree() -> void:
	instance = self
	_t0 = Time.get_ticks_msec()
	_setup_norm()
	_open_session()
	_logger = EngineLogger.new()
	OS.add_logger(_logger)
	_header()
	_perf_row("start")


func _exit_tree() -> void:
	_take_engine()
	_perf_row("quit")
	_event("session", "end", {})
	_write_summary()
	if _logger != null:
		OS.remove_logger(_logger)
		_logger = null
	for f in [_log, _jsonl, _perf]:
		if f != null:
			f.close()
	_log = null
	_jsonl = null
	_perf = null
	if instance == self:
		instance = null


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
	_prune_old()
	_log = FileAccess.open(folder.path_join("events.log"), FileAccess.WRITE)
	_jsonl = FileAccess.open(folder.path_join("events.jsonl"), FileAccess.WRITE)
	_perf = FileAccess.open(folder.path_join("perf.csv"), FileAccess.WRITE)
	_write(_perf, "seconds,reason,fps,video_mem_mb,texture_mem_mb,buffer_mem_mb,static_mem_mb,objects,resources,nodes,orphan_nodes,draw_calls")


# Only the newest KEEP_SESSIONS session folders stay (only folders named like one are touched).
func _prune_old() -> void:
	var d := DirAccess.open(ROOT)
	if d == null:
		return
	var re := RegEx.create_from_string(SESSION_NAME)
	var names: Array = []
	for s in d.get_directories():
		if re.search(s) != null:
			names.append(s)
	names.sort()
	while names.size() > KEEP_SESSIONS:
		var old: String = names.pop_front()
		if ROOT.path_join(old) != folder:
			_remove_dir(ROOT.path_join(old))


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
		"folder": ProjectSettings.globalize_path(folder),
		"engine": str(v.get("string", "")),
		"os": "%s %s" % [OS.get_name(), OS.get_version()],
		"gpu": "%s (%s)" % [RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_vendor()],
		"renderer": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		"build": "editor" if OS.has_feature("editor") else ("debug" if OS.is_debug_build() else "release"),
		"call_stacks": bool(ProjectSettings.get_setting("debug/settings/gdscript/always_track_call_stacks", false)),
		"executable": OS.get_executable_path(),
		"screen": str(DisplayServer.screen_get_size()),
	})


# ------------------------------------------------------------ writing

func _process(delta: float) -> void:
	_take_engine()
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


func _seconds() -> float:
	return (Time.get_ticks_msec() - _t0) / 1000.0


func _event(cat: String, msg: String, data: Dictionary, trace := PackedStringArray()) -> void:
	if _capped:
		return
	var t := _seconds()
	var line := "[%9.3f] %-12s %s" % [t, cat, msg]
	if not data.is_empty():
		line += "  " + JSON.stringify(data)
	_write(_log, line)
	for fr in trace:
		_write(_log, "              at " + fr)
	var j := {"t": snappedf(t, 0.001), "cat": cat, "msg": msg}
	if not data.is_empty():
		j["data"] = data
	if not trace.is_empty():
		j["trace"] = Array(trace)
	_write(_jsonl, JSON.stringify(j))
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
		_event(kind, str(e["msg"]), {"at": e["at"]}, trace)
		var norm := _normalize(str(e["msg"]))
		var key: String = kind + "|" + norm + "|" + str(e["at"])
		if not _groups.has(key):
			_groups[key] = {"kind": kind, "msg": norm, "at": e["at"], "count": 0, "examples": [], "trace": trace,
				"first": snappedf(_seconds(), 0.001)}
		var g: Dictionary = _groups[key]
		g["count"] = int(g["count"]) + 1
		if (g["examples"] as Array).size() < 3 and not (g["examples"] as Array).has(e["msg"]):
			(g["examples"] as Array).append(e["msg"])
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
			f.store_line("    script:  " + trace[k])
		f.store_line("")
	f.close()
