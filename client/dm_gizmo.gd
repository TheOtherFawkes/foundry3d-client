extends "res://addons/gizmo3d/gizmo3D.gd"
# The Select tool's move / turn gizmo (Godot / Unity editor style: axis arrows,
# plane squares, rotation rings; no scale, Shift+wheel resizes). Built on
# Gizmo3D (MIT, client/addons/gizmo3d); dm_mode.gd loads it at run time.
# It moves invisible stand-ins, one per picked object, light, sound or sticker, and
# writes them back into scene_view.gd's own data, so attached objects follow,
# and undo and File > Save work as for any other move. Everything else that is
# picked (rooms, walls, wall ends, doors, windows, stairs, effects, floors,
# markers) shares one stand-in: dm_builder.gd's _move_by moves it, as for a drag.
#   An object's own axes are those of the tightest box around its shape, and it turns around
#   that box's middle (shape_axes.gd): stand-in = the object's place * _frame().
#   Only what the picked things can do shows: doors and windows slide along their
#   wall, a room's side and a wall's end move flat and don't turn.
#   Snapping: on (objects 0.25 m; walls and the like the Segment size; whole squares
#   for what sits on squares; 15°); hold no_snap (Alt) for none.
#   Lock to surface (Free place off): a moved object re-sticks to the surface
#   behind it, as Place puts objects; a drag along its outward direction (the
#   arrow off its floor, wall or ceiling) lifts it free. Free place (G): free.
#   Raising an object that follows the ground detaches it from the ground.
#   Items that lie in the scene (dm_laid.gd) have it in Play mode too.
#   Links never change here (Attach / Detach do that). Lights and sounds that
#   follow an object ("on") move with it and are left out.

const SceneView := preload("res://scene_view.gd")
const Props := preload("res://props.gd")
const Models := preload("res://models.gd")
const InputActions := preload("res://input_actions.gd")
const ShapeAxes := preload("res://shape_axes.gd")
const LIGHT_H := 1.5   # scene_fx.gd: how high a light shines above its level without its own "h"
const SOUND_H := 1.0   # and a sound plays
const STICK_REACH := 1.5  # how far behind a moved object a surface may be to re-stick on

var dm                       # dm_mode.gd (set before add_child)
var view: SceneView
var _holder: Node3D          # the stand-ins
var _items: Array = []       # [{"t": "prop" | "light" | "sound" | "sticker" | "built" | "join", "i": id or index, "node": stand-in}]
const SQUARES := ["effect", "zone", "checkpoint"]   # sit on whole squares
const OPENINGS := ["door", "window"]
const AXES := {true: "Gizmo: own axes", false: "Gizmo: world's axes"}  # what the switch says
var own_axes := true         # T: the picked thing's own axes, not the world's
var _alone := false          # only one stand-in
var _built_wait := 0         # frames until a big selection's place is worked out again
var _state: Array = []       # what was picked, and where, when _sync last looked
var _key := ""               # what the stand-ins were made for
var _start := {}             # stand-in -> its transform when the drag began
var _stood := {}             # stand-in -> its object stood on the ground when this drag began
var _loose := {}              # object -> it lies tipped over, not on a wall (this drag)
var _lift_of := {}           # stand-in -> this drag lifts it instead of re-sticking
var _moved := false          # this drag has changed something
var _joins: Array = []       # the added scenes that move in this drag: [entry, as it was]
var _no_pick: Array = []     # meshes left out of the surface test while they move


const MIDDLE := 18.0  # pixels


func _ready() -> void:
	super()
	mode = ToolMode.MOVE | ToolMode.ROTATE
	show_selection_box = false  # dm_builder's marks show the selection
	translate_snap = 0.25       # the object grid (a Select drag, Place)
	rotate_snap = 15.0          # Ctrl+wheel's step
	top_level = true
	_holder = Node3D.new()
	_holder.top_level = true
	add_child(_holder)
	transform_begin.connect(_on_begin)
	transform_changed.connect(_on_changed)
	transform_end.connect(_on_end)
	set_deferred("layers", 1 << 19)  # not in the picture of what is picked (thing_card.gd MARKS)


