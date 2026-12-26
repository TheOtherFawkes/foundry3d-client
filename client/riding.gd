extends Node
# Vehicles and mounts: creatures with seats (rules-bot/riders.js). Every screen works out by itself
# where the bodies sit: the vehicle is where its driver walks (or goes as creatures do, without one),
# and whoever is on it sits on their seat. One that is pulled goes in the tracks of whoever pulls it,
# worked out here from where they show, so it is always right behind them. For ourselves only the camera and body are up there: our own
# place stays on the ground, so walls, doors, distances and sight work as on foot.

const Avatar := preload("res://avatar.gd")
const HIP := 0.32          # squares from the feet of somebody sitting to the seat
const REACH := 1.1         # squares from its side to get on
const JUMP := 4.0          # squares at once: they were put elsewhere, and what they pull with them
const NEAR := 6.0          # squares: as far as the rules bot lets us hook somebody up

var main
var on := {}               # character key -> [vehicle id, seat]
var was := {}              # key -> [where the replay has them, which way], while they show on a seat
var my_seat := Vector3.ZERO  # from our place on the ground to our seat
var my_turn := 0.0         # how far our body is turned on it
var trial = null           # our own seat while we try it out (character editor): [right, up, back, turn], squares
var sent_ms := 0
var let_go := {}           # vehicle id -> when we let go of it: it stands still until the rules bot has answered


func _init() -> void:
	process_priority = 10  # after main.gd has moved everybody


func my_key() -> String:
	if main.possessing:
		return "e:" + main.possess_id if main.possess_enemy else "p:" + main.possess_owner
	return "p:" + main.link.user_id if not main.is_dm else ""


static func info(en: Dictionary) -> Dictionary:
	var v = en.get("entry", {}).get("rv")
	return v if v is Dictionary and not en["dead"] else {}


# The vehicle we are on: {id, en, v (m haul or self, r rideable, n seats, s speed, h seat height, f takes both hands,
# k keys, d driver, by who pulls it, g how far behind them)}, or {}.
func mine() -> Dictionary:
	return of(my_key())


func of(key: String) -> Dictionary:
	var o = on.get(key)
	if o == null or not main.enemies.has(o[0]):
		return {}
	return {"id": o[0], "en": main.enemies[o[0]], "v": info(main.enemies[o[0]])}


func driving() -> bool:
	var m := mine()
	return not m.is_empty() and m["v"].get("d", "") == my_key()


func carried() -> bool:
	var m := mine()
	return not m.is_empty() and m["v"].get("d", "") != my_key()


# Squares a second while we drive.
func speed() -> float:
	var m := mine()
	return float(m["v"].get("s", 6.0)) * float(m["en"]["entry"].get("mv", 1.0))


func rides(key: String) -> bool:
	return on.has(key)


# This creature is moved here, not along its own way.
func moves(id: String) -> bool:
	if on.has("e:" + id):
		return true
	var v := info(main.enemies[id]) if main.enemies.has(id) else {}
	return str(v.get("d", "")) != "" or (v.has("by") and _spot(str(v["by"])) != null)


# ---------------- Pulling ----------------

# What this one pulls (its id), or "".
func pulls(key: String) -> String:
	for id in main.enemies:
		if key != "" and str(info(main.enemies[id]).get("by", "")) == key:
			return id
	return ""


# As fast as they go with all they pull.
func slowed(speed: float) -> float:
	var m := mine()
	var key := my_key() if m.is_empty() else "e:" + str(m["id"])
	for i in 50:  # (one behind the other)
		var id := pulls(key)
		if id == "":
			break
		var most := float(info(main.enemies[id]).get("s", 0.0))
		if most > 0.0:
			speed = minf(speed, most)
		key = "e:" + id
	return speed


# Where somebody shows now: [position, which way], or null.
func _spot(key: String):
	if key == my_key():
		return [main.token.position, main.token.rotation.y]
	var node = _node(key)
	return null if node == null else was.get(key, [node.position, node.rotation.y])


