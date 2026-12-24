extends Node
# Checks how the sky and the light follow the world clock (world_clock.gd, scene_sky.gd):
#   godot --headless --path client res://tests/clock_check.tscn
#   SHOTS=<folder> xvfb-run godot --audio-driver Dummy --path client res://tests/clock_check.tscn     also takes pictures

const WorldClock := preload("res://world_clock.gd")

var m
var bad := 0


func _check(what: String, ok: bool) -> void:
	print(("ok       " if ok else "PROBLEM: ") + what)
	bad += 0 if ok else 1


func _clock(hour: float, more := {}) -> void:
	var d := {"type": "clock", "t": hour * 3600.0 + 86400.0 * 3, "hours": 24, "mins": 60, "secs": 60, "run": "", "speed": 1.0, "sky": null, "light": null, "to": "all", "from": "bot"}
	d.merge(more, true)
	m._on_module_message(d)
	m.view.clock._off = 0.0


func _settle() -> void:
	for i in 4:
		await get_tree().process_frame
	while not m.view.fx.sky._asked.is_empty():
		await get_tree().process_frame
	for i in 4:
		await get_tree().process_frame


func _lum() -> float:
	return m.view.env.ambient_light_color.get_luminance()


func _ready() -> void:
	m = load("res://main.gd").new()
	add_child(m)
	await _settle()
	var v = m.view
	if OS.get_environment("SHOTS") != "":
		for l in m.get_children():
			if l is CanvasLayer:
				l.visible = false
	v.visible = true
	var c = v.clock
	# Points and curves.
	_check("a curve goes through its points", is_equal_approx(WorldClock.sample([[6.0, 0.2], [12.0, 1.0]], 6.0), 0.2) and is_equal_approx(WorldClock.sample([[6.0, 0.2], [12.0, 1.0]], 12.0), 1.0))
	_check("and over midnight without a step", absf(WorldClock.sample([[6.0, 0.0], [18.0, 1.0]], 23.999) - WorldClock.sample([[6.0, 0.0], [18.0, 1.0]], 0.001)) < 0.01)
	_check("one point is a flat line", WorldClock.sample([[6.0, 0.3]], 20.0) == 0.3)
	# Scenes that don't follow it.
	v.set_sky({"k": "day"})
	await _settle()
	var fixed := _lum()
	_clock(0.0)
	await _settle()
	_check("a scene without the clock stays as it is", is_equal_approx(_lum(), fixed) and not v.to_data()["sky"].has("c"))
	# Night, dusk and day.
	v.set_sky({"k": "day", "c": 1})
	await _settle()
	_check("the scene keeps the switch", v.to_data()["sky"].get("c") == 1)
	var night := _lum()
	_check("night: %.2f of the day's light" % (night / fixed), absf(night / fixed - 0.35) < 0.02)
	_check("no sun at night", v.sun.light_energy < 0.01)
	_clock(12.0)
	await _settle()
	_check("noon is as bright as without the clock", absf(_lum() - fixed) < 0.01)
	# As a scene with the same fixed hour.
	for h in [0.0, 5.5, 6.0, 7.0, 9.0, 17.0, 18.0, 22.0]:
		v.set_sky({"k": "day", "h": h})
		await _settle()
		var was := [_lum(), v.sun.light_energy, v.sun.rotation_degrees, v.fx.sky._sky_mat.get_shader_parameter("blend")]
		v.set_sky({"k": "day", "c": 1})
		_clock(h)
		await _settle()
		_check("%s o'clock looks like the fixed hour (light %.2f / %.2f, blend %.2f / %.2f)" % [h, _lum(), was[0], v.fx.sky._sky_mat.get_shader_parameter("blend"), was[3]],
				absf(_lum() - was[0]) < (0.08 if v.fx.sky._failed.is_empty() else 0.2) and absf(v.sun.light_energy - was[1]) < 0.15 and v.sun.rotation_degrees.is_equal_approx(was[2]) and absf(v.fx.sky._sky_mat.get_shader_parameter("blend") - was[3]) < 0.1)
		if OS.get_environment("SHOTS") != "":
			await _shot("hour_%s" % h)
	# Smooth: a whole day in 20 seconds, no jump between two pictures.
	_clock(0.0, {"run": "speed", "speed": 4320.0})
	var most := 0.0
	var last := _lum()
	var at := Time.get_ticks_msec()
	var slowest := 0
	var n := 0
	var spent := 0
	while Time.get_ticks_msec() - at < 20000:
		await get_tree().process_frame
		var t0 := Time.get_ticks_usec()
		v.fx.apply_env()
		spent += Time.get_ticks_usec() - t0
		n += 1
		var t := Time.get_ticks_msec()
		slowest = maxi(slowest, t - at) if n == 1 else slowest
		most = maxf(most, absf(_lum() - last))
		last = _lum()
	_check("a day in 20 s: the largest step in the light is %.3f, one update takes %.2f ms" % [most, spent / 1000.0 / n], most < 0.06)
	# The time runs on here between two messages, and glides when it is set.
	_clock(23.99, {"run": "speed", "speed": 3600.0})
	await get_tree().create_timer(0.5).timeout
	_check("it runs on by itself, over midnight (%s)" % c.text(), c.hour() > 0.3 and c.hour() < 1.0)
	_clock(12.0)
	c._off_at = 0
	m._on_module_message({"type": "clock", "t": 20 * 3600, "run": "", "speed": 1.0, "to": "all", "from": "bot"})
	var glide: float = c.sky_hour()
	await get_tree().create_timer(1.7).timeout
	_check("set to 20:00 the sky glides there (%.1f, then %.1f)" % [glide, c.sky_hour()], glide < 13.0 and is_equal_approx(c.sky_hour(), 20.0))
	# The GM's own curves.
	_clock(0.0, {"light": [[0.0, 0.0], [12.0, 1.0]], "sky": [[0.0, 1.0]]})
	await _settle()
	_check("own curves: black at midnight under the day's sky", _lum() < 0.01 and v.fx.sky._sky_mat.get_shader_parameter("blend") == 1.0)
	v.set_sky({"k": "dark", "c": 1})
	await _settle()
	_check("the dark indoor sky doesn't change", is_equal_approx(_lum(), Color(0.6, 0.6, 0.6).get_luminance()))
	# Worlds with longer days.
	_clock(0.0, {"t": 15 * 3600, "hours": 30})
	_check("a day of 30 hours: %s is noon" % c.text(), c.text() == "15:00" and is_equal_approx(c.hour(), 12.0))
	_drag()
	print("CLOCK CHECK: %d problems" % bad)
	get_tree().quit(1 if bad else 0)


