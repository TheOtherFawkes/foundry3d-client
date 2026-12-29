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
const MirrorClip := preload("res://mirror_clip.gd")
const Eyes := preload("res://eyes.gd")
const Flat := preload("res://flat_figure.gd")
const StatusIcons := preload("res://status_icons.gd")
const Moves := preload("res://whole_moves.gd")
const ObjectFigure := preload("res://object_figure.gd")
const MODEL_SCALE := 0.45      # the models are about 2.2 units tall; 1 grid square = ~1 m
const STROLL_SPEED := 3.0      # slower than this it walks (players: 2.0), if the model can; else it runs
const STROLL_ANIM_SPEED := 1.1
const WALK_ANIM_SPEED := 2.0   # squares per second at which the walk animation looks right
const BLEND_TIME := 0.2
const MOVING_THRESHOLD := 0.3  # squares per second; slower than this counts as standing
const LABEL_FROM := 6.0  # squares: nearer than this a name gets no bigger on the screen
const LABEL_GONE := 1.2  # squares from the eye: it can't be seen any more
const LABEL_FULL := 2.5  # from here on it is fully there

var anim: AnimationPlayer
var label: Label3D
var badges: Sprite3D           # the status effects above the label (show_effects)
var model: Node3D              # the current model (replaced when the look changes)
var ground: Node3D             # holds pivot and label, on the ground that is seen (stand_on)
var stood_at := Vector3.INF    # where it was worked out last
var stand_next := 0           # when to look again (ms), and when it did last
var stand_last := 0
var stand_left := 0.0          # and how far it still has to go
var pivot: Node3D              # holds the model: moves that take all of it turn and shift this
var moves := Moves.new()       # those moves (whole_moves.gd)
var lively := true             # false: it doesn't breathe, hop or sway along by them (a cart)
var whole := false             # it has no walk of its own: it gets along as a whole
var forced := false            # its look says: never its own animations
var loop_clip := ""            # a looping animation of its own (talking, dancing) while it stands ...
var loop_left := 0.0           # ... for so many seconds more
var kept := ""                 # the looping move it goes on with until told otherwise
var _clips := {}               # move, "walk", "idle" ... -> this model's own animation, or ""
var smoothed_speed := 0.0      # smoothed so one late path sample doesn't flicker to Idle
var current := ""
var acting := false            # a one-off animation (attack, hit, block) is playing
var dead := false
var stand := {}                # turn, tip and lift of its kind, where it has none of its own (set_stand)
var last_look = null           # the look shown (null = a fixed model, not a look)
var view_mode := 0             # 0 = seen by all; 1 = our own body (no head, no shadow); 2 = its shadow only (main.gd)
var last_act := ""             # what the last play_action was
var acts := 0                  # counts play_action calls (main.gd: the GM's own body plays them too)
var head_size := 1.0           # look "shape" head: the head grows from its joint, the eyes with it
var neck_bone := -1            # our own body: the bone held still below the camera; -1 = none usable
var neck_at := Vector3.ZERO    # where the animation has that bone now (avatar space)
var neck_rest := Vector3.ZERO  # and where the standing model has it
var hung_at := Vector3.ZERO    # the camera our own body hangs from
var neck_sk: Skeleton3D


# An imported model finished downloading: rebuild if this look uses it.
func refresh_model(id: String) -> void:
	if last_look is Dictionary and (str(last_look.get("model", "")) == id or str(last_look.get("obj", "")) == "model:" + id):
		apply_look(last_look)


# Library files arrived (asset_cache.gd): rebuild a modular look shown with a stand-in.
func refresh_assets() -> void:
	if last_look is Dictionary and (last_look.has("base") or last_look.has("obj") or (last_look.has("flat") and not (model is Flat and model.art != ""))):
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


# How its kind stands (rules-bot/looks.js), where it has nothing of its own.
func set_stand(s: Dictionary) -> void:
	if s == stand:
		return
	stand = s
	if last_look is Dictionary:
		apply_look(last_look)
	elif has_meta("model_path"):
		use_fixed_model(str(get_meta("model_path")))


# Turned and tipped over (degrees), standing on the ground or that far above it (squares).
func _stand_up(m: Node3D, turn: float, tip: float, lift: float) -> void:
	if m is Flat:
		m.basis = Basis(Vector3.UP, PI) * Basis.from_scale(m.scale)
		m.tip = deg_to_rad(tip)
	else:
		m.basis = Basis(Vector3.UP, PI + deg_to_rad(turn)) * Basis(Vector3.RIGHT, deg_to_rad(tip)) * Basis.from_scale(m.scale)
		if tip != 0.0:
			m.position.y -= (m.transform * _model_box(m)).position.y  # its lowest point on the ground again
	m.position.y += lift


