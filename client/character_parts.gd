extends RefCounted
# The character parts library and the builder for custom characters.
#
# Every model in models/characters and models/enemies shares one skeleton (the
# KayKit "Rig_Medium": same 41 bones in the same order), so any head, body,
# arms or legs can go on any character, and hats, capes and hand-held items
# hang on bones. The library is made by reading the models' part names, so a
# new model on that skeleton, dropped into one of those folders, adds its parts
# without code changes.
#
# A character's look is a small dictionary, saved in Foundry and sent to every
# player:
#   {"v": 2,                             (1: from before flat pictures could be tipped over)
#    "parts": {slot: part id or ""},     slots: SLOTS below
#    "tint":  {slot: "rrggbb"},           multiplies that part's colours
#    "size":  1.0,                        overall scale (0.75 - 1.3)
#    "height": 50,                        1-100, 50 = normal, 1 = half, 100 = double (Avatar.height_scale);
#                                         stored by the bot in actor flag foundry3d.height
#    "width": 1.0,                        stockier or slimmer (0.8 - 1.25)
#    "shape": {key: 1.0},                 body proportions, SHAPES below (bone scales)
#    "face": {...},                       the custom head's settings (face_builder.gd)
#    "head": {key: 0.0}, "colors": {...}  the model's own head shaped and coloured (head_shape.gd)
#    "hold": {"right" or "left": {...}},  how what that hand holds sits in it, HOLD below (0 and 1 left out)
#    "base": "<pack>/<name>",             a modular character (modular_chars.gd): parts then use
#                                         its slots (Modular.SLOTS) and ids, plus
#    "extras": [part ids],                its add-ons (bracers, belts, backpacks ...)
#    "flat": 1                            one flat picture instead (flat_figure.gd): the avatar of its actor in
#                                         Foundry. The rules bot sends where that is; here it goes in "art".
#    "obj": "asset:..."}                  an object instead (object_figure.gd): a model of the asset library, one of
#                                         the game's own objects, or "model:<id>" = an imported model as it is
#    "spec": {"t", "s", "r", "c"}         an object's own texture, as objects in the scene have it
# For any of them: "turn", "tip" (degrees, to the left and forward) and "lift" (squares above the ground) make a
# model fit that stands wrongly; "walk" = how it gets along without a walk of its own (whole_moves.gd GAITS);
# "whole": 1 = its own animations aren't used, it moves as a whole.
# A part id is "<model file>/<part>", e.g. "Mage/head" or "Knight/1H_Sword".
# Unknown ids (a part from a pack this computer lacks) are simply left off.
# New slots and keys can be added later; old looks keep working.

