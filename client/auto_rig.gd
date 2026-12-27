extends RefCounted
# Auto-rigging: turns any humanoid 3D model (GLB/GLTF, VRM, FBX, OBJ, STL) that
# stands in a T-pose or A-pose into a character that plays the KayKit animations.
#
# How it works (all in plain code, no external tools):
#  1. Load the file and gather every mesh in its rest pose, in one space.
#  2. Stand it up (Y up), turn it to face +Z (the feet point forward), cut off a
#     miniature's base, scale it to KayKit height, and simplify very dense meshes.
#  3. Draw its front silhouette and find landmarks: crotch, legs, the arms (traced
#     from the hand tips in to the armpits) and the top of the head. The same is
#     done once for the KayKit Knight, so each KayKit joint can be moved to the
#     matching place on the new body ("same spot relative to the landmarks").
#  4. Weight every vertex to the nearest bones (bone thickness taken into account,
#     blended with neighbouring bones so elbows and knees bend smoothly).
#  5. The result is a GLB with the KayKit bone names: a skeleton fitted to the
#     model plus the skinned mesh. Any client can load it (load_rigged) and put
#     it on the KayKit rig with the animations (character_parts.gd).
#
# A GLB made in Blender with the KayKit bone names (rigged by hand) works too:
# load_rigged accepts it as it is.

const RIG_MODEL := "res://models/characters/Knight.glb"
const KAYKIT_BODY := ["Knight_ArmLeft", "Knight_ArmRight", "Knight_Body", "Knight_Head", "Knight_LegLeft", "Knight_LegRight"]
const EXTENSIONS := ["glb", "gltf", "vrm", "fbx", "obj", "stl"]
const MAX_TRIANGLES := 40000      # denser models are simplified to about this
const MAX_TEXTURE := 512          # textures are shrunk to this many pixels a side
const ROWS := 256                 # silhouette resolution (rows over the full height)
const BLEND := 1.5               # lower = softer bends at the joints

# Bones that move the skin: bone -> [end of its segment (bone name or special), side].
# Special ends: "@top" head top, "@tip.l/r" hand tips, "@toe.l/r" toe tips.
const DEFORM := {
	"hips": ["spine", ""], "spine": ["chest", ""], "chest": ["head", ""], "head": ["@top", ""],
	"upperarm.l": ["lowerarm.l", "l"], "lowerarm.l": ["wrist.l", "l"], "wrist.l": ["hand.l", "l"], "hand.l": ["@tip.l", "l"],
	"upperarm.r": ["lowerarm.r", "r"], "lowerarm.r": ["wrist.r", "r"], "wrist.r": ["hand.r", "r"], "hand.r": ["@tip.r", "r"],
	"upperleg.l": ["lowerleg.l", "l"], "lowerleg.l": ["foot.l", "l"], "foot.l": ["toes.l", "l"], "toes.l": ["@toe.l", "l"],
	"upperleg.r": ["lowerleg.r", "r"], "lowerleg.r": ["foot.r", "r"], "foot.r": ["toes.r", "r"], "toes.r": ["@toe.r", "r"],
}
# Neighbours a vertex may blend with (bones meeting at a joint).
const NEIGHBOURS := {
	"hips": ["spine", "upperleg.l", "upperleg.r"], "spine": ["hips", "chest"],
	"chest": ["spine", "head", "upperarm.l", "upperarm.r"], "head": ["chest"],
	"upperarm.l": ["chest", "lowerarm.l"], "lowerarm.l": ["upperarm.l", "wrist.l"], "wrist.l": ["lowerarm.l", "hand.l"], "hand.l": ["wrist.l"],
	"upperarm.r": ["chest", "lowerarm.r"], "lowerarm.r": ["upperarm.r", "wrist.r"], "wrist.r": ["lowerarm.r", "hand.r"], "hand.r": ["wrist.r"],
	"upperleg.l": ["hips", "lowerleg.l"], "lowerleg.l": ["upperleg.l", "foot.l"], "foot.l": ["lowerleg.l", "toes.l"], "toes.l": ["foot.l"],
	"upperleg.r": ["hips", "lowerleg.r"], "lowerleg.r": ["upperleg.r", "foot.r"], "foot.r": ["lowerleg.r", "toes.r"], "toes.r": ["foot.r"],
}

# Bone names of other rigs (Unreal/Quaternius "upperarm_l", Mixamo "mixamorig:LeftArm",
# Blender "upper_arm.L", VRM "J_Bip_L_UpperArm") -> the KayKit role. role_of() strips
# prefixes and the side, then looks the rest up here.
const ROLE_WORDS := {
	"hips": "hips", "pelvis": "hips", "hip": "hips",
	"spine": "spine", "spine01": "spine", "abdomen": "spine",
	"chest": "chest", "upperchest": "chest", "spine03": "chest", "spine2": "chest",
	"neck": "neck", "neck01": "neck", "head": "head",
	"shoulder": "shoulder", "clavicle": "shoulder",
	"upperarm": "upperarm", "arm": "upperarm",
	"lowerarm": "lowerarm", "forearm": "lowerarm", "elbow": "lowerarm",
	"wrist": "wrist", "hand": "hand",
	"upperleg": "upperleg", "thigh": "upperleg", "upleg": "upperleg",
	"lowerleg": "lowerleg", "calf": "lowerleg", "shin": "lowerleg", "leg": "lowerleg", "knee": "lowerleg",
	"foot": "foot", "ankle": "foot",
	"toes": "toes", "toe": "toes", "toebase": "toes", "ball": "toes",
}
const ROLE_PREFIXES := ["mixamorig:", "mixamorig_", "mixamorig", "def-", "def_", "orgs-", "bip01_", "bip01 ", "bip001 ", "j_bip_", "c_"]

static var _kaykit := {}          # landmarks + rest pose of the KayKit Knight (made once)
const RetargetHips := preload("res://retarget_hips.gd")   # scales the hips' movement after retargeting


# ---------------------------------------------------------------- public

# Options: up "auto" | "y" | "z"; turn "auto" | 0 | 90 | 180 | 270 (degrees);
# base: fraction of the height to cut off at the bottom, -1 = guess.
static func default_options() -> Dictionary:
	return {"up": "auto", "turn": "auto", "base": -1.0}


# The whole job: file -> {ok, glb (bytes), info, error}.
# Slow for big files: call from a thread (no scene tree access in here).
static func rig_file(path: String, options := {}) -> Dictionary:
	var opts := default_options()
	opts.merge(options, true)
	var src := load_surfaces(path)
	if src.has("error"):
		return {"ok": false, "error": src["error"]}
	var surfaces: Array = src["surfaces"]
	var info := {"triangles_in": _count_tris(surfaces), "file": path.get_file(), "_joints": src["joints"]}
	var prep := _prepare(surfaces, opts, info)
	if prep.has("error"):
		return {"ok": false, "error": prep["error"]}
	surfaces = prep["surfaces"]
	var kk := kaykit()
	if kk.is_empty():
		return {"ok": false, "error": "The KayKit rig is missing."}
	var lm := landmarks(surfaces)
	info["warnings"] = lm["warnings"]
	var joints := fit_joints(kk, lm)
	var named: Dictionary = info["_joints"]
	info.erase("_joints")
	if _use_named_joints(joints, named):
		info["warnings"].append("Used the model's own skeleton for the joints (%d bones recognised)." % named.size())
	_skin(surfaces, joints, lm)
	var scene := build_scene(surfaces, joints)
	var glb := export_glb(scene)
	if glb.is_empty():
		scene.free()
		return {"ok": false, "error": "Could not write the rigged model."}
	scene.free()   # (kept alive, it crashed exported builds on the next import)
	info["triangles"] = _count_tris(surfaces)
	info["bytes"] = glb.size()
	return {"ok": true, "glb": glb, "info": info}


