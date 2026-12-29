extends Node3D
# Throwing an item (a child of main.gd): Throw in the Character window, or on a hotkey.
# A thrown burning torch gives its light on the way
#
# While it is aimed one sees the line it flies along, a ring where it is to land (or around whoever stands there), and
# around that how far off it can come down. Click: whoever stands there is hurt or catches it, which one is asked. The
# rules bot does the rest (rules-bot/throwing.js); land() tells it where walls stop what missed, on_thrown() shows it fly.

const InputActions := preload("res://input_actions.gd")
const SceneView := preload("res://scene_view.gd")
const Reach := preload("res://reach.gd")
const BODY := 0.5              # squares: whoever stands this near to where it lands is hit
const OFF := 1.0               # how far off an ordinary miss comes down (rules-bot/throwing.js OFF)
const OVER := 0.5              # squares: what is lower doesn't stop something that missed
const GOOD := Color(1.0, 0.82, 0.25)
const BAD := Color(1.0, 0.35, 0.25)

var main                       # main.gd
var item := {}                 # what is being thrown (message throw-ready), {} = nothing
var at = null                  # where it would land (Vector3), null = nowhere
var who := ""                  # who stands there: "p:<user id>" or "e:<enemy id>", "" = nobody
var why := ""                  # why it can't be thrown there, "" = it can
var _asked_ms := -10000
var _asking := false           # hurt them or pass it to them?
var _line: MeshInstance3D
var _ring: MeshInstance3D
var _zone: MeshInstance3D
var _key: Array = []


func _ready() -> void:
	_line = MeshInstance3D.new()
	_line.mesh = ImmediateMesh.new()
	_line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_line.set_meta("no_pick", true)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_fog = true
	_line.material_override = m
	add_child(_line)
	_ring = Reach.make_ground_ring()
	add_child(_ring)


func busy() -> bool:
	return not item.is_empty()


func ask(item_id: String) -> void:
	stop()
	main.placing.stop()
	if main.death.active():
		return
	if not main._may_act_now():
		main.roll_label.text = "Wait for your turn."
		return
	main.sheet.close()
	_asked_ms = Time.get_ticks_msec()
	main._send({"type": "throw-ask", "itemId": item_id})


func on_ready(msg: Dictionary) -> void:
	if Time.get_ticks_msec() - _asked_ms > 10000 or not main.joined or not main._playing() or main.death.active():
		return  # (called off meanwhile)
	_asked_ms = -10000
	item = msg
	_key = []
	if _zone == null:
		_zone = main.area._make_shape()


func stop() -> void:
	_asked_ms = -10000
	item = {}
	at = null
	who = ""
	if _asking:
		_asking = false
		main.roll_prompt.drop_here()
	if _line != null:
		_line.visible = false
		_ring.visible = false
	if _zone != null:
		_zone.visible = false


# Mouse and keys. True if it was ours.
func input(event: InputEvent) -> bool:
	if not busy():
		return false
	if event is InputEventKey and not InputActions.is_typing(self) and event.is_action_pressed("cancel"):
		stop()
		return true
	if not event is InputEventMouseButton or not event.pressed:
		return false
	if event.button_index == MOUSE_BUTTON_RIGHT:
		stop()
		return true
	if event.button_index == MOUSE_BUTTON_LEFT:
		if not _asking:
			click()
		return true
	return false


func click() -> void:
	_key = []
	_follow()
	if why != "":
		main.roll_label.text = "%s: %s" % [str(item.get("name", "")).left(40), why]
		return
	if who == "":
		_throw("")
		return
	_asking = true
	var them := str(main._target_entry(who)["name"])
	main.roll_prompt.ask_here({"name": str(item.get("name", "")), "title": "Throw at %s?" % them, "text": "%s stands where it lands." % them,
		"choices": [{"id": "hurt", "label": "To hurt them"}, {"id": "pass", "label": "To pass it to them"}, {"id": "", "label": "Don't throw"}]}, func(choice: String):
			_asking = false
			if choice == "" or not busy():
				stop()
			else:
				_throw(choice))