func name_of(key: String) -> String:
	if key != "" and key == my_key():
		return main.token_label.text
	var list: Dictionary = main.enemies if key.begins_with("e:") else main.others
	return str(list[key.substr(2)].get("name", "?")) if list.has(key.substr(2)) else "?"


# Our own creatures here, vehicles too.
func own() -> Array:
	return main.enemies.keys().filter(func(id): return not main.enemies[id]["dead"] and main.link.user_id in main.enemies[id].get("entry", {}).get("ow", []))


# Who could pull this one: we ourselves and what is ours, or for a GM anybody. The nearest first.
func pullers(id: String, gm: bool) -> Array:
	var keys: Array = main.enemies.keys() if gm else own()
	keys = keys.filter(func(o): return o != id and not main.enemies[o]["dead"]).map(func(o): return "e:" + o)
	if gm:
		keys += main.others.keys().filter(func(o): return str(main.others[o].get("down", "")) != "dead").map(func(o): return "p:" + o)
	elif not my_key() in keys:
		keys.append(my_key())
	var at: Vector3 = main.enemies[id]["node"].position
	var far := {}
	for key in keys:
		var spot = _spot(key)
		far[key] = at.distance_to(spot[0]) if spot != null else INF
	keys = keys.filter(func(k): return far[k] < INF and (gm or far[k] < NEAR) and not on.has(k))
	keys.sort_custom(func(a, b): return far[a] < far[b])
	return keys


# The message with which somebody ("" = nobody any more) takes this one up.
func haul(id: String, key: String) -> Dictionary:
	var node: Avatar = main.enemies[id]["node"]
	if key == "":
		let_go[id] = Time.get_ticks_msec()
		return {"type": "haul-set", "id": id, "by": "", "at": {"x": snappedf(node.position.x, 0.01), "z": snappedf(node.position.z, 0.01), "y": snappedf(node.position.y, 0.01), "rot": snappedf(node.rotation.y, 0.01)}}
	var front := 0.25
	if _node(key) != null and key != my_key():
		var body: Avatar = _node(key)
		front = clampf(body.body_box().size.z * body.scale.z / 2.0, 0.2, 10.0)
	return {"type": "haul-set", "id": id, "by": key, "gap": snappedf(front + 0.15 + clampf(node.body_box().size.z * node.scale.z / 2.0, 0.1, 10.0), 0.01)}


# One step in the tracks of whoever pulls it (the same as in rules-bot/riders.js, tow).
func _tow(en: Dictionary, v: Dictionary, to: Vector3, face: float, delta: float) -> void:
	var node: Avatar = en["node"]
	var gap := float(v.get("g", 1.2))
	if en.get("tow_by", "") != v["by"]:
		en["tow_by"] = v["by"]
		en["trail"] = []
	var trail: Array = en["trail"]
	var at := node.position
	var began := at
	var rot := node.rotation.y
	var end: Vector3 = trail[-1] if not trail.is_empty() else at
	if _flat(end, to) > JUMP or _flat(at, to) > gap + 3.0 * JUMP:
		trail.clear()
		at = main.view.spot_towards(to, Vector2(to.x + sin(face) * gap, to.z + cos(face) * gap))  # (behind them, not in the wall)
		rot = face
	else:
		for i in trail.size():
			if _flat(trail[i], to) < 0.3 and absf(trail[i].y - to.y) < 0.5:
				trail.resize(i + 1)
				break
		if _flat(trail[-1] if not trail.is_empty() else at, to) >= 0.1:
			trail.append(to)
			en["rests"] = 0.0
		var way := rot
		while not trail.is_empty() and _flat(at, to) > gap:
			var p: Vector3 = trail[0]
			var l := _flat(at, p)
			var step := minf(0.02, l)
			if l > 0.02:
				way = atan2(at.x - p.x, at.z - p.z)
			at = at.lerp(p, step / l if l > 0.001 else 1.0)
			if l - step < 0.001:
				trail.pop_front()
		if at != began:
			rot = lerp_angle(rot, way, clampf(delta * 8.0, 0.0, 1.0))
		# Everybody stands: then it is where the rules bot has it.
		en["rests"] = float(en.get("rests", 0.0)) + delta
		var e: Dictionary = en["entry"]
		var there := Vector3(float(e.get("x", at.x)), at.y, float(e.get("z", at.z)))
		if en["rests"] > 2.0 and _flat(at, there) > 0.25 and _flat(at, there) < JUMP:
			at = at.lerp(there, clampf(delta * 3.0, 0.0, 1.0))
	_put(en, at, rot, delta)


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _put(en: Dictionary, at: Vector3, rot: float, delta: float) -> void:
	var node: Avatar = en["node"]
	var step := _flat(at, node.position)
	node.position = at
	node.rotation.y = rot
	en["target"] = Vector3(at.x, 0, at.z)
	en["path"] = []
	en["rot"] = rot
	node.stand_on(main.view.footing)
	node.set_motion(step / maxf(delta, 0.0001) if step < 3.0 else 0.0, false, delta)