# Reads a rigged GLB (ours, or hand-rigged with KayKit bone names) and returns
# {rests: {bone: Transform3D local rest}, mesh: ArrayMesh, binds: {bone: Transform3D}}
# or {} when it isn't usable.
static func load_rigged(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 20 or bytes.slice(0, 4).get_string_from_ascii() != "glTF":
		return {}
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(bytes, "", state) != OK:
		return {}
	var root = doc.generate_scene(state)
	if root == null:
		return {}
	var out := {}
	var skels: Array = root.find_children("*", "Skeleton3D", true, false)
	var meshes: Array = root.find_children("*", "MeshInstance3D", true, false)
	if skels.is_empty() or meshes.is_empty():
		root.free()
		return {}
	var sk: Skeleton3D = skels[0]
	var rests := {}
	for i in sk.get_bone_count():
		rests[_bone_name(sk.get_bone_name(i))] = sk.get_bone_rest(i)
	if not rests.has("hips") or not rests.has("upperarm.l"):
		root.free()
		return {}
	# glTF keeps unweighted bones (the hand slots) as plain nodes under the hands.
	for n in root.find_children("handslot*", "Node3D", true, false):
		if n.get_parent() is BoneAttachment3D:
			rests[_bone_name(str(n.name))] = (n as Node3D).transform
	# One mesh with all surfaces; binds by bone name.
	var mesh := ArrayMesh.new()
	var binds := {}
	var bind_list := []
	for mi: MeshInstance3D in meshes:
		if mi.mesh == null or mi.skin == null:
			continue
		var names := []
		for b in mi.skin.get_bind_count():
			var bn := str(mi.skin.get_bind_name(b))
			if bn == "":
				bn = sk.get_bone_name(mi.skin.get_bind_bone(b))
			bn = _bone_name(bn)
			names.append(bn)
			if not binds.has(bn):
				bind_list.append(bn)
			binds[bn] = mi.skin.get_bind_pose(b)
		for s in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(s)
			# Bone numbers become indices into our own bind list (by name).
			var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES] if arr[Mesh.ARRAY_BONES] != null else PackedInt32Array()
			for k in bones.size():
				bones[k] = bind_list.find(names[bones[k]]) if bones[k] < names.size() else 0
			arr[Mesh.ARRAY_BONES] = bones
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mi.mesh.surface_get_material(s))
	root.free()
	if mesh.get_surface_count() == 0:
		return {}
	out["rests"] = rests
	out["mesh"] = mesh
	out["binds"] = binds
	out["bind_order"] = bind_list
	return out


# The KayKit role of a bone of any common rig ("hips", "upperarm.l", "hand.r",
# "foot.l" ...), or "" when the name means nothing known.
static func role_of(bone: String) -> String:
	var n := bone.to_lower().strip_edges()
	for pre in ROLE_PREFIXES:
		if n.begins_with(pre):
			n = n.substr(pre.length())
	n = n.replace(" ", "_")
	var side := ""
	for s in ["l", "r"]:
		var word := "left" if s == "l" else "right"
		for end in ["." + s, "_" + s, "-" + s, "." + word, "_" + word]:
			if side == "" and n.length() > end.length() and n.ends_with(end):
				side = s
				n = n.substr(0, n.length() - end.length())
		for pre in [word, s + "_", s + "."]:
			if side == "" and n.length() > pre.length() and n.begins_with(pre):
				side = s
				n = n.substr(pre.length())
	n = n.replace("_", "").replace(".", "").replace("-", "")
	var role: String = ROLE_WORDS.get(n, "")
	if role == "":
		return ""
	var sided := not (role in ["hips", "spine", "chest", "neck", "head"])
	if sided != (side != ""):
		return ""
	return role + ("." + side if sided else "")


# The bone of a skeleton that plays a KayKit role: the KayKit name itself, else
# the first bone whose role_of matches (a hand falls back to the wrist). -1 if none.
static func find_role(sk: Skeleton3D, role: String) -> int:
	var i := sk.find_bone(role)
	if i >= 0:
		return i
	for b in sk.get_bone_count():
		if role_of(sk.get_bone_name(b)) == role:
			return b
	if role.begins_with("hand."):
		return find_role(sk, "wrist." + role.get_slice(".", 1))
	return -1


# glTF turns "upperarm.l" into "upperarm_l"; Blender users may write either.
static func _bone_name(n: String) -> String:
	if n.length() > 2 and (n.ends_with("_l") or n.ends_with("_r")):
		return n.substr(0, n.length() - 2) + "." + n.right(1)
	return n


# Puts a rigged model (from load_rigged) on a KayKit rig instance: the rig keeps
# playing the KayKit animations, and a copy of its skeleton with the model's bone
# rests follows it (retarget) and carries the mesh. rig_root = an instance of
# Knight.glb with its meshes removed. Returns the skeleton that carries the mesh
# (hats and hand items go on it).
static func dress_rig(rig_root: Node3D, rigged: Dictionary) -> Skeleton3D:
	var sk: Skeleton3D = rig_root.find_children("*", "Skeleton3D", true, false)[0]
	var rests: Dictionary = rigged["rests"]
	var body := retarget(sk, _straight_arms(sk, rests))
	var skin := Skin.new()
	for bn in rigged["bind_order"]:
		skin.add_named_bind(bn, rigged["binds"][bn])
	var mi := MeshInstance3D.new()
	mi.name = "CustomBody"
	mi.mesh = rigged["mesh"]
	mi.skin = skin
	body.add_child(mi)
	mi.skeleton = NodePath("..")
	return body


# The rests with the arms along the rig's own T-pose. The animations turn the arms away from their
# rest, so a model made in an A-pose would lower them twice, into its body. (The mesh stays in its
# own pose: that is in the binds.) Works on bones that are drawn elsewhere, too: only directions count.
static func _straight_arms(rig: Skeleton3D, rests: Dictionary) -> Dictionary:
	var sk: Skeleton3D = Skeleton3D.new()
	for i in rig.get_bone_count():
		sk.add_bone(rig.get_bone_name(i))
	for i in rig.get_bone_count():
		sk.set_bone_parent(i, rig.get_bone_parent(i))
		sk.set_bone_rest(i, rests.get(rig.get_bone_name(i), rig.get_bone_rest(i)))
	var out := rests.duplicate()
	for side in ["l", "r"]:
		for pair in [["upperarm.", "lowerarm."], ["lowerarm.", "hand."]]:
			var a := sk.find_bone(pair[0] + side)
			var b := sk.find_bone(pair[1] + side)
			if a < 0 or b < 0:
				continue
			var g := sk.get_bone_global_rest(a)
			var now := (sk.get_bone_global_rest(b).origin - g.origin).normalized()
			var want := (rig.get_bone_global_rest(b).origin - rig.get_bone_global_rest(a).origin).normalized()
			if now.dot(want) < -0.999 or now == Vector3.ZERO:
				continue
			g.basis = Basis(Quaternion(now, want)) * g.basis
			sk.set_bone_rest(a, sk.get_bone_global_rest(sk.get_bone_parent(a)).affine_inverse() * g)
			out[pair[0] + side] = sk.get_bone_rest(a)
	sk.free()
	return out


# File extension check for the file dialog and drag-and-drop.
static func can_load(path: String) -> bool:
	return EXTENSIONS.has(path.get_extension().to_lower())


# ---------------------------------------------------------------- loading

# -> {surfaces: [{pos, nrm, uv, idx, mat}]} in one space, or {error}.
static func load_surfaces(path: String) -> Dictionary:
	var ext := path.get_extension().to_lower()
	if not EXTENSIONS.has(ext):
		return {"error": "Use a .glb, .gltf, .vrm, .fbx, .obj or .stl file."}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"error": "Could not open the file."}
	f.close()
	var surfaces := []
	var joints := {}
	match ext:
		"stl":
			surfaces = _load_stl(FileAccess.get_file_as_bytes(path))
		"obj":
			surfaces = _load_obj(path)
		_:
			var doc: GLTFDocument
			var state: GLTFState
			if ext == "fbx":
				doc = FBXDocument.new()
				state = FBXState.new()
			else:
				doc = GLTFDocument.new()
				state = GLTFState.new()
			var err := OK
			if ext == "vrm":
				# VRM is a GLB with extra data; read it from memory so the extension doesn't matter.
				err = doc.append_from_buffer(FileAccess.get_file_as_bytes(path), path.get_base_dir(), state)
			else:
				err = doc.append_from_file(path, state)
			if err != OK:
				return {"error": "Could not read the model (error %d)." % err}
			var root = doc.generate_scene(state)
			if root == null:
				return {"error": "The file holds no scene."}
			surfaces = _collect_scene(root, joints)
			root.free()
	if surfaces.is_empty():
		return {"error": "No meshes found in the file."}
	return {"surfaces": surfaces, "joints": joints}


