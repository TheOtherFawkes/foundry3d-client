extends Control
# The camera of the character editor (V, and the GM's "Change look..."): it circles
# the character being dressed. It covers the part of the screen no window covers, so
# dragging a slider or a window never moves it. The same buttons as the GM's camera and
# most editors: drag = turn and tilt, right drag (or Shift) = move, wheel = zoom.
#
# It stays inside the room: walls, ceilings, doors, terrain and big objects bring it
# closer, the ground stops it from tilting further down. Where that would be too close
# to see the whole character, it keeps its distance and what stands between is not drawn
# on this computer (it still casts its shadow, so the light doesn't change).

const Avatar := preload("res://avatar.gd")
const MARGIN := 0.12          # kept free around the camera
const BIG := 0.5              # two sides at least this long: it stops the camera. Smaller things are only hidden
const FACE := 0.35            # the Face tab: this part of the distance that shows the whole body
const NEAREST := 0.25
const FARTHEST := 8.0
const IN_SPEED := 12.0        # squares per second: walls are followed at once, a pillar passing by is a short glide
const OUT_SPEED := 5.0

var _object := ""              # the object last looked at, if it is one
var main                      # main.gd
var who: Node3D               # the avatar it looks at; null = off

# What the player asks for ...
var yaw := 0.0
var pitch := 0.0
var want := 2.0               # distance
var offset := Vector3.ZERO    # what it looks at, from the middle of the body
# ... and what is shown, a moment behind.
var _yaw := 0.0
var _pitch := 0.0
var _offset := Vector3.ZERO
var _dist := 2.0

var _tall := 1.2
var _wide := 0.8
var _need := 1.5              # from this far the whole character is in view
var _face := false
var _drag := 0                # the mouse button held
var _pan := false
var _hidden := {}             # GeometryInstance3D -> true: not drawn at the moment
var _key: Array = []          # what the last look around was made for
var _key_age := 0.0
var _seen := {}               # its result: focus, pitch, room


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	process_priority = 100    # after everything else that places the camera
	visible = false


# ---------------- On and off ----------------

func _wanted() -> Node3D:
	if not main.look_editor.is_open():
		return null
	if main.preview != null:
		return main.preview
	if not main.npc_edit.is_empty() and main.enemies.has(main.npc_edit[0]):
		return main.enemies[main.npc_edit[0]]["node"]
	return null


func _process(delta: float) -> void:
	var w := _wanted()
	if w == null:
		stop()
		return
	if main.view.batch.on:
		main.view.batch.set_on(false)  # single walls are looked at and hidden here
	_arrange()
	_measure(w)
	if w != who:
		who = w
		reset(true)
	var object := str(who.last_look.get("obj", "")) if who.last_look is Dictionary else ""
	if object != _object and object != "":
		reset(false)  # another object: it may be far bigger or smaller
	_object = object
	if main.look_editor.face_view != _face:
		reset(false)
	_place(delta)


# Back to the front of the character, all of it in view (on the Face tab: the face).
func reset(at_once := false) -> void:
	if who == null:
		return
	_face = main.look_editor.face_view
	pitch = 0.1
	want = _need * (FACE if _face else 1.2)
	offset = Vector3(0, float(who.eye_height()) - _tall / 2.0, 0) if _face else Vector3.ZERO
	# From the front. With a wall right in front of it our own character turns to where
	# there is room (only the one shown in the editor: nobody else sees it turn), a
	# creature stays as it stands and is seen a little from the side.
	var mine: bool = who == main.preview and main.riding.mine().is_empty()  # (on a seat we stay as we sit)
	if mine:
		who.rotation.y = main.token.rotation.y
	if mine and main._travels():
		who.rotation.y = main._path_point()[2]  # it goes on walking along the road
		mine = false
	yaw = who.global_rotation.y + PI
	for turn in ([0.0, 0.8, -0.8, 1.6, -1.6, 2.4, -2.4, PI] if mine else [0.0, 0.5, -0.5, 1.0, -1.0]):
		if _room(_middle(), yaw + turn, pitch, _need)[0] >= _need - 0.01:
			yaw += turn
			if mine:
				who.rotation.y += turn
			break
	_yaw = yaw + wrapf(_yaw - yaw, -PI, PI)  # the short way round
	if at_once:
		_yaw = yaw
		_pitch = pitch
		_offset = offset
		_dist = want
	_key = []


