extends Node
# Checks that no light wanders around the scene at night: the horizon is about as bright on every side,
# at every hour of the night, with a fixed hour and with the world clock. It looks at the picture:
#   xvfb-run -a godot --rendering-method gl_compatibility --audio-driver Dummy --path client res://tests/night_check.tscn
#   SHOTS=<folder>  keeps the pictures

var m
var bad := 0


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(480, 270)
	for i in 20:
		await get_tree().process_frame
	var v = m.view
	for c in m.get_children():
		if c is CanvasLayer:
			c.visible = false
	v.set_distance({"on": 1, "d": 500.0, "trees": 0, "hills": 0, "mountains": 0, "clouds": 0})
	for hour in [22.0, 1.0, 4.0]:
		v.set_sky({"k": "image", "t": "file:skies/Day with clouds.jpg", "h": hour})
		await _settled()
		await _around("%d:00" % int(hour))
	print("NIGHT CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _settled() -> void:
	for i in 5:
		await get_tree().process_frame
	while not m.view.fx.sky._asked.is_empty():
		await get_tree().process_frame
	for i in 5:
		await get_tree().process_frame


func _around(what: String) -> void:
	m.view.fx.dm = false
	m.view.fx.fog.from_above = func(): return false
	m.view.fx.apply_env()
	var got := []
	for i in 8:
		m.camera.far = 4000.0
		m.camera.look_at_from_position(Vector3(0, 1, 0), Vector3(0, 1.1, 0) + Vector3(0, 0.4, -5).rotated(Vector3.UP, i * TAU / 8.0))
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var dir := OS.get_environment("SHOTS")
		if dir != "":
			img.save_png(dir.path_join("night_%s_%d.png" % [what.left(2).trim_suffix(":"), i]))
		for k in 4:  # just above the horizon
			var sum := Color()
			var n := 0
			for y in range(int(img.get_height() * 0.3), int(img.get_height() * 0.48), 3):
				for x in range(k * img.get_width() / 4, (k + 1) * img.get_width() / 4, 3):
					sum += img.get_pixel(x, y)
					n += 1
			got.append(snappedf(maxf(sum.r, maxf(sum.g, sum.b)) / n, 0.001))
	var ok: bool = got.max() < got.min() * 1.35 and got.min() > 0.0
	print(("ok     " if ok else "WRONG  ") + "%s: how bright it is around the horizon, %.3f to %.3f" % [what, got.min(), got.max()])
	bad += 0 if ok else 1