# Every mesh of a scene in its rest pose, in the scene root's space.
static func _collect_scene(root: Node, joints := {}) -> Array:
	var out := []
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null or not mi.visible:
			continue
		var sk: Skeleton3D = null
		if mi.skin != null and mi.skeleton != NodePath(""):
			sk = mi.get_node_or_null(mi.skeleton) as Skeleton3D
		var xf := _global(mi, root)
		var skin_mats := []
		if sk != null:
			var sk_xf := _global(sk, root)
			if joints.is_empty():
				# The model's own skeleton: where its joints are, by KayKit role.
				for b in sk.get_bone_count():
					var role := role_of(sk.get_bone_name(b))
					if role != "" and not joints.has(role):
						joints[role] = (sk_xf * sk.get_bone_global_rest(b)).origin
			for b in mi.skin.get_bind_count():
				var bone := mi.skin.get_bind_bone(b)
				var bn := str(mi.skin.get_bind_name(b))
				if bn != "":
					bone = sk.find_bone(bn)
				var g := sk.get_bone_global_rest(bone) if bone >= 0 else Transform3D.IDENTITY
				skin_mats.append(sk_xf * g * mi.skin.get_bind_pose(b))
		for s in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(s) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arr: Array = mi.mesh.surface_get_arrays(s)
			var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
			var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			if idx.is_empty():
				idx.resize(pos.size())
				for i in pos.size():
					idx[i] = i
			var bones = arr[Mesh.ARRAY_BONES]
			var weights = arr[Mesh.ARRAY_WEIGHTS]
			var skinned: bool = not skin_mats.is_empty() and bones != null and weights != null and bones.size() > 0
			var per: int = bones.size() / maxi(pos.size(), 1) if skinned else 0
			for i in pos.size():
				var p := pos[i]
				var n := nrm[i] if i < nrm.size() else Vector3.ZERO
				if skinned:
					var m := Transform3D()
					m.basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
					var total := 0.0
					for k in per:
						var w: float = weights[i * per + k]
						var b: int = bones[i * per + k]
						if w <= 0.0 or b >= skin_mats.size():
							continue
						var t: Transform3D = skin_mats[b]
						m.basis.x += t.basis.x * w
						m.basis.y += t.basis.y * w
						m.basis.z += t.basis.z * w
						m.origin += t.origin * w
						total += w
					if total > 0.0:
						p = m * p
						n = (m.basis * n).normalized()
					else:
						p = xf * p
						n = (xf.basis * n).normalized()
				else:
					p = xf * p
					n = (xf.basis * n).normalized()
				pos[i] = p
				if i < nrm.size():
					nrm[i] = n
			out.append({"pos": pos, "nrm": nrm, "uv": uv, "idx": idx, "mat": mi.get_active_material(s)})
	return out


static func _global(n: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var cur := n
	while cur != null and cur != root:
		if cur is Node3D:
			t = (cur as Node3D).transform * t
		cur = cur.get_parent()
	return t


static func _load_stl(bytes: PackedByteArray) -> Array:
	var pos := PackedVector3Array()
	var is_ascii := bytes.size() > 5 and bytes.slice(0, 5).get_string_from_ascii().to_lower() == "solid"
	if bytes.size() >= 84:
		var count := bytes.decode_u32(80)
		if 84 + count * 50 == bytes.size():
			is_ascii = false  # binary files may also start with "solid"
	if is_ascii:
		for line in bytes.get_string_from_utf8().split("\n"):
			var l := line.strip_edges()
			if l.begins_with("vertex"):
				var p := l.split(" ", false)
				if p.size() >= 4:
					pos.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
	else:
		if bytes.size() < 84:
			return []
		var count := mini(bytes.decode_u32(80), (bytes.size() - 84) / 50)
		pos.resize(count * 3)
		var o := 84
		for t in count:
			for k in 3:
				var q := o + 12 + k * 12
				pos[t * 3 + k] = Vector3(bytes.decode_float(q), bytes.decode_float(q + 4), bytes.decode_float(q + 8))
			o += 50
	pos.resize(pos.size() - pos.size() % 3)
	if pos.is_empty():
		return []
	var idx := PackedInt32Array()
	idx.resize(pos.size())
	for i in pos.size():
		idx[i] = i
	return [{"pos": pos, "nrm": PackedVector3Array(), "uv": PackedVector2Array(), "idx": idx, "mat": null}]


# OBJ: positions, UVs, normals; one surface per material (textures from the .mtl
# file next to it, when it names an image that exists). picture = how to load an
# image file (path -> Texture2D), so models can share them; none = its own copy.
# by_part: the parts the file names (o, g) stay apart; each surface says which it is of ("part").
static func _load_obj(path: String, picture := Callable(), by_part := false) -> Array:
	var text := FileAccess.get_file_as_string(path)
	var v := PackedVector3Array()
	var vt := PackedVector2Array()
	var vn := PackedVector3Array()
	var mats := _load_mtl(path, text, picture)
	var groups := {}   # material name -> {pos, uv, nrm}
	var current := ""
	var part := ""
	for line in text.split("\n"):
		var l := line.strip_edges()
		if l.is_empty() or l[0] == "#":
			continue
		var p := l.split(" ", false)
		match p[0]:
			"v":
				if p.size() >= 4:
					v.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
			"vt":
				if p.size() >= 3:
					vt.append(Vector2(float(p[1]), 1.0 - float(p[2])))
			"vn":
				if p.size() >= 4:
					vn.append(Vector3(float(p[1]), float(p[2]), float(p[3])))
			"usemtl":
				current = p[1] if p.size() > 1 else ""
			"o", "g":
				part = l.substr(2).strip_edges()
			"f":
				var key = [part, current] if by_part else current
				if not groups.has(key):
					groups[key] = {"pos": PackedVector3Array(), "uv": PackedVector2Array(), "nrm": PackedVector3Array(), "part": part, "mat": current}
				var g: Dictionary = groups[key]
				var corners := []
				for k in range(1, p.size()):
					var ids := p[k].split("/")
					corners.append([_obj_index(ids, 0, v.size()), _obj_index(ids, 1, vt.size()), _obj_index(ids, 2, vn.size())])
				for k in range(1, corners.size() - 1):
					for c in [corners[0], corners[k], corners[k + 1]]:
						if c[0] < 0:
							continue
						g["pos"].append(v[c[0]])
						g["uv"].append(vt[c[1]] if c[1] >= 0 else Vector2.ZERO)
						g["nrm"].append(vn[c[2]] if c[2] >= 0 else Vector3.ZERO)
	var out := []
	for name in groups:
		var g: Dictionary = groups[name]
		var pos: PackedVector3Array = g["pos"]
		pos.resize(pos.size() - pos.size() % 3)
		if pos.is_empty():
			continue
		var idx := PackedInt32Array()
		idx.resize(pos.size())
		for i in pos.size():
			idx[i] = i
		var nrm: PackedVector3Array = g["nrm"] if not vn.is_empty() else PackedVector3Array()
		var uv: PackedVector2Array = g["uv"] if not vt.is_empty() else PackedVector2Array()
		nrm.resize(pos.size() if not nrm.is_empty() else 0)
		uv.resize(pos.size() if not uv.is_empty() else 0)
		out.append({"pos": pos, "nrm": nrm, "uv": uv, "idx": idx, "mat": mats.get(g["mat"]), "part": g["part"]})
	return out


static func _obj_index(ids: PackedStringArray, k: int, count: int) -> int:
	if k >= ids.size() or ids[k] == "":
		return -1
	var i := int(ids[k])
	i = i - 1 if i > 0 else count + i
	return i if i >= 0 and i < count else -1


# <model>.look.mtl (tools/import_assets.py: the look a pack's own .mtl leaves out)
# goes before the .mtl the model names.
static func _load_mtl(path: String, obj_text: String, picture := Callable()) -> Dictionary:
	var out := {}
	var lib := path.get_file().get_basename() + ".look.mtl"
	if not FileAccess.file_exists(path.get_base_dir().path_join(lib)):
		lib = ""
		for line in obj_text.split("\n"):
			if line.strip_edges().begins_with("mtllib "):
				lib = line.strip_edges().substr(7).strip_edges()
				break
	if lib == "" or lib.contains(".."):
		return out
	var mtl := path.get_base_dir().path_join(lib)
	if not FileAccess.file_exists(mtl):
		return out
	var cur: StandardMaterial3D = null
	var text := FileAccess.get_file_as_string(mtl)
	var linear := text.begins_with("# Blender")  # it writes light amounts, not screen colours: far too dark as they are
	var ours := lib.ends_with(".look.mtl")
	var late := false  # after Blender's own lines of a material: what the importer put there, in screen colours
	for line in text.split("\n"):
		var l := line.strip_edges()
		var p := l.split(" ", false)
		if not p.is_empty() and p[0] in ["newmtl", "illum"]:
			late = ours and p[0] == "illum"
		if p.is_empty():
			continue
		if p[0] == "newmtl" and p.size() > 1:
			cur = StandardMaterial3D.new()
			out[p[1]] = cur
		elif cur != null and p[0] == "Kd" and p.size() >= 4:
			cur.albedo_color = Color(float(p[1]), float(p[2]), float(p[3]))
			if linear and not late:
				cur.albedo_color = cur.albedo_color.linear_to_srgb()
		elif cur != null and p[0] == "map_Kd" and p.size() > 1:
			var file := l.substr(7).strip_edges().replace("\\", "/")
			if not FileAccess.file_exists(path.get_base_dir().path_join(file)):
				file = p[p.size() - 1]  # options before the name
			if file.contains(".."):
				continue
			var full := path.get_base_dir().path_join(file)
			if not FileAccess.file_exists(full):
				continue
			var tex: Texture2D = null
			if picture.is_valid():
				tex = picture.call(full)
			else:
				var img := Image.load_from_file(full)
				if img != null and not img.is_empty():
					tex = ImageTexture.create_from_image(img)
			if tex == null:
				continue
			put_picture(cur, tex)
	return out


static func put_picture(m: StandardMaterial3D, tex: Texture2D) -> void:
	m.albedo_texture = tex
	m.albedo_color = Color.WHITE
	var pixels := tex.get_image() if not tex.has_meta("solid") else null
	if not tex.get_meta("solid", pixels == null or pixels.detect_alpha() == Image.ALPHA_NONE):
		# Leaves and petals: cut out, seen from both sides (as glTF's MASK materials).
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.alpha_scissor_threshold = 0.5
		m.cull_mode = BaseMaterial3D.CULL_DISABLED


# ---------------------------------------------------------------- preparing

static func _count_tris(surfaces: Array) -> int:
	var n := 0
	for s in surfaces:
		n += s["idx"].size() / 3
	return n


static func _bounds(surfaces: Array) -> AABB:
	var first := true
	var box := AABB()
	for s in surfaces:
		for p in s["pos"]:
			if first:
				box = AABB(p, Vector3.ZERO)
				first = false
			else:
				box = box.expand(p)
	return box


static func _transform_all(surfaces: Array, t: Transform3D, info := {}) -> void:
	var named: Dictionary = info.get("_joints", {})
	for k in named:
		named[k] = t * (named[k] as Vector3)
	for s in surfaces:
		var pos: PackedVector3Array = s["pos"]
		var nrm: PackedVector3Array = s["nrm"]
		for i in pos.size():
			pos[i] = t * pos[i]
		for i in nrm.size():
			nrm[i] = (t.basis * nrm[i]).normalized()
		s["pos"] = pos
		s["nrm"] = nrm


# Stand up, face forward, cut the base, scale to KayKit height, simplify.
static func _prepare(surfaces: Array, opts: Dictionary, info: Dictionary) -> Dictionary:
	var box := _bounds(surfaces)
	if box.size.length() <= 0.0:
		return {"error": "The model is empty."}
	# Up axis: Y unless Z is clearly the tall one (3D-print files are usually Z up).
	var up := str(opts["up"])
	if up == "auto":
		up = "z" if box.size.z > box.size.y * 1.15 else "y"
	info["up"] = up
	if up == "z":
		_transform_all(surfaces, Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3.ZERO), info)
		box = _bounds(surfaces)
	# Drop to the ground, centre, scale to KayKit height.
	var kk := kaykit()
	var target: float = kk.get("top", 2.0) if not kk.is_empty() else 2.0
	var s := target / maxf(box.size.y, 0.0001)
	var c := box.get_center()
	_transform_all(surfaces, Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(-c.x * s, -box.position.y * s, -c.z * s)), info)
	# A miniature's base: wide flat layers at the bottom.
	var base := float(opts["base"])
	if base < 0.0:
		base = _guess_base(surfaces, target)
	info["base"] = base
	if base > 0.0:
		_cut_below(surfaces, base * target)
		box = _bounds(surfaces)
		if box.size.y <= 0.0:
			return {"error": "Nothing is left after cutting the base."}
		s = target / box.size.y
		c = box.get_center()
		_transform_all(surfaces, Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(-c.x * s, -box.position.y * s, -c.z * s)), info)
	# Simplify dense meshes (3D-print files have millions of triangles).
	if _count_tris(surfaces) > MAX_TRIANGLES:
		surfaces = _simplify(surfaces, MAX_TRIANGLES)
	_merge_and_normals(surfaces)
	if surfaces.is_empty():
		return {"error": "Nothing is left of the model."}
	# Face +Z: toes stick out in front of the shins.
	var turn = opts["turn"]
	var deg := 0
	if str(turn) == "auto":
		deg = _guess_turn(surfaces, target)
	else:
		deg = int(turn)
	info["turn"] = deg
	if deg != 0:
		_transform_all(surfaces, Transform3D(Basis(Vector3.UP, deg_to_rad(deg)), Vector3.ZERO), info)
	box = _bounds(surfaces)
	c = box.get_center()
	_transform_all(surfaces, Transform3D(Basis.IDENTITY, Vector3(-c.x, 0.0, 0.0)), info)
	_shrink_textures(surfaces)
	return {"surfaces": surfaces}


