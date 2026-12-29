extends Node
# Players put their own items down in the world, move them and take them back (a child of main.gd).
#
# Placing (P = the torch, or Place in the Character window): the item shows at the crosshair, on whatever
# surface is there and within reach: floors, walls, ceilings, objects. Click = it is there. The rules bot takes it off
# the character and lays it in the scene (rules-bot/placing.js).
# Moving (P while looking at one of one's own): the same ghost; P again: the GM's gizmo (dm_gizmo.gd). It asks its owner, usually
# dm_mode.gd, for a few things; here that is this file: everything under "What the gizmo asks for".

const InputActions := preload("res://input_actions.gd")
const SceneView := preload("res://scene_view.gd")
const Resting := preload("res://resting.gd")
const STEP := PI / 12.0        # the wheel's turn
const LIVE_MS := 200           # how often others are told where it is while it moves
const SLACK := 0.4             # a step further away than the reach still leaves it in hand

var main                       # main.gd
var item := {}                 # what is being placed (message place-ready), {} = nothing
var turn := 0.0                # by the wheel
var again := ""               # laid id: it is an item that lies here already and is moved, "" = a new one
var bar: PanelContainer        # while something is moved
var _asked_ms := -10000        # the bot was asked what it is
var _ghost: Node3D
var _ghost_look := ""
var _at := {}                  # where it would go: as resting.gd lie_on, {} = nowhere
var _gizmo
var _name: Label
var _lit: CheckBox
var _live_ms := 0
var _good := {}                # laid id -> how it stood when it was last within reach


func _ready() -> void:
	set_process(true)


func busy() -> bool:
	return not item.is_empty() or moving()


# The gizmo needs the mouse.
func moving() -> bool:
	return not picked.is_empty()


func reach() -> float:
	return float(item.get("reach", main.place_reach))


# How far a place is from a body with its feet at p (the same as rules-bot/placing.js far).
static func far(p: Vector3, at: Vector3) -> float:
	return Vector3(at.x - p.x, maxf(0.0, maxf(at.y - p.y - 1.2, p.y - at.y)), at.z - p.z).length()


# ---------------- Which do we look at ----------------

# The laid item that we look at, within reach: its entry of main.loot, or {}.
func looked_at() -> Dictionary:
	var best := {}
	var near := INF
	var screen: Vector2 = main._mouse_aim()
	var from: Vector3 = main.camera.project_ray_origin(screen)
	var dir: Vector3 = main.camera.project_ray_normal(screen)
	for l in main.loot:
		var o: Dictionary = main.view.props.get(main.view.laid.get(str(l["id"]), -1), {})
		if o.get("node") == null:
			continue
		var node: Node3D = o["node"]
		if far(main.token.position, node.position) > main.place_reach + SLACK:
			continue
		var to: Transform3D = node.global_transform.affine_inverse()
		var box: AABB = main.view.footing.bounds(o["kind"]).grow(0.06 / maxf(float(o["size"]), 0.01))
		var hit = box.intersects_ray(to * from, to.basis * dir)
		if hit == null and not box.has_point(to * from):
			continue
		var d := from.distance_to(node.global_position)
		var mid: Vector3 = node.global_transform * box.get_center()
		if d < near and not main.view.blocks_line(main.token.position, mid - Vector3(0, SceneView.EYE, 0)):
			near = d
			best = l
	return best


# ---------------- Placing ----------------

# P: the item of ours that we look at is moved, else our torch is placed.
func key() -> void:
	if again != "":
		var id := again
		stop()
		move(id)
		return
	if busy() or Time.get_ticks_msec() - _asked_ms < 1500:
		stop()
		return
	var l := looked_at()
	if l.is_empty():
		ask("")
	else:
		carry(l)


# itemId "" = our torch.
func ask(item_id: String) -> void:
	stop()
	if main.death.active():
		return
	if not main._may_act_now():
		main.roll_label.text = "Wait for your turn."
		return
	main.sheet.close()
	_asked_ms = Time.get_ticks_msec()
	main._send({"type": "place-ask", "itemId": item_id})


func on_ready(msg: Dictionary) -> void:
	if Time.get_ticks_msec() - _asked_ms > 10000 or not main.joined or not main._playing() or main.death.active():
		return  # (called off meanwhile)
	_asked_ms = -10000
	item = msg
	turn = 0.0
	main.place_reach = float(msg.get("reach", main.place_reach))
	var kind := _kind()
	var need := {}
	main.assets._with_deps(SceneView.Models.kind_key(kind), need)
	main.assets.ensure(need.keys(), func(): _ghost_look = "")  # (it is built anew with its real look)


