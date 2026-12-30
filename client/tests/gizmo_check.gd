extends Node
# The Select tool's gizmo, with real mouse drags: nothing flies away, axes along the shape,
# turning around the middle, and nothing changes by picking alone. On a screen of its own:
#   xvfb-run -a godot --rendering-method gl_compatibility --path client res://tests/gizmo_check.tscn
#   --axes  which objects of the Library get turned axes (shape_axes.gd), headless too
#   SHOTS=<folder>  pictures

const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const ShapeAxes := preload("res://shape_axes.gd")
const MOVE := 2
const TURN := 1

var m
var dm
var v
var g
var bad := 0
var table := -1
var chest := -1
var chair := -1


func _ready() -> void:
	_shapes()
	if "--axes" in OS.get_cmdline_user_args():
		_survey()
		get_tree().quit()
		return
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": [], "initiative": "party"})
	await _wait(20)
	dm = m.dm
	v = dm.view
	g = dm.gizmo
	dm._set_tool("select")
	table = v.add_prop("table", 0, 0, 0.4, 1.0)
	chest = v.add_prop("chest", 0.1, 0.1, 0.9, 0.4)
	v.set_prop_h(chest, 0.55)
	v.attach_prop(chest, table)
	chair = v.add_prop("chair", 2, 0, 0.3, 1.0)
	v.set_prop_tilt(chair, 0.6, 0.5)
	dm.panels.open_all(false)
	dm._undo_forget()  # (what stands there now is where undo ends)
	var asked := OS.get_environment("SHOTS")
	if asked != "":
		await _shots(asked)
	RenderingServer.render_loop_enabled = false  # (only what the game works out counts)
	await _look([table], true, 1.0)
	var start: String = JSON.stringify(v.to_data())
	await _picking()
	await _up_and_down()
	await _squares()
	await _turning()
	await _lying_down()
	await _straight_up()
	await _several()
	await _on_its_side()
	await _over_a_ball()
	await _sticker_over_a_hill()
	await _middle_drag()
	await _wheel()
	_is("undo gave back everything, to the last number", JSON.stringify(v.to_data()) == start)
	print("All good." if bad == 0 else "%d WRONG" % bad)
	get_tree().quit(mini(bad, 1))


# ---------------- The camera around what is picked (dm_mode.gd _orbit_input) ----------------

func _middle_drag() -> void:
	var high: int = v.add_prop("crate", 6, -4, 0, 1.0)
	v.set_prop_h(high, 3.0)
	for ids in [[high], []]:
		dm.builder.sel = ids.map(func(id): return {"t": "prop", "i": id})
		dm.builder._show_marks()
		dm.focus = Vector3(4, 0, -2)
		dm.zoom = 12.0
		dm.cam_yaw = 0.0
		dm.cam_pitch = 0.9
		dm._update_camera()
		await _wait(4)
		# With one picked the mouse is anywhere, else it is on the crate.
		var at: Vector2 = Vector2(900, 600) if not ids.is_empty() else dm.camera.unproject_position(v.props[high]["node"].position + Vector3(0, 0.3, 0))
		await _middle(at, at + Vector2(200, 60))
		var p: Vector3 = dm.orbit_at
		var name := "picked" if not ids.is_empty() else "clicked"
		_is("%s: the camera turned (%.2f, %.2f)" % [name, dm.cam_yaw, dm.cam_pitch], absf(dm.cam_yaw) > 0.3 and absf(dm.cam_pitch - 0.9) > 0.05)
		_is("%s: around the crate (%s)" % [name, p], p.distance_to(v.props[high]["node"].position + Vector3(0, 0.4, 0)) < 0.8)
		dm.orbit_button = 0
		dm.cam_yaw = 0.0
		dm.cam_pitch = 0.9
		dm.focus = Vector3(4, 0, -2)
		dm._update_camera()
		var was: Vector2 = dm.camera.unproject_position(p)
		var far: float = dm.camera.position.distance_to(p)
		dm._turn_around(p, 1.3, 0.4)
		_is("%s: it stays where it is on the screen" % name, dm.camera.unproject_position(p).distance_to(was) < 0.5 and absf(dm.camera.position.distance_to(p) - far) < 0.001)
	# Tilting up at something at the top of the screen: the camera goes under the ground too.
	var top: Vector2 = Vector2(640, 90)
	await _middle(top, top + Vector2(0, -900))
	_is("the camera goes under the ground too (%.2f, tilt %.2f)" % [dm.camera.position.y, dm.cam_pitch], dm.camera.position.y < 0.0 and dm.cam_pitch < 0.0)
	v.remove_prop(high)


