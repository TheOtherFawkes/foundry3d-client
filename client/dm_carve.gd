extends Node3D
# The GM's Carve tool: caves dug out of solid rock (carved.gd). Hold left to dig, right to
# fill up again. On the build level it makes passages with a floor one can walk on; where
# one points it digs into whatever rock is under the mouse. A stroke is made of dabs, a few
# per frame, so that the mouse never waits; all of them are done when the button is let go.

const Models := preload("res://models.gd")
const DIG := 0
const SMOOTH := 1
const OPENING := 2
const OFTEN := 0.15             # seconds between two dabs in one spot
const BUDGET := 7000            # µs per frame

var dm
var view
var does: OptionButton
var where: OptionButton
var width: SpinBox
var height: SpinBox
var rough: SpinBox
var _mark: MeshInstance3D       # what a click changes
var _last = null                # Vector3: where the last dab went
var _wait := 0.0
var _todo: Array = []           # dabs: [Vector3, right button]
var _opened := false            # an opening is one per click
var _box := Rect2()             # what the stroke has changed


func setup(owner_dm) -> void:
	dm = owner_dm
	view = dm.view
	_mark = MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radial_segments = 32
	ball.rings = 16
	ball.radius = 1.0
	ball.height = 2.0
	_mark.mesh = ball
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.35, 0.65, 1.0, 0.28)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.no_depth_test = true
	m.render_priority = 120
	_mark.material_override = m
	_mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mark.set_meta("dm_mark", true)
	_mark.visible = false
	add_child(_mark)
	dm.look_changed.connect(_on_look)


func build(part: Node) -> void:
	var b = dm.builder
	does = b._options(b._row(part, "Does"), ["Dig / fill", "Smooth", "Opening"])
	does.tooltip_text = "Dig / fill: hold left to dig, right to fill with rock again.\nSmooth: rubs bumps and steps away.\nOpening: click where the cave meets the outside, a room or the open air: the rock is gone there. Right click closes it."
	does.item_selected.connect(func(_i): dm._set_tool("carve"))
	where = b._options(b._row(part, "Digs"), ["On the build level", "Where you point"])
	where.tooltip_text = "On the build level: passages with a floor to walk on, at the build height.\nWhere you point: into the rock under the mouse, for niches, pits, ledges and higher ceilings."
	where.item_selected.connect(func(_i): dm._set_tool("carve"))
	width = b._spin(b._row(part, "Width (m)"), 0.5, 40.0, 0.5, 4.5)
	width.tooltip_text = "How wide a click digs, fills, smooths or opens, in metres. Below about 1.5 m nobody fits through."
	height = b._spin(b._row(part, "Height (m)"), 0.5, 40.0, 0.5, 3.5)
	height.tooltip_text = "How high the ceiling is in the middle of what is dug."
	rough = b._spin(b._row(part, "Roughness (m)"), 0.0, 5.0, 0.1, 0.5)
	rough.tooltip_text = "How uneven walls, ceiling and floor come out. 0: smooth."
	dm._look_button(b._row(part, ""), "cave", "Cave walls")
	dm._look_button(b._row(part, ""), "cave_floor", "Cave floor")


# Shows the settings that count now (dm_builder.gd _show_parts).
func show_parts() -> void:
	var digs := does.selected == DIG
	where.get_parent().visible = digs
	height.get_parent().visible = digs and where.selected == 0
	rough.get_parent().visible = digs


func state() -> Array:
	return [does.selected, where.selected]


func help() -> String:
	return "Caves in solid rock. Hold left and drag to dig, right to fill up again; passages at other build heights can cross over each other, and digging at a slowly changing height makes a slope. Opening cuts the rock away where the cave meets the outside. The textures are those of all carved caves in the scene."


func label(right: bool) -> String:
	return ["Fill Cave" if right else "Dig Cave", "Smooth Cave", "Close Opening" if right else "Open Cave"][does.selected]


# The scene's own textures show on the buttons.
func sync_look() -> void:
	if view.rock.is_empty():
		return
	dm.looks["cave"] = view.rock.w.duplicate()
	dm.looks["cave_floor"] = view.rock.f.duplicate()
	dm._show_look("cave")
	dm._show_look("cave_floor")


func _on_look(slot: String) -> void:
	if slot in ["cave", "cave_floor"] and not view.rock.is_empty():
		dm.undo_mark("Change cave texture")
		view.rock.set_looks(dm._new_spec("cave"), dm._new_spec("cave_floor"))
		dm.undo_commit()


# ---------------- Digging ----------------

func _r() -> float:
	return width.value / 2.0 / Models.SQUARE


func _on_level() -> bool:
	return does.selected == DIG and where.selected == 0


# Where the mouse is: on the build level, or on the rock (else the ground) under it.
func _point(screen: Vector2, right: bool):
	if _on_level():
		return dm._ground_point(screen)
	var hit: Dictionary = view.rock.ray(dm.camera.project_ray_origin(screen), dm.camera.project_ray_normal(screen))
	if hit.is_empty():
		return _ground(screen) if does.selected == DIG and not right else null
	if does.selected == DIG:  # (a bite out of the surface, or a lump on it)
		return hit["position"] + hit["normal"] * _r() * (-0.8 if right else 0.8)
	return hit["position"]