# Swaps the model for a new look, keeping what it was doing.
func apply_look(look: Dictionary) -> void:
	last_look = look
	if not is_in_group("avatars"):
		add_to_group("avatars")
	var clean := Parts.clean(look)
	clean.merge(stand, true)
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
	_stand_up(m, clean["turn"], clean["tip"], clean["lift"])
	moves.gait = clean["walk"]
	_use_model(m, clean.has("whole"))
	if label != null:
		var top := float(m.get_meta("top", 2.3)) * MODEL_SCALE + 0.2  # modular bodies are taller than KayKit ones
		label.position.y = maxf(top, 1.25) * float(clean["size"]) * height_scale(clean["height"]) + float(clean["lift"])
		if m.has_meta("box"):
			label.position.y = (m.transform * _model_box(m)).end.y + 0.2


# What the model fills, in its own units.
static func _model_box(m: Node3D) -> AABB:
	if m.has_meta("box"):
		return m.get_meta("box")
	var top := float(m.get_meta("top", 2.3))
	return AABB(Vector3(-0.5, 0, -0.5), Vector3(1, top, 1))


# What it fills in the avatar's space. (For an object, where one clicks to pick it.)
func body_box() -> AABB:
	return model.transform * _model_box(model) if model != null else AABB(Vector3(-0.25, 0, -0.25), Vector3(0.5, 1, 0.5))


# It looks like an object (object_figure.gd): it has a box instead of a body.
func is_object() -> bool:
	return model != null and model.has_meta("box")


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
	if ObjectFigure.is_object(model):
		return model
	return ENEMY_MODELS.get(kind, ENEMY_MODELS["skeleton-minion"])


# The same as a look: what the character editor starts from for a creature without one of its own.
static func look_of_model(kind: String, model := "") -> Dictionary:
	var path := model_for_enemy(kind, model)
	if path == "flat":
		return Parts.clean({"flat": 1})
	if ObjectFigure.is_object(path):
		return Parts.clean(ObjectFigure.look_for(path))
	return Parts.preset(path.get_file().get_basename())


# Character height, 1-100 (actor flag foundry3d.height): 50 = normal, 1 = half, 100 = double.
static func height_scale(h) -> float:
	var v := 50.0 if not (h is float or h is int) else float(h)
	return pow(2.0, (v - 50.0) / 50.0)


# Our own body in first person (main.gd): 1 = no head and no shadow (the head
# bone shrinks, hats, hair and faces on it too), 2 = only the whole body's shadow.
func _apply_view_mode() -> void:
	if view_mode == 0 or model == null:
		return
	if view_mode == 1 and (model is Flat or is_object()):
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
	if dead and (model is Flat or _clip("die") == ""):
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
	moves.gait = "step"
	if ObjectFigure.is_object(model_path):
		apply_look({"v": 1, "obj": model_path})
		return
	if model_path == "flat":
		# Its picture comes from the rules bot like a look (foundry.js lookText).
		var f := Flat.build("")
		f.scale = Vector3.ONE * MODEL_SCALE
		_stand_up(f, 0.0, stand.get("tip", 0.0), stand.get("lift", 0.0))
		_use_model(f)
		return
	var packed = load(model_path)
	if packed is PackedScene:
		var m: Node3D = packed.instantiate()
		m.scale = Vector3.ONE * MODEL_SCALE
		_trim_hands(m, model_path.get_file().get_basename())
		m.set_meta("eye_key", "part:" + Parts.canonical(model_path.get_file().get_basename() + "/head"))
		_stand_up(m, stand.get("turn", 0.0), stand.get("tip", 0.0), stand.get("lift", 0.0))  # the models face +Z; our "forward" is -Z
		_use_model(m)
	else:
		# Not imported yet (open the project in the Godot editor once): plain cylinder.
		push_warning("Couldn't load model " + model_path)
		_fallback()
	if label != null:
		label.position.y = 1.25 + float(stand.get("lift", 0.0))


# It goes on in the pose of the one before: a new skeleton begins in its rest pose, which showed
# at every change while somebody was being dressed.
func _use_model(m: Node3D, as_whole := false) -> void:
	var was := ""
	var was_at := 0.0
	var was_speed := 1.0
	var was_acting := acting
	if anim != null and is_instance_valid(anim) and anim.is_playing():
		was = anim.current_animation
		was_at = anim.current_animation_position
		was_speed = anim.speed_scale
	_put(m)
	_apply_view_mode()
	acting = false
	forced = as_whole
	if m is Flat:
		m.moves = moves
	var players := m.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		anim = players[0]
		anim.animation_finished.connect(_on_animation_finished)
		for a in ["idle", "walk", "back"]:
			if _clip(a) != "":
				anim.get_animation(_clip(a)).loop_mode = Animation.LOOP_LINEAR
		# A file with only a pose or something else in it moves as a whole all the same.
		whole = _clip("walk") == ""
		current = ""
		if dead and _clip("die") != "":
			anim.play(_clip("die"), 0.0)
			anim.seek(anim.current_animation_length, true)
			current = _clip("die")
		else:
			var go_on := was != "" and anim.has_animation(was) and not forced
			current = was if go_on else _clip("idle")
			if current != "":
				acting = was_acting and go_on
				anim.speed_scale = was_speed if go_on else 1.0
				anim.play(current, 0.0)
				anim.seek(minf(was_at, anim.current_animation_length) if go_on else 0.0, true)
	moves.set_dead(dead, _clip("die") == "", true)
	_keep()
	if m is Flat:
		if is_inside_tree():
			m._process(0.0)  # it faces the viewer from its first picture on
	elif view_mode != 1:
		pivot.transform = moves.transform(body_box())