static func _guess_base(surfaces: Array, height: float) -> float:
	# A miniature's base is much deeper (front to back) than the legs above it.
	# Footprint of thin layers (1 % of the height) from the bottom up.
	var layers := 40
	var lo := []
	var hi := []
	var top := []
	for i in layers:
		lo.append(INF)
		hi.append(-INF)
		top.append(0.0)
	for s in surfaces:
		for p in s["pos"]:
			var l := int(p.y / height * 100.0)
			if l >= 0 and l < layers:
				lo[l] = minf(lo[l], p.z)
				hi[l] = maxf(hi[l], p.z)
				top[l] = maxf(top[l], p.y)
	var ref_l := 20   # about knee height
	if hi[ref_l] < lo[ref_l]:
		return 0.0
	var ref_depth: float = hi[ref_l] - lo[ref_l]
	var cut_y := 0.0
	for l in 15:   # a base is at most 15 % of the height
		if hi[l] < lo[l]:
			continue   # no vertices at this height (the side of a plain disc)
		var depth: float = hi[l] - lo[l]
		if depth > ref_depth * 2.2 and depth > height * 0.15:
			cut_y = top[l]
		else:
			break
	return (cut_y / height + 0.003) if cut_y > 0.0 else 0.0


static func _cut_below(surfaces: Array, y: float) -> void:
	for s in surfaces:
		var pos: PackedVector3Array = s["pos"]
		var idx: PackedInt32Array = s["idx"]
		var out := PackedInt32Array()
		for t in range(0, idx.size(), 3):
			if pos[idx[t]].y < y and pos[idx[t + 1]].y < y and pos[idx[t + 2]].y < y:
				continue
			out.append(idx[t])
			out.append(idx[t + 1])
			out.append(idx[t + 2])
		s["idx"] = out
		_compact(s)


# Drops vertices no triangle uses any more.
static func _compact(s: Dictionary) -> void:
	var pos: PackedVector3Array = s["pos"]
	var nrm: PackedVector3Array = s["nrm"]
	var uv: PackedVector2Array = s["uv"]
	var idx: PackedInt32Array = s["idx"]
	var remap := PackedInt32Array()
	remap.resize(pos.size())
	remap.fill(-1)
	var np := PackedVector3Array()
	var nn := PackedVector3Array()
	var nu := PackedVector2Array()
	for k in idx.size():
		var i := idx[k]
		if remap[i] < 0:
			remap[i] = np.size()
			np.append(pos[i])
			if i < nrm.size():
				nn.append(nrm[i])
			if i < uv.size():
				nu.append(uv[i])
		idx[k] = remap[i]
	s["pos"] = np
	s["nrm"] = nn if nn.size() == np.size() else PackedVector3Array()
	s["uv"] = nu if nu.size() == np.size() else PackedVector2Array()
	s["idx"] = idx


# Which way it faces. Toes stick out ahead of the ankles; the arms of a T- or A-pose say which way
# is sideways (else a stance with one foot ahead passes for toes, and the arms end up front and back,
# with the weapons at the shoulders).
static func _guess_turn(surfaces: Array, height: float) -> int:
	var feet := _band(surfaces, 0.0, height * 0.05)
	var ankle := _band(surfaces, height * 0.08, height * 0.14)
	var upper := _band(surfaces, height * 0.35, height * 0.95)
	if feet["n"] == 0 or ankle["n"] == 0:
		return 0
	var toes: Vector3 = (feet["box"] as AABB).get_center() - (ankle["box"] as AABB).get_center()
	var size: Vector3 = (upper["box"] as AABB).size
	var sideways := absf(toes.x) * size.z > absf(toes.z) * size.x * 1.3
	if size.x > size.z * 1.2 or size.z > size.x * 1.2:
		sideways = size.z > size.x
	if absf(toes.x if sideways else toes.z) < height * 0.01:
		# No toes to go by (a cape or robe down to the ground): the feet against the shins.
		toes = feet["mean"] - _band(surfaces, height * 0.12, height * 0.3)["mean"]
	if sideways:
		return 270 if toes.x > 0.0 else 90
	return 180 if toes.z < 0.0 else 0


# The box and the mean point of the vertices between two heights.
static func _band(surfaces: Array, lo: float, hi: float) -> Dictionary:
	var a := Vector3.INF
	var b := -Vector3.INF
	var sum := Vector3.ZERO
	var n := 0
	for s in surfaces:
		for p: Vector3 in s["pos"]:
			if p.y >= lo and p.y < hi:
				a = a.min(p)
				b = b.max(p)
				sum += p
				n += 1
	return {"n": n, "box": AABB(a, b - a) if n > 0 else AABB(), "mean": sum / maxi(n, 1)}


# Vertex clustering: snap vertices to a grid and merge each cell into one.
static func _simplify(surfaces: Array, limit: int) -> Array:
	var box := _bounds(surfaces)
	var cells := 220.0
	var out := surfaces
	for attempt in 8:
		var size := box.size.y / cells
		out = []
		for s in surfaces:
			out.append(_cluster(s, size, box.position))
		if _count_tris(out) <= limit:
			break
		cells *= 0.75
	return out


