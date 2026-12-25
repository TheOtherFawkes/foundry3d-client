extends RefCounted
# Modular characters from the asset libraries (tools/import_assets.py):
# client/assets*/characters/<pack>/ and client/assets*/animations/<pack>/.
#
# Nothing here names a file. Every .gltf/.glb in those folders is read once
# (only its JSON header) and sorted by its skeleton: files whose skins use the
# same bone names form a family, and their parts mix freely on one skeleton.
# Only humanoid families are used (AutoRig.role_of finds hips, head, hands, feet).
#  - The family's animations come from its file with the most animations (for the
#    Quaternius "Universal" family that is the Universal Animation Library).
#  - A base is a file of the family with a mesh named "...Eyes" (a whole body:
#    Universal Base Characters, Fantasy Races). Its skeleton gives the bone rests;
#    it follows the animation file's skeleton through a RetargetModifier3D
#    (AutoRig.retarget), so every body keeps its own proportions.
#  - A family without such a file (Ultimate Modular Men / Women: complete
#    characters on their own rig) gets one base per pack, and parts mix within
#    that pack, using the pack's own animations.
#  - Every other skinned mesh is a part. Its slot comes from words in its name
#    (WORDS): "Male_Ranger_Arms" -> arms, "Hair_Long" -> hair. A slot word followed
#    by more words ("Arms_Bracer", "Feet_Boots") and names with no slot word
#    ("Acc_Pauldrons", "Backpack") are extras, switched on and off one by one.
#  - A file with several parts is a ready-made outfit (preset).
# Male/Female in a name (or men/women in a pack name) keeps clothes on the body
# they were made for; hair, beards and eyebrows fit any head.
#
# Ids: base "<pack>/<file name>" (or "<pack>/all" for a pack base), part
# "<pack>/<mesh name>". A look that names a base this computer doesn't have is
# shown as a classic character (character_parts.gd).

const Textures := preload("res://textures.gd")
const Models := preload("res://models.gd")
const AutoRig := preload("res://auto_rig.gd")
const KAYKIT := "res://models/characters/Knight.glb"
const SLOTS := ["head", "body", "arms", "legs", "feet", "headwear", "hair", "beard", "brows", "right", "left"]
const SLOT_NAMES := {
	"head": "Head", "body": "Body / top", "arms": "Arms / gloves", "legs": "Legs / trousers",
	"feet": "Feet / shoes", "headwear": "Hat / hood", "hair": "Hair", "beard": "Beard",
	"brows": "Eyebrows", "right": "Right hand", "left": "Left hand",
}
const HAND_SLOTS := ["right", "left"]          # hand items: character_parts.gd ids
const ANY_BODY := ["hair", "beard", "brows"]   # fit any head, male or female
const MAX_EXTRAS := 1000000000  # no limit
const METRE := 1.0 / (1.5 * 0.45)  # KayKit units per metre: a square is 1.5 m (models.gd), avatars are scaled 0.45
const GROW := 0.004                 # metres clothes are pushed out over a base body (against flicker)
const CELL := 0.04                  # metres: grid for finding clothing near the body
const TANGENT := 0.035              # metres: how far to the side clothing still counts as "above"
const ALONG := 0.04                 # metres: clothing this far inside or outside the body counts
const DENT := 0.02                 # metres the body is pushed in below the clothes (_fitted)
const ITEM_SCALE := 0.75           # KayKit hand items are made for big chibi hands
# Name words -> slot. Checked in this order of strength: beard, brows, hair,
# headwear beat the body words ("Hair_Beard" is a beard, "Head_Hood" a hood).
const WORDS := {
	"beard": "beard", "moustache": "beard", "mustache": "beard",
	"eyebrows": "brows", "eyebrow": "brows", "brows": "brows",
	"hair": "hair",
	"hood": "headwear", "hat": "headwear", "helmet": "headwear", "helm": "headwear", "cap": "headwear", "crown": "headwear",
	"body": "body", "torso": "body", "top": "body", "shirt": "body",
	"arms": "arms", "arm": "arms", "hands": "arms", "gloves": "arms",
	"legs": "legs", "leg": "legs", "pants": "legs", "trousers": "legs",
	"feet": "feet", "foot": "feet", "shoes": "feet",
	"head": "head", "face": "head",
	"eyes": "eyes",
}
const STRONG := ["beard", "brows", "hair", "headwear"]
# The animations the game plays (KayKit names) -> what other packs call them, best first.
const ANIMS := {
	"Idle": ["Idle_Loop", "Idle", "Idle_Neutral"],
	"Walking_A": ["Jog_Fwd_Loop", "Run", "Walk_Loop", "Walk"],
	"Strolling": ["Walk_Loop", "Walk"],
	"Walking_Backwards": ["Run_Back", "Walk_Back", "Jog_Fwd_Loop", "Walk_Loop", "Walk"],
	"Death_A": ["Death01", "Death"],
	"Hit_A": ["Hit_Chest", "HitRecieve", "HitReceive", "HitReact"],
	"Block": ["Hit_Head", "HitRecieve_2", "HitRecieve", "HitReact"],
	"1H_Melee_Attack_Chop": ["Sword_Attack", "Sword_Slash", "Punch_Cross", "Punch_Right", "Punch"],
	"1H_Ranged_Shoot": ["Pistol_Shoot", "Gun_Shoot", "Spell_Simple_Shoot", "Punch_Jab"],
}
const HEADER_CACHE := "user://modular_headers.json"
const MONTHS := ["jan", "feb", "mar", "apr", "april", "may", "jun", "jul", "july", "aug", "sep", "oct", "nov", "dec"]

