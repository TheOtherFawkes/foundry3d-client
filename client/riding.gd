extends Node
# Vehicles and mounts: creatures with seats (rules-bot/riders.js). Every screen works out by itself
# where the bodies sit: the vehicle is where its driver walks (or goes as creatures do, without one),
# and whoever is on it sits on their seat. For ourselves only the camera and body are up there: our own
# place stays on the ground, so walls, doors, distances and sight work as on foot.

const Avatar := preload("res://avatar.gd")
const HIP := 0.32          # squares from the feet of somebody sitting to the seat
const REACH := 1.1         # squares from its side to get on

var main
var on := {}               # character key -> [vehicle id, seat]
var was := {}              # key -> where the replay has them, while they show on a seat
var my_seat := Vector3.ZERO  # from our place on the ground to our seat
var sent_ms := 0


func _init() -> void:
	process_priority = 10  # after main.gd has moved everybody


func my_key() -> String:
	if main.possessing:
		return "e:" + main.possess_id if main.possess_enemy else "p:" + main.possess_owner
	return "p:" + main.link.user_id if not main.is_dm else ""


static func info(en: Dictionary) -> Dictionary:
	var v = en.get("entry", {}).get("rv")
	return v if v is Dictionary and not en["dead"] else {}


# The vehicle we are on: {id, en, v (n seats, s speed, h, k keys, d driver)}, or {}.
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
	return on.has("e:" + id) or (main.enemies.has(id) and str(info(main.enemies[id]).get("d", "")) != "")


# Before main.gd moves anybody: back from the seats to where their steps have them.
func restore() -> void:
	for key in was:
		var node = _node(key)
		if node != null:
			node.position = was[key]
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
	if not main.joined:
		return
	for id in main.enemies:
		var en: Dictionary = main.enemies[id]
		var v := info(en)
		if v.get("k", []).is_empty():
			continue
		var node: Avatar = en["node"]
		var driver := str(v.get("d", ""))
		var turned := node.rotation.y
		if driver != "":
			var at = [main.token.position, main.token.rotation.y] if driver == me else null
			if at == null and _node(driver) != null:
				at = [_node(driver).position, _node(driver).rotation.y]
			if at != null:
				var step: float = Vector2(at[0].x - node.position.x, at[0].z - node.position.z).length()
				node.position = at[0]
				if step > 0.002:
					node.rotation.y = lerp_angle(node.rotation.y, at[1], clampf(delta * 6.0, 0.0, 1.0))
				en["target"] = Vector3(node.position.x, 0, node.position.z)
				en["path"] = []
				en["rot"] = node.rotation.y
				node.stand_on(main.view.footing)
				node.set_motion(step / maxf(delta, 0.0001) if step < 3.0 else 0.0, false, delta)
		for i in v["k"].size():
			var key := str(v["k"][i])
			var up: Vector3 = seat(en, i)
			if key == me:
				my_seat = up
				if driver != me:
					main.token.position = node.position
					main.token.rotation.y = wrapf(main.token.rotation.y + angle_difference(turned, node.rotation.y), -PI, PI)
				for b in [main.my_body, main.my_shadow]:
					b.keep_action("sit")
				main._update_camera()
				if not main.possessing:
					continue
			var body = _node(key)
			if body == null:
				continue
			was[key] = body.position
			body.position = node.position + up
			if key != driver:
				body.rotation.y = node.rotation.y
			body.keep_action("sit")
			body.set_motion(0.0, false, delta)


func _i_got_off() -> void:
	for b in [main.my_body, main.my_shadow]:
		b.keep_action("")
	main.last_sent = Vector2.INF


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
	return Vector3(x, node.ground.position.y * node.scale.y + maxf(h - HIP, 0.0), z).rotated(Vector3.UP, node.rotation.y)


# The one with a free seat that we can get on here, looking at it, or "".
func near() -> String:
	if not mine().is_empty() or main.death.active():
		return ""
	var best := ""
	var best_d := REACH
	var p: Vector3 = main.token.position
	for id in main.enemies:
		var en: Dictionary = main.enemies[id]
		var v := info(en)
		if v.is_empty() or v["k"].size() >= int(v["n"]) or "e:" + id == my_key():
			continue
		var node: Avatar = en["node"]
		var to := node.position - p
		var box := node.body_box().size * node.scale
		var d := Vector2(to.x, to.z).length() - (box.x + box.z) / 4.0
		if d >= best_d or absf(to.y) > 1.2 or main.view.blocks_line(p, node.position):
			continue
		if d > 0.0 and absf(angle_difference(main.token.rotation.y, atan2(-to.x, -to.z))) > 0.9:
			continue
		best = id
		best_d = d
	return best


# What E does with vehicles here, for the hint; "" = nothing.
func hint() -> String:
	var m := mine()
	if not m.is_empty():
		return "get off"
	var id := near()
	if id == "":
		return ""
	var en: Dictionary = main.enemies[id]
	var called := "" if bool(en.get("unknown", false)) else " " + str(en["name"]).left(40)
	return ("ride" if info(en)["k"].is_empty() else "get on") + (called if called != "" else " it")


func use() -> bool:
	if Time.get_ticks_msec() - sent_ms < 400:
		return true
	var m := mine()
	if not m.is_empty():
		var at := _free_side(m["en"])
		main._send_path(true)
		main._send({"type": "ride-off", "x": snappedf(at.x, 0.01), "z": snappedf(at.z, 0.01), "y": snappedf(at.y, 0.01)})
	elif near() != "":
		main._send_path(true)
		main._send({"type": "ride-on", "id": near()})
	else:
		return false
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
			p.y = main.view.ground_at(Vector2(p.x, p.z), from.y)
			if absf(p.y - from.y) < 0.6 and main.view.can_stand(p, main.BODY_RADIUS) \
					and main.view.slide_move(from, p - from, main.BODY_RADIUS).distance_to(p) < 0.3:
				return p
	return from