# Gizmo3D's own snap keys (Ctrl on, Shift finer) are not used: snapping is on
# unless no_snap is held (ui-rules: Alt = no snapping).
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event.keycode == KEY_CTRL or event.keycode == KEY_SHIFT):
		return
	_snapping = not Input.is_action_pressed("no_snap")
	_shift_snap = false
	# A laid item's middle is for dragging the item itself over the floor (dm_laid.gd).
	if not editing and event is InputEventMouse and visible and _only_laid() and dm.laid.has_method("press") \
			and _items.any(func(it): return is_instance_valid(it["node"]) and dm.camera.unproject_position(it["node"].global_position).distance_to(event.position) < MIDDLE):
		_hovering = false
		return
	super(event)


func _process(delta: float) -> void:
	_snapping = not Input.is_action_pressed("no_snap")
	if editing and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_editing = false  # let go over a panel: the drag still ends (transform_end)
		_edit.mode = TransformMode.NONE
	if not editing:
		_sync()
	super(delta)


# T and the switch in the Select tool's settings: the object's own axes (one thing picked) or the world's.
func set_local(on: bool) -> void:
	own_axes = on
	if dm.builder.space_button != null:
		dm.builder.space_button.set_pressed_no_signal(on)
		dm.builder.space_button.text = AXES[on]
	dm._status("Gizmo: %s axes (%s switches)." % ["the picked thing's own" if on else "the world's", InputActions.key_text("gizmo_space")])


# Stand-ins for what is picked (Select tool; in Play mode only laid items).
func _sync() -> void:
	var want: Array = []
	var here := _state
	_state = []
	if dm != null and dm.builder != null and dm.active and dm.edit_mode and dm.tool == "select":
		view = dm.view
		# Only objects are picked, and nothing changed: nothing to do.
		var state: Array = []
		if dm.builder.sel.size() > 1 and dm.builder.sel.all(func(r): return r["t"] == "prop"):
			view._know_links()
			state = [hash(dm.builder.sel), dm.builder.sel.size(), view.links_gen, own_axes, view.props_moved]
			if state == here:
				_state = state
				return
			if state.slice(0, 4) == here.slice(0, 4):  # only their places
				_state = state
				for it in _items:
					_place(it)
				return
		_state = state
		dm.builder._validate()
		var picked := {}
		var built: Array = dm.builder.sel.filter(_is_built)
		for r in dm.builder.sel:
			if r["t"] == "prop":
				picked[int(r["i"])] = true
		for r in dm.builder.sel:
			if r["t"] == "prop" and not _under(int(r["i"]), picked):
				want.append({"t": "prop", "i": int(r["i"])})
			elif (r["t"] == "light" or r["t"] == "sound") and str(_fx(r).get("on", "")) == "":
				want.append({"t": r["t"], "i": int(r["i"])})
			elif r["t"] == "sticker" and not picked.has(view.prop_by_uid(int(view.stickers[r["i"]]["u"]))) and not _goes_along(r, built):
				want.append({"t": "sticker", "i": int(r["i"])})
		if not built.is_empty():
			want.append({"t": "built", "i": built.map(func(r): return [r["t"], r["i"], r.get("e", 0)])})
		for j in dm.builder._picked_joins():
			want.append({"t": "join", "i": j["id"]})
		_allow(want, built)
	if dm != null and dm.active and (dm.tool if dm.edit_mode else dm.gm_tool) == "select" and not dm.laid.picked.is_empty():
		view = dm.view  # laid items, in Play mode too (dm_laid.gd): objects that the rules bot keeps
		for i in dm.laid.picked:
			if view.props.has(view.laid.get(i, -1)):
				want.append({"t": "prop", "i": view.laid[i], "laid": i})
		if want.any(func(w): return w.has("laid")):
			_allow(want, [])
	var key := "%d %d" % [want.size(), hash(want)]
	if key != _key:
		_key = key
		_built_wait = 0
		clear_selection()
		for it in _items:
			(it["node"] as Node).queue_free()
		_items = []
		_alone = want.size() == 1
		for w0 in want:
			var n := Node3D.new()
			_holder.add_child(n)
			w0["node"] = n
			_items.append(w0)
			_place(w0)
			select(n)
		return
	for it in _items:
		_place(it)