# base id -> {label, family, pack, file, anim, gender, meshes: [names], virtual,
#             external, parts: {slot: id}, extras: [ids]} (what the base wears as made)
static var bases := {}
# part id -> {slot ("extra" for extras), label, family, pack, file, mesh, gender}
static var parts := {}
# preset id -> {label, family, pack, gender, parts: {slot: id}, extras: [ids]}
static var presets := {}
static var _scanned := false
static var _data_uri: RegEx
static var _scenes := {}           # file path -> generated scene (kept, never in the tree), or null
static var _fits := {}             # "file|mesh|clothing ids" -> fitted body mesh (_fitted)
static var _mats := {}             # "material|tint|grow" -> material, shared
static var _meshes := {}           # part id or "file|mesh" -> {mesh, skin} or {}
static var _libs := {}             # anim file -> {library name: AnimationLibrary}
static var _kaykit_hands := {}     # "l"/"r" -> {hand: Transform3D, fore: Vector3, slot: Transform3D}


# ---------------------------------------------------------------- the library

static var people := {}         # packs the character editor uses; models with a skeleton from any other pack (animals, monsters, a chest) are in the Objects list instead


static func scan() -> void:
	if _scanned:
		return
	_scanned = true
	var roots := Textures.library_roots()
	var files := []                # {path, pack, external, joints, meshes, anims}
	# Reading the big files' headers takes seconds: keep what was read, per file size and date.
	var cache = JSON.parse_string(FileAccess.get_file_as_string(HEADER_CACHE)) if FileAccess.file_exists(HEADER_CACHE) else null
	if not cache is Dictionary or cache.get("v") != 1:
		cache = {"v": 1, "files": {}}
	var seen := {}
	for ri in roots.size():
		if Textures.is_cache_root(ri):
			continue  # no library here: the Foundry server's list (CATALOG) below
		for sub in ["characters", "animations"]:
			var dir: String = (roots[ri] as String).path_join(sub)
			if not DirAccess.dir_exists_absolute(dir):
				continue
			for pack in DirAccess.get_directories_at(dir):
				for path in _model_files(dir.path_join(pack), 1):
					var stamp := "%d|%d" % [FileAccess.get_size(path), FileAccess.get_modified_time(path)]
					var c = cache["files"].get(path)
					var h: Dictionary
					if c is Dictionary and c.get("stamp") == stamp and c.get("h") is Dictionary:
						h = (c["h"] as Dictionary).duplicate(true)
					else:
						h = _header(path)
						cache["files"][path] = {"stamp": stamp, "h": h.duplicate(true)}
					seen[path] = true
					if h.is_empty():
						continue
					h["path"] = path
					h["pack"] = pack
					h["external"] = ri > 0
					files.append(h)
	for path in cache["files"].keys():
		if not seen.has(path):
			cache["files"].erase(path)
	var out := FileAccess.open(HEADER_CACHE, FileAccess.WRITE)
	if out != null:
		out.store_string(JSON.stringify(cache))
		out.close()
	# Libraries this computer doesn't have: the headers the rules bot shared
	# (asset_cache.gd downloads it, the files themselves come when needed).
	var cat = JSON.parse_string(FileAccess.get_file_as_string(catalog_path())) if FileAccess.file_exists(catalog_path()) else null
	if cat is Dictionary and cat.get("files") is Array:
		for e in cat["files"]:
			if not e is Dictionary:
				continue
			var ri := Textures.LIBRARIES.find(str(e.get("lib", "")))
			var rel := str(e.get("rel", ""))
			if ri < 0 or not Textures.is_cache_root(ri) or rel.contains("..") or not e.get("joints") is Array \
					or not e.get("meshes") is Array or not (e.get("anims") is float or e.get("anims") is int):
				continue
			files.append({"path": (roots[ri] as String).path_join(rel), "pack": str(e.get("pack", "")), "external": ri > 0,
				"joints": e["joints"], "meshes": e["meshes"], "anims": int(e["anims"])})
	var families := {}             # key -> [file infos]
	for f in files:
		var key := ",".join(PackedStringArray(f["joints"]))
		if not families.has(key):
			if not _humanoid(f["joints"]):
				continue
			families[key] = []
		families[key].append(f)
	var fi := 0
	for key in families:
		_add_family("f%d" % fi, families[key])
		fi += 1


# Model files in a folder, and in its subfolders down to `depth`.
static func _model_files(dir: String, depth: int) -> Array:
	var out := []
	for f in DirAccess.get_files_at(dir):
		var ext := str(f).get_extension().to_lower()
		if ext == "gltf" or ext == "glb":
			out.append(dir.path_join(f))
	if depth > 0 and out.is_empty():  # (subfolders only for a pack laid out that way; they repeat the files)
		for d in DirAccess.get_directories_at(dir):
			out.append_array(_model_files(dir.path_join(d), depth - 1))
	return out