# The wheel in front of a crate high above the build level: out always goes back and in always goes
# forward, however far away the camera's focus is, and what is under the mouse stays there.
func _wheel() -> void:
	var high: int = v.add_prop("crate", 12, -6, 0, 1.0)
	v.set_prop_h(high, 10.0)
	dm.builder.sel = []
	var mid: Vector3 = _node(high).global_position + Vector3(0, 0.4, 0)
	for zoom: float in [0.3, 1.4, 20.0]:
		for spot: Vector2 in [Vector2(640, 360), Vector2(700, 320)]:
			dm.cam_yaw = 0.0
			dm.cam_pitch = 0.9
			dm.zoom = zoom
			dm.focus = mid + Vector3(0, sin(0.9), cos(0.9)) * (1.5 - zoom * dm.CAM_DIST_PER_ZOOM)
			dm._update_camera()
			await _wait(3)
			for factor: float in [1.1, 0.9]:
				var least := INF
				var slip := 0.0
				for n in 40:
					var was: Vector3 = dm.camera.position
					var p = dm._seen_point(spot)
					dm._zoom_at(spot, factor)
					var on: float = (dm.camera.position - was).dot(-dm.camera.basis.z)
					least = minf(least, -on if factor > 1.0 else on)
					if p != null:
						slip = maxf(slip, dm.camera.unproject_position(p).distance_to(spot))
				var name := "wheel %s, zoom %.1f at first, mouse at %s" % ["out" if factor > 1.0 else "in", zoom, spot]
				_is("%s: never the other way (%.4f m)" % [name, least], least > 0.0)
				_is("%s: what is under the mouse stays there (%.2f pixels)" % [name, slip], slip < 1.0)
				if factor > 1.0:
					_is("%s: far away now (%.1f m)" % [name, dm.camera.position.distance_to(mid)], dm.camera.position.distance_to(mid) > 10.0)
					_is("%s: the focus is on the build level again (%.2f)" % [name, dm.focus.y], absf(dm.focus.y - v.edit_level) < 0.05)
				else:
					_is("%s: not under the ground (%.2f m)" % [name, dm.camera.position.y], dm.camera.position.y > 0.0)
	v.remove_prop(high)


func _middle(from: Vector2, to: Vector2) -> void:
	for i in 12:
		var e: InputEvent
		if i in [0, 11]:
			e = InputEventMouseButton.new()
			e.button_index = MOUSE_BUTTON_MIDDLE
			e.pressed = i == 0
		else:
			e = InputEventMouseMotion.new()
			e.relative = (to - from) / 10.0
		e.button_mask = 4 if i < 11 else 0
		e.position = from.lerp(to, clampf(i / 10.0, 0, 1))
		e.global_position = e.position
		Input.parse_input_event(e)
		await _wait(2)


# ---------------- Axes of shapes ----------------