static func _cluster(s: Dictionary, size: float, origin: Vector3) -> Dictionary:
	var pos: PackedVector3Array = s["pos"]
	var uv: PackedVector2Array = s["uv"]
	var idx: PackedInt32Array = s["idx"]
	var cell_of := {}
	var npos := PackedVector3Array()
	var nuv := PackedVector2Array()
	var counts := PackedInt32Array()
	var remap := PackedInt32Array()
	remap.resize(pos.size())
	for i in pos.size():
		var q := ((pos[i] - origin) / size).floor()
		var key := int(q.x) + int(q.y) * 4096 + int(q.z) * 16777216
		if not uv.is_empty():
			# Keep texture seams: only vertices that also share texture space merge.
			key += (int(uv[i].x * 48.0) & 63) * 68719476736 + (int(uv[i].y * 48.0) & 63) * 4398046511104
		var c: int = cell_of.get(key, -1)
		if c < 0:
			c = npos.size()
			cell_of[key] = c
			npos.append(pos[i])
			counts.append(1)
			if not uv.is_empty():
				nuv.append(uv[i])
		else:
			npos[c] += pos[i]
			counts[c] += 1
		remap[i] = c
	for c in npos.size():
		npos[c] /= counts[c]
	var nidx := PackedInt32Array()
	var seen := {}
	for t in range(0, idx.size(), 3):
		var a := remap[idx[t]]
		var b := remap[idx[t + 1]]
		var c := remap[idx[t + 2]]
		if a == b or b == c or a == c:
			continue
		var k := Vector3i(mini(a, mini(b, c)), a + b + c, maxi(a, maxi(b, c)))
		if seen.has(k):
			continue
		seen[k] = true
		nidx.append(a)
		nidx.append(b)
		nidx.append(c)
	return {"pos": npos, "nrm": PackedVector3Array(), "uv": nuv, "idx": nidx, "mat": s["mat"]}


# Merges vertices at the same place (STL/OBJ repeat them per triangle) and makes
# smooth normals where the file has none.
static func _merge_and_normals(surfaces: Array) -> void:
	for s in surfaces.duplicate():
		if s["idx"].size() < 3:
			surfaces.erase(s)
			continue
		if s["nrm"].is_empty():
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var pos: PackedVector3Array = s["pos"]
			var uv: PackedVector2Array = s["uv"]
			for i in s["idx"]:
				if not uv.is_empty():
					st.set_uv(uv[i])
				st.add_vertex(pos[i])
			st.index()
			st.generate_normals()
			var arr := st.commit_to_arrays()
			if arr[Mesh.ARRAY_VERTEX] == null or arr[Mesh.ARRAY_INDEX] == null:
				surfaces.erase(s)
				continue
			s["pos"] = arr[Mesh.ARRAY_VERTEX]
			s["nrm"] = arr[Mesh.ARRAY_NORMAL]
			s["uv"] = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
			s["idx"] = arr[Mesh.ARRAY_INDEX]


static func _shrink_textures(surfaces: Array) -> void:
	var done := {}
	for s in surfaces:
		var m = s["mat"]
		if not m is BaseMaterial3D:
			if m == null:
				var plain := StandardMaterial3D.new()
				plain.albedo_color = Color(0.75, 0.72, 0.68)
				s["mat"] = plain
			continue
		if done.has(m):
			s["mat"] = done[m]
			continue
		var copy: BaseMaterial3D = m.duplicate()
		for slot in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_EMISSION]:
			var tex: Texture2D = copy.get_texture(slot)
			if tex == null:
				continue
			if slot != BaseMaterial3D.TEXTURE_ALBEDO:
				copy.set_texture(slot, null)   # keep files small: colour only
				continue
			var img := tex.get_image()
			if img == null or img.is_empty():
				copy.set_texture(slot, null)
				continue
			img = img.duplicate()
			if img.is_compressed():
				img.decompress()
			var side := maxi(img.get_width(), img.get_height())
			if side > MAX_TEXTURE:
				var k := float(MAX_TEXTURE) / side
				img.resize(maxi(1, int(img.get_width() * k)), maxi(1, int(img.get_height() * k)))
			copy.set_texture(slot, ImageTexture.create_from_image(img))
		copy.normal_enabled = false
		copy.emission_enabled = false
		done[m] = copy
		s["mat"] = copy


# ---------------------------------------------------------------- landmarks

# The KayKit Knight's landmarks and rest pose, worked out the same way as for an
# imported model so the two can be matched.
static func kaykit() -> Dictionary:
	if not _kaykit.is_empty():
		return _kaykit
	var packed = load(RIG_MODEL)
	if not packed is PackedScene:
		return {}
	var root: Node = packed.instantiate()
	var sk: Skeleton3D = root.find_children("*", "Skeleton3D", true, false)[0]
	var body := []
	# Only the body meshes (no helmet, cape or weapons).
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if not KAYKIT_BODY.has(str(mi.name)):
			mi.get_parent().remove_child(mi)
			mi.free()
	body = _collect_scene(root)
	var rest := {}
	var parents := {}
	for i in sk.get_bone_count():
		rest[sk.get_bone_name(i)] = sk.get_bone_global_rest(i)
		var p := sk.get_bone_parent(i)
		parents[sk.get_bone_name(i)] = sk.get_bone_name(p) if p >= 0 else ""
	var box := _bounds(body)
	var out := {"top": box.end.y}
	out["rest"] = rest
	out["parents"] = parents
	out["order"] = []
	for i in sk.get_bone_count():
		out["order"].append(sk.get_bone_name(i))
	out["lm"] = landmarks(body)
	root.free()
	_kaykit = out
	return out


# Front silhouette landmarks. All in model space (Y up, facing +Z, centred on x).
static func landmarks(surfaces: Array) -> Dictionary:
	var box := _bounds(surfaces)
	var h := box.end.y
	var px := h / ROWS
	var half_cols := int(ceil(maxf(absf(box.position.x), absf(box.end.x)) / px)) + 2
	var cols := half_cols * 2
	var grid := PackedByteArray()
	grid.resize(cols * (ROWS + 1))
	var to_cell := func(p: Vector3) -> Vector2:
		return Vector2(p.x / px + half_cols, p.y / px)
	for s in surfaces:
		var pos: PackedVector3Array = s["pos"]
		var idx: PackedInt32Array = s["idx"]
		for t in range(0, idx.size(), 3):
			_raster(grid, cols, to_cell.call(pos[idx[t]]), to_cell.call(pos[idx[t + 1]]), to_cell.call(pos[idx[t + 2]]))
	var filled := func(c: int, r: int) -> bool:
		return c >= 0 and c < cols and r >= 0 and r <= ROWS and grid[r * cols + c] != 0
	var warnings := []
	var lm := {"top": h, "px": px}
	# Crotch: the first filled cell going up the middle column.
	var crotch_row := -1
	for r in ROWS:
		if filled.call(half_cols, r) or filled.call(half_cols - 1, r):
			crotch_row = r
			break
	if crotch_row < ROWS * 0.15 or crotch_row > ROWS * 0.7:
		crotch_row = int(ROWS * 0.36)
		warnings.append("No gap between the legs (a robe or dress?): guessed the hips.")
	lm["crotch"] = crotch_row * px
	# Legs: middle of the filled run each side at half the crotch height.
	var knee_row := crotch_row / 2
	var leg := _run_side(grid, cols, half_cols, knee_row, 1)
	var leg_r := _run_side(grid, cols, half_cols, knee_row, -1)
	if leg.x < 0 or leg_r.x < 0:
		lm["leg_x"] = h * 0.08
		lm["leg_radius"] = h * 0.05
	else:
		lm["leg_x"] = ((leg.x + leg.y) * 0.5 - half_cols + (half_cols - (leg_r.x + leg_r.y) * 0.5)) * 0.5 * px
		lm["leg_radius"] = maxf((leg.y - leg.x + leg_r.y - leg_r.x) * 0.25 * px, px)
	# Arms, traced from each hand tip inwards.
	for side in [1, -1]:
		var arm := _trace_arm(grid, cols, half_cols, crotch_row, side)
		var key := "l" if side == 1 else "r"
		if arm.is_empty():
			warnings.append("Couldn't find the %s arm: hold the arms away from the body (T- or A-pose)." % ("left" if side == 1 else "right"))
			# Arms against the body: hanging down, the hands at the widest place beside the hips.
			var out_x := 0
			for r in range(int(crotch_row * 0.9), int(crotch_row * 1.15)):
				for c in half_cols:
					if filled.call(half_cols + c if side == 1 else half_cols - 1 - c, r):
						out_x = maxi(out_x, c)
			var x := maxf(out_x * px - h * 0.03, h * 0.08)
			arm = {"tip": Vector2(x * side, crotch_row * px * 0.95), "edge": Vector2(x * 0.85 * side, lerpf(crotch_row * px, h, 0.6)), "thick": h * 0.06}
		else:
			arm["tip"] = Vector2((arm["tip"].x - half_cols + 0.5) * px, (arm["tip"].y + 0.5) * px)
			arm["edge"] = Vector2((arm["edge"].x - half_cols + 0.5) * px, (arm["edge"].y + 0.5) * px)
			arm["thick"] = arm["thick"] * px
		lm["arm_" + key] = arm
	lm["shoulder"] = (lm["arm_l"]["edge"].y + lm["arm_r"]["edge"].y) * 0.5
	if lm["shoulder"] <= lm["crotch"] + px * 4 or lm["shoulder"] >= h - px * 4:
		lm["shoulder"] = lerpf(lm["crotch"], h, 0.55)
		warnings.append("Shoulders guessed.")
	# Torso: half-width at mid-chest, depth and centre (z) of the torso band.
	var mid_row := int(lerpf(lm["crotch"], lm["shoulder"], 0.6) / px)
	var torso := _run_side(grid, cols, half_cols, mid_row, 0)
	lm["torso_half"] = maxf((torso.y - torso.x) * 0.5 * px, px * 2) if torso.x >= 0 else h * 0.12
	var head_row := int((h - (h - lm["shoulder"]) * 0.35) / px)
	var head := _run_side(grid, cols, half_cols, head_row, 0)
	lm["head_half"] = maxf((head.y - head.x) * 0.5 * px, px * 2) if head.x >= 0 else h * 0.1
	var zlo := INF
	var zhi := -INF
	var tip_z := {"l": [0.0, 0], "r": [0.0, 0]}
	var toe := {"l": -INF, "r": -INF}
	for s in surfaces:
		for p in s["pos"]:
			if p.y > lm["crotch"] and p.y < lm["shoulder"] and absf(p.x) < lm["torso_half"]:
				zlo = minf(zlo, p.z)
				zhi = maxf(zhi, p.z)
			for key in ["l", "r"]:
				var tip: Vector2 = lm["arm_" + key]["tip"]
				if Vector2(p.x, p.y).distance_to(tip) < h * 0.05:
					tip_z[key][0] += p.z
					tip_z[key][1] += 1
			if p.y < h * 0.06:
				var k2 := "l" if p.x > 0.0 else "r"
				toe[k2] = maxf(toe[k2], p.z)
	if zlo > zhi:
		zlo = -h * 0.08
		zhi = h * 0.08
	lm["depth"] = zhi - zlo
	lm["z_mid"] = (zlo + zhi) * 0.5
	for key in ["l", "r"]:
		lm["arm_" + key]["tip_z"] = tip_z[key][0] / tip_z[key][1] if tip_z[key][1] > 0 else lm["z_mid"]
		lm["toe_" + key] = toe[key] if toe[key] > -INF else h * 0.08
	lm["warnings"] = warnings
	return lm


