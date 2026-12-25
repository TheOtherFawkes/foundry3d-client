extends RefCounted
# Draws the pieces of kit walls together (scene_view.gd "batch"): a town has thousands of them, and
# each would XX
# The pieces themselves stay where they are, for everything that looks at them (stickers, picking,
# building); they are only taken off the screen (visual layer 0). As soon as one comes or goes, its
# cell is drawn piece by piece again until nothing has changed there for QUIET seconds.

const CELL := 16.0         # squares
const QUIET := 0.4
const LEAST := 2           # pieces from which on it is worth it

var view
var on := true             # false: everything piece by piece (look_camera.gd hides single walls)
var _cells := {}           # [storey's node id, x, z] -> {"nodes": {piece: true}, "drawn": [the meshes], "change": number}
var _todo := {}            # cell -> time from which it may be drawn together
var _job := {}             # the cell being put together: {key, change, from: its mesh instances, parts, made, task}
var _read := {}            # [mesh, surface] -> its arrays
var _mats := {}            # material of a kit file, or its name -> the one shared by all


func _init(of) -> void:
	view = of


# A kit piece was put into the scene.
func put(n: Node3D) -> void:
	away(n)
	var root := n.get_parent()
	if root == null or not root.has_meta("lvl"):
		return  # (it hangs on a door)
	var key := [root.get_instance_id(), floori(n.position.x / CELL), floori(n.position.z / CELL)]
	if not _cells.has(key):
		_cells[key] = {"nodes": {}, "drawn": [], "change": 0}
	_cells[key]["nodes"][n] = true
	n.set_meta("cell", key)
	_apart(key)


# It is taken away, or used somewhere else.
func away(n: Node3D) -> void:
	if not n.has_meta("cell"):
		return
	var key: Array = n.get_meta("cell")
	n.remove_meta("cell")
	_apart(key)
	if _cells.has(key):
		_cells[key]["nodes"].erase(n)
		if _cells[key]["nodes"].is_empty():
			_cells.erase(key)
			_todo.erase(key)


# All rooms are built anew.
func clear() -> void:
	_cells = {}
	_todo = {}
	_read = {}
	_mats = {}


func set_on(yes: bool) -> void:
	on = yes
	for key in _cells:
		_apart(key)


# Its pieces are drawn one by one, for now.
func _apart(key: Array) -> void:
	_todo[key] = Time.get_ticks_msec() + int(QUIET * 1000.0)
	var c: Dictionary = _cells.get(key, {})
	if c.is_empty():
		return
	c["change"] += 1
	if c["drawn"].is_empty():
		return
	for d in c["drawn"]:
		if is_instance_valid(d):
			view._drop_node(d)
	c["drawn"] = []
	for n in c["nodes"]:
		if is_instance_valid(n):
			for mi in _meshes(n):
				if mi.has_meta("batched"):
					mi.layers = mi.get_meta("batched")
					mi.remove_meta("batched")


# Every frame: the next cells that have been left alone long enough.
func work() -> void:
	if _job.is_empty() and (_todo.is_empty() or not on):
		return
	if not _job.is_empty():
		if not WorkerThreadPool.is_task_completed(_job["task"]):
			return
		WorkerThreadPool.wait_for_task_completion(_job["task"])
		_show(_job)
		_job = {}
		return
	var now := Time.get_ticks_msec()
	for key in _todo.keys():
		if _todo[key] <= now:
			_todo.erase(key)
			if _cells.has(key) and _together(key):
				return


# Has the meshes of a cell put together in the background.
func _together(key: Array) -> bool:
	var c: Dictionary = _cells[key]
	var root := instance_from_id(key[0]) as Node3D
	if root == null:
		return false
	var parts := {}   # material -> [[arrays, place], ...]
	var from: Array = []
	for n in c["nodes"]:
		if not is_instance_valid(n) or n.get_parent() != root or not n.visible:
			continue
		for mi: MeshInstance3D in _meshes(n):
			if mi.mesh == null or not mi.visible or mi.skin != null or mi.material_override != null or mi.material_overlay != null:
				continue
			var at := _place(mi, root)
			for s in mi.mesh.get_surface_count():
				var m := mi.get_active_material(s)
				if m == view.Models._hidden_material():
					continue
				if mi.get_surface_override_material(s) == null and m != null:
					m = _shared(m)
				parts.get_or_add(m, []).append([_arrays(mi.mesh, s), at])
			from.append(mi)
	if from.size() < LEAST:
		return false
	var job := {"key": key, "change": c["change"], "from": from, "parts": parts, "made": {}}
	job["task"] = WorkerThreadPool.add_task(_assemble.bind(parts, job["made"]))
	_job = job
	return true


