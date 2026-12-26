extends ConfirmationDialog
# "Place surface": how a kind of object lies on floors, walls and ceilings, set by the GM. Pick the
# surface, then click the side of the object that goes on it, or turn it by hand with the rings.
# Save keeps it for everything that looks like that, in all scenes (resting.gd), and lays the one
# that was picked accordingly.
# Opened from the Object tool, the Item tool and Selection (dm_mode.gd open_place_surface).

const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const Resting := preload("res://resting.gd")
const ObjectFigure := preload("res://object_figure.gd")
const GameWindow := preload("res://game_window.gd")
const TIPS := {"floor": "How it lies on floors and the ground, and on top of other things.", "wall": "How it lies on walls.",
	"ceiling": "How it hangs from ceilings."}

var dm                         # dm_mode.gd
var kind := ""
var surface := "floor"
var draft := {}                # surface -> [turn, lift]: as it would be saved
var picked := []               # what is laid anew on Save: [object's number] of the scene, or a laid item's

var _tabs := {}
var _port: SubViewport
var _camera: Camera3D
var _box: SubViewportContainer
var _thing: Node3D             # the object
var _hand: Node3D              # what the gizmo holds
var _gizmo
var _plate: MeshInstance3D
var _mark: MeshInstance3D      # the side under the mouse
var _pts := PackedVector3Array()
var _sides: Array = []
var _big := 1.0
var _yaw := 0.5
var _pitch := 0.35
var _far := 3.0
var _drag := 0
var _from = null               # where the left button went down beside the gizmo
var _turning := false
var _lift: SpinBox
var _note: Label
var _forget: Button
var _filling := false


func _init() -> void:
	title = "Place surface"
	ok_button_text = "Save"
	exclusive = false
	var all := VBoxContainer.new()
	add_child(all)
	var row := HBoxContainer.new()
	all.add_child(row)
	var group := ButtonGroup.new()
	for s in Resting.SURFACES:
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = group
		b.text = s.capitalize()
		b.tooltip_text = TIPS[s]
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for state in ["pressed", "hover_pressed"]:  # (blue like the other switches of the GM's windows)
			var box := StyleBoxFlat.new()
			box.bg_color = Color(0.2, 0.42, 0.72)
			box.set_corner_radius_all(3)
			box.set_content_margin_all(5)
			b.add_theme_stylebox_override(state, box)
		b.pressed.connect(show_surface.bind(s))
		row.add_child(b)
		_tabs[s] = b
	_box = SubViewportContainer.new()
	_box.stretch = true
	_box.custom_minimum_size = Vector2(300, 220)
	_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_box.gui_input.connect(_on_input)
	_box.mouse_exited.connect(func(): _hover({}))
	all.add_child(_box)
	_port = SubViewport.new()
	_port.own_world_3d = true
	_port.gui_disable_input = true  # (_on_input tells who gets what)
	_port.msaa_3d = Viewport.MSAA_2X
	_port.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_box.add_child(_port)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.17, 0.2)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.6
	_camera = Camera3D.new()
	_camera.environment = env
	_camera.fov = 35.0
	_port.add_child(_camera)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.7, 0)
	_port.add_child(sun)
	_plate = _mesh(Color(0.42, 0.5, 0.62, 0.75))
	_plate.mesh = PlaneMesh.new()
	_mark = _mesh(Color(1.0, 0.85, 0.2, 0.55))
	_mark.material_override.no_depth_test = true
	_hand = Node3D.new()
	_port.add_child(_hand)
	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size.x = 300
	all.add_child(_note)
	var low := HFlowContainer.new()
	all.add_child(low)
	var l := Label.new()
	l.text = "Off the surface"
	low.add_child(l)
	_lift = SpinBox.new()
	_lift.step = 0.01
	_lift.custom_arrow_step = 0.05
	_lift.allow_greater = true
	_lift.allow_lesser = true
	_lift.suffix = "m"
	_lift.tooltip_text = "How far it stays away from the surface. 0 = touching, below 0 = stuck in it. For its own size; bigger ones that much more."
	_lift.value_changed.connect(func(v: float):
		if not _filling:
			_change(_now()[0], v / Models.SQUARE))
	low.add_child(_lift)
	_forget = Button.new()
	_forget.text = "As before"
	_forget.focus_mode = Control.FOCUS_NONE
	_forget.tooltip_text = "Forgets what was set for this surface."
	_forget.pressed.connect(func():
		draft.erase(surface)
		_show())
	low.add_child(_forget)
	confirmed.connect(_save)