static func _is_built(r: Dictionary) -> bool:
	return not r["t"] in ["prop", "light", "sound", "sticker"]


# True when a sticker lies on something built that is picked too: it goes along with that.
func _goes_along(r: Dictionary, built: Array) -> bool:
	return built.any(func(b):
		var m: Dictionary = dm.builder._mover(b)
		return not m.is_empty() and dm.stickers_ui.on_built(m).any(func(s): return is_same(s, view.stickers[r["i"]])))


# Which arrows and rings show, and the snap step: what the picked things can do.
func _allow(want: Array, built: Array) -> void:
	var only := func(kinds: Array) -> bool: return built.size() == dm.builder.sel.size() and built.all(func(r): return r["t"] in kinds)
	var flat := func(r: Dictionary) -> bool:  # stays on its level
		return r["t"] in ["edge", "end", "effect", "zone"] + OPENINGS or (r["t"] == "seg" and r["owner"][0] == "room")
	var part := func(r: Dictionary) -> bool:  # doesn't turn by itself
		return r["t"] in ["edge", "end"] + OPENINGS or (r["t"] == "seg" and r["owner"][0] == "room")
	var alone: bool = want.size() == 1
	var slides: bool = not built.is_empty() and alone and built.size() == 1 and built[0]["t"] in OPENINGS
	move_axes = 7
	rotation_axes = 7
	if not built.is_empty():
		rotation_axes = AxisMode.Y
		if slides:
			move_axes = AxisMode.X  # along its wall
		elif alone and built.all(flat):
			move_axes = AxisMode.X | AxisMode.Z
	if want.any(func(w): return w["t"] == "join"):
		rotation_axes = AxisMode.Y
	var turns: bool = built.is_empty() or not alone or not (built.all(part) or (built.size() == 1 and built[0]["t"] in ["checkpoint", "spawn"]))
	mode = ToolMode.MOVE | ToolMode.ROTATE if turns else ToolMode.MOVE
	use_local_space = slides or (own_axes and alone)
	translate_snap = 0.25
	if not built.is_empty():
		translate_snap = 1.0 if only.call(SQUARES) else maxf(dm.builder.seg_spin.value, 0.01)


# Where the stand-in of the built things goes: their middle; a single wall, door or
# flight of stairs also gives it its direction (x along it).
func _built_place() -> Transform3D:
	var built: Array = dm.builder.sel.filter(_is_built)
	var lo := Vector3(INF, INF, INF)
	var hi := -lo
	var along := Vector2.ZERO
	var turn := 0.0
	for r in built:
		var pts: Array = []
		var y := 0.0
		var up := 0.0  # half its height
		match r["t"]:
			"room":
				var rm: Dictionary = view.rooms[r["i"]]
				pts = Array(rm["pts"])
				y = rm["y"]
			"edge", "line", "end", "seg":
				var it: Dictionary = dm._inspect_owner(r)
				if it.is_empty():
					continue
				var e: Array = dm._inspect_edge(r)
				pts = [e[0], e[1]] if r["t"] != "end" else [e[int(r["e"])]]
				along = e[1] - e[0]
				y = e[2]
				up = float(it["h"]) / 2.0
			"door", "window":
				var q: Vector2 = view.doors[r["i"]] if r["t"] == "door" else view.windows[r["i"]]["p"]
				y = float(view.door_info[r["i"]]["y"] if r["t"] == "door" else view.windows[r["i"]]["y"])
				var w: Array = dm.builder.wall_under(q, y)
				pts = [q]
				along = w[1] - w[0] if not w.is_empty() else Vector2.RIGHT
				up = 1.0
			"ramp":
				var m: Dictionary = view.ramps[r["i"]]
				pts = [m["a"]] if m["k"] == "spiral" else [m["a"], m["b"]]
				along = m["b"] - m["a"]
				y = minf(m["y0"], m["y1"])
				up = absf(float(m["y1"]) - float(m["y0"])) / 2.0
			"effect":
				var f: Dictionary = view.effects[r["i"]]
				pts = [Vector2(f["x"], f["z"])]
				turn = f["rot"]
				y = (f["node"] as Node3D).position.y
			"checkpoint":
				var c: Dictionary = dm.checkpoints[r["i"]]
				pts = [Vector2(c["x"], c["z"])]
				y = c["y"]
			"spawn":
				pts = [Vector2(view.spawn.x, view.spawn.z)]
				y = view.spawn.y
			"ground":
				pts = Array(view.grounds[r["i"]]["outer"])
				y = view.grounds[r["i"]]["y"]
			"zone":
				for s in dm.builder._outline_of(r):
					pts.append_array(s)
		for q: Vector2 in pts:
			lo = lo.min(Vector3(q.x, y + up, q.y))
			hi = hi.max(Vector3(q.x, y + up, q.y))
	if lo.x > hi.x:
		return Transform3D()
	var own := Basis()
	if built.size() == 1:
		own = Basis(Vector3.UP, -along.angle() if along != Vector2.ZERO else turn)
	return view.global_transform * Transform3D(own, (lo + hi) / 2.0)