func _throw(what: String) -> void:
	var to: Vector3 = at
	var msg := {"type": "item-throw", "itemId": str(item["itemId"]), "at": _list(to), "what": what, "light": main.light_pair(main.token.position, to)}
	if who != "":
		msg["who"] = main.target_of(who)
	main._send(msg)
	stop()


static func _list(p: Vector3) -> Array:
	return [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)]


func hint() -> String:
	if _asking:
		return ""
	var far := float(item.get("far", 0.0))
	var text: String = "%s, up to %s m" % [str(item.get("name", "it")).left(40), Reach.metres(far)]
	if at != null:
		text = "%s: %s of %s m%s" % [str(item.get("name", "it")).left(40), Reach.metres(main.token.position.distance_to(at)), Reach.metres(far), ". " + why if why != "" else ""]
	return text + "     Click: throw     Right click: keep it"


func _process(_delta: float) -> void:
	if not busy():
		return
	if not main.joined or not main._playing() or main.load_state != "" or main.death.active() or main.look_editor.is_open() or not main._may_act_now():
		stop()
		return
	if _asking:  # the spot stays, the one it is meant for may walk
		var e = main._target_entry(who)
		if e == null:
			stop()
			return
		at = (e["node"] as Node3D).position
		_judge()
		if why != "":
			main.roll_label.text = "%s: %s" % [str(item.get("name", "")).left(40), why]
			stop()
			return
	else:
		_follow()
	_draw()


func _follow() -> void:
	var screen: Vector2 = main._mouse_aim()
	var key := [screen, main.camera.global_transform, main.token.position, Time.get_ticks_msec() / 250]
	if key == _key:
		return
	_key = key
	who = _char_under(screen)
	at = null
	if who != "":
		at = (main._target_entry(who)["node"] as Node3D).position
	else:
		at = _spot(screen)
		if at != null:
			who = standing(at, main._my_key())
			if who != "":
				at = (main._target_entry(who)["node"] as Node3D).position
	_judge()


func _judge() -> void:
	why = ""
	if at == null:
		why = "aim at the ground."
	elif roundf(main.token.position.distance_to(at) * 10.0) / 10.0 > float(item.get("far", 0.0)):
		why = "Too far."
	elif main.view.blocks_line(main.token.position, at):
		why = "Something is in the way."


func _char_under(screen: Vector2) -> String:
	var key: String = main._char_at(screen)
	if key == "" or _dead(key) or main._in_the_dark(key) or main.view.blocks_line(main.token.position, (main._target_entry(key)["node"] as Node3D).position):
		return ""
	return key


func _dead(key: String) -> bool:
	var e: Dictionary = main._target_entry(key)
	return bool(e.get("dead", false)) or str(e.get("down", "")) == "dead"


# What the mouse is on; on a wall, the floor before it.
func _spot(screen: Vector2):
	var from: Vector3 = main.camera.project_ray_origin(screen)
	var hit: Dictionary = main.view.surface_hit(from, main.camera.project_ray_normal(screen))
	if hit.is_empty():
		return null
	var p: Vector3 = hit["position"]
	if absf((hit["normal"] as Vector3).y) < 0.5 or (hit["normal"] as Vector3).dot(main.camera.project_ray_normal(screen)) * (hit["normal"] as Vector3).y > 0.0:
		p += Vector3(from.x - p.x, 0, from.z - p.z).limit_length(0.15)
		return _down(p)
	return p


# The first surface below p.
func _down(p: Vector3) -> Vector3:
	var hit: Dictionary = main.view.surface_hit(p + Vector3(0, 0.1, 0), Vector3.DOWN)
	return Vector3(p.x, hit["position"].y if not hit.is_empty() else main.view.floor_under(Vector2(p.x, p.z), p.y), p.z)