const FaceBuilder := preload("res://face_builder.gd")
const HeadShape := preload("res://head_shape.gd")
const CustomModels := preload("res://custom_models.gd")
const AutoRig := preload("res://auto_rig.gd")
const Modular := preload("res://modular_chars.gd")
const AssetCache := preload("res://asset_cache.gd")
const Flat := preload("res://flat_figure.gd")
const ObjectFigure := preload("res://object_figure.gd")
const Moves := preload("res://whole_moves.gd")
const BODY_SLOTS := ["head", "body", "arms", "legs"]   # replaced by an imported model
const CUSTOM_HEAD := "custom/head"   # the head made in code (face_builder.gd)
const MODEL_DIRS := ["res://models/characters", "res://models/enemies"]
const RIG_MODEL := "res://models/characters/Knight.glb"   # skeleton + animations
const SLOTS := ["head", "body", "arms", "legs", "hat", "back", "right", "left"]
const SLOT_NAMES := {
	"head": "Head / face", "body": "Body / clothes", "arms": "Arms", "legs": "Legs",
	"hat": "Hat / helmet", "back": "Cape", "right": "Right hand", "left": "Left hand",
}
# Body slots are skinned meshes found by name ending; a slot can take several
# meshes from one model (a skeleton's head is skull + eyes + jaw).
const SKINNED := {
	"head": ["_Head", "_Head_Hooded", "_Skull", "_Eyes", "_Jaw"],
	"body": ["_Body", "_Cloak"],
	"arms": ["_ArmLeft", "_ArmRight"],
	"legs": ["_LegLeft", "_LegRight"],
}
# Attached slots: the bone a part hangs on.
const BONE_SLOTS := {"head": "hat", "chest": "back", "handslot.r": "right", "handslot.l": "left"}
const SLOT_BONES := {"hat": "head", "back": "chest", "right": "handslot.r", "left": "handslot.l"}
# What each ready-made character holds (the packs come with every weapon at once).
const PRESET_HANDS := {
	"Knight": ["1H_Sword", "Round_Shield"],
	"Barbarian": ["2H_Axe", ""],
	"Mage": ["2H_Staff", ""],
	"Rogue": ["Knife", "Knife_Offhand"],
	"Rogue_Hooded": ["1H_Crossbow", "Knife_Offhand"],
	"Skeleton_Warrior": ["1H_Sword", "Badge_Shield"],
	"Skeleton_Mage": ["1H_Wand", "Spellbook"],
	"Skeleton_Rogue": ["Knife", "Knife_Offhand"],
	"Skeleton_Minion": ["1H_Axe", ""],
}
# Body proportions: each is a bone scale, 1.0 = as made. [name, min, max]
const SHAPES := {
	"head": ["Head size", 0.7, 1.5],
	"chest": ["Shoulders / chest", 0.75, 1.35],
	"hips": ["Hips", 0.75, 1.35],
	"arms": ["Arm length", 0.75, 1.3],
	"hands": ["Hand size", 0.7, 1.5],
	"legs": ["Leg length", 0.7, 1.35],
	"feet": ["Foot size", 0.7, 1.5],
}
# How an item sits in its hand, corrected by hand: [name, min, max, as made, tooltip]. Centimetres on a
# person of normal height, and degrees.
const HOLD := {
	"x": ["To the fingertips (cm)", -30, 30, 0.0, "From the wrist towards the fingertips; less than 0 = back up the arm."],
	"y": ["Along the grip (cm)", -30, 30, 0.0, "Forward, the way a blade points; less than 0 = back."],
	"z": ["To the back of the hand (cm)", -30, 30, 0.0, "Out of the palm on the back of the hand; less than 0 = out of the palm."],
	"a": ["Tip up or down (degrees)", -180, 180, 0.0, "Where a blade points: up or down."],
	"b": ["Turn round the grip (degrees)", -180, 180, 0.0, "Which side of it faces out."],
	"c": ["Swing in or out (degrees)", -180, 180, 0.0, "Where a blade points: across the body or away from it."],
	"s": ["Size", 0.25, 3.0, 1.0, "Only of what this hand holds."],
}
const CM := 1.0 / 67.5   # a KayKit unit is 0.45 squares of 1.5 m
const MIN_SIZE := 0.75
const MAX_SIZE := 1.3
const MIN_WIDTH := 0.8
const MAX_WIDTH := 1.25

# part id -> {slot, label, model, meshes: [{mesh, skin, transform}]}
static var parts := {}
static var presets := {}       # model name -> look
static var preset_order: Array = []
static var _loaded := false
static var _mirrors := {}      # mesh -> the same mirrored in X, for the other hand
static var _tinted := {}       # "material id|colour" -> material, shared
static var _ID := RegEx.create_from_string("^[\\w .-]{1,40}/[\\w .-]{1,60}$")   # a part or base id (as the bot keeps them)


static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	parts[CUSTOM_HEAD] = {"slot": "head", "label": "Custom face (Face tab)", "model": "custom", "key": "custom", "meshes": []}
	var seen_meshes := {}      # skip parts two models share (Rogue and Rogue_Hooded)
	for f in model_files():
		_index_model(f, seen_meshes)


# The models it is made from.
static func model_files() -> Array:
	var out := []
	for dir in MODEL_DIRS:
		# (list_directory also works in exported games, where files are remapped.)
		for f in ResourceLoader.list_directory(dir):
			if str(f).ends_with(".glb"):
				out.append(dir + "/" + str(f))
	return out