func _shapes() -> void:
	# A sheet of paper that lies crooked in its file, and beside its middle.
	var how := Basis.from_euler(Vector3(0.5, 0.3, -0.4))
	var paper := _box(Vector3(0.6, 0.004, 0.9), Transform3D(how, Vector3(2, 1, -3)))
	var f := ShapeAxes.of(paper, "paper")
	_is("paper: its axes lie along it", _same_lines(f.basis, how))
	_is("paper: its middle", f.origin.distance_to(Vector3(2, 1, -3)) < 0.01)
	_is("paper: Y is still the one that points up", f.basis.y.y > 0.7 and f.basis.determinant() > 0.99)
	paper.free()
	# A crate that is 6 degrees crooked: its sides tell.
	var crate := _box(Vector3(1, 0.8, 1.2), Transform3D(Basis(Vector3.UP, 0.1), Vector3.ZERO))
	_is("a slightly crooked crate", _same_lines(ShapeAxes.of(crate, "crate").basis, Basis(Vector3.UP, 0.1)))
	crate.free()
	# A flat sword that lies askew in its plane, without straight sides.
	var sword := _box(Vector3(0.12, 0.01, 1.2), Transform3D(Basis(Vector3.UP, 0.6), Vector3.ZERO))
	((sword.get_child(0) as MeshInstance3D).mesh) = _oval(0.06, 0.01, 0.6)
	_is("a sword lying askew", _same_lines(ShapeAxes.of(sword, "sword").basis, Basis(Vector3.UP, 0.6)))
	sword.free()
	# Stretched, a leaning thing leans less.
	var plank := _box(Vector3(0.2, 0.05, 3), Transform3D(Basis(Vector3.RIGHT, 0.5), Vector3(0, 1, 0)))
	var tall := ShapeAxes.of(plank, "plank", 2.0)
	var length := (Basis(Vector3.RIGHT, 0.5).z * Vector3(1, 2, 1)).normalized()
	_is("stretched: its long side", range(3).any(func(i): return absf(tall.basis[i].dot(length)) > 0.99))
	_is("stretched: its middle", tall.origin.distance_to(Vector3(0, 2, 0)) < 0.05)
	plank.free()
	var ball := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = SphereMesh.new()
	ball.add_child(mi)
	_is("a ball keeps its own axes", ShapeAxes.of(ball, "ball").basis.is_equal_approx(Basis()))
	ball.free()


func _box(size: Vector3, at: Transform3D) -> Node3D:
	var n := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	(mi.mesh as BoxMesh).size = size
	mi.transform = at
	n.add_child(mi)
	return n


func _oval(x: float, y: float, z: float) -> Mesh:
	var ball := SphereMesh.new()
	var arrays := ball.get_mesh_arrays()
	var pts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in pts.size():
		pts[i] *= Vector3(x, y, z) * 2.0
	arrays[Mesh.ARRAY_VERTEX] = pts
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


func _same_lines(a: Basis, b: Basis) -> bool:
	for i in 3:
		if absf(a[i].dot(b.x)) < 0.999 and absf(a[i].dot(b.y)) < 0.999 and absf(a[i].dot(b.z)) < 0.999:
			return false
	return true


func _survey() -> void:
	var kinds: Array = Props.KINDS.keys() + Models.list().map(func(x): return x["kind"])
	for k: String in kinds:
		var n: Node3D = Models.instance(k) if Models.is_kind(k) else Props.build(k, {}, func(_s, _l): return null)
		var q := ShapeAxes.of(n, k).basis.get_rotation_quaternion()
		if q.get_angle() > 0.01:
			print("turned %.1f° about %s: %s" % [rad_to_deg(q.get_angle()), q.get_axis().snappedf(0.1), k])
		n.free()


# ---------------- The gizmo ----------------

func _picking() -> void:
	var was := JSON.stringify(v.to_data())
	for own in [true, false]:
		for ids in [[table], [chest], [chair], [table, chair]]:
			await _look(ids, own, 1.0)
			var at := _arrow(1)
			await _move(at)
			await _button(true, at)
			_is("the arrow is grabbed: %s, %s axes" % [ids.map(func(id): return v.props[id]["kind"]), "own" if own else "world"], g.editing and g._edit.mode == MOVE)
			await _move(at + Vector2(1, 1))
			await _move(at)
			await _button(false, at)
	_is("picking and holding change nothing", JSON.stringify(v.to_data()) == was)


# Up and down from every side: about as far as the mouse says, never far away.
func _up_and_down() -> void:
	for own in [true, false]:
		for pitch in [1.55, 1.28, 0.8]:
			for off in [Vector3.ZERO, Vector3(0, 0, -3), Vector3(4, 0, 1)]:
				for id in [table, chest, chair]:
					await _look([id], own, pitch, off)
					var name := "%s, %s axes, %.2f from above, view at %s" % [v.props[id]["kind"], "own" if own else "world", pitch, off]
					var axis: Vector3 = g.transform.basis.y.normalized()
					var at := _arrow(1)
					if not Rect2(270, 60, 1000, 600).has_point(at):
						continue
					var hang := _on_parent()
					for way in [-1, 1]:
						var from: Vector3 = _node(id).global_position
						var last := from
						var step := 0.0
						await _move(at)
						await _button(true, at)
						if g._edit.plane != 2:
							await _button(false, at)
							continue
						for i in range(1, 16):
							await _move(at + Vector2(0, way * i * 10))
							var p: Vector3 = _node(id).global_position
							step = maxf(step, p.distance_to(last))
							last = p
						await _button(false, at)
						_is("no jump: %s (%.2f m)" % [name, step], step <= 1.3)
						_is("not far away: %s (%.2f m)" % [name, last.distance_to(from)], last.distance_to(from) < 6.0)
						_is("along the arrow: %s" % name, (last - from).cross(axis).length() < 0.02)
						_is("the chest keeps its place on the table: %s" % name, id == chest or _on_parent().is_equal_approx(hang))
						await dm.undo_step(false)
						await _look([id], own, pitch, off)