# The model hangs from the pivot in place of the one before.
func _put(m: Node3D) -> void:
	if model != null:
		model.queue_free()
	if pivot == null:
		pivot = Node3D.new()
		_ground().add_child(pivot)
	pivot.transform = Transform3D.IDENTITY
	model = m
	pivot.add_child(m)
	anim = null
	whole = true
	_clips.clear()
	loop_clip = ""


# This model's own animation for a move (or "walk", "stroll", "back", "idle", "die"), or "".
func _clip(id: String) -> String:
	if anim == null or (forced and id != "idle"):
		return ""
	if not _clips.has(id):
		var what: Dictionary = {"walk": Moves.WALK, "stroll": Moves.STROLL, "back": Moves.BACK, "idle": Moves.IDLE, "die": Moves.DIE}.get(id, Moves.MOVES.get(id, {}))
		_clips[id] = Moves.clip(Array(anim.get_animation_list()).filter(func(n): return not n.begins_with(MirrorClip.LIB + "/")), what)
	return _clips[id]


# It breathes and walks by whole_moves.gd, having no animations of its own.
func by_moves() -> bool:
	return whole or model is Flat


func _process(delta: float) -> void:
	_fit_label()
	if model == null:
		return
	moves.step(delta, smoothed_speed, lively and by_moves())
	if model is Flat:
		acting = moves.busy()  # (it reads the pose itself)
	elif view_mode != 1:
		pivot.transform = moves.transform(body_box())


func _fallback() -> void:
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.3
	cyl.bottom_radius = 0.3
	cyl.height = 1.0
	body.mesh = cyl
	body.position.y = 0.5
	body.set_meta("eyes", {"y": 0.35, "at": Vector3(0, 0.35, 0.1), "how": "head", "head_y": 0.0, "top": 0.5})
	_put(body)


func _add_label(text: String) -> void:
	label = Label3D.new()
	label.layers = 1 << 19  # (thing_card.gd MARKS)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position.y = 1.25
	label.font_size = 40
	label.text = text
	_ground().add_child(label)


# The status effects hang on the label and shrink with it.
func _fit_label() -> void:
	if label == null or not label.is_visible_in_tree():
		return
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var d := camera.global_position.distance_to(label.global_position)
	label.scale = Vector3.ONE * clampf(d / LABEL_FROM, 0.05, 1.0)
	var a := smoothstep(LABEL_GONE, LABEL_FULL, d)
	label.modulate.a = a
	label.outline_modulate.a = a
	if badges != null:
		badges.modulate.a = a


func _ground() -> Node3D:
	if ground == null:
		ground = Node3D.new()
		add_child(ground)
	return ground


# Every frame, once it is in its place: its feet on the ground as it is drawn (footing.gd).
# Its own position stays the level it walks on, which everything else goes by.
func stand_on(footing) -> void:
	var now := Time.get_ticks_msec()
	if position == stood_at and stand_left == 0.0 and now < stand_next:
		return
	stand_next = now + 500  # (standing still: now and then, in case the ground was changed)
	var up: float = footing.foot(Vector2(position.x, position.z), position.y) / maxf(scale.y, 0.01)
	stand_left = 0.0 if stood_at.distance_to(position) > 1.0 else (ground.position.y - up) * exp(-0.025 * (now - stand_last))
	if absf(stand_left) < 0.001:
		stand_left = 0.0
	stand_last = now
	stood_at = position
	ground.position.y = up + stand_left


# The status effects this character has, [{name, img}], above its name: in one picture that faces
# the viewer like the name, so they stay apart from it from every side.
func show_effects(list: Array) -> void:
	var t := StatusIcons.row(list.map(func(e): return str(e.get("img", "")))) if not list.is_empty() else null
	if t == null:
		if badges != null:
			badges.visible = false
		return
	if badges == null:
		badges = Sprite3D.new()
		badges.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		badges.shaded = false
		badges.pixel_size = 0.0036
		label.add_child(badges)
	badges.visible = true
	badges.texture = t
	var lines := label.text.count("\n") + 1 if label.text != "" else 0
	badges.offset.y = t.get_height() / 2.0 + (lines * 0.14 + 0.02) / badges.pixel_size