static func _index_model(path: String, seen_meshes: Dictionary) -> void:
	var packed = load(path)
	if not packed is PackedScene:
		return
	var root: Node = packed.instantiate()
	var model := path.get_file().get_basename()
	var look := {"v": 2, "parts": {}, "tint": {}, "size": 1.0, "width": 1.0}
	var groups := {}           # slot -> [mesh entries] for skinned slots
	for m in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		var parent := mi.get_parent()
		if parent is BoneAttachment3D:
			var slot: String = BONE_SLOTS.get(str(parent.bone_name), "")
			if slot == "":
				continue
			var id: String = model + "/" + str(mi.name)
			var entry := {"slot": slot, "label": str(mi.name).replace("_", " "), "model": model, "key": str(mi.name),
				"meshes": [{"mesh": mi.mesh, "skin": null, "transform": mi.transform}]}
			if not seen_meshes.has(str(mi.name)):
				seen_meshes[str(mi.name)] = id
			else:
				entry["alias"] = true  # same part as another model's: works, but listed once
			parts[id] = entry
			var hands: Array = PRESET_HANDS.get(model, [])
			if slot == "hat" or slot == "back" or (slot == "right" and hands.size() > 0 and hands[0] == str(mi.name)) \
					or (slot == "left" and hands.size() > 1 and hands[1] == str(mi.name)):
				look["parts"][slot] = seen_meshes[str(mi.name)]
		else:
			for slot in SKINNED:
				for ending in SKINNED[slot]:
					if str(mi.name).ends_with(ending):
						if not groups.has(slot):
							groups[slot] = []
						groups[slot].append({"mesh": mi.mesh, "skin": mi.skin, "transform": Transform3D.IDENTITY,
							"name": str(mi.name)})
	for slot in groups:
		var names := []
		for e in groups[slot]:
			names.append(e["name"])
		names.sort()
		var key := ",".join(PackedStringArray(names))
		var id: String = model + "/" + slot
		var entry := {"slot": slot, "label": model.replace("_", " ") + " " + slot, "model": model, "key": key,
			"meshes": groups[slot]}
		if seen_meshes.has(key):
			entry["alias"] = true
		else:
			seen_meshes[key] = id
		parts[id] = entry
		look["parts"][slot] = id
	# Hands from another model's set (a skeleton holding a sword): look them up later.
	var hands: Array = PRESET_HANDS.get(model, [])
	look["_hands"] = hands
	root.free()
	if look["parts"].has("body"):
		presets[model] = look
		preset_order.append(model)


static func preset_order_loaded() -> Array:
	ensure_loaded()
	return preset_order


# A ready-made look: one of the models as it comes, with its usual weapons.
static func preset(model: String) -> Dictionary:
	ensure_loaded()
	if not presets.has(model):
		model = preset_order[0] if not preset_order.is_empty() else ""
	if model == "":
		return {}
	var look: Dictionary = presets[model].duplicate(true)
	var hands: Array = look.get("_hands", [])
	look.erase("_hands")
	for i in hands.size():
		var slot := "right" if i == 0 else "left"
		if look["parts"].has(slot):
			continue
		look["parts"][slot] = find_part(slot, str(hands[i]))
	return clean(look)  # adds the keys a preset doesn't set (shape, face)


# The part id for a mesh name in a slot, from whichever model has it.
static func find_part(slot: String, mesh_name: String) -> String:
	if mesh_name == "":
		return ""
	for id in parts:
		if parts[id]["slot"] == slot and str(id).get_slice("/", 1) == mesh_name:
			return id
	return ""


# The listed id for a part (another model's id for the same part maps to it).
static func canonical(id: String) -> String:
	ensure_loaded()
	if not parts.has(id) or not parts[id].has("alias"):
		return _main_hand(id)
	for other in parts:
		if not parts[other].has("alias") and parts[other]["slot"] == parts[id]["slot"] \
				and parts[other]["key"] == parts[id]["key"]:
			return _main_hand(other)
	return id


# The packs have some weapons twice, once for each hand: listed once, as any item goes in either.
static func _main_hand(id: String) -> String:
	if not id.ends_with("_Offhand"):
		return id
	var twin := find_part("right", id.get_slice("/", 1).trim_suffix("_Offhand"))
	return canonical(twin) if twin != "" else id


# Whether a part can go there: what is made for one hand can also be held in the other.
static func goes_in(id: String, slot: String) -> bool:
	return parts.has(id) and (parts[id]["slot"] == slot or (slot in Modular.HAND_SLOTS and parts[id]["slot"] in Modular.HAND_SLOTS))