# The parts of a glTF file's JSON this needs: skin bone names (sorted), skinned
# mesh names, how many animations. {} if it has no skin or can't be read.
static func _header(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := ""
	if path.get_extension().to_lower() == "glb":
		if f.get_length() < 20 or f.get_buffer(4).get_string_from_ascii() != "glTF":
			return {}
		f.seek(12)
		var n := f.get_32()
		if n <= 0 or n > 16 * 1024 * 1024:
			return {}
		f.seek(20)
		text = f.get_buffer(n).get_string_from_utf8()
	else:
		if f.get_length() > 16 * 1024 * 1024:
			return {}
		text = f.get_as_text()
		if text.length() > 200000:
			# Buffers written into the file (base64): drop them before reading the JSON.
			if _data_uri == null:
				_data_uri = RegEx.create_from_string("\"data:[^\"]*\"")
			text = _data_uri.sub(text, "\"\"", true)
	var j = JSON.parse_string(text)
	if not j is Dictionary or not j.get("skins") is Array or (j["skins"] as Array).is_empty():
		return {}
	var nodes: Array = j.get("nodes", [])
	var joints := []
	for i in j["skins"][0].get("joints", []):
		if i is float and int(i) >= 0 and int(i) < nodes.size():
			joints.append(str(nodes[int(i)].get("name", "")))
	joints.sort()
	var meshes := []
	for n in nodes:
		if n is Dictionary and n.has("mesh") and n.has("skin") and str(n.get("name", "")) != "":
			meshes.append(str(n["name"]))
	var anims: int = (j.get("animations", []) as Array).size() if j.get("animations") is Array else 0
	return {"joints": joints, "meshes": meshes, "anims": anims}


static func _humanoid(joints: Array) -> bool:
	var roles := {}
	for b in joints:
		roles[AutoRig.role_of(str(b))] = true
	for need in ["hips", "head", "upperarm.l", "upperarm.r", "foot.l", "foot.r"]:
		if not roles.has(need):
			return false
	return (roles.has("hand.l") or roles.has("wrist.l")) and (roles.has("hand.r") or roles.has("wrist.r"))


static func _add_family(fam: String, files: Array) -> void:
	var anim_file := {}
	for f in files:
		if anim_file.is_empty() or f["anims"] > anim_file["anims"] \
				or (f["anims"] == anim_file["anims"] and str(anim_file["path"]).get_basename().ends_with("_RM")):
			anim_file = f
	if anim_file["anims"] == 0:
		return  # nothing to move it with
	for f in files:
		people[f["pack"]] = true
	var base_files := []
	for f in files:
		for m in f["meshes"]:
			if slot_of(m) == "eyes":
				base_files.append(f)
				break
	# Parts first (bases list what they wear by part id).
	for f in files:
		if not base_files.is_empty() and f["anims"] > 0 and not base_files.has(f):
			continue  # the animation file's own mannequin
		var file_gender := gender_of(f["path"].get_file()) if gender_of(f["path"].get_file()) != "" else _pack_gender(f["pack"])
		for m in f["meshes"]:
			var slot := slot_of(m)
			if slot == "eyes":
				continue
			var g := gender_of(m) if gender_of(m) != "" else file_gender
			var is_base_file: bool = base_files.has(f)
			if is_base_file and not (slot in ANY_BODY or slot == "headwear" or (slot == "extra" and g != "" and g != file_gender)):
				continue  # the body itself
			var id: String = f["pack"] + "/" + m
			if parts.has(id) and parts[id]["file"] != f["path"] and parts[id]["gender"] != g:
				id = f["pack"] + "/" + str(f["path"]).get_file().get_basename() + "." + m  # same name, other body
			# The same mesh in several files: load it from the file with the most meshes.
			if parts.has(id) and (parts[id]["family"] != fam or _mesh_count(parts[id]["file"], files) >= f["meshes"].size()):
				continue
			parts[id] = {"slot": slot, "label": _label(m), "family": fam, "pack": f["pack"], "file": f["path"],
				"mesh": m, "gender": g, "external": f["external"]}
	if not base_files.is_empty():
		for f in base_files:
			var g := gender_of(f["path"].get_file())
			var id: String = f["pack"] + "/" + str(f["path"]).get_file().get_basename()
			var b := {"label": _label(str(f["path"]).get_file().get_basename()), "family": fam, "pack": f["pack"],
				"file": f["path"], "anim": anim_file["path"], "gender": g, "meshes": [], "virtual": false,
				"external": f["external"], "parts": {}, "extras": []}
			for m in f["meshes"]:
				var pid := _part_id(f["path"], m)
				if pid != "":
					if parts[pid]["slot"] == "extra":
						continue  # another body's piece (an elf's horns in the female file)
					b["parts"][parts[pid]["slot"]] = pid
				else:
					b["meshes"].append(m)
			bases[id] = b
	else:
		# Complete characters on their own rig: one base per pack.
		var packs := {}
		for f in files:
			if not packs.has(f["pack"]) or (packs[f["pack"]]["anims"] == 0 and f["anims"] > 0):
				packs[f["pack"]] = f
		for pack in packs:
			var src: Dictionary = packs[pack] if packs[pack]["anims"] > 0 else anim_file
			bases[pack + "/all"] = {"label": _pack_label(pack), "family": fam, "pack": pack, "file": src["path"],
				"anim": src["path"], "gender": _pack_gender(pack), "meshes": [], "virtual": true,
				"external": src["external"], "parts": {}, "extras": []}
	# Outfits: a file with two parts or more (not the bases themselves).
	for f in files:
		if base_files.has(f) or f["anims"] > 0 and f["meshes"].size() <= 1 \
				or slot_of(str(f["path"]).get_file().get_basename()) != "extra":
			continue  # a body, the animation file, or one piece's file ("Female_Ranger_Arms")
		var p := {"label": _label(str(f["path"]).get_file().get_basename()), "family": fam, "pack": f["pack"],
			"gender": gender_of(f["path"].get_file()) if gender_of(f["path"].get_file()) != "" else _pack_gender(f["pack"]),
			"parts": {}, "extras": []}
		for m in f["meshes"]:
			var pid := _part_id(f["path"], m)
			if pid == "":
				pid = _part_id_any(f["pack"], m)
			if pid == "":
				continue
			if parts[pid]["slot"] == "extra":
				p["extras"].append(pid)
			else:
				p["parts"][parts[pid]["slot"]] = pid
		if p["parts"].size() + p["extras"].size() >= 2:
			presets[f["pack"] + "/" + str(f["path"]).get_file().get_basename()] = p


# The part made from this mesh of this file, "" if none.
static func _part_id(path: String, mesh_name: String) -> String:
	for id in parts:
		if parts[id]["file"] == path and parts[id]["mesh"] == mesh_name:
			return id
	return ""


# The part of this pack with this mesh name, loaded from whichever file.
static func _part_id_any(pack: String, mesh_name: String) -> String:
	for id in parts:
		if parts[id]["pack"] == pack and parts[id]["mesh"] == mesh_name:
			return id
	return ""


static func _mesh_count(path: String, files: Array) -> int:
	for f in files:
		if f["path"] == path:
			return f["meshes"].size()
	return 0


# The slot a mesh name means: a SLOTS key, "eyes", or "extra".
static func slot_of(mesh_name: String) -> String:
	var found := []
	var tokens := mesh_name.to_lower().split("_", false)
	for t in tokens:
		found.append(WORDS.get(t, ""))
	for s in STRONG:
		if found.has(s):
			return s
	for i in found.size():
		var s: String = found[i]
		if s == "" or s == "eyes":
			continue
		# A slot word with more words after it is an add-on ("Arms_Bracer").
		for k in range(i + 1, tokens.size()):
			if gender_of(tokens[k]) == "" and not tokens[k].is_valid_int():
				return "extra"
		return s
	return "eyes" if found.has("eyes") else "extra"


static func gender_of(text: String) -> String:
	var t := text.to_lower()
	if t.contains("female") or t.contains("woman") or t.contains("women"):
		return "female"
	if t.contains("male"):
		return "male"
	return ""


static func _pack_gender(pack: String) -> String:
	var tokens := pack.to_lower().split("-", false)
	if tokens.has("women") or tokens.has("female") or tokens.has("woman"):
		return "female"
	if tokens.has("men") or tokens.has("male") or tokens.has("man"):
		return "male"
	return ""


static func _label(n: String) -> String:
	var words := []
	for w in n.replace("-", "_").split("_", false):
		if w.to_lower() == "fullbody":
			continue
		words.append(w)
	return " ".join(PackedStringArray(words))


static func _pack_label(pack: String) -> String:
	var words := []
	for w in pack.split("-", false):
		if w.is_valid_int() or MONTHS.has(w.to_lower()) or w.contains("T") and w.length() > 8:
			continue
		words.append(w.capitalize())
	return " ".join(PackedStringArray(words))


# Where the downloaded character list lives (asset_cache.gd).
static func catalog_path() -> String:
	return Textures.cache_base.path_join("modular.json")


# Reads the library again (another server, or its list just arrived).
static func reset() -> void:
	_scanned = false
	bases.clear()
	parts.clear()
	presets.clear()
	forget_missing()


# Forgets files that couldn't be read (they may have been downloaded since).
static func forget_missing() -> void:
	for k in _scenes.keys():
		if _scenes[k] == null:
			_scenes.erase(k)
	for k in _meshes.keys():
		if (_meshes[k] as Dictionary).is_empty():
			_meshes.erase(k)


# The files (full paths) a look with a base needs: body, animations, parts.
static func look_files(look: Dictionary) -> Array:
	scan()
	var base_id := str(look.get("base", ""))
	var b: Dictionary = bases.get(base_id, {})
	if b.is_empty():
		return []
	var out := {b["file"]: true, b["anim"]: true}
	var ids := []
	var p = look.get("parts", {})
	if p is Dictionary:
		ids.append_array(p.values())
	var ex = look.get("extras", [])
	if ex is Array:
		ids.append_array(ex)
	if b["virtual"]:
		for slot in ["head", "body", "legs"]:
			var list := parts_for(base_id, slot)
			if not list.is_empty():
				ids.append(list[0])
	for id in ids:
		if parts.has(str(id)):
			out[parts[str(id)]["file"]] = true
	return out.keys()


# ---------------------------------------------------------------- lists for the editor

# Bases, the bundled library's first.
static func base_list() -> Array:
	scan()
	var out := bases.keys()
	out.sort_custom(func(a, b):
		if bases[a]["external"] != bases[b]["external"]:
			return not bases[a]["external"]
		if bases[a]["virtual"] != bases[b]["virtual"]:
			return not bases[a]["virtual"]
		return str(bases[a]["label"]) < str(bases[b]["label"]))
	return out


static func has_base(id: String) -> bool:
	scan()
	return bases.has(id)


# Can this part (or preset) go on this base?
static func fits(base_id: String, item: Dictionary) -> bool:
	var b: Dictionary = bases.get(base_id, {})
	if b.is_empty() or item.get("family") != b["family"]:
		return false
	if b["virtual"]:
		return item.get("pack") == b["pack"]
	if item.get("slot", "") in ANY_BODY:
		return true
	var g := str(item.get("gender", ""))
	return g == "" or b["gender"] == "" or g == b["gender"]


static func parts_for(base_id: String, slot: String) -> Array:
	scan()
	var out := []
	for id in parts:
		if parts[id]["slot"] == slot and fits(base_id, parts[id]):
			out.append(id)
	out.sort_custom(func(a, b): return str(parts[a]["label"]) < str(parts[b]["label"]))
	return out


static func presets_for(base_id: String) -> Array:
	scan()
	var out := []
	for id in presets:
		if fits(base_id, presets[id]):
			out.append(id)
	out.sort_custom(func(a, b): return str(presets[a]["label"]) < str(presets[b]["label"]))
	return out


# The base as it comes (its own hair and eyebrows), optionally in an outfit.
static func base_look(base_id: String, preset_id := "") -> Dictionary:
	scan()
	var b: Dictionary = bases.get(base_id, {})
	var look := {"v": 1, "base": base_id, "parts": {}, "extras": [], "tint": {}}
	if b.is_empty():
		return look
	look["parts"] = (b["parts"] as Dictionary).duplicate()
	look["extras"] = (b["extras"] as Array).duplicate()
	var p: Dictionary = presets.get(preset_id, {})
	if not p.is_empty() and fits(base_id, p):
		for slot in p["parts"]:
			look["parts"][slot] = p["parts"][slot]
		for e in p["extras"]:
			if not look["extras"].has(e):
				look["extras"].append(e)
	return look


# A ready-made modular look picked from a character's name (same on every
# computer that has the same library), or {} when there is no library here.
static func default_look(character_name: String) -> Dictionary:
	var list := []
	for id in base_list():
		if not bases[id]["external"] and not bases[id]["virtual"]:
			list.append(id)
	if list.is_empty():
		return {}
	var h := absi(character_name.strip_edges().to_lower().hash())
	var base_id: String = list[h % list.size()]
	var outfits := []
	for o in presets_for(base_id):
		var local := false        # (outfits from the local-only library: others may lack them)
		for id in (presets[o]["parts"] as Dictionary).values() + presets[o]["extras"]:
			local = local or (parts.has(id) and parts[id]["external"])
		if not local:
			outfits.append(o)
	return base_look(base_id, outfits[(h / 7) % outfits.size()] if not outfits.is_empty() else "")


# ---------------------------------------------------------------- building

# The character for a look with a base: the base's skeleton and animations with
# the chosen parts. hand_items: {"right"/"left": [{mesh, transform}]} (KayKit
# items from character_parts.gd). null if the base isn't here. The result faces
# +Z, is in KayKit units (meta "top" = its height) and plays the KayKit animation
# names (ANIMS), so avatar.gd treats it like any other character.
static func build(look: Dictionary, hand_items: Dictionary) -> Node3D:
	scan()
	var base_id := str(look.get("base", ""))
	var b: Dictionary = bases.get(base_id, {})
	if b.is_empty():
		return null
	var tmpl := _scene(b["anim"])
	var body_src := _scene(b["file"])
	if tmpl == null or body_src == null or _skeleton(tmpl) == null or _skeleton(body_src) == null:
		return null
	var inner: Node3D = tmpl.duplicate()
	var sk := _skeleton(inner)
	for m in inner.find_children("*", "MeshInstance3D", true, false):
		m.get_parent().remove_child(m)
		m.free()
	for a in inner.find_children("*", "BoneAttachment3D", true, false):
		a.get_parent().remove_child(a)
		a.free()
	if b["anim"] != b["file"]:
		# This body's rests on a copy that follows the animated skeleton (AutoRig.retarget).
		var rests := {}
		var body_sk := _skeleton(body_src)
		for i in body_sk.get_bone_count():
			rests[body_sk.get_bone_name(i)] = body_sk.get_bone_rest(i)
		sk = AutoRig.retarget(sk, rests)
	_use_animations(inner, b["anim"])
	var tints: Dictionary = look.get("tint", {})
	var top := 0.0
	var p: Dictionary = (look.get("parts", {}) as Dictionary).duplicate()
	if b["virtual"]:
		# A pack base has no body of its own: nobody walks around invisible.
		for slot in ["head", "body", "legs"]:
			var id := str(p.get(slot, ""))
			if not (parts.has(id) and parts[id]["slot"] == slot and fits(base_id, parts[id])):
				var ids := parts_for(base_id, slot)
				if not ids.is_empty():
					p[slot] = ids[0]
	var cover := _cover(base_id, p)
	for mesh_name in b["meshes"]:
		var fitted: Mesh = null
		if _is_fitted(mesh_name, cover):
			fitted = _fitted(sk, b["file"], mesh_name, cover)
		top = maxf(top, _add_mesh(sk, b["file"], mesh_name, tints.get("skin", ""), 0.0, fitted))
	for slot in SLOTS:
		if slot in HAND_SLOTS:
			continue
		var id := str(p.get(slot, ""))
		if parts.has(id) and parts[id]["slot"] == slot and fits(base_id, parts[id]):
			top = maxf(top, _add_mesh(sk, parts[id]["file"], parts[id]["mesh"], tints.get(slot, ""),
				0.0 if slot in ANY_BODY else _grow(b)))
	var extras = look.get("extras", [])
	if extras is Array:
		for id in extras:
			if parts.has(str(id)) and parts[str(id)]["slot"] == "extra" and fits(base_id, parts[str(id)]):
				_add_mesh(sk, parts[str(id)]["file"], parts[str(id)]["mesh"], tints.get("extras", ""), _grow(b) * 1.5)
	for slot in HAND_SLOTS:
		var entries = hand_items.get(slot, [])
		if entries is Array and not entries.is_empty():
			_hold(inner, sk, "r" if slot == "right" else "l", entries)
	var sk_scale := AutoRig._global(sk, inner).basis.get_scale().y
	inner.scale = Vector3.ONE * METRE
	var root := Node3D.new()
	root.name = "Character"
	root.add_child(inner)
	root.set_meta("top", top * sk_scale * METRE if top > 0.0 else 1.8 * METRE)
	# The model eye heights are saved for (eyes.gd): the head decides, else the body.
	var head_id := str(p.get("head", ""))
	root.set_meta("eye_key", "part:" + head_id if parts.has(head_id) else "base:" + base_id)
	return root


# Clothes that cover the body: the body is pushed in under them (_fitted).
static func _cover(base_id: String, p: Dictionary) -> Array:
	var cover := []
	if not bases[base_id]["virtual"]:
		for slot in ["body", "arms", "legs", "feet"]:
			var id := str(p.get(slot, ""))
			if parts.has(id) and parts[id]["slot"] == slot and fits(base_id, parts[id]):
				cover.append(id)
	return cover


static func _is_fitted(mesh_name, cover: Array) -> bool:
	return not cover.is_empty() and not str(mesh_name).to_lower().contains("eye")


static func _fit_key(file: String, mesh_name: String, cover: Array) -> String:
	var sorted := cover.duplicate()
	sorted.sort()
	return file + "|" + mesh_name + "|" + ",".join(PackedStringArray(sorted))


# The bodies this look needs that aren't fitted yet, for scene_warm.gd: key -> what
# fit() works on in the background. Its files have been read. skeletons: base file -> its
# skeleton, shared by the jobs (the caller frees them).
static func fit_jobs(look: Dictionary, skeletons: Dictionary) -> Dictionary:
	var out := {}
	var base_id := str(look.get("base", ""))
	if not has_base(base_id):
		return out
	var b: Dictionary = bases[base_id]
	var cover := _cover(base_id, look.get("parts", {}))
	for mesh_name in b["meshes"]:
		var key := _fit_key(b["file"], mesh_name, cover)
		if not _is_fitted(mesh_name, cover) or _fits.has(key):
			continue
		if _scene(b["anim"]) == null or _scene(b["file"]) == null or _entry(b["file"], mesh_name).is_empty():
			continue
		var sk_key: String = b["anim"] + "|" + b["file"]
		if not skeletons.has(sk_key):
			# The same rests as in build().
			var from := _skeleton(_scene(b["anim"]))
			var body := _skeleton(_scene(b["file"]))
			if from == null or body == null:
				continue
			var sk := Skeleton3D.new()
			for i in from.get_bone_count():
				sk.add_bone(from.get_bone_name(i))
			for i in from.get_bone_count():
				var there := body.find_bone(from.get_bone_name(i))
				sk.set_bone_parent(i, from.get_bone_parent(i))
				sk.set_bone_rest(i, body.get_bone_rest(there) if there >= 0 else from.get_bone_rest(i))
			sk.get_bone_global_rest(0)  # works them all out: from now on it is only read
			skeletons[sk_key] = sk
		out[key] = {"key": key, "sk": skeletons[sk_key], "base": _entry(b["file"], mesh_name), "clothes": _clothes(cover)}
	return out


static func _clothes(cover: Array) -> Array:
	return cover.map(func(id): return _entry(parts[id]["file"], parts[id]["mesh"])).filter(func(e): return not e.is_empty())


# The base's mesh pushed in where clothes lie over it. Clothes are made on one
# body shape; a bulkier base (Superhero) would poke through them. Every body
# point with a piece of clothing close above it (along its normal, from 4 cm
# inside to 4 cm outside) goes DENT below that clothing. Points sharing a spot
# move together, so the body doesn't crack. Kept per base mesh and clothing set.
static func _fitted(sk: Skeleton3D, file: String, mesh_name: String, cover: Array) -> Mesh:
	var key := _fit_key(file, mesh_name, cover)
	if _fits.has(key):
		return _fits[key]
	var base := _entry(file, mesh_name)
	if base.is_empty():
		return null
	keep_fit(key, fit(sk, base, _clothes(cover)))
	return _fits[key]


static func keep_fit(key: String, mesh: Mesh) -> void:
	if _fits.size() > 200:
		_fits.clear()
	_fits[key] = mesh


# Also in the background (scene_warm.gd). base, clothes: from _entry.
static func fit(sk: Skeleton3D, base: Dictionary, clothes: Array) -> Mesh:
	# Clothing points in the skeleton's rest pose, in cells of CELL metres.
	var cells := {}
	var cpos := PackedVector3Array()
	for e in clothes:
		cpos.append_array(_rest_points(e, sk)[0])
	for i in cpos.size():
		var c := Vector3i((cpos[i] / CELL).floor())
		if not cells.has(c):
			cells[c] = PackedInt32Array()
		cells[c].append(i)
	var mesh: Mesh = base["mesh"]
	var rest: PackedVector3Array = _rest_points(base, sk)[0]
	var off := 0
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		if nrm.size() == pos.size():
			var push := {}            # spot -> depth (worked out once per spot)
			var spot := []
			spot.resize(pos.size())
			var ext := ALONG + CELL * 0.5
			for i in pos.size():
				var p := rest[off + i] if off + i < rest.size() else pos[i]
				var k := Vector3i((p * 2000.0).round())
				spot[i] = k
				if push.has(k):
					continue
				var n := nrm[i]
				# The cells within reach: this one and its neighbours on the near side.
				var f := p / CELL
				var c := Vector3i(f.floor())
				var o := Vector3i(1 if f.x - c.x >= 0.5 else -1, 1 if f.y - c.y >= 0.5 else -1, 1 if f.z - c.z >= 0.5 else -1)
				var need := -1.0
				for dx in [0, o.x]:
					for dy in [0, o.y]:
						for dz in [0, o.z]:
							var list = cells.get(c + Vector3i(dx, dy, dz))
							if list == null:
								continue
							for j in list:
								var d := cpos[j] - p
								var along := d.dot(n)
								if along < -ALONG or along > ALONG or d.length_squared() - along * along > TANGENT * TANGENT:
									continue
								need = maxf(need, -along)
				push[k] = need + DENT if need > -ext else 0.0
			for i in pos.size():
				var dd: float = push.get(spot[i], 0.0)
				if dd > 0.0:
					pos[i] -= nrm[i] * dd
			arr[Mesh.ARRAY_VERTEX] = pos
		off += pos.size()
		out.add_surface_from_arrays(mesh.surface_get_primitive_type(s), arr, [], {},
			mesh.surface_get_format(s) & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | (0xFFF << Mesh.ARRAY_FORMAT_CUSTOM_BASE)))
		out.surface_set_material(s, mesh.surface_get_material(s))
	return out