# The curve in the window: points are dragged, added and removed with the mouse.
func _drag() -> void:
	var e = load("res://day_curve.gd").new()
	e.size = Vector2(460, 130)
	e.points = [[6.0, 0.0], [12.0, 1.0], [18.0, 0.0]]
	var done := []
	e.changed.connect(func(d): done.append(d))
	var button := func(at: Vector2, which: int, down: bool):
		var ev := InputEventMouseButton.new()
		ev.position = at
		ev.button_index = which
		ev.pressed = down
		e._gui_input(ev)
	var move := func(at: Vector2):
		var ev := InputEventMouseMotion.new()
		ev.position = at
		e._gui_input(ev)
	button.call(e._place([12.0, 1.0]), MOUSE_BUTTON_LEFT, true)
	move.call(e._place([14.0, 0.5]))
	button.call(e._place([14.0, 0.5]), MOUSE_BUTTON_LEFT, false)
	_check("a point is dragged: %s" % [e.points], absf(e.points[1][0] - 14.0) < 0.1 and absf(e.points[1][1] - 0.5) < 0.02 and done == [false, true])
	button.call(e._place(e.points[1]), MOUSE_BUTTON_LEFT, true)
	move.call(e._place([23.0, 0.5]))
	button.call(e._place([23.0, 0.5]), MOUSE_BUTTON_LEFT, false)
	_check("no further than the next one", e.points[1][0] < 18.0 and e.points.size() == 3)
	button.call(e._place([3.0, 0.7]), MOUSE_BUTTON_LEFT, true)
	button.call(e._place([3.0, 0.7]), MOUSE_BUTTON_LEFT, false)
	_check("a click adds one", e.points.size() == 4 and absf(e.points[0][0] - 3.0) < 0.1 and absf(e.points[0][1] - 0.7) < 0.02)
	for i in 6:
		button.call(e._place(e.points[0]), MOUSE_BUTTON_RIGHT, true)
	_check("a right click removes one, but never the last", e.points.size() == 1)
	e.free()


func _shot(what: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS").path_join(what + ".png"))
