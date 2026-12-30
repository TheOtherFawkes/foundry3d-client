extends "res://tests/ground_check.gd"
# How long very large land takes to generate and build, the longest stop of the picture and the memory:
#   godot --headless --path client res://tests/big_land_bench.tscn -- --land=500 --then=100 --after=20
# --after: seconds after which the second one is generated while the first is still being built (0 = when it stands).
#   -- --soak=30 --seed=1     thirty maps broken off at random moments, by undo, redo, Stop or the next one

const Gen := preload("res://dungeon_gen.gd")


func _arg(name: String, or_else: float) -> float:
	var prefix := "--" + name + "="
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length()).to_float()
	return or_else


func _say(what: String) -> void:
	print(Time.get_ticks_msec() / 1000.0, " ", what, " ", OS.get_static_memory_usage() / 1048576, "MB ", dm.view.props.size(), " objects")


func _made(land: float) -> void:
	dm.generator._apply(Gen.PRESETS["Forest"].merged({"land": land}, true))
	_say("generate %d" % land)
	var t := Time.get_ticks_msec()
	dm.generator._generate()
	_say("the call came back after %d ms" % (Time.get_ticks_msec() - t))


func _watch(seconds: float) -> void:
	var from := Time.get_ticks_msec()
	var last := from
	var longest := 0
	var told := from
	var calm := 0
	while true:
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		longest = maxi(longest, now - last)
		if now - last > 400:
			_say("the picture stood still for %d ms" % (now - last))
		last = now
		if now - told >= 5000:
			_say("building")
			told = now
		if not dm.view.scene_loading and not dm.generator._reading:
			calm += 1
		else:
			calm = 0
		if calm > 30 or (seconds > 0.0 and now - from > seconds * 1000.0):
			break
	_say("watched, longest stop %d ms" % longest)


func _soak(times: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(_arg("seed", 1.0))
	var presets: Array = Gen.PRESETS.keys().filter(func(k): return Gen.PRESETS[k].get("kind", "rooms") != "building")
	for i in times:
		var name: String = str(presets[rng.randi_range(0, presets.size() - 1)])
		var o: Dictionary = Gen.PRESETS[name].duplicate(true)
		if o.has("land"):
			o["land"] = [60.0, 100.0, 200.0, 400.0][rng.randi_range(0, 3)]
		else:
			o["rooms"] = rng.randi_range(4, 60)
		o["trees"] = rng.randf_range(1.0, 4.0)
		o["clutter"] = rng.randf()
		o["seed"] = i
		dm.generator._apply(o)
		dm.generator._seed.value = i
		_say("%d %s" % [i, name])
		dm.generator._generate()
		if rng.randf() < 0.5:
			await _wait(rng.randi_range(1, 60))
		else:
			await _watch(rng.randf_range(0.2, 12.0))
		match rng.randi_range(0, 6):
			0:
				_say("undo")
				dm.undo_step(false)
			1:
				_say("undo, redo")
				dm.undo_step(false)
				dm.undo_step(true)
			2:
				pass
			3:
				await _watch(0.0)
			_:
				if dm.view.load_stop.is_valid():
					_say("stop")
					dm.view.load_stop.call()
		await _wait(rng.randi_range(1, 20))
	await _watch(0.0)
	_say("soaked")


func _check() -> void:
	if _arg("soak", 0.0) > 0.0:
		await _soak(int(_arg("soak", 0.0)))
		return
	_made(_arg("land", 500.0))
	await _watch(_arg("after", 0.0))
	if _arg("then", 0.0) > 0.0:
		_made(_arg("then", 0.0))
		await _watch(0.0)
	_say("undo")
	dm.undo_step(false)
	await _watch(0.0)
	_say("redo")
	dm.undo_step(true)
	await _watch(0.0)
	ok("the scene stands", dm.view.props.size() > 100, dm.view.props.size())