# A skinned mesh's points (and normals) in the rest pose of this skeleton.
static func _rest_points(e: Dictionary, sk: Skeleton3D) -> Array:
	var skin: Skin = e["skin"]
	var mats := []
	for i in skin.get_bind_count():
		var bi := sk.find_bone(str(skin.get_bind_name(i)))
		mats.append(sk.get_bone_global_rest(bi) * skin.get_bind_pose(i) if bi >= 0 else Transform3D.IDENTITY)
	var out := PackedVector3Array()
	var outn := PackedVector3Array()
	var mesh: Mesh = e["mesh"]
	for s in mesh.get_surface_count():
		var arr: Array = mesh.surface_get_arrays(s)
		var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones = arr[Mesh.ARRAY_BONES]
		var weights = arr[Mesh.ARRAY_WEIGHTS]
		var per: int = bones.size() / maxi(pos.size(), 1) if bones != null and weights != null else 0
		for i in pos.size():
			var m := Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)
			var total := 0.0
			for k in per:
				var w: float = weights[i * per + k]
				var bi: int = bones[i * per + k]
				if w <= 0.0 or bi >= mats.size():
					continue
				var t: Transform3D = mats[bi]
				m.basis.x += t.basis.x * w
				m.basis.y += t.basis.y * w
				m.basis.z += t.basis.z * w
				m.origin += t.origin * w
				total += w
			out.append(m * pos[i] if total > 0.0 else pos[i])
	return [out, outn]