# True when something object id hangs on (directly or further up) is picked too: it follows that.
func _under(id: int, picked: Dictionary) -> bool:
	var a: int = view.prop_by_uid(int(view.props[id].get("p", 0)))
	while a >= 0:
		if picked.has(a):
			return true
		a = view.prop_by_uid(int(view.props[a].get("p", 0)))
	return false


func _fx(r: Dictionary) -> Dictionary:
	return view.lights[r["i"]] if r["t"] == "light" else view.sounds[r["i"]]


# Object id was put somewhere else during a drag: its stand-in is there too.
func follow(id: int) -> void:
	for it in _items:
		if it["t"] == "prop" and it["i"] == id:
			_place(it)


# Puts a stand-in where its object, light or sound is now.
func _place(it: Dictionary) -> void:
	var n: Node3D = it["node"]
	if it["t"] == "prop":
		if not view.props.has(it["i"]) or view.props[it["i"]]["node"] == null:
			return
		var g: Transform3D = (view.props[it["i"]]["node"] as Node3D).global_transform
		n.global_transform = Transform3D(g.basis.orthonormalized(), g.origin) * _frame(int(it["i"]))
	elif it["t"] == "join":
		for j in dm.joins:
			if j["id"] == it["i"]:
				n.global_transform = view.global_transform * Transform3D(Basis(Vector3.UP, -float(j["t"])), Vector3(j["x"], j["y"], j["z"]))
	elif it["t"] == "built":
		_built_wait -= 1
		if _built_wait <= 0:
			_built_wait = 1 if dm.builder.sel.size() < 60 else 15
			n.global_transform = _built_place()
	elif it["t"] == "sticker":
		if int(it["i"]) < view.stickers.size():
			var g: Transform3D = view.sticker_fx.world(view.stickers[it["i"]])
			n.global_transform = Transform3D(g.basis.orthonormalized(), g.origin)
	else:
		var e := _fx(it)
		var h := float(e.get("h", LIGHT_H if it["t"] == "light" else SOUND_H))
		n.global_transform = Transform3D(Basis(), view.global_transform * Vector3(float(e["x"]), float(e["y"]) + h, float(e["z"])))


# Where the middle and the axes of object id's shape are, seen from the object (its size in it).
# Of several picked ones only the middle is used: they move and turn along the world's axes.
func _frame(id: int) -> Transform3D:
	var o: Dictionary = view.props[id]
	var kind: String = o["kind"]
	var v := float(o.get("v", 1.0))
	var f := Transform3D()
	if _alone:
		var key := "%s|%d" % [kind, o["seed"]]  # (generated ones differ)
		if Models.is_kind(kind):  # (one that isn't here yet has another shape later)
			key = "%s|%s|%d" % [kind, Models._load(kind).is_empty(), view.shapes_known]
		f = ShapeAxes.of(o["node"], key, v)
	else:
		f.origin = view.footing.bounds(kind).get_center() * Vector3(1, v, 1)
	f.origin *= float(o["size"])
	return f


