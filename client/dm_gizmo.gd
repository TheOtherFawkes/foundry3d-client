extends "res://addons/gizmo3d/gizmo3D.gd"
# The Select tool's move / turn gizmo (Godot / Unity editor style: axis arrows,
# plane squares, rotation rings; no scale, Shift+wheel resizes). Built on
# Gizmo3D (MIT, client/addons/gizmo3d); dm_mode.gd loads it at run time.
# It moves invisible stand-ins, one per picked object, light or sound, and
# writes them back into scene_view.gd's own data, so attached objects follow,
# and undo and File > Save work as for any other move.
#   Snapping: on (0.25 m, 15°); hold no_snap (Alt) for none.
#   Lock to surface (Free place off): a moved object re-sticks to the surface
#   behind it, as Place puts objects; a drag along its outward direction (the
#   arrow off its floor, wall or ceiling) lifts it free. Free place (G): free.
#   Raising an object that follows the ground detaches it from the ground.
#   Links never change here (Attach / Detach do that). Lights and sounds that
#   follow an object ("on") move with it and are left out.

const SceneView := preload("res://scene_view.gd")
const Props := preload("res://props.gd")
const InputActions := preload("res://input_actions.gd")
const LIGHT_H := 1.5   # scene_fx.gd: how high a light shines above its level without its own "h"
const SOUND_H := 1.0   # and a sound plays
const STICK_REACH := 1.5  # how far behind a moved object a surface may be to re-stick on

var dm                       # dm_mode.gd (set before add_child)
var view: SceneView
var _holder: Node3D          # the stand-ins
var _items: Array = []       # [{"t": "prop" | "light" | "sound" | "sticker", "i": id or index, "node": stand-in}]
var _key := ""               # what the stand-ins were made for
var _start := {}             # stand-in -> its transform when the drag began
var _lift_of := {}           # stand-in -> this drag lifts it instead of re-sticking
var _no_pick: Array = []     # meshes left out of the surface test while they move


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


# Gizmo3D's own snap keys (Ctrl on, Shift finer) are not used: snapping is on
# unless no_snap is held (ui-rules: Alt = no snapping).
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event.keycode == KEY_CTRL or event.keycode == KEY_SHIFT):
		return
	_snapping = not Input.is_action_pressed("no_snap")
	_shift_snap = false
	super(event)


func _process(delta: float) -> void:
	_snapping = not Input.is_action_pressed("no_snap")
	if editing and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_editing = false  # let go over a panel: the drag still ends (transform_end)
		_edit.mode = TransformMode.NONE
	if not editing:
		_sync()
	super(delta)


# T and the Select tool's "Object axes": the object's own axes (one thing picked) or the world's.
func set_local(on: bool) -> void:
	use_local_space = on
	if dm.builder.space_button != null:
		dm.builder.space_button.set_pressed_no_signal(on)
	dm._status("Gizmo: %s axes (%s switches)." % ["the object's own" if on else "the world's", InputActions.key_text("gizmo_space")])


# Stand-ins for the picked objects, lights and sounds (Select tool, Scene mode only).
func _sync() -> void:
	var want: Array = []
	if dm != null and dm.builder != null and dm.active and dm.edit_mode and dm.tool == "select":
		view = dm.view
		dm.builder._validate()
		var picked := {}
		for r in dm.builder.sel:
			if r["t"] == "prop":
				picked[int(r["i"])] = true
		for r in dm.builder.sel:
			if r["t"] == "prop" and not _under(int(r["i"]), picked):
				want.append({"t": "prop", "i": int(r["i"])})
			elif (r["t"] == "light" or r["t"] == "sound") and str(_fx(r).get("on", "")) == "":
				want.append({"t": r["t"], "i": int(r["i"])})
			elif r["t"] == "sticker" and not picked.has(view.prop_by_uid(int(view.stickers[r["i"]]["u"]))):
				want.append({"t": "sticker", "i": int(r["i"])})
	var key := str(want)
	if key != _key:
		_key = key
		clear_selection()
		for it in _items:
			(it["node"] as Node).queue_free()
		_items = []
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