func _kind() -> String:
	return main.view.laid_model(str(item.get("look", "chest")))[0]


func stop() -> void:
	_asked_ms = -10000
	item = {}
	if again != "":
		main.view.flying.erase(again)
		again = ""
		main.view.set_loot(main.loot)
	_at = {}
	_ghost_look = ""
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null
	if moving():
		picked = []
		main.view.held = {}
	if bar != null:
		bar.visible = false


# Mouse and keys. True if it was ours.
func input(event: InputEvent) -> bool:
	if not busy():
		return false
	if event is InputEventKey and not InputActions.is_typing(self) and event.is_action_pressed("cancel"):
		stop()
		return true
	if not event is InputEventMouseButton or not event.pressed:
		return false
	match event.button_index:
		MOUSE_BUTTON_RIGHT:
			if moving() and _gizmo != null and _gizmo.editing:
				return false
			stop()
		MOUSE_BUTTON_LEFT:
			if moving():
				_pick_other()
			else:
				put(event.shift_pressed)
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if moving():
				return false
			turn = wrapf(turn + (STEP if event.button_index == MOUSE_BUTTON_WHEEL_UP else -STEP), -PI, PI)
		_:
			return false
	return true


func put(all: bool) -> void:
	if _at.is_empty():
		main.roll_label.text = "There is no place for it there."
		return
	var msg: Dictionary
	if again != "":
		msg = {"type": "item-move", "id": again, "live": false}
		for k in _at:
			msg[k] = _tidy(_at[k])
		if float(item["s"]) != 1.0:
			msg["s"] = item["s"]
		for l in main.loot:
			if str(l["id"]) == again:
				for k in ["r", "h", "m"]:
					l.erase(k)
				for k in _at:
					l[k] = _tidy(_at[k])
	else:
		msg = {"type": "item-place", "itemId": str(item["itemId"]), "all": all, "lit": true}
		for k in _at:
			msg[k] = _tidy(_at[k])
	main._send(msg)
	stop()


static func _tidy(v):
	if v is Array:
		return v.map(func(n): return snappedf(n, 0.00001))
	return snappedf(v, 0.001) if v is float else v


func hint() -> String:
	if moving():
		return InputActions.fmt("Drag an arrow to move it, a ring to turn it     {place}: done")
	if again != "":
		return InputActions.fmt("Click: put it there     Mouse wheel: turn     {place}: arrows and rings     Right click: leave it")
	if item.is_empty():
		return ""
	var n := int(item.get("count", 1))
	return "Click: put %s there     Mouse wheel: turn%s     Right click: keep it" % [str(item.get("name", "it")).left(40),
			"     Shift + click: all %d" % n if n > 1 else ""]


# Where it goes for the crosshair now.
func _spot() -> Dictionary:
	var view: SceneView = main.view
	var kind := _kind()
	var size: float = view.laid_model(str(item.get("look", "chest")))[1] * float(item.get("s", 1.0))
	var screen: Vector2 = main._mouse_aim()
	var from: Vector3 = main.camera.project_ray_origin(screen)
	var dir: Vector3 = main.camera.project_ray_normal(screen)
	var me: Vector3 = main.token.position
	var hit := view.surface_hit(from, dir)
	if not hit.is_empty() and far(me, hit["position"]) <= reach():
		var n: Vector3 = hit["normal"]
		if n.dot(dir) > 0.0:
			n = -n
		var on: int = view.prop_of_node(hit.get("node"))
		var surface: String = view.resting.status(on) if on >= 0 else Resting.surface_of(n)
		var how := view.resting.of(kind, surface)
		if n.y > 0.5 and on < 0 and how.is_empty():
			return on_floor(kind, hit["position"], turn + _facing())
		if how.is_empty():
			how = view.resting.upright_on(kind, n) if absf(n.y) <= 0.5 else Resting.usual(kind, surface)
		var at := view.resting.lie_on(kind, how, hit["position"], n, turn + (_facing() if n.y > 0.5 else 0.0), size)
		return at if far(me, Vector3(at["x"], float(at["y"]) + float(at["h"]), at["z"])) <= reach() + SLACK else {}
	# Further than we reach: on the floor as far that way as we do.
	var d := reach()
	while d > 0.3:
		var p := from + dir * d
		var y: float = view.floor_under(Vector2(p.x, p.z), p.y)
		if far(me, Vector3(p.x, y, p.z)) <= reach():
			return on_floor(kind, Vector3(p.x, y, p.z), turn + _facing())
		d -= 0.25
	return {}