static func _raster(grid: PackedByteArray, cols: int, a: Vector2, b: Vector2, c: Vector2) -> void:
	var lo := a.min(b).min(c).floor()
	var hi := a.max(b).max(c).ceil()
	var x0 := maxi(int(lo.x), 0)
	var x1 := mini(int(hi.x), cols - 1)
	var y0 := maxi(int(lo.y), 0)
	var y1 := mini(int(hi.y), ROWS)
	var area := (b - a).cross(c - a)
	for p in [a, b, c]:
		var cx := int(p.x)
		var cy := int(p.y)
		if cx >= 0 and cx < cols and cy >= 0 and cy <= ROWS:
			grid[cy * cols + cx] = 1
	if absf(area) < 0.0001:
		return
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var p := Vector2(x + 0.5, y + 0.5)
			var w0 := (b - a).cross(p - a) / area
			var w1 := (c - b).cross(p - b) / area
			var w2 := (a - c).cross(p - c) / area
			if w0 >= -0.02 and w1 >= -0.02 and w2 >= -0.02:
				grid[y * cols + x] = 1


# The filled run in a row: side 1 = first run right of the middle, -1 = left,
# 0 = the run through the middle. Returns (start col, end col) or (-1, -1).
static func _run_side(grid: PackedByteArray, cols: int, mid: int, row: int, side: int) -> Vector2:
	if row < 0 or row > ROWS:
		return Vector2(-1, -1)
	var at := func(c: int) -> bool: return c >= 0 and c < cols and grid[row * cols + c] != 0
	var start := mid
	if side == 0:
		if not at.call(mid):
			return Vector2(-1, -1)
	else:
		while start >= 0 and start < cols and not at.call(start):
			start += side
		if start < 0 or start >= cols:
			return Vector2(-1, -1)
	var a := start
	var b := start
	while at.call(a - 1):
		a -= 1
	while at.call(b + 1):
		b += 1
	return Vector2(a, b)


# Follows an arm from the farthest filled cell on one side inwards, column by
# column, until the filled run suddenly gets much taller (the body).
static func _trace_arm(grid: PackedByteArray, cols: int, mid: int, crotch_row: int, side: int) -> Dictionary:
	var min_row := int(crotch_row * 0.6)
	var tip_col := -1
	var c := cols - 1 if side == 1 else 0
	while c != mid:
		for r in range(min_row, ROWS + 1):
			if grid[r * cols + c] != 0:
				tip_col = c
				break
		if tip_col >= 0:
			break
		c -= side
	if tip_col < 0:
		return {}
	# Runs in a column (only rows above min_row).
	var runs_in := func(col: int) -> Array:
		var out := []
		var r := min_row
		while r <= ROWS:
			if grid[r * cols + col] != 0:
				var s := r
				while r + 1 <= ROWS and grid[(r + 1) * cols + col] != 0:
					r += 1
				out.append(Vector2i(s, r))
			r += 1
		return out
	var first: Array = runs_in.call(tip_col)
	if first.is_empty():
		return {}
	var run: Vector2i = first[0]
	var tip := Vector2(tip_col, (run.x + run.y) * 0.5)
	var thick := []
	var centres := []
	var cols_seen := []
	c = tip_col
	var edge := Vector2(-1, -1)
	var streak := []              # past something as thick as a body: is it an arm again?
	while true:
		c -= side
		if c == mid or c < 0 or c >= cols:
			break
		var best := Vector2i(-1, -1)
		for rr: Vector2i in runs_in.call(c):
			if rr.y >= run.x - 1 and rr.x <= run.y + 1:
				if best.x < 0 or absi((rr.x + rr.y) - (run.x + run.y)) < absi((best.x + best.y) - (run.x + run.y)):
					best = rr
		if best.x < 0:
			break
		var t := best.y - best.x + 1
		if thick.size() >= 4:
			var sorted := thick.duplicate()
			sorted.sort()
			var med: float = sorted[sorted.size() / 2]
			if t > med * 2.4 + 2 and t > ROWS * 0.17:
				# The body, or a broad sleeve hanging down: behind a sleeve there is a good piece of
				# thin arm before the body comes.
				if edge.x < 0 or streak.size() >= ROWS * 0.05:
					for k in streak:
						thick.append(k[0])
						centres.append(k[1])
						cols_seen.append(k[2])
					edge = Vector2(c + side, centres[centres.size() - 1])
				streak = []
				continue
		if edge.x >= 0:
			streak.append([t, (best.x + best.y) * 0.5, c])
			continue
		thick.append(t)
		centres.append((best.x + best.y) * 0.5)
		cols_seen.append(c)
		run = best
	if edge.x < 0 and c != mid and thick.size() >= 4:
		# Steep arms end in a sliver over the shoulder instead of running into the body.
		var med1 := thick.duplicate()
		med1.sort()
		while thick.size() > 4 and thick[thick.size() - 1] < med1[med1.size() / 2] * 0.4:
			thick.pop_back()
			centres.pop_back()
			cols_seen.pop_back()
		edge = Vector2(cols_seen[cols_seen.size() - 1], centres[centres.size() - 1])
	if edge.x < 0 or thick.size() < 4:
		return {}
	var sorted2 := thick.duplicate()
	sorted2.sort()
	var med2: float = sorted2[sorted2.size() / 2]
	# The arm's line: fitted through the thin part only (sleeves and the body
	# side would pull it down), then followed to the armpit column.
	var n := 0.0
	var sx := 0.0
	var sy := 0.0
	var sxx := 0.0
	var sxy := 0.0
	for k in thick.size():
		if thick[k] <= med2 * 1.6:
			var x: float = cols_seen[k]
			n += 1.0
			sx += x
			sy += centres[k]
			sxx += x * x
			sxy += x * centres[k]
	if n >= 3.0 and absf(n * sxx - sx * sx) > 0.0001:
		var slope := (n * sxy - sx * sy) / (n * sxx - sx * sx)
		var icept := (sy - slope * sx) / n
		edge.y = icept + slope * edge.x
		tip.y = icept + slope * tip.x
		med2 = maxf(med2 / sqrt(1.0 + slope * slope), 2.0)   # measured straight up: a slanted arm is thinner than that
	return {"tip": tip, "edge": edge, "thick": med2}