func _on_begin(m) -> void:
	if not _only_laid():
		dm.undo_mark("Turn" if m == TransformMode.ROTATE else "Move")
	_moved = false
	_start.clear()
	_lift_of.clear()
	_stood.clear()
	_joins = dm.builder.snap_joins()
	for it in _items:
		_start[it["node"]] = (it["node"] as Node3D).global_transform
		if it["t"] == "built":
			dm.builder._take_snapshot(dm.builder.sel.filter(_is_built))
	_hide_moving(true)
	view.held = {}  # what others do with laid items meanwhile doesn't touch these
	for it in _items:
		if it.has("laid"):
			view.held[it["laid"]] = true
		if it["t"] == "prop" and view.props.has(it["i"]):
			_loose[it["i"]] = _is_loose(it["i"])
			_stood[it["node"]] = view.footing.rests(it["i"])
	if m != TransformMode.TRANSLATE:
		return
	for it in _items:
		if it["t"] == "prop" and view.props.has(it["i"]):
			_lift_of[it["node"]] = _lifts(int(it["i"]), it["node"])


func _on_changed(m, _value) -> void:
	if not _moved and _items.all(func(it): return not _start.has(it["node"]) or (it["node"] as Node3D).global_transform.is_equal_approx(_start[it["node"]])):
		return  # held, not moved: raising by nothing would take it off the ground it follows
	_moved = true
	var fx_moved := false
	for it in _items:
		var n: Node3D = it["node"]
		if not _start.has(n):
			continue
		if it["t"] == "prop":
			_apply_prop(it, m == TransformMode.ROTATE)
		elif it["t"] == "built":
			_apply_built(n)
		elif it["t"] == "join":
			_apply_join(it)
		elif it["t"] == "sticker":
			if int(it["i"]) < view.stickers.size():
				var s: Dictionary = view.stickers[it["i"]]
				if m == TransformMode.ROTATE:
					view.sticker_fx.spin(s, n.global_transform.basis.x)  # turns on its surface only
				else:
					var to := _along(view.sticker_fx.world(s).origin, n.global_position, n.global_basis.z.normalized())
					dm.stickers_ui.stick(s, Transform3D(n.global_basis, to))  # always on a surface
				_place(it)
		else:
			_apply_fx(it)
			fx_moved = true
	if fx_moved and view.fx != null:
		view.fx.moved = true
	var laid := _items.filter(func(it): return it.has("laid") and view.props.has(it["i"]))
	if not laid.is_empty():
		dm.laid.moving_objects(laid.map(func(it): return it["i"]))
	dm.builder._show_marks()


func _on_end(m) -> void:
	_hide_moving(false)
	if m == TransformMode.ROTATE and _moved and not dm.free_place:
		for it in _items:
			if it["t"] == "prop" and view.props.has(it["i"]) and _stood.get(it["node"], false):
				view.footing.turned(it["i"])
				_place(it)
	_loose.clear()
	_start.clear()
	_lift_of.clear()
	_stood.clear()
	if view != null:
		view.held = {}
	if view != null and view.fx != null:
		view.fx.moved = true
	var laid := _items.filter(func(it): return it.has("laid") and view.props.has(it["i"]))
	if _moved and not laid.is_empty():
		dm.laid.put_objects(laid.map(func(it): return it["i"]))
	if not _only_laid():
		dm.undo_commit()
	dm.builder._show_marks()


# (Their undo steps are messages to the rules bot, dm_laid.gd.)
func _only_laid() -> bool:
	return not _items.is_empty() and _items.all(func(it): return it.has("laid"))


