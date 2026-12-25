extends Node3D
# Checks that what an auto-rigged model holds is in its hands (auto_rig.gd): the models at hand are
# written out without their skeleton, in a T-pose, an A-pose and with hanging arms, imported again,
# and the hand found is compared with where their own skeleton has it.
#   godot --headless --path client res://tests/hands_check.tscn
# Pictures of each (at rest, standing, walking, attacking): SHOTS=<folder> under xvfb-run. --only=<part of a name>

const Avatar := preload("res://avatar.gd")
const Parts := Avatar.Parts
const AutoRig := Parts.AutoRig
const Modular := Parts.Modular
const Models := Parts.CustomModels
const OFF := 0.115  # how far from the wrist or hand joint, as a share of the height (the palm is 0.05 to 0.1 further out)

var bad := 0
var shots := OS.get_environment("SHOTS")
var only := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.substr(7)
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
		var light := DirectionalLight3D.new()
		light.rotation = Vector3(-0.6, 0.5, 0)
		add_child(light)
		var env := WorldEnvironment.new()
		env.environment = Environment.new()
		env.environment.background_mode = Environment.BG_COLOR
		env.environment.background_color = Color(0.45, 0.5, 0.55)
		env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.environment.ambient_light_color = Color.WHITE
		env.environment.ambient_light_energy = 0.6
		add_child(env)
		var cam := Camera3D.new()
		cam.position = Vector3(1.1, 1.3, 3.6)
		cam.fov = 32
		add_child(cam)
		cam.look_at(Vector3(0, 0.55, 0))
		get_window().size = Vector2i(480, 480)
	var looks := {}
	for m in ["Knight", "Mage", "Skeleton_Minion"]:
		looks[m] = Parts.preset(m)
	for b in Modular.base_list():
		var n := 0
		for o in Modular.presets_for(b):
			if n < 2 or "wizard" in str(o).to_lower() or "witch" in str(o).to_lower():
				looks[str(b).get_file() + "_" + str(o).get_file()] = Parts.clean(Modular.base_look(b, o))
			n += 1
	for l in ["Knight", "Superhero_Male_FullBody_Male_Peasant"]:
		if looks.has(l):
			for what in ["sleeves", "short"]:  # broad sleeves hanging down; arms half as long
				if only == "" or (l + what).contains(only):
					await _check(l + "_" + what, looks[l], 0, what)
	for l in looks:
		for pose in [0, 45, 70]:
			var what := "%s_%s" % [l, "T" if pose == 0 else "A%d" % pose]
			if only == "" or what.contains(only):
				await _check(what, looks[l], pose)
	print("HANDS CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _check(what: String, look: Dictionary, down: float, special := "") -> void:
	for s in ["right", "left", "hat", "back"]:
		look["parts"][s] = ""
	var root := Parts.build(look)
	var sk := AutoRig.body_skeleton(root)
	# The arms down from straight out, whatever pose the model was made in.
	for side in ["l", "r"]:
		var up := AutoRig.find_role(sk, "upperarm." + side)
		var hand := AutoRig.find_role(sk, "hand." + side)
		var low := AutoRig.find_role(sk, "lowerarm." + side)
		var x := AutoRig._global(sk, root).basis
		for pair in [[up, low], [low, hand]]:
			var g := sk.get_bone_global_rest(pair[0])
			var dir: Vector3 = (x * (sk.get_bone_global_rest(pair[1]).origin - g.origin)).normalized()
			var want := Vector3(1 if side == "l" else -1, 0, 0).rotated(Vector3.BACK, deg_to_rad(-down if side == "l" else down))
			var q := Basis(Quaternion(x.orthonormalized().inverse() * dir, x.orthonormalized().inverse() * want))
			g.basis = q * g.basis
			sk.set_bone_rest(pair[0], sk.get_bone_global_rest(sk.get_bone_parent(pair[0])).affine_inverse() * g)
			if special == "short":
				var c := sk.get_bone_rest(pair[1])
				sk.set_bone_rest(pair[1], Transform3D(c.basis, c.origin * 0.5))
	var joints := {}
	var surfaces := AutoRig._collect_scene(root, joints)
	root.free()
	if special == "sleeves":
		for side in ["l", "r"]:
			var hand: Vector3 = joints["hand." + side]
			var elbow: Vector3 = joints["lowerarm." + side]
			var box := BoxMesh.new()
			var h := AutoRig._bounds(surfaces).size.y
			box.size = Vector3(absf(hand.x - elbow.x), h * 0.26, h * 0.05)
			var arr := box.get_mesh_arrays()
			var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for i in pos.size():
				pos[i] += (hand + elbow) * 0.5 - Vector3(0, h * 0.1, 0)
			surfaces.append({"pos": pos, "nrm": arr[Mesh.ARRAY_NORMAL], "uv": arr[Mesh.ARRAY_TEX_UV], "idx": arr[Mesh.ARRAY_INDEX], "mat": StandardMaterial3D.new()})
	var bare := Node3D.new()
	var mesh := ArrayMesh.new()
	for s in surfaces:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = s["pos"]
		arr[Mesh.ARRAY_NORMAL] = s["nrm"]
		if not s["uv"].is_empty():
			arr[Mesh.ARRAY_TEX_UV] = s["uv"]
		arr[Mesh.ARRAY_INDEX] = s["idx"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, s["mat"])
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	bare.add_child(mi)
	mi.owner = bare
	var file := OS.get_environment("TMPDIR").path_join("hands_check.glb") if OS.get_environment("TMPDIR") != "" else "user://hands_check.glb"
	var f := FileAccess.open(file, FileAccess.WRITE)
	f.store_buffer(AutoRig.export_glb(bare))
	f.close()
	bare.free()
	var r := AutoRig.rig_file(file)
	if not r["ok"]:
		_wrong(what, str(r))
		return
	# The same way through _prepare, for where the real hands end up.
	var info := {"_joints": joints}
	AutoRig._prepare(AutoRig.load_surfaces(file)["surfaces"], AutoRig.default_options(), info)
	var id := Models.add_local(r["glb"])
	var rig := Models.get_rigged(id)
	var got := Parts.build({"parts": {"right": Parts.find_part("right", "1H_Sword"), "left": Parts.find_part("left", "Round_Shield")}, "model": id})
	var bsk := AutoRig.body_skeleton(got)
	var top: float = AutoRig.kaykit()["top"]
	var off := []
	for side in ["l", "r"]:
		var real: Vector3 = joints.get("hand." + side, joints.get("wrist." + side, Vector3.ZERO))
		# In the pose the model came in (that is in the binds).
		var hand := bsk.get_bone_global_rest(bsk.find_bone("hand." + side))
		var slot: Vector3 = (rig["binds"]["hand." + side] as Transform3D).affine_inverse() * (hand.affine_inverse() * bsk.get_bone_global_rest(bsk.find_bone("handslot." + side)).origin)
		off.append(snappedf(real.distance_to(slot) / top, 0.001))
	got.free()
	if maxf(off[0], off[1]) > OFF:
		_wrong(what, "held %s of the height off the hands" % str(off))
	else:
		print("  ok  %s %s" % [what, off])
	for w in r["info"]["warnings"]:
		print("      ", w)
	if shots != "":
		await _shoot(what, id)


func _shoot(what: String, id: String) -> void:
	var a := Avatar.new()
	add_child(a)
	a.setup_look({"parts": {"right": Parts.find_part("right", "1H_Sword"), "left": Parts.find_part("left", "Round_Shield")}, "model": id}, "")
	a.set_process(false)
	var sheet := Image.create_empty(480 * 4, 480, false, Image.FORMAT_RGB8)
	var i := 0
	for pose in ["", "Idle", "Walking_A", "1H_Melee_Attack_Chop"]:
		if pose == "":
			a.anim.play("T-Pose" if a.anim.has_animation("T-Pose") else "RESET" if a.anim.has_animation("RESET") else "Idle", 0.0)
		else:
			a.anim.play(pose, 0.0)
		a.anim.seek(a.anim.current_animation_length * 0.45, true)
		a.anim.pause()
		for k in 4:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.convert(Image.FORMAT_RGB8)
		img.resize(480, 480)
		sheet.blit_rect(img, Rect2i(0, 0, 480, 480), Vector2i(480 * i, 0))
		i += 1
	sheet.save_png(shots.path_join(what.validate_filename() + ".png"))
	a.free()


func _wrong(what: String, text: String) -> void:
	bad += 1
	print("PROBLEM ", what, ": ", text)