# Every vehicle to where its driver, or whoever pulls it, has it: the front ones first.
func _bring(id: String, done: Dictionary, delta: float) -> void:
	if done.has(id):
		return
	done[id] = true
	var en: Dictionary = main.enemies[id]
	var v := info(en)
	var driver := str(v.get("d", ""))
	if driver != "":
		var at = _spot(driver)
		if at != null:
			var turns: bool = _flat(at[0], en["node"].position) > 0.002
			_put(en, at[0], lerp_angle(en["node"].rotation.y, at[1], clampf(delta * 6.0, 0.0, 1.0)) if turns else en["node"].rotation.y, delta)
	elif v.has("by"):
		var front := str(v["by"])
		if front.begins_with("e:") and main.enemies.has(front.substr(2)):
			_bring(front.substr(2), done, delta)
		var at = _spot(front)
		if Time.get_ticks_msec() - int(let_go.get(id, -10000)) < 1500:
			_put(en, en["node"].position, en["node"].rotation.y, delta)
		elif at != null:
			_tow(en, v, at[0], at[1], delta)
	else:
		en.erase("tow_by")
		let_go.erase(id)


# Before main.gd moves anybody: back from the seats to where their steps have them.
func restore() -> void:
	for key in was:
		var node = _node(key)
		if node != null:
			node.position = was[key][0]
			node.rotation.y = was[key][1]
	was.clear()


func _node(key: String):
	var list: Dictionary = main.enemies if key.begins_with("e:") else main.others
	var id := key.substr(2)
	return list[id]["node"] if list.has(id) else null


func _process(delta: float) -> void:
	var before := on
	on = {}
	for id in main.enemies:
		var keys: Array = info(main.enemies[id]).get("k", [])
		for i in keys.size():
			on[str(keys[i])] = [id, i]
	var me := my_key()
	for key in before:
		if on.has(key):
			continue
		if key == me:
			_i_got_off()
		elif _node(key) != null:
			_node(key).keep_action("")
	my_seat = Vector3.ZERO
	my_turn = 0.0
	if not main.joined:
		return
	var turned := {}
	for id in main.enemies:
		turned[id] = main.enemies[id]["node"].rotation.y
	var done := {}
	for id in main.enemies:
		_bring(id, done, delta)
	for id in main.enemies:
		var en: Dictionary = main.enemies[id]
		var v := info(en)
		if v.get("k", []).is_empty():
			continue
		var node: Avatar = en["node"]
		var driver := str(v.get("d", ""))
		for i in v["k"].size():
			var key := str(v["k"][i])
			var up: Vector3 = seat(en, i)
			if key == me:
				my_seat = up
				if driver != me:
					main.token.position = node.position
					main.token.rotation.y = wrapf(main.token.rotation.y + angle_difference(turned[id], node.rotation.y), -PI, PI)
				my_turn = float(own_seat(en, key)[3])
				for b in [main.my_body, main.my_shadow]:
					b.keep_action("sit")
				if not main.look_editor.is_open():
					main._update_camera()
				elif main.preview != null:  # (look_camera.gd has the camera)
					main.preview.position = node.position + up
					main.preview.rotation.y = (main.token if driver == me else node).rotation.y + my_turn
					main.preview.keep_action("sit")
				if not main.possessing:
					continue
			var body = _node(key)
			if body == null:
				continue
			was[key] = [body.position, body.rotation.y]
			body.position = node.position + up
			body.rotation.y = (body if key == driver else node).rotation.y + float(own_seat(en, key)[3])
			body.keep_action("sit")
			body.set_motion(0.0, false, delta)