# Everything picked goes up by this much, with what is attached to it (dm_builder.gd move_level).
func shift(up: float) -> void:
	_sync()
	_on_begin(TransformMode.NONE)
	var built := _items.any(func(it): return it["t"] == "built")
	for it in _items:
		var n: Node3D = it["node"]
		match it["t"]:
			"built", "join":
				n.global_position.y += up
				if it["t"] == "built":
					_apply_built(n)
				else:
					_apply_join(it)
			"light", "sound":
				_fx(it)["y"] = snappedf(float(_fx(it)["y"]) + up, 0.01)
			"prop":
				if view.props.has(it["i"]) and view.props[it["i"]]["node"] != null:
					_raise_prop(int(it["i"]), up, built)
	_on_end(null)


# On its new storey an object stands on the floor there, if it stood on one before; with a
# floor or room that goes along it just keeps its place on that.
func _raise_prop(id: int, up: float, built: bool) -> void:
	var o: Dictionary = view.props[id]
	var stood: bool = view.footing.rests(id)
	if o.get("t", false):
		o.erase("t")
		o["h"] = _tidy(float(o.get("h", 0.0)) + float(o["y"]))
		o["y"] = 0.0
	(o["node"] as Node3D).position.y += up
	view._follow(id)
	var ids: Array = []
	_with_children(id, ids)
	for k in ids:  # what hangs on it is on that storey too
		var c: Dictionary = view.props[k]
		c["y"] = snappedf(float(c["y"]) + up, 0.01)
		if k != id:
			c["h"] = _tidy(float(c.get("h", 0.0)) - up)
	view._rel_update(id)
	if stood and not built:
		view.footing.lay(id)
		view._follow(id)


# The built things follow their stand-in: how far it has moved, risen and turned since the drag began.
func _apply_built(n: Node3D) -> void:
	var to_view := view.global_transform.affine_inverse()
	var was: Transform3D = to_view * (_start[n] as Transform3D)
	var now: Transform3D = to_view * n.global_transform
	var by := now.origin - was.origin
	var turn := -(now.basis * was.basis.inverse()).get_euler().y  # seen from above, clockwise as on the map
	dm.builder._move_by(Vector2(_tidy(by.x), _tidy(by.z)), _tidy(turn), Vector2(was.origin.x, was.origin.z), _tidy(by.y))


# An added scene's entry goes with its things: its creatures and laid items follow that (rules-bot/joins.js).
func _apply_join(it: Dictionary) -> void:
	var n: Node3D = it["node"]
	var to_view := view.global_transform.affine_inverse()
	var was: Transform3D = to_view * (_start[n] as Transform3D)
	var now: Transform3D = to_view * n.global_transform
	for x in _joins:
		if x[0]["id"] == it["i"]:
			x[0]["x"] = snappedf(now.origin.x, 0.01)
			x[0]["z"] = snappedf(now.origin.z, 0.01)
			x[0]["y"] = snappedf(float(x[1]["y"]) + now.origin.y - was.origin.y, 0.01)
			x[0]["t"] = snappedf(wrapf(float(x[1]["t"]) - (now.basis * was.basis.inverse()).get_euler().y, -PI, PI), 0.00001)


# On its side or its back, and not because it stands on a wall: up and down are the world's for it.
func _is_loose(id: int) -> bool:
	var o: Dictionary = view.props[id]
	if o["node"] == null or not view.footing.tipped(id):
		return false
	var g := (o["node"] as Node3D).global_transform.orthonormalized()
	return _surface_toward(g.origin, (g.basis * _out_local(_mount_of(id))).normalized()).is_empty()


# A drag along the object's outward direction (an arrow off its surface, or a
# square that holds that direction) or along the world's up and down lifts it; others re-stick.
func _lifts(id: int, n: Node3D) -> bool:
	var out := (((_start[n] as Transform3D) * _frame(id).affine_inverse()).basis * _out_local(_mount_of(id))).normalized()
	if _loose[id]:
		out = Vector3.UP
	var b := transform.basis
	var pl: int = _edit.plane
	if pl == TransformPlane.Y and not use_local_space:
		return true  # the world's up and down: straight, however the thing is turned
	if pl >= TransformPlane.X and pl <= TransformPlane.Z:
		return absf(b[pl - TransformPlane.X].normalized().dot(out)) > 0.7
	if pl >= TransformPlane.YZ:
		return absf(b[pl - TransformPlane.YZ].normalized().dot(out)) < 0.3
	return false