# Clothes are made on one body shape; a bulkier base (Superhero) pokes through
# them. Pushing clothes out along their normals (in metres) hides most of that.
static func _grow(b: Dictionary) -> float:
	return 0.0 if b["virtual"] else GROW


static func _scene(path: String) -> Node3D:
	if not _scenes.has(path):
		keep_file(path, read_file(path))
	return _scenes[path]


# A character file as [scene or null, its GLTFState], also in the background (scene_warm.gd).
static func read_file(path: String) -> Array:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var root = null
	# Image files load once at the Graphics quality size, shared with every model (models.gd);
	# images inside the file are limited the same way. Kept in _scenes: a file loads once.
	var ok := path.get_extension().to_lower() == "gltf" and Models._append_shared(doc, state, path)
	if not ok:
		doc = GLTFDocument.new()
		state = GLTFState.new()
		ok = doc.append_from_file(path, state) == OK
	if ok:
		root = doc.generate_scene(state)
	if root != null and not root is Node3D:
		root.free()
		root = null
	return [root, state]


static func keep_file(path: String, r: Array) -> void:
	var root = r[0]
	if _scenes.has(path):
		if root != null:
			root.free()  # read twice at the same time
		return
	if root != null:
		Models.limit_textures(r[1])
	else:
		push_warning("Could not read character file " + path)
	_scenes[path] = root