# ---------------------------------------------------------------- fitting

# Global rest transforms for every KayKit bone, moved onto the new body.
static func fit_joints(kk: Dictionary, lm: Dictionary) -> Dictionary:
	var k: Dictionary = kk["lm"]
	var rest: Dictionary = kk["rest"]
	var knots_k := [0.0, k["crotch"], k["shoulder"], k["top"]]
	var knots_m := [0.0, lm["crotch"], lm["shoulder"], lm["top"]]
	var zscale: float = lm["depth"] / maxf(k["depth"], 0.0001)
	var legscale: float = lm["leg_x"] / maxf(k["leg_x"], 0.0001)
	var out := {}
	var arm_maps := {}
	for key in ["l", "r"]:
		var ak: Dictionary = k["arm_" + key]
		var am: Dictionary = lm["arm_" + key]
		var tk := Vector3(ak["tip"].x, ak["tip"].y, ak["tip_z"])
		var sk: Vector3 = rest["upperarm." + key].origin
		var em := Vector3(am["edge"].x, am["edge"].y, lm["z_mid"])
		var tm := Vector3(am["tip"].x, am["tip"].y, am["tip_z"])
		var dk := (tk - sk).normalized()
		var dm := (tm - em).normalized()
		# The shoulder joint sits half an arm's thickness in from the armpit.
		var sm := em - dm * float(am["thick"]) * 0.5
		var rot := Basis.IDENTITY
		var axis := dk.cross(dm)
		if axis.length() > 0.0001:
			rot = Basis(axis.normalized(), dk.angle_to(dm))
		# Elbow and wrist along the arm: KayKit's short chibi arms, or human ones
		# for long arms, by how long the arm is against the height.
		var len_k := (tk - sk).length()
		var len_m := (tm - sm).length()
		var human := clampf((len_m / lm["top"] - len_k / k["top"]) / maxf(0.44 - len_k / k["top"], 0.01), 0.0, 1.0)
		var knots_from := [0.0]
		var knots_to := [0.0]
		for pair in [["lowerarm.", 0.40], ["wrist.", 0.74], ["hand.", 0.80]]:
			var tkk: float = (rest[pair[0] + key].origin - sk).dot(dk) / len_k
			knots_from.append(tkk)
			knots_to.append(lerpf(tkk, pair[1], human))
		knots_from.append(1.0)
		knots_to.append(1.0)
		arm_maps[key] = {"sk": sk, "sm": sm, "dk": dk, "rot": rot, "lk": len_k, "lm": len_m,
			"from": knots_from, "to": knots_to}
	for bn in rest:
		var g: Transform3D = rest[bn]
		var o := g.origin
		var side := ""
		if bn.ends_with(".l"):
			side = "l"
		elif bn.ends_with(".r"):
			side = "r"
		var is_arm: bool = side != "" and (bn.begins_with("upperarm") or bn.begins_with("lowerarm") or bn.begins_with("wrist") or bn.begins_with("hand"))
		if is_arm and not bn.begins_with("handIK"):
			var am2: Dictionary = arm_maps[side]
			var rel: Vector3 = o - am2["sk"]
			var along: float = rel.dot(am2["dk"])
			var off: Vector3 = rel - am2["dk"] * along
			var t2 := _piecewise(along / am2["lk"], am2["from"], am2["to"])
			var p: Vector3 = am2["sm"] + am2["rot"] * (am2["dk"] * t2 * am2["lm"] + off * (am2["lm"] / am2["lk"]))
			out[bn] = Transform3D(am2["rot"] * g.basis, p)
		else:
			var x := o.x * (legscale if side != "" else 1.0)
			var y := _piecewise(o.y, knots_k, knots_m)
			var z: float = lm["z_mid"] + (o.z - k["z_mid"]) * zscale
			out[bn] = Transform3D(g.basis, Vector3(x, y, z))
	# Toes / hand tips for the skin segments.
	out["@top"] = Transform3D(Basis.IDENTITY, Vector3(0, lm["top"], lm["z_mid"]))
	for key in ["l", "r"]:
		var am: Dictionary = lm["arm_" + key]
		out["@tip." + key] = Transform3D(Basis.IDENTITY, Vector3(am["tip"].x, am["tip"].y, am["tip_z"]))
		var toes: Vector3 = out["toes." + key].origin
		out["@toe." + key] = Transform3D(Basis.IDENTITY, Vector3(toes.x, toes.y, maxf(lm["toe_" + key], toes.z + 0.02)))
	return out


# The model came with its own skeleton (Mixamo, Unreal, Blender, VRM names):
# put the KayKit joints where its joints are, by name. Bones it doesn't name keep
# the silhouette's guess (fit_joints); the arm chain turns to the new arm line and
# the wrist and hand slot ride along with the hand. False if too few are known.
static func _use_named_joints(joints: Dictionary, named: Dictionary) -> bool:
	for need in ["hips", "head", "upperarm.l", "upperarm.r", "hand.l", "hand.r", "upperleg.l", "upperleg.r", "foot.l", "foot.r"]:
		if not named.has(need) and not (need.begins_with("hand.") and named.has("wrist." + need.get_slice(".", 1))):
			return false
	for side in ["l", "r"]:
		var hand: Vector3 = named.get("hand." + side, named.get("wrist." + side, Vector3.ZERO))
		var up_new: Vector3 = named["upperarm." + side]
		var up_fit: Vector3 = (joints["upperarm." + side] as Transform3D).origin
		var hand_fit: Vector3 = (joints["hand." + side] as Transform3D).origin
		var d_fit := hand_fit - up_fit
		var d_new := hand - up_new
		if d_fit.length() < 0.0001 or d_new.length() < 0.0001:
			continue
		var q := Quaternion(d_fit.normalized(), d_new.normalized())
		var stretch := d_new.length() / d_fit.length()
		for bn in joints:
			var b := str(bn)
			if not b.ends_with("." + side) or b.begins_with("handIK") or not (b.begins_with("upperarm") \
					or b.begins_with("lowerarm") or b.begins_with("wrist") or b.begins_with("hand")):
				continue
			var t: Transform3D = joints[b]
			var rel := t.origin - up_fit
			var p := up_new + q * rel * stretch
			if b.begins_with("handslot") or b.begins_with("wrist"):
				p = hand + q * (t.origin - hand_fit) * stretch   # same spot relative to the hand
			joints[b] = Transform3D(Basis(q) * t.basis, p)
		if named.has("lowerarm." + side):
			var t2: Transform3D = joints["lowerarm." + side]
			joints["lowerarm." + side] = Transform3D(t2.basis, named["lowerarm." + side])
		var th: Transform3D = joints["hand." + side]
		joints["hand." + side] = Transform3D(th.basis, hand)
	for role in ["hips", "spine", "chest", "head", "upperleg.l", "upperleg.r", "lowerleg.l", "lowerleg.r",
			"foot.l", "foot.r", "toes.l", "toes.r"]:
		if named.has(role) and joints.has(role):
			var t: Transform3D = joints[role]
			joints[role] = Transform3D(t.basis, named[role])
	return true


static func _piecewise(y: float, from: Array, to: Array) -> float:
	for i in range(1, from.size()):
		if y <= from[i] or i == from.size() - 1:
			var t: float = (y - from[i - 1]) / maxf(from[i] - from[i - 1], 0.0001)
			return lerpf(to[i - 1], to[i], t)
	return y


# ---------------------------------------------------------------- skinning