# While they move, the picked objects (and what hangs on them) are left out of
# surface_hit (its "no_pick" meta), so they never re-stick on themselves.
func _hide_moving(on: bool) -> void:
	for mi in _no_pick:
		if is_instance_valid(mi):
			(mi as Node).remove_meta("no_pick")
	_no_pick = []
	if not on:
		return
	var ids: Array = []
	for it in _items:
		if it["t"] == "prop" and view.props.has(it["i"]):
			_with_children(int(it["i"]), ids)
	for id in ids:
		var node = view.props[id]["node"]
		if node == null:
			continue
		var meshes: Array = (node as Node).find_children("*", "MeshInstance3D", true, false)
		if node is MeshInstance3D:
			meshes.append(node)
		for mi in meshes:
			if not (mi as Node).has_meta("no_pick"):
				(mi as Node).set_meta("no_pick", true)
				_no_pick.append(mi)


func _with_children(id: int, out: Array) -> void:
	if out.has(id):
		return
	out.append(id)
	for c in view.children_of(id):
		_with_children(c, out)


# The side that touches the surface: its own ("m") or the kind's.
func _mount_of(id: int) -> String:
	var m := str(view.props[id].get("m", ""))
	return m if m != "" else Props.mount(str(view.props[id]["kind"]))


# The object's outward direction in its own axes (dm_mode._mount_basis: objects face -Z).
func _out_local(mount: String) -> Vector3:
	return SceneView.Resting.side(mount)


# The visible surface behind point p (looking against out), within reach, or {}.
func _surface_toward(p: Vector3, out: Vector3) -> Dictionary:
	var from := p + out * 0.5
	var hit := view.surface_hit(from, -out)
	if hit.is_empty() or from.distance_to(hit["position"]) > 0.5 + STICK_REACH:
		return {}
	return hit


# Where a thing that was at `was` is when it is dragged to `to` on a flat plane: as far along, but up and
# down (along `out`, away from its surface) with the surface it goes over, looked for in small steps.
func _along(was: Vector3, to: Vector3, out: Vector3) -> Vector3:
	var way := to - was
	way -= out * way.dot(out)
	var steps := clampi(ceili(way.length() / 0.25), 1, 12)
	var p := was
	var over := 0.0  # how far its own middle is from the surface
	for i in steps + 1:
		var s := _surface_toward(p, out)
		if not s.is_empty():
			p += out * out.dot((s["position"] as Vector3) - p)
		if i == 0:
			over = out.dot(was - p)
		if i < steps:
			p += way / steps
	return p + out * over


# Transform g re-stuck on the surface behind it: its mount side against it, as Place does.
func _stick(id: int, g: Transform3D) -> Transform3D:
	var o: Dictionary = view.props[id]
	var mount := _mount_of(id)
	var out := (g.basis * _out_local(mount)).normalized()
	var s := _surface_toward(g.origin, out)
	if s.is_empty():
		return g
	var nn: Vector3 = s["normal"]
	if nn.dot(out) < 0.0:
		nn = -nn  # the side facing the object
	var p: Vector3 = s["position"]
	if snapping and not use_local_space:  # (along its own axes the steps are its own too)
		var sp := p.snapped(Vector3(translate_snap, translate_snap, translate_snap))
		p = sp - nn * nn.dot(sp - p)  # the grid point, kept on the surface
	var off: float = dm.mount_offset(str(o["kind"]), mount, float(o["size"]), float(o.get("v", 1.0)), p)
	return Transform3D((dm._arc(out, nn) * g.basis).orthonormalized(), p + nn * off)


static func _tidy(v: float) -> float:
	return 0.0 if absf(v) < 0.0005 else v