func _mesh(color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	_port.add_child(mi)
	return mi


# ids: the objects that are picked and look like this (numbers in view.props), laid anew on Save.
func open(of: String, ids: Array, at := "") -> void:
	kind = of
	picked = ids
	title = "Place surface: " + (ObjectFigure.label(kind))
	draft = {}
	for s in dm.view.resting.list.get(kind, {}):
		draft[s] = Resting.read(dm.view.resting.list[kind], s)
	if _thing != null:
		_thing.free()
	_thing = Models.instance(kind) if Models.is_kind(kind) else Props.build(kind, {}, func(spec, local): return dm.view.material_for(spec, local))
	_port.add_child(_thing)
	_pts = Resting.corners(_thing)
	_sides = Resting.flat_sides(_pts)
	var box := AABB(_pts[0], Vector3.ZERO) if not _pts.is_empty() else AABB(Vector3.ZERO, Vector3.ONE)
	for p in _pts:
		box = box.expand(p)
	_big = maxf(box.size.length(), 0.01)
	(_plate.mesh as PlaneMesh).size = Vector2.ONE * _big * 2.0
	if _gizmo == null:
		var gz = load("res://addons/gizmo3d/gizmo3D.gd")
		if gz != null:
			_gizmo = gz.new()
			_gizmo.mode = 3  # move and turn
			_gizmo.show_selection_box = false
			_gizmo.use_local_space = false
			_gizmo.rotate_snap = 15.0
			_gizmo.translate_snap = 0.01
			_gizmo.set_process_unhandled_input(false)
			_port.add_child(_gizmo)
			_gizmo.select(_hand)
			_gizmo.transform_changed.connect(_on_gizmo)
			_gizmo.transform_end.connect(func(_m):
				_turning = false
				_show())
	_far = _big * 2.6
	_drag = 0
	show_surface(at if at != "" else surface)
	GameWindow.popup_kept(self, "gm.place_surface", Vector2i(520, 560))


func show_surface(s: String) -> void:
	surface = s
	(_tabs[s] as Button).set_pressed_no_signal(true)
	_yaw = 0.5
	_pitch = -0.35 if s == "ceiling" else 0.35
	_show()


# What counts for this surface now: its own, else that of the first one that is set, else as always.
func _now() -> Array:
	if draft.has(surface):
		return draft[surface]
	for s in Resting.SURFACES:
		if draft.has(s):
			return draft[s]
	return Resting.usual(kind, surface)


func _change(turn: Basis, lift: float) -> void:
	draft[surface] = [turn.orthonormalized(), lift]
	_show()


func _show() -> void:
	var how := _now()
	var n := Resting.normal_of(surface)
	var at := Resting.place(_pts, how, Vector3.ZERO, n)
	_thing.transform = Transform3D(at["turn"], at["pos"])
	_plate.basis = Resting.frame(n)
	if not _turning:
		_hand.transform = Transform3D(at["turn"], _middle())
	if _gizmo != null:
		_gizmo.move_axes = 4 if surface == "wall" else 2  # only away from the surface
	_mark.visible = false
	_filling = true
	_lift.value = float(how[1]) * Models.SQUARE
	_filling = false
	for s in _tabs:
		(_tabs[s] as Button).text = s.capitalize() + (" ✓" if draft.has(s) else "")
	_forget.disabled = not draft.has(surface)
	_note.text = "Click the side that goes on the %s, or turn it with the rings (Alt: no steps). Drag beside it: look around. Wheel: zoom." % surface
	if not draft.has(surface):
		var other: Array = Resting.SURFACES.filter(func(s): return draft.has(s))
		_note.text += "\nNothing set for %ss: it lies %s." % [surface, "as on a %s" % other[0] if not other.is_empty() else "as always"]


func _middle() -> Vector3:
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	for p in _pts:
		var q := _thing.transform * p
		lo = lo.min(q)
		hi = hi.max(q)
	return (lo + hi) / 2.0 if not _pts.is_empty() else Vector3.ZERO


func _process(_delta: float) -> void:
	if not visible or _thing == null:
		return
	var mid := Resting.normal_of(surface) * _big * 0.25
	_camera.position = mid + Basis.from_euler(Vector3(-_pitch, _yaw, 0)) * Vector3(0, 0, _far)
	_camera.rotation = Vector3(-_pitch, _yaw, 0)
	_camera.near = maxf(_far * 0.02, 0.005)
	_camera.far = _far * 4.0 + _big * 4.0
	if _gizmo != null:
		_gizmo._snapping = not Input.is_action_pressed("no_snap")


# The gizmo first, then the sides, else the view.
func _on_input(e: InputEvent) -> void:
	_box.accept_event()
	if e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		_far = clampf(_far * (0.9 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.9), _big * 0.3, _big * 20.0)
		return
	if _gizmo != null and _drag == 0:
		var held: bool = _gizmo.editing
		_gizmo._unhandled_input(e)
		if held or _gizmo.editing:
			_mark.visible = false
			return
	if e is InputEventMouseButton:
		if e.pressed and _drag == 0:
			_drag = e.button_index
			_from = e.position if e.button_index == MOUSE_BUTTON_LEFT else null
		elif not e.pressed and e.button_index == _drag:
			_drag = 0
			if _from != null:
				lay_on(side_at(e.position))
	elif e is InputEventMouseMotion:
		if _drag != 0:
			if _from != null and e.position.distance_to(_from) < 5.0:
				return
			_from = null
			_yaw -= e.relative.x * 0.01
			_pitch = clampf(_pitch + e.relative.y * 0.01, -1.5, 1.5)
		else:
			_hover({} if _gizmo != null and _gizmo.hovering else side_at(e.position))


# The side of the object seen there, or {}.
func side_at(screen: Vector2) -> Dictionary:
	var into := _thing.transform.affine_inverse()
	var from := into * _camera.project_ray_origin(screen)
	var dir := (into.basis * _camera.project_ray_normal(screen)).normalized()
	for s in _sides:
		if (s["n"] as Vector3).dot(dir) >= 0.0:
			continue
		var t: PackedVector3Array = s["tris"]
		for i in range(0, t.size(), 3):
			if Geometry3D.ray_intersects_triangle(from, dir, t[i], t[i + 1], t[i + 2]) != null:
				return s
	return {}


func _hover(s: Dictionary) -> void:
	_mark.visible = not s.is_empty()
	if s.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = s["tris"]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mark.mesh = mesh
	_mark.transform = _thing.transform


# That side goes on the surface, by the shortest turn from how it lies now.
func lay_on(s: Dictionary) -> void:
	if s.is_empty():
		return
	var turn: Basis = _now()[0]
	var out: Vector3 = (turn * (s["n"] as Vector3)).normalized()
	var by := Basis(Vector3.RIGHT, PI) if out.y > 0.9999 else Basis() if out.y < -0.9999 else Basis(Quaternion(out, Vector3.DOWN))
	_change(by * turn, 0.0)


func _on_gizmo(m, _value) -> void:
	_turning = true
	var f := Resting.frame(Resting.normal_of(surface))
	var how := _now()
	if m == _gizmo.TransformMode.ROTATE:
		_change(f.inverse() * _hand.basis.orthonormalized(), how[1])
	else:
		# (as far as the hand is from where the object's middle would be without a lift)
		_change(how[0], float(how[1]) + (_hand.position - _middle()).dot(Resting.normal_of(surface)))


func _save() -> void:
	var set := {}
	for s in draft:
		set[s] = Resting.written(draft[s][0], draft[s][1])
	var before: Dictionary = dm.view.resting.list.get(kind, {})
	if set == before:
		return
	dm.view.resting.on_message({"kinds": {kind: set}})  # (the rules bot's answer says the same)
	dm.send.call({"type": "resting-set", "kind": kind, "set": set})
	dm.lay_again(picked.filter(func(id): return dm.view.props.has(id) and dm.view.props[id]["kind"] == kind))
	dm._status("%s: saved for every one placed from now on%s." % [title.trim_prefix("Place surface: "), ", and the picked one lies like that" if not picked.is_empty() else ""])
