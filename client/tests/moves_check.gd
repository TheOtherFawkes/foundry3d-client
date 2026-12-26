extends Node
# Checks the moves every body can do (whole_moves.gd), on a thing, on a flat picture and,
# where the library is there, on models with animations of their own: each move shows, a
# body comes back to rest after it, walking shows, the dead lie down.
#   godot --headless --path client res://tests/moves_check.tscn

const Avatar := preload("res://avatar.gd")
const Moves := Avatar.Moves
const AssetCache := preload("res://asset_cache.gd")
const REST := 0.02  # (it breathes)
const PICTURE := "moves_check.png"
const SceneView := preload("res://scene_view.gd")

var bad := 0
var _todo := Callable()  # done in the middle of a picture, as the game does it


func _ready() -> void:
	var view := SceneView.new()
	Avatar.ObjectFigure.material_for = view.material_for
	var kinds := ["chest"]
	for k in ["clutter/easy-animated-enemy-pack-jan-2019/Snake.obj", "characters/ultimate-animated-animals-july-2021/Bull.gltf"]:
		if FileAccess.file_exists("res://assets/" + k):
			kinds.append("asset:bundled/" + k)
	for k in kinds:
		await _check(k, Avatar.ObjectFigure.look_for(k))
	var cache := AssetCache.new()
	add_child(cache)
	var tmp := OS.get_environment("TMPDIR")
	cache.server_dir = (tmp if tmp != "" else OS.get_temp_dir()).path_join("foundry3d-moves-check")
	DirAccess.make_dir_recursive_absolute(cache.local_path("files/" + PICTURE).get_base_dir())
	Image.create_empty(32, 64, false, Image.FORMAT_RGB8).save_png(cache.local_path("files/" + PICTURE))
	await _check("flat", {"v": 1, "flat": 1, "art": PICTURE})
	await _check("classic", Avatar.default_look("x"))
	var whole := Avatar.default_look("x")
	whole["whole"] = 1
	await _check("classic, as a whole", whole)
	await _steady("classic", Avatar.default_look("x") if Avatar.default_look("x").get("base", "") == "" else Avatar.Parts.preset("Knight"))
	await _steady("modular", Avatar.default_look("x"))
	await _steady_flat()
	await _dead_flat()
	view.free()
	print("MOVES CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


func _process(_delta: float) -> void:
	if _todo.is_valid():
		_todo.call()
		_todo = Callable()


# Changing the look again and again, as the sliders do: the body goes on in its pose and never shows its rest pose.
func _steady(name: String, look: Dictionary) -> void:
	var a := Avatar.new()
	add_child(a)
	a.setup_look(look, "x")
	for i in 20:
		a.set_motion(0.0, false, 1.0 / 60.0)
		await get_tree().process_frame
	var most := 0.0
	var rest := 0.0
	var last := _hands(a, false)
	for i in 40:
		if i % 4 == 0:
			look = look.duplicate(true)
			look["size"] = 1.0 + 0.001 * i
			_todo = a.apply_look.bind(look)
		a.set_motion(0.0, false, 1.0 / 60.0)
		await get_tree().process_frame  # (as it was drawn: some skeletons get their pose at the end of a picture)
		var now := _hands(a, false)
		most = maxf(most, now.distance_to(last))
		rest = maxf(rest, now.distance_to(_hands(a, true)))
		last = now
	print("%s: the hand jumps %.3f at most, %.3f away from the rest pose" % [name, most, rest])
	if rest < 0.1:
		_wrong(name, "this check says nothing: idle is the rest pose")
	elif most > rest * 0.25:
		_wrong(name, "snaps while its look is changed")
	a.queue_free()


# The same for a picture: it faces the viewer from the first picture on.
func _steady_flat() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(3, 1, 2)
	cam.look_at(Vector3(0, 0.6, 0))
	cam.make_current()
	var look := {"v": 1, "flat": 1, "art": PICTURE}
	var a := Avatar.new()
	add_child(a)
	a.setup_look(look, "x")
	for i in 5:
		await get_tree().process_frame
	var was: Basis = a.model._quad.global_basis
	_todo = a.apply_look.bind(look)
	await get_tree().process_frame
	await get_tree().process_frame
	var turned := was.x.normalized().distance_to(a.model._quad.global_basis.x.normalized())
	print("flat: turned by %.3f after a change" % turned)
	if turned > 0.01 or was.is_equal_approx(Basis.IDENTITY):
		_wrong("flat", "turns away while its look is changed")
	a.queue_free()
	cam.queue_free()


# A dead picture lies on the ground, whoever goes around it and however close they come.
func _dead_flat() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.make_current()
	var a := Avatar.new()
	add_child(a)
	a.setup_look({"v": 1, "flat": 1, "art": PICTURE}, "x")
	a.rotation.y = 0.8
	a.set_dead(true, true)
	var first = null
	var most := 0.0
	var stands := 0.0
	for at in [Vector3(9, 0.9, 0), Vector3(4, 0.9, 3), Vector3(0.6, 0.9, 0.2), Vector3(-0.4, 0.9, -0.3), Vector3(-5, 3, 1), Vector3(0.1, 12, 0)]:
		cam.look_at_from_position(at, Vector3(0, 0.1, 0.01))
		a.set_motion(0.0, false, 0.1)
		for i in 3:
			await get_tree().process_frame
		var b: Basis = a.model._quad.global_basis.orthonormalized()
		stands = maxf(stands, maxf(absf(b.x.y), absf(b.y.y)))
		if first == null:
			first = b
		most = maxf(most, (first as Basis).get_rotation_quaternion().angle_to(b.get_rotation_quaternion()))
	print("flat, dead: turned by %.3f, sticks up %.3f" % [most, stands])
	if most > 0.01 or stands > 0.01:
		_wrong("flat, dead", "doesn't stay flat on the ground")
	a.queue_free()
	cam.queue_free()


func _hands(a: Avatar, rest: bool) -> Vector3:
	var sk: Skeleton3D = Avatar.Parts.AutoRig.body_skeleton(a.model)
	var i: int = Avatar.Parts.AutoRig.find_role(sk, "hand.r")
	return (sk.get_bone_global_rest(i) if rest else sk.get_bone_global_pose(i)).origin


# How far the body is out of its rest pose, or what clip shows.
func _run(a: Avatar, seconds: float, speed := 0.0) -> Array:
	var most := 0.0
	var clip := ""
	for i in int(seconds * 30.0):
		a.set_motion(speed, false, 1.0 / 30.0)
		a._process(1.0 / 30.0)
		most = maxf(most, _off(a))
		if a.anim != null and a.anim.current_animation != "":
			clip = a.anim.current_animation
	return [most, clip]


func _off(a: Avatar) -> float:
	var m := a.moves
	return absf(m.ahead) + absf(m.side) + absf(m.up) + absf(m.pitch) + absf(m.roll) + absf(m.yaw) + absf(m.tall) + m.lie + m.fall


func _wrong(name: String, what: String) -> void:
	bad += 1
	print("WRONG: ", name, ": ", what)


func _check(name: String, look: Dictionary) -> void:
	var a := Avatar.new()
	add_child(a)
	a.set_process(false)
	a.apply_look(look)
	await get_tree().process_frame
	var own := []
	for id in Moves.MOVES:
		_run(a, 0.5)
		a.play_action(id, 1.0)
		if a.acting or a.loop_clip != "":
			own.append(id)
		elif _run(a, 0.6)[0] < 0.01:
			_wrong(name, id + " doesn't show")
		a.stop_action()
		a.acting = false  # (its own clip ends by itself in the game)
		_run(a, 4.0)
		if _off(a) > REST:
			_wrong(name, "%s doesn't end (%.2f)" % [id, _off(a)])
	a.keep_action("talk")
	_run(a, 30.0)
	if a.loop_clip == "" and _off(a) == 0.0 and _run(a, 1.0)[0] < 0.01:
		_wrong(name, "stops talking although it should go on")
	a.keep_action("")
	_run(a, 4.0)
	if _off(a) > REST or a.loop_clip != "":
		_wrong(name, "goes on talking")
	for g in Moves.GAITS:
		a.moves.gait = g
		var got := _run(a, 1.0, 2.0)
		if (a.whole or a.model is Avatar.Flat) and got[0] < 0.01 and g != "glide":
			_wrong(name, "walk style %s doesn't show" % g)
		elif not a.whole and not a.model is Avatar.Flat and not Moves.WALK["clips"].has(got[1]) and got[1] == "":
			_wrong(name, "doesn't walk")
	a.moves.gait = "step"
	a.set_dead(true, false)
	var died := _run(a, 3.0)
	if a.moves.fall < 1.0 and died[1] == "":
		_wrong(name, "doesn't fall when dead")
	a.set_dead(false, true)
	_run(a, 3.0)
	if _off(a) > REST:
		_wrong(name, "doesn't get up again")
	print("%s: own animations for %s" % [name, ", ".join(own) if own else "nothing"])
	a.queue_free()