# Writes a stand-in back to its object (live while dragging); attached objects follow.
func _apply_prop(it: Dictionary, rotating: bool) -> void:
	var id: int = it["i"]
	if not view.props.has(id) or view.props[id]["node"] == null:
		return
	var o: Dictionary = view.props[id]
	var n: Node3D = it["node"]
	var f := _frame(id)
	var g := Transform3D(n.global_transform.basis.orthonormalized(), n.global_transform.origin) * f.affine_inverse()
	g.basis = g.basis.orthonormalized()
	var lift: bool = _lift_of.get(n, false)
	var to_view := view.global_transform.affine_inverse()
	# What stands on the ground goes on doing so, unless it is lifted or tilted by hand.
	# (Turning what lies on its side changes more than "rot": that is written back as a whole, below.)
	if not _stood.has(n):
		_stood[n] = view.footing.rests(id)
	var loose: bool = _loose.get(id, false)
	if loose and _stood[n] and not rotating and not lift and not dm.free_place:
		var to := to_view * g.origin
		view.move_prop(id, to.x, to.z)
		view.footing.put(id)
		n.global_transform = (o["node"] as Node3D).global_transform.orthonormalized() * f
		return
	var over := {} if rotating or o.get("t", false) else _surface_toward(g.origin, Vector3.UP)
	if _stood[n] and (over.is_empty() or view.footing.is_ground(over, float(o["y"]))) and not lift and not dm.free_place and (not rotating or not view.footing.tipped(id) and absf(g.basis.y.y - ((_start[n] as Transform3D).basis * f.basis.inverse()).orthonormalized().y.y) < 0.0005):
		var at := to_view * g
		view.move_prop(id, at.origin.x, at.origin.z)
		view.turn_prop(id, at.basis.get_euler().y)
		view.footing.put(id)
		n.global_transform = view.global_transform * Transform3D(Basis.from_euler(Vector3(float(o.get("rx", 0.0)), o["rot"], float(o.get("rz", 0.0)))),
				(o["node"] as Node3D).position) * f
		return
	if o.get("t", false):
		if lift:
			o.erase("t")  # raised: it no longer follows the ground (t is only on the ground storey)
			o["y"] = 0.0
		else:
			var q := to_view * g.origin
			o["y"] = view.terrain_y(Vector2(q.x, q.z))
			if not rotating:  # (turned around its middle, its foot goes up or down)
				g.origin = view.global_transform * Vector3(q.x, float(o["y"]) + float(o.get("h", 0.0)), q.z)
	elif not rotating and not lift and not dm.free_place and not loose:
		g.origin = _along((o["node"] as Node3D).global_position, g.origin, (g.basis * _out_local(_mount_of(id))).normalized())
		g = _stick(id, g)
	n.global_transform = g * f
	var l := to_view * g
	var e := l.basis.get_euler()
	o["x"] = l.origin.x
	o["z"] = l.origin.z
	o["h"] = _tidy(l.origin.y - float(o["y"]))
	o["rot"] = wrapf(e.y, -PI, PI)
	o["rx"] = _tidy(e.x)
	o["rz"] = _tidy(e.z)
	(o["node"] as Node3D).transform = Transform3D(Basis.from_euler(Vector3(o["rx"], o["rot"], o["rz"])).scaled_local(view.prop_scale(o)),
			Vector3(o["x"], float(o["y"]) + float(o["h"]), o["z"]))
	view._rel_update(id)
	view._follow(id)


# Writes a stand-in back to its light or sound; its own height is kept only when not the default.
func _apply_fx(it: Dictionary) -> void:
	var e := _fx(it)
	var q: Vector3 = view.global_transform.affine_inverse() * (it["node"] as Node3D).global_transform.origin
	var def := LIGHT_H if it["t"] == "light" else SOUND_H
	e["x"] = snappedf(q.x, 0.01)
	e["z"] = snappedf(q.z, 0.01)
	var h := snappedf(q.y - float(e["y"]), 0.01)
	if it["t"] == "sound":
		h = snappedf(h, 0.01)
	if absf(h - def) < 0.001:
		e.erase("h")
	else:
		e["h"] = h
