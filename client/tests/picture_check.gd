extends "res://tests/ground_check.gd"
# Checks pictures as scenery (needs a screen; SHOTS=<folder> for pictures):
#   xvfb-run -a godot --path client res://tests/picture_check.tscn

const Pic := preload("res://picture_piece.gd")
var shots := OS.get_environment("SHOTS")


func _shot(called: String) -> void:
	if shots != "":
		await _wait(20)
		get_viewport().get_texture().get_image().save_png(shots.path_join("pic_" + called + ".png"))


func _aim(at_: Vector3, yaw: float, pitch: float, zoom: float) -> void:
	dm.focus = at_
	dm.cam_yaw = yaw
	dm.cam_pitch = pitch
	dm.zoom = zoom
	dm._update_camera()
	await _wait(4)


# A click of the tool at p of the world; the new object's id or -1.
func _put(p: Vector3) -> int:
	var had: int = dm.view.next_prop
	var at_: Vector2 = dm.camera.unproject_position(p)
	dm._update_preview(at_)
	dm.effect_placed = false
	dm.undo_mark("Place")
	dm._object_click(p, false, at_)
	dm.undo_commit()
	await _wait(3)
	return had if dm.view.next_prop > had else -1


func _front(id: int) -> Vector3:
	return -(dm.view.props[id]["node"] as Node3D).global_basis.z.normalized()


func _check() -> void:
	var v = dm.view
	var ui = dm.pictures_ui
	dm._set_edit_mode(true)
	v.apply_data(v.to_data(), v.to_data().merged({"rooms": [{"p": [[-4, -4], [4, -4], [4, 4], [-4, 4]], "h": 3.0, "roof": 0}]}, true))
	await _wait(10)
	var trees: Array = Pic.Textures.library_ids().filter(func(i): return i.contains("Horror_Stain"))
	print("       pictures: ", trees.slice(0, 6))
	ok("the far views are there", Pic.Textures.library().has("file:backdrops/Trees.png"))
	await _aim(Vector3(0, 0, -1), 0.0, 1.0, 14.0)
	dm._on_texture_picked("bricks")
	dm._set_tool("pictures")
	ok("nothing is placed before one is picked", await _put(Vector3(0, 0, 2)) < 0)
	ui.use(trees[0] if not trees.is_empty() else "bricks")
	ui.height.value = 2.0
	var a: int = await _put(Vector3(0, 0, 2))
	ok("stands and faces the GM", a >= 0 and _front(a).dot(Vector3.BACK) > 0.99, v.props.get(a))
	dm.mount_pick.select(2)  # (of the Objects tool)
	var b: int = await _put(Vector3(-3, 0, 2))
	dm.mount_pick.select(0)
	ok("the Objects tool's surface side doesn't count", b >= 0 and not v.props[b].has("m"), v.props.get(b))
	v.remove_prop(b)
	ok("as high as set", a >= 0 and absf(float(v.props[a]["size"]) * 1.5 - 2.0) < 0.01)
	ok("one walks through it", a >= 0 and not v.blocks(a))
	var w: int = await _put(Vector3(1.5, 1.2, -4))
	ok("on a wall it hangs flat, the right way up", w >= 0 and _front(w).dot(Vector3.BACK) > 0.99 and (v.props[w]["node"] as Node3D).global_basis.y.y > 0.0, v.props.get(w))
	ui.lies.select(1)
	var f: int = await _put(Vector3(-2, 0, 1))
	ok("lying flat", f >= 0 and _front(f).y > 0.99, v.props.get(f))
	dm.free_h = 2.5
	dm._set_free_place(true)
	var c: int = await _put(Vector3(-2, 0, -2))
	ok("as a piece of ceiling", c >= 0 and _front(c).y > 0.99 and (v.props[c]["node"] as Node3D).global_position.y > 2.0, v.props.get(c))
	dm._set_free_place(false)
	ui.lies.select(0)
	ui.face.button_pressed = true
	var t: int = await _put(Vector3(3, 0, 6))
	ui.face.button_pressed = false
	ui.use("file:stylized-nature-megakit/Leaf_Pine_C.png")
	await _put(Vector3(1.5, 0, 6))
	await _shot("near")
	await _aim(Vector3(0, 0, 0), 0.8, 0.5, 14.0)
	await _shot("near_side")
	var side: Vector3 = v.props[t]["node"].global_position + dm.camera.global_basis.x * 0.35 * Pic.aspect(Pic.parse(v.props[t]["kind"])["t"]) * float(v.props[t]["size"]) + Vector3.UP * 0.5 * float(v.props[t]["size"])
	ok("one that turns is found where it shows, from the side too", dm.picker.prop_at(dm.camera.unproject_position(side)) == t, dm.picker.prop_at(dm.camera.unproject_position(side)))
	# Selection
	var before := JSON.stringify(v.to_data())
	dm.builder.sel = [{"t": "prop", "i": a}]
	await _wait(10)
	dm._inspect_object_set(a, "pn", 3.0)
	dm._inspect_object_set(a, "pbend", 120.0)
	await _wait(3)
	ok("changed in Selection", Pic.parse(v.props[a]["kind"])["n"] == 3.0 and Pic.parse(v.props[a]["kind"])["bend"] == 120.0)
	dm._inspect_object_set(a, "b", true)
	ok("can block walking", v.blocks(a) and v.solid_of(v.props[a]).size() >= 2)
	for i in 6:
		if JSON.stringify(v.to_data()) != before:
			dm.undo_step(false)
			await _wait(5)
	ok("undo", JSON.stringify(v.to_data()) == before)
	# Far views
	await _aim(Vector3(0, 0, -60), 0.0, 0.25, 60.0)
	var far := []
	for i in 4:
		ui._use_far(ui.FAR[3 - i])
		var id: int = await _put(Vector3(0, 0, [-150, -120, -90, -70][i]))
		far.append(id)
		ok(ui.FAR[3 - i][0] + " stand far away, always visible", id >= 0 and v.props[id].get("far", false))
	ui.bend.value = 180.0
	await _shot("far")
	dm.camera.look_at_from_position(Vector3(0, 1.2, -8), Vector3(0, 3, -60))
	dm.set_process(false)
	await _shot("far_eye")
	dm.set_process(true)
	# Saved, loaded, sent
	var data = JSON.parse_string(JSON.stringify(v.to_data()))
	ok("its file is fetched for players", m.assets.scene_files(data).any(func(k): return str(k).ends_with("backdrops/Trees.png")) if "assets" in m else false, "no assets")
	v.load_data(data)
	await _wait(60)
	for i in data["props"].size():
		if str(v.to_data()["props"][i]) != str(data["props"][i]):
			print("       ", v.to_data()["props"][i], "\n        ", data["props"][i])
	ok("saved and loaded", JSON.parse_string(JSON.stringify(v.to_data()["props"])) == data["props"])
	var file := FileAccess.open("user://pics.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	if shots != "":
		FileAccess.open(shots.path_join("pics.json"), FileAccess.WRITE).store_string(JSON.stringify(data))