# How something of this kind lies on the floor at p, turned that way.
func on_floor(kind: String, p: Vector3, way: float) -> Dictionary:
	var how: Array = main.view.resting.of(kind, "floor")
	var r := [0.0, wrapf(way, -PI, PI), 0.0]
	if not how.is_empty():
		var e: Vector3 = (Basis(Vector3.UP, r[1]) * (how[0] as Basis)).get_euler()
		r = [e.x, e.y, e.z]
	return {"x": p.x, "y": main.view.laid_y({"x": p.x, "z": p.z, "y": p.y}), "z": p.z, "r": r}


func _facing() -> float:
	return main.token.rotation.y


func _process(_delta: float) -> void:
	if again != "" and (not main._may_act_now() or not main.loot.any(func(l): return str(l["id"]) == again)):
		stop()
		return
	if not busy():
		return
	if not main.joined or not main._playing() or main.load_state != "" or main.death.active() or main.look_editor.is_open():
		stop()
		return
	if moving():
		_while_moving()
		return
	_at = _spot()
	var look := str(item.get("look", "chest"))
	if _ghost == null or _ghost_look != look:
		_show_ghost(look)
	_ghost.visible = not _at.is_empty()
	if _at.is_empty():
		return
	# It stands there as the laid item will.
	var kind := _kind()
	var size: float = main.view.laid_model(look)[1] * float(item.get("s", 1.0))
	var r: Array = _at["r"]
	var h := float(_at["h"]) if _at.has("h") else _low(kind, Basis.from_euler(Vector3(r[0], r[1], r[2]))) * size
	_ghost.transform = Transform3D(Basis.from_euler(Vector3(r[0], r[1], r[2])).scaled_local(Vector3.ONE * size), Vector3(_at["x"], float(_at["y"]) + h, _at["z"]))


# How far its middle is above its lowest side when it is turned like this (at size 1).
func _low(kind: String, b: Basis) -> float:
	var low := INF
	for p in main.view.resting.hull(kind):
		low = minf(low, (b * p).y)
	return -low if low < INF else 0.0


func _show_ghost(look: String) -> void:
	if _ghost != null:
		_ghost.queue_free()
	_ghost_look = look
	var kind := _kind()
	_ghost = SceneView.Models.instance(kind) if SceneView.Models.is_kind(kind) else SceneView.Props.build(kind, {}, main.view.material_for)
	var glass := StandardMaterial3D.new()
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(1.0, 0.82, 0.25, 0.3)
	for g: GeometryInstance3D in _ghost.find_children("*", "GeometryInstance3D", true, false) + ([_ghost] if _ghost is GeometryInstance3D else []):
		g.set_meta("no_pick", true)
		g.material_overlay = glass
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	main.view.add_child(_ghost)


# ---------------- Moving ----------------

# Take a laid item of ours in hand: its own picture goes away (only the ghost shows).
func carry(l: Dictionary) -> void:
	stop()
	if not main._may_act_now():
		main.roll_label.text = "Wait for your turn."
		return
	again = str(l["id"])
	item = {"name": l.get("name", "it"), "count": 1, "look": str(l.get("look", "chest")), "reach": main.place_reach, "s": float(l.get("s", 1.0))}
	turn = 0.0
	main.view.flying[again] = true
	main.view.set_loot(main.loot)


func move(id: String) -> void:
	stop()
	if not main._may_act_now():
		main.roll_label.text = "Wait for your turn."
		return
	if _gizmo == null:
		var gz = load("res://dm_gizmo.gd")
		if not gz is GDScript or not gz.can_instantiate():
			main.roll_label.text = "The gizmo could not be loaded."
			return
		_gizmo = gz.new()
		_gizmo.dm = self
		add_child(_gizmo)
	picked = [id]
	_good = {}


func _entry() -> Dictionary:
	for l in main.loot:
		if not picked.is_empty() and str(l["id"]) == picked[0]:
			return l
	return {}