# The meshes of a part in that place: mirrored in the hand it isn't made for (the hand slots mirror each other in
# X). The mesh itself is, as Godot doesn't light one with a mirrored transform.
static func in_hand(id: String, hand: String) -> Array:
	if not hand in Modular.HAND_SLOTS or parts[id]["slot"] == hand:
		return parts[id]["meshes"]
	var m := Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.ZERO)
	return parts[id]["meshes"].map(func(e): return {"mesh": _mirrored(e["mesh"]), "skin": null, "transform": m * (e["transform"] as Transform3D) * m})


static func _mirrored(mesh: Mesh) -> Mesh:
	if not _mirrors.has(mesh):
		var out := ArrayMesh.new()
		for s in mesh.get_surface_count():
			var a := mesh.surface_get_arrays(s)
			for k in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
				var v: PackedVector3Array = a[k]
				for i in v.size():
					v[i].x = -v[i].x
				a[k] = v
			if a[Mesh.ARRAY_TANGENT] != null:
				var t: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
				for i in range(0, t.size(), 4):
					t[i] = -t[i]
					t[i + 3] = -t[i + 3]
				a[Mesh.ARRAY_TANGENT] = t
			var index: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))
			for i in range(0, index.size(), 3):
				var was := index[i]
				index[i] = index[i + 1]
				index[i + 1] = was
			a[Mesh.ARRAY_INDEX] = index
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
			out.surface_set_material(s, mesh.surface_get_material(s))
		_mirrors[mesh] = out
	return _mirrors[mesh]


# Something to strike or shoot with, by the pack's name for it.
static func is_weapon(id: String) -> bool:
	return parts.has(id) and parts[id]["slot"] in Modular.HAND_SLOTS and not ["Shield", "Spellbook", "Mug"].any(func(w): return id.contains(w))


static func parts_for(slot: String) -> Array:
	ensure_loaded()
	var out := []
	for id in parts:
		if goes_in(id, slot) and not parts[id].has("alias") and _main_hand(id) == id:
			out.append(id)
	out.sort()
	return out


# Makes a look safe to use: known keys, numbers in range, colours as hex.
static func clean(look) -> Dictionary:
	var out := {"v": 2, "parts": {}, "tint": {}, "size": 1.0, "width": 1.0, "shape": {}, "face": FaceBuilder.defaults()}
	if not look is Dictionary:
		return out
	var p = look.get("parts", {})
	var t = look.get("tint", {})
	var base = look.get("base", "")
	var slots := SLOTS
	if base is String and _ID.search(base) != null:
		out["base"] = base
		slots = Modular.SLOTS + ["skin", "extras"]
		out["extras"] = []
		var ex = look.get("extras", [])
		if ex is Array:
			for e in ex:
				if e is String and _ID.search(e) != null and not out["extras"].has(e) and out["extras"].size() < Modular.MAX_EXTRAS:
					out["extras"].append(e)
	for slot in slots + ["object"]:
		if not slot in ["skin", "extras", "object"]:
			out["parts"][slot] = str(p.get(slot, "")) if p is Dictionary else ""
		var c = t.get(slot, "") if t is Dictionary else ""
		if c is String and c.is_valid_html_color() and c.length() == 6:
			out["tint"][slot] = c.to_lower()
	var sh = look.get("shape", {})
	out["shape"] = {}
	for k in SHAPES:
		var v = sh.get(k) if sh is Dictionary else null
		if _is_num(v) and absf(float(v) - 1.0) > 0.005:
			out["shape"][k] = maxf(snappedf(float(v), 0.01), 0.01)
	out["hold"] = {}
	var ho = look.get("hold", {})
	for hand in Modular.HAND_SLOTS:
		var h = ho.get(hand) if ho is Dictionary else null
		var kept := {}
		for k in HOLD:
			var v = h.get(k) if h is Dictionary else null
			if _is_num(v) and absf(float(v) - HOLD[k][3]) > 0.004:
				kept[k] = maxf(snappedf(float(v), 0.01), 0.01) if k == "s" else snappedf(float(v), 0.01)
		if not kept.is_empty():
			out["hold"][hand] = kept
	out["face"] = FaceBuilder.clean(look.get("face", {}))
	out["head"] = HeadShape.clean(look.get("head"))
	out["colors"] = HeadShape.clean_colors(look.get("colors"))
	var model := str(look.get("model", ""))
	if CustomModels.is_valid_id(model):
		out["model"] = model
	if is_picture(look.get("pic")):
		out["pic"] = look["pic"]
	if look.get("flat"):
		# One flat picture instead of the parts; art = where it is: pic, else what the rules bot says.
		out["flat"] = 1
		out["art"] = str(out.get("pic", look.get("art", "")))
	elif ObjectFigure.is_object(look.get("obj")):
		out["obj"] = look["obj"]
		if look.get("spec") is Dictionary and look["spec"].get("t") is String and look["spec"]["t"] != "":
			out["spec"] = look["spec"].duplicate()
	for k in ["turn", "tip", "lift"]:
		out[k] = float(look[k]) if _is_num(look.get(k)) and (not out.has("flat") or k == "lift" or (k == "tip" and int(look.get("v", 1)) >= 2)) else 0.0
	out["walk"] = str(look.get("walk", "")) if Moves.GAITS.has(str(look.get("walk", ""))) else "step"
	if look.get("whole"):
		out["whole"] = 1
	out["size"] = maxf(float(look.get("size", 1.0)) if _is_num(look.get("size")) else 1.0, 0.01)
	out["width"] = maxf(float(look.get("width", 1.0)) if _is_num(look.get("width")) else 1.0, 0.01)
	out["height"] = roundi(float(look.get("height", 50))) if _is_num(look.get("height")) else 50
	return out