func stop() -> void:
	if who == null and not visible:
		return
	who = null
	visible = false
	main.view.batch.set_on(true)
	_drag = 0
	_hide({})
	main.camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	if main.joined:
		if main.is_dm and not main.possessing:
			main.dm._update_camera()
		else:
			main._update_camera()


# ---------------- The mouse ----------------

func _gui_input(event: InputEvent) -> void:
	if who == null:
		return
	if event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
			if event.pressed and _drag == 0:
				_drag = event.button_index
				_pan = event.button_index == MOUSE_BUTTON_RIGHT or event.shift_pressed
				get_viewport().gui_release_focus()
			elif not event.pressed and event.button_index == _drag:
				_drag = 0
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			# From where it is, not from what a wall keeps it from.
			want = zoomed(minf(want, _dist + 0.05), event.button_index)
		accept_event()
	elif event is InputEventMouseMotion and _drag != 0:
		var cam: Camera3D = main.camera
		if _pan:
			# What is under the mouse stays under it.
			var per_px := 2.0 * _dist * tan(deg_to_rad(cam.fov) / 2.0) / maxf(get_viewport_rect().size.y, 1.0)
			offset = in_reach(offset + (cam.global_basis.y * event.relative.y - cam.global_basis.x * event.relative.x) * per_px, _tall, _wide)
		else:
			var by := turn_of(main, event.relative)
			yaw += by.x
			pitch = clampf(pitch + by.y, -1.35, 1.5)
		accept_event()


# ---- the same for the figure in the Character window (figure_view.gd) ----

# How far a drag turns (x) and tilts (y) the view.
static func turn_of(m, by: Vector2) -> Vector2:
	var speed: float = m.dm.ORBIT_SPEED * float(m.settings.value("gm_orbit_speed"))
	return Vector2(-by.x, -by.y if bool(m.settings.value("gm_invert_orbit")) else by.y) * speed


static func zoomed(far: float, button: int) -> float:
	return clampf(far * (0.9 if button == MOUSE_BUTTON_WHEEL_UP else 1.1), NEAREST, maxf(FARTHEST, far))


# Anywhere on the body and just around it.
static func in_reach(o: Vector3, tall: float, wide: float) -> Vector3:
	var side := Vector2(o.x, o.z).limit_length(maxf(wide, tall * 0.6) * 0.75)
	return Vector3(side.x, clampf(o.y, -tall * 0.5, tall * 0.65), side.y)


# ---------------- Where it stands ----------------

# Lies over the free part of the screen, and shifts the picture there: the character
# is in the middle of what can be seen, without moving the camera sideways.
func _arrange() -> void:
	var screen := get_viewport_rect().size
	var left := 0.0
	var right := screen.x
	var top := 0.0
	var bottom := screen.y
	var over: Array = [main.look_editor.panel]
	if main.preview == null or main.look_then.is_valid():
		for side in ["left", "right"]:
			over.append(main.panels.docks[side])
			over.append(main.panels.slot_cols[side])
		left = float(main.panels.margins.get("left", 0.0))
		top = float(main.panels.margins.get("top", 0.0))
		bottom -= float(main.panels.margins.get("bottom", 0.0))
	for c in over:
		if not (c as Control).is_visible_in_tree():
			continue
		var r: Rect2 = c.get_global_rect()
		if r.get_center().x < screen.x / 2.0:
			left = maxf(left, r.end.x)
		else:
			right = minf(right, r.position.x)
	if right - left < screen.x * 0.15:
		left = 0.0
		right = screen.x
	position = Vector2(left, top)
	size = Vector2(right - left, maxf(bottom - top, 1.0))
	visible = true
	var cam: Camera3D = main.camera
	var high := 2.0 * cam.near * tan(deg_to_rad(cam.fov) / 2.0)
	var aside := ((left + right) / 2.0 - screen.x / 2.0) / screen.y * high
	cam.set_frustum(high, Vector2(-aside, 0), cam.near, cam.far)


# How wide and tall a character is.
static func extent(a: Node3D) -> Vector2:
	if a.model == null:
		return Vector2(0.8, 1.2)
	if a.is_object():
		var box: AABB = a.body_box()
		return Vector2(maxf(box.size.x, box.size.z) * a.scale.x, maxf(box.end.y * a.scale.y, 0.2))
	var tall := maxf((a.model.position.y + float(a.Eyes.of(a.model)["top"]) * a.model.scale.y) * a.scale.y, 0.2)
	return Vector2(tall * (maxf(a.model.aspect, 0.3) if a.model is Avatar.Flat else 0.7), tall)