func _while_moving() -> void:
	var l := _entry()
	var o: Dictionary = main.view.props.get(main.view.laid.get(picked[0], -1), {})
	if l.is_empty() or o.get("node") == null or not main._may_act_now():
		stop()
		return
	if not _gizmo.editing and far(main.token.position, (o["node"] as Node3D).position) > main.place_reach + SLACK:
		stop()  # we walked away
		main.roll_label.text = "%s is out of your reach now." % str(l["name"]).left(40)
		return
	if not _gizmo.editing:
		_good = {}
		_remember(main.view.laid[picked[0]])
	bar.visible = true
	_name.text = str(l["name"]).left(40) + (" (x%d)" % int(l["count"]) if int(l["count"]) > 1 else "")
	_lit.visible = l.has("lt")
	_lit.set_pressed_no_signal(int(l.get("lit", 0)) == 1)


# A click beside the gizmo: another one of ours there is moved now.
func _pick_other() -> void:
	var l := looked_at()
	if not l.is_empty() and str(l["id"]) != picked[0]:
		move(str(l["id"]))


# The bar under the picture while something is moved.
func build_bar(parent: Node) -> void:
	bar = PanelContainer.new()
	bar.visible = false
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	bar.add_child(row)
	_name = Label.new()
	row.add_child(_name)
	_lit = CheckBox.new()
	_lit.text = "Lit"
	_lit.focus_mode = Control.FOCUS_NONE
	_lit.tooltip_text = "Whether it burns. Everybody sees its light."
	_lit.toggled.connect(func(on: bool): if moving(): main._send({"type": "loot-lit", "id": picked[0], "lit": on}))
	row.add_child(_lit)
	for b in [["Take", "Your character takes it, and it no longer lies here.", func():
				main._send({"type": "loot-take", "id": picked[0], "y": float(_entry().get("y", 0.0))})
				stop()], ["Done", "It stays where it is.", stop]]:
		var button := Button.new()
		button.text = b[0]
		button.tooltip_text = b[1]
		button.focus_mode = Control.FOCUS_NONE
		button.pressed.connect(b[2])
		row.add_child(button)
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.offset_top = -230
	bar.offset_bottom = -230
	parent.add_child(bar)


# ---------------- What the gizmo asks for ----------------

var picked: Array = []         # the one laid item it is on
var sel: Array = []
var joins: Array = []
var laid = self
var builder = self
var edit_mode := false
var tool := ""
var gm_tool := "select"
var free_place := false
var space_button = null
var active := true
var view: SceneView:
	get: return main.view
var camera: Camera3D:
	get: return main.camera


func snap_joins() -> Array:
	return []


func _show_marks() -> void:
	pass


func _status(text: String) -> void:
	main.roll_label.text = text


func mount_offset(kind: String, mount: String, size: float, stretch: float, p: Vector3) -> float:
	return main.dm.mount_offset(kind, mount, size, stretch, p)


func _arc(a: Vector3, b: Vector3) -> Basis:
	return main.dm._arc(a, b)


# While it is dragged: it stays within our reach, and everybody sees it move.
func moving_objects(ids: Array) -> void:
	for id in ids:
		var o: Dictionary = main.view.props[id]
		var node: Node3D = o["node"]
		if far(main.token.position, node.position) <= main.place_reach:
			_remember(id)
		elif _good.has(id):
			for e in _good[id]["o"]:
				if e[1] == null:
					o.erase(e[0])
				else:
					o[e[0]] = e[1]
			node.transform = _good[id]["at"]
			_gizmo.follow(id)
	if Time.get_ticks_msec() - _live_ms >= LIVE_MS:
		_live_ms = Time.get_ticks_msec()
		_tell(ids, true)


func _remember(id: int) -> void:
	var o: Dictionary = main.view.props[id]
	_good[id] = {"o": ["x", "z", "y", "h", "rot", "rx", "rz", "t", "m"].map(func(k): return [k, o.get(k)]), "at": (o["node"] as Node3D).transform}


func put_objects(ids: Array) -> void:
	for id in ids:
		main.view.props[id]["moved"] = true
	_tell(ids, false)


func _tell(ids: Array, live: bool) -> void:
	for id in ids:
		var o: Dictionary = main.view.props[id]
		main._send({"type": "item-move", "id": o["laid"], "live": live}.merged(main.view.lie_of(id)))