# What the mouse meets first where nothing is dug yet: the terrain, or the build level's plane when one works higher up.
func _ground(screen: Vector2):
	var hill = dm._terrain_point(screen)
	var flat = dm._ground_point(screen)
	if hill == null or flat == null:
		return flat if hill == null else hill
	if view.edit_level <= 0.0:
		return hill
	var eye: Vector3 = dm.camera.project_ray_origin(screen)
	return hill if eye.distance_to(hill) < eye.distance_to(flat) else flat


func press() -> void:
	_last = null
	_wait = 0.0
	_todo = []
	_opened = false
	_box = Rect2()


# Every frame while a button is held.
func stroke(screen: Vector2, right: bool, delta: float) -> void:
	_wait -= delta
	var p = _point(screen, right)
	if p != null:
		if does.selected == OPENING:
			if not _opened:
				_opened = true
				_open_at(p, right)
			return
		var step := maxf(_r() * 0.4, 0.1)
		if _last == null:
			if view.rock.is_empty() and does.selected == DIG and not right:
				view.rock.set_looks(dm._new_spec("cave"), dm._new_spec("cave_floor"))
			_add(p, right)
		elif p.distance_to(_last) > step:
			var from: Vector3 = _last
			var n := ceili(from.distance_to(p) / step)
			for i in range(1, n + 1):
				_add(from.lerp(p, float(i) / n), right)
		elif _wait <= 0.0 and not _on_level():
			_add(p, right)  # (it goes on into the rock as long as one holds)
	_work(BUDGET)


func _add(p: Vector3, right: bool) -> void:
	_todo.append([p, right])
	_last = p
	_wait = OFTEN


func _work(budget: int) -> void:
	var t := Time.get_ticks_usec()
	var i := 0
	while i < _todo.size() and (budget < 0 or i == 0 or Time.get_ticks_usec() - t < budget):
		var p: Vector3 = _todo[i][0]
		var r := _r()
		var h := height.value / Models.SQUARE if _on_level() else 0.0
		var uneven := rough.value / Models.SQUARE
		if does.selected == SMOOTH:
			view.rock.smooth(p, r)
		elif _todo[i][1]:
			view.rock.fill(p, r, h, uneven)
		else:
			view.rock.dig(p, r, h, uneven)
		var box := Rect2(p.x, p.z, 0, 0).grow(r + uneven + 1.0)
		_box = box if _box.size == Vector2.ZERO else _box.merge(box)
		i += 1
	_todo = _todo.slice(i)


func _open_at(p: Vector3, right: bool) -> void:
	if right:
		dm._status("Closed that opening." if view.rock.take_open(p) else "There is no opening at that spot.")
	else:
		var n: Vector3 = view.rock.normal(p)
		var into := Vector2(n.x, n.z).normalized()
		var foot := Vector2(p.x, p.z) + into * 0.4
		var y: float = view.rock.near(foot, p.y, 2.0)
		if y > -INF and n.y > -0.8:  # as high as whoever walks there
			var free := maxf(_r() - 0.45, 0.0)
			p.y = clampf(p.y, y + 0.72 - free, y + 0.72 + free)
		view.rock.add_open(p, _r())
		var text := "Opened the rock there."
		if y > -INF and n.y > -0.8:
			_drop = false
			if _walks(p, y):
				text += " One can walk through."
			elif _drop:
				text += " Nobody can walk through: there is a gap or a big step between the cave's floor and the floor outside. Dig closer to it, or lay a floor there."
			else:
				text += " Nobody can walk through: it is too narrow, or something is in the way outside."
		dm._status(text)


# Whether a player's body gets from the cave out through a new opening round p, and in again.
func _walks(p: Vector3, y: float) -> bool:
	for i in 16:
		var d := Vector2.from_angle(TAU * i / 16.0)
		var a := Vector2(p.x, p.z) - d * (_r() * 0.3 + 0.5)
		var b := Vector2(p.x, p.z) + d * (_r() * 0.3 + 1.0)
		if view.rock.inside(a, y) and not view.rock.inside(b, y) and _walk(a, b, y) and _walk(b, a, y):
			return true
	return false


var _drop := false             # _walk() came to a gap or step between the floors


func _walk(a: Vector2, b: Vector2, y: float) -> bool:
	var q := Vector3(a.x, view.ground_at(a, y), a.y)
	if absf(q.y - y) > 1.0:  # (nothing there at that height)
		_drop = true
		return false
	for i in 80:
		var d := b - Vector2(q.x, q.z)
		if d.length() < 0.15:
			return true
		d = d.limit_length(0.08)
		q = view.slide_move(q, Vector3(d.x, 0, d.y), 0.25)
		var g: float = view.ground_at(Vector2(q.x, q.z), q.y)
		if absf(g - q.y) > view.STEP_UP + 0.01:
			_drop = true
			return false
		q.y = g
	return false


func stroke_end() -> void:
	_work(-1)
	if _box.size != Vector2.ZERO:
		view.rock_changed(_box)
	press()


# ---------------- What a click changes ----------------

func _process(_delta: float) -> void:
	if dm == null or does == null:
		return
	var on: bool = dm.active and dm.edit_mode and dm.tool == "carve" and dm.stamp == null and dm.orbit_button == 0 \
			and get_viewport().gui_get_hovered_control() == null
	var p = _point(get_viewport().get_mouse_position(), dm.painting == 2) if on else null
	_mark.visible = p != null
	if p != null:
		var h: float = height.value / Models.SQUARE if _on_level() else _r()
		_mark.position = p
		_mark.scale = Vector3(_r(), h, _r())