# Puts a stand-in where its object, light or sound is now.
func _place(it: Dictionary) -> void:
	var n: Node3D = it["node"]
	if it["t"] == "prop":
		if not view.props.has(it["i"]) or view.props[it["i"]]["node"] == null:
			return
		var g: Transform3D = (view.props[it["i"]]["node"] as Node3D).global_transform
		n.global_transform = Transform3D(g.basis.orthonormalized(), g.origin)
	elif it["t"] == "sticker":
		if int(it["i"]) < view.stickers.size():
			var g: Transform3D = view.sticker_fx.world(view.stickers[it["i"]])
			n.global_transform = Transform3D(g.basis.orthonormalized(), g.origin)
	else:
		var e := _fx(it)
		var h := float(e.get("h", LIGHT_H if it["t"] == "light" else SOUND_H))
		n.global_transform = Transform3D(Basis(), view.global_transform * Vector3(float(e["x"]), float(e["y"]) + h, float(e["z"])))


func _on_begin(m) -> void:
	dm.undo_mark("Turn" if m == TransformMode.ROTATE else "Move")
	_start.clear()
	_lift_of.clear()
	for it in _items:
		_start[it["node"]] = (it["node"] as Node3D).global_transform
	_hide_moving(true)
	if m != TransformMode.TRANSLATE:
		return
	for it in _items:
		if it["t"] == "prop" and view.props.has(it["i"]):
			_lift_of[it["node"]] = _lifts(int(it["i"]), it["node"])


func _on_changed(m, _value) -> void:
	var fx_moved := false
	for it in _items:
		var n: Node3D = it["node"]
		if not _start.has(n):
			continue
		if it["t"] == "prop":
			_apply_prop(it, m == TransformMode.ROTATE)
		elif it["t"] == "sticker":
			if int(it["i"]) < view.stickers.size():
				var s: Dictionary = view.stickers[it["i"]]
				if m == TransformMode.ROTATE:
					view.sticker_fx.spin(s, n.global_transform.basis.x)  # turns on its surface only
				else:
					dm.stickers_ui.stick(s, n.global_transform)  # always on a surface
				_place(it)
		else:
			_apply_fx(it)
			fx_moved = true
	if fx_moved and view.fx != null:
		view.fx.dirty = true
	dm.builder._show_marks()


func _on_end(_m) -> void:
	_hide_moving(false)
	_start.clear()
	_lift_of.clear()
	if view != null and view.fx != null:
		view.fx.dirty = true
	dm.undo_commit()
	dm.builder._show_marks()


# A drag along the object's outward direction (an arrow off its surface, or a
# square that holds that direction) lifts it; others re-stick.
func _lifts(id: int, n: Node3D) -> bool:
	var out := ((_start[n] as Transform3D).basis * _out_local(_mount_of(id))).normalized()
	var b := transform.basis
	var pl: int = _edit.plane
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
	if mount == "back":
		return Vector3.FORWARD
	if mount == "top":
		return Vector3.DOWN
	return Vector3.UP


# The visible surface behind point p (looking against out), within reach, or {}.
func _surface_toward(p: Vector3, out: Vector3) -> Dictionary:
	var from := p + out * 0.5
	var hit := view.surface_hit(from, -out)
	if hit.is_empty() or from.distance_to(hit["position"]) > 0.5 + STICK_REACH:
		return {}
	return hit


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
	if snapping:
		var sp := p.snapped(Vector3(translate_snap, translate_snap, translate_snap))
		p = sp - nn * nn.dot(sp - p)  # the grid point, kept on the surface
	var bb: AABB = dm._kind_bounds(str(o["kind"]))
	var off: float = (bb.end.z if mount == "back" else (bb.end.y if mount == "top" else -bb.position.y)) * float(o["size"])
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
	var g := Transform3D(n.global_transform.basis.orthonormalized(), n.global_transform.origin)
	var lift: bool = _lift_of.get(n, false)
	var to_view := view.global_transform.affine_inverse()
	if o.get("t", false):
		if lift:
			o.erase("t")  # raised: it no longer follows the ground (t is only on the ground storey)
			o["y"] = 0.0
		else:
			var q := to_view * g.origin
			o["y"] = view.terrain_y(Vector2(q.x, q.z))
			g.origin = view.global_transform * Vector3(q.x, float(o["y"]) + float(o.get("h", 0.0)), q.z)
	elif not rotating and not lift and not dm.free_place:
		g = _stick(id, g)
	n.global_transform = g
	var l := to_view * g
	var e := l.basis.get_euler()
	o["x"] = l.origin.x
	o["z"] = l.origin.z
	o["h"] = _tidy(l.origin.y - float(o["y"]))
	o["rot"] = wrapf(e.y, -PI, PI)
	o["rx"] = _tidy(e.x)
	o["rz"] = _tidy(e.z)
	(o["node"] as Node3D).transform = Transform3D(Basis.from_euler(Vector3(o["rx"], o["rot"], o["rz"])).scaled(Vector3.ONE * float(o["size"])),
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