static func _skeleton(root: Node) -> Skeleton3D:
	var list := root.find_children("*", "Skeleton3D", true, false)
	return list[0] if not list.is_empty() else null


# Adds one skinned mesh from a file; binds by bone name, so it follows this
# skeleton. Returns the mesh's top (skeleton space), 0 if it isn't there.
static func _add_mesh(sk: Skeleton3D, file: String, mesh_name: String, tint, grow := 0.0, mesh: Mesh = null) -> float:
	var e := _entry(file, mesh_name)
	if e.is_empty():
		return 0.0
	if mesh != null:
		e = e.duplicate()
		e["mesh"] = mesh
	var out := MeshInstance3D.new()
	out.name = mesh_name
	out.mesh = e["mesh"]
	out.skin = e["skin"]
	sk.add_child(out)
	out.skeleton = NodePath("..")
	var c := Color.html(tint) if tint is String and tint != "" and tint.is_valid_html_color() else Color.WHITE
	if c != Color.WHITE or grow > 0.0:
		for s in (e["mesh"] as Mesh).get_surface_count():
			var base := (e["mesh"] as Mesh).surface_get_material(s)
			var mk := "%d|%s|%.3f" % [base.get_instance_id() if base != null else 0, c.to_html(false), grow]
			if not _mats.has(mk):
				if _mats.size() > 300:
					_mats.clear()  # dragging a colour picker makes many
				var mat: StandardMaterial3D = base.duplicate() if base is StandardMaterial3D else StandardMaterial3D.new()
				mat.albedo_color = mat.albedo_color * c
				mat.set_meta("tint", c)  # (head_shape.gd)
				if grow > 0.0:
					mat.grow = true
					mat.grow_amount = grow
				_mats[mk] = mat
			out.set_surface_override_material(s, _mats[mk])
	return e["top"]