func _i_got_off() -> void:
	trial = null
	main.look_editor.show_seat([])
	for b in [main.my_body, main.my_shadow] + ([main.preview] if main.preview != null else []):
		b.keep_action("")
	main.last_sent = Vector2.INF


# How somebody sits on this one, from the usual seat: [right, up, back, turn].
func own_seat(en: Dictionary, key: String) -> Array:
	if trial != null and key == my_key():
		return trial
	var at = info(en).get("p", {}).get(key)
	return at if at is Array and at.size() == 4 else [0.0, 0.0, 0.0, 0.0]


# Our own seat as tried out is what everybody sees from now on (kept for this vehicle).
func keep_seat() -> void:
	var m := mine()
	if trial == null or m.is_empty():
		return
	var v: Dictionary = m["v"]
	v["p"] = v.get("p", {}).merged({my_key(): trial}, true)
	main._send({"type": "seat-set", "at": trial})
	trial = null


# What this one weighs down, in words: "23 of 15 lb", or "" when nothing is known about it.
func load_text(id: String) -> String:
	var l := _load(id)
	if l.is_empty():
		return ""
	return _short(l[0]) + (" of " + _short(l[1]) if float(l[1]) > 0.0 else "") + (" " + str(l[2]) if str(l[2]) != "" else "")


func too_much(id: String) -> bool:
	var l := _load(id)
	return not l.is_empty() and float(l[1]) > 0.0 and float(l[0]) > float(l[1])


func _load(id: String) -> Array:
	var l = main.enemies[id].get("entry", {}).get("ld") if main.enemies.has(id) else null
	return l if l is Array and l.size() == 3 and (float(l[0]) > 0.0 or float(l[1]) > 0.0) else []


static func _short(n) -> String:
	return String.num(float(n), 1).trim_suffix(".0")


# The same as a line in a window; orange when it is too much. It never keeps anybody from anything.
func show_load(l: Label, id: String) -> void:
	var text := load_text(id)
	l.visible = text != ""
	l.text = "Carries %s%s" % [text, ": too much" if too_much(id) else ""]
	l.modulate = Color(1.0, 0.62, 0.3) if too_much(id) else Color.WHITE


# Seat i of a vehicle, from its middle on the ground: in rows from the front, two beside each other on a wide one.
func seat(en: Dictionary, i: int) -> Vector3:
	var node: Avatar = en["node"]
	var v := info(en)
	var box := node.body_box()
	var size := box.size * node.scale
	var n := int(v.get("n", 1))
	var wide := 2 if size.x >= 1.2 and n > 1 else 1
	var rows := ceili(float(n) / wide)
	var row := i / wide
	var gap := minf(0.8, size.z / rows)
	var z := (row - (rows - 1) / 2.0) * gap
	var x := 0.0 if wide == 1 or (i == n - 1 and n % 2 == 1) else (-0.25 if i % 2 == 0 else 0.25) * size.x
	# Not told how high: the back of an animal is about two thirds up, the bench of a cart about half.
	var h := float(v.get("h", 0.0))
	if h <= 0.0:
		h = size.y * (0.5 if node.is_object() else 0.62)
	var keys: Array = v.get("k", [])
	var own := own_seat(en, str(keys[i]) if i < keys.size() else "")
	return Vector3(x + float(own[0]), node.ground.position.y * node.scale.y + maxf(h - HIP, 0.0) + float(own[1]), z + float(own[2])).rotated(Vector3.UP, node.rotation.y)


# The nearest vehicle beside us that we look at and can use this way: "ride" (a free seat), "pull"
# (nobody pulls it) or "look" (what it carries), or "".
func near(way := "ride") -> String:
	var all := all_near(way)
	return all[0] if not all.is_empty() else ""


