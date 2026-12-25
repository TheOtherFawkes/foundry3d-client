extends "res://tests/mouse_bench.gd"
# Moving a room or wall builds only what is next to it anew (room_build.gd). This makes many
# random changes to a scene and compares what then stands with the same scene built from nothing:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/build_check.tscn -- --scene=town|dungeon|cave [--steps=60] [--dump=<file>]

var rng := RandomNumberGenerator.new()
var held := []


func _tools() -> void:
	var steps := 60
	var dump := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--steps="):
			steps = int(a.trim_prefix("--steps="))
		if a.begins_with("--dump="):
			dump = a.trim_prefix("--dump=")
	rng.seed = 11
	if dump != "":
		var f := FileAccess.open(dump, FileAccess.WRITE)
		var d := _state()
		for k in d:
			for x in d[k]:
				f.store_line("%s %s x%d" % [k, x, d[k][x]])
		return
	var wrong := 0
	var slid := 0
	var ms := []
	for n in steps:
		var what := _change()
		var begun := Time.get_ticks_msec()
		var doors: PackedVector2Array = PackedVector2Array(v.doors)
		var t := Time.get_ticks_usec()
		v.rebuild_rooms()
		t = Time.get_ticks_usec() - t
		ms.append(t / 1000.0)
		await _wait(1)
		var a := _state()
		var stood: PackedVector2Array = PackedVector2Array(v.doors)
		for i in doors.size():
			v.doors[i] = doors[i]  # (they were put on their walls just now)
		v.built.whole = false
		v.rebuild_rooms()
		await _wait(1)
		var b := _state()
		# The next step starts from what was built bit by bit, half of the time.
		var bad := []
		for k in a:
			for x in a[k]:
				if a[k][x] != b[k].get(x, 0):
					bad.append("  too much %s: %s (%d, not %d)" % [k, x, a[k][x], b[k].get(x, 0)])
			for x in b[k]:
				if not a[k].has(x):
					bad.append("  missing %s: %s" % [k, x])
		if stood != PackedVector2Array(v.doors):
			slid += 1  # looking for a door's spot again can give another one: not what is tested here
		elif not bad.is_empty():
			wrong += 1
			print("step %d, %s: %d differences" % [n, what, bad.size()])
			for x in bad.slice(0, 6):
				print(x.left(420))
		if n % 2 == 0:
			# Several changes without a full build in between.
			for i in 5:
				_change()
				v.rebuild_rooms()
				await _wait(1)
	ms.sort()
	print("%d steps, %d wrong, %d not compared (a door slid); a change takes %.1f ms (middle), %.1f (worst)" % [steps, wrong, slid, ms[ms.size() / 2], ms[-1]])


func _drags() -> void:
	pass


# One random change, made straight in the scene's lists.
func _change() -> String:
	var d := Vector2(rng.randi_range(-8, 8), rng.randi_range(-8, 8)) / 4.0
	var i := 0
	match rng.randi_range(0, 15):
		0, 1, 2:
			i = _any(v.rooms)
			if i >= 0:
				v.keep_bumps(v.rooms[i])
				v.rooms[i]["pts"] = Transform2D(0, d) * (v.rooms[i]["pts"] as PackedVector2Array)
			return "room %d moved by %s" % [i, d]
		3, 4:
			i = _any(v.lines)
			if i >= 0:
				v.lines[i]["a"] += d
				v.lines[i]["b"] += d
			return "line %d moved" % i
		5:
			i = _any(v.rooms)
			if i >= 0:
				held.append(v.rooms[i])
				v.rooms.remove_at(i)
			return "room %d deleted" % i
		6:
			if not held.is_empty():
				v.rooms.insert(rng.randi_range(0, v.rooms.size()), held.pop_back())
			return "room put in"
		7:
			i = _any(v.lines)
			if i >= 0:
				var l: Dictionary = v.lines[i].duplicate(true)
				v.lines.remove_at(i)
				if rng.randf() < 0.5:
					l["b"] += d
					v.lines.append(l)
			return "line %d deleted or changed" % i
		8:
			i = _any(v.doors)
			if i >= 0:
				v.doors[i] += d
			return "door %d moved" % i
		9:
			i = _any(v.doors)
			if i >= 0:
				v.doors.remove_at(i)
				v.door_info.remove_at(i)
			return "door %d deleted" % i
		10:
			i = _any(v.rooms)
			if i >= 0:
				v.rooms[i][["w", "f", "r"][rng.randi_range(0, 2)]] = {"t": ["moss", "wood", "sand"][rng.randi_range(0, 2)], "s": 2.0, "r": 0, "c": "ffffff"}
			return "room %d painted" % i
		11:
			i = _any(v.wall_parts)
			if i >= 0:
				var wp: Dictionary = v.wall_parts[i]
				v.pieces.append({"a": wp["a"], "b": wp["b"], "t": ["none", "window", "glass", "wall"][rng.randi_range(0, 3)], "f": [{}, {}, {}, {}, {}, {}], "y": wp["y"]})
			return "section"
		12:
			i = _any(v.ramps)
			if i >= 0:
				v.ramps[i]["a"] += d
				v.ramps[i]["b"] += d
			return "stairs %d moved" % i
		13:
			i = _any(v.rooms)
			if i >= 0:
				v.rooms[i]["h"] = 1.0 + rng.randi_range(1, 8) / 2.0
			return "room %d height" % i
		14:
			i = _any(v.pieces)
			if i >= 0:
				v.pieces.remove_at(i)
			return "section %d deleted" % i
		_:
			i = _any(v.rooms)
			if i >= 0:
				v.rooms[i][["roof", "cut"][rng.randi_range(0, 1)]] = rng.randf() < 0.5
			return "room %d roof or hole" % i