# The squares: one that is seen almost from its edge too.
func _squares() -> void:
	for pitch in [1.5, 1.28, 0.5]:
		for i in 3:
			await _look([chair], false, pitch)
			var b: Basis = g.transform.basis
			var at: Vector2 = dm.camera.unproject_position(g.transform.origin + (b[(i + 1) % 3] + b[(i + 2) % 3]) * g._gizmo_scale * 0.4)
			await _move(at)
			await _button(true, at)
			if not (g.editing and g._edit.mode == MOVE and g._edit.plane == 4 + i):
				await _button(false, at)
				continue
			var last: Vector3 = _node(chair).global_position
			var from := last
			var step := 0.0
			for k in range(1, 26):
				await _move(at + Vector2(0, -k * 10))
				step = maxf(step, _node(chair).global_position.distance_to(last))
				last = _node(chair).global_position
			await _button(false, at)
			_is("square %d, %.2f from above: no jump (%.2f m)" % [i, pitch, step], step < 3.0)
			_is("and stays on it", absf((last - from)[i]) < 0.02)
			await dm.undo_step(false)


# Its own axes: one ring turns it about one of its own lines, around its middle.
func _turning() -> void:
	for id in [chair, chest, table]:
		for i in 3:
			await _ring_turn(id, i, true, str(v.props[id]["kind"]), id == table)
	await _look([chair], true, 0.9)
	_is("own axes are the object's", g.transform.basis.y.normalized().dot(_node(chair).global_basis.y.normalized()) > 0.999)
	g.set_local(false)
	await _wait(2)
	_is("T: the world's axes", g.transform.basis.is_equal_approx(Basis()))
	_is("the switch says so", dm.builder.space_button.text == "Gizmo: world's axes" and not dm.builder.space_button.button_pressed)
	g.set_local(true)
	_is("and back", dm.builder.space_button.text == "Gizmo: own axes" and dm.builder.space_button.button_pressed)


# Ring i turns object id about that ring's line only, evenly, around its middle. stands: it may rise or sink with it.
func _ring_turn(id: int, i: int, own: bool, what: String, stands: bool) -> void:
	await _look([id], own, 0.9)
	var at := _ring(i)
	if at == Vector2.INF:
		return
	var mid: Vector3 = g.transform.origin
	var axis: Vector3 = g.transform.basis[i].normalized()
	var was := _node(id).global_basis.orthonormalized()
	var last := was
	var jerk := 0.0
	await _move(at)
	await _button(true, at)
	var way: Vector2 = (_on_ring(i, ring_at + 0.05) - at).normalized()  # along the ring
	for k in range(1, 9):
		await _move(at + way * k * 10)
		var now := _node(id).global_basis.orthonormalized()
		jerk = maxf(jerk, now.get_rotation_quaternion().angle_to(last.get_rotation_quaternion()))
		last = now
	await _button(false, at)
	var turn := (_node(id).global_basis.orthonormalized() * was.inverse()).orthonormalized().get_rotation_quaternion()
	var name := "%s, ring %d" % [what, i]
	_is("%s turns it (%.0f°)" % [name, rad_to_deg(turn.get_angle())], turn.get_angle() > 0.2)
	_is("%s: about that line only" % name, absf(turn.get_axis().dot(axis)) > 0.999)
	_is("%s: without a jerk (%.0f°)" % [name, rad_to_deg(jerk)], jerk < 0.8)
	await _wait(2)
	var gone: Vector3 = g.transform.origin - mid
	_is("%s: around its middle" % name, Vector2(gone.x, gone.z).length() < 0.02 and (stands or absf(gone.y) < 0.02))  # (what stood on the ground comes to lie on it)
	await dm.undo_step(false)