func _measure(a: Node3D) -> void:
	var has := extent(a)
	_tall = has.y
	_wide = has.x
	var half := tan(deg_to_rad(main.camera.fov) / 2.0)
	var screen := get_viewport_rect().size.y
	_need = maxf(_tall / (size.y / screen), _wide / (size.x / screen)) * 1.1 / (2.0 * half) + 0.15


func _middle() -> Vector3:
	return who.global_position + Vector3(0, _tall / 2.0, 0)


static func _back(y: float, p: float) -> Vector3:
	return Vector3(sin(y) * cos(p), sin(p), cos(y) * cos(p))


func _place(delta: float) -> void:
	var k := 1.0 - exp(-18.0 * delta)
	_yaw = lerpf(_yaw, yaw, k)
	_offset = _offset.lerp(offset, k)
	_pitch = lerpf(_pitch, pitch, k)
	_key_age += delta
	var key := [_yaw, _pitch, _offset, want, _need, who.global_position]
	var same := key == _key and _key_age < 0.25  # looked again now and then: doors move
	if not same:
		_key = key
		_key_age = 0.0
		_seen = _look_around()
	var room: float = _seen["room"]
	# Close to a wall it would be inside the character: there it stays where the whole
	# body is in view, and what is between them is hidden.
	var goal := minf(want, room)
	var tight: bool = room < minf(want, _need) and not _seen["ground"]
	if tight:
		goal = minf(want, _need)
	var before := _dist
	_dist = maxf(goal, _dist - IN_SPEED * delta) if goal < _dist else minf(goal, _dist + OUT_SPEED * delta)
	if float(_seen["pitch"]) > _pitch:  # the ground stopped it: it goes on from there
		_pitch = _seen["pitch"]
		pitch = maxf(pitch, _pitch)
	if same and before == _dist:
		return
	var cam: Camera3D = main.camera
	cam.global_position = (_seen["focus"] as Vector3) + _back(_yaw, _pitch) * _dist
	cam.global_rotation = Vector3(-_pitch, _yaw, 0)
	_hide(_between(cam.global_position, tight or _dist > room + 0.01))


# {focus, pitch, room, ground}: what it can look at, how far down it can tilt, and how
# far back it can go from there.
func _look_around() -> Dictionary:
	var mid := _middle()
	var focus := mid + _offset
	if _offset.length() > 0.01:
		var free := _nearest(mid, focus)
		if not free.is_empty():
			focus = mid + _offset.normalized() * maxf(float(free["d"]) - MARGIN, 0.0)
	var p := _pitch
	var r := _room(focus, _yaw, p, want)
	if r[1]:
		var low := p
		var high := 1.4
		var over := _room(focus, _yaw, high, want)
		if not over[1]:
			for i in 10:
				var m := (low + high) / 2.0
				var at := _room(focus, _yaw, m, want)
				if at[1]:
					low = m
				else:
					high = m
					over = at
			p = high
			r = over
	return {"focus": focus, "pitch": p, "room": r[0], "ground": r[1]}


# [how far back from focus there is room (up to `far`), is it the ground that ends it]
func _room(focus: Vector3, y: float, p: float, far: float) -> Array:
	var back := _back(y, p)
	var b := Basis.from_euler(Vector3(-p, y, 0))
	var best := far
	var ground := false
	for o in [Vector3.ZERO, b.x, -b.x, b.y, -b.y]:
		var to: Vector3 = focus + back * (far + MARGIN) + o * MARGIN
		var h := _nearest(focus, to)
		if not h.is_empty() and float(h["d"]) - MARGIN < best:
			best = maxf(float(h["d"]) - MARGIN, 0.0)
			ground = h["up"]
	return [best, ground]


# How far a camera can go on the straight way between two points (also death_scene.gd).
func free_way(from: Vector3, to: Vector3) -> float:
	var far := from.distance_to(to)
	var dir := (to - from) / maxf(far, 0.001)
	var x := dir.cross(Vector3.RIGHT if absf(dir.x) < 0.7 else Vector3.UP).normalized()
	var best := far
	for o in [Vector3.ZERO, x, -x, dir.cross(x), -dir.cross(x)]:
		var h := _nearest(from, to + (dir + o) * MARGIN)
		if not h.is_empty():
			best = minf(best, maxf(float(h["d"]) - MARGIN, 0.0))
	return best


# ---------------- What is in the way ----------------

