extends Node3D
# Checks that anything can be held in either hand: an item made for the other hand sits there as in a mirror, and
# attacks swing the hand that has the weapon, as the usual attack does in a mirror. Classic and modular characters.
#   godot --headless --path client res://tests/either_hand_check.tscn
# Pictures under xvfb-run: SHOTS=<folder>

const Avatar := preload("res://avatar.gd")
const Parts := Avatar.Parts
const Modular := Parts.Modular

var bad := 0
var shots := OS.get_environment("SHOTS")


func _ready() -> void:
	Parts.ensure_loaded()
	for hand in ["left", "right"]:
		var list := Parts.parts_for(hand)
		_ok("the list for the %s hand has everything" % hand, list.any(func(i): return "Shield" in i) and list.any(func(i): return "2H_Axe" in i) and list.size() > 12, list)
		_ok("... and nothing twice", not list.any(func(i): return "Offhand" in i))
	_ok("a look with the left hand's own sword shows as the sword", Parts.canonical("Knight/1H_Sword_Offhand") == "Knight/1H_Sword", Parts.canonical("Knight/1H_Sword_Offhand"))
	if shots != "":
		var light := DirectionalLight3D.new()
		light.rotation = Vector3(-0.6, 0.5, 0)
		add_child(light)
		var cam := Camera3D.new()
		cam.position = Vector3(0, 1.2, 3.4)
		cam.fov = 40
		add_child(cam)
		cam.look_at(Vector3(0, 0.55, 0))
		get_window().size = Vector2i(900, 500)
	var looks := {"Knight": Parts.preset("Knight")}
	for b in Modular.base_list():
		var o: Array = Modular.presets_for(b)
		looks[str(b).get_file()] = Parts.clean(Modular.base_look(b, o[0] if not o.is_empty() else ""))
	for l in looks:
		await _both(l, looks[l])
	print("EITHER HAND: ", "all right" if bad == 0 else "%d problem(s)" % bad)
	get_tree().quit(mini(bad, 1))


# The same character twice, the second one with its hands swapped.
func _both(what: String, look: Dictionary) -> void:
	var two := []
	for i in 2:
		var l := look.duplicate(true)
		l["parts"]["left" if i else "right"] = Parts.find_part("right", "1H_Axe")
		l["parts"]["right" if i else "left"] = Parts.find_part("left", "Round_Shield")
		var a := Avatar.new()
		add_child(a)
		a.setup_look(l, "")
		a.position.x = i * 1.6 - 0.8
		two.append(a)
	_ok(what + ": the hand with the axe strikes", not two[0].strikes_left("left") and two[1].strikes_left("right"))
	if two[0].anim == null:
		return
	for act in ["1H_Melee_Attack_Chop", "1H_Ranged_Shoot"]:
		for a in two:
			a.play_action(act)
			var n: String = a.anim.current_animation
			a.anim.stop()
			a.anim.play(n, 0.0)  # (not blended with how it stood)
			a.anim.speed_scale = 0
		_ok(what + ": its own animation", two[1].anim.current_animation.begins_with("left/") and not two[0].anim.current_animation.begins_with("left/"), [two[0].anim.current_animation, two[1].anim.current_animation])
		var off := 0.0
		var moved := 0.0
		var first = null
		for t in [0.0, 0.2, 0.4, 0.6, 0.9]:
			for a in two:
				a.anim.seek(a.anim.current_animation_length * t, true)
			for k in 3:
				await get_tree().process_frame
			var axe := _middle(two[0], "axe")
			var other := _middle(two[1], "axe")
			first = axe if first == null else first
			moved = maxf(moved, axe.distance_to(first))
			off = maxf(off, maxf((axe * Vector3(-1, 1, 1)).distance_to(other), (_middle(two[0], "shield") * Vector3(-1, 1, 1)).distance_to(_middle(two[1], "shield"))))
			if shots != "":
				DirAccess.make_dir_recursive_absolute(shots)
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/%s_%s_%d.png" % [shots, what, act, t * 100])
		# (The packs whose bodies are named "all" stand lopsided at rest, so theirs is only close.)
		_ok("%s %s: axe and shield move as in a mirror" % [what, act], off < (0.15 if what == "all" else 0.04) and moved > 0.05, [off, moved])
	for a in two:
		a.queue_free()
	await get_tree().process_frame


# The middle of what it holds, as seen from where it stands.
func _middle(a: Node3D, kind: String) -> Vector3:
	var mesh: Mesh = Parts.parts[Parts.find_part("right", "1H_Axe") if kind == "axe" else Parts.find_part("left", "Round_Shield")]["meshes"][0]["mesh"]
	for m in a.find_children("*", "MeshInstance3D", true, false):
		if m.mesh == mesh or m.mesh == Parts._mirrored(mesh):
			return a.global_transform.affine_inverse() * (m.global_transform * m.mesh.get_aabb().get_center())
	return Vector3.INF


func _ok(what: String, fine: bool, more = "") -> void:
	if not fine:
		bad += 1
	print("ok       " if fine else "PROBLEM  ", what, "" if fine else ": %s" % [more])