# The world's arrow that points up moves a thing straight up and down, however it is turned.
func _straight_up() -> void:
	var id: int = v.add_prop("crate", -8, 0, 0.3, 1.0)
	for lies in [Vector2.ZERO, Vector2(0.5, 0.3), Vector2(1.0, 0), Vector2(0, 1.0), Vector2(PI / 2.0, 0), Vector2(PI, 0)]:
		v.set_prop_h(id, 0.5)
		v.set_prop_tilt(id, lies.x, lies.y)
		for way in [1, -1]:
			await _look([id], false, 0.8)
			var from := _node(id).global_position
			var turned := _node(id).global_basis
			var at := _arrow(1)
			await _move(at)
			await _button(true, at)
			for k in range(1, 9):
				await _move(at + Vector2(0, -way * k * 8))
			await _button(false, at)
			var by := _node(id).global_position - from
			var name := "tilted %s, the world's arrow %s" % [lies, "up" if way > 0 else "down"]
			_is("%s moves it (%.2f m)" % [name, by.y], by.y * way > 0.2)
			_is("%s: straight (%.3f m aside), as it was turned" % [name, Vector2(by.x, by.z).length()], Vector2(by.x, by.z).length() < 0.005 and _node(id).global_basis.is_equal_approx(turned))
			await dm.undo_step(false)
	v.remove_prop(id)


# Stairs, standing and lying on each side: every ring turns them about its own line.
func _lying_down() -> void:
	var kinds: Array = Models.list().map(func(x): return str(x["kind"])).filter(func(k): return k.contains("Stairs_Exterior_Sides45"))
	_is("the stairs are in the Library", not kinds.is_empty())
	var id: int = v.add_prop(kinds[0] if not kinds.is_empty() else "chair", -8, 6, 0.3, 0.5)
	v.footing.put(id)
	for lies in [Vector3(0, 40, 0), Vector3(90, 40, 0), Vector3(-90, 40, 0), Vector3(0, 40, 90)]:
		dm._inspect_object_set(id, "rot", lies)
		for own in [true, false]:
			for i in 3:
				await _ring_turn(id, i, own, "stairs lying %s, %s axes" % [lies, "own" if own else "world"], true)
	v.remove_prop(id)


func _several() -> void:
	await _look([table, chair], true, 0.9)
	var a := _node(table).global_position
	var b := _node(chair).global_position
	var mid: Vector3 = g.transform.origin
	var at := _arrow(0)
	await _move(at)
	await _button(true, at)
	await _move(at + Vector2(40, 0))
	await _move(at + Vector2(80, 0))
	await _button(false, at)
	var by := _node(chair).global_position - b
	_is("two move together", by.length() > 0.2 and Vector2(by.x, by.z).distance_to(Vector2(_node(table).global_position.x - a.x, _node(table).global_position.z - a.z)) < 0.01)
	await _wait(2)
	_is("the gizmo goes along", Vector2(g.transform.origin.x - mid.x, g.transform.origin.z - mid.z).distance_to(Vector2(by.x, by.z)) < 0.05)
	await dm.undo_step(false)