# How a look's item is moved in the KayKit hand slot (HOLD). There, Y is the way a blade points,
# Z the back of the hand, and X runs along the arm: outwards on the right, inwards on the left.
static func hold_of(look: Dictionary, hand: String) -> Transform3D:
	var h: Dictionary = look.get("hold", {}).get(hand, {})
	if h.is_empty():
		return Transform3D.IDENTITY
	var side := 1.0 if hand == "right" else -1.0
	var turn := Vector3(float(h.get("a", 0.0)), float(h.get("b", 0.0)) * side, float(h.get("c", 0.0)) * side) * PI / 180.0
	return Transform3D(Basis.from_euler(turn).scaled(Vector3.ONE * float(h.get("s", 1.0))),
			Vector3(float(h.get("x", 0.0)) * side, float(h.get("y", 0.0)), float(h.get("z", 0.0))) * CM)


# A picture in Foundry's data folder (pictures.gd); rules-bot/bot.js isPicture.
static func is_picture(path) -> bool:
	return path is String and path.length() <= 400 and not path.contains("..") and not path.contains(":") \
			and path.get_extension().to_lower() in ["png", "jpg", "jpeg", "webp", "bmp", "svg"]


static func _is_num(v) -> bool:
	return v is float or v is int


# Builds the character's model (skeleton, animations and parts). Returns null if
# the rig model can't be loaded. The caller scales and turns it.
static func build(look: Dictionary) -> Node3D:
	ensure_loaded()
	if look.has("flat"):
		match Flat.state(str(look.get("art", ""))):
			Flat.READY: return Flat.build(str(look["art"]))
			Flat.WAITING: return Flat.build("")
		# No usable picture: the 3D character, so nobody is invisible.
		if str(look.get("parts", {}).get("body", "")) == "" and not look.has("base"):
			look = preset("")
	if look.has("obj"):
		var kind := str(look["obj"])
		var ac = AssetCache.instance
		if ObjectFigure.Models.is_import(kind):
			if not CustomModels.has_file(kind.substr(6)):
				return Node3D.new()  # being downloaded: only its name shows until then
		elif ac != null:
			var need: Array = ac.missing(ac.look_files(look))
			if not need.is_empty():
				ac.want_look(need)
				return Node3D.new()
		var figure := ObjectFigure.build(kind, look.get("spec", {}))
		if look.get("tint", {}).has("object"):
			_tint_object(figure, Color.from_string(str(look["tint"]["object"]), Color.WHITE))
		return figure
	var p: Dictionary = look.get("parts", {})
	var custom_id := str(look.get("model", ""))
	if look.has("base") and (custom_id == "" or CustomModels.get_rigged(custom_id).is_empty()):
		# Its files not downloaded yet (no library here): a stand-in until they are.
		var ac = AssetCache.instance
		var waiting := false
		if ac != null and Modular.has_base(str(look["base"])):
			var need: Array = ac.missing(ac.look_files(look))
			if not need.is_empty():
				ac.want_look(need)
				waiting = true
		if Modular.has_base(str(look["base"])) and not waiting:
			var hands := {}
			for slot in Modular.HAND_SLOTS:
				var id := str(p.get(slot, ""))
				if goes_in(id, slot):
					var at := hold_of(look, slot)
					hands[slot] = in_hand(id, slot).map(func(e): return {"mesh": e["mesh"], "transform": at * (e["transform"] as Transform3D)})
			var m := Modular.build(look, hands)
			if m != null:
				HeadShape.apply(m, look)
				return m
		# A base this computer doesn't have: a classic character instead.
		var fallback := preset(preset_order[absi(str(look["base"]).hash()) % preset_order.size()] if not preset_order.is_empty() else "")
		fallback["tint"] = {}
		for k in ["head", "colors"]:
			fallback[k] = {}  # made for the other head
		look = fallback
		p = look.get("parts", {})
	var packed = load(RIG_MODEL)
	if not packed is PackedScene:
		return null
	var root: Node3D = packed.instantiate()
	var skels := root.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		return root
	var skel: Skeleton3D = skels[0]
	# Take off everything the rig model wears; keep its bone attachments.
	for m in root.find_children("*", "MeshInstance3D", true, false):
		m.get_parent().remove_child(m)
		m.free()
	var tints: Dictionary = look.get("tint", {})
	# An imported model (auto-rigged) takes the place of head, body, arms and legs.
	# Until it has downloaded, the character shows with the parts instead.
	var custom := CustomModels.get_rigged(str(look.get("model", "")))
	if not custom.is_empty():
		skel = AutoRig.dress_rig(root, custom)
		root.set_meta("eye_key", "model:" + str(look.get("model", "")))
		if tints.has("body"):
			var mi: MeshInstance3D = skel.get_node("CustomBody")
			var tint := Color.html(str(tints["body"]))
			for s in mi.mesh.get_surface_count():
				mi.set_surface_override_material(s, _tinted_surface(mi.mesh, s, tint))
	for slot in SLOTS:
		if not custom.is_empty() and BODY_SLOTS.has(slot):
			continue
		var id: String = str(p.get(slot, ""))
		if (id == "" or not parts.has(id)) and (slot == "head" or slot == "body"):
			id = "Knight/" + slot  # nobody walks around invisible
		if not goes_in(id, slot):
			continue
		var tint := Color.WHITE
		if tints.has(slot):
			tint = Color.html(str(tints[slot]))
		if slot == "head":
			# The model eye heights are saved for (eyes.gd). A face made in code has its own per setting.
			root.set_meta("eye_key", "part:" + canonical(id) if id != CUSTOM_HEAD else "face:%s/%s" % [look.get("face", {}).get("eye_y", 0.0), look.get("face", {}).get("head_h", 1.0)])
		if id == CUSTOM_HEAD:
			_attachment(skel, "head").add_child(FaceBuilder.build(look.get("face", {})))
			continue
		var holder: Node3D = skel
		if SLOT_BONES.has(slot):
			holder = _attachment(skel, SLOT_BONES[slot])
			if look.get("hold", {}).has(slot):
				var moved := Node3D.new()
				moved.transform = hold_of(look, slot)
				holder.add_child(moved)
				holder = moved
		for e in in_hand(id, slot):
			var mi := MeshInstance3D.new()
			mi.mesh = e["mesh"]
			if e.has("name"):
				mi.name = e["name"]  # eyes.gd finds eyes and hoods by name
			if e["skin"] != null:
				mi.skin = e["skin"]
				mi.skeleton = NodePath("..")
			mi.transform = e["transform"]
			if tint != Color.WHITE:
				mi.material_override = _tinted_material(e["mesh"], tint)
			holder.add_child(mi)
	HeadShape.apply(root, look)
	return root