# The scene's meshes the line meets: [{d, y, node, up (a floor or the ground), big}]
func _hits(from: Vector3, to: Vector3) -> Array:
	var out: Array = []
	var view: Node3D = main.view
	var far := from.distance_to(to)
	if far < 0.001:
		return out
	var dir := (to - from) / far
	for id in RenderingServer.instances_cull_ray(from, to, view.get_world_3d().scenario):
		var mi := instance_from_id(id) as MeshInstance3D
		# ("batched": a piece of a kit wall, drawn together with others)
		if mi == null or mi.mesh == null or not view.is_ancestor_of(mi) or not mi.is_visible_in_tree() \
				or mi.has_meta("dm_mark") or mi.has_meta("no_pick") or (mi.layers & main.camera.cull_mask == 0 and not mi.has_meta("batched")):
			continue
		var xf := mi.global_transform
		var box := xf * mi.get_aabb()
		if box.intersects_segment(from, to) == null:
			continue
		var tm: TriangleMesh = view._tri_mesh(mi.mesh)
		if tm == null:
			continue
		var inv := xf.affine_inverse()
		var r := tm.intersect_ray(inv * from, inv.basis * dir)
		if r.is_empty():
			continue
		var at: Vector3 = xf * (r["position"] as Vector3)
		var d := from.distance_to(at)
		if d > far:
			continue
		var n: Vector3 = (xf.basis.inverse().transposed() * (r["normal"] as Vector3)).normalized()
		if n.dot(dir) > 0.0:
			n = -n
		var sides := [box.size.x, box.size.y, box.size.z]
		sides.sort()
		out.append({"d": d, "y": at.y, "node": mi, "up": n.y > 0.6, "big": sides[1] >= BIG})
	return out


func _nearest(from: Vector3, to: Vector3) -> Dictionary:
	var best := {}
	for h in _hits(from, to):
		if h["big"] and (best.is_empty() or h["d"] < best["d"]):
			best = h
	return best


# What the character stands on, which is never hidden (a ceiling seen from above also faces up).
func _floor(h: Dictionary) -> bool:
	return h["up"] and float(h["y"]) < who.global_position.y + _tall * 0.4


# What covers the character as seen from `from`: small things and other characters
# always, walls and big things only when the camera had to stay behind them.
func _between(from: Vector3, all: bool) -> Dictionary:
	var out := {}
	var foot := who.global_position
	var right: Vector3 = main.camera.global_basis.x
	if all:
		for h in _hits(from, _seen["focus"]):
			if not _floor(h):
				_add(out, h["node"])
	for row in [0.08, 0.3, 0.55, 0.8, 1.0]:
		for col in [-0.3, 0.0, 0.3]:
			var to: Vector3 = foot + Vector3(0, _tall * row, 0) + right * _wide * col
			var far := from.distance_to(to)
			for h in _hits(from, to):
				if _floor(h) or h["d"] > far - 0.15 or (h["big"] and not all):
					continue
				_add(out, h["node"])
	var mid := _middle()
	for list in [main.others, main.enemies]:
		for id in list:
			var n: Node3D = list[id]["node"]
			if n == who or not n.is_visible_in_tree():
				continue
			var p := n.global_position + Vector3(0, minf(_tall / 2.0, 0.6), 0)
			var q := Geometry3D.get_closest_point_to_segment(p, from, mid)
			if q.distance_to(p) < 0.4 and q.distance_to(mid) > 0.3:
				for g in n.find_children("*", "GeometryInstance3D", true, false):
					out[g] = true
	return out


# A thing goes as a whole (a table is several meshes), a wall piece by piece.
func _add(out: Dictionary, mi: Node3D) -> void:
	var view: Node3D = main.view
	var root: Node = mi
	while root.get_parent() != view:
		root = root.get_parent()
	if root == view._room_root or root == mi:
		out[mi] = true
		return
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		out[g] = true
	if root is GeometryInstance3D:
		out[root] = true


# Told to the renderer only: the nodes keep their own settings, so nothing else that
# shows or hides them is disturbed.
func _hide(now: Dictionary) -> void:
	for g in _hidden:
		if is_instance_valid(g) and not now.has(g):
			RenderingServer.instance_geometry_set_cast_shadows_setting(g.get_instance(), g.cast_shadow as int)
			RenderingServer.instance_set_visible(g.get_instance(), g.is_visible_in_tree())
	for g in now:
		if _hidden.has(g):
			continue
		if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			RenderingServer.instance_set_visible(g.get_instance(), false)
		else:
			RenderingServer.instance_geometry_set_cast_shadows_setting(g.get_instance(), RenderingServer.SHADOW_CASTING_SETTING_SHADOWS_ONLY)
	_hidden = now
