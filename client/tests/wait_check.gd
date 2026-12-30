extends Node
# Breaking off a load must not freeze the game: its background tasks may be waiting for the graphics card, which only
# the main thread serves (scene_warm.gd wait_for). It needs the real renderer, headless there is nothing to wait for:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/wait_check.tscn
# If it does freeze, a second thread ends the game after 20 seconds.

const SceneWarm := preload("res://scene_warm.gd")
var over := false


func _ready() -> void:
	var guard := Thread.new()
	guard.start(func():
		var from := Time.get_ticks_msec()
		while not over and Time.get_ticks_msec() - from < 20000:
			OS.delay_msec(50)
		if not over:
			print("WAIT CHECK: WRONG, frozen")
			OS.kill(OS.get_process_id()))
	await get_tree().process_frame
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	var found: Array = []
	var lock := Mutex.new()
	for i in 10:
		var warm := SceneWarm.new(load("res://scene_view.gd").new())
		warm._task = WorkerThreadPool.add_group_task(func(_k: int):
			OS.delay_msec(30)
			var size := mesh.surface_get_arrays(0).size()
			lock.lock()
			found.append(size)
			lock.unlock(), 4, 4, true)
		warm.stop()
		warm.view.free()
	over = true
	guard.wait_to_finish()
	print("WAIT CHECK: ", "all good" if found.size() == 40 else "WRONG, %d of 40" % found.size())
	get_tree().quit(0 if found.size() == 40 else 1)