# Body proportions as bone scales. A scaled bone scales everything below it, so
# the next bone down gets the opposite scale where only one part should change
# (longer arms, same hands). The animations never key scale, so this stays.
static func apply_shape(root: Node, shape: Dictionary) -> void:
	var sk := AutoRig.body_skeleton(root)
	if sk == null:
		return
	var g := func(k: String) -> float: return float(shape.get(k, 1.0))
	var chest: float = g.call("chest")
	var hips: float = g.call("hips")
	var arms: float = g.call("arms")
	var legs: float = g.call("legs")
	_scale_bone(sk, "hips", Vector3(hips, 1.0, hips))
	_scale_bone(sk, "spine", Vector3(1.0 / hips, 1.0, 1.0 / hips))
	_scale_bone(sk, "chest", Vector3(chest, 1.0, chest))
	_scale_bone(sk, "head", Vector3(1.0 / chest, 1.0, 1.0 / chest) * float(g.call("head")))
	for side in ["l", "r"]:
		_scale_bone(sk, "upperarm." + side, Vector3(1.0 / chest, 1.0, 1.0 / chest) * arms)
		_scale_bone(sk, "hand." + side, Vector3.ONE * float(g.call("hands")) / arms)
		_scale_bone(sk, "upperleg." + side, Vector3(1.0 / hips, 1.0, 1.0 / hips) * legs)
		_scale_bone(sk, "foot." + side, Vector3.ONE * float(g.call("feet")) / legs)