static func _skin(surfaces: Array, joints: Dictionary, lm: Dictionary) -> void:
	var names := DEFORM.keys()
	var seg_a := []
	var seg_b := []
	var radius := []
	var sides := []
	for bn in names:
		seg_a.append(joints[bn].origin)
		seg_b.append(joints[DEFORM[bn][0]].origin)
		sides.append(DEFORM[bn][1])
		var r: float
		if bn.begins_with("upperarm") or bn.begins_with("lowerarm") or bn.begins_with("wrist") or bn.begins_with("hand"):
			r = lm["arm_" + DEFORM[bn][1]]["thick"] * 0.5
		elif bn.begins_with("upperleg") or bn.begins_with("lowerleg"):
			r = lm["leg_radius"]
		elif bn.begins_with("foot") or bn.begins_with("toes"):
			r = lm["leg_radius"] * 0.8
		elif bn == "head":
			r = lm["head_half"]
		else:
			r = lm["torso_half"]
		radius.append(maxf(r, lm["px"] * 2))
	var nb := {}
	for bn in names:
		var list := []
		for other in NEIGHBOURS[bn]:
			list.append(names.find(other))
		nb[names.find(bn)] = list
	var leg_top: float = joints["upperleg.l"].origin.y + lm["leg_radius"]
	var margin: float = lm["top"] * 0.01
	# Arms: everything past the armpit, near the arm's line, belongs to the arm;
	# a band around the armpit blends arm and body so shoulders bend smoothly.
	var arm := {}
	for key in ["l", "r"]:
		var am: Dictionary = lm["arm_" + key]
		var e := Vector3(am["edge"].x, am["edge"].y, lm["z_mid"])
		var t := Vector3(am["tip"].x, am["tip"].y, am["tip_z"])
		arm[key] = {"e": e, "dir": (t - e).normalized(), "len": (t - e).length(),
			"band": maxf(float(am["thick"]) * 0.35, lm["px"] * 2), "reach": float(am["thick"]) * 0.8 + lm["px"] * 2}
	var head_i := names.find("head")
	var is_arm := []
	for bn in names:
		is_arm.append(bn.begins_with("upperarm") or bn.begins_with("lowerarm") or bn.begins_with("wrist") or bn.begins_with("hand"))
	for s in surfaces:
		var pos: PackedVector3Array = s["pos"]
		var bones := PackedInt32Array()
		var weights := PackedFloat32Array()
		bones.resize(pos.size() * 4)
		weights.resize(pos.size() * 4)
		for i in pos.size():
			var p := pos[i]
			var side := "l" if p.x >= 0.0 else "r"
			var ar: Dictionary = arm[side]
			var along: float = (p - ar["e"]).dot(ar["dir"])
			var perp: float = ((p - ar["e"]) - ar["dir"] * along).length()
			var arm_frac := 0.0
			var reach: float = ar["reach"] + lm["top"] * 0.06 * (1.0 - clampf(along / ar["len"], 0.0, 1.0))   # sleeves are wider
			if along > ar["len"] * 0.6:
				reach = maxf(reach, ar["len"] * 0.2)   # spread fingers and thumbs
			if absf(ar["dir"].y) > 0.8 and absf(p.x) < absf(ar["e"].x + ar["dir"].x * along):
				reach = minf(reach, maxf(ar["reach"] * 1.4, ar["len"] * 0.15 if along > ar["len"] * 0.75 else 0.0))   # arms hanging down: the hip beside the hand isn't theirs
			if perp < reach and along < ar["len"] + ar["reach"] and absf(p.x) > absf(ar["e"].x) - ar["band"] * 2.0:
				arm_frac = smoothstep(-ar["band"], ar["band"], along)
			var d := PackedFloat32Array()
			d.resize(names.size())
			for b in names.size():
				var sd: String = sides[b]
				var ok := true
				if sd == "l" and p.x < -margin:
					ok = false
				elif sd == "r" and p.x > margin:
					ok = false
				elif names[b].ends_with("leg.l") or names[b].ends_with("leg.r") or names[b].begins_with("foot") or names[b].begins_with("toes"):
					ok = p.y < leg_top
				if is_arm[b] and sd != side:
					ok = false
				d[b] = _seg_dist(p, seg_a[b], seg_b[b]) / radius[b] if ok else INF
			if arm_frac > 0.0 and d[head_i] < 1.0:
				arm_frac = 0.0   # big heads reach out over the shoulders
			var mix := {}
			if arm_frac < 0.999:
				_blend_into(mix, d, nb, is_arm, false, 1.0 - arm_frac)
			if arm_frac > 0.001:
				_blend_into(mix, d, nb, is_arm, true, arm_frac)
			var cand := []
			for b in mix:
				cand.append([b, mix[b]])
			cand.sort_custom(func(x, y): return x[1] > y[1])
			cand.resize(mini(cand.size(), 4))
			var total := 0.0
			for e in cand:
				total += e[1]
			for k in 4:
				if k < cand.size() and total > 0.0:
					bones[i * 4 + k] = cand[k][0]
					weights[i * 4 + k] = cand[k][1] / total
				else:
					bones[i * 4 + k] = 0
					weights[i * 4 + k] = 1.0 if k == 0 and total <= 0.0 else 0.0
		s["bones"] = bones
		s["weights"] = weights
	surfaces.append({"_names": names})   # bind order for build_scene (removed there)


# Adds the nearest bone of one group (arm bones or the rest) and its nearly as
# close neighbours, sharing out "amount".
static func _blend_into(mix: Dictionary, d: PackedFloat32Array, nb: Dictionary, is_arm: Array, arm: bool, amount: float) -> void:
	var best := -1
	for b in d.size():
		if is_arm[b] == arm and d[b] < INF and (best < 0 or d[b] < d[best]):
			best = b
	if best < 0:
		return
	var cand := [[best, 1.0]]
	for o in nb[best]:
		if is_arm[o] == arm and d[o] < INF:
			var w := exp(-(d[o] - d[best]) * BLEND)
			if w > 0.05:
				cand.append([o, w])
	var total := 0.0
	for e in cand:
		total += e[1]
	for e in cand:
		mix[e[0]] = mix.get(e[0], 0.0) + amount * e[1] / total


static func _seg_dist(p: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 0.0000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


# ---------------------------------------------------------------- output

# Skeleton (KayKit bones, fitted rests) + one skinned mesh, ready to export.
static func build_scene(surfaces: Array, joints: Dictionary) -> Node3D:
	var names: Array = surfaces.pop_back()["_names"]
	var kk := kaykit()
	var root := Node3D.new()
	root.name = "Character"
	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	root.add_child(sk)
	for bn in kk["order"]:
		sk.add_bone(bn)
	for bn in kk["order"]:
		var i := sk.find_bone(bn)
		var p: String = kk["parents"][bn]
		if p != "":
			sk.set_bone_parent(i, sk.find_bone(p))
	for bn in kk["order"]:
		var i := sk.find_bone(bn)
		var p: String = kk["parents"][bn]
		var g: Transform3D = joints[bn]
		var local := g if p == "" else (joints[p] as Transform3D).affine_inverse() * g
		sk.set_bone_rest(i, local)
	sk.reset_bone_poses()
	var skin := Skin.new()
	for bn in names:
		skin.add_named_bind(bn, (joints[bn] as Transform3D).affine_inverse())
	var mesh := ArrayMesh.new()
	for s in surfaces:
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = s["pos"]
		arr[Mesh.ARRAY_NORMAL] = s["nrm"]
		if not s["uv"].is_empty() and s["uv"].size() == s["pos"].size():
			arr[Mesh.ARRAY_TEX_UV] = s["uv"]
		arr[Mesh.ARRAY_INDEX] = s["idx"]
		arr[Mesh.ARRAY_BONES] = s["bones"]
		arr[Mesh.ARRAY_WEIGHTS] = s["weights"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(mesh.get_surface_count() - 1, s["mat"])
	var mi := MeshInstance3D.new()
	mi.name = "Body"
	mi.mesh = mesh
	mi.skin = skin
	sk.add_child(mi)
	mi.owner = root
	sk.owner = root
	mi.skeleton = NodePath("..")
	return root


static func export_glb(scene: Node3D) -> PackedByteArray:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_scene(scene, state) != OK:
		return PackedByteArray()
	return doc.generate_buffer(state)


# The animated skeleton `src` keeps its own rests and plays the animations. A copy
# with this body's rests (bone name -> local rest) follows it through a
# RetargetModifier3D: rotations, and moves away from the rest, so the body keeps
# its own proportions. The hips' movement is scaled to its hip height
# (retarget_hips.gd, after the modifier). Meshes go on the copy, which is returned.
static func retarget(src: Skeleton3D, rests: Dictionary) -> Skeleton3D:
	var body: Skeleton3D = src.duplicate()
	for c in body.get_children():
		body.remove_child(c)
		c.free()
	body.name = "Body"
	for bn in rests:
		var i := body.find_bone(str(bn))
		if i >= 0:
			body.set_bone_rest(i, rests[bn])
	body.reset_bone_poses()
	var prof := SkeletonProfile.new()
	prof.bone_size = src.get_bone_count()
	for i in src.get_bone_count():
		prof.set_bone_name(i, src.get_bone_name(i))
		var p := src.get_bone_parent(i)
		if p >= 0:
			prof.set_bone_parent(i, src.get_bone_name(p))
	var mod := RetargetModifier3D.new()
	mod.profile = prof
	mod.enable = RetargetModifier3D.TRANSFORM_FLAG_POSITION | RetargetModifier3D.TRANSFORM_FLAG_ROTATION
	mod.use_global_pose = false
	src.add_child(mod)
	mod.add_child(body)
	var hb := find_role(body, "hips")
	var hs := find_role(src, "hips")
	if hb >= 0 and hs >= 0:
		var hm := RetargetHips.new()
		hm.body = body
		hm.bone = body.get_bone_name(hb)
		hm.ratio = body.get_bone_global_rest(hb).origin.y / maxf(src.get_bone_global_rest(hs).origin.y, 0.001)
		src.add_child(hm)   # after the modifier: runs once the pose is copied
	return body


# The skeleton that carries the meshes: the retargeted copy when there is one.
static func body_skeleton(root: Node) -> Skeleton3D:
	var skels := root.find_children("*", "Skeleton3D", true, false)
	for s in skels:
		if s.get_parent() is RetargetModifier3D:
			return s
	return skels[0] if not skels.is_empty() else null
