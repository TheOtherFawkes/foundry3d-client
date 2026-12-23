extends RefCounted
# Where a character model's eyes are: the height of the first-person camera.
#
# Everything is measured on the standing model (the skeleton's rest pose), so no
# animation can change it, in the units of the built model (character_parts.gd
# build), before its size, height and proportions; avatar.gd applies those.
# A height someone clicked (eye_picker.gd) counts before the one found here. It
# belongs to the model (key_of), not to a character: the rules bot keeps the list
# in Foundry's data folder (foundry3d-models/eyes.json) and sends it to everyone.

const AutoRig := preload("res://auto_rig.gd")
const Modular := preload("res://modular_chars.gd")
const HEAD_TO_EYES := 0.4      # no eyes found: this far from the head joint to the top of the head
const MIN_HEAD := 20           # fewer points than this on the head bone: the rig has no usable head

static var saved := {}         # model key -> clicked eye height
static var _found := {}        # model key -> measure() result
static var _eye := RegEx.create_from_string("(?<![a-z])eyes?(?![a-zA-Z])|Eyes?(?![a-z])")


static func key_of(model: Node) -> String:
	return str(model.get_meta("eye_key", "")) if model != null else ""


# {y: eye height, at: the point between the eyes, how: "eyes" (parts or bones named
#  eye), "head" (estimated from the head) or "none", head_y: the head joint, top}
static func of(model: Node3D) -> Dictionary:
	var key := key_of(model)
	if key != "" and _found.has(key):
		return _found[key]
	if key == "" and model.has_meta("eyes"):
		return model.get_meta("eyes")
	var e := measure(model)
	if key != "":
		_found[key] = e
	else:
		model.set_meta("eyes", e)
	return e


# Known without measuring (flat_figure.gd).
static func found(key: String, e: Dictionary) -> void:
	_found[key] = e


static func measure(model: Node3D) -> Dictionary:
	var top := float(model.get_meta("top", 2.3))
	var out := {"y": top * 0.93, "at": Vector3(0, top * 0.93, top * 0.05), "how": "none", "head_y": 0.0, "top": top}
	var sk := AutoRig.body_skeleton(model)
	if sk == null:
		return out
	var base := AutoRig._global(sk, model)
	var head := AutoRig.find_role(sk, "head")
	if head >= 0:
		out["head_y"] = (base * sk.get_bone_global_rest(head)).origin.y
	# Parts, materials or bones named eye.
	var box := []
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		if mi.mesh == null:
			continue
		var named := _eye.search(str(mi.mesh.resource_name)) != null
		var n: Node = mi
		while n != null and n != model and not n is Skeleton3D:
			named = named or _eye.search(str(n.name)) != null
			n = n.get_parent()
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if named or (mat != null and _eye.search(mat.resource_name) != null):
				_add_box(box, points(mi, s, model, sk)[0])
	if not box.is_empty():
		var size: Vector3 = box[1] - box[0]
		var mid: Vector3 = (box[0] + box[1]) * 0.5
		if size.y < top * 0.25 and mid.y > top * 0.3:  # else a whole body that only has "eyes" in its name
			out.merge({"y": mid.y, "at": mid, "how": "eyes"}, true)
			return out
	var bones := []
	for i in sk.get_bone_count():
		if _eye.search(sk.get_bone_name(i)) != null:
			_add_box(bones, PackedVector3Array([(base * sk.get_bone_global_rest(i)).origin]))
	if not bones.is_empty():
		var mid: Vector3 = (bones[0] + bones[1]) * 0.5
		out.merge({"y": mid.y, "at": mid, "how": "eyes"}, true)
		return out
	# From the head itself: what hangs on its bone, without hats, hair and beards.
	var on := _head(model, sk)
	if on.size() >= MIN_HEAD:
		box = []
		_add_box(box, on)
		var hi: float = box[1].y
		if hi - out["head_y"] > top * 0.05:
			out["y"] = lerpf(out["head_y"], hi, HEAD_TO_EYES)
			# The front of the head at that height (the models face +Z).
			var face := []
			for p in on:
				if absf(p.y - out["y"]) < (hi - out["head_y"]) * 0.2:
					_add_box(face, PackedVector3Array([p]))
			if face.is_empty():
				face = box
			var mid: Vector3 = (face[0] + face[1]) * 0.5
			out["at"] = Vector3(mid.x, out["y"], lerpf(mid.z, face[1].z, 0.8))
			out["how"] = "head"
	return out


# The points that follow the head bone (and bones on it), without hats, hair and beards.
static func _head(model: Node3D, sk: Skeleton3D) -> PackedVector3Array:
	var head := AutoRig.find_role(sk, "head")
	var on := PackedVector3Array()
	var on_head := {}
	for i in sk.get_bone_count():
		var b := i
		while b >= 0 and b != head:
			b = sk.get_bone_parent(b)
		if b >= 0:
			on_head[i] = true
	if on_head.is_empty():
		return on
	for m in model.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = m
		if mi.mesh == null or mi.skin == null or is_headgear(mi):
			continue
		for s in mi.mesh.get_surface_count():
			on.append_array(points(mi, s, model, sk, on_head)[0])
	return on


static func head_points(model: Node3D, sk: Skeleton3D) -> int:
	var e := of(model)
	if not e.has("head_points"):
		e["head_points"] = _head(model, sk).size()
	return e["head_points"]