# Who stands at p, nearest first, "" = nobody. but: a key that doesn't count.
func standing(p: Vector3, but: String, nor := "") -> String:
	var best := ""
	var near := BODY
	for k in main.enemies.keys().map(func(id): return "e:" + str(id)) + main.others.keys().map(func(id): return "p:" + str(id)) + ([main._my_key()] if main._playing() else []):
		if k == but or k == nor:
			continue
		var q: Vector3
		if main._playing() and k == main._my_key():
			q = main.token.position
		elif _dead(k):
			continue
		else:
			q = (main._target_entry(k)["node"] as Node3D).position
		var d := Vector2(p.x - q.x, p.z - q.z).length()
		if d < near and p.y > q.y - 0.5 and p.y < q.y + 1.2:
			near = d
			best = k
	return best


# ---------------- What one sees ----------------

func _draw() -> void:
	_line.visible = at != null
	_ring.visible = at != null
	_zone.visible = at != null
	if at == null:
		return
	var tint := GOOD if why == "" else BAD
	var cam: Camera3D = main.camera
	var from: Vector3 = cam.global_position + cam.global_basis * Vector3(0.15, -0.2, -0.3)
	var to: Vector3 = at + Vector3(0, 0.55 if who != "" else 0.02, 0)
	var mesh := _line.mesh as ImmediateMesh
	mesh.clear_surfaces()
	(_line.material_override as StandardMaterial3D).albedo_color = tint
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in 25:
		var t := i / 24.0
		var p := on_way(from, to, t)
		var along := on_way(from, to, t + 0.02) - on_way(from, to, t - 0.02)
		var side := along.cross(p - cam.global_position).normalized() * (0.002 + 0.002 * p.distance_to(cam.global_position))
		mesh.surface_add_vertex(p - side)
		mesh.surface_add_vertex(p + side)
	mesh.surface_end()
	Reach.lay_ground_ring(_ring, at, BODY, 0.07, tint)
	main.area.lay(_zone, {"shape": "circle", "size": OFF, "walls": true}, at, 0.0, Color(tint, 0.18))


static func on_way(from: Vector3, to: Vector3, t: float) -> Vector3:
	return from.lerp(to, t) + Vector3(0, 4.0 * t * (1.0 - t) * minf(from.distance_to(to) * 0.08, 0.7), 0)


# ---------------- For the rules bot ----------------

# Where it comes down: q = {at, off: [x, z] from there, who: whom it was meant for or null, by, look}. It stops before a
# wall on its way there, and lies on whatever is below. Also who stands there, and the light on them.
func land(q: Dictionary) -> Dictionary:
	var p := Vector3(float(q["at"][0]), float(q["at"][1]), float(q["at"][2]))
	var meant := _key_of(q.get("who"))
	var by := _key_of(q.get("by"))
	var them = _feet(meant)
	if them != null:
		p = them
	var off := Vector3(float(q["off"][0]), 0, float(q["off"][1]))
	var missed := off.length() > 0.0
	if missed:
		p = _down(p + off.normalized() * _free(p, off) + Vector3(0, OVER, 0))
	var hit := standing(p, by, meant if missed else "")
	var kind: String = main.view.laid_model(str(q.get("look", "chest")))[0]
	var o: Dictionary = main.placing.on_floor(kind, p, randf_range(-PI, PI))
	if not missed and hit != "" or absf(float(o["y"]) - p.y) > 0.05:  # on a table, say
		o["y"] = p.y if hit == "" or missed else main.view.floor_under(Vector2(p.x, p.z), p.y)
	var out := {"at": [snappedf(o["x"], 0.01), snappedf(o["y"], 0.01), snappedf(o["z"], 0.01)], "r": o["r"].map(func(n): return snappedf(n, 0.001)), "who": main.target_of(hit) if hit != "" else null}
	var from = _feet(by)
	if hit != "" and from != null:
		out["light"] = main.light_pair(from, _feet(hit)).merged({"los": true}, true)
	return out


