extends Node3D
# A character in the 3D world: a low-poly animated model plus a floating name.
# Models are CC0 packs by Kay Lousberg (KayKit), see models/CREDITS.md.
#
# Each frame the owner tells the avatar how it moved (set_motion), and the
# avatar picks Idle, walk or walk-backwards and blends between them.
# rotation.y is the way the character faces (0 = towards -Z, "north").

const CHARACTER_MODELS := [
	"res://models/characters/Knight.glb",
	"res://models/characters/Barbarian.glb",
	"res://models/characters/Mage.glb",
	"res://models/characters/Rogue.glb",
	"res://models/characters/Rogue_Hooded.glb",
]
# Enemy kinds (ids from the rules bot) and their models.
const ENEMY_MODELS := {
	"skeleton-minion": "res://models/enemies/Skeleton_Minion.glb",
	"skeleton-warrior": "res://models/enemies/Skeleton_Warrior.glb",
	"skeleton-mage": "res://models/enemies/Skeleton_Mage.glb",
	"skeleton-rogue": "res://models/enemies/Skeleton_Rogue.glb",
}
# The packs come with every weapon in the hands at once; keep one loadout each.
const KEEP_IN_HANDS := {
	"Knight": ["1H_Sword", "Round_Shield"],
	"Barbarian": ["2H_Axe"],
	"Mage": ["2H_Staff"],
	"Rogue": ["Knife", "Knife_Offhand"],
	"Rogue_Hooded": ["Knife", "Knife_Offhand"],
}

const Parts := preload("res://character_parts.gd")
const Eyes := preload("res://eyes.gd")
const Flat := preload("res://flat_figure.gd")
const MODEL_SCALE := 0.45      # the models are about 2.2 units tall; 1 grid square = ~1 m
const WALK_ANIM_SPEED := 2.0   # squares per second at which the walk animation looks right
const BLEND_TIME := 0.2
const MOVING_THRESHOLD := 0.3  # squares per second; slower than this counts as standing

var anim: AnimationPlayer
var label: Label3D
var model: Node3D              # the current model (replaced when the look changes)
var smoothed_speed := 0.0      # smoothed so one late path sample doesn't flicker to Idle
var current := ""
var acting := false            # a one-off animation (attack, hit, block) is playing
var dead := false
var last_look = null           # the look shown (null = a fixed model, not a look)
var view_mode := 0             # 0 = seen by all; 1 = our own body (no head, no shadow); 2 = its shadow only (main.gd)
var acts := 0                  # counts play_action calls (main.gd: the GM's own body plays them too)
var head_size := 1.0           # look "shape" head: the head grows from its joint, the eyes with it
var neck_bone := -1            # our own body: the bone held still below the camera; -1 = none usable
var neck_at := Vector3.ZERO    # where the animation has that bone now (avatar space)
var neck_rest := Vector3.ZERO  # and where the standing model has it
var hung_at := Vector3.ZERO    # the camera our own body hangs from
var neck_sk: Skeleton3D


# An imported model finished downloading: rebuild if this look uses it.
func refresh_model(id: String) -> void:
	if last_look is Dictionary and str(last_look.get("model", "")) == id:
		apply_look(last_look)


# Library files arrived (asset_cache.gd): rebuild a modular look shown with a stand-in.
func refresh_assets() -> void:
	if last_look is Dictionary and (last_look.has("base") or (last_look.has("flat") and not (model is Flat and model.art != ""))):
		apply_look(last_look)


# Every player gets the same model on every screen: picked from their name.
static func model_for_name(character_name: String) -> String:
	var key := character_name.strip_edges().to_lower()
	return CHARACTER_MODELS[absi(key.hash()) % CHARACTER_MODELS.size()]


# Until a player makes their own look, they get a ready-made one from their name:
# a modular character when the asset library is here, else a classic KayKit one.
static func default_look(character_name: String) -> Dictionary:
	var modular := Parts.Modular.default_look(character_name)
	if not modular.is_empty():
		return Parts.clean(modular)
	return Parts.preset(model_for_name(character_name).get_file().get_basename())


# A player character made from parts (character_parts.gd). look = {} uses the default.
func setup_look(look: Dictionary, text: String) -> void:
	_add_label(text)
	apply_look(look if not look.is_empty() else default_look(text))