func _any(list: Array) -> int:
	return -1 if list.is_empty() else rng.randi_range(0, list.size() - 1)


# What stands: kind -> {what: how often}
func _state() -> Dictionary:
	v._skin_stones(1e6)
	var out := {"node": {}, "part": {}, "seg": {}, "door": {}, "ground": {}}
	for i in v.wall_parts.size():
		var x := {}
		for k in v.wall_parts[i]:
			if not v.wall_parts[i][k] is Object:
				x[k] = v.wall_parts[i][k]
		_add(out["part"], "%d %s" % [i, str(x)])
	for i in v.segments.size():
		_add(out["seg"], str([i, v.segments[i], v._seg_door[i], v._seg_y[i], v._seg_boxes[i], v._seg_height[i], v._seg_room[i]]))
	for db in v._door_builds:
		var x: Dictionary = db.duplicate()
		x.erase("unit")
		_add(out["door"], str(x))
	for k in v._door_nodes:
		_add(out["door"], "%s %s" % [k, is_instance_valid(v._door_nodes[k]) and v._door_nodes[k].is_inside_tree()])
	_batches(out)
	for n in v._room_root.find_children("*", "GeometryInstance3D", true, false):
		if n.is_queued_for_deletion() or not n is MeshInstance3D or n.mesh == null:
			continue
		var p: Node = n.get_parent()
		while p != v._room_root:
			if p.is_queued_for_deletion():
				break
			p = p.get_parent()
		if p != v._room_root or n.has_meta("together"):
			continue
		var m := []
		if v._ground_root.is_ancestor_of(n):  # its cells may be cut into other triangles, but cover the same
			for i in n.mesh.get_surface_count():
				_add(out["ground"], "%s %s %.1f" % [n.mesh.get_aabb().get_center().snapped(Vector3.ONE), v._mats.find_key(n.mesh.surface_get_material(i)), _area_of(n.mesh, i)])
			continue
		for i in n.mesh.get_surface_count():
			var mt = n.get_active_material(i)
			m.append([_mesh_hash(n.mesh, i), str(v._mats.find_key(mt)) if mt != null and mt.resource_path == "" else ""])
		var t: Transform3D = n.global_transform
		_add(out["node"], "%s vis=%s meta=%s %s" % [_t(t), n.is_visible_in_tree(), n.get_meta_list().filter(func(k): return not k in ["kit", "batched"]), m])
	return out


# Pieces of kit walls are drawn together once they are left alone (kit_batch.gd), sooner or later:
# that is no difference, but each has to be drawn, and only once.
var asked := 0  # (so that two of them are never the same: each is a fault)

func _batches(out: Dictionary) -> void:
	asked += 1
	for key in v.batch._cells:
		var c: Dictionary = v.batch._cells[key]
		var drawn: bool = c["drawn"].any(func(d): return is_instance_valid(d) and not d.is_queued_for_deletion() and d.is_visible_in_tree() == instance_from_id(key[0]).is_visible_in_tree())
		for n in c["nodes"]:
			for mi in v.KitBatch._meshes(n) if is_instance_valid(n) else []:
				if mi.has_meta("batched") != (mi.layers == 0) or mi.has_meta("batched") and not drawn:
					_add(out["node"], "%s %s %s" % ["UNSEEN".rpad(6 + asked, "!"), _t(mi.global_transform), mi.layers])


func _t(t: Transform3D) -> String:
	return "%.3v %.2v %.2v %.2v" % [t.origin, t.basis.x, t.basis.y, t.basis.z]


var _hashes := {}


func _mesh_hash(mesh: Mesh, i: int):
	var k := [mesh, i]
	if not _hashes.has(k):
		var arr: Array = mesh.surface_get_arrays(i)
		_hashes[k] = hash([arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_INDEX], arr[Mesh.ARRAY_NORMAL]])
	return _hashes[k]


static func _area_of(mesh: Mesh, i: int) -> float:
	var arr: Array = mesh.surface_get_arrays(i)
	var p: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ix = arr[Mesh.ARRAY_INDEX]
	var sum := 0.0
	for k in range(0, ix.size() if ix != null else p.size(), 3):
		var a := p[ix[k] if ix != null else k]
		sum += ((p[ix[k + 1] if ix != null else k + 1] - a).cross(p[ix[k + 2] if ix != null else k + 2] - a)).length() / 2.0
	return sum


static func _add(d: Dictionary, k: String) -> void:
	d[k] = d.get(k, 0) + 1