# How far something gets from p along off.
func _free(p: Vector3, off: Vector3) -> float:
	var far := off.length()
	var way := off / far
	var hit: Dictionary = main.view.surface_hit(p + Vector3(0, OVER, 0), way)
	if not hit.is_empty():
		far = minf(far, maxf(0.0, p.distance_to(hit["position"] - Vector3(0, OVER, 0)) - 0.15))
	while far > 0.0 and main.view.blocks_line(p, p + way * (far + 0.1)):  # (walls nobody sees)
		far = maxf(0.0, far - 0.05)
	return far


func _key_of(side) -> String:
	if not side is Dictionary:
		return ""
	return "p:" + str(side["userId"]) if str(side.get("userId", "")) != "" else "e:" + str(side.get("id", "")) if str(side.get("id", "")) != "" else ""


func _feet(key: String):
	if key == "":
		return null
	if main._playing() and key == main._my_key():
		return main.token.position
	var e = main._target_entry(key)
	return (e["node"] as Node3D).position if e != null else null


# ---------------- It flies ----------------

func on_thrown(msg: Dictionary) -> void:
	var by: Dictionary = msg["by"] if msg.get("by") is Dictionary else {}
	var mine: bool = main._is_me(by)
	var body = main._body_of(by)
	main._act(body, mine, "throw")
	var a: Array = msg.get("down", [0, 0, 0])
	var to := Vector3(float(a[0]), float(a[1]), float(a[2]))
	var caught = msg.get("caught")
	if caught is Dictionary:
		to.y += 0.55
	var from := to + Vector3(0, 1, 0)
	if mine and main._playing():
		from = main.camera.global_position + main.camera.global_basis * Vector3(0.15, -0.2, -0.3)
	elif body != null:
		from = body.position + Vector3(0, 0.75, 0)
		if Vector2(to.x - from.x, to.z - from.z).length() > 0.05 and str(by.get("userId", "")) != "":
			body.rotation.y = atan2(from.x - to.x, from.z - to.z)
	var id := str(msg.get("id", ""))
	if id != "":
		main.view.flying[id] = true
	var model: Array = main.view.laid_model(str(msg.get("look", "chest")))
	var kind: String = model[0]
	var node := Node3D.new()
	node.set_meta("no_pick", true)
	var pic: Node3D = SceneView.Models.instance(kind) if SceneView.Models.is_kind(kind) else SceneView.Props.build(kind, {}, main.view.material_for)
	pic.scale *= float(model[1])
	node.add_child(pic)
	for g in node.find_children("*", "GeometryInstance3D", true, false):
		g.set_meta("no_pick", true)
	add_child(node)
	node.position = from
	var light := "thrown:%d" % node.get_instance_id()
	if msg.get("lt") is Array:
		main.view.fx.set_carried(light, node, msg["lt"])
	var turns := roundf(from.distance_to(to) / 4.0) * TAU
	var tw := node.create_tween()
	tw.tween_method(func(t: float):
		node.position = on_way(from, to, t)
		node.rotation = Vector3(-turns * t, atan2(from.x - to.x, from.z - to.z), 0), 0.0, 1.0, maxf(float(msg.get("ms", 300)) / 1000.0, 0.05))
	tw.tween_callback(func():
		main.view.fx.set_carried(light, null, null)
		node.queue_free()
		_landed(id, to, msg))


func _landed(id: String, to: Vector3, msg: Dictionary) -> void:
	main.view.flying.erase(id)
	if id != "":
		if main._playing():
			main.view.set_loot(main.loot)
		elif main.is_dm:
			main.dm.sync_loot()
		main.Effects.burst(main, to + Vector3(0, 0.1, 0), "dust")
	var missed = msg.get("missed")
	if missed is Dictionary:
		var p = _feet(_key_of(missed))
		if p != null and not main._is_me(missed):
			main._float_text(p + Vector3(0, 1.4, 0), "Miss", Color(0.85, 0.85, 0.85))
	if msg.get("caught") is Dictionary and main._is_me(msg["caught"]):
		main.roll_label.text = "You caught it."