# An animal put on its side: it lies on the ground, goes along it over a hill, and its arrows work.
func _on_its_side() -> void:
	v.terrain.brush(Vector2(30, 0), 8.0, 2.5)
	v.rebuild_terrain()
	dm.undo_commit()
	var kinds: Array = Models.list().map(func(x): return str(x["kind"])).filter(func(k): return k.to_lower().contains("cow") or k.to_lower().contains("horse"))
	var cow: int = v.add_prop(kinds[0] if not kinds.is_empty() else "chair", 18, 0, 0.7, 1.0)
	v.footing.put(cow)
	print("(on its side: %s)" % v.props[cow]["kind"])
	dm._inspect_object_set(cow, "rot", Vector3(0, 40, 90))
	_is("tipped over, it lies on the ground (%.2f)" % _gap(cow), absf(_gap(cow)) < 0.03)
	var turned: Vector3 = _node(cow).rotation
	# Along the ground by hand, up the hill and down again.
	for x in [22.0, 26.0, 30.0, 38.0]:
		dm.builder.sel = [{"t": "prop", "i": cow}]
		dm.builder._take_snapshot(dm.builder.sel)
		dm.builder._move_by(Vector2(x - float(v.props[cow]["x"]), 0), 0.0, Vector2.ZERO)
		_is("moved to %d it still lies on the ground (%.2f, ground %.2f)" % [x, _gap(cow), v.terrain.height_at(x, 0)], absf(_gap(cow)) < 0.03 and _node(cow).rotation.is_equal_approx(turned))
	# With the gizmo's arrows.
	for own in [false, true]:
		for i in 3:
			await _look([cow], own, 0.8)
			var axis: Vector3 = g.transform.basis[i].normalized()
			var at := _arrow(i)
			var from := _node(cow).global_position
			var way: Vector2 = (at - dm.camera.unproject_position(g.transform.origin)).normalized()
			await _move(at)
			await _button(true, at)
			for k in range(1, 9):
				await _move(at + way * k * 8)
			await _button(false, at)
			var by := _node(cow).global_position - from
			var name := "%s axes, arrow %d" % ["own" if own else "world", i]
			if absf(axis.y) > 0.9:
				_is("%s lifts it (%.2f)" % [name, by.y], by.y * axis.y > 0.15 and Vector2(by.x, by.z).length() < 0.05)
			else:
				_is("%s moves it along the ground (%.2f)" % [name, Vector2(by.x, by.z).length()], Vector2(by.x, by.z).length() > 0.15 and absf(_gap(cow)) < 0.03)
			_is("... as it lay", _node(cow).global_basis.orthonormalized().get_rotation_quaternion().angle_to(Quaternion.from_euler(turned)) < 0.01)
			await dm.undo_step(false)
	v.remove_prop(cow)
	v.terrain.clear()
	v.rebuild_terrain()


# A crate on a big ball: dragged by an arrow or by the flat square, it follows the curve from one side
# over the top to the other.
func _over_a_ball() -> void:
	var ball := MeshInstance3D.new()
	var shape := SphereMesh.new()
	shape.radius = 6.0
	shape.height = 12.0
	ball.mesh = shape
	v.add_child(ball)
	ball.position = Vector3(-20, 0, 0)
	var id: int = v.add_prop("crate", -23.9, 0, 0, 0.5, {}, 0, -1, 0.0)
	v.set_prop_h(id, 4.56)
	for own in [true, false]:
		for square in [false, true]:
			await _look([id], own, 0.9)
			dm.zoom = 16.0
			dm.focus = Vector3(-21, 4, 0)
			dm._update_camera()
			await _wait(3)
			var b: Basis = g.transform.basis.orthonormalized()
			var mid: Vector3 = g.transform.origin
			var at: Vector2 = dm.camera.unproject_position(mid + (b.z + b.x) * g._gizmo_scale * 0.4) if square else _arrow(0)
			var by: Vector2 = dm.camera.unproject_position(mid + Vector3(6, 0, 0)) - dm.camera.unproject_position(mid)
			var name := "over a ball, %s axes, %s" % ["own" if own else "world", "square" if square else "arrow"]
			await _move(at)
			await _button(true, at)
			_is("%s: grabbed" % name, g.editing and g._edit.plane == (5 if square else 1))
			var off := 0.0
			var p := Vector3.ZERO
			for k in range(1, 25):
				await _move(at + by * k / 24.0)
				p = _node(id).global_position
				off = maxf(off, absf(p.distance_to(ball.position) - 6.0))
			await _button(false, at + by)
			_is("%s: it stays on the ball (%.2f m off)" % [name, off], off < 0.2)
			_is("%s: it went over the top (to %.2f)" % [name, p.x + 20.0], p.x > -19.5)
			await dm.undo_step(false)
	v.remove_prop(id)
	ball.free()