static func _scale_bone(sk: Skeleton3D, bone: String, sc: Vector3) -> void:
	var i := AutoRig.find_role(sk, bone)   # KayKit names, or the same bone of another rig
	if i >= 0:
		sk.set_bone_pose_scale(i, sc)


# How far longer legs lift the body so the feet stay on the ground (model units).
static func leg_lift(root: Node, shape: Dictionary) -> float:
	var legs := float(shape.get("legs", 1.0))
	if absf(legs - 1.0) < 0.001:
		return 0.0
	var sk := AutoRig.body_skeleton(root)
	if sk == null:
		return 0.0
	var up := AutoRig.find_role(sk, "upperleg.l")
	var foot := AutoRig.find_role(sk, "foot.l")
	if up < 0 or foot < 0:
		return 0.0
	var length := sk.get_bone_global_rest(up).origin.y - sk.get_bone_global_rest(foot).origin.y
	return (legs - 1.0) * length * AutoRig._global(sk, root).basis.get_scale().y


static func _attachment(skel: Skeleton3D, bone: String) -> BoneAttachment3D:
	for c in skel.get_children():
		if c is BoneAttachment3D and c.bone_name == bone:
			return c
	var a := BoneAttachment3D.new()
	a.bone_name = bone
	skel.add_child(a)
	return a


static func _tinted_surface(mesh: Mesh, surface: int, tint: Color) -> Material:
	var base := mesh.surface_get_material(surface)
	var m: StandardMaterial3D = (base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new())
	m.albedo_color = m.albedo_color * tint
	m.set_meta("tint", tint)  # (head_shape.gd)
	return m


# An object as a body: "tint": {"object": "rrggbb"} colours all of it (not "body": that is the clothes' own).
static func _tint_object(figure: Node, tint: Color) -> void:
	for n: MeshInstance3D in figure.find_children("*", "MeshInstance3D", true, false):
		for i in n.mesh.get_surface_count() if n.mesh != null else 0:
			var base := n.get_active_material(i)
			if base is StandardMaterial3D:
				var m: StandardMaterial3D = base.duplicate()
				m.albedo_color = m.albedo_color * tint
				n.set_surface_override_material(i, m)


static func _tinted_material(mesh: Mesh, tint: Color) -> Material:
	var base := mesh.surface_get_material(0) if mesh.get_surface_count() > 0 else null
	var key := "%d|%s" % [base.get_instance_id() if base else 0, tint.to_html(false)]
	if _tinted.has(key):
		return _tinted[key]
	if _tinted.size() > 300:
		_tinted.clear()  # dragging a colour picker makes many; old ones go with their models
	var m: StandardMaterial3D = (base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new())
	m.albedo_color = m.albedo_color * tint
	_tinted[key] = m
	return m