# Something worn on the head as its own mesh (hat, hood, helmet, hair, beard).
static func is_headgear(mi: Node) -> bool:
	return Modular.slot_of(str(mi.name)) in Modular.STRONG


# The same, or anything hanging on the head bone (KayKit hats).
static func on_head(mi: Node, model: Node) -> bool:
	var n := mi
	while n != null and n != model:
		if str(n.name) == "CustomHead":
			return false  # the face itself (face_builder.gd)
		if n is BoneAttachment3D and AutoRig.role_of(n.bone_name) == "head":
			return true
		n = n.get_parent()
	return is_headgear(mi)


static func _add_box(box: Array, pts: PackedVector3Array) -> void:
	for p in pts:
		if box.is_empty():
			box.append(p)
			box.append(p)
		box[0] = box[0].min(p)
		box[1] = box[1].max(p)


# A node's place under `model` with the skeleton in its rest pose.
static func rest_place(n: Node, model: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	while n != null and n != model:
		if n is BoneAttachment3D and n.get_parent() is Skeleton3D:
			var sk: Skeleton3D = n.get_parent()
			var i := sk.find_bone(n.bone_name)
			if i >= 0:
				t = sk.get_bone_global_rest(i) * t
		elif n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


# A surface's points in the rest pose, in the model's space: [points, which vertices].
# only: bone index -> true: just the points that follow these bones for more than half.
static func points(mi: MeshInstance3D, surface: int, model: Node, sk: Skeleton3D, only := {}) -> Array:
	var arr: Array = mi.mesh.surface_get_arrays(surface)
	var pos: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var out := PackedVector3Array()
	var which := PackedInt32Array()
	if mi.skin == null or arr[Mesh.ARRAY_BONES] == null or arr[Mesh.ARRAY_WEIGHTS] == null:
		if only.is_empty():
			var t := rest_place(mi, model)
			for i in pos.size():
				out.append(t * pos[i])
				which.append(i)
		return [out, which]
	var base := AutoRig._global(sk, model)
	var mats: Array[Transform3D] = []
	var hit := PackedByteArray()
	for i in mi.skin.get_bind_count():
		var bn := str(mi.skin.get_bind_name(i))
		var bi := sk.find_bone(bn) if bn != "" else mi.skin.get_bind_bone(i)
		mats.append(base * sk.get_bone_global_rest(bi) * mi.skin.get_bind_pose(i) if bi >= 0 else base)
		hit.append(1 if only.has(bi) else 0)
	var bones = arr[Mesh.ARRAY_BONES]
	var weights = arr[Mesh.ARRAY_WEIGHTS]
	var per: int = bones.size() / maxi(pos.size(), 1)
	for i in pos.size():
		var p := Vector3.ZERO
		var total := 0.0
		var here := 0.0
		for k in per:
			var wt: float = weights[i * per + k]
			var b: int = bones[i * per + k]
			if wt <= 0.0 or b >= mats.size():
				continue
			p += (mats[b] * pos[i]) * wt
			total += wt
			if hit[b] == 1:
				here += wt
		if total > 0.0 and (only.is_empty() or here > total * 0.5):
			out.append(p / total)
			which.append(i)
	return [out, which]


# Where the neck is on a model whose head bone doesn't hold its head: the narrowest
# height somewhat below the eyes.
static func neck_height(model: Node3D, sk: Skeleton3D, eye: float, top: float) -> float:
	var step := top * 0.02
	var rows := {}
	for m in model.find_children("*", "MeshInstance3D", true, false):
		if m.mesh == null or m.skin == null:
			continue
		for s in m.mesh.get_surface_count():
			for p in points(m, s, model, sk)[0]:
				var row := int((eye - p.y) / step)
				if row >= 2 and row < 15:
					var x: Vector2 = rows.get(row, Vector2(p.x, p.x))
					rows[row] = Vector2(minf(x.x, p.x), maxf(x.y, p.x))
	var best := 3
	var width := INF
	for row in rows:
		if rows[row].y - rows[row].x < width and rows[row].y > rows[row].x:
			width = rows[row].y - rows[row].x
			best = row
	return eye - (best + 0.5) * step


# A copy of a skinned mesh without what stands above `cut` in the rest pose: the
# head of a rig whose head bone doesn't hold it.
static func cut_above(mi: MeshInstance3D, model: Node, sk: Skeleton3D, cut: float) -> Mesh:
	var out := ArrayMesh.new()
	for s in mi.mesh.get_surface_count():
		var arr: Array = mi.mesh.surface_get_arrays(s)
		var got := points(mi, s, model, sk)
		var low := {}
		for i in got[0].size():
			if got[0][i].y < cut:
				low[got[1][i]] = true
		var idx = arr[Mesh.ARRAY_INDEX]
		if idx == null or idx.is_empty():
			idx = PackedInt32Array(range(arr[Mesh.ARRAY_VERTEX].size()))
		var keep := PackedInt32Array()
		for t in range(0, idx.size() - 2, 3):
			if low.has(idx[t]) and low.has(idx[t + 1]) and low.has(idx[t + 2]):
				keep.append_array(PackedInt32Array([idx[t], idx[t + 1], idx[t + 2]]))
		if keep.is_empty():
			continue
		arr[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {},
			mi.mesh.surface_get_format(s) & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | (0xFFF << Mesh.ARRAY_FORMAT_CUSTOM_BASE)))
		var mat := mi.get_surface_override_material(s)
		out.surface_set_material(out.get_surface_count() - 1, mat if mat != null else mi.mesh.surface_get_material(s))
	return out
