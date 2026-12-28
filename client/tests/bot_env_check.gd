extends Node

const BotRunner := preload("res://bot_runner.gd")
const VARS := ["FOUNDRY3D_URL", "FOUNDRY3D_BOT_USER", "FOUNDRY3D_BOT_PASSWORD"]

var runner: Node
var test_dir := ""
var bot_starts := 0
var bad := false
var deadline := 0


func _ready() -> void:
	test_dir = ProjectSettings.globalize_path("user://bot-env-check")
	DirAccess.make_dir_recursive_absolute(test_dir.path_join("node_modules/playwright"))
	_write_fake_files()
	OS.set_environment(VARS[0], "stale-url")
	OS.set_environment(VARS[1], "stale-user")
	OS.set_environment(VARS[2], "stale-password")
	runner = BotRunner.new()
	runner.bot_dir = test_dir
	runner.node_path = "node"
	runner.ready_to_join.connect(_on_ready_to_join)
	runner.failed.connect(func(message: String): _wrong("runner failed: " + message))
	add_child(runner)
	runner.start("test-url", "test-user", "test-password")
	deadline = Time.get_ticks_msec() + 20000


func _process(_delta: float) -> void:
	if Time.get_ticks_msec() > deadline:
		_wrong("timed out waiting for bot launches")
		_finish()
		return
	if bot_starts == 1 and FileAccess.file_exists(test_dir.path_join("cli-seen.txt")):
		_check_cli()
		if _game_has_no_login_env():
			_ok("game has no login environment after bot launch")
		else:
			_wrong("game retained login environment after bot launch")
		runner.restart()
		bot_starts = 10
	elif bot_starts == 2:
		_check_bot_records(2)
		_finish()


func _on_ready_to_join() -> void:
	if bot_starts == 0:
		bot_starts = 1
	elif bot_starts == 10:
		bot_starts = 2


func _check_cli() -> void:
	var f := FileAccess.open(test_dir.path_join("cli-seen.txt"), FileAccess.READ)
	if f == null or f.get_as_text().strip_edges() != "no|no|no":
		_wrong("Playwright cli.js saw a login environment variable")
	else:
		_ok("Playwright cli.js saw none of the login variables")
	DirAccess.remove_absolute(test_dir.path_join("cli-seen.txt"))


func _check_bot_records(count: int) -> void:
	var f := FileAccess.open(test_dir.path_join("bot-seen.txt"), FileAccess.READ)
	var lines: PackedStringArray = []
	if f != null:
		lines = f.get_as_text().strip_edges().split("\n")
	if lines.size() != count:
		_wrong("expected %d bot environment records, got %d" % [count, lines.size()])
		return
	for line in lines:
		if line != "yes|yes|yes":
			_wrong("bot.js did not see all three login variables")
			return
	_ok("bot.js saw all three login variables after start and restart")


func _game_has_no_login_env() -> bool:
	for name in VARS:
		if OS.has_environment(name):
			return false
	return true


func _write_fake_files() -> void:
	var cli_path := test_dir.path_join("node_modules/playwright/cli.js")
	var bot_path := test_dir.path_join("bot.js")
	var cli := FileAccess.open(cli_path, FileAccess.WRITE)
	cli.store_string("const fs=require('fs');const p=require('path');const names=%s;fs.writeFileSync(p.resolve(__dirname,'../../cli-seen.txt'),names.map(n=>process.env[n]?'yes':'no').join('|')+'\\n');\n" % var_to_str(VARS))
	var bot := FileAccess.open(bot_path, FileAccess.WRITE)
	bot.store_string("const fs=require('fs');const path=require('path');const names=%s;fs.appendFileSync(path.join(__dirname,'bot-seen.txt'),names.map(n=>process.env[n]?'yes':'no').join('|')+'\\n');console.log('Logged into world');setInterval(()=>{},1000);\n" % var_to_str(VARS))


func _ok(message: String) -> void:
	print("ok " + message)


func _wrong(message: String) -> void:
	bad = true
	print("WRONG " + message)


func _finish() -> void:
	runner.stop()
	runner.queue_free()
	get_tree().quit(1 if bad else 0)
