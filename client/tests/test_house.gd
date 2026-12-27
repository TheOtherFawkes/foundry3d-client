extends RefCounted
# A small building made for checks, as a GLB in metres: a hall 8 x 6 m with a doorway, a door named "Door_front",
# a stair (0.2 m steps) up to an upper floor at 3 m, a window, a porch with a railing, and a slope up to a ledge outside.
# Everything is one mesh, as many exports are, but for the door and a pane of glass.

var st := {}


func _box(name: String, a: Vector3, b: Vector3, tilt := 0.0) -> void:
	if not st.has(name):
		st[name] = SurfaceTool.new()
		st[name].begin(Mesh.PRIMITIVE_TRIANGLES)
	var box := BoxMesh.new()
	box.size = b - a
	st[name].append_from(box, 0, Transform3D(Basis(Vector3.BACK, tilt), (a + b) / 2.0))


func make() -> PackedByteArray:
	_box("House", Vector3(-4, -0.2, -3), Vector3(4, 0.1, 3))                 # its floor, 0.1 m high
	_box("House", Vector3(-4, 0, -3.2), Vector3(4, 6, -3))                   # the back wall
	_box("House", Vector3(-4.2, 0, -3.2), Vector3(-4, 6, 3.2))               # left
	_box("House", Vector3(4, 0, -3.2), Vector3(4.2, 6, 3.2))                 # right
	_box("House", Vector3(-4, 0, 3), Vector3(-0.6, 6, 3.2))                  # the front, around the door ...
	_box("House", Vector3(0.6, 0, 3), Vector3(2, 6, 3.2))
	_box("House", Vector3(-0.6, 2.2, 3), Vector3(0.6, 6, 3.2))
	_box("House", Vector3(2, 0, 3), Vector3(3.2, 1, 3.2))                    # ... and a window
	_box("House", Vector3(2, 2.2, 3), Vector3(3.2, 6, 3.2))
	_box("House", Vector3(3.2, 0, 3), Vector3(4, 6, 3.2))
	_box("House", Vector3(-2.8, 2.8, -3), Vector3(4, 3, 0.2))                # the upper floor, open at the front
	_box("House", Vector3(-4, 2.8, -3), Vector3(-2.8, 3, -1.2))              # ... and over the stairs
	_box("House", Vector3(-4, 6, -3.2), Vector3(4, 6.2, 3.2))                # the roof
	for i in 15:                                                             # stairs along the left wall, up towards the back
		_box("House", Vector3(-4, 0, 3.0 - 0.28 * (i + 1)), Vector3(-2.8, 0.2 * (i + 1), 3.0 - 0.28 * i))
	_box("House", Vector3(-4.5, -0.1, 3.2), Vector3(4.5, 0.5, 6))            # the porch, 0.5 m high
	_box("House", Vector3(-4.5, 0.5, 5.9), Vector3(-1, 1.5, 6))              # its railing
	_box("House", Vector3(1, 0.5, 5.9), Vector3(4.5, 1.5, 6))
	_box("House", Vector3(-1, 0, 6), Vector3(1, 0.25, 6.4))                  # its step
	_box("House", Vector3(4.2, 0, -3), Vector3(5.2, 1, -1))                  # a ledge on the right, 1 m high, with a slope up to it
	_box("House", Vector3(5.2, 0.35, -3), Vector3(8.36, 0.55, -1), -atan(1.0 / 3.0))
	_box("Door_front", Vector3(-0.6, 0.1, 3.05), Vector3(0.6, 2.2, 3.12))
	_box("Pane", Vector3(2, 1, 3.09), Vector3(3.2, 2.2, 3.11))
	_box("Table", Vector3(1, 0.8, -2), Vector3(2.4, 0.9, -1))
	var root := Node3D.new()
	root.name = "Building"
	for name in st:
		var mi := MeshInstance3D.new()
		mi.name = name
		mi.mesh = st[name].commit()
		var m := StandardMaterial3D.new()
		m.albedo_color = {"House": Color(0.7, 0.65, 0.55), "Door_front": Color(0.4, 0.2, 0.1), "Pane": Color(0.6, 0.8, 1, 0.3)}.get(name, Color(0.5, 0.35, 0.2))
		if name == "Pane":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mi.mesh.surface_set_material(0, m)
		if name == "Door_front":  # its origin is its hinge
			mi.position = Vector3(-0.6, 0, 3.08)
			var shifted := SurfaceTool.new()
			shifted.append_from(mi.mesh, 0, Transform3D(Basis.IDENTITY, -mi.position))
			mi.mesh = shifted.commit()
			mi.mesh.surface_set_material(0, m)
		root.add_child(mi)
		mi.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(root, state)
	root.free()
	return doc.generate_buffer(state)


# Where a player's body gets that walks from p straight towards `to` in a scene (tools/check_scene_model.js).
static func walk(view, p: Vector3, to: Vector2) -> Vector3:
	for i in 200:
		p = view.slide_move(p, (Vector3(to.x, p.y, to.y) - p).limit_length(0.1), 0.25)
		p.y = view.ground_at(Vector2(p.x, p.z), p.y)
	return p