# Swaps the model for a new look, keeping what it was doing.
func apply_look(look: Dictionary) -> void:
	last_look = look
	if not is_in_group("avatars"):
		add_to_group("avatars")
	var clean := Parts.clean(look)
	head_size = float((clean["shape"] as Dictionary).get("head", 1.0))
	var m := Parts.build(clean)
	if m == null:
		if model == null:
			_fallback()
		return
	var w: float = clean["width"]
	m.scale = Vector3(w, 1.0, w) * MODEL_SCALE * float(clean["size"]) * height_scale(clean["height"])
	Parts.apply_shape(m, clean["shape"])
	m.position.y = Parts.leg_lift(m, clean["shape"]) * m.scale.y
	m.rotation.y = PI
	_use_model(m)
	if label != null:
		var top := float(m.get_meta("top", 2.3)) * MODEL_SCALE + 0.2  # modular bodies are taller than KayKit ones
		label.position.y = maxf(top, 1.25) * float(clean["size"]) * height_scale(clean["height"])


# Models the DM can give an enemy (content browser): id -> [label, path].
const MODEL_CHOICES := {
	"skeleton-minion": ["Skeleton minion", "res://models/enemies/Skeleton_Minion.glb"],
	"skeleton-warrior": ["Skeleton warrior", "res://models/enemies/Skeleton_Warrior.glb"],
	"skeleton-mage": ["Skeleton mage", "res://models/enemies/Skeleton_Mage.glb"],
	"skeleton-rogue": ["Skeleton rogue", "res://models/enemies/Skeleton_Rogue.glb"],
	"knight": ["Knight", "res://models/characters/Knight.glb"],
	"barbarian": ["Barbarian", "res://models/characters/Barbarian.glb"],
	"mage": ["Mage", "res://models/characters/Mage.glb"],
	"rogue": ["Rogue", "res://models/characters/Rogue.glb"],
	"rogue-hooded": ["Hooded rogue", "res://models/characters/Rogue_Hooded.glb"],
	"flat": ["Flat picture (its Foundry avatar)", "flat"],
}


# The model for an enemy: the one the DM chose, else its kind's, else a minion.
static func model_for_enemy(kind: String, model := "") -> String:
	if MODEL_CHOICES.has(model):
		return MODEL_CHOICES[model][1]
	return ENEMY_MODELS.get(kind, ENEMY_MODELS["skeleton-minion"])


# Character height, 1-100 (actor flag foundry3d.height): 50 = normal, 1 = half, 100 = double.
static func height_scale(h) -> float:
	var v := 50.0 if not (h is float or h is int) else float(h)
	return pow(2.0, (v - 50.0) / 50.0)