# A mesh of a file with its skin rebuilt to bind by bone name: {mesh, skin, top}, or {}.
static func _entry(file: String, mesh_name: String) -> Dictionary:
	var key := file + "|" + mesh_name
	if not _meshes.has(key):
		_meshes[key] = {}
		var src := _scene(file)
		if src != null:
			for m in src.find_children("*", "MeshInstance3D", true, false):
				var mi: MeshInstance3D = m
				if str(mi.name) != mesh_name or mi.mesh == null:
					continue
				var src_sk := mi.get_node_or_null(mi.skeleton) as Skeleton3D
				if src_sk == null:
					src_sk = _skeleton(src)
				var skin := Skin.new()
				if mi.skin != null:
					for i in mi.skin.get_bind_count():
						var bn := str(mi.skin.get_bind_name(i))
						if bn == "" and src_sk != null and mi.skin.get_bind_bone(i) >= 0:
							bn = src_sk.get_bone_name(mi.skin.get_bind_bone(i))
						skin.add_named_bind(bn, mi.skin.get_bind_pose(i))
				_meshes[key] = {"mesh": mi.mesh, "skin": skin, "top": mi.mesh.get_aabb().end.y}
				break
	return _meshes[key]


# The animations under the names the game plays. They stay as they are: another
# body follows the animated skeleton (AutoRig.retarget) and keeps its proportions.
static func _use_animations(inner: Node, anim_file: String) -> void:
	var list := inner.find_children("*", "AnimationPlayer", true, false)
	if list.is_empty():
		return
	var ap: AnimationPlayer = list[0]
	var key := anim_file
	if not _libs.has(key):
		var made := {}
		for ln in ap.get_animation_library_list():
			var lib := ap.get_animation_library(ln)
			var copy := AnimationLibrary.new()
			for an in lib.get_animation_list():
				copy.add_animation(an, lib.get_animation(an))
			made[ln] = copy
		# The game's names, on the library that has the animations.
		for ln in made:
			var copy: AnimationLibrary = made[ln]
			for game_name in ANIMS:
				if copy.has_animation(game_name):
					continue
				for cand in ANIMS[game_name]:
					if copy.has_animation(cand):
						var a: Animation = copy.get_animation(cand).duplicate()
						a.loop_mode = Animation.LOOP_LINEAR if game_name in ["Idle", "Walking_A", "Strolling", "Walking_Backwards"] else Animation.LOOP_NONE
						copy.add_animation(game_name, a)
						break
		if _libs.size() > 20:
			_libs.clear()
		_libs[key] = made
	var libs: Dictionary = _libs[key]
	for ln in ap.get_animation_library_list():
		ap.remove_animation_library(ln)
	for ln in libs:
		ap.add_animation_library(ln, libs[ln])
	ap.stop()