# The kit's files each bring their own copy of the same few materials.
func _shared(m: Material) -> Material:
	if not _mats.has(m):
		_mats[m] = m
		if m.resource_name != "":
			if not _mats.has(m.resource_name):
				var one = view.Models.kit_material(m.resource_name)
				_mats[m.resource_name] = one if one != null else m
			_mats[m] = _mats[m.resource_name]
	return _mats[m]


func _arrays(mesh: Mesh, s: int) -> Array:
	var key := [mesh, s]
	if not _read.has(key):
		var a := mesh.surface_get_arrays(s)
		if a[Mesh.ARRAY_INDEX] == null:
			a[Mesh.ARRAY_INDEX] = PackedInt32Array(range((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()))
		_read[key] = a
	return _read[key]


# In the background: one set of arrays per material.
static func _assemble(parts: Dictionary, out: Dictionary) -> void:
	for m in parts:
		var verts := PackedVector3Array()
		var normals := PackedVector3Array()
		var tangents := PackedFloat32Array()
		var uvs := PackedVector2Array()
		var index := PackedInt32Array()
		for part in parts[m]:
			var a: Array = part[0]
			var t: Transform3D = part[1]
			var n: int = a[Mesh.ARRAY_VERTEX].size()
			var first := verts.size()
			verts.append_array(t * (a[Mesh.ARRAY_VERTEX] as PackedVector3Array))
			normals.append_array(Transform3D(t.basis.inverse().transposed(), Vector3.ZERO) * (a[Mesh.ARRAY_NORMAL] as PackedVector3Array))
			if a[Mesh.ARRAY_TEX_UV] != null:
				uvs.append_array(a[Mesh.ARRAY_TEX_UV])
			else:
				uvs.resize(first + n)
			if a[Mesh.ARRAY_TANGENT] != null:
				var tan: PackedFloat32Array = a[Mesh.ARRAY_TANGENT].duplicate()
				for i in range(0, tan.size(), 4):
					var v := (t.basis * Vector3(tan[i], tan[i + 1], tan[i + 2])).normalized()
					tan[i] = v.x
					tan[i + 1] = v.y
					tan[i + 2] = v.z
				tangents.append_array(tan)
			else:
				var none := PackedFloat32Array([1.0, 0.0, 0.0, 1.0])
				for i in n:
					tangents.append_array(none)
			for i: int in a[Mesh.ARRAY_INDEX]:
				index.append(first + i)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TANGENT] = tangents
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = index
		out[m] = arrays


# The meshes are ready: they take the place of the pieces, unless something has changed there.
func _show(job: Dictionary) -> void:
	var c: Dictionary = _cells.get(job["key"], {})
	var root := instance_from_id(job["key"][0]) as Node3D
	if c.is_empty() or root == null or c["change"] != job["change"] or not on:
		return
	var mesh := ArrayMesh.new()
	for m in job["made"]:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, job["made"][m])
		mesh.surface_set_material(mesh.get_surface_count() - 1, m)
	var d := MeshInstance3D.new()
	d.mesh = mesh
	d.set_meta("no_pick", true)
	d.set_meta("together", true)
	d.set_meta("dm_mark", true)  # (what looks for surfaces takes the pieces)
	root.add_child(d)
	c["drawn"].append(d)
	for mi in job["from"]:
		mi.set_meta("batched", mi.layers)
		mi.layers = 0


static func _meshes(n: Node) -> Array:
	var out := n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		out.append(n)
	return out


static func _place(n: Node3D, root: Node3D) -> Transform3D:
	var t := n.transform
	var p := n.get_parent()
	while p != root and p is Node3D:
		t = (p as Node3D).transform * t
		p = p.get_parent()
	return t