# Our own body in first person (main.gd): 1 = no head and no shadow (the head
# bone shrinks, hats, hair and faces on it too), 2 = only the whole body's shadow.
func _apply_view_mode() -> void:
	if view_mode == 0 or model == null:
		return
	if view_mode == 1 and model is Flat:
		model.visible = false  # it would stand right in front of the camera
		return
	for g in model.find_children("*", "GeometryInstance3D", true, false):
		(g as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if view_mode == 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	if view_mode == 1:
		for sk in model.find_children("*", "Skeleton3D", true, false):
			var i := Parts.AutoRig.find_role(sk, "head")
			if i >= 0:
				(sk as Skeleton3D).set_bone_pose_scale(i, Vector3.ONE * 0.001)
				if not sk.get_parent() is RetargetModifier3D:
					# Some files' animations scale the head too and would bring it back.
					var off := NoHead.new()
					off.bone = i
					sk.add_child(off)
		_hold_neck()


# Keeps the head shrunk after every animation step (our own body).
class NoHead extends SkeletonModifier3D:
	var bone := -1

	func _process_modification_with_delta(_delta: float) -> void:
		get_skeleton().set_bone_pose_scale(bone, Vector3.ONE * 0.001)


# Our own body: finds the bone to hold still, hides what is worn on the head, and
# takes the head off a model whose head bone doesn't hold it.
func _hold_neck() -> void:
	neck_bone = -1
	neck_sk = Parts.AutoRig.body_skeleton(model)
	if neck_sk == null:
		return
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var on_head: bool = Eyes.is_headgear(m)
		var n: Node = m
		while n != null and n != model:
			if n is BoneAttachment3D and Parts.AutoRig.role_of(n.bone_name) == "head":
				on_head = true
			n = n.get_parent()
		if on_head:
			(m as MeshInstance3D).visible = false
	var e := Eyes.of(model)
	var eye := _eye_y()
	var base := Parts.AutoRig._global(neck_sk, model)
	if Parts.AutoRig.find_role(neck_sk, "head") < 0:
		return
	for role in ["neck", "head", "chest"]:
		var i := Parts.AutoRig.find_role(neck_sk, role)
		if i < 0:
			continue
		var at := base * neck_sk.get_bone_global_rest(i).origin
		if at.y < eye - float(e["top"]) * 0.05:
			neck_bone = i
			neck_rest = model.transform * at
			neck_at = neck_rest
			break
	if neck_bone < 0:
		return
	if e["how"] != "head" and Eyes.head_points(model, neck_sk) < Eyes.MIN_HEAD:
		var cut := Eyes.neck_height(model, neck_sk, eye, float(e["top"]))
		for m in model.find_children("*", "MeshInstance3D", true, false):
			if m.skin != null and m.mesh != null:
				m.mesh = Eyes.cut_above(m, model, neck_sk, cut)
	neck_sk.skeleton_updated.connect(_on_neck_moved.bind(neck_sk))


# The pose of this frame is done: the body moves so its neck stays where it is.
func _on_neck_moved(sk: Skeleton3D) -> void:
	if sk != neck_sk or neck_bone < 0:
		return
	neck_at = Parts.AutoRig._global(sk, self) * sk.get_bone_global_pose(neck_bone).origin
	_hang()


# Our own body hangs from the camera instead of standing on the ground: the neck
# just below and behind it, whatever the animation does.
func hang(eye: Vector3) -> void:
	hung_at = eye
	_hang()


func _hang() -> void:
	if model == null:
		return
	var e := Eyes.of(model)
	if neck_bone < 0:
		# No usable neck: the whole body, standing so that its eyes are at the camera.
		position = hung_at - Vector3(0, eye_height(), 0) - transform.basis * (model.transform.basis * Vector3(e["at"].x, 0, e["at"].z))
		return
	var eye: Vector3 = model.transform * Vector3(e["at"].x, _eye_y(), e["at"].z)
	var neck := neck_rest - eye
	if e["how"] == "eyes" and neck.z < 0.0:
		neck.z = -neck.z  # a model that faces backwards: its neck still goes behind the camera
	position = hung_at + transform.basis * (neck - neck_at)


# The eyes' height in the model's own units: clicked by someone, else measured
# (eyes.gd), on the standing model, so walking doesn't bob the view.
func _eye_y() -> float:
	var e := Eyes.of(model)
	var y := float(Eyes.saved.get(Eyes.key_of(model), e["y"]))
	var joint := float(e["head_y"])
	return joint + (y - joint) * head_size if joint > 0.0 and y > joint else y


# How high this character's eyes are above the ground it stands on, with its size,
# height and leg length. Dead: just above the ground, one fixed height.
func eye_height() -> float:
	if model == null:
		return 0.85
	if dead and model is Flat:
		return 0.2 * scale.y
	if dead and _joint_height() > 0.0:
		return maxf(_eye_y() * model.scale.y + model.position.y - _joint_height(), 0.05) * scale.y * 1.3
	return (model.position.y + _eye_y() * model.scale.y) * scale.y


# The head joint above the ground (the standing model), before the avatar's own scale.
func _joint_height() -> float:
	return model.position.y + float(Eyes.of(model)["head_y"]) * model.scale.y


func setup(model_path: String, text: String) -> void:
	use_fixed_model(model_path)
	_add_label(text)


# One of the ready-made models (an enemy's, or an NPC put back to it), not a look.
func use_fixed_model(model_path: String) -> void:
	set_meta("model_path", model_path)  # (party_bar.gd shows the same one)
	last_look = null
	head_size = 1.0
	if model_path == "flat":
		# Its picture comes from the rules bot like a look (foundry.js lookText).
		var f := Flat.build("")
		f.scale = Vector3.ONE * MODEL_SCALE
		_use_model(f)
		return
	var packed = load(model_path)
	if packed is PackedScene:
		var m: Node3D = packed.instantiate()
		m.scale = Vector3.ONE * MODEL_SCALE
		m.rotation.y = PI   # the models face +Z; our "forward" is -Z
		_trim_hands(m, model_path.get_file().get_basename())
		m.set_meta("eye_key", "part:" + Parts.canonical(model_path.get_file().get_basename() + "/head"))
		_use_model(m)
	else:
		# Not imported yet (open the project in the Godot editor once): plain cylinder.
		push_warning("Couldn't load model " + model_path)
		_fallback()
	if label != null:
		label.position.y = 1.25


func _use_model(m: Node3D) -> void:
	if model != null:
		model.queue_free()
	model = m
	add_child(m)
	_apply_view_mode()
	anim = null
	if m is Flat:
		acting = false
		m.rotation.y = PI
		m.fall(dead, true)
		return
	var players := m.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		anim = players[0]
		anim.animation_finished.connect(_on_animation_finished)
		for a in ["Idle", "Walking_A", "Walking_Backwards"]:
			if anim.has_animation(a):
				anim.get_animation(a).loop_mode = Animation.LOOP_LINEAR
		var was := current
		current = ""
		acting = false
		if dead:
			anim.play("Death_A", 0.0)
			anim.seek(anim.current_animation_length, true)
			current = "Death_A"
		else:
			_play(was if was in ["Idle", "Walking_A", "Walking_Backwards"] else "Idle")


func _fallback() -> void:
	if model != null:
		model.queue_free()
	anim = null
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.3
	cyl.bottom_radius = 0.3
	cyl.height = 1.0
	body.mesh = cyl
	body.position.y = 0.5
	body.set_meta("eyes", {"y": 0.35, "at": Vector3(0, 0.35, 0.1), "how": "head", "head_y": 0.0, "top": 0.5})
	add_child(body)
	model = body


func _add_label(text: String) -> void:
	label = Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position.y = 1.25
	label.font_size = 40
	label.text = text
	add_child(label)


func _trim_hands(model: Node, kind: String) -> void:
	var keep: Array = KEEP_IN_HANDS.get(kind, [])
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var parent_name := str(m.get_parent().name)
		if parent_name.begins_with("handslot") and not keep.has(str(m.name)):
			m.visible = false


# speed: squares per second over the ground; backwards: moving against facing.
func set_motion(speed: float, backwards: bool, delta: float) -> void:
	smoothed_speed = lerpf(smoothed_speed, speed, clampf(delta * 8.0, 0.0, 1.0))
	if model is Flat:
		model.walk(smoothed_speed, delta)
		acting = model.acting()
		return
	if anim == null or dead or acting:
		return
	if smoothed_speed < MOVING_THRESHOLD:
		_play("Idle")
		anim.speed_scale = 1.0
	else:
		_play("Walking_Backwards" if backwards else "Walking_A")
		anim.speed_scale = clampf(smoothed_speed / WALK_ANIM_SPEED, 0.5, 2.5)


func _play(anim_name: String) -> void:
	if anim_name == current or not anim.has_animation(anim_name):
		return
	current = anim_name
	anim.play(anim_name, BLEND_TIME)


# A one-off animation such as an attack or a hit; walking resumes after it.
func play_action(anim_name: String) -> void:
	if model is Flat and not dead:
		acting = true
		acts += 1
		current = anim_name
		model.act(anim_name)
		return
	if anim == null or dead or not anim.has_animation(anim_name):
		return
	acting = true
	acts += 1
	current = anim_name
	anim.speed_scale = 1.0
	anim.play(anim_name, 0.1)
	anim.seek(0.0, true)


# Dead characters fall and stay down; instant = already dead when first seen.
func set_dead(on: bool, instant: bool) -> void:
	if on == dead:
		return
	dead = on
	acting = false
	if model is Flat:
		model.fall(on, instant)
		return
	if anim == null:
		rotation.z = PI / 2.0 if on else 0.0  # the plain cylinder just tips over
		return
	if on:
		current = "Death_A"
		anim.speed_scale = 1.0
		anim.play("Death_A", 0.0 if instant else 0.1)
		if instant:
			anim.seek(anim.current_animation_length, true)
	else:
		current = ""
		_play("Idle")


func _on_animation_finished(anim_name: StringName) -> void:
	if acting and str(anim_name) == current:
		acting = false
		current = ""
		_play("Idle")