func _trim_hands(model: Node, kind: String) -> void:
	var keep: Array = KEEP_IN_HANDS.get(kind, [])
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var parent_name := str(m.get_parent().name)
		if parent_name.begins_with("handslot") and not keep.has(str(m.name)):
			m.visible = false


# speed: squares per second over the ground; backwards: moving against facing.
func set_motion(speed: float, backwards: bool, delta: float) -> void:
	smoothed_speed = lerpf(smoothed_speed, speed, clampf(delta * 8.0, 0.0, 1.0))
	loop_left -= delta
	if anim == null or dead or acting:
		return
	if smoothed_speed < MOVING_THRESHOLD or _clip("walk") == "":
		if loop_left <= 0.0:
			loop_clip = _clip(kept) if kept != "" else ""
		_play(loop_clip if loop_clip != "" and smoothed_speed < MOVING_THRESHOLD else _clip("idle"))
		anim.speed_scale = 1.0
	else:
		var stroll := not backwards and smoothed_speed < STROLL_SPEED and _clip("stroll") != ""
		_play(_clip("back") if backwards and _clip("back") != "" else _clip("stroll" if stroll else "walk"))
		anim.speed_scale = clampf(smoothed_speed / (STROLL_ANIM_SPEED if stroll else WALK_ANIM_SPEED), 0.5, 2.5)


func _play(anim_name: String) -> void:
	if anim_name == current or anim_name == "" or not anim.has_animation(anim_name):
		return
	current = anim_name
	anim.play(anim_name, BLEND_TIME)


# Attacks come from the hand that has a weapon to be seen; with one in both, or none, from the one the rules say.
func strikes_left(hand := "") -> bool:
	var p = last_look.get("parts", {}) if last_look is Dictionary else {}
	var left := Parts.is_weapon(str(p.get("left", "")))
	var right := Parts.is_weapon(str(p.get("right", "")))
	return left if left != right else hand == "left"


# One move, such as an attack or a hit (whole_moves.gd MOVES, or the classic models' name
# for it), or for a while one that goes on, such as talking (seconds: 0 = its usual time).
# With its own animation if the model has one, else as a whole; walking resumes after it.
# hand: "left" or "right" = the one it attacks with, if it could be either.
func play_action(what: String, seconds := 0.0, hand := "") -> void:
	if dead:
		return
	var id := Moves.id_of(what)
	if id == "" and (anim == null or not anim.has_animation(what)):
		return
	var anim_name := what if id == "" or (anim != null and not forced and anim.has_animation(what)) else _clip(id)
	if anim_name != "" and id in ["attack", "shoot"] and strikes_left(hand):
		anim_name = MirrorClip.of(anim, anim_name)
	if id != "" and Moves.MOVES[id].has("loop"):
		if anim_name == "":
			moves.start(id, seconds)
		else:
			anim.get_animation(anim_name).loop_mode = Animation.LOOP_LINEAR
			loop_clip = anim_name
			loop_left = seconds if seconds > 0.0 else Moves.LOOP_TIME
		return
	acts += 1
	last_act = what
	if anim_name == "":
		moves.start(id)
		return
	acting = true
	current = anim_name
	anim.speed_scale = 1.0
	anim.play(anim_name, 0.1)
	anim.seek(0.0, true)


# It goes on talking, sleeping ... until told otherwise; "" = no longer.
func keep_action(id: String) -> void:
	if id == kept:
		return
	kept = id if Moves.MOVES.has(id) and Moves.MOVES[id].has("loop") else ""
	_keep()


func _keep() -> void:
	loop_clip = ""
	moves.keep("")
	if kept == "":
		return
	if _clip(kept) == "":
		moves.keep(kept)
	else:
		loop_clip = _clip(kept)
		anim.get_animation(loop_clip).loop_mode = Animation.LOOP_LINEAR


# Ends whatever play_action began.
func stop_action() -> void:
	moves.stop()
	loop_left = 0.0


# Dead characters fall and stay down; instant = already dead when first seen.
func set_dead(on: bool, instant: bool) -> void:
	if on == dead:
		return
	dead = on
	acting = false
	moves.set_dead(on, _clip("die") == "", instant)
	if _clip("die") == "":
		if on and anim != null:
			anim.pause()
			current = ""
		return
	if on:
		current = _clip("die")
		anim.speed_scale = 1.0
		anim.play(current, 0.0 if instant else 0.1)
		if instant:
			anim.seek(anim.current_animation_length, true)
	else:
		current = ""
		_play(_clip("idle"))


func _on_animation_finished(anim_name: StringName) -> void:
	if acting and str(anim_name) == current:
		acting = false
		current = ""
		_play(_clip("idle"))
