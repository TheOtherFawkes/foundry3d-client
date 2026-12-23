extends Node
# Checks stalagmites, stalactites and cave columns: every face, and the light on it, must
# point out of the stone, not into it:
#   godot --headless --path client res://tests/stone_check.tscn

const Bumpy := preload("res://bumpy.gd")
const SEEDS := 200


func _ready() -> void:
	# Which way round Godot's own box has its faces is what "outside" means here.
	var box := _measure(BoxMesh.new(), false)
	var bad := 0 if box[1] == 0 and box[2] == 0 and box[0] > 0 else 1
	prints("box:", box)
	for kind in Bumpy.STONE:
		var sum := [0, 0, 0]
		for i in SEEDS:
			var one := _measure(Bumpy.stone(kind, i)["mesh"], true)
			for k in 3:
				sum[k] += one[k]
		print("%s: %d faces, %d face inwards, %d corners lit from inside" % [kind, sum[0], sum[1], sum[2]])
		# A deep dent or an overhanging ledge may turn a few.
		if sum[0] == 0 or sum[1] > sum[0] * 0.01 or sum[2] > sum[0] * 0.03:
			bad += 1
	print("STONE CHECK: ", "all good" if bad == 0 else "%d wrong" % bad)
	get_tree().quit(1 if bad else 0)


# [faces, faces that show inwards, corners whose light normal points inwards]. The middle
# is that of the box, or of the ring of the same spike at that height.
func _measure(mesh: Mesh, rings: bool) -> Array:
	var arrays := mesh.surface_get_arrays(0)
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var nor: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var part := range(v.size())  # corners that hang together = one spike
	var top := func(i: int) -> int:
		while part[i] != i:
			part[i] = part[part[i]]
			i = part[i]
		return i
	for t in range(0, idx.size(), 3):
		for k in [1, 2]:
			part[top.call(idx[t + k])] = top.call(idx[t])
	var mids := {}
	for i in v.size():
		var m: Array = mids.get_or_add([top.call(i), snappedf(v[i].y, 0.0001)], [Vector3.ZERO, 0])
		m[0] += v[i]
		m[1] += 1
	var out := [idx.size() / 3, 0, 0]
	for t in range(0, idx.size(), 3):
		var a := v[idx[t]]
		var b := v[idx[t + 1]]
		var c := v[idx[t + 2]]
		var away := Vector3.ZERO
		for k in 3:
			var i := idx[t + k]
			var from_mid := v[i]
			if rings:
				var m: Array = mids[[top.call(i), snappedf(v[i].y, 0.0001)]]
				from_mid -= m[0] / m[1]
			away += from_mid
			if from_mid.length() > 0.001 and nor[i].dot(from_mid) < 0.0:
				out[2] += 1
		if (c - a).cross(b - a).dot(away) < 0.0:
			out[1] += 1
	return out
