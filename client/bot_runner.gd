# Starts and stops the rules bot (rules-bot/bot.js, Node + Playwright) from inside
# the game, so the GM needs no separate terminal. Used by "Join as GM".
#
# Where things are looked for (first found wins):
#   rules-bot folder: next to the game executable, one folder up from it, or (when
#                     run from the Godot editor) beside the client/ project folder.
#   Node:             a "node" folder next to the game (the builds ship a portable Node
#                     there) or inside rules-bot, otherwise "node" on the PATH.
# The builds ship rules-bot/node_modules too; from source, the first start runs
# "npm ci". Playwright's Chromium is downloaded once per computer, automatically.
# Everything the bot prints goes to user://rules-bot.log.
extends Node

signal status(text: String)   # a line worth showing the GM
signal ready_to_join          # the bot is logged into Foundry
signal failed(message: String)
signal starting_again         # it had been in Foundry and stopped: it is started anew, until it is in again

const DebugLog := preload("res://debug_log.gd")
const Textures := preload("res://textures.gd")
const READY_TEXT := "Logged into world"

var bot_dir := ""
var node_path := ""
var _pid := -1
var _pipes: Array = []        # FileAccess pipes of the running step
var _partial := ""
var _steps: Array = []        # [[label, program, args], ...] still to run
var _step_label := ""
var _step_optional := false
var _log: FileAccess
var _last_line := ""
var _bot_ready := false
var _was_in := false          # it was in Foundry since the GM joined: from then on it is kept running
var _login := []              # url, user, password
var _again := 0               # tries since it stopped
var _again_at := 0            # msec of the next one, 0 = none

const OTHER_WORLD := 3        # its exit code when Foundry runs another world now: starting it again is no use


func running() -> bool:
	return _pid > 0 and OS.is_process_running(_pid)


# It runs, is being started, or will be started again in a moment.
func busy() -> bool:
	return running() or not _steps.is_empty() or _again_at > 0


# It has been in Foundry since it was started, and runs.
func is_in() -> bool:
	return running() and _bot_ready


# Busy with this server and login.
func busy_with(url: String, bot_user: String, bot_password: String) -> bool:
	return busy() and _login == [url, bot_user, bot_password]


# Finds Node and the bot, installs what is missing, then starts the bot with the
# given server and login (passed in environment variables, not on the command line).
func start(url: String, bot_user: String, bot_password: String) -> void:
	stop()
	_was_in = false
	_login = [url, bot_user, bot_password]
	_launch(FileAccess.WRITE)


# Starts it anew although it may still run: it says nothing any more.
func restart() -> void:
	if _login.is_empty():
		return
	stop()
	_was_in = true
	_start_later()


func _start_later() -> void:
	_again += 1
	_again_at = Time.get_ticks_msec() + mini(30, 2 + 4 * (_again - 1)) * 1000
	starting_again.emit()


func _launch(log_mode: FileAccess.ModeFlags) -> void:
	OS.unset_environment("FOUNDRY3D_URL")
	OS.unset_environment("FOUNDRY3D_BOT_USER")
	OS.unset_environment("FOUNDRY3D_BOT_PASSWORD")
	_bot_ready = false
	if bot_dir == "":
		bot_dir = _find_bot_dir()
	if bot_dir == "":
		failed.emit("Can't find the rules-bot folder. Put it next to the game (see README).")
		return
	node_path = _find_node()
	if node_path == "":
		failed.emit("Node.js is not installed. Install it from nodejs.org (or unpack a portable Node into a 'node' folder next to the game), then try again.")
		return
	_log = FileAccess.open("user://rules-bot.log", log_mode)
	if _log != null:
		_log.seek_end()
	OS.set_environment("FOUNDRY3D_CHILD", "1")
	if DebugLog.folder_path() != "":
		OS.set_environment("FOUNDRY3D_LOGS", DebugLog.folder_path().path_join("from players"))  # rules-bot/player_logs.js
	OS.set_environment("FOUNDRY3D_MODELS", ProjectSettings.globalize_path("user://models"))  # rules-bot/models.js: it reads big ones itself
	# The asset library this game has, which the bot shares with players (rules-bot/library.js).
	var roots := Textures.library_roots()
	for i in roots.size():
		if not Textures.is_cache_root(i):
			OS.set_environment("FOUNDRY3D_LIBRARY", (roots[i] as String).get_base_dir())
			break
	_steps.clear()
	if not DirAccess.dir_exists_absolute(bot_dir.path_join("node_modules/playwright")):
		_steps.append(["Installing the rules bot (first start, takes a minute) ...", _npm_program(), _npm_args(["ci", "--no-audit", "--no-fund"])])
	# Playwright's Chromium is downloaded once per computer (about a minute); later this is a quick check.
	# Not fatal: offline with the browser already there, the bot still starts.
	_steps.append(["Checking the bot's browser (the first time it downloads, about a minute) ...", node_path, [bot_dir.path_join("node_modules/playwright/cli.js"), "install", "chromium"], true])
	_steps.append(["Starting the rules bot ...", node_path, [bot_dir.path_join("bot.js")]])
	_next_step()