# ... all of them, the nearest first.
func all_near(way: String) -> Array:
	if not mine().is_empty() or main.death.active():
		return []
	var list: Array = []
	var p: Vector3 = main.token.position
	for id in main.enemies:
		var en: Dictionary = main.enemies[id]
		var v := info(en)
		if v.is_empty() or "e:" + id == my_key() or (way == "ride" and (int(v["r"]) != 1 or v["k"].size() >= int(v["n"]))) \
				or (way == "pull" and (v["m"] != "haul" or v.has("by"))):
			continue
		var node: Avatar = en["node"]
		var to := node.position - p
		var box := node.body_box().size * node.scale
		var d := Vector2(to.x, to.z).length() - (box.x + box.z) / 4.0
		if d >= REACH or absf(to.y) > 1.2 or main.view.blocks_line(p, node.position):
			continue
		if d > 0.0 and absf(angle_difference(main.token.rotation.y, atan2(-to.x, -to.z))) > 0.9:
			continue
		list.append([d, id])
	list.sort()
	return list.map(func(e): return e[1])


# Whose things we can get at here: the one we look at, else what we are on or pull.
func cargo() -> String:
	var id := near("look")
	if id == "":
		id = str(mine().get("id", ""))
	return id if id != "" else pulls(my_key())


# What E does with vehicles here: [what (off, drop, pull or ride), its id], or [].
func _does() -> Array:
	var all := all_does()
	return all[0] if not all.is_empty() else []


# ... all that is possible here, the usual one first.
func all_does() -> Array:
	if not mine().is_empty():
		return [["off", mine()["id"]]]
	var list: Array = []
	if pulls(my_key()) != "":
		list.append(["drop", pulls(my_key())])
	for way in ["pull", "ride"]:
		if way == "ride" or list.is_empty():
			for id in all_near(way):
				list.append([way, id])
	return list


# ... in words, for the hint; "" = nothing. With the key for what it carries.
func hint() -> String:
	return words(_does())


func words(does: Array) -> String:
	if does.is_empty():
		return ""
	var en: Dictionary = main.enemies[does[1]]
	var called := "it" if bool(en.get("unknown", false)) else str(en["name"]).left(40)
	return {"off": "get off", "drop": "let go of " + called, "pull": "pull " + called, "ride": ("ride " if info(en).get("k", []).is_empty() else "get on ") + called}[does[0]] + (" (carries too much: %s)" % load_text(does[1]) if too_much(does[1]) else "")


func use(does := _does()) -> bool:
	if Time.get_ticks_msec() - sent_ms < 400:
		return true
	if does.is_empty():
		return false
	main._send_path(true)
	match does[0]:
		"off":
			var at := _free_side(mine()["en"])
			main._send({"type": "ride-off", "x": snappedf(at.x, 0.01), "z": snappedf(at.z, 0.01), "y": snappedf(at.y, 0.01)})
		"drop":
			main._send(haul(does[1], ""))
		"pull":
			main._send(haul(does[1], my_key()).merged({"by": "me"}, true))
		"ride":
			main._send({"type": "ride-on", "id": does[1]})
	sent_ms = Time.get_ticks_msec()
	return true


# Where we land when we get off: beside it where there is room, to the left first.
func _free_side(en: Dictionary) -> Vector3:
	var node: Avatar = en["node"]
	var from := node.position
	var box := node.body_box().size * node.scale
	for turn in [0.5, -0.5, 1.0, 0.0, 0.75, -0.75, 0.25, -0.25]:
		for far in [maxf(box.x, 0.4) / 2.0 + 0.4, 0.7]:
			var p := from + Vector3(0, 0, -1).rotated(Vector3.UP, node.rotation.y + turn * PI) * maxf(far, box.z / 2.0 + 0.4 if absf(turn) != 0.5 else far)
			p.y = main.view.floor_under(Vector2(p.x, p.z), from.y)
			if absf(p.y - from.y) < 0.6 and main.view.can_stand(p, main.BODY_RADIUS) \
					and main.view.slide_move(from, p - from, main.BODY_RADIUS).distance_to(p) < 0.3:
				return p
	return from
