extends Node
# Telling one's own followers what to do without playing them (main.followers): click one (Shift + click = more), then
# right click the ground = go there and stay, right click somebody = go up to them and attack once.
# The ways are worked out here, as for the GM's orders; the rules bot (partyOrder) checks and carries them out.

const Pathfind := preload("res://pathfind.gd")
const Reach := preload("res://reach.gd")
const STEP := 0.25

var main
var ranges := {}               # token id -> how far its attack reaches (reach.gd), asked for when it is picked


# The picked ones of ours that nobody plays, as party entries.
func picked() -> Array:
	return [] if main.my_targets.is_empty() or main.is_dm else main.party.entries.filter(func(e): return main.my_targets.has(key_of(e)) and _free(e))


static func key_of(e: Dictionary) -> String:
	return "e:" + str(e["tokenId"]) if str(e.get("tokenId", "")) != "" else "p:" + str(e.get("userId", ""))


func _free(e: Dictionary) -> bool:
	return bool(e.get("here", false)) and not bool(e.get("current", false)) and not bool(e.get("dead", false)) and str(e.get("by", "")) == ""


# Somebody was picked: how far can it attack?
func on_picked() -> void:
	var who := picked()
	if not who.is_empty():
		main._send({"type": "party-order", "do": "ranges", "who": _list(who)})


static func _list(who: Array) -> Array:
	return who.map(func(e): return {"tokenId": str(e["tokenId"])} if str(e.get("tokenId", "")) != "" else {"actorId": str(e.get("actorId", ""))})


# Whom they would attack there, "" = nobody: they go to the ground behind.
func _foe_at(screen: Vector2) -> String:
	var key: String = main._char_at(screen)
	if key == "" or main.party.entries.any(func(e): return key_of(e) == key):
		return ""
	var t = main._target_entry(key)
	return key if t != null and not bool(t.get("dead", false)) and str(t.get("down", "")) != "dead" else ""


func hint(screen: Vector2) -> String:
	var who := picked()
	if who.is_empty():
		return ""
	var foe := _foe_at(screen)
	var name := str(who[0].get("name", "")).left(30) if who.size() == 1 else "%d followers" % who.size()
	var go := "attack" if foe != "" else "go there"
	return "Right click: %s %s%s" % [name, go if who.size() > 1 else go.replace("attack", "attacks").replace("go ", "goes "), " " + str(main._target_entry(foe)["name"]).left(30) if foe != "" else ""]


# A right click; false = no follower is picked.
func command(screen: Vector2) -> bool:
	var who := picked()
	if who.is_empty():
		return false
	var foe := _foe_at(screen)
	if foe == "":
		main._order("go", {}, "", who, screen)
	else:
		_attack(who, foe)
	return true


func _attack(who: Array, foe: String) -> void:
	var pf := Pathfind.new(main.view)
	if not await pf.ready(get_tree(), true):
		return
	var t = main._target_entry(foe)
	if t == null:
		return
	var q: Vector3 = (t["node"] as Node3D).position
	var free := pf.places(q, who.size() * 2 + 8, {})
	var list := _list(who)
	for i in who.size():
		var body = main._target_entry(key_of(who[i]))
		if body == null:
			continue
		var reach = ranges.get(str(who[i].get("tokenId", who[i].get("actorId", ""))))
		if not reach is Dictionary:
			reach = {"sight": true, "bands": [{"to": 1}]}
		var from: Vector3 = (body["node"] as Node3D).position
		var ok := func(p: Vector3) -> bool: return Reach.judge(reach, p.distance_to(q), not main.view.blocks_line(p, q))["ok"]
		var end := from
		if not ok.call(from):
			var good := free.filter(ok)
			good.sort_custom(func(a, b): return from.distance_squared_to(a) < from.distance_squared_to(b))
			var dest: Vector3 = good[0] if not good.is_empty() else q
			free.erase(dest)
			pf.doors = not body.get("entry", {}).get("nd", 0)
			var way: Array = pf.find(from, dest)["points"]
			if good.is_empty() or Reach.farthest(reach) > 2.0:
				way = _until(from, way, ok)  # one that shoots stops as soon as it can
			end = way[-1] if not way.is_empty() else from
			list[i]["path"] = Pathfind.to_list(way)
		list[i]["reached"] = ok.call(end)
		list[i]["light"] = main.light_pair(end, q)
	main._send({"type": "party-order", "do": "attack", "who": list, "target": main.target_of(foe)})


# The way up to the first place on it that will do, else all of it.
static func _until(from: Vector3, way: Array, ok: Callable) -> Array:
	var out := []
	var at := from
	for p in way:
		var n := maxi(1, ceili(at.distance_to(p) / STEP))
		for k in range(1, n + 1):
			var s: Vector3 = at.lerp(p, float(k) / n)
			if ok.call(s):
				out.append(s)
				return out
		out.append(p)
		at = p
	return out
