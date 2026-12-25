extends RefCounted
# The left-handed version of an animation: the same move as in a mirror. Works on any skeleton whose
# bones come in left and right pairs; what turns a bone away from how it rests is mirrored and given to
# the bone on the other side, so it doesn't matter which way a pack's bones point.

const LIB := "left"      # these are in a library of their own (avatar.gd _clip leaves it out)
const RATE := 30.0
static var _made := {}   # Animation -> its mirrored one
static var _kaykit: Skeleton3D


# The name to play, made on first use; the usual animation where there is nothing to mirror.
static func of(ap: AnimationPlayer, clip: String) -> String:
	var a := ap.get_animation(clip)
	if not _made.has(a):
		_made[a] = _make(ap, a)
	if _made[a] == null:
		return clip
	var name := clip.replace("/", " ")
	if not ap.has_animation_library(LIB):
		ap.add_animation_library(LIB, AnimationLibrary.new())
	if not ap.has_animation(LIB + "/" + name):
		ap.get_animation_library(LIB).add_animation(name, _made[a])
	return LIB + "/" + name


# The bone on the other side ("" = it has none).
static func other(bone: String) -> String:
	for p in [["left", "right"], ["Left", "Right"]]:
		if bone.contains(p[0]):
			return bone.replace(p[0], p[1])
		if bone.contains(p[1]):
			return bone.replace(p[1], p[0])
	for sep in [".", "_", "-", " "]:
		for p in [["l", "r"], ["L", "R"]]:
			for q in [p, [p[1], p[0]]]:
				var mark: String = sep + q[0]
				if bone.ends_with(mark):
					return bone.left(-1) + q[1]
				if bone.contains(mark + sep) or bone.contains(mark + "."):
					return bone.replace(mark + sep, sep + q[1] + sep).replace(mark + ".", sep + q[1] + ".")
	return ""


static func _make(ap: AnimationPlayer, a: Animation) -> Animation:
	var path := ""
	for t in a.get_track_count():
		if a.track_get_type(t) == Animation.TYPE_ROTATION_3D and a.track_get_path(t).get_subname_count() == 1:
			path = str(a.track_get_path(t).get_concatenated_names())
			break
	var sk := ap.get_node(ap.root_node).get_node_or_null(path) as Skeleton3D if path != "" else null
	if sk == null:
		return null
	if sk.find_bone("handslot.l") >= 0:
		sk = _kaykit_skeleton(sk)  # imported models have rests of their own, the moves are made for these
	var n := sk.get_bone_count()
	var pair := []
	var turns := []
	var places := []
	var wide := Vector3.ZERO  # from the left side to the right one
	for i in n:
		var o := sk.find_bone(other(sk.get_bone_name(i)))
		pair.append(o if o >= 0 else i)
		if o >= 0:
			wide += (sk.get_bone_global_rest(i).origin - sk.get_bone_global_rest(o).origin).abs()
		turns.append(a.find_track(NodePath(path + ":" + sk.get_bone_name(i)), Animation.TYPE_ROTATION_3D))
		places.append(a.find_track(NodePath(path + ":" + sk.get_bone_name(i)), Animation.TYPE_POSITION_3D))
	if wide == Vector3.ZERO:
		return null
	var axis := wide.max_axis_index()
	var rest := []
	for i in n:
		rest.append(sk.get_bone_global_rest(i).basis.get_rotation_quaternion())
	var order := Array(range(n))  # parents first
	var depth := func(i: int) -> int:
		var d := 0
		while sk.get_bone_parent(i) >= 0:
			i = sk.get_bone_parent(i)
			d += 1
		return d
	order.sort_custom(func(x, y): return depth.call(x) < depth.call(y))
	var out := Animation.new()
	out.length = a.length
	out.loop_mode = a.loop_mode
	var to_turn := []
	var to_place := []
	for i in n:
		var p := NodePath(path + ":" + sk.get_bone_name(i))
		to_turn.append(out.add_track(Animation.TYPE_ROTATION_3D))
		out.track_set_path(to_turn[i], p)
		to_place.append(-1)
		if places[i] >= 0 or places[pair[i]] >= 0:
			to_place[i] = out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(to_place[i], p)
	var frames := ceili(a.length * RATE)
	for f in frames + 1:
		var at := minf(f / RATE, a.length)
		var turn := []
		var place := []
		turn.resize(n)
		place.resize(n)
		for i in order:
			var r: Transform3D = sk.get_bone_rest(i)
			var q: Quaternion = a.rotation_track_interpolate(turns[i], at) if turns[i] >= 0 else r.basis.get_rotation_quaternion()
			var o: Vector3 = a.position_track_interpolate(places[i], at) if places[i] >= 0 else r.origin
			var up := sk.get_bone_parent(i)
			turn[i] = q if up < 0 else turn[up] * q
			place[i] = o if up < 0 else place[up] + turn[up] * o
		var new_turn := []
		var new_place := []
		new_turn.resize(n)
		new_place.resize(n)
		for i in order:
			var from: int = pair[i]
			var d: Quaternion = turn[from] * (rest[from] as Quaternion).inverse()
			var v := -Vector3(d.x, d.y, d.z)
			v[axis] = -v[axis]
			new_turn[i] = (Quaternion(v.x, v.y, v.z, d.w) * rest[i]).normalized()
			var o: Vector3 = place[from]
			o[axis] = -o[axis]
			new_place[i] = o
			var up := sk.get_bone_parent(i)
			var back: Quaternion = Quaternion.IDENTITY if up < 0 else (new_turn[up] as Quaternion).inverse()
			out.rotation_track_insert_key(to_turn[i], at, (back * new_turn[i]).normalized())
			if to_place[i] >= 0:
				out.position_track_insert_key(to_place[i], at, back * (o - (Vector3.ZERO if up < 0 else new_place[up])))
	return out


static func _kaykit_skeleton(own: Skeleton3D) -> Skeleton3D:
	if _kaykit == null:
		var root: Node = load("res://models/characters/Knight.glb").instantiate()
		_kaykit = root.find_children("*", "Skeleton3D", true, false)[0]
		_kaykit.owner = null
		_kaykit.get_parent().remove_child(_kaykit)
		root.free()
	return _kaykit if _kaykit.get_bone_count() == own.get_bone_count() else own