func stop() -> void:
	_steps.clear()
	_was_in = false
	_again = 0
	_again_at = 0
	if _pid > 0 and OS.is_process_running(_pid):
		OS.kill(_pid)
	_pid = -1
	for p in _pipes:
		if p != null:
			p.close()
	_pipes.clear()


func _exit_tree() -> void:
	stop()


func _next_step() -> void:
	var step: Array = _steps.pop_front()
	_step_label = step[0]
	_step_optional = step.size() > 3
	status.emit(_step_label)
	_write_log("> " + str(step[1]) + " " + " ".join(PackedStringArray(step[2])))
	var starting_bot: bool = step[0] == "Starting the rules bot ..."
	if starting_bot:
		OS.set_environment("FOUNDRY3D_URL", _login[0])
		OS.set_environment("FOUNDRY3D_BOT_USER", _login[1])
		OS.set_environment("FOUNDRY3D_BOT_PASSWORD", _login[2])
	var r := OS.execute_with_pipe(step[1], step[2], false)
	if starting_bot:
		OS.unset_environment("FOUNDRY3D_URL")
		OS.unset_environment("FOUNDRY3D_BOT_USER")
		OS.unset_environment("FOUNDRY3D_BOT_PASSWORD")
	if r.is_empty():
		failed.emit("Could not run " + str(step[1]) + ".")
		return
	_pid = int(r["pid"])
	_pipes = [r["stdio"], r["stderr"]]
	_partial = ""


func _process(_delta: float) -> void:
	if _pid <= 0:
		if _again_at > 0 and Time.get_ticks_msec() >= _again_at:
			_again_at = 0
			_launch(FileAccess.READ_WRITE)
		return
	for p in _pipes:
		_drain(p)
	if OS.is_process_running(_pid):
		return
	# The step ended.
	for p in _pipes:
		_drain(p)
	var code := OS.get_process_exit_code(_pid)
	_pid = -1
	for p in _pipes:
		p.close()
	_pipes.clear()
	if _steps.is_empty():
		# That was the bot itself.
		var why := _last_line if _last_line != "" else "it stopped"
		_write_log("The rules bot ended with code %d." % code)
		if _was_in and code != OTHER_WORLD:
			_start_later()
			return
		_was_in = false
		failed.emit("The rules bot stopped: " + why + " (log: " + ProjectSettings.globalize_path("user://rules-bot.log") + ")")
	elif code != 0 and not _step_optional:
		_steps.clear()
		failed.emit(_step_label.trim_suffix(" ...") + " failed: " + _last_line)
	else:
		_next_step()


func _drain(p: FileAccess) -> void:
	if p == null:
		return
	var buf := p.get_buffer(65536)
	if buf.is_empty():
		return
	_partial += buf.get_string_from_utf8()
	var lines := _partial.split("\n")
	_partial = lines[lines.size() - 1]
	for i in lines.size() - 1:
		var line := lines[i].strip_edges()
		if line == "":
			continue
		if not line.begins_with("║") and not line.begins_with("╔") and not line.begins_with("╚"):
			_last_line = line  # skip Playwright's boxed banners
		_write_log(line)
		if not _bot_ready and line.contains(READY_TEXT):
			_bot_ready = true
			_was_in = true
			_again = 0
			ready_to_join.emit()


func _write_log(line: String) -> void:
	if _log != null:
		_log.store_line(line)
		_log.flush()


func _find_bot_dir() -> String:
	var exe_dir := OS.get_executable_path().get_base_dir()
	var candidates := [exe_dir.path_join("rules-bot"), exe_dir.get_base_dir().path_join("rules-bot")]
	if OS.has_feature("editor"):
		candidates.push_front(ProjectSettings.globalize_path("res://").path_join("..").simplify_path().path_join("rules-bot"))
	for d in candidates:
		if FileAccess.file_exists(d.path_join("bot.js")):
			return d
	return ""


func _find_node() -> String:
	var exe_name := "node.exe" if OS.has_feature("windows") else "bin/node"
	for root in [OS.get_executable_path().get_base_dir().path_join("node"), bot_dir.path_join("node")]:
		var p: String = root.path_join(exe_name)
		if FileAccess.file_exists(p):
			return p
	var out := []
	if OS.execute("node", ["--version"], out, true) == 0:
		return "node"
	return ""


# npm comes with Node; on Windows it's a .cmd script, which needs cmd.exe.
func _npm_program() -> String:
	if node_path != "node":
		return node_path
	return "cmd.exe" if OS.has_feature("windows") else "npm"


func _npm_args(args: Array) -> Array:
	var a := ["--prefix", bot_dir] + args
	if node_path != "node":
		# Portable Node: use its own npm.
		var cli := node_path.get_base_dir().path_join("node_modules/npm/bin/npm-cli.js")
		if not OS.has_feature("windows"):
			cli = node_path.get_base_dir().get_base_dir().path_join("lib/node_modules/npm/bin/npm-cli.js")
		return [cli] + a
	if OS.has_feature("windows"):
		return ["/c", "npm"] + a
	return a