# A KayKit hand item in this skeleton's hand, held the way the KayKit hand slot
# holds it: turned by how the forearm points, placed off the hand bone as far as
# the KayKit slot is off its hand.
static func _hold(inner: Node3D, sk: Skeleton3D, side: String, entries: Array) -> void:
	var hand := AutoRig.find_role(sk, "hand." + side)
	if hand < 0:
		return
	var kk := _kaykit_hand(side)
	var grip := Transform3D.IDENTITY
	var unit := ITEM_SCALE / (METRE * AutoRig._global(sk, inner).basis.get_scale().y)
	var h := sk.get_bone_global_rest(hand)
	if not kk.is_empty():
		var fore := AutoRig.find_role(sk, "lowerarm." + side)
		var dir_t := (h.origin - sk.get_bone_global_rest(fore).origin).normalized() if fore >= 0 else Vector3(-1.0 if side == "r" else 1.0, 0, 0)
		var dir_k: Vector3 = ((kk["hand"] as Transform3D).origin - kk["fore"]).normalized()
		var q := Quaternion(dir_k, dir_t) if dir_k.dot(dir_t) > -0.999 else Quaternion(Vector3.UP, PI)
		var slot: Transform3D = kk["slot"]
		var want := Transform3D(Basis(q) * slot.basis.orthonormalized().scaled(Vector3.ONE * unit),
			h.origin + q * (slot.origin - (kk["hand"] as Transform3D).origin) * unit)
		grip = h.affine_inverse() * want
	var att := BoneAttachment3D.new()
	att.bone_name = sk.get_bone_name(hand)
	sk.add_child(att)
	var holder := Node3D.new()
	holder.transform = grip
	att.add_child(holder)
	for e in entries:
		var mi := MeshInstance3D.new()
		mi.mesh = e["mesh"]
		mi.transform = e["transform"]
		holder.add_child(mi)


static func _kaykit_hand(side: String) -> Dictionary:
	if _kaykit_hands.is_empty():
		_kaykit_hands["_"] = true
		var packed = load(KAYKIT)
		if packed is PackedScene:
			var root: Node = packed.instantiate()
			var sk := _skeleton(root)
			if sk != null:
				for s in ["l", "r"]:
					var hand := sk.find_bone("hand." + s)
					var fore := sk.find_bone("lowerarm." + s)
					var slot := sk.find_bone("handslot." + s)
					if hand >= 0 and fore >= 0 and slot >= 0:
						_kaykit_hands[s] = {"hand": sk.get_bone_global_rest(hand),
							"fore": sk.get_bone_global_rest(fore).origin, "slot": sk.get_bone_global_rest(slot)}
			root.free()
	return _kaykit_hands.get(side, {})
