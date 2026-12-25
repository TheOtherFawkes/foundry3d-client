extends Node3D
# Checks the sliders and colours for a model's own head (head_shape.gd) on every kind of figure: each
# slider moves something near its place, nothing off the head moves, zero is as made.
#   godot --headless --path client res://tests/head_check.tscn
# Pictures (as made, each slider at both ends): SHOTS=<folder> under xvfb-run. --only=<part of a name>

const Avatar := preload("res://avatar.gd")
const Parts := Avatar.Parts
const Head := Parts.HeadShape
const Models := Parts.CustomModels

var bad := 0
var shots := OS.get_environment("SHOTS")
var only := ""
var cam: Camera3D


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
		var light := DirectionalLight3D.new()
		light.rotation = Vector3(-0.5, 0.7, 0)
		add_child(light)
		var env := WorldEnvironment.new()
		env.environment = Environment.new()
		env.environment.background_mode = Environment.BG_COLOR
		env.environment.background_color = Color(0.45, 0.5, 0.55)
		env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.environment.ambient_light_color = Color.WHITE
		env.environment.ambient_light_energy = 0.4
		add_child(env)
		cam = Camera3D.new()
		cam.fov = 28
		add_child(cam)
		get_window().size = Vector2i(240, 240)
	var looks := {}
	for m in ["Knight", "Mage", "Skeleton_Minion", "Rogue_Hooded"]:
		looks[m] = Parts.preset(m)
		looks[m]["parts"]["hat"] = ""
	for b in Parts.Modular.base_list():
		var o: Array = Parts.Modular.presets_for(b)
		looks[str(b).get_file()] = Parts.clean(Parts.Modular.base_look(b, "" if o.is_empty() or not str(b).ends_with("/all") else o[0]))
	# One without a skeleton of its own, imported.
	for m in ["Barbarian", "Superhero_Male_FullBody"]:
		var l := _import(looks[m] if looks.has(m) else Parts.preset(m))
		if l != "":
			looks["import_" + m] = {"parts": {}, "model": l}
	for l in looks:
		if only == "" or str(l).contains(only):
			await _check(str(l), looks[l])
	_tints(looks)
	print("HEAD CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _import(look: Dictionary) -> String:
	for s in ["right", "left", "hat", "back"]:
		look["parts"][s] = ""
	var root := Parts.build(look)
	var mesh := ArrayMesh.new()
	for s in Parts.AutoRig._collect_scene(root):
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = s["pos"]
		arr[Mesh.ARRAY_NORMAL] = s["nrm"]
		if not s["uv"].is_empty():
			arr[Mesh.ARRAY_TEX_UV] = s["uv"]
		arr[Mesh.ARRAY_INDEX] = s["idx"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, s["mat"])
	root.free()
	var bare := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	bare.add_child(mi)
	mi.owner = bare
	var f := FileAccess.open("user://head_check.glb", FileAccess.WRITE)
	f.store_buffer(Parts.AutoRig.export_glb(bare))
	f.close()
	bare.free()
	var r := Parts.AutoRig.rig_file("user://head_check.glb")
	return Models.add_local(r["glb"]) if r["ok"] else ""


func _check(what: String, look: Dictionary) -> void:
	var m := Parts.build(Parts.clean(look))
	var at := Head._places(m)
	if at.is_empty():
		_wrong(what, "no head found")
		return
	var was := _points(m)
	var colors := Head.colors_of(m)
	var s := "%s  top %.2f eye %.2f/%.2f nose %.2f mouth %.2f chin %.2f  colours %s" % [what, at["top"], at["eye"].y, at["eye"].x, at["nose"].y, at["mouth"].y, at["chin"].y, colors]
	print("  ", s)
	m.free()
	for k in Head.NUMBERS:
		var l := look.duplicate(true)
		l["head"] = {k: 1.0}
		var t := Time.get_ticks_usec()
		m = Parts.build(Parts.clean(l))
		var now := _points(m)
		m.free()
		var n := 0
		var most := 0.0
		for i in was.size():
			var d := was[i].distance_to(now[i])
			if d > 0.0005:
				n += 1
				most = maxf(most, d)
				if was[i].y < at["chin"].y - at["face"]:
					_wrong(what, k + " moves something far under the chin")
					break
		if n == 0 and k != "ear_tip":
			_wrong(what, k + " moves nothing")
		elif most > at["h"] * 0.6:
			_wrong(what, "%s moves a point by %.2f" % [k, most])
	if shots != "":
		await _shoot(what, look, at, colors)


func _points(m: Node3D) -> PackedVector3Array:
	var sk := Parts.AutoRig.body_skeleton(m)
	var out := PackedVector3Array()
	for mi: MeshInstance3D in m.find_children("*", "MeshInstance3D", true, false):
		if mi.skin != null:
			for s in mi.mesh.get_surface_count():
				out.append_array(Avatar.Eyes.points(mi, s, m, sk)[0])
	return out


func _shoot(what: String, look: Dictionary, at: Dictionary, colors: Array) -> void:
	var a := Avatar.new()
	add_child(a)
	a.set_process(false)
	var list := [{}, {}]
	for k in Head.NUMBERS:
		list.append({k: -1.0})
		list.append({k: 1.0})
	list.append({"skull_w": -0.5, "jaw": 1.0, "nose_size": 1.0, "nose_out": 1.0, "brow": 1.0, "chin_out": 1.0, "cheeks": -0.7})
	list.append({"skull_w": 0.5, "jaw": -1.0, "eye_size": 1.0, "cheeks": 1.0, "nose_size": -1.0, "chin_len": -0.6, "skull_h": 0.6, "ear_tip": 1.0, "ear_size": 0.6})
	var sheet := Image.create_empty(240 * 8, 240 * 5, false, Image.FORMAT_RGB8)
	for i in list.size():
		var l := look.duplicate(true)
		l["head"] = list[i]
		if i == 1:
			l["colors"] = {}
			for c in colors:
				l["colors"][c] = Color.from_hsv(randf(), 0.7, 0.9).to_html(false)
		a.setup_look(l, "")
		if a.anim != null:
			a.anim.stop()
		var k := Avatar.MODEL_SCALE
		var mid := Vector3(0, (at["chin"].y + at["top"]) * 0.5 * k, 0)
		cam.position = mid + Vector3(-1.1, 0.25, -2.0).normalized() * float(at["h"]) * k * 3.4
		cam.look_at(mid)
		for n in 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		img.resize(240, 240)
		sheet.blit_rect(img, Rect2i(0, 0, 240, 240), Vector2i(240 * (i % 8), 240 * (i / 8)))
	sheet.save_png(shots.path_join(what.validate_filename() + ".png"))
	a.free()


func _wrong(what: String, text: String) -> void:
	bad += 1
	print("PROBLEM ", what, ": ", text)


# Tints from the Parts tab beside shapes and colours from the Face tab: none stays on others with
# the same head, and a colour picked on a tinted model shows.
func _tints(looks: Dictionary) -> void:
	for l in looks:
		if only != "" and not str(l).contains(only):
			continue
		var plain: Dictionary = looks[l].duplicate(true)
		plain["head"] = {"nose_size": 0.5}
		var grey: Dictionary = plain.duplicate(true)
		grey["tint"] = {"head": "808080", "body": "808080", "skin": "808080"}
		var made := _albedos(looks[l])
		_albedos(grey)
		if str(_albedos(plain)) != str(made):
			_wrong(l, "a tint stays on others with this head")
		var root := Parts.build(plain)
		var has: Array = Head.colors_of(root)
		root.free()
		if has.is_empty():
			continue
		var before := _albedos(grey)
		grey["colors"] = {has[0]: "00ff00"}
		if str(_albedos(grey)) == str(before):
			_wrong(l, "a colour picked on a tinted model doesn't show")
		var left := _albedos(grey).filter(func(c): return c.is_equal_approx(Color.WHITE)).size()
		var was := before.filter(func(c): return c.is_equal_approx(Color.WHITE)).size()
		if left > was:
			_wrong(l, "a part lost its tint")


# The colours of all surfaces as they are drawn.
func _albedos(look: Dictionary) -> Array:
	var root := Parts.build(Parts.clean(look))
	var out := []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		for s in mi.mesh.get_surface_count():
			var m = mi.material_override if mi.material_override != null else mi.get_surface_override_material(s) if s < mi.get_surface_override_material_count() and mi.get_surface_override_material(s) != null else mi.mesh.surface_get_material(s)
			if m is BaseMaterial3D:
				out.append(m.albedo_color)
	root.free()
	return out