# A sticker is dragged over a hill of the terrain and stays on it.
func _sticker_over_a_hill() -> void:
	v.terrain.brush(Vector2(30, 0), 8.0, 2.5)
	v.rebuild_terrain()
	var from := Vector2(25, 0)
	v.sticker_fx.add(v.Stickers.from_data({"t": "moss", "p": [from.x, v.terrain_y(from), from.y], "n": [0, 1, 0], "r": 0.0, "w": 1.0, "h": 1.0}))
	await _wait(10)
	dm._undo_forget()
	await _look([table], false, 0.9)
	dm.builder.sel = [{"t": "sticker", "i": v.stickers.size() - 1}]
	dm.zoom = 16.0
	dm.focus = Vector3(29, 1, 0)
	dm._update_camera()
	await _wait(3)
	var mid: Vector3 = g.transform.origin
	var at := _arrow(0)
	var by: Vector2 = dm.camera.unproject_position(mid + Vector3(9, 0, 0)) - dm.camera.unproject_position(mid)
	await _move(at)
	await _button(true, at)
	_is("a sticker on a hill: grabbed (%d there)" % v.stickers.size(), g.editing and g._edit.plane == 1)
	var off := 0.0
	var top := -INF
	var p: Vector3 = mid
	for k in range(1, 25):
		await _move(at + by * k / 24.0)
		if v.stickers.is_empty():
			break
		p = v.sticker_fx.world(v.stickers[-1]).origin
		off = maxf(off, absf(p.y - v.terrain.drawn_at(Vector2(p.x, p.z))))
		top = maxf(top, p.y)
	await _button(false, at + by)
	_is("a sticker on a hill: it stays on the ground (%.2f m off)" % off, off < 0.05)
	_is("a sticker on a hill: it went over the top (%.2f high, to %.2f)" % [top, p.x], top > mid.y + 0.7 and p.x > 32.0)
	await dm.undo_step(false)
	v.sticker_fx.clear()
	v.stickers.clear()
	v.terrain.clear()
	v.rebuild_terrain()


# How far the lowest point of its box is above the ground under it.
func _gap(id: int) -> float:
	return float(v.props[id]["h"]) + v.footing._lowest(v.props[id]) - v.footing._ground_of(v.props[id])


func _shots(folder: String) -> void:
	for id in [table, chair]:
		for own in [true, false]:
			await _look([id], own, 0.8)
			await _wait(10)
			get_viewport().get_texture().get_image().save_png("%s/%s-%s.png" % [folder, v.props[id]["kind"], "own" if own else "world"])


# ---------------- Hands ----------------

func _node(id: int) -> Node3D:
	return v.props[id]["node"]


func _on_parent() -> Transform3D:
	return _node(table).global_transform.affine_inverse() * _node(chest).global_transform


func _look(ids: Array, own: bool, pitch: float, off := Vector3.ZERO) -> void:
	g.own_axes = own
	dm.cam_pitch = pitch
	dm.cam_yaw = 0.0
	dm.zoom = 6.0
	dm.focus = Vector3(v.props[ids[0]]["x"], 0, v.props[ids[0]]["z"]) + off
	dm._update_camera()
	dm.builder.sel = ids.map(func(id): return {"t": "prop", "i": id})
	await _wait(3)


func _arrow(i: int) -> Vector2:
	return dm.camera.unproject_position(g.transform.origin + g.transform.basis[i].normalized() * g._gizmo_scale * (g.GIZMO_ARROW_OFFSET + 0.17))


var ring_at := 0.0


func _on_ring(i: int, a: float) -> Vector2:
	var b: Basis = g.transform.basis.orthonormalized()
	return dm.camera.unproject_position(g.transform.origin + (b[(i + 1) % 3] * cos(a) + b[(i + 2) % 3] * sin(a)) * g._gizmo_scale * g.GIZMO_CIRCLE_SIZE)


# A place on ring i where a click takes that ring.
func _ring(i: int) -> Vector2:
	for k in 48:
		var a := k * TAU / 48.0
		var p := _on_ring(i, a)
		var hit: bool = g._transform_gizmo_select(p)
		if hit and g._edit.mode == TURN and g._edit.plane == 1 + i:
			g._edit.mode = 0
			ring_at = a
			return p
	g._edit.mode = 0
	return Vector2.INF


func _is(what: String, ok: bool) -> void:
	print(("ok     " if ok else "WRONG  ") + what)
	if not ok:
		bad += 1


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


func _move(p: Vector2) -> void:
	Input.warp_mouse(p)
	var e := InputEventMouseMotion.new()
	e.position = p
	e.global_position = p
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) else 0
	Input.parse_input_event(e)
	await _wait(1)


func _button(down: bool, p: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = p
	e.global_position = p
	Input.parse_input_event(e)
	await _wait(2)
